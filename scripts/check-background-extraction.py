"""Check the yt-dlp/URLSession split on AnyDrop's controlled media fixtures."""

import argparse
from urllib.parse import urlsplit

from yt_dlp import YoutubeDL
from yt_dlp.version import __version__


def progressive(info):
    if info.get('_type') == 'playlist':
        entries = [entry for entry in info.get('entries') or () if entry]
        if len(entries) != 1:
            return None
        info = entries[0]
    if info.get('requested_formats') or info.get('fragments') or info.get('has_drm'):
        return None
    url = info.get('url')
    if url and info.get('protocol') in ('http', 'https') and urlsplit(url).scheme in ('http', 'https'):
        return url
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('fixture_base', help='URL of the repository fixture server')
    parser.add_argument('--url-only', action='store_true', help='Print just the extracted MP4 URL')
    args = parser.parse_args()
    base = args.fixture_base.rstrip('/')
    options = {'quiet': True, 'no_warnings': True, 'format': 'bv,ba/best'}
    with YoutubeDL(options) as ydl:
        page = ydl.extract_info(f'{base}/page.html', download=False)
        dash = ydl.extract_info(f'{base}/dash/manifest.mpd', download=False)
        hls = ydl.extract_info(f'{base}/hls/index.m3u8', download=False)

    url = progressive(page)
    if url != f'{base}/progressive.mp4' or progressive(dash) or progressive(hls):
        raise SystemExit('Unexpected progressive, DASH or HLS extraction result')
    if args.url_only:
        print(url)
    else:
        print(f'yt-dlp {__version__}: extracted the progressive MP4 and excluded the DASH and HLS manifests.')


if __name__ == '__main__':
    main()
