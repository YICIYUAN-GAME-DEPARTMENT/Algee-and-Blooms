// Exact 47 canonical 8-neighbor blob masks from Art/Tiles/TerrainGrassBlob47.tres.
// Bit order: 0=TL(1), 1=T(2), 2=TR(4), 3=L(8), 4=R(16), 5=BL(32), 6=B(64), 7=BR(128).
export const CANONICAL_47_MASKS = [
  0, 2, 16, 18, 22, 64, 66, 80, 82, 86, 208, 210, 214,
  8, 10, 24, 26, 30, 72, 74, 88, 90, 94, 216, 218, 222,
  104, 106, 120, 122, 126, 248, 250, 254,
  11, 27, 31, 75, 91, 95, 219, 223, 107, 123, 127, 251, 255,
];

export const EXTRA_VARIANT_TARGETS = [
  { mask: 255, extra: 3 },
  { mask: 248, extra: 1 },
  { mask: 31, extra: 1 },
  { mask: 214, extra: 1 },
  { mask: 107, extra: 1 },
];

const NEIGHBORS = [
  [-1, -1, 0], // TL
  [0, -1, 1],  // T
  [1, -1, 2],  // TR
  [-1, 0, 3],  // L
  [1, 0, 4],   // R
  [-1, 1, 5],  // BL
  [0, 1, 6],   // B
  [1, 1, 7],   // BR
];

const CORNER_GATES = [
  [0, 1, 3], // TL requires T + L
  [2, 1, 4], // TR requires T + R
  [5, 3, 6], // BL requires L + B
  [7, 4, 6], // BR requires R + B
];

export function isFilled(grid, x, y) {
  if (y < 0 || y >= grid.length) return false;
  const row = grid[y];
  if (x < 0 || x >= row.length) return false;
  return row[x] === '#';
}

export function computeCanonicalMask(grid, x, y) {
  let raw = 0;
  for (const [dx, dy, bit] of NEIGHBORS) {
    if (isFilled(grid, x + dx, y + dy)) {
      raw |= 1 << bit;
    }
  }
  let mask = raw;
  for (const [corner, sideA, sideB] of CORNER_GATES) {
    if (mask & (1 << corner)) {
      if ((mask & (1 << sideA)) === 0 || (mask & (1 << sideB)) === 0) {
        mask &= ~(1 << corner);
      }
    }
  }
  return mask;
}

// 13x12 compact island cluster with 1-cell empty outer margin.
// Mathematically covers all 47 canonical masks + extra variants for 255/straight edges.
export const ISLAND_GRID = [
  '.............',
  '..##.#.#.##..',
  '..########.#.',
  '.#####.#.##..',
  '.##.#.####.#.',
  '.#####.#####.',
  '.#.#.#####...',
  '.###########.',
  '..###.##.###.',
  '..##########.',
  '.#..#.##.#.#.',
  '.............',
];

export const TEST_PREVIEW_GRID = [
  '..........',
  '.####.##..',
  '.####.###.',
  '.##...###.',
  '.########.',
  '.###.####.',
  '.###...#..',
  '..........',
];

export function analyzeGrid(grid = ISLAND_GRID) {
  const byMask = new Map();
  for (const m of CANONICAL_47_MASKS) byMask.set(m, []);

  for (let y = 0; y < grid.length; y++) {
    for (let x = 0; x < grid[y].length; x++) {
      if (!isFilled(grid, x, y)) continue;
      const mask = computeCanonicalMask(grid, x, y);
      if (!byMask.has(mask)) {
        throw new Error(`Unexpected non-canonical mask ${mask} at (${x}, ${y})`);
      }
      byMask.get(mask).push({ x, y });
    }
  }

  const missing = [];
  for (const m of CANONICAL_47_MASKS) {
    if (byMask.get(m).length === 0) missing.push(m);
  }
  if (missing.length > 0) {
    throw new Error(`ISLAND_GRID missing canonical masks: ${missing.join(', ')}`);
  }

  for (const { mask, extra } of EXTRA_VARIANT_TARGETS) {
    const have = byMask.get(mask).length;
    const need = 1 + extra;
    if (have < need) {
      throw new Error(`ISLAND_GRID mask=${mask} needs >=${need} occurrences, has ${have}`);
    }
  }

  const columns = [];
  for (const m of CANONICAL_47_MASKS) {
    const pt = byMask.get(m)[0];
    columns.push({ col: columns.length, mask: m, x: pt.x, y: pt.y, variant: 0 });
  }
  for (const { mask, extra } of EXTRA_VARIANT_TARGETS) {
    const pts = byMask.get(mask);
    for (let v = 1; v <= extra; v++) {
      const pt = pts[v];
      columns.push({ col: columns.length, mask, x: pt.x, y: pt.y, variant: v });
    }
  }

  return {
    gridWidth: grid[0].length,
    gridHeight: grid.length,
    byMask,
    columns,
  };
}
