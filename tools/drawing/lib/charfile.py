"""charfile: read and write nengine .char files and plain pixel grids, and render them to PNG.

Shared by every script in nengine/tools/drawing/. Python 3 stdlib; rendering needs ImageMagick
(`magick` on the PATH).

A pixel grid is a list of equal-length strings; '.' is clear, every other character is a palette key.
A grid spec on a command line is `path/file.char:part` (frame 0 of that part), `path/file.sprite` or
`path/file.sprite:N` (frame 0, or frame N), or a text file of rows (lines starting with ';' are
comments, blank lines skipped), keyed as the sixteen slots below unless a .char's legends are given.
Any other nengine file (`# nengine ...` on its first line) is refused, never read as rows.

Slots and palettes (nengine palette.odin): a picture stores slots, each held as one of the sixteen
colours below (SLOTS), and the screen's palette (a `.palette` file: sixteen EGA numbers) says what
each slot looks like. `--palette <file.palette>` on any script here shows the slots through that
palette (`through`); without it they show as the card's own sixteen (DEFAULT_PALETTE), which is the
same as stored. New .char files are written with slot legends (`pal X 6`).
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
# The card's own sixteen EGA numbers, slot by slot: every slot shown as it is stored.
DEFAULT_PALETTE = [0, 1, 2, 3, 4, 5, 20, 7, 56, 57, 58, 59, 60, 61, 62, 63]
# The card's names for its sixteen, slot by slot, as a game's default.palette names them.
CARD_NAMES = ['black', 'blue', 'green', 'cyan', 'red', 'magenta', 'brown', 'light grey', 'dark grey',
              'bright blue', 'bright green', 'bright cyan', 'bright red', 'bright magenta', 'yellow', 'white']
# The grounds that are slots on the screen (the speech box's yellow, black): they follow the palette,
# and which slot each is comes from the palette's slot names (ground_slot), so a palette that moves the
# box's yellow to another slot moves the ground with it. The others are judging grounds, not screen
# colours, and stay as they are.
GROUND_ROLES = ('yellow', 'black')
GROUND_SLOTS = {r: CARD_NAMES.index(r) for r in GROUND_ROLES}  # under the card's own names


class Palette(list):
    """Sixteen EGA numbers, slot by slot, with the file's slot names (`names`, '' for none)."""
    def __init__(self, nums, names=None):
        super().__init__(nums)
        self.names = list(names) if names else [''] * len(nums)


def ground_slot(role, palette=None):
    """The slot a ground that is a screen colour (GROUND_ROLES) is: the slot the palette names so, else
    the one the card's own names call so."""
    names = getattr(palette, 'names', None) or []
    if role in names:
        return names.index(role)
    return CARD_NAMES.index(role)


def ega_rgb(n):
    """The colour of EGA number n (0-63): two bits a channel, laid out rgbRGB (nengine ega_colour)."""
    def ch(hi, lo):
        return (0xAA if n >> hi & 1 else 0) + (0x55 if n >> lo & 1 else 0)
    return (ch(2, 5), ch(1, 4), ch(0, 3))


def read_palette(path):
    """A .palette file -> (name, numbers, slot names), checked as the engine reads it: every one of the
    sixteen slots once, each 0-63. Comments (#) and blank lines are skipped. Raises ValueError, with
    the file and line, on anything else."""
    name, nums, names = None, [None] * len(SLOTS), [''] * len(SLOTS)
    for i, raw in enumerate(open(path).read().split('\n'), 1):
        line = raw.split('#', 1)[0].split()
        if not line:
            continue
        if line[0] == 'palette' and len(line) == 2 and name is None:
            name = line[1]
        elif line[0] == 'slot' and len(line) >= 3 and line[1].isdigit() and line[2].isdigit():
            s, n = int(line[1]), int(line[2])
            if s >= len(SLOTS) or n > 63 or nums[s] is not None:
                raise ValueError('%s: line %d: slot %d or EGA %d out of range or given twice' % (path, i, s, n))
            nums[s], names[s] = n, ' '.join(line[3:])
        else:
            raise ValueError('%s: line %d: not a palette line: %r' % (path, i, raw))
    missing = [str(s) for s, n in enumerate(nums) if n is None]
    if name is None or missing:
        raise ValueError('%s: %s' % (path, 'no `palette <name>` line' if name is None else 'slot(s) %s missing' % ', '.join(missing)))
    return name, nums, names


def palette_numbers(spec):
    """--palette's value -> sixteen EGA numbers (a Palette, with its slot names): a .palette file's
    path, or None for the card's own. Exits with a line, not a traceback, on anything else."""
    if not spec:
        return DEFAULT_PALETTE
    if not spec.endswith('.palette') or not os.path.isfile(spec):
        raise SystemExit('--palette %s: wants a .palette file\'s path (a palette\'s name is nart\'s --seen; '
                         'the game\'s are in its assets/palettes/)' % spec)
    try:
        _, nums, names = read_palette(spec)
    except ValueError as e:
        raise SystemExit('--palette: %s' % e) from None
    return Palette(nums, names)


def shown(rgb, palette=None):
    """How a stored colour shows under a palette: a slot's colour becomes its EGA number's, any other
    colour stays as it is (nengine palette_map_colour)."""
    nums = DEFAULT_PALETTE if palette is None else palette
    return ega_rgb(nums[SLOTS.index(rgb)]) if rgb in SLOTS else rgb


def through(pal, palette=None):
    """A key -> colour legend as a screen in `palette` (sixteen EGA numbers) shows it."""
    return {k: shown(v, palette) for k, v in pal.items()}


def add_palette_arg(ap):
    ap.add_argument('--palette', help='a .palette file to show the slots through (default: the card\'s own '
                    'sixteen, as stored)')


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


class Sprite:
    def __init__(self, name, w, h, pal, frames, comments, clear):
        self.name, self.w, self.h, self.pal, self.frames = name, w, h, pal, frames
        self.comments, self.clear = comments, clear


def _clear_legend(line):
    """Whether a `pal` line is a clear colour (alpha 0), as `pal . 0,0,0,0`."""
    for w in line.split()[2:]:
        parts = w.split(',')
        if len(parts) >= 4 and all(p.strip().isdigit() for p in parts[:4]):
            return int(parts[3]) == 0
    return False


def read_sprite(path):
    """A .sprite -> Sprite: pal maps a key to its colour (slot legends read through pal_colour, as the
    engine reads them); frames is a list of frames, each h rows of w; clear holds the keys that are
    transparent ('.' always)."""
    L = open(path).read().split('\n')
    name, W, H, n, pal, clear, comments, frames = None, None, None, 1, {}, {'.'}, [], {}
    i = 0
    while i < len(L):
        l, words = L[i], L[i].split()
        i += 1
        if not words:
            continue
        if words[0].startswith('#'):
            comments.append(l)
        elif words[0] == 'sprite' and len(words) > 1:
            name = words[1]
        elif words[0] == 'size' and len(words) >= 3:
            W, H = int(words[1]), int(words[2])
        elif words[0] == 'frames' and len(words) > 1:
            n = int(words[1])
        elif words[0] == 'pal':
            if _clear_legend(l):
                clear.add(words[1][0])
                continue
            try:
                key, rgb = pal_colour(l)
            except ValueError as e:
                raise ValueError('%s: line %d: %s' % (path, i, e)) from None
            pal[key[0]] = rgb
        elif words[0] == 'frame' and len(words) > 1:
            if W is None:
                raise ValueError('%s: line %d: a frame before `size`' % (path, i))
            frames[int(words[1])] = [r.ljust(W, '.')[:W] for r in L[i:i + H]]
            i += H
    if W is None:
        raise ValueError('%s: no `size` line: not a sprite' % path)
    out = [frames.get(f, ['.' * W] * H) for f in range(n)]
    return Sprite(name, W, H, pal, out, comments, clear)


def write_sprite(path, name, w, h, frames, pal=None, comments=()):
    """frames: a list of frames, each h rows of w. Writes a minimal valid bEGA .sprite with slot
    legends (`pal X 6`); a colour that is not a slot stays RGBA."""
    pal = pal or BEGA
    out = ['# nengine sprite'] + list(comments) + ['sprite %s' % name, 'size %d %d' % (w, h),
                                                   'frames %d' % len(frames), 'mode bega', 'pal . 0,0,0,0']
    out += ['pal %s %d' % (k, SLOTS.index(v)) if v in SLOTS else 'pal %s %d,%d,%d,255' % (k, *v)
            for k, v in pal.items() if k != '.']
    for f, rows in enumerate(frames):
        assert len(rows) == h and all(len(r) == w for r in rows), f
        out += ['frame %d' % f] + list(rows)
    open(path, 'w').write('\n'.join(out) + '\n')


def _check_grounds_and_sprites():
    """The grounds that are slots follow the palette's slot names; slot:N is 0-15; a sprite written
    with write_sprite reads back the same. Run by make_examples.py."""
    names = list(CARD_NAMES)
    names[13], names[14] = 'yellow', 'old yellow'
    moved = Palette(DEFAULT_PALETTE, names)
    assert ground_slot('yellow', moved) == 13 and ground_slot('yellow') == 14
    assert ground('yellow', moved) == shown(SLOTS[13], moved)
    assert ground('black', Palette(DEFAULT_PALETTE)) == shown(SLOTS[0])
    for bad in ('slot:16', 'slot:x'):
        try:
            ground(bad)
            raise AssertionError(bad)
        except SystemExit:
            pass
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, 't.sprite')
        frames = [['#X.', '.X#'], ['...', 'XXX']]
        write_sprite(path, 't', 3, 2, frames, {'#': SLOTS[0], 'X': SLOTS[6]})
        s = read_sprite(path)
        assert (s.w, s.h, s.frames) == (3, 2, frames) and s.pal == {'#': SLOTS[0], 'X': SLOTS[6]}, s.frames
        assert 'pal X 6' in open(path).read()
        assert load(path + ':1')[0] == frames[1]
        # A text grid is read; words (a scene, any file with spaces in its rows) are refused.
        grid, words = os.path.join(d, 'g.txt'), os.path.join(d, 'room.scene')
        open(grid, 'w').write('.#.\n#X#\n')
        open(words, 'w').write('scene yard\nbg yard\n')
        assert load(grid)[0] == ['.#.', '#X#']
        try:
            load(words)
            raise AssertionError('a scene read as rows')
        except SystemExit:
            pass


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
    # In slots (`pal X 6`, as nengine reads them); a colour that is not a slot stays RGBA.
    out += ['pal %s %d' % (k, SLOTS.index(v)) if v in SLOTS else 'pal %s %d,%d,%d,255' % (k, *v)
            for k, v in pal.items()]
    for p, rows in parts.items():
        assert len(rows) == h and all(len(r) == w for r in rows), p
        out += ['part %s frames=1' % p, 'frame 0'] + list(rows)
    open(path, 'w').write('\n'.join(out) + '\n')


def read_grid_txt(path):
    return [l.rstrip('\n') for l in open(path) if l.strip('\n') and not l.startswith(';')]


def load(spec, pal_from=None):
    """'file.char:part', 'file.sprite[:frame]' or 'grid.txt' -> (rows, palette). Any other nengine
    file is refused (SystemExit), never read as rows."""
    if '.char:' in spec:
        path, part = spec.rsplit(':', 1)
        c = read_char(path)
        if part not in c.parts:
            raise SystemExit('%s: no part %r (it has %s)' % (path, part, ', '.join(c.parts)))
        return c.parts[part][2], c.pal
    path, frame = spec, 0
    if '.sprite:' in spec:
        path, f = spec.rsplit(':', 1)
        if not f.isdigit():
            raise SystemExit('%s: the frame after the colon is a number, not %r' % (spec, f))
        frame = int(f)
    if path.endswith('.sprite'):
        s = read_sprite(path)
        if frame >= len(s.frames):
            raise SystemExit('%s: no frame %d (it has %d)' % (path, frame, len(s.frames)))
        return s.frames[frame], s.pal
    with open(spec) as f:
        first = f.readline()
    if first.startswith('# nengine'):
        raise SystemExit('%s: a nengine %s file: give file.char:part or file.sprite[:frame], or a text grid'
                         % (spec, first.split()[2] if len(first.split()) > 2 else ''))
    rows = read_grid_txt(spec)
    # A row of pixels never holds a space: a file whose rows do is words (a scene, a note), not a grid.
    spaced = next((i for i, r in enumerate(rows) if ' ' in r or '\t' in r), None)
    if spaced is not None:
        raise SystemExit('%s: not a text grid: row %d has a space (%r); give file.char:part, '
                         'file.sprite[:frame], or rows of keys' % (spec, spaced + 1, rows[spaced][:40]))
    if not rows:
        raise SystemExit('%s: not a text grid: no rows' % spec)
    w = max(len(r) for r in rows)
    pal = read_char(pal_from).pal if pal_from else dict(BEGA)
    return [r.ljust(w, '.') for r in rows], pal


def ground(name_or_rgb, palette=None):
    """A ground: a name in GROUNDS (yellow and black are slots and follow the palette: the slot the
    palette names so, ground_slot), `slot:N` (slot N, 0-15, as the palette shows it), or a hex colour."""
    if isinstance(name_or_rgb, tuple):
        return name_or_rgb
    if name_or_rgb in GROUND_ROLES:
        return shown(SLOTS[ground_slot(name_or_rgb, palette)], palette)
    if name_or_rgb in GROUNDS:
        return GROUNDS[name_or_rgb]
    if name_or_rgb.startswith('slot:'):
        n = name_or_rgb[5:]
        if not n.isdigit() or int(n) >= len(SLOTS):
            raise SystemExit('ground %s: slot:N, 0-%d' % (name_or_rgb, len(SLOTS) - 1))
        return shown(SLOTS[int(n)], palette)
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


def render_png(rows, pal, out, bg='green', scale=1.0, palette=None):
    """rows -> out.png at scale (nearest neighbour), on a ground, the slots shown through `palette`
    (sixteen EGA numbers; None for the card's own)."""
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, 'g.ppm')
        write_ppm(rows, through(pal, palette), ground(bg, palette), p)
        magick([p, '-filter', 'point', '-resize', '%g%%' % (scale * 100), out])
