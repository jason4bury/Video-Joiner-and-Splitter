# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Join videos, Split a video and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out clearly against the page. The dark look is unchanged.

## [1.03] - 2026-12-26

### Fixed
- If a picture can't be loaded, FFprobe's answer about a video can't be read, or the new video can't be checked after joining, the app now writes why in its log instead of hiding it.

### Changed
- Tidied the code: the few places where the app deliberately lets a small problem pass (for example when Windows has no light/dark setting to read) now say why. Nothing you see changes.

## [1.02] - 2026-12-25

### Changed
- **Help** now names every button: Play it (after joining) and Open folder (after joining or splitting).

## [1.01] - 2026-12-13

### Changed
- Choosing a folder now opens Windows' own Explorer-style folder window (Quick access, search, New folder and a Select Folder button) instead of the old "Browse For Folder" tree. It still opens on the folder already set, or the nearest one above it that still exists.

## [1.00] - 2026-12-11
First release.

### Added
- Join videos: add clips, a folder or drag and drop; move up/down, sort by name, remove, clear; a picture, size, frame rate, codec, sound and length for each clip, and the total length.
- Joins matching clips as they are (FFmpeg concat demuxer, no re-encoding); when they differ, says which clips and why, and converts them to match the clip you choose.
- Save as filled in as "<first clip> (joined)", with Clear and Browse.
- Split a video: preview with play/pause, back/on 5 seconds and a slider; Add cut here or a typed time; every N minutes; N equal parts.
- Parts list with start, end and length; leave out, put back, merge with next, clear cuts.
- Quick cuts (copied as they are) or exact cuts (re-encoded); parts saved as "<name> part 1" beside the video or in a folder you pick.
- Progress bar with Cancel; never overwrites without asking (replaced files go to the Recycle Bin); keeps the PC awake while working.
- Finds FFmpeg by itself (beside the app, PATH, winget, Scoop, Chocolatey) or in Settings.
- Light, dark or the same as Windows; slim scroll bars; Help (F1) and About; remembers the window's size and place.