"""charfile: read and write nengine .char files and plain pixel grids, and render them to PNG.

Shared by every script in nengine/tools/drawing/. Python 3 stdlib; rendering needs ImageMagick
(`magick` on the PATH).

A pixel grid is a list of equal-length strings; '.' is clear, every other character is a palette key.
A grid spec on a command line is `path/file.char:part` (frame 0 of that part), `path/file.sprite` or
`path/file.sprite:N` (frame 0, or frame N), or a text file of rows (lines starting with ';' are
comments, blank lines skipped), keyed as the sixteen slots below unless a .char's legends are given.
Any other nengine file (`# nengine ...` on its first line) is refused, never read as rows.

Slots and palettes (nengine palette.odin): a picture stores slots, each held as its key (SLOTS:
slots 0-15 the sixteen colours below, 16-63 the rest of the card nudged off the EGA grid), and the
screen's palette (a `.palette` file: one EGA number a slot) says what each slot looks like.
`--palette <file.palette>` on any script here shows the slots through that palette (`through`);
without it a helper knows no game and shows every slot in the card's own colour (CARD), which for
slots 0-15 is the same as stored. New .char files are written with slot legends (`pal X 6`).

Limits (nengine limits.odin): a game's `assets/game.limits` says how many slots its pictures and
palettes have (`pixel_limit 4`, 5 or 6: 16, 32 or 64) and the bits of colour a slot shows
(`palette_limit 6`, the only one built). A .palette is read at its game's size (game_limits).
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
# The card's sixty-four in slot order (nengine CARD_ORDER): its own sixteen, then the rest by number.
CARD = [0, 1, 2, 3, 4, 5, 20, 7, 56, 57, 58, 59, 60, 61, 62, 63]
CARD += [n for n in range(64) if n not in CARD]


def ega_rgb(n):
    """The colour of EGA number n (0-63): two bits a channel, laid out rgbRGB (nengine ega_colour)."""
    def ch(hi, lo):
        return (0xAA if n >> hi & 1 else 0) + (0x55 if n >> lo & 1 else 0)
    return (ch(2, 5), ch(1, 4), ch(0, 3))


# Each slot's key, slot i as SLOTS[i] (nengine palette.odin, SLOT_KEYS and slot_key): 0-15 the sixteen
# above; 16-63 the card's colour for the slot with every channel one step off its level (1, 84, 171,
# 254), a colour no EGA or six-bit VGA picture can hold.
SLOTS = list(BEGA.values()) + [tuple(c ^ 1 for c in ega_rgb(CARD[i])) for i in range(16, 64)]
# The engine's legend characters, in order (nengine PALETTE_CHARS): a new bEGA picture keys slot i as
# CHARS[i] (`sprite new`), so slot 16 is 'F' and slot 20 'K'. LEGEND is that key -> colour table for
# all 64; BEGA is its first sixteen.
CHARS = "#o+*=xX%&$@ABCDEFGHJKLMNPQRSTUVWZabcdefghijkmnpqrstuvwz0123456789<>[]{}()/\\|!?,;:~^"
LEGEND = dict(zip(CHARS, SLOTS))
# The limits a game may have (nengine limits.odin), and the file that says them.
LIMITS_FILE = 'game.limits'
PIXEL_LIMITS = (4, 5, 6)
PALETTE_LIMITS = (6,)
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


def game_assets(path, game=None):
    """The assets folder of the game `path` belongs to (as nart finds it, pixel.game_assets): the nearest
    folder called `assets` above it (up to six), else the first folder above it (up to ten) that holds
    one; None for none. `game`, as nart's --game: a game's folder or its assets folder, whatever the
    path (a picture written in scratch for a game)."""
    if game:
        inner = os.path.join(game, 'assets')
        return os.path.abspath(inner if os.path.isdir(inner) else game)
    at = os.path.abspath(path)
    d = at
    for _ in range(6):
        up = os.path.dirname(d)
        if up == d:
            break
        d = up
        if os.path.basename(d) == 'assets':
            return d
    d = os.path.dirname(at)
    for _ in range(10):
        if os.path.isdir(os.path.join(d, 'assets')):
            return os.path.join(d, 'assets')
        up = os.path.dirname(d)
        if up == d:
            break
        d = up
    return None


def read_limits(text, path=LIMITS_FILE):
    """A game.limits text -> (pixel, palette, default palette name or '', the line it is on or 0),
    checked as the engine reads it (nengine parse_limits_file), with the same words. Raises ValueError
    `path: line N: what` (a missing line: `path: what`)."""
    names = ('pixel_limit', 'palette_limit', 'default_palette')
    got, at = {}, {}
    for n, raw in enumerate(text.splitlines(), 1):
        w = raw.split('#', 1)[0].split()
        if not w:
            continue
        fail = lambda what: ValueError('%s: line %d: %s' % (path, n, what))
        if w[0] not in names:
            raise fail('"%s" is not a limits line (pixel_limit, palette_limit, default_palette)' % w[0])
        if len(w) != 2:
            raise fail('a %s line is `%s <%s>`' % (w[0], w[0], 'name' if w[0] == names[2] else 'bits'))
        if w[0] in at:
            raise fail('%s again (first on line %d)' % (w[0], at[w[0]]))
        at[w[0]] = n
        if w[0] == names[2]:
            got[w[0]] = w[1]
            continue
        if not w[1] or any(c not in '0123456789' for c in w[1]):  # digits only, as the engine
            raise fail('%s %s: not a number of bits' % (w[0], w[1]))
        bits = int(w[1])
        if w[0] == names[0] and bits not in PIXEL_LIMITS:
            raise fail('pixel_limit %d: a pixel holds 4, 5 or 6 bits (16, 32 or 64 slots)' % bits)
        if w[0] == names[1] and bits not in PALETTE_LIMITS:
            raise fail("palette_limit %d: not built yet; the engine has only 6 (the EGA card's 64 colours)" % bits)
        got[w[0]] = bits
    for need in names[:2]:
        if need not in got:
            raise ValueError('%s: no `%s <bits>` line' % (path, need))
    return got[names[0]], got[names[1]], got.get(names[2], ''), at.get(names[2], 0)


def game_limits(path, game=None):
    """The limits of the game `path` belongs to (or `game`, as game_assets): (pixel, palette, default
    palette); (4, 6, '') for a game with no game.limits or no game at all. Raises ValueError on a file
    that does not read, and on a default palette the game has no file for, in the engine's words
    (limits_default_missing)."""
    root = game_assets(path, game) if (path or game) else None
    f = os.path.join(root, LIMITS_FILE) if root else None
    if not f or not os.path.isfile(f):
        return 4, 6, ''
    pixel, palette, default, line = read_limits(open(f).read(), f)
    if default and not game_palette_path(root, default):
        raise ValueError('%s: line %d: default_palette %s: there is no %s.palette' % (f, line, default, default))
    return pixel, palette, default


def game_palette_path(root, name):
    """The file of the palette `name` under a game's assets folder `root`, or None."""
    for d, _, files in os.walk(root):
        if name + '.palette' in files:
            return os.path.join(d, name + '.palette')
    return None


def game_found(path, game=None):
    """Whether the game `path` belongs to (or `game`) has a game.limits (False: 4-6 assumed, no game known)."""
    root = game_assets(path, game) if (path or game) else None
    return bool(root) and os.path.isfile(os.path.join(root, LIMITS_FILE))


def game_slots(path, game=None):
    """How many slots the pictures and palettes of the game `path` belongs to (or `game`) have: 2 to its
    pixel limit."""
    return 1 << game_limits(path, game)[0]


def check_legends(path, pal, game=None):
    """A legend in a slot past the game's (game_slots of `path`, or of `game`) raises ValueError, as the
    engine would refuse the file. Both writers call it."""
    size = game_slots(path, game)
    for k, v in pal.items():
        if v in SLOTS and SLOTS.index(v) >= size:
            hint = '' if game_found(path, game) else ': no game.limits was found (4-6 assumed): pass `game=<folder>`'
            raise ValueError("%s: pal %s: slot %d is past this game's %d slots%s" % (path, k, SLOTS.index(v), size, hint))


def read_palette(path, slots=None):
    """A .palette file -> (name, numbers, slot names), checked as the engine reads it: every one of the
    game's slots (`slots`; else its game's, game_slots) once, each 0-63. Comments (#) and blank lines
    are skipped. Raises ValueError, with the file and line, on anything else."""
    size = slots or game_slots(path)
    name, nums, names = None, [None] * size, [''] * size
    for i, raw in enumerate(open(path).read().split('\n'), 1):
        line = raw.split('#', 1)[0].split()
        if not line:
            continue
        if line[0] == 'palette' and len(line) == 2 and name is None:
            name = line[1]
        elif line[0] == 'slot' and len(line) >= 3 and line[1].isdigit() and line[2].isdigit():
            s, n = int(line[1]), int(line[2])
            if s >= size:
                raise ValueError("%s: line %d: slot %d is past this game's %d (0-%d)" % (path, i, s, size, size - 1))
            if n > 63 or nums[s] is not None:
                raise ValueError('%s: line %d: slot %d or EGA %d out of range or given twice' % (path, i, s, n))
            nums[s], names[s] = n, ' '.join(line[3:])
        else:
            raise ValueError('%s: line %d: not a palette line: %r' % (path, i, raw))
    missing = [str(s) for s, n in enumerate(nums) if n is None]
    if name is None or missing:
        raise ValueError('%s: %s' % (path, 'no `palette <name>` line' if name is None else 'slot(s) %s missing' % ', '.join(missing)))
    return name, nums, names


def palette_numbers(spec):
    """--palette's value -> its EGA numbers, one a slot of its game's (a Palette, with its slot names):
    a .palette file's path, or None for the card's own. Exits with a line, not a traceback, on anything
    else."""
    if not spec:
        return CARD  # no game known: every slot in the card's own colour (0-15 as stored)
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
    colour stays as it is (nengine palette_map_colour). A slot past the palette's size shows EGA 0, as a
    palette's unset slots do; with no palette, the card's own (CARD)."""
    if rgb not in SLOTS:
        return rgb
    nums = CARD if palette is None else palette
    s = SLOTS.index(rgb)
    return ega_rgb(nums[s] if s < len(nums) else 0)


def through(pal, palette=None):
    """A key -> colour legend as a screen in `palette` (one EGA number a slot) shows it."""
    return {k: shown(v, palette) for k, v in pal.items()}


def add_palette_arg(ap):
    ap.add_argument('--palette', help='a .palette file to show the slots through (default: the card\'s own '
                    'colours, as stored)')


class Char:
    def __init__(self, name, w, h, pal, parts, comments):
        self.name, self.w, self.h, self.pal, self.parts, self.comments = name, w, h, pal, parts, comments


def pal_colour(line):
    """A `pal` line's key and colour, read as nengine reads it (asset_file.odin, palette_colour).

    The colour is the first word after the key, a lone `#` before it skipped (the old hand-written
    separator): `pal o # 86,42,30,255` is that RGBA colour; `pal X n` is slot n (0-63) as stored, and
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
                       ('pal b 6 7', None), ('pal b 64', None), ('pal b # brown', None), ('pal b', None),
                       ('pal b 20', SLOTS[20]),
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


def write_sprite(path, name, w, h, frames, pal=None, comments=(), game=None):
    """frames: a list of frames, each h rows of w. Writes a minimal valid bEGA .sprite with slot
    legends (`pal X 6`); a colour that is not a slot stays RGBA. A slot past the game's (game_slots of
    `path`, or of `game`: a game's folder, for a picture written outside it) raises ValueError, as the
    engine would refuse the file (check_legends)."""
    pal = pal or BEGA
    check_legends(path, pal, game)
    out = ['# nengine sprite'] + list(comments) + ['sprite %s' % name, 'size %d %d' % (w, h),
                                                   'frames %d' % len(frames), 'mode bega', 'pal . 0,0,0,0']
    out += ['pal %s %d' % (k, SLOTS.index(v)) if v in SLOTS else 'pal %s %d,%d,%d,255' % (k, *v)
            for k, v in pal.items() if k != '.']
    for f, rows in enumerate(frames):
        assert len(rows) == h and all(len(r) == w for r in rows), f
        out += ['frame %d' % f] + list(rows)
    open(path, 'w').write('\n'.join(out) + '\n')


def _check_limits():
    """A game's limits read as the engine reads them, and its palettes at its size. Run by make_examples.py."""
    for bits in PIXEL_LIMITS:
        assert read_limits('pixel_limit %d\npalette_limit 6\ndefault_palette house\n' % bits) == (bits, 6, 'house', 3)
    for text, want in [('pixel_limit 3\npalette_limit 6', 'line 1: pixel_limit 3: a pixel holds 4, 5 or 6 bits'),
                       ('pixel_limit 7\npalette_limit 6', 'line 1: pixel_limit 7: a pixel holds 4, 5 or 6 bits'),
                       ('pixel_limit 4\npalette_limit 7', 'line 2: palette_limit 7: not built yet'),
                       ('pixel_limit +5\npalette_limit 6', 'line 1: pixel_limit +5: not a number of bits'),
                       ('pixel_limit 5_\npalette_limit 6', 'line 1: pixel_limit 5_: not a number of bits'),
                       ('palette_limit 6', 'game.limits: no `pixel_limit <bits>` line'),
                       ('# a comment\n\n', 'game.limits: no `pixel_limit <bits>` line')]:
        try:
            read_limits(text)
            raise AssertionError(text)
        except ValueError as e:
            assert want in str(e), (text, str(e))
    assert len(SLOTS) == 64 == len(set(SLOTS)) and SLOTS[:16] == list(BEGA.values())
    assert all(c not in (0, 85, 170, 255) for k in SLOTS[16:] for c in k)
    assert shown(SLOTS[20]) == ega_rgb(CARD[20]) and shown(SLOTS[20], DEFAULT_PALETTE) == (0, 0, 0)
    assert palette_numbers(None) == CARD and shown(SLOTS[20], palette_numbers(None)) == ega_rgb(CARD[20])
    assert LEGEND['F'] == SLOTS[16] and LEGEND['K'] == SLOTS[20] and list(LEGEND.values())[:16] == list(BEGA.values())
    # The keys and the card's order are the engine's own (nengine palette.odin), not a copy that drifts.
    keys, order = _engine_tables()
    assert SLOTS == keys, 'charfile.SLOTS differs from SLOT_KEYS in nengine/palette.odin'
    assert CARD == order, 'charfile.CARD differs from CARD_ORDER in nengine/palette.odin'
    assert CHARS == _engine_chars(), 'charfile.CHARS differs from PALETTE_CHARS in nengine/palette.odin'
    with tempfile.TemporaryDirectory() as d:
        os.makedirs(os.path.join(d, 'assets', 'palettes'))
        pal = os.path.join(d, 'assets', 'palettes', 'wide.palette')
        open(pal, 'w').write('palette wide\n' + ''.join('slot %d %d\n' % (i, CARD[i]) for i in range(32)))
        assert game_assets(pal) == os.path.join(d, 'assets') and game_slots(pal) == 16
        try:
            read_palette(pal)
            raise AssertionError('32 slots read in a 16-slot game')
        except ValueError as e:
            assert "slot 16 is past this game's 16 (0-15)" in str(e), str(e)
        spr = os.path.join(d, 'assets', 'high.sprite')
        chr_ = os.path.join(d, 'assets', 'high.char')
        for write in (lambda: write_sprite(spr, 'high', 1, 1, [['K']], {'K': SLOTS[20]}),
                      lambda: write_char(chr_, 'high', 1, 1, {'stand': ['K']}, {'K': SLOTS[20]})):
            try:
                write()
                raise AssertionError('slot 20 written into a 16-slot game')
            except ValueError as e:
                assert "pal K: slot 20 is past this game's 16 slots: no game.limits was found (4-6 assumed): pass `game=<folder>`" in str(e), str(e)
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write('pixel_limit 5\npalette_limit 6\n')
        assert game_slots(pal) == 32 and read_palette(pal)[1] == CARD[:32]
        assert ground('slot:20', palette_numbers(pal)) == ega_rgb(CARD[20])
        write_sprite(spr, 'high', 1, 1, [['K']], {'K': SLOTS[20]})
        assert 'pal K 20' in open(spr).read()
        write_char(chr_, 'high', 1, 1, {'stand': ['K']}, {'K': SLOTS[20]})
        assert 'pal K 20' in open(chr_).read()
        try:
            write_char(chr_, 'high', 1, 1, {'stand': ['K']}, {'K': SLOTS[40]})
            raise AssertionError('slot 40 written into a 32-slot game')
        except ValueError as e:
            assert str(e).endswith("pal K: slot 40 is past this game's 32 slots"), str(e)
        # Outside the game (a scratch folder), named by `game=`: its folder or its assets.
        with tempfile.TemporaryDirectory() as out:
            loose = os.path.join(out, 'loose.sprite')
            try:
                write_sprite(loose, 'loose', 1, 1, [['K']], {'K': SLOTS[20]})
                raise AssertionError('slot 20 written with no game')
            except ValueError as e:
                assert str(e).endswith('pass `game=<folder>`'), str(e)
            for game in (d, os.path.join(d, 'assets')):
                assert game_slots(loose, game) == 32 and game_found(loose, game)
                write_sprite(loose, 'loose', 1, 1, [['K']], {'K': SLOTS[20]}, game=game)
                write_char(os.path.join(out, 'loose.char'), 'loose', 1, 1, {'stand': ['K']}, {'K': SLOTS[20]}, game=game)
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write('pixel_limit 5\npalette_limit 6\ndefault_palette nosuch\n')
        try:
            game_limits(pal)
            raise AssertionError('a default palette with no file read')
        except ValueError as e:
            assert str(e).endswith('game.limits: line 3: default_palette nosuch: there is no nosuch.palette'), str(e)
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write('pixel_limit 5\npalette_limit 6\ndefault_palette wide\n')
        assert game_limits(pal) == (5, 6, 'wide')


def _engine_tables():
    """SLOT_KEYS and CARD_ORDER as nengine/palette.odin writes them (this file is in
    nengine/tools/drawing/lib/)."""
    import re
    src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', 'palette.odin')).read()
    keys = src[src.index('SLOT_KEYS := [64]rl.Color'):]
    keys = keys[:keys.index('\n}')]
    keys = [tuple(int(v, 16) for v in m) for m in re.findall(r'\{(0x[0-9A-Fa-f]+), (0x[0-9A-Fa-f]+), (0x[0-9A-Fa-f]+), 255\}', keys)]
    order = src[src.index('CARD_ORDER := [64]u8'):]
    order = [int(v) for v in re.findall(r'\d+', order[order.index('{') + 1:order.index('}')])]
    return keys, order


def _engine_chars():
    """PALETTE_CHARS as nengine/palette.odin writes it, unescaped."""
    src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', 'palette.odin')).read()
    line = src[src.index('PALETTE_CHARS :: "') + len('PALETTE_CHARS :: "'):]
    return line[:line.index('"\n')].replace('\\\\', '\\')


def _check_grounds_and_sprites():
    """The grounds that are slots follow the palette's slot names; slot:N is one of the palette's; a sprite written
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


def write_char(path, name, w, h, parts, pal=None, comments=(), game=None):
    """parts: dict part -> rows (each h rows of w), all frame 0. Writes a minimal valid .char. A slot
    past the game's (of `path`, or of `game`) raises ValueError, as write_sprite (check_legends)."""
    pal = pal or BEGA
    check_legends(path, pal, game)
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
    palette names so, ground_slot), `slot:N` (slot N, one of the palette's: 0-15 with none, as the
    palette shows it), or a hex colour."""
    if isinstance(name_or_rgb, tuple):
        return name_or_rgb
    if name_or_rgb in GROUND_ROLES:
        return shown(SLOTS[ground_slot(name_or_rgb, palette)], palette)
    if name_or_rgb in GROUNDS:
        return GROUNDS[name_or_rgb]
    if name_or_rgb.startswith('slot:'):
        n = name_or_rgb[5:]
        size = len(palette) if palette is not None else len(DEFAULT_PALETTE)
        if not n.isdigit() or int(n) >= size:
            raise SystemExit('ground %s: slot:N, 0-%d' % (name_or_rgb, size - 1))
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
    (one EGA number a slot; None for the card's own)."""
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, 'g.ppm')
        write_ppm(rows, through(pal, palette), ground(bg, palette), p)
        magick([p, '-filter', 'point', '-resize', '%g%%' % (scale * 100), out])
