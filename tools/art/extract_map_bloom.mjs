import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  readPng,
  writePng,
  crop,
  resizeBoxArea,
  createImage,
  blitAlpha,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const SRC_BLOOM = path.join(ROOT, 'Art/UI/Parts/UI_Sticker_VictoryBloom.png');
const OUT_DIR = path.join(ROOT, 'Art/UI/Maps/Parts');

function extractLargestComponent(img, alphaThresh = 16) {
  const { width: w, height: h, data } = img;
  const total = w * h;
  const compId = new Int32Array(total);
  const queue = new Int32Array(total);
  let bestId = 0;
  let bestCount = 0;
  let curId = 0;

  for (let i = 0; i < total; i++) {
    if (compId[i] !== 0 || data[i * 4 + 3] < alphaThresh) continue;
    curId++;
    let head = 0;
    let tail = 0;
    compId[i] = curId;
    queue[tail++] = i;

    while (head < tail) {
      const idx = queue[head++];
      const x = idx % w;
      const y = (idx / w) | 0;
      const neighbors = [
        [x - 1, y],
        [x + 1, y],
        [x, y - 1],
        [x, y + 1],
      ];
      for (const [nx, ny] of neighbors) {
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        const ni = ny * w + nx;
        if (compId[ni] !== 0 || data[ni * 4 + 3] < alphaThresh) continue;
        compId[ni] = curId;
        queue[tail++] = ni;
      }
    }

    if (tail > bestCount) {
      bestCount = tail;
      bestId = curId;
    }
  }

  console.log(`Found ${curId} connected component(s); largest id=${bestId} pixels=${bestCount}`);

  const outData = new Uint8Array(total * 4);
  let minX = w, minY = h, maxX = -1, maxY = -1;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = y * w + x;
      if (compId[i] !== bestId) continue;
      const p = i * 4;
      outData[p] = data[p];
      outData[p + 1] = data[p + 1];
      outData[p + 2] = data[p + 2];
      outData[p + 3] = data[p + 3];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }

  const kept = { width: w, height: h, data: outData };
  const bw = maxX - minX + 1;
  const bh = maxY - minY + 1;
  return { trimmed: crop(kept, minX, minY, bw, bh), bounds: { minX, minY, maxX, maxY, bw, bh } };
}

fs.mkdirSync(OUT_DIR, { recursive: true });

// 1. Extract canonical Route B watercolor Goal Blue Flower (excluding side sprigs)
const src = readPng(SRC_BLOOM);
console.log(`Loaded ${SRC_BLOOM}: ${src.width}x${src.height}`);
const { trimmed, bounds } = extractLargestComponent(src, 16);
const canvasSize = 128;
const margin = 8;
const maxDim = canvasSize - margin * 2;
const scale = Math.min(maxDim / trimmed.width, maxDim / trimmed.height);
const tw = Math.max(1, Math.round(trimmed.width * scale));
const th = Math.max(1, Math.round(trimmed.height * scale));
const resized = resizeBoxArea(trimmed, tw, th);

const out = createImage(canvasSize, canvasSize, [0, 0, 0, 0]);
const dx = Math.round((canvasSize - tw) * 0.5);
const dy = Math.round((canvasSize - th) * 0.5);
blitAlpha(out, resized, dx, dy);

const bloomPath = path.join(OUT_DIR, 'MAP_Node_Cleared.png');
writePng(bloomPath, out.width, out.height, out.data);
console.log(`OK MAP_Node_Cleared.png: rawBounds=${bounds.bw}x${bounds.bh} -> resized=${tw}x${th} at (${dx},${dy})`);

// 2. Generate 32x16 solid white RGBA tile texture for Line2D uniform arc-length UV.x
const tile = createImage(32, 16, [255, 255, 255, 255]);
const tilePath = path.join(OUT_DIR, 'MAP_Route_Tile.png');
writePng(tilePath, tile.width, tile.height, tile.data);
console.log('OK MAP_Route_Tile.png: 32x16 solid white tile');
