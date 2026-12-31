#!/usr/bin/env python3
"""Remove any APK Signing Block (and stray gap) before the ZIP central
directory, in place. apksigner re-signing an APK whose normalized form
still carries a stale/partial signing block fails with
'APK Signing Block not found at the start of the Signing Block'
(v1.1.0 release run #10). Stripping guarantees apksigner sees a plain
ZIP and generates a fresh block. Entry data and central directory are
preserved byte-for-byte; only the CD offset in EOCD is adjusted."""
import struct, sys, zipfile

path = sys.argv[1]
data = open(path, 'rb').read()
eocd = data.rfind(b'PK\x05\x06')
if eocd < 0:
    sys.exit('no EOCD')
cd_size, cd_off = struct.unpack_from('<II', data, eocd + 12)
z = zipfile.ZipFile(path)
entries_end = 0
for i in z.infolist():
    extra_len = struct.unpack_from('<H', data, i.header_offset + 28)[0]
    entries_end = max(entries_end, i.header_offset + 30 +
                      len(i.filename.encode()) + extra_len + i.compress_size)
gap = cd_off - entries_end
print(f'{path}: entries_end={entries_end} cd_off={cd_off} gap={gap}')
if gap <= 0:
    print('no signing block/gap to strip')
    sys.exit(0)
out = bytearray(data[:entries_end] + data[cd_off:])
new_eocd = eocd - gap
struct.pack_into('<I', out, new_eocd + 16, entries_end)
open(path, 'wb').write(out)
print(f'stripped {gap} bytes; new size {len(out)}')
