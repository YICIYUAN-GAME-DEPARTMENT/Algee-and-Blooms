const statusEl = document.getElementById('status');
const summaryEl = document.getElementById('summary');
const rawEl = document.getElementById('raw');
const seedEl = document.getElementById('seed');
const tierEl = document.getElementById('tier');
const modelEl = document.getElementById('model');
const genBtn = document.getElementById('btn-gen');
const benchBtn = document.getElementById('btn-bench');

const worker = new Worker('./worker.mjs', { type: 'module' });
let reqSeq = 0;
const pending = new Map();

worker.onmessage = (event) => {
  const { id, ok, result, error } = event.data;
  const waiter = pending.get(id);
  if (!waiter) return;
  pending.delete(id);
  if (ok) waiter.resolve(result);
  else waiter.reject(new Error(error));
};

function callWorker(type, payload = {}) {
  const id = ++reqSeq;
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    worker.postMessage({ id, type, payload });
  });
}

async function init() {
  const t0 = performance.now();
  try {
    const info = await callWorker('init');
    const loadMs = (performance.now() - t0).toFixed(1);
    statusEl.textContent = `WASM 已就绪（GeneratorVersion v${info.version}，初始化耗时 ${loadMs} ms）`;
    genBtn.disabled = false;
    benchBtn.disabled = false;
  } catch (err) {
    statusEl.textContent = `WASM 初始化失败: ${err.message}`;
  }
}

genBtn.addEventListener('click', async () => {
  genBtn.disabled = true;
  benchBtn.disabled = true;
  statusEl.textContent = '正在生成中…';
  const t0 = performance.now();
  try {
    const res = await callWorker('generate', {
      seed: Number(seedEl.value || 1001),
      tier: tierEl.value,
      model: modelEl.value,
      budgetTier: 'loading',
    });
    const roundTripMs = (performance.now() - t0).toFixed(1);
    statusEl.textContent = `完成（ok=${res.ok}，WASM内部 ${res.elapsed_ms} ms，含Worker往返 ${roundTripMs} ms）`;
    summaryEl.textContent = JSON.stringify({
      ok: res.ok,
      seed: res.seed,
      tier: res.tier,
      model: res.model,
      generation_mode: res.generation_mode,
      template_id: res.template_id,
      steps: res.steps,
      score: res.score,
      score_tier: res.score_tier,
      tags: res.tags,
      attempts: res.attempts,
      elapsed_ms: res.elapsed_ms,
      reason: res.reason,
    }, null, 2);
    rawEl.textContent = JSON.stringify(res, null, 2);
  } catch (err) {
    statusEl.textContent = `生成报错: ${err.message}`;
  } finally {
    genBtn.disabled = false;
    benchBtn.disabled = false;
  }
});

benchBtn.addEventListener('click', async () => {
  genBtn.disabled = true;
  benchBtn.disabled = true;
  const rows = [];
  const seedBase = Number(seedEl.value || 1001);
  try {
    for (const tier of ['easy', 'normal', 'hard']) {
      statusEl.textContent = `基准测试中：${tier}…`;
      const res = await callWorker('generate', {
        seed: seedBase,
        tier,
        model: modelEl.value,
        budgetTier: 'loading',
      });
      rows.push({
        tier,
        ok: res.ok,
        steps: res.steps,
        score: res.score,
        score_tier: res.score_tier,
        elapsed_ms: res.elapsed_ms,
        attempts: res.attempts,
        reason: res.reason,
      });
    }
    statusEl.textContent = '基准测试完成';
    summaryEl.textContent = JSON.stringify(rows, null, 2);
    rawEl.textContent = JSON.stringify(rows, null, 2);
  } catch (err) {
    statusEl.textContent = `基准测试报错: ${err.message}`;
  } finally {
    genBtn.disabled = false;
    benchBtn.disabled = false;
  }
});

init();
