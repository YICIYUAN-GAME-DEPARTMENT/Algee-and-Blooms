import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createImage,
  readPng,
  writePng,
  crop,
  blitAlpha,
  resizeBoxArea,
  decontaminateEdges,
  analyzeValueHierarchy,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const STEPC_OUT = path.join(ROOT, 'tools/art/out/stepc');
const ANCHOR_PNG = path.join(STEPC_OUT, '_sheet02_anchor.png');
const OUT_RAW_GOAL = path.join(STEPC_OUT, 'raw_goal_whole.png');
const OUT_ROI = path.join(STEPC_OUT, 'goal_whole_roi.png');
const OUT_PREVIEW = path.join(STEPC_OUT, 'goal_whole_preview.png');

function keepLargestComponent(img, alphaMin = 24) {
  const { width: w, height: h, data } = img;
  const vis = new Uint8Array(w * h);
  const q = new Int32Array(w * h);
  let best = [];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = y * w + x;
      if (vis[idx] || data[idx * 4 + 3] < alphaMin) continue;
      let head = 0;
      let tail = 0;
      vis[idx] = 1;
      q[tail++] = idx;
      const comp = [];
      while (head < tail) {
        const ci = q[head++];
        comp.push(ci);
        const cx = ci % w;
        const cy = (ci / w) | 0;
        for (const [nx, ny] of [[cx - 1, cy], [cx + 1, cy], [cx, cy - 1], [cx, cy + 1]]) {
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          const ni = ny * w + nx;
          if (!vis[ni] && data[ni * 4 + 3] >= alphaMin) {
            vis[ni] = 1;
            q[tail++] = ni;
          }
        }
      }
      if (comp.length > best.length) best = comp;
    }
  }
  const out = createImage(w, h, [0, 0, 0, 0]);
  for (const idx of best) {
    const p = idx * 4;
    out.data[p] = data[p];
    out.data[p + 1] = data[p + 1];
    out.data[p + 2] = data[p + 2];
    out.data[p + 3] = data[p + 3];
  }
  return out;
}

function fillCheckerAndSolidSamples(extracted) {
  const fitW = 140;
  const fitH = 180;
  const pad = 16;
  const cols = 3;
  const pw = cols * fitW + (cols + 1) * pad;
  const ph = fitH + pad * 2;
  const canvas = createImage(pw, ph, [34, 40, 38, 255]);

  const bgs = [
    null,
    [201, 188, 155, 255],
    [106, 129, 82, 255],
  ];

  let minX = extracted.width, minY = extracted.height, maxX = -1, maxY = -1;
  for (let y = 0; y < extracted.height; y++) {
    for (let x = 0; x < extracted.width; x++) {
      if (extracted.data[(y * extracted.width + x) * 4 + 3] >= 24) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  const tight = crop(extracted, minX, minY, maxX - minX + 1, maxY - minY + 1);
  const scale = Math.min((fitW - 14) / tight.width, (fitH - 14) / tight.height);
  const sw = Math.max(1, Math.round(tight.width * scale));
  const sh = Math.max(1, Math.round(tight.height * scale));
  const scaled = resizeBoxArea(tight, sw, sh);

  for (let i = 0; i < cols; i++) {
    const ox = pad + i * (fitW + pad);
    const oy = pad;
    for (let y = 0; y < fitH; y++) {
      for (let x = 0; x < fitW; x++) {
        const p = ((oy + y) * pw + (ox + x)) * 4;
        if (bgs[i] === null) {
          const chk = ((x >> 3) + (y >> 3)) & 1;
          const v = chk ? 54 : 40;
          canvas.data[p] = v;
          canvas.data[p + 1] = v + 6;
          canvas.data[p + 2] = v + 4;
          canvas.data[p + 3] = 255;
        } else {
          canvas.data[p] = bgs[i][0];
          canvas.data[p + 1] = bgs[i][1];
          canvas.data[p + 2] = bgs[i][2];
          canvas.data[p + 3] = 255;
        }
      }
    }
    const dx = ox + Math.round((fitW - sw) * 0.5);
    const dy = oy + fitH - 6 - sh;
    blitAlpha(canvas, scaled, dx, dy);
  }
  return canvas;
}

function main() {
  if (!fs.existsSync(ANCHOR_PNG)) {
    throw new Error(`Missing anchor PNG: ${ANCHOR_PNG}`);
  }
  const anchor = readPng(ANCHOR_PNG);

  const roi = crop(anchor, 65, 70, 275, 316);
  writePng(OUT_ROI, roi.width, roi.height, roi.data);

  const w = roi.width;
  const h = roi.height;
  const total = w * h;
  const out = createImage(w, h, [0, 0, 0, 255]);
  out.data.set(roi.data);

  const bg = new Uint8Array(total);
  const visited = new Uint8Array(total);
  const q = new Int32Array(total);

  const LOWER_Y = 235;

  function isInkOrCoreBarrier(r, g, b) {
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    // Dark ink silhouette (#28302E or deep teal/slate outline)
    if (lum <= 155) return true;
    // Orange/vermilion/yellow stamens & warm outlines
    if (r - b >= 38 && r >= 150) return true;
    // Rich cyan petal core (saturated petal body inside outline)
    if ((b - r >= 68 || g - r >= 58) && r <= 165) return true;
    return false;
  }

  function isExteriorBg(x, y) {
    const p = (y * w + x) * 4;
    const r = roi.data[p];
    const g = roi.data[p + 1];
    const b = roi.data[p + 2];
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const maxC = Math.max(r, g, b);
    const minC = Math.min(r, g, b);
    const chroma = maxC - minC;

    if (isInkOrCoreBarrier(r, g, b)) return false;

    // Cream parchment
    if (lum > 184 && chroma < 40) return true;
    // Pale cyan outer glow haze outside dark petal/stamen outlines (upper zone)
    if (y < LOWER_Y && lum > 176 && r >= 145 && (b - r) < 68) return true;
    // Lower cast shadow / light stone floor around basal leaves
    if (y >= LOWER_Y && lum > 125 && chroma < 24 && Math.abs(g - r) < 16 && Math.abs(b - r) < 18) return true;
    return false;
  }

  let head = 0;
  let tail = 0;
  for (let x = 0; x < w; x++) {
    for (const y of [0, h - 1]) {
      const idx = y * w + x;
      if (!visited[idx] && isExteriorBg(x, y)) {
        visited[idx] = 1;
        bg[idx] = 1;
        q[tail++] = idx;
      }
    }
  }
  for (let y = 0; y < h; y++) {
    for (const x of [0, w - 1]) {
      const idx = y * w + x;
      if (!visited[idx] && isExteriorBg(x, y)) {
        visited[idx] = 1;
        bg[idx] = 1;
        q[tail++] = idx;
      }
    }
  }

  while (head < tail) {
    const ci = q[head++];
    const cx = ci % w;
    const cy = (ci / w) | 0;
    for (const [nx, ny] of [[cx - 1, cy], [cx + 1, cy], [cx, cy - 1], [cx, cy + 1]]) {
      if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
      const ni = ny * w + nx;
      if (visited[ni]) continue;
      if (isExteriorBg(nx, ny)) {
        visited[ni] = 1;
        bg[ni] = 1;
        q[tail++] = ni;
      }
    }
  }

  // Pass 2: Trapped parchment/ground pockets inside stem/leaf gaps (y >= 152)
  head = 0;
  tail = 0;
  function isTrappedPaper(x, y) {
    if (y < 152) return false;
    const p = (y * w + x) * 4;
    const r = roi.data[p];
    const g = roi.data[p + 1];
    const b = roi.data[p + 2];
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const chroma = Math.max(r, g, b) - Math.min(r, g, b);
    if (lum > 202 && chroma < 28) return true;
    if (y >= LOWER_Y && lum > 135 && chroma < 18) return true;
    return false;
  }

  for (let y = 152; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = y * w + x;
      if (bg[idx] || visited[idx]) continue;
      const p = idx * 4;
      const r = roi.data[p], g = roi.data[p + 1], b = roi.data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const neutral = Math.max(Math.abs(r - g), Math.abs(g - b), Math.abs(r - b)) < 16;
      if ((y >= LOWER_Y && lum > 142 && neutral) || (lum > 212 && neutral)) {
        visited[idx] = 1;
        bg[idx] = 1;
        q[tail++] = idx;
      }
    }
  }
  while (head < tail) {
    const ci = q[head++];
    const cx = ci % w;
    const cy = (ci / w) | 0;
    for (const [nx, ny] of [[cx - 1, cy], [cx + 1, cy], [cx, cy - 1], [cx, cy + 1]]) {
      if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
      const ni = ny * w + nx;
      if (bg[ni]) continue;
      if (isTrappedPaper(nx, ny)) {
        bg[ni] = 1;
        q[tail++] = ni;
      }
    }
  }

  // Pass 3: Concrete crack & dirt pruning in lower basal zone (y >= LOWER_Y)
  // Protect teal/green botanical core + tight 3px Euclidean ink outline halo,
  // and drop any non-greenish grey/brown dirt crumbs inside gaps (y >= 254).
  const plantCore = new Uint8Array(total);
  for (let y = LOWER_Y - 10; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = y * w + x;
      if (bg[idx]) continue;
      const p = idx * 4;
      const r = roi.data[p], g = roi.data[p + 1], b = roi.data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      if ((g - r >= 7 || b - r >= 8) && lum >= 36 && lum <= 190) {
        plantCore[idx] = 1;
      }
    }
  }

  const DILATE_R = 3;
  const DILATE_R2 = 8; // ~2.83px radius: hugs crisp 2-3px charcoal leaf ink without keeping stray crack crumbs
  const protectedLower = new Uint8Array(total);
  for (let y = LOWER_Y; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = y * w + x;
      const p = idx * 4;
      const r = roi.data[p], g = roi.data[p + 1], b = roi.data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const chroma = Math.max(r, g, b) - Math.min(r, g, b);
      // Drop grey/brownish concrete crack fill or stone pebbles near the base (not dark ink and not green leaf)
      if (y >= 254 && lum > 82 && chroma < 14 && (g - r) < 6) {
        continue;
      }

      let keep = false;
      for (let dy = -DILATE_R; dy <= DILATE_R && !keep; dy++) {
        const sy = y + dy;
        if (sy < 0 || sy >= h) continue;
        for (let dx = -DILATE_R; dx <= DILATE_R; dx++) {
          if (dx * dx + dy * dy > DILATE_R2) continue;
          const sx = x + dx;
          if (sx < 0 || sx >= w) continue;
          if (plantCore[sy * w + sx]) {
            keep = true;
            break;
          }
        }
      }
      if (keep) protectedLower[idx] = 1;
    }
  }

  for (let y = LOWER_Y; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = y * w + x;
      if (!protectedLower[idx]) {
        bg[idx] = 1;
      }
    }
  }

  // Pass 4: Snip thin 1px concrete-crack whiskers protruding off basal leaf outlines (y >= 265)
  for (let pass = 0; pass < 3; pass++) {
    const toDrop = [];
    for (let y = 265; y < h - 1; y++) {
      for (let x = 1; x < w - 1; x++) {
        const idx = y * w + x;
        if (bg[idx]) continue;
        const p = idx * 4;
        const r = roi.data[p], g = roi.data[p + 1], b = roi.data[p + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        // Leave solid green/teal interior intact; inspect dark/grey outline pixels only
        if ((g - r) >= 8 && lum > 65) continue;
        let fgCount = 0;
        let greenCount = 0;
        for (let dy = -1; dy <= 1; dy++) {
          for (let dx = -1; dx <= 1; dx++) {
            if (dx === 0 && dy === 0) continue;
            const ni = (y + dy) * w + (x + dx);
            if (!bg[ni]) {
              fgCount++;
              const np = ni * 4;
              if (roi.data[np + 1] - roi.data[np] >= 8) greenCount++;
            }
          }
        }
        if (fgCount <= 3 || (greenCount === 0 && fgCount <= 4)) {
          toDrop.push(idx);
        }
      }
    }
    if (toDrop.length === 0) break;
    for (const idx of toDrop) bg[idx] = 1;
  }

  // Apply bg mask with gentle 1px edge alpha taper
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = y * w + x;
      const p = idx * 4;
      if (bg[idx]) {
        out.data[p] = 0;
        out.data[p + 1] = 0;
        out.data[p + 2] = 0;
        out.data[p + 3] = 0;
        continue;
      }
      let bgNeighbors = 0;
      for (const [nx, ny] of [[x - 1, y], [x + 1, y], [x, y - 1], [x, y + 1]]) {
        if (nx < 0 || ny < 0 || nx >= w || ny >= h || bg[ny * w + nx]) bgNeighbors++;
      }
      if (bgNeighbors > 0) {
        const lum = 0.2126 * out.data[p] + 0.7152 * out.data[p + 1] + 0.0722 * out.data[p + 2];
        const chroma = Math.max(out.data[p], out.data[p + 1], out.data[p + 2]) -
          Math.min(out.data[p], out.data[p + 1], out.data[p + 2]);
        if (lum > 165 && chroma < 34) {
          out.data[p + 3] = Math.round(Math.max(0, 255 - (lum - 135) * 2.4));
        } else {
          out.data[p + 3] = bgNeighbors >= 2 ? 196 : 234;
        }
      }
    }
  }

  const single = keepLargestComponent(out, 24);
  const decontam = decontaminateEdges(single, {
    inkRgb: [40, 48, 46],
    bgRgb: [238, 232, 220],
    alphaLow: 16,
    alphaHigh: 245,
    pullStrength: 0.82,
  });

  writePng(OUT_RAW_GOAL, decontam.width, decontam.height, decontam.data);
  const qa = analyzeValueHierarchy(decontam, 'entity');
  console.log('Extracted raw_goal_whole QA:', qa);

  const preview = fillCheckerAndSolidSamples(decontam);
  writePng(OUT_PREVIEW, preview.width, preview.height, preview.data);
}

main();
