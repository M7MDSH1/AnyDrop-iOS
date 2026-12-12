"""Remove upstream extractor self-test data from the verified, installed iOS wheel."""
import ast
from importlib.util import resolve_name
from pathlib import Path
import sys

# Runtime modules flagged in the verified 2026.12.6 wheel after removing upstream test payloads.
EXCLUDED = set('''
adultswim aenetworks americastestkitchen ard arte asobichannel bibeltv bitchute ciscolive cybrary
dailymotion dangalplay espn fox go googledrive imggaming iqiyi loco mzaalo nationalgeographic nbc
nfl npr ntvcojp nytimes polskieradio radiocanada redbee redbulltv rtp scrippsnetworks shahid
skynewsau stacommu tbs toutv trunews tver tvw vice viddler videa vimeo vrt weverse wrestleuniverse
wykop yle_areena zingmp3
'''.split())


TEST_DATA = {'_TEST', '_TESTS', '_WEBPAGE_TESTS'}


def trim(file):
    source = file.read_bytes()
    lines = source.splitlines(keepends=True)
    offsets = [0]
    for line in lines:
        offsets.append(offsets[-1] + len(line))
    ranges = []
    for definition in ast.parse(source).body:
        if not isinstance(definition, ast.ClassDef):
            continue
        for statement in definition.body:
            if isinstance(statement, ast.Assign) and len(statement.targets) == 1:
                target = statement.targets[0]
                if isinstance(target, ast.Name) and target.id in TEST_DATA:
                    start = offsets[statement.lineno - 1] + statement.col_offset
                    end = offsets[statement.end_lineno - 1] + statement.end_col_offset
                    ranges.append((start, end))
    for start, end in reversed(ranges):
        source = source[:start] + b'pass  # upstream extractor self-test omitted' + source[end:]
    if ranges:
        ast.parse(source)
        file.write_bytes(source)
    return len(ranges)


def dependencies(file, root):
    relative = file.relative_to(root).with_suffix('').parts
    package = '.'.join(('yt_dlp', 'extractor', *relative[:-1]))
    imports = set()
    for node in ast.walk(ast.parse(file.read_bytes())):
        if isinstance(node, ast.ImportFrom):
            name = resolve_name('.' * node.level + (node.module or ''), package)
            imports.add(name)
            imports.update(f'{name}.{alias.name}' for alias in node.names)
        elif isinstance(node, ast.Import):
            imports.update(alias.name for alias in node.names)
    return {name.split('.')[2] for name in imports if name.startswith('yt_dlp.extractor.')}


def remove_modules(root):
    files = list(root.rglob('*.py'))
    modules = {p: p.relative_to(root).parts[0].split('.')[0] for p in files}
    missing = EXCLUDED - set(modules.values())
    if missing:
        raise SystemExit('Extractor inventory changed; review the pinned wheel')
    edges = {}
    registries = {'_extractors', 'lazy_extractors', 'extractors', '__init__'}
    for file, name in modules.items():
        if name not in registries:
            edges.setdefault(name, set()).update(dependencies(file, root))
    blocked = EXCLUDED.copy()
    while dependents := {name for name, uses in edges.items() if uses & blocked} - blocked:
        blocked.update(dependents)
    if blocked & {'common', 'generic', 'youtube', 'openload'}:
        raise SystemExit('A required engine component needs dependency review')

    eager = root / '_extractors.py'
    source = eager.read_text(encoding='utf-8').splitlines(keepends=True)
    for node in reversed(ast.parse(''.join(source)).body):
        if isinstance(node, ast.ImportFrom) and node.module.split('.')[0] in blocked:
            del source[node.lineno - 1:node.end_lineno]
    eager.write_text(''.join(source), encoding='utf-8')

    lazy = root / 'lazy_extractors.py'
    source = lazy.read_text(encoding='utf-8').splitlines(keepends=True)
    nodes = ast.parse(''.join(source)).body
    removed = set()
    for node in nodes:
        if not isinstance(node, ast.ClassDef):
            continue
        for field in node.body:
            if isinstance(field, ast.Assign) and isinstance(field.targets[0], ast.Name) and field.targets[0].id == '_module':
                if isinstance(field.value.value, str) and field.value.value.split('.')[2] in blocked:
                    removed.add(node.name)
    for node in reversed(nodes):
        if isinstance(node, ast.ClassDef) and node.name in removed:
            del source[node.lineno - 1:node.end_lineno]
        elif isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name) and node.targets[0].id == '_CLASS_LOOKUP':
            keys = [key.value for key in node.value.keys if key.value not in removed]
            source[node.lineno - 1:node.end_lineno] = ['_CLASS_LOOKUP = {\n', *[f'    {key!r}: {key},\n' for key in keys], '}\n']
    lazy.write_text(''.join(source), encoding='utf-8')
    for file, name in modules.items():
        if name in blocked:
            file.unlink()
    print(f'Excluded {len(blocked)} modules including {len(blocked - EXCLUDED)} import dependents; removed {len(removed)} registered or base classes.')


if __name__ == '__main__':
    root = Path(sys.argv[1]) / 'yt_dlp' / 'extractor'
    if not (root / 'common.py').is_file():
        raise SystemExit('Verified extractor distribution missing')
    print('Upstream test declarations removed:', sum(trim(module) for module in root.rglob('*.py')))
    remove_modules(root)
