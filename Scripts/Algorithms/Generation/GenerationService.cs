using System;
using System.Text.Json;
using System.Text.Json.Serialization;
using Godot;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Scoring;

namespace Growth.Algorithms.Generation;

/// <summary>
/// GDScript 侧生成入口（S6/S7）：缓存 → 后台生成线程 → 结果 JSON。
/// 生成在低于普通优先级的后台线程执行，主线程每帧只轮询进度，
/// 保证加载屏的进度条 / 小游戏不被生成器抢占。
/// 用法（GDScript）：
///   var svc = load("res://Scripts/Algorithms/Generation/GenerationService.cs").new()
///   svc.call("SetupCache", "", 50)
///   var ready := bool(svc.call("Begin", seed, "normal", "loading"))
///   while not ready:
///       await get_tree().process_frame
///       ready = bool(svc.call("Advance", 4.0))
///   var data: Dictionary = JSON.parse_string(str(svc.call("ResultJson")))
/// 返回 JSON 字段：ok / spec_json / route / steps / score / target_steps /
/// target_delta / target_miss / budget_aborted / attempts / work_units / from_cache / reason。
/// </summary>
public partial class GenerationService : RefCounted
{
    // v30：反刷分演化（4 路贪心代理 + 紧参数上限 + 14 关真机校准分）；旧缓存失效。
    public const int GeneratorVersion = 30;
    private const string DefaultCacheDir = "user://generated";

    /// <summary>GDScript 侧读取生成器版本（BuildInfo / 遥测）。</summary>
    public int GetGeneratorVersion() => GeneratorVersion;

    private sealed class PrefetchToken
    {
        public volatile bool Cancelled;
    }

    private GenerationCache _cache;
    private GenerationJob _job;
    private System.Threading.Thread _worker;
    private volatile bool _workerFaulted;
    private long _seed;
    private string _tier = "normal";
    private string _budgetTier = "background";
    private int _levelIndex;
    private ObstacleModel _obstacleModel = ObstacleModel.PoissonCluster;
    private GeneratorModel _generatorModel = GeneratorModel.RouteFirst;
    private GeneratorModel _effectiveModel = GeneratorModel.RouteFirst;
    private string _source = "";
    private bool _done;
    private bool _fromCache;
    private string _resultJson = "";
    private string _error = "";

    // Plan B：游玩当前关时以最低优先级后台预取下一关，完成后写缓存并支持加载屏智能承接。
    private System.Threading.Thread _prefetchWorker;
    private PrefetchToken _prefetchToken;
    private volatile bool _prefetchCancel;
    private volatile bool _prefetchDone;
    private long _prefetchSeed;
    private string _prefetchTier = "";
    private string _prefetchCacheTier = "";
    private string _prefetchResultJson = "";
    private string _prefetchError = "";
    private volatile bool _prefetchAdopted;
    private readonly object _prefetchLock = new();

    // v6.1 P3：生成只保证存在性，规范路线由后台服务补齐。
    private readonly CanonicalRouteSolver _routeSolver = new();
    private bool _routeActive;
    private bool _routeApplied;
    private long _routeSeed;
    private string _routeCacheTier = "";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        WriteIndented = false,
    };

    /// <summary>配置缓存目录（空 = user://generated）；返回缓存容量。</summary>
    public int SetupCache(string dir, int maxEntries)
    {
        string path = string.IsNullOrEmpty(dir) ? ProjectSettings.GlobalizePath(DefaultCacheDir) : dir;
        _cache = new GenerationCache(path, maxEntries);
        return _cache.MaxEntries;
    }

    public string CacheDir()
    {
        return _cache?.DirectoryPath ?? "";
    }

    /// <summary>切换障碍模型（blue_noise / noise_cluster / poisson / wall_growth）。</summary>
    public string SetObstacleModel(string model)
    {
        _obstacleModel = model switch
        {
            "blue_noise" or "blue" => ObstacleModel.BlueNoise,
            "noise_cluster" or "noise" => ObstacleModel.NoiseCluster,
            "wall_growth" or "wall" => ObstacleModel.WallGrowth,
            _ => ObstacleModel.PoissonCluster,
        };
        return ModelKey();
    }

    private string ModelKey()
    {
        return _obstacleModel switch
        {
            ObstacleModel.BlueNoise => "blue_noise",
            ObstacleModel.NoiseCluster => "noise_cluster",
            ObstacleModel.WallGrowth => "wall_growth",
            _ => "poisson",
        };
    }

    /// <summary>切换生成模型（route_first / physarum / template / portfolio / evolution）。</summary>
    public string SetGeneratorModel(string model)
    {
        _generatorModel = model switch
        {
            "physarum" or "branch" => GeneratorModel.Physarum,
            "template" or "field" or "interaction" => GeneratorModel.TemplateField,
            "portfolio" or "auto" or "hybrid" => GeneratorModel.Portfolio,
            "commitment" or "ring" => GeneratorModel.Commitment,
            "existence" or "existence_family" or "family" => GeneratorModel.Existence,
            "motif" or "motif_route" or "purpose" => GeneratorModel.MotifRoute,
            "evolution" or "flower" or "evo" => GeneratorModel.FlowerEvolution,
            _ => GeneratorModel.RouteFirst,
        };
        _effectiveModel = _generatorModel == GeneratorModel.Portfolio
            ? GeneratorModel.RouteFirst
            : _generatorModel;
        return GenKey();
    }

    /// <summary>设置当前关卡序号（Portfolio 用 hash(seed, index) 做确定性调度）。</summary>
    public void SetLevelIndex(int index)
    {
        _levelIndex = index;
    }

    private string GenKey()
    {
        return GenKeyFor(_effectiveModel);
    }

    private static string GenKeyFor(GeneratorModel model)
    {
        return model switch
        {
            GeneratorModel.Physarum => "physarum",
            GeneratorModel.TemplateField => "template",
            GeneratorModel.Commitment => "commitment",
            GeneratorModel.Existence => "existence",
            GeneratorModel.MotifRoute => "motif",
            GeneratorModel.FlowerEvolution => "evolution",
            _ => "route_first",
        };
    }

    private (GeneratorModel EffectiveModel, string Source) ResolveModel(long seed, int levelIndex, string tier)
    {
        if (_generatorModel != GeneratorModel.Portfolio)
        {
            return (_generatorModel, "");
        }
        GenerationSource source = GenerationPortfolio.Choose(seed, levelIndex, tier);
        string sourceKey = GenerationPortfolio.Key(source);
        GeneratorModel effective = source == GenerationSource.Structured
            ? GeneratorModel.TemplateField
            : GeneratorModel.RouteFirst;
        return (effective, sourceKey);
    }

    private string CacheTierFor(string tier, GeneratorModel effectiveModel, string source)
    {
        string safeTier = string.IsNullOrEmpty(tier) ? "normal" : tier;
        string suffix = string.IsNullOrEmpty(source) ? "" : "-" + source;
        return safeTier + "-" + ModelKey() + "-" + GenKeyFor(effectiveModel) + suffix;
    }

    private string CacheTier()
    {
        return CacheTierFor(_tier, _effectiveModel, _source);
    }

    /// <summary>
    /// Plan B 后台预取：低优先级后台线程预生成下一关并落盘缓存；
    /// 已命中缓存立即返回 true，已启动或正在进行中返回 false。
    /// </summary>
    public bool Prefetch(long seed, string tier, int levelIndex)
    {
        string safeTier = string.IsNullOrEmpty(tier) ? "normal" : tier;
        (GeneratorModel effectiveModel, string source) = ResolveModel(seed, levelIndex, safeTier);
        string cacheTier = CacheTierFor(safeTier, effectiveModel, source);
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
                seed, safeTier, levelIndex, cacheTier, obstacleModel, effectiveModel,
                source, obstacleModelKey, generatorModelKey, cache, token))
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
        string cacheTier,
        ObstacleModel obstacleModel,
        GeneratorModel effectiveModel,
        string source,
        string obstacleModelKey,
        string generatorModelKey,
        GenerationCache cache,
        PrefetchToken token)
    {
        try
        {
            GenerationResult result;
            bool aborted = false;
            if (effectiveModel == GeneratorModel.FlowerEvolution)
            {
                var options = new FlowerEvolutionOptions
                {
                    Mode = EvolutionBudgetMode.Deep,
                };
                FlowerEvolutionResult evo = FlowerEvolutionGenerator.Generate(
                    seed, tier, options, () => token.Cancelled || _prefetchCancel);
                if (token.Cancelled || _prefetchCancel)
                {
                    return;
                }
                result = FlowerEvolutionGenerator.BuildGenerationResult(evo, seed, tier);
                if (result != null && result.Success && result.Spec != null)
                {
                    result.Spec.LevelId = levelIndex;
                    if (string.IsNullOrEmpty(result.Spec.GenerationSource))
                    {
                        result.Spec.GenerationSource = "evolution";
                    }
                }
            }
            else
            {
                var cfg = new GeneratorConfig
                {
                    Seed = seed,
                    Difficulty = tier,
                    ObstacleModel = obstacleModel,
                    GeneratorModel = effectiveModel,
                    GenerationSource = source,
                    LevelIndex = levelIndex,
                    Candidates = effectiveModel switch
                    {
                        GeneratorModel.TemplateField => 4,
                        GeneratorModel.Commitment => 1,
                        GeneratorModel.Existence => 1,
                        GeneratorModel.MotifRoute => 2,
                        _ => 4,
                    },
                    SearchAttempts = effectiveModel is GeneratorModel.Commitment
                        or GeneratorModel.Existence or GeneratorModel.MotifRoute
                        ? 1
                        : 10,
                };
                GenerationBudget budget = GenerationBudget.For(GenerationBudgetTier.Background);
                var job = new GenerationJob(cfg, budget);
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
        _job = new GenerationJob(cfg, budget);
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

    private void StartRouteSolve(string specJson)
    {
        _routeSeed = _seed;
        _routeCacheTier = CacheTier();
        _routeActive = true;
        _routeApplied = false;
        _routeSolver.Begin(specJson);
    }

    private void TryStartRouteFromCached(string cachedJson)
    {
        try
        {
            CachedGeneration cached =
                JsonSerializer.Deserialize<CachedGeneration>(cachedJson, JsonOptions);
            if (cached != null && cached.RouteStatus == "pending"
                && !string.IsNullOrEmpty(cached.SpecJson))
            {
                _routeSeed = cached.Seed;
                _routeCacheTier = CacheTier();
                _routeActive = true;
                _routeApplied = false;
                _routeSolver.Begin(cached.SpecJson);
            }
        }
        catch (JsonException)
        {
            // 缓存损坏：按无后台路线处理，不阻塞进入关卡。
        }
    }

    /// <summary>
    /// GDScript 轮询：返回后台规范路线状态 JSON（status / route / steps / score / reason）。
    /// 完成时把结果写回内存结果与缓存（route_status=found/unknown）。
    /// </summary>
    public string PollRoute()
    {
        if (!_routeActive)
        {
            return JsonSerializer.Serialize(
                new System.Collections.Generic.Dictionary<string, object>
                {
                    ["status"] = "none",
                    ["done"] = true,
                },
                JsonOptions);
        }
        if (_routeSolver.Done && !_routeApplied)
        {
            ApplyRouteResult();
        }
        var payload = new System.Collections.Generic.Dictionary<string, object>
        {
            ["status"] = _routeSolver.Status,
            ["done"] = _routeSolver.Done,
            ["route"] = _routeSolver.Route,
            ["steps"] = _routeSolver.Steps,
            ["score"] = _routeSolver.Score,
            ["reason"] = _routeSolver.Reason,
            ["elapsed_ms"] = _routeSolver.ElapsedMs,
            ["applied"] = _routeApplied,
            ["analysis"] = _routeSolver.AnalysisJson,
        };
        return JsonSerializer.Serialize(payload, JsonOptions);
    }

    private void ApplyRouteResult()
    {
        _routeApplied = true;
        if (string.IsNullOrEmpty(_resultJson))
        {
            return;
        }
        try
        {
            CachedGeneration cached =
                JsonSerializer.Deserialize<CachedGeneration>(_resultJson, JsonOptions);
            if (cached == null)
            {
                return;
            }
            cached.RouteStatus = _routeSolver.Status;
            if (_routeSolver.Status == "found")
            {
                cached.Route = _routeSolver.Route;
                cached.Steps = _routeSolver.Steps;
                cached.Score = _routeSolver.Score;
                cached.SolutionAnalysis = TryParseAnalysis(_routeSolver.AnalysisJson);
            }
            _resultJson = JsonSerializer.Serialize(cached, JsonOptions);
            _cache?.Put(_routeSeed, _routeCacheTier, GeneratorVersion, _resultJson);
        }
        catch (JsonException ex)
        {
            GD.PushWarning("GenerationService.ApplyRouteResult JSON 失败：" + ex.Message);
            // 保底：去掉分析快照后再写一次，至少保证路线 / 步数 / route_status 落盘。
            try
            {
                CachedGeneration cached = JsonSerializer.Deserialize<CachedGeneration>(
                    _resultJson, JsonOptions);
                if (cached != null)
                {
                    cached.RouteStatus = _routeSolver.Status;
                    if (_routeSolver.Status == "found")
                    {
                        cached.Route = _routeSolver.Route;
                        cached.Steps = _routeSolver.Steps;
                        cached.Score = _routeSolver.Score;
                    }
                    cached.SolutionAnalysis = null;
                    _resultJson = JsonSerializer.Serialize(cached, JsonOptions);
                    _cache?.Put(_routeSeed, _routeCacheTier, GeneratorVersion, _resultJson);
                }
            }
            catch (Exception inner)
            {
                GD.PushWarning("GenerationService.ApplyRouteResult 保底失败：" + inner.Message);
            }
        }
    }

    private static SolutionAnalysis TryParseAnalysis(string json)
    {
        if (string.IsNullOrEmpty(json))
        {
            return null;
        }
        try
        {
            return SolutionAnalysis.FromJson(json);
        }
        catch (Exception ex)
        {
            GD.PushWarning("GenerationService: SolutionAnalysis 解析失败（" + ex.Message + "）");
            return null;
        }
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

    public bool Done()
    {
        return _done;
    }

    public bool FromCache()
    {
        return _fromCache;
    }

    public string ResultJson()
    {
        return _resultJson;
    }

    public string StatusJson()
    {
        var status = new System.Collections.Generic.Dictionary<string, object>
        {
            ["done"] = _done,
            ["from_cache"] = _fromCache,
            ["attempts"] = _job?.Attempts ?? 0,
            ["candidates_used"] = _job?.CandidatesUsed ?? 0,
            ["adaptive_stop"] = _job?.AdaptiveStopped ?? false,
            ["work_units"] = _job?.WorkUnits ?? 0.0,
            ["target_steps"] = _job?.TargetSteps ?? 0,
            ["budget_aborted"] = _job?.BudgetAborted ?? false,
            ["obstacle_model"] = ModelKey(),
            ["generator_model"] = GenKey(),
            ["route_status"] = _routeActive ? _routeSolver.Status : "none",
            ["error"] = _error,
        };
        return JsonSerializer.Serialize(status, JsonOptions);
    }

    /// <summary>加载屏进度：百分比 / 当前阶段 / 尝试次数（分帧推进时每帧读取）。</summary>
    public string ProgressJson()
    {
        double percent;
        string phase;
        if (_done)
        {
            percent = 1.0;
            phase = _fromCache ? "缓存命中" : (_error.Length > 0 ? "生成失败" : "完成");
        }
        else if (_prefetchAdopted)
        {
            percent = 0.75;
            phase = "承接后台预生成";
        }
        else
        {
            percent = _job?.ProgressFraction ?? 0.0;
            phase = _job?.Phase ?? "生成候选";
        }
        var progress = new System.Collections.Generic.Dictionary<string, object>
        {
            ["done"] = _done,
            ["from_cache"] = _fromCache,
            ["percent"] = Math.Clamp(percent, 0.0, 1.0),
            ["phase"] = phase,
            ["attempts"] = _job?.Attempts ?? 0,
            ["candidates_used"] = _job?.CandidatesUsed ?? 0,
            ["adaptive_stop"] = _job?.AdaptiveStopped ?? false,
            ["work_units"] = _job?.WorkUnits ?? 0.0,
            ["target_steps"] = _job?.TargetSteps ?? 0,
            ["budget_aborted"] = _job?.BudgetAborted ?? false,
            ["generator_model"] = GenKey(),
            ["route_status"] = _routeActive ? _routeSolver.Status : "none",
            ["error"] = _error,
        };
        return JsonSerializer.Serialize(progress, JsonOptions);
    }

    /// <summary>V6 band 优先于 v4 分数档：hard / expert 证书不被 D 阈值降档显示。</summary>
    private static string BandTier(GenerationResult result)
    {
        return result?.Certificate?.Band switch
        {
            "hard" => "hard",
            "expert" or "expert+" => "expert",
            _ => null,
        };
    }

    private string Serialize(long seed, string tier, GenerationResult result, bool aborted)
    {
        return Serialize(seed, tier, result, aborted, ModelKey(), GenKey());
    }

    private string Serialize(long seed, string tier, GenerationResult result, bool aborted,
        string obstacleModelKey, string generatorModelKey)
    {
        var features = new System.Collections.Generic.Dictionary<string, double>();
        if (result?.Metrics != null)
        {
            foreach (System.Collections.Generic.KeyValuePair<string, double> kv in result.Metrics)
            {
                if (kv.Key.StartsWith("ix_"))
                {
                    features[kv.Key.Substring(3)] = kv.Value;
                }
                else if (kv.Key is "fairness_auc" or "fairness_min")
                {
                    features[kv.Key] = kv.Value;
                }
                else if (kv.Key.StartsWith("fair_", System.StringComparison.Ordinal)
                    || kv.Key.StartsWith("evo_", System.StringComparison.Ordinal))
                {
                    features[kv.Key] = kv.Value;
                }
            }
        }
        bool isEvolution = result?.GenerationMode == "evolution"
            || generatorModelKey == "evolution";
        string scoreTier = result?.Score != null
            ? (isEvolution
                ? BranchScoreSchemes.TierForScore(result.Score.Difficulty)
                : (BandTier(result) ?? BranchScoreSchemes.TierForScore(result.Score.Difficulty)))
            : (isEvolution ? "" : (BandTier(result) ?? ""));
        var cached = new CachedGeneration
        {
            Seed = seed,
            Tier = tier,
            ObstacleModel = obstacleModelKey,
            GeneratorModel = generatorModelKey,
            GeneratorVersion = GeneratorVersion,
            Success = result != null && result.Success,
            SpecJson = result?.Spec?.ToJson() ?? "",
            Route = result?.Solution?.Route ?? "",
            GenerationMode = result?.GenerationMode ?? "route_first",
            TemplateId = result?.TemplateId ?? "route_first",
            GenerationSource = result?.Spec?.GenerationSource ?? "",
            Steps = result?.Solution?.Steps ?? 0,
            Score = result?.Score?.Difficulty ?? 0,
            ScoreTier = scoreTier,
            ScoringVersion = result?.Score?.ScoringVersion ?? 0,
            Certificate = result?.Certificate,
            SolutionAnalysis = result?.Analysis ?? result?.Certificate?.Analysis,
            Tags = result?.Spec?.Tags != null ? new System.Collections.Generic.List<string>(result.Spec.Tags) : new(),
            Features = features,
            TargetSteps = result?.TargetSteps ?? 0,
            TargetDelta = result?.TargetDelta ?? 0,
            TargetMiss = result?.TargetMiss ?? false,
            BudgetAborted = result?.BudgetAborted ?? aborted,
            Attempts = result?.Attempts ?? 0,
            WorkUnits = result?.WorkUnits ?? 0.0,
            Reason = result?.Reason ?? "",
            ExistenceStatus = result?.ExistenceStatus ?? "",
            RouteStatus = !string.IsNullOrEmpty(result?.Solution?.Route)
                ? "found"
                : (string.IsNullOrEmpty(result?.RouteStatus)
                    ? (result != null && result.Success ? "pending" : "unknown")
                    : result.RouteStatus),
            Tmax = result?.Tmax ?? 0,
            ExistenceSteps = result?.ExistenceSteps ?? -1,
        };
        return JsonSerializer.Serialize(cached, JsonOptions);
    }
}

/// <summary>缓存 / GDScript 传输用的生成结果快照（snake_case）。</summary>
public sealed class CachedGeneration
{
    public long Seed { get; set; }
    public string Tier { get; set; } = "";
    public string ObstacleModel { get; set; } = "";
    public string GeneratorModel { get; set; } = "";
    public int GeneratorVersion { get; set; }
    public bool Success { get; set; }
    public string SpecJson { get; set; } = "";
    public string Route { get; set; } = "";
    /// <summary>template / physarum / fallback_physarum / fallback / route_first。</summary>
    public string GenerationMode { get; set; } = "";
    /// <summary>模板 id（模板或降级时填写）。</summary>
    public string TemplateId { get; set; } = "";
    /// <summary>v4 调度来源：structured / noise / hybrid。</summary>
    public string GenerationSource { get; set; } = "";
    public int Steps { get; set; }
    public int Score { get; set; }
    public string ScoreTier { get; set; } = "";
    public int ScoringVersion { get; set; }
    /// <summary>V6 承诺证书（最终结果；与展示分分开）。</summary>
    public Scoring.V6Certificate Certificate { get; set; }
    /// <summary>v6.2 目的节点分析（路线找到后补齐；可为空）。</summary>
    public SolutionAnalysis SolutionAnalysis { get; set; }
    public System.Collections.Generic.List<string> Tags { get; set; } = new();
    /// <summary>评分 v3 交互特征（H / Deception / Cuts / Contention / L_tight 等）。</summary>
    public System.Collections.Generic.Dictionary<string, double> Features { get; set; } = new();
    public int TargetSteps { get; set; }
    public int TargetDelta { get; set; }
    public bool TargetMiss { get; set; }
    public bool BudgetAborted { get; set; }
    public int Attempts { get; set; }
    public double WorkUnits { get; set; }
    public string Reason { get; set; } = "";
    /// <summary>v6.1 存在性状态：solvable / unsolvable / unknown。</summary>
    public string ExistenceStatus { get; set; } = "";
    /// <summary>v6.1 路线状态：pending / found / unknown。</summary>
    public string RouteStatus { get; set; } = "";
    /// <summary>v6.1 存在性判定使用的步数上界。</summary>
    public int Tmax { get; set; }
    /// <summary>存在性见证步数（仅诊断）。</summary>
    public int ExistenceSteps { get; set; } = -1;
}
