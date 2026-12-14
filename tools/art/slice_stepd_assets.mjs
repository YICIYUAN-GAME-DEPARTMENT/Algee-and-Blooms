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
  adjustLuminanceContrast,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const WAVE2_OUT = path.join(ROOT, 'tools/art/out/wave2');
const META_PATH = path.join(ROOT, 'tools/art/out/blob47_skeleton_meta.json');

const RAW_FLOOR_REC = path.join(WAVE2_OUT, 'raw_floor_recessed.png');
const RAW_CHARLIE = path.join(WAVE2_OUT, 'raw_charlie_topdown.png');
const BG_PATH = path.join(ROOT, 'Art/Backdrops/BG.png');

function cleanWhiteBgAndDecontam(img, {
  threshold = 238,
  feather = 20,
  inkRgb = [40, 48, 46],
} = {}) {
  const out = floodRemoveWhiteBg(img, threshold, feather);
  return decontaminateEdges(out, {
    inkRgb,
    bgRgb: [255, 255, 255],
    alphaLow: 16,
    alphaHigh: 245,
    pullStrength: 0.80,
  });
}

function getOpaqueBounds(img, alphaThreshold = 24) {
  let minX = img.width;
  let minY = img.height;
  let maxX = -1;
  let maxY = -1;
  for (let y = 0; y < img.height; y++) {
    for (let x = 0; x < img.width; x++) {
      const a = img.data[(y * img.width + x) * 4 + 3];
      if (a >= alphaThreshold) {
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

function keepLargestComponent(img, alphaMin = 24) {
  const { width: w, height: h, data } = img;
  const vis = new Uint8Array(w * h);
  const q = new Int32Array(w * h);
  let bestPixels = [];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = y * w + x;
      if (vis[idx] || data[idx * 4 + 3] < alphaMin) continue;
      let head = 0, tail = 0;
      vis[idx] = 1;
      q[tail++] = idx;
      const comp = [];
      while (head < tail) {
        const ci = q[head++];
        comp.push(ci);
        const cx = ci % w, cy = (ci / w) | 0;
        for (const [nx, ny] of [[cx - 1, cy], [cx + 1, cy], [cx, cy - 1], [cx, cy + 1]]) {
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          const ni = ny * w + nx;
          if (!vis[ni] && data[ni * 4 + 3] >= alphaMin) {
            vis[ni] = 1;
            q[tail++] = ni;
          }
        }
      }
      if (comp.length > bestPixels.length) bestPixels = comp;
    }
  }
  const out = createImage(w, h, [0, 0, 0, 0]);
  for (const idx of bestPixels) {
    const p = idx * 4;
    out.data[p] = data[p];
    out.data[p + 1] = data[p + 1];
    out.data[p + 2] = data[p + 2];
    out.data[p + 3] = data[p + 3];
  }
  return out;
}

function placeFitted(img, targetW, targetH, maxFitW, maxFitH, { alignBottom = false, bottomMargin = 4 } = {}) {
  const b = getOpaqueBounds(img, 28);
  const cropped = crop(img, b.minX, b.minY, b.w, b.h);
  const scale = Math.min(maxFitW / b.w, maxFitH / b.h);
  const newW = Math.max(1, Math.round(b.w * scale));
  const newH = Math.max(1, Math.round(b.h * scale));
  const scaled = resizeBoxArea(cropped, newW, newH);
  const canvas = createImage(targetW, targetH, [0, 0, 0, 0]);
  const dx = Math.round((targetW - newW) * 0.5);
  const dy = alignBottom
    ? Math.round(targetH - bottomMargin - newH)
    : Math.round((targetH - newH) * 0.5);
  blitAlpha(canvas, scaled, dx, dy);
  return canvas;
}

function processCharlieTopDown() {
  if (!fs.existsSync(RAW_CHARLIE)) {
    throw new Error(`Missing Charlie master: ${RAW_CHARLIE}`);
  }
  const raw = readPng(RAW_CHARLIE);
  const cleaned = keepLargestComponent(
    cleanWhiteBgAndDecontam(raw, { threshold: 238, feather: 20 }),
    24
  );
  const out = placeFitted(cleaned, 116, 116, 104, 106);
  const qa = analyzeValueHierarchy(out, 'entity');
  console.log('Charlie top-down QA:', { meanPct: qa.meanPct, stdPct: qa.stdPct, pass: qa.pass, issues: qa.issues });
  writePng(path.join(ROOT, 'Art/Sprites/Charlie-Default.png'), out.width, out.height, out.data);
  return out;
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
      if (r > 155 && r - g > 55 && r - b > 55) {
        sumX += x;
        sumY += y;
        count++;
      }
    }
  }
  if (count < 10) return null;
  return { x: sumX / count, y: sumY / count, count };
}

function alignAndCleanFloorRecessed(meta) {
  const raw = readPng(RAW_FLOOR_REC);
  const box = Math.round(Math.min(raw.width, raw.height) * 0.11);
  const tl = findFiducialCenter(raw, 0, 0, box, box);
  const tr = findFiducialCenter(raw, raw.width - box, 0, box, box);
  const bl = findFiducialCenter(raw, 0, raw.height - box, box, box);
  const br = findFiducialCenter(raw, raw.width - box, raw.height - box, box, box);
  console.log('Recessed floor fiducials:', { tl, tr, bl, br });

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
    console.log(`Aligned recessed floor via 4 fiducials: offset=(${offX},${offY}) est=${estW}x${estH}`);
  } else {
    aligned = resizeBoxArea(raw, expectedW, expectedH);
  }

  // Flood remove white exterior + interior island holes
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
      for (let oy = 10; oy <= meta.cellPx - 10; oy += 8) {
        for (let ox = 10; ox <= meta.cellPx - 10; ox += 8) {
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

  let cleaned = decontaminateEdges(aligned, {
    inkRgb: [40, 48, 46],
    bgRgb: [255, 255, 255],
    alphaLow: 22,
    alphaHigh: 245,
    pullStrength: 0.88,
  });

  writePng(path.join(WAVE2_OUT, 'floor_recessed_clean.png'), cleaned.width, cleaned.height, cleaned.data);
  return cleaned;
}

function clamp01(v) {
  return Math.max(0, Math.min(1, v));
}

function equalizeRecessedFloorDualChannel(atlas, columns) {
  const cell = 96;
  // Channel 1: Interior warm soil tone from mask=255 columns
  let sumR = 0, sumG = 0, sumB = 0, cnt = 0;
  for (let c = 0; c < columns.length; c++) {
    if (columns[c].mask !== 255) continue;
    for (let y = 16; y < 80; y++) {
      for (let x = 16; x < 80; x++) {
        const p = (y * atlas.width + (c * cell + x)) * 4;
        if (atlas.data[p + 3] < 240) continue;
        sumR += atlas.data[p];
        sumG += atlas.data[p + 1];
        sumB += atlas.data[p + 2];
        cnt++;
      }
    }
  }
  if (cnt === 0) return;
  const meanR = sumR / cnt;
  const meanG = sumG / cnt;
  const meanB = sumB / cnt;

  // Channel 2: Mean vertical color profile along north embankment (!hasT)
  const northProfile = Array.from({ length: 42 }, () => ({ r: 0, g: 0, b: 0, n: 0 }));
  for (let c = 0; c < columns.length; c++) {
    const m = columns[c].mask;
    if ((m & 2) !== 0) continue; // only !hasT
    for (let y = 4; y < 42; y++) {
      for (let x = 16; x < 80; x++) {
        const p = (y * atlas.width + (c * cell + x)) * 4;
        if (atlas.data[p + 3] < 210) continue;
        const r = atlas.data[p], g = atlas.data[p + 1], b = atlas.data[p + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        if (lum < 85) continue; // preserve charcoal root ink strokes
        northProfile[y].r += r;
        northProfile[y].g += g;
        northProfile[y].b += b;
        northProfile[y].n++;
      }
    }
  }
  for (const row of northProfile) {
    if (row.n > 0) {
      row.r /= row.n;
      row.g /= row.n;
      row.b /= row.n;
    }
  }

  const soilFade = 20;
  const northFade = 14;
  for (let c = 0; c < columns.length; c++) {
    const m = columns[c].mask;
    const hasT = (m & 2) !== 0;
    const hasL = (m & 8) !== 0;
    const hasR = (m & 16) !== 0;
    const hasB = (m & 64) !== 0;

    for (let y = 0; y < cell; y++) {
      for (let x = 0; x < cell; x++) {
        const p = (y * atlas.width + (c * cell + x)) * 4;
        if (atlas.data[p + 3] < 210) continue;
        let r = atlas.data[p], g = atlas.data[p + 1], b = atlas.data[p + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;

        // Smooth north-bank convergence (!hasT, fading out smoothly from y=24..40)
        if (!hasT && y >= 4 && y < 40 && (hasL || hasR)) {
          let nw = 0;
          if (hasL && x < northFade) nw = Math.max(nw, 1 - x / northFade);
          if (hasR && x >= cell - northFade) nw = Math.max(nw, 1 - (cell - 1 - x) / northFade);
          const nRamp = clamp01((40 - y) / 16);
          if (nw > 0 && nRamp > 0 && northProfile[y].n > 0 && lum >= 95) {
            const ns = (0.5 - 0.5 * Math.cos(Math.PI * nw)) * 0.70 * nRamp;
            r = r * (1 - ns) + northProfile[y].r * ns;
            g = g * (1 - ns) + northProfile[y].g * ns;
            b = b * (1 - ns) + northProfile[y].b * ns;
          }
        }

        // Smooth vertical & edge ramps (zero hard step at y=34 or y=cell-14!)
        const northRamp = hasT ? 1.0 : clamp01((y - 26) / 18);
        const southRamp = hasB ? 1.0 : clamp01((cell - 8 - y) / 12);
        const lumRamp = clamp01((lum - 135) / 25);

        let w = 0;
        if (hasT && y < soilFade) w = Math.max(w, 1 - y / soilFade);
        if (hasB && y >= cell - soilFade) w = Math.max(w, 1 - (cell - 1 - y) / soilFade);
        if (hasL && x < soilFade) w = Math.max(w, 1 - x / soilFade);
        if (hasR && x >= cell - soilFade) w = Math.max(w, 1 - (cell - 1 - x) / soilFade);

        if (w > 0 && northRamp > 0 && southRamp > 0 && lumRamp > 0) {
          const s = (0.5 - 0.5 * Math.cos(Math.PI * w)) * 0.78 * northRamp * southRamp * lumRamp;
          r = r * (1 - s) + meanR * s;
          g = g * (1 - s) + meanG * s;
          b = b * (1 - s) + meanB * s;
        }

        atlas.data[p] = Math.round(r);
        atlas.data[p + 1] = Math.round(g);
        atlas.data[p + 2] = Math.round(b);
      }
    }
  }
}

function buildRecessedFloorPreview(atlas, meta) {
  const cell = meta.cellPx;
  const cols = TEST_PREVIEW_GRID[0].length;
  const rows = TEST_PREVIEW_GRID.length;
  let canvas;
  if (fs.existsSync(BG_PATH)) {
    canvas = resizeBoxArea(readPng(BG_PATH), cols * cell, rows * cell);
  } else {
    canvas = createImage(cols * cell, rows * cell, [40, 50, 42, 255]);
  }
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
      blitAlpha(canvas, crop(atlas, col * cell, 0, cell, cell), x * cell, y * cell);
    }
  }
  writePng(path.join(WAVE2_OUT, 'floor_recessed_preview.png'), canvas.width, canvas.height, canvas.data);
}

function main() {
  fs.mkdirSync(WAVE2_OUT, { recursive: true });
  const meta = JSON.parse(fs.readFileSync(META_PATH, 'utf8'));
  processCharlieTopDown();

  const floorClean = alignAndCleanFloorRecessed(meta);
  let atlas = createImage(meta.totalColumns * meta.cellPx, meta.cellPx, [0, 0, 0, 0]);
  for (const col of meta.columns) {
    const tile = crop(floorClean, col.x * meta.cellPx, col.y * meta.cellPx, meta.cellPx, meta.cellPx);
    blitAlpha(atlas, tile, col.col * meta.cellPx, 0);
  }
  equalizeRecessedFloorDualChannel(atlas, meta.columns);
  const qaBefore = analyzeValueHierarchy(atlas, 'floor');
  console.log('Recessed atlas QA before adjust:', { meanPct: qaBefore.meanPct, stdPct: qaBefore.stdPct, pass: qaBefore.pass });
  if (!qaBefore.pass) {
    atlas = adjustLuminanceContrast(atlas, { targetMeanPct: 68.5, contrastScale: 0.78 });
    const qaAfter = analyzeValueHierarchy(atlas, 'floor');
    console.log('Recessed atlas QA after adjust:', { meanPct: qaAfter.meanPct, stdPct: qaAfter.stdPct, pass: qaAfter.pass });
  }
  writePng(path.join(ROOT, 'Art/Tiles/TILE_Grass_Blob47_01.png'), atlas.width, atlas.height, atlas.data);
  buildRecessedFloorPreview(atlas, meta);
  console.log('Step D Charlie top-down + recessed clearing 47-blob floor complete.');
}

main();
