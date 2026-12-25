# Drawing helpers for agents

Small, universal scripts (Python, two in JavaScript) that help an artist (human or agent) draw and judge pixel figures for
nengine games. Each one is proven on real work before it is added here, does one job, names no game,
person or place, and comes with an example picture of what it typically gives.

They are aids, not painters: they measure, guide, compare and check. The picture itself is still drawn
by hand, pixel by pixel, in the asset file (`.char`, `.sprite`).

Python 3 standard library only, but for the two 3D guides, which need `node` (no packages). Writing PNG
files needs ImageMagick (`magick` on the PATH). Run any script with `--help` for its full usage. Every
script finds `lib/` from its own location, so it can be run from anywhere.

## The scripts

| Folder | Script | What it gives you | Example |
| --- | --- | --- | --- |
| `figures/` | `human_proportions_guide.py` | Where an adult's joints, widths and depths fall on a standing figure of a given height, head count, sex and build, from measured body data (ANSUR II). Prints every row; draws a labelled guide mannequin **front and side** (upright: head balanced over the neck on one plumb line; chest, waist, seat and foot depths); for women the **bust** in profile and front by the approved rule (`--bust none/small/base/mid`); can write both views as a `.char` (parts `front`, `right`) or text grid to draw over. | `examples/human_proportions_f82.png` (woman, front and side), `..._m96_slim.png`, `..._m88_heavy.png` |
| `figures/` | `face_proportions_guide.py` | A blank **mannequin head** for a portrait, front and profile, with no features: the construction lines (thirds, eye line, the five eye widths, pupils, nose base, mouth corners, ears from brow to nose base, profile depth, the neck joined into the shoulders) drawn over it in the PNG; the `.char`/`.txt` hold the blank head to draw over. `--third` sets the size (10-13 px for a 60x72 portrait). | `examples/face_proportions_t11.png` |
| `figures/` | `figure_3d_guide.js` | A rough **3D dummy** of a posed figure from a small model file, lit, from the front, right, left and back, with its bare black outline as whole art pixels; `--rows` lists each view's first and last column on every row. For side views, a stoop, a twist or a stride, which are hard to keep true from four sides. Correct the dummy until the outline alone says who it is, then draw by hand over it. **Not for lamplight:** there the pictures made without it won. | `examples/figure_3d_stand.png` (from `examples/dummy_stand.json`, the model file to copy) |
| `figures/` | `head_3d_guide.js` | A rough **3D head** for a portrait at any turn, tilt and nod, lit from either side, and the column and row every landmark falls on (eyes, brows, nose, mouth, chin, ears). `--parts` adds hair or a hat. For a head not square to us, so the skull, ears and jaw turn with the features. | `examples/head_3d_t22.png` |
| `review/` | `compare_sheet.py` | A labelled side-by-side sheet of figures or portraits at several scales on a chosen ground. Put new work beside the approved references and the file it replaces, at 1x and enlarged. With `--palette`, through a room's palette, and so are the grounds that are slots. | `examples/compare_sheet.png`, `examples/compare_sheet_palette.png` (as stored, then through `example_night.palette`) |
| `review/` | `lines_away.py` | Is a figure designed and lit, or only outlined? Prints symmetry and each colour's share and line share; draws each figure beside itself with its 1 px lines removed. | `examples/lines_away.png` (an outlined figure becomes a slab; a planed one keeps its light) |
| `checks/` | `outline_spikes.py` | Lists and marks spikes, 1-row bumps, 1 px notches and stray specks on a mass's outline (hair above all). Lists only; judge each by eye. | `examples/outline_spikes.png` |
| `checks/` | `outer_rim.py` | Gives a black mass a 1 px rim one neutral step lighter (dark grey, under the card's own sixteen) on its outer edge, inside boxes you name, so black clothes hold on a black room. With `--palette` the rim is the room's slot nearest that step; give `--palette` once for each room the figure is seen in, and it fails when the rim is not lighter in one. | `examples/outer_rim.png` (before and after, on black) |
| `lib/` | `charfile.py` | Reads and writes `.char` and `.sprite` files (new ones with slot legends, `pal X 6`) and text grids, renders them to PNG; the slots, a game's limits and `.palette` files, the usual grounds. A grid spec is `file.char:part`, `file.sprite` or `file.sprite:N` (frame N), or a text grid; any other nengine file is refused. | `examples/compare_sheet_sprite.png` (a two-frame `.sprite`, written with `write_sprite`, frames 0 and 1) |
| `lib/` | `headshape.py` | The mannequin head's landmark rows and outline, front and profile, for any head height (used by both figure guides). | |
| `lib/` | `solid.js` | The solids (cross-sections joined up a body, limbs, eggs), the turning and the renderer of the two 3D guides. | |

`examples/make_examples.py` rebuilds every example picture from neutral mannequins and doubles as a
smoke test: run it after changing any script.

## Palettes

A picture stores **slots**, each held as its key in `charfile.SLOTS` (slots 0-15 the sixteen colours, 16-63
the rest of the card nudged off the EGA grid), and the screen's palette says what each slot shows
(nengine's README, "Palettes"). How many slots a game has is its `assets/game.limits` (`pixel_limit` 4, 5
or 6: 16, 32 or 64); `charfile.game_limits` reads it, and a `.palette` is read at its game's size. So
nothing here assumes the slots look as stored: every script takes `--palette <file.palette>` (a room's
palette, from the game's `assets/palettes/`) and shows the slots through it. Without it a helper knows no
game and shows every slot in the card's own colour, which for slots 0-15 is how they are stored, so every
picture above is unchanged. `charfile.LEGEND` keys all 64 slots as nart does (`F` is slot 16, `K` slot 20),
and `write_sprite` and `write_char` refuse a slot past its game's. A picture written outside its game (in
scratch) names the game with `game=<folder>` (its folder or its `assets`, as nart's `--game`); the
`game_*` helpers take it too.

`--palette` takes a file's **path** (`--palette <game>/assets/palettes/dusk.palette`), where nart's
`--seen` takes a palette's **name** or a room and a light. To find which palette a room shows in a light,
`nart palette sheet <room>` prints each row's (a room is named by its `.scene` file).

- `outer_rim.py` takes the rim as a step in value, not as dark grey: under a night palette where light
  grey shows as dark grey, that is the slot it takes (`--check` prints which).
- `compare_sheet.py` draws each figure through the palette, and the grounds that are slots on the screen
  follow it: `yellow` (the speech box's) and `black` are the slots the palette's slot names call so
  (`charfile.ground_slot`; under the card's names slots 14 and 0), and `slot:N` is slot N, any
  of the palette's (without `--palette`, any of the card's 64).
  `green`, `sand` and `grey` are judging grounds and stay fixed.
- `lines_away.py` prints each colour as the palette shows it.
- The figure guides render their grey mannequins through it.
- `charfile.read_palette` reads a `.palette` as the engine does (every slot once, 0-63), and `write_char`
  and `write_sprite` write slot legends. `read_sprite` reads slot and RGBA legends alike.

## Adding a script

A script belongs here only when it is:

1. **Universal:** it can be described without naming a game, a person, a place or a picture.
2. **Proven:** its output was confirmed on real work (art that was approved, a check that caught real
   faults, a guide whose numbers match approved figures).
3. **Honest about its numbers:** every constant comes from a measurement or a cited source, written in
   the script's docstring. No guessed constants.

Put it in the folder for its job (`figures/`, `review/`, `checks/`, and new folders as needed, e.g.
`perspective/`, `light/`), give it a docstring with its usage, what it is proven on and its limits, add
an example to `make_examples.py`, a row to the table above, and its picture to `examples/`.
Proven mechanisms the engine itself needs (rendering, the walk check) are ported into the Odin tools
(`nart`, `tools/pixel`) instead.
