using System;
using Godot;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Audit;

/// <summary>
/// V6 反事实审计（只用于求解 / 生成验证 / 测试，运行时规则永远保持默认）：
/// shield_off / short_trunc_only / gate_shift。
/// 返回值在 SearchReport 字段基础上附带 kind 与 param。
/// </summary>
public partial class CounterfactualRunner : RefCounted
{
    public Godot.Collections.Dictionary RunShieldOff(RuleState state, int budget, string incumbentRoute)
    {
        var options = new SearchOptions
        {
            EnableShield = false,
            IncumbentRoute = incumbentRoute ?? "",
        };
        return Wrap(new ExactBfsSolver().SolveAStarReport(state, budget, options), "shield_off", 0);
    }

    public Godot.Collections.Dictionary RunNoCut(RuleState state, int budget, string incumbentRoute)
    {
        var options = new SearchOptions
        {
            MaxCutCells = 0,
            IncumbentRoute = incumbentRoute ?? "",
            IgnoreTrace = true,
        };
        return Wrap(new ExactBfsSolver().SolveAStarReport(state, budget, options), "no_cut", 0);
    }

    public Godot.Collections.Dictionary RunShortTruncOnly(
        RuleState state, int budget, int maxCutCells, string incumbentRoute)
    {
        var options = new SearchOptions
        {
            MaxCutCells = Math.Max(1, maxCutCells),
            IncumbentRoute = incumbentRoute ?? "",
        };
        return Wrap(new ExactBfsSolver().SolveAStarReport(state, budget, options),
            "short_trunc_only", Math.Max(1, maxCutCells));
    }

    public Godot.Collections.Dictionary RunIntentCheck(RuleState state, string intentName, int budget)
    {
        if (!IntentMonitorKernel.TryParse(intentName, out IntentKind kind))
        {
            return new IntentCheckReport
            {
                Status = IntentCheckReport.Unknown,
                IntentName = intentName ?? "",
                Reason = $"未知意图：{intentName}",
            }.ToDictionary();
        }
        return new ExactBfsSolver().CheckIntent(state, kind, budget).ToDictionary();
    }

    public Godot.Collections.Array ListApplicableIntents(RuleState state)
    {
        var arr = new Godot.Collections.Array();
        foreach (string name in IntentMonitorKernel.ListApplicableNames(state))
        {
            arr.Add(name);
        }
        return arr;
    }

    public Godot.Collections.Dictionary RunGateShift(
        RuleState state, int budget, int delta, string incumbentRoute)
    {
        LevelSpec spec = state.ToSpec();
        for (int i = 0; i < spec.MechInitialLevels.Count; i++)
        {
            spec.MechInitialLevels[i] = Math.Clamp(
                spec.MechInitialLevels[i] + delta, MechanicShapes.MinLevel, spec.MechanismCap);
        }

        var shifted = new RuleState();
        shifted.Setup(spec);
        shifted.EnableShield = state.EnableShield;

        var options = new SearchOptions { IncumbentRoute = incumbentRoute ?? "" };
        return Wrap(new ExactBfsSolver().SolveAStarReport(shifted, budget, options),
            "gate_shift", delta);
    }

    private static Godot.Collections.Dictionary Wrap(SearchReport report, string kind, int param)
    {
        Godot.Collections.Dictionary dict = report.ToDictionary();
        dict["kind"] = kind;
        dict["param"] = param;
        return dict;
    }
}
