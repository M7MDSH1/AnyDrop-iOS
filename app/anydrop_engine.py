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

# The best that plays on iPhone without ffmpeg: MP4 picture + M4A sound as two downloads
# (the app joins them), else one MP4 with both, else whatever there is.
BEST = '(bv[ext=mp4],ba[ext=m4a])/b[ext=mp4]/b'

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


def _options(log, **more):
    return {
        'logger': log,
        'noprogress': True,
        'noplaylist': True,
        # shortcut: a playlist, or a post with several videos, gives its first one; offer them all later.
        'playlist_items': '1',
        **more,
    }


def _first(info):
    """The video itself, or a playlist's first one."""
    if info and info.get('_type') == 'playlist':
        return next((entry for entry in info.get('entries') or [] if entry), None)
    return info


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


def lookup(arg):
    """{"url"} -> {"ok": true, "title", "thumbnail", "choices": [{"format", "height", "audio", "size"}], "log"}
    or {"ok": false, "error", "log"}."""
    log = _Log()
    try:
        import yt_dlp

        with yt_dlp.YoutubeDL(_options(log)) as ydl:
            info = _first(ydl.extract_info(json.loads(arg)['url'], download=False))
        if not info:
            raise ValueError('There is nothing to download at this link.')
        return json.dumps({
            'ok': True,
            'title': info.get('title') or info.get('id') or '',
            'thumbnail': info.get('thumbnail'),
            'choices': _choices(info),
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


def download(arg):
    """{"id", "url", "outdir", "format", "size"} ->
    {"ok": true, "title", "files": [{"path", "vcodec", "acodec", "ext"}], "log"}
    or {"ok": false, "error", "cancelled", "log"}."""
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

        opts = _options(
            log,
            # A choice that has gone since the lookup falls back to the best there is.
            format=f'({args["format"]})/{BEST}' if args.get('format') else BEST,
            outtmpl=os.path.join(args['outdir'], '%(id)s.f%(format_id)s.%(ext)s'),
            progress_hooks=[hook],
            fixup='never',  # fixups need ffmpeg
            updatetime=False,  # the file's date is when it was downloaded
        )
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
        return json.dumps({'ok': True, 'title': info.get('title') or '', 'files': files, 'log': log.lines})
    except BaseException as e:  # the app shows any failure; nothing may escape into Swift
        return _failure(e, log, cancelled=job in _cancelled)
    finally:
        _progress.pop(job, None)
        _cancelled.discard(job)
