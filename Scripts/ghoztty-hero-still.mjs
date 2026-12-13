#!/usr/bin/env node
// The staged hero for Lamplighter pass 7: a Ghoztty split window (its own
// title bar and pane headers, three agents at work) built as a picture in
// Photonz through the MCP bridge on the probe, then exported as a PNG for
// `Scripts/lamplighter-reel.mjs --hero <png>`.
//
// Why staged: pass 6 put a raw capture of a real Ghoztty window on the hero
// pane (Ghoztty's default small type, a sidebar, commit logs and source code,
// cool grey) and both blind judges marked polish down from 5 to 3: "render the
// app as a lit, styled hero shot, not a capture of an IDE". A launch film
// stages its UI: the same window, set in big type, each pane doing one short
// job a viewer can read in a second, in colours that belong to the set.
//
//   node Scripts/ghoztty-hero-still.mjs <out.png>
//
// The probe must be running (Scripts/probe-app.sh).

import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const out = path.resolve(process.argv[2] ?? "/tmp/ghoztty-hero.png");
// The hero pane is 916 by 500; three times that, so an 85 mm close-up stays crisp.
const W = 2760, H = 1506, BAR = 92, GAP = 18;

const INK = "#EDE3D3", AMBER = "#FFB45E", DIM = "#A8987F", DONE = "#8FE3A0";
// Each pane does one short piece of real terminal work (pass 8, the user on
// 2026-12-12: "some sort of claude code prompt or bash or run tests or pnpm
// dev or things more realistic for terminal use"): a Claude Code session
// fixing a flaky test, a dev server coming up, a pull request's checks.
const PANES = [
  { name: "claude", frame: { x: GAP, y: BAR, width: 1352, height: H - BAR - GAP }, size: 60, lead: 98, active: true,
    lines: [["> fix the flaky glass test", AMBER], ["⏺ Read(GlassTests.swift)", INK], ["  ⎿ a race on load", DIM],
      ["⏺ Update(GlassTests.swift)", INK], ["⏺ Bash(swift test)", INK], ["  ⎿ 42 tests passed", DONE], ["", INK], [">", DIM]], cursor: true },
  { name: "pnpm dev", frame: { x: GAP * 2 + 1352, y: BAR, width: W - 3 * GAP - 1352, height: 680 }, size: 52, lead: 86,
    lines: [["$ pnpm dev", AMBER], ["  VITE v6.0.3  ready", INK], ["  ➜ localhost:5173", DONE]] },
  { name: "gh", frame: { x: GAP * 2 + 1352, y: BAR + 680 + GAP, width: W - 3 * GAP - 1352, height: H - BAR - 680 - 2 * GAP }, size: 52, lead: 86,
    lines: [["$ gh pr checks 214", AMBER], ["✓ build    1m12s", DONE], ["✓ test     2m03s", DONE]] },
];

const photonz = await connect("ghoztty-hero");
const { must } = photonz;
try {
  const made = await must("new_picture", { width: W, height: H });
  const doc = made.picture?.id ?? made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });

  // The window: warm near-black glass, a title bar with its three lights.
  await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#120E0B", stroke: "none", name: "Window" }));
  for (const [color, i] of [["#FF5F57", 0], ["#FEBC2E", 1], ["#28C840", 2]])
    await must("add_shape", on({ shape: "ellipse", frame: { x: 34 + i * 46, y: 30, width: 30, height: 30 }, fill: color, stroke: "none", name: `Light ${i + 1}` }));
  await must("add_text", on({ text: "ghoztty", x: 196, y: 22, fontSize: 36, weight: 600, color: "#CDBFAE", shadow: false, name: "Title" }));

  for (const pane of PANES) {
    const f = pane.frame;
    await must("add_shape", on({ shape: "rectangle", frame: f, fill: "#1B1510", stroke: pane.active ? "#C98A3E" : "#3A2E22",
      strokeWidth: pane.active ? 3 : 2, cornerRadius: 20, name: `${pane.name} pane` }));
    // The pane header, as Ghoztty draws it: a darker strip with the pane's name.
    await must("add_shape", on({ shape: "rectangle", frame: { x: f.x + 2, y: f.y + 2, width: f.width - 4, height: 72 }, fill: "#251C15",
      stroke: "none", cornerRadius: 18, name: `${pane.name} header` }));
    await must("add_shape", on({ shape: "rectangle", frame: { x: f.x + 2, y: f.y + 56, width: f.width - 4, height: 18 }, fill: "#251C15",
      stroke: "none", name: `${pane.name} header foot` }));
    await must("add_text", on({ text: pane.name, x: f.x + 30, y: f.y + 16, fontSize: 36, weight: 600, color: "#E9DCC8", shadow: false, name: `${pane.name} name` }));
    let y = f.y + 112;
    let last = null;
    for (const [text, color] of pane.lines) {
      if (text) last = { id: idOf(await must("add_text", on({ text, x: f.x + 34, y, fontSize: pane.size, fontName: "SF Mono", weight: 500,
        color, shadow: false, name: `${pane.name}: ${text.trim()}` }))), text, y };
      y += pane.lead;
    }
    if (pane.cursor && last) {
      // A block cursor after the prompt: SF Mono's advance is 0.6 of its size.
      const x = f.x + 34 + (last.text.length + 1) * pane.size * 0.6;
      await must("add_shape", on({ shape: "rectangle", frame: { x, y: last.y + 6, width: pane.size * 0.6, height: pane.size * 1.1 },
        fill: AMBER, stroke: "none", name: "Cursor" }));
    }
  }
  await must("export", on({ format: "png", path: out }), 300_000);
  console.log("document:", doc, "\nwrote", out);
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
photonz.close();
