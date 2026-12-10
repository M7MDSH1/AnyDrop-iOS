# Landscape playback and media export

The app follows the iPhone’s interface orientation and rotation lock. Rotate the phone to watch in landscape, and use Full Screen in the Library player to hide its navigation bar. The same player and subtitle selection stay in use when rotating or changing the presentation.

Settings › Downloads defaults to **AnyDrop Library Only**. Turning on **Automatically Save Videos to Photos** selects **AnyDrop and Photos**. **Photos Library Only** also enables automatic saving. Each video uses the destination selected when it entered the download queue. The Photos-only option removes the library video after Photos confirms the copy and any associated subtitle has been preserved. A failed export or an explicitly converted video retains its original.

Manual Photos export is available in Deck downloads, Library menus and video details. Library also offers selection for batch export. AnyDrop requests add-only permission. The first export may show the system prompt. If Photos reports that a save was interrupted, the app retries on its next activation. If the process exits while Photos is handling a submission, the result may be unknown. Check Photos before manually retrying that submission.

Native-compatible MP4, MOV and M4V are saved with their original encoding. Other AVFoundation-readable media may be remuxed losslessly. An explicit conversion uses the highest-quality native MP4 preset and checks output dimensions before saving. If AVFoundation cannot decode the source, conversion is unavailable. Photos manages its own local availability and iCloud storage optimization.

**Save to Files** uses the system picker for video, audio and subtitle files. An attached SRT or VTT can be exported separately or together with its video using matching base names. Subtitle tracks saved by AnyDrop remain sidecar files. The app does not mux or burn captions into the Photos export.

## Physical iPhone validation pending

- Rotate portrait to both landscape directions and back, repeat with Rotation Lock on, and navigate through Deck, Browser, Library, Audio, Settings and their sheets. Check both languages and appearance modes, safe areas and system gestures. Confirm draft links, search results, selected formats, navigation and scroll position remain usable.
- While downloading, rotate repeatedly and confirm progress and completion. While playing and while paused, rotate and enter or exit Full Screen. Confirm playback time, subtitles and playback controls remain synchronized.
- Save an H.264/AAC MP4 from the Deck, Library menu and details. Open it in Photos, verify resolution, frame rate and audio quality, and play it offline. Delete the AnyDrop copy and verify the Photos copy still plays. Repeat saves and relaunches to check for duplicates.
- Exercise all three destinations with permission granted, denied and restricted. Check successful automatic export after suspension, safe handling of an interrupted submission, export during another download, large videos and low storage. Try an incompatible format and the confirmed conversion path.
- Export a video, an audio file and both SRT and VTT subtitles through Files. Play a matching video/subtitle pair in an external player. Check statuses and actions in portrait and landscape in Arabic and English.
