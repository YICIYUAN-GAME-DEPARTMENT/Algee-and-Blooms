using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Scoring;

/// <summary>V6 证书（v6 §4.2）：band 由承诺决定，分数只做同 band 排序。</summary>
public sealed class V6Certificate
{
    public string ScoringVersion { get; set; } = "v6";
    public string Band { get; set; } = "normal";
    public bool Solvable { get; set; }
    public bool ReplayOk { get; set; }
    public int Steps { get; set; }

    public List<CommitmentEvent> Commitments { get; set; } = new();

    public int ForcedCutCount { get; set; }
    public int MaxForcedCut { get; set; }
    public int MaxForcedCutStep { get; set; } = -1;
    public int TacticalTrimCount { get; set; }
    public int MaxTacticalCut { get; set; }
    public double ForcedCutRatio { get; set; }

    public int ShieldGrowths { get; set; }
    public int ShieldCellTurns { get; set; }
    public int ShieldUniqueCells { get; set; }
    public bool ShieldNecessity { get; set; }
    public bool ShieldNecessityMeasured { get; set; }
    public bool ShieldNecessityEstimated { get; set; }

    public int MultiplicityOptimal { get; set; }
    public int MultiplicityNear { get; set; }
    public bool MultiplicityEstimated { get; set; }

    // v6.2 节点分析字段（analysis_version 与 scoring_version 解耦）。
    public int MultiplicityAbstract { get; set; }
    public int MultiplicityCausal { get; set; }
    public bool MultiplicityAbstractEstimated { get; set; }
    public int NodeCount { get; set; }
    public List<string> NodeTypes { get; set; } = new();
    public int DagDepth { get; set; }
    public double NodeEntropy { get; set; }
    public string AbstractSignature { get; set; } = "";
    public int AnalysisVersion { get; set; }
    public string AnalysisStatus { get; set; } = "";
    public List<string> TopoLayers { get; set; } = new();
    public Dictionary<string, string> TopologySignature { get; set; } = new();
    public double DNodes { get; set; }
    public double DInfo { get; set; }
    public double DExec { get; set; }
    public double DV62 { get; set; }
    /// <summary>完整分析快照（不写入证书 JSON；由 GenerationResult / 缓存单独承载）。</summary>
    [JsonIgnore]
    public SolutionAnalysis Analysis { get; set; }

    public int GateCount { get; set; }
    public int MinGateMargin { get; set; } = -1;

    public int DecoyCount { get; set; }
    public int MinSlack { get; set; }
    public int EndSlack { get; set; }

    /// <summary>Π_simple 各策略结果（greedy / food_first / bypass / no_shield / short_trunc）。</summary>
    public List<PolicyResult> Policies { get; set; } = new();
    public int PolicyMeasured { get; set; }
    public int PolicyExcluded { get; set; }
    public double PolicyExclusionRate { get; set; }
    public bool PoliciesEstimated { get; set; }
    public int ShortTruncSteps { get; set; } = -1;
    public int TruncationEconomyGap { get; set; } = -1;

    public double DStruct { get; set; }
    public double DHarsh { get; set; }
    public double DFinal { get; set; }

    public List<string> Failures { get; set; } = new();

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        WriteIndented = true,
    };

    public string ToJson()
    {
        return JsonSerializer.Serialize(this, JsonOptions);
    }
}

/// <summary>V6 证书计算选项；昂贵项默认关闭，锚点 / Top-K 审计再打开。</summary>
public sealed class V6ScoringOptions
{
    /// <summary>基础难度权重（复用现有 DCore，避免 v6 公式丢失食物顺序 / 绕行信息）。</summary>
    public double BaseScoreWeight = 0.60;

    public bool EnableMultiplicity = true;
    public int MultiplicityNodeBudget = 400_000;
    public int MultiplicityMaxCount = 4_000;
    public int NearGap = 2;

    public bool EnableShieldNecessity = false;
    public int CounterfactualBudget = 2_000_000;
    /// <summary>shield_off 后允许的步数增量上限；超过视为“显著变长”。</summary>
    public int ShieldNecessityStepSlack = 2;

    /// <summary>是否运行 v6.2 节点分析；生成最终结果 / 后台路线默认打开。</summary>
    public bool EnableAnalysis = false;
    public AnalysisOptions AnalysisOptions = new();
    /// <summary>调用方已算好分析时传入，避免重复。</summary>
    public SolutionAnalysis PrecomputedAnalysis = null;

    /// <summary>是否运行 Π_simple；生成最终结果默认关闭，锚点 / Top-K 审计再打开。</summary>
    public bool EnablePolicies = false;
    public SimplePolicyOptions PolicyOptions = new();
}

/// <summary>
/// V6 证书 / band / 分数（v6 §4.3、§7.2 的初始建议值）。
/// 分数只做同 band 排序；DecoyNoise 永不单独提档。
/// </summary>
public static class V6Scorer
{
    public static V6Certificate Build(LevelSpec spec, string route, V6ScoringOptions options = null)
    {
        options ??= new V6ScoringOptions();
        CommitmentReport report = CommitmentAnalyzer.Analyze(spec, route);
        var cert = new V6Certificate
        {
            Solvable = report.RouteValid,
            ReplayOk = report.RouteValid,
            Steps = report.Steps,
            ForcedCutCount = report.ForcedCutCount,
            MaxForcedCut = report.MaxForcedCut,
            MaxForcedCutStep = report.MaxForcedCutStep,
            TacticalTrimCount = report.TacticalTrimCount,
            MaxTacticalCut = report.MaxTacticalCut,
            ForcedCutRatio = report.ForcedCutRatio,
            ShieldGrowths = report.ShieldGrowths,
            ShieldCellTurns = report.ShieldCellTurns,
            ShieldUniqueCells = report.ShieldUniqueCells,
            GateCount = report.Gates.Count,
            MinGateMargin = report.MinGateMargin,
            DecoyCount = report.DecoyCount,
            MinSlack = report.MinSlack,
            EndSlack = report.EndSlack,
        };

        if (!report.RouteValid)
        {
            cert.Failures.Add(report.Reason);
            cert.Band = "normal";
            return cert;
        }

        if (report.MaxForcedCut >= 8)
        {
            cert.Commitments.Add(new CommitmentEvent
            {
                Type = "FC1",
                Step = report.MaxForcedCutStep,
                Cells = report.MaxForcedCut,
                Detail = $"满身长强制截断 {report.MaxForcedCut} 格",
            });
        }

        if (options.EnableMultiplicity)
        {
            var state = new RuleState();
            state.Setup(spec);
            SearchReport multiplicity = new ExactBfsSolver().SolveAStarReport(
                state, options.MultiplicityNodeBudget,
                new SearchOptions
                {
                    CountGoalStates = true,
                    MaxCost = cert.Steps + Math.Max(0, options.NearGap),
                });

            if (multiplicity.GoalCountsByCost.TryGetValue(cert.Steps, out int optimal))
            {
                cert.MultiplicityOptimal = optimal;
            }
            for (int extra = 1; extra <= Math.Max(0, options.NearGap); extra++)
            {
                if (multiplicity.GoalCountsByCost.TryGetValue(cert.Steps + extra, out int near))
                {
                    cert.MultiplicityNear += near;
                }
            }
            cert.MultiplicityEstimated = !multiplicity.Exhaustive;
            if (cert.MultiplicityEstimated)
            {
                cert.Failures.Add("多重解终点状态计数被预算截断（estimated）");
            }
            else if (multiplicity.GoalCountsByCost.Count == 0)
            {
                cert.Failures.Add("多重解：范围内未找到终点状态");
            }
        }

        if (options.EnableShieldNecessity && report.ShieldGrowths > 0)
        {
            var state = new RuleState();
            state.Setup(spec);
            SearchReport shieldOff = new ExactBfsSolver().SolveAStarReport(
                state, options.CounterfactualBudget,
                new SearchOptions { EnableShield = false });
            cert.ShieldNecessityMeasured = shieldOff.Status != "UNKNOWN";
            cert.ShieldNecessityEstimated = shieldOff.Status == "UNKNOWN";
            if (shieldOff.Status == "UNKNOWN")
            {
                cert.Failures.Add("shield_off 求解预算耗尽（必要性 estimated）");
            }
            else
            {
                cert.ShieldNecessity = shieldOff.Status != "SOLVABLE"
                    || shieldOff.Steps > cert.Steps + Math.Max(0, options.ShieldNecessityStepSlack);
            }
        }

        if (cert.ShieldNecessity && report.ShieldGrowths >= 2 && report.ShieldCellTurns >= 16)
        {
            cert.Commitments.Add(new CommitmentEvent
            {
                Type = "SC1",
                Step = 0,
                Cells = report.ShieldCellTurns,
                Detail = $"shield 必要：{report.ShieldGrowths} 次生长 / {report.ShieldCellTurns} 格次",
            });
        }

        if (options.EnablePolicies)
        {
            SimplePolicyReport policies = SimplePolicies.Run(spec, cert.Steps, options.PolicyOptions);
            cert.Policies = policies.Policies;
            cert.PolicyMeasured = policies.Measured;
            cert.PolicyExcluded = policies.Excluded;
            cert.PolicyExclusionRate = policies.ExclusionRate;
            cert.PoliciesEstimated = policies.Estimated;
            cert.ShortTruncSteps = policies.ShortTruncSteps;
            cert.TruncationEconomyGap = policies.TruncationEconomyGap;
            if (policies.Estimated)
            {
                cert.Failures.Add("Π_simple 存在预算截断（estimated）");
            }

            bool te1 = cert.GateCount > 0 && cert.MinGateMargin >= 0
                && cert.MinGateMargin <= 1 && cert.PolicyExcluded >= 3;
            // 多重解过多时，门时序不构成“必须想到”的承诺；只计入门分证据，不进 commitments。
            if (te1 && (cert.MultiplicityOptimal <= 3 || cert.MultiplicityEstimated))
            {
                cert.Commitments.Add(new CommitmentEvent
                {
                    Type = "TE1",
                    Step = 0,
                    Cells = cert.PolicyExcluded,
                    Detail = $"门余量 {cert.MinGateMargin}，Π_simple 排除 {cert.PolicyExcluded}/{cert.PolicyMeasured}",
                });
            }
            if (cert.TruncationEconomyGap > 0 && cert.GateCount > 0)
            {
                cert.Commitments.Add(new CommitmentEvent
                {
                    Type = "TE2",
                    Step = 0,
                    Cells = cert.TruncationEconomyGap,
                    Detail = $"短截断最优比规范解多 {cert.TruncationEconomyGap} 步",
                });
            }
        }

        double baseCore = CheapCore(spec, route);
        ApplyScore(cert, baseCore, options);
        if (options.EnableAnalysis)
        {
            AttachAnalysis(cert, spec, route, options);
        }
        cert.Band = ResolveBand(cert);
        return cert;
    }

    /// <summary>v6.2：附加目的节点 / 抽象多重解 / 节点评分；失败只降级，不影响已得证书。</summary>
    private static void AttachAnalysis(
        V6Certificate cert, LevelSpec spec, string route, V6ScoringOptions options)
    {
        try
        {
            SolutionAnalysis analysis = options.PrecomputedAnalysis
                ?? SolutionAnalyzer.Analyze(spec, route, options.AnalysisOptions);
            cert.Analysis = analysis;
            if (analysis == null || !analysis.IsUsable)
            {
                cert.AnalysisStatus = analysis?.Status ?? "degraded";
                // 分析降级时回退 v6.1 语义：多重解视为未知，允许 hard 分支，但不标 unique。
                cert.MultiplicityEstimated = true;
                cert.Failures.Add("节点分析降级: " + (analysis?.Reason ?? "未知"));
                return;
            }

            cert.AnalysisVersion = analysis.AnalysisVersion;
            cert.AnalysisStatus = analysis.Status;
            cert.NodeCount = analysis.NodeCount;
            cert.NodeTypes = new List<string>(analysis.NodeTypes);
            cert.DagDepth = analysis.DagDepth;
            cert.MultiplicityAbstract = analysis.MAbstract;
            cert.MultiplicityCausal = analysis.MCausal;
            cert.MultiplicityAbstractEstimated = analysis.MEstimated;
            cert.NodeEntropy = analysis.NodeEntropy;
            cert.AbstractSignature = analysis.AbstractSignature;
            cert.TopoLayers = new List<string>(analysis.TopoLayers);
            cert.TopologySignature = new Dictionary<string, string>(
                analysis.TopologySignature, StringComparer.Ordinal);
            NodeGraphScorer.Apply(analysis, cert.DStruct, cert.MinGateMargin);
            cert.DNodes = analysis.DNodes;
            cert.DInfo = analysis.DInfo;
            cert.DExec = analysis.DExec;
            cert.DV62 = analysis.DV62;
            if (analysis.MEstimated)
            {
                cert.Failures.Add("抽象多重解为估计下界（estimated）");
            }
        }
        catch (Exception ex)
        {
            cert.AnalysisStatus = "degraded";
            cert.Failures.Add("节点分析异常: " + ex.Message);
        }
    }

    /// <summary>只跑核心指标（A/B 类），不触发 C 类有界搜索 / 精确求解。</summary>
    private static double CheapCore(LevelSpec spec, string route)
    {
        var options = new MetricOptions
        {
            EnableFalseAffordance = false,
            EnableFunnel = false,
            EnableNaiveStrategies = false,
            EnableSolveStates = false,
            EnableRequiredFood = false,
        };
        return MetricExtractor.Extract(spec, route, options).DCore;
    }

    private static void ApplyScore(
        V6Certificate cert, double baseCore, V6ScoringOptions options)
    {
        bool hasForced = cert.MaxForcedCut >= 8;
        double forcedBonus = hasForced ? 40.0 * Clamp01(cert.MaxForcedCut / 20.0) : 0.0;

        double shieldFactor = cert.ShieldNecessityMeasured
            ? (cert.ShieldNecessity ? 1.0 : 0.0)
            : 0.35;
        // SC1 的最低规模门槛：太小（L4=12 格次）不进入难度提分。
        double shieldBonus = cert.ShieldCellTurns >= 16
            ? 15.0 * Clamp01(cert.ShieldCellTurns / 24.0) * shieldFactor
            : 0.0;

        bool hasGate = cert.GateCount > 0 && cert.MinGateMargin >= 0;
        bool te1Proven = hasGate && cert.MinGateMargin <= 1 && cert.PolicyExcluded >= 3;
        bool gateProven = hasGate
            && (hasForced || te1Proven || (cert.ShieldNecessity && cert.ShieldCellTurns >= 16));
        double gateBonus = gateProven
            ? 10.0 * Clamp01((4 - cert.MinGateMargin) / 4.0)
            : 0.0;

        double baseScore = options.BaseScoreWeight * Math.Clamp(baseCore, 0, 65);
        double structScore = Math.Clamp(baseScore + forcedBonus + shieldBonus + gateBonus, 0, 95);

        // 多重解只稀释“必须想到某个承诺”的压力；没有承诺的关卡不扣分。
        // 即使枚举被预算截断，已找到的最优终点数仍是“至少这么多解”的下界，可据此扣分。
        int multiplicityPenalty = cert.Commitments.Count > 0 && cert.MultiplicityOptimal > 1
            ? Math.Min(15, 5 * Math.Max(0, cert.MultiplicityOptimal - 1))
            : 0;
        int decoyNoise = Math.Min(5, 2 * Math.Max(0, cert.DecoyCount));

        cert.DStruct = structScore;
        cert.DHarsh = 100.0 * Clamp01(
            0.6 * Clamp01((5 - cert.MinSlack) / 5.0)
            + 0.4 * Clamp01(cert.MaxForcedCut / 20.0));
        cert.DFinal = Math.Clamp(structScore - multiplicityPenalty + decoyNoise, 0.0, 95.0);
    }

    private static string ResolveBand(V6Certificate cert)
    {
        bool hasForced = cert.MaxForcedCut >= 8;
        bool strongForced = cert.MaxForcedCut >= 16;
        bool expertForced = cert.MaxForcedCut >= 20;
        bool hasGate = cert.GateCount > 0 && cert.MinGateMargin >= 0;
        bool shieldNecessary = cert.ShieldNecessity && cert.ShieldGrowths >= 2;
        bool te1Proven = hasGate && cert.MinGateMargin <= 1 && cert.PolicyExcluded >= 3;
        int commitments = cert.Commitments.Count;

        // v6.2：优先用 m_abstract；分析不可用时回退 v6.1 的 m_route。
        bool useAbstract = cert.AnalysisVersion > 0
            && cert.AnalysisStatus == "ok"
            && cert.MultiplicityAbstract > 0;
        int multiplicityCount = useAbstract
            ? cert.MultiplicityAbstract
            : cert.MultiplicityOptimal;
        bool multiplicityKnown = useAbstract
            ? !cert.MultiplicityAbstractEstimated
            : !cert.MultiplicityEstimated;
        bool multiplicityTight = multiplicityKnown
            && multiplicityCount > 0 && multiplicityCount <= 3;
        bool unique = multiplicityKnown && multiplicityCount == 1;

        if (expertForced && hasGate && unique)
        {
            return "expert+";
        }
        if ((strongForced && hasGate) || commitments >= 2)
        {
            return "expert";
        }
        if ((hasForced || shieldNecessary || te1Proven) && (multiplicityTight || !multiplicityKnown))
        {
            return "hard";
        }
        return "normal";
    }

    private static double Clamp01(double value)
    {
        return Math.Clamp(value, 0.0, 1.0);
    }
}
