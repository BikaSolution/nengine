#!/usr/bin/env node
/* head_3d_guide: a rough 3D head for a portrait, turned, tilted and lit, with the column and row each landmark falls on.
For a head that is not square to us: skull, ears, jaw and neck turn with the features, so the face doesn't go lopsided.

    node head_3d_guide.js --out head.png [--turn 20] [--tilt 4] [--nod 2] [--third 11] [--cell 60x72] [--at 30,28]
                          [--light left] [--marks marks.txt] [--parts extra.json] [--scale 5]

  --turn   degrees, the face toward the picture's right (under 0: left)
  --tilt   degrees, the crown toward the picture's right      --nod  degrees, the chin down
  --third  a third of the face in px: hairline to brow, brow to nose base, nose base to chin (as face_proportions_guide.py)
  --at     the column and row of the skull's middle at eye height
  --marks  writes the landmarks (they are always printed); left and right are the picture's; (hidden): the head itself covers it
  --parts  hair, a hat, an ear ring: { "parts": { name: { "tone": "hair", "ball": [...] } } }, figure_3d_guide.js's loft, limb
           and ball, in head units: the eyes' line is row 0, the head's middle column 0, forward large z, a third 11 units

How to use it: try three angles, choose one, hang the eyes, nose, mouth and chin on the printed landmarks, and draw by hand.
No pixel of a portrait comes from the render. Then look at the portrait in a mirror.

Proven on: the turned portraits of nineteen people, three angles tried for most.
The head is lib/headshape.py's, where the sources are: equal thirds, 2.7 thirds wide, five eye widths across, ears from brow to
nose base; only its eyes sit a fifth of a third lower under the brow. The solids' own sizes are set to fit that, not measured.
It is nobody: lids, lips, nose and jaw are the person's own. Needs node and ImageMagick. */
const S = require('../lib/solid.js'), fs = require('fs');
const smin = (a, b, k) => { const h = Math.max(k - Math.abs(a - b), 0) / k; return Math.min(a, b) - h * h * k / 4; };
const smax = (a, b, k) => -smin(-a, -b, k);
const egg = (x, y, z, r) => S.ball([x, y, z, ...r]), cap = (a, b, ra, rb) => S.limb([[...a, ra], [...b, rb]]);
const cranium = egg(0, -5, -3, [14.6, 16, 18]), mask = egg(0, 4, 3, [12, 11, 11.5]), jaw = cap([8.8, 7, 0], [2.2, 15.4, 9.8], 3.4, 2.3);
const chin = egg(0, 15.6, 10.8, [3.4, 2.4, 2.4]), cheek = egg(8.6, 4.4, 9.4, [3.6, 2.6, 2.6]), socket = egg(6.6, .2, 17.2, [4.4, 2.7, 4]);
const eye = egg(6.5, .4, 11.2, [2.9, 2.4, 2.4]), nose = cap([0, -3, 14.4], [0, 5.2, 17.4], .9, 1.5), wing = egg(1.7, 6, 15.4, [1.3, 1.1, 1.6]);
const lipTop = egg(0, 10, 13.9, [3.9, .9, 1.5]), lipLow = egg(0, 11.8, 13.7, [3.1, 1.1, 1.5]), lobe = egg(14.2, 2.4, -1.4, [1.4, 4.4, 2.6]);
function face(x, y, z) {
  const m = Math.abs(x);
  let d = smin(cranium(x, y, z), mask(x, y, z), 7);
  d = smin(d, jaw(m, y, z), 6); d = smin(d, chin(x, y, z), 3); d = smin(d, cheek(m, y, z), 4);
  d = smax(d, -socket(m, y, z), 2.6); d = smin(d, eye(m, y, z), .8);
  d = smin(d, nose(x, y, z), 1.8); d = smin(d, wing(m, y, z), 1);
  return smin(smin(d, lipTop(x, y, z), 1), lipLow(x, y, z), .7);
}
const MARKS = {
  crown: [0, -21, -4], hairline: [0, -15, 11.6], brow_middle: [0, -4, 15], brow_left_out: [-10.6, -4.6, 9], brow_left_in: [-3, -4.4, 14.6],
  brow_right_in: [3, -4.4, 14.6], brow_right_out: [10.6, -4.6, 9], eye_left_out: [-9.6, .4, 11], pupil_left: [-6.5, .4, 13.6],
  eye_left_in: [-3.6, .4, 12.4], eye_right_in: [3.6, .4, 12.4], pupil_right: [6.5, .4, 13.6], eye_right_out: [9.6, .4, 11],
  nose_tip: [0, 5.6, 19], nose_base: [0, 7, 15.4], wing_left: [-2.8, 6.2, 15.6], wing_right: [2.8, 6.2, 15.6],
  mouth_left: [-4.4, 11, 13], mouth_middle: [0, 11, 15.2], mouth_right: [4.4, 11, 13], chin: [0, 18, 12],
  jaw_left: [-11.6, 9, 0], jaw_right: [11.6, 9, 0], ear_left: [-15, 2.4, -1.4], ear_right: [15, 2.4, -1.4],
};
function pair(s, sep, n) { const v = s.split(sep).map(Number); if (v.length !== n || !v.every(Number.isFinite)) throw new Error(`"${s}" is not ${n} numbers`); return v; }
function main() {
  const a = S.args(process.argv.slice(2), ['out', 'turn', 'tilt', 'nod', 'third', 'cell', 'at', 'light', 'marks', 'parts', 'scale']);
  if (a.help || !a.out) { console.log(fs.readFileSync(__filename, 'utf8').split('*/')[0].split('/* ')[1]); process.exit(a.help ? 0 : 2); }
  S.need(!a._.length, `unknown word "${a._[0]}"`);
  const [w, h] = pair(a.cell || '60x72', 'x', 2), at = pair(a.at || '30,28', ',', 2), k = Number(a.third || 11) / 11, scale = Number(a.scale || 5);
  const g = { turn: Number(a.turn || 0), tilt: Number(a.tilt || 0), nod: Number(a.nod || 0) }, side = a.light === 'left' ? -1 : 1;
  if (a.light && !['left', 'right'].includes(a.light)) throw new Error('--light left or right');
  if (![g.turn, g.tilt, g.nod, k].every(Number.isFinite) || k <= 0) throw new Error('--turn, --tilt, --nod and --third are numbers, --third over 0');
  if (!Number.isInteger(scale) || scale < 1) throw new Error('--scale is a whole number, 1 or more');
  const X = a.parts ? S.readJson(a.parts) : {};
  if (a.parts) S.known(a.parts, X, ['size', 'groups', 'tones', 'parts']);
  const onHead = d => S.turned(d, g), solids = [
    { name: 'face', tone: 'skin', d: onHead(face) }, { name: 'ears', tone: 'skin', d: onHead((x, y, z) => lobe(Math.abs(x), y, z)) },
    { name: 'neck', tone: 'skin', d: S.limb([[0, 10, -3, 6], [0, 32, -8, 6.2]]) },              // the neck and shoulders stay put
    { name: 'shoulders', tone: 'cloth', d: (x, y, z) => S.limb([[2, 33, -8, 3.4], [23, 39.5, -10, 5]])(Math.abs(x), y, z) },
    ...(a.parts ? S.parts(X.parts, X.groups) : []).map(p => ({ ...p, d: onHead(p.d) })),
  ].map(s => ({ ...s, d: (x, y, z) => s.d(x / k, y / k, z / k) * k }));
  const onFace = S.turned((x, y, z) => Math.min(face(x, y, z), lobe(Math.abs(x), y, z)), g);
  const hidden = ([x, y, z]) => { for (let t = 2.5; t < 45; t += .25) if (onFace(x, y, z + t) < -.8) return true; return false; };
  const p = S.render({ w, h, scale, cam: (c, r) => [[c - at[0], r - at[1], 60 * k], [0, 0, -1]], light: [.62 * side, -.62, .48], solids, far: 120 * k, tones: X.tones });
  S.need(p.rows.some(Boolean), `no part of the head falls inside the ${w}x${h} cell: see --at`);
  S.writePng(a.out, { w: p.w, h: p.h, b: p.lit });
  const lines = Object.entries(MARKS).map(([n, v]) => { const q = S.turnPoint(v, g); return `${n.padEnd(16)}col ${(q[0] * k + at[0]).toFixed(1).padStart(5)}  row ${(q[1] * k + at[1]).toFixed(1).padStart(5)}${!/jaw/.test(n) && hidden(q) ? '  (hidden)' : ''}`; });
  if (a.marks) fs.writeFileSync(a.marks, lines.join('\n') + '\n');
  console.log(lines.join('\n') + `\nwrote ${a.out}`);
}
try { main(); } catch (e) { console.error('head_3d_guide: ' + e.message); process.exit(1); }
