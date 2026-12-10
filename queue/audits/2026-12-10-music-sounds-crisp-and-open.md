# Music crisp and open: stage by stage (2026-12-10)

Task: music-sounds-crisp-and-open-our-processing-stops. Scripts: `Scripts/music-model/stage_study.py` (every stage, seed 11, 30 s, peak at 20 s for genres that build), `prompt_study.py` (wording), `listen_set.py` (the Listen round). Audio and JSON under `~/Library/Caches/photonz-music-quality/{stages,prompts,listen}-2026-12-10`. LUFS and LRA are EBU (master.integrated, master.lra_of); >8k, >12k, >16k are each band's share of the whole (dB); cut-40 the highest frequency within 40 dB of the 200 Hz to 2 kHz mean.

## Where the top and the life went (before this task)

| electronic | LUFS | LRA | crest | >8k | >12k | >16k | cut-40 |
|---|---|---|---|---|---|---|---|
| model | -13.3 | 4.7 | 9.7 | -16.1 | -21.1 | -28.4 | 22.1k |
| aligned | -12.6 | 2.2 | 9.5 | -15.7 | -20.6 | -27.9 | 22.1k |
| stems added back | -12.6 | 2.2 | 9.5 | -15.7 | -20.6 | -27.9 | 22.1k |
| arranged | -14.7 | 7.4 | 10.6 | -13.6 | -18.2 | -24.7 | 22.1k |
| stretched 3% (linear) | -15.0 | 7.6 | 10.4 | -15.6 | -21.4 | -29.1 | 22.1k |
| master: EQ | -17.5 | 7.8 | 9.9 | -21.6 | -26.5 | -33.0 | 22.1k |
| master: compressor | -17.9 | 7.3 | 9.9 | -21.5 | -26.4 | -32.8 | 22.1k |
| master: width | -18.2 | 7.3 | 9.9 | -21.5 | -26.4 | -32.8 | 22.1k |
| master: limiter (whole master) | -10.3 | 7.8 | 9.2 | -21.5 | -26.1 | -31.6 | 22.1k |
| 16 bit file | -10.3 | 7.8 | 9.2 | -21.5 | -26.1 | -31.6 | 22.1k |
| AAC 128k (old export) | -10.4 | 7.8 | 9.2 | -21.9 | -27.1 | -36.7 | 17.5k |
| AAC 256k (new export) | -10.3 | 7.8 | 9.2 | -21.7 | -26.3 | -31.8 | 22.1k |

| epic | LUFS | LRA | crest | >8k | >12k | >16k | cut-40 |
|---|---|---|---|---|---|---|---|
| model | -13.6 | 2.7 | 8.6 | -23.9 | -30.4 | -40.3 | 19.6k |
| aligned | -13.3 | 1.5 | 8.9 | -23.2 | -29.6 | -39.8 | 19.6k |
| stems added back | -13.3 | 1.5 | 8.9 | -23.2 | -29.6 | -39.8 | 19.6k |
| arranged | -15.6 | 5.2 | 9.9 | -20.4 | -25.3 | -31.1 | 22.0k |
| stretched 3% (linear) | -15.7 | 5.1 | 9.8 | -22.6 | -29.0 | -36.7 | 22.1k |
| master: EQ | -18.8 | 7.9 | 9.2 | -32.2 | -38.9 | -44.8 | 19.1k |
| master: compressor | -19.1 | 7.3 | 9.2 | -32.0 | -38.7 | -44.5 | 19.3k |
| master: width | -19.1 | 7.0 | 9.2 | -32.0 | -38.7 | -44.5 | 19.3k |
| master: limiter (whole master) | -9.6 | 6.0 | 7.3 | -31.4 | -37.6 | -43.2 | 19.8k |
| 16 bit file | -9.6 | 6.0 | 7.3 | -31.4 | -37.6 | -43.2 | 19.8k |
| AAC 128k (old export) | -9.6 | 6.0 | 7.5 | -31.4 | -38.5 | -51.3 | 16.4k |
| AAC 256k (new export) | -9.6 | 6.0 | 7.3 | -31.5 | -37.8 | -43.2 | 19.3k |

| piano | LUFS | LRA | crest | >8k | >12k | >16k | cut-40 |
|---|---|---|---|---|---|---|---|
| model | -19.5 | 7.0 | 8.3 | -60.5 | -63.9 | -67.4 | 2.7k |
| aligned | -19.5 | 7.0 | 8.3 | -60.5 | -63.9 | -67.4 | 2.7k |
| stems added back | -19.5 | 7.0 | 8.3 | -60.5 | -63.9 | -67.4 | 2.7k |
| arranged | -19.3 | 7.8 | 8.3 | -60.8 | -64.2 | -67.6 | 2.7k |
| stretched 3% (linear) | -19.3 | 7.7 | 8.3 | -63.1 | -67.6 | -72.0 | 2.6k |
| master: EQ | -21.5 | 6.3 | 7.8 | -63.2 | -67.3 | -70.7 | 3.2k |
| master: compressor | -27.9 | 6.3 | 7.8 | -61.7 | -65.6 | -69.1 | 3.2k |
| master: width | -27.4 | 6.6 | 7.8 | -61.7 | -65.6 | -69.1 | 3.2k |
| master: limiter (whole master) | -13.8 | 5.1 | 7.8 | -60.7 | -64.6 | -68.0 | 3.2k |
| 16 bit file | -13.8 | 5.1 | 7.8 | -60.7 | -64.6 | -68.0 | 3.2k |
| AAC 128k (old export) | -13.8 | 5.1 | 7.8 | -61.4 | -66.8 | -79.4 | 3.2k |
| AAC 256k (new export) | -13.8 | 5.1 | 7.8 | -61.0 | -65.1 | -68.8 | 3.2k |

| ambient | LUFS | LRA | crest | >8k | >12k | >16k | cut-40 |
|---|---|---|---|---|---|---|---|
| model | -16.7 | 5.8 | 7.9 | -21.1 | -24.5 | -29.6 | 20.2k |
| aligned | -16.7 | 5.8 | 7.9 | -21.1 | -24.5 | -29.6 | 20.2k |
| stems added back | -16.7 | 5.8 | 7.9 | -21.1 | -24.5 | -29.6 | 20.2k |
| arranged | -16.7 | 5.8 | 7.9 | -21.0 | -24.5 | -29.6 | 20.2k |
| stretched 3% (linear) | -16.8 | 5.6 | 7.8 | -23.6 | -28.0 | -34.8 | 18.8k |
| master: EQ | -16.8 | 6.1 | 7.9 | -39.4 | -44.6 | -49.6 | 10.9k |
| master: compressor | -19.4 | 4.1 | 7.9 | -39.1 | -44.2 | -49.2 | 10.9k |
| master: width | -20.3 | 4.4 | 7.9 | -39.1 | -44.2 | -49.2 | 10.9k |
| master: limiter (whole master) | -12.6 | 4.5 | 7.9 | -39.1 | -44.1 | -49.1 | 10.9k |
| 16 bit file | -12.6 | 4.5 | 7.9 | -39.1 | -44.1 | -49.1 | 10.9k |
| AAC 128k (old export) | -12.6 | 4.4 | 7.9 | -39.3 | -44.8 | -51.9 | 10.9k |
| AAC 256k (new export) | -12.6 | 4.4 | 7.9 | -39.2 | -44.3 | -49.3 | 10.9k |

| dance | LUFS | LRA | crest | >8k | >12k | >16k | cut-40 |
|---|---|---|---|---|---|---|---|
| model | -12.8 | 3.6 | 9.7 | -17.0 | -22.0 | -29.8 | 22.1k |
| aligned | -12.3 | 1.3 | 9.7 | -16.5 | -21.3 | -28.9 | 22.1k |
| stems added back | -12.3 | 1.3 | 9.7 | -16.5 | -21.3 | -28.9 | 22.1k |
| arranged | -14.4 | 6.2 | 10.4 | -14.0 | -18.4 | -25.0 | 22.1k |
| stretched 3% (linear) | -14.7 | 6.2 | 10.3 | -16.1 | -21.7 | -29.7 | 22.1k |
| master: EQ | -18.0 | 7.8 | 9.8 | -21.5 | -26.8 | -33.4 | 22.0k |
| master: compressor | -18.0 | 7.8 | 9.8 | -21.5 | -26.8 | -33.4 | 22.0k |
| master: width | -18.6 | 8.3 | 9.8 | -21.5 | -26.8 | -33.4 | 22.0k |
| master: limiter (whole master) | -14.1 | 8.0 | 9.8 | -21.2 | -26.6 | -33.2 | 22.0k |
| 16 bit file | -14.1 | 8.0 | 9.8 | -21.2 | -26.6 | -33.2 | 22.0k |
| AAC 128k (old export) | -14.2 | 8.0 | 9.8 | -21.4 | -27.1 | -38.3 | 17.2k |
| AAC 256k (new export) | -14.2 | 8.0 | 9.7 | -21.3 | -26.7 | -33.4 | 22.0k |

## Stages that moved by more than the bar (1 dB over 8 kHz, 30 % of the range)

* **Model**: piano comes out with nothing over about 3 kHz (cut-40 2.7k); the other four come out BRIGHTER than their genre's library references over 8 kHz. Not ours to fix in processing.
* **Aligned / stems**: the stems add back exactly (0.0 dB everywhere). Aligning lowers LRA because it cuts the take to 30 s around the moment, not a squeeze; the arrangement then widens it again (2.2 -> 7.4 LU on electronic).
* **Stretch to land an ending** (compose.stretched, only when a take rings out early): linear interpolation, -2.0 to -3.5 dB over 8 kHz on all five. FIXED: band limited (compose.slower), 0.2 to 0.5 dB, which is the 3 per cent shift down itself.
* **Master EQ**: -8 dB over 8 kHz on electronic, -12 on epic, -18 on ambient. JUSTIFIED: it lands each genre on its references' air band (within 1.5 dB of the median of its two library cues). The open top below puts that to the ear.
* **Master limiter on piano**: 7.8 -> 5.1 LU (65 per cent of the take's range). FIXED: master.RANGE_KEEP (0.7): the leveller and the limiter stop where the range would fall under 70 per cent of what the take brought, the clipper rungs held to the same keep. After: 6.5 LU at the same -13.8 LUFS.
* **Video export**: AAC 128k (AVAssetExportPresetAppleM4A at its default rate) took 4 to 12 dB over 16 kHz and moved true peak up to -0.1 dBFS. FIXED: MusicQualitySound, AAC 256 kbps 48 kHz stereo (AudioMixdownFidelityTests: 77 kbps -> 256, an 18 kHz line 10.6 dB down -> within 3 dB).
* **Fit to length** (presets and takes, MusicPresetRender): copies samples. The research finding (ambient 15/30/45 s fits 10 to 25 dB dark) is a measuring artifact: per second the fits match the source within 1 dB; the 20 s source has a 2 s bright opening the shorter fits start after. The app's own electronic, fun and energetic fits of 2026-12-09 read within 1.2 dB of their source over 8 kHz.

## After, same seeds

| electronic | LUFS | LRA | crest | >8k | >16k |
|---|---|---|---|---|---|
| arranged | -14.7 | 7.4 | 10.6 | -13.6 | -24.7 |
| stretched 3% (band limited) | -14.7 | 7.4 | 10.5 | -13.8 | -25.4 |
| master: limiter (whole master) | -10.3 | 7.8 | 9.2 | -21.5 | -31.6 |
| AAC 256k (new export) | -10.3 | 7.8 | 9.2 | -21.7 | -31.8 |

| epic | LUFS | LRA | crest | >8k | >16k |
|---|---|---|---|---|---|
| arranged | -15.6 | 5.2 | 9.9 | -20.4 | -31.1 |
| stretched 3% (band limited) | -15.6 | 5.2 | 9.8 | -20.8 | -32.8 |
| master: limiter (whole master) | -9.6 | 6.0 | 7.3 | -31.4 | -43.2 |
| AAC 256k (new export) | -9.6 | 6.0 | 7.3 | -31.5 | -43.2 |

| piano | LUFS | LRA | crest | >8k | >16k |
|---|---|---|---|---|---|
| arranged | -19.3 | 7.8 | 8.3 | -60.8 | -67.6 |
| stretched 3% (band limited) | -19.3 | 7.7 | 8.3 | -60.9 | -68.0 |
| master: limiter (whole master) | -13.8 | 6.5 | 7.8 | -62.7 | -70.1 |
| AAC 256k (new export) | -13.8 | 6.5 | 7.8 | -63.1 | -71.6 |

| ambient | LUFS | LRA | crest | >8k | >16k |
|---|---|---|---|---|---|
| arranged | -16.7 | 5.8 | 7.9 | -21.0 | -29.6 |
| stretched 3% (band limited) | -16.8 | 5.7 | 7.8 | -21.5 | -31.5 |
| master: limiter (whole master) | -12.6 | 5.3 | 7.9 | -39.2 | -49.3 |
| AAC 256k (new export) | -12.6 | 5.3 | 8.0 | -39.3 | -49.4 |

| dance | LUFS | LRA | crest | >8k | >16k |
|---|---|---|---|---|---|
| arranged | -14.4 | 6.2 | 10.4 | -14.0 | -25.0 |
| stretched 3% (band limited) | -14.5 | 6.2 | 10.3 | -14.2 | -26.1 |
| master: limiter (whole master) | -14.1 | 8.0 | 9.8 | -21.2 | -33.2 |
| AAC 256k (new export) | -14.2 | 8.0 | 9.7 | -21.3 | -33.4 |

## Prompts: today's words against Stability's tag format

Same words sorted into TrackType / VocalType / Genre / Instruments / Moods / Key / BPM, four seeds each (11, 18, 25, 32), model only, mean:

| genre | format | LRA | >8k | >12k | >16k | cut-40 |
|---|---|---|---|---|---|---|
| electronic | today | 4.6 | -15.7 | -20.7 | -27.7 | 22.1k |
| electronic | tags | 3.9 | -15.9 | -22.2 | -29.8 | 22.1k |
| epic | today | 4.6 | -22.0 | -28.5 | -37.2 | 20.4k |
| epic | tags | 6.8 | -26.0 | -30.0 | -37.2 | 20.9k |
| piano | today | 7.3 | -59.5 | -62.8 | -65.9 | 3.4k |
| piano | tags | 6.4 | -59.8 | -63.5 | -66.8 | 3.6k |
| ambient | today | 9.1 | -53.9 | -58.8 | -63.9 | 8.5k |
| ambient | tags | 6.2 | -63.0 | -66.9 | -71.1 | 3.0k |
| dance | today | 3.7 | -17.2 | -22.8 | -30.5 | 22.1k |
| dance | tags | 3.5 | -19.2 | -25.5 | -34.2 | 22.0k |

The tag format is no brighter on any genre (epic 4 dB darker over 8 kHz, ambient 9, dance 2) and no wider. Today's wording stays.

## Ten cues as a finished video carries them

Full pipeline (compose.compose, one take, seed 11), master before (git HEAD) + AAC 128k against master after + AAC 256k, and the open top (master.TOP_CUT_MOST = -4) + AAC 256k:

| genre | raw LRA | before LRA | after LRA | after/raw | after LUFS | ref LUFS | after >8k | open >8k | before >16k | after >16k | before peak | after peak |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| epic | 5.3 | 6.6 | 6.6 | 125% | -10.0 | -7.9 | -31.9 | -23.3 | -49.8 | -42.8 | -0.2 | -1.0 |
| dark-epic | 8.5 | 10.2 | 10.2 | 120% | -12.3 | -12.1 | -33.0 | -17.6 | -50.2 | -42.9 | -0.7 | -1.0 |
| emotional-epic | 3.8 | 3.6 | 3.6 | 95% | -10.8 | -10.4 | -28.1 | -24.3 | -43.7 | -37.0 | -0.4 | -1.0 |
| tense-epic | 8.3 | 6.5 | 6.5 | 78% | -13.2 | -13.2 | -30.3 | -20.3 | -54.4 | -44.6 | -1.0 | -1.1 |
| heroic-epic | 6.5 | 3.2 | 4.6 | 71% | -10.0 | -9.8 | -28.4 | -22.2 | -44.7 | -37.1 | -0.3 | -0.8 |
| ambient | 5.8 | 4.4 | 5.3 | 91% | -12.6 | -12.6 | -39.3 | -25.3 | -51.9 | -49.4 | -1.2 | -1.2 |
| electronic | 5.9 | 3.9 | 5.9 | 100% | -10.3 | -10.3 | -21.8 | -17.0 | -37.9 | -33.3 | -0.3 | -0.8 |
| dance | 6.2 | 8.0 | 8.0 | 129% | -14.2 | -14.1 | -21.3 | -16.4 | -38.3 | -33.4 | -1.2 | -1.2 |
| energetic | 7.3 | 5.6 | 5.6 | 77% | -10.2 | -10.1 | -19.2 | -15.0 | -38.5 | -33.2 | -0.1 | -0.8 |
| minimal-piano | 6.5 | 7.1 | 7.1 | 109% | -13.8 | -13.8 | -63.6 | -61.4 | -84.7 | -71.7 | -1.2 | -1.2 |

Every cue keeps at least 71 per cent of its range (before: heroic epic 49, electronic 66). Loudness is within 0.4 LU of its genre's reference median on nine; epic is 2.1 LU short, as it was before: the limiter stops there to keep the planned hit's rise (RISE_KEEP), and going on would squeeze it. No cue is louder than its references.

## Licences of the restorers named in the task

* SonicMaster (AMAAI Lab, arXiv 2508.03448): code and weights list Apache-2.0 (Hugging Face amaai-lab/SonicMaster; GitHub LICENSE not opened). Shippable; needs Torch, which the music tools do not carry.
* Apollo (JusperLee, arXiv 2409.08514): README lists CC BY-SA 4.0. Share-alike on weights bundled in an app is a poor fit, and it repairs codec damage our takes do not have.
* Not tried: by measurement the model's top is not under the references on any genre that has one, so there is nothing for a restorer to restore. The open top (keep what the model made) is the trial instead, on the Listen page.
