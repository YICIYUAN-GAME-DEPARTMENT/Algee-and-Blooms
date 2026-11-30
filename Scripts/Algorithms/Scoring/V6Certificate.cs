using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;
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

    public int GateCount { get; set; }
    public int MinGateMargin { get; set; } = -1;

    public int DecoyCount { get; set; }
    public int MinSlack { get; set; }
    public int EndSlack { get; set; }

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

        double baseCore = CheapCore(spec, route);
        ApplyScore(cert, baseCore, options);
        cert.Band = ResolveBand(cert);
        return cert;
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
        bool gateProven = hasGate
            && (hasForced || (cert.ShieldNecessity && cert.ShieldCellTurns >= 16));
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
        int commitments = cert.Commitments.Count;
        bool multiplicityKnown = !cert.MultiplicityEstimated;
        bool multiplicityTight = multiplicityKnown
            && cert.MultiplicityOptimal > 0 && cert.MultiplicityOptimal <= 3;
        bool unique = multiplicityKnown && cert.MultiplicityOptimal == 1;

        if (expertForced && hasGate && unique)
        {
            return "expert+";
        }
        if ((strongForced && hasGate) || commitments >= 2)
        {
            return "expert";
        }
        if ((hasForced || shieldNecessary) && (multiplicityTight || !multiplicityKnown))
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
