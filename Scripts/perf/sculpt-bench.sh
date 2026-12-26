#!/bin/zsh
# Sculpting's speed on an optimized build, and whether it still keeps up. The
# test suite runs unoptimized, where this work is many times slower, and a
# release build of the whole test target takes over twenty minutes, so this
# compiles just the sculpt files with -O into a small program and runs it.
#
#   sculpt-bench.sh           a brush on a made-up sculpt of 2.1 million
#                             triangles, every one at its default size, against
#                             limits: exits 1, naming what is over. A minute.
#   sculpt-bench.sh --all     the same, and the whole operations: remesh,
#                             masks, slices, an agent's stroke
#   sculpt-bench.sh --check   only that it compiles with today's sculpt files
#                             (`SculptBenchTests` asks this)
#
# Run it with nothing else at work: the limits are a stopwatch's.
set -euo pipefail
root=${0:A:h:h:h}
work=$(mktemp -d /tmp/sculpt-bench.XXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/src"
# Every sculpt file, less those that speak for the app: the agent's words,
# the tool bar and its pictures, the worker's queue.
for f in "$root"/Sources/PhotonzCore/Sculpt*.swift "$root/Sources/PhotonzCore/ModelerTriangulate.swift"; do
  case ${f:t:r} in SculptAgent|SculptBrushDrag|SculptDesk|SculptInsert|SculptMark|SculptSample|SculptSketch|SculptWorker) continue ;; esac
  cp "$f" "$work/src/"
done
python3 - "$root" "$work" <<'PY'
import glob, sys
root, work = sys.argv[1], sys.argv[2]
def end(s, start):
    i = s.index("{", start); d = 0; j = i
    while True:
        d += (s[j] == "{") - (s[j] == "}")
        if d == 0: return j + 1
        j += 1
def drop(f, start):
    p = f"{work}/src/{f}.swift"; s = open(p).read(); a = s.index(start)
    open(p, "w").write(s[:a] + s[end(s, a):])
# What belongs to the modelling body and to the view is left out.
for p in glob.glob(f"{work}/src/*.swift"):
    f = p.split("/")[-1][:-6]
    while "\nextension ModelerBody {" in open(p).read(): drop(f, "extension ModelerBody {")
drop("SculptSymmetry", "extension ModelerSculpt {")
drop("SculptTexture", "extension AgentModelerCall {")
drop("SculptMesh", "    public func moved(_ motion: ModelerMotion)")
drop("SculptMiddle", "    func moved(_ motion: ModelerMotion)")
p = f"{work}/src/SculptSlice.swift"; s = open(p).read()
open(p, "w").write(s[:s.index("// MARK: - Drawing a cut on the screen")])
drop("SculptSight", "    public init(_ camera: ModelerCamera")
def take(name):
    for p in sorted(glob.glob(f"{root}/Sources/PhotonzCore/*.swift")):
        s = open(p).read()
        if f"\npublic struct {name}" in s:
            a = s.index(f"\npublic struct {name}"); return s[a:end(s, a)]
    raise SystemExit(f"no {name}")
open(f"{work}/src/Vec3.swift", "w").write("import Foundation\n" + take("Vec3") +
    "\nextension Vec3 { static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) } }\n" +
    """public struct ModelerRay: Sendable {
    public var origin: Vec3, direction: Vec3
    public func point(at t: Double) -> Vec3 { origin + direction * t }
}
extension SculptEye {
    /// `far` metres off, looking along `forward`, a view of 900 by 600 points.
    init(looking forward: SIMD3<Float>, at: SIMD3<Float>, far: Float) {
        let right = sculptCross(forward, SIMD3(0, 1, 0)) / sculptLength(sculptCross(forward, SIMD3(0, 1, 0))), tall: Float = 0.364
        self.init(at: at - forward * far, forward: forward, right: right, up: sculptCross(right, forward),
                  half: SIMD2(tall * 1.5, tall), parallel: false, pixel: 2 * tall / 1_200)
    }
}
""")
PY
cp "$root/Scripts/perf/sculpt-bench-main.swift" "$work/src/main.swift"
if [[ ${1:-} == --check ]]; then
  swiftc -typecheck -parse-as-library "$work"/src/*.swift
  exit
fi
swiftc -O -wmo -num-threads 8 -parse-as-library "$work"/src/*.swift -o "$work/bench"
"$work/bench" "$@"
