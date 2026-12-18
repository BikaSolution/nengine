"""outer_rim: give a dark mass a 1 px rim of a lighter key on its outer edge, so it holds on a dark
ground (black clothes and shoes on a black room).

    python3 outer_rim.py in.char:part --box x0,y0,x1,y1 [--box ...] [--from '#'] [--to '&'] \
        [--out new.txt] [--check]

Every pixel of key --from (default black '#') inside a listed box that touches clear on a side (up, down,
left or right) becomes key --to, whatever lies inside it. The default --to is the rim the rule was proven
with: one neutral step of 85 a channel lighter than --from, as the screen shows it. Under the card's own
sixteen that is dark grey '&' on black; with --palette (the room's .palette) it is the palette's slot
nearest that step and lighter than --from, and the script says which slot and colour it took. A person
wears one rim in every room: give --palette once for each room the figure is seen in. The rim is
chosen under the first; each line then says how the rim and the mass show in that palette, and the
script fails (exit 1) when the rim is not lighter than the mass in one of them. The boxes are the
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


# The proven rim: one neutral step lighter than the mass (black 0 to dark grey 85, a channel).
STEP = 85


def rim_key(pal, src, palette):
    """The key to rim `src` with under `palette`: of the slots the legend has keys for, the one whose
    shown colour is nearest one neutral STEP above src's and lighter than it. -> (key, slot, rgb)."""
    seen = charfile.through(pal, palette)
    base = seen[src]
    want = tuple(min(c + STEP, 255) for c in base)
    light = lambda c: 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]
    best = None
    for k, v in pal.items():
        if v not in charfile.SLOTS or light(seen[k]) <= light(base):
            continue
        d = sum((x - y) ** 2 for x, y in zip(seen[k], want))
        if best is None or d < best[0]:
            best = (d, k)
    if best is None:
        raise SystemExit('no slot in this palette is lighter than %r: pass --to' % src)
    k = best[1]
    return k, charfile.SLOTS.index(pal[k]), seen[k]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('spec'), ap.add_argument('--box', action='append', required=True)
    ap.add_argument('--from', dest='src', default='#'), ap.add_argument('--to', dest='dst')
    ap.add_argument('--out'), ap.add_argument('--check', action='store_true'), ap.add_argument('--pal')
    ap.add_argument('--palette', action='append', help='a .palette file to show the slots through; give '
                    'it once for each room the figure is seen in (default: the card\'s own sixteen)')
    a = ap.parse_args()
    g, pal = charfile.load(a.spec, a.pal)
    palettes = [(p, charfile.palette_numbers(p)) for p in (a.palette or [None])]
    if a.dst is None:
        a.dst, slot, rgb = rim_key(pal, a.src, palettes[0][1])
        print('rim: %s (slot %d, shown %02X%02X%02X)' % (a.dst, slot, *rgb))
    if a.dst not in pal or a.src not in pal:
        raise SystemExit('%s or %s has no legend in %s' % (a.src, a.dst, a.spec))
    light = lambda c: 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]
    dark = []
    for name, palette in palettes:
        seen = charfile.through(pal, palette)
        ok = light(seen[a.dst]) > light(seen[a.src])
        print('  %s: rim %s shows %02X%02X%02X, mass %s %02X%02X%02X: %s' % (
            os.path.basename(name) if name else 'as stored', a.dst, *seen[a.dst], a.src, *seen[a.src],
            'lighter' if ok else 'NOT lighter'))
        if not ok:
            dark.append(os.path.basename(name) if name else 'as stored')
    boxes = [tuple(map(int, b.split(','))) for b in a.box]
    new, n = rim(g, boxes, a.src, a.dst)
    print('%s: %d pixel(s) %s -> %s' % (a.spec, n, a.src, a.dst))
    if a.out and not a.check:
        open(a.out, 'w').write('\n'.join(['; outer_rim %s' % ' '.join(sys.argv[1:])] + new) + '\n')
        print('wrote', a.out)
    if dark:
        raise SystemExit('outer_rim: the rim is not lighter than the mass under %s' % ', '.join(dark))


if __name__ == '__main__':
    main()
