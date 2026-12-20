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
  analyzeValueHierarchy,
  adjustLuminanceContrast,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const WAVE2_OUT = path.join(ROOT, 'tools/art/out/wave2');
const META_PATH = path.join(ROOT, 'tools/art/out/blob47_skeleton_meta.json');
const RAW_RIM = path.join(WAVE2_OUT, 'raw_act1_rim_kit.png');
const OUT_DIR = path.join(ROOT, 'Art/Props/Rim');
const FLOOR_ATLAS_PATH = path.join(ROOT, 'Art/Tiles/TILE_Grass_Blob47_01.png');

const CELL = 96;

const RIM_SPECS = [
  { row: 0, col: 0, file: 'RIM_Act1_Canopy_Wide.png', maxW: 256, maxH: 256, targetMean: 29.0, contrast: 1.05, clipped: true },
  { row: 0, col: 1, file: 'RIM_Act1_Canopy_Broad.png', maxW: 240, maxH: 240, targetMean: 28.5, contrast: 1.05, clipped: true },
  { row: 0, col: 2, file: 'RIM_Act1_Tree_Clump.png', maxW: 168, maxH: 168, targetMean: 30.0, contrast: 1.06, clipped: true },
  { row: 1, col: 0, file: 'RIM_Act1_Shrub_A.png', maxW: 156, maxH: 156, targetMean: 31.0, contrast: 1.05, clipped: false },
  { row: 1, col: 1, file: 'RIM_Act1_Shrub_B.png', maxW: 158, maxH: 158, targetMean: 31.0, contrast: 1.05, clipped: true },
  { row: 1, col: 2, file: 'RIM_Act1_Shrub_C.png', maxW: 156, maxH: 156, targetMean: 32.0, contrast: 1.05, clipped: true },
  { row: 2, col: 0, file: 'RIM_Act1_South_LowA.png', maxW: 164, maxH: 108, targetMean: 27.5, contrast: 1.04, clipped: false },
  { row: 2, col: 1, file: 'RIM_Act1_South_LowB.png', maxW: 172, maxH: 102, targetMean: 27.0, contrast: 1.04, clipped: true },
  { row: 2, col: 2, file: 'RIM_Act1_Outer_Puff.png', maxW: 192, maxH: 192, targetMean: 22.0, contrast: 1.04, clipped: true },
];

function findWhiteValleyX(img, y0, y1, xLo, xHi) {
  let runStart = -1;
  let bestMid = Math.floor((xLo + xHi) * 0.5);
  let bestLen = 0;
  let minX = bestMid;
  let minHits = Infinity;
  for (let x = xLo; x <= xHi; x++) {
    let hits = 0;
    for (let y = y0; y < y1; y++) {
      const k = (y * img.width + x) * 4;
      const lum = 0.2126 * img.data[k] + 0.7152 * img.data[k + 1] + 0.0722 * img.data[k + 2];
      if (lum < 235) hits++;
    }
    if (hits === 0) {
      if (runStart < 0) runStart = x;
    } else if (runStart >= 0) {
      const len = x - runStart;
      if (len > bestLen) {
        bestLen = len;
        bestMid = Math.floor((runStart + x) * 0.5);
      }
      runStart = -1;
    }
    if (hits < minHits) {
      minHits = hits;
      minX = x;
    }
  }
  if (runStart >= 0) {
    const len = xHi - runStart + 1;
    if (len > bestLen) {
      bestLen = len;
      bestMid = Math.floor((runStart + xHi) * 0.5);
    }
  }
  return bestLen > 0 ? bestMid : minX;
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

function clearEnclosedWhitePockets(img) {
  const { width: w, height: h, data } = img;
  for (let i = 0; i < w * h; i++) {
    const p = i * 4;
    if (data[p + 3] === 0) continue;
    const r = data[p], g = data[p + 1], b = data[p + 2];
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const chroma = Math.max(r, g, b) - Math.min(r, g, b);
    if (lum >= 232 && chroma <= 14) {
      data[p + 3] = 0;
    } else if (lum >= 216 && chroma <= 12) {
      const t = (232 - lum) / 16;
      data[p + 3] = Math.round(data[p + 3] * Math.max(0, Math.min(1, t)));
    }
  }
}

function hash01(ix, iy, salt) {
  let h = (ix * 374761393) ^ (iy * 668265263) ^ (salt * 1442695041);
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  h = h ^ (h >>> 16);
  return (h >>> 0) / 4294967296;
}

function smoothstep(e0, e1, x) {
  const t = Math.max(0, Math.min(1, (x - e0) / (e1 - e0 || 1)));
  return t * t * (3 - 2 * t);
}

function blitRimWithFade(dst, src, cx, cy, offsetX, offsetY, scale, flipH, tint, distFn, fadeParams) {
  const dw = src.width * scale;
  const dh = src.height * scale;
  const x0 = cx + (offsetX - src.width * 0.5) * scale;
  const y0 = cy + (offsetY - src.height * 0.5) * scale;
  const ix0 = Math.max(0, Math.floor(x0));
  const ix1 = Math.min(dst.width - 1, Math.ceil(x0 + dw));
  const iy0 = Math.max(0, Math.floor(y0));
  const iy1 = Math.min(dst.height - 1, Math.ceil(y0 + dh));

  for (let y = iy0; y <= iy1; y++) {
    const sy = ((y + 0.5 - y0) / dh) * src.height;
    if (sy < 0 || sy >= src.height - 1) continue;
    const iy = Math.floor(sy);
    const fy = sy - iy;
    for (let x = ix0; x <= ix1; x++) {
      let sx = ((x + 0.5 - x0) / dw) * src.width;
      if (flipH) sx = src.width - sx;
      if (sx < 0 || sx >= src.width - 1) continue;
      const ix = Math.floor(sx);
      const fx = sx - ix;

      const p00 = (iy * src.width + ix) * 4;
      const p10 = (iy * src.width + ix + 1) * 4;
      const p01 = ((iy + 1) * src.width + ix) * 4;
      const p11 = ((iy + 1) * src.width + ix + 1) * 4;
      const w00 = (1 - fx) * (1 - fy);
      const w10 = fx * (1 - fy);
      const w01 = (1 - fx) * fy;
      const w11 = fx * fy;
      const wa = w00 * src.data[p00 + 3] + w10 * src.data[p10 + 3] + w01 * src.data[p01 + 3] + w11 * src.data[p11 + 3];
      if (wa <= 4) continue;

      let sr = (w00 * src.data[p00 + 3] * src.data[p00] + w10 * src.data[p10 + 3] * src.data[p10] + w01 * src.data[p01 + 3] * src.data[p01] + w11 * src.data[p11 + 3] * src.data[p11]) / wa;
      let sg = (w00 * src.data[p00 + 3] * src.data[p00 + 1] + w10 * src.data[p10 + 3] * src.data[p10 + 1] + w01 * src.data[p01 + 3] * src.data[p01 + 1] + w11 * src.data[p11 + 3] * src.data[p11 + 1]) / wa;
      let sb = (w00 * src.data[p00 + 3] * src.data[p00 + 2] + w10 * src.data[p10 + 3] * src.data[p10 + 2] + w01 * src.data[p01 + 3] * src.data[p01 + 2] + w11 * src.data[p11 + 3] * src.data[p11 + 2]) / wa;

      sr *= tint[0];
      sg *= tint[1];
      sb *= tint[2];

      const d = distFn(x + 0.5, y + 0.5);
      const darkT = smoothstep(fadeParams.darkStart, fadeParams.darkEnd, d) * 0.92;
      sr *= 1 - darkT;
      sg *= 1 - darkT;
      sb *= 1 - darkT;
      const fadeT = smoothstep(fadeParams.fadeStart, fadeParams.fadeEnd, d);
      const sa = (wa / 255) * tint[3] * (1 - fadeT);
      if (sa <= 0.004) continue;

      const dp = (y * dst.width + x) * 4;
      const da = dst.data[dp + 3] / 255;
      const outA = sa + da * (1 - sa);
      dst.data[dp] = Math.round((sr * sa + dst.data[dp] * da * (1 - sa)) / outA);
      dst.data[dp + 1] = Math.round((sg * sa + dst.data[dp + 1] * da * (1 - sa)) / outA);
      dst.data[dp + 2] = Math.round((sb * sa + dst.data[dp + 2] * da * (1 - sa)) / outA);
      dst.data[dp + 3] = Math.round(Math.min(1, outA) * 255);
    }
  }
}

function buildRimPreview(sprites, meta) {
  const cols = TEST_PREVIEW_GRID[0].length;
  const rows = TEST_PREVIEW_GRID.length;
  const pad = 3;
  const W = (cols + pad * 2) * CELL;
  const H = (rows + pad * 2) * CELL;
  const canvas = createImage(W, H, [0, 0, 0, 255]); // Pure black #000000 void

  const floorSet = new Set();
  const floorCoords = [];
  for (let y = 0; y < rows; y++) {
    for (let x = 0; x < cols; x++) {
      if (isFilled(TEST_PREVIEW_GRID, x, y)) {
        floorSet.add(`${x},${y}`);
        floorCoords.push([pad + x + 0.5, pad + y + 0.5]);
      }
    }
  }

  const distFn = (px, py) => {
    const wx = px / CELL;
    const wy = py / CELL;
    const cx = Math.floor(wx) - pad;
    const cy = Math.floor(wy) - pad;
    if (floorSet.has(`${cx},${cy}`)) return 0;
    let minD2 = 9999;
    for (const [fx, fy] of floorCoords) {
      const dx = Math.max(0, Math.abs(wx - fx) - 0.5);
      const dy = Math.max(0, Math.abs(wy - fy) - 0.5);
      const d2 = dx * dx + dy * dy;
      if (d2 < minD2) minD2 = d2;
    }
    return Math.min(1, Math.sqrt(minD2) / 2.6);
  };

  const ring1 = new Set();
  for (const key of floorSet) {
    const [x, y] = key.split(',').map(Number);
    for (let oy = -1; oy <= 1; oy++) {
      for (let ox = -1; ox <= 1; ox++) {
        if (!ox && !oy) continue;
        const nk = `${x + ox},${y + oy}`;
        if (!floorSet.has(nk)) ring1.add(nk);
      }
    }
  }
  const ring2 = new Set();
  for (const key of ring1) {
    const [x, y] = key.split(',').map(Number);
    for (let oy = -1; oy <= 1; oy++) {
      for (let ox = -1; ox <= 1; ox++) {
        if (!ox && !oy) continue;
        const nk = `${x + ox},${y + oy}`;
        if (!floorSet.has(nk) && !ring1.has(nk)) ring2.add(nk);
      }
    }
  }

  const parseSorted = (s) =>
    [...s]
      .map((k) => k.split(',').map(Number))
      .sort((a, b) => (a[1] !== b[1] ? a[1] - b[1] : a[0] - b[0]));

  // 1. Dark under-cushion at EVERY Ring 1 cell + Ring 2 outer puffs (seals all #000000 pinholes behind trunks & pockets!)
  const backParams = { darkStart: 0.08, darkEnd: 0.72, fadeStart: 0.34, fadeEnd: 0.94 };
  const ring2Items = [];
  for (const [x, y] of parseSorted(ring1)) {
    const cx = (pad + x + 0.5) * CELL + (hash01(x, y, 0x1A2B) * 2 - 1) * 6;
    const cy = (pad + y + 0.5) * CELL + (hash01(x, y, 0x2B3C) * 2 - 1) * 6;
    const sc = 1.08 + hash01(x, y, 0x3C4D) * 0.16;
    const flipH = hash01(x, y, 0x4D5E) > 0.5;
    ring2Items.push({ sp: sprites.RIM_Act1_Outer_Puff, cx, cy, sc, flipH, tint: [0.58, 0.64, 0.60, 0.98] });
  }
  for (const [x, y] of parseSorted(ring2)) {
    const isSouthOuter = ring1.has(`${x},${y - 1}`) && !ring1.has(`${x},${y + 1}`);
    const sp = isSouthOuter || hash01(x, y, 0x1144) > 0.28 ? sprites.RIM_Act1_Outer_Puff : sprites.RIM_Act1_Canopy_Broad;
    const cx = (pad + x + 0.5) * CELL + (hash01(x, y, 0x2233) * 2 - 1) * 14;
    const cy = (pad + y + 0.5) * CELL + (hash01(x, y, 0x3344) * 2 - 1) * 12 + (isSouthOuter ? 2 : -4);
    const sc = (isSouthOuter ? 1.04 : 1.14) + hash01(x, y, 0x4455) * 0.26;
    const flipH = hash01(x, y, 0x5566) > 0.5;
    const tint = isSouthOuter ? [0.52, 0.58, 0.54, 0.92] : [0.64, 0.70, 0.66, 0.96];
    ring2Items.push({ sp, cx, cy, sc, flipH, tint });
  }
  ring2Items.sort((a, b) => a.cy - b.cy);
  for (const it of ring2Items) {
    blitRimWithFade(canvas, it.sp, it.cx, it.cy, 0, 0, it.sc, it.flipH, it.tint, distFn, backParams);
  }

  // 2. Ground layer (recessed floor 47-blob)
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
      blitAlpha(canvas, crop(floorAtlas, col * CELL, 0, CELL, CELL), (pad + x) * CELL, (pad + y) * CELL);
    }
  }

  // 3. Ring 1 forest rim (Y-sorted, tightened to hug sunken clearing edges with zero pinholes!)
  const frontParams = { darkStart: 0.16, darkEnd: 0.80, fadeStart: 0.44, fadeEnd: 0.96 };
  const consumed = new Set();
  const sideArr = [sprites.RIM_Act1_Shrub_A, sprites.RIM_Act1_Shrub_B, sprites.RIM_Act1_Shrub_C, sprites.RIM_Act1_Tree_Clump];
  const southArr = [sprites.RIM_Act1_South_LowA, sprites.RIM_Act1_South_LowB];
  const wideArr = [sprites.RIM_Act1_Canopy_Wide, sprites.RIM_Act1_Canopy_Broad];
  const frontItems = [];

  for (const [x, y] of parseSorted(ring1)) {
    const key = `${x},${y}`;
    if (consumed.has(key)) continue;
    const hasN = floorSet.has(`${x},${y - 1}`);
    const hasS = floorSet.has(`${x},${y + 1}`);
    const hasL = floorSet.has(`${x - 1},${y}`);
    const hasR = floorSet.has(`${x + 1},${y}`);
    const isPureSouth = hasN && !hasS && !hasL && !hasR;
    const flipH = hash01(x, y, 0x7711) > 0.5;
    const jx = (hash01(x, y, 0x8822) * 2 - 1) * 5;
    const jy = (hash01(x, y, 0x9933) * 2 - 1) * 4;

    if (isPureSouth) {
      const sp = southArr[Math.abs(x * 31 + y * 17) % southArr.length];
      const cx = (pad + x + 0.5) * CELL + jx;
      const cy = (pad + y + 0.5) * CELL - 2 + jy * 0.35;
      const sc = 1.12 + hash01(x, y, 0xAA44) * 0.14;
      frontItems.push({ sp, cx, cy, oy: -CELL * 0.04, sc, flipH, tint: [0.76, 0.80, 0.78, 1.0] });
      continue;
    }

    if (hasS && ring1.has(`${x + 1},${y}`) && !consumed.has(`${x + 1},${y}`) && floorSet.has(`${x + 1},${y + 1}`)) {
      if (hash01(x, y, 0xBB55) < 0.78) {
        consumed.add(key);
        consumed.add(`${x + 1},${y}`);
        const sp = wideArr[Math.abs(x * 13 + y * 29) % wideArr.length];
        const cx = (pad + x + 1.0) * CELL + jx * 0.5;
        const cy = (pad + y + 0.5) * CELL + CELL * 0.32 + jy * 0.35;
        const sc = 1.08 + hash01(x, y, 0xCC66) * 0.14;
        frontItems.push({ sp, cx, cy, oy: -CELL * 0.44, sc, flipH, tint: [0.95, 0.98, 0.95, 1.0] });
        continue;
      }
    }

    let sp = sideArr[Math.abs((x * 73856093) ^ (y * 19349663)) % sideArr.length];
    if (hasS && hash01(x, y, 0xDD77) < 0.55) sp = sprites.RIM_Act1_Tree_Clump;
    let pullX = 0;
    let pullY = 0;
    if (hasL) pullX -= 18;
    if (hasR) pullX += 18;
    if (hasS) pullY += 22;
    if (hasN && !hasS) pullY += 8;
    const cx = (pad + x + 0.5) * CELL + pullX + jx;
    const cy = (pad + y + 0.5) * CELL + pullY + jy;
    const sc = (sp === sprites.RIM_Act1_Tree_Clump ? 1.02 : 0.98) + hash01(x, y, 0xEE88) * 0.18;
    frontItems.push({ sp, cx, cy, oy: -CELL * 0.24, sc, flipH, tint: [0.92, 0.96, 0.93, 1.0] });
  }
  frontItems.sort((a, b) => a.cy - b.cy);
  for (const it of frontItems) {
    blitRimWithFade(canvas, it.sp, it.cx, it.cy, 0, it.oy, it.sc, it.flipH, it.tint, distFn, frontParams);
  }

  const outPreview = path.join(WAVE2_OUT, 'act1_rpgmaker_rim_preview.png');
  writePng(outPreview, canvas.width, canvas.height, canvas.data);
  console.log(`Wrote rim preview ${canvas.width}x${canvas.height} -> ${outPreview}`);
}

function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });
  const onlyClipped = process.argv.includes('--only-clipped');
  const sheet = readPng(RAW_RIM);
  const ch = Math.floor(sheet.height / 3);
  const rowBounds = [];
  for (let r = 0; r < 3; r++) {
    const y0 = r * ch;
    const y1 = r === 2 ? sheet.height : (r + 1) * ch;
    const x1 = findWhiteValleyX(sheet, y0, y1, 550, 820);
    const x2 = findWhiteValleyX(sheet, y0, y1, 1250, 1560);
    rowBounds.push({ y0, y1, cuts: [0, x1, x2, sheet.width] });
    console.log(`Row ${r} white-gap valleys: ${x1}, ${x2}`);
  }
  const sprites = {};

  for (const spec of RIM_SPECS) {
    const outPath = path.join(OUT_DIR, spec.file);
    if (onlyClipped && !spec.clipped) {
      if (fs.existsSync(outPath)) sprites[path.basename(spec.file, '.png')] = readPng(outPath);
      console.log(`[SKIP] ${spec.file} (already clean)`);
      continue;
    }
    const rb = rowBounds[spec.row];
    const x0 = rb.cuts[spec.col];
    const x1 = rb.cuts[spec.col + 1];
    const rawCell = crop(sheet, x0, rb.y0, x1 - x0, rb.y1 - rb.y0);
    const keyed = floodRemoveWhiteBg(rawCell, 238, 18);
    clearEnclosedWhitePockets(keyed);
    const clean = decontaminateEdges(keyed, {
      inkRgb: [40, 48, 46],
      bgRgb: [255, 255, 255],
      alphaLow: 16,
      alphaHigh: 245,
      pullStrength: 0.84,
    });
    const b = getOpaqueBounds(clean, 24);
    const trimmed = crop(clean, b.minX, b.minY, b.w, b.h);
    const scale = Math.min(spec.maxW / trimmed.width, spec.maxH / trimmed.height);
    const tw = Math.max(8, Math.round(trimmed.width * scale));
    const th = Math.max(8, Math.round(trimmed.height * scale));
    let resized = resizeBoxArea(trimmed, tw, th);
    resized = adjustLuminanceContrast(resized, {
      targetMeanPct: spec.targetMean,
      contrastScale: spec.contrast,
    });

    writePng(outPath, resized.width, resized.height, resized.data);
    const qa = analyzeValueHierarchy(resized, 'obstacle');
    console.log(
      `[RIM] ${spec.file} ${resized.width}x${resized.height} x=[${x0}..${x1}] mean=${qa.meanPct.toFixed(1)}% std=${qa.stdPct.toFixed(1)}%`
    );
    sprites[path.basename(spec.file, '.png')] = resized;
  }

  if (!onlyClipped) {
    const meta = JSON.parse(fs.readFileSync(META_PATH, 'utf8'));
    buildRimPreview(sprites, meta);
  }
}

main();
