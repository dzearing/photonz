// A smooth body from rings of points, made the way the modeler makes one:
// draw the first ring, push it the body's length, smooth it, cut it into as
// many rings as there are stations, then move every cage point to its place.
// `send(args)` is model_solid on the document being built; `scratch(args)` is
// the same on a throwaway one, where the order a cut numbers its new points
// in is read from a cut of two (an answer leaves points out past 400).

const near = (a, b) => Math.abs(a - b) < 1e-3;
const cagesOf = (r) => r.cages ?? r.body?.cages ?? [];
const orders = new Map();

// Any ring body starts from the same round prism with as many sides.
const X0 = 0, LENGTH = 1;
const firstRing = (m) => Array.from({ length: m }, (_, j) => [+(0.5 * Math.sin(j * 2 * Math.PI / m)).toFixed(5), +(1 + 0.5 * Math.cos(j * 2 * Math.PI / m)).toFixed(5)]);

async function cutOrder(scratch, first, x0, length) {
  const key = JSON.stringify([first, x0, length]);
  if (orders.has(key)) return orders.get(key);
  const steps = [{ draw: "polygon", on: "air", points: first.map(([z, y]) => [x0, y, z]) }, { pushPull: "last", distance: -length }, { smooth: "last" }];
  const a1 = await scratch({ name: "probe", part: "probe", steps });
  const cage = cagesOf(a1).at(-1), base = cage.points;
  const a = base.findIndex((q) => near(q[0], x0));
  const b = base.findIndex((q, i) => i !== a && near(q[1], base[a][1]) && near(q[2], base[a][2]));
  const a2 = await scratch({ layer: a1.layer, part: "probe", steps: [{ cage: cage.id, do: "loopCut", edge: [a, b], count: 2 }] });
  const cut = cagesOf(a2).at(-1).points;
  const edges = [];
  for (let k = 0; base.length + 2 * k + 1 < cut.length; k++) {
    const p1 = cut[base.length + 2 * k];
    edges.push(base.findIndex((q) => near(q[1], p1[1]) && near(q[2], p1[2]) && Math.abs(Math.abs(q[0] - p1[0]) - length / 3) < 1e-3));
  }
  const order = { base, edge: [a, b], edges };
  orders.set(key, order);
  return order;
}

/** Builds `rings` as the part `name`; `creases` as skin.mjs has them. A ring
 *  runs anticlockwise seen from before the first ring, looking down the body. */
export async function buildRings({ send, scratch, name, group, rings, creases = [], levels = [2, 3], extra = {} }) {
  const n = rings.length, m = rings[0].length, first = firstRing(m), x0 = X0, length = LENGTH;
  const order = await cutOrder(scratch, first, x0, length);
  let answer = await send({ part: name, group, ...extra, steps: [{ draw: "polygon", on: "air", points: first.map(([z, y]) => [x0, y, z]) }, { pushPull: "last", distance: -length }, { smooth: "last", as: name }] });
  const id = cagesOf(answer).at(-1).id, cnt = n - 2;
  const { base, edges } = order, N0 = base.length;
  const secOf = (q) => first.findIndex(([z, y]) => near(z, q[2]) && near(y, q[1]));
  const where = base.map((q) => [near(q[0], x0) ? 0 : n - 1, secOf(q)]), now = base.map((q) => q);
  edges.forEach((u, k) => {
    const far = base.findIndex((q, i) => i !== u && near(q[1], base[u][1]) && near(q[2], base[u][2]));
    for (let j = 1; j <= cnt; j++) {
      where[N0 + k * cnt + j - 1] = [where[u][0] === 0 ? j : n - 1 - j, where[u][1]];
      now[N0 + k * cnt + j - 1] = base[u].map((v, d) => v + (base[far][d] - v) * j / (cnt + 1));
    }
  });
  const index = new Map(where.map(([i, j], idx) => [`${i},${j}`, idx]));
  const at = (i, j) => index.get(`${i},${(j + m) % m}`);
  const steps = [{ cage: id, do: "loopCut", edge: order.edge, count: cnt }];
  where.forEach(([i, j], idx) => steps.push({ cage: id, do: "move", points: [idx], by: rings[i][j].map((v, d) => +(v - now[idx][d]).toFixed(5)) }));
  for (const c of creases) {
    const edgesOf = [];
    if (c.line !== undefined) for (const j of new Set([c.line, (m - c.line) % m])) for (let i = c.from; i < c.to; i++) edgesOf.push([at(i, j), at(i + 1, j)]);
    else for (let j = 0; j < m; j++) if (ringHas(c, j, m)) edgesOf.push([at(c.ring, j), at(c.ring, j + 1)]);
    steps.push({ cage: id, do: "crease", edges: edgesOf, weight: c.weight });
  }
  steps.push({ cage: id, do: "levels", view: levels[0], render: levels[1] });
  answer = await send({ part: name, steps });
  return { id, answer };
}

/** Whether a ring's crease takes in the edge from line `j` to the next: all
 *  of them, or just those between the two lines it names, on both sides. */
export function ringHas({ lines }, j, m) {
  if (!lines) return true;
  const k = Math.min(j, m - 1 - j);
  return k >= lines[0] && k < lines[1];
}
