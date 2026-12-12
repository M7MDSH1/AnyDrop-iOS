# AnyDrop iOS security and stability audit

Audit started on 12 December 2026 (Riyadh). Baseline: v0.5.0 at
`2808e7fa2786c3e6a1dc8adb07d9723c80a4f0d2`. Scope includes both iOS targets, Swift/ObjC/Python
and JavaScript integrations, fixture server, plists, build inputs, release workflow, reachable Git
history and the packaged application. Review used the storage, network, platform, code and privacy
controls in [OWASP MASVS](https://mas.owasp.org/MASVS/) and [MASTG](https://mas.owasp.org/MASTG/).

## Findings and remediation

| Severity | Finding and impact | Treatment |
|---|---|---|
| High | The bridge temporarily serialized the complete WebKit cookie store into a plaintext file. Interruption could leave reusable sessions in app storage. | Pass matching cookies in memory. Preserve domain, path, expiry and Secure attributes. Retire legacy UUID-named jars on startup. No evidence of past disclosure was found. |
| Medium | User URLs and exception traces could expose private query parameters in diagnostics or exported file metadata. Queue and browser preferences held complete addresses. | Suppress raw extractor diagnostics, fingerprint duplicate sources, remove non-playback query parameters and fragments from page tags, migrate URL-bearing state to backup-excluded protected storage. |
| Medium | The bridge trusted extractor output paths and externally supplied subtitle file tags. | Check direct regular children, reject symbolic links and unsupported output types, validate subtitle identifiers, limit sidecar reads, bound names by UTF-8 bytes. |
| Medium | Indirect network destinations and redirects had no application-level limits in the Python engine. | Limit transport to HTTP(S), check resolved connection candidates, constrain local access to the explicitly selected local origin, retain normal TLS checks. |
| Medium | Runtime downloads lacked enforced digests and workflow actions used moving tags. | Pin both action SHAs, disable persisted checkout credentials, verify the upstream iOS framework and both wheels before use. |
| Medium | Baseline packaged Python 3.15.2 with OpenSSL 3.5.9 in its TLS module. The OpenSSL 3.5 advisory list includes fixes in 3.5.10. | Adopt the PSF 3.15.3 binary, independently match its published digest, and inspect the device TLS module for 3.5.10. |
| Low | External links accepted more than the documented route, and the share pasteboard could synchronize across devices. | Validate the route and web destination, restrict release pages to the repository, set local-only expiring share clipboard items. |
| Low | Large transfers, subtitle parsing and temporary artifacts had limited app-level bounds. The baseline IPA shipped compiled Python test extensions. | Apply an 8 GiB per-download limit, reserve free space in the foreground engine, cap subtitle reads at 4 MiB, exclude the test extensions, and inspect packaged IPAs in CI. |
| High (release decision) | An expanded baseline IPA scan found fixed provider credential material inside the pinned upstream wheel. Some values participate in authentication or signing. No account ownership, current validity or privileges were verified. | Remove extractor self-test data and packaged test directories. The device and simulator packaging steps now omit the 50 flagged runtime modules and 23 dependent modules. The filtered wheel loaded all 1,573 remaining extractor classes and passed a redacted Gitleaks scan. The workflow repeats scanning on the expanded IPA. |
| High (upstream availability) | OSV identified five advisories on the exact Expat 2.11.0 revision, including three High ratings involving declarations or internal entities. | The pinned yt-dlp input paths use ElementTree. Its restricted parser rejects document types before the internal subset and bounds XML size. CPython seeds Expat from its interpreter hash secret. The vendor library still carries the version-level alerts. |
| Medium | The PSF distribution includes an optional XZ 5.6.4 codec with upstream security advisories. | Removed this unused native extension from both builds and added an IPA check for its absence. |
| Informational | Explicitly saved media, titles and page paths are personal data. An OS background session can follow HTTPS redirects while the app is suspended. | See residual risks and device checks below. |

No confirmed Critical finding. No AnyDrop-owned or developer credential was identified. The prior binary contained provider material of unverified validity. Provider owners control any rotation decision. The new build excludes the flagged implementations. No history rewriting,
credential rotation, new paid capability, analytics SDK, third-party signing service or signing secret.

## Site compatibility and credential-free alternatives

Some site-specific page links, including Vimeo, Dailymotion and Google Drive sharing pages, lose their dedicated extractor. Supported pages with ordinary HTML media and direct media links remain available. The app also recognizes a publisher's explicit HTML download link and uses the usual transport checks to fetch the media. If a page offers several files, select the desired item. A publisher can require sign-in, disable downloads or expire a direct link. A player or sharing URL alone does not guarantee access to a downloadable file.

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
| Runtime distributions | PASS | pip-audit 2.10.1 checked yt-dlp 2026.12.6 and certifi 2026.11.20. No known advisories for these two exact distributions. The IPA contains only those two wheel distributions. |
| Local engine regression | PASS | On the host, the packaged wheel versions retrieved page, DASH, subtitle and authenticated fixture metadata. Authenticated download matched all 122,596 fixture bytes. |

Dependency references: [PSF iOS archive and SHA-256](https://www.python.org/downloads/release/python-3153/),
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

A separate host test interrupted a controlled 268,558,052-byte transfer after 4 MiB. The embedded
engine code requested the remaining range, and the completed file matched SHA-256
`1a0f77e0be1a20ee0fa6155a009f96291a24f1b5e6789e78d04d888dcc697d6a`.

## Validation scope and remaining risks

The release configuration remaps checkout paths in app code and limits testability to Debug. Third-party source examples and toolchain build paths can still occur in vendor resources.

The revised CI runs the existing XCTest and UI suites and sends both previously optional transfer
fixtures to XCTest. The large fixture is a valid repository MP4 with a 256 MiB padding box. The
transfer is checked by SHA-256. On this Windows host Xcode and an attached iPhone are unavailable.

| Check | Current result |
|---|---|
| Post-change simulator app launch, engine, full regression suite and fresh IPA | NOT TESTED — awaiting CI |
| Physical install, free Apple ID signing, lifecycle and Sideloadly | BLOCKED — pending a physical iPhone |
| Production device packet capture, Instruments peak memory, constrained-disk and permission-revocation tests | NOT TESTED |
| App-owned password storage, production shell execution and paid signing capabilities | NOT APPLICABLE |

Web browsing intentionally reaches destinations the user opens. The system owns routing during
background transfers. On-device local-network prompts, redirected transfers and storage pressure
during suspension need device observation. Query stripping does not detect secrets in arbitrary
URL path segments or redact user-chosen titles. Already exported copies are outside the app's
control. Photos/iCloud and Files providers may sync according to user settings. Media parsing
also relies on the installed iOS version. No claim of a complete traffic capture or exhaustive
native-transitive advisory scan is made.

## Reproduction and hardware sign-off

Use a fresh macOS checkout. Run `bash scripts/setup.sh`, then `xcodegen generate`.
The iOS workflow records the exact simulator selection, fixture setup and environment. Run
`xcodebuild test -project AnyDrop.xcodeproj -scheme AnyDrop -destination "id=$UDID" -resultBundlePath out/Tests.xcresult`
while the controlled fixture server is running. For the device archive run
`xcodebuild build -project AnyDrop.xcodeproj -scheme AnyDrop -configuration Release -destination generic/platform=iOS -derivedDataPath build CODE_SIGNING_ALLOWED=NO`,
then `bash scripts/package-ipa.sh build/Build/Products/Release-iphoneos/AnyDrop.app out/AnyDrop-unsigned.ipa`
and `python3 scripts/audit-ipa.py out/AnyDrop-unsigned.ipa`.

On a physical iPhone, sign and install this IPA with a free Apple ID in Sideloadly. Launch after
trusting the development profile. Download an authorized MP4 with an SRT or VTT, test playback,
rotate the device, save to Photos and export the sidecar to Files. Repeat transfer with screen lock,
backgrounding, relaunch, network loss and low space. Record model, iOS version, peak memory and
pass/fail per operation. Physical-device sign-off is pending.

Release decision pending post-change evidence.
