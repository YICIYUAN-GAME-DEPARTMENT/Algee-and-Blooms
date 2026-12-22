using System;
using System.Text.Json;
using Godot;
using Growth.Algorithms.Analysis;

namespace Growth.Algorithms.Generation;

/// <summary>
/// GenerationService 的旧路线（legacy）部分：v6.1 P3 规范路线后台求解的启动、
/// PollRoute 轮询与 ApplyRouteResult 回填（含分析解析）。旧流程原样保留，不删除。
/// 不负责主生成任务与预取线程。
/// </summary>
public partial class GenerationService : RefCounted
{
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

    // Legacy：规范路线轮询流程保留（不删除）；字段与缓存写回格式保持不变。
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
}
