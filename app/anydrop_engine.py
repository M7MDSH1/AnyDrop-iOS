"""AnyDrop's download engine on iOS: yt-dlp inside the app.

iOS apps can't start other programs, so nothing here may need ffmpeg: when picture
and sound come separately, both are downloaded and the app joins them (Swift).
Every function takes a JSON string and returns one. The app runs lookups and
downloads on threads of their own, and may call progress() and cancel() from others.
"""

import json
import os
import sys
import traceback

# The best that plays on iPhone without ffmpeg: MP4 picture (H.264 first, which every iPhone
# plays) + M4A sound as two downloads (the app joins them), else one MP4 with both, else whatever there is.
BEST = "(bv[ext=mp4][vcodec~='^(avc|h264)'],ba[ext=m4a])/(bv[ext=mp4],ba[ext=m4a])/b[ext=mp4]/b"

_cancelled = set()  # downloads the app has cancelled, by id
_progress = {}  # the running download's numbers, by id


class _Log:
    """Collects yt-dlp's messages so the app can show them."""

    def __init__(self):
        self.lines = []

    def debug(self, msg):
        # yt-dlp sends its normal screen messages here too; skip only real debug lines.
        if not msg.startswith('[debug] '):
            self.lines.append(msg)

    def info(self, msg):
        self.lines.append(msg)

    def warning(self, msg):
        self.lines.append(f'WARNING: {msg}')

    def error(self, msg):
        self.lines.append(msg if msg.startswith('ERROR') else f'ERROR: {msg}')


# Sound only for a video picked from a list, without looking it up first: M4A, which iPhone plays,
# else a video the app takes the sound from.
SOUND = 'ba[ext=m4a]/ba[ext=mp4]/b[ext=mp4]'
# The most videos offered from one playlist or post, and from one search, as in the Android app.
MOST = 200
SEARCHED = 20


def _options(log, args, **more):
    options = {
        'logger': log,
        'noprogress': True,
        # A video's link that also names its playlist gives the video, unless the playlist was asked for.
        'noplaylist': not args.get('playlist'),
        **more,
    }
    if args.get('cookies'):  # the Browser's sign-ins, as a cookies.txt the app wrote
        options['cookiefile'] = args['cookies']
    return options


def _first(info):
    """The video itself, or a playlist's first one."""
    if info and info.get('_type') == 'playlist':
        return next((entry for entry in info.get('entries') or [] if entry), None)
    return info


def _entry(entry, item):
    """One video of a playlist, a post or a search, for the app's list."""
    pictures = [t for t in entry.get('thumbnails') or [] if t.get('url')]
    wide = [t for t in pictures if (t.get('width') or 0) >= 300]
    # Like the Android app: the smallest picture at least 300 wide, else the largest.
    picture = (min(wide, key=lambda t: t['width']) if wide else pictures[-1])['url'] if pictures else None
    if not picture and entry.get('ie_key') == 'Youtube' and entry.get('id'):
        picture = f'https://i.ytimg.com/vi/{entry["id"]}/mqdefault.jpg'
    return {
        'title': entry.get('title') or entry.get('id') or '',
        # Search results and YouTube playlists give each video's own link; a page's videos are its items.
        'url': entry.get('url') if entry.get('_type') == 'url' else None,
        'item': item,
        'duration': entry.get('duration'),
        'uploader': entry.get('uploader') or entry.get('channel'),
        'thumbnail': picture or entry.get('thumbnail'),
    }


def _failure(error, log, cancelled=False):
    """The reply for a failure; call it while handling the exception."""
    log.lines.append(traceback.format_exc())
    message = str(error).removeprefix('ERROR: ') or type(error).__name__
    return json.dumps({'ok': False, 'error': message, 'cancelled': cancelled, 'log': log.lines})


def versions(_arg='{}'):
    import yt_dlp.version

    return json.dumps({'python': sys.version.split()[0], 'yt_dlp': yt_dlp.version.__version__})


def _size(f):
    return int(f.get('filesize') or f.get('filesize_approx') or 0)


def _choices(info):
    """What the app offers: each picture height iPhone can play, highest first, then sound only.
    'format' goes back to download(): "a,b" downloads a and b separately and the app joins them."""
    formats = info.get('formats') or []

    def rank(f):
        # HLS last: it often comes as MPEG-TS, which can't become MP4 without ffmpeg.
        return (not (f.get('protocol') or '').startswith('m3u8'), f.get('tbr') or 0)

    sound = max((f for f in formats if f.get('vcodec') == 'none' and f.get('ext') == 'm4a'), key=rank, default=None)
    best = {}
    for f in formats:
        height, vcodec = f.get('height'), f.get('vcodec') or ''
        # VP9 and AV1 don't play on every iPhone; an unnamed codec in MP4 is nearly always H.264.
        if not height or f.get('ext') != 'mp4' or (vcodec and not vcodec.startswith(('avc', 'h264', 'hvc1'))):
            continue
        if f.get('acodec') == 'none':  # picture only: it needs the sound
            if not sound:
                continue
            size = _size(f) + _size(sound) if _size(f) and _size(sound) else 0
            choice = {'format': f'{f["format_id"]},{sound["format_id"]}', 'size': size}
        else:
            choice = {'format': f['format_id'], 'size': _size(f)}
        if height not in best or rank(f) > best[height][0]:
            best[height] = (rank(f), {**choice, 'height': height})
    choices = [choice for _, choice in sorted(best.values(), key=lambda b: -b[1]['height'])]
    if not choices:
        choices.append({'format': BEST, 'size': 0})  # "Best available"
    if sound:
        choices.append({'format': sound['format_id'], 'audio': True, 'size': _size(sound)})
    return choices


def _voices(info):
    """The languages a video's sound comes in, when there are several (dubbed or translated voices),
    the original first."""
    sounds = [f for f in info.get('formats') or [] if f.get('vcodec') == 'none' and f.get('ext') == 'm4a']
    sounds.sort(key=lambda f: -(f.get('language_preference') or 0))
    voices = list(dict.fromkeys(f['language'] for f in sounds if f.get('language')))
    return voices if len(voices) > 1 else []


def _subtitles(info):
    """The languages of a video's own subtitles (not YouTube's automatic ones, nor its live chat)."""
    return sorted(lang for lang, tracks in (info.get('subtitles') or {}).items() if tracks and lang != 'live_chat')


def lookup(arg):
    """{"url", "cookies"?} -> {"ok": true, "title", "thumbnail", "uploader", "choices": [{"format", "height",
    "audio", "size"}], "voices": [language], "subtitles": [language], "log"}, or for a playlist or a post with several videos {"ok": true, "title",
    "entries": [{"title", "url", "item", "duration", "uploader", "thumbnail"}], "log"},
    or {"ok": false, "error", "log"}."""
    log = _Log()
    try:
        import yt_dlp

        args = json.loads(arg)
        with yt_dlp.YoutubeDL(_options(log, args, extract_flat='in_playlist', playlist_items=f'1-{MOST}')) as ydl:
            info = ydl.extract_info(args['url'], download=False)
            if info and info.get('_type') == 'playlist':
                entries = [entry for entry in info.get('entries') or [] if entry]
                if len(entries) > 1:
                    return json.dumps({
                        'ok': True,
                        'title': info.get('title') or '',
                        'entries': [_entry(entry, item) for item, entry in enumerate(entries, start=1)],
                        'log': log.lines,
                    })
                info = entries[0] if entries else None
                if info and info.get('_type') == 'url':  # listed by its link only: look the video itself up
                    info = ydl.extract_info(info['url'], download=False)
        if not info:
            raise ValueError('There is nothing to download at this link.')
        return json.dumps({
            'ok': True,
            'title': info.get('title') or info.get('id') or '',
            'thumbnail': info.get('thumbnail'),
            'uploader': info.get('uploader') or info.get('channel'),
            'choices': _choices(info),
            'voices': _voices(info),
            'subtitles': _subtitles(info),
            'log': log.lines,
        })
    except BaseException as e:  # the app shows any failure; nothing may escape into Swift
        return _failure(e, log)


def search(arg):
    """{"query"} -> {"ok": true, "title", "entries": [...as lookup's...], "log"}: YouTube's first results."""
    log = _Log()
    try:
        import yt_dlp

        args = json.loads(arg)
        with yt_dlp.YoutubeDL(_options(log, args, extract_flat='in_playlist')) as ydl:
            info = ydl.extract_info(f'ytsearch{SEARCHED}:{args["query"]}', download=False)
        entries = [entry for entry in (info or {}).get('entries') or [] if entry]
        return json.dumps({
            'ok': True,
            'title': args['query'],
            'entries': [_entry(entry, item) for item, entry in enumerate(entries, start=1)],
            'log': log.lines,
        })
    except BaseException as e:  # the app shows any failure; nothing may escape into Swift
        return _failure(e, log)


def progress(arg):
    """{"id"} -> {"bytes": downloaded so far, "total": expected bytes or null}"""
    numbers = _progress.get(json.loads(arg)['id']) or {}
    return json.dumps({'bytes': numbers.get('bytes', 0), 'total': numbers.get('total')})


def cancel(arg):
    """{"id"}: stops that download at its next progress report, even if it hasn't started yet."""
    _cancelled.add(json.loads(arg)['id'])
    return '{}'


def _in_voice(fmt, voice, audio):
    """[fmt] with its sound in the language [voice], when the video has it; else [fmt]."""
    sound = f'ba[ext=m4a][language={voice}]'
    if audio:
        return f'{sound}/{fmt}'
    if fmt and ',' in fmt:  # picture,sound
        return f'({fmt.split(",")[0]},{sound})/({fmt})'
    if not fmt:  # the best up to a height (Settings › Maximum quality)
        return f"(bv[ext=mp4][vcodec~='^(avc|h264)'],{sound})/(bv[ext=mp4],{sound})"
    return fmt  # one file with its own sound


def download(arg):
    """{"id", "url", "outdir", "format", "size", "audio"?, "item"?, "maxheight"?, "cookies"?, "voice"?,
    "subtitles"?} -> {"ok": true, "title", "uploader", "page", "files": [{"path", "vcodec", "acodec", "ext"}],
    "subtitle": path or null, "log"}
    or {"ok": false, "error", "cancelled", "log"}. Run again with the same id, outdir and format, it goes on
    from where a cancelled run stopped (yt-dlp keeps .part files)."""
    log = _Log()
    job = None
    try:
        import yt_dlp

        args = json.loads(arg)
        job = args['id']
        numbers = _progress[job] = {'bytes': 0, 'total': None, 'before': 0}
        expected = int(args.get('size') or 0)

        def hook(d):
            if job in _cancelled:
                raise yt_dlp.utils.DownloadCancelled('Cancelled')
            if d.get('status') == 'downloading':
                numbers['bytes'] = numbers['before'] + (d.get('downloaded_bytes') or 0)
                file_total = d.get('total_bytes') or d.get('total_bytes_estimate') or 0
                numbers['total'] = int(max(expected, (numbers['before'] + file_total) if file_total else 0)) or None
            elif d.get('status') == 'finished':  # one of two files (picture, sound) is done
                numbers['before'] += d.get('downloaded_bytes') or d.get('total_bytes') or 0

        fmt = args.get('format')
        if args.get('voice'):
            fmt = _in_voice(fmt, args['voice'], args.get('audio'))
        opts = _options(
            log,
            args,
            # Which video of a playlist or post; the first when it's one video.
            playlist_items=str(args.get('item') or 1),
            # A choice that has gone since the lookup falls back to the best there is; sound only stays sound.
            format=fmt if args.get('format') == SOUND else f'({fmt})/{BEST}' if fmt else BEST,
            outtmpl=os.path.join(args['outdir'], '%(id)s.f%(format_id)s.%(ext)s'),
            progress_hooks=[hook],
            fixup='never',  # fixups need ffmpeg
            updatetime=False,  # the file's date is when it was downloaded
        )
        if args.get('maxheight'):  # Settings › Maximum quality: the tallest up to it, else the smallest
            opts['format_sort'] = [f'res:{int(args["maxheight"])}']
        if args.get('subtitles'):  # one language of the video's own subtitles, saved next to it
            opts.update(writesubtitles=True, subtitleslangs=[args['subtitles']], subtitlesformat='vtt/srt/best')
        # shortcut: looks the link up again (a few seconds); keeping the lookup would save that.
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = _first(ydl.extract_info(args['url'], download=True))
        files = [
            {'path': d['filepath'], 'vcodec': d.get('vcodec'), 'acodec': d.get('acodec'), 'ext': d.get('ext')}
            for d in (info or {}).get('requested_downloads') or []
            if d.get('filepath')
        ]
        if not files:
            raise ValueError('Nothing was downloaded.')
        subtitle = next((os.path.join(args['outdir'], name) for name in sorted(os.listdir(args['outdir']))
                         if name.endswith(('.vtt', '.srt'))), None)
        return json.dumps({
            'ok': True,
            'title': info.get('title') or '',
            'uploader': info.get('uploader') or info.get('channel'),
            'page': info.get('webpage_url') or args['url'],
            'files': files,
            'subtitle': subtitle,
            'log': log.lines,
        })
    except BaseException as e:  # the app shows any failure; nothing may escape into Swift
        return _failure(e, log, cancelled=job in _cancelled)
    finally:
        _progress.pop(job, None)
        _cancelled.discard(job)
