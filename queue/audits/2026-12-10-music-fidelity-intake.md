# Music fidelity, intake measurements (2026-12-10)

Script: `queue/audits/2026-12-10-music-fidelity-metrics.py` (music-tools env python). Columns: RMS dBFS, peak dBFS, median 50 ms crest (dB), loudness range proxy (3 s windows, p95 - p10), energy share above 8, 12, 16 kHz (dB of total), highest frequency within 40 dB of the 200 Hz to 2 kHz mean, side/mid level.

## Same take, Stable Audio 3 medium raw vs our master (seed 11, 30 s)

| file | rms | crest | LRA | >8k | >12k | >16k | cut-40 |
|---|---|---|---|---|---|---|---|
| electronic raw (8 steps) | -17.2 | 9.7 | 1.4 | -18.0 | -27.9 | -42.4 | 18.5k |
| electronic mastered | -13.0 | 9.8 | 1.2 | -20.2 | -30.2 | -45.1 | 17.5k |
| epic raw (8 steps) | -14.9 | 9.4 | 9.0 | -31.3 | -40.6 | -51.2 | 16.0k |
| epic mastered | -10.7 | 8.5 | 3.6 | -32.1 | -39.6 | -49.7 | 16.0k |
| piano raw (8 steps) | -20.4 | 8.5 | 4.1 | -59.3 | -64.1 | -68.6 | 4.2k |
| piano mastered | -19.5 | 8.2 | 4.1 | -60.4 | -63.3 | -67.8 | 3.4k |

## Pro sizzle references (cache refs-sizzle, YouTube sourced so their top is codec limited)

>8k from -12.7 to -20.6 dB on five of six (one lo-fi outlier at -63.8); RMS -12.6 to -21.1; cut-40 17.9 to 20.1 kHz.

## Ten recent takes the app made (2026-12-09)

>8k -31.6 to -34.3 dB, 12 to 20 dB under the references; RMS -15.4 to -18.1.

## Exports

Reels exported by the app carry AAC at 128 to 165 kbps (VideoExporter.writeSound uses AVAssetExportPresetAppleM4A at its default rate). Bundled presets are AAC 258 kbps.

## Read

* Muffled starts in the model (piano almost nothing over 4 kHz; epic 10 to 15 dB dark) and the master takes a further 1 to 2 dB off the top on electronic.
* Over-compressed is ours: the master took the epic take's loudness range from 9.0 to 3.6 dB and made it louder than every reference (-10.7 RMS).
* A research pass (same day) found the fit-to-length step on presets loses 10 to 25 dB above 9 kHz on ambient 15/30/45 s fits against their source (presets/listen-2026-12-02/fits), and that prompts never use Stability's recommended tag format (TrackType / VocalType: Instrumental / Genre / Instruments).
