# AnyDrop for iPhone

An early iPhone port of [AnyDrop](https://github.com/M7MDSH1/AnyDrop) (Android), for developers to try.

**Status: step 1, the proof.** It checks three things: yt-dlp (the download engine) runs inside an iPhone app, video and audio that come separately get joined, and the result plays. There is no real app yet, only one screen where you paste a link.

## Read this first

- **Never run on a real iPhone.** It is built and tested only in the iPhone Simulator on GitHub's Macs ([Actions](../../actions)).
- **Real sites are untested.** The tests use a made-up video. YouTube, TikTok, Instagram and others may not work.
- **Not on the App Store or TestFlight.** Apple doesn't allow apps that download from these sites.

## Try it (Mac with Xcode 26)

```sh
brew install xcodegen
scripts/setup.sh        # Python for iOS (python.org) and yt-dlp
xcodegen generate
open AnyDrop.xcodeproj
```

Run it on a simulator, or on your iPhone with your own Apple ID: pick your team under Signing & Capabilities, and change the bundle ID if Xcode says it's taken.

## How it works

- Python 3.15 for iOS (from python.org) runs yt-dlp inside the app.
- iOS apps can't start other programs, so there is no ffmpeg. When video and audio come separately, yt-dlp downloads both and the app joins them with Apple's AVFoundation, without re-encoding.

If you run it on a real iPhone, please open an issue and say what happened.
