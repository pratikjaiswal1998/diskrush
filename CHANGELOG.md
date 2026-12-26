# DiskRush changelog

Notable changes to DiskRush. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow
[Semantic Versioning](https://semver.org/). Releases are tagged `vX.Y.Z`.

## [Unreleased]

### Added

- Apps: every installed app with its size and the files it left around your
  Mac. One click moves an app and its ticked files to the Trash together, with
  Put back. An open app is asked to quit first, never forced. An app that only
  an administrator may remove goes through Finder, and DiskRush then offers its
  files.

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

[Unreleased]: https://github.com/pratikjaiswal1998/diskrush/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/pratikjaiswal1998/diskrush/releases/tag/v1.0.0
