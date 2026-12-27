#!/usr/bin/env python3
"""Compare tb_iisi's instruction trace with MAME's.

  cmp_mame.py <mame trace> <sim trace> [max detours]

The MAME trace is the debugger's `trace file,maincpu,noloop`.  Addresses in
the ROM ($408xxxxx, $00Axxxxx, or the overlay at 0 after reset) compare by
ROM offset.  Where the traces part, each is searched up to WINDOW
instructions ahead for a run of SYNC matching addresses; such a detour is
reported and the comparison goes on.  It stops at a split that doesn't
rejoin, or after the given number of detours (default 20).
"""
import sys

WINDOW = 4000
SYNC = 16


def norm(a):
    if (a >> 20) in (0x408, 0x00A) or a < 0x80000:
        return a & 0x7FFFF
    return a


def mame(path):
    out, text = [], []
    with open(path, errors="replace") as f:
        for line in f:
            if len(line) > 9 and line[8] == ":":
                try:
                    out.append(norm(int(line[:8], 16)))
                    text.append(line.rstrip())
                except ValueError:
                    pass
    return out, text


def sim(path):
    with open(path) as f:
        return [norm(a) for a in (int(l[:8], 16) for l in f) if a]


def rejoin(m, s, i, j):
    for d in range(1, WINDOW):
        for di in range(0, d + 1):
            dj = d - di
            a, b = i + di, j + dj
            if m[a:a + SYNC] == s[b:b + SYNC] and len(m[a:a + SYNC]) == SYNC:
                return a, b
    return None


def main():
    m, text = mame(sys.argv[1])
    s = sim(sys.argv[2])
    limit = int(sys.argv[3]) if len(sys.argv) > 3 else 20
    i = j = 0
    detours = 0
    while i < len(m) and j < len(s):
        if m[i] == s[j]:
            i += 1
            j += 1
            continue
        r = rejoin(m, s, i, j)
        head = f"at MAME {i} / sim {j}: MAME {m[i]:06X}, sim {s[j]:06X}"
        if r is None:
            print(f"SPLIT {head}, no rejoin within {WINDOW}")
            for t in text[max(0, i - 12):i + 1]:
                print("  ", t)
            print("   sim next:", " ".join(f"{x:06X}" for x in s[j:j + 16]))
            return 1
        print(f"detour {head}; rejoin after {r[0] - i} MAME, {r[1] - j} sim")
        i, j = r
        detours += 1
        if detours >= limit:
            break
    print(f"compared to MAME {i} / sim {j} of {len(m)} / {len(s)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
