using System;
using Godot;

namespace Growth.Algorithms.Generation;

/// <summary>
/// GenerationService 的前台任务推进部分：Begin 启动 / 接管、Advance 轮询、Cancel 取消、
/// 线程退出与 FinalizeJob 收尾、GenerateNow 同步兜底。
/// 不负责后台预取线程的创建与旧路线轮询。
/// </summary>
public partial class GenerationService : RefCounted
{
    /// <summary>开始一次生成；缓存命中时立即完成并返回 true。</summary>
    public bool Begin(long seed, string tier, string budgetTier)
    {
        // 同一服务只保留一个前台任务：先等旧前台线程在安全点退出，避免两套阶段/取消标记互相覆盖。
        StopWorker();
        _routeSolver.Stop();
        _routeActive = false;
        _routeApplied = false;
        _seed = seed;
        _tier = string.IsNullOrEmpty(tier) ? "normal" : tier;
        _budgetTier = string.IsNullOrEmpty(budgetTier) ? "background" : budgetTier;
        _job = null;
        _done = false;
        _fromCache = false;
        _resultJson = "";
        _error = "";
        _prefetchAdopted = false;

        // v4 Portfolio：先按 hash(seed, index) 定来源，再决定实际生成引擎（缓存键包含来源）。
        (_effectiveModel, _source) = ResolveModel(_seed, _levelIndex, _tier);
        string cacheTier = CacheTier();

        if (_cache != null && _cache.TryGet(_seed, cacheTier, GeneratorVersion, out string cached))
        {
            _resultJson = cached;
            _done = true;
            _fromCache = true;
            TryStartRouteFromCached(cached);
            return true;
        }

        // Plan B 智能承接：若后台预取正在生成相同的 (seed, cacheTier)，直接接管，避免重复计算。
        bool adopted = false;
        lock (_prefetchLock)
        {
            if (_prefetchWorker != null
                && _prefetchSeed == _seed
                && _prefetchCacheTier == cacheTier
                && !_prefetchCancel)
            {
                if (_prefetchWorker.IsAlive)
                {
                    _prefetchAdopted = true;
                    adopted = true;
                    if (_prefetchToken != null)
                    {
                        long deadline = System.Diagnostics.Stopwatch.GetTimestamp()
                            + (long)(9.0 * System.Diagnostics.Stopwatch.Frequency);
                        System.Threading.Volatile.Write(ref _prefetchToken.SoftDeadlineTicks, deadline);
                    }
                    try
                    {
                        _prefetchWorker.Priority = System.Threading.ThreadPriority.BelowNormal;
                    }
                    catch (Exception)
                    {
                        // 线程可能刚好结束，忽略优先级提升异常。
                    }
                }
                else if (!string.IsNullOrEmpty(_prefetchResultJson))
                {
                    _resultJson = _prefetchResultJson;
                    _done = true;
                    _fromCache = true;
                    _prefetchWorker = null;
                    _prefetchToken = null;
                    TryStartRouteFromCached(_resultJson);
                    return true;
                }
            }
        }
        if (adopted)
        {
            return false;
        }

        // 种子/档位不匹配：先停掉后台预取，把全部 CPU 留给前台加载。
        StopPrefetch();
        StartForegroundJob();
        return false;
    }

    private void StartForegroundJob()
    {
        var cfg = new GeneratorConfig
        {
            Seed = _seed,
            Difficulty = _tier,
            ObstacleModel = _obstacleModel,
            GeneratorModel = _effectiveModel,
            GenerationSource = _source,
            LevelIndex = _levelIndex,
            ActId = _actId,
            // 模板模式多给候选：后台生成不占主线程，用更多候选换质量（加载屏有小游戏等待）。
            // commitment / existence / evolution 每个候选内部已含完整搜索，服务层只取 1 个候选。
            Candidates = _effectiveModel switch
            {
                GeneratorModel.TemplateField => 6,
                GeneratorModel.Commitment => 1,
                GeneratorModel.Existence => 1,
                GeneratorModel.MotifRoute => 2,
                GeneratorModel.FlowerEvolution => 1,
                _ => 4,
            },
            SearchAttempts = _effectiveModel is GeneratorModel.Commitment
                or GeneratorModel.Existence or GeneratorModel.MotifRoute
                or GeneratorModel.FlowerEvolution
                ? 1
                : 10,
        };
        GenerationBudget budget = GenerationBudget.For(GenerationBudget.ParseTier(_budgetTier));
        // 诊断开关在主线程解析后传入：QA/dev 或显式开启才跑交互特征 / V6 证书。
        bool diagnostics = GenerationDiagnostics.Resolve(_diagnosticsOverride);
        _job = new GenerationJob(cfg, budget, EvolutionBudgetMode.Fast, null, diagnostics);
        _workerFaulted = false;
        _worker = new System.Threading.Thread(RunWorker)
        {
            IsBackground = true,
            Name = "AlgeeGeneration",
            // 低于普通优先级：主线程的小游戏 / 渲染优先拿到 CPU。
            Priority = System.Threading.ThreadPriority.BelowNormal,
        };
        _worker.Start();
    }

    /// <summary>轮询后台生成是否完成；frameBudgetMs 仅为兼容旧调用，主线程不做生成计算。</summary>
    public bool Advance(double frameBudgetMs)
    {
        _ = frameBudgetMs;
        if (_done)
        {
            return true;
        }
        if (_prefetchAdopted)
        {
            System.Threading.Thread pWorker;
            lock (_prefetchLock)
            {
                pWorker = _prefetchWorker;
            }
            if (pWorker != null && pWorker.IsAlive)
            {
                return false;
            }
            return FinalizeAdoptedPrefetch();
        }
        if (_job == null)
        {
            _done = true;
            _error = "未调用 Begin";
            return true;
        }
        if (_worker != null && _worker.IsAlive)
        {
            return false;
        }
        return FinalizeJob();
    }

    /// <summary>离开加载屏时中止后台生成；下一次 Begin 会等待旧线程退出。</summary>
    public void Cancel()
    {
        if (_done)
        {
            return;
        }
        if (_prefetchAdopted)
        {
            lock (_prefetchLock)
            {
                _prefetchCancel = true;
                if (_prefetchToken != null)
                {
                    _prefetchToken.Cancelled = true;
                }
            }
        }
        GenerationTrace.RequestCancel();
    }

    private void StopWorker()
    {
        if (_worker == null)
        {
            return;
        }
        if (_worker.IsAlive)
        {
            GenerationTrace.RequestCancel();
            _worker.Join();
        }
        _worker = null;
    }

    private void RunWorker()
    {
        try
        {
            _job?.RunToCompletion();
        }
        catch (Exception ex)
        {
            _workerFaulted = true;
            _error = "生成异常：" + ex.Message;
        }
    }

    /// <summary>后台线程结束（或同步跑完）后，在主线程序列化并写缓存。</summary>
    private bool FinalizeJob()
    {
        if (_worker != null)
        {
            _worker.Join();
            _worker = null;
        }
        if (_workerFaulted)
        {
            _done = true;
            return true;
        }
        GenerationResult result = _job.Result;
        _resultJson = Serialize(_seed, _tier, result, _job.BudgetAborted);
        if (result != null && result.Success && _cache != null)
        {
            _cache.Put(_seed, CacheTier(), GeneratorVersion, _resultJson);
        }
        // v6.1 P3：生成阶段没有路线（存在性优先）时，进入关卡前就开始后台求解。
        if (result != null && result.Success && result.Spec != null
            && string.IsNullOrEmpty(result.Solution?.Route))
        {
            StartRouteSolve(result.Spec.ToJson());
        }
        if (result == null || !result.Success)
        {
            _error = string.IsNullOrEmpty(_error) ? (result?.Reason ?? "生成失败") : _error;
        }
        _done = true;
        return true;
    }

    /// <summary>同步生成（首关兜底 / 工具）：等后台任务跑完后直接取结果。</summary>
    public string GenerateNow(long seed, string tier, string budgetTier)
    {
        Begin(seed, tier, budgetTier);
        if (!_done)
        {
            if (_prefetchAdopted)
            {
                System.Threading.Thread pWorker;
                lock (_prefetchLock)
                {
                    pWorker = _prefetchWorker;
                }
                pWorker?.Join();
                if (FinalizeAdoptedPrefetch())
                {
                    return _resultJson;
                }
            }
            if (_worker != null)
            {
                _worker.Join();
                _worker = null;
            }
            if (!_done)
            {
                FinalizeJob();
            }
        }
        return _resultJson;
    }
}
