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
const RAW_PATH = path.join(ROOT, 'tools/art/out/mech_core/raw_mech_core_sheet.png');
const OUT_DIR = path.join(ROOT, 'Art/Sprites/MechCore');
const PREVIEW_PATH = path.join(ROOT, 'tools/art/out/mech_core/mech_core_preview.png');

const TARGETS = [
  { row: 0, col: 0, name: 'CORE_Dormant_Upright.png', canvas: 108, maxDim: 78, anchorY: 0.86, targetMean: 59.5 },
  { row: 0, col: 1, name: 'CORE_Dormant_Left.png',    canvas: 108, maxDim: 80, anchorY: 0.86, targetMean: 59.5 },
  { row: 0, col: 2, name: 'CORE_Dormant_Right.png',   canvas: 108, maxDim: 80, anchorY: 0.86, targetMean: 59.5 },
  { row: 1, col: 0, name: 'CORE_Active_Upright.png',  canvas: 116, maxDim: 108, anchorY: 0.94, targetMean: 60.0 },
  { row: 1, col: 1, name: 'CORE_Active_Left.png',     canvas: 116, maxDim: 108, anchorY: 0.94, targetMean: 60.0 },
  { row: 1, col: 2, name: 'CORE_Active_Right.png',    canvas: 116, maxDim: 108, anchorY: 0.94, targetMean: 60.0 },
];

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
  if (maxX < minX) {
    return { minX: 0, minY: 0, maxX: img.width - 1, maxY: img.height - 1, w: img.width, h: img.height };
  }
  return { minX, minY, maxX, maxY, w: maxX - minX + 1, h: maxY - minY + 1 };
}

function clearTrappedWhite(img) {
  const w = img.width, h = img.height;
  // BFS from border pixels already transparent, plus clear pure neutral white enclosed pockets (leaves/stem gaps).
  for (let i = 0; i < w * h; i++) {
    const p = i * 4;
    if (img.data[p + 3] === 0) continue;
    const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const chroma = Math.max(r, g, b) - Math.min(r, g, b);
    // Keep coral highlights (high chroma) untouched; drop neutral off-white background fragments.
    if (lum >= 232 && chroma <= 12) {
      img.data[p + 3] = 0;
    }
  }
}

function compositeOnBg(dst, dstW, dstX, dstY, src, bgRgb) {
  for (let y = 0; y < src.height; y++) {
    for (let x = 0; x < src.width; x++) {
      const sp = (y * src.width + x) * 4;
      const dp = ((dstY + y) * dstW + (dstX + x)) * 4;
      const a = src.data[sp + 3] / 255;
      dst[dp] = Math.round(src.data[sp] * a + bgRgb[0] * (1 - a));
      dst[dp + 1] = Math.round(src.data[sp + 1] * a + bgRgb[1] * (1 - a));
      dst[dp + 2] = Math.round(src.data[sp + 2] * a + bgRgb[2] * (1 - a));
      dst[dp + 3] = 255;
    }
  }
}

function findCenterOfBestRun(scores, startIdx) {
  let minVal = Infinity;
  for (const v of scores) {
    if (v < minVal) minVal = v;
  }
  let bestStart = 0, bestLen = -1;
  let curStart = -1;
  for (let i = 0; i < scores.length; i++) {
    if (scores[i] === minVal) {
      if (curStart === -1) curStart = i;
      const len = i - curStart + 1;
      if (len > bestLen) {
        bestLen = len;
        bestStart = curStart;
      }
    } else {
      curStart = -1;
    }
  }
  return { pos: startIdx + bestStart + Math.floor(bestLen * 0.5), nonWhite: minVal, width: bestLen };
}

function findWhiteSplitY(img, yStart, yEnd) {
  const scores = [];
  for (let y = yStart; y <= yEnd; y++) {
    let nonWhite = 0;
    for (let x = 0; x < img.width; x++) {
      const p = (y * img.width + x) * 4;
      const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const chroma = Math.max(r, g, b) - Math.min(r, g, b);
      if (lum < 230 || chroma > 14) nonWhite++;
    }
    scores.push(nonWhite);
  }
  const res = findCenterOfBestRun(scores, yStart);
  return { y: res.pos, nonWhite: res.nonWhite, width: res.width };
}

function findWhiteSplitX(img, xStart, xEnd) {
  const scores = [];
  for (let x = xStart; x <= xEnd; x++) {
    let nonWhite = 0;
    for (let y = 0; y < img.height; y++) {
      const p = (y * img.width + x) * 4;
      const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const chroma = Math.max(r, g, b) - Math.min(r, g, b);
      if (lum < 230 || chroma > 14) nonWhite++;
    }
    scores.push(nonWhite);
  }
  const res = findCenterOfBestRun(scores, xStart);
  return { x: res.pos, nonWhite: res.nonWhite, width: res.width };
}

function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });
  const sheet = readPng(RAW_PATH);
  const sy = findWhiteSplitY(sheet, Math.floor(sheet.height * 0.40), Math.floor(sheet.height * 0.62));
  const sx1 = findWhiteSplitX(sheet, Math.floor(sheet.width * 0.25), Math.floor(sheet.width * 0.42));
  const sx2 = findWhiteSplitX(sheet, Math.floor(sheet.width * 0.58), Math.floor(sheet.width * 0.75));
  const xBounds = [0, sx1.x, sx2.x, sheet.width];
  const yBounds = [0, sy.y, sheet.height];
  console.log(`[SHEET] ${sheet.width}x${sheet.height}, splitY=${sy.y}(nw=${sy.nonWhite}), splitX=${sx1.x}(nw=${sx1.nonWhite})/${sx2.x}(nw=${sx2.nonWhite})`);

  const results = [];
  for (const t of TARGETS) {
    const rx = xBounds[t.col];
    const ry = yBounds[t.row];
    const cw = xBounds[t.col + 1] - rx;
    const ch = yBounds[t.row + 1] - ry;
    const rawCell = crop(sheet, rx, ry, cw, ch);
    const keyed = floodRemoveWhiteBg(rawCell, 232, 22);
    clearTrappedWhite(keyed);
    const clean = decontaminateEdges(keyed, {
      inkRgb: [40, 48, 46],
      bgRgb: [255, 255, 255],
      alphaLow: 18,
      alphaHigh: 245,
      pullStrength: 0.88,
    });
    const b = getOpaqueBounds(clean, 24);
    const edgeTouch = b.minX <= 2 || b.minY <= 2 || b.maxX >= cw - 3 || b.maxY >= ch - 3;
    const trimmed = crop(clean, b.minX, b.minY, b.w, b.h);
    const scale = t.maxDim / Math.max(trimmed.width, trimmed.height);
    const rw = Math.max(8, Math.round(trimmed.width * scale));
    const rh = Math.max(8, Math.round(trimmed.height * scale));
    let resized = resizeBoxArea(trimmed, rw, rh);
    const rawQa = analyzeValueHierarchy(resized, 'entity');
    resized = adjustLuminanceContrast(resized, { targetMeanPct: t.targetMean, contrastScale: 1.04 });

    const out = { width: t.canvas, height: t.canvas, data: new Uint8Array(t.canvas * t.canvas * 4) };
    const dx = Math.floor((t.canvas - rw) * 0.5);
    const dy = Math.max(2, Math.min(t.canvas - rh - 2, Math.round(t.canvas * t.anchorY) - rh));
    for (let y = 0; y < rh; y++) {
      for (let x = 0; x < rw; x++) {
        const sp = (y * rw + x) * 4;
        const dp = ((dy + y) * t.canvas + (dx + x)) * 4;
        out.data[dp] = resized.data[sp];
        out.data[dp + 1] = resized.data[sp + 1];
        out.data[dp + 2] = resized.data[sp + 2];
        out.data[dp + 3] = resized.data[sp + 3];
      }
    }

    const outPath = path.join(OUT_DIR, t.name);
    writePng(outPath, t.canvas, t.canvas, out.data);
    const qa = analyzeValueHierarchy(out, 'entity');
    console.log(
      `[CORE] ${t.name} ${t.canvas}x${t.canvas} bbox=${b.w}x${b.h}@(${b.minX},${b.minY}) edgeTouch=${edgeTouch} ` +
      `rawMean=${rawQa.meanPct.toFixed(1)}% mean=${qa.meanPct.toFixed(1)}% std=${qa.stdPct.toFixed(1)}% ` +
      `pass=${qa.pass}`
    );
    results.push({ t, out });
  }

  // Contact sheet preview: top half on dark moss ground (#2E3A2F), bottom half on warm grass (#829E6E)
  const slot = 140;
  const pw = slot * 3;
  const ph = slot * 4;
  const pdata = new Uint8Array(pw * ph * 4);
  for (let y = 0; y < ph; y++) {
    const bg = y < slot * 2 ? [46, 58, 47] : [130, 158, 110];
    for (let x = 0; x < pw; x++) {
      const dp = (y * pw + x) * 4;
      pdata[dp] = bg[0];
      pdata[dp + 1] = bg[1];
      pdata[dp + 2] = bg[2];
      pdata[dp + 3] = 255;
    }
  }
  for (const { t, out } of results) {
    const offX = t.col * slot + Math.floor((slot - out.width) * 0.5);
    const offY1 = t.row * slot + Math.floor((slot - out.height) * 0.5);
    const offY2 = (t.row + 2) * slot + Math.floor((slot - out.height) * 0.5);
    compositeOnBg(pdata, pw, offX, offY1, out, [46, 58, 47]);
    compositeOnBg(pdata, pw, offX, offY2, out, [130, 158, 110]);
  }
  writePng(PREVIEW_PATH, pw, ph, pdata);
  console.log(`[PREVIEW] ${PREVIEW_PATH}`);
}

main();
