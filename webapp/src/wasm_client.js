/**
 * .NET WASM Worker 单例客户端 + IndexedDB 缓存 + 下一关后台预取管理器。
 * 全程运行在单线程 Web Worker 中，主线程零阻塞。
 */

const DB_NAME = 'algee_blooms_wasm_cache';
const STORE_NAME = 'generated_levels';
const MAX_CACHE_ENTRIES = 120;

class LevelCache {
  constructor() {
    this.memory = new Map();
    this.dbPromise = null;
  }

  async openDb() {
    if (typeof indexedDB === 'undefined') return null;
    if (!this.dbPromise) {
      this.dbPromise = new Promise((resolve) => {
        try {
          const req = indexedDB.open(DB_NAME, 1);
          req.onupgradeneeded = () => {
            const db = req.result;
            if (!db.objectStoreNames.contains(STORE_NAME)) {
              const store = db.createObjectStore(STORE_NAME, { keyPath: 'key' });
              store.createIndex('ts', 'ts', { unique: false });
            }
          };
          req.onsuccess = () => resolve(req.result);
          req.onerror = () => resolve(null);
        } catch {
          resolve(null);
        }
      });
    }
    return this.dbPromise;
  }

  async get(key) {
    if (this.memory.has(key)) return this.memory.get(key);
    const db = await this.openDb();
    if (!db) return null;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(STORE_NAME, 'readonly');
        const req = tx.objectStore(STORE_NAME).get(key);
        req.onsuccess = () => {
          const row = req.result;
          if (row?.value) {
            this.memory.set(key, row.value);
            resolve(row.value);
          } else {
            resolve(null);
          }
        };
        req.onerror = () => resolve(null);
      } catch {
        resolve(null);
      }
    });
  }

  async set(key, value) {
    this.memory.set(key, value);
    if (this.memory.size > MAX_CACHE_ENTRIES) {
      const oldest = this.memory.keys().next().value;
      if (oldest) this.memory.delete(oldest);
    }
    const db = await this.openDb();
    if (!db) return;
    try {
      const tx = db.transaction(STORE_NAME, 'readwrite');
      tx.objectStore(STORE_NAME).put({ key, value, ts: Date.now() });
    } catch {
      // 忽略配额或隐私模式异常
    }
  }
}

export class WasmClient {
  constructor() {
    this.worker = null;
    this.reqSeq = 0;
    this.pending = new Map();
    this.queue = Promise.resolve();
    this.initPromise = null;
    this.ready = false;
    this.generatorVersion = 30;
    this.cache = new LevelCache();
    this.solveCache = new Map();
    this.stateListeners = new Set();
  }

  onEngineState(listener) {
    this.stateListeners.add(listener);
    listener({
      ready: this.ready,
      loading: Boolean(this.initPromise && !this.ready),
      version: this.generatorVersion,
    });
    return () => this.stateListeners.delete(listener);
  }

  emitEngineState(loading, error = '') {
    const state = {
      ready: this.ready,
      loading,
      version: this.generatorVersion,
      error,
    };
    for (const listener of this.stateListeners) {
      listener(state);
    }
  }

  ensureWorker() {
    if (this.worker) return this.worker;
    const workerUrl = new URL('./wasm_worker.mjs', import.meta.url);
    this.worker = new Worker(workerUrl, { type: 'module' });
    this.worker.onmessage = (event) => {
      const { id, ok, result, error } = event.data;
      const waiter = this.pending.get(id);
      if (!waiter) return;
      this.pending.delete(id);
      if (ok) waiter.resolve(result);
      else waiter.reject(new Error(error || 'WASM Worker 调用失败'));
    };
    this.worker.onerror = (event) => {
      const err = new Error(event?.message || 'WASM Worker 运行异常');
      for (const waiter of this.pending.values()) {
        waiter.reject(err);
      }
      this.pending.clear();
      this.initPromise = null;
      this.ready = false;
      this.emitEngineState(false, err.message);
    };
    return this.worker;
  }

  callRaw(type, payload = {}) {
    const worker = this.ensureWorker();
    const id = ++this.reqSeq;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      worker.postMessage({ id, type, payload });
    });
  }

  enqueue(task) {
    const run = this.queue.then(task, task);
    this.queue = run.catch(() => {});
    return run;
  }

  async init() {
    if (this.ready) return { version: this.generatorVersion };
    if (this.initPromise) return this.initPromise;
    this.emitEngineState(true);
    this.initPromise = this.enqueue(async () => {
      const res = await this.callRaw('init');
      this.generatorVersion = Number(res?.version || this.generatorVersion);
      this.ready = true;
      this.emitEngineState(false);
      return res;
    }).catch((error) => {
      this.initPromise = null;
      this.ready = false;
      this.emitEngineState(false, error.message);
      throw error;
    });
    return this.initPromise;
  }

  warmUp() {
    this.init().catch(() => {});
  }

  cacheKey(seed, tier, model = 'evolution') {
    return `v${this.generatorVersion}:${Number(seed)}:${tier}:${model}`;
  }

  async getCached(seed, tier, model = 'evolution') {
    return this.cache.get(this.cacheKey(seed, tier, model));
  }

  async generate(seed, tier = 'normal', model = 'evolution', budgetTier = 'loading') {
    const safeSeed = normalizeSeed(seed);
    const key = this.cacheKey(safeSeed, tier, model);
    const cached = await this.cache.get(key);
    if (cached && cached.ok) {
      return { ...cached, from_cache: true };
    }
    await this.init();
    const res = await this.enqueue(() =>
      this.callRaw('generate', { seed: safeSeed, tier, model, budgetTier }),
    );
    if (res && res.ok) {
      await this.cache.set(this.cacheKey(safeSeed, tier, model), res);
    }
    return { ...res, from_cache: false };
  }

  async score(specJson, route = '') {
    await this.init();
    return this.enqueue(() => this.callRaw('score', { specJson, route }));
  }

  async solve(specJson, budget = 2_000_000) {
    const key = `${budget}:${specJson}`;
    if (this.solveCache.has(key)) {
      return this.solveCache.get(key);
    }
    await this.init();
    const res = await this.enqueue(() => this.callRaw('solve', { specJson, budget }));
    if (res && res.ok) {
      this.solveCache.set(key, res);
    }
    return res;
  }
}

export function normalizeSeed(raw) {
  const num = Number(raw);
  if (!Number.isFinite(num)) return 1001;
  const truncated = Math.trunc(num);
  if (truncated <= 0) return Math.abs(truncated) + 1;
  return Math.min(truncated, 2147483647);
}

export function nextSeedOf(seed) {
  const cur = normalizeSeed(seed);
  return cur >= 2147483646 ? 1001 : cur + 1;
}

export function randomSeed() {
  if (typeof crypto !== 'undefined' && crypto.getRandomValues) {
    const buf = new Uint32Array(1);
    crypto.getRandomValues(buf);
    return (buf[0] % 900000) + 100000;
  }
  return Math.floor(Math.random() * 900000) + 100000;
}

/**
 * 下一关后台预取管理器：驱动左下/右下进度条与无等待切换下一关。
 */
export class PrefetchManager {
  constructor(client) {
    this.client = client;
    this.token = 0;
    this.timer = null;
    this.listeners = new Set();
    this.state = {
      status: 'idle', // idle | loading-engine | generating | ready | error
      seed: 0,
      tier: 'normal',
      model: 'evolution',
      progress: 0,
      result: null,
      error: '',
      promise: null,
    };
  }

  onChange(listener) {
    this.listeners.add(listener);
    listener(this.snapshot());
    return () => this.listeners.delete(listener);
  }

  snapshot() {
    const { promise: _promise, ...rest } = this.state;
    return { ...rest };
  }

  emit() {
    const snap = this.snapshot();
    for (const listener of this.listeners) {
      listener(snap);
    }
  }

  stopTimer() {
    if (this.timer) {
      window.clearInterval(this.timer);
      this.timer = null;
    }
  }

  reset() {
    this.token += 1;
    this.stopTimer();
    this.state = {
      status: 'idle',
      seed: 0,
      tier: 'normal',
      model: 'evolution',
      progress: 0,
      result: null,
      error: '',
      promise: null,
    };
    this.emit();
  }

  async start(seed, tier = 'normal', model = 'evolution') {
    const safeSeed = normalizeSeed(seed);
    if (
      this.state.seed === safeSeed &&
      this.state.tier === tier &&
      this.state.model === model &&
      (this.state.status === 'ready' ||
        this.state.status === 'generating' ||
        this.state.status === 'loading-engine')
    ) {
      return this.state.promise;
    }

    const token = ++this.token;
    this.stopTimer();

    const cached = await this.client.getCached(safeSeed, tier, model);
    if (token !== this.token) return null;
    if (cached && cached.ok) {
      this.state = {
        status: 'ready',
        seed: safeSeed,
        tier,
        model,
        progress: 100,
        result: { ...cached, from_cache: true },
        error: '',
        promise: Promise.resolve({ ...cached, from_cache: true }),
      };
      this.emit();
      return this.state.result;
    }

    const startedAt = performance.now();
    this.state = {
      status: this.client.ready ? 'generating' : 'loading-engine',
      seed: safeSeed,
      tier,
      model,
      progress: this.client.ready ? 8 : 4,
      result: null,
      error: '',
      promise: null,
    };
    this.emit();

    this.timer = window.setInterval(() => {
      if (token !== this.token) {
        this.stopTimer();
        return;
      }
      if (this.state.status === 'ready' || this.state.status === 'error') {
        this.stopTimer();
        return;
      }
      const elapsed = performance.now() - startedAt;
      if (!this.client.ready) {
        this.state.status = 'loading-engine';
        this.state.progress = Math.min(28, 4 + Math.round(elapsed / 90));
      } else {
        this.state.status = 'generating';
        // 渐近推进至 93%，避免真实耗时略长时进度停死或超 100%
        const smooth = 16 + 77 * (1 - Math.exp(-elapsed / 1450));
        this.state.progress = Math.max(this.state.progress, Math.min(93, Math.round(smooth)));
      }
      this.emit();
    }, 120);

    const promise = this.client
      .generate(safeSeed, tier, model, 'background')
      .then((res) => {
        if (token !== this.token) return res;
        this.stopTimer();
        if (res && res.ok) {
          this.state = {
            ...this.state,
            status: 'ready',
            progress: 100,
            result: res,
            error: '',
          };
        } else {
          this.state = {
            ...this.state,
            status: 'error',
            progress: 0,
            result: null,
            error: res?.reason || '生成失败',
          };
        }
        this.emit();
        return res;
      })
      .catch((error) => {
        if (token !== this.token) return null;
        this.stopTimer();
        this.state = {
          ...this.state,
          status: 'error',
          progress: 0,
          result: null,
          error: error instanceof Error ? error.message : String(error),
        };
        this.emit();
        throw error;
      });

    this.state.promise = promise;
    return promise;
  }

  async takeOrGenerate(seed, tier = 'normal', model = 'evolution') {
    const safeSeed = normalizeSeed(seed);
    if (
      this.state.seed === safeSeed &&
      this.state.tier === tier &&
      this.state.model === model
    ) {
      if (this.state.status === 'ready' && this.state.result?.ok) {
        return this.state.result;
      }
      if (this.state.promise && (this.state.status === 'generating' || this.state.status === 'loading-engine')) {
        const res = await this.state.promise;
        if (res && res.ok) return res;
      }
    }
    return this.client.generate(safeSeed, tier, model, 'loading');
  }
}
