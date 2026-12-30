"""Generate the pack catalog from the pinned runtime checkout's models directory."""
import gzip
import hashlib
import json
from pathlib import Path
import struct
import sys


def languages(stream):
    def number(fmt):
        return struct.unpack(fmt, stream.read(struct.calcsize(fmt)))[0]

    def string():
        return stream.read(number('<H')).decode()

    assert stream.read(4) in (b'TZF3', b'TZF4', b'TZF5', b'TZF6', b'TZF7')
    config = {string(): number('<i') for _ in range(number('<I'))}
    text = {string(): string() for _ in range(number('<I'))}
    return [text[f'lang.{i}'] for i in range(config['n_langs'])]


catalog = []
for path in sorted(Path(sys.argv[1]).glob('*.gz')):
    with gzip.open(path) as stream:
        codes = languages(stream) if path.name.endswith('.tzf.gz') else []
    catalog.append(dict(name=path.name, size=path.stat().st_size,
                        sha256=hashlib.sha256(path.read_bytes()).hexdigest(), languages=codes))
assert len(catalog) == 41
print('[\n' + ',\n'.join('  ' + json.dumps(item, ensure_ascii=False) for item in catalog) + '\n]')
