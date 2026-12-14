import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readPng, writePng, upscaleNearest } from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');

const TARGETS = [
  { rel: 'Art/Tiles/TILE_Grass_Blob47_01.png', from: [1504, 32] },
  { rel: 'Art/Tiles/TILE_Wall_Blob47__01.png', from: [1504, 32] },
  { rel: 'Art/Tiles/TILE_Flower_Blob47_Animated_01.png', from: [1504, 96] },
  { rel: 'Art/Sprites/Algee-all.png', from: [96, 256] },
  { rel: 'Art/Sprites/Charlie-Default.png', from: [32, 32] },
  { rel: 'Art/Sprites/core.png', from: [32, 32] },
  { rel: 'Art/Sprites/Goal-Flower.png', from: [36, 45] },
  { rel: 'Art/Sprites/pental.png', from: [32, 32] },
];

for (const t of TARGETS) {
  const full = path.join(ROOT, t.rel);
  const img = readPng(full);
  if (img.width === t.from[0] && img.height === t.from[1]) {
    const up = upscaleNearest(img, 3);
    writePng(full, up.width, up.height, up.data);
    console.log(`Upscaled 3x: ${t.rel} (${img.width}x${img.height} -> ${up.width}x${up.height})`);
  } else if (img.width === t.from[0] * 3 && img.height === t.from[1] * 3) {
    console.log(`Already 3x: ${t.rel} (${img.width}x${img.height})`);
  } else {
    console.log(`Skipped (custom size): ${t.rel} (${img.width}x${img.height})`);
  }
}
