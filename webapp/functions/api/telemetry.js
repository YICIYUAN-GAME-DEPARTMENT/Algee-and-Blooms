/**
 * Cloudflare Pages Function: POST /api/telemetry
 * 接收前端 Schema v3 游玩事件与主观评分，校验后写入 Cloudflare D1 (env.TELEMETRY_DB)。
 */

const MAX_BODY_BYTES = 32 * 1024;
const MAX_BATCH = 20;
const ALLOWED_EVENTS = new Set([
  'session_start',
  'level_start',
  'level_end',
  'rating_submitted',
]);

function jsonResponse(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
    },
  });
}

function isSameOrigin(request) {
  const origin = request.headers.get('Origin');
  if (!origin) return true;
  try {
    const reqUrl = new URL(request.url);
    const oriUrl = new URL(origin);
    return reqUrl.origin === oriUrl.origin;
  } catch {
    return false;
  }
}

function clipStr(value, maxLen) {
  if (value === undefined || value === null) return '';
  return String(value).slice(0, maxLen);
}

function validateEvent(evt) {
  if (!evt || typeof evt !== 'object' || Array.isArray(evt)) {
    return '事件必须是对象';
  }
  if (evt.schema !== 3) {
    return '仅支持 schema === 3';
  }
  if (!ALLOWED_EVENTS.has(evt.event)) {
    return `不支持的事件类型: ${clipStr(evt.event, 32)}`;
  }
  if (typeof evt.event_id !== 'string' || evt.event_id.length < 8 || evt.event_id.length > 64) {
    return 'event_id 非法';
  }
  if (typeof evt.session_id !== 'string' || evt.session_id.length < 8 || evt.session_id.length > 64) {
    return 'session_id 非法';
  }
  if (typeof evt.install_id !== 'string' || evt.install_id.length < 8 || evt.install_id.length > 64) {
    return 'install_id 非法';
  }
  if (typeof evt.ts !== 'string' || evt.ts.length > 48) {
    return 'ts 非法';
  }
  if (!evt.data || typeof evt.data !== 'object' || Array.isArray(evt.data)) {
    return 'data 必须是对象';
  }
  if (evt.event === 'level_end' && typeof evt.data.player_route === 'string' && evt.data.player_route.length > 512) {
    return 'player_route 超长';
  }
  if (evt.event === 'rating_submitted') {
    const score = Number(evt.data.score);
    if (!Number.isFinite(score) || score < -1 || score > 100) {
      return 'rating score 超出范围';
    }
    if (typeof evt.data.notes === 'string' && evt.data.notes.length > 300) {
      return 'rating notes 超长';
    }
  }
  return null;
}

function extractRow(evt) {
  const lvl = evt.level && typeof evt.level === 'object' ? evt.level : {};
  const data = evt.data;
  const attemptId = clipStr(lvl.attempt_id || data.attempt_id || '', 64);
  const mode = clipStr(lvl.mode || '', 24);
  const seed = Number.isFinite(Number(lvl.seed)) ? Math.trunc(Number(lvl.seed)) : 0;
  const tier = clipStr(lvl.tier || '', 24);
  const algoScore = Number.isFinite(Number(lvl.algorithm_score)) ? Math.trunc(Number(lvl.algorithm_score)) : null;
  const playerScore = evt.event === 'rating_submitted' && Number.isFinite(Number(data.score))
    ? Math.trunc(Number(data.score))
    : null;
  const steps = evt.event === 'level_end' && Number.isFinite(Number(data.steps))
    ? Math.trunc(Number(data.steps))
    : null;
  const result = evt.event === 'level_end' ? clipStr(data.result || '', 24) : '';
  const generatorVersion = Number.isFinite(Number(evt.build?.generator_version))
    ? Math.trunc(Number(evt.build.generator_version))
    : 0;

  return {
    event_id: clipStr(evt.event_id, 64),
    schema_version: 3,
    event_name: evt.event,
    ts: clipStr(evt.ts, 48),
    session_id: clipStr(evt.session_id, 64),
    install_id: clipStr(evt.install_id, 64),
    attempt_id: attemptId,
    generator_version: generatorVersion,
    mode,
    seed,
    tier,
    algorithm_score: algoScore,
    player_score: playerScore,
    steps,
    result,
    payload_json: JSON.stringify(evt),
  };
}

export async function onRequestPost(context) {
  const { request, env } = context;

  if (!isSameOrigin(request)) {
    return jsonResponse({ ok: false, error: '禁止跨源提交' }, 403);
  }

  const contentLength = Number(request.headers.get('Content-Length') || 0);
  if (contentLength > MAX_BODY_BYTES) {
    return jsonResponse({ ok: false, error: '请求体过大' }, 413);
  }

  let rawText = '';
  try {
    rawText = await request.text();
  } catch {
    return jsonResponse({ ok: false, error: '读取请求失败' }, 400);
  }

  if (new TextEncoder().encode(rawText).byteLength > MAX_BODY_BYTES) {
    return jsonResponse({ ok: false, error: '请求体超过 32KB 上限' }, 413);
  }

  let body;
  try {
    body = JSON.parse(rawText);
  } catch {
    return jsonResponse({ ok: false, error: '非法 JSON' }, 400);
  }

  const list = Array.isArray(body?.events) ? body.events : [body];
  if (list.length === 0 || list.length > MAX_BATCH) {
    return jsonResponse({ ok: false, error: `事件数量需在 1..${MAX_BATCH} 之间` }, 400);
  }

  const rows = [];
  for (let i = 0; i < list.length; i++) {
    const err = validateEvent(list[i]);
    if (err) {
      return jsonResponse({ ok: false, error: `第 ${i} 条事件无效: ${err}` }, 400);
    }
    rows.push(extractRow(list[i]));
  }

  if (!env?.TELEMETRY_DB) {
    return jsonResponse({ ok: false, error: '未绑定 D1 数据库 TELEMETRY_DB' }, 503);
  }

  const sql = `
    INSERT OR IGNORE INTO telemetry_events (
      event_id, schema_version, event_name, ts, session_id, install_id,
      attempt_id, generator_version, mode, seed, tier,
      algorithm_score, player_score, steps, result, payload_json
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `;

  try {
    const stmts = rows.map((r) =>
      env.TELEMETRY_DB.prepare(sql).bind(
        r.event_id,
        r.schema_version,
        r.event_name,
        r.ts,
        r.session_id,
        r.install_id,
        r.attempt_id,
        r.generator_version,
        r.mode,
        r.seed,
        r.tier,
        r.algorithm_score,
        r.player_score,
        r.steps,
        r.result,
        r.payload_json,
      ),
    );
    await env.TELEMETRY_DB.batch(stmts);
    return jsonResponse({ ok: true, accepted: rows.length }, 202);
  } catch (err) {
    return jsonResponse(
      { ok: false, error: err instanceof Error ? err.message : '写入数据库失败' },
      500,
    );
  }
}
