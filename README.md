<p align="center">
  <a href="https://macloving.app/apps/metadatakit"><img src="Docs/icon.png" width="128" height="128" alt="Metadata Kit app icon"></a>
</p>

<h1 align="center">Metadata Kit for Mac</h1>

<p align="center"><strong>Fix the dates on your photos and videos, in batches.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/metadatakit"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/metadatakit">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Shift, set and copy the dates of photos and videos, fix time zones and locations, and undo any batch.

<!-- screenshot: Docs/screenshot-light.png and Docs/screenshot-dark.png go here once they exist -->

## What it does

Metadata Kit changes the dates of many photos and videos at once. Shift a camera clock that was an hour off, give scanned prints dates a minute apart, read dates from file names such as IMG_20190314_101500.jpg, or copy Date Taken into the dates Finder shows.

It writes the dates photo apps read: EXIF, XMP and IPTC in photos and RAW files, QuickTime dates in videos, XMP sidecar files, and the Finder dates. It can also set or convert the time zone, set or remove the location, and rename files from their dates.

Every file shows its new date before anything is written, and the originals are kept, so any batch can be undone from History.

Use it to:

- Get photos to sort in the right order in Photos, Lightroom and Finder
- Fix a wrong camera clock or time zone across a whole trip in one step
- Give scans and exported files their real dates
- Find photos with missing or conflicting dates

## Features

- **Five ways to fix dates:** Set one date, shift by an offset, number scans a fixed time apart, read dates from file names, or copy one date to the others.
- **Every date that matters:** EXIF, XMP and IPTC in photos and RAW files, QuickTime dates in videos, XMP sidecars and the Finder dates, with time-zone offsets.
- **Preview and undo:** Every file shows its new date before anything is written, and the originals are kept so any batch can be undone.
- **Time zone and location:** Record or convert the time zone by name or offset, and set or remove the GPS location.
- **Finds problems:** Needs Attention lists files with no Date Taken or with copies of a date that disagree, and the inspector shows every date side by side.
- **Mac integrations:** Rename files from their dates, save presets, use Finder's Services menu, or script it with the metadatakit command-line tool.

## Install

1. [Download Metadata Kit](https://macloving.app/download/metadatakit) from macloving.app.
2. Open the disk image and drag Metadata Kit to Applications.
3. Open it. Metadata Kit checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon

## Privacy

- **Network:** Only checks macloving.app for updates. Searching for a place in the Location tool uses Apple Maps.
- **Your data:** Dates are written into the files you choose, on your Mac; nothing is uploaded. Originals of changed files are kept in the app's History folder for 30 days by default so you can undo. There are no accounts, analytics or tracking.
- **AI:** None.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Does it re-encode my photos?

No. Only the metadata changes; the image and video data stay exactly as they were.

### How do I undo a change?

Choose Edit > Undo right away, or open History and undo any batch. Originals are kept for 30 days by default; you can change that in Settings.

### Will Apple Photos pick up the new dates?

Yes, for files you import after changing them. Photos already in a Photos library keep the date Photos stored; change those with Image > Adjust Date and Time in Photos.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/MetadataKit.git
cd MetadataKit
open MetadataKit.xcodeproj
```

Pick the **MetadataKit** scheme, choose your own team under Signing & Capabilities, and press Run.

[Docs/DEVELOPMENT.md](Docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/MetadataKit/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [Diet Image](https://github.com/maclovingapp-org/DietImage): Make images smaller without making them worse.
- [LyricVdo](https://github.com/maclovingapp-org/LyricVdo): Turn a song, its words and a few pictures into a lyric video.
- [Pixelift AI](https://macloving.app/apps/pixeliftai): Makes photos and videos larger and sharper with AI models that run on your Mac's GPU.
- [ReelPull](https://macloving.app/apps/reelpull): Paste a link, pull the video home.

See [all apps](https://macloving.app/apps).

## License

Metadata Kit is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Metadata Kit names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
