import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  readPng,
  writePng,
  crop,
  resizeBoxArea,
  floodRemoveWhiteBg,
  decontaminateEdges,
  analyzeValueHierarchy,
  adjustLuminanceContrast,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const WAVE2_OUT = path.join(ROOT, 'tools/art/out/wave2');
const OUT_DIR = path.join(ROOT, 'Art/Props');

const SHEETS = [
  {
    raw: path.join(WAVE2_OUT, 'raw_act1_obs_pack_a.png'),
    items: [
      { row: 0, col: 0, file: 'PROP_Act1_MegaRocks_2x2.png', maxW: 216, maxH: 216, targetMean: 36.0 },
      { row: 0, col: 1, file: 'PROP_Act1_CornerA_L.png', maxW: 212, maxH: 212, targetMean: 36.5 },
      { row: 1, col: 0, file: 'PROP_Act1_LongLog_3x1.png', maxW: 304, maxH: 132, targetMean: 36.0 },
      { row: 1, col: 1, file: 'PROP_Act1_VertLog_1x2.png', maxW: 124, maxH: 212, targetMean: 36.0 },
    ],
  },
  {
    raw: path.join(WAVE2_OUT, 'raw_act1_obs_trees.png'),
    items: [
      { row: 0, col: 0, file: 'PROP_Act1_TreeA_1x1.png', maxW: 164, maxH: 210, targetMean: 33.0 },
      { row: 0, col: 1, file: 'PROP_Act1_TreeB_1x1.png', maxW: 160, maxH: 204, targetMean: 34.0 },
      { row: 1, col: 0, file: 'PROP_Act1_TwinTree_2x1.png', maxW: 246, maxH: 230, targetMean: 32.5 },
      { row: 1, col: 1, file: 'PROP_Act1_CornerB_L.png', maxW: 212, maxH: 212, targetMean: 35.0 },
    ],
  },
];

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
      if (lum < 235) hits++;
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
    if (lum >= 232 && chroma <= 13) data[p + 3] = 0;
  }
}

function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });
  for (const sheetSpec of SHEETS) {
    const sheet = readPng(sheetSpec.raw);
    const midY = findWhiteValley(sheet, false, 0, sheet.width, Math.floor(sheet.height * 0.36), Math.floor(sheet.height * 0.64));
    const midX0 = findWhiteValley(sheet, true, 0, midY, Math.floor(sheet.width * 0.36), Math.floor(sheet.width * 0.64));
    const midX1 = findWhiteValley(sheet, true, midY, sheet.height, Math.floor(sheet.width * 0.36), Math.floor(sheet.width * 0.64));
    console.log(`[SHEET] ${path.basename(sheetSpec.raw)} midY=${midY} midX=[${midX0}, ${midX1}]`);

    for (const item of sheetSpec.items) {
      const y0 = item.row === 0 ? 0 : midY;
      const y1 = item.row === 0 ? midY : sheet.height;
      const midX = item.row === 0 ? midX0 : midX1;
      const x0 = item.col === 0 ? 0 : midX;
      const x1 = item.col === 0 ? midX : sheet.width;

      const rawCell = crop(sheet, x0, y0, x1 - x0, y1 - y0);
      const keyed = floodRemoveWhiteBg(rawCell, 238, 18);
      clearEnclosedWhitePockets(keyed);
      const clean = decontaminateEdges(keyed, {
        inkRgb: [40, 48, 46],
        bgRgb: [255, 255, 255],
        alphaLow: 16,
        alphaHigh: 245,
        pullStrength: 0.86,
      });
      const b = getOpaqueBounds(clean, 24);
      const trimmed = crop(clean, b.minX, b.minY, b.w, b.h);
      const scale = Math.min(item.maxW / trimmed.width, item.maxH / trimmed.height);
      const tw = Math.max(8, Math.round(trimmed.width * scale));
      const th = Math.max(8, Math.round(trimmed.height * scale));
      let resized = resizeBoxArea(trimmed, tw, th);
      resized = adjustLuminanceContrast(resized, { targetMeanPct: item.targetMean, contrastScale: 1.05 });

      const outPath = path.join(OUT_DIR, item.file);
      writePng(outPath, resized.width, resized.height, resized.data);
      const qa = analyzeValueHierarchy(resized, 'obstacle');
      console.log(`[OBS] ${item.file} ${resized.width}x${resized.height} mean=${qa.meanPct.toFixed(1)}% std=${qa.stdPct.toFixed(1)}%`);
    }
  }
}

main();
