import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { ISLAND_GRID, analyzeGrid, isFilled, computeCanonicalMask } from './blob47_layout.mjs';
import { createImage, writePng, blendPixel } from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const OUT_DIR = path.join(__dirname, 'out');
const CELL = 96;

const THEMES = {
  floor: {
    name: 'floor',
    topFill: [142, 156, 132, 255],      // muted moss stone
    topInner: [154, 166, 144, 255],     // subtle center lift
    seamColor: [94, 108, 86, 140],      // inner grid seam
    cliffFill: [86, 74, 62, 255],       // 1/4-cell south cliff bevel
    ink: [40, 48, 46, 255],             // #28302E
    cliffDrop: 24,
  },
  wall: {
    name: 'wall',
    topFill: [110, 118, 116, 255],      // #6E7674 slate/root base
    topInner: [126, 134, 131, 255],
    seamColor: [74, 80, 78, 150],
    cliffFill: [60, 66, 64, 255],
    ink: [40, 48, 46, 255],
    cliffDrop: 18,
  },
  flower: {
    name: 'flower',
    topFill: [240, 146, 142, 255],      // #F0928E coral pink
    topInner: [217, 59, 210, 120],      // #D93BD2 center accent hint
    seamColor: [74, 107, 84, 140],      // #4A6B54 moss leaf rim
    cliffFill: [74, 107, 84, 255],
    ink: [40, 48, 46, 255],
    cliffDrop: 12,
  },
};

function fillRect(img, x0, y0, w, h, rgba) {
  const x1 = Math.min(img.width, Math.max(0, Math.round(x0 + w)));
  const y1 = Math.min(img.height, Math.max(0, Math.round(y0 + h)));
  const sx = Math.max(0, Math.round(x0));
  const sy = Math.max(0, Math.round(y0));
  for (let y = sy; y < y1; y++) {
    for (let x = sx; x < x1; x++) {
      blendPixel(img, x, y, rgba[0], rgba[1], rgba[2], rgba[3] / 255);
    }
  }
}

function drawFiducial(img, cx, cy, color) {
  fillRect(img, cx - 10, cy - 1, 21, 3, color);
  fillRect(img, cx - 1, cy - 10, 3, 21, color);
}

function renderSkeletonPng(theme, analysis) {
  const w = analysis.gridWidth * CELL;
  const h = analysis.gridHeight * CELL;
  const img = createImage(w, h, [255, 255, 255, 255]);

  // Top faces + inner grid seams + interior 1/4-cell south cliff bevel + ink outlines
  for (let gy = 0; gy < analysis.gridHeight; gy++) {
    for (let gx = 0; gx < analysis.gridWidth; gx++) {
      if (!isFilled(ISLAND_GRID, gx, gy)) continue;
      const px = gx * CELL;
      const py = gy * CELL;
      const n = isFilled(ISLAND_GRID, gx, gy - 1);
      const s = isFilled(ISLAND_GRID, gx, gy + 1);
      const l = isFilled(ISLAND_GRID, gx - 1, gy);
      const r = isFilled(ISLAND_GRID, gx + 1, gy);

      const topH = s ? CELL : (CELL - theme.cliffDrop);
      fillRect(img, px, py, CELL, topH, theme.topFill);
      fillRect(img, px + 8, py + 8, CELL - 16, Math.max(8, topH - 16), theme.topInner);

      // South cliff/drop bevel drawn INSIDE the bottom of south-exposed 96x96 tiles
      if (!s) {
        const cy = py + CELL - theme.cliffDrop;
        fillRect(img, px, cy, CELL, theme.cliffDrop, theme.cliffFill);
        fillRect(img, px, cy, CELL, 3, theme.ink);
      }

      // Inner tile seams where adjacent cells connect
      if (r) fillRect(img, px + CELL - 1, py + 6, 2, topH - 12, theme.seamColor);
      if (s) fillRect(img, px + 6, py + CELL - 1, CELL - 12, 2, theme.seamColor);

      // Outer ink outlines on exposed edges
      if (!n) fillRect(img, px, py, CELL, 4, theme.ink);
      if (!s) fillRect(img, px, py + CELL - 4, CELL, 4, theme.ink);
      if (!l) fillRect(img, px, py, 4, CELL, theme.ink);
      if (!r) fillRect(img, px + CELL - 4, py, 4, CELL, theme.ink);

      // Inner concave corner dots for clarity
      const mask = computeCanonicalMask(ISLAND_GRID, gx, gy);
      if (n && l && !(mask & 1)) fillRect(img, px, py, 6, 6, theme.ink);
      if (n && r && !(mask & 4)) fillRect(img, px + CELL - 6, py, 6, 6, theme.ink);
      if (s && l && !(mask & 32)) fillRect(img, px, py + CELL - 6, 6, 6, theme.ink);
      if (s && r && !(mask & 128)) fillRect(img, px + CELL - 6, py + CELL - 6, 6, 6, theme.ink);
    }
  }

  // 4 corner registration crosshairs (#D95536) in outer 1-cell margin
  const fidColor = [217, 85, 54, 255];
  drawFiducial(img, 24, 24, fidColor);
  drawFiducial(img, w - 24, 24, fidColor);
  drawFiducial(img, 24, h - 24, fidColor);
  drawFiducial(img, w - 24, h - 24, fidColor);

  return img;
}

function rgbCss(rgba) {
  return `rgb(${rgba[0]},${rgba[1]},${rgba[2]})`;
}

function renderSkeletonSvg(theme, analysis) {
  const w = analysis.gridWidth * CELL;
  const h = analysis.gridHeight * CELL;
  const parts = [
    `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">`,
    `  <rect width="${w}" height="${h}" fill="#ffffff"/>`,
  ];

  for (let gy = 0; gy < analysis.gridHeight; gy++) {
    for (let gx = 0; gx < analysis.gridWidth; gx++) {
      if (!isFilled(ISLAND_GRID, gx, gy)) continue;
      const px = gx * CELL;
      const py = gy * CELL;
      const n = isFilled(ISLAND_GRID, gx, gy - 1);
      const s = isFilled(ISLAND_GRID, gx, gy + 1);
      const l = isFilled(ISLAND_GRID, gx - 1, gy);
      const r = isFilled(ISLAND_GRID, gx + 1, gy);
      const topH = s ? CELL : (CELL - theme.cliffDrop);

      parts.push(
        `  <rect x="${px}" y="${py}" width="${CELL}" height="${topH}" fill="${rgbCss(theme.topFill)}" stroke="${rgbCss(theme.seamColor)}" stroke-width="1"/>`
      );
      if (!s) {
        const cy = py + CELL - theme.cliffDrop;
        parts.push(
          `  <rect x="${px}" y="${cy}" width="${CELL}" height="${theme.cliffDrop}" fill="${rgbCss(theme.cliffFill)}" stroke="${rgbCss(theme.ink)}" stroke-width="2"/>`
        );
      }
      if (!n) parts.push(`  <line x1="${px}" y1="${py + 2}" x2="${px + CELL}" y2="${py + 2}" stroke="${rgbCss(theme.ink)}" stroke-width="4"/>`);
      if (!s) parts.push(`  <line x1="${px}" y1="${py + CELL - 2}" x2="${px + CELL}" y2="${py + CELL - 2}" stroke="${rgbCss(theme.ink)}" stroke-width="4"/>`);
      if (!l) parts.push(`  <line x1="${px + 2}" y1="${py}" x2="${px + 2}" y2="${py + CELL}" stroke="${rgbCss(theme.ink)}" stroke-width="4"/>`);
      if (!r) parts.push(`  <line x1="${px + CELL - 2}" y1="${py}" x2="${px + CELL - 2}" y2="${py + CELL}" stroke="${rgbCss(theme.ink)}" stroke-width="4"/>`);
    }
  }

  for (const [fx, fy] of [[24, 24], [w - 24, 24], [24, h - 24], [w - 24, h - 24]]) {
    parts.push(`  <path d="M${fx - 10} ${fy}H${fx + 10}M${fx} ${fy - 10}V${fy + 10}" stroke="#d95536" stroke-width="3"/>`);
  }
  parts.push('</svg>');
  return parts.join('\n');
}

function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });
  const analysis = analyzeGrid(ISLAND_GRID);

  const variantCounts = {
    mask255: analysis.byMask.get(255).length,
    mask248: analysis.byMask.get(248).length,
    mask31: analysis.byMask.get(31).length,
    mask214: analysis.byMask.get(214).length,
    mask107: analysis.byMask.get(107).length,
  };

  for (const theme of Object.values(THEMES)) {
    const pngImg = renderSkeletonPng(theme, analysis);
    const pngPath = path.join(OUT_DIR, `blob47_skeleton_${theme.name}.png`);
    const svgPath = path.join(OUT_DIR, `blob47_skeleton_${theme.name}.svg`);
    writePng(pngPath, pngImg.width, pngImg.height, pngImg.data);
    fs.writeFileSync(svgPath, renderSkeletonSvg(theme, analysis), 'utf8');
  }

  const meta = {
    gridWidth: analysis.gridWidth,
    gridHeight: analysis.gridHeight,
    cellPx: CELL,
    baseCount: 47,
    totalColumns: analysis.columns.length,
    grid: ISLAND_GRID,
    columns: analysis.columns,
  };
  fs.writeFileSync(
    path.join(OUT_DIR, 'blob47_skeleton_meta.json'),
    JSON.stringify(meta, null, 2),
    'utf8'
  );

  console.log(
    `Generated 47/47 canonical blob skeletons (${analysis.gridWidth}x${analysis.gridHeight} @ ${CELL}px, ${analysis.columns.length} columns). Variants:`,
    JSON.stringify(variantCounts)
  );
}

main();
