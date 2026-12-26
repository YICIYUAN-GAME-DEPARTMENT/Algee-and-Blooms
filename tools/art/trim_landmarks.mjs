import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readPng, writePng, crop } from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const RAW_ROOT = path.join(ROOT, 'tools/art/out/raw_landmarks');
const OUT_ROOT = path.join(ROOT, 'Art/UI/Maps/Landmarks');
const MANIFEST_PATH = path.join(ROOT, 'Resources/Config/MapLandmarks.json');

const ACT_DEFS = {
  1: [
    { id: 'zone_01_camp', title: '林间营地', is_survey: false },
    { id: 'zone_02_bridge', title: '倒木溪谷', is_survey: false },
    { id: 'zone_03_stump', title: '古树桩林地', is_survey: false },
    { id: 'zone_04_overpass', title: '断裂高架口', is_survey: false },
    { id: 'zone_survey_glade', title: '未勘探花海', is_survey: true },
  ],
};

function analyzeAlpha(img, threshold = 8) {
  const { width: w, height: h, data } = img;
  let minX = w, minY = h, maxX = -1, maxY = -1;
  let sumX = 0, sumY = 0, sumW = 0;

  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const a = data[(y * w + x) * 4 + 3];
      if (a >= threshold) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        const wt = a / 255;
        sumX += x * wt;
        sumY += y * wt;
        sumW += wt;
      }
    }
  }
  if (maxX < minX) return null;

  const pad = 2;
  const x0 = Math.max(0, minX - pad);
  const y0 = Math.max(0, minY - pad);
  const x1 = Math.min(w - 1, maxX + pad);
  const y1 = Math.min(h - 1, maxY + pad);
  const bw = x1 - x0 + 1;
  const bh = y1 - y0 + 1;

  const cx = sumW > 0 ? sumX / sumW : (x0 + x1) * 0.5;
  const cy = sumW > 0 ? sumY / sumW : (y0 + y1) * 0.5;

  return {
    x0, y0, bw, bh,
    rect_uv: [
      +(x0 / w).toFixed(6),
      +(y0 / h).toFixed(6),
      +(bw / w).toFixed(6),
      +(bh / h).toFixed(6),
    ],
    center_uv: [
      +(cx / w).toFixed(6),
      +(cy / h).toFixed(6),
    ],
    edges: {
      left: minX <= 6,
      right: maxX >= w - 7,
      top: minY <= 6,
      bottom: maxY >= h - 7,
    },
  };
}

function keepLargestComponent(img, threshold = 8) {
  const { width: w, height: h, data } = img;
  const total = w * h;
  const compId = new Int32Array(total);
  const queue = new Int32Array(total);
  let bestId = 0;
  let bestCount = 0;
  let curId = 0;

  for (let i = 0; i < total; i++) {
    if (compId[i] !== 0 || data[i * 4 + 3] < threshold) continue;
    curId++;
    let head = 0;
    let tail = 0;
    compId[i] = curId;
    queue[tail++] = i;
    while (head < tail) {
      const idx = queue[head++];
      const x = idx % w;
      const y = (idx / w) | 0;
      if (x > 0) {
        const ni = idx - 1;
        if (compId[ni] === 0 && data[ni * 4 + 3] >= threshold) { compId[ni] = curId; queue[tail++] = ni; }
      }
      if (x + 1 < w) {
        const ni = idx + 1;
        if (compId[ni] === 0 && data[ni * 4 + 3] >= threshold) { compId[ni] = curId; queue[tail++] = ni; }
      }
      if (y > 0) {
        const ni = idx - w;
        if (compId[ni] === 0 && data[ni * 4 + 3] >= threshold) { compId[ni] = curId; queue[tail++] = ni; }
      }
      if (y + 1 < h) {
        const ni = idx + w;
        if (compId[ni] === 0 && data[ni * 4 + 3] >= threshold) { compId[ni] = curId; queue[tail++] = ni; }
      }
    }
    if (tail > bestCount) { bestCount = tail; bestId = curId; }
  }

  if (curId <= 1) return { img, discarded: 0 };
  const outData = new Uint8Array(total * 4);
  for (let i = 0; i < total; i++) {
    if (compId[i] !== bestId) continue;
    const p = i * 4;
    outData[p] = data[p];
    outData[p + 1] = data[p + 1];
    outData[p + 2] = data[p + 2];
    outData[p + 3] = data[p + 3];
  }
  return { img: { width: w, height: h, data: outData }, discarded: curId - 1 };
}

const manifest = { acts: {} };

for (const [actKey, defs] of Object.entries(ACT_DEFS)) {
  const actDir = path.join(RAW_ROOT, `act${actKey}`);
  const outDir = path.join(OUT_ROOT, `Act${actKey}`);
  if (!fs.existsSync(actDir)) continue;
  fs.mkdirSync(outDir, { recursive: true });

  const entries = [];
  for (const def of defs) {
    const srcPath = path.join(actDir, `${def.id}.png`);
    if (!fs.existsSync(srcPath)) {
      console.warn(`SKIP missing ${srcPath}`);
      continue;
    }
    const rawImg = readPng(srcPath);
    const { img, discarded } = keepLargestComponent(rawImg, 8);
    if (discarded > 0) console.log(`  cleaned ${discarded} stray island(s) from ${def.id}.png`);
    const info = analyzeAlpha(img, 8);
    if (!info) {
      console.warn(`SKIP empty alpha ${srcPath}`);
      continue;
    }
    const trimmed = crop(img, info.x0, info.y0, info.bw, info.bh);
    const outPath = path.join(outDir, `${def.id}.png`);
    writePng(outPath, trimmed.width, trimmed.height, trimmed.data);

    entries.push({
      id: def.id,
      title: def.title,
      texture: `res://Art/UI/Maps/Landmarks/Act${actKey}/${def.id}.png`,
      is_survey: def.is_survey,
      rect_uv: info.rect_uv,
      center_uv: info.center_uv,
      edges: info.edges,
    });
    console.log(
      `OK Act${actKey}/${def.id}.png: ${img.width}x${img.height} -> ${info.bw}x${info.bh} at (${info.x0},${info.y0}) center=(${info.center_uv[0]},${info.center_uv[1]}) edges=${JSON.stringify(info.edges)}`
    );
  }
  manifest.acts[actKey] = entries;
}

fs.mkdirSync(path.dirname(MANIFEST_PATH), { recursive: true });
fs.writeFileSync(MANIFEST_PATH, JSON.stringify(manifest, null, 2) + '\n', 'utf8');
console.log(`Wrote manifest: ${MANIFEST_PATH}`);
