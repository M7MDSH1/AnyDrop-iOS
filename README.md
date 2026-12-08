# AnyDrop for iPhone

An early iPhone port of [AnyDrop](https://github.com/M7MDSH1/AnyDrop) (Android), for developers to try.

**Status: v0.2.** Paste a link, or share it to AnyDrop from another app. Pick a quality and download it. Then play it, save it to Photos or Files, or share it. In English and Arabic, light and dark, with the Android app's look.

## Read this first

- **Never run on a real iPhone.** It is built and tested only in the iPhone Simulator on GitHub's Macs ([Actions](../../actions)). If you run it on a phone, please open an issue and say what happened.
- **Real sites are untested.** The tests use made-up videos. YouTube, TikTok, Instagram and others may not work.
- **Not on the App Store or TestFlight.** Apple doesn't allow apps that download from these sites.

## Install the .ipa (no Mac needed)

1. Download the .ipa from [Releases](../../releases). Builds newer than the last release are under [Actions](../../actions) (latest green run, **AnyDrop-unsigned-ipa**); those need a GitHub login and are kept for 30 days.
2. Sideload it with [Sideloadly](https://sideloadly.io), [AltStore](https://altstore.io) or [SideStore](https://sidestore.io) using your own Apple ID; they sign it for you. With a free Apple ID it has to be signed again every 7 days, and it uses 2 of the 10 App IDs such an account gets per week (the share extension needs its own).
3. On iOS 16 or later, turn on Developer Mode when iOS asks (Settings › Privacy & Security).

## Build it yourself (Mac with Xcode 26)

```sh
brew install xcodegen
scripts/setup.sh        # Python for iOS (python.org) and yt-dlp
xcodegen generate
open AnyDrop.xcodeproj
```

Run it on a simulator, or on your iPhone with your own Apple ID: pick your team under Signing & Capabilities for both AnyDrop and AnyDropShare, and change the bundle IDs if Xcode says they're taken.

## What works, and what doesn't yet

- **Joining picture and sound.** YouTube and most big sites send them separately; AnyDrop joins them on the phone without re-encoding. Only H.264 and HEVC are offered, so YouTube tops out around 1080p for now.
- **No ffmpeg.** iPhone apps can't start other programs. So there is no converting (no MP3), and videos that only come as MPEG-TS (some HLS) can't be saved yet. AnyDrop says so when that happens.
- **Keep AnyDrop open while it downloads.** iOS pauses apps soon after they leave the screen, so the screen stays on while a download runs.
- **Sharing to AnyDrop takes two taps.** iOS doesn't let share extensions open their app, so AnyDrop copies the link and asks you to open AnyDrop and tap Paste. Apps and Shortcuts can open `anydrop://add?url=<link, percent-encoded>` to go straight to the choices. The share sheet part has never run anywhere, not even in the Simulator: it is only built and packaged.
- **The Browser is basic.** One page at a time, Back, Forward, Reload, a desktop-site switch, and Download, which hands the page to the quality choices. Ads are blocked with the Android app's list of ad servers; a blocked request fails, so a site that checks for its ads can tell. No tabs, history or bookmarks yet.
- **One video per link.** A playlist, or a post with several videos, gives only its first one for now.
- **Where the files go.** They are in the Files app under On My iPhone › AnyDrop.

## How it works

- Python 3.15 for iOS (from python.org) runs yt-dlp inside the app (`app/anydrop_engine.py`).
- Apple's AVFoundation joins the picture and sound into one MP4 (`AnyDrop/Engine/Joiner.swift`).
- Other apps hand links over as `anydrop://add?url=<link>`, percent-encoded. That works from Shortcuts too.
- CI (`.github/workflows/ios.yml`) runs the unit tests and UI tests in the Simulator on made-up test media (`scripts/make-fixtures.sh`), recording the screen, then builds the unsigned .ipa on the same Mac.
