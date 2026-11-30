using System;
using System.Collections.Generic;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>承诺优先生成选项（S2 原型）。</summary>
public sealed class CommitmentSynthOptions
{
    public int Attempts = 24;
    /// <summary>是否保留 base 参数作为第一条候选；false 时从第一条开始就变异。</summary>
    public bool IncludeBaseCandidate = true;
    /// <summary>筛选用搜索预算；只要求找到解并检查 FC1。</summary>
    public int ScreenBudget = 500_000;
    public int MinForcedCut = 8;
    /// <summary>Π_simple 求解预算（short_trunc / no_shield）。</summary>
    public int PolicySolveBudget = 2_000_000;
    public int MultiplicityNodeBudget = 500_000;
    public bool EnableShieldNecessity = false;
    public int CounterfactualBudget = 2_000_000;

    // 默认只变门时序 / 机关相位，保持 L0/Gain 不变，避免破坏环岛承诺点。
    public bool PreserveBodyParams = true;
    public int IntervalDeltaMin = -1;
    public int IntervalDeltaMax = 1;
    public int MechDeltaMin = -1;
    public int MechDeltaMax = 1;

    // PreserveBodyParams=false 时使用的绝对采样域。
    public int L0Min = 5;
    public int L0Max = 9;
    public int GainMin = 3;
    public int GainMax = 7;
    public int IntervalMin = 5;
    public int IntervalMax = 7;
}

/// <summary>承诺优先生成结果（原型阶段不写回生成服务）。</summary>
public sealed class CommitmentSynthResult
{
    public bool Success;
    public LevelSpec Spec;
    public string Route = "";
    public int Steps;
    public V6Certificate Certificate;
    public int Attempts;
    public string Reason = "";
}

/// <summary>
/// S2 原型：从一个“环岛 / 单门”舞台出发，先保留承诺点，再采样参数并求解，
/// 用 FC1 + Π_simple 排除 / TE2 证据筛选候选。舞台构建后续由程序化 StageBuilder 提供。
/// </summary>
public static class CommitmentSynthesizer
{
    private const ulong SeedSalt = 0xC0FFEE123456789UL;

    public static CommitmentSynthResult GenerateFromBase(
        LevelSpec baseStage, string baseRoute, long seed, CommitmentSynthOptions options = null)
    {
        options ??= new CommitmentSynthOptions();
        var result = new CommitmentSynthResult();
        if (baseStage == null)
        {
            result.Reason = "缺少环岛舞台";
            return result;
        }

        var rng = new DeterministicRng((ulong)seed * SeedSalt + 0x9E3779B97F4A7C15UL);
        int attempts = Math.Max(1, options.Attempts);
        for (int i = 0; i < attempts; i++)
        {
            LevelSpec spec = CloneSpec(baseStage);
            spec.Seed = seed + i;
            spec.Name = "CommitmentRing";
            spec.Tier = "expert";
            spec.GenerationSource = "commitment";
            spec.TargetSteps = 0;
            spec.ParamSignature = "";
            spec.Tags.Clear();
            spec.TagEvidence.Clear();

            if (i > 0 || !options.IncludeBaseCandidate)
            {
                if (options.PreserveBodyParams)
                {
                    int intervalDelta = options.IntervalDeltaMin
                        + rng.NextInt(Math.Max(1, options.IntervalDeltaMax - options.IntervalDeltaMin + 1));
                    spec.GrowthInterval = Math.Max(1, baseStage.GrowthInterval + intervalDelta);
                }
                else
                {
                    spec.InitialMaxLen = Clamp(
                        options.L0Min, options.L0Max, baseStage.InitialMaxLen + rng.NextInt(3) - 1);
                    spec.FoodLenGain = Clamp(
                        options.GainMin, options.GainMax, baseStage.FoodLenGain + rng.NextInt(3) - 1);
                    spec.GrowthInterval = Clamp(
                        options.IntervalMin, options.IntervalMax, baseStage.GrowthInterval + rng.NextInt(3) - 1);
                }
                int deltaRange = options.MechDeltaMax - options.MechDeltaMin + 1;
                for (int k = 0; k < spec.MechInitialLevels.Count; k++)
                {
                    spec.MechInitialLevels[k] = Math.Clamp(
                        spec.MechInitialLevels[k] + options.MechDeltaMin + rng.NextInt(Math.Max(1, deltaRange)),
                        MechanicShapes.MinLevel, spec.MechanismCap);
                }
            }

            var state = new RuleState();
            state.Setup(spec);

            string incumbent = "";
            if (!string.IsNullOrEmpty(baseRoute)
                && RouteReplay.Verify(state, baseRoute, true, -1, -1, out _))
            {
                incumbent = baseRoute;
            }

            SearchReport solved = new ExactBfsSolver().SolveAStarReport(
                state, options.ScreenBudget,
                new SearchOptions { IncumbentRoute = incumbent });
            if (solved.Status != "SOLVABLE" || string.IsNullOrEmpty(solved.Route))
            {
                result.Reason = $"候选 {i}: {solved.Status} {solved.Reason}";
                continue;
            }

            CommitmentReport raw = CommitmentAnalyzer.Analyze(spec, solved.Route);
            if (!raw.RouteValid || raw.MaxForcedCut < options.MinForcedCut)
            {
                result.Reason = $"候选 {i}: FC1={raw.MaxForcedCut} < {options.MinForcedCut}";
                continue;
            }

            V6Certificate cert = V6Scorer.Build(spec, solved.Route, new V6ScoringOptions
            {
                EnableMultiplicity = true,
                MultiplicityNodeBudget = options.MultiplicityNodeBudget,
                EnableShieldNecessity = options.EnableShieldNecessity,
                CounterfactualBudget = options.CounterfactualBudget,
                EnablePolicies = true,
                PolicyOptions = new SimplePolicyOptions
                {
                    SolveBudget = options.PolicySolveBudget,
                    ShortTruncK = 8,
                },
            });

            bool strategyEvidence = cert.TruncationEconomyGap > 0
                || cert.PolicyExcluded >= 2
                || cert.Band is "hard" or "expert" or "expert+";
            if (!cert.Solvable || cert.MaxForcedCut < options.MinForcedCut || !strategyEvidence)
            {
                result.Reason = $"候选 {i}: FC1={cert.MaxForcedCut} band={cert.Band} " +
                    $"policy={cert.PolicyExcluded}/{cert.PolicyMeasured} gap={cert.TruncationEconomyGap}";
                continue;
            }

            result.Success = true;
            result.Spec = spec;
            result.Route = solved.Route;
            result.Steps = solved.Steps;
            result.Certificate = cert;
            result.Attempts = i + 1;
            result.Reason = "承诺点 + 简单策略排除通过";
            return result;
        }

        result.Attempts = attempts;
        if (string.IsNullOrEmpty(result.Reason))
        {
            result.Reason = "没有候选同时满足 FC1 与策略排除";
        }
        return result;
    }

    private static int Clamp(int min, int max, int value)
    {
        return Math.Clamp(value, min, max);
    }

    private static LevelSpec CloneSpec(LevelSpec src)
    {
        var copy = new LevelSpec
        {
            SchemaVersion = src.SchemaVersion,
            GeneratorVersion = src.GeneratorVersion,
            Seed = src.Seed,
            LevelId = src.LevelId,
            Name = src.Name,
            Tier = src.Tier,
            Origin = src.Origin,
            Width = src.Width,
            Height = src.Height,
            Spawn = src.Spawn,
            Goal = src.Goal,
            InitialMaxLen = src.InitialMaxLen,
            FoodLenGain = src.FoodLenGain,
            GrowthInterval = src.GrowthInterval,
            MechanismCap = src.MechanismCap,
            TargetSteps = src.TargetSteps,
            GenerationSource = src.GenerationSource,
            BudgetUnits = src.BudgetUnits,
            ParamSignature = src.ParamSignature,
        };
        copy.Floor.AddRange(src.Floor);
        copy.Obstacles.AddRange(src.Obstacles);
        copy.Foods.AddRange(src.Foods);
        copy.MechCenters.AddRange(src.MechCenters);
        copy.MechInitialLevels.AddRange(src.MechInitialLevels);
        copy.Tags.AddRange(src.Tags);
        foreach (KeyValuePair<string, string> kv in src.TagEvidence)
        {
            copy.TagEvidence[kv.Key] = kv.Value;
        }
        return copy;
    }
}
