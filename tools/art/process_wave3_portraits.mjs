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
const IN_DIR = path.join(ROOT, 'tools/art/out/wave3');
const OUT_DIR = path.join(ROOT, 'Art/Portraits');

const TARGET_W = 1086;
const TARGET_H = 1448;

function getAlphaBounds(img, threshold = 20) {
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
 * Flood-clear an enclosed pure-white pocket starting from a verified background seed point.
 * Stops cleanly at dark ink lines so pale suit/AED heart/helmet glare are never punched.
 */
function clearWhitePocketFromSeed(img, sx, sy, whiteThresh = 236, maxChroma = 16, featherSteps = 2) {
  const w = img.width;
  const h = img.height;
  if (sx < 0 || sx >= w || sy < 0 || sy >= h) return 0;

  const isBgLike = (idx) => {
    const p = idx * 4;
    const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
    const minC = Math.min(r, g, b);
    const maxC = Math.max(r, g, b);
    return minC >= whiteThresh && (maxC - minC) <= maxChroma;
  };

  // Snap seed slightly if exact pixel is off by 1-2px
  let seedIdx = -1;
  for (let r = 0; r <= 6 && seedIdx < 0; r++) {
    for (let dy = -r; dy <= r && seedIdx < 0; dy++) {
      for (let dx = -r; dx <= r && seedIdx < 0; dx++) {
        const x = sx + dx, y = sy + dy;
        if (x >= 0 && x < w && y >= 0 && y < h && isBgLike(y * w + x)) {
          seedIdx = y * w + x;
        }
      }
    }
  }
  if (seedIdx < 0) return 0;

  const vis = new Uint8Array(w * h);
  const q = new Int32Array(w * h);
  let head = 0, tail = 0;
  vis[seedIdx] = 1;
  q[tail++] = seedIdx;

  while (head < tail) {
    const idx = q[head++];
    const x = idx % w;
    const y = (idx - x) / w;
    const nbs = [
      x > 0 ? idx - 1 : -1,
      x < w - 1 ? idx + 1 : -1,
      y > 0 ? idx - w : -1,
      y < h - 1 ? idx + w : -1,
    ];
    for (const ni of nbs) {
      if (ni >= 0 && !vis[ni] && isBgLike(ni)) {
        vis[ni] = 1;
        q[tail++] = ni;
      }
    }
  }

  for (let i = 0; i < tail; i++) {
    const p = q[i] * 4;
    img.data[p + 3] = 0;
  }

  // Soft 1-2px feather on immediately adjacent pale anti-alias pixels
  for (let step = 0; step < featherSteps; step++) {
    const toFade = [];
    for (let i = 0; i < w * h; i++) {
      if (img.data[i * 4 + 3] === 0) continue;
      const x = i % w;
      const y = (i - x) / w;
      const hasZero =
        (x > 0 && img.data[(i - 1) * 4 + 3] === 0) ||
        (x < w - 1 && img.data[(i + 1) * 4 + 3] === 0) ||
        (y > 0 && img.data[(i - w) * 4 + 3] === 0) ||
        (y < h - 1 && img.data[(i + w) * 4 + 3] === 0);
      if (!hasZero) continue;
      const p = i * 4;
      const r = img.data[p], g = img.data[p + 1], b = img.data[p + 2];
      const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      const chroma = Math.max(r, g, b) - Math.min(r, g, b);
      if (lum >= 210 && chroma <= 18) {
        const alpha = Math.max(0, Math.min(255, Math.round(((242 - lum) / 32) * 255)));
        toFade.push([p, alpha]);
      }
    }
    for (const [p, a] of toFade) {
      if (a < img.data[p + 3]) img.data[p + 3] = a;
    }
  }

  return tail;
}

/**
 * Remove white background from an outer-border-connected flood fill while keeping
 * interior bright highlights (Algee glass helmet, pale cream suit, report paper, AED heart) intact.
 */
function keyPortraitOuterWhite(srcImg, extraPocketSeeds = []) {
  const keyed = floodRemoveWhiteBg(srcImg, 236, 18);

  // Additional careful feather pass along outer transparent boundary to clean JPEG near-white halo
  const w = keyed.width;
  const h = keyed.height;
  for (let pass = 0; pass < 2; pass++) {
    const updates = [];
    for (let y = 1; y < h - 1; y++) {
      for (let x = 1; x < w - 1; x++) {
        const i = y * w + x;
        const p = i * 4;
        if (keyed.data[p + 3] === 0) continue;
        const nearTrans =
          keyed.data[(i - 1) * 4 + 3] === 0 ||
          keyed.data[(i + 1) * 4 + 3] === 0 ||
          keyed.data[(i - w) * 4 + 3] === 0 ||
          keyed.data[(i + w) * 4 + 3] === 0;
        if (!nearTrans) continue;
        const r = keyed.data[p], g = keyed.data[p + 1], b = keyed.data[p + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        const chroma = Math.max(r, g, b) - Math.min(r, g, b);
        if (lum >= 216 && chroma <= 18) {
          const a = Math.max(0, Math.min(255, Math.round(((242 - lum) / 26) * 255)));
          updates.push([p, a]);
        }
      }
    }
    for (const [p, a] of updates) {
      if (a < keyed.data[p + 3]) keyed.data[p + 3] = a;
    }
  }

  let pocketPixels = 0;
  for (const [sx, sy] of extraPocketSeeds) {
    pocketPixels += clearWhitePocketFromSeed(keyed, sx, sy, 232, 18, 2);
  }

  const clean = decontaminateEdges(keyed, {
    inkRgb: [40, 48, 46],
    bgRgb: [255, 255, 255],
    alphaLow: 16,
    alphaHigh: 245,
    pullStrength: 0.88,
  });

  return { img: clean, pocketPixels };
}

/**
 * Copy a feathered elliptical/rounded-rect region from src onto a clone of base (RGB only inside opaque pixels of base).
 */
function compositeSoftMask(base, src, rect, featherPx = 18) {
  const out = {
    width: base.width,
    height: base.height,
    data: new Uint8Array(base.data),
  };
  const { x0, y0, x1, y1 } = rect;
  const cx = (x0 + x1) * 0.5;
  const cy = (y0 + y1) * 0.5;
  const rx = (x1 - x0) * 0.5;
  const ry = (y1 - y0) * 0.5;
  const pad = featherPx;

  for (let y = Math.max(0, Math.floor(y0 - pad)); y <= Math.min(base.height - 1, Math.ceil(y1 + pad)); y++) {
    for (let x = Math.max(0, Math.floor(x0 - pad)); x <= Math.min(base.width - 1, Math.ceil(x1 + pad)); x++) {
      // Rounded-box signed distance for crisp interior mask without clipping corners
      const dx = Math.max(0, Math.abs(x - cx) - (rx - featherPx * 0.4));
      const dy = Math.max(0, Math.abs(y - cy) - (ry - featherPx * 0.4));
      const dist = Math.hypot(dx, dy);
      if (dist >= featherPx * 1.4) continue;
      const t = dist <= featherPx * 0.4 ? 1.0 : 1.0 - (dist - featherPx * 0.4) / featherPx;
      const w = t * t * (3 - 2 * t);
      const p = (y * base.width + x) * 4;
      out.data[p] = Math.round(base.data[p] * (1 - w) + src.data[p] * w);
      out.data[p + 1] = Math.round(base.data[p + 1] * (1 - w) + src.data[p + 1] * w);
      out.data[p + 2] = Math.round(base.data[p + 2] * (1 - w) + src.data[p + 2] * w);
      // Keep base alpha 100% locked!
    }
  }
  return out;
}

/**
 * Place cropped subject centered inside TARGET_W x TARGET_H canvas using exact shared box.
 */
function frameToPortrait(img, bounds, { maxW, maxH, bottomMargin }) {
  const cropped = crop(img, bounds.minX, bounds.minY, bounds.w, bounds.h);
  const scale = Math.min(maxW / cropped.width, maxH / cropped.height);
  const rw = Math.round(cropped.width * scale);
  const rh = Math.round(cropped.height * scale);
  const resized = resizeBoxArea(cropped, rw, rh);

  const canvas = createImage(TARGET_W, TARGET_H, [0, 0, 0, 0]);
  const dx = Math.floor((TARGET_W - rw) * 0.5);
  const dy = TARGET_H - bottomMargin - rh;
  blitAlpha(canvas, resized, dx, dy);
  return { canvas, scale, dx, dy, rw, rh };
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

function buildQaContactSheet(items, charlieStates) {
  const cols = 4;
  const rows = 2;
  const thumbW = 360;
  const thumbH = 480;
  const pad = 20;
  const headerH = 26;
  const crtStripH = 220;
  const sheetW = pad + cols * (thumbW + pad);
  const sheetH = pad + rows * (thumbH + headerH + pad) + crtStripH + pad;
  const sheet = createImage(sheetW, sheetH, [26, 34, 30, 255]); // dark forest #1A221E for fringe QA

  for (let idx = 0; idx < items.length; idx++) {
    const col = idx % cols;
    const row = Math.floor(idx / cols);
    const ox = pad + col * (thumbW + pad);
    const oy = pad + row * (thumbH + headerH + pad);
    // Checkerboard subtle frame border
    drawSolidRect(sheet, ox - 2, oy + headerH - 2, thumbW + 4, thumbH + 4, [58, 72, 66, 255]);
    drawSolidRect(sheet, ox, oy + headerH, thumbW, thumbH, [28, 38, 34, 255]);
    const thumb = resizeBoxArea(items[idx].img, thumbW, thumbH);
    blitAlpha(sheet, thumb, ox, oy + headerH);
  }

  // Zoomed CRT crop strip for Charlie's 3 states at bottom
  const stripY = pad + rows * (thumbH + headerH + pad);
  drawSolidRect(sheet, pad, stripY, sheetW - pad * 2, crtStripH, [20, 26, 24, 255]);
  const crtW = 320;
  const crtH = 190;
  for (let i = 0; i < charlieStates.length; i++) {
    const cx = Math.floor((sheetW - (3 * crtW + 2 * 40)) * 0.5) + i * (crtW + 40);
    const cy = stripY + 15;
    // Crop CRT region from 1086x1448 framed Charlie
    const patch = crop(charlieStates[i].img, 340, 210, 340, 200);
    const zoomed = resizeBoxArea(patch, crtW, crtH);
    drawSolidRect(sheet, cx - 2, cy - 2, crtW + 4, crtH + 4, [69, 216, 232, 255]);
    drawSolidRect(sheet, cx, cy, crtW, crtH, [26, 34, 30, 255]);
    blitAlpha(sheet, zoomed, cx, cy);
  }

  return sheet;
}

function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });

  // === ALGEE (5 poses, 100% locked body & alpha silhouette) ===
  const algeeRawNormal = readPng(path.join(IN_DIR, 'raw_algee_normal.png'));
  // Enclosed pure-white background pocket ONLY inside Algee's bent elbow gap (never helmet/suit!)
  const algeeElbowPockets = [[647, 1050]];
  const { img: algeeCleanNormal, pocketPixels: algeePockets } = keyPortraitOuterWhite(algeeRawNormal, algeeElbowPockets);
  const algeeBounds = getAlphaBounds(algeeCleanNormal, 20);
  console.log('Algee bounds:', algeeBounds, 'cleared pocket px:', algeePockets);

  // Face + helmet interior region for expression edits (covers brows, eyes, mouth, blush, AND panic's floating sweat drops)
  const algeeFaceMask = { x0: 660, y0: 365, x1: 1135, y1: 682 };
  const algeeFraming = { maxW: 960, maxH: 1380, bottomMargin: 36 };

  const algeeSpecs = [
    { key: 'normal', inFile: null, outFile: 'Algee_illusitration.png' },
    { key: 'worried', inFile: 'raw_algee_worried.png', outFile: 'Algee_worried.png' },
    { key: 'panic', inFile: 'raw_algee_panic.png', outFile: 'Algee_panic.png' },
    { key: 'happy', inFile: 'raw_algee_happy.png', outFile: 'Algee_happy.png' },
    { key: 'wonder', inFile: 'raw_algee_wonder.png', outFile: 'Algee_wonder.png' },
  ];

  const algeeOutItems = [];
  for (const spec of algeeSpecs) {
    const composited = spec.inFile
      ? compositeSoftMask(algeeCleanNormal, readPng(path.join(IN_DIR, spec.inFile)), algeeFaceMask, 20)
      : algeeCleanNormal;
    const { canvas, scale, dx, dy, rw, rh } = frameToPortrait(composited, algeeBounds, algeeFraming);
    const outPath = path.join(OUT_DIR, spec.outFile);
    writePng(outPath, canvas.width, canvas.height, canvas.data);
    console.log(`Wrote ${spec.outFile} (${canvas.width}x${canvas.height}, scale=${scale.toFixed(3)}, fit=${rw}x${rh}, off=${dx},${dy})`);
    algeeOutItems.push({ key: `algee_${spec.key}`, img: canvas });
  }

  // === CHARLIE (3 poses, 100% locked chassis & alpha silhouette) ===
  const charlieRawNormal = readPng(path.join(IN_DIR, 'raw_charlie_normal.png'));
  // Enclosed pure-white background pockets ONLY behind top guard rails / antenna (NEVER AED white heart [537,1344]!)
  const charlieRailPockets = [
    [474, 822],
    [1169, 777],
    [966, 699],
    [438, 819],
    [500, 771],
  ];
  const { img: charlieCleanNormal, pocketPixels: charliePockets } = keyPortraitOuterWhite(charlieRawNormal, charlieRailPockets);
  const charlieBounds = getAlphaBounds(charlieCleanNormal, 20);
  console.log('Charlie bounds:', charlieBounds, 'cleared pocket px:', charliePockets);

  // CRT glass screen interior ONLY (well inside monitor bezel!)
  const charlieCrtMask = { x0: 575, y0: 495, x1: 875, y1: 715 };
  // Match existing Charlie_illusitration.png framing bbox=[47,185,1055,1236] (width ~1008, bottom margin ~212 -> slightly larger hero presence!)
  const charlieFraming = { maxW: 1012, maxH: 1120, bottomMargin: 190 };

  const charlieSpecs = [
    { key: 'normal', inFile: null, outFile: 'Charlie_illusitration.png' },
    { key: 'alert', inFile: 'raw_charlie_alert.png', outFile: 'Charlie_alert.png' },
    { key: 'deadlock', inFile: 'raw_charlie_deadlock.png', outFile: 'Charlie_deadlock.png' },
  ];

  const charlieOutItems = [];
  for (const spec of charlieSpecs) {
    const composited = spec.inFile
      ? compositeSoftMask(charlieCleanNormal, readPng(path.join(IN_DIR, spec.inFile)), charlieCrtMask, 14)
      : charlieCleanNormal;
    const { canvas, scale, dx, dy, rw, rh } = frameToPortrait(composited, charlieBounds, charlieFraming);
    const outPath = path.join(OUT_DIR, spec.outFile);
    writePng(outPath, canvas.width, canvas.height, canvas.data);
    console.log(`Wrote ${spec.outFile} (${canvas.width}x${canvas.height}, scale=${scale.toFixed(3)}, fit=${rw}x${rh}, off=${dx},${dy})`);
    charlieOutItems.push({ key: `charlie_${spec.key}`, img: canvas });
  }

  // === QA Dark-Background Contact Sheet ===
  const qaSheet = buildQaContactSheet([...algeeOutItems, ...charlieOutItems], charlieOutItems);
  const qaPath = path.join(IN_DIR, 'wave3_portraits_qa.png');
  writePng(qaPath, qaSheet.width, qaSheet.height, qaSheet.data);
  console.log(`Wrote QA sheet: ${qaPath} (${qaSheet.width}x${qaSheet.height})`);
}

main();
