"""make_examples: build neutral test figures from the proportions guide and run every drawing tool on
them, writing the example pictures beside this file. Doubles as a smoke test: it fails if a tool fails.

    python3 make_examples.py        # from anywhere; writes into this folder

The fixtures are plain mannequins (no game art: nengine is public). Each picture shows what the tool
typically gives.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(TOOLS, 'lib'))
import charfile  # noqa: E402


def run(*args):
    print('$', ' '.join(os.path.relpath(a, TOOLS) if os.path.isabs(a) else a for a in args))
    subprocess.run([sys.executable, '-B'] + list(args), check=True, cwd=HERE)


def node(*args):
    print('$ node', ' '.join(os.path.relpath(a, TOOLS) if os.path.isabs(a) else a for a in args))
    subprocess.run(['node'] + list(args), check=True, cwd=HERE, stdout=subprocess.DEVNULL)


def tool(*p):
    return os.path.join(TOOLS, *p)


def main():
    # 0. the library's own checks: legends read as the engine reads them, grounds, sprites
    charfile._check_pal_colour()
    charfile._check_grounds_and_sprites()
    charfile._check_limits()

    # 1. proportions guides (three builds)
    run(tool('figures', 'human_proportions_guide.py'), '--height', '82', '--heads', '5.5', '--sex', 'f',
        '--out', 'human_proportions_f82.png', '--char', 'mannequin_f82.char', '--txt', 'mannequin_f82.txt')
    run(tool('figures', 'human_proportions_guide.py'), '--height', '96', '--heads', '6.0', '--sex', 'm',
        '--build', 'slim', '--out', 'human_proportions_m96_slim.png', '--char', 'mannequin_m96.char')
    run(tool('figures', 'human_proportions_guide.py'), '--height', '88', '--heads', '5.5', '--sex', 'm',
        '--girth', '1.3', '--out', 'human_proportions_m88_heavy.png', '--char', 'mannequin_m88.char')

    # 1b. the face guide: a blank mannequin head, front and profile, with its lines
    run(tool('figures', 'face_proportions_guide.py'), '--third', '11', '--out', 'face_proportions_t11.png',
        '--char', 'face_mannequin_t11.char')

    # 1c. the 3D guides (node): a posed dummy from four sides, and a head turned
    node(tool('figures', 'figure_3d_guide.js'), 'dummy_stand.json', '--out', 'figure_3d_stand.png', '--scale', '4')
    node(tool('figures', 'head_3d_guide.js'), '--turn', '22', '--tilt', '3', '--nod', '2', '--out', 'head_3d_t22.png',
         '--scale', '4')

    # 2. a compare sheet of the three, and the woman's side view
    run(tool('review', 'compare_sheet.py'), '--out', 'compare_sheet.png', '--scales', '3,1',
        '--title', 'compare_sheet: three guide mannequins, 3x and 1x',
        'mannequin_f82.char:front=woman 82 px', 'mannequin_m96.char:front=slim man 96 px',
        'mannequin_m88.char:front=heavy man 88 px', 'mannequin_f82.char:right=woman, side')

    # 3. lines_away: an outlined mannequin against a planed one
    base = charfile.read_char(os.path.join(HERE, 'mannequin_f82.char')).parts['front'][2]
    h, w = len(base), len(base[0])
    body = lambda x, y: 0 <= x < w and 0 <= y < h and base[y][x] != '.'
    outl, plan = [], []
    for y in range(h):
        ro, rp = [], []
        xs = [x for x in range(w) if body(x, y)]
        for x in range(w):
            if not body(x, y):
                ro.append('.'); rp.append('.'); continue
            edge = not all(body(x + dx, y + dy) for dx, dy in ((0, -1), (0, 1), (-1, 0), (1, 0)))
            ro.append('#' if edge or x == w // 2 else 'o')            # one blue, drawn with lines
            mid = (min(xs) + max(xs)) / 2 if xs else x
            rp.append('$' if x > mid + 1 else ('#' if x < mid - 3 else 'o'))  # lit side, local, shade
        outl.append(''.join(ro)); plan.append(''.join(rp))
    charfile.write_char(os.path.join(HERE, 'fixture_lines.char'), 'fixture', w, h,
                        {'outlined': outl, 'planed': plan})
    run(tool('review', 'lines_away.py'), 'fixture_lines.char:outlined', 'fixture_lines.char:planed',
        '--png', 'lines_away.png')

    # 4. outline_spikes: a hair cap with a spike, a bump, a notch and a speck
    hair = [list(r) for r in base]
    cx = w // 2
    for y in range(2, 9):
        for x in range(cx - 5, cx + 5):
            hair[y][x] = '#'
    hair[1][cx] = '#'                       # spike on top
    hair[5][cx - 6] = '#'                   # bump on the left profile
    hair[3][cx + 2] = '.'                   # notch / hole
    hair[11][cx + 7] = '#'                  # speck
    hair = [''.join(r) for r in hair]
    charfile.write_char(os.path.join(HERE, 'fixture_hair.char'), 'fixture', w, h, {'front': hair})
    run(tool('checks', 'outline_spikes.py'), 'fixture_hair.char:front', '--keys', '#',
        '--box', '0,0,%d,14' % (w - 1), '--png', 'outline_spikes.png')

    # 5. outer_rim: the mannequin in black on a black ground, before and after
    black = [''.join('#' if c != '.' else '.' for c in r) for r in base]
    charfile.write_char(os.path.join(HERE, 'fixture_black.char'), 'fixture', w, h, {'front': black})
    run(tool('checks', 'outer_rim.py'), 'fixture_black.char:front', '--box', '0,17,%d,%d' % (w - 1, h - 1),
        '--out', 'fixture_black_rimmed.txt')
    rimmed = charfile.read_grid_txt(os.path.join(HERE, 'fixture_black_rimmed.txt'))
    charfile.render_png(black, charfile.BEGA, os.path.join(HERE, '_a.png'), 'black', 3)
    charfile.render_png(rimmed, charfile.BEGA, os.path.join(HERE, '_b.png'), 'black', 3)
    charfile.magick([os.path.join(HERE, '_a.png'), os.path.join(HERE, '_b.png'), '-bordercolor', '#303030',
                     '-border', '4', '+append', os.path.join(HERE, 'outer_rim.png')])
    for f in ('_a.png', '_b.png'):
        os.remove(os.path.join(HERE, f))

    # 6. a palette: the same mannequins through a night palette, where light grey shows as the card's
    # dark grey, dark grey as a deep blue and white as light grey; the yellow ground (a slot) follows
    # it. The rim the same black figure takes under it is the slot that now shows dark grey.
    night = ['# nengine palette', '# a night for the examples: the greys stepped down, white to grey',
             'palette example_night']
    for s, n in enumerate(charfile.DEFAULT_PALETTE):
        n = {7: 56, 8: 8, 15: 7}.get(s, n)
        night.append('slot %d %d' % (s, n))
    open(os.path.join(HERE, 'example_night.palette'), 'w').write('\n'.join(night) + '\n')
    run(tool('review', 'compare_sheet.py'), '--out', 'compare_sheet_palette.png', '--scales', '3',
        '--ground', 'yellow', '--title', 'compare_sheet: as stored, then --palette example_night.palette',
        'mannequin_f82.char:front=as stored', 'mannequin_m96.char:front=as stored')
    run(tool('review', 'compare_sheet.py'), '--out', '_n.png', '--scales', '3', '--ground', 'yellow',
        '--palette', 'example_night.palette', '--title', ' ',
        'mannequin_f82.char:front=example_night', 'mannequin_m96.char:front=example_night')
    charfile.magick([os.path.join(HERE, 'compare_sheet_palette.png'), os.path.join(HERE, '_n.png'),
                     '-background', '#222', '+append', os.path.join(HERE, 'compare_sheet_palette.png')])
    os.remove(os.path.join(HERE, '_n.png'))
    run(tool('checks', 'outer_rim.py'), 'fixture_black.char:front', '--box', '0,17,%d,%d' % (w - 1, h - 1),
        '--palette', 'example_night.palette', '--check')

    # 7. a sprite: the helpers read a .sprite (slot legends), frame 0 or frame N. A two-frame fixture,
    # the mannequin and its black twin, written with write_sprite and read back by compare_sheet.
    charfile.write_sprite(os.path.join(HERE, 'fixture_sprite.sprite'), 'fixture', w, h, [base, black])
    run(tool('review', 'compare_sheet.py'), '--out', 'compare_sheet_sprite.png', '--scales', '2',
        '--ground', 'sand', '--title', 'a .sprite, two frames',
        'fixture_sprite.sprite=frame 0', 'fixture_sprite.sprite:1=frame 1')
    print('examples done')


if __name__ == '__main__':
    main()
