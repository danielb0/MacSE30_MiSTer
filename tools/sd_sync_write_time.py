# SD write-cost probe for KNOWN ISSUES 67 (large disk writes). Run on the
# MiSTer as root: python3 sd_sync_write_time.py [path]. Overwrites an 8 MB
# scratch file with O_SYNC writes of 16/64/256 KB, the way Main writes a
# mounted image, prints ms per write and MB/s, then deletes the file.
import os, sys, time
p = sys.argv[1] if len(sys.argv) > 1 else '/media/fat/wtest.bin'
size = 8*1024*1024
with open(p, 'wb') as f: f.write(b'\0'*size)
os.sync()
for bs in (16384, 65536, 262144):
    for rep in range(3):
        fd = os.open(p, os.O_RDWR | os.O_SYNC)
        buf = os.urandom(bs)
        t = time.monotonic()
        for off in range(0, size, bs):
            os.lseek(fd, off, 0)
            os.write(fd, buf)
        dt = time.monotonic() - t
        os.close(fd)
        n = size // bs
        print(f'{bs//1024:4d} KB: {dt*1000/n:7.2f} ms/write  {size/dt/1e6:6.2f} MB/s')
os.remove(p)
