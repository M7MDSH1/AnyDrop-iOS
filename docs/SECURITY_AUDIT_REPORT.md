# AnyDrop iOS security and stability audit

Audit ran on 12 and 13 December 2026 (Riyadh). The v0.5.0 baseline is
`2808e7fa2786c3e6a1dc8adb07d9723c80a4f0d2`. Scope includes both iOS targets, Swift/ObjC/Python
and JavaScript integrations, fixture server, plists, build inputs, release workflow, reachable Git
history and the packaged application. The audited candidate is `2e409be60561081d7bb27246fd41f85a97d100f9`. Application sources match the prior verified build at `3e00009c417b1e9c656572e7e780f2644ff1f305`. [Pull request #3](https://github.com/M7MDSH1/AnyDrop-iOS/pull/3).
Review used the storage, network, platform, code and privacy
controls in [OWASP MASVS](https://mas.owasp.org/MASVS/) and [MASTG](https://mas.owasp.org/MASTG/).

## Changes at merge

Maintainer review kept the hardening below with these exceptions, so parts of this report describe the branch before review:

- All upstream yt-dlp extractors ship again, including Vimeo, Dailymotion and Google Drive, with their self-tests. The values Gitleaks flagged are public client IDs and keys that yt-dlp publishes and needs. The IPA scan skips `app_packages/yt_dlp`.
- All of the Browser's sign-ins reach the engine's cookie jar, which sends each one only to its own site, so a `youtu.be` link gets youtube.com's sign-in.
- Failures show yt-dlp's own reason again, and bridge failures show their traceback.
- Text that starts with a word and a colon ("Batman: …") is a search again.
- Saved state that no longer decodes counts as empty, as before, instead of stopping the download queue.

## Findings and remediation

| Severity | Finding and impact | Treatment |
|---|---|---|
| High | The bridge temporarily serialized the complete WebKit cookie store into a plaintext file. Interruption could leave reusable sessions in app storage. | Pass matching cookies in memory. Preserve domain, path, expiry and Secure attributes. Retire legacy UUID-named jars on startup. No evidence of past disclosure was found. |
| Medium | User URLs and exception traces could expose private query parameters in diagnostics or exported file metadata. Queue and browser preferences held complete addresses. | Suppress raw extractor diagnostics, fingerprint duplicate sources, remove non-playback query parameters and fragments from page tags, migrate URL-bearing state to backup-excluded protected storage, exclude native resume data from backups, and remove unusable legacy page tags. |
| Medium | The bridge trusted extractor output paths and externally supplied subtitle file tags. | Check direct regular children, reject symbolic links and unsupported output types, validate subtitle identifiers, limit sidecar reads, bound names by UTF-8 bytes. |
| Medium | Indirect network destinations and redirects had no application-level limits in the Python engine. | Limit transport to HTTP(S), check resolved connection candidates, constrain local access to the explicitly selected local origin, retain normal TLS checks. |
| Medium | Runtime downloads lacked enforced digests and workflow actions used moving tags. | Pin both action SHAs, disable persisted checkout credentials, verify the upstream iOS framework and both wheels before use. |
| Medium | Baseline packaged Python 3.15.2 with OpenSSL 3.5.9 in its TLS module. The OpenSSL 3.5 advisory list includes fixes in 3.5.10. | Adopt the PSF 3.15.3 binary, independently match its published digest, and inspect the device TLS module for 3.5.10. |
| Low | External links accepted more than the documented route, and the share pasteboard could synchronize across devices. | Validate the route and web destination, restrict release pages to the repository, set local-only expiring share clipboard items. |
| Low | Large transfers, subtitle parsing and temporary artifacts had limited app-level bounds. The baseline IPA shipped compiled Python test extensions. | Apply an 8 GiB per-download limit, reserve free space in the foreground engine, cap subtitle reads at 4 MiB, exclude the test extensions, and inspect packaged IPAs in CI. |
| High (release decision) | An expanded baseline IPA scan found fixed provider credential material inside the pinned upstream wheel. Some values participate in authentication or signing. No account ownership, current validity or privileges were verified. | Remove 1,829 extractor self-test declarations, compiled tests and packaged test directories. The device and simulator packaging steps now omit the 50 flagged runtime modules and 23 dependent modules. The filtered wheel loaded all 1,573 remaining registered extractor classes, down from 1,753, and passed a redacted Gitleaks scan. The workflow repeats scanning on the expanded IPA. |
| High (upstream availability) | OSV identified five advisories on the exact Expat 2.11.0 revision, including three High ratings involving declarations or internal entities. | The pinned yt-dlp input paths use ElementTree. Its restricted parser rejects document types before the internal subset and bounds XML size. CPython seeds Expat from its interpreter hash secret. The vendor library still carries the version-level alerts. |
| Medium | The PSF distribution includes an optional XZ 5.6.4 codec with upstream security advisories. | Removed this unused native extension from both builds and added an IPA check for its absence. |
| Informational | Explicitly saved media, titles and page paths are personal data. An OS background session can follow HTTPS redirects while the app is suspended. | See residual risks and device checks below. |

The audit identified zero confirmed Critical findings and zero AnyDrop-owned or developer credentials.
The prior binary contained provider material of unverified validity. Provider owners control any
rotation decision. The candidate build excludes the flagged modules.

## Site compatibility and credential-free alternatives

Host checks retrieved the original 122,596-byte MP4 from an explicit download link, a link with an opaque file ID with a media Content-Type, and an opaque URL served as a named attachment. A separate controlled page produced two selectable media entries.

Some site-specific page links, including Vimeo, Dailymotion and Google Drive sharing pages, lose their dedicated extractor. Supported pages with ordinary HTML media and direct media links remain available. The app also recognizes a publisher's explicit HTML download link and uses the usual transport checks to fetch the media. If a page offers several files, select the desired item. A publisher can require sign-in, disable downloads or expire a direct link. For player or sharing URLs, availability depends on the publisher exposing a downloadable file.

- For Vimeo, use the download offered by the creator and its file link. [Vimeo Help](https://help.vimeo.com/hc/en-us/articles/12426502581265-How-to-download-a-video-on-Vimeo)
- For a downloadable Drive file, use a download URL the owner made available to the signed-in user. [Google Drive downloads](https://developers.google.com/workspace/drive/api/guides/manage-downloads)
- For Dailymotion content that the publisher controls, use an authorized, time-limited media URL if the publisher provides one. The app does not request a publisher API token. [Dailymotion stream URLs](https://developers.dailymotion.com/reference/generate-time-limited-stream-url)

## Privacy and trust boundaries

- Browser pages, their subresources and cookies use WebKit. HTTP sites are supported through
  `NSAllowsArbitraryLoadsInWebContent`. Native ATS has no global exception. The embedded Python
  runtime uses its own trust store and supports user-selected HTTP sources. An HTTP site can see
  its traffic in cleartext on the network. Browser searches use Google, media searches use YouTube,
  and the translation feature loads Google Translate when enabled.
- Media extractors, media CDNs, thumbnail hosts and subtitle providers receive the requests required
  by the selected media. Site cookies accompany matching requests according to their policy. The
  system background session disables shared credential/cookie storage. GitHub's releases API
  receives version checks. No app-operated history upload or telemetry endpoint was identified.
- App documents are deliberately visible in Files. Photos uses add-only authorization. Export to Files
  uses a document picker and user-selected destination. A journal records Photos submissions before
  destructive cleanup. App-owned URL state uses iOS protection until first unlock. OS-managed WebKit
  data stays in WebKit. AnyDrop has no app-owned account password or API key requiring a Keychain entry.
- Source review found no app-built shell command containing media input. iOS uses AVFoundation for
  joins, edits and playback. No bundled ffmpeg executable, Swift package graph or npm distribution.
  The isolated interpreter loads packaged code and wheels. Plugins, script runtimes, extractor disk
  caches and startup-file execution from the application package directories are disabled.
- CI uses read-only contents permission, controlled media, a fresh macOS runner and an unsigned
  device build. Build and test evidence is uploaded with limited retention. Public CI logs contain
  toolchain and runner paths. The workflow has no release publishing or external signing write access.

## Evidence before the changes

| Check | Result | Evidence |
|---|---|---|
| Baseline simulator build and execution | PASS | 39 unit/integration cases passed, 2 optional fixtures skipped, 18 UI cases passed on the exact baseline. [Actions run](https://github.com/M7MDSH1/AnyDrop-iOS/actions/runs/48597932467) |
| Baseline unsigned device build | PASS | Same run. API archive digest verified before extraction. Inspected 5,892 IPA entries, SHA-256 `85cc127a1634ece502f450bbe6856b793133ef55f736e940305afc5886d0ee24`. Confirmed app, share extension, Python, add-only Photos and web-only ATS exception. Compiled CPython test modules found. |
| Secret scanning | PASS | Gitleaks 8.30.1 with 100% redaction. Both directory scan and git scan with all reachable refs returned zero findings. Git scan reported 34 commits with patches. No signing file or developer home path found in the checked source. Fixture login cookie is synthetic. |
| Baseline expanded IPA secret scan | FAIL | Gitleaks scanned 22.02 MB of eligible content. All 95 indicators originated in the upstream extractor package. They include 21 source fixture hits and 2 compiled duplicates. Remaining implementation hits include client identifiers and credential-like constants. No live authentication attempts were made. |
| Published v0.5.0 IPA secret scan | FAIL | Downloaded and verified the release asset's SHA-256 `3dd347107a9ab41c480ef3add9b8f95dfc3e911fdb345a88cc9d0aa7128fc024`. The same 95 rule and file locations were present. They all belong to the upstream extractor package. [Published release](https://github.com/M7MDSH1/AnyDrop-iOS/releases/tag/v0.5.0) |
| Runtime distributions | PASS | pip-audit 2.10.1 checked yt-dlp 2026.12.6 and certifi 2026.11.20. No known advisories for these two exact distributions. The IPA contains only those two wheel distributions. |
| Local engine regression | PASS | On the host, the packaged wheel versions retrieved page, DASH, subtitle and authenticated fixture metadata. Authenticated download matched all 122,596 fixture bytes. |

Dependency details are available from the [PSF iOS archive and SHA-256](https://www.python.org/downloads/release/python-3153/),
[OpenSSL 3.5 advisories](https://openssl-library.org/news/vulnerabilities-3.5/),
[yt-dlp security advisories](https://github.com/yt-dlp/yt-dlp/security/advisories).
The PSF framework digest was `0b397be1701f9a82169a0105fb726ec094b42cf0c8e8e53a0a23eb459481278e`.

The PSF iOS recipe lists libffi 3.4.7, mpdecimal 4.0.0, zstd 1.6.0, XZ 5.6.4 and OpenSSL 3.5.10.
The CPython source SBOM identifies Expat 2.11.0 and the HACL* revision. Mach-O inspection shows
SQLite, bzip2 and zlib use iOS system libraries. OSV commit queries for CPython, OpenSSL, zstd,
libffi and HACL* returned no matches. XZ returned no OSV matches at its tag, but upstream lists
applicable issues and the codec was removed. No comprehensive database result was available for
mpdecimal or the user's OS libraries.
[PSF recipe](https://github.com/python/cpython/blob/v3.15.3/Platforms/Apple/__main__.py),
[CPython SBOM](https://github.com/python/cpython/blob/v3.15.3/Misc/sbom.spdx.json),
[XZ advisories](https://tukaani.org/xz/),
[Expat advisory tracker](https://security-tracker.debian.org/tracker/source-package/expat).

Expat alerts on this revision are CVE-2026-137951, CVE-2026-137992, CVE-2026-139881,
CVE-2026-141595 and CVE-2026-141596. The app input restriction addresses declarations and entity
processing. The CPython source initializes Expat's salt explicitly. Upgrade the PSF runtime when
a patched Expat ships, and revalidate all XML call sites whenever yt-dlp changes. The parser check
uses a benign document type declaration. Network metadata and compressed HTTP replies have a
32 MiB memory bound per whole-body read or decoding layer. Ordinary media transfers stream.

The engine extracted from the extended IPA loaded 1,573 registered extractors and downloaded an authorized HTTPS fixture. Its 122,596 bytes matched the original. The simulator test server recorded both resumed HTTP 206 responses and the expected authenticated and denied requests from the synthetic login fixture.

A separate host test interrupted a controlled 268,558,052-byte transfer after 4 MiB. The embedded
engine code requested the remaining range, and the completed file matched SHA-256
`1a0f77e0be1a20ee0fa6155a009f96291a24f1b5e6789e78d04d888dcc697d6a`.

## Validation scope and remaining risks

The release configuration remaps checkout paths in app code and limits testability to Debug.
The app and package resources contain source without host-generated Python bytecode. The extended IPA carried CI runner object paths in the app and extension symbol string tables and build paths in vendor resources. The app and extension binaries contained no matching absolute app source file paths.

The revised CI runs the existing XCTest and UI suites and sends both previously optional transfer
fixtures to XCTest. The large fixture is a valid repository MP4 with a 256 MiB padding box. The
transfer is checked by SHA-256. On this Windows host Xcode and an attached iPhone are unavailable.

| Check | Current result |
|---|---|
| Initial post-change simulator suite | PASS — 45 tests and 18 UI cases passed. A separate UI test confirmed Photos denial preserves the video and that the system file picker completes. The first host-side audit could not locate the external copy to verify its bytes. [Actions run](https://github.com/M7MDSH1/AnyDrop-iOS/actions/runs/49011394908) |
| Extended simulator suite | FAIL — 47 XCTest cases and 17 UI cases passed, and one UI case missed the translation offer. XCTest spent 60 seconds waiting for the app to idle after successful page loading. The offer previously expired after 12 seconds. It now remains until the user dismisses it, acts on it or navigates. [Actions run](https://github.com/M7MDSH1/AnyDrop-iOS/actions/runs/49014864634) |
| Extended unsigned IPA | PASS — built arm64 for iOS 18 or later, passed CI and independent local inspection, contained 4,375 entries and produced zero Gitleaks indicators in the expanded payload. |
| Simulator build and complete regression suite on the audited candidate | PASS — Xcode 26.6 built and ran 47 unit and integration cases, 18 primary UI cases and one separate deny-and-export case. All 66 passed. Both large-transfer and extracted-transfer checks ran. [Successful Actions run](https://github.com/M7MDSH1/AnyDrop-iOS/actions/runs/49029933233) |
| Candidate release IPA | PASS — arm64 release build with 4,375 entries. Confirmed app, share extension, add-only Photos, web-only ATS, Python 3.15.3 and OpenSSL 3.5.10. Verified GitHub artifact archive SHA-256 `1e64cd9046f9bd99609e70a405596681b25f0a9ee9bde58d8f6e5cf0f0203408` and IPA SHA-256 `5f19c5b0dc85aa91fb1c7aab60822039ca161edc440af659db78310a6aa16be8` independently. Gitleaks matched zero indicators in CI and in the downloaded extraction. [CI artifact](https://github.com/M7MDSH1/AnyDrop-iOS/actions/runs/49029933233/artifacts/16641875258) |
| Working tree and reachable Git history at the audited candidate | PASS — Gitleaks 8.30.1 redacted scan returned zero indicators across the worktree and 44 commits with patches. |
| Native Files export and denied Photos | PASS — with add-only access denied, saved the video through the native picker to a separate folder visible in Files. The exported and original files both matched the fixture byte for byte. The earlier independent check failed because tapping a filename left the picker in its parent folder. The final test opens the folder tile. [Candidate Actions run](https://github.com/M7MDSH1/AnyDrop-iOS/actions/runs/49029933233) |
| Physical install, free Apple ID signing, lifecycle and Sideloadly | BLOCKED — pending a physical iPhone |
| Production device packet capture, Instruments peak memory, physical constrained-disk and permission-revocation tests | NOT TESTED |
| Live provider validation for the removed extractor sites | NOT TESTED — verified the publisher-link fallback using authorized fixtures. |
| App-owned password storage, production shell execution and paid signing capabilities | NOT APPLICABLE |

Web browsing intentionally reaches destinations the user opens. The system owns routing during
background transfers. On-device local-network prompts, redirected transfers and storage pressure
during suspension need device observation. Exported metadata can retain sensitive values in URL path segments, allowed playback parameters or user-chosen titles. Already exported copies are outside the app's
control. Photos/iCloud and Files providers may sync according to user settings. Media parsing
also relies on the installed iOS version. No claim of a complete traffic capture or exhaustive
native-transitive advisory scan is made.

## Required regression matrix

The matrix records 26 passes within the stated test environments and one hardware blocker. Device-specific risks and the sign-off procedure follow.

| Feature | Status | Evidence |
|---|---|---|
| 1. Application launch and initialization | PASS | Multiple UI launches. The runtime test reads versions inside the app. |
| 2. URL validation | PASS | Address-bar, direct transfer and handoff tests. |
| 3. Metadata extraction | PASS | DASH choices, languages, multi-video pages and a publisher's download link. |
| 4. Video downloads | PASS | Embedded engine DASH and progressive MP4. URLSession MP4 and MKV. |
| 5. Audio downloads | PASS | Separate DASH audio and the player audio-only flow. |
| 6. Subtitle downloads | PASS | WebVTT, SRT, embedded subtitle cues and native direct transfer. |
| 7. Queue management | PASS | Queued multi-item post, duplicate handling and retained progress. |
| 8. Pause, resume, cancel and retry | PASS | UI pause and relaunch, engine cancel and partial resume. On the host, the same job retried after the fixture became available. |
| 9. Video and audio playback | PASS | AVFoundation track checks and UI playback-state assertions. |
| 10. Local media library | PASS | Filtering, editing, compression, playlists, audio and duplicate handling. |
| 11. Media and subtitle integrity | PASS | SHA-256 comparisons for direct files, exact bytes for the publisher link, subtitle text and timing. |
| 12. Save to Photos | PASS | Add-only Photos, including automatic Photos-only and dual destinations on the simulator. |
| 13. Export to Files | PASS | The native picker saved an exact MP4 copy to a new folder under AnyDrop in Files. The original stayed in the Library and retained the same bytes. SRT and VTT preparation passed separately. External-provider and device checks are pending. |
| 14. Portrait and landscape | PASS | Both landscape orientations and portrait. Deck choice and browser draft persisted. |
| 15. Full-screen playback | PASS | Rotated full-screen video with subtitles and controls. |
| 16. Arabic RTL | PASS | Arabic tab navigation, handoff, library and rotation. |
| 17. English LTR | PASS | English Deck, browser, player, library and settings. |
| 18. Light and dark modes | PASS | Dark simulator run and light Deck verified from captured screens. |
| 19. Permission handling | PASS | Add-only grant and separate denied Photos flow, preserving the user's video. |
| 20. Network interruption | PASS | Host foreground engine resumed a real interrupted HTTP response at byte 4,194,304. Completed checksum verified. Device radio handoff remains pending. |
| 21. Restart and recovery | PASS | UI termination and relaunch with a paused download, plus journal recovery from interrupted Photos submission. |
| 22. Large downloads | PASS | 268,558,052-byte fixture, streaming SHA-256 verification on the host and in the native transfer test. |
| 23. Invalid or unsafe URLs | PASS | Unsupported schemes and malformed app handoff rejected by regression tests. |
| 24. Filename and path validation | PASS | Direct regular child-file checks, unsafe punctuation, UTF-8 filename bound and rename containment. |
| 25. Storage and memory management | PASS | Host refused simulated 64 MiB free space before writing, then completed a 256 MiB transfer. Observed host working set rose from 61.4 to 71.4 MiB. iPhone pressure and Instruments profiling remain pending. |
| 26. Background transfers | PASS | Simulator background URLSession delivered direct MP4, MKV and SRT and the progressive URL retrieved from a page. Physical screen-lock and suspension remain pending. |
| 27. Free Apple ID and Sideloadly installation | BLOCKED | Requires a physical iPhone and user signing identity. The arm64 unsigned IPA was inspected separately. |

## Reproduction and hardware sign-off

Use a fresh macOS checkout. Run `bash scripts/setup.sh`, then `xcodegen generate`.
The iOS workflow records the exact simulator selection, fixture setup and environment. Run
`xcodebuild test -project AnyDrop.xcodeproj -scheme AnyDrop -destination "id=$UDID" -resultBundlePath out/Tests.xcresult`
while the controlled fixture server is running. For the device archive run
`xcodebuild build -project AnyDrop.xcodeproj -scheme AnyDrop -configuration Release -destination generic/platform=iOS -derivedDataPath build CODE_SIGNING_ALLOWED=NO`,
then run `bash scripts/package-ipa.sh build/Build/Products/Release-iphoneos/AnyDrop.app out/AnyDrop-unsigned.ipa`.
Finally, inspect the IPA with `python3 scripts/audit-ipa.py out/AnyDrop-unsigned.ipa` and scan the
expanded payload with Gitleaks 8.30.1 at 100% redaction.

On a physical iPhone, sign and install this IPA with a free Apple ID in Sideloadly. Launch after
trusting the development profile. Download an authorized MP4 with an SRT or VTT, test playback,
rotate the device, save to Photos and export the sidecar to Files. Repeat transfer with screen lock,
backgrounding, relaunch, network loss and low space. Record model, iOS version, peak memory and
pass/fail per operation. Physical-device sign-off is pending. No attached iPhone was identified by Windows.

## Release decision

**CONDITIONAL PASS — Ready for Further Testing.**

The candidate ran successfully on the iOS simulator, produced an inspected arm64 IPA and passed the source and artifact credential scans. The restricted media parser mitigates the identified Expat exposure in the audited app paths while the dependency retains version-level advisories. Physical free Apple ID signing, device lifecycle, third-party Files providers and on-device instrumentation remain pending.
