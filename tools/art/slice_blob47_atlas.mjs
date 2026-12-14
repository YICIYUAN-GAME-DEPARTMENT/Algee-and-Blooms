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
  resizeBoxArea,
  decontaminateEdges,
  analyzeValueHierarchy,
  extractEmissiveMask,
  blitAlpha,
  floodRemoveWhiteBg,
} from './png_lib.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_META = path.join(__dirname, 'out', 'blob47_skeleton_meta.json');

function parseArgs(argv) {
  const args = {
    meta: DEFAULT_META,
    cell: 96,
    baseOnly: false,
    offsetX: 0,
    offsetY: 0,
    scaleX: 1,
    scaleY: 1,
    removeWhite: 0,
    decontaminate: false,
    qaCategory: null,
    emissiveOut: null,
    rows: null,
    input: null,
    output: null,
    preview: null,
  };
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    const next = () => argv[++i];
    if (k === '--input') args.input = next();
    else if (k === '--rows') args.rows = next().split(',').map((s) => s.trim()).filter(Boolean);
    else if (k === '--output') args.output = next();
    else if (k === '--meta') args.meta = next();
    else if (k === '--cell') args.cell = parseInt(next(), 10);
    else if (k === '--base-only') args.baseOnly = true;
    else if (k === '--offset-x') args.offsetX = parseFloat(next());
    else if (k === '--offset-y') args.offsetY = parseFloat(next());
    else if (k === '--scale-x') args.scaleX = parseFloat(next());
    else if (k === '--scale-y') args.scaleY = parseFloat(next());
    else if (k === '--remove-white') args.removeWhite = parseInt(next(), 10);
    else if (k === '--decontaminate') args.decontaminate = true;
    else if (k === '--qa-category') args.qaCategory = next();
    else if (k === '--emissive-out') args.emissiveOut = next();
    else if (k === '--preview') args.preview = next();
    else throw new Error(`Unknown argument: ${k}`);
  }
  if (!args.output) throw new Error('Missing --output <atlas.png>');
  if (!args.input && (!args.rows || args.rows.length === 0)) {
    throw new Error('Provide --input <master.png> or --rows <r0.png,...>');
  }
  return args;
}

function sliceRowFromMaster(masterImg, meta, columns, args) {
  const expectedW = meta.gridWidth * meta.cellPx;
  const expectedH = meta.gridHeight * meta.cellPx;
  let img = masterImg;
  if (img.width !== expectedW || img.height !== expectedH) {
    img = resizeBoxArea(img, expectedW, expectedH);
  }
  if (args.removeWhite > 0) {
    img = floodRemoveWhiteBg(img, args.removeWhite, 18);
  }

  const rowTiles = [];
  const srcCellW = meta.cellPx * args.scaleX;
  const srcCellH = meta.cellPx * args.scaleY;
  const gridCenterX = expectedW * 0.5;
  const gridCenterY = expectedH * 0.5;

  for (const colInfo of columns) {
    const sx = Math.round(
      gridCenterX + (colInfo.x * meta.cellPx - gridCenterX) * args.scaleX + args.offsetX
    );
    const sy = Math.round(
      gridCenterY + (colInfo.y * meta.cellPx - gridCenterY) * args.scaleY + args.offsetY
    );
    let tile = crop(img, sx, sy, Math.round(srcCellW), Math.round(srcCellH));
    if (tile.width !== args.cell || tile.height !== args.cell) {
      tile = resizeBoxArea(tile, args.cell, args.cell);
    }
    if (args.decontaminate) {
      tile = decontaminateEdges(tile);
    }
    rowTiles.push(tile);
  }
  return rowTiles;
}

function renderPreview(atlas, cols, rowIdx, cellPx) {
  const gw = TEST_PREVIEW_GRID[0].length;
  const gh = TEST_PREVIEW_GRID.length;
  const preview = createImage(gw * cellPx, gh * cellPx, [42, 48, 45, 255]);

  const byMask = new Map();
  for (let c = 0; c < cols.length; c++) {
    const m = cols[c].mask;
    if (!byMask.has(m)) byMask.set(m, []);
    byMask.get(m).push(c);
  }

  for (let y = 0; y < gh; y++) {
    for (let x = 0; x < gw; x++) {
      if (!isFilled(TEST_PREVIEW_GRID, x, y)) continue;
      const mask = computeCanonicalMask(TEST_PREVIEW_GRID, x, y);
      const variants = byMask.get(mask);
      if (!variants || variants.length === 0) continue;
      let idx = 0;
      if (variants.length > 1) {
        const h = ((x * 73856093) ^ (y * 19349663)) | 0;
        idx = ((h % variants.length) + variants.length) % variants.length;
      }
      const col = variants[idx];
      const tile = crop(atlas, col * cellPx, rowIdx * cellPx, cellPx, cellPx);
      blitAlpha(preview, tile, x * cellPx, y * cellPx);
    }
  }
  return preview;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const meta = JSON.parse(fs.readFileSync(args.meta, 'utf8'));
  const columns = args.baseOnly ? meta.columns.slice(0, 47) : meta.columns;
  const rowPaths = args.rows ?? [args.input];

  const atlasW = columns.length * args.cell;
  const atlasH = rowPaths.length * args.cell;
  const atlas = createImage(atlasW, atlasH, [0, 0, 0, 0]);

  for (let r = 0; r < rowPaths.length; r++) {
    const master = readPng(rowPaths[r]);
    const tiles = sliceRowFromMaster(master, meta, columns, args);
    for (let c = 0; c < tiles.length; c++) {
      blitAlpha(atlas, tiles[c], c * args.cell, r * args.cell);
    }
  }

  writePng(args.output, atlasW, atlasH, atlas.data);
  const masksOut = `${args.output}.masks.json`;
  fs.writeFileSync(
    masksOut,
    JSON.stringify(
      {
        cell_px: args.cell,
        cols: columns.length,
        rows: rowPaths.length,
        col_masks: columns.map((c) => c.mask),
      },
      null,
      2
    ),
    'utf8'
  );

  if (args.preview) {
    const previewImg = renderPreview(atlas, columns, rowPaths.length - 1, args.cell);
    writePng(args.preview, previewImg.width, previewImg.height, previewImg.data);
  }

  console.log(
    `Sliced ${columns.length}x${rowPaths.length} atlas (${atlasW}x${atlasH}) -> ${args.output}`
  );

  if (args.qaCategory) {
    const qa = analyzeValueHierarchy(atlas, args.qaCategory);
    const status = qa.pass ? 'PASS' : 'WARN';
    const issueNote = qa.issues.length ? ` | issues: ${qa.issues.join('; ')}` : '';
    console.log(
      `[QA:${qa.category}] ${status} count=${qa.count} mean=${qa.meanPct.toFixed(1)}% std=${qa.stdPct.toFixed(1)}% p10=${qa.p10Pct.toFixed(1)}% p90=${qa.p90Pct.toFixed(1)}% range=${qa.dynamicRangePct.toFixed(1)}% target=(${qa.targetRange})${issueNote}`
    );
  }

  if (args.emissiveOut) {
    const mask = extractEmissiveMask(atlas);
    writePng(args.emissiveOut, mask.width, mask.height, mask.data);
    let activePx = 0;
    for (let i = 3; i < mask.data.length; i += 4) {
      if (mask.data[i] > 0) activePx++;
    }
    console.log(
      `[Emissive] ${activePx}/${mask.width * mask.height} active px -> ${args.emissiveOut}`
    );
  }
}

main();
