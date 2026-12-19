#!/usr/bin/env python3
"""Write a blank, unformatted 1.44 MB (HD MFM) MOOF image for board tests.

Every track on both sides is captured (mapped), 200,000 cells of MFM gap
($4E), so the Mac sees an unreadable disk and offers to initialise it.  The
format then writes every track, and the core saves each one to the file.

MOOF layout (Applesauce): 12-byte header, INFO at 12, TMAP at 80, TRKS at
248 with 160 eight-byte descriptors from 256; track bits from block 3.

usage: make_blank_moof_hd.py <out.moof>
"""
import struct
import sys
import zlib

CELLS = 200000                       # 300 rpm at 1 us a cell (HD MFM)
TRACK_BYTES = CELLS // 8             # 25,000
TRACK_BLOCKS = (TRACK_BYTES + 511) // 512   # 49
NTRACKS = 160                        # 80 cylinders x 2 heads


def mfm_gap_track():
    """$4E repeated, MFM-encoded, MSB first: 12,500 bytes in 200,000 cells."""
    bits = []
    prev = 1                         # the last data bit of the previous $4E is 0; start with 1 for a clean clock
    for _ in range(CELLS // 16):
        for i in range(7, -1, -1):
            d = (0x4E >> i) & 1
            bits.append(1 if (prev == 0 and d == 0) else 0)   # clock bit
            bits.append(d)                                    # data bit
            prev = d
    out = bytearray(TRACK_BYTES)
    for n, b in enumerate(bits):
        if b:
            out[n >> 3] |= 0x80 >> (n & 7)
    return bytes(out)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    track = mfm_gap_track()
    padded = track + bytes(TRACK_BLOCKS * 512 - TRACK_BYTES)

    info = struct.pack('<BBBBB', 1, 3, 0, 0, 8)          # v1, HD MFM, writable, unsynced, 8 x 125 ns
    info += b'MacSE30_MiSTer blank HD'.ljust(32, b' ')
    info += b'\x00'                                       # padding
    info += struct.pack('<HHH', TRACK_BLOCKS, 0, 0)       # largest track, no FLUX chunk
    info = info.ljust(60, b'\x00')

    tmap = bytes(range(NTRACKS))                          # cylinder*2 + head -> track n

    desc = b''
    for n in range(NTRACKS):
        desc += struct.pack('<HHI', 3 + n * TRACK_BLOCKS, TRACK_BLOCKS, CELLS)
    desc = desc.ljust(1280, b'\x00')

    body = b'INFO' + struct.pack('<I', 60) + info
    body += b'TMAP' + struct.pack('<I', 160) + tmap
    body += b'TRKS' + struct.pack('<I', 1280 + NTRACKS * len(padded)) + desc
    assert 12 + len(body) == 1536
    body += padded * NTRACKS

    crc = zlib.crc32(body) & 0xFFFFFFFF
    data = b'MOOF\xff\n\r\n' + struct.pack('<I', crc) + body
    assert len(data) <= 4 * 1024 * 1024, 'over the loader\'s 4 MiB cap'
    with open(sys.argv[1], 'wb') as f:
        f.write(data)
    print('%s: %d bytes, %d tracks of %d cells, CRC %08X' % (sys.argv[1], len(data), NTRACKS, CELLS, crc))


if __name__ == '__main__':
    main()
