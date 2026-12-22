using System;
using System.Text.Json;
using Godot;
using Growth.Algorithms.Scoring;

namespace Growth.Algorithms.Generation;

/// <summary>
/// GenerationService 的结果序列化 / 状态输出部分：StatusJson、ProgressJson、
/// 分档与 Serialize 生成 CachedGeneration 快照。不负责生成任务推进。
/// 字段名、字段顺序与取值保持原样（SnakeCaseLower 策略）。
/// </summary>
public partial class GenerationService : RefCounted
{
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
