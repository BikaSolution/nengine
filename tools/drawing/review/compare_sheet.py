"""compare_sheet: a labelled side-by-side sheet of figures or portraits, at several scales, on a ground.

    python3 compare_sheet.py --out sheet.png [--scales 3,1] [--ground green] [--title "..."] \
        path/a.char:front=Before path/b.char:front=After grid.txt=Mock ...

Each item is a grid spec (`file.char:part`, `file.sprite` or `file.sprite:N` for frame N, or a text
grid) with an optional `=Label`. One row per scale,
bottoms aligned, labels under each tile. Use it to put new work beside the approved bars and the file it
replaces, at game size (1x) and enlarged (3x-4x), on the grounds the game shows (green for stands,
yellow for portraits, black and sand to test edges). This is how every judgement in a review starts:
never judge a figure alone, and never only enlarged.

Grounds: green, yellow, black, sand, grey, slot:N, or a hex colour like 806040. With --palette (a
.palette file: the room's), every figure is drawn through it as the screen would show it, and so are
the grounds that are slots (yellow and black are the slots the palette names so, under the card's
names slots 14 and 0; slot:N, any of the palette's slots, the card's 64 without one); green,
sand and grey are judging grounds and stay as they are. Stdlib + ImageMagick.
"""
import argparse
import os
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lib'))
import charfile  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--out', required=True)
    ap.add_argument('--scales', default='3,1')
    ap.add_argument('--ground', default='green')
    ap.add_argument('--title', default='')
    ap.add_argument('--pal', help='a .char whose palette text grids use (default bEGA)')
    ap.add_argument('items', nargs='+')
    charfile.add_palette_arg(ap)
    a = ap.parse_args()
    palette = charfile.palette_numbers(a.palette)
    bg = charfile.ground(a.ground, palette)
    with tempfile.TemporaryDirectory() as d:
        rows = []
        for si, s in enumerate(float(x) for x in a.scales.split(',')):
            tiles = []
            for i, it in enumerate(a.items):
                spec, _, label = it.partition('=')
                g, pal = charfile.load(spec, a.pal)
                p = os.path.join(d, 't%d_%d.ppm' % (si, i))
                charfile.write_ppm(g, charfile.through(pal, palette), bg, p)
                t = os.path.join(d, 't%d_%d.png' % (si, i))
                args = [p, '-filter', 'point', '-resize', '%g%%' % (s * 100)]
                if label and s >= 2:
                    args += ['-background', '#222', '-fill', 'white', '-pointsize', '14', 'label:' + label,
                             '-gravity', 'center', '-append']
                charfile.magick(args + ['-bordercolor', '#222', '-border', '6', t])
                tiles.append(t)
            r = os.path.join(d, 'r%d.png' % si)
            charfile.magick(['-background', '#222'] + tiles + ['-gravity', 'south', '+append', r])
            rows.append(r)
        args = ['-background', '#222'] + rows + ['-gravity', 'west', '-append']
        if a.title:
            args += ['-gravity', 'northwest', '-splice', '0x28', '-fill', 'white', '-pointsize', '18',
                     '-annotate', '+6+4', a.title]
        charfile.magick(args + [a.out])
    print('wrote', a.out)


if __name__ == '__main__':
    main()
