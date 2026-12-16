#!/usr/bin/env python3
"""Cuts the reel of the modeler's day from the filmed shot walks' takes.

    python3 Scripts/playtest/reels/make-modeler-day-walks.py
    for w in door blend wedge moving house component timeline; do
      Scripts/playtest.sh Scripts/playtest/reels/modeler-day-$w.json --no-build; done
    python3 Scripts/playtest/reels/cut-modeler-day.py <out.mp4>

Words are set by reel-card.swift (the system font), the footage and dissolves
by ffmpeg."""
import subprocess, sys, os, json
R = '/tmp/photonz-playtest/reels'
CUT = '/tmp/photonz-reel-cut/modeler-day'
CARD = CUT + '/reel-card'
os.makedirs(CUT, exist_ok=True)
if not os.path.exists(CARD):
    subprocess.run(['swiftc', '-O', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'reel-card.swift'), '-o', CARD], check=True)
W, H, FPS = 1920, 1080, 60
COL = 312            # the ledger's width; the footage fills the rest
BG = '0x121214'
XF = 0.35            # cross dissolve between shots

ENTRIES = [  # time, day, title, sub lines
    ('09:55', 'Dec 15', 'Blends', ['a square becomes', 'a circle']),
    ('16:55', None, 'Moving around', ['view cube,', 'orbit where you point']),
    ('19:19', None, 'From any picture', ['and back in with', 'a double click']),
    ('22:52', None, 'Components', ['change one,', 'every copy follows']),
    ('01:04', 'Dec 16', 'Parts', ['hide, solo,', 'step inside, move']),
    ('03:02', None, 'On the timeline', ['walls rise, a door', 'swings, wood to glass']),
    ('06:55', None, 'Wedges', ['a line and a square']),
]
# (take file, [(in, out, speed)], ledger entry)
SHOTS = [
    ('blend/blend', [(0.6, 6.3, 1.3), (12.5, 16.4, 1.5)], 0),
    ('moving/moving', [(2.2, 7.0, 1.4), (16.2, 19.2, 1.2)], 1),
    ('door/door', [(1.0, 7.6, 1.8), (9.4, 12.1, 1.3), (13.4, 18.2, 1.8)], 2),
    ('component/component', [(1.8, 7.6, 1.7), (12.8, 16.2, 1.4), (17.3, 19.5, 1.2)], 3),
    ('house/house', [(2.0, 9.2, 1.5)], 4),
    ('house/house-move', [(4.6, 9.4, 1.4)], 4),
    ('timeline/timeline', [(0.9, 6.25, 1.0)], 5),
    ('wedge/wedge', [(0.8, 7.4, 1.5), (7.4, 11.5, 1.4)], 6),
]

def run(args):
    subprocess.run(args, check=True)

def ledger(current, path):
    # Every entry keeps its place whichever is lit, so a dissolve between two
    # ledgers only brightens one and dims another.
    specs = []
    y = 96
    for i, (time, day, title, sub) in enumerate(ENTRIES):
        if day:
            specs.append(f"{day.upper()}|17|semibold|0.55,0.56,0.6,1|44|{y}")
            y += 36
        on = i == current
        a = '1' if on else '0.34'
        specs.append(f"{time}|30|semibold|1,1,1,{a}|44|{y + 26}|mono")
        specs.append(f"{title}|24|{'semibold' if on else 'regular'}|1,1,1,{a}|44|{y + 58}")
        if on:
            for k, line in enumerate(sub):
                specs.append(f"{line}|20|regular|0.80,0.81,0.84,1|44|{y + 88 + k * 26}")
        y += 136
    run([CARD, path, str(COL), str(H)] + specs)

def card(path, lines):
    run([CARD, path, str(W), str(H)] + lines)

def shot(n, take, parts, entry):
    src = f'{R}/modeler-day-{take.split("/")[0]}/{take.split("/")[1]}.mp4'
    led = f'{CUT}/ledger-{entry}.png'
    if not os.path.exists(led): ledger(entry, led)
    fw = W - COL
    chains = [f"[0:v]split={len(parts)}" + ''.join(f'[s{k}]' for k in range(len(parts)))]
    for k, (a, b, sp) in enumerate(parts):
        chains.append(f"[s{k}]trim={a}:{b},setpts=(PTS-STARTPTS)/{sp},fps={FPS},"
                      f"scale={fw}:{H}:force_original_aspect_ratio=decrease:flags=lanczos,"
                      f"pad={fw}:{H}:(ow-iw)/2:(oh-ih)/2:color={BG}[p{k}]")
    joined = ''.join(f'[p{k}]' for k in range(len(parts)))
    fc = ';'.join(chains) + f";{joined}concat=n={len(parts)}:v=1:a=0[f];" \
         f"color=c={BG}:s={W}x{H}:r={FPS}[bg];[bg][f]overlay=x={COL}:y=0:shortest=1[b];" \
         f"[b][1:v]overlay=0:0:shortest=1,format=yuv420p[v]"
    out = f'{CUT}/shot-{n}.mp4'
    run(['ffmpeg', '-y', '-v', 'error', '-i', src, '-loop', '1', '-i', led, '-filter_complex', fc,
         '-map', '[v]', '-c:v', 'libx264', '-crf', '14', '-preset', 'medium', '-r', str(FPS), out])
    return out

def still(n, png, seconds):
    out = f'{CUT}/shot-{n}.mp4'
    run(['ffmpeg', '-y', '-v', 'error', '-f', 'lavfi', '-i', f'color=c={BG}:s={W}x{H}:r={FPS}:d={seconds}',
         '-loop', '1', '-i', png, '-filter_complex', '[0:v][1:v]overlay=0:0:shortest=1,format=yuv420p[v]',
         '-map', '[v]', '-c:v', 'libx264', '-crf', '14', '-preset', 'medium', '-t', str(seconds), out])
    return out

def duration(p):
    return float(subprocess.check_output(['ffprobe', '-v', 'error', '-show_entries', 'format=duration',
                                          '-of', 'csv=p=0', p]).decode().strip())

def main(out):
    card(f'{CUT}/open.png', ["One day in the modeler|84|semibold|1,1,1,1|c|500",
                             "15 December, 09:00 to 16 December, 08:00|32|regular|0.72,0.73,0.77,1|c|575",
                             "Filmed in the app, as it is used|26|regular|0.55,0.56,0.6,1|c|640"])
    card(f'{CUT}/end.png', ["Photonz|96|semibold|1,1,1,1|c|505",
                            "dzearing.github.io/photonz|46|medium|0.62,0.78,1,1|c|590"])
    clips = [still(0, f'{CUT}/open.png', 3.0)]
    for n, (take, parts, entry) in enumerate(SHOTS, start=1):
        clips.append(shot(n, take, parts, entry))
    clips.append(still(len(SHOTS) + 1, f'{CUT}/end.png', 4.0))
    # Cross dissolves between every pair.
    inputs = sum((['-i', c] for c in clips), [])
    fc, last, t = [], '[0:v]', 0.0
    for i in range(1, len(clips)):
        t += duration(clips[i - 1]) - XF
        lab = f'[x{i}]'
        fc.append(f'{last}[{i}:v]xfade=transition=fade:duration={XF}:offset={t:.3f}{lab}')
        last = lab
    run(['ffmpeg', '-y', '-v', 'error'] + inputs + ['-filter_complex', ';'.join(fc), '-map', last,
         '-c:v', 'libx264', '-crf', '16', '-preset', 'slow', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', out])
    print(out, f'{duration(out):.1f}s')

main(sys.argv[1])
