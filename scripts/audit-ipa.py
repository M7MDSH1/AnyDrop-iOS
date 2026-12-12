"""Inspect the uploaded IPA layout and secret indicators without echoing file contents."""
import hashlib
from pathlib import Path, PurePosixPath
import plistlib
import re
import sys
import zipfile

APP = 'Payload/AnyDrop.app/'
REQUIRED = ['AnyDrop', 'Info.plist', 'PlugIns/AnyDropShare.appex/AnyDropShare',
            'Frameworks/Python.framework/Python', 'Frameworks/_ssl.framework/_ssl',
            'app/anydrop_engine.py', 'app/anydrop_network.py', 'app/anydrop_xml.py',
            'app/publisher_media.py', 'app_packages/certifi/cacert.pem']
PRIVATE_KEY = re.compile(rb'-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----\s+[A-Za-z0-9+/=\r\n]{60,}')
FORBIDDEN = {'.p8', '.p12', '.pfx', '.mobileprovision', '.log', '.key', '.xctest', '.dsym', '.xcresult'}


def require(condition, message):
    if not condition:
        raise SystemExit('IPA inspection failed: ' + message)


def main(path):
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        require(len(names) == len(set(names)), 'duplicate archive member')
        for item in REQUIRED:
            require(APP + item in names, 'required bundle component missing')
        excluded = set(Path(__file__).with_name('excluded-extractors.txt').read_text().split())
        require(not any(n.startswith((APP + 'app/', APP + 'app_packages/')) and n.endswith('.pyc') for n in names),
                'host-generated Python bytecode')
        extractors = APP + 'app_packages/yt_dlp/extractor/'
        for name in names:
            if name.startswith(extractors):
                relative = name[len(extractors):].removeprefix('__pycache__/')
                module = relative.partition('/')[0].partition('.')[0]
                require(module not in excluded, 'excluded upstream extractor present')
        for member in archive.infolist():
            name = PurePosixPath(member.filename)
            require('..' not in name.parts and not name.is_absolute() and name.parts[0] == 'Payload',
                    'unexpected archive path')
            require(not any(part in ('.git', 'Fixtures', 'AnyDropTests', 'AnyDropUITests', 'idle_test', 'tests') or
                            part.lower().endswith(tuple(FORBIDDEN)) or part == '.env' or part.startswith('.env.')
                            or part in ('id_rsa', 'id_ed25519') for part in name.parts), 'development or signing material')
            if not member.is_dir():
                data = archive.read(member)  # also validates member CRC
                require(PRIVATE_KEY.search(data) is None, 'private-key material')
        require(not any('/Frameworks/_test' in n or '/Frameworks/_xxtest' in n or
                        '/Frameworks/_ctypes_test.' in n for n in names), 'CPython test framework')
        require(not any('/Frameworks/_lzma.framework/' in n for n in names), 'unneeded XZ codec')
        plist = plistlib.loads(archive.read(APP + 'Info.plist'))
        require(plist.get('DTPlatformName') == 'iphoneos', 'expected device build')
        require('NSPhotoLibraryAddUsageDescription' in plist and 'NSPhotoLibraryUsageDescription' not in plist,
                'unexpected Photos permission')
        require(plist.get('NSAppTransportSecurity', {}) == {'NSAllowsArbitraryLoadsInWebContent': True},
                'unexpected transport exception')
        wheels = sorted(n.split('/')[-2].removesuffix('.dist-info') for n in names
                        if n.startswith(APP + 'app_packages/') and n.endswith('.dist-info/METADATA'))
        require(all(any(w.startswith(prefix) for w in wheels) for prefix in ['certifi-', 'yt_dlp-']) and len(wheels) == 2,
                'unexpected Python distributions')
        ssl = re.search(rb'OpenSSL \d+\.\d+\.\d+[a-z]?', archive.read(APP + 'Frameworks/_ssl.framework/_ssl'))
        require(ssl is not None and ssl[0] == b'OpenSSL 3.5.10', 'unexpected OpenSSL runtime')
        print(f'{len(names)} entries, {", ".join(wheels)}, {ssl[0].decode()}')
    with path.open('rb') as ipa:
        digest = hashlib.sha256()
        for block in iter(lambda: ipa.read(1024 * 1024), b''):
            digest.update(block)
        print('IPA SHA-256', digest.hexdigest())


if __name__ == '__main__':
    main(Path(sys.argv[1]))
