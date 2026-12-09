# Background download PoC

Baseline `v0.4.0` (`0cc7147`). The iOS deployment target is 18.0. Physical iPhone validation is required before releasing or describing background downloads as supported.

## Architecture

The SwiftUI Deck sends downloads to `Store`, which runs one job at a time. The existing engine uses embedded Python and yt-dlp for lookup and file transfer. Swift joins separate streams, converts audio, attaches subtitles, and moves finished files to Documents.

The PoC adds one background `URLSession` for standalone HTTPS MP4, MKV, and SRT URLs. The session identifier stays stable across launches. The app delegate reconnects to the system's session, and the saved Deck queue matches tasks by job ID. The delegate moves successful temporary files into Documents before returning. The Deck uses the existing progress, pause, retry, and removal controls. A new transfer starts from the foreground Deck. MKV and SRT can be shared from Library › All or Files › On My iPhone › AnyDrop.

The existing engine handles playlists, selected audio or subtitle tracks, separate streams, direct video links with known Browser cookies, and jobs with an existing yt-dlp partial. For MP4 and MKV, the foreground app can also retry an authentication or response-format failure with yt-dlp. The PoC adds no background modes or entitlement.

## Platform behavior

- iOS schedules the transfer in a system process. Start time and completion delivery can vary with connectivity, power, and system policy. The app cannot update its UI while suspended. The PoC starts the next queued item when the Deck becomes active again. [Apple background downloads](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)
- An OS termination can be followed by relaunch for session events. Swiping the app away in the app switcher cancels background transfers and prevents automatic relaunch for them. Reopening and retrying is a separate action. A locked phone before its first unlock after restart is outside the tested scope. [Apple background session configuration](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/background(withidentifier:))
- Pause can retain resume data. Reuse depends on byte-range support, a valid validator such as ETag or Last-Modified, an unchanged resource, and the system retaining the partial file. Otherwise retry can start over. Expiring URLs, storage pressure, redirects that change the request, or a server returning an error can still interrupt a background transfer. [Apple resumable transfers](https://developer.apple.com/documentation/foundation/pausing-and-resuming-downloads)
- The native route requires a direct HTTPS link with a supported path extension. It uses system TLS validation. HLS, DASH, separate streams, DRM, and requests requiring site-specific credentials or headers are outside the native path. The existing foreground engine's capabilities and limitations still apply. MKV is checked as a file transfer. Standalone SRT is saved as a separate file.

## iOS 26 continued processing

`BGContinuedProcessingTask` is available from iOS 26 for foreground, user-initiated work that may need to continue after backgrounding. iOS can queue or decline the request according to its submission strategy. Continued processing reports progress in a system Live Activity, can be cancelled, and can expire under resource pressure. It is a candidate for CPU-heavy work such as a user-initiated join or export. The supported API for the transfer itself is the background URLSession, so the PoC does not submit continued-processing requests. No continued-processing task was executed on a device. [Apple continued processing](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados/)

## yt-dlp extraction feasibility

`scripts/check-background-extraction.py` invokes the pinned yt-dlp with `download=False`. The controlled HTML fixture resolves to one progressive MP4 URL. The same check excludes the DASH and HLS fixtures. The native transport test can consume the MP4 URL emitted by the script and verify SHA-256. [yt-dlp embedding](https://github.com/yt-dlp/yt-dlp#embedding-yt-dlp)

For a future production handoff, a chosen format needs one HTTP resource, a URL that remains valid for the expected scheduling window, and any required request headers. Signed URLs, cookies, redirects, separate tracks, post-processing and subtitles need their own compatibility testing. Extraction for arbitrary pages continues through the existing engine in this PoC.

## Build and automated checks

With a configured Xcode installation and XcodeGen, run the existing setup and generate the project.

```sh
bash scripts/setup.sh
xcodegen generate
python3 scripts/serve-fixtures.py
```

Run `AnyDrop` tests on an iPhone Simulator. Set `FIXTURE_HTTPS_BASE` in the test environment to a trusted HTTPS directory that serves the branch's `Fixtures` files, or use the repository CI workflow. The foreground-engine regression tests also use the local fixture server. For independent extraction, with the setup-pinned yt-dlp installed, run `python3 scripts/check-background-extraction.py http://127.0.0.1:8765`.

The repository's CI builds the device app and packages an unsigned IPA. For a signed install, set your Apple development team for the app and share extension in Xcode, resolve any bundle identity collisions, then select your connected iPhone and build. Detach the debugger before lock and suspension tests.

## Physical iPhone acceptance

Run the same matrix on an iPhone running iOS 18 and one running iOS 26 or later, if both are available. Record the hardware model, exact iOS build, git commit, network, timestamps, server response codes, output byte counts, and source and downloaded SHA-256. Record unavailable OS versions as untested.

1. Serve `progressive.mp4`, `background.mkv`, and `background.srt` from a trusted HTTPS endpoint. Paste each link into Deck and choose Download. Confirm exactly one completed file in Library › All and in Files. Copy the files to a computer and run `shasum -a 256` against the served originals. Open the MP4, share the MKV and SRT, and confirm neither file appears as a song.
2. Create or supply a valid MP4 of at least 128 MiB. A generated QA example uses `ffmpeg -stream_loop 1400 -i Fixtures/progressive.mp4 -c copy -fs 134217728 background-large.mp4`. Serve it at a stable HTTPS URL. Throttle the endpoint so the transfer takes several minutes and log cumulative bytes and completion time at the server. Send a Content-Length and preferably support Range plus ETag.
3. Start the large download in Deck, wait for byte progress, go to the Home Screen, and leave AnyDrop there. In a separate run, lock the display after going Home. Keep the device locked past the expected completion time. Verify from server logs that transfer bytes continued and the response finished before AnyDrop was brought back. Then reopen the app, confirm the Deck row clears and compare the completed file's SHA-256. A file appearing only after a new foreground transfer does not pass.
4. Pause the large transfer from Deck, relaunch, and retry it. Check Range requests where the server supports them and verify the final SHA-256. Repeat once with Wi-Fi interrupted and restored. Record a complete restart separately from a resumed transfer.
5. Try swiping the app away during a separate transfer. Record the system cancellation or interruption as a force-quit control. Return to the app and verify the queue gives you a retry path without a duplicate finished file.
6. Check a legacy-only DASH fixture, Browser sign-in, Library playback, sharing, and Arabic in Deck. Record whether the legacy route still behaves as it did at baseline.

Keep Phase 1 open until the locked-device results and checksums are reviewed.
