"""ElementTree policy for untrusted manifests and subtitle XML in the embedded interpreter."""
import xml.etree.ElementTree as etree

MAX_XML = 8 * 1024**2


class MediaTree(etree.TreeBuilder):
    def doctype(self, name, pubid, system):
        # Expat calls the target before it processes any declarations in the internal subset.
        raise etree.ParseError('Document types are unsupported in media XML')


def fromstring(text):
    if len(text) > MAX_XML:
        raise etree.ParseError('Media XML is too large')
    parser = etree.XMLParser(target=MediaTree())
    parser.feed(text)
    return parser.close()


def configure():
    # The pinned extractors, F4M transport and TTML conversion all use this entry point.
    # Install before importing yt-dlp so its compatibility alias also uses the restricted parser.
    etree.fromstring = fromstring
