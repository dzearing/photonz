#!/usr/bin/env node
// The reference reel's Office and Keyboard scenes (plugin/skills/photonz/demo-reel/reel-example.html,
// ofUpdate and scUpdate), played by the reference's OWN motion code in Chrome on the same stand-in
// pieces the native rebuild uses (Scripts/piece-moves-reel.mjs), so the two can be watched side by
// side frame for frame (task `pieces-lifted-from-an-app-move-like-real-things`). The user's own film
// of the reference is not on this Mac; this is the reference's code, not its pictures.
//
//   node Scripts/piece-moves-reference.mjs <out-folder> [--pieces /tmp/pm/pieces] [--native native.mp4]
//        [--playwright <folder holding node_modules/playwright-core>] [--bpm 128] [--seconds 20]
//
// Writes <out>/reference.mp4, and with --native <out>/beside.mp4 (reference left, Photonz right) and
// <out>/beside-sheet.png (a contact sheet of both, a row per moment).
//
// Layout: the reference has the card at the left and the window at the right, hinged on its left
// edge; the stand-in layout is mirrored (window left, card right), so here the window hinges on its
// right edge, the edge beside the panel, and the camera's aim is carried onto the same pieces.
// Every motion number (lift, door, slide, dialog drop, key press and glow, the scene warp) is the
// reference's own, copied unchanged.

import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync, existsSync, rmSync } from "node:fs";
import path from "node:path";
import { pathToFileURL, fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const opt = (name, otherwise) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : otherwise; };
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !args[i - 1]?.startsWith("--")) ?? "/tmp/pm/ref-out");
const pieces = path.resolve(opt("--pieces", "/tmp/pm/pieces"));
const native = opt("--native");
const bpm = Number(opt("--bpm", 128));
const seconds = Number(opt("--seconds", 20));
const playwrightAt = opt("--playwright", "/tmp/pm/ref");
mkdirSync(out, { recursive: true });

const { chromium } = await import(pathToFileURL(path.join(playwrightAt, "node_modules/playwright-core/index.mjs")).href);

// The canvas the native rebuild lays its pieces on, and the reference's display space.
const W = 1920, H = 1200, K = 2420 / 1920;
const sc = JSON.parse(readFileSync(path.join(pieces, "sc.json"), "utf8"));
const box = (x, y, w, h) => [x * K, y * K, w * K, h * K].map((v) => Math.round(v * 10) / 10);
// Where Scripts/piece-moves-reel.mjs puts each piece, in canvas points.
const win = box(24, 150, 1480, 832), slide = box(266, 52, 703, 395), card = box(1530, 314, 380, 83);
const dx = (W - sc.dialog[0]) / 2, dy = 150;
const dlg = box(dx, dy, sc.dialog[0], sc.dialog[1]);
const keys = sc.keys.map((k, i) => ({ i, row: k.row, cap: k.cap, b: box(dx + k.box[0], dy + k.box[1], k.box[2], k.box[3]) }));
// The keys the native rebuild plays, on the same beats.
const play = [[0, "⌘", 4], [0, "K", 4.5], [1, "Space", 7], [2, "B", 8.5], [5, "⌘", 10], [5, "Z", 10.5]];
for (const k of keys) k.at = play.find(([row, cap]) => row === k.row && cap === k.cap)?.[2] ?? null;

// The reference's camera aims at its own pieces; carry each aim onto the same piece here. Office:
// a map taking the reference card's middle onto ours and the reference window's middle onto ours
// (x mirrored, so a turn about the upright turns the other way). Keyboard: the reference key column
// onto ours.
const refCard = [148 + 272, 943 + 70], refWin = [786 + 817, 8 + 749];
const ourCard = [card[0] + card[2] / 2, card[1] + card[3] / 2], ourWin = [win[0] + win[2] / 2, win[1] + win[3] / 2];
const ax = (ourWin[0] - ourCard[0]) / (refWin[0] - refCard[0]), bx = ourCard[0] - ax * refCard[0];
const ay = (ourWin[1] - ourCard[1]) / (refWin[1] - refCard[1]), by = ourCard[1] - ay * refCard[1];
const keyX = Math.min(...keys.map((k) => k.b[0])), keyX1 = Math.max(...keys.map((k) => k.b[0] + k.b[2]));
const keyY = Math.min(...keys.map((k) => k.b[1])), keyY1 = Math.max(...keys.map((k) => k.b[1] + k.b[3]));

const reference = readFileSync(path.join(repo, "plugin/skills/photonz/demo-reel/reel-example.html"), "utf8");
// The reference's style and helpers, unchanged: everything up to its first scene.
const head = reference.slice(0, reference.indexOf("// ======================= Title scenes"));

const page = `${head.replaceAll("font-family: 'Segoe Sans'", "font-family: 'Helvetica Neue', Helvetica, sans-serif")}
const PIECES = ${JSON.stringify(pathToFileURL(pieces).href)};
// A stand-in piece: its own picture filling its own box.
function Q(parent, file, x, y, w, h, radius = 0) {
  const e = el('div', 'p', parent);
  Object.assign(e.style, { left: x + 'px', top: y + 'px', width: w + 'px', height: h + 'px',
    backgroundImage: 'url(' + PIECES + '/' + file + ')', backgroundSize: '100% 100%', borderRadius: radius + 'px' });
  return e;
}
const mapO = ([fx, fy, sc, rx, ry]) => [${ax} * fx + ${bx}, ${ay} * fy + ${by}, sc, rx, -ry];
const mapK = ([fx, fy, sc, rx, ry]) => [${keyX} + (fx - 1399) * ${(keyX1 - keyX) / (1652 - 1399)},
  ${keyY} + (fy - 435) * ${(keyY1 - keyY) / (1363 - 435)}, sc, rx, ry];

// ---- Office (the reference's ofUpdate; only the layout is ours)
const OF = Scene('Agent, side by side', '');
{
  const s = OF, w = s.world;
  s.base = Q(w, 'office-base.png', 0, 0, 2420, 1512); s.base.style.transform = 'translateZ(-2px)';
  s.win = Q(w, 'office-win.png', ${win.join(", ")}, 22);
  s.win.style.transformOrigin = '100% 50%';
  s.slide = Q(s.win, 'office-slide.png', ${slide.join(", ")}, 15);
  s.card = Q(w, 'office-card.png', ${card.join(", ")}, 18);
}
const OF_WARP = [[-2, -2], [0, 0], [3, 4], [5.5, 8], [7, 10], [12, 16], [14, 18]];
const unwarp = (knots, m) => { for (let i = 0; i < knots.length - 1; i++) { const [d0, m0] = knots[i], [d1, m1] = knots[i + 1];
  if (m <= m1 || i === knots.length - 2) return d0 + (d1 - d0) * (m - m0) / (m1 - m0); } };
const CARD = [${ourCard.join(", ")}];
function ofUpdate(m) {
  const s = OF; if (!s.place(m, 16, false)) return;
  const b = unwarp(OF_WARP, m);
  s.cameraTo(...mapO(kf(b, [[-1, [130, 760, 1.3, 7, 20]], [0, [140, 760, 1.3, 7, 18]], [2.75, [300, 1000, 1.55, 4, 12]],
    [4.75, [1280, 760, .8, 8, -8]], [7, [1560, 720, .9, 7, -12]], [9.5, [1600, 700, .94, 5, -5]], [12, [1300, 756, .84, 6, 8]]])));
  const lift = seg(b, 3, 3.4, E.back) * (1 - seg(b, 5, 5.8, E.io));
  s.card.style.transform = \`translateZ(\${110 * lift}px) scale(\${1 + .07 * lift})\`;
  s.card.style.boxShadow = \`0 \${36 * lift}px \${60 * lift}px rgba(0,0,0,\${.65 * lift})\`;
  const [cx, cy] = kf(b, [[0.75, [CARD[0] + 400, CARD[1] + 520]], [2.75, CARD], [3.6, CARD], [5, [CARD[0] + 300, CARD[1] + 300]], [6, [CARD[0] + 200, CARD[1] + 700]]]);
  s.cursor(cx, cy, pressAt(b, 3), 130, clamp(seg(b, .75, 1.2, E.lin) - seg(b, 4.8, 5.6, E.lin)));
  s.ripple(CARD[0], CARD[1], (b - 3) / .75, 115);
  const d = seg(b, 3.5, 5.5, E.out);
  s.win.style.opacity = clamp(seg(b, 3.5, 3.7, E.lin));
  s.win.style.transform = \`translateZ(1px) rotateY(\${lerp(85, 0, d)}deg)\`;
  s.win.style.boxShadow = \`0 40px 120px rgba(0,0,0,\${.7 * (1 - d) + .25})\`;
  const sl = seg(b, 6, 7, E.back) * (1 - seg(b, 9.5, 10.75, E.io));
  s.slide.style.transform = \`translateZ(\${200 * sl}px) rotateX(\${-5 * sl}deg) rotateY(\${4 * sl}deg) scale(\${1 + .05 * sl})\`;
  s.slide.style.boxShadow = \`0 \${50 * sl}px \${90 * sl}px rgba(0,0,0,\${.7 * sl})\`;
  s.headline(m, 0, 14.5);
}

// ---- Keyboard (the reference's scUpdate; only the layout and which keys are ours)
const SC = Scene('Keyboard first', '');
{
  const s = SC, w = s.world;
  s.base = Q(w, 'office-base.png', 0, 0, 2420, 1512); s.base.style.transform = 'translateZ(-2px)'; s.base.style.opacity = .35;
  s.dlg = Q(w, 'sc-dlg.png', ${dlg.join(", ")}, 28);
  s.dlg.style.transformOrigin = '50% 0';
  s.keys = ${JSON.stringify(keys)}.map((k) => { const e = Q(s.dlg, 'sc-key' + k.i + '.png', k.b[0] - ${dlg[0]}, k.b[1] - ${dlg[1]}, k.b[2], k.b[3], 8); e.at = k.at; return e; });
}
function scUpdate(b) {
  const s = SC; if (!s.place(b, 16)) return;
  s.cameraTo(...mapK(kf(b, [[0, [1210, 720, .9, 16, -10]], [3, [1210, 720, .95, 12, -4]], [5, [1460, 560, 1.55, 22, 10]],
    [8, [1460, 660, 1.5, 24, 13]], [11, [1460, 960, 1.5, 22, 16]], [16, [1300, 800, 1.0, 14, 18]]])));
  const d = seg(b, .25, 2.25, E.out);
  s.dlg.style.opacity = clamp(seg(b, .25, .6, E.lin));
  s.dlg.style.transform = \`translateZ(\${lerp(900, 0, d)}px) rotateX(\${lerp(25, 0, d)}deg)\`;
  s.dlg.style.boxShadow = \`0 \${lerp(120, 40, d)}px \${lerp(200, 100, d)}px rgba(0,0,0,.7)\`;
  const raise = seg(b, 2.5, 3.5, E.back);
  s.keys.forEach((k) => {
    const at = k.at;
    if (at === null) { k.style.transform = 'none'; k.style.boxShadow = 'none'; k.style.filter = 'none'; return; }
    const down = b < at - .1 ? 0 : b < at ? (b - at + .1) / .1 : 1 - seg(b, at + .45, at + .9, E.out);
    const z = 12 * raise * (1 - down);
    k.style.transform = \`translateZ(\${z}px)\`;
    k.style.boxShadow = \`0 \${z * .8}px \${z * 1.2}px rgba(0,0,0,.6), 0 0 \${24 * down}px rgba(140,180,255,\${.8 * down})\`;
    k.style.filter = \`brightness(\${1 + .9 * down})\`;
  });
  s.headline(b, -.5, 14.5);
}
window.render = (t) => { const b = t / BEAT; ofUpdate(b); scUpdate(b - 16); };
window.render(0);
</script></body></html>
`;
const pagePath = path.join(out, "reference.html");
writeFileSync(pagePath, page);

const frames = path.join(out, "frames");
rmSync(frames, { recursive: true, force: true });
mkdirSync(frames, { recursive: true });
const browser = await chromium.launch({ executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  args: ["--allow-file-access-from-files", "--force-color-profile=srgb"] });
try {
  const tab = await browser.newPage({ viewport: { width: W, height: H } });
  await tab.goto(pathToFileURL(pagePath).href + "#" + bpm + ",0");
  await tab.evaluate(() => document.fonts.ready);
  await tab.waitForTimeout(500);
  const count = Math.round(seconds * 30);
  for (let f = 0; f < count; f++) {
    await tab.evaluate((t) => window.render(t), f / 30);
    await tab.screenshot({ path: path.join(frames, `f${String(f).padStart(5, "0")}.png`) });
  }
  // A label for each half of the side by side.
  for (const [name, words] of [["label-left", "Reference page (its own code, in Chrome)"], ["label-right", "Photonz: one move_piece call per motion"]]) {
    await tab.setContent(`<body style="margin:0;background:#000;color:#fff;font:500 30px 'Helvetica Neue',Helvetica,sans-serif;display:flex;align-items:center;justify-content:center;width:960px;height:56px">${words}</body>`);
    await tab.setViewportSize({ width: 960, height: 56 });
    await tab.screenshot({ path: path.join(out, `${name}.png`) });
  }
} finally {
  await browser.close();
}

const ff = (...a) => execFileSync("ffmpeg", ["-hide_banner", "-loglevel", "error", "-y", ...a], { stdio: "inherit" });
const film = path.join(out, "reference.mp4");
ff("-framerate", "30", "-i", path.join(frames, "f%05d.png"), "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "18", film);
console.log(JSON.stringify({ film, frames: Math.round(seconds * 30) }));

if (native && existsSync(native)) {
  const beside = path.join(out, "beside.mp4");
  ff("-i", film, "-i", native, "-i", path.join(out, "label-left.png"), "-i", path.join(out, "label-right.png"),
     "-filter_complex",
     "[0:v]scale=960:600,setsar=1[a];[1:v]scale=960:600,setsar=1[b];[2:v][a]vstack[l];[3:v][b]vstack[r];[l][r]hstack[v]",
     "-map", "[v]", "-map", "1:a?", "-t", String(seconds), "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", "-c:a", "aac", beside);
  // A sheet: the same moments from both, reference above Photonz.
  const moments = [1.4, 1.95, 2.35, 2.9, 3.6, 4.6, 8.3, 9.4, 9.9, 11.0];
  const sheet = path.join(out, "beside-sheet.png");
  ff("-i", beside, "-vf", `select='${moments.map((s) => `eq(n\\,${Math.round(s * 30)})`).join("+")}',scale=960:-2,tile=2x5`, "-frames:v", "1", "-vsync", "0", sheet);
  console.log(JSON.stringify({ beside, sheet }));
}
