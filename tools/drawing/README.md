# Drawing helpers for agents

Small, universal Python scripts that help an artist (human or agent) draw and judge pixel figures for
nengine games. Each one is proven on real work before it is added here, does one job, names no game,
person or place, and comes with an example picture of what it typically gives.

They are aids, not painters: they measure, guide, compare and check. The picture itself is still drawn
by hand, pixel by pixel, in the asset file (`.char`, `.sprite`).

Python 3 standard library only. Writing PNG files needs ImageMagick (`magick` on the PATH). Run any
script with `--help` for its full usage. Every script finds `lib/` from its own location, so it can be
run from anywhere.

## The scripts

| Folder | Script | What it gives you | Example |
| --- | --- | --- | --- |
| `figures/` | `human_proportions_guide.py` | Where an adult's joints, widths and depths fall on a standing figure of a given height, head count, sex and build, from measured body data (ANSUR II). Prints every row; draws a labelled guide mannequin **front and side** (upright: head balanced over the neck on one plumb line; chest, waist, seat and foot depths); for women the **bust** in profile and front by the approved rule (`--bust none/small/base/mid`); can write both views as a `.char` (parts `front`, `right`) or text grid to draw over. | `examples/human_proportions_f82.png` (woman, front and side), `..._m96_slim.png`, `..._m88_heavy.png` |
| `figures/` | `face_proportions_guide.py` | A blank **mannequin head** for a portrait, front and profile, with no features: the construction lines (thirds, eye line, the five eye widths, pupils, nose base, mouth corners, ears from brow to nose base, profile depth, the neck joined into the shoulders) drawn over it in the PNG; the `.char`/`.txt` hold the blank head to draw over. `--third` sets the size (10-13 px for a 60x72 portrait). | `examples/face_proportions_t11.png` |
| `review/` | `compare_sheet.py` | A labelled side-by-side sheet of figures or portraits at several scales on a chosen ground. Put new work beside the approved references and the file it replaces, at 1x and enlarged. | `examples/compare_sheet.png` |
| `review/` | `lines_away.py` | Is a figure designed and lit, or only outlined? Prints symmetry and each colour's share and line share; draws each figure beside itself with its 1 px lines removed. | `examples/lines_away.png` (an outlined figure becomes a slab; a planed one keeps its light) |
| `checks/` | `outline_spikes.py` | Lists and marks spikes, 1-row bumps, 1 px notches and stray specks on a mass's outline (hair above all). Lists only; judge each by eye. | `examples/outline_spikes.png` |
| `checks/` | `outer_rim.py` | Gives a black mass a 1 px dark grey rim on its outer edge, inside boxes you name, so black clothes hold on a black room. | `examples/outer_rim.png` (before and after, on black) |
| `lib/` | `charfile.py` | Reads and writes `.char` files and text grids, renders them to PNG; the bEGA palette and the usual grounds. | |
| `lib/` | `headshape.py` | The mannequin head's landmark rows and outline, front and profile, for any head height (used by both figure guides). | |

`examples/make_examples.py` rebuilds every example picture from neutral mannequins and doubles as a
smoke test: run it after changing any script.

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
