"""human_proportions_guide: where a standing adult's joints and widths fall on a pixel figure, from
measured body data, as a guide to draw over (not a picture).

    python3 human_proportions_guide.py --height 82 --heads 5.5 --sex f [--build average|slim]
        [--girth 1.0] [--canvas 45x88] [--out guide.png] [--char guide.char] [--txt guide.txt] [--scale 4]

What it prints and draws, for a figure of HEIGHT px (crown to sole) and HEADS heads:
- the head box (crown to chin), the neck pit, and every joint row below the pit;
- widths at the shoulders (across the deltoids), chest, waist and hips; limb widths; hand length;
- a plain grey mannequin built only from those numbers, with each landmark ticked and labelled.
The --char/--txt outputs hold the mannequin as a guide layer (part `front`) to start a stand from.

The method (measured, not guessed):
- The head is a style choice: figures in this house read well at 5.1-6.3 heads (measured on every
  approved figure and on Crimson Diamond, Laura Bow and game one: research note
  .agents/drawing/research/figures/2026-12-08_figure-from-scratch_researcher.md in the game repo).
  The script warns outside that range.
- The body below the neck pit is a real body: each joint row = pit + f x (sole - pit), with f the
  mean over every subject of ANSUR II (US Army anthropometric survey 2012, Gordon et al. 2014,
  NATICK/TR-15/007; public data at tools.openlab.psu.edu/publicData/; 4,082 men, 1,986 women).
  Approved figures sit within 1-2 rows of these rows.
- The neck pit sits 2-4 rows under the chin on approved figures; here round(0.03 x height), min 2.
- Widths are fractions of the same pit-to-sole length D (ANSUR II means). Limb widths are girth / pi,
  an estimate (limbs are not round): treat them as a floor, never under 2 px.
- --build slim uses the narrowest approved man's shoulders (0.27 D across the deltoids, measured);
  --girth scales every width (a heavy or thin person: a choice to write down; never shorten the legs
  to make someone look heavy).
- Hands: real hand length is 0.134 D (men), 0.136 D (women). Approved figures draw men's at real size
  and women's at about 0.75 of real (0.10 D). Never longer than a real hand.
Stdlib; PNG output needs ImageMagick. Draws a guide only: the figure itself is drawn by hand.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lib'))
import charfile  # noqa: E402

# f below the neck pit, as a fraction of pit-to-floor (ANSUR II means; m / f).
ROWS = [('armpit', 0.08, 0.07), ('nipple line', 0.11, 0.11), ('elbow (arm hanging)', 0.23, 0.23),
        ('waist (navel)', 0.26, 0.26), ('hip joint', 0.37, 0.37), ('wrist', 0.40, 0.40),
        ('crotch', 0.41, 0.41), ('knee', 0.66, 0.66), ('ankle', 0.95, 0.95)]
# widths as fractions of D (m / f)
WIDTH = {'deltoids': (0.355, 0.339), 'chest': (0.20, 0.20), 'waist': (0.23, 0.23), 'hips': (0.24, 0.27)}
LIMB = {'upper arm': 0.07, 'forearm': 0.065, 'wrist': 0.04, 'thigh': 0.145, 'calf': 0.09, 'ankle': 0.05}
HAND = {'m': 0.134, 'f': 0.10}   # drawn hand length (men real; women at the approved 0.75 of real)


def plan(height, heads, sex, build, girth, canvas_h):
    i = 0 if sex == 'm' else 1
    sole = canvas_h - 2                      # feet on the second-last row
    crown = sole - height + 1
    head = height / heads
    chin = crown + round(head) - 1
    pit = chin + max(2, round(0.03 * height))
    D = sole - pit
    rows = {'crown': crown, 'chin': chin, 'neck pit': pit, 'sole': sole}
    for name, fm, ff in ROWS:
        rows[name] = pit + round((fm, ff)[i] * D)
    rows['fingertip'] = rows['wrist'] + round(HAND[sex] * D)
    w = {k: max(2, round(v[i] * D * girth)) for k, v in WIDTH.items()}
    if build == 'slim' and sex == 'm':
        w['deltoids'] = max(2, round(0.27 * D * girth))
    limbs = {k: max(2, round(v * D * girth)) for k, v in LIMB.items()}
    return rows, w, limbs, D, head


def mannequin(rows, w, limbs, cw, ch):
    """a plain front mannequin from the numbers only: '%' head-neck-trunk-legs, '&' arms and the head's rows
    (its width is a style choice, so only a bracket at the crown and chin and a centre line)."""
    g = [['.'] * cw for _ in range(ch)]
    cx = cw // 2

    def put(x, y, c):
        if 0 <= x < cw and 0 <= y < ch:
            g[y][x] = c

    def band(y, xa, xb, c='%'):
        for x in range(xa, xb + 1):
            put(x, y, c)

    def taper(keys, xc, c='%'):
        """a limb or trunk down a list of (row, width) keys, centred on column xc."""
        for (y0, a), (y1, b) in zip(keys, keys[1:]):
            for y in range(y0, y1 + 1):
                t = 0 if y1 == y0 else (y - y0) / (y1 - y0)
                wd = max(2, round(a + (b - a) * t))
                band(y, round(xc - wd / 2), round(xc - wd / 2) + wd - 1, c)
    # head: brackets at crown and chin, centre line
    for y in (rows['crown'], rows['chin']):
        band(y, cx - 3, cx + 2, '&')
    for y in range(rows['crown'], rows['chin'] + 1):
        put(cx, y, '&')
    # neck, shoulders (deltoids, arms included) from the pit to the armpit
    taper([(rows['chin'] + 1, max(2, round(w['chest'] / 2))), (rows['neck pit'], max(2, round(w['chest'] / 2)))], cx)
    taper([(rows['neck pit'], w['deltoids']), (rows['armpit'], w['deltoids'])], cx)
    # trunk without the arms: chest, waist, hips, crotch
    taper([(rows['armpit'], w['chest']), (rows['nipple line'], w['chest']), (rows['waist (navel)'], w['waist']),
           (rows['hip joint'], w['hips']), (rows['crotch'], w['hips'])], cx)
    # arms hanging beside the chest, one px of ground between
    for s in (-1, 1):
        xc = cx + s * (w['chest'] / 2 + 1 + limbs['upper arm'] / 2)
        taper([(rows['armpit'], limbs['upper arm']), (rows['elbow (arm hanging)'], limbs['forearm']),
               (rows['wrist'], limbs['wrist']), (rows['fingertip'], limbs['wrist'] + 1)], xc, '&')
    # legs from the crotch, each thigh half the hips
    for s in (-1, 1):
        xc = cx + s * (w['hips'] / 4)
        taper([(rows['crotch'], w['hips'] / 2), (rows['knee'], limbs['calf']), (rows['ankle'], limbs['ankle']),
               (rows['sole'], limbs['ankle'] + 1)], xc)
    return [''.join(r) for r in g]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--height', type=int, required=True, help='crown to sole, px')
    ap.add_argument('--heads', type=float, default=5.5)
    ap.add_argument('--sex', choices='mf', default='m')
    ap.add_argument('--build', choices=('average', 'slim'), default='average')
    ap.add_argument('--girth', type=float, default=1.0, help='scale every width (write down why)')
    ap.add_argument('--canvas', default=None, help='WxH; default fits the figure')
    ap.add_argument('--out', help='guide PNG'), ap.add_argument('--char'), ap.add_argument('--txt')
    ap.add_argument('--scale', type=float, default=4)
    a = ap.parse_args()
    if not 5.1 <= a.heads <= 6.3:
        print('note: %.1f heads is outside the measured 5.1-6.3 of every approved figure' % a.heads)
    if a.canvas:
        cw, ch = map(int, a.canvas.lower().split('x'))
    else:
        ch = a.height + 3
        cw = max(24, round(0.6 * a.height) | 1)
    rows, w, limbs, D, head = plan(a.height, a.heads, a.sex, a.build, a.girth, ch)
    print('figure %d px, %.1f heads (head %.1f px), pit-to-sole D = %d px, canvas %dx%d' % (a.height, a.heads, head, D, cw, ch))
    for k, v in sorted(rows.items(), key=lambda t: t[1]):
        print('  row %3d  %s' % (v, k))
    print('  widths: ' + ', '.join('%s %d' % kv for kv in w.items()))
    print('  limbs:  ' + ', '.join('%s %d' % kv for kv in limbs.items()) + '; hand %d px long' % round(HAND[a.sex] * D))
    g = mannequin(rows, w, limbs, cw, ch)
    if a.txt:
        open(a.txt, 'w').write('\n'.join(['; human_proportions_guide %s' % ' '.join(sys.argv[1:])] + g) + '\n')
    if a.char:
        charfile.write_char(a.char, 'guide', cw, ch, {'front': g},
                            comments=['# guide layer from human_proportions_guide: %s' % ' '.join(sys.argv[1:])])
    if a.out:
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            base = os.path.join(d, 'g.png')
            charfile.render_png(g, charfile.BEGA, base, 'green', a.scale)
            s = a.scale
            args = [base, '-fill', 'none', '-stroke', '#ffff55', '-strokewidth', '1']
            ann = ['-stroke', 'none', '-fill', 'white', '-pointsize', str(max(10, int(s * 2.6)))]
            for k, v in rows.items():
                y = int((v + 0.5) * s)
                args += ['-draw', 'line 0,%d %d,%d' % (y, int(cw * s * 0.18), y)]
                ann += ['-annotate', '+%d+%d' % (int(cw * s * 0.62), y + 4), '%s %d' % (k, v)]
            charfile.magick(args + ann + [a.out])
        print('wrote', a.out)


if __name__ == '__main__':
    main()
