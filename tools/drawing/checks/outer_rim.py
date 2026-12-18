"""outer_rim: give a dark mass a 1 px rim of a lighter key on its outer edge, so it holds on a dark
ground (black clothes and shoes on a black room).

    python3 outer_rim.py in.char:part --box x0,y0,x1,y1 [--box ...] [--from '#'] [--to '&'] \
        [--out new.txt] [--check]

Every pixel of key --from (default black '#') inside a listed box that touches clear on a side (up, down,
left or right) becomes key --to (default dark grey '&'), whatever lies inside it. The boxes are the
material to rim (a coat, the shoes): they keep the rule off hair, skin, and black used as another
colour's shade. Running it twice changes nothing. --check only reports how many pixels would change
(0 means the rule already holds). Writes the new grid as text (--out) for the artist to paste or build.

Proven: on a black ground this was the one rule (of five tried) that gave a figure in black clothes its
whole body back with a clear step in value, while keeping the coat black on light grounds; it lost only
1 px of width on dark grey floors. A first version that skipped edge pixels with a coloured line just
inside left a black outline round grey (rejected): the box, not that test, protects other materials.
Not for hair: black hair holds on black through two or three bold lit strands across the mass, never a
ring. Stdlib.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lib'))
import charfile  # noqa: E402

D4 = ((0, -1), (0, 1), (-1, 0), (1, 0))


def rim(rows, boxes, src='#', dst='&'):
    g = [list(r) for r in rows]
    clear = lambda x, y: not (0 <= y < len(g) and 0 <= x < len(g[0])) or g[y][x] == '.'
    inbox = lambda x, y: any(x0 <= x <= x1 and y0 <= y <= y1 for x0, y0, x1, y1 in boxes)
    out = [r[:] for r in g]
    n = 0
    for y in range(len(g)):
        for x in range(len(g[0])):
            if g[y][x] == src and inbox(x, y) and any(clear(x + dx, y + dy) for dx, dy in D4):
                out[y][x] = dst; n += 1
    return [''.join(r) for r in out], n


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('spec'), ap.add_argument('--box', action='append', required=True)
    ap.add_argument('--from', dest='src', default='#'), ap.add_argument('--to', dest='dst', default='&')
    ap.add_argument('--out'), ap.add_argument('--check', action='store_true'), ap.add_argument('--pal')
    a = ap.parse_args()
    g, pal = charfile.load(a.spec, a.pal)
    boxes = [tuple(map(int, b.split(','))) for b in a.box]
    new, n = rim(g, boxes, a.src, a.dst)
    print('%s: %d pixel(s) %s -> %s' % (a.spec, n, a.src, a.dst))
    if a.out and not a.check:
        open(a.out, 'w').write('\n'.join(['; outer_rim %s' % ' '.join(sys.argv[1:])] + new) + '\n')
        print('wrote', a.out)


if __name__ == '__main__':
    main()
