import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createImage,
  readPng,
  writePng,
  resizeBilinear,
  resizeBoxArea,
  decontaminateEdges,
  analyzeValueHierarchy,
  adjustLuminanceContrast,
  extractEmissiveMask,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const EMISSIVE_PREVIEW_DIR = path.join(ROOT, 'tools/art/out/emissive_preview');

function setPixel(img, x, y, [r, g, b, a = 255]) {
  const p = (y * img.width + x) * 4;
  img.data[p] = r;
  img.data[p + 1] = g;
  img.data[p + 2] = b;
  img.data[p + 3] = a;
}

function getPixel(img, x, y) {
  const p = (y * img.width + x) * 4;
  return [img.data[p], img.data[p + 1], img.data[p + 2], img.data[p + 3]];
}

function fillRect(img, x0, y0, w, h, rgba) {
  for (let y = y0; y < y0 + h; y++) {
    for (let x = x0; x < x0 + w; x++) {
      if (x >= 0 && y >= 0 && x < img.width && y < img.height) {
        setPixel(img, x, y, rgba);
      }
    }
  }
}

function runSelfTest() {
  const results = [];
  const runCase = (name, fn) => {
    fn();
    results.push(`PASS: ${name}`);
  };

  runCase('resizeBoxArea downsampling averages checkerboard & preserves premultiplied alpha', () => {
    const checker = createImage(8, 8, [0, 0, 0, 255]);
    for (let y = 0; y < 8; y++) {
      for (let x = 0; x < 8; x++) {
        const v = ((x + y) & 1) ? 255 : 0;
        setPixel(checker, x, y, [v, v, v, 255]);
      }
    }
    const down = resizeBoxArea(checker, 2, 2);
    assert.equal(down.width, 2);
    assert.equal(down.height, 2);
    for (let y = 0; y < 2; y++) {
      for (let x = 0; x < 2; x++) {
        const [r, g, b, a] = getPixel(down, x, y);
        assert.ok(r >= 126 && r <= 129, `expected ~128 gray, got ${r}`);
        assert.equal(r, g);
        assert.equal(g, b);
        assert.equal(a, 255);
      }
    }

    // Non-integer ratio uniformity check
    const uniform = createImage(5, 5, [100, 150, 200, 255]);
    const fracDown = resizeBoxArea(uniform, 3, 3);
    const [ur, ug, ub, ua] = getPixel(fracDown, 1, 1);
    assert.deepEqual([ur, ug, ub, ua], [100, 150, 200, 255]);

    // Premultiplied alpha: transparent red [255,0,0,0] above opaque blue [0,0,255,255]
    const alphaTest = createImage(4, 4, [255, 0, 0, 0]);
    fillRect(alphaTest, 0, 2, 4, 2, [0, 0, 255, 255]);
    const alphaDown = resizeBoxArea(alphaTest, 2, 1);
    const [ar, ag, ab, aa] = getPixel(alphaDown, 0, 0);
    assert.equal(ar, 0, 'transparent red must not bleed into blue');
    assert.equal(ag, 0);
    assert.equal(ab, 255);
    assert.ok(aa >= 127 && aa <= 128, `expected alpha ~128, got ${aa}`);

    // Upsampling fallback matches resizeBilinear
    const small = createImage(4, 4, [40, 80, 120, 255]);
    setPixel(small, 2, 2, [200, 100, 50, 255]);
    const upBox = resizeBoxArea(small, 8, 8);
    const upBil = resizeBilinear(small, 8, 8);
    assert.deepEqual(upBox.data, upBil.data);
  });

  runCase('decontaminateEdges drops dust, un-premultiplies white bleed, and pulls bright fringe', () => {
    const img = createImage(12, 12, [0, 0, 0, 0]);
    // Interior solid charcoal ink block (#28302E)
    fillRect(img, 4, 4, 4, 4, [40, 48, 46, 255]);
    // Stray dust (alpha <= 14)
    setPixel(img, 1, 1, [255, 255, 255, 10]);
    // White-premultiplied semi-transparent ink edge (a=128 over white bg)
    // orig = 0.502 * 40 + 0.498 * 255 ≈ 148, 0.502 * 48 + 0.498 * 255 ≈ 152, 0.502 * 46 + 0.498 * 255 ≈ 151
    setPixel(img, 3, 5, [148, 152, 151, 128]);
    // Residual high-brightness fringe pixel bordering transparency
    setPixel(img, 8, 5, [235, 235, 235, 200]);

    const clean = decontaminateEdges(img);
    assert.equal(getPixel(clean, 1, 1)[3], 0, 'stray dust should be dropped');

    const [sr, sg, sb, sa] = getPixel(clean, 3, 5);
    assert.equal(sa, 128);
    assert.ok(sr <= 50 && sg <= 56 && sb <= 54, `expected ink recovery near [40,48,46], got [${sr},${sg},${sb}]`);

    const [fr, fg, fb] = getPixel(clean, 8, 5);
    assert.ok(fr <= 115 && fg <= 115 && fb <= 115, `expected bright fringe pulled toward ink, got [${fr},${fg},${fb}]`);

    assert.deepEqual(getPixel(clean, 5, 5), [40, 48, 46, 255], 'interior opaque ink preserved');
  });

  runCase('analyzeValueHierarchy validates pass/fail across backdrop, obstacle, floor, and entity', () => {
    // Backdrop: 20-35%
    const bgPass = analyzeValueHierarchy(createImage(8, 8, [70, 74, 72, 255]), 'backdrop');
    assert.equal(bgPass.pass, true, `backdrop pass failed: ${bgPass.issues}`);
    const bgFail = analyzeValueHierarchy(createImage(8, 8, [180, 180, 180, 255]), 'backdrop');
    assert.equal(bgFail.pass, false);

    // Obstacle: 30-45%
    const obsPass = analyzeValueHierarchy(createImage(8, 8, [96, 98, 92, 255]), 'obstacle');
    assert.equal(obsPass.pass, true, `obstacle pass failed: ${obsPass.issues}`);
    const obsFail = analyzeValueHierarchy(createImage(8, 8, [185, 190, 180, 255]), 'obstacle');
    assert.equal(obsFail.pass, false);

    // Floor: mean 65-75% and stdPct < 12%
    const floorPassImg = createImage(8, 8, [175, 180, 170, 255]);
    fillRect(floorPassImg, 0, 0, 4, 8, [168, 174, 164, 255]);
    const floorPass = analyzeValueHierarchy(floorPassImg, 'floor');
    assert.equal(floorPass.pass, true, `floor pass failed: ${floorPass.issues}`);
    assert.equal(floorPass.internalContrastPct, floorPass.stdPct);

    const floorFailMean = analyzeValueHierarchy(createImage(8, 8, [100, 100, 100, 255]), 'floor');
    assert.equal(floorFailMean.pass, false);

    const floorHighContrastImg = createImage(8, 8, [120, 120, 120, 255]);
    fillRect(floorHighContrastImg, 0, 0, 4, 8, [235, 235, 235, 255]);
    const floorFailContrast = analyzeValueHierarchy(floorHighContrastImg, 'floor');
    assert.ok(floorFailContrast.meanPct >= 65 && floorFailContrast.meanPct <= 75);
    assert.ok(floorFailContrast.internalContrastPct >= 12);
    assert.equal(floorFailContrast.pass, false);

    // Entity: high contrast within 20-95%
    const entityPassImg = createImage(10, 10, [0, 0, 0, 0]);
    fillRect(entityPassImg, 1, 1, 8, 8, [240, 226, 208, 255]); // warm cream ~89%
    fillRect(entityPassImg, 1, 1, 8, 2, [40, 48, 46, 255]); // charcoal ink ~18%
    fillRect(entityPassImg, 3, 4, 4, 3, [69, 216, 232, 255]); // #45D8E8 cyan
    const entityPass = analyzeValueHierarchy(entityPassImg, 'entity');
    assert.equal(entityPass.pass, true, `entity pass failed: ${entityPass.issues}`);

    const entityFailFlat = analyzeValueHierarchy(createImage(8, 8, [128, 128, 128, 255]), 'entity');
    assert.equal(entityFailFlat.pass, false);
  });

  runCase('adjustLuminanceContrast shifts mean and contrast while preserving hue & alpha', () => {
    const src = createImage(8, 8, [90, 120, 85, 255]);
    fillRect(src, 0, 0, 4, 8, [105, 138, 98, 255]);
    setPixel(src, 0, 0, [90, 120, 85, 180]);

    const adjusted = adjustLuminanceContrast(src, { targetMeanPct: 70, contrastScale: 0.7 });
    const qa = analyzeValueHierarchy(adjusted, 'floor');
    assert.ok(qa.meanPct >= 68.5 && qa.meanPct <= 71.5, `expected adjusted mean ~70%, got ${qa.meanPct.toFixed(2)}%`);
    assert.equal(qa.pass, true, `expected adjusted floor to pass: ${qa.issues}`);

    const [r, g, b, a] = getPixel(adjusted, 6, 6);
    assert.equal(a, 255);
    assert.ok(g > r && r >= b, `expected green-dominant hue preserved, got [${r},${g},${b}]`);
    assert.equal(getPixel(adjusted, 0, 0)[3], 180, 'semi-transparent alpha must be preserved');
  });

  runCase('extractEmissiveMask isolates #45D8E8 cyan and rejects #6E7674 & #F0928E', () => {
    const img = createImage(12, 4, [0, 0, 0, 0]);
    fillRect(img, 0, 0, 2, 4, [69, 216, 232, 255]);   // #45D8E8 bioluminescent cyan
    fillRect(img, 2, 0, 2, 4, [110, 118, 116, 255]); // #6E7674 slate gray
    fillRect(img, 4, 0, 2, 4, [240, 146, 142, 255]); // #F0928E coral pink
    fillRect(img, 6, 0, 2, 4, [40, 48, 46, 255]);    // #28302E charcoal ink
    fillRect(img, 8, 0, 2, 4, [255, 255, 255, 255]); // pure white
    fillRect(img, 10, 0, 2, 4, [69, 216, 232, 12]);  // low-alpha cyan dust

    const mask = extractEmissiveMask(img);
    const cyanPx = getPixel(mask, 0, 1);
    assert.ok(cyanPx[0] >= 240 && cyanPx[0] === cyanPx[1] && cyanPx[1] === cyanPx[2] && cyanPx[2] === cyanPx[3],
      `expected strong RGBA grayscale intensity for #45D8E8, got [${cyanPx}]`);
    assert.deepEqual(getPixel(mask, 2, 1), [0, 0, 0, 0], '#6E7674 slate gray must be rejected');
    assert.deepEqual(getPixel(mask, 4, 1), [0, 0, 0, 0], '#F0928E coral pink must be rejected');
    assert.deepEqual(getPixel(mask, 6, 1), [0, 0, 0, 0], '#28302E charcoal ink must be rejected');
    assert.deepEqual(getPixel(mask, 8, 1), [0, 0, 0, 0], '#FFFFFF white must be rejected');
    assert.deepEqual(getPixel(mask, 10, 1), [0, 0, 0, 0], 'low-alpha dust must be rejected');
  });

  for (const line of results) {
    console.log(line);
  }
  console.log(`Self-test summary: ${results.length}/${results.length} passed.`);
}

function collectScanTargets() {
  const targets = [];

  const grassPath = path.join(ROOT, 'Art/Tiles/TILE_Grass_Blob47_01.png');
  if (fs.existsSync(grassPath)) targets.push({ file: grassPath, category: 'floor', emitMask: false });

  const wallPath = path.join(ROOT, 'Art/Tiles/TILE_Wall_Blob47__01.png');
  if (fs.existsSync(wallPath)) targets.push({ file: wallPath, category: 'obstacle', emitMask: false });

  const spritesDir = path.join(ROOT, 'Art/Sprites');
  if (fs.existsSync(spritesDir)) {
    const spriteFiles = fs
      .readdirSync(spritesDir)
      .filter((f) => f.toLowerCase().endsWith('.png'))
      .sort();
    for (const f of spriteFiles) {
      targets.push({ file: path.join(spritesDir, f), category: 'entity', emitMask: true });
    }
  }

  const bgPath = path.join(ROOT, 'Art/Backdrops/BG.png');
  if (fs.existsSync(bgPath)) targets.push({ file: bgPath, category: 'backdrop', emitMask: false });

  return targets;
}

function scanArt({ emitMasks = false, strict = false } = {}) {
  const targets = collectScanTargets();
  if (targets.length === 0) {
    console.log('No target Art assets found to scan.');
    return;
  }

  let passCount = 0;
  let warnCount = 0;

  for (const target of targets) {
    const rel = path.relative(ROOT, target.file).replaceAll('\\', '/');
    const img = readPng(target.file);
    const qa = analyzeValueHierarchy(img, target.category);
    if (qa.pass) passCount++;
    else warnCount++;

    const tag = qa.pass ? 'PASS' : 'WARN';
    const issueStr = qa.issues.length > 0 ? ` | issues: ${qa.issues.join('; ')}` : '';
    console.log(
      `[${tag}] ${rel} (${qa.category}) ${img.width}x${img.height} px=${qa.count} ` +
        `mean=${qa.meanPct.toFixed(1)}% std=${qa.stdPct.toFixed(1)}% ` +
        `p10..p90=${qa.p10Pct.toFixed(1)}..${qa.p90Pct.toFixed(1)}% range=${qa.dynamicRangePct.toFixed(1)}%${issueStr}`
    );

    if (emitMasks && target.emitMask) {
      const mask = extractEmissiveMask(img);
      let activePx = 0;
      for (let i = 3; i < mask.data.length; i += 4) {
        if (mask.data[i] > 0) activePx++;
      }
      const base = path.basename(target.file, '.png');
      const outPath = path.join(EMISSIVE_PREVIEW_DIR, `${base}_emissive.png`);
      writePng(outPath, mask.width, mask.height, mask.data);
      const pct = qa.count > 0 ? ((activePx / qa.count) * 100).toFixed(2) : '0.00';
      console.log(`  -> emissive mask: ${activePx} active px (${pct}% of opaque) -> ${path.relative(ROOT, outPath).replaceAll('\\', '/')}`);
    }
  }

  console.log(`Art scan summary: ${passCount} passed, ${warnCount} warned (${targets.length} total).`);
  if (strict && warnCount > 0) {
    process.exitCode = 1;
  }
}

function parseArgs(argv) {
  const opts = {
    selfTest: false,
    scanArt: false,
    emitMasks: false,
    strict: false,
  };
  for (const arg of argv) {
    if (arg === '--self-test') opts.selfTest = true;
    else if (arg === '--scan-art') opts.scanArt = true;
    else if (arg === '--emit-masks') opts.emitMasks = true;
    else if (arg === '--strict') opts.strict = true;
    else if (arg === '--help' || arg === '-h') {
      console.log('Usage: node tools/art/inspect_art_assets.mjs [--self-test] [--scan-art] [--emit-masks] [--strict]');
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  if (!opts.selfTest && !opts.scanArt) {
    opts.selfTest = true;
  }
  return opts;
}

function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.selfTest) {
    runSelfTest();
  }
  if (opts.scanArt) {
    scanArt({ emitMasks: opts.emitMasks, strict: opts.strict });
  }
}

try {
  main();
} catch (err) {
  console.error('inspect_art_assets FAILED:', err);
  process.exit(1);
}
