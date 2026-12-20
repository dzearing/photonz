// The waltz the music box plays, written for this film. One list of notes is
// both the sound (music-box-tune.py) and the pins on the cylinder
// (music-box.mjs), so what is heard is what is seen.

/** The comb, low on the left. */
export const COMB = ["A4", "B4", "D5", "E5", "F#5", "G5", "A5", "B5", "C#6", "D6", "E6", "F#6", "G6", "A6", "B6", "C#7", "D7", "F#7"];
// [beat, note, loudness]: three beats a bar, D G A7 D, Bm Em A7 and then the
// D that never comes.
export const NOTES = [
  [0, "F#6", 1], [0, "D5", .7], [1, "E6", .7], [1, "A5", .45], [1.5, "F#6", .8], [2, "A6", .9], [2, "F#5", .45],
  [3, "B6", 1], [3, "B4", .7], [4, "D5", .45], [4.5, "G5", .45], [5, "G6", .8], [5, "D6", .4],
  [6, "A6", 1], [6, "A4", .7], [7, "G6", .75], [7, "E5", .45], [7.5, "E6", .75], [8, "C#6", .85], [8, "G5", .4],
  [9, "F#6", 1], [9, "D5", .7], [9.5, "F#5", .4], [10, "A5", .45], [10.5, "D6", .5], [11, "F#7", .5], [11.5, "D7", .45],
  [12, "F#6", .95], [12, "B4", .7], [13, "E6", .7], [13, "F#5", .45], [13.5, "F#6", .75], [14, "B6", .9], [14, "D6", .4],
  [15, "G6", .95], [15, "E5", .65], [16, "G5", .42], [16.5, "B5", .42], [17, "E6", .75],
  [18, "G6", .8], [18, "A4", .6], [19, "E6", .7], [19, "G5", .4], [20, "C#6", .85],
];
export const LAST = [21, "D6", .9];

// The spring: an even speed, then it runs down and stops a hair before the last pin lets go.
export const START = 4.9, SPEED = 1.95, EASY = 13, STOP = 20.86;
const T1 = START + EASY / SPEED, RUN = 2 * (STOP - EASY) / SPEED;
export const STOPPED = T1 + RUN;
/** How far the cylinder has come at `t`, in beats (it starts 1.6 beats early). */
export const beatAt = (t) => {
  const t0 = START - 1.6 / SPEED;
  if (t <= t0 - 0.3) return -1.6;
  if (t < t0 + 0.3) { const u = (t - t0 + 0.3) / 0.6; return -1.6 + SPEED * 0.3 * u * u; }
  if (t <= T1) return (t - START) * SPEED;
  const u = Math.min(1, (t - T1) / RUN);
  return EASY + SPEED * RUN * (u - u * u / 2);
};
/** When beat `b` comes. */
export const timeOf = (b) => { if (b <= EASY) return START + b / SPEED; const k = (b - EASY) / (SPEED * RUN); return T1 + RUN * (1 - Math.sqrt(Math.max(0, 1 - 2 * k))); };
export const LID = { opens: [2.9, 5.3], shuts: [20.9, 23.6] }, WIND = [0.35, 0.95, 1.55], LAST_AT = 25.3, LENGTH = 29.5;

if (process.argv[1]?.endsWith("music-box-tune.mjs")) console.log(JSON.stringify({ length: LENGTH, wind: WIND, lid: LID, stopped: STOPPED,
  notes: NOTES.map(([b, n, v]) => [+timeOf(b).toFixed(4), n, v]), last: [LAST_AT, LAST[1], LAST[2]] }));
