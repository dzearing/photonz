// The sports car's outer body, drawn once as a smooth (subdivision) cage and
// then cut into separate fitted panels (Scripts/sports-car/panels.mjs): every
// panel is its own copy of this skin with everything past its own shut lines
// taken out, so neighbours share one surface and can only meet flush.
//
// Axes as in geometry.mjs: x along the car (+x the nose), y up, z across (+z
// the car's left). Ten lines run the length of the car on its left half; a
// station gives each line's [z, y] there. The numbers are the CAGE's: the
// skin lies a little inside them.
//
//   C centre   H bonnet, roof   R bonnet crease, pillar, cant rail, buttress
//   V valley beside the fender, window's foot   K fender crown, shoulder
//   B widest   D flank   L lower flank   S sill   U under

const C = 0, H = 1, R = 2, V = 3, K = 4, B = 5, D = 6, L = 7, S = 8, U = 9;

const STATIONS = [
  // the face of the nose, from its middle out
  [2.250, { C: [0, .335], H: [.10, .335], R: [.16, .332], V: [.20, .325], K: [.23, .315], B: [.24, .300], D: [.24, .285], L: [.22, .272], S: [.18, .265], U: [.10, .262] }],
  [2.255, { C: [0, .430], H: [.26, .428], R: [.42, .420], V: [.53, .405], K: [.61, .380], B: [.65, .340], D: [.65, .290], L: [.61, .235], S: [.52, .195], U: [.30, .185] }],
  [2.215, { C: [0, .480], H: [.29, .478], R: [.48, .472], V: [.62, .462], K: [.73, .440], B: [.79, .385], D: [.80, .300], L: [.77, .205], S: [.68, .145], U: [.40, .135] }],
  [2.080, { C: [0, .535], H: [.31, .535], R: [.50, .535], V: [.65, .540], K: [.79, .540], B: [.885, .460], D: [.90, .330], L: [.875, .205], S: [.80, .140], U: [.55, .130] }],
  [1.880, { C: [0, .590], H: [.32, .592], R: [.52, .600], V: [.66, .625], K: [.81, .660], B: [.945, .545], D: [.955, .380], L: [.935, .235], S: [.89, .145], U: [.66, .130] }],
  [1.600, { C: [0, .640], H: [.33, .645], R: [.54, .662], V: [.67, .715], K: [.86, .780], B: [1.000, .665], D: [.995, .465], L: [.970, .270], S: [.93, .145], U: [.72, .130] }],
  [1.280, { C: [0, .685], H: [.34, .692], R: [.56, .712], V: [.69, .770], K: [.885, .835], B: [1.020, .725], D: [1.005, .510], L: [.975, .290], S: [.93, .145], U: [.72, .130] }],
  [0.930, { C: [0, .722], H: [.35, .727], R: [.59, .742], V: [.71, .780], K: [.850, .818], B: [.975, .710], D: [.955, .500], L: [.965, .280], S: [.92, .140], U: [.72, .125] }],
  [0.700, { C: [0, .872], H: [.35, .862], R: [.625, .818], V: [.73, .778], K: [.835, .790], B: [.950, .695], D: [.915, .490], L: [.955, .270], S: [.92, .140], U: [.72, .125] }],
  [0.350, { C: [0, 1.030], H: [.34, 1.018], R: [.610, .945], V: [.745, .790], K: [.845, .785], B: [.945, .690], D: [.895, .480], L: [.955, .265], S: [.92, .140], U: [.72, .125] }],
  [0.020, { C: [0, 1.150], H: [.32, 1.140], R: [.575, 1.060], V: [.755, .808], K: [.855, .795], B: [.945, .700], D: [.885, .480], L: [.955, .265], S: [.92, .140], U: [.72, .125] }],
  [-0.320, { C: [0, 1.160], H: [.32, 1.150], R: [.570, 1.080], V: [.765, .835], K: [.870, .820], B: [.950, .725], D: [.880, .490], L: [.960, .270], S: [.92, .140], U: [.72, .125] }],
  [-0.640, { C: [0, 1.095], H: [.32, 1.090], R: [.560, 1.055], V: [.755, .880], K: [.885, .860], B: [.970, .765], D: [.895, .520], L: [.965, .285], S: [.92, .145], U: [.72, .130] }],
  [-0.980, { C: [0, .990], H: [.31, .990], R: [.540, 1.000], V: [.725, .925], K: [.885, .910], B: [.995, .795], D: [.970, .560], L: [.985, .310], S: [.93, .150], U: [.72, .135] }],
  [-1.360, { C: [0, .925], H: [.31, .925], R: [.530, .945], V: [.700, .930], K: [.870, .935], B: [1.005, .815], D: [1.005, .590], L: [.995, .340], S: [.94, .170], U: [.72, .150] }],
  [-1.720, { C: [0, .895], H: [.31, .895], R: [.520, .908], V: [.690, .910], K: [.855, .920], B: [.985, .815], D: [.990, .600], L: [.975, .360], S: [.92, .215], U: [.70, .190] }],
  [-2.000, { C: [0, .900], H: [.31, .900], R: [.510, .905], V: [.680, .905], K: [.820, .905], B: [.935, .810], D: [.940, .610], L: [.920, .390], S: [.86, .270], U: [.64, .245] }],
  [-2.160, { C: [0, .925], H: [.30, .925], R: [.500, .922], V: [.660, .915], K: [.780, .895], B: [.870, .800], D: [.870, .610], L: [.845, .410], S: [.78, .310], U: [.56, .290] }],
  [-2.150, { C: [0, .800], H: [.26, .800], R: [.430, .798], V: [.560, .790], K: [.660, .770], B: [.730, .720], D: [.730, .600], L: [.710, .470], S: [.65, .400], U: [.45, .385] }],
  [-2.130, { C: [0, .640], H: [.10, .640], R: [.170, .638], V: [.210, .632], K: [.240, .620], B: [.260, .605], D: [.260, .590], L: [.240, .575], S: [.20, .565], U: [.12, .562] }],
];

// How far each line falls behind its station, by how far out it lies: the
// nose and the tail sweep back toward the corners, seen from above; the
// windscreen's foot and header bow forward at the middle.
const sweepAt = (x, z) => {
  const t = Math.abs(z);
  if (x > 1.2) return -Math.min(1, (x - 1.2) / 0.8) * (0.30 * t ** 2.4);
  if (x > 0.1 && x < 1.0) return -0.11 * t ** 2 * Math.sin(Math.PI * (x - 0.1) / 0.9) * (t < 0.7 ? 1 : 0.7);
  if (x < -1.7) return Math.min(1, (-1.7 - x) / 0.4) * (0.13 * t ** 2.4);
  return 0;
};

/** The cage as rings from nose to tail, each the left half's ten points then
 *  the right half's nine, walked the one way: [[x, y, z], ...]. */
export function skinRings() {
  return STATIONS.map(([x, at]) => {
    const half = Object.values(at).map(([z, y]) => [+(x + sweepAt(x, z)).toFixed(4), y, z]);
    return [...half, ...half.slice(1).reverse().map(([a, b, c]) => [a, b, -c])];
  });
}

const n = STATIONS.length;
/** Creases: a line of the body and how hard it is, with the stations it runs
 *  between; or a ring across it, and the lines it runs between (both sides of
 *  the car get it). The screen's foot breaks from the bonnet, so the glass
 *  bows one way from foot to header and mirrors a lamp as one sweep. */
export const CREASES = [
  { line: K, from: 2, to: 6, weight: 0.35 }, { line: K, from: 7, to: 17, weight: 0.45 },
  { line: R, from: 3, to: 7, weight: 0.35 }, { line: R, from: 8, to: 16, weight: 0.3 },
  { line: V, from: 8, to: 12, weight: 0.7 },
  { line: L, from: 2, to: 17, weight: 0.45 },
  { line: S, from: 1, to: 17, weight: 0.5 },
  { ring: 7, weight: 0.95, lines: [C, R] }, { ring: 7, weight: 0.45, lines: [R, V] }, { ring: 2, weight: 0.25 }, { ring: 17, weight: 0.5 }, { ring: 18, weight: 0.3 },
];
export const LINES = { C, H, R, V, K, B, D, L, S, U };
export const COUNT = { rings: n, around: 19 };
