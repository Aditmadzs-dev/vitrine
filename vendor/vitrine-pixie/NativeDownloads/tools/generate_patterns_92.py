"""Generate diagnostic-only patterns from a known Spotify 9.2 reference executable."""
import json
import struct
import sys
from pathlib import Path

from discover_target import discover
from patch_native_restrictions import layout
from target_patterns import scan_context

ROOT = Path(__file__).resolve().parents[1]
REFERENCES = {
    'bedf0071845d39bbb2d096f9a8095e66': ('9.2.2', '920202587'),
    'd7a6a3ae1b3a3f7c9f9029d39340d28e': ('9.2.4', '920402656'),
    'e6a02ac3684837989354259cb0f381e9': ('9.2.6', '920602785'),
}


def generate(data):
    _, _, segments, uuid = layout(data)
    if uuid.hex() not in REFERENCES:
        raise ValueError('Reference executable UUID is not a known Spotify 9.2 build')
    version, build = REFERENCES[uuid.hex()]
    profile = discover(data, version, build)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b'__TEXT')
    if not protection & 4:
        raise ValueError('Reference text is not executable')
    sites = {f'trace_{point["name"]}': int(point['address'], 16)
             for point in profile['trace_points'] if point['name'] in ('Success', 'Failure')}
    sites.update({f'export_{point["name"]}': int(point['entry'], 16)
                  for point in profile['export_patch']['points']
                  if point['name'] in ('CacheKey', 'StreamKey', 'CacheCipher', 'CacheCipherApple',
                                       'MediaKeyPath', 'MediaKeyBlob', 'MediaRecord', 'UnsealedMediaKey')})
    signatures = []
    for name, address in sites.items():
        start = address - 32
        if start < vm or start + 96 > vm + size or start % 4:
            raise ValueError(f'{name} outside executable text')
        window = data[offset + start - vm:offset + start - vm + 96]
        mask = bytearray(b'\xff' * len(window))
        for i in range(0, len(window), 4):
            word = struct.unpack_from('<I', window, i)[0]
            if word & 0x7c000000 == 0x14000000:
                struct.pack_into('<I', mask, i, 0xfc000000)
            elif word & 0x1f000000 == 0x10000000:
                struct.pack_into('<I', mask, i, 0x9f00001f)
            elif word & 0xff000010 == 0x54000000:
                struct.pack_into('<I', mask, i, 0xff00001f)
            elif word & 0x7e000000 in (0x34000000, 0x36000000):
                struct.pack_into('<I', mask, i, 0xff00001f)
            elif word & 0x3b000000 == 0x18000000:
                struct.pack_into('<I', mask, i, 0xff00001f)
        signatures.append({'name': name, 'reference': hex(address), 'offset': 32,
                           'bytes': window.hex(), 'mask': mask.hex()})
    catalog = {'reference_uuid': uuid.hex(), 'reference_version': version,
               'reference_build': build, 'diagnostic_only': True, 'signatures': signatures}
    hits = scan_context(data, catalog)
    for signature in signatures:
        if hits[signature['name']] != [int(signature['reference'], 16)]:
            raise ValueError(f"{signature['name']} is not unique in the reference executable")
    return catalog


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('usage: generate_patterns_92.py <unmodified Spotify executable>')
    catalog = generate(Path(sys.argv[1]).read_bytes())
    (ROOT / f"targets/patterns-{catalog['reference_version']}.json").write_text(json.dumps(catalog, indent=2) + '\n')
