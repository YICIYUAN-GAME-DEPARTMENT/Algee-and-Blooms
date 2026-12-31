using System;
using System.Collections.Generic;
using System.Diagnostics;

namespace Growth.Algorithms.Generation;

/// <summary>
/// 可暂停生成任务的公开门面。
/// 现役 evolution（GeneratorModel.FlowerEvolution）只走 EvolutionGenerationJob 直接路径；
/// 其余旧模型（RouteFirst / Physarum / TemplateField / Commitment / Existence / MotifRoute）
/// 委托 LegacyGenerationJob，保留旧分支、降级链与 DesignFairness 语义。
/// 每次 Advance 只推进若干次构建尝试，顺序与同步 GenerateCore 一致；
/// 诊断（交互特征 / V6 证书）默认仅 QA/dev 或显式开启时执行（见 GenerationDiagnostics）。
/// </summary>
public sealed class GenerationJob
{
    private readonly IGenerationJob _inner;

    /// <summary>保留旧有 (cfg, budget) 构造签名（二进制 / 源码兼容）：Fast + 无外部取消 + 按环境默认诊断。</summary>
    public GenerationJob(GeneratorConfig cfg, GenerationBudget budget)
        : this(cfg, budget, EvolutionBudgetMode.Fast, null, null)
    {
    }

    /// <summary>
    /// 构造生成任务。evolutionMode 仅对现役 evolution 路径生效；cancelled 同时透传给新旧路径，
    /// 非空时表示独立取消上下文（如后台预取），不清空全局前台 GenerationTrace。
    /// diagnosticsEnabled 为 null 时按 QA/dev 环境默认（production 正式包关闭）。
    /// </summary>
    public GenerationJob(GeneratorConfig cfg, GenerationBudget budget,
        EvolutionBudgetMode evolutionMode = EvolutionBudgetMode.Fast,
        Func<bool> cancelled = null,
        bool? diagnosticsEnabled = null,
        Func<bool> softStop = null)
    {
        if (cfg == null)
        {
            throw new ArgumentNullException(nameof(cfg));
        }
        if (cancelled == null)
        {
            GenerationTrace.Clear();
        }
        bool diagnostics = GenerationDiagnostics.Resolve(diagnosticsEnabled);
        _inner = cfg.GeneratorModel == GeneratorModel.FlowerEvolution
            ? new EvolutionGenerationJob(cfg, budget, evolutionMode, cancelled, diagnostics, softStop)
            : new LegacyGenerationJob(cfg, budget, cancelled, diagnostics);
    }

    public bool Done => _inner.Done;
    public bool BudgetAborted => _inner.BudgetAborted;
    public int Attempts => _inner.Attempts;
    public double WorkUnits => _inner.WorkUnits;
    public int TargetSteps => _inner.TargetSteps;
    public bool AdaptiveStopped => _inner.AdaptiveStopped;
    public int CandidatesUsed => _inner.CandidatesUsed;
    public GenerationResult Result => _inner.Result;
    public IReadOnlyDictionary<string, int> ReasonCounts => _inner.ReasonCounts;
    /// <summary>当前正在进行的阶段（由生成器上报，供加载屏显示）。</summary>
    public string Phase => _inner.Phase;
    /// <summary>已经产出的降级候选数（仅作诊断，不参与存档优先级）。</summary>
    public int Fallbacks => _inner.Fallbacks;
    /// <summary>单次尝试的最长耗时（诊断用，验证加载屏卡顿上界）。</summary>
    public double MaxAttemptMilliseconds => _inner.MaxAttemptMilliseconds;
    /// <summary>估算进度 0–1：尝试次数与工作单元取较大者，完成后为 1。</summary>
    public double ProgressFraction => _inner.ProgressFraction;

    /// <summary>推进生成，直到本帧预算耗尽或任务完成；返回本次消耗的毫秒数。</summary>
    public double Advance(double frameBudgetMs) => _inner.Advance(frameBudgetMs);

    /// <summary>同步跑完（工具 / 测试 / 首关兜底；后台线程也走这条）。</summary>
    public GenerationResult RunToCompletion() => _inner.RunToCompletion();
}

/// <summary>
/// 生成阶段的轻量上报（生成器 → 加载屏）。
/// 前台生成用 volatile 静态字段共享阶段与取消标记；后台预取等带独立取消谓词的任务通过
/// [ThreadStatic] 绑定本线程的取消谓词并抑制写全局阶段，避免与前台任务跨线程串扰。
/// </summary>
internal static class GenerationTrace
{
    private static volatile string _phase;
    private static volatile bool _cancelled;
    [ThreadStatic] private static long _deadlineTicks;
    [ThreadStatic] private static Func<bool> _threadCancelled;
    [ThreadStatic] private static bool _suppressGlobalPhase;

    public static string PhaseOnly => string.IsNullOrEmpty(_phase) ? "生成候选" : _phase;

    /// <summary>任务是否已被取消（独立上下文优先检查线程局部谓词，否则检查全局前台标记）。</summary>
    public static bool Cancelled => _threadCancelled != null ? _threadCancelled() : _cancelled;

    /// <summary>当前尝试是否已超出单次时间片（由生成器在安全点协作检查）。</summary>
    public static bool Expired =>
        Cancelled || (_deadlineTicks > 0 && Stopwatch.GetTimestamp() >= _deadlineTicks);

    public static void Report(string phase)
    {
        if (!_suppressGlobalPhase)
        {
            _phase = phase;
        }
    }

    /// <summary>为后台预取等独立任务绑定线程局部取消谓词，并可选抑制写全局加载屏阶段。</summary>
    public static void BindThreadContext(Func<bool> cancelled, bool suppressGlobalPhase)
    {
        _threadCancelled = cancelled;
        _suppressGlobalPhase = suppressGlobalPhase;
    }

    public static void ClearThreadContext()
    {
        _threadCancelled = null;
        _suppressGlobalPhase = false;
        _deadlineTicks = 0;
    }

    /// <summary>开始一次尝试；milliseconds ≤ 0 表示不限制。</summary>
    public static void BeginAttempt(double milliseconds)
    {
        _deadlineTicks = milliseconds > 0
            ? Stopwatch.GetTimestamp() + (long)(milliseconds * Stopwatch.Frequency / 1000.0)
            : 0;
    }

    /// <summary>请求中止当前任务；生成器在下一个安全点退出。</summary>
    public static void RequestCancel()
    {
        _cancelled = true;
    }

    public static void Clear()
    {
        _phase = null;
        _deadlineTicks = 0;
        _cancelled = false;
        _threadCancelled = null;
        _suppressGlobalPhase = false;
    }
}
