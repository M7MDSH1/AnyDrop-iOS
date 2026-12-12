"""Support a publisher's HTML download links alongside yt-dlp's standard page handling."""
from html.parser import HTMLParser
from urllib.parse import urljoin, urldefrag

from yt_dlp.extractor.generic import GenericIE
from anydrop_network import web_url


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
        extensions = ('.mp4', '.mov', '.m4v', '.mkv', '.webm', '.m4a', '.mp3', '.aac', '.ogg', '.wav')
        if parts.path.lower().endswith(extensions) or (values.get('download') or '').lower().endswith(extensions):
            self.links[link] = None


class PublisherPageIE(GenericIE):
    @classmethod
    def ie_key(cls):
        return GenericIE.ie_key()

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
