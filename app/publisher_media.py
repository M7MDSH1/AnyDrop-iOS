"""Support a publisher's HTML download links alongside yt-dlp's standard page handling."""
from html.parser import HTMLParser
from posixpath import splitext
from urllib.parse import urljoin, urldefrag

from yt_dlp.extractor.generic import GenericIE
from anydrop_network import web_url


MEDIA_TYPES = {
    '.mp4': 'video/mp4', '.mov': 'video/quicktime', '.m4v': 'video/x-m4v',
    '.mkv': 'video/x-matroska', '.webm': 'video/webm', '.m4a': 'audio/mp4',
    '.mp3': 'audio/mpeg', '.aac': 'audio/aac', '.ogg': 'audio/ogg', '.wav': 'audio/wav',
}


class DownloadLinks(HTMLParser):
    def __init__(self, page):
        super().__init__()
        self.page = page
        self.links = {}

    def handle_starttag(self, tag, attrs):
        if tag != 'a' or len(self.links) >= 20:
            return
        values = dict(attrs)
        if 'download' not in values or not values.get('href'):
            return
        try:
            link = urldefrag(urljoin(self.page, values['href'])).url
            parts = web_url(link)
        except ValueError:
            return
        if link == urldefrag(self.page).url:
            return
        path_ext = splitext(parts.path.lower())[1]
        suggested_ext = splitext((values.get('download') or '').lower())[1]
        if path_ext in MEDIA_TYPES or suggested_ext in MEDIA_TYPES:
            self.links[link] = None


class PublisherPageIE(GenericIE):
    @classmethod
    def ie_key(cls):
        return GenericIE.ie_key()

    def _request_webpage(self, *args, **kwargs):
        response = super()._request_webpage(*args, **kwargs)
        if not response:
            return response
        headers = response.headers
        if (headers.get_content_type() == 'application/octet-stream'
                and headers.get_content_disposition() == 'attachment'):
            # Publishers may serve a named video from an opaque download URL.
            ext = splitext(headers.get_filename('').lower())[1]
            if ext in MEDIA_TYPES:
                headers.replace_header('Content-Type', MEDIA_TYPES[ext])
        return response

    def _extract_embeds(self, url, webpage, **kwargs):
        entries = super()._extract_embeds(url, webpage, **kwargs)
        if entries:
            return entries
        # Reuse normal content-type detection, cookies, redirects and transport limits on the destination.
        visited = getattr(self, '_publisher_pages', set())
        if url in visited or len(visited) >= 20:
            return []
        visited.add(url)
        self._publisher_pages = visited
        response = kwargs.get('urlh')
        links = DownloadLinks(response.url if response else url)
        links.feed(webpage)
        return [self.url_result(link) for link in links.links if link not in visited]
