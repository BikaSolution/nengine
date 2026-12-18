"""face_proportions_guide: a plain mannequin head for a portrait (front and profile), with the
construction lines drawn over it: no features, only where they go.

    python3 face_proportions_guide.py [--third 11] [--canvas 60x72] [--crown 3] [--neck 0.45] \
        [--out guide.png] [--char guide.char] [--txt guide.txt] [--scale 5]

--third: the face's third in px (hairline to brow = brow to nose base = nose base to chin). Approved
60x72 portraits use 10-13 px; the whole head is then 3.6 thirds tall (36-47 px).
--neck: the neck's width as a share of the face's width at the cheekbones (a house baseline 0.45; set it
per person from their build: a slim woman near it, a heavy or muscular man wider, an old thin man
narrower).

It prints the rows of the crown, hairline, brow, eye line, nose base, mouth and chin, the eye width and
the columns of the eyes, pupils, nose base, mouth corners and chin, for both views; draws the blank
head (cranium, jaw, ears), the neck and the shoulders' start, then overlays the lines (the overlay is in
the PNG only; the .char and .txt hold the blank mannequin to draw over).

The rules (lib/headshape.py has the sources): thirds; eyes halfway down the head; mouth a third of the
way from the nose base to the chin; ears from the brow to the nose base; the face five eyes wide (one
eye between the eyes, the nose base one eye wide, the mouth corners under the pupils); width at the
cheekbones 2.7 thirds; profile depth = breadth / 0.775 (ANSUR II); the neck joins the body (its sides
rise behind the jaw, it flares into the shoulders), never a peg under the chin.
Stdlib; PNG needs ImageMagick.
"""
import argparse
import os
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lib'))
import charfile  # noqa: E402
import headshape  # noqa: E402


def draw_front(cw, ch, crown, h, neck_share):
    g = [['.'] * cw for _ in range(ch)]
    cx = cw / 2
    fr, L, t = headshape.front(h)
    W = 2.7 * t
    nk = neck_share * W

    def band(y, a, b, c='%'):
        for x in range(max(0, round(a)), min(cw, round(b))):
            if 0 <= y < ch:
                g[y][x] = c
    # neck first (its sides rise behind the jaw from the mouth row), then the shoulders' start
    y0 = crown + L['mouth']
    for y in range(y0, ch):
        k = max(0, y - (crown + h + 2))
        steps = [1, 2, 3, 4]                                  # the neck flares 1, 2, 3, 4 px a side a row
        half = nk / 2 + sum(steps[:k]) + max(0, k - len(steps)) * 2.75   # then the shoulders, about 20 deg
        band(y, cx - half, cx + half, '&')
    for i, (half, ear) in enumerate(fr):
        y = crown + i
        band(y, cx - half, cx + half)
        if ear:
            band(y, cx - half - ear, cx - half, '&')
            band(y, cx + half, cx + half + ear, '&')
    cols = {'pupils': (cx - W / 5, cx + W / 5), 'eyes': (cx - 1.5 * W / 5, cx + 1.5 * W / 5),
            'nose base': (cx - W / 10, cx + W / 10), 'mouth corners': (cx - W / 5, cx + W / 5),
            'cheekbones': (cx - W / 2, cx + W / 2), 'neck': (cx - nk / 2, cx + nk / 2)}
    return [''.join(r) for r in g], L, t, cols


def draw_profile(cw, ch, crown, h, neck_share):
    """the profile head facing right; below it a plumb neck behind the jaw (head balanced over the neck, as on
    every approved figure) and the chest's start. The upper back sits under the back of the skull and
    the chest is 0.9 of the head's depth (approved figures, measured: 13/15, 14/15); how fast they come
    out below the pit is a block-in, placed by eye: refine it for the person."""
    g = [['.'] * cw for _ in range(ch)]
    pr, ear, L, t = headshape.profile(h)
    xc = cw / 2 - 2
    W = 2.7 * t
    depth = W / 0.775
    nk = neck_share * W / 0.775          # the neck's depth in proportion to the head's

    def band(y, a, b, c='%'):
        for x in range(max(0, round(a)), min(cw, round(b))):
            if 0 <= y < ch:
                g[y][x] = c
    hb = xc - max(b for b, f in pr)      # the back of the skull
    nb = xc + ear['back']                # the nape, under the skull's base, just behind the ear
    pit = crown + h + 3
    for y in range(crown + L['eye line'], ch):
        if y < pit:
            band(y, nb, nb + nk, '&')
        else:
            k = y - pit + 1
            back = max(hb, nb - k)                                 # the upper back comes out under the skull
            front = min(hb + 0.9 * depth, nb + nk + 2 * k)       # the chest forward to its depth
            band(y, back, front, '&')
    for i, (back, front) in enumerate(pr):
        band(crown + i, xc - back, xc + front)
    for y in range(crown + ear['rows'][0], crown + ear['rows'][1] + 1):
        band(y, xc + ear['back'], xc + ear['front'], '&')
    return [''.join(r) for r in g], L, t


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--third', type=float, default=11)
    ap.add_argument('--canvas', default='60x72'), ap.add_argument('--crown', type=int, default=3)
    ap.add_argument('--neck', type=float, default=0.45)
    ap.add_argument('--out'), ap.add_argument('--char'), ap.add_argument('--txt')
    ap.add_argument('--scale', type=float, default=5)
    charfile.add_palette_arg(ap)
    a = ap.parse_args()
    cw, ch = map(int, a.canvas.lower().split('x'))
    h = round(3.6 * a.third)
    gf, L, t, cols = draw_front(cw, ch, a.crown, h, a.neck)
    gp, _, _ = draw_profile(cw, ch, a.crown, h, a.neck)
    print('head %d rows (third %.1f px), face %.1f px wide at the cheekbones, eye %.1f px wide' % (h, t, 2.7 * t, 2.7 * t / 5))
    for k, v in sorted(L.items(), key=lambda kv: kv[1]):
        print('  row %3d  %s' % (a.crown + v, k))
    for k, (x0, x1) in cols.items():
        print('  cols %5.1f-%5.1f  %s' % (x0, x1, k))
    if a.txt:
        open(a.txt, 'w').write('\n'.join(['; face_proportions_guide %s (front, then profile)' % ' '.join(sys.argv[1:])]
                                         + gf + [''] + gp) + '\n')
    if a.char:
        charfile.write_char(a.char, 'faceguide', cw, ch, {'face': gf, 'face_profile': gp},
                            comments=['# guide from face_proportions_guide: %s' % ' '.join(sys.argv[1:])])
    if a.out:
        s = a.scale
        with tempfile.TemporaryDirectory() as d:
            tiles = []
            for name, g in (('front', gf), ('profile', gp)):
                p = os.path.join(d, name + '.png')
                charfile.render_png(g, charfile.BEGA, p, 'yellow', s, charfile.palette_numbers(a.palette))
                args = [p, '-fill', 'none', '-stroke', '#0000aa', '-strokewidth', '1']
                for k, v in L.items():
                    y = int((a.crown + v + 0.5) * s)
                    args += ['-draw', 'line 0,%d %d,%d' % (y, int(cw * s), y)]
                if name == 'front':
                    args += ['-draw', 'line %d,0 %d,%d' % (int(cw / 2 * s), int(cw / 2 * s), int(ch * s))]
                    ey = int((a.crown + L['eye line'] + 0.5) * s)
                    for k in ('pupils', 'mouth corners', 'nose base'):
                        for x in cols[k]:
                            yy = int((a.crown + {'pupils': L['eye line'], 'mouth corners': L['mouth'],
                                                 'nose base': L['nose base']}[k] + 0.5) * s)
                            args += ['-draw', 'circle %d,%d %d,%d' % (x * s, yy, x * s + 3, yy)]
                    ex = cols['eyes']
                    args += ['-draw', 'rectangle %d,%d %d,%d' % (ex[0] * s, ey - 3 * s // 2, (ex[0] + 2.7 * t / 5) * s, ey + 3 * s // 2)]
                    args += ['-draw', 'rectangle %d,%d %d,%d' % ((ex[1] - 2.7 * t / 5) * s, ey - 3 * s // 2, ex[1] * s, ey + 3 * s // 2)]
                ann = ['-stroke', 'none', '-fill', '#0000aa', '-pointsize', str(int(2.4 * s))]
                if name == 'front':
                    for k, v in L.items():
                        ann += ['-annotate', '+4+%d' % ((a.crown + v) * s - 2), k]
                charfile.magick(args + ann + [p])
                tiles.append(p)
            charfile.magick(['-background', '#303030'] + tiles + ['-bordercolor', '#303030', '-border', '6', '+append', a.out])
        print('wrote', a.out)


if __name__ == '__main__':
    main()
