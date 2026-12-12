using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Scoring;

namespace Growth.Tools;

/// <summary>
/// 验收跑批服务（主线程分帧）：Motif 结构验收 / L1–L7 校准。
/// 面板每帧调用 Step() 推进一步，避免在后台线程构造 RefCounted 脚本对象。
/// </summary>
public partial class AcceptanceRunner : RefCounted
{
    private sealed class SeedRow
    {
        public string Tier = "";
        public long Seed;
        public bool Success;
        public bool AnalysisOk;
        public bool SignatureMatched;
        public bool Shortcut;
        public int Steps;
        public int NodeCount;
        public int DagDepth;
        public double MAbstract;
        public string Band = "";
        public double WalkableRatio;
        public int BranchCount;
        public int IsolatedFloor;
        public double Ms;
        public string SpecHash = "";
        public string CoreHash = "";
        public string ParamSignature = "";
        public string GadgetSequence = "";
        public string Reason = "";
    }

    private bool _started;
    private bool _done;
    private int _completed;
    private int _total;
    private string _mode = "motif";
    private string _phase = "";
    private string _error = "";
    private string _resultJson = "{}";
    private string _markdown = "";
    private string _projectRoot = "";
    private int _seeds = 30;
    private string _tiers = "normal,hard,expert";
    private int _attempts = 4;
    private string[] _tierList = Array.Empty<string>();
    private int _tierIndex;
    private int _seedIndex = 1;
    private readonly List<SeedRow> _rows = new();

    private int _anchorLevel = 1;
    private readonly JsonArray _anchorRows = new();
    private readonly List<double> _anchorTimings = new();
    private Dictionary<int, string> _anchorRoutes = new();
    private int _anchorOk;

    public bool Begin(string mode, int seeds, string tiers, int attempts)
    {
        _mode = string.IsNullOrEmpty(mode) ? "motif" : mode;
        _seeds = Math.Clamp(seeds, 1, 500);
        _tiers = string.IsNullOrEmpty(tiers) ? "normal,hard,expert" : tiers;
        _attempts = Math.Clamp(attempts, 1, 64);
        _projectRoot = ProjectSettings.GlobalizePath("res://");
        _done = false;
        _started = true;
        _completed = 0;
        _error = "";
        _resultJson = "{}";
        _markdown = "";
        _rows.Clear();
        _tierList = _tiers.Split(',', StringSplitOptions.RemoveEmptyEntries
            | StringSplitOptions.TrimEntries);
        _tierIndex = 0;
        _seedIndex = 1;
        _total = _mode == "anchors" ? 7 : _seeds * Math.Max(1, _tierList.Length);
        _phase = "准备中";
        _anchorLevel = 1;
        _anchorRows.Clear();
        _anchorTimings.Clear();
        _anchorOk = 0;
        _anchorRoutes = _mode == "anchors" ? LoadAnchorRoutes() : new Dictionary<int, string>();
        return true;
    }

    public bool Done()
    {
        return _done;
    }

    public string ProgressJson()
    {
        var payload = new JsonObject
        {
            ["done"] = _done,
            ["phase"] = _phase,
            ["completed"] = _completed,
            ["total"] = Math.Max(1, _total),
            ["percent"] = Math.Clamp(_completed / (double)Math.Max(1, _total), 0.0, 1.0),
            ["error"] = _error,
        };
        return payload.ToJsonString();
    }

    public string ResultJson()
    {
        return _resultJson;
    }

    public string ReportMarkdown()
    {
        return _markdown;
    }

    /// <summary>主线程一次跑完（面板按钮 / --auto 使用）；期间不跨帧，避免长生命周期脚本对象问题。</summary>
    public void RunAll()
    {
        if (!_started || _done)
        {
            return;
        }
        try
        {
            if (_mode == "anchors")
            {
                while (_anchorLevel <= 7)
                {
                    StepAnchor();
                }
                if (!_done)
                {
                    BuildAnchorReport();
                    _done = true;
                    _phase = "完成";
                }
                return;
            }
            while (!_done)
            {
                StepMotif();
            }
        }
        catch (Exception ex)
        {
            _error = "验收异常：" + ex.Message;
            _phase = "失败";
            _done = true;
            _markdown = "# 验收失败\n\n" + ex.Message;
            _resultJson = new JsonObject
            {
                ["mode"] = _mode,
                ["error"] = ex.Message,
            }.ToJsonString();
        }
    }

    private void StepMotif()
    {
        while (_tierIndex < _tierList.Length && _seedIndex > _seeds)
        {
            _tierIndex++;
            _seedIndex = 1;
        }
        if (_tierIndex >= _tierList.Length)
        {
            BuildMotifReport();
            _done = true;
            _phase = "完成";
            return;
        }
        string tier = _tierList[_tierIndex];
        _phase = $"{tier} seed {_seedIndex}/{_seeds}";
        var watch = System.Diagnostics.Stopwatch.StartNew();
        GenerationResult result = MotifRouteGenerator.Generate(
            _seedIndex, tier, new MotifRouteGenerator.Options { Attempts = _attempts });
        watch.Stop();
        var row = new SeedRow
        {
            Tier = tier,
            Seed = _seedIndex,
            Success = result != null && result.Success,
            AnalysisOk = result?.Analysis?.IsUsable == true,
            Steps = result?.Solution?.Steps ?? 0,
            NodeCount = result?.Analysis?.NodeCount ?? 0,
            DagDepth = result?.Analysis?.DagDepth ?? 0,
            MAbstract = result?.Analysis?.MAbstract ?? 0,
            Ms = watch.Elapsed.TotalMilliseconds,
            Reason = result?.Reason ?? "生成失败",
        };
        if (result?.Motif != null)
        {
            row.SignatureMatched = result.Motif.SignatureMatched;
            row.Shortcut = result.Motif.Shortcut;
            row.Band = result.Motif.Band;
            row.WalkableRatio = result.Motif.WalkableRatio;
            row.BranchCount = result.Motif.BranchCount;
            row.IsolatedFloor = result.Motif.IsolatedFloor;
            row.SpecHash = result.Motif.SpecHash;
            row.CoreHash = result.Motif.CoreHash;
            row.ParamSignature = result.Motif.ParamSignature;
            row.GadgetSequence = result.Motif.GadgetSequence;
        }
        _rows.Add(row);
        _seedIndex++;
        _completed++;
    }

    private void BuildMotifReport()
    {
        var summary = new JsonArray();
        foreach (string tier in _tierList)
        {
            List<SeedRow> group = _rows.Where(row => row.Tier == tier).ToList();
            if (group.Count == 0)
            {
                continue;
            }
            var bands = new JsonObject();
            foreach (IGrouping<string, SeedRow> band in group
                .Where(row => !string.IsNullOrEmpty(row.Band))
                .GroupBy(row => row.Band)
                .OrderBy(g => g.Key, StringComparer.Ordinal))
            {
                bands[band.Key] = band.Count();
            }
            summary.Add(new JsonObject
            {
                ["tier"] = tier,
                ["n"] = group.Count,
                ["success"] = group.Count(row => row.Success),
                ["analysis_ok"] = group.Count(row => row.AnalysisOk),
                ["signature_match_rate"] = Rate(group, row => row.SignatureMatched),
                ["unique_spec_rate"] = UniqueRate(group, row => row.SpecHash),
                ["unique_core_rate"] = UniqueRate(group, row => row.CoreHash),
                ["unique_param_rate"] = UniqueRate(group, row => row.ParamSignature),
                ["avg_branch_count"] = Average(group, row => row.BranchCount),
                ["avg_walkable_ratio"] = Average(group, row => row.WalkableRatio),
                ["isolated_floor_total"] = group.Sum(row => row.IsolatedFloor),
                ["shortcut_rate"] = Rate(group, row => row.Shortcut),
                ["avg_nodes"] = Average(group, row => row.NodeCount),
                ["avg_steps"] = Average(group, row => row.Steps),
                ["bands"] = bands,
                ["p95_ms"] = Percentile(group.Select(row => row.Ms).ToList(), 0.95),
            });
        }

        var payload = new JsonObject
        {
            ["mode"] = "motif",
            ["seeds"] = _seeds,
            ["tiers"] = _tiers,
            ["attempts"] = _attempts,
            ["summary"] = summary,
            ["failures"] = new JsonArray(_rows
                .Where(row => !row.Success)
                .Select(row => (JsonNode)new JsonObject
                {
                    ["tier"] = row.Tier,
                    ["seed"] = row.Seed,
                    ["reason"] = row.Reason,
                })
                .ToArray()),
        };
        _resultJson = payload.ToJsonString();

        var md = new StringBuilder();
        md.AppendLine("# Motif 2.0 结构验收报告");
        md.AppendLine();
        md.AppendLine($"- 档位：{_tiers}");
        md.AppendLine($"- 每档 seeds：{_seeds}");
        md.AppendLine($"- attempts：{_attempts}");
        md.AppendLine();
        md.AppendLine("| 档位 | 成功 | 分析可用 | 签名匹配 | 唯一布局 | 唯一核心 | 唯一参数 | 分支 | 可走比例 | 孤立格 | 捷径 | 平均节点 | band | p95 ms |");
        md.AppendLine("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|");
        foreach (JsonNode node in summary)
        {
            md.AppendLine($"| {node["tier"]} | {node["success"]}/{node["n"]} | {node["analysis_ok"]} | "
                + $"{Pct(node["signature_match_rate"]?.GetValue<double>() ?? 0)} | "
                + $"{Pct(node["unique_spec_rate"]?.GetValue<double>() ?? 0)} | "
                + $"{Pct(node["unique_core_rate"]?.GetValue<double>() ?? 0)} | "
                + $"{Pct(node["unique_param_rate"]?.GetValue<double>() ?? 0)} | "
                + $"{node["avg_branch_count"]?.GetValue<double>() ?? 0:F2} | "
                + $"{Pct(node["avg_walkable_ratio"]?.GetValue<double>() ?? 0)} | "
                + $"{node["isolated_floor_total"]?.GetValue<int>() ?? 0} | "
                + $"{Pct(node["shortcut_rate"]?.GetValue<double>() ?? 0)} | "
                + $"{node["avg_nodes"]?.GetValue<double>() ?? 0:F1} | "
                + $"{node["bands"]?.ToJsonString() ?? ""} | "
                + $"{node["p95_ms"]?.GetValue<double>() ?? 0:F1} |");
        }
        md.AppendLine();
        int failures = _rows.Count(row => !row.Success);
        md.AppendLine(failures == 0 ? "失败 seeds：无" : $"失败 seeds：{failures}");
        md.AppendLine();
        md.AppendLine("> 验收口径：布局唯一率（几何 / 实体 / 参数，不含 seed） / 核心结构唯一率（不含填充装饰） / 分路 1–3 / 可走比例 35%–70% / 孤立格 0 / 签名匹配 ≥70% / 捷径 ≤5%。");
        _markdown = md.ToString();
    }

    private void StepAnchor()
    {
        if (_anchorLevel > 7)
        {
            BuildAnchorReport();
            _done = true;
            _phase = "完成";
            return;
        }
        int id = _anchorLevel;
        _phase = $"L{id} 分析";
        string specPath = Path.Combine(
            _projectRoot, "tests", "fixtures", "anchors", $"level_{id:00}.json");
        if (!File.Exists(specPath) || !_anchorRoutes.TryGetValue(id, out string route)
            || string.IsNullOrEmpty(route))
        {
            _anchorRows.Add(new JsonObject
            {
                ["level"] = id,
                ["status"] = "fail",
                ["reason"] = "缺少 spec / route",
                ["types"] = new JsonArray(),
                ["layers"] = new JsonArray(),
            });
            _anchorLevel++;
            _completed++;
            return;
        }
        LevelSpec spec = LevelSpec.FromJson(File.ReadAllText(specPath));
        var watch = System.Diagnostics.Stopwatch.StartNew();
        var options = new AnalysisOptions
        {
            EnableMultiplicity = true,
            MultiplicityNodeBudget = 200_000,
            MultiplicityMaxRoutes = 64,
            NearGap = 2,
            TimeoutMs = 2_500,
            IgnoreTrace = true,
        };
        SolutionAnalysis analysis = SolutionAnalyzer.Analyze(spec, route, options);
        V6Certificate cert = V6Scorer.Build(spec, route, new V6ScoringOptions
        {
            EnableMultiplicity = false,
            EnableAnalysis = true,
            PrecomputedAnalysis = analysis,
            AnalysisOptions = options,
        });
        watch.Stop();
        _anchorTimings.Add(watch.Elapsed.TotalMilliseconds);
        bool usable = analysis != null && analysis.IsUsable;
        if (usable)
        {
            _anchorOk++;
        }
        var types = new JsonArray();
        foreach (string name in analysis?.NodeTypes ?? new List<string>())
        {
            types.Add(name);
        }
        var layers = new JsonArray();
        foreach (string name in analysis?.TopoLayers ?? new List<string>())
        {
            layers.Add(name);
        }
        _anchorRows.Add(new JsonObject
        {
            ["level"] = id,
            ["status"] = analysis?.Status ?? "null",
            ["nodes"] = analysis?.NodeCount ?? 0,
            ["types"] = types,
            ["depth"] = analysis?.DagDepth ?? 0,
            ["m_route"] = analysis?.MRoute ?? 0,
            ["m_abstract"] = analysis?.MAbstract ?? 0,
            ["estimated"] = analysis?.MEstimated ?? true,
            ["layers"] = layers,
            ["band"] = cert.Band,
            ["ms"] = Math.Round(watch.Elapsed.TotalMilliseconds, 1),
        });
        _anchorLevel++;
        _completed++;
    }

    private void BuildAnchorReport()
    {
        var payload = new JsonObject
        {
            ["mode"] = "anchors",
            ["ok"] = _anchorOk,
            ["rows"] = _anchorRows,
            ["p95_ms"] = Math.Round(Percentile(_anchorTimings, 0.95), 1),
        };
        _resultJson = payload.ToJsonString();

        var md = new StringBuilder();
        md.AppendLine("# L1–L7 拓扑 / 目的节点校准");
        md.AppendLine();
        md.AppendLine("| 关卡 | 状态 | 节点 | 类型 | 深度 | m_route | m_abstract | band | 层 | ms |");
        md.AppendLine("|---|---|---|---|---|---|---|---|---|---|");
        foreach (JsonNode node in _anchorRows)
        {
            string types = string.Join("/", (node["types"] as JsonArray ?? new JsonArray())
                .Select(item => item?.GetValue<string>() ?? ""));
            string layers = string.Join("/", (node["layers"] as JsonArray ?? new JsonArray())
                .Select(item => item?.GetValue<string>() ?? ""));
            md.AppendLine($"| L{node["level"]} | {node["status"]} | {node["nodes"]} | {types} | "
                + $"{node["depth"]} | {node["m_route"]} | {node["m_abstract"]} | "
                + $"{node["band"]} | {layers} | {node["ms"]} |");
        }
        md.AppendLine();
        md.AppendLine($"> 分析可用 {_anchorOk}/7；p95 {Percentile(_anchorTimings, 0.95):F1} ms。");
        _markdown = md.ToString();
    }

    private Dictionary<int, string> LoadAnchorRoutes()
    {
        var routes = new Dictionary<int, string>();
        string path = Path.Combine(_projectRoot, "tests", "fixtures", "levels_expected.json");
        if (!File.Exists(path))
        {
            return routes;
        }
        using JsonDocument doc = JsonDocument.Parse(File.ReadAllText(path));
        foreach (JsonElement level in doc.RootElement.GetProperty("levels").EnumerateArray())
        {
            routes[level.GetProperty("level_id").GetInt32()] =
                level.GetProperty("route").GetString() ?? "";
        }
        foreach (int id in new[] { 6, 7 })
        {
            string witnessPath = Path.Combine(
                _projectRoot, "tests", "fixtures", "witnesses", $"level_{id:00}.json");
            if (!File.Exists(witnessPath))
            {
                continue;
            }
            using JsonDocument witnessDoc = JsonDocument.Parse(File.ReadAllText(witnessPath));
            if (witnessDoc.RootElement.TryGetProperty("route", out JsonElement route))
            {
                routes[id] = route.GetString() ?? "";
            }
        }
        return routes;
    }

    private static double Rate(List<SeedRow> rows, Func<SeedRow, bool> selector)
    {
        return rows.Count == 0 ? 0 : rows.Count(selector) / (double)rows.Count;
    }

    private static double UniqueRate(List<SeedRow> rows, Func<SeedRow, string> selector)
    {
        if (rows.Count == 0)
        {
            return 0;
        }
        var set = new HashSet<string>(StringComparer.Ordinal);
        foreach (SeedRow row in rows)
        {
            string value = selector(row);
            if (!string.IsNullOrEmpty(value))
            {
                set.Add(value);
            }
        }
        return set.Count / (double)rows.Count;
    }

    private static double Average(List<SeedRow> rows, Func<SeedRow, double> selector)
    {
        return rows.Count == 0 ? 0 : rows.Sum(selector) / rows.Count;
    }

    private static double Percentile(List<double> values, double q)
    {
        if (values.Count == 0)
        {
            return 0;
        }
        List<double> ordered = values.OrderBy(value => value).ToList();
        int index = (int)Math.Ceiling(q * ordered.Count) - 1;
        return ordered[Math.Clamp(index, 0, ordered.Count - 1)];
    }

    private static string Pct(double value)
    {
        return $"{value * 100:F1}%";
    }
}
