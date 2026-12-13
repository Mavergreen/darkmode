#!/usr/bin/env python3
# platform: host-agnostic -- Python 3 standard library only
# tools/make-icon.py OUT.icns: darkmode's icon, drawn here: a disc, its left half near-black and
# its right half near-white, in a thin grey ring. Original artwork, public domain as the rest.
import math, struct, sys, zlib

def png(n):
    rows = []
    c = (n - 1) / 2.0
    r = n * 0.42
    ring = max(1.0, n / 64.0)
    ss = 4  # supersamples per axis
    for y in range(n):
        row = bytearray([0])
        for x in range(n):
            acc = [0.0, 0.0, 0.0, 0.0]
            for sy in range(ss):
                for sx in range(ss):
                    px = x + (sx + 0.5) / ss - 0.5
                    py = y + (sy + 0.5) / ss - 0.5
                    d = math.hypot(px - c, py - c)
                    if d > r:
                        continue
                    if d > r - ring:
                        col = (128, 128, 128)
                    elif px < c:
                        col = (28, 28, 30)
                    else:
                        col = (242, 242, 244)
                    acc[0] += col[0]; acc[1] += col[1]; acc[2] += col[2]; acc[3] += 255
            k = ss * ss
            a = acc[3] / k
            if a:
                row += bytes([int(acc[0] / (acc[3] / 255)), int(acc[1] / (acc[3] / 255)), int(acc[2] / (acc[3] / 255)), int(a)])
            else:
                row += bytes(4)
        rows.append(bytes(row))
    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', n, n, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(b''.join(rows), 9)) + chunk(b'IEND', b''))

# icns PNG entries 10.9 reads: icp4/icp5/icp6 (16/32/64), ic07-ic10 (128-1024), ic11-ic14 (@2x)
TYPES = [(b'icp4', 16), (b'icp5', 32), (b'icp6', 64), (b'ic07', 128), (b'ic08', 256), (b'ic09', 512),
         (b'ic10', 1024), (b'ic11', 32), (b'ic12', 64), (b'ic13', 256), (b'ic14', 512)]
cache = {}
body = b''
for t, n in TYPES:
    if n not in cache:
        cache[n] = png(n)
    body += t + struct.pack('>I', 8 + len(cache[n])) + cache[n]
with open(sys.argv[1], 'wb') as f:
    f.write(b'icns' + struct.pack('>I', 8 + len(body)) + body)
