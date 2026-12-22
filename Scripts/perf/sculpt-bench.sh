#!/bin/zsh
# Sculpting's speed on an optimized build, at the size the sculpt task's bar
# names: a remesh of 500,000 triangles (bar: under 2 s) and a brush dab on the
# 650,000 triangle sculpt it makes (bar: a frame, 16 ms). The test suite runs
# unoptimized, where this work is many times slower, and a release build of
# the whole test target takes over twenty minutes, so this compiles just the
# sculpt files with -O into a small program and runs it. About a minute.
set -euo pipefail
root=${0:A:h:h:h}
work=$(mktemp -d /tmp/sculpt-bench.XXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/src"
for f in SculptRemesh SculptSkinMesher SculptSkeleton SculptMesh SculptEditMesh SculptBrush SculptBrushMarks SculptMask SculptSlice ModelerTriangulate; do
  cp "$root/Sources/PhotonzCore/$f.swift" "$work/src/"
done
python3 - "$root" "$work" <<'PY'
import sys
root, work = sys.argv[1], sys.argv[2]
def cut_block(s, start):
    i = s.index("{", start); d = 0; j = i
    while True:
        if s[j] == "{": d += 1
        elif s[j] == "}":
            d -= 1
            if d == 0: return j + 1
        j += 1
p = f"{work}/src/SculptRemesh.swift"; s = open(p).read()
a = s.index("extension ModelerBody {"); s = s[:a] + s[cut_block(s, a):]; open(p, "w").write(s)
p = f"{work}/src/SculptMesh.swift"; s = open(p).read()
a = s.index("    public func moved(_ motion: ModelerMotion)"); s = s[:a] + s[cut_block(s, a):]; open(p, "w").write(s)
p = f"{work}/src/SculptSlice.swift"; s = open(p).read()
s = s[:s.index("// MARK: - Drawing a cut on the screen")]; open(p, "w").write(s)
src = open(f"{root}/Sources/PhotonzCore/LitScene.swift").read()
a = src.index("public struct Vec3")
open(f"{work}/src/Vec3.swift", "w").write("import Foundation\n" + src[a:cut_block(src, a)] +
    "\nextension Vec3 { static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) } }\n")
PY
cp "$root/Scripts/perf/sculpt-bench-main.swift" "$work/src/main.swift"
swiftc -O -parse-as-library "$work"/src/*.swift -o "$work/bench"
"$work/bench"
