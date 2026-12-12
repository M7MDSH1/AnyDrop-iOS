"""Serves Fixtures/ to the app on 127.0.0.1:8765 for the tests (run it from the repo folder).

- Anything under /slow/ is sent at about 8 KB/s, so the app shows its progress and a
  test has time to pause it.
- "Range: bytes=N-" requests get the rest of the file from byte N, so paused downloads can resume.
- /login signs the browser in (a cookie); files under /private/ need that cookie, like a
  site's videos that only signed-in people may watch.
"""

import functools
import http.server
import io
import os
import sys
import time

LOGIN_COOKIE = 'anydrop_login=yes'


class Handler(http.server.SimpleHTTPRequestHandler):
    slow = False
    remaining = None

    def translate_path(self, path):
        self.slow = path.startswith('/slow/')
        path = path.removeprefix('/slow') if self.slow else path
        if path.split('?', 1)[0] == '/publisher/clip':
            path = '/progressive.mp4'
        if path.startswith('/photos-test/') and path.split('?', 1)[0].endswith('.mp4'):
            path = '/progressive.mp4'
        return super().translate_path(path.removeprefix('/private') if path.startswith('/private/') else path)

    def guess_type(self, path):
        if self.path.split('?', 1)[0] == '/publisher/clip':
            return 'application/octet-stream'
        return super().guess_type(path)

    def end_headers(self):
        if self.path.split('?', 1)[0] == '/publisher/clip':
            self.send_header('Content-Disposition', 'attachment; filename="clip.mp4"')
        super().end_headers()

    def send_head(self):
        if self.path.split('?')[0] == '/login':
            page = b'<!doctype html><meta charset="utf-8"><title>Signed in</title><h1>Signed in</h1>'
            self.send_response(200)
            self.send_header('Content-Type', 'text/html; charset=utf-8')
            self.send_header('Set-Cookie', f'{LOGIN_COOKIE}; Path=/; Max-Age=86400')
            self.send_header('Content-Length', str(len(page)))
            self.end_headers()
            return io.BytesIO(page)
        if self.path.startswith('/private/') and LOGIN_COOKIE not in (self.headers.get('Cookie') or ''):
            self.send_error(403, 'Sign in first')
            return None
        wanted = self.headers.get('Range') or ''
        path = self.translate_path(self.path)
        if not wanted.startswith('bytes=') or not os.path.isfile(path):
            return super().send_head()
        size = os.path.getsize(path)
        first, _, last = wanted.removeprefix('bytes=').partition('-')
        start = int(first or 0)
        end = min(int(last), size - 1) if last else size - 1
        if start >= size:
            self.send_error(416)
            return None
        self.send_response(206)
        self.send_header('Content-Type', self.guess_type(path))
        self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        self.send_header('Content-Length', str(end - start + 1))
        self.send_header('Accept-Ranges', 'bytes')
        self.end_headers()
        source = open(path, 'rb')
        source.seek(start)
        self.remaining = end - start + 1
        return source

    def copyfile(self, source, outputfile):
        if self.remaining is not None:
            while self.remaining:
                chunk = source.read(min(4096 if self.slow else 65536, self.remaining))
                if not chunk:
                    break
                outputfile.write(chunk)
                self.remaining -= len(chunk)
                if self.slow:
                    time.sleep(0.5)
            self.remaining = None
            return
        if not self.slow:
            return super().copyfile(source, outputfile)
        while chunk := source.read(4 * 1024):
            outputfile.write(chunk)
            time.sleep(0.5)


if __name__ == '__main__':
    handler = functools.partial(Handler, directory='Fixtures')
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765  # another port for checks on a PC
    http.server.ThreadingHTTPServer(('127.0.0.1', port), handler).serve_forever()
