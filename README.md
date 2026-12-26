# DiskRush

![DiskRush: see what's heavy on your Mac](assets/diskrush-hero.jpg)

**See what's heavy on your Mac.** DiskRush draws your disk as glass bubbles,
sized by the space things take. Click into a folder, spot the big stuff and
move it to the Trash, or uninstall an app along with the files it leaves
behind. It's free, and nothing leaves your Mac.

**[Download DiskRush](https://github.com/pratikjaiswal1998/diskrush/releases/latest/download/DiskRush.dmg)**
for Intel and Apple Silicon Macs with macOS 14 or later. macOS asks you to
allow it the first time you open it: see [Install](#install).

## Headline features

### A map you can fly through

Every folder is a glass bubble with its contents inside, so you can see what
fills it before you open it. Click a bubble to zoom in. Pinch, press Esc or use
the path at the top to come back out. Colors tell you what's what: video,
photos, apps, developer files, AI models and archives.

![Flying into the Movies folder and back out: each folder is a glass bubble that shows what's inside](assets/zoom.webp)

### Biggest files first

Switch to **Biggest files** to see the biggest files and apps from 50 MB up in
one view, wherever they're hiding. Narrow it down by kind, age, size or name,
and tick what you don't need.

### Trash it, or put it back

What you tick waits in a review card with its size, so there are no surprises.
One click moves it all to the Trash, and the next card has a **Put back** button
in case you change your mind. DiskRush can't delete anything for good, macOS's
own files are locked, and riskier items come with a warning.

![The review card: three items, 77.6 GB, ready to move to the Trash](assets/review.webp)

### Uninstall apps, leftovers too

Open **Apps** to see the apps you've installed, with their size and when you
last opened them. Pick one, and DiskRush finds the settings, caches and other
files it keeps in your Library folders. What clearly belongs to the app is
ticked. What only shares its name, or what other apps can use too, stays
unticked until you say so.

One click moves the app and the ticked files to the Trash, and **Put back**
returns them all. If the app is open, it's asked to quit first, never forced.

![An app's card: its size, the files it left, and one button that moves it all to the Trash](assets/apps.webp)

macOS lets only an administrator remove some apps, such as those from the App
Store. You move those to the Trash in Finder, and DiskRush then offers the files
they left.

### Sizes you can trust

Sizes are the space things really take on your Mac. A file with several names
counts once, files that are only in iCloud stay there, and when copies share
storage the review card says how much you'd really get back. When you scan the
whole disk, what DiskRush can't read gets its own bubble instead of going
missing.

## Install

1. [Download DiskRush.dmg](https://github.com/pratikjaiswal1998/diskrush/releases/latest/download/DiskRush.dmg),
   open it and drag **DiskRush** to **Applications**.
2. Open DiskRush. The app isn't notarized by Apple yet, so macOS blocks the
   first launch. Click **Done**, not **Move to Trash**.
3. Open **System Settings › Privacy & Security**, scroll down to **Security**,
   click **Open Anyway** next to DiskRush and confirm.

Requires an Intel or Apple Silicon Mac with macOS 14 or later, which covers
most Macs from 2018 on. Changes are listed in [CHANGELOG.md](CHANGELOG.md).

### Let DiskRush see everything

macOS keeps Mail, Photos and many apps' data closed until you turn on **Full
Disk Access** for DiskRush. Without it, that space shows up as "Hidden or not
readable", and some of the files an app left can't be found. Click **Open
Settings** in DiskRush, then:

- **macOS 27.3 or later:** open **Full Disk Access**, click **+** and add
  DiskRush. Choose **Bypass System Protections**, click **OK** next to each item
  and then **Turn On Full Disk Access**. Then open DiskRush again. macOS shows
  these warnings for almost every app that needs this access.
- **Older versions:** turn on **DiskRush** in the list and let macOS reopen it.

DiskRush only reads names, sizes and dates there. After an update macOS may
forget the setting: turn it off and on again, or remove DiskRush from the list
and add it again.

## Everything else

- Scan the whole disk, your home folder or any folder, on an external disk too
- A list beside the map, with the same selection and sizes
- Your apps by size, by name or by when you last opened them
- Quick Look (Space) and Show in Finder (right-click) for any item
- A warning before an iCloud file goes to the Trash, because that removes it
  from iCloud too
- Fast: a MacBook Pro with M5 Pro reads 1.35 million files in about 3 seconds

### Keyboard

| Keys | What they do |
| --- | --- |
| ⌘R | Scan again |
| ⌘[ and ⌘] | Back and forward |
| Esc or ⌘↑ | Up to the folder above |
| ↑ and ↓ | Move through the list |
| Return | Open a folder, or select a file |
| Space | Quick Look |
| ⌘A | Select everything that can go to the Trash |
| ⌘⌫ | Review the selection, or uninstall the chosen app |

## Privacy

Everything runs on your Mac. A scan reads the names, sizes and dates of your
files, never what's inside them. For the list of apps, DiskRush also reads each
app's own description and signature, and asks macOS when you last opened it.
Quick Look and the small previews in Biggest files are drawn by macOS, on your
Mac. There's no account, no tracking and no networking code in the app, and
your scans aren't saved.

## Tech Stack

- Swift 6 with SwiftUI, and AppKit and Core Animation for the bubbles
- A parallel scanner built on `getattrlistbulk`, one worker per processor core
- A circle-packing layout that shows each folder's contents inside it
- No third-party code

## Building

```bash
./scripts/package.sh   # builds the universal app and dist/DiskRush.dmg
```

Or open `DiskRush.xcodeproj` in Xcode 26 or later and press Run. The app's name
and identifier are in `Config/App.xcconfig`. Your own signing goes in
`Config/Local.xcconfig`, which git ignores.

Every push is built and tested on Intel and Apple Silicon Macs with macOS 15
and 26, and on Apple Silicon with macOS 27. Releases are tagged `vX.Y.Z`.
