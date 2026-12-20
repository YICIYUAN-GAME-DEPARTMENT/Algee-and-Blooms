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
const RAW_PATH = path.join(ROOT, 'tools/art/out/wave2/raw_act1_boulders_crisp.png');

const TARGETS = [
  { row: 0, col: 0, out: path.join(ROOT, 'Art/Props/PROP_Act1_BoulderA_1x1.png'), targetMean: 38.0 },
  { row: 0, col: 1, out: path.join(ROOT, 'Art/Props/PROP_Act1_BoulderB_1x1.png'), targetMean: 37.5 },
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
  if (maxX < minX) return { minX: 0, minY: 0, maxX: img.width - 1, maxY: img.height - 1, w: img.width, h: img.height };
  return { minX, minY, maxX, maxY, w: maxX - minX + 1, h: maxY - minY + 1 };
}

function main() {
  const sheet = readPng(RAW_PATH);
  const cw = Math.floor(sheet.width / 2);
  const ch = Math.floor(sheet.height / 2);

  for (const t of TARGETS) {
    const rawCell = crop(sheet, t.col * cw, t.row * ch, cw, ch);
    const keyed = floodRemoveWhiteBg(rawCell, 238, 18);
    // Clear any trapped bright white pockets between grass/roots
    for (let i = 0; i < keyed.width * keyed.height; i++) {
      const p = i * 4;
      if (keyed.data[p + 3] === 0) continue;
      const r = keyed.data[p], g = keyed.data[p + 1], b = keyed.data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const chroma = Math.max(r, g, b) - Math.min(r, g, b);
      if (lum >= 234 && chroma <= 12) keyed.data[p + 3] = 0;
    }
    const clean = decontaminateEdges(keyed, {
      inkRgb: [40, 48, 46],
      bgRgb: [255, 255, 255],
      alphaLow: 18,
      alphaHigh: 245,
      pullStrength: 0.86,
    });
    const b = getOpaqueBounds(clean, 24);
    const trimmed = crop(clean, b.minX, b.minY, b.w, b.h);
    const maxDim = 108;
    const scale = maxDim / Math.max(trimmed.width, trimmed.height);
    const rw = Math.max(8, Math.round(trimmed.width * scale));
    const rh = Math.max(8, Math.round(trimmed.height * scale));
    let resized = resizeBoxArea(trimmed, rw, rh);
    resized = adjustLuminanceContrast(resized, { targetMeanPct: t.targetMean, contrastScale: 1.05 });

    // Place bottom-centered on 112x112 canvas
    const out = { width: 112, height: 112, data: new Uint8Array(112 * 112 * 4) };
    const dx = Math.floor((112 - rw) * 0.5);
    const dy = Math.max(2, 110 - rh);
    for (let y = 0; y < rh; y++) {
      for (let x = 0; x < rw; x++) {
        const sp = (y * rw + x) * 4;
        const dp = ((dy + y) * 112 + (dx + x)) * 4;
        out.data[dp] = resized.data[sp];
        out.data[dp + 1] = resized.data[sp + 1];
        out.data[dp + 2] = resized.data[sp + 2];
        out.data[dp + 3] = resized.data[sp + 3];
      }
    }

    writePng(t.out, 112, 112, out.data);
    const qa = analyzeValueHierarchy(out, 'obstacle');
    console.log(`[BOULDER] ${path.basename(t.out)} 112x112 mean=${qa.meanPct.toFixed(1)}% std=${qa.stdPct.toFixed(1)}% pass=${qa.pass}`);
  }
}

main();
