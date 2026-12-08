"""AnyDrop's download engine on iOS: yt-dlp inside the app.

iOS apps can't start other programs, so nothing here may need ffmpeg: when video
and audio come separately, both are downloaded and the app joins them (Swift).
Every function takes a JSON string and returns one.
"""

import json
import os
import sys
import traceback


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


def versions(_arg='{}'):
    import yt_dlp.version

    return json.dumps({'python': sys.version.split()[0], 'yt_dlp': yt_dlp.version.__version__})


def download(arg):
    """{"url", "outdir"} -> {"ok": true, "title", "files": [{"path", "vcodec", "acodec", "ext"}], "log"}
    or {"ok": false, "error", "log"}."""
    log = _Log()
    try:
        import yt_dlp

        args = json.loads(arg)
        opts = {
            # MP4 video + M4A audio as two downloads (the app joins them), else one file with both.
            'format': '(bv[ext=mp4],ba[ext=m4a])/b[ext=mp4]/b',
            'outtmpl': os.path.join(args['outdir'], '%(id)s.f%(format_id)s.%(ext)s'),
            'logger': log,
            'noprogress': True,
            'noplaylist': True,
            'fixup': 'never',  # fixups need ffmpeg
        }
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = ydl.extract_info(args['url'], download=True)
        files = [
            {'path': d.get('filepath'), 'vcodec': d.get('vcodec'), 'acodec': d.get('acodec'), 'ext': d.get('ext')}
            for d in info.get('requested_downloads') or []
            if d.get('filepath')
        ]
        return json.dumps({'ok': True, 'title': info.get('title'), 'files': files, 'log': log.lines})
    except BaseException as e:  # the app shows any failure; nothing may escape into Swift
        log.lines.append(traceback.format_exc())
        message = ''.join(traceback.format_exception_only(e)).strip()
        return json.dumps({'ok': False, 'error': message, 'log': log.lines})
