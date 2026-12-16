#!/usr/bin/env python3
"""Builds the filmed shot walks for the reel of the modeler's day
(2026-12-15 09:00 to 2026-12-16 08:00) out of the walks that proved each
feature, so the footage is the feature exactly as its walk drives it.

Each shot: the source walk's steps up to `start` run unfilmed (setup), then a
take rolls (filmStart) until `stop`; inside the take stills and descriptions
are left out (a still is a pause in the film), waits run on the clock and are
held long enough to read, and pointer steps travel at a hand's pace (the
harness does that by itself while a take rolls).

    python3 Scripts/playtest/reels/make-modeler-day-walks.py
    Scripts/playtest.sh Scripts/playtest/reels/modeler-day-<shot>.json --no-build
"""
import json, os, copy

HERE = os.path.dirname(os.path.abspath(__file__))
WALKS = os.path.dirname(HERE)

def load(name):
    with open(os.path.join(WALKS, name + '.json')) as f:
        return json.load(f)

def film(steps, start, stop, take, extra_before=(), extra_after=(), hold=0.7, pace=None):
    out = []
    for i, s in enumerate(steps):
        s = copy.deepcopy(s)
        if i == start:
            out.extend(extra_before)
            out.append({"do": "filmStart", "name": take, "fps": 60})
            out.append({"do": "wait", "seconds": 0.8, "onTheClock": True})
        inside = start <= i < stop
        if i >= stop:
            break
        if inside:
            if s["do"] in ("snapshot", "describe", "filmWindow"):
                if s["do"] == "filmWindow" and "press" in s:
                    out.append({"do": "press", "control": s["press"]})
                    out.append({"do": "wait", "seconds": 1.0, "onTheClock": True})
                continue
            if s["do"] == "wait":
                s = {"do": "wait", "seconds": max(s.get("seconds", 0.3), hold), "onTheClock": True}
            if pace and s["do"] in pace:
                s["seconds"] = pace[s["do"]]
        out.append(s)
    out.extend(extra_after)
    out.append({"do": "wait", "seconds": 1.0, "onTheClock": True})
    out.append({"do": "filmStop", "name": take})
    return out

def write(name, seed, setup, steps):
    setup = dict(setup)
    setup["shown"] = True
    walk = {"out": "/tmp/photonz-playtest/reels/" + name, "clock": 400,
            "seed": seed, "setup": setup, "steps": steps}
    with open(os.path.join(HERE, name + '.json'), 'w') as f:
        json.dump(walk, f, indent=1)
        f.write('\n')
    print('wrote', name)

def index(steps, pred, after=0):
    for i, s in enumerate(steps):
        if i >= after and pred(s):
            return i
    raise SystemExit('no step matched')

# 1. From a picture's tool bar into the modelling view, and back in by a double click.
door = load('modeler-door-walk')
s = door['steps']
start = index(s, lambda x: x.get('do') == 'move' and x.get('control') == '3D Model')
stop = index(s, lambda x: x.get('do') == 'press' and x.get('control') == 'Done', after=start + 26)
write('modeler-day-door', 'Filmed: a new picture, the 3D Model entry at the end of its tool bar, two clicks and a push-pull make a block, Done, and a double click on the block steps back in. From modeler-door-walk.',
      door['setup'], film(s, start, stop, 'door', hold=0.9))

# 2. A square blends into a circle along a U drawn with the Pen (Follow Path).
blend = load('modeler-follow-path-blend-walk')
s = blend['steps']
start = index(s, lambda x: x.get('do') == 'key' and x.get('key') == 'u')
stop = index(s, lambda x: x.get('do') == 'shortcut' and x.get('menuItem') == 'Undo', after=start)
steps = film(s, start, stop, 'blend', hold=0.8,
             extra_after=[{"do": "modelerGesture", "gesture": "scroll", "at": [700, 460], "by": [-150, -30],
                           "seconds": 2.2, "keepsModelInView": True}])
write('modeler-day-blend', 'Filmed: Follow Path (U), the square, then the U: one tube turning from the square into the circle, then the view turned round it. From modeler-follow-path-blend-walk.',
      blend['setup'], steps)

# 3. A line and a square make a wedge.
wedge = load('modeler-follow-path-wedge-walk')
s = wedge['steps']
start = index(s, lambda x: x.get('do') == 'key' and x.get('key') == 'u')
stop = index(s, lambda x: x.get('do') == 'agentTool' and 'front' in x.get('arguments', ''), after=start)
steps = film(s, start, stop, 'wedge', hold=0.8,
             extra_after=[{"do": "modelerGesture", "gesture": "scroll", "at": [700, 460], "by": [170, 20],
                           "seconds": 2.2, "keepsModelInView": True}])
write('modeler-day-wedge', 'Filmed: Follow Path from a line to a square makes a wedge, its sharp edge the line, and the view turned round it. From modeler-follow-path-wedge-walk.',
      wedge['setup'], steps)

# 4. The view cube and orbiting about the point under the pointer.
around = load('modeler-moving-around-walk')
s = around['steps']
start = index(s, lambda x: x.get('do') == 'windowClick' and x.get('on') == 'View Cube Top')
stop = index(s, lambda x: x.get('do') == 'modelerGesture' and 'modifiers' in x, after=start)
pace = {"modelerGesture": 1.6}
around['steps'] = [x for x in around['steps'] if x.get('control') != 'Moving Around']
s = around['steps']
start = index(s, lambda x: x.get('do') == 'windowClick' and x.get('on') == 'View Cube Top')
stop = index(s, lambda x: x.get('do') == 'modelerGesture' and 'modifiers' in x, after=start)
write('modeler-day-moving', 'Filmed: the view cube\'s Top, Home and Front, then two fingers orbit the house about the point under the pointer. From modeler-moving-around-walk.',
      {k: v for k, v in around['setup'].items() if k != 'firstModelling'}, film(s, start, stop, 'moving', hold=0.9, pace=pace))

# 5. The house of parts: hide the roof, solo the ground floor, step into a wall, move the upper floor.
house = load('modeler-parts-house-walk')
s = house['steps']
start = index(s, lambda x: x.get('do') == 'press' and x.get('control') == 'Visibility' and x.get('in') == 'Roof')
stop = index(s, lambda x: x.get('do') == 'agentTool' and 'hide_rest_of_model' in x.get('arguments', ''), after=start)
steps = film(s, start, stop, 'house', hold=0.9)
# The upper floor moved up, as its own take.
mstart = index(s, lambda x: x.get('do') == 'press' and x.get('control') == 'Upper Floor')
mstop = index(s, lambda x: x.get('do') == 'shortcut' and x.get('menuItem') == 'Undo', after=mstart)
setup_part = [x for x in s[stop:mstart] if x.get('do') not in ('snapshot', 'describe')]
steps = steps + setup_part + film(s[mstart:mstop + 1], 0, mstop - mstart, 'house-move', hold=0.9)
write('modeler-day-house', 'Filmed: the house built of parts. The Roof\'s eye hides it, Option on Ground Floor\'s eye shows it alone and then everything, a double click on Wall East steps into it and a window is cut; then the Upper Floor is moved up. From modeler-parts-house-walk.',
      house['setup'], steps)

# 6. A window component: copies made with Option Move and x3, one changed, all change.
comp = load('modeler-component-copies-walk')
s = comp['steps']
start = index(s, lambda x: x.get('do') == 'key' and x.get('key') == 'm')
stop = index(s, lambda x: x.get('do') == 'press' and x.get('control') == 'Window 4')
frame_wall = [{"do": "agentTool", "tool": "run_command", "arguments": json.dumps({"command": "modeler_frame_all"})},
              {"do": "wait", "seconds": 0.8}]
write('modeler-day-component', 'Filmed: a window made a component, copied along the wall with Option Move and x3, then one copy pushed deeper and every copy follows. From modeler-component-copies-walk.',
      comp['setup'], film(s, start, stop, 'component', hold=0.9, extra_before=frame_wall))

# 7. On the timeline: the house assembles itself, the door swings open, the
# roof goes from wood to glass, under real light.
keys = load('model-shape-keys-house-assembles-walk')
s = keys['steps']
build = s[:index(s, lambda x: x.get('do') == 'agentTool' and 'set_playhead' in x.get('tool', ''))]
build = [x for x in build if x.get('do') not in ('snapshot', 'describe')]
looks = [
    {"do": "agentTool", "tool": "key_part", "arguments": json.dumps({"layer": "$picked", "part": "Roof", "property": "material",
        "keys": [{"seconds": 3.4, "value": "varnished-wood", "curve": "Ease In Out"}, {"seconds": 4.6, "value": "clear-glass"}]})},
    {"do": "wait", "seconds": 0.4},
    {"do": "agentTool", "tool": "set_light", "arguments": json.dumps({"on": True, "kind": "sun", "angle": 130, "altitude": 45, "environment": "studio"})},
    {"do": "wait", "seconds": 1.0},
    # The house large in the frame and unpicked, so nothing but the house moves.
    {"do": "agentTool", "tool": "set_layer", "arguments": json.dumps({"layer": "$picked", "x": 260, "y": 60, "width": 1400, "height": 931})},
    {"do": "wait", "seconds": 0.6},
    {"do": "key", "key": "escape"},
    {"do": "wait", "seconds": 0.3},
    {"do": "agentTool", "tool": "set_playhead", "arguments": json.dumps({"seconds": 0})},
    {"do": "wait", "seconds": 1.5, "onTheClock": True},
]
play = [
    {"do": "filmStart", "name": "timeline", "fps": 60},
    {"do": "wait", "seconds": 0.8, "onTheClock": True},
    {"do": "action", "action": "videoPlay"},
    {"do": "wait", "seconds": 4.95, "onTheClock": True},
    {"do": "action", "action": "videoPause"},
    {"do": "wait", "seconds": 0.8, "onTheClock": True},
    {"do": "filmStop", "name": "timeline"},
]
write('modeler-day-timeline', 'Filmed: a video holding the house of parts, keyed on the timeline: the floor and walls rise by push-pull, the roof drops on and fades in, the door swings open on its hinge, and the roof turns from varnished wood to clear glass, played under real light. From model-shape-keys-house-assembles-walk and model-part-looks-door-roof-walk.',
      keys['setup'], build + looks + play)
