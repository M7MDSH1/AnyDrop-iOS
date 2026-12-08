"""Serves Fixtures/ to the app on 127.0.0.1:8765 for the tests (run it from the repo folder).

Anything under /slow/ is sent at about 16 KB/s, so the app shows its progress and a
test has time to cancel it.
"""

import functools
import http.server
import time


class Handler(http.server.SimpleHTTPRequestHandler):
    slow = False

    def translate_path(self, path):
        self.slow = path.startswith('/slow/')
        return super().translate_path(path.removeprefix('/slow') if self.slow else path)

    def copyfile(self, source, outputfile):
        if not self.slow:
            return super().copyfile(source, outputfile)
        while chunk := source.read(8 * 1024):
            outputfile.write(chunk)
            time.sleep(0.5)


handler = functools.partial(Handler, directory='Fixtures')
http.server.ThreadingHTTPServer(('127.0.0.1', 8765), handler).serve_forever()
