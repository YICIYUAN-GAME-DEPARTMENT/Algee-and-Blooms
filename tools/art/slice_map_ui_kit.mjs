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
  createImage,
  blitAlpha,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const IN_PNG = path.join(ROOT, 'tools/art/out/map_kit/raw_map_doodles_1x2.png');
const OUT_DIR = path.join(ROOT, 'Art/UI/Maps/Parts');

function isWhitePixel(data, p, thresh = 240, maxChroma = 16) {
  const r = data[p], g = data[p + 1], b = data[p + 2];
  return Math.min(r, g, b) >= thresh && (Math.max(r, g, b) - Math.min(r, g, b)) <= maxChroma;
}

function getAlphaBounds(img, threshold = 16) {
  let minX = img.width, minY = img.height, maxX = -1, maxY = -1;
  let opaqueCount = 0;
  for (let y = 0; y < img.height; y++) {
    for (let x = 0; x < img.width; x++) {
      const a = img.data[(y * img.width + x) * 4 + 3];
      if (a >= threshold) {
        opaqueCount++;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (maxX < minX) return { minX: 0, minY: 0, maxX: img.width - 1, maxY: img.height - 1, w: img.width, h: img.height, opaqueCount };
  return { minX, minY, maxX, maxY, w: maxX - minX + 1, h: maxY - minY + 1, opaqueCount };
}

function findVerticalSplit(img) {
  const len = img.width;
  const cross = img.height;
  const occupied = new Uint8Array(len);
  for (let x = 0; x < len; x++) {
    let nonWhite = 0;
    for (let y = 0; y < cross; y += 2) {
      if (!isWhitePixel(img.data, (y * img.width + x) * 4, 236, 18)) {
        nonWhite++;
      }
    }
    if (nonWhite > 2) occupied[x] = 1;
  }

  const expected = Math.round(len * 0.5);
  const lo = Math.max(10, expected - Math.round(len * 0.18));
  const hi = Math.min(len - 10, expected + Math.round(len * 0.18));
  let bestPos = expected;
  let bestRun = -1;
  let curStart = -1;
  for (let x = lo; x <= hi; x++) {
    if (!occupied[x]) {
      if (curStart < 0) curStart = x;
    } else if (curStart >= 0) {
      const run = x - curStart;
      if (run > bestRun) {
        bestRun = run;
        bestPos = Math.round((curStart + x) * 0.5);
      }
      curStart = -1;
    }
  }
  if (curStart >= 0) {
    const run = hi - curStart + 1;
    if (run > bestRun) {
      bestRun = run;
      bestPos = Math.round((curStart + hi) * 0.5);
    }
  }
  return bestPos;
}

function featherOuterEdge(img, lumMin = 212, lumMax = 244, maxChroma = 18) {
  const w = img.width, h = img.height;
  for (let pass = 0; pass < 2; pass++) {
    const updates = [];
    for (let y = 1; y < h - 1; y++) {
      for (let x = 1; x < w - 1; x++) {
        const i = y * w + x;
        const p = i * 4;
        if (img.data[p + 3] === 0) continue;
        const nearZero =
          img.data[(i - 1) * 4 + 3] === 0 ||
          img.data[(i + 1) * 4 + 3] === 0 ||
          img.data[(i - w) * 4 + 3] === 0 ||
          img.data[(i + w) * 4 + 3] === 0;
        if (!nearZero) continue;
        const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        const chroma = Math.max(r, g, b) - Math.min(r, g, b);
        if (lum >= lumMin && chroma <= maxChroma) {
          const a = Math.max(0, Math.min(255, Math.round(((lumMax - lum) / (lumMax - lumMin)) * 255)));
          updates.push([p, a]);
        }
      }
    }
    for (const [p, a] of updates) {
      if (a < img.data[p + 3]) img.data[p + 3] = a;
    }
  }
}

function sliceCharacter(src, x0, x1, outName, heightScale = 1.0, canvasSize = 144, margin = 6, bottomY = 138) {
  let cell = crop(src, x0, 0, x1 - x0, src.height);
  cell = floodRemoveWhiteBg(cell, 238, 22);
  featherOuterEdge(cell, 205, 240, 22);
  cell = decontaminateEdges(cell);

  const bounds = getAlphaBounds(cell, 16);
  const trimmed = crop(cell, bounds.minX, bounds.minY, bounds.w, bounds.h);

  const maxDim = Math.round((canvasSize - margin * 2) * heightScale);
  const scale = Math.min(maxDim / trimmed.width, maxDim / trimmed.height);
  const tw = Math.max(1, Math.round(trimmed.width * scale));
  const th = Math.max(1, Math.round(trimmed.height * scale));
  const resized = resizeBoxArea(trimmed, tw, th);

  const out = createImage(canvasSize, canvasSize, [0, 0, 0, 0]);
  const dx = Math.round((canvasSize - tw) * 0.5);
  const dy = bottomY - th;
  blitAlpha(out, resized, dx, dy);

  const outPath = path.join(OUT_DIR, outName);
  writePng(outPath, out.width, out.height, out.data);

  const finalBounds = getAlphaBounds(out, 16);
  console.log(
    `OK ${outName}: rawBounds=${bounds.w}x${bounds.h} -> resized=${tw}x${th} at (${dx},${dy}) finalBounds=${finalBounds.w}x${finalBounds.h} opaque=${finalBounds.opaqueCount}`
  );
}

fs.mkdirSync(OUT_DIR, { recursive: true });
const img = readPng(IN_PNG);
console.log(`Loaded ${IN_PNG}: ${img.width}x${img.height}`);
const splitX = findVerticalSplit(img);
console.log(`Vertical split X: ${splitX}`);

sliceCharacter(img, 0, splitX, 'MAP_Doodle_Algee.png', 1.0);
sliceCharacter(img, splitX, img.width, 'MAP_Doodle_Charlie.png', 0.84);
