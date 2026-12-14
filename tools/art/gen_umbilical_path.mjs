import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createImage, writePng, blendPixel } from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const OUT_PATH = path.resolve(__dirname, '../../Art/Tiles/path.png');

const CELL = 96;
const HALF = 48;
const HOSE_RADIUS = 12.5;
const INK_THICK = 2.6;
const RING_PERIOD = 14.0;
const RING_HALF_LEN = 2.7;

function smoothstep(edge0, edge1, x) {
  const t = Math.max(0, Math.min(1, (x - edge0) / (edge1 - edge0)));
  return t * t * (3 - 2 * t);
}

function clamp01(v) {
  return Math.max(0, Math.min(1, v));
}

function hash2d(x, y) {
  let n = Math.sin(x * 127.1 + y * 311.7) * 43758.5453123;
  return n - Math.floor(n);
}

// Compute signed distance to hose centerline + arc length + signed radial coordinate
function evalSegmentGeometry(col, lx, ly) {
  const waveAmp = 3.0;
  // Horizontal straight W <-> E (col 0)
  if (col === 0) {
    const t = lx / CELL;
    const env = Math.sin(Math.PI * t) ** 2;
    const cy = HALF + waveAmp * env * Math.sin(2 * Math.PI * t + 0.4);
    const dcy = waveAmp * (
      2 * Math.sin(Math.PI * t) * Math.cos(Math.PI * t) * Math.PI * Math.sin(2 * Math.PI * t + 0.4) +
      env * 2 * Math.PI * Math.cos(2 * Math.PI * t + 0.4)
    ) / CELL;
    const norm = Math.hypot(1, dcy);
    const dist = Math.abs(ly - cy) / norm;
    const radial = (ly - cy) / norm;
    return { dist, s: lx, radial, endClampDist: null };
  }

  // Vertical straight N <-> S (col 1)
  if (col === 1) {
    const t = ly / CELL;
    const env = Math.sin(Math.PI * t) ** 2;
    const cx = HALF + waveAmp * env * Math.sin(2 * Math.PI * t + 1.1);
    const dcx = waveAmp * (
      2 * Math.sin(Math.PI * t) * Math.cos(Math.PI * t) * Math.PI * Math.sin(2 * Math.PI * t + 1.1) +
      env * 2 * Math.PI * Math.cos(2 * Math.PI * t + 1.1)
    ) / CELL;
    const norm = Math.hypot(1, dcx);
    const dist = Math.abs(lx - cx) / norm;
    const radial = (lx - cx) / norm;
    return { dist, s: ly, radial, endClampDist: null };
  }

  // 90-degree corners: arc centered at inner tile corner, radius = HALF (48px)
  // col 2: NE (pivot 96, 0), col 3: NW (pivot 0, 0), col 4: SW (pivot 0, 96), col 5: SE (pivot 96, 96)
  const cornerPivots = {
    2: [CELL, 0],
    3: [0, 0],
    4: [0, CELL],
    5: [CELL, CELL],
  };
  if (col in cornerPivots) {
    const [px, py] = cornerPivots[col];
    const dx = lx - px;
    const dy = ly - py;
    const r = Math.hypot(dx, dy);
    const dist = Math.abs(r - HALF);
    const angle = Math.atan2(dy, dx);
    // Arc length along quarter circle (total ~75.4, normalize to 5 ring periods = 70px)
    let u = 0;
    if (col === 2) u = (angle - Math.PI * 0.5) / (Math.PI * 0.5); // pi/2 .. pi
    else if (col === 3) u = angle / (Math.PI * 0.5);               // 0 .. pi/2
    else if (col === 4) u = (-angle) / (Math.PI * 0.5);            // 0 .. -pi/2
    else if (col === 5) u = (Math.PI + angle) / (Math.PI * 0.5);   // -pi .. -pi/2 -> 0..1
    const arcS = clamp01(u) * (RING_PERIOD * 5.0);
    return { dist, s: arcS, radial: r - HALF, endClampDist: null };
  }

  // Endpoints: col 6=W (0->48, 48), 7=E (48->96, 48), 8=N (48, 0->48), 9=S (48, 48->96)
  // Terminate cleanly right at tile center (48, 48) with a compact metal collar inside the half-segment.
  if (col === 6 || col === 7) {
    const s = col === 6 ? lx : (CELL - lx);
    const overCenter = Math.max(0, s - (HALF - 1.5));
    const dist = Math.hypot(overCenter, ly - HALF);
    return {
      dist,
      s,
      radial: ly - HALF,
      isEndpoint: true,
      clampPos: s - (HALF - 5.2),
    };
  }

  if (col === 8 || col === 9) {
    const s = col === 8 ? ly : (CELL - ly);
    const overCenter = Math.max(0, s - (HALF - 1.5));
    const dist = Math.hypot(lx - HALF, overCenter);
    return {
      dist,
      s,
      radial: lx - HALF,
      isEndpoint: true,
      clampPos: s - (HALF - 5.2),
    };
  }

  return { dist: 999, s: 0, radial: 0, isEndpoint: false };
}

function renderHoseTile(img, col) {
  const ox = col * CELL;
  for (let ly = 0; ly < CELL; ly++) {
    for (let lx = 0; lx < CELL; lx++) {
      // Edge-preserving hand-inked jitter (0 at tile borders so seams stay exact)
      const borderFade =
        Math.sin(Math.PI * (lx / CELL)) * Math.sin(Math.PI * (ly / CELL));
      const jitter = (hash2d(ox + lx * 0.27, ly * 0.27) - 0.5) * 1.15 * borderFade;

      const geom = evalSegmentGeometry(col, lx + 0.5, ly + 0.5);
      const effectiveRadius = HOSE_RADIUS + jitter * 0.65;
      const d = geom.dist;
      const endpointCutoff = geom.isEndpoint ? (1 - smoothstep(HALF - 0.8, HALF + 0.4, geom.s)) : 1.0;

      // Subtle ambient drop shadow underneath hose
      const shadowGeom = evalSegmentGeometry(col, lx + 0.5, ly + 0.5 - 3.5);
      const shadowCutoff = geom.isEndpoint ? (1 - smoothstep(HALF - 1.0, HALF + 1.0, shadowGeom.s)) : 1.0;
      const shadowCov = (1 - smoothstep(effectiveRadius - 1.0, effectiveRadius + 5.0, shadowGeom.dist)) * shadowCutoff;
      if (shadowCov > 0.01) {
        blendPixel(img, ox + lx, ly, 18, 24, 22, shadowCov * 0.24);
      }

      // Soft cyan outer glow near glowing bands
      const phase = ((geom.s % RING_PERIOD) + RING_PERIOD) % RING_PERIOD;
      const ringDist = Math.min(phase, RING_PERIOD - phase);
      const isNearRing = 1 - smoothstep(RING_HALF_LEN - 0.8, RING_HALF_LEN + 3.0, ringDist);
      const outerGlow = (1 - smoothstep(effectiveRadius, effectiveRadius + 6.5, d)) * isNearRing * endpointCutoff;
      if (outerGlow > 0.01) {
        blendPixel(img, ox + lx, ly, 69, 216, 232, outerGlow * 0.22);
      }

      // Main hose body + hand-inked outline
      const outerEdge = effectiveRadius + INK_THICK;
      const bodyAlpha = (1 - smoothstep(outerEdge - 1.1, outerEdge + 0.6, d)) * endpointCutoff;
      if (bodyAlpha > 0.005) {
        const isInk = smoothstep(effectiveRadius - 0.7, effectiveRadius + 0.5, d);

        // Cylindrical lighting across hose cross-section
        const normR = clamp01((geom.radial / effectiveRadius + 1) * 0.5);
        const sheen = Math.exp(-((normR - 0.3) ** 2) / 0.055);
        const rib = 0.5 + 0.5 * Math.cos((geom.s / RING_PERIOD) * 2 * Math.PI);

        // Charcoal rubber base (#28302E) with subtle rib + cylindrical sheen
        let r = 34 + sheen * 22 + rib * 8;
        let g = 42 + sheen * 26 + rib * 9;
        let b = 40 + sheen * 24 + rib * 9;

        // Bioluminescent cyan ring band (#45D8E8 + #9AF2FC highlight)
        const bandMask = 1 - smoothstep(RING_HALF_LEN - 0.9, RING_HALF_LEN + 0.5, ringDist);
        if (bandMask > 0.01) {
          const bandCore = Math.exp(-((normR - 0.38) ** 2) / 0.14);
          const br = 54 + bandCore * 82;
          const bg = 198 + bandCore * 46;
          const bb = 216 + bandCore * 38;
          r = r * (1 - bandMask) + br * bandMask;
          g = g * (1 - bandMask) + bg * bandMask;
          b = b * (1 - bandMask) + bb * bandMask;
        }

        // Ink outline (#1E2523)
        const ir = 26;
        const ig = 33;
        const ib = 31;
        const fr = Math.round(r * (1 - isInk) + ir * isInk);
        const fg = Math.round(g * (1 - isInk) + ig * isInk);
        const fb = Math.round(b * (1 - isInk) + ib * isInk);

        blendPixel(img, ox + lx, ly, fr, fg, fb, bodyAlpha);
      }

      // Compact silver-grey metal hose collar inside half-segment ending right at tile center (col 6..9)
      if (col >= 6 && geom.clampPos !== undefined) {
        const halfClampLen = 4.6;
        const halfClampRad = HOSE_RADIUS + 2.4;
        const axial = Math.abs(geom.clampPos);
        const radialAbs = Math.abs(geom.radial);
        if (axial <= halfClampLen + 1.5 && radialAbs <= halfClampRad + 1.5) {
          const boxDist = Math.max(axial - halfClampLen, radialAbs - halfClampRad);
          const clampAlpha = 1 - smoothstep(-0.2, 0.9, boxDist);
          if (clampAlpha > 0.01) {
            const border = smoothstep(-2.4, -0.7, boxDist);
            const normR = clamp01((geom.radial / halfClampRad + 1) * 0.5);
            const metalSheen = Math.exp(-((normR - 0.32) ** 2) / 0.08);
            const mr = Math.round((132 + metalSheen * 58) * (1 - border) + 28 * border);
            const mg = Math.round((142 + metalSheen * 56) * (1 - border) + 35 * border);
            const mb = Math.round((139 + metalSheen * 54) * (1 - border) + 33 * border);
            blendPixel(img, ox + lx, ly, mr, mg, mb, clampAlpha);
          }
        }
      }
    }
  }
}

function main() {
  const img = createImage(CELL * 10, CELL, [0, 0, 0, 0]);
  for (let col = 0; col < 10; col++) {
    renderHoseTile(img, col);
  }
  writePng(OUT_PATH, img.width, img.height, img.data);
  console.log(`Generated Route B umbilical hose (${img.width}x${img.height}) -> ${OUT_PATH}`);
}

main();
