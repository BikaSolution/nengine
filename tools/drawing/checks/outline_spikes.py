"""outline_spikes: list the pixels that make a mass's outline look unfinished: spikes, 1-row bumps,
1 px notches and stray specks. Made for hair (where they read as "pixels just sticking out for no good
reason"), useful on any mass against clear ground (a coat's hem, a bush, a cloud).

    python3 outline_spikes.py file.char:part --keys '#X' [--box x0,y0,x1,y1] [--png marked.png]

--keys: the palette keys of the mass (e.g. the hair's two colours). --box: limit the search (e.g. the
head). The mass is the pixels of those keys 4-connected to the top two rows of the box that hold them.
Candidates, all on the outline against clear:
  spike  a mass pixel with clear on three sides, or a 1 px neck (clear on two opposite sides)
  bump   the left, right or top profile steps out for one or two rows and comes straight back (1-0-1)
  notch  a clear pixel with the mass on three sides, or on both sides of one axis (a 1 px gap)
  speck  a group of 1-2 pixels of the keys, off the main mass
It only lists them (and marks them with --png): each is judged by eye. Keep the ones that are a real
feature (a parting, a bun's edge, a curl, a comb), fix the rest. Proven on a cast's heads: the fixes it
pointed to were the ones the author asked for. Stdlib; PNG needs ImageMagick.
"""
import argparse
import os
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lib'))
import charfile  # noqa: E402

D4 = ((0, -1), (0, 1), (-1, 0), (1, 0))


def clear(g, x, y):
    return not (0 <= y < len(g) and 0 <= x < len(g[0])) or g[y][x] == '.'


def candidates(g, keys, box):
    x0, y0, x1, y1 = box
    inb = lambda x, y: x0 <= x <= x1 and y0 <= y <= y1
    top = next(y for y in range(y0, y1 + 1) if any(g[y][x] in keys for x in range(x0, x1 + 1)))
    seed = [(x, y) for y in (top, top + 1) for x in range(x0, x1 + 1) if y <= y1 and g[y][x] in keys]
    m, st = set(seed), list(seed)
    while st:
        x, y = st.pop()
        for dx, dy in D4:
            X, Y = x + dx, y + dy
            if inb(X, Y) and (X, Y) not in m and g[Y][X] in keys:
                m.add((X, Y)); st.append((X, Y))
    out = {}
    for (x, y) in m:
        cl = [clear(g, x + dx, y + dy) for dx, dy in D4]
        if sum(cl) >= 3 or (cl[0] and cl[1]) or (cl[2] and cl[3]):
            out[(x, y)] = 'spike'

    def prof(seq):
        res, v = [], [s for s in seq if s[1] is not None]
        for i in range(1, len(v) - 1):
            a, b, c = v[i - 1][1], v[i][1], v[i + 1][1]
            if (b - a) * (b - c) > 0:
                res.append(v[i])
            if i < len(v) - 2 and b == c and (b - a) * (b - v[i + 2][1]) > 0:
                res += [v[i], v[i + 1]]
        return res
    rows = range(y0, y1 + 1)
    Lp = [(y, next((x for x in range(x0, x1 + 1) if g[y][x] != '.'), None)) for y in rows]
    Rp = [(y, next((x for x in range(x1, x0 - 1, -1) if g[y][x] != '.'), None)) for y in rows]
    Tp = [(x, next((y for y in rows if g[y][x] != '.'), None)) for x in range(x0, x1 + 1)]
    for y, x in prof(Lp) + prof(Rp):
        if (x, y) in m: out.setdefault((x, y), 'bump')
    for x, y in prof(Tp):
        if (x, y) in m: out.setdefault((x, y), 'bump')
    for y in rows:
        for x in range(x0, x1 + 1):
            if g[y][x] == '.':
                nb = [(x + dx, y + dy) in m for dx, dy in D4]
                if sum(nb) >= 3 or (nb[0] and nb[1]) or (nb[2] and nb[3]):
                    out[(x, y)] = 'notch'
    seen = set()
    for y in rows:
        for x in range(x0, x1 + 1):
            if g[y][x] in keys and (x, y) not in m and (x, y) not in seen:
                grp, st = {(x, y)}, [(x, y)]
                while st:
                    a, b = st.pop()
                    for dx in (-1, 0, 1):
                        for dy in (-1, 0, 1):
                            p = (a + dx, b + dy)
                            if p not in grp and inb(*p) and g[p[1]][p[0]] in keys and p not in m:
                                grp.add(p); st.append(p)
                seen |= grp
                if len(grp) <= 2 and any(clear(g, a + dx, b + dy) for a, b in grp for dx, dy in D4):
                    for p in grp: out[p] = 'speck'
    return out, m


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('spec'), ap.add_argument('--keys', required=True), ap.add_argument('--box')
    ap.add_argument('--png'), ap.add_argument('--pal'), ap.add_argument('--scale', type=float, default=10)
    charfile.add_palette_arg(ap)
    a = ap.parse_args()
    g, pal = charfile.load(a.spec, a.pal)
    box = tuple(map(int, a.box.split(','))) if a.box else (0, 0, len(g[0]) - 1, len(g) - 1)
    out, m = candidates(g, a.keys, box)
    print('%s: mass %d px, %d candidates' % (a.spec, len(m), len(out)))
    for (x, y), k in sorted(out.items(), key=lambda t: (t[0][1], t[0][0])):
        print('   %-5s (%d,%d)' % (k, x, y))
    if a.png:
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'g.png')
            charfile.render_png(g, pal, p, 'green', a.scale, charfile.palette_numbers(a.palette))
            args = [p, '-fill', 'none', '-stroke', '#00ffff', '-strokewidth', '2']
            s = a.scale
            for (x, y) in out:
                args += ['-draw', 'rectangle %d,%d %d,%d' % (x * s, y * s, (x + 1) * s - 1, (y + 1) * s - 1)]
            charfile.magick(args + [a.png])
        print('wrote', a.png)


if __name__ == '__main__':
    main()
