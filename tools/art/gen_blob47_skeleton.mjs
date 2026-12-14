import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { ISLAND_GRID, analyzeGrid, isFilled, computeCanonicalMask } from './blob47_layout.mjs';
import { createImage, writePng, blendPixel, crop, blitAlpha, resizeBoxArea } from './png_lib.mjs';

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

const V2_SPECS = [
  {
    file: 'blob47_v2_flower_row2.png',
    mode: 'organic',
    inset: 10,
    rOut: 18,
    bodyFill: [232, 134, 134],      // warm coral pink + deep leaf blend cue
    bodyInnerRim: [74, 107, 84],    // deep forest moss leaf edge
    contour: [40, 48, 46],
    rimBand: 7,
    rimBlend: 0.48,
    accentType: 'bloom',
  },
  {
    file: 'blob47_v2_flower_row1.png',
    mode: 'organic',
    inset: 14,
    rOut: 20,
    bodyFill: [164, 198, 166],      // airy sage green for 35-50% vine/bud warning
    bodyInnerRim: [92, 130, 96],
    contour: [58, 74, 62],
    rimBand: 5,
    rimBlend: 0.35,
    accentType: 'bud',
  },
  {
    file: 'blob47_v2_flower_row0.png',
    mode: 'organic',
    inset: 16,
    rOut: 22,
    bodyFill: [212, 224, 208],      // ultra-pale whisper zone for 15-25% range cracks/sprouts
    bodyInnerRim: [152, 170, 148],
    contour: [98, 110, 98],
    rimBand: 4,
    rimBlend: 0.28,
    accentType: 'sprout',
  },
  {
    file: 'blob47_v2_floor_recessed.png',
    mode: 'recessed',
    inset: 5,
    rOut: 14,
    bodyFill: [214, 198, 160],      // #D6C6A0 warm clearing packed-earth sand
    northWall: [110, 99, 77],       // #6E634D shaded north embankment / roots
    northShadow: [84, 77, 61],      // #544D3D south-cast embankment shadow
    sideBank: [141, 139, 106],      // #8D8B6A soft east/west mossy earth bank
    southFoliage: [75, 94, 68],     // #4B5E44 foreground forest rim (NO cliff drop!)
    contour: [40, 48, 46],
  },
  {
    file: 'blob47_v2_floor_elevated.png',
    mode: 'elevated',
    inset: 4,
    rOut: 10,
    bodyFill: [186, 186, 182],      // muted concrete highway deck
    southCliff: [98, 100, 104],     // 24px south deck side bevel
    contour: [40, 48, 46],
  },
];

function mixRgb(a, b, t) {
  const k = Math.max(0, Math.min(1, t));
  return [
    Math.round(a[0] + (b[0] - a[0]) * k),
    Math.round(a[1] + (b[1] - a[1]) * k),
    Math.round(a[2] + (b[2] - a[2]) * k),
  ];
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

  return { sdf, hasTL, hasN, hasTR, hasL, hasR, hasBL, hasS, hasBR };
}

function renderSkeletonV2Png(spec, analysis) {
  const w = analysis.gridWidth * CELL;
  const h = analysis.gridHeight * CELL;
  const img = createImage(w, h, [255, 255, 255, 255]);
  const { inset, rOut } = spec;

  for (let gy = 0; gy < analysis.gridHeight; gy++) {
    for (let gx = 0; gx < analysis.gridWidth; gx++) {
      if (!isFilled(ISLAND_GRID, gx, gy)) continue;
      const mask = computeCanonicalMask(ISLAND_GRID, gx, gy);
      const px = gx * CELL;
      const py = gy * CELL;

      for (let ly = 0; ly < CELL; ly++) {
        for (let lx = 0; lx < CELL; lx++) {
          const {
            sdf,
            hasTL,
            hasN,
            hasTR,
            hasL,
            hasR,
            hasBL,
            hasS,
            hasBR,
          } = evalDoubleFrameSdf(mask, lx + 0.5, ly + 0.5, inset, rOut);

          if (sdf > 1.2) continue;
          const cov = Math.max(0, Math.min(1, 0.8 - sdf));
          if (cov <= 0.01) continue;

          let rgb = spec.bodyFill;
          const depthInside = -sdf;

          if (spec.mode === 'organic') {
            if (depthInside < spec.rimBand) {
              const t = 1 - depthInside / spec.rimBand;
              rgb = mixRgb(spec.bodyFill, spec.bodyInnerRim, t * spec.rimBlend);
            }
          } else if (spec.mode === 'recessed') {
            // Distance from north embankment top edge (wrap smoothly around top concave corners)
            let northWallDist = 999;
            if (!hasN) {
              northWallDist = (ly + 0.5) - inset;
            }
            if (hasN && hasL && !hasTL) {
              northWallDist = Math.min(northWallDist, Math.hypot(lx + 0.5, ly + 0.5) - inset);
            }
            if (hasN && hasR && !hasTR) {
              northWallDist = Math.min(northWallDist, Math.hypot(CELL - (lx + 0.5), ly + 0.5) - inset);
            }

            const sideDist = Math.min(
              hasL ? 999 : (lx + 0.5) - inset,
              hasR ? 999 : CELL - inset - (lx + 0.5)
            );
            const southDist = hasS ? 999 : CELL - inset - (ly + 0.5);

            // Smooth additive weights so north wall, side mossy banks, and gentle south foliage blend seamlessly
            let sideWeight = sideDist < 12 ? (1 - sideDist / 12) : 0;
            sideWeight = sideWeight * sideWeight * (3 - 2 * sideWeight);
            if (sideWeight > 0) {
              rgb = mixRgb(rgb, spec.sideBank, sideWeight * 0.85);
            }

            if (southDist < 8) {
              const sT = 1 - southDist / 8;
              rgb = mixRgb(rgb, spec.southFoliage, sT * sT * 0.85);
            }

            if (northWallDist <= 28) {
              const wT = Math.max(0, Math.min(1, northWallDist / 28));
              const slopeTone = mixRgb(spec.northWall, spec.northShadow, Math.min(1, wT * 1.15));
              const blend = 1 - wT * wT * (3 - 2 * wT);
              rgb = mixRgb(rgb, slopeTone, blend);
            }
          } else if (spec.mode === 'elevated') {
            if (!hasS && (ly + 0.5) >= CELL - inset - 24) {
              rgb = spec.southCliff;
            }
          }

          // Crisp inner organic guide contour
          if (sdf >= -2.1 && sdf <= 0.4) {
            const lineStrength = 1 - Math.abs(sdf + 0.85) / 1.4;
            rgb = mixRgb(rgb, spec.contour, Math.max(0, lineStrength) * 0.78);
          }

          blendPixel(img, px + lx, py + ly, rgb[0], rgb[1], rgb[2], cov);
        }
      }

      // Outer dashed coral-red hard-boundary box strictly on exposed 96x96 cell perimeters
      const hasN = (mask & 2) !== 0;
      const hasL = (mask & 8) !== 0;
      const hasR = (mask & 16) !== 0;
      const hasS = (mask & 64) !== 0;
      const redEdge = [228, 86, 80];
      const dashPeriod = 10;
      const dashOn = 5;

      if (!hasN) {
        for (let lx = 0; lx < CELL; lx++) {
          if (((px + lx) % dashPeriod) < dashOn) {
            blendPixel(img, px + lx, py, redEdge[0], redEdge[1], redEdge[2], 0.72);
            blendPixel(img, px + lx, py + 1, redEdge[0], redEdge[1], redEdge[2], 0.50);
          }
        }
      }
      if (!hasS) {
        for (let lx = 0; lx < CELL; lx++) {
          if (((px + lx) % dashPeriod) < dashOn) {
            blendPixel(img, px + lx, py + CELL - 1, redEdge[0], redEdge[1], redEdge[2], 0.72);
            blendPixel(img, px + lx, py + CELL - 2, redEdge[0], redEdge[1], redEdge[2], 0.50);
          }
        }
      }
      if (!hasL) {
        for (let ly = 0; ly < CELL; ly++) {
          if (((py + ly) % dashPeriod) < dashOn) {
            blendPixel(img, px, py + ly, redEdge[0], redEdge[1], redEdge[2], 0.72);
            blendPixel(img, px + 1, py + ly, redEdge[0], redEdge[1], redEdge[2], 0.50);
          }
        }
      }
      if (!hasR) {
        for (let ly = 0; ly < CELL; ly++) {
          if (((py + ly) % dashPeriod) < dashOn) {
            blendPixel(img, px + CELL - 1, py + ly, redEdge[0], redEdge[1], redEdge[2], 0.72);
            blendPixel(img, px + CELL - 2, py + ly, redEdge[0], redEdge[1], redEdge[2], 0.50);
          }
        }
      }
    }
  }

  // 4 solid red "+" registration crosshairs (#D95536) in outer 1-cell margin
  const fidColor = [217, 85, 54, 255];
  drawFiducial(img, 24, 24, fidColor);
  drawFiducial(img, w - 24, 24, fidColor);
  drawFiducial(img, 24, h - 24, fidColor);
  drawFiducial(img, w - 24, h - 24, fidColor);

  return img;
}

function buildV2Preview(v2Images) {
  const keys = [
    'blob47_v2_floor_recessed.png',
    'blob47_v2_flower_row2.png',
    'blob47_v2_flower_row1.png',
    'blob47_v2_flower_row0.png',
  ];
  const tilePx = 5 * CELL; // bottom-left 5x5 block (x=0..4, y=7..11): isolated (1,10), diagonal (2,9), concave, N/S edges
  const panelSize = 440;
  const pad = 16;
  const pw = panelSize * 2 + pad * 3;
  const ph = panelSize * 2 + pad * 3;
  const canvas = createImage(pw, ph, [36, 44, 40, 255]);

  for (let i = 0; i < keys.length; i++) {
    const src = v2Images.get(keys[i]);
    if (!src) continue;
    const sub = crop(src, 0, 7 * CELL, tilePx, tilePx);
    const scaled = resizeBoxArea(sub, panelSize, panelSize);
    const gx = i % 2;
    const gy = (i / 2) | 0;
    blitAlpha(canvas, scaled, pad + gx * (panelSize + pad), pad + gy * (panelSize + pad));
  }
  writePng(path.join(OUT_DIR, 'blob47_v2_preview.png'), canvas.width, canvas.height, canvas.data);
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

  const v2Images = new Map();
  for (const spec of V2_SPECS) {
    const v2Img = renderSkeletonV2Png(spec, analysis);
    writePng(path.join(OUT_DIR, spec.file), v2Img.width, v2Img.height, v2Img.data);
    v2Images.set(spec.file, v2Img);
  }
  buildV2Preview(v2Images);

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
    `Generated 47/47 v1 & v2 double-frame skeletons (${analysis.gridWidth}x${analysis.gridHeight} @ ${CELL}px, ${analysis.columns.length} columns). Variants:`,
    JSON.stringify(variantCounts)
  );
}

main();
