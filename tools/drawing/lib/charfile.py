"""charfile: read and write nengine .char files and plain pixel grids, and render them to PNG.

Shared by every script in nengine/tools/drawing/. Python 3 stdlib; rendering needs ImageMagick
(`magick` on the PATH).

A pixel grid is a list of equal-length strings; '.' is clear, every other character is a palette key.
A grid spec on a command line is either `path/file.char:part` (frame 0 of that part) or a text file
of rows (lines starting with ';' are comments, blank lines skipped), drawn in the bEGA palette unless
a palette is given.
"""
import os
import shutil
import subprocess
import tempfile

# The 16 EGA colours with nengine's usual keys (mode bega).
BEGA = {
    '#': (0, 0, 0), 'o': (0, 0, 170), '+': (0, 170, 0), '*': (0, 170, 170),
    '=': (170, 0, 0), 'x': (170, 0, 170), 'X': (170, 85, 0), '%': (170, 170, 170),
    '&': (85, 85, 85), '$': (85, 85, 255), '@': (85, 255, 85), 'A': (85, 255, 255),
    'B': (255, 85, 85), 'C': (255, 85, 255), 'D': (255, 255, 85), 'E': (255, 255, 255),
}
# The same sixteen in slot order: slot i is SLOTS[i] (nengine palette.odin, slot_key).
SLOTS = list(BEGA.values())
# Grounds to judge figures on: a mid green, the speech-box yellow, black, light sand.
GROUNDS = {'green': (96, 140, 96), 'yellow': (255, 255, 85), 'black': (0, 0, 0),
           'sand': (220, 214, 190), 'grey': (96, 96, 96)}


class Char:
    def __init__(self, name, w, h, pal, parts, comments):
        self.name, self.w, self.h, self.pal, self.parts, self.comments = name, w, h, pal, parts, comments


def pal_colour(line):
    """A `pal` line's key and colour, read as nengine reads it (asset_file.odin, palette_colour).

    The colour is the first word after the key, a lone `#` before it skipped (the old hand-written
    separator): `pal o # 86,42,30,255` is that RGBA colour; `pal X n` is slot n (0-15) as stored, and
    anything after the number must be a comment (`pal b 6 # was 12` is slot 6; `pal b 6 7` has no
    colour). No colour raises ValueError, as the engine fails the file: never a silent transparent.
    -> (key, (r, g, b)).
    """
    words = line.split()[1:]
    if not words:
        raise ValueError('no key on %r' % line)
    key, rest = words[0], words[1:]
    if rest and rest[0] == '#':
        rest = rest[1:]
    if rest and ',' in rest[0]:
        for w in words[1:]:
            parts = w.split(',')
            if len(parts) >= 4 and all(p.strip().lstrip('-').isdigit() for p in parts[:4]):
                return key, tuple(int(p) for p in parts[:3])
    elif rest and rest[0].isdigit() and int(rest[0]) < len(SLOTS) and (len(rest) == 1 or rest[1].startswith('#')):
        return key, SLOTS[int(rest[0])]
    raise ValueError('pal %s: no colour on %r' % (key, line))


def _check_pal_colour():
    """The legends the engine's test holds (screen_palette_test.odin), read the same way here."""
    brown = SLOTS[6]
    for line, want in [('pal b 6 # was 12', brown), ('pal b 6 # brown, dark', brown), ('pal b # 6', brown),
                       ('pal b 6', brown), ('pal o # 86,42,30,255', (86, 42, 30)), ('pal . 0,0,0,0', (0, 0, 0)),
                       ('pal b 6 7', None), ('pal b 16', None), ('pal b # brown', None), ('pal b', None),
                       ('pal b #', None), ('pal b 1,2', None)]:
        try:
            got = pal_colour(line)[1]
        except ValueError:
            got = None
        assert got == want, (line, got, want)


def read_char(path):
    """-> Char; parts maps a part name to (w, h, rows of frame 0)."""
    L = open(path).read().split('\n')
    name, W, H, pal, parts, comments = None, None, None, {}, {}, []
    for i, l in enumerate(L):
        if l.startswith('#'):
            comments.append(l)
        elif l.startswith('character '):
            name = l.split(None, 1)[1]
        elif l.startswith('size ') and W is None:
            W, H = map(int, l.split()[1:3])
        elif l.startswith('pal '):
            try:
                key, rgb = pal_colour(l)
            except ValueError as e:
                raise ValueError('%s: line %d: %s' % (path, i + 1, e)) from None
            pal[key[0]] = rgb
        elif l.startswith('part '):
            a = l.split()
            kv = dict(x.split('=') for x in a[2:] if '=' in x)
            w, h = map(int, kv['size'].split(',')) if 'size' in kv else (W, H)
            f = next(j for j in range(i + 1, len(L)) if L[j].startswith('frame'))
            parts[a[1]] = (w, h, [r.ljust(w, '.')[:w] for r in L[f + 1:f + 1 + h]])
    return Char(name, W, H, pal or dict(BEGA), parts, comments)


def write_char(path, name, w, h, parts, pal=None, comments=()):
    """parts: dict part -> rows (each h rows of w), all frame 0. Writes a minimal valid .char."""
    pal = pal or BEGA
    out = ['# nengine character'] + list(comments) + ['character %s' % name, 'size %d %d' % (w, h), 'mode bega']
    out += ['pal %s %d,%d,%d,255' % (k, *v) for k, v in pal.items()]
    for p, rows in parts.items():
        assert len(rows) == h and all(len(r) == w for r in rows), p
        out += ['part %s frames=1' % p, 'frame 0'] + list(rows)
    open(path, 'w').write('\n'.join(out) + '\n')


def read_grid_txt(path):
    return [l.rstrip('\n') for l in open(path) if l.strip('\n') and not l.startswith(';')]


def load(spec, pal_from=None):
    """'file.char:part' or 'grid.txt' -> (rows, palette)."""
    if '.char:' in spec:
        path, part = spec.rsplit(':', 1)
        c = read_char(path)
        return c.parts[part][2], c.pal
    rows = read_grid_txt(spec)
    w = max(len(r) for r in rows)
    pal = read_char(pal_from).pal if pal_from else dict(BEGA)
    return [r.ljust(w, '.') for r in rows], pal


def ground(name_or_rgb):
    if isinstance(name_or_rgb, tuple):
        return name_or_rgb
    if name_or_rgb in GROUNDS:
        return GROUNDS[name_or_rgb]
    return tuple(int(name_or_rgb.lstrip('#')[i:i + 2], 16) for i in (0, 2, 4))


def write_ppm(rows, pal, bg, path):
    w = max(len(r) for r in rows)
    with open(path, 'wb') as f:
        f.write(b'P6 %d %d 255\n' % (w, len(rows)))
        for r in rows:
            for c in r.ljust(w, '.'):
                f.write(bytes(pal.get(c, bg)))


def magick(args):
    if not shutil.which('magick'):
        raise SystemExit('ImageMagick (magick) is needed to write PNG files')
    subprocess.run(['magick'] + args, check=True)


def render_png(rows, pal, out, bg='green', scale=1.0):
    """rows -> out.png at scale (nearest neighbour), on a ground."""
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, 'g.ppm')
        write_ppm(rows, pal, ground(bg), p)
        magick([p, '-filter', 'point', '-resize', '%g%%' % (scale * 100), out])
