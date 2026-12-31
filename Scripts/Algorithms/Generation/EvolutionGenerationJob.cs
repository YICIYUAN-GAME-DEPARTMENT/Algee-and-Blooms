using System;
using System.Collections.Generic;
using System.Diagnostics;

namespace Growth.Algorithms.Generation;

/// <summary>
/// 现役 evolution 生成任务（<see cref="GeneratorModel.FlowerEvolution"/> 的唯一快速路径）：
/// 只调用 FlowerEvolutionGenerator.RunAttempt（前台 Fast；后台预取由调用方传入 Deep），
/// 不再包含旧模型分发 / 模板降级 / 黏菌兜底 / DesignFairness。
/// 分帧与同步顺序、RNG seed 口径保持与旧 GenerationJob 的 evolution 分支一致；
/// 诊断字段（交互特征 / V6 证书）只在 GenerationDiagnostics 开启时附加，与预取共用同一 Finish。
/// </summary>
internal sealed class EvolutionGenerationJob : IGenerationJob
{
    private readonly GeneratorConfig _cfg;
    private readonly GenerationBudget _budget;
    private readonly EvolutionBudgetMode _mode;
    private readonly Func<bool> _cancelled;
    private readonly Func<bool> _softStop;
    private readonly bool _diagnostics;
    private readonly int _candidates;
    private readonly int _attemptsPerCandidate;
    private readonly int _searchAttempts;
    private readonly int _targetSteps;
    private readonly MapElitesArchive _archive;
    private readonly Dictionary<string, int> _reasonCounts = new();

    private int _cand;
    private int _attempt;
    private int _totalAttempts;
    private double _units;
    private double _workMs;
    private string _lastReason = "";
    private volatile bool _done;
    private bool _aborted;
    private GenerationResult _result;
    private int _bestSelectedQuality = int.MinValue;
    private int _staleCandidates;
    private bool _stoppedEarly;

    public EvolutionGenerationJob(GeneratorConfig cfg, GenerationBudget budget,
        EvolutionBudgetMode mode, Func<bool> cancelled, bool diagnostics,
        Func<bool> softStop = null)
    {
        _cfg = cfg ?? throw new ArgumentNullException(nameof(cfg));
        if (cfg.GeneratorModel != GeneratorModel.FlowerEvolution)
        {
            throw new ArgumentException(
                "EvolutionGenerationJob 只接受 GeneratorModel.FlowerEvolution", nameof(cfg));
        }
        _budget = budget ?? GenerationBudget.Unlimited();
        _mode = mode;
        _cancelled = cancelled;
        _softStop = softStop;
        _diagnostics = diagnostics;
        _cfg.EnableFairnessGate = false;
        _candidates = Math.Max(
            _budget.MaxCandidates > 0 ? Math.Min(cfg.Candidates, _budget.MaxCandidates) : cfg.Candidates,
            1);
        _attemptsPerCandidate = Math.Max(cfg.MaxAttempts, 1);
        int search = Math.Clamp(cfg.SearchAttempts, 1, _attemptsPerCandidate);
        _searchAttempts = _budget.MaxSearchAttempts > 0
            ? Math.Min(search, _budget.MaxSearchAttempts)
            : search;
        _targetSteps = GenerationTargets.SampleTargetSteps(cfg);
        _archive = new MapElitesArchive(_targetSteps);
    }

    public bool Done => _done;
    public bool BudgetAborted => _aborted;
    public int Attempts => _totalAttempts;
    public double WorkUnits => _units;
    public int TargetSteps => _targetSteps;
    public bool AdaptiveStopped => _stoppedEarly;
    public int CandidatesUsed => _cand;
    public GenerationResult Result => _result;
    public IReadOnlyDictionary<string, int> ReasonCounts => _reasonCounts;
    /// <summary>当前正在进行的阶段（由生成器上报，供加载屏显示）。</summary>
    public string Phase => GenerationTrace.PhaseOnly;
    /// <summary>evolution 没有旧模型的降级候选，恒为 0。</summary>
    public int Fallbacks => 0;
    /// <summary>单次尝试的最长耗时（诊断用，验证加载屏卡顿上界）。</summary>
    public double MaxAttemptMilliseconds { get; private set; }

    /// <summary>估算进度 0–1：尝试次数与工作单元取较大者，完成后为 1。</summary>
    public double ProgressFraction
    {
        get
        {
            if (_done)
            {
                return 1.0;
            }
            int plannedAttempts = Math.Max(1,
                _candidates * Math.Min(_attemptsPerCandidate, Math.Max(_searchAttempts, 1)));
            double byAttempts = _totalAttempts / (double)plannedAttempts;
            double byUnits = _budget.MaxUnits > 0 ? _units / _budget.MaxUnits : 0.0;
            return Math.Min(0.95, Math.Max(byAttempts, byUnits));
        }
    }

    private bool IsCancelled()
    {
        return _cancelled != null ? _cancelled() : GenerationTrace.Cancelled;
    }

    /// <summary>推进生成，直到本帧预算耗尽或任务完成；返回本次消耗的毫秒数。</summary>
    public double Advance(double frameBudgetMs)
    {
        if (_done)
        {
            return 0;
        }
        bool isolated = _cancelled != null;
        if (isolated)
        {
            GenerationTrace.BindThreadContext(_cancelled, true);
        }
        try
        {
            double start = NowMs();
            double used = 0;
            // 分帧模式每次只推进一次尝试，确保两次尝试之间一定有渲染机会；
            // 超大预算（同步 GenerateNow / 工具）仍一次跑完。
            int attemptLimit = frameBudgetMs >= 1000.0 ? int.MaxValue : 1;
            int ran = 0;
            while (!_done && ran < attemptLimit)
            {
                StepAttempt();
                ran++;
                used = NowMs() - start;
                if (used >= frameBudgetMs)
                {
                    break;
                }
            }
            _workMs += used;
            CheckBreakers();
            return used;
        }
        finally
        {
            if (isolated)
            {
                GenerationTrace.ClearThreadContext();
            }
        }
    }

    /// <summary>同步跑完（工具 / 测试 / 首关兜底；后台线程也走这条）。</summary>
    public GenerationResult RunToCompletion()
    {
        bool isolated = _cancelled != null;
        if (isolated)
        {
            GenerationTrace.BindThreadContext(_cancelled, true);
        }
        try
        {
            while (!_done)
            {
                if (IsCancelled())
                {
                    _done = true;
                    _aborted = true;
                    return _result;
                }
                double t0 = NowMs();
                StepAttempt();
                _workMs += NowMs() - t0;
                CheckBreakers();
            }
            return _result;
        }
        finally
        {
            if (isolated)
            {
                GenerationTrace.ClearThreadContext();
            }
        }
    }

    private void StepAttempt()
    {
        if (_done)
        {
            return;
        }
        if (_cand >= _candidates)
        {
            Finish(false);
            return;
        }

        _totalAttempts++;
        GenerationTrace.Report("进化优化关卡");
        GenerationTrace.BeginAttempt(_budget.AttemptMilliseconds);
        long attemptStarted = Stopwatch.GetTimestamp();
        AttemptResult attempt = FlowerEvolutionGenerator.RunAttempt(
            _cfg, _targetSteps, _cand, _attempt, _mode, IsCancelled, _softStop);
        double attemptMs = (Stopwatch.GetTimestamp() - attemptStarted) * (1000.0 / Stopwatch.Frequency);
        if (attemptMs > MaxAttemptMilliseconds)
        {
            MaxAttemptMilliseconds = attemptMs;
        }
        _units += attempt.AreaFactor;

        if (!attempt.Success || attempt.Candidate == null)
        {
            _lastReason = string.IsNullOrEmpty(attempt.Reason) ? "进化生成失败" : attempt.Reason;
            _reasonCounts[_lastReason] = _reasonCounts.TryGetValue(_lastReason, out int n) ? n + 1 : 1;
            NextAttempt();
            return;
        }

        // 演化候选内部已完成反事实门控与重放验证，直接结束本候选。
        _archive.Add(attempt.Candidate);
        NextCandidate();
    }

    private void NextAttempt()
    {
        _attempt++;
        if (_attempt >= _attemptsPerCandidate)
        {
            NextCandidate();
        }
    }

    private void NextCandidate()
    {
        _cand++;
        _attempt = 0;
        if (_cand >= _candidates)
        {
            Finish(false);
            return;
        }
        if (TryAdaptiveStop())
        {
            _stoppedEarly = true;
            Finish(false);
        }
    }

    /// <summary>
    /// 自适应预算：候选数达到档位下限、且连续若干候选没有刷新“当前最优候选”的质量，
    /// 同时当前最优已进入目标步数带时，提前结束本轮生成。与旧 GenerationJob 口径一致。
    /// </summary>
    private bool TryAdaptiveStop()
    {
        if (!_cfg.AdaptiveBudget || _archive.Count == 0)
        {
            return false;
        }
        (int floor, int staleLimit) = _cfg.Difficulty switch
        {
            "hard" => (3, 1),
            "expert" => (4, 1),
            _ => (2, 1),
        };
        GenerationResult best = _archive.Select(out _, out bool miss);
        int quality = best?.Score?.Quality ?? 0;
        if (quality > _bestSelectedQuality)
        {
            _bestSelectedQuality = quality;
            _staleCandidates = 0;
        }
        else
        {
            _staleCandidates++;
        }
        return _cand >= floor && !miss && _staleCandidates >= staleLimit;
    }

    private void CheckBreakers()
    {
        if (_done)
        {
            return;
        }
        if (_budget.MaxUnits > 0 && _units >= _budget.MaxUnits)
        {
            Finish(true);
            return;
        }
        if (_budget.MaxMilliseconds > 0 && _workMs >= _budget.MaxMilliseconds)
        {
            Finish(true);
        }
    }

    private void Finish(bool aborted)
    {
        if (_done)
        {
            return;
        }
        _done = true;
        _aborted = aborted;

        GenerationResult best = _archive.Select(out _, out _);
        if (best == null)
        {
            _result = new GenerationResult
            {
                Success = false,
                Reason = string.IsNullOrEmpty(_lastReason) ? "多次尝试未找到可验证关卡" : _lastReason,
                Attempts = _totalAttempts,
                TargetSteps = _targetSteps,
                TargetMiss = true,
                BudgetAborted = aborted,
                WorkUnits = _units,
            };
            return;
        }

        // 与旧 GenerationJob.Finish 的 evolution 分支 / 预取口径对齐：
        // 目标步数用实际规范步数；工作单元 / 预算单位 / 候选计数统一写入。
        best.Attempts = _totalAttempts;
        best.TargetSteps = best.Spec != null && best.Spec.TargetSteps > 0
            ? best.Spec.TargetSteps
            : (best.Solution?.Steps ?? 0);
        best.TargetDelta = 0;
        best.TargetMiss = false;
        if (best.Score != null)
        {
            best.Score.TargetSteps = best.TargetSteps;
            best.Score.TargetMiss = false;
        }
        best.ArchiveCells = _archive.Count;
        best.BudgetAborted = aborted;
        best.WorkUnits = _units;
        if (best.Spec != null)
        {
            best.Spec.BudgetUnits = (int)Math.Round(_units, MidpointRounding.AwayFromZero);
            if (string.IsNullOrEmpty(best.Spec.GenerationSource))
            {
                best.Spec.GenerationSource = !string.IsNullOrEmpty(_cfg.GenerationSource)
                    ? _cfg.GenerationSource
                    : "evolution";
            }
        }
        if (best.Metrics != null)
        {
            best.Metrics["candidates_used"] = _cand;
            if (_stoppedEarly)
            {
                best.Metrics["adaptive_stop"] = 1.0;
            }
        }
        // 交互特征 / V6 证书：仅诊断开启时执行（与预取路径完全相同的入口）。
        GenerationDiagnostics.Attach(best, _diagnostics);
        _result = best;
    }

    private static double NowMs()
    {
        return Stopwatch.GetTimestamp() * (1000.0 / Stopwatch.Frequency);
    }
}
