"""Builds the listening page from a manifest of takes.

manifest.json: {"title": "...", "intro": "...", "riffs": [{"name": "piano",
  "takes": [{"id": "plain", "label": "Plain synth (the MIDI as written)",
             "kind": "plain|model|real", "wav": "/abs/path.wav", "note": "...",
             "seconds": 12.0 (optional: trim), "measure": true}]}]}

Writes <out>/index.html, <out>/audio/*.m4a (AAC 256 kbps, for the page only:
every number is measured on the WAV), <out>/spec/*.png, <out>/results.json and
copies each riff's MIDI. The page has a Blind switch: takes become letters in a
shuffled order until Reveal.

Run: venv/bin/python Scripts/music-lab/build_page.py manifest.json <out dir> <riffs dir>
"""
from __future__ import annotations

import html
import json
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from measure import by_name, load, measure, spectrum_stats  # noqa: E402
from spectrogram import draw  # noqa: E402


def m4a(src: Path, dst: Path, seconds: float | None) -> None:
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-i", str(src)]
    if seconds:
        cmd += ["-t", f"{seconds:.2f}"]
    cmd += ["-c:a", "aac", "-b:a", "256k", str(dst)]
    subprocess.run(cmd, check=True)


def fmt(v, unit=""):
    return "" if v is None else f"{v}{unit}"


def row_metrics(m: dict) -> str:
    if not m:
        return ""
    bits = [f">8k {fmt(m.get('hf8k_db'), ' dB')}", f"cut-40 {fmt(m.get('cut40_khz'), ' kHz')}"]
    if "onsets" in m:
        bits.append(f"delay {m['lag_ms']:g} ms · on time (10 ms) {m['onset_within_10ms']}/{m['onsets']} "
                    f"({m['onset_within_10ms_raw']} before the delay is taken off)")
    if "notes" in m:
        bits.append(f"in tune (10 c) {m['notes_within_10c']}/{m['notes'] - m.get('notes_slides', 0)}, worst {fmt(m.get('cents_worst'), ' c')}")
    if m.get("vary_db") is not None:
        bits.append(f"repeat variation {m['vary_db']} dB")
    return " · ".join(bits)


def main(manifest: Path, out: Path, riffs_dir: Path) -> None:
    man = json.loads(manifest.read_text())
    (out / "audio").mkdir(parents=True, exist_ok=True)
    (out / "spec").mkdir(parents=True, exist_ok=True)
    (out / "midi").mkdir(parents=True, exist_ok=True)
    results = {}
    sections = []
    for riff in man["riffs"]:
        name = riff["name"]
        r = by_name(name)
        mid = riffs_dir / f"{name}.mid"
        if mid.exists():
            shutil.copy(mid, out / "midi" / mid.name)
        cards = []
        results[name] = {}
        for t in riff["takes"]:
            src = Path(t["wav"])
            key = f"{name}-{t['id']}"
            m4a(src, out / "audio" / f"{key}.m4a", t.get("seconds"))
            draw(str(src), str(out / "spec" / f"{key}.png"), t.get("seconds"))
            if t.get("measure", t["kind"] != "real"):
                m = measure(r, src, lag=t.get("lag"))
            else:
                m = spectrum_stats(load(src))
            m["took_s"] = t.get("took_s")
            results[name][t["id"]] = m
            cards.append(f"""
<div class="take" data-kind="{t['kind']}">
  <div class="head"><span class="label" data-label="{html.escape(t['label'])}">{html.escape(t['label'])}</span>
  <span class="kind">{t['kind']}</span></div>
  <audio controls preload="none" src="audio/{key}.m4a"></audio>
  <img src="spec/{key}.png" alt="spectrogram">
  <div class="metrics">{html.escape(row_metrics(m))}</div>
  <div class="note">{html.escape(t.get('note', ''))}</div>
</div>""")
        sections.append(f"""
<section class="riff" id="{name}">
  <h2>{html.escape(r.title)} <small>{r.bpm:g} bpm, {r.bars} bars · <a href="midi/{name}.mid">MIDI</a></small></h2>
  <p class="riffnote">{html.escape(riff.get('note', ''))}</p>
  <div class="takes">{''.join(cards)}</div>
</section>""")
    (out / "results.json").write_text(json.dumps(results, indent=1))
    page = f"""<!doctype html><html><head><meta charset="utf-8"><title>{html.escape(man['title'])}</title>
<style>
:root {{ color-scheme: light dark; font: 14px -apple-system, system-ui, sans-serif; }}
body {{ max-width: 1100px; margin: 24px auto; padding: 0 16px; }}
h1 {{ font-size: 22px; }} h2 {{ font-size: 17px; margin-top: 32px; }} small {{ font-weight: 400; opacity: .7; }}
.intro {{ max-width: 760px; line-height: 1.45; }}
.bar {{ position: sticky; top: 0; padding: 8px 0; background: Canvas; z-index: 2; display: flex; gap: 8px; align-items: center; }}
.takes {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(330px, 1fr)); gap: 12px; }}
.take {{ border: 1px solid color-mix(in srgb, CanvasText 18%, transparent); border-radius: 10px; padding: 10px; }}
.head {{ display: flex; justify-content: space-between; font-weight: 600; margin-bottom: 6px; }}
.kind {{ font-weight: 400; opacity: .6; font-size: 12px; }}
audio {{ width: 100%; }} img {{ width: 100%; border-radius: 4px; margin-top: 6px; }}
.metrics {{ font-size: 12px; margin-top: 6px; font-variant-numeric: tabular-nums; }}
.note {{ font-size: 12px; opacity: .75; margin-top: 4px; }}
body.blind .kind, body.blind .metrics, body.blind .note {{ visibility: hidden; }}
</style></head><body>
<h1>{html.escape(man['title'])}</h1>
<div class="intro">{man['intro']}</div>
<div class="bar"><button id="blind">Blind</button><button id="reveal" disabled>Reveal</button>
<span id="state" style="opacity:.7"></span></div>
{''.join(sections)}
<script>
const b = document.getElementById('blind'), rv = document.getElementById('reveal'), st = document.getElementById('state');
b.onclick = () => {{
  document.body.classList.add('blind');
  document.querySelectorAll('.takes').forEach(box => {{
    const kids = [...box.children];
    for (let i = kids.length - 1; i > 0; i--) {{ const j = Math.floor(Math.random() * (i + 1)); [kids[i], kids[j]] = [kids[j], kids[i]]; }}
    kids.forEach((k, i) => {{ box.appendChild(k); k.querySelector('.label').textContent = 'Take ' + 'ABCDEFGH'[i]; }});
  }});
  rv.disabled = false; b.disabled = true; st.textContent = 'Blind: names and numbers hidden, order shuffled';
}};
rv.onclick = () => {{
  document.body.classList.remove('blind');
  document.querySelectorAll('.label').forEach(l => l.textContent = l.dataset.label);
  rv.disabled = true; b.disabled = false; st.textContent = '';
}};
</script></body></html>"""
    (out / "index.html").write_text(page)
    print(out / "index.html")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
