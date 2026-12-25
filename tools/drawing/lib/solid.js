// solid: rough solids seen by a level camera with no perspective, for the 3D guides in figures/.
//
// A solid is a function (x, y, z) -> distance to its surface, never more than the true one, or a ray steps through it
// (under 0 inside; a loft gives 0). One unit is one art pixel.
//   x: the front view's columns.  y: rows, down.  z: the `right` view's columns (the figure's front is large z).
// Node's standard library only; writing PNG files needs ImageMagick (`magick` on the PATH).
const fs = require('fs'), cp = require('child_process');
const lerp = (a, b, t) => a + (b - a) * t;
const len = (a, b, c) => Math.sqrt(a * a + b * b + c * c);          // many times faster than Math.hypot
const unit = v => { const n = len(...v) || 1; return v.map(a => a / n); };

// Cross-sections joined up the body: rows of [row, x left, x right, z back, z front]. n: 2 an ellipse, 8 nearly a box.
function loft(R, n = 2.3) {
  const edge = (p, q, k) => Math.max(Math.abs(q[k] - p[k]), Math.abs(q[k + 1] - p[k + 1])) / (q[0] - p[0]);
  const S = R.slice(1).map((q, i) => len(edge(R[i], q, 1), edge(R[i], q, 3), 0));     // how far each stretch's edge moves in a row
  const round = .9 * Math.min(1, Math.pow(2, .5 - 1 / n));                              // under n 2 the sides are nearer than they measure
  return (x, y, z) => {
    const yc = Math.min(R[R.length - 1][0], Math.max(R[0][0], y));
    let i = 0; while (i < R.length - 2 && yc > R[i + 1][0]) i++;
    const p = R[i], q = R[i + 1], t = (yc - p[0]) / (q[0] - p[0]), up = Math.abs(y - yc);
    if (up > 4) return up * .6;                                                         // far off: near enough, and quick
    const x0 = lerp(p[1], q[1], t), x1 = lerp(p[2], q[2], t), z0 = lerp(p[3], q[3], t), z1 = lerp(p[4], q[4], t);
    const a = Math.max(.3, (x1 - x0) / 2), b = Math.max(.3, (z1 - z0) / 2);
    const u = Math.abs(x - (x0 + x1) / 2) / a, w = Math.abs(z - (z0 + z1) / 2) / b, m = Math.max(u, w);
    const out = m > 2 ? m : Math.pow(Math.pow(u, n) + Math.pow(w, n), 1 / n);           // the same
    const side = (out - 1) * Math.min(a, b) * round;
    if (side <= 0) return up * .9;                                                      // in it (0), or straight above or below
    // The nearest surface may be on another row, where the section is wider (a brim, a hem): look up and down from this row,
    // letting the edge come toward us as fast as each stretch widens. Without this a ray steps through a brim on a tilted head.
    let best = Infinity;
    for (const dir of [-1, 1]) {
      for (let j = i, L = side, v = up, c = yc; j >= 0 && j < S.length && v < best; j += dir) {
        const e = R[dir > 0 ? j + 1 : j][0], s = S[j], foot = L + s * v;
        if (e !== c) best = Math.min(best, L <= 0 ? v : s * foot >= v * (1 + s * s) ? foot / Math.sqrt(1 + s * s) : len(v, L, 0));
        v += Math.abs(e - c); L -= s * Math.abs(e - c); c = e;
      }
    }
    return best;
  };
}

// A chain of tapering cylinders: joints of [x, row, z, radius].
function limb(J) {
  return (x, y, z) => {
    let m = Infinity;
    for (let i = 0; i + 1 < J.length; i++) {
      const a = J[i], b = J[i + 1], d = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
      const L = d[0] ** 2 + d[1] ** 2 + d[2] ** 2 || 1;
      const t = Math.min(1, Math.max(0, ((x - a[0]) * d[0] + (y - a[1]) * d[1] + (z - a[2]) * d[2]) / L));
      m = Math.min(m, len(x - a[0] - t * d[0], y - a[1] - t * d[1], z - a[2] - t * d[2]) - lerp(a[3], b[3], t));
    }
    return m * .9;
  };
}

// An egg: [x, row, z, half width, half height, half depth].
function ball([cx, cy, cz, rx, ry, rz]) {
  return (x, y, z) => (len((x - cx) / rx, (y - cy) / ry, (z - cz) / rz) - 1) * Math.min(rx, ry, rz) * .8;
}

// Degrees. turn: the face toward the front view's right; tilt: the crown toward the front view's right; nod: the chin down.
const angles = g => [g.turn || 0, g.tilt || 0, g.nod || 0].flatMap(a => [Math.cos(a * Math.PI / 180), Math.sin(a * Math.PI / 180)]);
function turnPoint([x, y, z], g) {          // a point of the upright head, as it lies once turned
  const [ct, st, cl, sl, cn, sn] = angles(g); let t;
  t = x * ct + z * st; z = -x * st + z * ct; x = t;
  t = y * cn + z * sn; z = -y * sn + z * cn; y = t;
  t = x * cl - y * sl; y = x * sl + y * cl; return [t, y, z];
}
function unturnPoint([x, y, z], [ct, st, cl, sl, cn, sn]) {        // the other way, from angles(g)
  let t;
  t = x * cl + y * sl; y = -x * sl + y * cl; x = t;
  t = y * cn - z * sn; z = y * sn + z * cn; y = t;
  t = x * ct - z * st; z = x * st + z * ct; return [t, y, z];
}
function turned(d, g) {                     // a solid turned about g.at, then moved by g.move
  const at = g.at || [0, 0, 0], mv = g.move || [0, 0, 0], turn = angles(g);
  return (x, y, z) => {
    const p = unturnPoint([x - at[0] - mv[0], y - at[1] - mv[1], z - at[2] - mv[2]], turn);
    return d(p[0] + at[0], p[1] + at[1], p[2] + at[2]);
  };
}

const need = (ok, what) => { if (!ok) throw new Error(what); };
const object = v => v !== null && typeof v === 'object' && !Array.isArray(v);
const numbers = (v, n) => Array.isArray(v) && v.length === n && v.every(Number.isFinite);
const named = o => Object.entries(o).filter(([k]) => k !== '_');           // "_" is a note, wherever names are
const table = (v, n) => Array.isArray(v) && v.length > 1 && v.every(r => numbers(r, n));
function known(what, o, names) {            // a misspelt name must not pass for one left out
  need(object(o), `${what}: not a { } of names`);
  for (const k of Object.keys(o)) need(names.includes(k) || k === '_', `${what}: unknown "${k}" (known: ${names.join(' ')})`);
}
// The parts of a model file: { name: { tone, group?, loft | limb | ball, n? } }, with its groups.
function parts(P, groups = {}) {
  need(object(P) && Object.keys(P).length, 'the model file needs "parts": { name: { ... } }');
  need(object(groups), '"groups" is not a { } of names');
  for (const [name, g] of named(groups)) {
    known(`group ${name}`, g, ['at', 'turn', 'tilt', 'nod', 'move']);
    for (const k of ['turn', 'tilt', 'nod']) need(g[k] === undefined || Number.isFinite(g[k]), `group ${name}: ${k} is not a number`);
    for (const k of ['at', 'move']) need(g[k] === undefined || numbers(g[k], 3), `group ${name}: ${k} is not [x, row, z]`);
  }
  return named(P).map(([name, p]) => {
    known(name, p, ['tone', 'group', 'loft', 'limb', 'ball', 'n']);
    need([p.loft, p.limb, p.ball].filter(Boolean).length === 1, `${name}: needs one of loft, limb or ball`);
    need(!p.group || p.group !== '_' && Object.hasOwn(groups, p.group), `${name}: no group "${p.group}"`);
    need(p.n === undefined || Number.isFinite(p.n) && p.n >= 1, `${name}: n is a number, 1 or more`);
    if (p.loft) {
      need(table(p.loft, 5), `${name}: a loft is two or more [row, x left, x right, z back, z front]`);
      p.loft.forEach((r, i) => {
        need(!i || r[0] > p.loft[i - 1][0], `${name}: loft rows go down the picture, each under the last (row ${r[0]})`);
        need(r[1] <= r[2] && r[3] <= r[4], `${name}: at row ${r[0]} left is past right, or back past front`);
      });
    }
    need(!p.limb || table(p.limb, 4) && p.limb.every(j => j[3] >= 0) && p.limb.some(j => j[3] > 0), `${name}: a limb is two or more [x, row, z, radius], no radius under 0, one over 0`);
    need(!p.ball || numbers(p.ball, 6) && p.ball.slice(3).every(v => v > 0), `${name}: a ball is [x, row, z, half width, half height, half depth], halves over 0`);
    const d = p.loft ? loft(p.loft, p.n) : p.limb ? limb(p.limb) : ball(p.ball);
    return { name, tone: p.tone || 'cloth', d: p.group ? turned(d, groups[p.group]) : d };
  });
}

// Four steps of each tone: in shade, turning, lit, facing the light. For reading the planes only: no game's colours.
const TONES = {
  skin: [[84, 48, 40], [140, 84, 68], [206, 144, 116], [240, 188, 160]], hair: [[16, 14, 14], [48, 40, 36], [84, 70, 60], [124, 106, 92]],
  cloth: [[24, 32, 60], [48, 64, 112], [84, 108, 168], [136, 160, 212]], light: [[92, 92, 96], [160, 160, 164], [220, 220, 220], [250, 250, 250]],
  dark: [[14, 14, 16], [38, 38, 42], [66, 66, 72], [98, 98, 106]], prop: [[64, 40, 16], [116, 76, 32], [176, 124, 60], [220, 176, 104]],
};
const GROUND = [150, 160, 150];

// cam(column, row) -> [start point, direction]; light: a direction toward the lamp. Returns the lit picture and, for each
// art row, the pixels at least half covered: on[row][column], and rows[row] the first and last of them.
function render({ w, h, scale, cam, light, solids, far, tones = {} }) {
  const near = p => { let m = Infinity, q = null; for (const s of solids) { const d = s.d(p[0], p[1], p[2]); if (d < m) { m = d; q = s; } } return [m, q]; };
  const slope = ([x, y, z], { d }, e = .15) => [d(x + e, y, z) - d(x - e, y, z), d(x, y + e, z) - d(x, y - e, z), d(x, y, z + e) - d(x, y, z - e)];
  const T = { ...TONES, ...tones }, L = unit(light), W = w * scale, H = h * scale;
  need([w, h].every(v => Number.isInteger(v) && v > 0), 'the cell is two whole numbers over 0: columns and rows');
  need(W * H <= 1e6, `${w}x${h} at scale ${scale} is too big a picture to wait for: use a smaller --scale`);
  const rgb = c => numbers(c, 3) && c.every(v => v >= 0 && v <= 255);
  for (const [name, t] of Object.entries(tones)) need(Array.isArray(t) && t.length === 4 && t.every(rgb), `tone ${name}: needs four [r, g, b] of 0 to 255, shade to light`);
  for (const s of solids) need(Object.hasOwn(T, s.tone), `${s.name}: no tone "${s.tone}" (there are: ${Object.keys(T).join(' ')})`);
  const lit = Buffer.alloc(W * H * 3), cover = Array.from({ length: h }, () => new Array(w).fill(0));
  for (let j = 0; j < H; j++) for (let i = 0; i < W; i++) {
    const [o, dir] = cam((i + .5) / scale, (j + .5) / scale);
    let hit = null, q = o, c = GROUND;
    for (let k = 0, t = 0; k < 1500 && t < far; k++) {      // 400 left ground-coloured holes behind a thin part seen edge-on
      q = o.map((v, a) => v + dir[a] * t);
      const [m, part] = near(q);
      let step = Math.max(m, .05);
      if (m < .04) {                          // a thin part's distances come out too short: the slope gives the true one,
        const away = m / (len(...slope(q, part)) / .3 || 1);                                 // or its outline swells
        if (away < .04) { hit = part; break; }
        step = Math.min(away * .6, .3);
      }
      t += step;
    }
    if (hit) {
      const g = unit(slope(q, hit));
      let f = g.reduce((a, v, k) => a + v * L[k], 0);
      for (let k = 0, t = .8; k < 40 && f > .05 && t < 30; k++) {                    // the shadow another part throws
        const d = near(q.map((v, a) => v + L[a] * t + g[a] * .3))[0];
        if (d < .03) { f = .05; break; }
        t += Math.max(d, .3);
      }
      c = T[hit.tone][f < 0 ? 0 : f < .3 ? 1 : f < .74 ? 2 : 3];
      cover[Math.floor(j / scale)][Math.floor(i / scale)]++;
    }
    for (let k = 0; k < 3; k++) lit[(j * W + i) * 3 + k] = c[k];
  }
  const on = cover.map(r => r.map(v => v * 2 >= scale * scale));
  return { w: W, h: H, lit, on, rows: on.map(r => r.includes(true) ? [r.indexOf(true), r.lastIndexOf(true)] : null) };
}

const ppm = (w, h, b) => Buffer.concat([Buffer.from(`P6 ${w} ${h} 255\n`), b]);
// Pictures of one height side by side, a gap between.
function beside(list, gap = 8) {
  const h = Math.max(...list.map(p => p.h)), w = list.reduce((s, p) => s + p.w + gap, -gap), b = Buffer.alloc(w * h * 3, 60);
  let x = 0;
  for (const p of list) { for (let j = 0; j < p.h; j++) p.b.copy(b, (j * w + x) * 3, j * p.w * 3, (j + 1) * p.w * 3); x += p.w + gap; }
  return { w, h, b };
}
function writePng(file, p) {
  const r = cp.spawnSync('magick', ['ppm:-', file], { input: ppm(p.w, p.h, p.b), encoding: 'utf8' });
  need(!r.error, `cannot run ImageMagick's magick (${r.error && r.error.code})`);
  need(r.status === 0, `cannot write ${file}: ${(r.stderr || '').split('\n')[0]}`);
}
function readJson(f) {
  const s = fs.readFileSync(f, 'utf8'); let v;
  try { v = JSON.parse(s); } catch (e) { throw new Error(`${f}: ${e.message.replace(/\s+/g, ' ')}`); }
  need(object(v), `${f}: not a { } of names`); return v;
}
// --name value pairs and plain words; an unknown name stops the script.
function args(argv, names) {
  const o = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    if (!argv[i].startsWith('--')) { o._.push(argv[i]); continue; }
    const k = argv[i].slice(2);
    if (k === 'help') return { help: true, _: [] };
    need(names.includes(k) && argv[i + 1] && !argv[i + 1].startsWith('--'), `unknown or empty --${k} (known: ${names.map(n => '--' + n).join(' ')})`);
    o[k] = argv[++i];
  }
  return o;
}
module.exports = { GROUND, need, known, loft, limb, ball, turned, turnPoint, parts, render, beside, writePng, readJson, args };
