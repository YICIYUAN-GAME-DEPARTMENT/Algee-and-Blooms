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
const IN_DIR = path.join(ROOT, 'tools/art/out/wave4');
const OUT_DIR = path.join(ROOT, 'Art/UI/Parts');

function isWhitePixel(data, p, thresh = 240, maxChroma = 16) {
  const r = data[p], g = data[p + 1], b = data[p + 2];
  return Math.min(r, g, b) >= thresh && (Math.max(r, g, b) - Math.min(r, g, b)) <= maxChroma;
}

function getAlphaBounds(img, threshold = 16) {
  let minX = img.width, minY = img.height, maxX = -1, maxY = -1;
  for (let y = 0; y < img.height; y++) {
    for (let x = 0; x < img.width; x++) {
      if (img.data[(y * img.width + x) * 4 + 3] >= threshold) {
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

/**
 * Find N split lines (length N-1) along X or Y by finding the widest pure-white gap
 * near each expected divider position.
 */
function findGridSplits(img, divisions, axis) {
  const len = axis === 'x' ? img.width : img.height;
  const cross = axis === 'x' ? img.height : img.width;
  const occupied = new Uint8Array(len);

  for (let i = 0; i < len; i++) {
    let nonWhite = 0;
    for (let j = 0; j < cross; j += 2) {
      const x = axis === 'x' ? i : j;
      const y = axis === 'x' ? j : i;
      if (!isWhitePixel(img.data, (y * img.width + x) * 4, 236, 18)) {
        nonWhite++;
      }
    }
    if (nonWhite > 2) occupied[i] = 1;
  }

  const splits = [0];
  for (let d = 1; d < divisions; d++) {
    const expected = Math.round((len * d) / divisions);
    const searchLo = Math.max(10, expected - Math.round(len * 0.14));
    const searchHi = Math.min(len - 10, expected + Math.round(len * 0.14));
    let bestPos = expected;
    let bestRun = -1;
    let curStart = -1;
    for (let i = searchLo; i <= searchHi; i++) {
      if (!occupied[i]) {
        if (curStart < 0) curStart = i;
      } else if (curStart >= 0) {
        const run = i - curStart;
        if (run > bestRun) {
          bestRun = run;
          bestPos = Math.round((curStart + i) * 0.5);
        }
        curStart = -1;
      }
    }
    if (curStart >= 0) {
      const run = searchHi - curStart + 1;
      if (run > bestRun) {
        bestRun = run;
        bestPos = Math.round((curStart + searchHi) * 0.5);
      }
    }
    splits.push(bestPos);
  }
  splits.push(len);
  return splits;
}

function featherOuterEdge(img, lumMin = 212, lumMax = 242, maxChroma = 18) {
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

function clearInteriorNeutralWhite(img, lumThresh = 236, maxChroma = 14) {
  for (let i = 0; i < img.width * img.height; i++) {
    const p = i * 4;
    if (img.data[p + 3] === 0) continue;
    const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const chroma = Math.max(r, g, b) - Math.min(r, g, b);
    if (lum >= lumThresh && chroma <= maxChroma) {
      img.data[p + 3] = 0;
    }
  }
}

/**
 * Key a translucent cyan rubber ink stamp: white background -> alpha 0,
 * cyan ink -> strong crisp alpha proportional to saturation/darkness from white.
 */
function keyTranslucentCyanStamp(src) {
  const out = createImage(src.width, src.height, [0, 0, 0, 0]);
  for (let i = 0; i < src.width * src.height; i++) {
    const p = i * 4;
    const r = src.data[p], g = src.data[p + 1], b = src.data[p + 2];
    // Distance from pure white (255,255,255)
    const distW = Math.hypot(255 - r, 255 - g, 255 - b);
    if (distW < 18) {
      out.data[p + 3] = 0;
    } else {
      // Map ink saturation smoothly to alpha and de-whiten RGB toward pure cyan ink
      const aNorm = Math.min(1.0, (distW - 18) / 135);
      const a = Math.round(Math.pow(aNorm, 0.85) * 235);
      const inv = Math.max(0.28, aNorm);
      out.data[p] = Math.round(Math.max(0, Math.min(255, 255 - (255 - r) / inv)));
      out.data[p + 1] = Math.round(Math.max(0, Math.min(255, 255 - (255 - g) / inv)));
      out.data[p + 2] = Math.round(Math.max(0, Math.min(255, 255 - (255 - b) / inv)));
      out.data[p + 3] = a;
    }
  }
  return out;
}

function keyStandardPart(rawCell, { clearInnerWhite = false, whiteThresh = 232, padChroma = 20, pullInk = 0.82 } = {}) {
  const keyed = floodRemoveWhiteBg(rawCell, whiteThresh, padChroma);
  featherOuterEdge(keyed, 212, 244, 18);
  if (clearInnerWhite) {
    clearInteriorNeutralWhite(keyed, 234, 14);
    featherOuterEdge(keyed, 214, 242, 16);
  }
  return decontaminateEdges(keyed, {
    inkRgb: [40, 48, 46],
    bgRgb: [255, 255, 255],
    alphaLow: 14,
    alphaHigh: 245,
    pullStrength: pullInk,
  });
}

function trimAndFit(img, outW, outH, padPx = 2) {
  const b = getAlphaBounds(img, 18);
  const trimmed = crop(img, b.minX, b.minY, b.w, b.h);
  const targetW = outW - padPx * 2;
  const targetH = outH - padPx * 2;
  const resized = resizeBoxArea(trimmed, targetW, targetH);
  const out = createImage(outW, outH, [0, 0, 0, 0]);
  blitAlpha(out, resized, padPx, padPx);
  return out;
}

function trimAndFitKeepAspect(img, maxW, maxH, padPx = 4) {
  const b = getAlphaBounds(img, 18);
  const trimmed = crop(img, b.minX, b.minY, b.w, b.h);
  const scale = Math.min((maxW - padPx * 2) / trimmed.width, (maxH - padPx * 2) / trimmed.height);
  const rw = Math.max(8, Math.round(trimmed.width * scale));
  const rh = Math.max(8, Math.round(trimmed.height * scale));
  const resized = resizeBoxArea(trimmed, rw, rh);
  const out = createImage(rw + padPx * 2, rh + padPx * 2, [0, 0, 0, 0]);
  blitAlpha(out, resized, padPx, padPx);
  return out;
}

function drawSolidRect(img, x, y, w, h, rgba) {
  for (let py = Math.max(0, y); py < Math.min(img.height, y + h); py++) {
    for (let px = Math.max(0, x); px < Math.min(img.width, x + w); px++) {
      const p = (py * img.width + px) * 4;
      img.data[p] = rgba[0];
      img.data[p + 1] = rgba[1];
      img.data[p + 2] = rgba[2];
      img.data[p + 3] = rgba[3];
    }
  }
}

function draw9SliceTest(dst, src, dx, dy, dw, dh, margin) {
  const sw = src.width, sh = src.height;
  const m = margin;
  const cx = [0, m, sw - m, sw];
  const cy = [0, m, sh - m, sh];
  const tx = [dx, dx + m, dx + dw - m, dx + dw];
  const ty = [dy, dy + m, dy + dh - m, dy + dh];
  for (let ry = 0; ry < 3; ry++) {
    for (let rx = 0; rx < 3; rx++) {
      const patch = crop(src, cx[rx], cy[ry], cx[rx + 1] - cx[rx], cy[ry + 1] - cy[ry]);
      const tw = Math.max(1, tx[rx + 1] - tx[rx]);
      const th = Math.max(1, ty[ry + 1] - ty[ry]);
      const scaled = (patch.width === tw && patch.height === th) ? patch : resizeBoxArea(patch, tw, th);
      blitAlpha(dst, scaled, tx[rx], ty[ry]);
    }
  }
}

function sanitize9SliceCenter(img, { mL, mT, mR, mB, fillRgb, blendPx = 3 }) {
  const w = img.width, h = img.height;
  const x0 = mL, y0 = mT, x1 = w - mR - 1, y1 = h - mB - 1;
  // Blend inward from the cut boundary over blendPx inside the outer band
  // so the exact stretchable box [mL .. w-mR-1] x [mT .. h-mB-1] is 100% uniform.
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const p = (y * w + x) * 4;
      if (x >= x0 && x <= x1 && y >= y0 && y <= y1) {
        img.data[p] = fillRgb[0];
        img.data[p + 1] = fillRgb[1];
        img.data[p + 2] = fillRgb[2];
        img.data[p + 3] = 255;
      } else if (blendPx > 0 && img.data[p + 3] >= 240) {
        const dx = x < x0 ? x0 - x : (x > x1 ? x - x1 : 0);
        const dy = y < y0 ? y0 - y : (y > y1 ? y - y1 : 0);
        const dist = Math.hypot(dx, dy);
        if (dist <= blendPx) {
          // Only soften subtle paper/watercolor blotches near the cut line,
          // never erase dark ink lines or rivets.
          const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
          const colorDist = Math.hypot(r - fillRgb[0], g - fillRgb[1], b - fillRgb[2]);
          if (colorDist < 42) {
            const t = Math.max(0, Math.min(1, (blendPx - dist + 1) / (blendPx + 1)));
            img.data[p] = Math.round(r * (1 - t) + fillRgb[0] * t);
            img.data[p + 1] = Math.round(g * (1 - t) + fillRgb[1] * t);
            img.data[p + 2] = Math.round(b * (1 - t) + fillRgb[2] * t);
          }
        }
      }
    }
  }
  // Verify exact interior RGB variance == 0
  let maxDelta = 0;
  let minR = 255, maxR = 0, minG = 255, maxG = 0, minB = 255, maxB = 0;
  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      const p = (y * w + x) * 4;
      const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
      if (r < minR) minR = r; if (r > maxR) maxR = r;
      if (g < minG) minG = g; if (g > maxG) maxG = g;
      if (b < minB) minB = b; if (b > maxB) maxB = b;
      const d = Math.max(Math.abs(r - fillRgb[0]), Math.abs(g - fillRgb[1]), Math.abs(b - fillRgb[2]));
      if (d > maxDelta) maxDelta = d;
    }
  }
  return { maxDelta, minRgb: [minR, minG, minB], maxRgb: [maxR, maxG, maxB], box: [x0, y0, x1 - x0 + 1, y1 - y0 + 1] };
}

function buildClean9Slice(rawCell, { outSize, padPx = 2, mL, mT, mR, mB, fillRgb }) {
  const clean = keyStandardPart(rawCell, { whiteThresh: 234, padChroma: 18, pullInk: 0.88 });
  const b = getAlphaBounds(clean, 18);
  const trimmed = crop(clean, b.minX, b.minY, b.w, b.h);
  // Scale proportionally by height so outer stroke thickness matches on all 4 sides
  const targetH = outSize - padPx * 2;
  const scale = targetH / trimmed.height;
  const scaledW = Math.max(outSize - padPx * 2, Math.round(trimmed.width * scale));
  const scaled = resizeBoxArea(trimmed, scaledW, targetH);

  // Place proportionally scaled edges into exact outSize x outSize canvas without horizontal squashing
  const out = createImage(outSize, outSize, [0, 0, 0, 0]);
  const cL = mL - padPx;
  const cR = mR - padPx;
  const cT = mT - padPx;
  const cB = mB - padPx;
  const midDstW = outSize - mL - mR;
  const midDstH = outSize - mT - mB;
  const midSrcW = scaledW - cL - cR;
  const midSrcH = targetH - cT - cB;

  const blitRegion = (sx, sy, sw, sh, dx, dy, dw, dh) => {
    const patch = crop(scaled, sx, sy, sw, sh);
    const rs = (patch.width === dw && patch.height === dh) ? patch : resizeBoxArea(patch, dw, dh);
    blitAlpha(out, rs, dx, dy);
  };

  // 4 corners (1:1 aspect ratio, zero squashing)
  blitRegion(0, 0, cL, cT, padPx, padPx, cL, cT);
  blitRegion(scaledW - cR, 0, cR, cT, outSize - mR, padPx, cR, cT);
  blitRegion(0, targetH - cB, cL, cB, padPx, outSize - mB, cL, cB);
  blitRegion(scaledW - cR, targetH - cB, cR, cB, outSize - mR, outSize - mB, cR, cB);
  // 4 edge strips
  blitRegion(cL, 0, midSrcW, cT, mL, padPx, midDstW, cT);
  blitRegion(cL, targetH - cB, midSrcW, cB, mL, outSize - mB, midDstW, cB);
  blitRegion(0, cT, cL, midSrcH, padPx, mT, cL, midDstH);
  blitRegion(scaledW - cR, cT, cR, midSrcH, outSize - mR, mT, cR, midDstH);

  // Fill & sanitize stretchable center strictly to 100% uniform flat color
  const stats = sanitize9SliceCenter(out, { mL, mT, mR, mB, fillRgb, blendPx: 3 });
  return { img: out, stats };
}

function draw9SliceTestAsym(dst, src, dx, dy, dw, dh, { mL, mT, mR, mB }) {
  const sw = src.width, sh = src.height;
  const cx = [0, mL, sw - mR, sw];
  const cy = [0, mT, sh - mB, sh];
  const tx = [dx, dx + mL, dx + dw - mR, dx + dw];
  const ty = [dy, dy + mT, dy + dh - mB, dy + dh];
  for (let ry = 0; ry < 3; ry++) {
    for (let rx = 0; rx < 3; rx++) {
      const patch = crop(src, cx[rx], cy[ry], cx[rx + 1] - cx[rx], cy[ry + 1] - cy[ry]);
      const tw = Math.max(1, tx[rx + 1] - tx[rx]);
      const th = Math.max(1, ty[ry + 1] - ty[ry]);
      const scaled = (patch.width === tw && patch.height === th) ? patch : resizeBoxArea(patch, tw, th);
      blitAlpha(dst, scaled, tx[rx], ty[ry]);
    }
  }
}

function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });
  const results = [];

  // === 1. Slice 2x2 Structural 9-Slice Base Frames (Sanitized Flat Centers) ===
  const basesSheet = readPng(path.join(IN_DIR, 'raw_ui_bases_2x2.png'));
  const bx = findGridSplits(basesSheet, 2, 'x');
  const by = findGridSplits(basesSheet, 2, 'y');
  console.log('Bases 2x2 splits X:', bx, 'Y:', by);

  const baseSpecs = [
    { r: 0, c: 0, name: 'UI_Panel_Paper9Slice.png', outSize: 256, mL: 20, mT: 20, mR: 22, mB: 22, fillRgb: [245, 230, 208] },
    { r: 0, c: 1, name: 'UI_Button_Cream9Slice.png', outSize: 128, mL: 18, mT: 18, mR: 20, mB: 20, fillRgb: [245, 230, 208] },
    { r: 1, c: 0, name: 'UI_Button_Apricot9Slice.png', outSize: 128, mL: 18, mT: 18, mR: 20, mB: 20, fillRgb: [242, 158, 95] },
    { r: 1, c: 1, name: 'UI_Badge_Slate9Slice.png', outSize: 128, mL: 22, mT: 22, mR: 24, mB: 24, fillRgb: [110, 118, 116] },
  ];

  const nineSliceItems = [];
  for (const spec of baseSpecs) {
    const raw = crop(basesSheet, bx[spec.c], by[spec.r], bx[spec.c + 1] - bx[spec.c], by[spec.r + 1] - by[spec.r]);
    const { img: out, stats } = buildClean9Slice(raw, spec);
    const outPath = path.join(OUT_DIR, spec.name);
    writePng(outPath, out.width, out.height, out.data);
    console.log(
      `Wrote ${spec.name} (${out.width}x${out.height}) margins=${spec.mL}/${spec.mT}/${spec.mR}/${spec.mB} ` +
      `centerBox=${stats.box.join(',')} minRgb=${stats.minRgb.join(',')} maxRgb=${stats.maxRgb.join(',')} maxDelta=${stats.maxDelta}`
    );
    if (stats.maxDelta !== 0) {
      throw new Error(`${spec.name}: interior center is not uniform (maxDelta=${stats.maxDelta})`);
    }
    results.push({ name: spec.name, img: out });
    nineSliceItems.push({ ...spec, img: out });
  }

  // === 2. Slice 3x3 Collage Stickers & Stamps ===
  const stickSheet = readPng(path.join(IN_DIR, 'raw_ui_stickers_3x3.png'));
  const sx = findGridSplits(stickSheet, 3, 'x');
  const sy = findGridSplits(stickSheet, 3, 'y');
  console.log('Stickers 3x3 splits X:', sx, 'Y:', sy);

  const stickSpecs = [
    { r: 0, c: 0, name: 'UI_Sticker_WashiTape.png', maxW: 256, maxH: 120, mode: 'washi' },
    { r: 0, c: 1, name: 'UI_Sticker_DuctTape.png', maxW: 256, maxH: 120, mode: 'std' },
    { r: 0, c: 2, name: 'UI_Sticker_ApricotTab.png', maxW: 280, maxH: 120, mode: 'std' },
    { r: 1, c: 0, name: 'UI_Sticker_CharlieCRT.png', maxW: 192, maxH: 192, mode: 'std' },
    { r: 1, c: 1, name: 'UI_Stamp_ClearedBlue.png', maxW: 220, maxH: 220, mode: 'stamp' },
    { r: 1, c: 2, name: 'UI_Sticker_VictoryBloom.png', maxW: 256, maxH: 200, mode: 'bloom' },
    { r: 2, c: 0, name: 'UI_Sticker_LeafCorner.png', maxW: 180, maxH: 180, mode: 'inner' },
    { r: 2, c: 1, name: 'UI_Sticker_TitlePaper.png', maxW: 640, maxH: 220, mode: 'std' },
    { r: 2, c: 2, name: 'UI_Divider_Wave.png', maxW: 512, maxH: 96, mode: 'inner' },
  ];

  for (const spec of stickSpecs) {
    const raw = crop(stickSheet, sx[spec.c], sy[spec.r], sx[spec.c + 1] - sx[spec.c], sy[spec.r + 1] - sy[spec.r]);
    let clean;
    if (spec.mode === 'stamp') {
      clean = keyTranslucentCyanStamp(raw);
    } else if (spec.mode === 'washi') {
      // Washi tape has pale warm cream body -> tighter white thresh so cream tape stays 100% solid
      clean = keyStandardPart(raw, { whiteThresh: 242, padChroma: 12, pullInk: 0.45 });
    } else if (spec.mode === 'bloom') {
      // Remove outer pale-cyan glow halo around stamens while preserving flower body & leaves
      clean = keyStandardPart(raw, { clearInnerWhite: true, whiteThresh: 215, padChroma: 38, pullInk: 0.85 });
      clearInteriorNeutralWhite(clean, 212, 34);
      featherOuterEdge(clean, 198, 232, 36);
    } else if (spec.mode === 'inner') {
      clean = keyStandardPart(raw, { clearInnerWhite: true, whiteThresh: 234, padChroma: 18, pullInk: 0.85 });
    } else {
      clean = keyStandardPart(raw, { whiteThresh: 234, padChroma: 18, pullInk: 0.85 });
    }
    const out = trimAndFitKeepAspect(clean, spec.maxW, spec.maxH, 4);
    const outPath = path.join(OUT_DIR, spec.name);
    writePng(outPath, out.width, out.height, out.data);
    console.log(`Wrote ${spec.name} (${out.width}x${out.height})`);
    results.push({ name: spec.name, img: out });
  }

  // === 3. Dark-BG QA Sheet + 9-Slice Stretch Preview ===
  const qaW = 1480, qaH = 980;
  const qa = createImage(qaW, qaH, [26, 34, 30, 255]); // #1A221E
  const cols = 5, cellW = 280, cellH = 220, pad = 20;
  for (let i = 0; i < results.length; i++) {
    const col = i % cols, row = Math.floor(i / cols);
    const ox = pad + col * (cellW + 10);
    const oy = pad + row * (cellH + 10);
    drawSolidRect(qa, ox, oy, cellW, cellH, [34, 46, 40, 255]);
    const item = results[i].img;
    const sc = Math.min((cellW - 24) / item.width, (cellH - 24) / item.height, 1.0);
    const thumb = sc < 0.99 ? resizeBoxArea(item, Math.round(item.width * sc), Math.round(item.height * sc)) : item;
    blitAlpha(qa, thumb, ox + Math.floor((cellW - thumb.width) * 0.5), oy + Math.floor((cellH - thumb.height) * 0.5));
  }

  // Stretch preview bar at bottom testing all 7 real-size UI controls on dark BG
  const testY = 720;
  drawSolidRect(qa, pad, testY - 10, qaW - pad * 2, 240, [42, 54, 48, 255]);
  const paper = nineSliceItems[0];
  const cream = nineSliceItems[1];
  const apricot = nineSliceItems[2];
  const slate = nineSliceItems[3];
  // Row 1: 64x64 Cream (IconButton), 64x64 Apricot (Badge), 64x64 Slate (BadgeMuted),
  //        140x48 Cream (SeedBtn), 180x64 Cream (TitlePill), 440x80 Apricot (PrimaryButton)
  draw9SliceTestAsym(qa, cream.img, 40, testY + 12, 64, 64, cream);
  draw9SliceTestAsym(qa, apricot.img, 128, testY + 12, 64, 64, apricot);
  draw9SliceTestAsym(qa, slate.img, 216, testY + 12, 64, 64, slate);
  draw9SliceTestAsym(qa, cream.img, 304, testY + 20, 140, 48, cream);
  draw9SliceTestAsym(qa, cream.img, 468, testY + 12, 180, 64, cream);
  draw9SliceTestAsym(qa, apricot.img, 672, testY + 4, 440, 80, apricot);
  // Paper swatch + cleared stamp check on right side
  draw9SliceTestAsym(qa, paper.img, 1144, testY + 4, 296, 210, paper);
  // Row 2: 660x128 Cream (LevelCard)
  draw9SliceTestAsym(qa, cream.img, 40, testY + 92, 660, 128, cream);
  // Test stamp alpha overlay directly on top of stretched cream paper!
  const stampImg = results.find((r) => r.name === 'UI_Stamp_ClearedBlue.png').img;
  const stampSmall = resizeBoxArea(stampImg, 92, 92);
  blitAlpha(qa, stampSmall, 590, testY + 110);

  const qaPath = path.join(IN_DIR, 'wave4_ui_parts_qa.png');
  writePng(qaPath, qa.width, qa.height, qa.data);
  console.log(`Wrote QA sheet: ${qaPath} (${qa.width}x${qa.height})`);
}

main();
