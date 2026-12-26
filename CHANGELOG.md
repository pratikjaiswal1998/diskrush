# DiskRush changelog

Notable changes to DiskRush. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow
[Semantic Versioning](https://semver.org/). Releases are tagged `vX.Y.Z`.

## [Unreleased]

## [1.1.0] - 2026-12-26

### Added

- Apps: the apps you've installed, with their size, when you last opened them
  and the files they left around your Mac. One click moves an app and its ticked
  files to the Trash together, with Put back. An open app is asked to quit
  first, never forced.
- What only shares the app's name, or what other apps can use too, starts
  unticked.
- An app that only an administrator may remove goes through Finder, and DiskRush
  then offers the files it left.

### Changed

- On macOS 27.3 and later, DiskRush explains the new way to turn on Full Disk
  Access.

### Fixed

- DiskRush could quit by itself while something was animating.
- The list missed slow clicks, and the first click while another app was in
  front.
- On macOS 26 and later the hint in the search field looked like typed text.

## [1.0.0] - 2026-12-25

The first release.

### Added

- The bubble map: your disk as glass bubbles sized by the space things take,
  each folder showing its contents. Click to go inside, and pinch, press Esc or
  use the path to come back out.
- Biggest files: the biggest files and apps from 50 MB up in one view, with
  filters for kind, age, size and name.
- A review card that moves what you ticked to the Trash, with Put back.
  DiskRush can't delete anything for good, and macOS's own files are locked.
- Sizes as the space things really take. Files that are only in iCloud stay
  there, and the review card says when copies share storage.
- One download for Intel and Apple Silicon Macs with macOS 14 or later.

[Unreleased]: https://github.com/pratikjaiswal1998/diskrush/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/pratikjaiswal1998/diskrush/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/pratikjaiswal1998/diskrush/releases/tag/v1.0.0
