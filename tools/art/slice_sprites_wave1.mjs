import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createImage,
  readPng,
  writePng,
  crop,
  resizeBoxArea,
  decontaminateEdges,
  blitAlpha,
  floodRemoveWhiteBg,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');

const RAW_ENTITIES = path.join(ROOT, 'tools/art/out/wave1/raw_entities_2x2.png');
const RAW_ALGEE = path.join(ROOT, 'tools/art/out/wave1/raw_algee_4x3.png');

/**
 * Flood-removes pure white background from image borders, optionally turning
 * exterior soft cyan aura (on Goal / Petals) into clean translucent #45D8E8 glow
 * instead of milky white fringes, then decontaminates semi-transparent edges.
 */
function cleanWhiteBackground(img, {
  threshold = 238,
  feather = 22,
  stripCyanAura = false,
  extraSeeds = [],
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

  if (stripCyanAura) {
    // Flood outward from already-transparent pixels through pale-cyan outer aura
    // outside dark inked outlines so zero milky/purple halo remains on dark floors.
    const visited = new Uint8Array(w * h);
    const queue = [];
    for (let i = 0; i < w * h; i++) {
      if (data[i * 4 + 3] === 0) {
        visited[i] = 1;
        queue.push(i);
      }
    }
    for (let qi = 0; qi < queue.length; qi++) {
      const idx = queue[qi];
      const x = idx % w;
      const y = (idx / w) | 0;
      for (const [nx, ny] of [[x - 1, y], [x + 1, y], [x, y - 1], [x, y + 1]]) {
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        const nIdx = ny * w + nx;
        if (visited[nIdx]) continue;
        const np = nIdx * 4;
        const r = data[np];
        const g = data[np + 1];
        const b = data[np + 2];
        const a = data[np + 3];
        if (a === 0) {
          visited[nIdx] = 1;
          queue.push(nIdx);
          continue;
        }
        // Any bright pale pixel outside the dark inked silhouette (aura / faint sparkles)
        if (r >= 188 && g >= 210 && b >= 210) {
          visited[nIdx] = 1;
          queue.push(nIdx);
          data[np + 3] = 0;
        }
      }
    }
  }

  return decontaminateEdges(out);
}

function getOpaqueBounds(img, alphaThreshold = 16) {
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

function placeCentered(img, targetW, targetH, maxFitW, maxFitH, { alignBottom = false, bottomMargin = 4 } = {}) {
  const b = getOpaqueBounds(img, 36);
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

  // 1. Goal Flower (Top-Left) -> 108x135, bottom-aligned cleanly for Goal.tscn offset (0,-24)
  const goalRaw = crop(sheet, 0, 0, hw, hh);
  const goalClean = cleanWhiteBackground(goalRaw, { threshold: 235, feather: 24, stripCyanAura: true });
  const goalOut = placeCentered(goalClean, 108, 135, 98, 125, { alignBottom: true, bottomMargin: 4 });
  writePng(path.join(ROOT, 'Art/Sprites/Goal-Flower.png'), goalOut.width, goalOut.height, goalOut.data);

  // 2. Collectible Petals (Top-Right) -> 96x96
  const petalRaw = crop(sheet, hw, 0, hw, hh);
  const petalClean = cleanWhiteBackground(petalRaw, { threshold: 235, feather: 24, stripCyanAura: true });
  const petalOut = placeCentered(petalClean, 96, 96, 74, 74);
  writePng(path.join(ROOT, 'Art/Sprites/pental.png'), petalOut.width, petalOut.height, petalOut.data);

  // 3. Mechanism Core (Bottom-Left) -> 96x96
  const coreRaw = crop(sheet, 0, hh, hw, hh);
  const coreClean = cleanWhiteBackground(coreRaw, { threshold: 238, feather: 20 });
  const coreOut = placeCentered(coreClean, 96, 96, 84, 84);
  writePng(path.join(ROOT, 'Art/Sprites/core.png'), coreOut.width, coreOut.height, coreOut.data);

  // 4. Charlie Upright Rover (Bottom-Right) -> 96x96, centered chassis ~82x82
  const charlieRaw = crop(sheet, hw, hh, hw, hh);
  // Seed any enclosed white gap between guard rail & CRT (around x=130, y=163 in 512x512 quadrant)
  const charlieClean = cleanWhiteBackground(charlieRaw, {
    threshold: 236,
    feather: 22,
    extraSeeds: [[130, 163], [128, 160], [132, 166]],
  });
  const charlieOut = placeCentered(charlieClean, 96, 96, 82, 84);
  writePng(path.join(ROOT, 'Art/Sprites/Charlie-Default.png'), charlieOut.width, charlieOut.height, charlieOut.data);

  return { goalOut, petalOut, coreOut, charlieOut };
}

function measureAlgeeCell(cellImg) {
  const b = getOpaqueBounds(cellImg, 36);
  // Compute helmet horizontal center using top 42% of sprite height so trailing hose never biases X center
  const hyMax = b.minY + Math.round(b.h * 0.42);
  let hMinX = cellImg.width;
  let hMaxX = -1;
  for (let y = b.minY; y <= hyMax; y++) {
    for (let x = b.minX; x <= b.maxX; x++) {
      if (cellImg.data[(y * cellImg.width + x) * 4 + 3] >= 36) {
        if (x < hMinX) hMinX = x;
        if (x > hMaxX) hMaxX = x;
      }
    }
  }
  const helmetCenterX = (hMinX + hMaxX) * 0.5;
  const helmetW = hMaxX - hMinX + 1;

  // Compute boots bottom Y within central body column (excluding side trailing hose)
  let bootsBottomY = b.maxY;
  let footMaxY = -1;
  const fx0 = Math.max(0, Math.round(helmetCenterX - helmetW * 0.45));
  const fx1 = Math.min(cellImg.width - 1, Math.round(helmetCenterX + helmetW * 0.45));
  for (let y = b.minY + Math.round(b.h * 0.72); y <= b.maxY; y++) {
    for (let x = fx0; x <= fx1; x++) {
      if (cellImg.data[(y * cellImg.width + x) * 4 + 3] >= 36) {
        if (y > footMaxY) footMaxY = y;
      }
    }
  }
  if (footMaxY > 0) bootsBottomY = footMaxY;

  return { b, helmetCenterX, bootsBottomY };
}

function sliceAlgee() {
  const sheet = readPng(RAW_ALGEE);
  const cols = 3;
  const rows = 4;
  const srcCellW = Math.floor(sheet.width / cols);
  const srcCellH = Math.floor(sheet.height / rows);

  const dstFrameW = 96;
  const dstFrameH = 144;
  const outSheet = createImage(cols * dstFrameW, rows * dstFrameH, [0, 0, 0, 0]);

  // Uniform scale across all 12 frames (~114px tall in 144px frame)
  // Level._set_head_anchor sets offset.y = -frame_h/4 = -36 -> y=108 in frame hits tile center (48,48).
  // Placing boots bottom at y=122 (rows 0-2) and y=119 (row 3 back view heels) puts lower-waist/umbilical port
  // right around y=104..108 and boots cleanly in the lower half of the 96x96 tile.
  const SCALE = 114 / 257;

  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < cols; c++) {
      const rawCell = crop(sheet, c * srcCellW, r * srcCellH, srcCellW, srcCellH);
      const cleanCell = cleanWhiteBackground(rawCell, { threshold: 238, feather: 20 });
      const { b, helmetCenterX, bootsBottomY } = measureAlgeeCell(cleanCell);

      const cropped = crop(cleanCell, b.minX, b.minY, b.w, b.h);
      const scaledW = Math.max(1, Math.round(b.w * SCALE));
      const scaledH = Math.max(1, Math.round(b.h * SCALE));
      const scaled = resizeBoxArea(cropped, scaledW, scaledH);

      const relHelmetX = (helmetCenterX - b.minX) * SCALE;
      const relBootsY = (bootsBottomY - b.minY) * SCALE;

      const targetBootsY = r === 3 ? 119 : 122;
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

function makeCheckerAndDarkBg(width, height) {
  const bg = createImage(width, height, [46, 54, 48, 255]);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const cell = ((x >> 4) + (y >> 4)) & 1;
      const p = (y * width + x) * 4;
      const c = cell ? [56, 65, 58] : [44, 52, 46];
      bg.data[p] = c[0];
      bg.data[p + 1] = c[1];
      bg.data[p + 2] = c[2];
      bg.data[p + 3] = 255;
    }
  }
  return bg;
}

function buildContactSheet(entities, algeeSheet) {
  const pad = 20;
  const topH = 160;
  const w = Math.max(pad * 5 + 108 + 96 * 3, algeeSheet.width + pad * 2);
  const h = pad * 3 + topH + algeeSheet.height;
  const canvas = makeCheckerAndDarkBg(w, h);

  // Top row: 4 entities placed over 96x96 tile reference boxes
  const items = [
    { img: entities.goalOut, x: pad, y: pad + (topH - entities.goalOut.height) },
    { img: entities.petalOut, x: pad * 2 + 108, y: pad + Math.round((topH - entities.petalOut.height) * 0.5) },
    { img: entities.coreOut, x: pad * 3 + 108 + 96, y: pad + Math.round((topH - entities.coreOut.height) * 0.5) },
    { img: entities.charlieOut, x: pad * 4 + 108 + 192, y: pad + Math.round((topH - entities.charlieOut.height) * 0.5) },
  ];
  for (const item of items) {
    blitAlpha(canvas, item.img, item.x, item.y);
  }
  blitAlpha(canvas, algeeSheet, pad, pad * 2 + topH);

  const localPreview = path.join(ROOT, 'tools/art/out/wave1/wave1_entities_preview.png');
  writePng(localPreview, canvas.width, canvas.height, canvas.data);
  return localPreview;
}

function main() {
  const entities = sliceEntities();
  const algeeSheet = sliceAlgee();
  const previewPath = buildContactSheet(entities, algeeSheet);
  console.log('Sliced Wave 1A entities:', {
    'Goal-Flower.png': `${entities.goalOut.width}x${entities.goalOut.height}`,
    'pental.png': `${entities.petalOut.width}x${entities.petalOut.height}`,
    'core.png': `${entities.coreOut.width}x${entities.coreOut.height}`,
    'Charlie-Default.png': `${entities.charlieOut.width}x${entities.charlieOut.height}`,
    'Algee-all.png': `${algeeSheet.width}x${algeeSheet.height}`,
    previewPath,
  });
}

main();
