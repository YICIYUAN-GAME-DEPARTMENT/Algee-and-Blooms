import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { onRequestPost } from '../functions/api/telemetry.js';

function createMockD1() {
  const rows = [];
  const seenIds = new Set();
  return {
    rows,
    prepare(sql) {
      return {
        sql,
        args: [],
        bind(...args) {
          this.args = args;
          return this;
        },
      };
    },
    async batch(stmts) {
      for (const stmt of stmts) {
        const eventId = stmt.args[0];
        if (!seenIds.has(eventId)) {
          seenIds.add(eventId);
          rows.push({
            event_id: stmt.args[0],
            schema_version: stmt.args[1],
            event_name: stmt.args[2],
            ts: stmt.args[3],
            session_id: stmt.args[4],
            install_id: stmt.args[5],
            attempt_id: stmt.args[6],
            generator_version: stmt.args[7],
            mode: stmt.args[8],
            seed: stmt.args[9],
            tier: stmt.args[10],
            algorithm_score: stmt.args[11],
            player_score: stmt.args[12],
            steps: stmt.args[13],
            result: stmt.args[14],
            payload_json: stmt.args[15],
          });
        }
      }
      return stmts.map(() => ({ success: true }));
    },
  };
}

function makeEvent(overrides = {}) {
  return {
    schema: 3,
    event: 'rating_submitted',
    event_id: '11111111-1111-4111-8111-111111111111',
    ts: '2026-12-13T12:00:00.000Z',
    session_id: '22222222-2222-4222-8222-222222222222',
    install_id: '33333333-3333-4333-8333-333333333333',
    build: { app: 'algee-blooms-web', generator_version: 30 },
    data: {
      attempt_id: '44444444-4444-4444-8444-444444444444',
      score: 50,
      confidence: 'medium',
      notes: '第3步的截断很巧妙',
      skipped: false,
    },
    level: {
      attempt_id: '44444444-4444-4444-8444-444444444444',
      mode: 'generated',
      seed: 1001,
      tier: 'normal',
      algorithm_score: 44,
    },
    ...overrides,
  };
}

function makeRequest(body, { origin = 'https://demo.example.com', headers = {} } = {}) {
  const text = typeof body === 'string' ? body : JSON.stringify(body);
  return new Request('https://demo.example.com/api/telemetry', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(origin ? { Origin: origin } : {}),
      ...headers,
    },
    body: text,
  });
}

// 1. 合法批量写入与幂等去重
{
  const db = createMockD1();
  const evt1 = makeEvent();
  const evt2 = makeEvent({
    event: 'level_end',
    event_id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    data: { attempt_id: '44444444-4444-4444-8444-444444444444', result: 'win', completed: true, steps: 26, player_route: 'SSW' },
  });
  const res = await onRequestPost({
    request: makeRequest({ events: [evt1, evt2, evt1] }),
    env: { TELEMETRY_DB: db },
  });
  assert.equal(res.status, 202);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.accepted, 3);
  assert.equal(db.rows.length, 2, '重复 event_id 应被去重');
  assert.equal(db.rows[0].player_score, 50);
  assert.equal(db.rows[1].steps, 26);

  // 验证 export_d1_jsonl.mjs 转换与 Schema v3 一致性
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ab-d1-'));
  const d1Json = path.join(tmpDir, 'd1.json');
  const outJsonl = path.join(tmpDir, 'out.jsonl');
  fs.writeFileSync(d1Json, JSON.stringify([{ results: db.rows }]));
  execFileSync(process.execPath, ['tools/export_d1_jsonl.mjs', d1Json, outJsonl], {
    cwd: path.resolve(import.meta.dirname, '..'),
  });
  const lines = fs.readFileSync(outJsonl, 'utf8').trim().split('\n').map((l) => JSON.parse(l));
  assert.equal(lines.length, 2);
  assert.equal(lines[0].schema, 3);
  assert.equal(lines[0].data.notes, '第3步的截断很巧妙');
  fs.rmSync(tmpDir, { recursive: true, force: true });
}

// 2. 拒绝非法 schema
{
  const db = createMockD1();
  const res = await onRequestPost({
    request: makeRequest(makeEvent({ schema: 2 })),
    env: { TELEMETRY_DB: db },
  });
  assert.equal(res.status, 400);
}

// 3. 拒绝跨 Origin
{
  const db = createMockD1();
  const res = await onRequestPost({
    request: makeRequest(makeEvent(), { origin: 'https://evil.example.org' }),
    env: { TELEMETRY_DB: db },
  });
  assert.equal(res.status, 403);
}

// 4. 拒绝超过 32KB 请求体
{
  const db = createMockD1();
  const huge = JSON.stringify({ events: [makeEvent({ data: { notes: 'x'.repeat(35000) } })] });
  const res = await onRequestPost({
    request: makeRequest(huge),
    env: { TELEMETRY_DB: db },
  });
  assert.equal(res.status, 413);
}

// 5. 未绑定数据库返回 503
{
  const res = await onRequestPost({
    request: makeRequest(makeEvent()),
    env: {},
  });
  assert.equal(res.status, 503);
}

console.log('telemetry_function_test: 全部断言通过 (5/5)');
