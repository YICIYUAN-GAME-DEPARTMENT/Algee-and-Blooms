import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  TEST_PREVIEW_GRID,
  computeCanonicalMask,
  isFilled,
} from './blob47_layout.mjs';
import {
  createImage,
  readPng,
  writePng,
  crop,
  blitAlpha,
  resizeBoxArea,
  floodRemoveWhiteBg,
  decontaminateEdges,
  analyzeValueHierarchy,
  adjustLuminanceContrast,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const WAVE2_OUT = path.join(ROOT, 'tools/art/out/wave2');
const META_PATH = path.join(ROOT, 'tools/art/out/blob47_skeleton_meta.json');

const RAW_CARPET = path.join(WAVE2_OUT, 'raw_flower_leaf_carpet.png');
const RAW_COMPONENTS = path.join(WAVE2_OUT, 'raw_flower_components.png');
const FLOOR_ATLAS_PATH = path.join(ROOT, 'Art/Tiles/TILE_Grass_Blob47_01.png');
const BG_PATH = path.join(ROOT, 'Art/Backdrops/BG.png');

const CELL = 96;

function hashU32(a, b, c = 0) {
  let h = (a * 374761393 + b * 668265263 + c * 2147483647) | 0;
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return (h ^ (h >>> 16)) >>> 0;
}

function makeRng(seed) {
  let s = seed >>> 0 || 1;
  return () => {
    s = (Math.imul(1664525, s) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

function makeSeamlessCarpet96(rawCarpetPath) {
  const raw = readPng(rawCarpetPath);
  // Crop a crisp 768x768 region (instead of shrinking the whole 2048x2048 frame) so individual
  // hand-inked leaves stay ~14-18px wide at 96x96 resolution with razor-sharp charcoal veins!
  const patch = crop(raw, 220, 220, Math.min(768, raw.width - 220), Math.min(768, raw.height - 220));
  const w = patch.width;
  const h = patch.height;
  const halfW = w >> 1;
  const halfH = h >> 1;

  // Separable 2-pass periodic wrap (guaranteed 0 midline seam!)
  const wrapX = createImage(w, h, [0, 0, 0, 0]);
  const bandX = Math.round(halfW * 0.28);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const sx = (x + halfW) % w;
      const dEdge = Math.min(x, w - 1 - x);
      const t = Math.max(0, Math.min(1, dEdge / bandX));
      const smooth = t * t * (3 - 2 * t);
      const pA = (y * w + sx) * 4;
      const pB = (y * w + x) * 4;
      const dp = (y * w + x) * 4;
      wrapX.data[dp] = Math.round(patch.data[pA] * (1 - smooth) + patch.data[pB] * smooth);
      wrapX.data[dp + 1] = Math.round(patch.data[pA + 1] * (1 - smooth) + patch.data[pB + 1] * smooth);
      wrapX.data[dp + 2] = Math.round(patch.data[pA + 2] * (1 - smooth) + patch.data[pB + 2] * smooth);
      wrapX.data[dp + 3] = 255;
    }
  }

  const wrapXY = createImage(w, h, [0, 0, 0, 0]);
  const bandY = Math.round(halfH * 0.28);
  for (let y = 0; y < h; y++) {
    const sy = (y + halfH) % h;
    const dEdge = Math.min(y, h - 1 - y);
    const t = Math.max(0, Math.min(1, dEdge / bandY));
    const smooth = t * t * (3 - 2 * t);
    for (let x = 0; x < w; x++) {
      const pA = (sy * w + x) * 4;
      const pB = (y * w + x) * 4;
      const dp = (y * w + x) * 4;
      wrapXY.data[dp] = Math.round(wrapX.data[pA] * (1 - smooth) + wrapX.data[pB] * smooth);
      wrapXY.data[dp + 1] = Math.round(wrapX.data[pA + 1] * (1 - smooth) + wrapX.data[pB + 1] * smooth);
      wrapXY.data[dp + 2] = Math.round(wrapX.data[pA + 2] * (1 - smooth) + wrapX.data[pB + 2] * smooth);
      wrapXY.data[dp + 3] = 255;
    }
  }

  let carpet96 = resizeBoxArea(wrapXY, CELL, CELL);
  // Keep carpet muted & dark (~37% luminance) with crisp internal contrast so leaves stay readable
  carpet96 = adjustLuminanceContrast(carpet96, { targetMeanPct: 37.5, contrastScale: 1.06 });
  const qa = analyzeValueHierarchy(carpet96, 'obstacle');
  console.log('Seamless leaf carpet 96x96 QA:', { meanPct: qa.meanPct, stdPct: qa.stdPct });
  return carpet96;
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

function cleanComponentCell(cellImg, clearInteriorWhite = true) {
  const out = floodRemoveWhiteBg(cellImg, 238, 18);
  const { width: w, height: h, data } = out;

  if (clearInteriorWhite) {
    // Clear trapped pure-white paper pockets inside vine loops / crack loops without touching pale-pink petal centers
    for (let i = 0; i < w * h; i++) {
      const p = i * 4;
      if (data[p + 3] === 0) continue;
      const r = data[p], g = data[p + 1], b = data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const chroma = Math.max(r, g, b) - Math.min(r, g, b);
      if (lum >= 236 && chroma <= 12) {
        data[p + 3] = 0;
      }
    }
  }

  const decontam = decontaminateEdges(out, {
    inkRgb: [40, 48, 46],
    bgRgb: [255, 255, 255],
    alphaLow: 16,
    alphaHigh: 245,
    pullStrength: 0.84,
  });

  const b = getOpaqueBounds(decontam, 24);
  return crop(decontam, b.minX, b.minY, b.w, b.h);
}

function extractComponents() {
  const sheet = readPng(RAW_COMPONENTS);
  const cw = Math.floor(sheet.width / 3);
  const ch = Math.floor(sheet.height / 3);

  const cells = [];
  for (let r = 0; r < 3; r++) {
    for (let c = 0; c < 3; c++) {
      const rawCell = crop(sheet, c * cw, r * ch, cw, ch);
      cells.push(cleanComponentCell(rawCell, r >= 1));
    }
  }

  const fitSize = (img, maxSide) => {
    const scale = maxSide / Math.max(img.width, img.height);
    return resizeBoxArea(img, Math.max(4, Math.round(img.width * scale)), Math.max(4, Math.round(img.height * scale)));
  };

  return {
    blooms: [fitSize(cells[0], 32), fitSize(cells[1], 32), fitSize(cells[2], 32)],
    vineSprig: fitSize(cells[3], 64),
    budSprig: fitSize(cells[4], 54),
    leafFan: fitSize(cells[5], 32),
    sprouts: [fitSize(cells[6], 56), fitSize(cells[7], 56), fitSize(cells[8], 56)],
  };
}

function evalDoubleFrameSdf(mask, lx, ly, inset, rOut) {
  const hasTL = (mask & 1) !== 0;
  const hasN = (mask & 2) !== 0;
  const hasTR = (mask & 4) !== 0;
  const hasL = (mask & 8) !== 0;
  const hasR = (mask & 16) !== 0;
  const hasBL = (mask & 32) !== 0;
  const hasS = (mask & 64) !== 0;
  const hasBR = (mask & 128) !== 0;

  const bx0 = hasL ? -CELL : inset + rOut;
  const bx1 = hasR ? CELL * 2 : CELL - inset - rOut;
  const by0 = hasN ? -CELL : inset + rOut;
  const by1 = hasS ? CELL * 2 : CELL - inset - rOut;

  const qx = lx < bx0 ? bx0 - lx : lx > bx1 ? lx - bx1 : 0;
  const qy = ly < by0 ? by0 - ly : ly > by1 ? ly - by1 : 0;
  let sdf = Math.hypot(qx, qy) - rOut;

  if (hasN && hasL && !hasTL) sdf = Math.max(sdf, inset - Math.hypot(lx, ly));
  if (hasN && hasR && !hasTR) sdf = Math.max(sdf, inset - Math.hypot(CELL - lx, ly));
  if (hasS && hasL && !hasBL) sdf = Math.max(sdf, inset - Math.hypot(lx, CELL - ly));
  if (hasS && hasR && !hasBR) sdf = Math.max(sdf, inset - Math.hypot(CELL - lx, CELL - ly));

  return sdf;
}

function evalSdfNormal(mask, lx, ly, inset, rOut) {
  const eps = 0.75;
  const dx = evalDoubleFrameSdf(mask, lx + eps, ly, inset, rOut) - evalDoubleFrameSdf(mask, lx - eps, ly, inset, rOut);
  const dy = evalDoubleFrameSdf(mask, lx, ly + eps, inset, rOut) - evalDoubleFrameSdf(mask, lx, ly - eps, inset, rOut);
  const len = Math.hypot(dx, dy) || 1;
  return [dx / len, dy / len];
}

function stampRotated(dst, src, cx, cy, scale, angleRad, { flipH = false, alphaMul = 1.0, maskFn = null } = {}) {
  const halfDiag = Math.hypot(src.width, src.height) * 0.5 * scale + 2;
  const x0 = Math.max(0, Math.floor(cx - halfDiag));
  const x1 = Math.min(dst.width - 1, Math.ceil(cx + halfDiag));
  const y0 = Math.max(0, Math.floor(cy - halfDiag));
  const y1 = Math.min(dst.height - 1, Math.ceil(cy + halfDiag));

  const cosA = Math.cos(-angleRad);
  const sinA = Math.sin(-angleRad);
  const invS = 1 / scale;
  const shw = src.width * 0.5;
  const shh = src.height * 0.5;

  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      const mCov = maskFn ? maskFn(x, y) : 1.0;
      if (mCov <= 0.01) continue;

      const dx = (x + 0.5 - cx) * invS;
      const dy = (y + 0.5 - cy) * invS;
      let sx = dx * cosA - dy * sinA + shw;
      const sy = dx * sinA + dy * cosA + shh;
      if (flipH) sx = src.width - sx;

      if (sx < 0 || sx >= src.width - 1 || sy < 0 || sy >= src.height - 1) continue;

      const ix = Math.floor(sx);
      const iy = Math.floor(sy);
      const fx = sx - ix;
      const fy = sy - iy;

      const p00 = (iy * src.width + ix) * 4;
      const p10 = (iy * src.width + (ix + 1)) * 4;
      const p01 = ((iy + 1) * src.width + ix) * 4;
      const p11 = ((iy + 1) * src.width + (ix + 1)) * 4;

      const w00 = (1 - fx) * (1 - fy);
      const w10 = fx * (1 - fy);
      const w01 = (1 - fx) * fy;
      const w11 = fx * fy;

      const a00 = src.data[p00 + 3], a10 = src.data[p10 + 3], a01 = src.data[p01 + 3], a11 = src.data[p11 + 3];
      const waSum = w00 * a00 + w10 * a10 + w01 * a01 + w11 * a11;
      if (waSum <= 4) continue;

      const sr = (w00 * a00 * src.data[p00] + w10 * a10 * src.data[p10] + w01 * a01 * src.data[p01] + w11 * a11 * src.data[p11]) / waSum;
      const sg = (w00 * a00 * src.data[p00 + 1] + w10 * a10 * src.data[p10 + 1] + w01 * a01 * src.data[p01 + 1] + w11 * a11 * src.data[p11 + 1]) / waSum;
      const sb = (w00 * a00 * src.data[p00 + 2] + w10 * a10 * src.data[p10 + 2] + w01 * a01 * src.data[p01 + 2] + w11 * a11 * src.data[p11 + 2]) / waSum;

      const sa = (waSum / 255) * alphaMul * mCov;
      const dp = (y * dst.width + x) * 4;
      const da = dst.data[dp + 3] / 255;
      const outA = sa + da * (1 - sa);
      if (outA <= 1e-4) continue;

      dst.data[dp] = Math.round((sr * sa + dst.data[dp] * da * (1 - sa)) / outA);
      dst.data[dp + 1] = Math.round((sg * sa + dst.data[dp + 1] * da * (1 - sa)) / outA);
      dst.data[dp + 2] = Math.round((sb * sa + dst.data[dp + 2] * da * (1 - sa)) / outA);
      dst.data[dp + 3] = Math.round(Math.min(1, outA) * 255);
    }
  }
}

function drawCapsule(img, x0, y0, x1, y1, radius, rgb) {
  const minX = Math.max(0, Math.floor(Math.min(x0, x1) - radius - 2));
  const maxX = Math.min(img.width - 1, Math.ceil(Math.max(x0, x1) + radius + 2));
  const minY = Math.max(0, Math.floor(Math.min(y0, y1) - radius - 2));
  const maxY = Math.min(img.height - 1, Math.ceil(Math.max(y0, y1) + radius + 2));
  const vx = x1 - x0;
  const vy = y1 - y0;
  const len2 = vx * vx + vy * vy || 1;

  for (let y = minY; y <= maxY; y++) {
    for (let x = minX; x <= maxX; x++) {
      const t = Math.max(0, Math.min(1, ((x + 0.5 - x0) * vx + (y + 0.5 - y0) * vy) / len2));
      const px = x0 + t * vx;
      const py = y0 + t * vy;
      const d = Math.hypot(x + 0.5 - px, y + 0.5 - py);
      if (d > radius + 1.4) continue;
      const inkCov = Math.max(0, Math.min(1, radius + 1.1 - d));
      const isCore = d <= radius - 0.35;
      const cr = isCore ? rgb[0] : 40;
      const cg = isCore ? rgb[1] : 48;
      const cb = isCore ? rgb[2] : 46;
      const dp = (y * img.width + x) * 4;
      const da = img.data[dp + 3] / 255;
      const outA = inkCov + da * (1 - inkCov);
      if (outA <= 1e-4) continue;
      img.data[dp] = Math.round((cr * inkCov + img.data[dp] * da * (1 - inkCov)) / outA);
      img.data[dp + 1] = Math.round((cg * inkCov + img.data[dp + 1] * da * (1 - inkCov)) / outA);
      img.data[dp + 2] = Math.round((cb * inkCov + img.data[dp + 2] * da * (1 - inkCov)) / outA);
      img.data[dp + 3] = Math.round(Math.min(1, outA) * 255);
    }
  }
}

function safeInteriorBounds(mask, marginConn, marginOpen) {
  const hasN = (mask & 2) !== 0;
  const hasL = (mask & 8) !== 0;
  const hasR = (mask & 16) !== 0;
  const hasS = (mask & 64) !== 0;
  return {
    xMin: hasL ? marginConn : marginOpen,
    xMax: CELL - 1 - (hasR ? marginConn : marginOpen),
    yMin: hasN ? marginConn : marginOpen,
    yMax: CELL - 1 - (hasS ? marginConn : marginOpen),
  };
}

function buildRow2Tile(colInfo, carpet96, comps) {
  const { mask, col } = colInfo;
  const rng = makeRng(hashU32(col, mask, 2026));
  const tile = createImage(CELL, CELL, [0, 0, 0, 0]);
  const INSET = 11;
  const ROUT = 18;
  const clampSafe = (x, y) => (x >= 2 && x <= CELL - 3 && y >= 2 && y <= CELL - 3 ? 1.0 : 0.0);

  // 1. Blit seamless 96x96 leaf carpet inside 2.0 double-frame SDF with subtle ink edge
  for (let y = 0; y < CELL; y++) {
    for (let x = 0; x < CELL; x++) {
      const sdf = evalDoubleFrameSdf(mask, x + 0.5, y + 0.5, INSET, ROUT);
      if (sdf > 1.0) continue;
      const cov = Math.max(0, Math.min(1, 0.85 - sdf));
      if (cov <= 0.01) continue;

      const cp = (y * CELL + x) * 4;
      let r = carpet96.data[cp];
      let g = carpet96.data[cp + 1];
      let b = carpet96.data[cp + 2];

      if (sdf >= -2.1 && sdf <= 0.6) {
        const inkT = Math.max(0, 1 - Math.abs(sdf + 0.75) / 1.45) * 0.78;
        r = Math.round(r * (1 - inkT) + 40 * inkT);
        g = Math.round(g * (1 - inkT) + 48 * inkT);
        b = Math.round(b * (1 - inkT) + 46 * inkT);
      }

      const dp = (y * CELL + x) * 4;
      tile.data[dp] = r;
      tile.data[dp + 1] = g;
      tile.data[dp + 2] = b;
      tile.data[dp + 3] = Math.round(cov * 255);
    }
  }

  // 2. Grow lush pointed leaf fans OUTWARD along open SDF edges ON TOP of the rim
  //    breaking up any geometric rounded-box silhouette while clamping strictly within [2..93]!
  const placedFans = [];
  for (let sy = 8; sy <= CELL - 8; sy += 5) {
    for (let sx = 8; sx <= CELL - 8; sx += 5) {
      const sdf = evalDoubleFrameSdf(mask, sx, sy, INSET, ROUT);
      if (sdf < -2.6 || sdf > 2.0) continue;
      if (placedFans.some(([fx, fy]) => Math.hypot(fx - sx, fy - sy) < 13)) continue;
      const [nx, ny] = evalSdfNormal(mask, sx, sy, INSET, ROUT);
      const angle = Math.atan2(ny, nx) + Math.PI * 0.5 + (rng() - 0.5) * 0.45;
      const cx = sx + nx * 3.8;
      const cy = sy + ny * 3.8;
      const tipX = cx + nx * 11.0;
      const tipY = cy + ny * 11.0;
      if (tipX < 2 || tipX > CELL - 3 || tipY < 2 || tipY > CELL - 3) continue;
      const scale = 0.68 + rng() * 0.24;
      stampRotated(tile, comps.leafFan, cx, cy, scale, angle, {
        flipH: rng() > 0.5,
        maskFn: clampSafe,
      });
      placedFans.push([sx, sy]);
    }
  }

  // 3. Scatter 4-6 varied coral-pink small blooms (22-28px) strictly inside safe zone (0 half-cut flowers!)
  const bounds = safeInteriorBounds(mask, 14, 20);
  const placedFlowers = [];
  const wantFlowers = mask === 0 ? 3 : mask === 255 ? 6 : 5;
  for (let attempt = 0; attempt < 110 && placedFlowers.length < wantFlowers; attempt++) {
    const cx = bounds.xMin + rng() * Math.max(2, bounds.xMax - bounds.xMin);
    const cy = bounds.yMin + rng() * Math.max(2, bounds.yMax - bounds.yMin);
    const sdf = evalDoubleFrameSdf(mask, cx, cy, INSET, ROUT);
    if (sdf > -6.5) continue;
    if (placedFlowers.some(([fx, fy]) => Math.hypot(fx - cx, fy - cy) < 20)) continue;
    placedFlowers.push([cx, cy]);

    const idx = Math.floor(rng() * comps.blooms.length);
    const bloom = comps.blooms[idx];
    const targetPx = 22 + rng() * 6.5; // 22..28.5px -> supports 108px core.png hierarchy!
    const scale = targetPx / Math.max(bloom.width, bloom.height);
    const angle = (rng() - 0.5) * Math.PI * 1.4;
    stampRotated(tile, bloom, cx, cy, scale, angle, { flipH: rng() > 0.5 });
  }

  // 4. Tuck 1-2 coral buds inside remaining gaps
  let addedBuds = 0;
  for (let attempt = 0; attempt < 50 && addedBuds < 2; attempt++) {
    const cx = bounds.xMin + rng() * Math.max(2, bounds.xMax - bounds.xMin);
    const cy = bounds.yMin + rng() * Math.max(2, bounds.yMax - bounds.yMin);
    const sdf = evalDoubleFrameSdf(mask, cx, cy, INSET, ROUT);
    if (sdf > -5.5) continue;
    if (placedFlowers.some(([fx, fy]) => Math.hypot(fx - cx, fy - cy) < 15)) continue;
    placedFlowers.push([cx, cy]);
    const scale = 0.42 + rng() * 0.10;
    stampRotated(tile, comps.budSprig, cx, cy, scale, (rng() - 0.5) * Math.PI, { flipH: rng() > 0.5 });
    addedBuds++;
  }

  return tile;
}

function drawWavyVine(img, x0, y0, x1, y1, seed, rgb) {
  const steps = 10;
  const dx = x1 - x0;
  const dy = y1 - y0;
  const len = Math.hypot(dx, dy) || 1;
  const nx = -dy / len;
  const ny = dx / len;
  let px = x0;
  let py = y0;
  for (let i = 1; i <= steps; i++) {
    const t = i / steps;
    const env = Math.sin(Math.PI * t);
    const offset = Math.sin(t * Math.PI * 2 + seed) * 5.5 * env;
    const qx = x0 + dx * t + nx * offset;
    const qy = y0 + dy * t + ny * offset;
    drawCapsule(img, px, py, qx, qy, 1.5, rgb);
    px = qx;
    py = qy;
  }
}

function buildRow1Tile(colInfo, comps) {
  const { mask, col } = colInfo;
  const rng = makeRng(hashU32(col, mask, 1014));
  const tile = createImage(CELL, CELL, [0, 0, 0, 0]);
  const sdfGuard = (x, y) => {
    const s = evalDoubleFrameSdf(mask, x + 0.5, y + 0.5, 9, 18);
    return Math.max(0, Math.min(1, 0.5 - s * 0.5));
  };

  // Organic wavy tendrils reaching toward connected cardinal neighbors (zero geometric grid lines!)
  const vineRgb = [68, 104, 76];
  const hasN = (mask & 2) !== 0;
  const hasL = (mask & 8) !== 0;
  const hasR = (mask & 16) !== 0;
  const hasS = (mask & 64) !== 0;
  const cxHub = 48 + (rng() - 0.5) * 14;
  const cyHub = 48 + (rng() - 0.5) * 14;
  if (hasN) drawWavyVine(tile, 48, 0, cxHub, cyHub, col * 0.7, vineRgb);
  if (hasS) drawWavyVine(tile, 48, 95, cxHub, cyHub, col * 0.7 + 1.4, vineRgb);
  if (hasL) drawWavyVine(tile, 0, 48, cxHub, cyHub, col * 0.7 + 2.8, vineRgb);
  if (hasR) drawWavyVine(tile, 95, 48, cxHub, cyHub, col * 0.7 + 4.1, vineRgb);

  // Airy organic vine + bud sprigs layered cleanly (~32-46% target coverage)
  stampRotated(tile, comps.vineSprig, cxHub, cyHub, 0.98 + rng() * 0.18, (rng() - 0.5) * 1.4, {
    flipH: rng() > 0.5,
    maskFn: sdfGuard,
  });

  const cxBud = 48 + (rng() - 0.5) * 24;
  const cyBud = 48 + (rng() - 0.5) * 24;
  stampRotated(tile, comps.budSprig, cxBud, cyBud, 0.88 + rng() * 0.16, (rng() - 0.5) * 1.6, {
    flipH: rng() > 0.5,
    maskFn: sdfGuard,
  });

  // Additional organic leaf clusters along diagonal interior corners so connected clusters feel lush
  const ox = (hasL ? 28 : 54) + (hasR ? 14 : -4);
  const oy = (hasN ? 28 : 54) + (hasS ? 14 : -4);
  stampRotated(tile, comps.leafFan, ox, oy, 0.85 + rng() * 0.2, rng() * Math.PI * 2, {
    flipH: rng() > 0.5,
    maskFn: sdfGuard,
  });

  return tile;
}

function buildRow0Tile(colInfo, comps) {
  const { mask, col } = colInfo;
  const rng = makeRng(hashU32(col, mask, 505));
  const tile = createImage(CELL, CELL, [0, 0, 0, 0]);
  const sdfGuard = (x, y) => {
    const s = evalDoubleFrameSdf(mask, x + 0.5, y + 0.5, 13, 20);
    return Math.max(0, Math.min(1, 0.5 - s * 0.5));
  };

  // Subtle range crack + tiny emerging sprout cluster (~10-16% unobtrusive cue)
  const idxA = Math.floor(rng() * comps.sprouts.length);
  const cx = 48 + (rng() - 0.5) * 14;
  const cy = 48 + (rng() - 0.5) * 14;
  stampRotated(tile, comps.sprouts[idxA], cx, cy, 0.96 + rng() * 0.14, (rng() - 0.5) * 0.9, {
    flipH: rng() > 0.5,
    alphaMul: 0.88,
    maskFn: sdfGuard,
  });

  return tile;
}

function measureTileCoveragePct(atlas, rowIdx, colCount) {
  let opaque = 0;
  const total = colCount * CELL * CELL;
  const y0 = rowIdx * CELL;
  for (let y = 0; y < CELL; y++) {
    for (let x = 0; x < colCount * CELL; x++) {
      if (atlas.data[((y0 + y) * atlas.width + x) * 4 + 3] >= 32) opaque++;
    }
  }
  return (opaque / total) * 100;
}

function build3StagePreview(flowerAtlas, meta) {
  const cols = TEST_PREVIEW_GRID[0].length;
  const rows = TEST_PREVIEW_GRID.length;
  const w = cols * CELL;
  const h = rows * CELL;
  const panelPad = 16;
  const pw = w * 3 + panelPad * 4;
  const ph = h + panelPad * 2;
  const preview = createImage(pw, ph, [34, 42, 38, 255]);

  // Background + recessed floor base reused on all 3 stage panels
  const baseBoard = fs.existsSync(BG_PATH)
    ? resizeBoxArea(readPng(BG_PATH), w, h)
    : createImage(w, h, [42, 52, 42, 255]);
  const floorAtlas = readPng(FLOOR_ATLAS_PATH);
  const maskToCol = new Map();
  for (let c = 0; c < meta.columns.length; c++) {
    const m = meta.columns[c].mask;
    if (!maskToCol.has(m)) maskToCol.set(m, []);
    maskToCol.get(m).push(c);
  }
  for (let y = 0; y < rows; y++) {
    for (let x = 0; x < cols; x++) {
      if (!isFilled(TEST_PREVIEW_GRID, x, y)) continue;
      const m = computeCanonicalMask(TEST_PREVIEW_GRID, x, y);
      const vars = maskToCol.get(m);
      const col = vars[(x * 7 + y * 13) % vars.length];
      blitAlpha(baseBoard, crop(floorAtlas, col * CELL, 0, CELL, CELL), x * CELL, y * CELL);
    }
  }

  // Sample mech sub-island carved inside the floor island so all neighbor shapes show cleanly
  const MECH_DEMO = [
    '..........',
    '..###.....',
    '..##......',
    '.......##.',
    '..#...###.',
    '.......#..',
    '..........',
    '..........',
  ];

  for (let rowIdx = 0; rowIdx < 3; rowIdx++) {
    const ox = panelPad + rowIdx * (w + panelPad);
    blitAlpha(preview, baseBoard, ox, panelPad);
    for (let y = 0; y < rows; y++) {
      for (let x = 0; x < cols; x++) {
        if (!isFilled(MECH_DEMO, x, y)) continue;
        const m = computeCanonicalMask(MECH_DEMO, x, y);
        const vars = maskToCol.get(m);
        const col = vars[(x * 11 + y * 5) % vars.length];
        const tile = crop(flowerAtlas, col * CELL, rowIdx * CELL, CELL, CELL);
        blitAlpha(preview, tile, ox + x * CELL, panelPad + y * CELL);
      }
    }
  }

  writePng(path.join(WAVE2_OUT, 'flower_3stage_preview.png'), preview.width, preview.height, preview.data);
}

function main() {
  fs.mkdirSync(WAVE2_OUT, { recursive: true });
  const meta = JSON.parse(fs.readFileSync(META_PATH, 'utf8'));
  const carpet96 = makeSeamlessCarpet96(RAW_CARPET);
  const comps = extractComponents();

  const atlas = createImage(meta.totalColumns * CELL, CELL * 3, [0, 0, 0, 0]);
  for (const colInfo of meta.columns) {
    const t0 = buildRow0Tile(colInfo, comps);
    const t1 = buildRow1Tile(colInfo, comps);
    const t2 = buildRow2Tile(colInfo, carpet96, comps);
    blitAlpha(atlas, t0, colInfo.col * CELL, 0 * CELL);
    blitAlpha(atlas, t1, colInfo.col * CELL, 1 * CELL);
    blitAlpha(atlas, t2, colInfo.col * CELL, 2 * CELL);
  }

  const cov0 = measureTileCoveragePct(atlas, 0, meta.totalColumns);
  const cov1 = measureTileCoveragePct(atlas, 1, meta.totalColumns);
  const cov2 = measureTileCoveragePct(atlas, 2, meta.totalColumns);
  console.log(
    `Wave 2 3-Stage Coverage: row0=${cov0.toFixed(1)}% | row1=${cov1.toFixed(1)}% | row2=${cov2.toFixed(1)}%`
  );

  const outPngPath = path.join(ROOT, 'Art/Tiles/TILE_Flower_Blob47_Animated_01.png');
  writePng(outPngPath, atlas.width, atlas.height, atlas.data);

  // Temporary .masks.json for GenBlob47MechWall.gd (deleted right after TerrainMech.tres rebuild)
  const maskList = meta.columns.map((c) => c.mask);
  fs.writeFileSync(`${outPngPath}.masks.json`, JSON.stringify({ col_masks: maskList }), 'utf8');

  build3StagePreview(atlas, meta);
  console.log(`Wrote ${atlas.width}x${atlas.height} -> ${outPngPath}`);
}

main();
