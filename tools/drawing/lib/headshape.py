"""headshape: a plain mannequin head (no features) and its landmark rows, front and profile, for any head
height. Used by figures/human_proportions_guide.py (stand heads) and figures/face_proportions_guide.py
(portraits).

The rules, and where each comes from:
- **Thirds** (the classical canon; the construction behind an approved set of 22 portraits): hairline,
  brow, nose base and chin divide the face into three equal parts, t each. The eyes sit halfway down the
  whole head, a little below the brow (here 0.2 t below). So, from the crown: hairline 0.6 t, brow 1.6 t,
  eye line 1.8 t (half of the head), nose base 2.6 t, mouth 2.6 t + t/3, chin 3.6 t: the head is 3.6 t.
- **Width at the cheekbones about 2.7 t** (approved portraits: 30-34 px across at thirds of 10-13 px).
  **The face is five eyes wide** (the classical rule of fifths): an eye is W/5, the gap between the eyes
  one eye, the nose base one eye wide, the mouth corners under the pupils (mouth W/5 x 2), the chin as
  wide as the mouth. The cranium is round above the eye line; below it the jaw narrows to the chin.
- **Ears** from the brow line to the nose base (ANSUR II: ear length 0.525 of chin-to-nasion, about one
  third t), standing out 0.14-0.15 of the head's breadth each side (ANSUR II ear protrusion).
- **Profile depth = head breadth / 0.775** (ANSUR II head breadth / head length, men 0.774, women
  0.779), which equals the head's height on approved figures (measured). The ear's front sits just
  behind the middle of the depth; the face line is vertical from brow to chin, the nose 1-2 px proud
  (house rule for small profile noses). Above the brow the forehead curves back to the crown as a
  quarter ellipse (a shape choice for a blank head: change it for the person).
- **The jaw in profile:** its angle sits under the back of the ear at the mouth row; the jaw line runs
  from there to the chin, as deep as the front view's chin is wide.
Stdlib.
"""


def landmarks(h):
    """rows from the crown (0) for a head h rows tall (crown to chin inclusive)."""
    t = h / 3.6
    r = lambda v: int(round(v))
    return {'crown': 0, 'hairline': r(0.6 * t), 'brow': r(1.6 * t), 'eye line': r(1.8 * t),
            'nose base': r(2.6 * t), 'mouth': r(2.6 * t + t / 3), 'chin': h - 1}, t


def front(h):
    """per row (half-width of the head without ears, ear half-width or 0) for a front head h rows tall."""
    L, t = landmarks(h)
    W = 2.7 * t
    hw = W / 2
    chin_hw = W / 5
    eye = L['eye line']
    out = []
    for y in range(h):
        if y <= eye:                                     # cranium: half an ellipse
            dy = (eye - y) / max(1, eye)
            half = hw * (1 - dy * dy) ** 0.5
        else:                                            # jaw: from the cheekbones down to the chin
            k = (y - eye) / max(1, (h - 1 - eye))
            half = hw + (chin_hw - hw) * k ** 1.4
        ear = 0
        if L['brow'] <= y <= L['nose base']:
            ear = max(1, int(round(0.145 * W)))
        out.append((max(1.0, half), ear))
    return out, L, t


def profile(h):
    """per row (back offset, front offset) from the head's vertical centre for a profile head facing
    right, plus the ear. The jaw's angle sits under the ear's back edge at the mouth row; the jaw line
    runs from there to the chin, which is as deep as the mouth is wide (the front view's chin)."""
    L, t = landmarks(h)
    depth = 2.7 * t / 0.775
    half = depth / 2
    eye, mouth = L['eye line'], L['mouth']
    ear_len = L['nose base'] - L['brow']
    ear_front = -0.05 * depth
    ear_back = ear_front - 0.55 * ear_len                 # ANSUR II: ear breadth 0.55 of ear length
    chin_depth = 2.7 * t / 5 * 2
    out = []
    brow = L['brow']
    for y in range(h):
        front_ = half
        if y < brow:                                      # the forehead rounds back to the crown
            dyf = (brow - y) / max(1, brow)
            front_ = half * (1 - dyf * dyf) ** 0.5
        if y <= eye:                                      # cranium: half an ellipse
            dy = (eye - y) / max(1, eye)
            back = half * (1 - dy * dy) ** 0.5
        elif y <= mouth:                                  # skull base in to the jaw's angle under the ear
            k = (y - eye) / max(1, mouth - eye)
            back = half + (-ear_back - half) * k
        else:                                             # the jaw line, angle to chin
            k = (y - mouth) / max(1, h - 1 - mouth)
            back = -ear_back + ((chin_depth - half) - (-ear_back)) * k
        if L['nose base'] - max(1, round(t / 3)) <= y < L['nose base']:
            front_ = half + max(1, round(h / 16))         # a small nose, 1-2 px proud (house rule)
        if y <= eye:                                      # the crown row is 2 px, as in the front view,
            back, front_ = max(1.0, back), max(1.0, front_)   # so both views start on the same row
        out.append((back, front_))
    ear = {'rows': (L['brow'], L['nose base']), 'front': ear_front, 'back': ear_back}
    return out, ear, L, t
