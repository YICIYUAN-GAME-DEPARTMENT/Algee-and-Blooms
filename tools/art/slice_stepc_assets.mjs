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
const STEPC_OUT = path.join(ROOT, 'tools/art/out/stepc');
const META_PATH = path.join(ROOT, 'tools/art/out/blob47_skeleton_meta.json');

const RAW_ENTITIES = path.join(STEPC_OUT, 'raw_entities_2x2.png');
const RAW_GOAL_WHOLE = path.join(STEPC_OUT, 'raw_goal_whole.png');
const RAW_ALGEE = path.join(STEPC_OUT, 'raw_algee_4x3.png');
const RAW_FLOOR = path.join(STEPC_OUT, 'raw_floor_master.png');
const RAW_WALL = path.join(STEPC_OUT, 'raw_wall_master.png');
const RAW_PROPS = path.join(STEPC_OUT, 'raw_props_decals_grass.png');

function cleanWhiteBgAndDecontam(img, {
  threshold = 238,
  feather = 20,
  extraSeeds = [],
  inkRgb = [40, 48, 46],
} = {}) {
  const out = floodRemoveWhiteBg(img, threshold, feather);
  const { width: w, height: h, data } = out;

  if (extraSeeds.length > 0) {
    const visited = new Uint8Array(w * h);
    const queue = [];
    for (const [sx, sy] of extraSeeds) {
      if (sx < 0 || sy < 0 || sx >= w || sy >= h) continue;
      const idx = sy * w + sx;
      const p = idx * 4;
      if (data[p + 3] > 0 && data[p] >= threshold && data[p + 1] >= threshold && data[p + 2] >= threshold) {
        visited[idx] = 1;
        queue.push(idx);
      }
    }
    for (let qi = 0; qi < queue.length; qi++) {
      const idx = queue[qi];
      data[idx * 4 + 3] = 0;
      const x = idx % w;
      const y = (idx / w) | 0;
      for (const [nx, ny] of [[x - 1, y], [x + 1, y], [x, y - 1], [x, y + 1]]) {
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        const nIdx = ny * w + nx;
        if (visited[nIdx]) continue;
        const np = nIdx * 4;
        if (data[np + 3] > 0 && data[np] >= threshold - 8 && data[np + 1] >= threshold - 8 && data[np + 2] >= threshold - 8) {
          visited[nIdx] = 1;
          queue.push(nIdx);
        }
      }
    }
  }

  return decontaminateEdges(out, {
    inkRgb,
    bgRgb: [255, 255, 255],
    alphaLow: 16,
    alphaHigh: 245,
    pullStrength: 0.78,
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

function sliceEntities() {
  const sheet = readPng(RAW_ENTITIES);
  const hw = Math.floor(sheet.width / 2);
  const hh = Math.floor(sheet.height / 2);

  const hasWholeGoal = fs.existsSync(RAW_GOAL_WHOLE);
  let goalClean;
  if (hasWholeGoal) {
    const rawWhole = readPng(RAW_GOAL_WHOLE);
    const tlAlpha = rawWhole.data[3];
    goalClean = tlAlpha < 8
      ? rawWhole
      : cleanWhiteBgAndDecontam(rawWhole, { threshold: 242, feather: 18 });
  } else {
    goalClean = cleanWhiteBgAndDecontam(crop(sheet, 0, 0, hw, hh), { threshold: 238, feather: 20 });
  }
  const goalOut = placeFitted(goalClean, 136, 172, 126, 162, { alignBottom: true, bottomMargin: 4 });
  writePng(path.join(ROOT, 'Art/Sprites/Goal-Flower.png'), goalOut.width, goalOut.height, goalOut.data);

  const petalClean = cleanWhiteBgAndDecontam(crop(sheet, hw, 0, hw, hh), { threshold: 238, feather: 20 });
  const petalOut = placeFitted(petalClean, 96, 96, 86, 86);
  writePng(path.join(ROOT, 'Art/Sprites/pental.png'), petalOut.width, petalOut.height, petalOut.data);

  const coreClean = cleanWhiteBgAndDecontam(crop(sheet, 0, hh, hw, hh), { threshold: 238, feather: 20 });
  const coreOut = placeFitted(coreClean, 108, 108, 98, 98);
  writePng(path.join(ROOT, 'Art/Sprites/core.png'), coreOut.width, coreOut.height, coreOut.data);

  const charlieClean = cleanWhiteBgAndDecontam(crop(sheet, hw, hh, hw, hh), { threshold: 238, feather: 20 });
  const charlieOut = placeFitted(charlieClean, 116, 116, 104, 106);
  writePng(path.join(ROOT, 'Art/Sprites/Charlie-Default.png'), charlieOut.width, charlieOut.height, charlieOut.data);

  return { goalOut, petalOut, coreOut, charlieOut };
}

function measureAlgeeCell(cellImg) {
  const b = getOpaqueBounds(cellImg, 32);
  const hyMax = b.minY + Math.round(b.h * 0.42);
  let hMinX = cellImg.width;
  let hMaxX = -1;
  for (let y = b.minY; y <= hyMax; y++) {
    for (let x = b.minX; x <= b.maxX; x++) {
      if (cellImg.data[(y * cellImg.width + x) * 4 + 3] >= 32) {
        if (x < hMinX) hMinX = x;
        if (x > hMaxX) hMaxX = x;
      }
    }
  }
  const helmetCenterX = (hMinX + hMaxX) * 0.5;
  return { b, helmetCenterX, bootsBottomY: b.maxY };
}

function sliceAlgee() {
  const sheet = readPng(RAW_ALGEE);
  const cols = 3;
  const rows = 4;
  const srcCellW = Math.floor(sheet.width / cols);
  const srcCellH = Math.floor(sheet.height / rows);

  const dstFrameW = 120;
  const dstFrameH = 176;
  const outSheet = createImage(cols * dstFrameW, rows * dstFrameH, [0, 0, 0, 0]);
  const SCALE = 140 / 267;

  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < cols; c++) {
      const rawCell = crop(sheet, c * srcCellW, r * srcCellH, srcCellW, srcCellH);
      const cleanCell = cleanWhiteBgAndDecontam(rawCell, { threshold: 238, feather: 18 });
      const { b, helmetCenterX, bootsBottomY } = measureAlgeeCell(cleanCell);

      const cropped = crop(cleanCell, b.minX, b.minY, b.w, b.h);
      const scaledW = Math.max(1, Math.round(b.w * SCALE));
      const scaledH = Math.max(1, Math.round(b.h * SCALE));
      const scaled = resizeBoxArea(cropped, scaledW, scaledH);

      const relHelmetX = (helmetCenterX - b.minX) * SCALE;
      const relBootsY = (bootsBottomY - b.minY) * SCALE;

      const targetBootsY = r === 3 ? 145 : 149;
      const dx = Math.round(dstFrameW * 0.5 - relHelmetX);
      const dy = Math.round(targetBootsY - relBootsY);

      const frame = createImage(dstFrameW, dstFrameH, [0, 0, 0, 0]);
      blitAlpha(frame, scaled, dx, dy);
      blitAlpha(outSheet, frame, c * dstFrameW, r * dstFrameH);
    }
  }

  writePng(path.join(ROOT, 'Art/Sprites/Algee-all.png'), outSheet.width, outSheet.height, outSheet.data);
  return outSheet;
}

function findFiducialCenter(img, rx, ry, rw, rh) {
  let sumX = 0;
  let sumY = 0;
  let count = 0;
  for (let y = ry; y < ry + rh; y++) {
    for (let x = rx; x < rx + rw; x++) {
      const p = (y * img.width + x) * 4;
      const r = img.data[p];
      const g = img.data[p + 1];
      const b = img.data[p + 2];
      // Red registration crosshair
      if (r > 160 && r - g > 60 && r - b > 60) {
        sumX += x;
        sumY += y;
        count++;
      }
    }
  }
  if (count < 10) return null;
  return { x: sumX / count, y: sumY / count };
}

function alignAndCleanBlobMaster(rawPath, outCleanPath, meta, { targetMeanPct = null, contrastScale = 1.0, category = 'floor', bgThreshold = 236 } = {}) {
  const raw = readPng(rawPath);
  const tl = findFiducialCenter(raw, 0, 0, 64, 64);
  const tr = findFiducialCenter(raw, raw.width - 64, 0, 64, 64);
  const bl = findFiducialCenter(raw, 0, raw.height - 64, 64, 64);
  const br = findFiducialCenter(raw, raw.width - 64, raw.height - 64, 64, 64);

  const expectedW = meta.gridWidth * meta.cellPx;   // 1248
  const expectedH = meta.gridHeight * meta.cellPx;  // 1152

  let aligned;
  if (tl && tr && bl && br) {
    const fLeft = (tl.x + bl.x) * 0.5;
    const fRight = (tr.x + br.x) * 0.5;
    const fTop = (tl.y + tr.y) * 0.5;
    const fBottom = (bl.y + br.y) * 0.5;
    // In skeleton space, fiducials sit at (24, 24) .. (expectedW - 24, expectedH - 24)
    const spanSrcX = fRight - fLeft;
    const spanSrcY = fBottom - fTop;
    const spanDstX = expectedW - 48;
    const spanDstY = expectedH - 48;
    const scaleX = spanDstX / spanSrcX;
    const scaleY = spanDstY / spanSrcY;
    const estW = Math.round(raw.width * scaleX);
    const estH = Math.round(raw.height * scaleY);
    const scaled = resizeBoxArea(raw, estW, estH);
    const offX = Math.round(fLeft * scaleX - 24);
    const offY = Math.round(fTop * scaleY - 24);
    aligned = crop(scaled, offX, offY, expectedW, expectedH);
    console.log(`Aligned ${path.basename(rawPath)} via 4 fiducials: offset=(${offX},${offY}) est=${estW}x${estH}`);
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
  const thr = bgThreshold;

  const isBg = (idx, t) => {
    const p = idx * 4;
    if (aligned.data[p + 3] <= 12) return true;
    return aligned.data[p] >= t && aligned.data[p + 1] >= t && aligned.data[p + 2] >= t;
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
      for (let oy = 8; oy <= meta.cellPx - 8; oy += 6) {
        for (let ox = 8; ox <= meta.cellPx - 8; ox += 6) {
          const sx = gx * meta.cellPx + ox;
          const sy = gy * meta.cellPx + oy;
          const idx = sy * w + sx;
          if (!visited[idx] && isBg(idx, 244)) {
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

  // Strip the 4 red fiducial crosshairs in the outer 1-cell margin (0..48 corners)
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
    alphaLow: 24,
    alphaHigh: 245,
    pullStrength: 0.90,
  });

  // Extra 1px bright fringe trim on pixels directly bordering alpha==0 (eliminates JPEG corner specks)
  for (let y = 1; y < h - 1; y++) {
    for (let x = 1; x < w - 1; x++) {
      const idx = y * w + x;
      const p = idx * 4;
      if (cleaned.data[p + 3] === 0) continue;
      const nearEmpty =
        cleaned.data[((y - 1) * w + x) * 4 + 3] === 0 ||
        cleaned.data[((y + 1) * w + x) * 4 + 3] === 0 ||
        cleaned.data[(y * w + (x - 1)) * 4 + 3] === 0 ||
        cleaned.data[(y * w + (x + 1)) * 4 + 3] === 0;
      if (!nearEmpty) continue;
      const lum = (cleaned.data[p] + cleaned.data[p + 1] + cleaned.data[p + 2]) / 3;
      if (lum > 185) {
        cleaned.data[p + 3] = 0;
      } else if (lum > 120 && category === 'obstacle') {
        cleaned.data[p] = 40;
        cleaned.data[p + 1] = 48;
        cleaned.data[p + 2] = 46;
      }
    }
  }

  const beforeQa = analyzeValueHierarchy(cleaned, category);
  console.log(`Value QA [${category}] before adjust:`, {
    meanPct: beforeQa.meanPct,
    stdPct: beforeQa.stdPct,
    pass: beforeQa.pass,
    issues: beforeQa.issues,
  });

  if (!beforeQa.pass || targetMeanPct !== null) {
    cleaned = adjustLuminanceContrast(cleaned, {
      targetMeanPct: targetMeanPct ?? beforeQa.meanPct,
      contrastScale,
    });
    const afterQa = analyzeValueHierarchy(cleaned, category);
    console.log(`Value QA [${category}] after adjust:`, {
      meanPct: afterQa.meanPct,
      stdPct: afterQa.stdPct,
      pass: afterQa.pass,
      issues: afterQa.issues,
    });
  }

  writePng(outCleanPath, cleaned.width, cleaned.height, cleaned.data);
  return cleaned;
}

function equalizeConnectedSoilEdges(atlas, columns) {
  const cell = 96;
  // Estimate global warm-soil interior tone from mask=255 columns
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

  // Smoothly pull connected sides (only where mask bit says neighbor exists) toward the unified soil mean,
  // preserving fine grain while erasing square tile border jumps!
  const fade = 26;
  for (let c = 0; c < columns.length; c++) {
    const m = columns[c].mask;
    const hasT = (m & 2) !== 0;
    const hasL = (m & 8) !== 0;
    const hasR = (m & 16) !== 0;
    const hasB = (m & 64) !== 0;

    for (let y = 0; y < cell; y++) {
      for (let x = 0; x < cell; x++) {
        const p = (y * atlas.width + (c * cell + x)) * 4;
        if (atlas.data[p + 3] < 220) continue;
        // Skip dark outer moss/cliff ink outlines
        const r = atlas.data[p], g = atlas.data[p + 1], b = atlas.data[p + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        if (lum < 145) continue;

        let w = 0;
        if (hasT && y < fade) w = Math.max(w, 1 - y / fade);
        if (hasB && y >= cell - fade) w = Math.max(w, 1 - (cell - 1 - y) / fade);
        if (hasL && x < fade) w = Math.max(w, 1 - x / fade);
        if (hasR && x >= cell - fade) w = Math.max(w, 1 - (cell - 1 - x) / fade);
        if (w <= 0) continue;

        // Cosine smoothstep + keep 45% of local watercolor texture near center, 88% unified at seam pixel
        const s = (0.5 - 0.5 * Math.cos(Math.PI * w)) * 0.88;
        atlas.data[p] = Math.round(r * (1 - s) + meanR * s);
        atlas.data[p + 1] = Math.round(g * (1 - s) + meanG * s);
        atlas.data[p + 2] = Math.round(b * (1 - s) + meanB * s);
      }
    }
  }
}

function equalizeConnectedWallEdges(atlas, columns) {
  const cell = 96;
  let sumR = 0, sumG = 0, sumB = 0, cnt = 0;
  for (let c = 0; c < columns.length; c++) {
    for (let y = 14; y < 82; y++) {
      for (let x = 14; x < 82; x++) {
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

  // Gently blend connected interior borders (12px fade) toward global dark mossy-bark mean
  // so multi-tile 47-blob obstacles connect without hard square crop lines.
  const fade = 14;
  for (let c = 0; c < columns.length; c++) {
    const m = columns[c].mask;
    const hasT = (m & 2) !== 0;
    const hasL = (m & 8) !== 0;
    const hasR = (m & 16) !== 0;
    const hasB = (m & 64) !== 0;
    for (let y = 0; y < cell; y++) {
      for (let x = 0; x < cell; x++) {
        const p = (y * atlas.width + (c * cell + x)) * 4;
        if (atlas.data[p + 3] < 220) continue;
        let w = 0;
        if (hasT && y < fade) w = Math.max(w, 1 - y / fade);
        if (hasB && y >= cell - fade) w = Math.max(w, 1 - (cell - 1 - y) / fade);
        if (hasL && x < fade) w = Math.max(w, 1 - x / fade);
        if (hasR && x >= cell - fade) w = Math.max(w, 1 - (cell - 1 - x) / fade);
        if (w <= 0) continue;
        const s = (0.5 - 0.5 * Math.cos(Math.PI * w)) * 0.52;
        atlas.data[p] = Math.round(atlas.data[p] * (1 - s) + meanR * s);
        atlas.data[p + 1] = Math.round(atlas.data[p + 1] * (1 - s) + meanG * s);
        atlas.data[p + 2] = Math.round(atlas.data[p + 2] * (1 - s) + meanB * s);
      }
    }
  }
}

function sliceBlob54(masterImg, meta, outAtlasPath, previewOutPath, { smoothSoilSeams = false, smoothWallSeams = false } = {}) {
  const columns = meta.columns;
  const cell = 96;
  const atlas = createImage(columns.length * cell, cell, [0, 0, 0, 0]);
  for (let c = 0; c < columns.length; c++) {
    const colInfo = columns[c];
    const tile = crop(masterImg, colInfo.x * meta.cellPx, colInfo.y * meta.cellPx, meta.cellPx, meta.cellPx);
    blitAlpha(atlas, tile, c * cell, 0);
  }
  if (smoothSoilSeams) {
    equalizeConnectedSoilEdges(atlas, columns);
  }
  if (smoothWallSeams) {
    equalizeConnectedWallEdges(atlas, columns);
  }
  writePng(outAtlasPath, atlas.width, atlas.height, atlas.data);
  fs.writeFileSync(
    `${outAtlasPath}.masks.json`,
    JSON.stringify(
      {
        cell_px: cell,
        cols: columns.length,
        rows: 1,
        col_masks: columns.map((c) => c.mask),
      },
      null,
      2
    ),
    'utf8'
  );

  // Render preview using TEST_PREVIEW_GRID
  const gw = TEST_PREVIEW_GRID[0].length;
  const gh = TEST_PREVIEW_GRID.length;
  const preview = createImage(gw * cell, gh * cell, [38, 46, 38, 255]);
  const byMask = new Map();
  for (let c = 0; c < columns.length; c++) {
    const m = columns[c].mask;
    if (!byMask.has(m)) byMask.set(m, []);
    byMask.get(m).push(c);
  }
  for (let y = 0; y < gh; y++) {
    for (let x = 0; x < gw; x++) {
      if (!isFilled(TEST_PREVIEW_GRID, x, y)) continue;
      const mask = computeCanonicalMask(TEST_PREVIEW_GRID, x, y);
      const variants = byMask.get(mask);
      if (!variants || variants.length === 0) continue;
      const h = ((x * 73856093) ^ (y * 19349663)) | 0;
      const idx = ((h % variants.length) + variants.length) % variants.length;
      const tile = crop(atlas, variants[idx] * cell, 0, cell, cell);
      blitAlpha(preview, tile, x * cell, y * cell);
    }
  }
  writePng(previewOutPath, preview.width, preview.height, preview.data);
  return atlas;
}

function makeSeamlessTile(img) {
  // 2-pass separable periodic wrap (X pass then Y pass) so edges wrap seamlessly
  // with ZERO midline cross/seam artifact!
  const w = img.width;
  const h = img.height;
  let sumR = 0, sumG = 0, sumB = 0;
  for (let i = 0; i < w * h; i++) {
    const p = i * 4;
    sumR += img.data[p];
    sumG += img.data[p + 1];
    sumB += img.data[p + 2];
  }
  const mR = sumR / (w * h);
  const mG = sumG / (w * h);
  const mB = sumB / (w * h);
  const mLum = 0.2126 * mR + 0.7152 * mG + 0.0722 * mB;

  const calm = createImage(w, h, [0, 0, 0, 255]);
  for (let i = 0; i < w * h; i++) {
    const p = i * 4;
    const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const t = lum < mLum - 18 ? 0.65 : 0.16;
    calm.data[p] = Math.round(r * (1 - t) + mR * t);
    calm.data[p + 1] = Math.round(g * (1 - t) + mG * t);
    calm.data[p + 2] = Math.round(b * (1 - t) + mB * t);
    calm.data[p + 3] = 255;
  }

  // Pass 1: horizontal wrap (blend original interior over X-shifted copy; at x=hw wx=1 so original edge at shifted(hw) has weight 0!)
  const hw = Math.floor(w / 2);
  const passX = createImage(w, h, [0, 0, 0, 255]);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const wx = 0.5 - 0.5 * Math.cos((2 * Math.PI * x) / w); // 0 at x=0/w, 1 at x=hw
      const sx = (x + hw) % w;
      const p1 = (y * w + x) * 4;
      const p2 = (y * w + sx) * 4;
      for (let c = 0; c < 3; c++) {
        passX.data[p1 + c] = Math.round(calm.data[p1 + c] * wx + calm.data[p2 + c] * (1 - wx));
      }
      passX.data[p1 + 3] = 255;
    }
  }

  // Pass 2: vertical wrap on passX (at y=hh wy=1 so passX's y=0 edge at shifted(hh) has weight 0!)
  const hh = Math.floor(h / 2);
  const out = createImage(w, h, [0, 0, 0, 255]);
  for (let y = 0; y < h; y++) {
    const wy = 0.5 - 0.5 * Math.cos((2 * Math.PI * y) / h); // 0 at y=0/h, 1 at y=hh
    const sy = (y + hh) % h;
    for (let x = 0; x < w; x++) {
      const p1 = (y * w + x) * 4;
      const p2 = (sy * w + x) * 4;
      for (let c = 0; c < 3; c++) {
        out.data[p1 + c] = Math.round(passX.data[p1 + c] * wy + passX.data[p2 + c] * (1 - wy));
      }
      out.data[p1 + 3] = 255;
    }
  }
  return out;
}

function dualGridNoise(u, v) {
  // Strictly periodic in [0, 1]^2 (integer frequency harmonics) so tile edges always match seamlessly!
  const a = Math.sin(2 * Math.PI * (u * 2.0 + v * 1.0) + 0.4) * Math.cos(2 * Math.PI * (u * 1.0 - v * 2.0));
  const b = Math.sin(2 * Math.PI * (u * 5.0 - v * 3.0) + 1.7) * Math.cos(2 * Math.PI * (u * 4.0 + v * 5.0));
  const c = Math.sin(2 * Math.PI * (u * 11.0 + v * 7.0) + 2.3);
  return a * 0.55 + b * 0.30 + c * 0.15;
}

function dualGridSdfPx(mask, x, y) {
  const u = (x + 0.5) / 96.0;
  const v = (y + 0.5) / 96.0;
  const tl = (mask & 1) !== 0 ? 1 : 0;
  const tr = (mask & 2) !== 0 ? 1 : 0;
  const bl = (mask & 4) !== 0 ? 1 : 0;
  const br = (mask & 8) !== 0 ? 1 : 0;

  if (mask === 15) return 100.0;

  // Rounded corner SDFs for 1-corner, diagonal 2-corner, and 3-corner masks
  // Guarantees exact midpoint crossing at 0.5 on every edge and zero diagonal pinching.
  let base = 0.0;
  if (mask === 1) base = 0.5 - Math.hypot(u, v);
  else if (mask === 2) base = 0.5 - Math.hypot(1.0 - u, v);
  else if (mask === 4) base = 0.5 - Math.hypot(u, 1.0 - v);
  else if (mask === 8) base = 0.5 - Math.hypot(1.0 - u, 1.0 - v);
  else if (mask === 6) base = Math.max(0.5 - Math.hypot(1.0 - u, v), 0.5 - Math.hypot(u, 1.0 - v));
  else if (mask === 9) base = Math.max(0.5 - Math.hypot(u, v), 0.5 - Math.hypot(1.0 - u, 1.0 - v));
  else if (mask === 7) base = Math.hypot(1.0 - u, 1.0 - v) - 0.5;
  else if (mask === 11) base = Math.hypot(u, 1.0 - v) - 0.5;
  else if (mask === 13) base = Math.hypot(1.0 - u, v) - 0.5;
  else if (mask === 14) base = Math.hypot(u, v) - 0.5;
  else {
    // Straight edges (mask 3=T, 5=L, 10=R, 12=B): exact bilinear field
    base = ((1 - u) * (1 - v) * tl + u * (1 - v) * tr + (1 - u) * v * bl + u * v * br) - 0.5;
  }

  // Interior organic ripple vanishes cleanly at tile boundaries (sin(pi*u)*sin(pi*v)=0)
  // while periodic high-frequency tuft fuzz adds painterly grass texture along the feather.
  const interiorFade = Math.sin(Math.PI * u) * Math.sin(Math.PI * v);
  const ripple = 5.2 * interiorFade * Math.sin(2.0 * Math.PI * (u * 1.0 + v * 1.0) + mask * 0.7);
  const bladeJitter = 2.6 * dualGridNoise(u, v);
  return base * 96.0 + ripple + bladeJitter;
}

function buildDualGridPathBlend(grassPatch96) {
  const cell = 96;
  // Explicit 15-column Dual-Grid atlas (col = mask - 1, mask = 1..15 -> 1440x96)
  // Zero tile flips/transposes needed at runtime -> zero alignment or orientation bugs.
  const atlas = createImage(cell * 15, cell, [0, 0, 0, 0]);

  for (let mask = 1; mask <= 15; mask++) {
    const col = mask - 1;
    for (let y = 0; y < cell; y++) {
      for (let x = 0; x < cell; x++) {
        const d = dualGridSdfPx(mask, x, y);
        const sp = (y * cell + x) * 4;
        const dp = (y * atlas.width + (col * cell + x)) * 4;

        let r = grassPatch96.data[sp];
        let g = grassPatch96.data[sp + 1];
        let b = grassPatch96.data[sp + 2];

        // Soft 7.5px painterly watercolor feather (no harsh dark rubber outline!)
        let alpha01 = 0.92;
        if (mask !== 15) {
          const t = Math.max(0, Math.min(1, (d + 3.8) / 7.6));
          const smooth = t * t * (3 - 2 * t);
          alpha01 = smooth * 0.92;
        }
        if (alpha01 <= 0.01) continue;

        // Subtle south-facing depth shade matching 45-deg upper-left sunlight
        if (mask !== 15 && d > -1.5 && d < 6.0) {
          const dyApprox = dualGridSdfPx(mask, x, Math.min(cell - 1, y + 1)) - dualGridSdfPx(mask, x, Math.max(0, y - 1));
          const southFacing = Math.max(0, -dyApprox * 0.45);
          const rimFactor = Math.max(0, 1.0 - Math.abs(d - 1.5) / 3.8) * Math.min(1, 0.25 + southFacing);
          const shade = rimFactor * 0.18;
          r = Math.round(r * (1 - shade) + 84 * shade);
          g = Math.round(g * (1 - shade) + 104 * shade);
          b = Math.round(b * (1 - shade) + 70 * shade);
        }

        atlas.data[dp] = r;
        atlas.data[dp + 1] = g;
        atlas.data[dp + 2] = b;
        atlas.data[dp + 3] = Math.round(alpha01 * 255);
      }
    }
  }

  writePng(path.join(ROOT, 'Art/Tiles/TILE_Act1_PathBlend.png'), atlas.width, atlas.height, atlas.data);
  writePng(path.join(STEPC_OUT, 'pathblend_15tiles.png'), atlas.width, atlas.height, atlas.data);
  return atlas;
}

function makeGrass256Seamless(rawPropsImg) {
  // Crop the 386x386 painterly sage-green grass swatch and make a 256x256 tileable watercolor grass texture
  const grassRaw = crop(rawPropsImg, 88, 378, 386, 386);
  const grassSeamless = makeSeamlessTile(grassRaw);
  let grass256 = resizeBoxArea(grassSeamless, 256, 256);

  // Gentle cool moss-green tint shift before calibrating mean luminance into 53..56%
  for (let i = 0; i < grass256.data.length; i += 4) {
    if (grass256.data[i + 3] === 0) continue;
    grass256.data[i] = Math.min(255, Math.max(0, Math.round(grass256.data[i] * 0.90)));
    grass256.data[i + 1] = Math.min(255, Math.max(0, Math.round(grass256.data[i + 1] * 1.04)));
    grass256.data[i + 2] = Math.min(255, Math.max(0, Math.round(grass256.data[i + 2] * 0.88)));
  }

  grass256 = adjustLuminanceContrast(grass256, { targetMeanPct: 54.5, contrastScale: 1.06 });
  let qa = analyzeValueHierarchy(grass256, 'floor');
  if (qa.meanPct < 53.0 || qa.meanPct > 56.0) {
    grass256 = adjustLuminanceContrast(grass256, { targetMeanPct: 54.5, contrastScale: 1.0 });
    qa = analyzeValueHierarchy(grass256, 'floor');
  }
  console.log(`Seamless grass 256x256 QA: meanPct=${qa.meanPct.toFixed(2)}% stdPct=${qa.stdPct.toFixed(2)}%`);
  writePng(path.join(ROOT, 'Art/Tiles/TILE_Act1_GrassSeamless.png'), grass256.width, grass256.height, grass256.data);
  return grass256;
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

function buildOrganicBoulderFromWall(wallRaw, box, rawPropsImg, targetMean = 36, { flipH = false, addRoots = false } = {}) {
  // Crop strictly inside the isolated 1x1 boulder tile, drop stray corner specks,
  // trim square plinth sides/bottom, and seat onto a natural mossy tuft skirt from rawPropsImg.
  const [bx, by, bw, bh] = box;
  const rawCrop = crop(wallRaw, bx, by, bw, bh);
  let cleanRock = cleanWhiteBgAndDecontam(rawCrop, { threshold: 230, feather: 18 });
  cleanRock = keepLargestComponent(cleanRock, 24);
  const rw = cleanRock.width, rh = cleanRock.height;
  if (flipH) {
    const flipped = createImage(rw, rh, [0, 0, 0, 0]);
    for (let y = 0; y < rh; y++) {
      for (let x = 0; x < rw; x++) {
        const s = (y * rw + (rw - 1 - x)) * 4;
        const d = (y * rw + x) * 4;
        flipped.data[d] = cleanRock.data[s];
        flipped.data[d + 1] = cleanRock.data[s + 1];
        flipped.data[d + 2] = cleanRock.data[s + 2];
        flipped.data[d + 3] = cleanRock.data[s + 3];
      }
    }
    cleanRock = flipped;
  }
  // Cut bottom 22% square tile plinth & smooth round outer corners so zero square base remains
  const cutY = Math.round(rh * 0.78);
  for (let y = 0; y < rh; y++) {
    for (let x = 0; x < rw; x++) {
      const p = (y * rw + x) * 4;
      if (cleanRock.data[p + 3] === 0) continue;
      if (y > cutY) {
        const fadeB = Math.max(0, 1 - (y - cutY) / 5);
        cleanRock.data[p + 3] = Math.round(cleanRock.data[p + 3] * fadeB);
      }
      const u = (x + 0.5) / rw - 0.5;
      const v = (y + 0.5) / rh - 0.5;
      const rCorner = Math.hypot(Math.max(0, Math.abs(u) - 0.10), Math.max(0, Math.abs(v) - 0.10));
      if (rCorner > 0.30) {
        cleanRock.data[p + 3] = 0;
      } else if (rCorner > 0.25) {
        const t = 1 - (rCorner - 0.25) / 0.05;
        cleanRock.data[p + 3] = Math.round(cleanRock.data[p + 3] * t);
      }
    }
  }
  const moss = cleanWhiteBgAndDecontam(crop(rawPropsImg, 770, 630, 182, 96), { threshold: 238, feather: 20 });
  const stage = createImage(130, 130, [0, 0, 0, 0]);
  const mossFit = placeFitted(moss, 126, 56, 118, 48, { alignBottom: true, bottomMargin: 4 });
  const rockFit = placeFitted(cleanRock, 116, 102, 106, 94, { alignBottom: true, bottomMargin: 12 });
  blitAlpha(stage, mossFit, 2, 72);
  if (addRoots) {
    const roots = cleanWhiteBgAndDecontam(crop(rawPropsImg, 306, 846, 166, 118), { threshold: 238, feather: 20 });
    const rootsFit = placeFitted(roots, 124, 72, 116, 64, { alignBottom: true, bottomMargin: 2 });
    blitAlpha(stage, rootsFit, 3, 58);
  }
  blitAlpha(stage, rockFit, 7, 14);

  let out = placeFitted(stage, 112, 112, 104, 104, { alignBottom: true, bottomMargin: 4 });
  out = adjustLuminanceContrast(out, { targetMeanPct: targetMean, contrastScale: 1.04 });
  return out;
}

function buildCompositeMossRock1x1(rawPropsImg) {
  // Composite mossy rock trio + flat moss base + subtle root base into a solid dark 1x1 obstacle mound
  const rocks = cleanWhiteBgAndDecontam(crop(rawPropsImg, 564, 618, 144, 114), { threshold: 238, feather: 20 });
  const moss = cleanWhiteBgAndDecontam(crop(rawPropsImg, 770, 630, 182, 96), { threshold: 238, feather: 20 });
  const roots = cleanWhiteBgAndDecontam(crop(rawPropsImg, 306, 846, 166, 118), { threshold: 238, feather: 20 });

  const stage = createImage(168, 150, [0, 0, 0, 0]);
  const mossFit = placeFitted(moss, 164, 110, 156, 92, { alignBottom: true, bottomMargin: 6 });
  const rootsFit = placeFitted(roots, 150, 90, 140, 80, { alignBottom: true, bottomMargin: 2 });
  const rocksFit = placeFitted(rocks, 152, 126, 144, 116, { alignBottom: true, bottomMargin: 12 });

  blitAlpha(stage, mossFit, 2, 34);
  blitAlpha(stage, rootsFit, 9, 56);
  blitAlpha(stage, rocksFit, 8, 8);

  let out = placeFitted(stage, 112, 106, 104, 98, { alignBottom: true, bottomMargin: 4 });
  out = adjustLuminanceContrast(out, { targetMeanPct: 37, contrastScale: 1.06 });
  return out;
}

function slicePropsDecalsAndGrass() {
  const sheet = readPng(RAW_PROPS);
  const wallRaw = readPng(RAW_WALL);

  // 1. Multi-cell & 1x1 natural prop pool (with organic slight overhang so Option 1 prop-only obstacles feel lush)
  const propSpecs = [
    {
      name: 'PROP_Act1_Stump_2x2.png',
      srcImg: sheet,
      box: [65, 75, 270, 240],
      outW: 208,
      outH: 224,
      fitW: 200,
      fitH: 214,
      bottomMargin: 6,
      targetMean: 38,
    },
    {
      name: 'PROP_Act1_Log_2x1.png',
      srcImg: sheet,
      box: [374, 62, 376, 250],
      outW: 206,
      outH: 122,
      fitW: 198,
      fitH: 112,
      bottomMargin: 4,
      targetMean: 35,
    },
    {
      name: 'PROP_Act1_Sign_1x1.png',
      srcImg: sheet,
      box: [780, 82, 174, 226],
      outW: 104,
      outH: 118,
      fitW: 96,
      fitH: 110,
      bottomMargin: 4,
      targetMean: 42,
    },
    {
      name: 'PROP_Act1_Stump_1x1.png',
      srcImg: sheet,
      box: [65, 75, 270, 240],
      outW: 114,
      outH: 122,
      fitW: 106,
      fitH: 112,
      bottomMargin: 4,
      targetMean: 37,
    },
  ];

  const propsOut = {};
  for (const spec of propSpecs) {
    const [bx, by, bw, bh] = spec.box;
    const rawProp = crop(spec.srcImg, bx, by, bw, bh);
    const cleanProp = cleanWhiteBgAndDecontam(rawProp, { threshold: 230, feather: 18 });
    let fitted = placeFitted(cleanProp, spec.outW, spec.outH, spec.fitW, spec.fitH, {
      alignBottom: true,
      bottomMargin: spec.bottomMargin,
    });
    const qa = analyzeValueHierarchy(fitted, 'obstacle');
    if (qa.meanPct > 43 || qa.meanPct < 31) {
      fitted = adjustLuminanceContrast(fitted, { targetMeanPct: spec.targetMean, contrastScale: 1.02 });
    }
    const postQa = analyzeValueHierarchy(fitted, 'obstacle');
    console.log(`Prop QA [${spec.name}]: mean=${postQa.meanPct.toFixed(1)}% pass=${postQa.pass}`);
    writePng(path.join(ROOT, 'Art/Props', spec.name), fitted.width, fitted.height, fitted.data);
    propsOut[spec.name] = fitted;
  }

  for (const [bName, bBox, bOpts] of [
    ['PROP_Act1_BoulderA_1x1.png', [864, 162, 85, 100], { flipH: false, addRoots: false }],
    ['PROP_Act1_BoulderB_1x1.png', [76, 844, 86, 100], { flipH: true, addRoots: true }],
  ]) {
    const boulder = buildOrganicBoulderFromWall(wallRaw, bBox, sheet, 36, bOpts);
    const bQa = analyzeValueHierarchy(boulder, 'obstacle');
    console.log(`Prop QA [${bName}]: mean=${bQa.meanPct.toFixed(1)}% pass=${bQa.pass}`);
    writePng(path.join(ROOT, 'Art/Props', bName), boulder.width, boulder.height, boulder.data);
    propsOut[bName] = boulder;
  }

  const mossRock = buildCompositeMossRock1x1(sheet);
  const mossQa = analyzeValueHierarchy(mossRock, 'obstacle');
  console.log(`Prop QA [PROP_Act1_MossRock_1x1.png]: mean=${mossQa.meanPct.toFixed(1)}% pass=${mossQa.pass}`);
  writePng(path.join(ROOT, 'Art/Props/PROP_Act1_MossRock_1x1.png'), mossRock.width, mossRock.height, mossRock.data);
  propsOut['PROP_Act1_MossRock_1x1.png'] = mossRock;

  // 2. 8 Ground Decals -> 4x2 atlas (384x192, 96x96 each, dainty 56x56 inner fit)
  const decalBoxes = [
    [568, 404, 118, 122], // 0: grass tuft
    [786, 408, 144, 124], // 1: clover cluster
    [564, 618, 144, 114], // 2: mossy pebbles
    [770, 630, 182, 96],  // 3: flat moss patch
    [92, 846, 158, 96],   // 4: crossed twigs
    [306, 846, 166, 118], // 5: root tendrils
    [530, 834, 190, 124], // 6: hairline earth crack
    [798, 840, 130, 106], // 7: fallen leaf sprig
  ];
  const decalsAtlas = createImage(384, 192, [0, 0, 0, 0]);
  for (let i = 0; i < decalBoxes.length; i++) {
    const [dx, dy, dw, dh] = decalBoxes[i];
    const cleanDecal = cleanWhiteBgAndDecontam(crop(sheet, dx, dy, dw, dh), { threshold: 238, feather: 20 });
    const slot = placeFitted(cleanDecal, 96, 96, 56, 56);
    const gx = i % 4;
    const gy = (i / 4) | 0;
    blitAlpha(decalsAtlas, slot, gx * 96, gy * 96);
  }
  writePng(path.join(ROOT, 'Art/Decals/DECALS_Act1.png'), decalsAtlas.width, decalsAtlas.height, decalsAtlas.data);

  // 3. Seamless 256x256 grass texture for Splatmap shader blend
  const grass256 = makeGrass256Seamless(sheet);

  return { propsOut, decalsAtlas, grass256 };
}

function makeDarkBg(width, height) {
  const bg = createImage(width, height, [42, 50, 42, 255]);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const cell = ((x >> 4) + (y >> 4)) & 1;
      const p = (y * width + x) * 4;
      const c = cell ? [52, 60, 52] : [40, 48, 40];
      bg.data[p] = c[0];
      bg.data[p + 1] = c[1];
      bg.data[p + 2] = c[2];
      bg.data[p + 3] = 255;
    }
  }
  return bg;
}

function buildCompositePreviews(entities, algeeSheet, floorAtlas, _wallAtlas, propsAndGrass) {
  // 1. Contact sheet of all 7 Act 1 props (props_pool_preview.png)
  const pw = 880;
  const ph = 420;
  const poolCanvas = makeDarkBg(pw, ph);
  blitAlpha(poolCanvas, propsAndGrass.propsOut['PROP_Act1_Stump_2x2.png'], 20, 24);
  blitAlpha(poolCanvas, propsAndGrass.propsOut['PROP_Act1_Log_2x1.png'], 250, 60);
  blitAlpha(poolCanvas, propsAndGrass.propsOut['PROP_Act1_Stump_1x1.png'], 480, 60);
  blitAlpha(poolCanvas, propsAndGrass.propsOut['PROP_Act1_BoulderA_1x1.png'], 615, 65);
  blitAlpha(poolCanvas, propsAndGrass.propsOut['PROP_Act1_BoulderB_1x1.png'], 745, 65);
  blitAlpha(poolCanvas, propsAndGrass.propsOut['PROP_Act1_MossRock_1x1.png'], 260, 230);
  blitAlpha(poolCanvas, propsAndGrass.propsOut['PROP_Act1_Sign_1x1.png'], 400, 220);
  blitAlpha(poolCanvas, propsAndGrass.grass256, 560, 190);
  writePng(path.join(STEPC_OUT, 'props_pool_preview.png'), poolCanvas.width, poolCanvas.height, poolCanvas.data);

  // 2. Simulated 8x6 Act 1 board using Splatmap shader-like watercolor grass blend + Option 1 pure prop obstacles
  const cols = 8;
  const rows = 6;
  const cell = 96;
  const comp = createImage(cols * cell, rows * cell, [38, 46, 38, 255]);
  const fullGrid = Array.from({ length: rows }, () => '#'.repeat(cols));
  const maskToCol = new Map();
  const meta = JSON.parse(fs.readFileSync(META_PATH, 'utf8'));
  for (let c = 0; c < meta.columns.length; c++) {
    const m = meta.columns[c].mask;
    if (!maskToCol.has(m)) maskToCol.set(m, []);
    maskToCol.get(m).push(c);
  }
  for (let y = 0; y < rows; y++) {
    for (let x = 0; x < cols; x++) {
      const m = computeCanonicalMask(fullGrid, x, y);
      const vars = maskToCol.get(m);
      const col = vars[(x + y) % vars.length];
      blitAlpha(comp, crop(floorAtlas, col * cell, 0, cell, cell), x * cell, y * cell);
    }
  }

  // Splatmap watercolor grass blend over soil (mimicking BoardWatercolor.gdshader)
  const grassTex = propsAndGrass.grass256;
  const obsSet = new Set(['1,0', '2,0', '1,1', '2,1', '5,1', '6,1', '0,4', '5,4']);
  const spawn = [1, 4];
  const goal = [6, 3];
  for (let py = 0; py < comp.height; py++) {
    for (let px = 0; px < comp.width; px++) {
      const p = (py * comp.width + px) * 4;
      const r = comp.data[p], g = comp.data[p + 1], b = comp.data[p + 2];
      const lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
      const soilMask = Math.max(0, Math.min(1, (lum - 0.54) / 0.11));
      if (soilMask <= 0.01) continue;

      const gx = (px + 0.5) / cell;
      const gy = (py + 0.5) / cell;
      // Smooth grass attraction near obstacles & edges, soil near spawn/goal/center
      let w = 0.42 + 0.16 * Math.sin(gx * 0.9 + gy * 0.7);
      for (const key of obsSet) {
        const [ox, oy] = key.split(',').map(Number);
        const dist = Math.hypot(gx - (ox + 0.5), gy - (oy + 0.5));
        w += Math.max(0, 1 - dist / 1.8) * 0.36;
      }
      const distEdge = Math.min(gx, cols - gx, gy, rows - gy);
      w += Math.max(0, 1 - distEdge / 1.4) * 0.25;
      w -= Math.max(0, 1 - Math.hypot(gx - (spawn[0] + 0.5), gy - (spawn[1] + 0.5)) / 1.8) * 0.45;
      w -= Math.max(0, 1 - Math.hypot(gx - (goal[0] + 0.5), gy - (goal[1] + 0.5)) / 1.8) * 0.45;
      const wobble = 0.12 * Math.sin(px * 0.014) * Math.cos(py * 0.014) + 0.06 * Math.sin(px * 0.085 + py * 0.073);
      const blend = Math.max(0, Math.min(1, (w + wobble - 0.38) / 0.24)) * soilMask;
      if (blend <= 0.01) continue;
      const tx = Math.floor(px * 0.36 * 2.5) % grassTex.width;
      const ty = Math.floor(py * 0.36 * 2.5) % grassTex.height;
      const gp = (ty * grassTex.width + tx) * 4;
      const pool = 1.0 - Math.sin(blend * Math.PI) * 0.05;
      comp.data[p] = Math.round((r * (1 - blend) + grassTex.data[gp] * blend) * pool);
      comp.data[p + 1] = Math.round((g * (1 - blend) + grassTex.data[gp + 1] * blend) * pool);
      comp.data[p + 2] = Math.round((b * (1 - blend) + grassTex.data[gp + 2] * blend) * pool);
    }
  }

  // Sparse upright decals
  blitAlpha(comp, crop(propsAndGrass.decalsAtlas, 0, 0, 96, 96), 0 * cell + 8, 2 * cell + 6);
  blitAlpha(comp, crop(propsAndGrass.decalsAtlas, 192, 0, 96, 96), 4 * cell - 6, 4 * cell + 4);
  // Option 1 pure prop obstacles (no 47-blob square obstacle tiles!)
  blitAlpha(comp, propsAndGrass.propsOut['PROP_Act1_Stump_2x2.png'], 1 * cell - 8, 0 * cell - 20);
  blitAlpha(comp, propsAndGrass.propsOut['PROP_Act1_Log_2x1.png'], 5 * cell - 7, 1 * cell - 18);
  blitAlpha(comp, propsAndGrass.propsOut['PROP_Act1_BoulderA_1x1.png'], 0 * cell - 8, 4 * cell - 10);
  blitAlpha(comp, propsAndGrass.propsOut['PROP_Act1_Sign_1x1.png'], 5 * cell - 4, 4 * cell - 18);
  // Entities
  blitAlpha(comp, entities.charlieOut, spawn[0] * cell - 10, spawn[1] * cell - 10);
  blitAlpha(comp, crop(algeeSheet, 240, 0, 120, 176), 3 * cell - 12, 3 * cell - 44);
  blitAlpha(comp, entities.petalOut, 4 * cell, 2 * cell);
  blitAlpha(comp, entities.goalOut, goal[0] * cell - 20, goal[1] * cell - 66);

  writePng(path.join(STEPC_OUT, 'splatmap_preview.png'), comp.width, comp.height, comp.data);
}

function main() {
  fs.mkdirSync(STEPC_OUT, { recursive: true });
  const meta = JSON.parse(fs.readFileSync(META_PATH, 'utf8'));

  const entities = sliceEntities();
  const algeeSheet = sliceAlgee();

  const floorClean = alignAndCleanBlobMaster(
    RAW_FLOOR,
    path.join(STEPC_OUT, 'floor_master_clean.png'),
    meta,
    { targetMeanPct: 70, contrastScale: 0.78, category: 'floor', bgThreshold: 234 }
  );
  const floorAtlas = sliceBlob54(
    floorClean,
    meta,
    path.join(ROOT, 'Art/Tiles/TILE_Grass_Blob47_01.png'),
    path.join(STEPC_OUT, 'floor_preview.png'),
    { smoothSoilSeams: true }
  );

  const wallClean = alignAndCleanBlobMaster(
    RAW_WALL,
    path.join(STEPC_OUT, 'wall_master_clean.png'),
    meta,
    { targetMeanPct: 36, contrastScale: 1.0, category: 'obstacle', bgThreshold: 226 }
  );
  const wallAtlas = sliceBlob54(
    wallClean,
    meta,
    path.join(ROOT, 'Art/Tiles/TILE_Wall_Blob47__01.png'),
    path.join(STEPC_OUT, 'wall_preview.png'),
    { smoothWallSeams: true }
  );

  const propsAndGrass = slicePropsDecalsAndGrass();
  buildCompositePreviews(entities, algeeSheet, floorAtlas, wallAtlas, propsAndGrass);
  console.log('Step C Splatmap + Natural Prop Pool slicing complete.');
}

main();
