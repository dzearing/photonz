// node 2026-12-20-triage-export-goes-quiet.mjs <film.photonz>
// Triage's check: does the app hold memory, or a busy core, during and after a lit 3D export? Needs the probe running.
import { execSync } from "node:child_process";
const { connect } = await import(new URL("../../Scripts/reel-mcp.mjs", import.meta.url));
const pid = execSync("pgrep -f 'Photonz Probe.app/Contents/MacOS'").toString().trim().split("\n")[0];
const sh = (c) => { try { return execSync(c).toString().trim(); } catch { return "?"; } };
const look = (what) => console.log(new Date().toISOString().slice(11, 19), what, "cpu/rss", sh(`ps -p ${pid} -o pcpu=,rss=`), "|", sh(`footprint ${pid} 2>/dev/null | grep -m1 -i 'phys_footprint\\|Footprint:'`));
const p = await connect("triage"), { must } = p;
const o = await must("open_document", { path: process.argv[2] }), doc = o.document ?? o.id ?? o.documents?.[0]?.id;
look("opened");
const t = Date.now(), tick = setInterval(() => look(`exporting ${Math.round((Date.now() - t) / 1000)} s`), 30000);
try { await p.call("export", { document: doc, format: "mp4", path: "/tmp/triage-export.mp4", draft: true, size: "480p" }, 3_600_000); } catch (e) { console.log("export:", e.message.slice(-300)); }
clearInterval(tick); console.log("export took", Math.round((Date.now() - t) / 1000), "s");
for (const s of [1, 4, 5, 10, 20, 30, 60]) { await new Promise((r) => setTimeout(r, s * 1000)); look("after"); }
p.close(); process.exit(0);
