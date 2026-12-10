# Blind judge, claim 4 (2026-12-10): the material balls inside the studio room, finished-still quality, soft outlines

Command: `PHOTONZ_LIGHT_DUMP=<dir> PHOTONZ_LIGHT_ENV=studio PHOTONZ_LIGHT_Q=still Scripts/test.sh --filter LightTransportDumpTests/materials`, then `node Scripts/material-judge.mjs <dir>/materials <out> --trials 6`. Same photographs as claims 2 and 3 (Scripts/material-judge/photos.json).

| Material | Claim 3 (soft box only): right, mean sure | Claim 4 (studio room): right, mean sure | Passes (70% or under) |
| --- | --- | --- | --- |
| anodized-aluminum | 6/6, 0.95 | 6/6, 0.95 | no |
| brushed-aluminum | 6/6, 0.88 | 6/6, 0.89 | no |
| ceramic | 6/6, 0.88 | 6/6, 0.87 | no |
| clear-glass | 6/6, 0.85 | 6/6, 0.86 | no |
| copper | 6/6, 0.96 | 6/6, 0.96 | no |
| fabric | 6/6, 0.93 | 6/6, 0.93 | no |
| frosted-glass | 6/6, 0.93 | 6/6, 0.90 | no |
| glossy-plastic | 6/6, 0.89 | 6/6, 0.88 | no |
| gold | 6/6, 0.89 | 6/6, 0.88 | no |
| paper | 6/6, 0.97 | 6/6, 0.95 | no |
| polished-steel | 6/6, 0.77 | 6/6, 0.77 | no |
| raw-wood | 6/6, 0.86 | 6/6, 0.85 | no |
| rubber | 6/6, 0.97 | 6/6, 0.96 | no |
| soft-touch-plastic | 6/6, 0.95 | 6/6, 0.95 | no |
| varnished-wood | 6/6, 0.92 | 6/6, 0.92 | no |
| velvet | 6/6, 0.94 | 6/6, 0.92 | no |
| all | 96/96, 0.91 | 96/96, 0.90 | 0 of 16 |

What the judge gives as its reason, in order of how often: the subject (a perfect sphere on a seamless backdrop against carabiners with stamped text, a sooty kettle, worn gold bars, boots with a label, a crumpled paper ball), a real cluttered room in the photograph's reflections, handmade flaws and wear, camera traits (sensor noise, JPEG blocks, flash glare), and, for glass, gold and frosted glass only, some grain at an edge. "Jagged edges" was named twice in the first eight materials before the outline fix and not at all on the same eight after it; once more on velvet, at the line where a ball meets the floor.

Calibration tried and abandoned: Wikimedia Commons has no clean studio photographs of plain balls or blocks in these materials (searches for gold, copper, chrome, ceramic, velvet, rubber, frosted glass and wooden spheres and aluminium cubes returned a museum exhibit, a microscope picture, a frozen soap bubble and artefacts), so a matched-subject comparison needs photographs from somewhere else.
