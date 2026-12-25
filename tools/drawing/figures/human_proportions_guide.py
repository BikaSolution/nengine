"""human_proportions_guide: where a standing adult's joints and widths fall on a pixel figure, from
measured body data, as a guide to draw over (not a picture).

    python3 human_proportions_guide.py --height 82 --heads 5.5 --sex f [--build average|slim]
        [--girth 1.0] [--bust none|small|base|mid] [--canvas 45x88] [--out guide.png] [--char guide.char]
        [--txt guide.txt] [--scale 4]

What it prints and draws, for a figure of HEIGHT px (crown to sole) and HEADS heads:
- the head box (crown to chin), the neck pit, and every joint row below the pit;
- widths at the shoulders (across the deltoids), chest, waist and hips; limb widths; hand length;
- the side depths (chest, waist, seat, foot) and, for a woman, the bust's apex and crease rows;
- a plain grey mannequin built only from those numbers, front and side (facing right), with each
  landmark ticked and labelled; the head is the featureless mannequin head of lib/headshape.py.
The --char/--txt outputs hold the mannequin as a guide layer (parts `front` and `right`) to start a
stand or a side walk from.

The method (measured, not guessed):
- The head is a style choice: figures in this house read well at 5.1-6.3 heads (measured on every
  approved figure and on Crimson Diamond, Laura Bow and game one: research note
  .agents/drawing/research/figures/merged/2026-12-08_figure-from-scratch_researcher.md in the game repo).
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
- The side view stands upright: head, neck, trunk and ankle centred on one plumb line, the head's depth
  balanced over the neck (the ear just behind the line). An ear placed on the line pushes the head
  forward into a slouch (Sam's correction, 18 Dec 2026: two px back at 82 px). Chest,
  waist and buttock depths and foot length are ANSUR II means as fractions of D, scaled by --girth
  (not the foot). The posture's small shifts (chest forward, seat back) are by eye: adjust them.
- The bust (women; --bust, default base): depth ahead of the waist front 0.031 / 0.046 / 0.062 D
  (small / base / mid), measured on an approved fitted bodice at D 65 (2 / 3 / 4 px). Apex 40% of the
  way from the neck pit to the waist row, the tip held 3 rows, the upper slope 1 px a row with one
  2 px step just above the tip, a convex return (-1, -2, -1), one level crease 3 rows under the apex,
  on the same row as the front view's under-bust shade. Never a cone, no sag. The game repo's
  draw-bust-profile skill holds the full rule and the review it came from.
Stdlib; PNG output needs ImageMagick. Draws a guide only: the figure itself is drawn by hand.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lib'))
import charfile  # noqa: E402
import headshape  # noqa: E402

# f below the neck pit, as a fraction of pit-to-floor (ANSUR II means; m / f).
ROWS = [('armpit', 0.08, 0.07), ('nipple line', 0.11, 0.11), ('elbow (arm hanging)', 0.23, 0.23),
        ('waist (navel)', 0.26, 0.26), ('hip joint', 0.37, 0.37), ('wrist', 0.40, 0.40),
        ('crotch', 0.41, 0.41), ('knee', 0.66, 0.66), ('ankle', 0.95, 0.95)]
# widths as fractions of D (m / f)
WIDTH = {'deltoids': (0.355, 0.339), 'chest': (0.20, 0.20), 'waist': (0.23, 0.23), 'hips': (0.24, 0.27)}
LIMB = {'upper arm': 0.07, 'forearm': 0.065, 'wrist': 0.04, 'thigh': 0.145, 'calf': 0.09, 'ankle': 0.05}
HAND = {'m': 0.134, 'f': 0.10}   # drawn hand length (men real; women at the approved 0.75 of real)
# depths (side view) as fractions of D, ANSUR II means (m / f): chest, waist, buttock, foot length
DEPTH = {'chest': (0.177, 0.186), 'waist': (0.165, 0.160), 'seat': (0.171, 0.175), 'foot': (0.189, 0.185)}
# bust depth ahead of the waist front, as a fraction of D (an approved 1962 bust, measured at D 65:
# small 2 px, base 3, mid 4); the apex 40% of the way from the shoulder to the waist row, the tip held
# 3 rows, the upper slope 1 px a row with one 2 px step just above the tip, the return convex (-1 -2 -1)
BUST = {'none': 0.0, 'small': 0.031, 'base': 0.046, 'mid': 0.062}


def plan(height, heads, sex, build, girth, canvas_h, bust='none'):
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
    dep = {k: max(2, round(v[i] * D * (girth if k != 'foot' else 1))) for k, v in DEPTH.items()}
    dep['bust'] = round(BUST[bust] * D) if sex == 'f' else 0
    rows['bust apex'] = rows['neck pit'] + round(0.4 * (rows['waist (navel)'] - rows['neck pit']))
    rows['bust crease'] = rows['bust apex'] + 3
    if not dep['bust']:
        del rows['bust apex'], rows['bust crease']
    return rows, w, limbs, D, head, dep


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
    # head: a plain mannequin head (lib/headshape.py): cranium, jaw and ears, no features
    hh = rows['chin'] - rows['crown'] + 1
    fr, L, t = headshape.front(hh)
    for i, (half, ear) in enumerate(fr):
        y = rows['crown'] + i
        band(y, round(cx - half), round(cx + half) - 1)
        if ear:
            band(y, round(cx - half) - ear, round(cx - half) - 1, '&')
            band(y, round(cx + half), round(cx + half) + ear - 1, '&')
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


def mannequin_side(rows, w, limbs, dep, cw, ch):
    """a plain right-facing mannequin, upright (never slouched): head, neck, trunk and ankle on one
    plumb line, the head's depth centred over the neck; depths from ANSUR II; the trunk centred on the plumb line (an approximation: real
    posture shifts the chest a little forward and the seat back; adjust by eye); a woman's bust built by
    the approved rule (see BUST)."""
    g = [['.'] * cw for _ in range(ch)]
    xp = cw // 2

    def band(y, xa, xb, c='%'):
        for x in range(max(0, xa), min(cw, xb + 1)):
            if 0 <= y < ch:
                g[y][x] = c
    # head: its depth centred over the neck and the plumb line, so it balances on the neck. (Placing
    # the ear's middle on the plumb pushed the head about 2 px forward at 82 px, which read as a slouch:
    # Sam, 18 Dec 2026, "Head should be two pixels back".) The ear then sits just behind the plumb.
    hh = rows['chin'] - rows['crown'] + 1
    pr, ear, L, t = headshape.profile(hh)
    xc = xp
    for i, (back, front) in enumerate(pr):
        band(rows['crown'] + i, round(xc - back), round(xc + front) - 1)
    for y in range(rows['crown'] + ear['rows'][0], rows['crown'] + ear['rows'][1] + 1):
        band(y, round(xc + ear['back']), round(xc + ear['front']) - 1, '&')
    # neck: the back of the head down to the pit, as wide as the front view's neck
    nk = max(2, round(w['chest'] / 2))
    for y in range(rows['chin'] + 1, rows['neck pit'] + 1):
        band(y, round(xp - nk / 2), round(xp + nk / 2) - 1)
    # trunk: front and back edges per row from the depths
    pit, waist, hipj, crotch = rows['neck pit'], rows['waist (navel)'], rows['hip joint'], rows['crotch']
    keys = [(pit, dep['chest']), (rows['nipple line'], dep['chest']), (waist, dep['waist']),
            (hipj, dep['seat']), (crotch, dep['seat'])]
    front_edge = {}
    for (y0, a), (y1, b) in zip(keys, keys[1:]):
        for y in range(y0, y1 + 1):
            k = 0 if y1 == y0 else (y - y0) / (y1 - y0)
            d = a + (b - a) * k
            front_edge[y] = (round(xp - d / 2), round(xp + d / 2) - 1)
    if dep['bust']:                                   # the bust on the front edge, by the approved rule
        base = round(xp + dep['waist'] / 2) - 1        # the waist front carried up as the chest line
        apex, bd = rows['bust apex'], dep['bust']
        up = [1] * max(0, bd - 2) + ([2] if bd >= 2 else [1] * bd)
        down = {1: [-1], 2: [-1, -1], 3: [-1, -2], 4: [-1, -2, -1]}.get(bd, [-1, -2] + [-1] * (bd - 2))
        top = apex - 1 - len(up)
        x = base
        for y in range(pit, waist + 1):
            if top <= y < apex - 1:
                x += up[y - top]
            elif apex - 1 <= y <= apex + 1:
                x = base + bd
            elif y > apex + 1 and y - apex - 2 < len(down):
                x += down[y - apex - 2]
            else:
                x = base if y > apex else x
            b0, _ = front_edge[y]
            front_edge[y] = (b0, max(x, base))
    for y, (a, b) in front_edge.items():
        band(y, a, b)
    if dep['bust']:
        band(rows['bust crease'], front_edge[rows['bust crease']][1] - 2, front_edge[rows['bust crease']][1] - 1, '&')
    # the near leg: thigh, calf, ankle on the plumb line; the foot from the heel forward
    lk = [(crotch, limbs['thigh']), (rows['knee'], limbs['calf']), (rows['ankle'], limbs['ankle'])]
    for (y0, a), (y1, b) in zip(lk, lk[1:]):
        for y in range(y0, y1 + 1):
            k = 0 if y1 == y0 else (y - y0) / (y1 - y0)
            d = max(2, round(a + (b - a) * k))
            band(y, round(xp - d / 2), round(xp - d / 2) + d - 1)
    heel = round(xp - 0.25 * dep['foot'])
    for y in range(rows['ankle'] + 1, rows['sole'] + 1):
        band(y, heel, heel + dep['foot'] - 1)
    # the near arm hanging over the trunk
    ak = [(rows['armpit'], limbs['upper arm']), (rows['elbow (arm hanging)'], limbs['forearm']),
          (rows['wrist'], limbs['wrist']), (rows['fingertip'], limbs['wrist'] + 1)]
    for (y0, a), (y1, b) in zip(ak, ak[1:]):
        for y in range(y0, y1 + 1):
            k = 0 if y1 == y0 else (y - y0) / (y1 - y0)
            d = max(2, round(a + (b - a) * k))
            band(y, round(xp - d / 2), round(xp - d / 2) + d - 1, '&')
    return [''.join(r) for r in g]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--height', type=int, required=True, help='crown to sole, px')
    ap.add_argument('--heads', type=float, default=5.5)
    ap.add_argument('--sex', choices='mf', default='m')
    ap.add_argument('--build', choices=('average', 'slim'), default='average')
    ap.add_argument('--girth', type=float, default=1.0, help='scale every width (write down why)')
    ap.add_argument('--bust', choices=tuple(BUST), default=None, help='women: none, small, base, mid (default base)')
    ap.add_argument('--canvas', default=None, help='WxH; default fits the figure')
    ap.add_argument('--out', help='guide PNG'), ap.add_argument('--char'), ap.add_argument('--txt')
    ap.add_argument('--scale', type=float, default=4)
    charfile.add_palette_arg(ap)
    a = ap.parse_args()
    if not 5.1 <= a.heads <= 6.3:
        print('note: %.1f heads is outside the measured 5.1-6.3 of every approved figure' % a.heads)
    if a.canvas:
        cw, ch = map(int, a.canvas.lower().split('x'))
    else:
        ch = a.height + 3
        cw = max(24, round(0.6 * a.height) | 1)
    bust = a.bust or ('base' if a.sex == 'f' else 'none')
    rows, w, limbs, D, head, dep = plan(a.height, a.heads, a.sex, a.build, a.girth, ch, bust)
    print('figure %d px, %.1f heads (head %.1f px), pit-to-sole D = %d px, canvas %dx%d' % (a.height, a.heads, head, D, cw, ch))
    for k, v in sorted(rows.items(), key=lambda t: t[1]):
        print('  row %3d  %s' % (v, k))
    print('  widths: ' + ', '.join('%s %d' % kv for kv in w.items()))
    print('  limbs:  ' + ', '.join('%s %d' % kv for kv in limbs.items()) + '; hand %d px long' % round(HAND[a.sex] * D))
    print('  depths: ' + ', '.join('%s %d' % kv for kv in dep.items()))
    g = mannequin(rows, w, limbs, cw, ch)
    if dep['bust']:
        r = rows['bust crease']
        half = round(w['chest'] / 2)
        g[r] = g[r][:cw // 2 - half + 1] + '&' * (2 * half - 2) + g[r][cw // 2 + half - 1:]
    gs = mannequin_side(rows, w, limbs, dep, cw, ch)
    if a.txt:
        open(a.txt, 'w').write('\n'.join(['; human_proportions_guide %s (front, then right)' % ' '.join(sys.argv[1:])] + g + [''] + gs) + '\n')
    if a.char:
        charfile.write_char(a.char, 'guide', cw, ch, {'front': g, 'right': gs},
                            comments=['# guide layer from human_proportions_guide: %s' % ' '.join(sys.argv[1:])])
    if a.out:
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            base = os.path.join(d, 'g.png')
            both = [fr + '.' * 8 + sd for fr, sd in zip(g, gs)]
            charfile.render_png(both, charfile.BEGA, base, 'green', a.scale, charfile.palette_numbers(a.palette))
            cw = 2 * cw + 8
            s = a.scale
            args = [base, '-fill', 'none', '-stroke', '#ffff55', '-strokewidth', '1']
            ps = max(10, int(s * 2.6))
            ann = ['-stroke', 'none', '-fill', 'white', '-pointsize', str(ps)]
            last = -ps
            for k, v in sorted(rows.items(), key=lambda t: t[1]):
                y = int((v + 0.5) * s)
                args += ['-draw', 'line 0,%d %d,%d' % (y, int(cw * s * 0.06), y)]
                ty = max(y + 4, last + ps)          # close rows: stack the labels, never overprint
                last = ty
                ann += ['-annotate', '+%d+%d' % (int(cw * s * 0.5) - 4 * s, ty), '%s %d' % (k, v)]
            charfile.magick(args + ann + [a.out])
        print('wrote', a.out)


if __name__ == '__main__':
    main()
