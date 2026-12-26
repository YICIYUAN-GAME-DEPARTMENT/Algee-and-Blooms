import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  ISLAND_GRID,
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
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const ACT2_OUT = path.join(ROOT, 'tools/art/out/act2');
const META_PATH = path.join(ROOT, 'tools/art/out/blob47_skeleton_meta.json');

const RAW_FLOOR = path.join(ACT2_OUT, 'raw_act2_floor_elevated.png');
const RAW_ASPHALT = path.join(ACT2_OUT, 'raw_act2_asphalt_seamless.png');
const RAW_CURB = path.join(ACT2_OUT, 'raw_act2_curb_strip.png');
const RAW_DECALS = path.join(ACT2_OUT, 'raw_act2_decals.png');

function clamp01(v) {
  return Math.max(0, Math.min(1, v));
}

function findFiducialCenter(img, rx, ry, rw, rh) {
  let sumX = 0;
  let sumY = 0;
  let count = 0;
  const xEnd = Math.min(img.width, rx + rw);
  const yEnd = Math.min(img.height, ry + rh);
  for (let y = Math.max(0, ry); y < yEnd; y++) {
    for (let x = Math.max(0, rx); x < xEnd; x++) {
      const p = (y * img.width + x) * 4;
      const r = img.data[p];
      const g = img.data[p + 1];
      const b = img.data[p + 2];
      if (r > 150 && r - g > 50 && r - b > 50) {
        sumX += x;
        sumY += y;
        count++;
      }
    }
  }
  if (count < 10) return null;
  return { x: sumX / count, y: sumY / count, count };
}

function findWhiteValley(img, isX, fixedLo, fixedHi, scanLo, scanHi) {
  let runStart = -1;
  let bestMid = Math.floor((scanLo + scanHi) * 0.5);
  let bestLen = 0;
  let minPos = bestMid;
  let minHits = Infinity;
  for (let p = scanLo; p <= scanHi; p++) {
    let hits = 0;
    for (let q = fixedLo; q < fixedHi; q++) {
      const x = isX ? p : q;
      const y = isX ? q : p;
      const k = (y * img.width + x) * 4;
      const lum = 0.2126 * img.data[k] + 0.7152 * img.data[k + 1] + 0.0722 * img.data[k + 2];
      if (lum < 236) hits++;
    }
    if (hits === 0) {
      if (runStart < 0) runStart = p;
    } else if (runStart >= 0) {
      const len = p - runStart;
      if (len > bestLen) {
        bestLen = len;
        bestMid = Math.floor((runStart + p) * 0.5);
      }
      runStart = -1;
    }
    if (hits < minHits) {
      minHits = hits;
      minPos = p;
    }
  }
  if (runStart >= 0) {
    const len = scanHi - runStart + 1;
    if (len > bestLen) {
      bestLen = len;
      bestMid = Math.floor((runStart + scanHi) * 0.5);
    }
  }
  return bestLen > 0 ? bestMid : minPos;
}

function getOpaqueBounds(img, alphaThreshold = 24) {
  let minX = img.width;
  let minY = img.height;
  let maxX = -1;
  let maxY = -1;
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
  if (maxX < minX) {
    return { minX: 0, minY: 0, maxX: img.width - 1, maxY: img.height - 1, w: img.width, h: img.height };
  }
  return { minX, minY, maxX, maxY, w: maxX - minX + 1, h: maxY - minY + 1 };
}

function processFloorElevated(meta) {
  const raw = readPng(RAW_FLOOR);
  const box = Math.round(Math.min(raw.width, raw.height) * 0.10);
  const tl = findFiducialCenter(raw, 0, 0, box, box);
  const tr = findFiducialCenter(raw, raw.width - box, 0, box, box);
  const bl = findFiducialCenter(raw, 0, raw.height - box, box, box);
  const br = findFiducialCenter(raw, raw.width - box, raw.height - box, box, box);
  console.log('Act 2 elevated floor fiducials:', { tl, tr, bl, br });

  const expectedW = meta.gridWidth * meta.cellPx;   // 1248
  const expectedH = meta.gridHeight * meta.cellPx;  // 1152

  let aligned;
  if (tl && tr && bl && br) {
    const fLeft = (tl.x + bl.x) * 0.5;
    const fRight = (tr.x + br.x) * 0.5;
    const fTop = (tl.y + tr.y) * 0.5;
    const fBottom = (bl.y + br.y) * 0.5;
    const scaleX = (expectedW - 48) / (fRight - fLeft);
    const scaleY = (expectedH - 48) / (fBottom - fTop);
    const estW = Math.round(raw.width * scaleX);
    const estH = Math.round(raw.height * scaleY);
    const scaled = resizeBoxArea(raw, estW, estH);
    const offX = Math.round(fLeft * scaleX - 24);
    const offY = Math.round(fTop * scaleY - 24);
    aligned = crop(scaled, offX, offY, expectedW, expectedH);
    console.log(`Aligned floor via 4 fiducials: offset=(${offX},${offY}) est=${estW}x${estH}`);
  } else {
    throw new Error('Missing one or more red + fiducials on raw_act2_floor_elevated.png');
  }

  // Flood remove exterior white background + interior island white holes
  const w = aligned.width;
  const h = aligned.height;
  const total = w * h;
  const visited = new Uint8Array(total);
  const bg = new Uint8Array(total);
  const q = new Int32Array(total);
  let head = 0;
  let tail = 0;
  const thr = 236;

  const isBg = (idx, t) => {
    const p = idx * 4;
    if (aligned.data[p + 3] <= 12) return true;
    const r = aligned.data[p], g = aligned.data[p + 1], b = aligned.data[p + 2];
    return r >= t && g >= t && b >= t && (Math.max(r, g, b) - Math.min(r, g, b) <= 22);
  };
  const tryPush = (x, y, t) => {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    const idx = y * w + x;
    if (visited[idx] || !isBg(idx, t)) return;
    visited[idx] = 1;
    bg[idx] = 1;
    q[tail++] = idx;
  };

  for (let x = 0; x < w; x++) {
    tryPush(x, 0, thr);
    tryPush(x, h - 1, thr);
  }
  for (let y = 1; y < h - 1; y++) {
    tryPush(0, y, thr);
    tryPush(w - 1, y, thr);
  }
  for (let gy = 0; gy < meta.gridHeight; gy++) {
    for (let gx = 0; gx < meta.gridWidth; gx++) {
      if (isFilled(ISLAND_GRID, gx, gy)) continue;
      for (let oy = 12; oy <= meta.cellPx - 12; oy += 8) {
        for (let ox = 12; ox <= meta.cellPx - 12; ox += 8) {
          const sx = gx * meta.cellPx + ox;
          const sy = gy * meta.cellPx + oy;
          const idx = sy * w + sx;
          if (!visited[idx] && isBg(idx, 242)) {
            tryPush(sx, sy, thr);
          }
        }
      }
    }
  }
  while (head < tail) {
    const idx = q[head++];
    const x = idx % w;
    const y = (idx / w) | 0;
    tryPush(x - 1, y, thr);
    tryPush(x + 1, y, thr);
    tryPush(x, y - 1, thr);
    tryPush(x, y + 1, thr);
  }
  for (let i = 0; i < total; i++) {
    if (bg[i]) aligned.data[i * 4 + 3] = 0;
  }

  // Strip 4 outer corner registration crosshairs
  for (const [fx, fy] of [[0, 0], [w - 56, 0], [0, h - 56], [w - 56, h - 56]]) {
    for (let y = fy; y < fy + 56; y++) {
      for (let x = fx; x < fx + 56; x++) {
        if (x >= 0 && y >= 0 && x < w && y < h) {
          aligned.data[(y * w + x) * 4 + 3] = 0;
        }
      }
    }
  }

  const cleaned = decontaminateEdges(aligned, {
    inkRgb: [40, 48, 46],
    bgRgb: [255, 255, 255],
    alphaLow: 22,
    alphaHigh: 245,
    pullStrength: 0.88,
  });

  // Slice 54 columns in ascending canonical blob order
  const cell = meta.cellPx;
  const atlas = createImage(meta.columns.length * cell, cell, [0, 0, 0, 0]);
  for (let i = 0; i < meta.columns.length; i++) {
    const colInfo = meta.columns[i];
    const tile = crop(cleaned, colInfo.x * cell, colInfo.y * cell, cell, cell);
    blitAlpha(atlas, tile, i * cell, 0);
  }

  // Gentle top-slab equalization across connected edges using mask=255 interior mean
  let sumR = 0, sumG = 0, sumB = 0, cnt = 0;
  for (let c = 0; c < meta.columns.length; c++) {
    if (meta.columns[c].mask !== 255) continue;
    for (let y = 16; y < 80; y++) {
      for (let x = 16; x < 80; x++) {
        const p = (y * atlas.width + (c * cell + x)) * 4;
        if (atlas.data[p + 3] < 240) continue;
        const r = atlas.data[p], g = atlas.data[p + 1], b = atlas.data[p + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        if (lum < 120) continue;
        sumR += r; sumG += g; sumB += b; cnt++;
      }
    }
  }
  if (cnt > 0) {
    const targetR = sumR / cnt;
    const targetG = sumG / cnt;
    const targetB = sumB / cnt;
    for (let c = 0; c < meta.columns.length; c++) {
      const hasS = (meta.columns[c].mask & 64) !== 0;
      const topLim = hasS ? cell : cell - 26;
      let tr = 0, tg = 0, tb = 0, tc = 0;
      for (let y = 10; y < topLim - 8; y++) {
        for (let x = 10; x < cell - 10; x++) {
          const p = (y * atlas.width + (c * cell + x)) * 4;
          if (atlas.data[p + 3] < 240) continue;
          const r = atlas.data[p], g = atlas.data[p + 1], b = atlas.data[p + 2];
          if (0.2126 * r + 0.7152 * g + 0.0722 * b < 130) continue;
          tr += r; tg += g; tb += b; tc++;
        }
      }
      if (tc < 40) continue;
      const dR = (targetR - tr / tc) * 0.48;
      const dG = (targetG - tg / tc) * 0.48;
      const dB = (targetB - tb / tc) * 0.48;
      for (let y = 0; y < topLim; y++) {
        for (let x = 0; x < cell; x++) {
          const p = (y * atlas.width + (c * cell + x)) * 4;
          if (atlas.data[p + 3] < 220) continue;
          const r = atlas.data[p], g = atlas.data[p + 1], b = atlas.data[p + 2];
          const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
          const w = clamp01((lum - 115) / 45);
          if (w <= 0) continue;
          atlas.data[p] = Math.round(Math.max(0, Math.min(255, r + dR * w)));
          atlas.data[p + 1] = Math.round(Math.max(0, Math.min(255, g + dG * w)));
          atlas.data[p + 2] = Math.round(Math.max(0, Math.min(255, b + dB * w)));
        }
      }
    }
  }

  const outPath = path.join(ROOT, 'Art/Tiles/TILE_Act2_Overpass_Blob47.png');
  writePng(outPath, atlas.width, atlas.height, atlas.data);
  const qa = analyzeValueHierarchy(atlas, 'floor');
  console.log('Act 2 floor QA:', { size: `${atlas.width}x${atlas.height}`, meanPct: qa.meanPct, stdPct: qa.stdPct, pass: qa.pass, issues: qa.issues });

  // Render TEST_PREVIEW_GRID continuity preview
  const maskToCol = new Map();
  for (let i = 0; i < meta.columns.length; i++) {
    if (!maskToCol.has(meta.columns[i].mask)) maskToCol.set(meta.columns[i].mask, i);
  }
  const gw = TEST_PREVIEW_GRID[0].length;
  const gh = TEST_PREVIEW_GRID.length;
  const prev = createImage(gw * cell, gh * cell, [18, 22, 24, 255]);
  for (let gy = 0; gy < gh; gy++) {
    for (let gx = 0; gx < gw; gx++) {
      if (!isFilled(TEST_PREVIEW_GRID, gx, gy)) continue;
      const m = computeCanonicalMask(TEST_PREVIEW_GRID, gx, gy);
      const col = maskToCol.get(m) ?? 0;
      const tile = crop(atlas, col * cell, 0, cell, cell);
      blitAlpha(prev, tile, gx * cell, gy * cell);
    }
  }
  writePng(path.join(ACT2_OUT, 'act2_floor_preview.png'), prev.width, prev.height, prev.data);
}

function makeToroidalSeamless(img, blendPx) {
  const { width: w, height: h, data } = img;
  const out = createImage(w, h, [0, 0, 0, 255]);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const dstP = (y * w + x) * 4;
      const r0 = data[dstP], g0 = data[dstP + 1], b0 = data[dstP + 2];

      const wx = x < blendPx ? (blendPx - x) / blendPx : (x >= w - blendPx ? (x - (w - blendPx - 1)) / blendPx : 0);
      const wy = y < blendPx ? (blendPx - y) / blendPx : (y >= h - blendPx ? (y - (h - blendPx - 1)) / blendPx : 0);

      let r = r0, g = g0, b = b0;
      if (wx > 0) {
        const oppX = (x + (w >> 1)) % w;
        const p2 = (y * w + oppX) * 4;
        const t = wx * wx * (3 - 2 * wx) * 0.5;
        r = r * (1 - t) + data[p2] * t;
        g = g * (1 - t) + data[p2 + 1] * t;
        b = b * (1 - t) + data[p2 + 2] * t;
      }
      if (wy > 0) {
        const oppY = (y + (h >> 1)) % h;
        const p2 = (oppY * w + x) * 4;
        const t = wy * wy * (3 - 2 * wy) * 0.5;
        r = r * (1 - t) + data[p2] * t;
        g = g * (1 - t) + data[p2 + 1] * t;
        b = b * (1 - t) + data[p2 + 2] * t;
      }
      out.data[dstP] = Math.round(r);
      out.data[dstP + 1] = Math.round(g);
      out.data[dstP + 2] = Math.round(b);
      out.data[dstP + 3] = 255;
    }
  }
  return out;
}

function processAsphalt() {
  const raw = readPng(RAW_ASPHALT);
  const side = Math.min(raw.width, raw.height);
  const cropped = crop(raw, Math.floor((raw.width - side) * 0.5), Math.floor((raw.height - side) * 0.5), side, side);
  const resized = resizeBoxArea(cropped, 256, 256);
  const seamless = makeToroidalSeamless(resized, 18);

  // Measure & gently center luminance around 57.5% (146.6 / 255)
  let sum = 0, cnt = 0;
  for (let i = 0; i < 256 * 256; i++) {
    const p = i * 4;
    sum += 0.2126 * seamless.data[p] + 0.7152 * seamless.data[p + 1] + 0.0722 * seamless.data[p + 2];
    cnt++;
  }
  const meanLum = sum / cnt;
  const shift = (146.6 - meanLum) * 0.75;
  for (let i = 0; i < 256 * 256; i++) {
    const p = i * 4;
    seamless.data[p] = Math.round(Math.max(0, Math.min(255, seamless.data[p] + shift)));
    seamless.data[p + 1] = Math.round(Math.max(0, Math.min(255, seamless.data[p + 1] + shift)));
    seamless.data[p + 2] = Math.round(Math.max(0, Math.min(255, seamless.data[p + 2] + shift)));
  }

  const outPath = path.join(ROOT, 'Art/Tiles/TILE_Act2_AsphaltSeamless.png');
  writePng(outPath, 256, 256, seamless.data);

  let sq = 0, s2 = 0;
  for (let i = 0; i < 256 * 256; i++) {
    const p = i * 4;
    const l = (0.2126 * seamless.data[p] + 0.7152 * seamless.data[p + 1] + 0.0722 * seamless.data[p + 2]) / 255 * 100;
    s2 += l;
  }
  const mPct = s2 / (256 * 256);
  for (let i = 0; i < 256 * 256; i++) {
    const p = i * 4;
    const l = (0.2126 * seamless.data[p] + 0.7152 * seamless.data[p + 1] + 0.0722 * seamless.data[p + 2]) / 255 * 100;
    sq += (l - mPct) * (l - mPct);
  }
  console.log('Act 2 asphalt QA:', { size: '256x256', meanPct: mPct.toFixed(1), stdPct: Math.sqrt(sq / (256 * 256)).toFixed(1) });
}

function processCurbStrip() {
  const raw = readPng(RAW_CURB);
  // Find vertical opaque band of the curb (rows where mean luminance < 245)
  let topY = 0;
  let botY = raw.height - 1;
  for (let y = 0; y < raw.height; y++) {
    let dark = 0;
    for (let x = 0; x < raw.width; x += 8) {
      const p = (y * raw.width + x) * 4;
      const lum = 0.2126 * raw.data[p] + 0.7152 * raw.data[p + 1] + 0.0722 * raw.data[p + 2];
      if (lum < 238) dark++;
    }
    if (dark > 40) { topY = y; break; }
  }
  for (let y = raw.height - 1; y >= topY; y--) {
    let dark = 0;
    for (let x = 0; x < raw.width; x += 8) {
      const p = (y * raw.width + x) * 4;
      const lum = 0.2126 * raw.data[p] + 0.7152 * raw.data[p + 1] + 0.0722 * raw.data[p + 2];
      if (lum < 238) dark++;
    }
    if (dark > 40) { botY = y; break; }
  }
  // Crop slightly inside outer white anti-alias fringe so curb fills full v=0..1 cleanly
  const y0 = Math.min(raw.height - 10, topY + 6);
  const hBand = Math.max(20, (botY - 6) - y0);
  const band = crop(raw, 0, y0, raw.width, hBand);
  console.log(`Curb band detected: y=[${topY}, ${botY}] cropped=[${y0}, ${y0 + hBand}] (${band.width}x${band.height})`);

  // Resize to 512x64 first? Plan specifies 256x64 horizontally seamless strip
  const resized = resizeBoxArea(band, 256, 64);
  const blend = 16;
  const out = createImage(256, 64, [0, 0, 0, 255]);
  for (let y = 0; y < 64; y++) {
    for (let x = 0; x < 256; x++) {
      const p0 = (y * 256 + x) * 4;
      let r = resized.data[p0], g = resized.data[p0 + 1], b = resized.data[p0 + 2];
      if (x < blend || x >= 256 - blend) {
        const w = x < blend ? (blend - x) / blend : (x - (256 - blend - 1)) / blend;
        const oppX = (x + 128) % 256;
        const p2 = (y * 256 + oppX) * 4;
        const t = w * w * (3 - 2 * w) * 0.5;
        r = r * (1 - t) + resized.data[p2] * t;
        g = g * (1 - t) + resized.data[p2 + 1] * t;
        b = b * (1 - t) + resized.data[p2 + 2] * t;
      }
      out.data[p0] = Math.round(r);
      out.data[p0 + 1] = Math.round(g);
      out.data[p0 + 2] = Math.round(b);
      out.data[p0 + 3] = 255;
    }
  }
  const outPath = path.join(ROOT, 'Art/Tiles/TILE_Act2_CurbStrip.png');
  writePng(outPath, 256, 64, out.data);
  console.log('Act 2 curb strip saved: 256x64');
}

function processDecals() {
  const sheet = readPng(RAW_DECALS);
  const midY = findWhiteValley(sheet, false, 0, sheet.width, Math.floor(sheet.height * 0.38), Math.floor(sheet.height * 0.62));
  const splitRow = (y0, y1) => {
    const x1 = findWhiteValley(sheet, true, y0, y1, Math.floor(sheet.width * 0.18), Math.floor(sheet.width * 0.34));
    const x2 = findWhiteValley(sheet, true, y0, y1, Math.floor(sheet.width * 0.42), Math.floor(sheet.width * 0.58));
    const x3 = findWhiteValley(sheet, true, y0, y1, Math.floor(sheet.width * 0.66), Math.floor(sheet.width * 0.82));
    return [0, x1, x2, x3, sheet.width];
  };
  const r0Xs = splitRow(0, midY);
  const r1Xs = splitRow(midY, sheet.height);
  console.log('Decals splits:', { midY, r0Xs, r1Xs });

  const cell = 96;
  const maxFit = 80;
  const atlas = createImage(cell * 4, cell * 2, [0, 0, 0, 0]);

  const rows = [
    { y0: 0, y1: midY, xs: r0Xs },
    { y0: midY, y1: sheet.height, xs: r1Xs },
  ];

  for (let r = 0; r < 2; r++) {
    for (let c = 0; c < 4; c++) {
      const sub = crop(sheet, rows[r].xs[c], rows[r].y0, rows[r].xs[c + 1] - rows[r].xs[c], rows[r].y1 - rows[r].y0);
      let cleaned = floodRemoveWhiteBg(sub, 236, 20);
      if (r === 0 && c === 0) {
        // 清理第 0 格柏油裂纹内部闭合白底三角形
        const d = cleaned.data;
        for (let i = 0; i < cleaned.width * cleaned.height; i++) {
          const p = i * 4;
          if (d[p + 3] === 0) continue;
          const cr = d[p], cg = d[p + 1], cb = d[p + 2];
          const lum = 0.2126 * cr + 0.7152 * cg + 0.0722 * cb;
          const ch = Math.max(cr, cg, cb) - Math.min(cr, cg, cb);
          if (lum >= 224 && ch <= 18) d[p + 3] = 0;
        }
      }
      cleaned = decontaminateEdges(cleaned, {
        inkRgb: [40, 48, 46],
        bgRgb: [255, 255, 255],
        alphaLow: 16,
        alphaHigh: 245,
        pullStrength: 0.82,
      });
      const b = getOpaqueBounds(cleaned, 24);
      const tight = crop(cleaned, b.minX, b.minY, b.w, b.h);
      const scale = Math.min(maxFit / tight.width, maxFit / tight.height);
      const nw = Math.max(1, Math.round(tight.width * scale));
      const nh = Math.max(1, Math.round(tight.height * scale));
      const fitted = resizeBoxArea(tight, nw, nh);
      const dx = c * cell + Math.round((cell - nw) * 0.5);
      const dy = r * cell + Math.round((cell - nh) * 0.5);
      blitAlpha(atlas, fitted, dx, dy);
    }
  }

  fs.mkdirSync(path.join(ROOT, 'Art/Decals'), { recursive: true });
  const outPath = path.join(ROOT, 'Art/Decals/DECALS_Act2.png');
  writePng(outPath, atlas.width, atlas.height, atlas.data);
  console.log('Act 2 decals atlas saved: 384x192 (4x2 @ 96x96)');
}

function main() {
  const meta = JSON.parse(fs.readFileSync(META_PATH, 'utf8'));
  processFloorElevated(meta);
  processAsphalt();
  processCurbStrip();
  processDecals();
}

main();
