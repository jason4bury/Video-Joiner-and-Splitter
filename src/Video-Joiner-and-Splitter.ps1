<#
.SYNOPSIS
    Video Joiner and Splitter - Join video clips into one, or split one video into parts, with FFmpeg.

.DESCRIPTION
    PowerShell/WPF tool for joining videos into one and splitting a video into parts with FFmpeg.

    Join: add clips (or a folder of them), put them in order and join them. When every clip has the same
    picture and sound (format, size, frame rate, sound format), they're joined as they are with FFmpeg's
    concat demuxer: nothing is converted, it takes seconds and nothing is lost. When they don't, the app
    says which clips differ and how, and converts everything to match the chosen clip in one go.

    Split: pick one video, watch it, and add cut points (at the slider, by typing a time, every N minutes
    or into N equal parts). Parts can be left out. Quick split copies the video as it is (each cut moves to
    the nearest key frame); "Exact cuts" converts the picture so each part starts on the very frame.

    Original videos are never changed or deleted, and nothing is replaced without asking.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Video Joiner and Splitter v<version>\" release folders, their zips and
                                        "Video Joiner and Splitter.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Video Joiner and Splitter

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it). Needs FFmpeg (ffmpeg.exe and ffprobe.exe).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Video Joiner and Splitter v<version>".
$script:AppName     = 'Video Joiner and Splitter'
$script:AppVersion  = '1.05'
$script:Description = 'PowerShell/WPF tool for joining videos into one and splitting a video into parts with FFmpeg'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Video-Joiner-and-Splitter'
$script:IsPrivate   = $false   # public tool: settings and data in %APPDATA%\<App Name>
$script:AppId       = 'jason4bury.Video-Joiner-and-Splitter'   # taskbar ID; the shortcut made by New-VideoJoinerSplitterShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Video Joiner and Splitter v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git)
       or a release folder (each version has its own, so data kept there would be left behind). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
$script:TempDir      = Join-Path ([IO.Path]::GetTempPath()) $script:AppName    # thumbnails, preview stills and the join list
$script:ThumbDir     = Join-Path $script:TempDir 'thumbs'
foreach ($d in $script:DataDir, $script:TempDir, $script:ThumbDir) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Dot = [string][char]0x00B7     # the middle dot between details
$script:Inv = [Globalization.CultureInfo]::InvariantCulture

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-ImageFromFile {
    <# A frozen BitmapImage that doesn't keep the file open, or $null. #>
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $img = New-Object Windows.Media.Imaging.BitmapImage
        $img.BeginInit()
        $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($Path))
        $img.CacheOption  = 'OnLoad'
        $img.EndInit(); $img.Freeze()
        return $img
    } catch { Write-AppLog "Couldn't load the picture $([IO.Path]::GetFileName($Path)): $($_.Exception.Message)"; return $null }
}
function Get-AssetImage([string]$Name) {
    $path = Join-Path $script:AssetsDir $Name
    if ($Name -like '*.ico' -and (Test-Path -LiteralPath $path)) { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    return (Get-ImageFromFile $path)
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1TB) { return '{0:N2} TB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N0} MB' -f ($Bytes / 1MB) }
    return '{0:N0} KB' -f [math]::Max(1, [math]::Ceiling($Bytes / 1KB))
}

function Format-Length([double]$Seconds) {
    <# A length for people: 1h 05m, 3m 07s, 9s. #>
    if ($Seconds -le 0) { return '0s' }
    $t = [TimeSpan]::FromSeconds([math]::Round($Seconds))
    if ($t.TotalHours -ge 1) { return '{0}h {1:00}m' -f [int][math]::Floor($t.TotalHours), $t.Minutes }
    if ($t.TotalMinutes -ge 1) { return '{0}m {1:00}s' -f $t.Minutes, $t.Seconds }
    return '{0}s' -f $t.Seconds
}

function Format-Clock([double]$Seconds) {
    <# A time in the video, to a tenth of a second: 0:01:23.4 #>
    if ($Seconds -lt 0) { $Seconds = 0 }
    $tenths = [long][math]::Floor($Seconds * 10 + 0.0001)
    $h = [math]::Floor($tenths / 36000); $m = [math]::Floor(($tenths % 36000) / 600); $s = ($tenths % 600) / 10.0
    return ('{0}:{1:00}:{2:00.0}' -f [int]$h, [int]$m, $s).Replace(',', '.')
}

function ConvertFrom-TimeText([string]$Text) {
    <# "1:23:45.6", "23:45", "90" or "90.5" as seconds, or $null when it isn't a time. #>
    $t = "$Text".Trim().Replace(',', '.')
    if (-not $t) { return $null }
    $n = 0.0
    if ($t -match '^\d+(\.\d+)?$') { if ([double]::TryParse($t, 'Float', $script:Inv, [ref]$n)) { return $n } }
    if ($t -match '^(\d+):([0-5]?\d)(\.\d+)?$') {
        return [double]$Matches[1] * 60 + [double]$Matches[2] + $(if ($Matches[3]) { [double]::Parse('0' + $Matches[3], $script:Inv) } else { 0 })
    }
    if ($t -match '^(\d+):([0-5]?\d):([0-5]?\d)(\.\d+)?$') {
        return [double]$Matches[1] * 3600 + [double]$Matches[2] * 60 + [double]$Matches[3] + $(if ($Matches[4]) { [double]::Parse('0' + $Matches[4], $script:Inv) } else { 0 })
    }
    return $null
}

function Format-Num([double]$Value) { return $Value.ToString('0.###', $script:Inv) }

function Join-Args([string[]]$List) {
    <# One command line, each argument quoted when it needs to be. #>
    return (@($List | ForEach-Object {
        if ($_ -eq '' -or $_ -match '[\s"]') { '"' + (($_ -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"' } else { $_ }
    }) -join ' ')
}

function Get-NaturalKey([string]$Name) {
    <# Sorts "Part 2" before "Part 10". #>
    return [regex]::Replace($Name.ToLowerInvariant(), '\d+', { param($m) $m.Value.PadLeft(10, '0') })
}

function Send-ToRecycleBin([string]$Path) {
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
}

# ---------------------------------------------------------------------------
#  Settings: settings.json in the data folder
# ---------------------------------------------------------------------------
function Get-AppSetting {
    $s = [ordered]@{ Look = 'System'; FFmpeg = ''; LastFolder = ''; Exact = $false; Every = '10'; Parts = '2'; Window = ''; Page = 'Join' }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                if ($p.Name -eq 'Exact') { $s[$p.Name] = [bool]$p.Value } else { $s[$p.Name] = [string]$p.Value }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { [pscustomobject]$script:Settings | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or Follow Windows (used from the next start). Forest green.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no theme setting in the registry: use the light look
        }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#141915'; Card = '#1C221E'; Line = '#334036'; ScrollThumb = '#334036'; Ink = '#E6EEE7'; Soft = '#9DAAA0'; Accent = '#3D8B41'; AccentInk = '#FFFFFF'; Link = '#7CC47F'
       Field = '#121613'; Hover = '#253029'; Select = '#24442B'; Good = '#5CC878'; Warn = '#E3A84A'; Bad = '#F07178'; Shade = '#000000' }
} else {
    @{ Page = '#F3F6F3'; Card = '#FFFFFF'; Line = '#D8E1D9'; ScrollThumb = '#7D917F'; Ink = '#1E2620'; Soft = '#5D6A60'; Accent = '#2E7D32'; AccentInk = '#FFFFFF'; Link = '#2E7D32'
       Field = '#FFFFFF'; Hover = '#EDF5EE'; Select = '#D5EAD6'; Good = '#1E7D3A'; Warn = '#9A5B00'; Bad = '#B3261E'; Shade = '#1A1F1B' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('VjDwm' -as [type])) { Add-Type -Namespace '' -Name 'VjDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][VjDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

function Get-Named($Window, [string]$Xaml) {
    <# Every x:Name in the XAML that the window has, as a hashtable. #>
    $h = @{}
    foreach ($m in [regex]::Matches($Xaml, 'x:Name="(\w+)"')) { $n = $m.Groups[1].Value; $el = $Window.FindName($n); if ($el) { $h[$n] = $el } }
    return $h
}

function Set-Zoom($Window, [switch]$Height) {
    <# Dialogs drawn as large as the main window on a big screen. #>
    if ($script:Zoom -le 1.01) { return }
    $Window.Content.LayoutTransform = New-Object Windows.Media.ScaleTransform $script:Zoom, $script:Zoom
    if (-not [double]::IsNaN($Window.Width)) { $Window.Width *= $script:Zoom }
    if ($Height -and -not [double]::IsNaN($Window.Height)) { $Window.Height = [math]::Min($Window.Height * $script:Zoom, [Windows.SystemParameters]::WorkArea.Height * 0.9) }
}

# Shared styles: rounded buttons (normal, small and accent), the Home Launcher's slim scroll bars,
# text boxes, tick boxes, drop-down lists, list rows, the pill buttons for the pages, and sliders.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="6,0,0,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Height" Value="32"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,10,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Grid Background="Transparent">
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Top" Margin="0,1,0,0">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Grid.Column="1" Margin="10,0,0,0" VerticalAlignment="Center">
            <ContentPresenter.Resources><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style></ContentPresenter.Resources>
          </ContentPresenter>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Pill" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="B" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="17" Padding="18,7"><ContentPresenter VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter Property="Foreground" Value="{AccentInk}"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlFill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Height="4" CornerRadius="2" Background="{Accent}"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Ellipse x:Name="E" Width="16" Height="16" Fill="{Accent}" Stroke="{Card}" StrokeThickness="2"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="E" Property="Width" Value="18"/><Setter TargetName="E" Property="Height" Value="18"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="IsMoveToPointEnabled" Value="True"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
        <Grid Height="22" Background="Transparent">
          <Border Height="4" CornerRadius="2" Background="{Line}" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
            <Track.Thumb><Thumb Style="{StaticResource SlThumb}"/></Track.Thumb>
            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
          </Track>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="16"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,2"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,14,0,4"/>
    </Style>
    <Style x:Key="Hint" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="FontSize" Value="13"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="LineHeight" Value="19"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/></ScrollViewer>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="80" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="80" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    Set-Zoom $w
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="460">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutFfmpeg" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,6,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Link}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    Set-Zoom $w
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Video-Joiner-and-Splitter.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutFfmpeg').Text       = if ($script:FFmpeg) { "FFmpeg: $script:FFmpeg" } else { 'FFmpeg: not found yet' }
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

#region ENGINE
# ---------------------------------------------------------------------------
#  Background work in C#: ffprobe (and a thumbnail) on three files at a time,
#  and one ffmpeg run with its progress, so the window never freezes.
# ---------------------------------------------------------------------------
if (-not ('VjRun' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

// One clip in the Join list. The properties the list shows tell it when they change.
public class VjItem : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    void N(string n) { var h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }
    string number = "", details = "", note = ""; object thumb;
    public string Path { get; set; }
    public string Name { get; set; }
    public string Number { get { return number; } set { number = value; N("Number"); } }
    public string Details { get { return details; } set { details = value; N("Details"); } }
    public string Note { get { return note; } set { note = value ?? ""; N("Note"); N("NoteShown"); } }
    public string NoteShown { get { return note.Length > 0 ? "Visible" : "Collapsed"; } }
    public object Thumb { get { return thumb; } set { thumb = value; N("Thumb"); } }
    public object Info;                     // what ffprobe found (a PowerShell hashtable)
}

// ffprobe on many files, three at a time, each with a small picture from 10% of the way in.
// Results (path, JSON, error, picture file) wait in Results for the window to collect.
public static class VjProbe {
    public static ConcurrentQueue<string[]> Results = new ConcurrentQueue<string[]>();
    static int busy;
    public static int Busy { get { return busy; } }
    public static volatile bool Cancel;

    public static string Run(string exe, string args, int waitMs, out string err) {
        var psi = new ProcessStartInfo(exe, args);
        psi.UseShellExecute = false; psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
        psi.StandardOutputEncoding = Encoding.UTF8; psi.StandardErrorEncoding = Encoding.UTF8;
        using (var p = Process.Start(psi)) {
            var e = p.StandardError.ReadToEndAsync();
            string o = p.StandardOutput.ReadToEnd();
            if (!p.WaitForExit(waitMs)) { try { p.Kill(); } catch (Exception) { /* best effort: it may have ended already */ } err = "timed out"; return ""; }
            err = e.Result.Trim();
            return o;
        }
    }

    public static double Duration(string json) {
        double best = 0;
        foreach (Match m in Regex.Matches(json, "\"duration\"\\s*:\\s*\"([0-9.]+)\"")) {
            double d;
            if (double.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out d) && d > best) best = d;
        }
        return best;
    }

    public static void Start(string ffprobe, string ffmpeg, string[] files, string thumbDir) {
        Interlocked.Increment(ref busy);
        Cancel = false;
        Task.Factory.StartNew(() => {
            try {
                var opt = new ParallelOptions(); opt.MaxDegreeOfParallelism = 3;
                Parallel.ForEach(files, opt, f => {
                    if (Cancel) return;
                    string json = "", err = "", thumb = "";
                    try {
                        json = Run(ffprobe, "-v error -print_format json -show_format -show_streams \"" + f + "\"", 90000, out err);
                        if (json.Contains("\"codec_type\": \"video\"") && !string.IsNullOrEmpty(ffmpeg) && !Cancel) {
                            double d = Duration(json);
                            double at = d > 0 ? Math.Min(d * 0.1, 30) : 0;
                            string o = System.IO.Path.Combine(thumbDir, Guid.NewGuid().ToString("N") + ".jpg");
                            string e2;
                            Run(ffmpeg, "-hide_banner -loglevel error -nostdin -ss " + at.ToString("0.###", CultureInfo.InvariantCulture) + " -i \"" + f + "\" -frames:v 1 -vf scale=256:-2 -q:v 4 -y \"" + o + "\"", 60000, out e2);
                            if (File.Exists(o)) thumb = o;
                        }
                    } catch (Exception ex) { err = ex.Message; }
                    Results.Enqueue(new string[] { f, json, err, thumb });
                });
            } finally { Interlocked.Decrement(ref busy); }
        });
    }
}

// One ffmpeg run, with how far it has got (from -progress pipe:1), and stop.
public class VjRun {
    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);
    Process p;
    readonly LinkedList<string> tail = new LinkedList<string>();
    public double OutSeconds;      // how much of the video is done (seconds of video)
    public volatile bool Done;
    public int ExitCode = -1;
    public string Tail { get { lock (tail) { return string.Join("\n", tail); } } }

    // Keeps the PC awake while working (the screen may still turn off).
    public static void KeepAwake(bool on) { SetThreadExecutionState(on ? 0x80000001u : 0x80000000u); }

    public void Start(string exe, string args) {
        var psi = new ProcessStartInfo(exe, args);
        psi.UseShellExecute = false; psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true; psi.RedirectStandardError = true; psi.RedirectStandardInput = true;
        psi.StandardOutputEncoding = Encoding.UTF8; psi.StandardErrorEncoding = Encoding.UTF8;
        p = new Process(); p.StartInfo = psi;
        p.OutputDataReceived += (s, e) => { if (e.Data != null) Line(e.Data); };
        p.ErrorDataReceived += (s, e) => { if (e.Data != null && e.Data.Trim().Length > 0) lock (tail) { tail.AddLast(e.Data.Trim()); if (tail.Count > 40) tail.RemoveFirst(); } };
        p.Start();
        try { p.PriorityClass = ProcessPriorityClass.BelowNormal; } catch (Exception) { /* best effort: the lower priority is only a nicety */ }
        p.BeginOutputReadLine(); p.BeginErrorReadLine();
        var t = new Thread(() => { try { p.WaitForExit(); ExitCode = p.ExitCode; } catch (Exception) { ExitCode = -2; } Done = true; });
        t.IsBackground = true; t.Start();
    }

    void Line(string s) {
        if (s.StartsWith("out_time_us=") || s.StartsWith("out_time_ms=")) {
            long us;
            if (long.TryParse(s.Substring(12), NumberStyles.Integer, CultureInfo.InvariantCulture, out us) && us > 0) OutSeconds = us / 1000000.0;
        }
    }

    public void Stop() { try { if (p != null && !Done) p.Kill(); } catch (Exception) { /* best effort: it may have ended already */ } }
}
'@
}
#endregion ENGINE

#region FFMPEG
# ---------------------------------------------------------------------------
#  Finding FFmpeg: the one chosen in Settings, else beside the app, else on the
#  PATH, else where winget, scoop or Chocolatey put it. ffprobe from the same folder.
# ---------------------------------------------------------------------------
$script:VideoExt = @('.mkv', '.mp4', '.m4v', '.avi', '.mov', '.wmv', '.ts', '.m2ts', '.mts', '.webm', '.mpg', '.mpeg', '.vob', '.flv', '.3gp', '.asf', '.m2t', '.f4v', '.ogv')

function Find-FFmpeg {
    $set = [string]$script:Settings.FFmpeg
    if ($set) {
        if (Test-Path -LiteralPath $set -PathType Container) { $set = Join-Path $set 'ffmpeg.exe' }
        if (Test-Path -LiteralPath $set -PathType Leaf) { return $set }
    }
    foreach ($p in @((Join-Path $script:ProgramDir 'ffmpeg.exe'), (Join-Path $script:ProgramDir 'ffmpeg\bin\ffmpeg.exe'), (Join-Path $script:ProgramDir 'bin\ffmpeg.exe'))) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    $c = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($p in @("$env:LOCALAPPDATA\Microsoft\WinGet\Links\ffmpeg.exe", "$env:ProgramFiles\ffmpeg\bin\ffmpeg.exe", "$env:USERPROFILE\scoop\shims\ffmpeg.exe", "$env:ProgramData\chocolatey\bin\ffmpeg.exe")) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    $wg = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path -LiteralPath $wg) {
        $hit = Get-ChildItem -LiteralPath $wg -Directory -Filter '*FFmpeg*' -ErrorAction SilentlyContinue | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Filter 'ffmpeg.exe' -Recurse -ErrorAction SilentlyContinue } | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

function Initialize-FFmpeg {
    <# Finds ffmpeg and ffprobe, and whether this FFmpeg has x264 and x265. #>
    $script:FFmpeg = Find-FFmpeg
    $script:FFprobe = $null
    $script:Can = @{ X264 = $false; X265 = $false }
    if (-not $script:FFmpeg) { return $false }
    $probe = Join-Path (Split-Path -Parent $script:FFmpeg) 'ffprobe.exe'
    if (-not (Test-Path -LiteralPath $probe)) { $c = Get-Command ffprobe.exe -ErrorAction SilentlyContinue | Select-Object -First 1; if ($c) { $probe = $c.Source } else { $probe = $null } }
    $script:FFprobe = $probe
    if (-not $probe) { return $false }
    try {
        $err = ''
        $enc = [VjProbe]::Run($script:FFmpeg, '-hide_banner -encoders', 20000, [ref]$err)
        $script:Can.X264 = $enc -match '\blibx264\b'
        $script:Can.X265 = $enc -match '\blibx265\b'
    } catch { Write-AppLog "Couldn't ask FFmpeg what it can do: $($_.Exception.Message)" }
    Write-AppLog "FFmpeg $script:FFmpeg (x264 $($script:Can.X264), x265 $($script:Can.X265))"
    return $true
}
#endregion FFMPEG

#region PROBE
# ---------------------------------------------------------------------------
#  What ffprobe says about a video, as a hashtable
# ---------------------------------------------------------------------------
function Get-Fps([string]$Rate) {
    if ($Rate -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -gt 0) { return [math]::Round([double]$Matches[1] / [double]$Matches[2], 3) }
    $n = 0.0; if ([double]::TryParse($Rate, 'Float', $script:Inv, [ref]$n)) { return $n }
    return 0
}

function Get-CodecLabel([string]$Codec) {
    switch ($Codec) {
        'h264' { 'H.264' } 'hevc' { 'HEVC' } 'av1' { 'AV1' } 'vp9' { 'VP9' } 'vp8' { 'VP8' } 'mpeg4' { 'MPEG-4' } 'mpeg2video' { 'MPEG-2' }
        'aac' { 'AAC' } 'mp3' { 'MP3' } 'ac3' { 'Dolby Digital' } 'eac3' { 'Dolby Digital Plus' } 'dts' { 'DTS' } 'opus' { 'Opus' } 'flac' { 'FLAC' } 'vorbis' { 'Vorbis' }
        default { if ($Codec -like 'pcm_*') { 'PCM' } elseif ($Codec) { $Codec.ToUpperInvariant() } else { '?' } }
    }
}

function Get-ChannelLabel([int]$Ch) {
    switch ($Ch) { 1 { 'mono' } 2 { 'stereo' } 6 { '5.1' } 8 { '7.1' } default { "$Ch channels" } }
}

function ConvertFrom-Probe([string]$Path, [string]$Json) {
    <# The first picture (not a cover picture) and first sound track, the length and the file type. #>
    try { $j = $Json | ConvertFrom-Json } catch { Write-AppLog "FFprobe's answer for $([IO.Path]::GetFileName($Path)) couldn't be read: $($_.Exception.Message)"; return $null }
    $v = @($j.streams | Where-Object { $_.codec_type -eq 'video' -and -not ($_.disposition -and $_.disposition.attached_pic -eq 1) }) | Select-Object -First 1
    if (-not $v) { return $null }
    $a = @($j.streams | Where-Object { $_.codec_type -eq 'audio' }) | Select-Object -First 1
    $secs = 0.0
    [void][double]::TryParse([string]$j.format.duration, 'Float', $script:Inv, [ref]$secs)
    if ($secs -le 0) { $vs = 0.0; if ([double]::TryParse([string]$v.duration, 'Float', $script:Inv, [ref]$vs)) { $secs = $vs } }
    $fps = Get-Fps ([string]$v.avg_frame_rate)
    if ($fps -le 0 -or $fps -gt 240) { $fps = Get-Fps ([string]$v.r_frame_rate) }
    $info = @{
        Path = $Path; Ext = [IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant(); Seconds = $secs
        VIndex = [int]$v.index; VCodec = [string]$v.codec_name; Width = [int]$v.width; Height = [int]$v.height; Fps = $fps; Pix = [string]$v.pix_fmt
        HasAudio = [bool]$a; AIndex = -1; ACodec = ''; Rate = 0; Ch = 0
        Subs = @($j.streams | Where-Object { $_.codec_type -eq 'subtitle' }).Count
        Size = 0
    }
    if ($a) { $info.AIndex = [int]$a.index; $info.ACodec = [string]$a.codec_name; $info.Rate = [int]$a.sample_rate; $info.Ch = [int]$a.channels }
    try { $info.Size = (Get-Item -LiteralPath $Path).Length } catch { $info.Size = 0 }
    return $info
}

function Get-InfoLine($i) {
    <# 1920x1080 · 25 fps · H.264 · AAC stereo · 3m 05s #>
    $parts = @("$($i.Width)x$($i.Height)", "$(Format-Num $i.Fps) fps", (Get-CodecLabel $i.VCodec))
    if ($i.HasAudio) { $parts += "$(Get-CodecLabel $i.ACodec) $(Get-ChannelLabel $i.Ch)" } else { $parts += 'no sound' }
    $parts += Format-Length $i.Seconds
    return ($parts -join "  $script:Dot  ")
}
#endregion PROBE

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Video Joiner and Splitter joins video clips into one video, or splits one video into parts. It uses FFmpeg, which is free. Your own videos are never changed or deleted, and nothing is replaced without asking you first.
## What it needs
FFmpeg (ffmpeg.exe and ffprobe.exe). It's found by itself when it's beside the app, on the PATH, or installed with winget, scoop or Chocolatey.
- If it isn't found, the box at the top offers Install FFmpeg (it runs winget install Gyan.FFmpeg in a window), Choose ffmpeg.exe... and Look again.
- Settings can point to it too.

=== Join videos
## Joining clips
1. Add the clips: Add videos..., Add folder... (the videos in that folder, in name order, so Part 2 comes before Part 10), or drop them onto the window.
2. Put them in order with Move up and Move down (or Sort by name). Remove takes a clip off the list and Clear list empties it; nothing on the disk is touched. Double-click a clip to play it.
3. Each clip shows a picture from it, its name, its size (resolution), frame rate, picture and sound format, and its length. The total length is shown above the list.
4. Save as is where the joined video goes: to begin with, beside the first clip, named after it with (joined). Type another name or use Browse...; Clear empties the box, and left empty that first name is used.
5. Press Join videos. When it's done, Play it plays the joined video in your usual video player, and Open folder shows it in File Explorer.
## When the clips match
When every clip has the same picture and sound (picture format, size, frame rate and sound format), they're joined as they are: nothing is converted, it takes seconds and nothing is lost.
## When they don't
The clips that differ are marked, with what's different about each one. Match the others to picks the clip whose size, frame rate and sound the joined video should have (the first, to begin with). Everything is then converted to match it in one go, so the joined video plays smoothly all the way through. That takes a while (roughly as long as the video for HD). Clips with no sound get silence, so the sound stays in step.

=== Split a video
## Splitting
1. Choose video... (or drop a video onto the window). It's shown with Play/Pause and a slider; drag the slider or click on it to move through the video. Back 5s and On 5s step through it. If Windows can't play it, a still picture is shown wherever you move the slider instead.
2. Add the cuts. Add cut here cuts at the slider. Or type a time (1:23:45, 23:45 or seconds) and press Add cut (or Enter). Or Split every so many minutes, or Into so many equal parts, then Make cuts (this replaces the cuts you have).
3. The Parts list shows each part with where it starts and ends and how long it is. Click one to see its start. Leave out stops a part being saved (handy for cutting out adverts) and Put back saves it again. Merge with next takes away the cut at its end. Clear cuts starts again.
4. Save the parts in: a folder you choose, or (left empty) beside the video. The parts are named after the video: Holiday part 1.mp4, Holiday part 2.mp4 and so on.
5. Press Split video. When it's done, Open folder shows the parts in File Explorer.
## Quick or exact
- A quick split copies the video as it is, so it takes seconds and nothing is lost. But a video can only start on a key frame (a full picture, often every few seconds), so each cut moves to the nearest key frame before it, and a part may start a second or two early.
- Tick Exact cuts (slower, re-encodes) to cut at the very frame. The picture is converted (as H.264, or HEVC for HEVC videos), so it takes a while. Exact parts are saved as MP4, or MKV for MKV videos.

=== More
## While it works
The bar at the bottom shows how far it has got. Cancel stops it and deletes the part-made file (parts already finished are kept). While it works the PC isn't allowed to go to sleep.
## Nothing is replaced without asking
If the joined video or a part already exists, you're asked first. If you say yes, the old file goes to the Recycle Bin (you can get it back from there) once the new one is made.
## Settings
- Where FFmpeg is (leave it empty to find it by itself).
- The look: Light, Dark or Follow Windows (used from the next start).
The window remembers its size and place. Everything is kept in %APPDATA%\Video Joiner and Splitter.
## Keys
- F1: Help.
- On the Split page, Space plays and pauses.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    Set-Zoom $w -Height
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Settings: where FFmpeg is, and the look
# ---------------------------------------------------------------------------
function Show-Settings {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="620" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock Text="Settings" Style="{StaticResource Head}"/>
    <TextBlock Text="FFmpeg (ffmpeg.exe, or the folder it's in)" Style="{StaticResource Label}"/>
    <DockPanel>
      <Button x:Name="StBrowse" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}"/>
      <Button x:Name="StClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" ToolTip="Empty the box (FFmpeg is then found by itself)"/>
      <Grid>
        <TextBox x:Name="StFfmpeg"/>
        <TextBlock x:Name="StFfHint" Text="Found by itself (beside the app, on the PATH, or from winget)" Foreground="{Soft}" Margin="10,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
      </Grid>
    </DockPanel>
    <TextBlock x:Name="StFfNow" Style="{StaticResource Hint}" Margin="0,6,0,0"/>
    <TextBlock Text="Look (used the next time the app starts)" Style="{StaticResource Label}"/>
    <WrapPanel>
      <RadioButton x:Name="StLight" Style="{StaticResource Pill}" GroupName="Look" Content="Light"/>
      <RadioButton x:Name="StDark" Style="{StaticResource Pill}" GroupName="Look" Content="Dark"/>
      <RadioButton x:Name="StSystem" Style="{StaticResource Pill}" GroupName="Look" Content="Follow Windows"/>
    </WrapPanel>
    <TextBlock x:Name="StData" Style="{StaticResource Hint}" Margin="0,16,0,0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="StSave" Content="Save" Style="{StaticResource Accent}" MinWidth="80"/>
        <Button x:Name="StClose" Content="Close" MinWidth="80" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Good}"/>
    </DockPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $script:Window
    Set-Zoom $w
    $w.Title = "$script:AppName Settings"
    $f = Get-Named $w $x
    $script:StForm = $f
    $f.StFfmpeg.Text = [string]$script:Settings.FFmpeg
    $showFf = {
        $t = $script:StForm.StFfmpeg.Text
        $script:StForm.StFfHint.Visibility = if ($t) { 'Collapsed' } else { 'Visible' }
        $script:StForm.StClear.IsEnabled = [bool]$t
    }
    & $showFf
    $f.StFfNow.Text = if ($script:FFmpeg) { "In use now: $script:FFmpeg" } else { 'FFmpeg isn''t found yet.' }
    switch ($script:Settings.Look) { 'Light' { $f.StLight.IsChecked = $true } 'Dark' { $f.StDark.IsChecked = $true } default { $f.StSystem.IsChecked = $true } }
    $f.StData.Text = "Settings and data: $script:DataDir"
    $f.StFfmpeg.Add_TextChanged({ $script:StForm.StMessage.Text = ''; & $showFf })
    $f.StClear.Add_Click({ $script:StForm.StFfmpeg.Clear(); [void]$script:StForm.StFfmpeg.Focus() })
    $f.StBrowse.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Find ffmpeg.exe (ffprobe.exe must be in the same folder)'
        $dlg.Filter = 'ffmpeg.exe|ffmpeg.exe|Programs (*.exe)|*.exe'
        if ($dlg.ShowDialog([Windows.Window]::GetWindow($this))) { $script:StForm.StFfmpeg.Text = $dlg.FileName }
    })
    $f.StSave.Add_Click({ Invoke-Safely {
        $sf = $script:StForm
        $p = $sf.StFfmpeg.Text.Trim().Trim('"')
        if ($p) {
            $exe = if (Test-Path -LiteralPath $p -PathType Container) { Join-Path $p 'ffmpeg.exe' } else { $p }
            if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { $sf.StMessage.Foreground = Get-Brush 'Bad'; $sf.StMessage.Text = "ffmpeg.exe isn't there."; return }
        }
        $script:Settings.FFmpeg = $p
        $script:Settings.Look = if ($sf.StLight.IsChecked) { 'Light' } elseif ($sf.StDark.IsChecked) { 'Dark' } else { 'System' }
        Save-AppSetting
        Reset-FFmpeg
        $sf.StFfNow.Text = if ($script:FFmpeg) { "In use now: $script:FFmpeg" } else { 'FFmpeg isn''t found yet.' }
        $sf.StMessage.Foreground = Get-Brush 'Good'; $sf.StMessage.Text = 'Saved.'
    } })
    $f.StClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1280" Height="820" MinWidth="1060" MinHeight="660" WindowStartupLocation="CenterScreen" AllowDrop="True"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.TaskbarItemInfo><TaskbarItemInfo/></Window.TaskbarItemInfo>
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,12" MinHeight="64">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <StackPanel x:Name="PanelWork" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed" Margin="0,0,20,0">
            <ProgressBar x:Name="Progress" Width="240" Height="8" Foreground="{Accent}" Background="{Line}" BorderThickness="0" Maximum="100" VerticalAlignment="Center"/>
            <TextBlock x:Name="TxtPct" Width="48" TextAlignment="Right" FontWeight="SemiBold" VerticalAlignment="Center" Margin="0,0,12,0"/>
            <Button x:Name="BtnCancel" Content="Cancel" MinWidth="80" Margin="0"/>
          </StackPanel>
          <Button x:Name="BtnSettings" Content="Settings"/>
          <Button x:Name="BtnHelp" Content="Help"/>
          <Button x:Name="BtnAbout" Content="About" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" LineHeight="20" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>

    <DockPanel DockPanel.Dock="Top" Margin="18,16,18,0">
      <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <RadioButton x:Name="PillJoin" Style="{StaticResource Pill}" GroupName="Page" Content="Join videos" FontWeight="SemiBold"/>
        <RadioButton x:Name="PillSplit" Style="{StaticResource Pill}" GroupName="Page" Content="Split a video" FontWeight="SemiBold"/>
      </StackPanel>
      <TextBlock x:Name="TxtPageNote" Foreground="{Soft}" VerticalAlignment="Center" Margin="10,0,0,0" TextTrimming="CharacterEllipsis"/>
    </DockPanel>

    <Border x:Name="PanelNoFfmpeg" DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Warn}" BorderThickness="1" CornerRadius="8" Padding="14,10" Margin="18,12,18,0" Visibility="Collapsed">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnInstall" Content="Install FFmpeg" Style="{StaticResource Accent}"/>
          <Button x:Name="BtnFindFfmpeg" Content="Choose ffmpeg.exe..."/>
          <Button x:Name="BtnLookAgain" Content="Look again" Margin="0"/>
        </StackPanel>
        <TextBlock TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,14,0" Text="FFmpeg isn't installed (or wasn't found). It's free, and this app needs it to read, join and split videos. Install FFmpeg runs winget install Gyan.FFmpeg in a window; when it's finished, press Look again."/>
      </DockPanel>
    </Border>

    <Grid Margin="18,14,18,14">
      <!-- JOIN -->
      <Grid x:Name="PageJoin">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="400"/></Grid.ColumnDefinitions>
        <DockPanel>
          <DockPanel DockPanel.Dock="Top">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <Button x:Name="BtnAddFiles" Content="Add videos..."/>
              <Button x:Name="BtnAddFolder" Content="Add folder..." Margin="0"/>
            </StackPanel>
            <StackPanel VerticalAlignment="Center">
              <TextBlock Text="Videos to join" FontSize="20" FontWeight="SemiBold"/>
              <TextBlock x:Name="TxtJoinSummary" Foreground="{Soft}" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
            </StackPanel>
          </DockPanel>
          <WrapPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
            <Button x:Name="BtnUp" Content="Move up" IsEnabled="False"/>
            <Button x:Name="BtnDown" Content="Move down" IsEnabled="False"/>
            <Button x:Name="BtnSort" Content="Sort by name" IsEnabled="False"/>
            <Button x:Name="BtnRemove" Content="Remove" IsEnabled="False"/>
            <Button x:Name="BtnClearList" Content="Clear list" IsEnabled="False"/>
          </WrapPanel>
          <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="6" Margin="0,12,0,0">
            <Grid>
              <StackPanel x:Name="PanelJoinEmpty" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="40">
                <TextBlock Text="&#xE8B3;" FontFamily="Segoe MDL2 Assets" FontSize="40" Foreground="{Soft}" HorizontalAlignment="Center"/>
                <TextBlock Foreground="{Soft}" FontSize="15" TextWrapping="Wrap" TextAlignment="Center" Margin="0,12,0,0" Text="Drop the clips to join here, or use Add videos... and Add folder..."/>
              </StackPanel>
              <ListBox x:Name="LstJoin" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled" SelectionMode="Extended">
                <ListBox.ItemTemplate><DataTemplate>
                  <DockPanel>
                    <TextBlock Text="{Binding Number}" Width="34" FontSize="16" FontWeight="SemiBold" Foreground="{Soft}" VerticalAlignment="Center"/>
                    <Border Width="128" Height="72" Background="{Shade}" CornerRadius="4" Margin="0,0,14,0" ClipToBounds="True">
                      <Image Source="{Binding Thumb}" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                      <TextBlock Text="{Binding Details}" Foreground="{Soft}" FontSize="13" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                      <TextBlock Text="{Binding Note}" Visibility="{Binding NoteShown}" Foreground="{Warn}" FontSize="13" Margin="0,3,0,0" TextWrapping="Wrap"/>
                    </StackPanel>
                  </DockPanel>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
            </Grid>
          </Border>
        </DockPanel>

        <Border Grid.Column="1" Margin="14,0,0,0" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8">
          <ScrollViewer VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="18,16,18,18">
              <TextBlock Text="How they'll be joined" Style="{StaticResource Head}"/>
              <TextBlock x:Name="TxtHow" TextWrapping="Wrap" LineHeight="20" Margin="0,6,0,0"/>
              <StackPanel x:Name="PanelRef" Visibility="Collapsed">
                <TextBlock Text="Match the others to" Style="{StaticResource Label}"/>
                <ComboBox x:Name="CmbRef" Margin="0"/>
              </StackPanel>
              <Border Height="1" Background="{Line}" Margin="0,18,0,0"/>
              <TextBlock Text="Save as" Style="{StaticResource Label}"/>
              <DockPanel>
                <Button x:Name="BtnSaveBrowse" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}"/>
                <Button x:Name="BtnSaveClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" ToolTip="Empty the box (left empty, the name made from the first clip is used)"/>
                <TextBox x:Name="TxtSaveAs"/>
              </DockPanel>
              <TextBlock x:Name="TxtSaveNote" Style="{StaticResource Hint}" Margin="0,6,0,0"/>
              <Button x:Name="BtnJoin" Content="Join videos" Style="{StaticResource Accent}" HorizontalAlignment="Stretch" Padding="14,10" Margin="0,18,0,0" IsEnabled="False"/>
              <StackPanel x:Name="PanelJoinDone" Visibility="Collapsed" Margin="0,14,0,0">
                <TextBlock x:Name="TxtJoinDone" TextWrapping="Wrap" LineHeight="20"/>
                <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
                  <Button x:Name="BtnJoinPlay" Content="Play it" Style="{StaticResource Small}" Margin="0,0,6,0"/>
                  <Button x:Name="BtnJoinFolder" Content="Open folder" Style="{StaticResource Small}" Margin="0"/>
                </StackPanel>
              </StackPanel>
            </StackPanel>
          </ScrollViewer>
        </Border>
      </Grid>

      <!-- SPLIT -->
      <Grid x:Name="PageSplit" Visibility="Collapsed">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="430"/></Grid.ColumnDefinitions>
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="0,0,6,0">
            <TextBlock Text="Video to split" FontSize="20" FontWeight="SemiBold"/>
            <DockPanel Margin="0,8,0,0">
              <Button x:Name="BtnChooseVideo" DockPanel.Dock="Right" Content="Choose video..." Style="{StaticResource Small}"/>
              <Button x:Name="BtnClearVideo" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Put this video away (nothing on the disk is touched)"/>
              <Grid>
                <TextBox x:Name="TxtSplitFile" IsReadOnly="True"/>
                <TextBlock x:Name="TxtSplitHint" Text="Choose a video, or drop one onto the window" Foreground="{Soft}" Margin="10,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
              </Grid>
            </DockPanel>
            <Border x:Name="PrvBox" Background="{Shade}" CornerRadius="6" Height="360" ClipToBounds="True" Margin="0,12,0,0">
              <Grid>
                <TextBlock x:Name="TxtNoVideo" Text="The video shows here" Foreground="#B8C2BA" HorizontalAlignment="Center" VerticalAlignment="Center" TextWrapping="Wrap" TextAlignment="Center" Margin="20"/>
                <MediaElement x:Name="MePlayer" LoadedBehavior="Manual" UnloadedBehavior="Stop" ScrubbingEnabled="True" Stretch="Uniform" Volume="0.8"/>
                <Image x:Name="ImgFrame" Stretch="Uniform" Visibility="Collapsed" RenderOptions.BitmapScalingMode="HighQuality"/>
              </Grid>
            </Border>
            <DockPanel Margin="0,10,0,0">
              <Button x:Name="BtnPlay" DockPanel.Dock="Left" Content="Play" MinWidth="80" IsEnabled="False"/>
              <Button x:Name="BtnBack" DockPanel.Dock="Left" Content="Back 5s" Style="{StaticResource Small}" Margin="0,0,6,0" IsEnabled="False"/>
              <Button x:Name="BtnOn" DockPanel.Dock="Left" Content="On 5s" Style="{StaticResource Small}" Margin="0,0,12,0" IsEnabled="False"/>
              <TextBlock x:Name="TxtPos" DockPanel.Dock="Right" Text="0:00:00.0 / 0:00:00.0" VerticalAlignment="Center" Margin="12,0,0,0" FontFamily="Consolas" FontSize="14"/>
              <Slider x:Name="SldPos" Minimum="0" Maximum="1" VerticalAlignment="Center" IsEnabled="False" ToolTip="Drag or click to move through the video"/>
            </DockPanel>
            <TextBlock x:Name="TxtSplitFacts" Style="{StaticResource Hint}" Margin="0,8,0,0"/>

            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="16,12" Margin="0,14,0,0">
              <StackPanel>
                <TextBlock Text="Add cuts" Style="{StaticResource Head}"/>
                <WrapPanel Margin="0,8,0,0">
                  <Button x:Name="BtnCutHere" Content="Add cut here" Style="{StaticResource Accent}" IsEnabled="False" Margin="0,0,18,6" ToolTip="Cut at the slider's place"/>
                  <TextBlock Text="or at" VerticalAlignment="Center" Margin="0,0,8,6"/>
                  <TextBox x:Name="TxtCutAt" Width="120" Margin="0,0,0,6" ToolTip="1:23:45.5, 23:45 or seconds"/>
                  <Button x:Name="BtnCutAtClear" Content="Clear" Style="{StaticResource Small}" IsEnabled="False" Margin="6,0,0,6"/>
                  <Button x:Name="BtnCutAt" Content="Add cut" Style="{StaticResource Small}" IsEnabled="False" Margin="6,0,0,6"/>
                </WrapPanel>
                <WrapPanel Margin="0,4,0,0">
                  <TextBlock Text="Split every" VerticalAlignment="Center" Margin="0,0,8,6"/>
                  <TextBox x:Name="TxtEvery" Width="64" Margin="0,0,0,6"/>
                  <Button x:Name="BtnEveryClear" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,6"/>
                  <TextBlock Text="minutes" VerticalAlignment="Center" Margin="8,0,0,6"/>
                  <Button x:Name="BtnEvery" Content="Make cuts" Style="{StaticResource Small}" IsEnabled="False" Margin="8,0,24,6"/>
                  <TextBlock Text="Into" VerticalAlignment="Center" Margin="0,0,8,6"/>
                  <TextBox x:Name="TxtParts" Width="64" Margin="0,0,0,6"/>
                  <Button x:Name="BtnPartsClear" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,6"/>
                  <TextBlock Text="equal parts" VerticalAlignment="Center" Margin="8,0,0,6"/>
                  <Button x:Name="BtnParts" Content="Make cuts" Style="{StaticResource Small}" IsEnabled="False" Margin="8,0,0,6"/>
                </WrapPanel>
              </StackPanel>
            </Border>
          </StackPanel>
        </ScrollViewer>

        <Border Grid.Column="1" Margin="14,0,0,0" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8">
          <DockPanel Margin="18,16,18,18">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Parts" Style="{StaticResource Head}"/>
              <TextBlock x:Name="TxtPartsSummary" Style="{StaticResource Hint}" Margin="0,2,0,8"/>
              <Grid Margin="10,0,10,4">
                <Grid.ColumnDefinitions><ColumnDefinition Width="54"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Text="Part" Foreground="{Soft}" FontSize="13"/>
                <TextBlock Grid.Column="1" Text="Start" Foreground="{Soft}" FontSize="13"/>
                <TextBlock Grid.Column="2" Text="End" Foreground="{Soft}" FontSize="13"/>
                <TextBlock Grid.Column="3" Text="Length" Foreground="{Soft}" FontSize="13"/>
              </Grid>
            </StackPanel>
            <StackPanel DockPanel.Dock="Bottom">
              <WrapPanel Margin="0,8,0,0">
                <Button x:Name="BtnLeaveOut" Content="Leave out" Style="{StaticResource Small}" Margin="0,0,6,6" IsEnabled="False" ToolTip="Don't save this part (or save it again)"/>
                <Button x:Name="BtnMerge" Content="Merge with next" Style="{StaticResource Small}" Margin="0,0,6,6" IsEnabled="False" ToolTip="Take away the cut at the end of this part"/>
                <Button x:Name="BtnClearCuts" Content="Clear cuts" Style="{StaticResource Small}" Margin="0,0,6,6" IsEnabled="False"/>
              </WrapPanel>
              <Border Height="1" Background="{Line}" Margin="0,8,0,0"/>
              <TextBlock Text="Save the parts in" Style="{StaticResource Label}"/>
              <DockPanel>
                <Button x:Name="BtnOutBrowse" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}"/>
                <Button x:Name="BtnOutClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Empty the box (the parts go beside the video)"/>
                <Grid>
                  <TextBox x:Name="TxtOutDir"/>
                  <TextBlock x:Name="TxtOutHint" Text="Beside the video" Foreground="{Soft}" Margin="10,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
                </Grid>
              </DockPanel>
              <TextBlock x:Name="TxtNaming" Style="{StaticResource Hint}" Margin="0,6,0,0"/>
              <CheckBox x:Name="ChkExact" Content="Exact cuts (slower, re-encodes)" Margin="0,14,0,0"/>
              <TextBlock x:Name="TxtExactNote" Style="{StaticResource Hint}" Margin="28,4,0,0"/>
              <Button x:Name="BtnSplit" Content="Split video" Style="{StaticResource Accent}" HorizontalAlignment="Stretch" Padding="14,10" Margin="0,16,0,0" IsEnabled="False"/>
              <StackPanel x:Name="PanelSplitDone" Visibility="Collapsed" Margin="0,12,0,0">
                <TextBlock x:Name="TxtSplitDone" TextWrapping="Wrap" LineHeight="20"/>
                <Button x:Name="BtnSplitFolder" Content="Open folder" Style="{StaticResource Small}" HorizontalAlignment="Left" Margin="0,8,0,0"/>
              </StackPanel>
            </StackPanel>
            <Border BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4">
              <Grid>
                <TextBlock x:Name="TxtNoParts" Text="Choose a video first." Foreground="{Soft}" TextWrapping="Wrap" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="20"/>
                <ListBox x:Name="LstParts" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                  <ListBox.ItemTemplate><DataTemplate>
                    <Grid Opacity="{Binding Fade}">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="54"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                      <TextBlock Text="{Binding Number}" FontWeight="SemiBold"/>
                      <TextBlock Grid.Column="1" Text="{Binding Start}" FontFamily="Consolas"/>
                      <TextBlock Grid.Column="2" Text="{Binding End}" FontFamily="Consolas"/>
                      <TextBlock Grid.Column="3" Text="{Binding Length}"/>
                    </Grid>
                  </DataTemplate></ListBox.ItemTemplate>
                </ListBox>
              </Grid>
            </Border>
          </DockPanel>
        </Border>
      </Grid>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

$script:Items = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:Zoom = 1.0
$script:Job = $null          # the join or split while it runs
$script:Split = $null        # the video on the Split page
$script:Cuts = New-Object 'System.Collections.Generic.List[double]'
$script:LeftOut = @{}        # parts left out, by their start time
$script:PartList = @()
$script:SaveAsAuto = ''      # the Save as name the app filled in (changed when the list changes, unless typed over)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch { Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; [void](Show-AppMessage "Something went wrong:`n$($_.Exception.Message)`n`nDetails are in $script:LogPath") }
}

function Show-Page([string]$Page) {
    $ui = $script:UI
    $join = $Page -ne 'Split'
    $ui.PageJoin.Visibility = if ($join) { 'Visible' } else { 'Collapsed' }
    $ui.PageSplit.Visibility = if ($join) { 'Collapsed' } else { 'Visible' }
    $ui.TxtPageNote.Text = if ($join) { 'Put clips in order and make them one video.' } else { 'Cut one video into parts.' }
    if ($join) { Stop-Playing }
    $script:Settings.Page = if ($join) { 'Join' } else { 'Split' }
}

function Test-Ready {
    if ($script:FFprobe) { return $true }
    [void](Show-AppMessage 'FFmpeg is needed first. Use the box at the top to install it or show where it is.')
    return $false
}

#region JOIN
# ---------------------------------------------------------------------------
#  Join: the list of clips, how they'll be joined, and the join itself
# ---------------------------------------------------------------------------
function Add-JoinPaths([string[]]$Paths) {
    if (-not (Test-Ready)) { return }
    if ($script:Job) { Set-Status 'Wait for the join or split to finish (or Cancel it) before changing the list.' 'Warn'; return }
    $files = New-Object 'System.Collections.Generic.List[string]'
    foreach ($p in $Paths) {
        if (Test-Path -LiteralPath $p -PathType Container) {
            Get-ChildItem -LiteralPath $p -File -ErrorAction SilentlyContinue | Where-Object { $script:VideoExt -contains $_.Extension.ToLowerInvariant() } |
                Sort-Object { Get-NaturalKey $_.Name } | ForEach-Object { $files.Add($_.FullName) }
        } elseif (Test-Path -LiteralPath $p -PathType Leaf) { $files.Add($p) }
    }
    $have = @{}; foreach ($it in $script:Items) { $have[$it.Path.ToLowerInvariant()] = $true }
    $new = @($files | Where-Object { -not $have.ContainsKey($_.ToLowerInvariant()) })
    if (-not $new.Count) { Set-Status $(if ($files.Count) { 'Those videos are on the list already.' } else { 'No videos there.' }) 'Warn'; return }
    foreach ($f in $new) {
        $it = New-Object VjItem
        $it.Path = $f; $it.Name = [IO.Path]::GetFileName($f); $it.Details = 'Reading...'
        $script:Items.Add($it)
    }
    $script:UI.PanelJoinDone.Visibility = 'Collapsed'
    [VjProbe]::Start($script:FFprobe, $script:FFmpeg, [string[]]$new, $script:ThumbDir)
    Set-Status "Reading $($new.Count) video$(if ($new.Count -ne 1) { 's' })..."
    Update-Join
}

function Receive-Probes {
    $r = $null; $got = 0; $bad = @()
    while ([VjProbe]::Results.TryDequeue([ref]$r)) {
        $got++
        $it = $script:Items | Where-Object { $_.Path -eq $r[0] } | Select-Object -First 1
        if (-not $it) { continue }
        $info = if ($r[1]) { ConvertFrom-Probe $r[0] $r[1] } else { $null }
        if (-not $info) {
            $bad += $it.Name
            Write-AppLog "Not a video (or can't be read): $($r[0]) $($r[2])"
            [void]$script:Items.Remove($it)
            continue
        }
        $it.Info = $info
        $it.Details = Get-InfoLine $info
        if ($r[3]) { $it.Thumb = Get-ImageFromFile $r[3] }
    }
    if ($got) {
        Update-Join
        if ($bad.Count) { Set-Status "Left out (not a video, or it can't be read): $($bad -join ', ')" 'Warn' }
        elseif ([VjProbe]::Busy -eq 0 -and -not ($script:Items | Where-Object { -not $_.Info })) { Set-Status 'Ready. Put the clips in order, then press Join videos.' }
    }
}

function Get-JoinRef {
    <# The clip the others are matched to (the one picked in "Match the others to", else the first). #>
    $ready = @($script:Items | Where-Object { $_.Info })
    if (-not $ready.Count) { return $null }
    $sel = $script:UI.CmbRef.SelectedItem
    if ($sel -and $sel.Tag) { $hit = $ready | Where-Object { $_.Path -eq [string]$sel.Tag } | Select-Object -First 1; if ($hit) { return $hit } }
    return $ready[0]
}

function Get-Differences($i, $r) {
    <# How a clip differs from the clip it's matched to, in words; empty when it's the same. #>
    $d = @()
    if ($i.VCodec -ne $r.VCodec) { $d += "$(Get-CodecLabel $i.VCodec) picture (not $(Get-CodecLabel $r.VCodec))" }
    if ($i.Width -ne $r.Width -or $i.Height -ne $r.Height) { $d += "$($i.Width)x$($i.Height) (not $($r.Width)x$($r.Height))" }
    if ([math]::Abs($i.Fps - $r.Fps) -gt 0.02) { $d += "$(Format-Num $i.Fps) fps (not $(Format-Num $r.Fps))" }
    if ($i.Pix -ne $r.Pix) { $d += "$($i.Pix) colour (not $($r.Pix))" }
    if ($i.HasAudio -ne $r.HasAudio) { $d += $(if ($i.HasAudio) { 'has sound (the other has none)' } else { 'no sound' }) }
    elseif ($i.HasAudio) {
        if ($i.ACodec -ne $r.ACodec) { $d += "$(Get-CodecLabel $i.ACodec) sound (not $(Get-CodecLabel $r.ACodec))" }
        if ($i.Rate -ne $r.Rate) { $d += "$(Format-Num ($i.Rate / 1000)) kHz sound (not $(Format-Num ($r.Rate / 1000)))" }
        if ($i.Ch -ne $r.Ch) { $d += "$(Get-ChannelLabel $i.Ch) (not $(Get-ChannelLabel $r.Ch))" }
    }
    return $d
}

function Get-DefaultSaveAs {
    $first = $script:Items | Select-Object -First 1
    if (-not $first) { return '' }
    $ext = [IO.Path]::GetExtension($first.Path)
    if (-not $script:JoinSame -and $ext.ToLowerInvariant() -notin '.mp4', '.mkv', '.mov', '.m4v') { $ext = '.mp4' }
    return (Join-Path (Split-Path -Parent $first.Path) ("$([IO.Path]::GetFileNameWithoutExtension($first.Path)) (joined)$ext"))
}

function Update-Join {
    <# Numbers, the summary, which clips differ, how they'll be joined, the Save as name and the buttons. #>
    $ui = $script:UI
    $n = $script:Items.Count
    $ready = @($script:Items | Where-Object { $_.Info })
    $k = 0; foreach ($it in $script:Items) { $k++; $it.Number = "$k" }
    $total = 0.0; foreach ($it in $ready) { $total += $it.Info.Seconds }
    $ui.PanelJoinEmpty.Visibility = if ($n) { 'Collapsed' } else { 'Visible' }
    $ui.TxtJoinSummary.Text = if (-not $n) { 'No clips yet' } else { "$n clip$(if ($n -ne 1) { 's' })  $script:Dot  $(Format-Length $total) in all$(if ($ready.Count -lt $n) { "  $script:Dot  reading $($n - $ready.Count)..." })" }

    # "Match the others to": one line per clip, keeping the one picked.
    $keep = if ($ui.CmbRef.SelectedItem) { [string]$ui.CmbRef.SelectedItem.Tag } else { '' }
    $script:Loading = $true
    $ui.CmbRef.Items.Clear()
    foreach ($it in $ready) {
        $ci = New-Object Windows.Controls.ComboBoxItem
        $ci.Content = "$($it.Number). $($it.Name)"; $ci.Tag = $it.Path
        [void]$ui.CmbRef.Items.Add($ci)
        if ($it.Path -eq $keep) { $ui.CmbRef.SelectedItem = $ci }
    }
    if (-not $ui.CmbRef.SelectedItem -and $ui.CmbRef.Items.Count) { $ui.CmbRef.SelectedIndex = 0 }
    $script:Loading = $false

    $ref = Get-JoinRef
    $differ = 0
    foreach ($it in $script:Items) {
        if (-not $it.Info -or -not $ref -or $it -eq $ref) { $it.Note = ''; continue }
        $d = @(Get-Differences $it.Info $ref.Info)
        if ($d.Count) { $differ++; $it.Note = 'Different: ' + ($d -join ', ') } else { $it.Note = '' }
    }
    $script:JoinSame = ($differ -eq 0)
    $ui.TxtHow.Foreground = Get-Brush 'Ink'
    if ($n -lt 2) {
        $ui.TxtHow.Text = 'Add two or more clips. When they all have the same picture and sound, they''re joined as they are, in seconds.'
        $ui.PanelRef.Visibility = 'Collapsed'
    } elseif ($ready.Count -lt $n) {
        $ui.TxtHow.Text = 'Reading the clips...'
    } elseif ($script:JoinSame) {
        $ui.TxtHow.Text = "All $n clips have the same picture and sound ($($ref.Info.Width)x$($ref.Info.Height), $(Format-Num $ref.Info.Fps) fps, $(Get-CodecLabel $ref.Info.VCodec)), so they're joined as they are: quick, and nothing is lost."
        $ui.TxtHow.Foreground = Get-Brush 'Good'
        $ui.PanelRef.Visibility = 'Collapsed'
    } else {
        $what = if ($script:Can.X265 -and $ref.Info.VCodec -eq 'hevc') { 'HEVC' } else { 'H.264' }
        $ui.TxtHow.Text = "$differ of $n clips $(if ($differ -eq 1) { 'is' } else { 'are' }) different from clip $($ref.Number) (marked in the list). Everything is converted to match it ($($ref.Info.Width)x$($ref.Info.Height), $(Format-Num $ref.Info.Fps) fps, $what) and joined in one go. That takes a while."
        $ui.TxtHow.Foreground = Get-Brush 'Warn'
        $ui.PanelRef.Visibility = 'Visible'
    }

    # Save as: filled in from the first clip, unless it has been typed over.
    $def = Get-DefaultSaveAs
    if ($ui.TxtSaveAs.Text -eq $script:SaveAsAuto -and $ui.TxtSaveAs.Text -ne $def) { $script:SaveAsAuto = $def; $ui.TxtSaveAs.Text = $def; $ui.TxtSaveAs.CaretIndex = $def.Length; $ui.TxtSaveAs.ScrollToEnd() }
    $ui.TxtSaveNote.Text = if ($n -and -not $script:JoinSame) { 'Converted videos are saved as MP4 (or MKV or MOV if you name them that).' } else { '' }

    $busy = [bool]$script:Job
    $sel = @($ui.LstJoin.SelectedItems).Count
    $ui.BtnUp.IsEnabled = -not $busy -and $sel -eq 1 -and $ui.LstJoin.SelectedIndex -gt 0
    $ui.BtnDown.IsEnabled = -not $busy -and $sel -eq 1 -and $ui.LstJoin.SelectedIndex -lt $n - 1
    $ui.BtnRemove.IsEnabled = -not $busy -and $sel -gt 0
    $ui.BtnSort.IsEnabled = -not $busy -and $n -gt 1
    $ui.BtnClearList.IsEnabled = -not $busy -and $n -gt 0
    $ui.BtnAddFiles.IsEnabled = -not $busy; $ui.BtnAddFolder.IsEnabled = -not $busy
    $ui.BtnJoin.IsEnabled = -not $busy -and $n -ge 2 -and $ready.Count -eq $n -and [bool]$script:FFprobe
}

function Move-JoinItem([int]$By) {
    $ui = $script:UI
    $i = $ui.LstJoin.SelectedIndex
    $j = $i + $By
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $script:Items.Count) { return }
    $script:Items.Move($i, $j)
    $ui.LstJoin.SelectedIndex = $j
    $ui.LstJoin.ScrollIntoView($ui.LstJoin.SelectedItem)
    Update-Join
}

function Get-JoinOutPath {
    <# The Save as path, checked: a folder that exists, a video file type, and not one of the clips. #>
    $ui = $script:UI
    $p = $ui.TxtSaveAs.Text.Trim().Trim('"')
    if (-not $p) { $p = Get-DefaultSaveAs }
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path (Split-Path -Parent $script:Items[0].Path) $p }
    $ext = [IO.Path]::GetExtension($p).ToLowerInvariant()
    if (-not $ext) { $ext = [IO.Path]::GetExtension($script:Items[0].Path).ToLowerInvariant(); $p += $ext }
    if (-not $script:JoinSame -and $ext -notin '.mp4', '.mkv', '.mov', '.m4v') { $p = [IO.Path]::ChangeExtension($p, '.mp4'); $ext = '.mp4' }
    if ($script:VideoExt -notcontains $ext) { [void](Show-AppMessage 'Save as needs a video file type, such as .mp4 or .mkv.'); return $null }
    $dir = Split-Path -Parent $p
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { [void](Show-AppMessage "The folder isn't there:`n$dir"); return $null }
    foreach ($it in $script:Items) { if ($it.Path -eq $p) { [void](Show-AppMessage 'Save as is one of the clips being joined. Pick another name, so the clip isn''t replaced.'); return $null } }
    if ($ui.TxtSaveAs.Text -ne $p) { if ($ui.TxtSaveAs.Text -eq $script:SaveAsAuto) { $script:SaveAsAuto = $p }; $ui.TxtSaveAs.Text = $p }
    return $p
}

function Start-Join {
    if ($script:Job -or -not (Test-Ready)) { return }
    $items = @($script:Items)
    if ($items.Count -lt 2) { return }
    foreach ($it in $items) { if (-not (Test-Path -LiteralPath $it.Path)) { [void](Show-AppMessage "This clip isn't there any more:`n$($it.Path)"); return } }
    $out = Get-JoinOutPath
    if (-not $out) { return }
    $replace = $false
    if (Test-Path -LiteralPath $out) {
        if (-not (Show-AppMessage "$([IO.Path]::GetFileName($out)) is there already.`n`nReplace it? The old one goes to the Recycle Bin once the new one is made." -YesText 'Replace it' -NoText 'Cancel')) { return }
        $replace = $true
    }
    $ext = [IO.Path]::GetExtension($out).ToLowerInvariant()
    $part = Join-Path (Split-Path -Parent $out) ("$([IO.Path]::GetFileNameWithoutExtension($out)).joining$ext")
    $total = 0.0; foreach ($it in $items) { $total += $it.Info.Seconds }
    $ref = (Get-JoinRef).Info

    if ($script:JoinSame) {
        # Joined as they are: FFmpeg's concat demuxer reads the list and copies everything.
        # Its streams are laid out as in the first clip.
        $first = $items[0].Info
        $list = Join-Path $script:TempDir 'join-list.txt'
        $txt = ($items | ForEach-Object { "file '" + $_.Path.Replace("'", "'\''") + "'" }) -join "`n"
        [IO.File]::WriteAllText($list, $txt, (New-Object Text.UTF8Encoding $false))
        $a = @('-hide_banner', '-nostdin', '-y', '-loglevel', 'error', '-f', 'concat', '-safe', '0', '-i', $list, '-map', "0:$($first.VIndex)")
        if ($first.HasAudio) { $a += '-map', "0:$($first.AIndex)" }
        $a += '-c', 'copy', '-avoid_negative_ts', 'make_zero'
        if ($ext -in '.mp4', '.m4v', '.mov') { $a += '-movflags', '+faststart' }
        if ($ext -in '.mp4', '.m4v', '.mov' -and $first.VCodec -eq 'hevc') { $a += '-tag:v', 'hvc1' }
        $how = 'Joining (as they are)'
    } else {
        # Converted to match the chosen clip: its size, frame rate and sound, in one pass.
        $W = $ref.Width - ($ref.Width % 2); $H = $ref.Height - ($ref.Height % 2)
        $fps = if ($ref.Fps -gt 0) { Format-Num $ref.Fps } else { '25' }
        $sound = @($items | Where-Object { $_.Info.HasAudio }).Count -gt 0
        $rate = if ($ref.HasAudio -and $ref.Rate -gt 0) { $ref.Rate } else { 48000 }
        $layout = if ($ref.HasAudio -and $ref.Ch -gt 2) { '5.1' } else { 'stereo' }
        $a = @('-hide_banner', '-nostdin', '-y', '-loglevel', 'error')
        foreach ($it in $items) { $a += '-i', $it.Path }
        $parts = @(); $chain = ''
        for ($k = 0; $k -lt $items.Count; $k++) {
            $x = $items[$k].Info
            $d = Format-Num ([math]::Max(0.1, $x.Seconds))
            $parts += "[${k}:$($x.VIndex)]scale=${W}:${H}:force_original_aspect_ratio=decrease,pad=${W}:${H}:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=$fps,format=yuv420p,trim=0:$d,setpts=PTS-STARTPTS[v$k]"
            if ($sound) {
                if ($x.HasAudio) { $parts += "[${k}:$($x.AIndex)]aresample=$rate,aformat=sample_rates=${rate}:channel_layouts=$layout,apad,atrim=0:$d,asetpts=PTS-STARTPTS[a$k]" }
                else { $parts += "anullsrc=channel_layout=${layout}:sample_rate=$rate,atrim=0:$d,asetpts=PTS-STARTPTS[a$k]" }
                $chain += "[v$k][a$k]"
            } else { $chain += "[v$k]" }
        }
        $parts += "${chain}concat=n=$($items.Count):v=1:a=$(if ($sound) { 1 } else { 0 })[v]$(if ($sound) { '[a]' })"
        $a += '-filter_complex', ($parts -join ';'), '-map', '[v]'
        if ($sound) { $a += '-map', '[a]', '-c:a', 'aac', '-b:a', $(if ($layout -eq '5.1') { '384k' } else { '192k' }) }
        if ($ref.VCodec -eq 'hevc' -and $script:Can.X265) { $a += '-c:v', 'libx265', '-preset', 'medium', '-crf', '22'; if ($ext -ne '.mkv') { $a += '-tag:v', 'hvc1' } }
        else { $a += '-c:v', 'libx264', '-preset', 'medium', '-crf', '20' }
        if ($ext -in '.mp4', '.m4v', '.mov') { $a += '-movflags', '+faststart' }
        $how = 'Converting and joining'
    }
    $a += '-max_muxing_queue_size', '4096', '-progress', 'pipe:1', '-nostats', $part
    $script:Job = @{ Kind = 'Join'; Out = $out; Part = $part; Replace = $replace; Total = [math]::Max(1, $total); DoneSecs = 0.0; Label = $how; Expected = $total; Count = $items.Count; Saved = @() }
    $script:UI.PanelJoinDone.Visibility = 'Collapsed'
    Start-JobRun $a
}

function Complete-Join {
    $j = $script:Job; $ui = $script:UI
    if ($j.Replace -and (Test-Path -LiteralPath $j.Out)) { Send-ToRecycleBin $j.Out }
    Move-Item -LiteralPath $j.Part -Destination $j.Out
    # Check the new video: it should be as long as the clips together.
    $info = $null; $err = ''
    try { $json = [VjProbe]::Run($script:FFprobe, "-v error -print_format json -show_format -show_streams `"$($j.Out)`"", 60000, [ref]$err); $info = ConvertFrom-Probe $j.Out $json } catch { Write-AppLog "Couldn't check the new video: $($_.Exception.Message)"; $info = $null }
    $size = Format-Size (Get-Item -LiteralPath $j.Out).Length
    $msg = "Saved: $([IO.Path]::GetFileName($j.Out)) ($size"
    $ui.TxtJoinDone.Foreground = Get-Brush 'Good'
    if ($info) {
        $msg += ", $(Format-Length $info.Seconds) long)."
        if ([math]::Abs($info.Seconds - $j.Expected) -gt [math]::Max(2, $j.Expected * 0.02)) { $msg += " The clips came to $(Format-Length $j.Expected), so check it plays right through."; $ui.TxtJoinDone.Foreground = Get-Brush 'Warn' }
    } else { $msg += ').' }
    $ui.TxtJoinDone.Text = $msg
    $ui.PanelJoinDone.Visibility = 'Visible'
    $script:LastJoin = $j.Out
    Write-AppLog "Joined $($j.Count) clips into $($j.Out)"
    Set-Status "Joined $($j.Count) clips into $([IO.Path]::GetFileName($j.Out)). Your clips are unchanged." 'Good'
}
#endregion JOIN

#region SPLIT
# ---------------------------------------------------------------------------
#  Split: the video, its preview, the cut points and the parts
# ---------------------------------------------------------------------------
function Open-SplitVideo([string]$Path) {
    if (-not (Test-Ready)) { return }
    if ($script:Job) { Set-Status 'Wait for the join or split to finish (or Cancel it) first.' 'Warn'; return }
    $err = ''
    $json = [VjProbe]::Run($script:FFprobe, "-v error -print_format json -show_format -show_streams `"$Path`"", 60000, [ref]$err)
    $info = if ($json) { ConvertFrom-Probe $Path $json } else { $null }
    if (-not $info -or $info.Seconds -le 0) { [void](Show-AppMessage "That isn't a video this app can read:`n$Path$(if ($err) { "`n`n$err" })"); return }
    Close-SplitVideo
    $ui = $script:UI
    $script:Split = $info
    $script:Settings.LastFolder = Split-Path -Parent $Path
    $ui.TxtSplitFile.Text = $Path
    $ui.TxtSplitHint.Visibility = 'Collapsed'
    $ui.TxtSplitFacts.Text = (Get-InfoLine $info) + "  $script:Dot  $(Format-Size $info.Size)"
    $script:SettingSlider = $true
    $ui.SldPos.Maximum = $info.Seconds; $ui.SldPos.Value = 0
    $ui.SldPos.SmallChange = 1; $ui.SldPos.LargeChange = [math]::Max(5, $info.Seconds / 20)
    $script:SettingSlider = $false
    $script:NoPlayer = $false
    $ui.ImgFrame.Visibility = 'Collapsed'; $ui.TxtNoVideo.Visibility = 'Collapsed'
    $ui.MePlayer.Visibility = 'Visible'
    # A # or % in the name would be read as part of a web address, so those are written out.
    $ui.MePlayer.Source = if ($Path -match '[#%]') { New-Object Uri ('file:///' + (($Path -replace '%', '%25') -replace '#', '%23').Replace('\', '/')) } else { New-Object Uri $Path }
    $ui.MePlayer.Pause()      # opens it and shows the first picture
    foreach ($b in 'BtnPlay', 'BtnBack', 'BtnOn', 'SldPos') { $ui[$b].IsEnabled = $true }
    Update-SplitPos
    Update-Parts
    Set-Status 'Move through the video and add cuts, then press Split video.'
}

function Close-SplitVideo {
    $ui = $script:UI
    Stop-Playing
    $ui.MePlayer.Close(); $ui.MePlayer.Source = $null
    $script:Split = $null; $script:NoPlayer = $false; $script:FrameWanted = $null
    $script:Cuts.Clear(); $script:LeftOut = @{}
    $ui.TxtSplitFile.Text = ''; $ui.TxtSplitHint.Visibility = 'Visible'
    $ui.TxtSplitFacts.Text = ''
    $ui.ImgFrame.Source = $null; $ui.ImgFrame.Visibility = 'Collapsed'
    $ui.TxtNoVideo.Visibility = 'Visible'
    foreach ($b in 'BtnPlay', 'BtnBack', 'BtnOn', 'SldPos') { $ui[$b].IsEnabled = $false }
    $ui.PanelSplitDone.Visibility = 'Collapsed'
    $script:SettingSlider = $true; $ui.SldPos.Value = 0; $ui.SldPos.Maximum = 1; $script:SettingSlider = $false
    Update-SplitPos
    Update-Parts
}

function Stop-Playing {
    if (-not $script:UI) { return }
    if ($script:Playing) { $script:UI.MePlayer.Pause() }
    $script:Playing = $false
    $script:UI.BtnPlay.Content = 'Play'
}

function Switch-Play {
    $ui = $script:UI
    if (-not $script:Split -or $script:NoPlayer) { return }
    if ($script:Playing) { Stop-Playing; return }
    if ($ui.SldPos.Value -ge $script:Split.Seconds - 0.2) { Set-SplitPos 0 }
    $ui.MePlayer.Play(); $script:Playing = $true; $ui.BtnPlay.Content = 'Pause'
}

function Set-SplitPos([double]$Seconds) {
    <# Moves the slider and the video (or asks for a still picture there when Windows can't play it). #>
    if (-not $script:Split) { return }
    $ui = $script:UI
    $Seconds = [math]::Max(0, [math]::Min($script:Split.Seconds, $Seconds))
    $script:SettingSlider = $true; $ui.SldPos.Value = $Seconds; $script:SettingSlider = $false
    Move-Player $Seconds
}

function Move-Player([double]$Seconds) {
    $ui = $script:UI
    if ($script:NoPlayer) { $script:FrameWanted = $Seconds }
    else { $ui.MePlayer.Position = [TimeSpan]::FromSeconds($Seconds) }
    Update-SplitPos
}

function Update-SplitPos {
    $ui = $script:UI
    $len = if ($script:Split) { $script:Split.Seconds } else { 0 }
    $ui.TxtPos.Text = "$(Format-Clock $ui.SldPos.Value) / $(Format-Clock $len)"
}

function Receive-Frame {
    <# Still pictures for videos Windows can't play: one at a time, the newest place asked for. #>
    if ($script:FrameRun) {
        if (-not $script:FrameRun.Run.Done) { return }
        $fr = $script:FrameRun; $script:FrameRun = $null
        if ($script:NoPlayer -and $script:Split -and (Test-Path -LiteralPath $fr.Out)) { $script:UI.ImgFrame.Source = Get-ImageFromFile $fr.Out }
        Remove-Item -LiteralPath $fr.Out -Force -ErrorAction SilentlyContinue
    }
    if ($null -eq $script:FrameWanted -or -not $script:Split -or -not $script:FFmpeg) { return }
    $at = [double]$script:FrameWanted; $script:FrameWanted = $null
    $out = Join-Path $script:TempDir ('frame-{0}.jpg' -f [guid]::NewGuid().ToString('N'))
    $run = New-Object VjRun
    $run.Start($script:FFmpeg, (Join-Args @('-hide_banner', '-nostdin', '-loglevel', 'error', '-ss', (Format-Num $at), '-i', $script:Split.Path, '-frames:v', '1', '-vf', 'scale=960:-2', '-q:v', '3', '-y', $out)))
    $script:FrameRun = @{ Run = $run; Out = $out }
}

function Add-Cut([double]$At, [switch]$Quiet) {
    $s = $script:Split
    if (-not $s) { return $false }
    $At = [math]::Round($At, 1)
    if ($At -le 0.5 -or $At -ge $s.Seconds - 0.5) { if (-not $Quiet) { Set-Status 'A cut has to be inside the video, not at its very start or end.' 'Warn' }; return $false }
    foreach ($c in $script:Cuts) { if ([math]::Abs($c - $At) -lt 0.5) { if (-not $Quiet) { Set-Status "There's a cut at $(Format-Clock $c) already." 'Warn' }; return $false } }
    $script:Cuts.Add($At); $script:Cuts.Sort()
    if (-not $Quiet) { Set-Status "Cut added at $(Format-Clock $At)." 'Good' }
    return $true
}

function Get-Parts {
    <# The parts between the cuts, each with its start, end and whether it's left out. #>
    $s = $script:Split
    if (-not $s) { return @() }
    $edges = @(0.0) + @($script:Cuts) + @($s.Seconds)
    $list = @()
    for ($k = 0; $k -lt $edges.Count - 1; $k++) {
        $a = [double]$edges[$k]; $b = [double]$edges[$k + 1]
        $key = Format-Num $a
        $list += [pscustomobject]@{ Index = $k; StartSec = $a; EndSec = $b; Keep = -not $script:LeftOut.ContainsKey($key); Key = $key
                                    Number = ''; Start = Format-Clock $a; End = Format-Clock $b; Length = ''; Fade = 1.0 }
    }
    $n = 0
    foreach ($p in $list) {
        if ($p.Keep) { $n++; $p.Number = "$n"; $p.Length = Format-Length ($p.EndSec - $p.StartSec) }
        else { $p.Number = '-'; $p.Length = 'left out'; $p.Fade = 0.45 }
    }
    return $list
}

function Get-PartName([int]$N, [int]$Count, [string]$Ext) {
    $base = [IO.Path]::GetFileNameWithoutExtension($script:Split.Path)
    $num = if ($Count -ge 10) { "$N".PadLeft(("$Count").Length, '0') } else { "$N" }
    return "$base part $num$Ext"
}

function Get-SplitExt {
    $ext = [IO.Path]::GetExtension($script:Split.Path).ToLowerInvariant()
    if ($script:UI.ChkExact.IsChecked -and $ext -ne '.mkv') { return '.mp4' }
    return $ext
}

function Update-Parts {
    <# The parts list, its summary and the names the parts will have. #>
    $ui = $script:UI
    $keepIndex = $ui.LstParts.SelectedIndex
    $parts = @(Get-Parts)
    $script:PartList = $parts
    $script:PartsLoading = $true
    if ($script:Cuts.Count) {
        $ui.LstParts.ItemsSource = $parts
        if ($keepIndex -ge 0 -and $keepIndex -lt $parts.Count) { $ui.LstParts.SelectedIndex = $keepIndex }
    } else { $ui.LstParts.ItemsSource = $null }
    $script:PartsLoading = $false
    $kept = @($parts | Where-Object { $_.Keep })
    $ui.TxtNoParts.Visibility = if ($script:Cuts.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtNoParts.Text = if ($script:Split) { 'No cuts yet: the whole video is one part.' } else { 'Choose a video first.' }
    $summary = ''
    if ($script:Split -and -not $script:Cuts.Count) { $summary = 'Add a cut to make two parts.' }
    elseif ($script:Split) { $summary = "$($script:Cuts.Count) cut$(if ($script:Cuts.Count -ne 1) { 's' }), $($parts.Count) parts$(if ($kept.Count -lt $parts.Count) { ", $($parts.Count - $kept.Count) left out" })" }
    $ui.TxtPartsSummary.Text = $summary
    if ($script:Split -and $kept.Count -and $script:Cuts.Count) {
        $ext = Get-SplitExt
        $firstName = Get-PartName -N 1 -Count $kept.Count -Ext $ext
        $lastName = Get-PartName -N $kept.Count -Count $kept.Count -Ext $ext
        $ui.TxtNaming.Text = if ($kept.Count -gt 1) { "Saved as ""$firstName"" to ""$lastName""." } else { "Saved as ""$firstName""." }
    } else { $ui.TxtNaming.Text = '' }
    $ui.TxtExactNote.Text = if ($ui.ChkExact.IsChecked) { 'Each part starts on the very frame. The picture is converted, so it takes a while; parts are saved as MP4 (MKV for MKV videos).' } else { 'Quick: copied as it is, in seconds, nothing lost. Each cut moves to the nearest key frame, so a part may start a second or two early.' }
    Update-SplitButtons
}

function Update-SplitButtons {
    $ui = $script:UI
    $parts = @($script:PartList)
    $kept = @($parts | Where-Object { $_.Keep })
    $busy = [bool]$script:Job
    $has = [bool]$script:Split
    $sel = $ui.LstParts.SelectedItem
    $ui.BtnLeaveOut.IsEnabled = [bool]$sel -and -not $busy
    $ui.BtnLeaveOut.Content = if ($sel -and -not $sel.Keep) { 'Put back' } else { 'Leave out' }
    $ui.BtnMerge.IsEnabled = [bool]$sel -and $sel.Index -lt $parts.Count - 1 -and -not $busy
    $ui.BtnClearCuts.IsEnabled = $script:Cuts.Count -gt 0 -and -not $busy
    $ui.BtnSplit.IsEnabled = $has -and $kept.Count -gt 0 -and $script:Cuts.Count -gt 0 -and -not $busy -and [bool]$script:FFprobe
    $ui.BtnChooseVideo.IsEnabled = -not $busy
    $ui.BtnClearVideo.IsEnabled = $has -and -not $busy
    $ui.BtnCutHere.IsEnabled = $has -and -not $busy
    $ui.BtnCutAt.IsEnabled = $has -and [bool]$ui.TxtCutAt.Text.Trim() -and -not $busy
    $ui.BtnEvery.IsEnabled = $has -and [bool]$ui.TxtEvery.Text.Trim() -and -not $busy
    $ui.BtnParts.IsEnabled = $has -and [bool]$ui.TxtParts.Text.Trim() -and -not $busy
    $ui.ChkExact.IsEnabled = -not $busy
}

function Set-EvenCuts([double[]]$At, [string]$What) {
    $had = $script:Cuts.Count
    $script:Cuts.Clear(); $script:LeftOut = @{}
    $made = 0
    foreach ($t in $At) { if (Add-Cut $t -Quiet) { $made++ } }
    Update-Parts
    if ($made) { Set-Status "$What$(if ($had) { ' (instead of the cuts you had)' })." 'Good' }
    else { Set-Status 'That would make no cuts: the video is shorter than that.' 'Warn' }
}

function Start-Split {
    if ($script:Job -or -not (Test-Ready) -or -not $script:Split) { return }
    $ui = $script:UI
    $s = $script:Split
    if (-not (Test-Path -LiteralPath $s.Path)) { [void](Show-AppMessage "The video isn't there any more:`n$($s.Path)"); return }
    $kept = @(Get-Parts | Where-Object { $_.Keep })
    if (-not $kept.Count) { return }
    Stop-Playing
    $dir = $ui.TxtOutDir.Text.Trim().Trim('"')
    if (-not $dir) { $dir = Split-Path -Parent $s.Path }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        if (-not (Show-AppMessage "This folder isn't there yet:`n$dir`n`nMake it?" -YesText 'Make it' -NoText 'Cancel')) { return }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $exact = [bool]$ui.ChkExact.IsChecked
    $ext = Get-SplitExt
    $queue = New-Object 'System.Collections.Generic.List[object]'
    $n = 0; $total = 0.0
    foreach ($p in $kept) {
        $n++
        $out = Join-Path $dir (Get-PartName -N $n -Count $kept.Count -Ext $ext)
        if ($out -eq $s.Path) { [void](Show-AppMessage 'A part would have the same name as the video itself. Choose another folder.'); return }
        $queue.Add(@{ Start = $p.StartSec; Len = $p.EndSec - $p.StartSec; Out = $out; Last = ($p.EndSec -ge $s.Seconds - 0.05); N = $n })
        $total += $p.EndSec - $p.StartSec
    }
    $there = @($queue | Where-Object { Test-Path -LiteralPath $_.Out })
    $replace = $false
    if ($there.Count) {
        $names = ($there | Select-Object -First 5 | ForEach-Object { [IO.Path]::GetFileName($_.Out) }) -join "`n"
        if ($there.Count -gt 5) { $names += "`n... and $($there.Count - 5) more" }
        if (-not (Show-AppMessage "$(if ($there.Count -eq 1) { 'This part is' } else { "These $($there.Count) parts are" }) there already:`n$names`n`nReplace them? The old ones go to the Recycle Bin as the new ones are made." -YesText 'Replace them' -NoText 'Cancel')) { return }
        $replace = $true
    }
    $script:Settings.Exact = $exact; Save-AppSetting
    $script:Job = @{ Kind = 'Split'; Queue = $queue; Exact = $exact; Replace = $replace; Total = [math]::Max(1, $total); DoneSecs = 0.0; Dir = $dir; Saved = @(); Count = $queue.Count; Label = 'Splitting' }
    $ui.PanelSplitDone.Visibility = 'Collapsed'
    Start-NextPart
}

function Start-NextPart {
    $j = $script:Job; $s = $script:Split
    $p = $j.Queue[0]
    $ext = [IO.Path]::GetExtension($p.Out).ToLowerInvariant()
    $j.Out = $p.Out
    $j.Part = Join-Path (Split-Path -Parent $p.Out) ("$([IO.Path]::GetFileNameWithoutExtension($p.Out)).splitting$ext")
    $j.Current = $p
    $a = @('-hide_banner', '-nostdin', '-y', '-loglevel', 'error', '-ss', (Format-Num $p.Start), '-i', $s.Path)
    if (-not $p.Last) { $a += '-t', (Format-Num $p.Len) }
    $a += '-map', "0:$($s.VIndex)"
    if ($s.HasAudio) { $a += '-map', '0:a?' }
    if ($ext -eq '.mkv' -and $s.Subs) { $a += '-map', '0:s?' }
    if ($j.Exact) {
        if ($s.VCodec -eq 'hevc' -and $script:Can.X265) { $a += '-c:v', 'libx265', '-preset', 'medium', '-crf', '20'; if ($ext -ne '.mkv') { $a += '-tag:v', 'hvc1' } }
        else { $a += '-c:v', 'libx264', '-preset', 'medium', '-crf', '18' }
        $a += '-pix_fmt', 'yuv420p'
        $sourceExt = [IO.Path]::GetExtension($s.Path).ToLowerInvariant()
        if ($ext -eq $sourceExt -or $s.ACodec -in 'aac', 'mp3', 'ac3', 'eac3') { $a += '-c:a', 'copy' } else { $a += '-c:a', 'aac', '-b:a', '192k' }
        if ($ext -eq '.mkv') { $a += '-c:s', 'copy' }
    } else {
        $a += '-c', 'copy', '-avoid_negative_ts', 'make_zero'
        if ($ext -in '.mp4', '.m4v', '.mov' -and $s.VCodec -eq 'hevc') { $a += '-tag:v', 'hvc1' }
    }
    if ($ext -in '.mp4', '.m4v', '.mov') { $a += '-movflags', '+faststart' }
    $a += '-max_muxing_queue_size', '4096', '-progress', 'pipe:1', '-nostats', $j.Part
    $j.Label = "$(if ($j.Exact) { 'Splitting (exact cuts)' } else { 'Splitting' }): part $($p.N) of $($j.Count)"
    Start-JobRun $a
}

function Complete-Part {
    <# One part made: put it in place and start the next, or finish. Returns $true when there's more to do. #>
    $j = $script:Job
    $p = $j.Current
    if ($j.Replace -and (Test-Path -LiteralPath $p.Out)) { Send-ToRecycleBin $p.Out }
    Move-Item -LiteralPath $j.Part -Destination $p.Out
    $j.Saved += $p.Out
    $j.DoneSecs += $p.Len
    $j.Queue.RemoveAt(0)
    if ($j.Queue.Count) { Start-NextPart; return $true }
    $ui = $script:UI
    $ui.TxtSplitDone.Text = "Saved $($j.Saved.Count) part$(if ($j.Saved.Count -ne 1) { 's' }) in $($j.Dir)."
    $ui.TxtSplitDone.Foreground = Get-Brush 'Good'
    $ui.PanelSplitDone.Visibility = 'Visible'
    $script:LastSplitFile = $j.Saved[0]
    Write-AppLog "Split $($script:Split.Path) into $($j.Saved.Count) parts in $($j.Dir) (exact $($j.Exact))"
    Set-Status "Split into $($j.Saved.Count) parts. The video itself is unchanged." 'Good'
    return $false
}
#endregion SPLIT

#region JOB
# ---------------------------------------------------------------------------
#  Running FFmpeg: one run at a time, its progress at the bottom, and Cancel
# ---------------------------------------------------------------------------
function Start-JobRun([string[]]$FfArgs) {
    $j = $script:Job
    $line = Join-Args $FfArgs
    Write-AppLog "$($j.Label): ffmpeg $line"
    $run = New-Object VjRun
    $run.Start($script:FFmpeg, $line)
    $j.Run = $run
    [VjRun]::KeepAwake($true)
    Set-Busy $true
    Set-Status "$($j.Label)..."
}

function Set-Busy([bool]$On) {
    $ui = $script:UI
    $ui.PanelWork.Visibility = if ($On) { 'Visible' } else { 'Collapsed' }
    if (-not $On) { $ui.Progress.Value = 0; $ui.TxtPct.Text = ''; $script:Window.TaskbarItemInfo.ProgressState = 'None' }
    else { $script:Window.TaskbarItemInfo.ProgressState = 'Normal' }
    Update-Join; Update-SplitButtons
}

function Update-Job {
    $j = $script:Job
    if (-not $j -or -not $j.Run) { return }
    $ui = $script:UI
    $cap = if ($j.Kind -eq 'Split') { $j.Current.Len } else { $j.Total }
    $done = $j.DoneSecs + [math]::Min($j.Run.OutSeconds, $cap)
    $pc = [math]::Max(0, [math]::Min(99, 100 * $done / $j.Total))
    $ui.Progress.Value = $pc; $ui.TxtPct.Text = "$([int]$pc)%"
    $script:Window.TaskbarItemInfo.ProgressValue = $pc / 100
    if (-not $j.Run.Done) { $ui.TxtStatus.Text = "$($j.Label)... $([int]$pc)%"; return }

    $ok = $j.Run.ExitCode -eq 0 -and (Test-Path -LiteralPath $j.Part) -and (Get-Item -LiteralPath $j.Part).Length -gt 0
    if (-not $ok) {
        $last = @($j.Run.Tail -split "`n" | Where-Object { $_ }) | Select-Object -Last 1
        Write-AppLog "Failed ($($j.Run.ExitCode)): $($j.Run.Tail)"
        Remove-Item -LiteralPath $j.Part -Force -ErrorAction SilentlyContinue
        $what = if ($j.Kind -eq 'Join') { 'The join' } else { "Part $($j.Current.N)" }
        $kept = if ($j.Kind -eq 'Split' -and $j.Saved.Count) { " The $($j.Saved.Count) part$(if ($j.Saved.Count -ne 1) { 's' }) made before it are kept." } else { '' }
        Complete-Job
        Set-Status "$what didn't work: $last$kept" 'Bad'
        [void](Show-AppMessage "$what didn't work. FFmpeg said:`n$last$kept`n`nDetails are in $script:LogPath")
        return
    }
    try {
        if ($j.Kind -eq 'Join') { Complete-Join; Complete-Job; return }
        if (-not (Complete-Part)) { Complete-Job }
    } catch {
        Write-AppLog "Finishing: $($_.Exception.Message)"
        Remove-Item -LiteralPath $j.Part -Force -ErrorAction SilentlyContinue
        Complete-Job
        [void](Show-AppMessage "The new file was made but couldn't be put in place:`n$($_.Exception.Message)")
    }
}

function Complete-Job {
    $script:Job = $null
    [VjRun]::KeepAwake($false)
    Set-Busy $false
}

function Stop-Work([switch]$NoAsk) {
    $j = $script:Job
    if (-not $j) { return $true }
    if (-not $NoAsk) {
        $q = if ($j.Kind -eq 'Join') { 'Stop joining? The part-made video is deleted.' } else { 'Stop splitting? The part being made now is deleted; parts already finished are kept.' }
        if (-not (Show-AppMessage $q -YesText 'Stop' -NoText 'Keep going')) { return $false }
    }
    if (-not [object]::ReferenceEquals($script:Job, $j)) { return $true }    # it finished while the question was open
    $j.Run.Stop()
    for ($k = 0; $k -lt 20 -and -not $j.Run.Done; $k++) { Start-Sleep -Milliseconds 100 }
    Remove-Item -LiteralPath $j.Part -Force -ErrorAction SilentlyContinue
    $kept = if ($j.Kind -eq 'Split' -and $j.Saved.Count) { " $($j.Saved.Count) finished part$(if ($j.Saved.Count -ne 1) { 's are' } else { ' is' }) kept." } else { '' }
    Write-AppLog "$($j.Kind) cancelled"
    Complete-Job
    Set-Status "Cancelled. The part-made file was deleted.$kept" 'Warn'
    return $true
}
#endregion JOB

function Reset-FFmpeg {
    $ok = Initialize-FFmpeg
    $script:UI.PanelNoFfmpeg.Visibility = if ($ok) { 'Collapsed' } else { 'Visible' }
    Update-Join; Update-SplitButtons
    if ($ok) { Set-Status "FFmpeg found: $script:FFmpeg" 'Good' }
    elseif ($script:FFmpeg) { Set-Status "ffmpeg.exe was found but ffprobe.exe wasn't, in $(Split-Path -Parent $script:FFmpeg). Both are needed." 'Warn' }
    else { Set-Status "FFmpeg still isn't found. When winget has finished, press Look again." 'Warn' }
}

function Find-FfmpegByHand {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Find ffmpeg.exe (ffprobe.exe must be in the same folder)'
    $dlg.Filter = 'ffmpeg.exe|ffmpeg.exe|Programs (*.exe)|*.exe'
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Settings.FFmpeg = $dlg.FileName
    Save-AppSetting
    Reset-FFmpeg
}

function Get-VideoFilter { return 'Videos|' + (($script:VideoExt | ForEach-Object { "*$_" }) -join ';') + '|All files (*.*)|*.*' }

function Set-ClearButton($Box, $Button) {
    <# A Clear button beside a type-in box: empties it, and is only on when there's something to clear. #>
    $Button.Tag = $Box
    $Box.Tag = $Button
    $Button.IsEnabled = [bool]$Box.Text
    $Box.Add_TextChanged({ $this.Tag.IsEnabled = [bool]$this.Text })
    $Button.Add_Click({ $this.Tag.Clear(); [void]$this.Tag.Focus() })
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $area = [Windows.SystemParameters]::WorkArea
    # On a big screen everything is drawn larger too (text, buttons, lists), not just the window.
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $script:Zoom = $zoom
    $window.MinWidth = [Math]::Min($area.Width, $window.MinWidth * $zoom); $window.MinHeight = [Math]::Min($area.Height, $window.MinHeight * $zoom)
    $window.Width = [Math]::Min($area.Width, [Math]::Max($window.MinWidth, $area.Width * 0.8))
    $window.Height = [Math]::Min($area.Height, [Math]::Max($window.MinHeight, $area.Height * 0.85))
    # The size and place it had last time, if that's still on a screen.
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $icon = Get-AssetImage 'Video-Joiner-and-Splitter.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = Get-Named $window $mainXaml
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Video-Joiner-and-Splitter.png'
    $ui.LstJoin.ItemsSource = $script:Items

    [void](Initialize-FFmpeg)
    $ui.PanelNoFfmpeg.Visibility = if ($script:FFprobe) { 'Collapsed' } else { 'Visible' }
    $ui.TxtEvery.Text = [string]$script:Settings.Every
    $ui.TxtParts.Text = [string]$script:Settings.Parts
    $ui.ChkExact.IsChecked = [bool]$script:Settings.Exact
    Set-ClearButton $ui.TxtSaveAs $ui.BtnSaveClear
    Set-ClearButton $ui.TxtCutAt $ui.BtnCutAtClear
    Set-ClearButton $ui.TxtEvery $ui.BtnEveryClear
    Set-ClearButton $ui.TxtParts $ui.BtnPartsClear
    Set-ClearButton $ui.TxtOutDir $ui.BtnOutClear

    # --- Pages ---
    $ui.PillJoin.Add_Checked({ Show-Page 'Join' })
    $ui.PillSplit.Add_Checked({ Show-Page 'Split' })
    if ($script:Settings.Page -eq 'Split') { $ui.PillSplit.IsChecked = $true } else { $ui.PillJoin.IsChecked = $true }

    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnCancel.Add_Click({ Invoke-Safely { [void](Stop-Work) } })
    $ui.BtnFindFfmpeg.Add_Click({ Invoke-Safely { Find-FfmpegByHand } })
    $ui.BtnLookAgain.Add_Click({ Invoke-Safely { Reset-FFmpeg } })
    $ui.BtnInstall.Add_Click({ Invoke-Safely {
        if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { [void](Show-AppMessage "winget isn't on this PC. Download FFmpeg from https://ffmpeg.org/download.html (a Windows build such as gyan.dev's), unzip it, then press Choose ffmpeg.exe... and pick bin\ffmpeg.exe."); return }
        Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile -NoExit -Command "winget install --id Gyan.FFmpeg -e --accept-source-agreements; Write-Host; Write-Host ''When it has finished, close this window and press Look again in Video Joiner and Splitter.''"'
        Set-Status 'Installing FFmpeg in the other window. When it has finished, press Look again.'
    } })

    # --- Join ---
    $ui.BtnAddFiles.Add_Click({ Invoke-Safely {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Add videos to join'; $dlg.Multiselect = $true; $dlg.Filter = Get-VideoFilter
        if ($script:Settings.LastFolder -and (Test-Path -LiteralPath $script:Settings.LastFolder)) { $dlg.InitialDirectory = $script:Settings.LastFolder }
        if ($dlg.ShowDialog($window)) {
            $script:Settings.LastFolder = Split-Path -Parent $dlg.FileNames[0]
            Add-JoinPaths (@($dlg.FileNames) | Sort-Object { Get-NaturalKey ([IO.Path]::GetFileName($_)) })
        }
    } })
    $ui.BtnAddFolder.Add_Click({ Invoke-Safely {
        $dlg = New-Object HomeTools.FolderDialog
        $dlg.Description = 'Choose a folder of clips to join. They''re added in name order.'
        $dlg.ShowNewFolderButton = $false
        if ($script:Settings.LastFolder -and (Test-Path -LiteralPath $script:Settings.LastFolder)) { $dlg.SelectedPath = $script:Settings.LastFolder }
        if ($dlg.ShowDialog() -eq 'OK') { $script:Settings.LastFolder = $dlg.SelectedPath; Add-JoinPaths @($dlg.SelectedPath) }
    } })
    $removeSelected = {
        if ($script:Job) { return }
        $sel = @($ui.LstJoin.SelectedItems)
        if (-not $sel.Count) { return }
        foreach ($it in $sel) { [void]$script:Items.Remove($it) }
        Update-Join; Set-Status 'Removed from the list. Nothing on the disk was changed.'
    }
    $ui.LstJoin.Add_SelectionChanged({ Update-Join })
    $ui.LstJoin.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Delete') { Invoke-Safely $removeSelected } })
    $ui.LstJoin.Add_MouseDoubleClick({ $it = $ui.LstJoin.SelectedItem; if ($it) { try { Start-Process -FilePath $it.Path } catch { Set-Status "No player opened it: $($_.Exception.Message)" 'Warn' } } })
    $ui.BtnUp.Add_Click({ Invoke-Safely { Move-JoinItem -1 } })
    $ui.BtnDown.Add_Click({ Invoke-Safely { Move-JoinItem 1 } })
    $ui.BtnSort.Add_Click({ Invoke-Safely {
        $sorted = @($script:Items | Sort-Object { Get-NaturalKey $_.Name })
        $script:Items.Clear(); foreach ($it in $sorted) { $script:Items.Add($it) }
        Update-Join; Set-Status 'Sorted by name.'
    } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely $removeSelected })
    $ui.BtnClearList.Add_Click({ Invoke-Safely {
        if ($script:Job) { return }
        [VjProbe]::Cancel = $true
        $script:Items.Clear(); $ui.PanelJoinDone.Visibility = 'Collapsed'
        Update-Join; Set-Status 'List cleared. Nothing on the disk was changed.'
    } })
    $ui.CmbRef.Add_SelectionChanged({ if (-not $script:Loading) { Invoke-Safely { Update-Join } } })
    $ui.BtnSaveBrowse.Add_Click({ Invoke-Safely {
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = 'Save the joined video as'; $dlg.OverwritePrompt = $false
        $dlg.Filter = 'MP4 video (*.mp4)|*.mp4|MKV video (*.mkv)|*.mkv|All files (*.*)|*.*'
        $cur = $ui.TxtSaveAs.Text.Trim()
        if (-not $cur) { $cur = Get-DefaultSaveAs }
        if ($cur) {
            $d = Split-Path -Parent $cur
            if ($d -and (Test-Path -LiteralPath $d)) { $dlg.InitialDirectory = $d }
            $dlg.FileName = [IO.Path]::GetFileName($cur)
            $dlg.FilterIndex = switch ([IO.Path]::GetExtension($cur).ToLowerInvariant()) { '.mp4' { 1 } '.mkv' { 2 } default { 3 } }
        }
        if ($dlg.ShowDialog($window)) { $ui.TxtSaveAs.Text = $dlg.FileName }
    } })
    $ui.BtnJoin.Add_Click({ Invoke-Safely { Start-Join } })
    $ui.BtnJoinPlay.Add_Click({ Invoke-Safely { if ($script:LastJoin -and (Test-Path -LiteralPath $script:LastJoin)) { Start-Process -FilePath $script:LastJoin } } })
    $ui.BtnJoinFolder.Add_Click({ Invoke-Safely { if ($script:LastJoin) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$script:LastJoin`"" } } })

    # --- Split ---
    $ui.BtnChooseVideo.Add_Click({ Invoke-Safely {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Choose a video to split'; $dlg.Filter = Get-VideoFilter
        if ($script:Settings.LastFolder -and (Test-Path -LiteralPath $script:Settings.LastFolder)) { $dlg.InitialDirectory = $script:Settings.LastFolder }
        if ($dlg.ShowDialog($window)) { Open-SplitVideo $dlg.FileName }
    } })
    $ui.BtnClearVideo.Add_Click({ Invoke-Safely { Close-SplitVideo; Set-Status 'Put away. Nothing on the disk was changed.' } })
    $ui.MePlayer.Add_MediaOpened({ $script:UI.TxtNoVideo.Visibility = 'Collapsed' })
    $ui.MePlayer.Add_MediaFailed({
        param($s, $e)
        Write-AppLog "Windows can't play $($script:Split.Path): $($e.ErrorException.Message)"
        $script:NoPlayer = $true; $script:Playing = $false
        $ui.MePlayer.Visibility = 'Collapsed'; $ui.ImgFrame.Visibility = 'Visible'
        $ui.BtnPlay.IsEnabled = $false; $ui.BtnPlay.Content = 'Play'
        $script:FrameWanted = $ui.SldPos.Value
        Set-Status 'Windows can''t play this video, so a still picture is shown wherever you move the slider. Splitting works the same.' 'Warn'
    })
    $ui.MePlayer.Add_MediaEnded({ Stop-Playing })
    $ui.BtnPlay.Add_Click({ Invoke-Safely { Switch-Play } })
    $ui.BtnBack.Add_Click({ Invoke-Safely { Set-SplitPos ($ui.SldPos.Value - 5) } })
    $ui.BtnOn.Add_Click({ Invoke-Safely { Set-SplitPos ($ui.SldPos.Value + 5) } })
    $ui.SldPos.Add_ValueChanged({ if (-not $script:SettingSlider -and $script:Split) { Move-Player $ui.SldPos.Value } })
    $ui.SldPos.AddHandler([Windows.Controls.Primitives.Thumb]::DragStartedEvent, [Windows.Controls.Primitives.DragStartedEventHandler] { $script:Dragging = $true })
    $ui.SldPos.AddHandler([Windows.Controls.Primitives.Thumb]::DragCompletedEvent, [Windows.Controls.Primitives.DragCompletedEventHandler] { $script:Dragging = $false; Move-Player $script:UI.SldPos.Value })
    $ui.BtnCutHere.Add_Click({ Invoke-Safely { if (Add-Cut $ui.SldPos.Value) { Update-Parts } } })
    $addTyped = {
        $t = ConvertFrom-TimeText $ui.TxtCutAt.Text
        if ($null -eq $t) { Set-Status 'Type the time as 1:23:45, 23:45 or seconds (such as 90 or 90.5).' 'Warn'; return }
        if (Add-Cut $t) { Update-Parts; Set-SplitPos $t; $ui.TxtCutAt.Clear() }
    }
    $ui.BtnCutAt.Add_Click({ Invoke-Safely $addTyped })
    $ui.TxtCutAt.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return' -and $ui.BtnCutAt.IsEnabled) { Invoke-Safely $addTyped } })
    foreach ($tb in 'TxtCutAt', 'TxtEvery', 'TxtParts') { $ui[$tb].Add_TextChanged({ Update-SplitButtons }) }
    $ui.BtnEvery.Add_Click({ Invoke-Safely {
        $m = 0.0
        if (-not [double]::TryParse($ui.TxtEvery.Text.Trim().Replace(',', '.'), 'Float', $script:Inv, [ref]$m) -or $m -le 0) { Set-Status 'Type how many minutes each part should be, such as 10 or 2.5.' 'Warn'; return }
        if ($script:Split.Seconds / ($m * 60) -gt 500) { Set-Status 'That would make more than 500 parts. Try a longer time.' 'Warn'; return }
        $script:Settings.Every = $ui.TxtEvery.Text.Trim()
        $at = @(); for ($t = $m * 60; $t -lt $script:Split.Seconds - 0.5; $t += $m * 60) { $at += $t }
        Set-EvenCuts $at "Cuts every $(Format-Num $m) minutes: $($at.Count + 1) parts"
    } })
    $ui.BtnParts.Add_Click({ Invoke-Safely {
        $n = 0
        if (-not [int]::TryParse($ui.TxtParts.Text.Trim(), [ref]$n) -or $n -lt 2 -or $n -gt 500) { Set-Status 'Type how many parts, from 2 to 500.' 'Warn'; return }
        $script:Settings.Parts = "$n"
        $at = @(); for ($k = 1; $k -lt $n; $k++) { $at += $script:Split.Seconds * $k / $n }
        Set-EvenCuts $at "$n equal parts of $(Format-Length ($script:Split.Seconds / $n))"
    } })
    $ui.LstParts.Add_SelectionChanged({ Invoke-Safely {
        if ($script:PartsLoading) { return }
        $p = $ui.LstParts.SelectedItem
        if ($p -and $script:Split) { Stop-Playing; Set-SplitPos ($p.StartSec + 0.05) }
        Update-SplitButtons
    } })
    $ui.BtnLeaveOut.Add_Click({ Invoke-Safely {
        $p = $ui.LstParts.SelectedItem; if (-not $p) { return }
        if ($script:LeftOut.ContainsKey($p.Key)) { $script:LeftOut.Remove($p.Key) } else { $script:LeftOut[$p.Key] = $true }
        Update-Parts
    } })
    $ui.BtnMerge.Add_Click({ Invoke-Safely {
        $p = $ui.LstParts.SelectedItem; if (-not $p) { return }
        $c = $script:Cuts | Where-Object { [math]::Abs($_ - $p.EndSec) -lt 0.01 } | Select-Object -First 1
        if ($null -ne $c) {
            [void]$script:Cuts.Remove($c)
            $nextKey = Format-Num $c; if ($script:LeftOut.ContainsKey($nextKey)) { $script:LeftOut.Remove($nextKey) }
            Update-Parts; Set-Status "Cut at $(Format-Clock $c) taken away."
        }
    } })
    $ui.BtnClearCuts.Add_Click({ Invoke-Safely { $script:Cuts.Clear(); $script:LeftOut = @{}; Update-Parts; Set-Status 'All cuts taken away.' } })
    $ui.TxtOutDir.Add_TextChanged({ $ui.TxtOutHint.Visibility = if ($ui.TxtOutDir.Text) { 'Collapsed' } else { 'Visible' } })
    $ui.BtnOutBrowse.Add_Click({ Invoke-Safely {
        $dlg = New-Object HomeTools.FolderDialog
        $dlg.Description = 'Save the parts in this folder'
        $start = if ($ui.TxtOutDir.Text) { $ui.TxtOutDir.Text } elseif ($script:Split) { Split-Path -Parent $script:Split.Path } else { $script:Settings.LastFolder }
        if ($start -and (Test-Path -LiteralPath $start)) { $dlg.SelectedPath = $start }
        if ($dlg.ShowDialog() -eq 'OK') { $ui.TxtOutDir.Text = $dlg.SelectedPath }
    } })
    $ui.ChkExact.Add_Checked({ Update-Parts }); $ui.ChkExact.Add_Unchecked({ Update-Parts })
    $ui.BtnSplit.Add_Click({ Invoke-Safely { Start-Split } })
    $ui.BtnSplitFolder.Add_Click({ Invoke-Safely { if ($script:LastSplitFile) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$script:LastSplitFile`"" } } })
    # The preview keeps the shape of a widescreen video (16:9) however wide that side is.
    $ui.PrvBox.Add_SizeChanged({ param($s, $e) if ($e.WidthChanged -and $s.ActualWidth -gt 0) { $s.Height = [math]::Round([math]::Min($s.ActualWidth * 9 / 16, 400)) } })

    # --- Dropping files: clips on the Join page, one video on the Split page ---
    $window.Add_DragOver({ param($s, $e) $e.Effects = if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }; $e.Handled = $true })
    $window.Add_Drop({ param($s, $e) Invoke-Safely {
        if (-not $e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { return }
        $paths = [string[]]$e.Data.GetData([Windows.DataFormats]::FileDrop)
        if ($ui.PageSplit.Visibility -eq 'Visible') {
            $v = $paths | Where-Object { (Test-Path -LiteralPath $_ -PathType Leaf) -and $script:VideoExt -contains [IO.Path]::GetExtension($_).ToLowerInvariant() } | Select-Object -First 1
            if ($v) { Open-SplitVideo $v } else { Set-Status 'Drop one video file here to split it.' 'Warn' }
        } else {
            Add-JoinPaths (@($paths) | Sort-Object { Get-NaturalKey ([IO.Path]::GetFileName($_)) })
        }
    } })
    $window.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help; return }
        if ($e.Key -eq 'Space' -and $ui.PageSplit.Visibility -eq 'Visible' -and $script:Split -and -not ([Windows.Input.Keyboard]::FocusedElement -is [Windows.Controls.TextBox])) {
            $e.Handled = $true; Invoke-Safely { Switch-Play }
        }
    })

    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $timer.Add_Tick({
        try {
            Receive-Probes
            if ($script:Job) { Update-Job }
            if ($script:Playing -and -not $script:Dragging -and $script:Split) {
                $script:SettingSlider = $true; $ui.SldPos.Value = $ui.MePlayer.Position.TotalSeconds; $script:SettingSlider = $false
                Update-SplitPos
            }
            if ($script:NoPlayer) { Receive-Frame }
        }
        catch { Write-AppLog "Update: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
    })
    $window.Add_ContentRendered({
        $timer.Start()
        Update-Join; Update-Parts
        if (-not $script:FFprobe) { Set-Status 'FFmpeg is needed first: see the box at the top.' 'Warn' }
        else { Set-Status 'Join: drop clips onto the window or use Add videos... Split: pick Split a video at the top.' }
    })
    $window.Add_Closing({
        param($s, $e)
        if ($script:Job) {
            if (-not (Show-AppMessage "A $($script:Job.Kind.ToLower()) is still running.`n`nClose anyway? The part-made file is deleted." -YesText 'Close' -NoText 'Keep going')) { $e.Cancel = $true; return }
            [void](Stop-Work -NoAsk)
        }
        [VjProbe]::Cancel = $true
        Stop-Playing
        $b = $window.RestoreBounds
        if (-not $b.IsEmpty) { $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 }) }
        if ($ui.TxtEvery.Text.Trim()) { $script:Settings.Every = $ui.TxtEvery.Text.Trim() }
        if ($ui.TxtParts.Text.Trim()) { $script:Settings.Parts = $ui.TxtParts.Text.Trim() }
        $script:Settings.Exact = [bool]$ui.ChkExact.IsChecked
        Save-AppSetting
    })
    $window.Add_Closed({ $timer.Stop(); $ui.MePlayer.Close() })
    # Old thumbnails and stills (over a day old) are tidied away.
    Get-ChildItem -LiteralPath $script:TempDir -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
