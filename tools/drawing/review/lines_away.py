"""lines_away: is the figure designed and lit, or only described and outlined?

    python3 lines_away.py file.char:part [more specs ...] [--png out.png] [--ground green] [--scale 3]
    python3 lines_away.py grid.txt --pal some.char ...

Prints, per figure: its pixel count; the mirror symmetry of its silhouette and of its colours about its
middle column (a front stand much above 0.6 in colour reads as a doll); and per colour its share of the
figure and how much of that colour is 1 px line (a run of 1 px across or down).
--png writes each figure beside itself with every 1 px line replaced by the plane round it (three
passes): what is left is the form. A figure that keeps a lit plane, a local colour and a shade with its
lines gone is designed and lit; one that becomes a flat slab was carried by outlines.

Proven on a cast of nine: the three figures the author rated great kept light, local colour and shade
with the lines away, the six he rated bad became slabs. Necessary, not sufficient: passing these numbers
does not prove a figure is good. Stdlib; PNG needs ImageMagick.
"""
import argparse
import collections
import os
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lib'))
import charfile  # noqa: E402


def runs(g, x, y):
    h, w, c = len(g), len(g[0]), g[y][x]
    a = b = x
    while a > 0 and g[y][a - 1] == c: a -= 1
    while b < w - 1 and g[y][b + 1] == c: b += 1
    t = u = y
    while t > 0 and g[t - 1][x] == c: t -= 1
    while u < h - 1 and g[u + 1][x] == c: u += 1
    return b - a + 1, u - t + 1


def measure(g, pal, name, palette=None):
    h, w = len(g), len(g[0])
    tot, thin = collections.Counter(), collections.Counter()
    for y in range(h):
        for x in range(w):
            c = g[y][x]
            if c == '.': continue
            tot[c] += 1
            if min(runs(g, x, y)) == 1: thin[c] += 1
    n = sum(tot.values())
    xs = [x for y in range(h) for x in range(w) if g[y][x] != '.']
    m = min(xs) + max(xs)
    sil = col = 0
    for y in range(h):
        for x in range(w):
            if g[y][x] == '.' or not 0 <= m - x < w: continue
            sil += g[y][m - x] != '.'
            col += g[y][m - x] == g[y][x]
    print('%s: %d px; silhouette symmetry %.2f, colour symmetry %.2f' % (name, n, sil / n, col / n))
    for c, k in tot.most_common():
        col = charfile.shown(pal[c], palette) if c in pal else None
        print('   %s %-14s %4.1f%% of the figure, %3.0f%% of it as 1 px line' % (c, col, 100 * k / n, 100 * thin[c] / k))


def lines_removed(rows):
    g = [list(r) for r in rows]
    h, w = len(g), len(g[0])
    for _ in range(3):
        thin = [[g[y][x] != '.' and min(runs(g, x, y)) == 1 for x in range(w)] for y in range(h)]
        ng, changed = [r[:] for r in g], 0
        for y in range(h):
            for x in range(w):
                if not thin[y][x]: continue
                cnt = collections.Counter()
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        yy, xx = y + dy, x + dx
                        if (dy or dx) and 0 <= yy < h and 0 <= xx < w and g[yy][xx] != '.' and not thin[yy][xx]:
                            cnt[g[yy][xx]] += 1
                if cnt:
                    ng[y][x] = cnt.most_common(1)[0][0]; changed += 1
        g = ng
        if not changed: break
    return [''.join(r) for r in g]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('specs', nargs='+')
    ap.add_argument('--png'), ap.add_argument('--ground', default='green'), ap.add_argument('--pal')
    ap.add_argument('--scale', type=float, default=3)
    charfile.add_palette_arg(ap)
    a = ap.parse_args()
    tiles = []
    palette = charfile.palette_numbers(a.palette)
    with tempfile.TemporaryDirectory() as d:
        for i, spec in enumerate(a.specs):
            g, pal = charfile.load(spec, a.pal)
            measure(g, pal, spec, palette)
            if a.png:
                for j, rows in enumerate((g, lines_removed(g))):
                    p = os.path.join(d, '%d_%d.png' % (i, j))
                    charfile.render_png(rows, pal, p, a.ground, a.scale, palette)
                    tiles.append(p)
        if a.png:
            charfile.magick(['-background', '#222'] + tiles + ['-bordercolor', '#222', '-border', '4',
                                                               '-gravity', 'south', '+append', a.png])
            print('wrote', a.png, '(each figure as drawn, then with its 1 px lines away)')


if __name__ == '__main__':
    main()
