/**
 * 将 C# 生成器返回的 LevelSpec + 元数据转换为 Renderer 与 RuleState 可直接消费的关卡对象。
 * 保持与 export_levels.mjs / Level.gd 完全一致的 47-blob 贴边与相机居中缩放。
 */

const CELL = 32;
const BLOB_DIRS = [
  [-1, -1],
  [0, -1],
  [1, -1],
  [-1, 0],
  [1, 0],
  [-1, 1],
  [0, 1],
  [1, 1],
];
const BLOB_CORNER_GATES = [
  [0, 1, 3],
  [2, 1, 4],
  [5, 3, 6],
  [7, 4, 6],
];

function keyOf(x, y) {
  return `${x},${y}`;
}

function blobMask(set, x, y) {
  let mask = 0;
  for (let i = 0; i < BLOB_DIRS.length; i++) {
    const [dx, dy] = BLOB_DIRS[i];
    if (set.has(keyOf(x + dx, y + dy))) mask |= 1 << i;
  }
  for (const [corner, sideA, sideB] of BLOB_CORNER_GATES) {
    if ((mask >> corner) & 1) {
      if (!((mask >> sideA) & 1) || !((mask >> sideB) & 1)) mask &= ~(1 << corner);
    }
  }
  return mask;
}

function paintBlobLayer(cells, maskToCol) {
  const set = new Set(cells.map(([x, y]) => keyOf(x, y)));
  const out = [];
  for (const [x, y] of cells) {
    const col = maskToCol.get(blobMask(set, x, y)) ?? 0;
    out.push({ x, y, col });
  }
  return out;
}

export function computeFittedView(level, bundle, cssWidth = 1280, cssHeight = 720) {
  const [vw, vh] = bundle.viewport;
  const bgImg = bundle.bgSize ?? [1280, 720];
  const bounds = level._bounds;
  if (!bounds) return level.view;

  const boardW = bounds.width * CELL;
  const boardH = bounds.height * CELL;
  const portrait = cssHeight > cssWidth;
  const compact = cssWidth <= 640 || cssHeight <= 520;

  // 在逻辑视口 [vw, vh] 中预留顶部 HUD、底部操作/方向键与两侧边距
  const topPad = portrait ? 180 : compact ? 136 : 148;
  const bottomPad = portrait ? 230 : compact ? 150 : 120;
  const sidePad = portrait ? 68 : compact ? 84 : 130;

  const availW = Math.max(vw - sidePad * 2, 320);
  const availH = Math.max(vh - topPad - bottomPad, 240);
  const rawZoom = Math.min(availW / boardW, availH / boardH);
  const zoom = Math.min(3.4, Math.max(0.75, rawZoom));

  const centerX = (bounds.minX + bounds.width / 2) * CELL;
  const centerY = (bounds.minY + bounds.height / 2) * CELL;
  const yBias = (topPad - bottomPad) * 0.5;
  const camX = centerX;
  const camY = centerY - yBias / Math.max(zoom, 0.01);

  const visibleW = (vw / zoom) * 1.12;
  const visibleH = (vh / zoom) * 1.12;
  const bgScale = Math.max(visibleW / bgImg[0], visibleH / bgImg[1]);

  return {
    world: { position: [0, 0], scale: [1, 1] },
    camera: { position: [camX, camY], zoom: [zoom, zoom] },
    background: { position: [camX, camY], scale: [bgScale, bgScale] },
  };
}

export function specToWebLevel(genResult, bundle, cssWidth = 1280, cssHeight = 720) {
  const spec = typeof genResult.spec_json === 'string'
    ? JSON.parse(genResult.spec_json)
    : genResult.spec;

  const maskToCol = new Map(bundle.blob.mask_cols.map((mask, col) => [mask, col]));

  let floorCells = Array.isArray(spec.floor) ? spec.floor : [];
  if (floorCells.length === 0) {
    const ox = spec.origin?.[0] ?? 0;
    const oy = spec.origin?.[1] ?? 0;
    const w = Math.max(1, spec.width ?? 12);
    const h = Math.max(1, spec.height ?? 12);
    floorCells = [];
    for (let y = oy; y < oy + h; y++) {
      for (let x = ox; x < ox + w; x++) {
        floorCells.push([x, y]);
      }
    }
  }
  const obstacleCells = Array.isArray(spec.obstacles) ? spec.obstacles : [];
  const foods = Array.isArray(spec.foods) ? spec.foods : [];
  const mechCenters = Array.isArray(spec.mech_centers) ? spec.mech_centers : [];
  const mechLevels = Array.isArray(spec.mech_initial_levels) ? spec.mech_initial_levels : [];

  const allPoints = [
    ...floorCells,
    ...obstacleCells,
    spec.spawn,
    spec.goal,
    ...foods,
    ...mechCenters,
  ].filter((p) => Array.isArray(p) && p.length >= 2);

  let minX = 0;
  let minY = 0;
  let maxX = (spec.width ?? 12) - 1;
  let maxY = (spec.height ?? 12) - 1;
  if (allPoints.length > 0) {
    minX = allPoints[0][0];
    minY = allPoints[0][1];
    maxX = allPoints[0][0];
    maxY = allPoints[0][1];
    for (const [x, y] of allPoints) {
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
  }

  const tierLabel = {
    easy: '简单',
    normal: '普通',
    hard: '困难',
    expert: '专家',
  }[genResult.tier] ?? genResult.tier ?? '随机';

  const level = {
    id: `random:${genResult.seed}:${genResult.tier}`,
    isRandom: true,
    name: `${tierLabel} #${genResult.seed}`,
    _bounds: {
      minX,
      minY,
      width: Math.max(1, maxX - minX + 1),
      height: Math.max(1, maxY - minY + 1),
    },
    spec,
    layers: {
      ground: { cells: paintBlobLayer(floorCells, maskToCol) },
      obstacles: { cells: paintBlobLayer(obstacleCells, maskToCol) },
    },
    entities: {
      spawn: { cell: [...spec.spawn] },
      goal: { cell: [...spec.goal], offset: [0, -8] },
      foods: foods.map((cell) => ({ cell: [...cell] })),
      mechs: mechCenters.map((cell, i) => ({
        cell: [...cell],
        initialLevel: mechLevels[i] ?? 0,
      })),
    },
    generated: {
      seed: Number(genResult.seed),
      tier: String(genResult.tier || 'normal'),
      model: String(genResult.model || 'evolution'),
      generatorVersion: Number(genResult.generator_version || 30),
      generationMode: String(genResult.generation_mode || 'evolution'),
      templateId: String(genResult.template_id || ''),
      score: Number(genResult.score || 0),
      scoreTier: String(genResult.score_tier || ''),
      quality: Number(genResult.quality || 0),
      scoringVersion: Number(genResult.scoring_version || 5),
      tags: Array.isArray(genResult.tags) ? genResult.tags : [],
      features: genResult.features && typeof genResult.features === 'object' ? genResult.features : {},
      route: String(genResult.route || ''),
      steps: Number(genResult.steps || 0),
      targetSteps: Number(genResult.target_steps || 0),
      elapsedMs: Number(genResult.elapsed_ms || 0),
      fromCache: Boolean(genResult.from_cache),
    },
    view: null,
  };

  level.view = computeFittedView(level, bundle, cssWidth, cssHeight);
  return level;
}
