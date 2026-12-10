"""Six short riffs for the music lab, written as MIDI.

An experiment, not product (queue task a-study-music-photonz-composes-itself-played-by):
nothing here is reached from Sources/ or the app's music server. Each riff is a
list of notes (pitch, start beat, length in beats, velocity) plus, for the lead,
pitch bends for its slides. `write_all(out)` writes one .mid per riff.

Run: venv/bin/python Scripts/music-lab/riffs.py <out dir>
"""
from __future__ import annotations

import sys
from dataclasses import dataclass, field
from pathlib import Path

import mido


@dataclass
class Note:
    pitch: int
    start: float  # beats
    length: float  # beats
    velocity: int = 90


@dataclass
class Riff:
    name: str
    title: str
    instrument: str  # words for a model prompt and the page
    program: int  # General MIDI program (0 based); drums use channel 10
    bpm: float
    bars: int
    notes: list[Note]
    drums: bool = False
    # (beat, semitones) pitch bend points for slides, linear between points.
    bends: list[tuple[float, float]] = field(default_factory=list)
    bend_range: float = 2.0
    legato: bool = False
    polyphonic: bool = False

    @property
    def seconds(self) -> float:
        return self.bars * 4 * 60.0 / self.bpm

    def beat_s(self, b: float) -> float:
        return b * 60.0 / self.bpm


def _piano() -> Riff:
    # 92 bpm, 4 bars, C - Am - F - G. Left hand chords on 1 and 3, a right hand
    # melody that repeats notes (E E E D, C C C ...) so variation can be measured.
    n: list[Note] = []
    chords = [[48, 55, 60, 64], [45, 52, 57, 60], [41, 48, 53, 57], [43, 50, 55, 59]]
    for bar, ch in enumerate(chords):
        for half in (0, 2):
            for p in ch:
                n.append(Note(p, bar * 4 + half, 1.9, 70 if half else 78))
    mel = [  # bar 1
        (76, 0, .5), (76, .5, .5), (76, 1, .5), (74, 1.5, .5), (72, 2, 1), (72, 3, .5), (74, 3.5, .5),
        # bar 2
        (76, 4, .5), (76, 4.5, .5), (76, 5, .5), (79, 5.5, .5), (76, 6, 1), (72, 7, 1),
        # bar 3
        (77, 8, .5), (77, 8.5, .5), (77, 9, .5), (76, 9.5, .5), (74, 10, 1), (72, 11, .5), (69, 11.5, .5),
        # bar 4
        (71, 12, .5), (71, 12.5, .5), (74, 13, .5), (71, 13.5, .5), (72, 14, 2)]
    for p, s, l in mel:
        n.append(Note(p, s, l * 0.95, 96))
    return Riff("piano", "Piano: repeated notes over chords", "grand piano", 0, 92, 4, n, polyphonic=True)


def _lead() -> Riff:
    # 110 bpm, 4 bars, a synth lead in A minor with two slides up and one down.
    seq = [(69, 0, 1), (72, 1, .5), (74, 1.5, 1.5), (76, 3, 1),
           (74, 4, .5), (72, 4.5, .5), (69, 5, 2), (67, 7, 1),
           (69, 8, 1), (72, 9, .5), (74, 9.5, .5), (76, 10, 1), (79, 11, 1),
           (76, 12, 1), (74, 13, 1), (69, 14, 2)]
    n = [Note(p, s, l * 0.98, 100) for p, s, l in seq]
    # Slides: into bar 2's held A from G (beat 5 the note is written as A; the
    # bend starts it 2 semitones flat and slides up over a quarter beat), and a
    # slide down at the end of bar 3 (79 falls to 77 over the last half beat).
    bends = [(0, 0), (4.99, 0), (5.0, -2), (5.25, 0), (11.4, 0), (11.95, -2), (12.0, 0), (16, 0)]
    return Riff("lead", "Synth lead with slides", "analog mono synth lead", 81, 110, 4, n, bends=bends, legato=True)


def _bass() -> Riff:
    # 100 bpm, 4 bars of eighths in E minor, repeated roots for variation.
    pat = [40, 40, 52, 40, 43, 40, 45, 47,
           40, 40, 52, 40, 50, 48, 47, 43,
           36, 36, 48, 36, 43, 36, 45, 43,
           38, 38, 50, 38, 42, 45, 47, 50]
    n = [Note(p, i * .5, .45, 95 if i % 2 == 0 else 82) for i, p in enumerate(pat)]
    return Riff("bass", "Bass line in eighths", "electric bass guitar, fingered", 33, 100, 4, n)


def _strings() -> Riff:
    # 72 bpm, 4 bars, a legato cello-range line, each note overlapping the next.
    seq = [(55, 0, 2), (57, 2, 1), (59, 3, 1), (60, 4, 3), (59, 7, 1),
           (57, 8, 2), (55, 10, 1), (53, 11, 1), (52, 12, 4)]
    n = [Note(p, s, l + 0.08, 80) for p, s, l in seq]
    return Riff("strings", "Cello line, legato", "solo cello, legato bowing", 42, 72, 4, n, legato=True)


def _guitar() -> Riff:
    # 96 bpm, 4 bars of fingerpicked arpeggios, notes ringing over each other.
    shapes = [[48, 55, 60, 64], [45, 52, 57, 60], [41, 48, 53, 57], [43, 50, 55, 59]]
    order = [0, 2, 1, 3, 2, 1, 3, 2]
    n = []
    for bar, sh in enumerate(shapes):
        for i, k in enumerate(order):
            n.append(Note(sh[k], bar * 4 + i * .5, 1.5, 88 if i % 2 == 0 else 74))
    return Riff("guitar", "Fingerpicked acoustic guitar", "steel string acoustic guitar, fingerpicked", 25, 96, 4, n, polyphonic=True)


def _drums() -> Riff:
    # 100 bpm, 4 bars: kick, snare on 2 and 4, closed hats in eighths, an open
    # hat and a fill in bar 4. General MIDI drum map.
    K, S, H, O, T1, T2 = 36, 38, 42, 46, 48, 45
    n = []
    for bar in range(4):
        b = bar * 4
        for i in range(8):
            if bar == 3 and i >= 6:
                continue
            n.append(Note(O if (i == 7 and bar == 1) else H, b + i * .5, .25, 80 if i % 2 == 0 else 60))
        n += [Note(K, b, .25, 110), Note(K, b + 2.5, .25, 96), Note(S, b + 1, .25, 105), Note(S, b + 3, .25, 108)]
        if bar % 2 == 1:
            n.append(Note(K, b + 1.75, .25, 80))
    n += [Note(T1, 15, .25, 100), Note(T1, 15.25, .25, 92), Note(T2, 15.5, .25, 100), Note(T2, 15.75, .25, 96)]
    return Riff("drums", "Drum groove with a fill", "acoustic drum kit", 0, 100, 4, n, drums=True, polyphonic=True)


RIFFS: list[Riff] = [_piano(), _lead(), _bass(), _strings(), _guitar(), _drums()]


def write_midi(r: Riff, path: Path) -> None:
    tpb = 480
    mf = mido.MidiFile(ticks_per_beat=tpb)
    tr = mido.MidiTrack()
    mf.tracks.append(tr)
    ch = 9 if r.drums else 0
    tr.append(mido.MetaMessage("set_tempo", tempo=mido.bpm2tempo(r.bpm), time=0))
    tr.append(mido.MetaMessage("track_name", name=r.title, time=0))
    if not r.drums:
        tr.append(mido.Message("program_change", program=r.program, channel=ch, time=0))
    ev: list[tuple[int, int, mido.Message]] = []
    for n in r.notes:
        on = int(round(n.start * tpb))
        off = int(round((n.start + n.length) * tpb))
        ev.append((on, 1, mido.Message("note_on", note=n.pitch, velocity=n.velocity, channel=ch)))
        ev.append((off, 0, mido.Message("note_off", note=n.pitch, velocity=0, channel=ch)))
    if r.bends:
        # Sample the linear bend curve every 1/32 beat where it moves.
        step = tpb // 32
        last = None
        for t in range(0, int(r.bars * 4 * tpb), step):
            v = bend_at(r, t / tpb)
            pw = max(-8192, min(8191, int(round(v / r.bend_range * 8192))))
            if pw != last:
                ev.append((t, 2, mido.Message("pitchwheel", pitch=pw, channel=ch)))
                last = pw
    ev.sort(key=lambda e: (e[0], e[1]))
    now = 0
    for t, _, m in ev:
        tr.append(m.copy(time=t - now))
        now = t
    tr.append(mido.MetaMessage("end_of_track", time=0))
    mf.save(path)


def bend_at(r: Riff, beat: float) -> float:
    pts = r.bends
    if not pts:
        return 0.0
    for (b0, v0), (b1, v1) in zip(pts, pts[1:]):
        if b0 <= beat <= b1:
            return v0 if b1 == b0 else v0 + (v1 - v0) * (beat - b0) / (b1 - b0)
    return pts[-1][1]


def write_all(out: Path) -> list[Path]:
    out.mkdir(parents=True, exist_ok=True)
    paths = []
    for r in RIFFS:
        p = out / f"{r.name}.mid"
        write_midi(r, p)
        paths.append(p)
    return paths


if __name__ == "__main__":
    for p in write_all(Path(sys.argv[1] if len(sys.argv) > 1 else "riffs")):
        print(p)
