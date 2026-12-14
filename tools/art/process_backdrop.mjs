import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  readPng,
  writePng,
  resizeBoxArea,
  analyzeValueHierarchy,
  adjustLuminanceContrast,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');

function main() {
  const srcArg = process.argv[2] || 'tools/art/out/wave2/raw_bg_act1.png';
  const dstArg = process.argv[3] || 'Art/Backdrops/BG.png';
  const srcPath = path.resolve(ROOT, srcArg);
  const dstPath = path.resolve(ROOT, dstArg);

  if (!fs.existsSync(srcPath)) {
    throw new Error(`Missing source backdrop PNG: ${srcPath}`);
  }

  const raw = readPng(srcPath);
  console.log(`Source backdrop: ${raw.width}x${raw.height}`);

  let bg = resizeBoxArea(raw, 1920, 1080);
  const qaBefore = analyzeValueHierarchy(bg, 'backdrop');
  console.log('Backdrop QA before adjust:', qaBefore);

  if (qaBefore.meanPct < 20 || qaBefore.meanPct > 35) {
    bg = adjustLuminanceContrast(bg, { targetMeanPct: 26, contrastScale: 0.90 });
    const qaAfter = analyzeValueHierarchy(bg, 'backdrop');
    console.log('Backdrop QA after adjust:', qaAfter);
  }

  writePng(dstPath, bg.width, bg.height, bg.data);
  console.log(`Wrote ${bg.width}x${bg.height} -> ${dstPath}`);
}

main();
