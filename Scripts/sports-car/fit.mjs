// Builds the sports car's body as separate fitted panels with model_solid:
// the skin once, then for each panel a copy of it cut along its own shut
// lines, the panel kept and the rest taken out, and a wall put on it.

import { skinRings, CREASES } from "./skin.mjs";
import { buildRings } from "./cage.mjs";
import { PANELS, pathOf } from "./panels.mjs";

/** The cage faces to drop for a panel inside `box`: all but those that reach
 *  into it and one ring round them, which keeps the surface inside as it was. */
function pastBox(cage, [x0, x1, y0, y1, z0, z1], pad = 0.04) {
  const lo = [x0 - pad, y0 - pad, z0 - pad], hi = [x1 + pad, y1 + pad, z1 + pad];
  const faces = cage.faces.map((f) => f.points);
  const inside = faces.map((f) => [0, 1, 2].every((d) => Math.max(...f.map((p) => cage.points[p][d])) >= lo[d] && Math.min(...f.map((p) => cage.points[p][d])) <= hi[d]));
  const near = new Set(faces.filter((_, i) => inside[i]).flat());
  return faces.map((f, i) => (f.some((p) => near.has(p)) ? -1 : i)).filter((i) => i >= 0);
}

export const GAP = 0.004, ROLL = 0.002, WALL = 0.009;
const far = (a, b) => Math.hypot(...a.map((v, i) => v - b[i]));

/** Builds the panels (`only` some, by name) and answers what each came to. */
export async function buildPanels({ send, scratch, only, log = () => {}, skin = "Skin" }) {
  const base = await buildRings({ send, scratch, name: skin, group: "Body", rings: skinRings(), creases: CREASES, levels: [1, 2] });
  const cage = base.answer.body.cages.at(-1), report = [];
  for (const [name, panel] of Object.entries(PANELS)) {
    if (only && !only.some((o) => name.startsWith(o))) continue;
    try {
      const copied = await send({ arrange: [{ do: "copy", part: skin, by: [0, 0, 0], copies: 1 }, { do: "rename", part: `${skin} 2`, name }] });
      const steps = panel.lines.flatMap((key) => {
        const l = pathOf(key);
        return [{ drawPath: l.path, closed: l.closed, as: key }, { cutPanel: skin, with: key, gap: GAP, roll: ROLL, along: l.along, through: l.through }];
      });
      const drop = pastBox(cage, panel.box);
      if (drop.length) steps.unshift({ cage: skin, do: "delete", faces: drop });
      const cut = await send({ part: name, steps });
      const pieces = cut.body.panels;
      if (process.env.PIECES) log(name, pieces.map((q) => `${q.id}: ${q.area} at ${q.center.map((v) => v.toFixed(2))}`).join(" | "));
      const kept = pieces.filter((q) => q.area >= (panel.min ?? 0) && q.area <= (panel.max ?? Infinity)).reduce((a, b) => (far(a.center, panel.keep) <= far(b.center, panel.keep) ? a : b));
      const made = await send({ part: name, steps: [{ panel: kept.id, only: true }, { thicken: skin, thickness: panel.behind ? 0.003 : WALL }], ...(panel.shift ? { arrange: [{ do: "move", part: name, by: panel.shift }] } : {}) });
      const at = made.body.panels.find((p) => p.id === kept.id);
      report.push({ name, group: panel.group, look: panel.look, pieces: pieces.length, id: kept.id, ms: copied.ms + cut.ms + made.ms, volume: at.volume, area: at.area, center: at.center, bounds: made.body.bounds,
        gaps: made.body.gaps.map((g, i) => ({ line: panel.lines[i], narrowest: g.narrowest, widest: g.widest, length: g.length })), problems: made.body.problems });
      log(`${name.padEnd(20)} ${copied.ms}+${cut.ms}+${made.ms} ms  of ${pieces.length} pieces, area ${at.area} m2, volume ${at.volume}${made.body.problems ? "  " + made.body.problems : ""}`);
    } catch (e) {
      log(`FAILED ${name}: ${e.message.slice(-420)}`);
    }
  }
  await send({ arrange: [{ do: "hide", part: skin }] });
  return report;
}
