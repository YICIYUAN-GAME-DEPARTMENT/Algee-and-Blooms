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
/// <remarks>
/// 职责拆分：GenerationService.Prefetch.cs（后台预取）/ GenerationService.Job.cs（前台任务推进）/
/// GenerationService.Route.cs（旧路线轮询，legacy）/ GenerationService.Serialization.cs（结果序列化、状态输出）/
/// CachedGeneration.cs（结果快照 DTO）。本文件只保留公共配置入口、缓存 / 模型状态与结果访问器。
/// </remarks>
public partial class GenerationService : RefCounted
{
    // v34：A1/C 参数域与难度彻底解耦（A1 lv0..4/叠资源/连锁/剪摆设，C 0..5 钥递进阈值门）、L11 shield_off 修复、有效诱饵与评分去虚高 v7。
    public const int GeneratorVersion = 34;
    private const string DefaultCacheDir = "user://generated";

    /// <summary>GDScript 侧读取生成器版本（BuildInfo / 遥测）。</summary>
    public int GetGeneratorVersion() => GeneratorVersion;

    private sealed class PrefetchToken
    {
        public volatile bool Cancelled;
        public long SoftDeadlineTicks;
    }

    private GenerationCache _cache;
    private GenerationJob _job;
    private System.Threading.Thread _worker;
    private volatile bool _workerFaulted;
    private long _seed;
    private string _tier = "normal";
    private string _budgetTier = "background";
    private int _levelIndex;
    private int _actId = 1;
    private ObstacleModel _obstacleModel = ObstacleModel.PoissonCluster;
    private GeneratorModel _generatorModel = GeneratorModel.RouteFirst;
    private GeneratorModel _effectiveModel = GeneratorModel.RouteFirst;
    private string _source = "";
    // 诊断开关：null = 跟随构建渠道（QA/dev 开，production 关）；true/false = 显式覆盖。
    private bool? _diagnosticsOverride;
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

    /// <summary>设置当前章节号（0=自由随机全混搭，1=基础花，2..4=对应幕次递增混搭）。</summary>
    public int SetActId(int actId)
    {
        _actId = Math.Clamp(actId, 0, 4);
        return _actId;
    }

    /// <summary>
    /// 显式开启 / 关闭后置重型诊断（评分 v3 交互特征 + V6 证书）。
    /// 只影响诊断字段（features 的 ix_* / certificate / solution_analysis / v6_* 指标），
    /// 不改变 spec / route / steps / 展示分 / 缓存键；默认按构建渠道（QA/dev 开，production 关）。
    /// 前台任务与后台预取共用同一开关，保证输出诊断口径一致。
    /// </summary>
    public void SetDiagnosticsEnabled(bool enabled)
    {
        _diagnosticsOverride = enabled;
    }

    /// <summary>恢复按构建渠道自动决定诊断开关（QA/dev 开启，production 关闭）。</summary>
    public void SetDiagnosticsAuto()
    {
        _diagnosticsOverride = null;
    }

    /// <summary>当前诊断是否开启（按显式覆盖或构建渠道解析）。</summary>
    public bool DiagnosticsEnabled()
    {
        return GenerationDiagnostics.Resolve(_diagnosticsOverride);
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

    private string CacheTierFor(string tier, GeneratorModel effectiveModel, string source, int actId = 1)
    {
        string safeTier = string.IsNullOrEmpty(tier) ? "normal" : tier;
        string suffix = string.IsNullOrEmpty(source) ? "" : "-" + source;
        string actSuffix = actId == 1 ? "" : "-act" + actId;
        return safeTier + "-" + ModelKey() + "-" + GenKeyFor(effectiveModel) + suffix + actSuffix;
    }

    private string CacheTier()
    {
        return CacheTierFor(_tier, _effectiveModel, _source, _actId);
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
}
