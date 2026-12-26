<p align="center">
  <img src="assets/Video-Joiner-and-Splitter.png" alt="Video Joiner and Splitter icon" width="128">
</p>

# Video Joiner and Splitter

Join video clips into one, or split one video into parts, with FFmpeg.

![Version](https://img.shields.io/badge/version-v1.04-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Video-Joiner-and-Splitter)

## ✨ Features

Video Joiner and Splitter is a PowerShell/WPF tool for joining several video clips into one video, and for cutting one video into parts. It uses the free [FFmpeg](https://ffmpeg.org/) to do the work. Your own videos are never changed or deleted: everything it makes is a new file.

**Join videos**

- **Add videos** one at a time, a whole folder, or drag them onto the window. Each clip shows a picture from it, its name, size, frame rate, codec, sound and length, with the total length at the top.
- **Put them in order** with Move up, Move down and Sort by name; Remove and Clear list.
- **Quick when it can be**: when all the clips have the same picture and sound, they're joined as they are with FFmpeg's concat demuxer, in seconds and with nothing lost.
- **Says what's different**: when they don't match, each odd clip says why (for example `640x360 (not 1280x720), 30 fps (not 25), no sound`) and everything is converted to match the clip you choose in **Match the others to**, then joined in one go. Clips with no sound get silence, so the sound stays in step.
- **Save as** is filled in for you (`<first clip> (joined).mp4`), with Clear and Browse buttons.

**Split a video**

- **Preview** the video with Play/Pause, Back 5s, On 5s and a slider.
- **Add cut here**, or type a time (`50`, `1:30`, `1:02:03.5`) and add it. **Every N minutes** and **N equal parts** add the cuts for you.
- **Parts list** with each part's start, end and length. Leave a part out (and put it back), merge it with the next one, or clear all the cuts.
- **Quick or exact**: quick cuts copy the video as it is, in seconds, but each cut moves to the nearest key frame. Tick **Exact cuts (slower, re-encodes)** for cuts on the very frame.
- Parts are saved beside the video, or in a folder you pick, as `<name> part 1`, `<name> part 2` ...

**Both**

- A progress bar with the percentage done and a **Cancel** button. A cancelled job leaves no half-made files behind.
- **Never overwrites without asking**: if a file with that name is there already, you're asked first, and the old one goes to the Recycle Bin.
- The PC won't go to sleep while a job is running.
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About. It remembers the window's size and place.

## 🖼️ Screenshots

![Joining three clips, one of them different](docs/screenshots/main-window.png)

![Splitting a video into four parts](docs/screenshots/split.png)

![The dark look](docs/screenshots/main-window-dark.png)

![Splitting, in the dark look](docs/screenshots/split-dark.png)

*The videos in the screenshots are made-up test clips.*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- [FFmpeg](https://ffmpeg.org/) (`ffmpeg.exe` and `ffprobe.exe`), for example `winget install Gyan.FFmpeg`. It's found by itself if it's beside the app, on your PATH, or installed with winget, Scoop or Chocolatey; otherwise point to it in **Settings**.

## 📦 Installation

1. Download `Video-Joiner-and-Splitter-v1.04.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Video Joiner and Splitter.cmd** in the unzipped folder. It makes a **Video Joiner and Splitter** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Video Joiner and Splitter.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Video Joiner and Splitter v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Video Joiner and Splitter.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon; it isn't part of the release.

## 🚀 Usage

1. Start Video Joiner and Splitter (the shortcut, the Start menu, or **Video Joiner and Splitter.cmd**).
2. **To join:** on **Join videos**, add your clips, put them in order, check **Save as**, then press **Join videos**.
3. **To split:** on **Split a video**, click **Choose video...** (or drop one on the window), add cuts where you want them, check the parts list, then press **Split video**.
4. When it's done, the status line says where the new files are.

**Keys:** F1 Help; Space plays and pauses the preview on Split a video.

## ⚙️ Configuration

**Settings** has where `ffmpeg.exe` is (with Clear and Browse; leave it blank to find it by itself) and the look (Light, Dark or the same as Windows). Settings stays open after Save.

**Where settings live:** everything Video Joiner and Splitter stores is in `%APPDATA%\Video Joiner and Splitter\` (`settings.json`). It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it. Nothing is sent anywhere.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
