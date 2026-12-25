#!/usr/bin/env node
/* figure_3d_guide: a rough 3D dummy of a posed figure, lit, from the front, right, left and back, and its bare black
outline as whole art pixels. For side views, a stoop, a twist, a stride: whatever is hard to keep true from four sides.

    node figure_3d_guide.js <model.json> --out dummy.png [--rows rows.txt] [--scale 5] [--views front,right] [--light left]

The model file (examples/dummy_stand.json is one to copy):
  "size":   [columns, rows] of the figure's cell, the same as its .char part
  "groups": optional; parts turned as one, such as a head: { "head": { "at": [x, row, z], "turn": 20, "tilt": 4, "nod": 2 } }
            in degrees: turn the face and tilt the crown toward the front view's right, nod the chin down; "move": [x, row, z]
  "tones":  optional; extra tones, four RGB steps from shade to light (built in: skin hair cloth light dark prop)
  "parts":  { name: { "tone": ..., "group": ..., one of
                "loft": [[row, x left, x right, z back, z front], ...]   (with "n": 2 an ellipse, 8 nearly a box)
                "limb": [[x, row, z, radius], ...]                       (joints of an arm, a leg, a strap; 0 ends in a point)
                "ball": [x, row, z, half width, half height, half depth] } }
  x is a column of the front view, z a column of the right view (the figure's front is large z), one unit one art pixel.
  "_" beside any name is a note. A part thinner than a pixel shows only where it half covers one.
--rows writes each view's first and last column on every row, of the pixels at least half covered: what to hold the drawing to.
An edge that half covers its column can move by one with another --scale.

How to use it: take widths and depths from human_proportions_guide.py, correct the dummy until the black outline alone says
who it is and what they are doing, then draw the figure by hand over it. No pixel of a figure comes from the render.

Proven on: a side view picked blind over one drawn without it, then the side views and walks of a cast of twenty.
Not for: lamplight. In a blind choice the picture lit without a 3D guide won. The light here only shows which way planes face.
Limits: the camera is level, with no perspective; cloth has no folds; the four tones are nobody's palette.
Needs node (standard library only) and ImageMagick. */
const S = require('../lib/solid.js'), fs = require('fs');
const VIEWS = ['front', 'right', 'left', 'back'], GAME = 3;
function main() {
  const a = S.args(process.argv.slice(2), ['out', 'rows', 'scale', 'views', 'light']);
  if (a.help || a._.length !== 1 || !a.out) { console.log(fs.readFileSync(__filename, 'utf8').split('*/')[0].split('/* ')[1]); process.exit(a.help ? 0 : 2); }
  const M = S.readJson(a._[0]);
  S.known(a._[0], M, ['size', 'groups', 'tones', 'parts']);
  S.need(Array.isArray(M.size) && M.size.length === 2, `${a._[0]}: needs "size": [columns, rows]`);
  const [w, h] = M.size, scale = Number(a.scale || 5), side = a.light === 'left' ? -1 : 1;
  if (a.light && !['left', 'right'].includes(a.light)) throw new Error('--light left or right');
  if (!Number.isInteger(scale) || scale < GAME) throw new Error(`--scale is a whole number, ${GAME} or more`);
  const views = a.views ? a.views.split(',') : VIEWS, R = 2 * Math.max(w, h);
  const cams = {
    front: (c, r) => [[c, r, R], [0, 0, -1]], back: (c, r) => [[w - c, r, -R], [0, 0, 1]],
    right: (c, r) => [[-R, r, c], [1, 0, 0]], left: (c, r) => [[R, r, w - c], [-1, 0, 0]],
  };
  // high, from one side of the PICTURE in every view, a little toward us
  const lights = { front: [.6 * side, -.65, .5], back: [-.6 * side, -.65, -.5], right: [-.5, -.65, .6 * side], left: [.5, -.65, -.6 * side] };
  const solids = S.parts(M.parts, M.groups), big = [], small = [], rows = [];
  for (const v of views) {
    if (!cams[v]) throw new Error(`no view "${v}" (${VIEWS.join(' ')})`);
    const p = S.render({ w, h, scale, cam: cams[v], light: lights[v], solids, far: 2 * R, tones: M.tones });
    big.push({ w: p.w, h: p.h, b: p.lit }); rows.push(p.rows);
    S.need(p.rows.some(Boolean), `${v}: no part falls inside the ${w}x${h} cell`);
    const b = Buffer.alloc(w * GAME * h * GAME * 3);                                // the outline as whole art pixels, at 3x
    for (let j = 0; j < h * GAME; j++) for (let i = 0; i < w * GAME; i++) {
      if (!p.on[Math.floor(j / GAME)][Math.floor(i / GAME)]) S.GROUND.forEach((v, k) => { b[(j * w * GAME + i) * 3 + k] = v; });
    }
    small.push({ w: w * GAME, h: h * GAME, b });
  }
  S.writePng(a.out, S.beside([...big, ...small]));
  if (a.rows) fs.writeFileSync(a.rows, 'row  ' + views.map(v => v.padEnd(14)).join('').trimEnd() + '\n' + Array.from({ length: h }, (_, r) =>
    (String(r).padEnd(5) + rows.map(v => (v[r] ? `${v[r][0]}-${v[r][1]} (${v[r][1] - v[r][0] + 1})` : '-').padEnd(14)).join('')).trimEnd()).join('\n') + '\n');
  console.log(`wrote ${a.out}${a.rows ? ' and ' + a.rows : ''}`);
}
try { main(); } catch (e) { console.error('figure_3d_guide: ' + e.message); process.exit(1); }
