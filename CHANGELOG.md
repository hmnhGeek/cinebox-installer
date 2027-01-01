# Changelog

All notable changes to the CineBox installer and standalone build tooling are recorded here. Every commit adds an entry under **Unreleased**; entries move under a version heading when a release is cut.

## Unreleased

## 2.7.0 - 2027-01-01

Release of CineBox 2.7.0.

- The build also fails if a wishlist picture folder (`wishlist-profiles`) ends up inside the distribution.

## 2.6.1 - 2026-12-30

Release of CineBox 2.6.1.

- The build removes its app folder and zip once the installer is made, leaving only the installer. `-NoInstaller` still keeps them.

## 2.6.0 - 2026-12-29

Release of CineBox 2.6.0.

- The installed app keeps added metadata providers in its data folder, so updates keep them. Uninstall can remove them as a separate choice (`-DeleteProviders`).

## 2.5.0 - 2026-12-28

Release of CineBox 2.5.0.

## 2.4.0 - 2026-12-27

Release of CineBox 2.4.0.

## 2.3.0 - 2026-12-26

Release of CineBox 2.3.0.

## 2.2.0 - 2026-12-25

Release of CineBox 2.2.0.

## 2.1.0 - 2026-12-24

Release of CineBox 2.1.0.

### Changed
- The tray menu keeps controlling LAN mode after CineBox restarts itself to apply a restore.

## 2.0.0 - 2026-12-23

Release of CineBox 2.0.0: the Windows app and its build checks support user accounts.

**After updating from 1.8.0:** close any open CineBox tabs, open CineBox again and press Ctrl+F5. The browser can otherwise show the old screen, which says it could not load collections.

### Changed
- The build also fails if a profile picture folder (`user-profiles`) ends up inside the distribution.
- The start-up and build checks allow for sign-in: a fresh install must ask for the administrator account and keep the library closed until then.

## 1.8.0 - 2026-12-22

Release of CineBox 1.8.0.

### Changed
- The build now fails if a studio banner folder (`studio-profiles`) ends up inside the distribution.

## 1.7.0 - 2026-12-21

No changes to the installer. The version is aligned with the CineBox 1.7.0 release (merging of duplicate actors).

## 1.6.0 - 2026-12-21

Adds LAN mode to the tray menu. CineBox always starts on this computer only, so anyone who used the old network option now turns on LAN mode each time.

### Added
- LAN mode in the tray menu: turn it on to see the exact address for other devices and the code they must enter, and turn it off to disconnect them.
- The LAN mode window lists the verified devices, with Disconnect for each one and Disconnect all.
- The LAN mode window says when Windows Firewall keeps other devices out, and can allow CineBox for the local network after Windows asks for approval.

### Changed
- The start-up window says "Starting your server...".
- CineBox always starts on this computer only. A network choice saved by an older version, and `CINEBOX_ALLOW_LAN`, are ignored.

### Removed
- The network-access option in the installer. `-AllowLan` and `-LocalOnly` are still accepted but do nothing.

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
