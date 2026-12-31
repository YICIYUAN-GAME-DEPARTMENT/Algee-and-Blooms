using System;
using System.Text.Json;
using Godot;

namespace Growth.Algorithms.Generation;

/// <summary>
/// GenerationService 的后台预取（Plan B）部分：低优先级线程预生成下一关并落盘缓存，
/// 以及前台 Begin 接管后的预取收尾。不负责前台任务推进与旧路线轮询。
/// 对外入口：Prefetch / StopPrefetch / PrefetchStatusJson。
/// </summary>
public partial class GenerationService : RefCounted
{
    /// <summary>
    /// Plan B 后台预取：低优先级后台线程预生成下一关并落盘缓存；
    /// 已命中缓存立即返回 true，已启动或正在进行中返回 false。
    /// </summary>
    public bool Prefetch(long seed, string tier, int levelIndex)
    {
        string safeTier = string.IsNullOrEmpty(tier) ? "normal" : tier;
        int actId = _actId;
        (GeneratorModel effectiveModel, string source) = ResolveModel(seed, levelIndex, safeTier);
        string cacheTier = CacheTierFor(safeTier, effectiveModel, source, actId);
        if (_cache != null && _cache.TryGet(seed, cacheTier, GeneratorVersion, out _))
        {
            return true;
        }
        lock (_prefetchLock)
        {
            if (_prefetchWorker != null
                && _prefetchWorker.IsAlive
                && _prefetchSeed == seed
                && _prefetchCacheTier == cacheTier
                && !_prefetchCancel)
            {
                return false;
            }
        }

        StopPrefetch();

        ObstacleModel obstacleModel = _obstacleModel;
        string obstacleModelKey = ModelKey();
        string generatorModelKey = GenKeyFor(effectiveModel);
        GenerationCache cache = _cache;
        var token = new PrefetchToken();
        // 开关在主线程解析并传入后台线程：预取与前台使用同一诊断口径。
        bool diagnostics = GenerationDiagnostics.Resolve(_diagnosticsOverride);

        lock (_prefetchLock)
        {
            _prefetchToken = token;
            _prefetchCancel = false;
            _prefetchDone = false;
            _prefetchSeed = seed;
            _prefetchTier = safeTier;
            _prefetchCacheTier = cacheTier;
            _prefetchResultJson = "";
            _prefetchError = "";
            _prefetchAdopted = false;
            _prefetchWorker = new System.Threading.Thread(() => RunPrefetchWorker(
                seed, safeTier, levelIndex, actId, cacheTier, obstacleModel, effectiveModel,
                source, obstacleModelKey, generatorModelKey, cache, token, diagnostics))
            {
                IsBackground = true,
                Name = "AlgeePrefetch",
                Priority = System.Threading.ThreadPriority.Lowest,
            };
            _prefetchWorker.Start();
        }
        return false;
    }

    /// <summary>中止后台预取并等待线程安全退出，重置预取状态。</summary>
    public void StopPrefetch()
    {
        System.Threading.Thread worker;
        lock (_prefetchLock)
        {
            _prefetchCancel = true;
            if (_prefetchToken != null)
            {
                _prefetchToken.Cancelled = true;
            }
            worker = _prefetchWorker;
        }
        if (worker != null && worker.IsAlive)
        {
            worker.Join(5000);
        }
        lock (_prefetchLock)
        {
            if (_prefetchWorker == worker)
            {
                _prefetchWorker = null;
                _prefetchToken = null;
            }
            _prefetchAdopted = false;
            _prefetchDone = false;
            _prefetchSeed = 0;
            _prefetchTier = "";
            _prefetchCacheTier = "";
            _prefetchResultJson = "";
            _prefetchError = "";
        }
    }

    /// <summary>查询后台预取状态 JSON（active / done / seed / tier / cached）。</summary>
    public string PrefetchStatusJson()
    {
        bool active;
        bool done;
        long seed;
        string tier;
        string cacheTier;
        bool adopted;
        string error;
        lock (_prefetchLock)
        {
            done = _prefetchDone;
            active = !done && _prefetchWorker != null && _prefetchWorker.IsAlive;
            seed = _prefetchSeed;
            tier = _prefetchTier;
            cacheTier = _prefetchCacheTier;
            adopted = _prefetchAdopted;
            error = _prefetchError;
        }
        bool cached = !string.IsNullOrEmpty(cacheTier)
            && _cache != null
            && _cache.TryGet(seed, cacheTier, GeneratorVersion, out _);
        var status = new System.Collections.Generic.Dictionary<string, object>
        {
            ["active"] = active,
            ["done"] = done,
            ["seed"] = seed,
            ["tier"] = tier,
            ["cached"] = cached,
            ["adopted"] = adopted,
            ["error"] = error,
        };
        return JsonSerializer.Serialize(status, JsonOptions);
    }

    private void RunPrefetchWorker(
        long seed,
        string tier,
        int levelIndex,
        int actId,
        string cacheTier,
        ObstacleModel obstacleModel,
        GeneratorModel effectiveModel,
        string source,
        string obstacleModelKey,
        string generatorModelKey,
        GenerationCache cache,
        PrefetchToken token,
        bool diagnostics)
    {
        try
        {
            GenerationResult result;
            bool aborted = false;
            // 前台与预取走同一个 GenerationJob 门面：evolution 委托 EvolutionGenerationJob，
            // 旧模型委托 LegacyGenerationJob。预取仅通过 budget / mode / 取消谓词区分。
            bool isEvolution = effectiveModel == GeneratorModel.FlowerEvolution;
            var cfg = new GeneratorConfig
            {
                Seed = seed,
                Difficulty = tier,
                ObstacleModel = obstacleModel,
                GeneratorModel = effectiveModel,
                GenerationSource = source,
                LevelIndex = levelIndex,
                ActId = actId,
                Candidates = effectiveModel switch
                {
                    GeneratorModel.TemplateField => 4,
                    GeneratorModel.Commitment => 1,
                    GeneratorModel.Existence => 1,
                    GeneratorModel.MotifRoute => 2,
                    GeneratorModel.FlowerEvolution => 1,
                    _ => 4,
                },
                SearchAttempts = effectiveModel is GeneratorModel.Commitment
                    or GeneratorModel.Existence or GeneratorModel.MotifRoute
                    or GeneratorModel.FlowerEvolution
                    ? 1
                    : 10,
                // 旧预取的 evolution 分支只调用一次生成：失败不重试；其余模型沿用默认上限。
                MaxAttempts = isEvolution ? 1 : 48,
            };
            // evolution 预取沿用 Deep 自己的墙钟预算（不叠加 Background 的 8s 熔断）；
            // 旧模型仍按 Background 预算。
            GenerationBudget budget = isEvolution
                ? GenerationBudget.Unlimited()
                : GenerationBudget.For(GenerationBudgetTier.Background);
            Func<bool> cancelled = () => token.Cancelled || _prefetchCancel;
            Func<bool> softStop = () =>
            {
                long dl = System.Threading.Volatile.Read(ref token.SoftDeadlineTicks);
                return dl > 0 && System.Diagnostics.Stopwatch.GetTimestamp() >= dl;
            };
            var job = new GenerationJob(
                cfg, budget,
                isEvolution ? EvolutionBudgetMode.Deep : EvolutionBudgetMode.Fast,
                cancelled, diagnostics, softStop);
            while (!job.Done)
            {
                if (token.Cancelled || _prefetchCancel)
                {
                    return;
                }
                job.Advance(20.0);
            }
            result = job.Result;
            aborted = job.BudgetAborted;
            if (isEvolution && result != null && result.Success && result.Spec != null)
            {
                result.Spec.LevelId = levelIndex;
                if (string.IsNullOrEmpty(result.Spec.GenerationSource))
                {
                    result.Spec.GenerationSource = "evolution";
                }
            }

            if (token.Cancelled || _prefetchCancel)
            {
                return;
            }
            if (result != null && result.Success)
            {
                string json = Serialize(seed, tier, result, aborted, obstacleModelKey, generatorModelKey);
                cache?.Put(seed, cacheTier, GeneratorVersion, json);
                lock (_prefetchLock)
                {
                    if (_prefetchToken == token)
                    {
                        _prefetchResultJson = json;
                    }
                }
            }
            else
            {
                lock (_prefetchLock)
                {
                    if (_prefetchToken == token)
                    {
                        _prefetchError = result?.Reason ?? "后台预生成失败";
                    }
                }
            }
        }
        catch (Exception ex)
        {
            // 不在后台线程调用 Godot API（如 GD.PushWarning）；仅记录错误字符串。
            lock (_prefetchLock)
            {
                if (_prefetchToken == token)
                {
                    _prefetchError = "后台预生成异常：" + ex.Message;
                }
            }
        }
        finally
        {
            lock (_prefetchLock)
            {
                if (_prefetchToken == token)
                {
                    _prefetchDone = true;
                }
            }
        }
    }

    private bool FinalizeAdoptedPrefetch()
    {
        System.Threading.Thread worker;
        lock (_prefetchLock)
        {
            worker = _prefetchWorker;
        }
        if (worker != null)
        {
            worker.Join();
        }
        string json;
        bool cancelled;
        lock (_prefetchLock)
        {
            cancelled = _prefetchCancel;
            json = _prefetchResultJson;
            if (_prefetchWorker == worker)
            {
                _prefetchWorker = null;
                _prefetchToken = null;
            }
            _prefetchAdopted = false;
        }
        if (cancelled)
        {
            _done = true;
            _error = "已取消";
            return true;
        }
        if (string.IsNullOrEmpty(json)
            && _cache != null
            && _cache.TryGet(_seed, CacheTier(), GeneratorVersion, out string cached))
        {
            json = cached;
        }
        if (!string.IsNullOrEmpty(json))
        {
            _resultJson = json;
            TryStartRouteFromCached(json);
            _done = true;
            return true;
        }
        // 承接的预生成未产出有效结果：回退到前台任务继续生成。
        StartForegroundJob();
        return false;
    }
}
