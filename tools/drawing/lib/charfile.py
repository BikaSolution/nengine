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
It may also keep slots for the text boxes (`kept <role> <slot> <EGA>`, one EGA a light, or a slot and
an EGA a light: game_kept); a game's palette that does not show them is refused, as the engine
refuses it. kept_paint reports what a picture's kept slots show in each light (never a fault).
No colour twice (20 Dec 2026): a palette shows each EGA colour in one slot only, and two kept
slots never show one colour in the same light (repeat_fault, read_kept: the engine's words).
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
# The roles a game may keep a slot for (nengine limits.odin, Kept_Role), and the four lights.
KEPT_ROLES = ('ink', 'paper', 'quiet', 'rule', 'caption')
LIGHTS = ('day', 'sunset', 'night', 'sunrise')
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
        if w[0] == 'kept':
            continue  # read_kept reads them, with the same words as the engine
        if w[0] not in names:
            raise fail('"%s" is not a limits line (pixel_limit, palette_limit, default_palette, kept)' % w[0])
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
    read_kept(text, path, 1 << got[names[0]])
    return got[names[0]], got[names[1]], got.get(names[2], ''), at.get(names[2], 0)


def read_kept(text, path=LIMITS_FILE, slots=64):
    """A game.limits text's kept slots (nengine limits.odin): {role: ({light: slot}, {light: EGA}, line)},
    checked as the engine reads them, with its words: `kept <role> <slot> <EGA>`, `kept <role> <slot>
    day <EGA> sunset <EGA> night <EGA> sunrise <EGA>`, or a slot for each light as well, `kept <role>
    day <slot> <EGA> sunset <slot> <EGA> night <slot> <EGA> sunrise <slot> <EGA>`; in one light no two
    roles share a slot; a slot past `slots` is refused. Raises ValueError `path: line N: what`."""
    usage = ('a kept line is `kept <role> <slot> <EGA>`, `kept <role> <slot> day <EGA> sunset <EGA> '
             'night <EGA> sunrise <EGA>` or `kept <role> day <slot> <EGA> sunset <slot> <EGA> night <slot> <EGA> '
             'sunrise <slot> <EGA>`')
    kept, slot_line = {}, {l: {} for l in LIGHTS}
    digits = lambda v: bool(v) and all(c in '0123456789' for c in v)
    for n, raw in enumerate(text.splitlines(), 1):
        w = raw.split('#', 1)[0].split()
        if not w or w[0] != 'kept':
            continue
        fail = lambda what: ValueError('%s: line %d: %s' % (path, n, what))
        by_light = len(w) > 2 and w[2] in LIGHTS
        if len(w) not in (4, 11, 14) or (len(w) == 14) != by_light:
            raise fail(usage)
        if w[1] not in KEPT_ROLES:
            raise fail('kept %s: not a role (ink, paper, quiet, rule, caption)' % w[1])
        if w[1] in kept:
            raise fail('kept %s again (first on line %d)' % (w[1], kept[w[1]][2]))

        def slot_of(v):
            if not digits(v) or int(v) > 63:
                raise fail('kept %s %s: not a slot (0-63)' % (w[1], v))
            return int(v)

        def ega_of(v):
            if not digits(v) or int(v) > 63:
                raise fail('kept %s: "%s" is not an EGA colour (0-63)' % (w[1], v))
            return int(v)
        slot, ega = {}, {}
        if by_light:
            for i in range(2, 14, 3):
                if w[i] not in LIGHTS:
                    raise fail('kept %s: "%s" is not a light (day, sunset, night, sunrise); %s' % (w[1], w[i], usage))
                if w[i] in ega:
                    raise fail('kept %s: %s twice' % (w[1], w[i]))
                slot[w[i]] = slot_of(w[i + 1])
                ega[w[i]] = ega_of(w[i + 2])
        else:
            slot = dict.fromkeys(LIGHTS, slot_of(w[2]))
            if len(w) == 4:
                ega = dict.fromkeys(LIGHTS, ega_of(w[3]))
            else:
                for i in range(3, 11, 2):
                    if w[i] not in LIGHTS:
                        raise fail('kept %s: "%s" is not a light (day, sunset, night, sunrise); %s' % (w[1], w[i], usage))
                    if w[i] in ega:
                        raise fail('kept %s: %s twice' % (w[1], w[i]))
                    ega[w[i]] = ega_of(w[i + 1])
        moves = len(set(slot.values())) > 1
        for l in LIGHTS:
            if slot[l] in slot_line[l]:
                if not moves:
                    raise fail('kept %s %d: slot %d is kept already (line %d)' % (w[1], slot[l], slot[l], slot_line[l][slot[l]]))
                raise fail('kept %s: slot %d%s is kept already (line %d)' % (w[1], slot[l], light_at(l), slot_line[l][slot[l]]))
        for l in LIGHTS:
            slot_line[l][slot[l]] = n
        kept[w[1]] = (slot, ega, n)
    for role, (slot, _, n) in kept.items():
        moves = len(set(slot.values())) > 1
        for l in LIGHTS:
            if slot[l] >= slots:
                raise ValueError("%s: line %d: kept %s %d: slot %d%s is past this game's %d (0-%d)"
                                 % (path, n, role, slot[l], slot[l], light_at(l) if moves else '', slots, slots - 1))
    # No colour twice: two kept slots never show one colour in the same light (said on the later line).
    for ra in KEPT_ROLES:
        for rb in KEPT_ROLES:
            if ra not in kept or rb not in kept or kept[rb][2] <= kept[ra][2]:
                continue
            (sa, ea, la), (sb, eb, lb) = kept[ra], kept[rb]
            for l in LIGHTS:
                if ea[l] == eb[l]:
                    varies = any(len(set(d.values())) > 1 for d in (ea, eb, sa, sb))
                    raise ValueError("%s: line %d: kept %s %d: EGA %d%s is the %s's too (line %d): a palette shows each colour once"
                                     % (path, lb, rb, sb[l], eb[l], light_at(l) if varies else '', ra, la))
    return kept


def kept_moves(kept):
    """Whether some kept role takes a slot of its own in each light (nengine kept_moves)."""
    return any(len(set(s.values())) > 1 for s, _, _ in kept.values())


def set_kept(nums, kept, light):
    """Palette numbers `nums` with light `light`'s kept colours set in their slots (nengine palette_set_kept)."""
    q = list(nums)
    for s, e, _ in kept.values():
        q[s[light]] = e[light]
    return q


def light_at(light):
    """' by day' or ' at <light>' (nengine light_at)."""
    return ' by day' if light == 'day' else ' at %s' % light


def repeat_fault(nums, kept=None, lines=None, light=None):
    """The first colour palette numbers `nums` show twice, or '': the engine's words
    (palette_repeat_fault). The slot named first is the one to change, the one not kept; when the
    other is a kept slot (`kept`: game_kept) the fault names its role, and the light when the kept
    slot varies (`light`, else every light it shows that colour in). `lines` gives each slot's line."""
    kept = kept or {}

    def role_of(slot, x):
        # With a light, the role kept in the slot then; without, one whose slot is the same in every
        # light, or one that moves, where the slot is its own and shows its colour `x` in some light.
        for r in KEPT_ROLES:
            if r not in kept:
                continue
            s, e, _ = kept[r]
            if light:
                if s[light] == slot:
                    return r
            elif len(set(s.values())) == 1:
                if s['day'] == slot:
                    return r
            elif any(s[l] == slot and e[l] == x for l in LIGHTS):
                return r
        return None
    line_of = lambda slot: lines[slot] if lines and slot < len(lines) and lines[slot] else 0
    for j in range(1, len(nums)):
        for i in range(j):
            x = nums[j] & 63
            if nums[i] & 63 != x:
                continue
            change, other, role = j, i, role_of(i, x)
            if role_of(j, x) and not role:
                change, other, role = i, j, role_of(j, x)
            at = 'line %d: ' % line_of(change) if line_of(change) else ''
            if role:
                slot, ega, n = kept[role]
                when = ''
                if len(set(ega.values())) > 1 or len(set(slot.values())) > 1:
                    when = light_at(light) if light else ' and'.join(light_at(l) for l in LIGHTS if ega[l] == x and slot[l] == other)
                return ("%sslot %d is EGA %d, which game.limits keeps in slot %d for the boxes' %s%s (its line %d): "
                        "a palette shows each colour once" % (at, change, x, other, role, when, n))
            first = ' (line %d)' % line_of(other) if line_of(other) else ''
            return '%sslot %d is EGA %d, as slot %d is%s: a palette shows each colour once' % (at, change, x, other, first)
    return ''


def game_kept(path, game=None):
    """The kept slots of the game `path` belongs to (or `game`): read_kept's dict; {} for none."""
    root = game_assets(path, game) if (path or game) else None
    f = os.path.join(root, LIMITS_FILE) if root else None
    if not f or not os.path.isfile(f):
        return {}
    text = open(f).read()
    return read_kept(text, f, 1 << read_limits(text, f)[0])


def kept_lights(nums, kept):
    """The lights whose kept colours the palette numbers `nums` show (nengine kept_lights)."""
    return [l for l in LIGHTS if all(nums[s[l]] == e[l] for s, e, _ in kept.values())]


def kept_fault(nums, kept, lines=None, light=None):
    """What is wrong with palette numbers `nums` against `kept` (game_kept), or '': the engine's words
    (palette_kept_fault). `lines` gives each slot's line in the file; `light` asks for that light's."""
    if not kept:
        return ''
    at = lambda s: 'line %d: ' % lines[s] if lines and lines[s] else ''
    order = [r for r in KEPT_ROLES if r in kept]
    moving = lambda r: len(set(kept[r][0].values())) > 1
    for r in order:
        sl, e, n = kept[r]
        s = sl['day']
        if len(set(e.values())) == 1 and not moving(r) and nums[s] != e['day']:
            return '%sslot %d is EGA %d; game.limits keeps slot %d for the boxes\' %s as EGA %d (its line %d)' % (at(s), s, nums[s], s, r, e['day'], n)
    varying = [r for r in order if len(set(kept[r][1].values())) > 1 or moving(r)]
    if light:
        for r in varying:
            sl, e, n = kept[r]
            s = sl[light]
            if nums[s] != e[light]:
                return '%sslot %d is EGA %d; game.limits keeps slot %d for the boxes\' %s as EGA %d at %s (its line %d)' % (at(s), s, nums[s], s, r, e[light], light, n)
        return ''
    if kept_lights(nums, kept):
        return ''

    def said(r):
        sl = kept[r][0]
        if not moving(r):
            return 'slot %d (%s) is EGA %d' % (sl['day'], r, nums[sl['day']])
        slots = list(dict.fromkeys(sl[l] for l in LIGHTS))
        return 'slots %s (%s) are EGA %s' % (', '.join(str(x) for x in slots), r, ', '.join(str(nums[x]) for x in slots))

    def one(r, l):
        sl, e, _ = kept[r]
        return ' %d=%d' % (sl[l], e[l]) if moving(r) else ' %d' % e[l]
    sets = '; '.join(l + ''.join(one(r, l) for r in varying) for l in LIGHTS)
    return "%s%s: game.limits keeps them as one light's set (%s)" % (at(kept[varying[0]][0]['day']), ', '.join(said(r) for r in varying), sets)


LIGHT_SUFFIX = {'day': '', 'sunset': '.sunset', 'night': '.night', 'sunrise': '.sunrise'}
LIGHT_FALLBACK = {'day': 'day', 'sunset': 'day', 'night': 'day', 'sunrise': 'sunset'}


def _slot_counts(path):
    """How many opaque pixels a .sprite or .char paints in each slot, every frame and part counted."""
    L = open(path).read().split('\n')
    pal, clear, counts = {}, {'.'}, [0] * len(SLOTS)
    W = H = None
    h = None
    i = 0
    while i < len(L):
        l, words = L[i], L[i].split()
        i += 1
        if not words:
            continue
        if words[0] == 'size' and len(words) >= 3 and W is None:
            W, H = int(words[1]), int(words[2])
            h = H
        elif words[0] == 'pal':
            if _clear_legend(l):
                clear.add(words[1][0])
                continue
            key, rgb = pal_colour(l)
            pal[key[0]] = rgb
        elif words[0] == 'part':
            kv = dict(x.split('=', 1) for x in words[2:] if '=' in x)
            h = int(kv['size'].split(',')[1]) if 'size' in kv else H
        elif words[0] == 'frame' and len(words) > 1:
            for row in L[i:i + h]:
                for ch in row:
                    if ch in clear or ch not in pal or pal[ch] not in SLOTS:
                        continue
                    counts[SLOTS.index(pal[ch])] += 1
            i += h
    return counts


def _lights_showing(own, painted):
    """The lights a painting for light `own` is shown in, when the lights `painted` have paintings
    (nengine lit_sprite: a missing light borrows, sunrise from sunset, the rest from day)."""
    out = []
    for l in LIGHTS:
        at = l
        while at not in painted and at != 'day':
            at = LIGHT_FALLBACK[at]
        if at == own:
            out.append(l)
    return out


def _at_lights_words(ls):
    """'in every light', or 'by day and at sunrise' (nengine nart at_lights_words)."""
    if list(ls) == list(LIGHTS):
        return 'in every light'
    words = [light_at(l)[1:] for l in LIGHTS if l in ls]
    return words[0] if len(words) == 1 else '%s and %s' % (', '.join(words[:-1]), words[-1])


def kept_paint(path, game=None):
    """A report, never a fault, of the slots a picture paints that its game keeps for the boxes in some
    light, and what each shows in the lights the picture is shown in: a kept colour, which may change
    with the light, or the palette's own where the slot is not kept. The words of `nart palette check
    --kept` (nengine tools/nart/palettes.odin, kept_paint_lines). -> (lines, True)."""
    kept = game_kept(path, game)
    if not kept:
        return ['%s: ok, its game keeps no slots' % path], True
    counts = _slot_counts(path)
    shown = list(LIGHTS)
    if not path.endswith('.char'):
        name, own = os.path.basename(path)[:-len('.sprite')], 'day'
        for l in LIGHTS[1:]:
            if name.endswith(LIGHT_SUFFIX[l]):
                own, name = l, name[:-len(LIGHT_SUFFIX[l])]
        d = os.path.dirname(path) or '.'
        painted = {l for l in LIGHTS if os.path.exists(os.path.join(d, name + LIGHT_SUFFIX[l] + '.sprite'))} | {own}
        shown = _lights_showing(own, painted)
    lines = []
    for slot, n in enumerate(counts):
        if not n:
            continue
        groups, somewhere = [], False  # [(role or None, EGA, [lights])]
        for l in LIGHTS:
            role = next((r for r in KEPT_ROLES if r in kept and kept[r][0][l] == slot), None)
            somewhere = somewhere or role is not None
            if l not in shown:
                continue
            here = (role, kept[role][1][l] if role else 0)
            for g in groups:
                if tuple(g[:2]) == here:
                    g[2].append(l)
                    break
            else:
                groups.append([here[0], here[1], [l]])
        if not somewhere or not groups or (len(groups) == 1 and groups[0][0] is None):
            continue
        said = '; '.join("its palette's own colour %s" % _at_lights_words(g[2]) if g[0] is None
                         else "the %s's EGA %d %s" % (g[0], g[1], _at_lights_words(g[2])) for g in groups)
        # Only what game.limits says: two kept colours in the slot change it for certain (each light's is
        # set into every palette it shows); where the slot is the palette's own, the palette decides.
        colours = {g[1] for g in groups if g[0] is not None}
        if len(colours) > 1:
            tail = 'it changes colour with the light'
        elif any(g[0] is None for g in groups):
            tail = 'kept there only; elsewhere its palette decides'
        else:
            tail = 'the same wherever it is shown'
        lines.append('%s: paints %d px in slot %d: %s: %s' % (path, n, slot, said, tail))
    return lines or ['%s: ok, paints in no kept slot' % path], True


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
    game's slots (`slots`; else its game's, game_slots) once, each 0-63, no colour twice. Comments (#) and blank lines
    are skipped. Raises ValueError, with the file and line, on anything else."""
    size = slots or game_slots(path)
    name, nums, names, lines = None, [None] * size, [''] * size, [0] * size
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
            nums[s], names[s], lines[s] = n, ' '.join(line[3:]), i
        else:
            raise ValueError('%s: line %d: not a palette line: %r' % (path, i, raw))
    missing = [str(s) for s, n in enumerate(nums) if n is None]
    if name is None or missing:
        raise ValueError('%s: %s' % (path, 'no `palette <name>` line' if name is None else 'slot(s) %s missing' % ', '.join(missing)))
    kept = {}
    if not slots:  # one of its game's: held to the game's kept slots, as the engine holds it
        kept = game_kept(path)
        fault = kept_fault(nums, kept, lines)
        if fault:
            raise ValueError('%s: %s' % (path, fault))
    fault = repeat_fault(nums, kept, lines)  # no colour twice, in any palette
    if fault:
        raise ValueError('%s: %s' % (path, fault))
    if kept and name == default_name(path):  # the default is a base: every light's kept slots set in
        fault, light = base_fault(nums, kept, lines, os.path.basename(path))
        if fault:
            raise ValueError('%s: the default under a close-up, a card or a cut shot at %s: %s' % (path, light, fault))
    return name, nums, names


def default_name(path, game=None):
    """The name of the game's default palette (nengine limits_default_name): its `default_palette`, else
    `default`; None with no game.limits."""
    root = game_assets(path, game) if (path or game) else None
    f = os.path.join(root, LIMITS_FILE) if root else None
    if not f or not os.path.isfile(f):
        return None
    return read_limits(open(f).read(), f)[2] or 'default'


def base_fault(nums, kept, lines=None, file='', lights=LIGHTS):
    """A base palette (nengine palette_base_fault): the first light whose kept colours, set in, make
    `nums` show a colour twice -> ("<file>, with <light>'s kept slots set in: <fault>", light); ('', None)."""
    for l in lights:
        q = set_kept(nums, kept, l)
        fault = repeat_fault(q, kept, lines, l)
        if fault:
            return "%s, with %s's kept slots set in: %s" % (file, l, fault), l
    return '', None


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
        # Kept slots: read as the engine reads them, and a palette held to them.
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write(
            'pixel_limit 5\npalette_limit 6\nkept ink 0 0\nkept paper 15 55\n'
            'kept rule 6 day 20 sunset 4 night 1 sunrise 20\n')
        every = lambda v: dict.fromkeys(LIGHTS, v)
        assert game_kept(pal) == {'ink': (every(0), every(0), 3), 'paper': (every(15), every(55), 4),
                                  'rule': (every(6), {'day': 20, 'sunset': 4, 'night': 1, 'sunrise': 20}, 5)}
        try:
            read_palette(pal)
            raise AssertionError('a palette without the kept slots read')
        except ValueError as e:
            assert str(e).endswith("line 17: slot 15 is EGA 63; game.limits keeps slot 15 for the boxes' paper as EGA 55 (its line 4)"), str(e)
        nums = list(CARD[:32])
        nums[15] = 55
        nums[6] = 4
        assert kept_lights(nums, game_kept(pal)) == ['sunset'] and kept_fault(nums, game_kept(pal)) == ''
        assert kept_fault(nums, game_kept(pal), light='night') == "slot 6 is EGA 4; game.limits keeps slot 6 for the boxes' rule as EGA 1 at night (its line 5)"
        nums[6] = 9
        assert kept_fault(nums, game_kept(pal)).startswith("slot 6 (rule) is EGA 9: game.limits keeps them as one light's set (day 20; sunset 4; night 1; sunrise 20)")
        # No colour twice (20 Dec 2026): the engine's words (palette_repeat_fault).
        text = open(pal).read()
        open(pal, 'w').write(text.replace('slot 15 63\n', 'slot 15 55\n').replace('slot 9 57\n', 'slot 9 1\n'))
        try:
            read_palette(pal)
            raise AssertionError('a palette that shows a colour twice read')
        except ValueError as e:
            assert str(e) == pal + ': line 11: slot 9 is EGA 1, as slot 1 is (line 3): a palette shows each colour once', str(e)
        open(pal, 'w').write(text.replace('slot 15 63\n', 'slot 15 55\n').replace('slot 9 57\n', 'slot 9 55\n'))
        try:
            read_palette(pal)
            raise AssertionError('a palette that shows a kept colour twice read')
        except ValueError as e:
            assert str(e) == pal + ": line 11: slot 9 is EGA 55, which game.limits keeps in slot 15 for the boxes' paper (its line 4): a palette shows each colour once", str(e)
        open(pal, 'w').write(text.replace('slot 15 63\n', 'slot 15 55\n'))
        assert read_palette(pal)[1][15] == 55
        open(pal, 'w').write(text)
        k = game_kept(pal)
        night = list(CARD[:32])
        night[15], night[6] = 55, 1
        assert repeat_fault(night, k, light='night') == "slot 1 is EGA 1, which game.limits keeps in slot 6 for the boxes' rule at night (its line 5): a palette shows each colour once"
        night[6] = 20
        assert repeat_fault(night, k) == ''
        night[9] = 20
        assert repeat_fault(night, k) == "slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day and at sunrise (its line 5): a palette shows each colour once"
        assert repeat_fault(night[:9] + [57], k) == '' and repeat_fault([3, 3]) == 'slot 1 is EGA 3, as slot 0 is: a palette shows each colour once'
        # The game's default is a base (fix round 1): clean by day, refused at night (slot 1 blue, night's rule).
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write(
            'pixel_limit 5\npalette_limit 6\ndefault_palette wide\nkept ink 0 0\nkept paper 15 55\n'
            'kept rule 6 day 20 sunset 4 night 1 sunrise 20\n')
        open(pal, 'w').write(text.replace('slot 15 63\n', 'slot 15 55\n'))
        try:
            read_palette(pal)
            raise AssertionError('a default that repeats at sunset read')
        except ValueError as e:
            assert str(e) == pal + ": the default under a close-up, a card or a cut shot at sunset: wide.palette, with sunset's kept slots set in: line 6: slot 4 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 6): a palette shows each colour once", str(e)
        assert base_fault([0, 9, 2, 3, 12, 5, 20, 7], {'rule': (every(6), {'day': 20, 'sunset': 4, 'night': 1, 'sunrise': 20}, 3)}) == ('', None)
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write(
            'pixel_limit 5\npalette_limit 6\nkept ink 0 0\nkept paper 15 55\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n')
        open(pal, 'w').write(text)
        # A kept slot is paint too (nart palette check --kept, the same words): a report, never a fault.
        sp = os.path.join(d, 'assets', 'sprites')
        os.makedirs(sp, exist_ok=True)
        sign = os.path.join(sp, 'sign.sprite')
        write_sprite(sign, 'sign', 2, 1, [['KR']], {'K': SLOTS[0], 'R': SLOTS[6]})
        lines, ok = kept_paint(sign)
        assert ok and lines == [
            sign + ": paints 1 px in slot 0: the ink's EGA 0 in every light: the same wherever it is shown",
            sign + ": paints 1 px in slot 6: the rule's EGA 20 by day and at sunrise; the rule's EGA 4 at sunset; the rule's"
            " EGA 1 at night: it changes colour with the light"], lines
        night = os.path.join(sp, 'sign.night.sprite')
        write_sprite(night, 'sign.night', 1, 1, [['R']], {'R': SLOTS[6]})
        assert kept_paint(night) == ([night + ": paints 1 px in slot 6: the rule's EGA 1 at night: the same wherever it is shown"], True)
        sunset = os.path.join(sp, 'sign.sunset.sprite')
        write_sprite(sunset, 'sign.sunset', 1, 1, [['R']], {'R': SLOTS[6]})
        assert kept_paint(sign)[0][1].endswith("slot 6: the rule's EGA 20 by day: the same wherever it is shown")
        assert kept_paint(sunset)[0][0].endswith("slot 6: the rule's EGA 4 at sunset; the rule's EGA 20 at sunrise: it changes colour with the light"), kept_paint(sunset)
        teller = os.path.join(d, 'assets', 'characters', 'teller.char')
        os.makedirs(os.path.dirname(teller), exist_ok=True)
        write_char(teller, 'teller', 1, 1, {'stand': ['R']}, {'R': SLOTS[6]})
        assert kept_paint(teller) == ([teller + ": paints 1 px in slot 6: the rule's EGA 20 by day and at sunrise; the rule's"
                                       " EGA 4 at sunset; the rule's EGA 1 at night: it changes colour with the light"], True)
        plain = os.path.join(sp, 'plain.sprite')
        write_sprite(plain, 'plain', 1, 1, [['B']], {'B': SLOTS[1]})
        assert kept_paint(plain) == ([plain + ': ok, paints in no kept slot'], True)
        # Kept slots that move with the light: read, set in, checked and reported as the engine does.
        moving = ('pixel_limit 5\npalette_limit 6\nkept ink 0 0\nkept quiet 8 56\nkept paper 10 55\n'
                  'kept rule day 6 20 sunset 4 4 night 1 1 sunrise 6 20\n'
                  'kept caption day 14 62 sunset 14 46 night 11 59 sunrise 14 62\n')
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write(moving)
        k = game_kept(pal)
        assert k['rule'] == ({'day': 6, 'sunset': 4, 'night': 1, 'sunrise': 6}, {'day': 20, 'sunset': 4, 'night': 1, 'sunrise': 20}, 6)
        assert kept_moves(k) and not kept_moves({'ink': (every(0), every(0), 1)})
        dflt = list(CARD[:16])
        dflt[10] = 55
        assert kept_lights(dflt, k) == ['day', 'night', 'sunrise']
        assert set_kept(dflt, k, 'sunset')[4] == 4 and set_kept(dflt, k, 'sunset')[14] == 46 and set_kept(dflt, k, 'sunset')[6] == 20
        assert kept_fault(dflt, k, light='sunset') == "slot 14 is EGA 62; game.limits keeps slot 14 for the boxes' caption as EGA 46 at sunset (its line 7)"
        q = list(dflt)
        q[6], q[1] = 28, 9
        assert kept_fault(q, k) == ("slots 6, 4, 1 (rule) are EGA 28, 4, 9, slots 14, 11 (caption) are EGA 62, 59: game.limits keeps them"
                                    " as one light's set (day 6=20 14=62; sunset 4=4 14=46; night 1=1 11=59; sunrise 6=20 14=62)"), kept_fault(q, k)
        assert base_fault(dflt, k) == ('', None)
        q = list(dflt)
        q[9] = 46
        assert base_fault(q, k, file='default.palette') == ("default.palette, with sunset's kept slots set in: slot 9 is EGA 46, which"
                                                           " game.limits keeps in slot 14 for the boxes' caption at sunset (its line 7): a palette shows each colour once", 'sunset')
        q = list(dflt)
        q[9] = 20
        assert repeat_fault(q, k) == "slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day and at sunrise (its line 6): a palette shows each colour once"
        q = list(dflt)
        q[4], q[9] = 9, 9
        assert repeat_fault(q, k) == 'slot 9 is EGA 9, as slot 4 is: a palette shows each colour once'
        assert repeat_fault(q, k, light='sunset') == "slot 9 is EGA 9, which game.limits keeps in slot 4 for the boxes' rule at sunset (its line 6): a palette shows each colour once"
        fair = os.path.join(d, 'assets', 'characters', 'fair.char')
        write_char(fair, 'fair', 1, 1, {'stand': ['Y']}, {'Y': SLOTS[14]})
        assert kept_paint(fair) == ([fair + ": paints 1 px in slot 14: the caption's EGA 62 by day and at sunrise; the caption's EGA 46"
                                     " at sunset; its palette's own colour at night: it changes colour with the light"], True)
        air = os.path.join(d, 'assets', 'characters', 'air.char')
        write_char(air, 'air', 1, 1, {'stand': ['R']}, {'R': SLOTS[4]})
        assert kept_paint(air) == ([air + ": paints 1 px in slot 4: its palette's own colour by day, at night and at sunrise; the"
                                    " rule's EGA 4 at sunset: kept there only; elsewhere its palette decides"], True), kept_paint(air)
        open(os.path.join(d, 'assets', LIMITS_FILE), 'w').write(
            'pixel_limit 5\npalette_limit 6\nkept ink 0 0\nkept paper 15 55\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n')
        for text, want in [('kept ink 0 0\nkept ink 1 0', 'line 2: kept ink again (first on line 1)'),
                           ('kept ink 0 0\nkept paper 0 55', 'line 2: kept paper 0: slot 0 is kept already (line 1)'),
                           ('kept face 3 60', 'line 1: kept face: not a role (ink, paper, quiet, rule, caption)'),
                           ('kept rule 6 day 20 dusk 4 night 1 sunrise 20', 'line 1: kept rule: "dusk" is not a light'),
                           ('kept paper 20 55', "line 1: kept paper 20: slot 20 is past this game's 16 (0-15)"),
                           ('kept paper 15 64', 'line 1: kept paper: "64" is not an EGA colour (0-63)'),
                           ('kept rule 6 day 20 sunset 4 night 1 sunrise 20\nkept caption 14 1',
                            "line 2: kept caption 14: EGA 1 at night is the rule's too (line 1): a palette shows each colour once"),
                           ('kept ink 0 0\nkept paper 15 0', "line 2: kept paper 15: EGA 0 is the ink's too (line 1): a palette shows each colour once"),
                           ('kept ink 0 0\nkept rule day 6 20 sunset 4 4 night 0 1 sunrise 6 20', 'line 2: kept rule: slot 0 at night is kept already (line 1)'),
                           ('kept rule day 6 20 sunset 16 4 night 1 1 sunrise 6 20', "line 1: kept rule 16: slot 16 at sunset is past this game's 16 (0-15)"),
                           ('kept rule day 6 20 sunset 4 4 night 1 1', 'line 1: a kept line is'),
                           ('kept rule day 6 20 sunset 4 4 night 1 1 day 6 20', 'line 1: kept rule: day twice')]:
            try:
                read_kept(text, slots=16)
                raise AssertionError(text)
            except ValueError as e:
                assert want in str(e), (text, str(e))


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
