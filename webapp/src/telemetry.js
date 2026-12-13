/**
 * Schema v3 匿名遥测与主观评分客户端（对齐 Scripts/Autoload/Telemetry.gd）。
 * 默认 consent='unknown'：未同意前不生成 install_id、不上报任何事件。
 */

const CONSENT_KEY = 'algee_blooms_telemetry_consent';
const INSTALL_ID_KEY = 'algee_blooms_install_id';
const QUEUE_KEY = 'algee_blooms_telemetry_queue';
const ARCHIVE_KEY = 'algee_blooms_telemetry_archive';
const SCHEMA = 3;
const CONSENT_VERSION = 1;
const MAX_QUEUE = 100;
const MAX_ARCHIVE = 200;

function newUuid() {
  if (typeof crypto !== 'undefined' && crypto.randomUUID) {
    return crypto.randomUUID();
  }
  const bytes = new Uint8Array(16);
  if (typeof crypto !== 'undefined' && crypto.getRandomValues) {
    crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < 16; i++) bytes[i] = Math.floor(Math.random() * 256);
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

async function sha256Hex(text) {
  if (!text) return '';
  try {
    if (typeof crypto !== 'undefined' && crypto.subtle) {
      const data = new TextEncoder().encode(text);
      const digest = await crypto.subtle.digest('SHA-256', data);
      const hex = [...new Uint8Array(digest)]
        .map((b) => b.toString(16).padStart(2, '0'))
        .join('');
      return `sha256:${hex}`;
    }
  } catch {
    // 非安全上下文降级
  }
  return '';
}

function readJson(key, fallback) {
  try {
    const raw = localStorage.getItem(key);
    if (!raw) return fallback;
    const parsed = JSON.parse(raw);
    return parsed ?? fallback;
  } catch {
    return fallback;
  }
}

function writeJson(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // 存储受限时静默降级
  }
}

export class TelemetryClient {
  constructor({ endpoint = './api/telemetry', generatorVersion = 30 } = {}) {
    this.endpoint = endpoint;
    this.generatorVersion = generatorVersion;
    this.sessionId = newUuid();
    this.sessionStarted = false;
    this.attemptCounters = new Map();
    this.flushing = false;

    const saved = readJson(CONSENT_KEY, null);
    this.consent = saved?.state && ['unknown', 'granted', 'denied'].includes(saved.state)
      ? saved.state
      : 'unknown';
    this.installId = this.consent === 'granted' ? this.ensureInstallId() : '';
  }

  canCollect() {
    return this.consent === 'granted';
  }

  needsPrompt() {
    return this.consent === 'unknown';
  }

  setGeneratorVersion(version) {
    if (Number.isFinite(Number(version))) {
      this.generatorVersion = Number(version);
    }
  }

  ensureInstallId() {
    if (this.installId) return this.installId;
    let id = '';
    try {
      id = localStorage.getItem(INSTALL_ID_KEY) || '';
    } catch {
      id = '';
    }
    if (!id) {
      id = newUuid();
      try {
        localStorage.setItem(INSTALL_ID_KEY, id);
      } catch {
        // 忽略存储限制
      }
    }
    this.installId = id;
    return id;
  }

  setConsent(state) {
    if (!['unknown', 'granted', 'denied'].includes(state)) return;
    this.consent = state;
    writeJson(CONSENT_KEY, {
      state,
      version: CONSENT_VERSION,
      updated_at: new Date().toISOString(),
    });
    if (state === 'granted') {
      this.ensureInstallId();
      this.ensureSessionStart(true);
      this.flush();
    } else if (state === 'denied') {
      this.installId = '';
      try {
        localStorage.removeItem(INSTALL_ID_KEY);
        localStorage.removeItem(QUEUE_KEY);
      } catch {
        // 忽略
      }
    }
  }

  ensureSessionStart(midSession = false) {
    if (!this.canCollect() || this.sessionStarted) return;
    this.sessionStarted = true;
    this.record('session_start', { started_mid_session: Boolean(midSession) });
  }

  async beginAttempt(key, level) {
    if (!this.canCollect()) return null;
    this.ensureInstallId();
    this.ensureSessionStart(true);

    const attemptId = newUuid();
    const index = (this.attemptCounters.get(key) ?? 0) + 1;
    this.attemptCounters.set(key, index);

    const isRandom = Boolean(level?.isRandom && level?.generated);
    const g = level?.generated;
    const specText = level?.spec ? JSON.stringify(level.spec) : '';
    const specHash = specText ? await sha256Hex(specText) : '';

    const levelCtx = {
      attempt_id: attemptId,
      attempt_index: index,
      mode: isRandom ? 'generated' : 'handmade',
      level_id: isRandom ? 0 : Number(level?.id ?? 0),
      level_name: String(level?.name ?? ''),
      seed: isRandom ? Number(g.seed) : 0,
      tier: isRandom ? String(g.tier) : 'handmade',
      generation_mode: isRandom ? String(g.generationMode) : 'handmade',
      template_id: isRandom ? String(g.templateId) : '',
      requested_mode: isRandom ? String(g.model) : 'handmade',
      scoring_version: isRandom ? Number(g.scoringVersion) : 0,
      spec_hash: specHash,
      spec: isRandom ? level.spec : undefined,
      route: isRandom ? String(g.route || '') : '',
      route_status: isRandom ? (g.route ? 'found' : 'unknown') : 'none',
      target_steps: isRandom ? Number(g.targetSteps || 0) : 0,
      algorithm_score: isRandom ? Number(g.score || 0) : 0,
      algorithm_features: isRandom ? g.features || {} : {},
    };

    this.record('level_start', {}, levelCtx);
    return { id: attemptId, index };
  }

  endAttempt(attemptId, data) {
    if (!attemptId || !this.canCollect()) return;
    this.record('level_end', {
      attempt_id: attemptId,
      result: String(data.result || 'abandoned'),
      completed: Boolean(data.completed),
      steps: Number(data.steps || 0),
      player_route: String(data.player_route || '').slice(0, 512),
      hint_used: Boolean(data.hint_used),
      hint_count: Number(data.hint_count || 0),
      time_sec: Math.max(0, Math.round(Number(data.time_sec || 0))),
      finished_at: new Date().toISOString(),
    });
    this.flush();
  }

  submitRating(attemptId, { score, confidence = 'medium', notes = '' }) {
    if (!attemptId || !this.canCollect()) return;
    const numScore = Number(score);
    const skipped = !Number.isFinite(numScore) || numScore < 0;
    this.record('rating_submitted', {
      attempt_id: attemptId,
      score: skipped ? -1 : Math.max(0, Math.min(100, Math.round(numScore))),
      confidence: String(confidence || (skipped ? 'low' : 'medium')),
      notes: String(notes || '').trim().slice(0, 120),
      skipped,
    });
    this.flush();
  }

  record(eventName, data = {}, level = undefined) {
    if (!this.canCollect()) return;
    const evt = {
      schema: SCHEMA,
      event: eventName,
      event_id: newUuid(),
      ts: new Date().toISOString(),
      session_id: this.sessionId,
      install_id: this.ensureInstallId(),
      build: {
        app: 'algee-blooms-web',
        platform: 'web',
        generator_version: this.generatorVersion,
        viewport: `${window.innerWidth}x${window.innerHeight}`,
        coarse_pointer: Boolean(window.matchMedia?.('(pointer: coarse)').matches),
      },
      data,
    };
    if (level) evt.level = level;

    const queue = readJson(QUEUE_KEY, []);
    queue.push(evt);
    if (queue.length > MAX_QUEUE) {
      queue.splice(0, queue.length - MAX_QUEUE);
    }
    writeJson(QUEUE_KEY, queue);

    const archive = readJson(ARCHIVE_KEY, []);
    archive.push(evt);
    if (archive.length > MAX_ARCHIVE) {
      archive.splice(0, archive.length - MAX_ARCHIVE);
    }
    writeJson(ARCHIVE_KEY, archive);
  }

  getArchiveCount() {
    const archive = readJson(ARCHIVE_KEY, []);
    return Array.isArray(archive) ? archive.length : 0;
  }

  exportArchiveJsonl() {
    const archive = readJson(ARCHIVE_KEY, []);
    if (!Array.isArray(archive) || archive.length === 0) return '';
    return archive.map((item) => JSON.stringify(item)).join('\n') + '\n';
  }

  async flush() {
    if (!this.canCollect() || this.flushing) return;
    const queue = readJson(QUEUE_KEY, []);
    if (!Array.isArray(queue) || queue.length === 0) return;

    this.flushing = true;
    try {
      const batch = queue.slice(0, 20);
      const res = await fetch(this.endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ events: batch }),
        keepalive: true,
      });
      if (!res.ok) return;
      const latest = readJson(QUEUE_KEY, []);
      const sentIds = new Set(batch.map((e) => e.event_id));
      const remaining = latest.filter((e) => !sentIds.has(e.event_id));
      writeJson(QUEUE_KEY, remaining);
      if (remaining.length > 0) {
        window.setTimeout(() => this.flush(), 200);
      }
    } catch {
      // 网络失败静默留在队列等待下次补发
    } finally {
      this.flushing = false;
    }
  }

  flushBeacon() {
    if (!this.canCollect() || typeof navigator === 'undefined' || !navigator.sendBeacon) return;
    const queue = readJson(QUEUE_KEY, []);
    if (!Array.isArray(queue) || queue.length === 0) return;
    const batch = queue.slice(0, 10);
    const body = JSON.stringify({ events: batch });
    if (body.length > 30000) return;
    const blob = new Blob([body], { type: 'application/json' });
    const queued = navigator.sendBeacon(this.endpoint, blob);
    if (queued) {
      const sentIds = new Set(batch.map((e) => e.event_id));
      writeJson(QUEUE_KEY, queue.filter((e) => !sentIds.has(e.event_id)));
    }
  }
}
