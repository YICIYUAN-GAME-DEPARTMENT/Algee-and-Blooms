import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  TEST_PREVIEW_GRID,
  computeCanonicalMask,
  isFilled,
} from './blob47_layout.mjs';
import {
  createImage,
  readPng,
  writePng,
  crop,
  blitAlpha,
  resizeBoxArea,
  floodRemoveWhiteBg,
  decontaminateEdges,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const WAVE2_OUT = path.join(ROOT, 'tools/art/out/wave2');
const META_PATH = path.join(ROOT, 'tools/art/out/blob47_skeleton_meta.json');

const RAW_COMPONENTS = path.join(WAVE2_OUT, 'raw_flower_components.png');
const RAW_CLUSTERS = path.join(WAVE2_OUT, 'raw_flower_foliage_clusters.png');
const FLOOR_ATLAS_PATH = path.join(ROOT, 'Art/Tiles/TILE_Grass_Blob47_01.png');

const LOGIC_CELL = 96;
const PAD = 12;
const TILE_SZ = LOGIC_CELL + PAD * 2; // 120x120 visual region for 96x96 logic cell

function hashU32(a, b, c = 0) {
  let h = (a * 374761393 + b * 668265263 + c * 2147483647) | 0;
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return (h ^ (h >>> 16)) >>> 0;
}

function makeRng(seed) {
  let s = seed >>> 0 || 1;
  return () => {
    s = (Math.imul(1664525, s) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

function getOpaqueBounds(img, alphaThreshold = 20) {
  let minX = img.width, minY = img.height, maxX = -1, maxY = -1;
  for (let y = 0; y < img.height; y++) {
    for (let x = 0; x < img.width; x++) {
      if (img.data[(y * img.width + x) * 4 + 3] >= alphaThreshold) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (maxX < minX) return { minX: 0, minY: 0, maxX: img.width - 1, maxY: img.height - 1, w: img.width, h: img.height };
  return { minX, minY, maxX, maxY, w: maxX - minX + 1, h: maxY - minY + 1 };
}

function cleanComponentCell(cellImg, clearInteriorWhite = true) {
  const out = floodRemoveWhiteBg(cellImg, 238, 18);
  const { width: w, height: h, data } = out;

  if (clearInteriorWhite) {
    for (let i = 0; i < w * h; i++) {
      const p = i * 4;
      if (data[p + 3] === 0) continue;
      const r = data[p], g = data[p + 1], b = data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const chroma = Math.max(r, g, b) - Math.min(r, g, b);
      if (lum >= 235 && chroma <= 12) {
        data[p + 3] = 0;
      }
    }
  }

  const decontam = decontaminateEdges(out, {
    inkRgb: [40, 48, 46],
    bgRgb: [255, 255, 255],
    alphaLow: 16,
    alphaHigh: 245,
    pullStrength: 0.84,
  });

  const b = getOpaqueBounds(decontam, 24);
  return crop(decontam, b.minX, b.minY, b.w, b.h);
}

function fitSize(img, maxSide) {
  const scale = maxSide / Math.max(img.width, img.height);
  return resizeBoxArea(img, Math.max(4, Math.round(img.width * scale)), Math.max(4, Math.round(img.height * scale)));
}

function extractAllComponents() {
  const compSheet = readPng(RAW_COMPONENTS);
  const cw1 = Math.floor(compSheet.width / 3);
  const ch1 = Math.floor(compSheet.height / 3);
  const c1 = [];
  for (let r = 0; r < 3; r++) {
    for (let c = 0; c < 3; c++) {
      c1.push(cleanComponentCell(crop(compSheet, c * cw1, r * ch1, cw1, ch1), r >= 1));
    }
  }

  const clusSheet = readPng(RAW_CLUSTERS);
  const cw2 = Math.floor(clusSheet.width / 3);
  const ch2 = Math.floor(clusSheet.height / 3);
  const c2 = [];
  for (let r = 0; r < 3; r++) {
    for (let c = 0; c < 3; c++) {
      c2.push(cleanComponentCell(crop(clusSheet, c * cw2, r * ch2, cw2, ch2), r <= 1));
    }
  }

  return {
    blooms: [fitSize(c1[0], 34), fitSize(c1[1], 34), fitSize(c1[2], 34)],
    vineSprig: fitSize(c1[3], 64),
    budSprig: fitSize(c1[4], 54),
    leafFan: fitSize(c1[5], 38),
    sprouts: [fitSize(c1[6], 54), fitSize(c1[7], 54), fitSize(c1[8], 54)],
    // New translucent foliage & mini-bloom clusters
    airyClusters: [fitSize(c2[0], 68), fitSize(c2[1], 72), fitSize(c2[2], 68)],
    denseClusters: [fitSize(c2[3], 76), fitSize(c2[4], 78), fitSize(c2[5], 76)],
    miniBouquets: [fitSize(c2[6], 46), fitSize(c2[7], 48), fitSize(c2[8], 50)],
  };
}

// Logical-coordinate double-frame SDF (lx, ly in [0..96], extending into [-PAD..96+PAD])
function evalDoubleFrameSdf(mask, lx, ly, inset, rOut) {
  const hasTL = (mask & 1) !== 0;
  const hasN = (mask & 2) !== 0;
  const hasTR = (mask & 4) !== 0;
  const hasL = (mask & 8) !== 0;
  const hasR = (mask & 16) !== 0;
  const hasBL = (mask & 32) !== 0;
  const hasS = (mask & 64) !== 0;
  const hasBR = (mask & 128) !== 0;

  const bx0 = hasL ? -LOGIC_CELL : inset + rOut;
  const bx1 = hasR ? LOGIC_CELL * 2 : LOGIC_CELL - inset - rOut;
  const by0 = hasN ? -LOGIC_CELL : inset + rOut;
  const by1 = hasS ? LOGIC_CELL * 2 : LOGIC_CELL - inset - rOut;

  const qx = lx < bx0 ? bx0 - lx : lx > bx1 ? lx - bx1 : 0;
  const qy = ly < by0 ? by0 - ly : ly > by1 ? ly - by1 : 0;
  let sdf = Math.hypot(qx, qy) - rOut;

  if (hasN && hasL && !hasTL) sdf = Math.max(sdf, inset - Math.hypot(lx, ly));
  if (hasN && hasR && !hasTR) sdf = Math.max(sdf, inset - Math.hypot(LOGIC_CELL - lx, ly));
  if (hasS && hasL && !hasBL) sdf = Math.max(sdf, inset - Math.hypot(lx, LOGIC_CELL - ly));
  if (hasS && hasR && !hasBR) sdf = Math.max(sdf, inset - Math.hypot(LOGIC_CELL - lx, LOGIC_CELL - ly));

  return sdf;
}

function evalConcaveKeepout(mask, lx, ly, keepRadius = 24) {
  const hasTL = (mask & 1) !== 0;
  const hasN = (mask & 2) !== 0;
  const hasTR = (mask & 4) !== 0;
  const hasL = (mask & 8) !== 0;
  const hasR = (mask & 16) !== 0;
  const hasBL = (mask & 32) !== 0;
  const hasS = (mask & 64) !== 0;
  const hasBR = (mask & 128) !== 0;

  let m = 1.0;
  const ramp = (d) => Math.max(0, Math.min(1, (d - (keepRadius - 8)) / 10));
  if (hasN && hasL && !hasTL) m = Math.min(m, ramp(Math.hypot(lx, ly)));
  if (hasN && hasR && !hasTR) m = Math.min(m, ramp(Math.hypot(LOGIC_CELL - lx, ly)));
  if (hasS && hasL && !hasBL) m = Math.min(m, ramp(Math.hypot(lx, LOGIC_CELL - ly)));
  if (hasS && hasR && !hasBR) m = Math.min(m, ramp(Math.hypot(LOGIC_CELL - lx, LOGIC_CELL - ly)));
  return m;
}

function stampRotated(dst, src, lx, ly, scale, angleRad, { flipH = false, alphaMul = 1.0, darkMul = 1.0, maskFn = null } = {}) {
  const cx = lx + PAD;
  const cy = ly + PAD;
  const halfDiag = Math.hypot(src.width, src.height) * 0.5 * scale + 2;
  const x0 = Math.max(2, Math.floor(cx - halfDiag));
  const x1 = Math.min(TILE_SZ - 3, Math.ceil(cx + halfDiag));
  const y0 = Math.max(2, Math.floor(cy - halfDiag));
  const y1 = Math.min(TILE_SZ - 3, Math.ceil(cy + halfDiag));

  const cosA = Math.cos(-angleRad);
  const sinA = Math.sin(-angleRad);
  const invS = 1 / scale;
  const shw = src.width * 0.5;
  const shh = src.height * 0.5;

  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      // Zero-clipping guard: strictly keep ink inside [2..117]
      const mCov = maskFn ? maskFn(x - PAD, y - PAD) : 1.0;
      if (mCov <= 0.01) continue;

      const dx = (x + 0.5 - cx) * invS;
      const dy = (y + 0.5 - cy) * invS;
      let sx = dx * cosA - dy * sinA + shw;
      const sy = dx * sinA + dy * cosA + shh;
      if (flipH) sx = src.width - sx;
      if (sx < 0 || sx >= src.width - 1 || sy < 0 || sy >= src.height - 1) continue;

      const ix = Math.floor(sx);
      const iy = Math.floor(sy);
      const fx = sx - ix;
      const fy = sy - iy;

      const p00 = (iy * src.width + ix) * 4;
      const p10 = (iy * src.width + (ix + 1)) * 4;
      const p01 = ((iy + 1) * src.width + ix) * 4;
      const p11 = ((iy + 1) * src.width + (ix + 1)) * 4;

      const w00 = (1 - fx) * (1 - fy);
      const w10 = fx * (1 - fy);
      const w01 = (1 - fx) * fy;
      const w11 = fx * fy;

      const a00 = src.data[p00 + 3], a10 = src.data[p10 + 3], a01 = src.data[p01 + 3], a11 = src.data[p11 + 3];
      const waSum = w00 * a00 + w10 * a10 + w01 * a01 + w11 * a11;
      if (waSum <= 4) continue;

      let sr = (w00 * a00 * src.data[p00] + w10 * a10 * src.data[p10] + w01 * a01 * src.data[p01] + w11 * a11 * src.data[p11]) / waSum;
      let sg = (w00 * a00 * src.data[p00 + 1] + w10 * a10 * src.data[p10 + 1] + w01 * a01 * src.data[p01 + 1] + w11 * a11 * src.data[p11 + 1]) / waSum;
      let sb = (w00 * a00 * src.data[p00 + 2] + w10 * a10 * src.data[p10 + 2] + w01 * a01 * src.data[p01 + 2] + w11 * a11 * src.data[p11 + 2]) / waSum;

      if (darkMul !== 1.0) {
        sr *= darkMul;
        sg *= darkMul;
        sb *= darkMul;
      }

      const sa = (waSum / 255) * alphaMul * mCov;
      const dp = (y * dst.width + x) * 4;
      const da = dst.data[dp + 3] / 255;
      const outA = sa + da * (1 - sa);
      if (outA <= 1e-4) continue;

      dst.data[dp] = Math.round((sr * sa + dst.data[dp] * da * (1 - sa)) / outA);
      dst.data[dp + 1] = Math.round((sg * sa + dst.data[dp + 1] * da * (1 - sa)) / outA);
      dst.data[dp + 2] = Math.round((sb * sa + dst.data[dp + 2] * da * (1 - sa)) / outA);
      dst.data[dp + 3] = Math.round(Math.min(1, outA) * 255);
    }
  }
}

function tileSafeMask(mask, inset, rOut, keepRadius = 24) {
  return (lx, ly) => {
    const sdf = evalDoubleFrameSdf(mask, lx + 0.5, ly + 0.5, inset, rOut);
    const edge = Math.max(0, Math.min(1, 0.75 - sdf * 0.25));
    const concave = evalConcaveKeepout(mask, lx + 0.5, ly + 0.5, keepRadius);
    // Softly guard the outer 120x120 boundary so no stray pixel ever clips flat
    const px = lx + PAD;
    const py = ly + PAD;
    if (px < 2 || px > TILE_SZ - 3 || py < 2 || py > TILE_SZ - 3) return 0;
    const dWall = Math.min(px - 2, TILE_SZ - 3 - px, py - 2, TILE_SZ - 3 - py);
    const wallFade = Math.max(0, Math.min(1, dWall / 4.0));
    return edge * concave * wallFade;
  };
}

function buildRow0Tile(colInfo, comps) {
  // Stage 0 (Future range): very sparse ~12-19% inside logic 96x96
  const { mask, col } = colInfo;
  const rng = makeRng(hashU32(col, mask, 505));
  const tile = createImage(TILE_SZ, TILE_SZ, [0, 0, 0, 0]);
  const guard = tileSafeMask(mask, 6, 18, 22);

  const s1 = comps.sprouts[Math.floor(rng() * comps.sprouts.length)];
  stampRotated(tile, s1, 48 + (rng() - 0.5) * 14, 48 + (rng() - 0.5) * 14, 1.06 + rng() * 0.16, (rng() - 0.5) * 1.1, {
    flipH: rng() > 0.5,
    alphaMul: 0.92,
    maskFn: guard,
  });

  // Add 1 small airy sprout/leaf accent so coverage sits naturally in ~12-18%
  const accent = rng() > 0.35 ? comps.leafFan : comps.sprouts[Math.floor(rng() * comps.sprouts.length)];
  const ax = 48 + (rng() > 0.5 ? 1 : -1) * (16 + rng() * 12);
  const ay = 48 + (rng() > 0.5 ? 1 : -1) * (14 + rng() * 12);
  stampRotated(tile, accent, ax, ay, 0.72 + rng() * 0.16, rng() * Math.PI * 2, {
    flipH: rng() > 0.5,
    alphaMul: 0.85,
    maskFn: guard,
  });

  return tile;
}

function buildRow1Tile(colInfo, comps) {
  // Stage 1 (Next growth warning): airy medium ~36-46% translucent vines + bud sprigs
  const { mask, col } = colInfo;
  const rng = makeRng(hashU32(col, mask, 1014));
  const tile = createImage(TILE_SZ, TILE_SZ, [0, 0, 0, 0]);
  const guard = tileSafeMask(mask, 4, 16, 22);

  const hasN = (mask & 2) !== 0;
  const hasL = (mask & 8) !== 0;
  const hasR = (mask & 16) !== 0;
  const hasS = (mask & 64) !== 0;

  // Reach light airy vine clusters slightly across connected cardinal seams
  const reachDirs = [];
  if (hasN) reachDirs.push([48 + (rng() - 0.5) * 14, 10 + rng() * 10]);
  if (hasS) reachDirs.push([48 + (rng() - 0.5) * 14, 86 - rng() * 10]);
  if (hasL) reachDirs.push([10 + rng() * 10, 48 + (rng() - 0.5) * 14]);
  if (hasR) reachDirs.push([86 - rng() * 10, 48 + (rng() - 0.5) * 14]);

  for (const [rx, ry] of reachDirs) {
    const air = comps.airyClusters[Math.floor(rng() * comps.airyClusters.length)];
    stampRotated(tile, air, rx, ry, 0.72 + rng() * 0.14, rng() * Math.PI * 2, {
      flipH: rng() > 0.5,
      alphaMul: 0.90,
      maskFn: guard,
    });
  }

  // Central airy vine + leaf sprig
  const mainAir = comps.airyClusters[Math.floor(rng() * comps.airyClusters.length)];
  stampRotated(tile, mainAir, 48 + (rng() - 0.5) * 14, 48 + (rng() - 0.5) * 14, 0.88 + rng() * 0.16, rng() * Math.PI * 2, {
    flipH: rng() > 0.5,
    maskFn: guard,
  });

  // 1 vineSprig + 1 bud/mini-bud twig for clear coral-pink "next turn" readability
  stampRotated(tile, comps.vineSprig, 48 + (rng() - 0.5) * 24, 48 + (rng() - 0.5) * 24, 0.80 + rng() * 0.16, (rng() - 0.5) * 1.6, {
    flipH: rng() > 0.5,
    maskFn: guard,
  });

  const budPick = rng() > 0.4 ? comps.miniBouquets[1] : comps.budSprig;
  stampRotated(tile, budPick, 48 + (rng() - 0.5) * 22, 48 + (rng() - 0.5) * 22, 0.72 + rng() * 0.14, (rng() - 0.5) * 1.2, {
    flipH: rng() > 0.5,
    maskFn: guard,
  });

  return tile;
}

function buildRow2Tile(colInfo, comps) {
  // Stage 2 (Claimed bloom obstacle): lush layered translucent thicket (~72-83% coverage, ZERO opaque square carpet!)
  const { mask, col } = colInfo;
  const rng = makeRng(hashU32(col, mask, 2026));
  const tile = createImage(TILE_SZ, TILE_SZ, [0, 0, 0, 0]);
  const hasN = (mask & 2) !== 0;
  const hasL = (mask & 8) !== 0;
  const hasR = (mask & 16) !== 0;
  const hasS = (mask & 64) !== 0;

  // Soft negative inset lets pointed leaf tips breathe 4-8px past 96px logic border while staying strictly inside 120x120
  const foliageGuard = tileSafeMask(mask, -3, 14, 24);

  // 1. Subtle soft deep-moss shadow wash strictly under center core (max alpha 0.28, tight feathered edge)
  for (let y = 2; y < TILE_SZ - 2; y++) {
    for (let x = 2; x < TILE_SZ - 2; x++) {
      const lx = x - PAD;
      const ly = y - PAD;
      const sdf = evalDoubleFrameSdf(mask, lx + 0.5, ly + 0.5, 14, 22);
      if (sdf > 0) continue;
      const radial = Math.max(0, Math.min(1, -sdf / 18));
      const concave = evalConcaveKeepout(mask, lx + 0.5, ly + 0.5, 26);
      const a = radial * radial * (3 - 2 * radial) * 0.28 * concave;
      if (a <= 0.01) continue;
      const dp = (y * TILE_SZ + x) * 4;
      tile.data[dp] = 27;
      tile.data[dp + 1] = 40;
      tile.data[dp + 2] = 30;
      tile.data[dp + 3] = Math.round(a * 255);
    }
  }

  // 2. Seam-bridging dense/airy foliage along connected cardinal & corner edges (interlocks cleanly with neighbors!)
  const seamPts = [
    [48, 48],
    [28, 30], [68, 30], [28, 66], [68, 66],
  ];
  if (hasN) {
    seamPts.push([30, 8], [66, 8], [48, 2]);
  }
  if (hasS) {
    seamPts.push([30, 88], [66, 88], [48, 94]);
  }
  if (hasL) {
    seamPts.push([8, 30], [8, 66], [2, 48]);
  }
  if (hasR) {
    seamPts.push([88, 30], [88, 66], [94, 48]);
  }

  // Layer A: darker base foliage clusters for rich depth
  for (let i = 0; i < seamPts.length; i++) {
    const [bx, by] = seamPts[i];
    const px = bx + (rng() - 0.5) * 14;
    const py = by + (rng() - 0.5) * 14;
    const isDense = i < 4 && rng() > 0.3;
    const pool = isDense ? comps.denseClusters : comps.airyClusters;
    const src = pool[Math.floor(rng() * pool.length)];
    const sc = (isDense ? 0.72 : 0.68) + rng() * 0.22;
    stampRotated(tile, src, px, py, sc, rng() * Math.PI * 2, {
      flipH: rng() > 0.5,
      darkMul: 0.76 + rng() * 0.14,
      maskFn: foliageGuard,
    });
  }

  // Layer B: brighter top dense foliage + outward leaf fans along open borders
  for (let i = 0; i < 3; i++) {
    const px = 22 + rng() * 52;
    const py = 22 + rng() * 52;
    const src = comps.denseClusters[Math.floor(rng() * comps.denseClusters.length)];
    stampRotated(tile, src, px, py, 0.66 + rng() * 0.18, rng() * Math.PI * 2, {
      flipH: rng() > 0.5,
      darkMul: 0.94 + rng() * 0.08,
      maskFn: foliageGuard,
    });
  }

  const openPts = [];
  if (!hasN) openPts.push([28, 12, Math.PI * 0.0], [52, 10, Math.PI * 0.05], [70, 14, -Math.PI * 0.1]);
  if (!hasS) openPts.push([28, 84, Math.PI], [50, 86, Math.PI], [70, 82, Math.PI * 0.92]);
  if (!hasL) openPts.push([12, 28, -Math.PI * 0.5], [10, 50, -Math.PI * 0.5], [14, 70, -Math.PI * 0.45]);
  if (!hasR) openPts.push([84, 28, Math.PI * 0.5], [86, 50, Math.PI * 0.5], [82, 70, Math.PI * 0.48]);
  for (const [ox, oy, ang] of openPts) {
    if (rng() < 0.28) continue;
    stampRotated(tile, comps.leafFan, ox + (rng() - 0.5) * 8, oy + (rng() - 0.5) * 8, 0.78 + rng() * 0.22, ang + (rng() - 0.5) * 0.5, {
      flipH: rng() > 0.5,
      maskFn: foliageGuard,
    });
  }

  // 3. Coral-pink blossoms & mini bouquets strictly inside safe zone (ZERO half-cut flowers!)
  //    Safe logical range: [16..80] on open edges, [10..86] on connected edges -> never touches 120x120 border
  const xMin = hasL ? 14 : 20;
  const xMax = hasR ? 82 : 76;
  const yMin = hasN ? 14 : 20;
  const yMax = hasS ? 82 : 76;
  const placed = [];

  // 1-2 mini bouquets first for natural clustered rhythm
  const wantBouquets = mask === 0 ? 1 : 2;
  for (let attempt = 0; attempt < 60 && placed.length < wantBouquets; attempt++) {
    const bx = xMin + rng() * Math.max(2, xMax - xMin);
    const by = yMin + rng() * Math.max(2, yMax - yMin);
    if (evalConcaveKeepout(mask, bx, by, 28) < 0.85) continue;
    if (placed.some(([fx, fy]) => Math.hypot(fx - bx, fy - by) < 26)) continue;
    placed.push([bx, by]);
    const bq = comps.miniBouquets[Math.floor(rng() * comps.miniBouquets.length)];
    stampRotated(tile, bq, bx, by, 0.70 + rng() * 0.16, (rng() - 0.5) * Math.PI * 1.4, {
      flipH: rng() > 0.5,
    });
  }

  // 3-4 varied coral-pink single blossoms (20-28px)
  const wantSingles = mask === 0 ? 2 : 4;
  for (let attempt = 0; attempt < 90 && placed.length < wantBouquets + wantSingles; attempt++) {
    const bx = xMin + rng() * Math.max(2, xMax - xMin);
    const by = yMin + rng() * Math.max(2, yMax - yMin);
    if (evalConcaveKeepout(mask, bx, by, 26) < 0.85) continue;
    if (placed.some(([fx, fy]) => Math.hypot(fx - bx, fy - by) < 20)) continue;
    placed.push([bx, by]);
    const bloom = comps.blooms[Math.floor(rng() * comps.blooms.length)];
    const targetPx = 20 + rng() * 8.0;
    stampRotated(tile, bloom, bx, by, targetPx / Math.max(bloom.width, bloom.height), (rng() - 0.5) * Math.PI * 1.6, {
      flipH: rng() > 0.5,
    });
  }

  return tile;
}

function measureLogicCoveragePct(atlas, rowIdx, colCount, alphaThresh = 128) {
  let opaque = 0;
  const total = colCount * LOGIC_CELL * LOGIC_CELL;
  const y0 = rowIdx * TILE_SZ;
  for (let col = 0; col < colCount; col++) {
    const x0 = col * TILE_SZ;
    for (let ly = 0; ly < LOGIC_CELL; ly++) {
      for (let lx = 0; lx < LOGIC_CELL; lx++) {
        const px = x0 + PAD + lx;
        const py = y0 + PAD + ly;
        if (atlas.data[(py * atlas.width + px) * 4 + 3] >= alphaThresh) opaque++;
      }
    }
  }
  return (opaque / total) * 100;
}

function build3StagePreview(flowerAtlas, meta) {
  const cols = TEST_PREVIEW_GRID[0].length;
  const rows = TEST_PREVIEW_GRID.length;
  const w = cols * LOGIC_CELL;
  const h = rows * LOGIC_CELL;
  const panelPad = 24;
  const pw = w * 3 + panelPad * 4;
  const ph = h + panelPad * 2;
  const preview = createImage(pw, ph, [0, 0, 0, 255]); // Pure black backdrop!

  const baseBoard = createImage(w, h, [0, 0, 0, 255]);
  const floorAtlas = readPng(FLOOR_ATLAS_PATH);
  const maskToCol = new Map();
  for (let c = 0; c < meta.columns.length; c++) {
    const m = meta.columns[c].mask;
    if (!maskToCol.has(m)) maskToCol.set(m, []);
    maskToCol.get(m).push(c);
  }
  for (let y = 0; y < rows; y++) {
    for (let x = 0; x < cols; x++) {
      if (!isFilled(TEST_PREVIEW_GRID, x, y)) continue;
      const m = computeCanonicalMask(TEST_PREVIEW_GRID, x, y);
      const vars = maskToCol.get(m);
      const col = vars[(x * 7 + y * 13) % vars.length];
      blitAlpha(baseBoard, crop(floorAtlas, col * LOGIC_CELL, 0, LOGIC_CELL, LOGIC_CELL), x * LOGIC_CELL, y * LOGIC_CELL);
    }
  }

  const MECH_DEMO = [
    '..........',
    '..###.....',
    '..##......',
    '.......##.',
    '..#...###.',
    '.......#..',
    '..........',
    '..........',
  ];

  for (let rowIdx = 0; rowIdx < 3; rowIdx++) {
    const ox = panelPad + rowIdx * (w + panelPad);
    blitAlpha(preview, baseBoard, ox, panelPad);
    for (let y = 0; y < rows; y++) {
      for (let x = 0; x < cols; x++) {
        if (!isFilled(MECH_DEMO, x, y)) continue;
        const m = computeCanonicalMask(MECH_DEMO, x, y);
        const vars = maskToCol.get(m);
        const col = vars[(x * 11 + y * 5) % vars.length];
        const tile = crop(flowerAtlas, col * TILE_SZ, rowIdx * TILE_SZ, TILE_SZ, TILE_SZ);
        // Align 120x120 tile centered on 96x96 logic cell (offset by -PAD)
        blitAlpha(preview, tile, ox + x * LOGIC_CELL - PAD, panelPad + y * LOGIC_CELL - PAD);
      }
    }
  }

  const outPreview = path.join(WAVE2_OUT, 'flower_v2_120_preview.png');
  writePng(outPreview, preview.width, preview.height, preview.data);
  console.log(`Wrote 120x120 preview -> ${outPreview}`);
}

function main() {
  fs.mkdirSync(WAVE2_OUT, { recursive: true });
  const meta = JSON.parse(fs.readFileSync(META_PATH, 'utf8'));
  const comps = extractAllComponents();

  const atlas = createImage(meta.totalColumns * TILE_SZ, TILE_SZ * 3, [0, 0, 0, 0]);
  for (const colInfo of meta.columns) {
    const t0 = buildRow0Tile(colInfo, comps);
    const t1 = buildRow1Tile(colInfo, comps);
    const t2 = buildRow2Tile(colInfo, comps);
    blitAlpha(atlas, t0, colInfo.col * TILE_SZ, 0 * TILE_SZ);
    blitAlpha(atlas, t1, colInfo.col * TILE_SZ, 1 * TILE_SZ);
    blitAlpha(atlas, t2, colInfo.col * TILE_SZ, 2 * TILE_SZ);
  }

  const cov0 = measureLogicCoveragePct(atlas, 0, meta.totalColumns, 128);
  const cov1 = measureLogicCoveragePct(atlas, 1, meta.totalColumns, 128);
  const cov2 = measureLogicCoveragePct(atlas, 2, meta.totalColumns, 128);
  console.log(
    `Wave 2 120x120 Opaque Coverage (alpha>=128 in 96x96 logic cell): row0=${cov0.toFixed(1)}% | row1=${cov1.toFixed(1)}% | row2=${cov2.toFixed(1)}%`
  );

  const outPngPath = path.join(ROOT, 'Art/Tiles/TILE_Flower_Blob47_Animated_01.png');
  writePng(outPngPath, atlas.width, atlas.height, atlas.data);

  // Temporary .masks.json for GenBlob47MechWall.gd (deleted right after TerrainMech.tres rebuild)
  const maskList = meta.columns.map((c) => c.mask);
  fs.writeFileSync(`${outPngPath}.masks.json`, JSON.stringify({ col_masks: maskList }), 'utf8');

  build3StagePreview(atlas, meta);
  console.log(`Wrote ${atlas.width}x${atlas.height} (${TILE_SZ}x${TILE_SZ} tiles for ${LOGIC_CELL}x${LOGIC_CELL} logic) -> ${outPngPath}`);
}

main();
