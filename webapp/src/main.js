import { RuleState } from './rules.js';
import { Renderer, loadImages } from './render.js';
import { AudioEngine } from './audio.js';
import { UI } from './ui.js';
import { createInput } from './input.js';
import { WasmClient, PrefetchManager, normalizeSeed, nextSeedOf, randomSeed } from './wasm_client.js';
import { specToWebLevel, computeFittedView } from './level_adapter.js';
import { TelemetryClient } from './telemetry.js';

const PARAMS = new URLSearchParams(window.location.search);
const DEBUG = PARAMS.get('debug') === '1';
const FREEZE = PARAMS.get('freeze') === '1';
const BEST_KEY = 'algee_blooms_best_steps';
const TIER_LABELS = {
  easy: '简单',
  normal: '普通',
  hard: '困难',
  expert: '专家',
};

const DIRS = {
  up: [0, -1],
  down: [0, 1],
  left: [-1, 0],
  right: [1, 0],
};

const DIR_CHAR = {
  up: 'W',
  down: 'S',
  left: 'A',
  right: 'D',
};

function loadBestSteps() {
  try {
    const parsed = JSON.parse(localStorage.getItem(BEST_KEY) ?? '{}');
    return parsed && typeof parsed === 'object' ? parsed : {};
  } catch {
    return {};
  }
}

function saveBestSteps(best) {
  try {
    localStorage.setItem(BEST_KEY, JSON.stringify(best));
  } catch {
    // 存储不可用时静默降级
  }
}

function getViewportSize() {
  const vv = window.visualViewport;
  return {
    width: Math.max(1, Math.round(vv?.width ?? window.innerWidth)),
    height: Math.max(1, Math.round(vv?.height ?? window.innerHeight)),
  };
}

async function boot() {
  const canvas = document.getElementById('game');
  const dpad = document.getElementById('dpad');

  const response = await fetch('data/levels.json', { cache: 'no-cache' });
  if (!response.ok) throw new Error(`关卡数据加载失败：HTTP ${response.status}`);
  const bundle = await response.json();
  const images = await loadImages(bundle.assets.images);
  bundle.bgSize = [images.bg.width || 1280, images.bg.height || 720];

  const audio = new AudioEngine(bundle.assets.sfx);
  audio.preload().catch((error) => console.warn('音效预加载失败：', error));

  const renderer = new Renderer(canvas, bundle, images);
  renderer.freeze = FREEZE;
  const levels = [...bundle.levels].sort((a, b) => a.id - b.id);
  const levelsById = new Map(levels.map((level) => [level.id, level]));
  let bestSteps = loadBestSteps();

  const wasm = new WasmClient();
  const prefetch = new PrefetchManager(wasm);
  const telemetry = new TelemetryClient({
    endpoint: './api/telemetry',
    generatorVersion: wasm.generatorVersion,
  });

  let rule = null;
  let currentLevel = null;
  let mode = 'menu';
  let paused = false;
  let inputLocked = false;
  let failed = false;
  let growTimer = null;
  let actionToken = 0;
  let pendingRandomStart = null;

  let currentAttemptId = '';
  let attemptStartedAt = 0;
  let attemptFinalized = false;
  let playerRoute = '';
  let ratingDone = false;
  let hintVisible = false;
  let hintLoading = false;
  let hintUsedCount = 0;

  const growMs = Math.max(bundle.render.growAnimSec * 1000, 1);

  const ui = new UI(document, {
    onButton: () => {
      audio.unlock();
      audio.play('uiBounce');
    },
    onSelectLevel: (id) => startHandmadeLevel(id),
    onStartRandom: () => startRandomChallengeFromUi(),
    onRollSeed: () => ui.setSeedInput(randomSeed()),
    onNext: () => nextLevel(),
    onMenu: () => showMenu(),
    onToggleHint: () => toggleHint(),
    onRestart: () => restart(true),
    onTogglePause: () => togglePause(),
    onResume: () => resume(),
    onToggleMute: () => toggleMute(),
    onToggleFullscreen: () => toggleFullscreen(),
    onShare: () => share(),
    onToggleConsent: () => toggleConsentSetting(),
    onConsentDecision: (state) => handleConsentDecision(state),
    onSubmitRating: (score, notes) => handleSubmitRating(score, notes),
    onExportLogs: () => exportTelemetryLogs(),
  });

  ui.setLevels(levels);
  ui.setMuted(audio.muted);
  ui.setConsentSummary(telemetry.consent, telemetry.getArchiveCount());

  wasm.onEngineState((state) => {
    telemetry.setGeneratorVersion(state.version);
    ui.setEngineState(state);
  });

  prefetch.onChange((snap) => {
    ui.updatePrefetch(snap, Boolean(currentLevel?.isRandom && mode !== 'menu'));
  });

  function isBlocked() {
    return mode !== 'playing' || paused || inputLocked || ui.isModalOpen();
  }

  function refreshConsentUi() {
    ui.setConsentSummary(telemetry.consent, telemetry.getArchiveCount());
  }

  function updateHud() {
    if (!rule || !currentLevel) return;
    ui.setStats({
      length: rule.trail.length,
      maxLen: rule.maxLen,
      petalGain: rule.foodLenGain,
      petalVisible: currentLevel.spec.foods.length > 0,
      growthCountdown: rule.growthCountdown,
      growthVisible: currentLevel.spec.mech_centers.length > 0,
    });
  }

  function syncUrlParams(level) {
    const url = new URL(window.location.href);
    url.searchParams.delete('level');
    url.searchParams.delete('mode');
    url.searchParams.delete('seed');
    url.searchParams.delete('tier');
    if (level?.isRandom && level.generated) {
      url.searchParams.set('mode', 'random');
      url.searchParams.set('tier', level.generated.tier);
      url.searchParams.set('seed', String(level.generated.seed));
    } else if (level?.id) {
      url.searchParams.set('level', String(level.id));
    }
    window.history.replaceState(null, '', url);
  }

  function finalizeAttempt(result) {
    if (!currentAttemptId || attemptFinalized) return;
    attemptFinalized = true;
    const elapsedSec = attemptStartedAt ? Math.round((performance.now() - attemptStartedAt) / 1000) : 0;
    telemetry.endAttempt(currentAttemptId, {
      result,
      completed: result === 'win',
      steps: rule?.steps ?? 0,
      player_route: playerRoute,
      hint_used: hintUsedCount > 0,
      hint_count: hintUsedCount,
      time_sec: elapsedSec,
    });
    refreshConsentUi();
  }

  async function beginLevelSession(level, { updateUrl = true } = {}) {
    actionToken += 1;
    if (growTimer) {
      window.clearTimeout(growTimer);
      growTimer = null;
    }
    currentLevel = level;
    if (level.isRandom) {
      const vp = getViewportSize();
      level.view = computeFittedView(level, { ...bundle, viewport: renderer.logicalViewport ?? bundle.viewport }, vp.width, vp.height);
    }

    rule = new RuleState(level.spec);
    const claimed = rule.reset();
    renderer.setLevel(level);
    renderer.freeze = FREEZE;
    if (!FREEZE) renderer.beginGrow(claimed, growMs, false);

    mode = 'playing';
    paused = false;
    inputLocked = false;
    failed = false;
    playerRoute = '';
    ratingDone = false;
    hintVisible = false;
    hintLoading = false;
    hintUsedCount = 0;
    renderer.clearHintRoute();
    ui.setHintState({ available: Boolean(level?.spec), active: false, loading: false });
    attemptStartedAt = performance.now();
    attemptFinalized = false;
    currentAttemptId = '';

    ui.hideLevelSelect();
    ui.hideWin();
    ui.hidePause();
    ui.hideFail();
    ui.hideFailRating();

    if (level.isRandom && level.generated) {
      const g = level.generated;
      const tierName = TIER_LABELS[g.tier] ?? g.tier;
      ui.setLevelTitle(`随机挑战 · ${tierName} #${g.seed}`);
      ui.setPauseMeta(`种子 #${g.seed} · ${tierName} · 算法评分 ${g.score}`);
      ui.resetRatings({
        isRandom: true,
        metaText: `种子 #${g.seed} · ${tierName}`,
        canCollect: telemetry.canCollect(),
      });
      const nextSeed = nextSeedOf(g.seed);
      prefetch.start(nextSeed, g.tier, g.model);
    } else {
      ui.setLevelTitle(`第 ${level.id} 关 · ${level.name}`);
      ui.setPauseMeta('');
      ui.resetRatings({ isRandom: false, canCollect: false });
      prefetch.reset();
    }

    updateHud();
    if (updateUrl) syncUrlParams(level);

    const key = level.isRandom
      ? `generated:${level.generated.seed}:${level.generated.tier}`
      : `handmade:${level.id}`;
    const started = await telemetry.beginAttempt(key, level);
    if (currentLevel === level && started?.id) {
      currentAttemptId = started.id;
      refreshConsentUi();
    }
  }

  function startHandmadeLevel(id, updateUrl = true) {
    const level = levelsById.get(Number(id));
    if (!level) return;
    finalizeAttempt('exit');
    beginLevelSession(level, { updateUrl });
  }

  async function startRandomLevel(seed, tier = 'normal', model = 'evolution', { updateUrl = true } = {}) {
    const safeSeed = normalizeSeed(seed);
    ui.setSelectedTier(tier);
    ui.setSeedInput(safeSeed);

    if (telemetry.needsPrompt()) {
      pendingRandomStart = { seed: safeSeed, tier, model, updateUrl };
      ui.showConsent();
      return;
    }

    finalizeAttempt('exit');
    const cached = await wasm.getCached(safeSeed, tier, model);
    if (!cached) {
      ui.showLoading(`正在生成 ${TIER_LABELS[tier] ?? tier}关卡 #${safeSeed}…`, true);
    }
    try {
      const genResult = await prefetch.takeOrGenerate(safeSeed, tier, model);
      if (!genResult || !genResult.ok || !genResult.spec_json) {
        throw new Error(genResult?.reason || '关卡生成失败，请更换种子重试');
      }
      const vp = getViewportSize();
      const webLevel = specToWebLevel(
        genResult,
        { ...bundle, viewport: renderer.logicalViewport ?? bundle.viewport },
        vp.width,
        vp.height,
      );
      await beginLevelSession(webLevel, { updateUrl });
    } catch (error) {
      console.error(error);
      ui.showLevelSelect(bestSteps);
      ui.setEngineState({ ready: wasm.ready, loading: false, version: wasm.generatorVersion, error: error.message });
      window.alert(`随机关卡生成失败：${error.message}`);
    } finally {
      ui.hideLoading();
    }
  }

  function startRandomChallengeFromUi() {
    const seed = normalizeSeed(ui.getSeedInput());
    const tier = ui.getSelectedTier();
    startRandomLevel(seed, tier, 'evolution');
  }

  function handleConsentDecision(state) {
    telemetry.setConsent(state);
    refreshConsentUi();
    ui.hideConsent();
    const pending = pendingRandomStart;
    pendingRandomStart = null;
    if (pending) {
      startRandomLevel(pending.seed, pending.tier, pending.model, { updateUrl: pending.updateUrl });
    }
  }

  function toggleConsentSetting() {
    const next = telemetry.consent === 'granted' ? 'denied' : 'granted';
    telemetry.setConsent(next);
    refreshConsentUi();
  }

  function exportTelemetryLogs() {
    const jsonl = telemetry.exportArchiveJsonl();
    if (!jsonl) return;
    const blob = new Blob([jsonl], { type: 'application/x-ndjson;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `algee-blooms-telemetry-${Date.now()}.jsonl`;
    document.body.append(a);
    a.click();
    a.remove();
    URL.revokeObjectURL(url);
  }

  function showMenu() {
    finalizeAttempt('exit');
    actionToken += 1;
    if (growTimer) {
      window.clearTimeout(growTimer);
      growTimer = null;
    }
    mode = 'menu';
    paused = false;
    inputLocked = false;
    failed = false;
    currentLevel = null;
    hintVisible = false;
    hintLoading = false;
    renderer.clearHintRoute();
    ui.setHintState({ available: false, active: false, loading: false });
    prefetch.reset();
    renderer.finishGrow();
    ui.showLevelSelect(bestSteps);
    refreshConsentUi();
    syncUrlParams(null);
    // 回到主菜单后后台静默预热 WASM，点击随机挑战秒进
    wasm.warmUp();
  }

  function nextLevel() {
    if (!currentLevel) {
      showMenu();
      return;
    }
    if (currentLevel.isRandom && currentLevel.generated) {
      const nextSeed = nextSeedOf(currentLevel.generated.seed);
      startRandomLevel(nextSeed, currentLevel.generated.tier, currentLevel.generated.model);
      return;
    }
    const next = levels.find((level) => level.id === currentLevel.id + 1);
    if (next) startHandmadeLevel(next.id);
    else showMenu();
  }

  function step(dirName) {
    if (isBlocked() || !rule) return;
    const dir = DIRS[dirName];
    if (!dir) return;

    const outcome = rule.step(dir[0], dir[1]);
    if (!outcome.accepted) return;

    playerRoute += DIR_CHAR[dirName] || '';
    audio.play('step');
    if (outcome.ateFood) audio.play('pick');
    renderer.notifyStep();
    updateHud();

    if (outcome.grew) {
      inputLocked = true;
      renderer.beginGrow(outcome.addedMechCells, growMs, true);
      audio.play('grow');
      const token = ++actionToken;
      if (growTimer) window.clearTimeout(growTimer);
      growTimer = window.setTimeout(() => {
        growTimer = null;
        if (token !== actionToken) return;
        inputLocked = false;
        if (!outcome.won && !failed && outcome.deadlockMsg) fail();
      }, growMs);
    }

    if (outcome.won && !failed) {
      win();
    } else if (!outcome.grew && outcome.deadlockMsg) {
      fail();
    }
  }

  function win() {
    if (mode !== 'playing' || failed || !currentLevel) return;
    mode = 'won';
    hintVisible = false;
    hintLoading = false;
    renderer.clearHintRoute();
    ui.setHintState({ available: false, active: false, loading: false });
    audio.play('win');
    finalizeAttempt('win');

    if (currentLevel.isRandom && currentLevel.generated) {
      const g = currentLevel.generated;
      const tierName = TIER_LABELS[g.tier] ?? g.tier;
      ui.showWin(rule.steps, '', {
        isRandom: true,
        metaText: `${tierName} · 种子 #${g.seed} · 最优 ${g.steps} 步`,
        prefetchSnap: prefetch.snapshot(),
      });
      return;
    }

    const previous = bestSteps[currentLevel.id];
    if (!previous || rule.steps < previous) {
      bestSteps[currentLevel.id] = rule.steps;
      saveBestSteps(bestSteps);
    }
    const next = levels.find((level) => level.id === currentLevel.id + 1);
    ui.showWin(rule.steps, next?.name ?? '', { isRandom: false });
  }

  function fail() {
    if (mode !== 'playing' || failed) return;
    failed = true;
    hintVisible = false;
    hintLoading = false;
    renderer.clearHintRoute();
    ui.setHintState({ available: false, active: false, loading: false });
    audio.play('lose');
    finalizeAttempt('deadlock');
    const canRate = Boolean(currentLevel?.isRandom && !ratingDone);
    ui.showFail('本关已失败，按 R 或点「重开」重试本关卡', { canRate });
  }

  function handleSubmitRating(score, notes) {
    if (!currentLevel?.isRandom || ratingDone) return;
    ratingDone = true;
    const algoScore = Number(currentLevel.generated?.score || 0);
    if (!attemptFinalized) {
      finalizeAttempt(failed ? 'deadlock' : 'win');
    }
    telemetry.submitRating(currentAttemptId, {
      score,
      confidence: score < 0 ? 'low' : 'medium',
      notes,
    });
    ui.markRatingSubmitted({ score, algoScore });
    refreshConsentUi();
    if (failed) {
      ui.showFail('本关已失败，按 R 或点「重开」重试本关卡', { canRate: false });
    }
  }

  async function toggleHint() {
    if (mode !== 'playing' || failed || paused || ui.isModalOpen() || !currentLevel || hintLoading) {
      return;
    }
    if (hintVisible) {
      hintVisible = false;
      renderer.clearHintRoute();
      ui.setHintState({ available: true, active: false, loading: false });
      return;
    }

    const levelRef = currentLevel;
    const token = actionToken;
    let route = levelRef.isRandom
      ? String(levelRef.generated?.route || '')
      : String(levelRef._hintRoute || '');

    if (!route) {
      hintLoading = true;
      ui.setHintState({ available: true, active: false, loading: true });
      try {
        const solved = await wasm.solve(JSON.stringify(levelRef.spec));
        if (currentLevel !== levelRef || actionToken !== token || mode !== 'playing' || failed) {
          return;
        }
        if (solved?.ok && solved.route) {
          route = String(solved.route);
          levelRef._hintRoute = route;
        }
      } catch (error) {
        console.warn('提示求解失败：', error);
      } finally {
        if (currentLevel === levelRef && actionToken === token) {
          hintLoading = false;
        }
      }
    }

    if (!route) {
      ui.setHintState({ available: false, active: false, loading: false });
      return;
    }

    hintUsedCount += 1;
    hintVisible = true;
    renderer.setHintRoute(route, levelRef.spec.spawn);
    ui.setHintState({ available: true, active: true, loading: false });
  }

  function restart(force = false) {
    if (!currentLevel) return;
    if (!force && ui.isModalOpen()) return;
    finalizeAttempt('restart');
    beginLevelSession(currentLevel, { updateUrl: false });
  }

  function togglePause() {
    if (mode !== 'playing' || ui.isFailRatingOpen() || ui.isConsentOpen()) return;
    if (paused) {
      resume();
    } else {
      paused = true;
      ui.showPause();
    }
  }

  function resume() {
    paused = false;
    ui.hidePause();
  }

  function toggleMute() {
    audio.setMuted(!audio.muted);
    ui.setMuted(audio.muted);
  }

  function toggleFullscreen() {
    if (!document.fullscreenEnabled) return;
    if (document.fullscreenElement) {
      document.exitFullscreen().catch(() => {});
    } else {
      document.documentElement.requestFullscreen().catch(() => {});
    }
  }

  async function share() {
    if (!currentLevel) return;
    const url = new URL(window.location.href);
    let text;
    if (currentLevel.isRandom && currentLevel.generated) {
      const g = currentLevel.generated;
      url.searchParams.delete('level');
      url.searchParams.set('mode', 'random');
      url.searchParams.set('tier', g.tier);
      url.searchParams.set('seed', String(g.seed));
      const tierName = TIER_LABELS[g.tier] ?? g.tier;
      text = `我在《阿吉与花海》随机${tierName}关卡（种子 #${g.seed}）走了 ${rule?.steps ?? 0} 步，来试试同款种子：`;
    } else {
      url.searchParams.delete('mode');
      url.searchParams.delete('seed');
      url.searchParams.delete('tier');
      url.searchParams.set('level', String(currentLevel.id));
      text = `我在《阿吉与花海》第 ${currentLevel.id} 关「${currentLevel.name}」走了 ${rule?.steps ?? 0} 步，来试试：`;
    }

    if (navigator.share) {
      try {
        await navigator.share({ title: '阿吉与花海', text, url: url.toString() });
        return;
      } catch (error) {
        if (error?.name === 'AbortError') return;
      }
    }
    try {
      await navigator.clipboard.writeText(`${text}${url.toString()}`);
      ui.setShareFeedback('链接已复制');
      window.setTimeout(() => ui.setShareFeedback('分享'), 1600);
    } catch {
      window.prompt('复制链接分享', url.toString());
    }
  }

  function fit() {
    const { width, height } = getViewportSize();
    renderer.resize(width, height, window.devicePixelRatio || 1);
    if (currentLevel?.isRandom) {
      currentLevel.view = computeFittedView(
        currentLevel,
        { ...bundle, viewport: renderer.logicalViewport ?? bundle.viewport },
        width,
        height,
      );
      if (renderer.data) {
        renderer.data.view = currentLevel.view;
      }
    }
  }

  function snapshot() {
    return {
      levelId: currentLevel?.id ?? null,
      isRandom: Boolean(currentLevel?.isRandom),
      seed: currentLevel?.generated?.seed ?? null,
      tier: currentLevel?.generated?.tier ?? null,
      mode,
      steps: rule?.steps ?? 0,
      playerRoute,
      finished: rule?.finished ?? false,
      g: rule?.g ?? 0,
      maxLen: rule?.maxLen ?? 0,
      trailLen: rule?.trail.length ?? 0,
      head: rule?.head ?? null,
      foods: rule ? [...rule.foods] : [],
      claimed: rule?.claimedKeys.length ?? 0,
      failed,
      paused,
      locked: inputLocked,
      menu: ui.isMenuOpen(),
      mechLevels: rule?.mechLevels ?? [],
      hintVisible,
      hintUsedCount,
      prefetch: prefetch.snapshot(),
      consent: telemetry.consent,
    };
  }

  fit();
  window.addEventListener('resize', fit);
  window.visualViewport?.addEventListener('resize', fit);

  createInput({
    canvas,
    dpad,
    onStep: step,
    onRestart: () => restart(false),
    onToggleHint: () => toggleHint(),
    onTogglePause: togglePause,
    onToggleMute: toggleMute,
    onGesture: () => audio.unlock(),
    isBlocked,
  });

  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) return;
    telemetry.flushBeacon();
    if (growTimer) {
      window.clearTimeout(growTimer);
      growTimer = null;
    }
    inputLocked = false;
    renderer.finishGrow();
    if (mode === 'playing' && !paused && !ui.isFailRatingOpen() && !ui.isConsentOpen()) {
      paused = true;
      ui.showPause();
    }
  });
  window.addEventListener('pagehide', () => telemetry.flushBeacon());

  if (DEBUG) {
    window.__demo = {
      step: (dirName) => {
        step(dirName);
        return snapshot();
      },
      startLevel: (id) => {
        startHandmadeLevel(id);
        return snapshot();
      },
      startRandom: async (seed, tier = 'normal') => {
        await startRandomLevel(seed, tier);
        return snapshot();
      },
      toggleHint: async () => {
        await toggleHint();
        return snapshot();
      },
      prefetchStatus: () => prefetch.snapshot(),
      menu: () => {
        showMenu();
        return snapshot();
      },
      nextLevel: () => {
        nextLevel();
        return snapshot();
      },
      restart: () => {
        restart(true);
        return snapshot();
      },
      snapshot,
      wait: (ms) => new Promise((resolve) => window.setTimeout(resolve, ms)),
    };
  }

  function loop(now) {
    renderer.draw(rule, now);
    window.requestAnimationFrame(loop);
  }
  window.requestAnimationFrame(loop);

  const reqMode = PARAMS.get('mode');
  const reqLevel = Number(PARAMS.get('level'));
  if (reqMode === 'random') {
    const reqSeed = normalizeSeed(PARAMS.get('seed') ?? randomSeed());
    const reqTier = ['easy', 'normal', 'hard', 'expert'].includes(PARAMS.get('tier'))
      ? PARAMS.get('tier')
      : 'normal';
    await startRandomLevel(reqSeed, reqTier, 'evolution', { updateUrl: false });
  } else if (Number.isFinite(reqLevel) && levelsById.has(reqLevel)) {
    startHandmadeLevel(reqLevel, false);
  } else {
    showMenu();
  }
  ui.hideLoading();
}

boot().catch((error) => {
  console.error(error);
  const loading = document.getElementById('loading');
  const text = document.getElementById('loading-text');
  if (loading) {
    loading.hidden = false;
    if (text) text.textContent = '加载失败，请刷新重试';
  }
});
