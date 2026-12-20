// Where the skin's surface is, so lamps, ducts and mirrors can be placed on
// it: the skin's cage refined the way a subdivision surface is (Catmull-Clark
// with creases), and rays cast at it. Numbers for placing pieces only; the
// skin itself is always the modeler's own.

import { ringHas } from "./cage.mjs";
import { skinRings, CREASES } from "./skin.mjs";

const add = (...ps) => ps.reduce((a, p) => a.map((v, i) => v + p[i]), [0, 0, 0]);
const mul = (p, k) => p.map((v) => v * k);
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const dot = (a, b) => a.reduce((s, v, i) => s + v * b[i], 0);

function build() {
  const rings = skinRings(), n = rings.length, m = rings[0].length;
  const at = (i, j) => i * m + ((j % m) + m) % m;
  let points = rings.flat(), faces = [], crease = new Map();
  const key = (a, b) => (a < b ? `${a},${b}` : `${b},${a}`);
  for (let i = 0; i < n - 1; i++) for (let j = 0; j < m; j++) faces.push([at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)]);
  faces.push(Array.from({ length: m }, (_, j) => at(0, j)), Array.from({ length: m }, (_, j) => at(n - 1, m - 1 - j)));
  for (const c of CREASES) {
    if (c.line !== undefined) for (const j of new Set([c.line, (m - c.line) % m])) for (let i = c.from; i < c.to; i++) crease.set(key(at(i, j), at(i + 1, j)), c.weight);
    else for (let j = 0; j < m; j++) if (ringHas(c, j, m)) crease.set(key(at(c.ring, j), at(c.ring, j + 1)), c.weight);
  }
  for (let level = 0; level < 3; level++) {
    const centre = faces.map((f) => mul(add(...f.map((p) => points[p])), 1 / f.length));
    const edges = new Map();
    faces.forEach((f, fi) => f.forEach((a, k) => { const b = f[(k + 1) % f.length], e = key(a, b); if (!edges.has(e)) edges.set(e, { a, b, faces: [] }); edges.get(e).faces.push(fi); }));
    const out = points.map((p) => p), next = new Map();
    const facePoint = centre.map((c) => out.push(c) - 1);
    for (const [k, e] of edges) {
      const mid = mix(points[e.a], points[e.b], 0.5), w = e.faces.length < 2 ? 1 : Math.min(1, crease.get(k) ?? 0);
      const soft = e.faces.length < 2 ? mid : mul(add(points[e.a], points[e.b], centre[e.faces[0]], centre[e.faces[1]]), 0.25);
      e.point = out.push(mix(soft, mid, w)) - 1;
    }
    const by = points.map(() => ({ f: [], e: [] }));
    faces.forEach((f, fi) => f.forEach((p) => by[p].f.push(fi)));
    for (const [k, e] of edges) { by[e.a].e.push([k, e, e.b]); by[e.b].e.push([k, e, e.a]); }
    points.forEach((p, i) => {
      const { f, e } = by[i], N = f.length;
      if (!N) return;
      const soft = mul(add(mul(add(...f.map((q) => centre[q])), 1 / N), mul(add(...e.map(([, x]) => mix(points[x.a], points[x.b], 0.5))), 2 / e.length), mul(p, N - 3)), 1 / N);
      const hard = e.filter(([k]) => (crease.get(k) ?? 0) > 0);
      if (hard.length === 2) out[i] = mix(soft, add(mul(p, 0.75), mul(points[hard[0][2]], 0.125), mul(points[hard[1][2]], 0.125)), (crease.get(hard[0][0]) + crease.get(hard[1][0])) / 2);
      else out[i] = hard.length > 2 ? mix(soft, p, Math.min(1, hard.reduce((s, h) => s + crease.get(h[0]), 0) / hard.length)) : soft;
    });
    const made = [];
    faces.forEach((f, fi) => f.forEach((p, k) => { const b = f[(k + 1) % f.length], z = f[(k + f.length - 1) % f.length]; made.push([p, edges.get(key(p, b)).point, facePoint[fi], edges.get(key(z, p)).point]); }));
    for (const [k, w] of crease) { const e = edges.get(k); if (!e || w - 1 <= 0) continue; next.set(key(e.a, e.point), w - 1); next.set(key(e.point, e.b), w - 1); }
    points = out; faces = made; crease = next;
  }
  return { points, tris: faces.flatMap(([a, b, c, d]) => [[a, b, c], [a, c, d]]) };
}

let mesh;
/** The skin as points and triangles, for checking what stands past it. */
export const skinMesh = () => (mesh ??= build());
/** Where a ray from `o` along `d` first meets the skin: { at, facing } or null. */
export function hit(o, d) {
  mesh ??= build();
  let best = null;
  for (const [i, j, k] of mesh.tris) {
    const a = mesh.points[i], u = mix(mesh.points[j], a, 0).map((v, q) => v - a[q]), v = mesh.points[k].map((w, q) => w - a[q]);
    const p = cross(d, v), det = dot(u, p);
    if (Math.abs(det) < 1e-12) continue;
    const t = o.map((w, q) => w - a[q]), x = dot(t, p) / det;
    if (x < -1e-9 || x > 1 + 1e-9) continue;
    const q = cross(t, u), y = dot(d, q) / det;
    if (y < -1e-9 || x + y > 1 + 1e-9) continue;
    const s = dot(v, q) / det;
    if (s > 0 && (!best || s < best.s)) { const n = cross(u, v), l = Math.hypot(...n); best = { s, n: n.map((w) => w / l) }; }
  }
  if (!best) return null;
  const facing = dot(best.n, d) > 0 ? best.n.map((v) => -v) : best.n;
  return { at: o.map((v, q) => v + d[q] * best.s), facing };
}
export const topOf = (x, z) => hit([x, 3, z], [0, -1, 0])?.at[1];
export const sideOf = (x, y) => hit([x, y, 3], [0, 0, -1])?.at[2];
export const noseOf = (y, z) => hit([5, y, z], [-1, 0, 0])?.at[0];
export const tailOf = (y, z) => hit([-5, y, z], [1, 0, 0])?.at[0];
