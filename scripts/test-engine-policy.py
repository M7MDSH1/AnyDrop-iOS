"""Small offline regression checks for the exact embedded Python policy and wheel set."""
import gzip
import io
from pathlib import Path
import sys
import unittest
from urllib.response import addinfourl
from email.message import Message
import xml.etree.ElementTree as etree

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'app'))
import anydrop_engine as engine
from anydrop_network import decode_response, web_url


class EnginePolicyTests(unittest.TestCase):
    def test_extractors_load(self):
        from yt_dlp.extractor import gen_extractor_classes
        registered = {ie.ie_key(): ie for ie in gen_extractor_classes()}
        self.assertTrue({'Generic', 'Youtube', 'YoutubeSearch', 'Vimeo', 'Dailymotion', 'GoogleDrive'}.issubset(registered))
        for ie in registered.values():
            self.assertIsInstance(ie.real_class, type)

    def test_media_xml(self):
        self.assertEqual(etree.fromstring('<MPD><Period/></MPD>').find('Period').tag, 'Period')
        with self.assertRaises(etree.ParseError):
            etree.fromstring('<!DOCTYPE note><note/>')

    def test_compressed_metadata(self):
        text = b'<MPD/>'
        headers = Message()
        headers['Content-Encoding'] = 'gzip'
        source = addinfourl(io.BytesIO(gzip.compress(text)), headers, 'https://example.org/manifest', 200)
        source.msg = source.reason = 'OK'
        with decode_response(None, source) as decoded:
            self.assertEqual(decoded.read(), text)

    def test_url_and_cookie_scope(self):
        self.assertEqual(web_url('https://example.org/video').hostname, 'example.org')
        with self.assertRaises(ValueError):
            web_url('unqualified text')
        args = {'url': 'https://example.org/video', 'cookies': [
            {'name': 'sample', 'value': 'demo', 'domain': 'example.org', 'path': '/', 'secure': True},
            {'name': 'other', 'value': 'demo', 'domain': 'example.net', 'path': '/', 'secure': True}]}
        with engine._session(engine._options(engine._Log(), args), args) as session:
            self.assertEqual(session.cookiejar.get_cookie_header(args['url']), 'sample=demo')
            self.assertFalse(session.cookiejar.get_cookie_header('https://child.example.org'))
            self.assertFalse(session.cookiejar.get_cookie_header('http://example.org'))
        # A short link signs in with its site's cookies: youtu.be goes to youtube.com.
        args = {'url': 'https://youtu.be/x', 'cookies': [
            {'name': 'SID', 'value': 'demo', 'domain': '.youtube.com', 'path': '/', 'secure': True}]}
        with engine._session(engine._options(engine._Log(), args), args) as session:
            self.assertEqual(session.cookiejar.get_cookie_header('https://www.youtube.com/watch?v=x'), 'SID=demo')


if __name__ == '__main__':
    unittest.main()
