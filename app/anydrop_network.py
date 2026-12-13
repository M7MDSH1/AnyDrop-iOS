"""HTTP transport for the pinned embedded yt-dlp version."""
import functools
import io
import ipaddress
import zlib
from urllib.parse import urlsplit
from urllib.request import Request
from urllib.response import addinfourl

from yt_dlp import YoutubeDL
from yt_dlp.networking import _urllib
from yt_dlp.networking._helper import _socket_connect, create_connection


MAX_BUFFER = 32 * 1024**2


def bounded_read(reader, amount=None):
    if amount is not None and amount >= 0:
        return reader(min(amount, MAX_BUFFER))
    data = reader(MAX_BUFFER + 1)
    if len(data) > MAX_BUFFER:
        raise ValueError('Media metadata is too large')
    return data


def decode_response(request, response):
    encoding = response.headers.get('Content-Encoding', '').strip().lower()
    if not encoding or encoding == 'identity':
        return response
    # Media downloads normally stream in chunks. Bound servers that compress complete replies.
    try:
        data = bounded_read(response.read)
        for coding in reversed(encoding.split(',')):
            coding = coding.strip()
            if coding not in ('gzip', 'deflate'):
                raise ValueError('Unsupported response encoding')
            windows = [31] if coding == 'gzip' else [15, -15]
            for window in windows:
                decoder = zlib.decompressobj(window)
                try:
                    decoded = decoder.decompress(data, MAX_BUFFER + 1)
                except zlib.error:
                    if window != windows[-1]:
                        continue
                    raise
                if len(decoded) > MAX_BUFFER or not decoder.eof:
                    raise ValueError('Compressed response exceeds limit or is incomplete')
                data = decoded
                break
        result = addinfourl(io.BytesIO(data), response.headers, response.url, response.code)
        result.msg, result.reason = response.msg, response.reason
        return result
    finally:
        response.close()


def web_url(url):
    if not isinstance(url, str) or len(url.encode()) > 8192 or any(
            ord(c) < 32 or ord(c) == 127 or c == chr(92) for c in url):
        raise ValueError('Invalid web address')
    parts = urlsplit(url)
    if parts.scheme not in ('https', 'http') or not parts.hostname or parts.username is not None or parts.password is not None:
        raise ValueError('Invalid web address')
    if parts.port == 0:
        raise ValueError('Invalid port')
    return parts


def origin(parts):
    return parts.scheme, parts.hostname, parts.port or (443 if parts.scheme == 'https' else 80)


def local_address(address):
    return address.is_loopback or (address.is_private and not (
        address.is_unspecified or address.is_multicast or address.is_reserved or address.is_link_local))


def explicit_local(parts):
    host = parts.hostname
    try:
        return local_address(ipaddress.ip_address(host))
    except ValueError:
        return host == 'localhost' or host.endswith('.local')


class WebDownloads(YoutubeDL):
    def __init__(self, options, start_url):
        start = web_url(start_url)
        self.require_https = start.scheme == "https"
        self.local_origin = origin(start) if explicit_local(start) else None
        super().__init__(options)

    def urlopen(self, request):
        url = request if isinstance(request, str) else getattr(request, 'url', None) or request.full_url
        web_url(url)
        return super().urlopen(request)

    def build_request_director(self, handlers, preferences=None):
        local_origin = self.local_origin
        require_https = self.require_https

        class ScopedUrllibRH(_urllib.UrllibRH):
            _SUPPORTED_URL_SCHEMES = ('http', 'https')

            def _send(self, request):
                response = super()._send(request)
                response.read = functools.partial(bounded_read, response.read)
                return response

            def _create_instance(self, proxies, cookiejar, legacy_ssl_support=None):
                opener = super()._create_instance({}, cookiejar, legacy_ssl_support)
                original_open = opener.open

                def checked_open(request, *args, **kwargs):
                    # urllib re-enters the opener for redirects.
                    parts = web_url(request.full_url if isinstance(request, Request) else request)
                    if require_https and parts.scheme != 'https':
                        raise ValueError('HTTPS source requires secure transfers')
                    return original_open(request, *args, **kwargs)

                opener.open = checked_open
                handler = next(h for h in opener.handlers if isinstance(h, _urllib.HTTPHandler))
                handler.http_response = handler.https_response = decode_response
                original_do_open = handler.do_open

                def do_open(factory, request, **kwargs):
                    allow_local = origin(web_url(request.full_url)) == local_origin

                    def connect(candidate, timeout, source_address):
                        address = ipaddress.ip_address(candidate[4][0].split('%')[0])
                        address = getattr(address, 'ipv4_mapped', None) or address
                        if address.is_multicast or not (address.is_global or (allow_local and local_address(address))):
                            raise OSError('Network destination unavailable')
                        return _socket_connect(candidate, timeout, source_address)

                    def connection(*args, **kw):
                        conn = factory(*args, **kw)
                        conn._create_connection = functools.partial(create_connection, _create_socket_func=connect)
                        return conn

                    return original_do_open(connection, request, **kwargs)

                handler.do_open = do_open
                return opener

        return super().build_request_director([ScopedUrllibRH])
