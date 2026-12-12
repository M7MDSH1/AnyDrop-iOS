"""HTTP transport for the pinned embedded yt-dlp version."""
import functools
import ipaddress
from urllib.parse import urlsplit
from urllib.request import Request

from yt_dlp import YoutubeDL
from yt_dlp.networking import _urllib
from yt_dlp.networking._helper import _socket_connect, create_connection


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


def explicit_local(parts):
    host = parts.hostname
    try:
        address = ipaddress.ip_address(host)
        return address.is_loopback or address.is_private and not (
            address.is_unspecified or address.is_multicast or address.is_reserved or address.is_link_local)
    except ValueError:
        return host == 'localhost' or host.endswith('.local')


class WebDownloads(YoutubeDL):
    def __init__(self, options, start_url):
        start = web_url(start_url)
        self.local_origin = origin(start) if explicit_local(start) else None
        super().__init__(options)

    def urlopen(self, request):
        url = request if isinstance(request, str) else getattr(request, 'url', None) or request.full_url
        web_url(url)
        return super().urlopen(request)

    def build_request_director(self, handlers, preferences=None):
        local_origin = self.local_origin

        class ScopedUrllibRH(_urllib.UrllibRH):
            _SUPPORTED_URL_SCHEMES = ('http', 'https')

            def _create_instance(self, proxies, cookiejar, legacy_ssl_support=None):
                opener = super()._create_instance({}, cookiejar, legacy_ssl_support)
                original_open = opener.open

                def checked_open(request, *args, **kwargs):
                    # urllib re-enters the opener for redirects.
                    web_url(request.full_url if isinstance(request, Request) else request)
                    return original_open(request, *args, **kwargs)

                opener.open = checked_open
                handler = next(h for h in opener.handlers if isinstance(h, _urllib.HTTPHandler))
                original_do_open = handler.do_open

                def do_open(factory, request, **kwargs):
                    allow_local = origin(web_url(request.full_url)) == local_origin

                    def connect(candidate, timeout, source_address):
                        address = ipaddress.ip_address(candidate[4][0].split('%')[0])
                        address = getattr(address, 'ipv4_mapped', None) or address
                        if address.is_multicast or address.is_unspecified or not (address.is_global or allow_local):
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
