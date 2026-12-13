/**
 * DOM HUD / 选关 / 随机挑战 / 下一关预取进度条 / 评分与同意面板。
 */

const SCORE_STEPS = [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100];

function buildRatingWidget(doc, { pillsEl, noteEl, submitBtn, skipBtn, resultEl }, onAction) {
  let selected = null;
  const pills = [];

  for (const val of SCORE_STEPS) {
    const btn = doc.createElement('button');
    btn.type = 'button';
    btn.className = 'score-pill';
    btn.textContent = String(val);
    btn.dataset.score = String(val);
    btn.addEventListener('click', () => {
      if (btn.disabled) return;
      onAction?.onButton?.();
      selected = val;
      for (const p of pills) {
        p.classList.toggle('is-active', p === btn);
      }
      submitBtn.disabled = false;
    });
    pills.push(btn);
    pillsEl.append(btn);
  }

  submitBtn.addEventListener('click', () => {
    if (selected === null) return;
    onAction?.onButton?.();
    onAction?.onSubmit?.(selected, noteEl.value.trim());
  });

  skipBtn.addEventListener('click', () => {
    onAction?.onButton?.();
    onAction?.onSkip?.();
  });

  return {
    reset() {
      selected = null;
      noteEl.value = '';
      noteEl.disabled = false;
      submitBtn.disabled = true;
      skipBtn.disabled = false;
      resultEl.hidden = true;
      resultEl.textContent = '';
      for (const p of pills) {
        p.disabled = false;
        p.classList.remove('is-active');
      }
    },
    markRecorded({ score, algoScore }) {
      noteEl.disabled = true;
      submitBtn.disabled = true;
      skipBtn.disabled = true;
      for (const p of pills) p.disabled = true;
      resultEl.hidden = false;
      if (score < 0) {
        resultEl.textContent = algoScore > 0
          ? `已跳过（本关算法参考分：${algoScore}）`
          : '已跳过';
      } else {
        resultEl.textContent = algoScore > 0
          ? `已记录：你的 ${score} 分 · 算法参考 ${algoScore} 分`
          : `已记录：你的 ${score} 分，谢谢！`;
      }
    },
  };
}

export class UI {
  constructor(doc, callbacks = {}) {
    this.doc = doc;
    this.callbacks = callbacks;
    this.cards = new Map();
    this.selectedTier = 'normal';
    this.isRandomMode = false;

    this.el = {
      hud: doc.getElementById('hud'),
      length: doc.getElementById('stat-length'),
      petal: doc.getElementById('stat-petal'),
      petalBlock: doc.getElementById('stat-petal-block'),
      grow: doc.getElementById('stat-grow'),
      growBlock: doc.getElementById('stat-grow-block'),
      levelTitle: doc.getElementById('level-title'),
      btnMenu: doc.getElementById('btn-menu'),
      btnHint: doc.getElementById('btn-hint'),
      btnRestart: doc.getElementById('btn-restart'),
      btnPause: doc.getElementById('btn-pause'),
      btnSound: doc.getElementById('btn-sound'),
      btnFullscreen: doc.getElementById('btn-fullscreen'),
      failBanner: doc.getElementById('fail-banner'),
      failText: doc.getElementById('fail-text'),
      btnFailRate: doc.getElementById('btn-fail-rate'),

      prefetchWidget: doc.getElementById('prefetch-widget'),
      prefetchTitle: doc.getElementById('prefetch-title'),
      prefetchBadge: doc.getElementById('prefetch-badge'),
      prefetchBar: doc.getElementById('prefetch-bar'),
      prefetchFill: doc.getElementById('prefetch-fill'),
      prefetchSub: doc.getElementById('prefetch-sub'),

      levelSelect: doc.getElementById('level-select'),
      levelGrid: doc.getElementById('level-grid'),
      engineBadge: doc.getElementById('engine-badge'),
      tierGroup: doc.getElementById('tier-group'),
      seedInput: doc.getElementById('seed-input'),
      btnSeedRandom: doc.getElementById('btn-seed-random'),
      btnStartRandom: doc.getElementById('btn-start-random'),
      btnConsentToggle: doc.getElementById('btn-consent-toggle'),
      btnExportLogs: doc.getElementById('btn-export-logs'),

      winPanel: doc.getElementById('win-panel'),
      winSteps: doc.getElementById('win-steps'),
      winMeta: doc.getElementById('win-meta'),
      winRatingCard: doc.getElementById('win-rating-card'),
      btnNext: doc.getElementById('btn-next'),
      btnReplay: doc.getElementById('btn-replay'),
      btnWinMenu: doc.getElementById('btn-win-menu'),
      btnShare: doc.getElementById('btn-share'),

      failRatingPanel: doc.getElementById('fail-rating-panel'),
      failRatingMeta: doc.getElementById('fail-rating-meta'),
      btnFailRateRetry: doc.getElementById('btn-fail-rate-retry'),
      btnFailRateClose: doc.getElementById('btn-fail-rate-close'),

      pausePanel: doc.getElementById('pause-panel'),
      pauseMeta: doc.getElementById('pause-meta'),
      btnResume: doc.getElementById('btn-resume'),
      btnPauseRestart: doc.getElementById('btn-pause-restart'),
      btnPauseShare: doc.getElementById('btn-pause-share'),
      btnPauseMenu: doc.getElementById('btn-pause-menu'),
      btnPauseSound: doc.getElementById('btn-pause-sound'),
      btnPauseFullscreen: doc.getElementById('btn-pause-fullscreen'),

      consentPanel: doc.getElementById('consent-panel'),
      btnConsentAccept: doc.getElementById('btn-consent-accept'),
      btnConsentDecline: doc.getElementById('btn-consent-decline'),

      loading: doc.getElementById('loading'),
      loadingText: doc.getElementById('loading-text'),
      loadingTrack: doc.getElementById('loading-track'),
    };

    this.winRating = buildRatingWidget(
      doc,
      {
        pillsEl: doc.getElementById('win-score-pills'),
        noteEl: doc.getElementById('win-rating-note'),
        submitBtn: doc.getElementById('btn-win-rate-submit'),
        skipBtn: doc.getElementById('btn-win-rate-skip'),
        resultEl: doc.getElementById('win-rating-result'),
      },
      {
        onButton: () => this.callbacks.onButton?.(),
        onSubmit: (score, notes) => this.callbacks.onSubmitRating?.(score, notes, 'win'),
        onSkip: () => this.callbacks.onSubmitRating?.(-1, 'skipped', 'win'),
      },
    );

    this.failRating = buildRatingWidget(
      doc,
      {
        pillsEl: doc.getElementById('fail-score-pills'),
        noteEl: doc.getElementById('fail-rating-note'),
        submitBtn: doc.getElementById('btn-fail-rate-submit'),
        skipBtn: doc.getElementById('btn-fail-rate-skip'),
        resultEl: doc.getElementById('fail-rating-result'),
      },
      {
        onButton: () => this.callbacks.onButton?.(),
        onSubmit: (score, notes) => this.callbacks.onSubmitRating?.(score, notes, 'fail'),
        onSkip: () => this.callbacks.onSubmitRating?.(-1, 'skipped', 'fail'),
      },
    );

    this.bind();
    const fsSupported = Boolean(doc.fullscreenEnabled);
    this.el.btnFullscreen.hidden = !fsSupported;
    this.el.btnPauseFullscreen.hidden = !fsSupported;
    doc.addEventListener('fullscreenchange', () => {
      const label = doc.fullscreenElement ? '退出全屏' : '全屏';
      this.el.btnFullscreen.textContent = label;
      this.el.btnPauseFullscreen.textContent = label;
    });
  }

  bind() {
    const click = (element, action) => {
      element.addEventListener('click', () => {
        this.callbacks.onButton?.();
        action();
      });
    };
    click(this.el.btnMenu, () => this.callbacks.onMenu?.());
    click(this.el.btnHint, () => this.callbacks.onToggleHint?.());
    click(this.el.btnRestart, () => this.callbacks.onRestart?.());
    click(this.el.btnPause, () => this.callbacks.onTogglePause?.());
    click(this.el.btnSound, () => this.callbacks.onToggleMute?.());
    click(this.el.btnFullscreen, () => this.callbacks.onToggleFullscreen?.());
    click(this.el.btnNext, () => this.callbacks.onNext?.());
    click(this.el.btnReplay, () => this.callbacks.onRestart?.());
    click(this.el.btnWinMenu, () => this.callbacks.onMenu?.());
    click(this.el.btnShare, () => this.callbacks.onShare?.());
    click(this.el.btnResume, () => this.callbacks.onResume?.());
    click(this.el.btnPauseRestart, () => this.callbacks.onRestart?.());
    click(this.el.btnPauseShare, () => this.callbacks.onShare?.());
    click(this.el.btnPauseMenu, () => this.callbacks.onMenu?.());
    click(this.el.btnPauseSound, () => this.callbacks.onToggleMute?.());
    click(this.el.btnPauseFullscreen, () => this.callbacks.onToggleFullscreen?.());

    click(this.el.btnSeedRandom, () => this.callbacks.onRollSeed?.());
    click(this.el.btnStartRandom, () => this.callbacks.onStartRandom?.());
    click(this.el.btnConsentToggle, () => this.callbacks.onToggleConsent?.());
    click(this.el.btnExportLogs, () => this.callbacks.onExportLogs?.());
    click(this.el.btnFailRate, () => this.showFailRating());
    click(this.el.btnFailRateClose, () => this.hideFailRating());
    click(this.el.btnFailRateRetry, () => {
      this.hideFailRating();
      this.callbacks.onRestart?.();
    });
    click(this.el.btnConsentAccept, () => this.callbacks.onConsentDecision?.('granted'));
    click(this.el.btnConsentDecline, () => this.callbacks.onConsentDecision?.('denied'));

    this.el.tierGroup.addEventListener('click', (event) => {
      const pill = event.target.closest?.('[data-tier]');
      if (!pill) return;
      this.callbacks.onButton?.();
      this.setSelectedTier(pill.dataset.tier);
    });

    this.el.seedInput.addEventListener('keydown', (event) => {
      if (event.key === 'Enter') {
        this.callbacks.onButton?.();
        this.callbacks.onStartRandom?.();
      }
    });
  }

  setSelectedTier(tier) {
    if (!['easy', 'normal', 'hard', 'expert'].includes(tier)) return;
    this.selectedTier = tier;
    for (const pill of this.el.tierGroup.querySelectorAll('[data-tier]')) {
      pill.classList.toggle('is-active', pill.dataset.tier === tier);
    }
  }

  getSelectedTier() {
    return this.selectedTier;
  }

  setSeedInput(seed) {
    this.el.seedInput.value = String(seed);
  }

  getSeedInput() {
    return this.el.seedInput.value;
  }

  setEngineState({ ready, loading, version, error }) {
    const badge = this.el.engineBadge;
    if (error) {
      badge.dataset.state = 'error';
      badge.textContent = '引擎加载异常';
      return;
    }
    if (ready) {
      badge.dataset.state = 'ready';
      badge.textContent = `引擎就绪 v${version}`;
      return;
    }
    if (loading) {
      badge.dataset.state = 'loading';
      badge.textContent = '引擎预热中…';
      return;
    }
    badge.dataset.state = 'idle';
    badge.textContent = '引擎待机';
  }

  setConsentSummary(consent, archiveCount) {
    const map = {
      unknown: '数据优化：未设置',
      granted: '数据优化：开',
      denied: '数据优化：关',
    };
    this.el.btnConsentToggle.textContent = map[consent] ?? map.unknown;
    this.el.btnExportLogs.hidden = !archiveCount;
    if (archiveCount) {
      this.el.btnExportLogs.textContent = `导出记录 (${archiveCount})`;
    }
  }

  setLevels(levels) {
    this.el.levelGrid.replaceChildren();
    this.cards.clear();
    for (const level of levels) {
      const card = this.doc.createElement('button');
      card.type = 'button';
      card.className = 'level-card';
      card.dataset.level = String(level.id);

      const number = this.doc.createElement('span');
      number.className = 'level-number';
      number.textContent = String(level.id);

      const name = this.doc.createElement('span');
      name.className = 'level-name';
      name.textContent = level.name;

      const best = this.doc.createElement('span');
      best.className = 'level-best';
      best.textContent = '未通关';

      card.append(number, name, best);
      card.addEventListener('click', () => {
        this.callbacks.onButton?.();
        this.callbacks.onSelectLevel?.(level.id);
      });
      this.cards.set(level.id, { card, best });
      this.el.levelGrid.append(card);
    }
  }

  updateBestSteps(bestSteps) {
    for (const [id, { best }] of this.cards) {
      const value = bestSteps?.[id] ?? bestSteps?.[String(id)];
      best.textContent = value ? `最佳 ${value} 步` : '未通关';
    }
  }

  setHudVisible(visible) {
    this.el.hud.hidden = !visible;
  }

  showLevelSelect(bestSteps) {
    this.updateBestSteps(bestSteps);
    this.setHudVisible(false);
    this.el.levelTitle.textContent = '';
    this.el.levelSelect.hidden = false;
    this.el.winPanel.hidden = true;
    this.el.pausePanel.hidden = true;
    this.el.failRatingPanel.hidden = true;
    this.el.prefetchWidget.hidden = true;
    this.hideFail();
  }

  hideLevelSelect() {
    this.el.levelSelect.hidden = true;
    this.setHudVisible(true);
    this.doc.activeElement?.blur?.();
  }

  isMenuOpen() {
    return !this.el.levelSelect.hidden;
  }

  setLevelTitle(text) {
    this.el.levelTitle.textContent = text;
  }

  setStats({ length, maxLen, petalGain, petalVisible, growthCountdown, growthVisible }) {
    this.el.length.textContent = `${length}/${maxLen}`;
    this.el.petal.textContent = String(petalGain);
    this.el.grow.textContent = String(growthCountdown);
    this.el.petalBlock.hidden = !petalVisible;
    this.el.growBlock.hidden = !growthVisible;
  }

  setMuted(muted) {
    const text = muted ? '音效 关' : '音效 开';
    this.el.btnSound.textContent = text;
    this.el.btnPauseSound.textContent = text;
  }

  setShareFeedback(text) {
    this.el.btnShare.textContent = text;
    this.el.btnPauseShare.textContent = text === '分享' ? '分享本关' : text;
  }

  setHintState({ available = true, active = false, loading = false } = {}) {
    const btn = this.el.btnHint;
    if (!btn) return;
    btn.hidden = !available;
    btn.disabled = !available || loading;
    btn.classList.toggle('btn-hint-active', Boolean(active && !loading));
    btn.setAttribute('aria-pressed', active ? 'true' : 'false');
    btn.textContent = loading ? '求解中…' : active ? '隐藏提示' : '提示';
  }

  setPauseMeta(text) {
    this.el.pauseMeta.textContent = text || '';
    this.el.pauseMeta.hidden = !text;
  }

  updatePrefetch(snap, visible) {
    const widget = this.el.prefetchWidget;
    if (!visible || !snap || snap.status === 'idle') {
      widget.hidden = true;
      return;
    }
    widget.hidden = false;
    widget.dataset.status = snap.status;
    const pct = Math.max(0, Math.min(100, Number(snap.progress || 0)));
    this.el.prefetchFill.style.width = `${pct}%`;
    this.el.prefetchBar.setAttribute('aria-valuenow', String(pct));

    if (snap.status === 'loading-engine') {
      this.el.prefetchTitle.textContent = `下一关 #${snap.seed}`;
      this.el.prefetchBadge.textContent = `${pct}%`;
      this.el.prefetchSub.textContent = '正在唤醒生成器…';
    } else if (snap.status === 'generating') {
      this.el.prefetchTitle.textContent = `下一关 #${snap.seed}`;
      this.el.prefetchBadge.textContent = `${pct}%`;
      this.el.prefetchSub.textContent = '后台预生成中，游玩不受影响';
    } else if (snap.status === 'ready') {
      this.el.prefetchTitle.textContent = `下一关 #${snap.seed}`;
      this.el.prefetchBadge.textContent = '已就绪';
      const steps = snap.result?.steps ? `${snap.result.steps} 步最优 · ` : '';
      this.el.prefetchSub.textContent = snap.result?.from_cache
        ? `${steps}命中本地缓存，随时开局`
        : `${steps}随时可点「下一关」秒开`;
    } else if (snap.status === 'error') {
      this.el.prefetchTitle.textContent = `下一关 #${snap.seed}`;
      this.el.prefetchBadge.textContent = '重试';
      this.el.prefetchSub.textContent = snap.error || '生成失败，点击下一关可重新生成';
    }

    if (this.isRandomMode && this.isWinOpen()) {
      this.syncWinNextButton(snap);
    }
  }

  syncWinNextButton(snap) {
    if (!this.isRandomMode) return;
    if (!snap || snap.status === 'idle') {
      this.el.btnNext.textContent = '下一关';
      return;
    }
    if (snap.status === 'ready') {
      this.el.btnNext.textContent = `下一关 (#${snap.seed})`;
    } else if (snap.status === 'generating' || snap.status === 'loading-engine') {
      this.el.btnNext.textContent = `下一关 (${snap.progress}%)`;
    } else {
      this.el.btnNext.textContent = '下一关';
    }
  }

  showFail(text, { canRate = false } = {}) {
    this.el.failText.textContent = text;
    this.el.btnFailRate.hidden = !canRate;
    this.el.failBanner.hidden = false;
  }

  hideFail() {
    this.el.failBanner.hidden = true;
    this.el.btnFailRate.hidden = true;
  }

  resetRatings({ isRandom, metaText = '', canCollect = false }) {
    this.isRandomMode = isRandom;
    this.winRating.reset();
    this.failRating.reset();
    this.el.winRatingCard.hidden = !isRandom;
    this.el.failRatingMeta.textContent = metaText;
    if (!canCollect && isRandom) {
      this.el.winRatingCard.querySelector('.rating-prompt').textContent =
        '可先体验打分（目前处于仅本地游玩模式）';
    } else if (isRandom) {
      this.el.winRatingCard.querySelector('.rating-prompt').textContent =
        '这关实际体感难度如何？（0 极易 — 100 极难）';
    }
  }

  markRatingSubmitted({ score, algoScore }) {
    this.winRating.markRecorded({ score, algoScore });
    this.failRating.markRecorded({ score, algoScore });
  }

  showWin(steps, nextLevelName, { isRandom = false, metaText = '', prefetchSnap = null } = {}) {
    this.hideFail();
    this.hideFailRating();
    this.isRandomMode = isRandom;
    this.el.winSteps.textContent = `步数 ${steps}`;
    this.el.winMeta.textContent = metaText;
    this.el.winMeta.hidden = !metaText;

    if (isRandom) {
      this.el.btnNext.hidden = false;
      this.syncWinNextButton(prefetchSnap);
    } else {
      this.el.btnNext.hidden = !nextLevelName;
      this.el.btnNext.textContent = '下一关';
      this.el.btnNext.title = nextLevelName ? `下一关：${nextLevelName}` : '';
    }

    this.el.winPanel.hidden = false;
    (this.el.btnNext.hidden ? this.el.btnReplay : this.el.btnNext).focus({ preventScroll: true });
  }

  hideWin() {
    this.el.winPanel.hidden = true;
    this.doc.activeElement?.blur?.();
  }

  showFailRating() {
    this.el.failRatingPanel.hidden = false;
  }

  hideFailRating() {
    this.el.failRatingPanel.hidden = true;
  }

  showPause() {
    this.el.pausePanel.hidden = false;
    this.el.btnResume.focus({ preventScroll: true });
  }

  hidePause() {
    this.el.pausePanel.hidden = true;
    this.doc.activeElement?.blur?.();
  }

  showConsent() {
    this.el.consentPanel.hidden = false;
    this.el.btnConsentAccept.focus({ preventScroll: true });
  }

  hideConsent() {
    this.el.consentPanel.hidden = true;
  }

  showLoading(text = '正在加载…', withBar = false) {
    this.el.loadingText.textContent = text;
    this.el.loadingTrack.hidden = !withBar;
    this.el.loading.hidden = false;
  }

  hideLoading() {
    this.el.loading.hidden = true;
  }

  isWinOpen() {
    return !this.el.winPanel.hidden;
  }

  isPauseOpen() {
    return !this.el.pausePanel.hidden;
  }

  isFailRatingOpen() {
    return !this.el.failRatingPanel.hidden;
  }

  isConsentOpen() {
    return !this.el.consentPanel.hidden;
  }

  isModalOpen() {
    return (
      this.isMenuOpen() ||
      this.isWinOpen() ||
      this.isPauseOpen() ||
      this.isFailRatingOpen() ||
      this.isConsentOpen()
    );
  }
}
