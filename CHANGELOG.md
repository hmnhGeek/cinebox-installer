# Changelog

All notable changes to the CineBox installer and standalone build tooling are recorded here. Every commit adds an entry under **Unreleased**; entries move under a version heading when a release is cut.

## Unreleased

## 1.5.0 - 2026-12-20

The installer wording covers photos, and the default build version is aligned with the CineBox 1.5.0 release.

## 1.4.0 - 2026-12-17

No functional changes to the tooling. The default build version is aligned with the CineBox 1.4.0 release (sort menu for collections).

## 1.3.1 - 2026-12-16

New start-up and installer artwork, and the installed version on the start-up window.

### Changed
- New film strip artwork for the start-up window and the installer side panel.
- The start-up window shows the installed CineBox version.

## 1.3.0 - 2026-12-16

No functional changes to the tooling. The default build version is aligned with the CineBox 1.3.0 release (Dashboard, library statistics and PDF report).

## 1.2.1 - 2026-12-15

The default build version is aligned with the CineBox 1.2.1 release.

### Added
- `README.md` stating that the tooling and its branding are all rights reserved, `BRAND.md` reserving the CineBox name, logo and artwork, `SECURITY.md`, and `.github/CODEOWNERS`.

### Changed
- The copyright holder is now named as Himanshu Sharma, linked to the GitHub profile, in the brand policy and README.

## 1.2.0 - 2026-12-13

No functional changes to the tooling. The default build version is aligned with the CineBox 1.2.0 release (hover preview generation rebuilt, Tasks menu, Library maintenance settings).

## 1.1.0 - 2026-12-13

### Added
- The build now bundles FFmpeg 9.1 (`ffmpeg.exe`, `ffprobe.exe` and its licence) inside the app folder, so CineBox needs no separate FFmpeg install. The download is pinned and verified against its SHA-256, cached under `%LOCALAPPDATA%\cinebox-build-cache`, or taken from `-FfmpegZipPath`.
- The launcher points the backend at the bundled tools through `CINEBOX_FFMPEG_DIR` (requires the matching backend change).
- The build smoke test checks that both bundled tools run and the licence ships.

## Baseline (2026-12-13)
- Tooling placed under version control: `standalone-exe` build scripts, launcher and tray menu, installer stub, branding assets, tests.
