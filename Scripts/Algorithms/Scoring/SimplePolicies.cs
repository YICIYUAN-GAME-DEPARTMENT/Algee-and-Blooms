using System;
using System.Collections.Generic;
using System.Text;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Scoring;

/// <summary>一条简单策略的运行结果。</summary>
public sealed class PolicyResult
{
    public string Name { get; set; } = "";
    public string Status { get; set; } = "UNKNOWN";
    public int Steps { get; set; }
    public string Route { get; set; } = "";
    public string Reason { get; set; } = "";
    /// <summary>已证明该简单策略失败或显著变长（UNKNOWN 不算证明）。</summary>
    public bool Excluded { get; set; }
}

/// <summary>Π_simple 汇总：用于 TE1/TE2/LG1 的“简单策略被排除”证据。</summary>
public sealed class SimplePolicyReport
{
    public List<PolicyResult> Policies { get; set; } = new();
    public int Measured { get; set; }
    public int Excluded { get; set; }
    public double ExclusionRate { get; set; }
    public bool Estimated { get; set; }
    public int ShortTruncSteps { get; set; } = -1;
    public int TruncationEconomyGap { get; set; } = -1;
}

public sealed class SimplePolicyOptions
{
    public int SolveBudget = 600_000;
    public int ShortTruncK = 8;
    /// <summary>允许比规范解多走几步仍算“未被排除”。</summary>
    public int StepSlack = 2;
    /// <summary>rollout 最多比规范解多走几步。</summary>
    public int ExtraSteps = 10;
    public bool EnableGreedy = true;
    public bool EnableFoodFirst = true;
    public bool EnableBypass = true;
    public bool EnableNoShield = true;
    public bool EnableShortTrunc = true;
}

/// <summary>
/// v6 Step 3 的简单策略库 Π_simple：
/// greedy / food_first / bypass / no_shield / short_trunc。
/// 目标是覆盖“人类最可能先尝试的简单解”，不要求最优。
/// </summary>
public static class SimplePolicies
{
    private static readonly Cell[] Directions =
    {
        new(-1, 0), new(1, 0), new(0, -1), new(0, 1),
    };

    public static SimplePolicyReport Run(
        LevelSpec spec, int canonicalSteps, SimplePolicyOptions options = null)
    {
        options ??= new SimplePolicyOptions();
        var report = new SimplePolicyReport();
        var grid = new GridModel(spec.Origin, spec.Width, spec.Height);
        foreach (Cell c in spec.Floor)
        {
            grid.Floor.Add(c);
        }
        foreach (Cell c in spec.Obstacles)
        {
            grid.Obstacles.Add(c);
        }
        var empty = new HashSet<Cell>();
        Dictionary<Cell, int> distGoal = grid.BfsDistMap(spec.Goal, empty);
        int rolloutLimit = Math.Max(canonicalSteps + 4, canonicalSteps + Math.Max(0, options.ExtraSteps));

        if (options.EnableGreedy)
        {
            Add(report, Mark(RunRollout(spec, "greedy", rolloutLimit,
                (st, _) => MetricExtractor.ChooseTowardGoal(st, distGoal)), canonicalSteps, options.StepSlack));
        }
        if (options.EnableFoodFirst)
        {
            Add(report, Mark(RunRollout(spec, "food_first", rolloutLimit,
                (st, goal) => MetricExtractor.ChooseFoodFirst(st, goal, distGoal)), canonicalSteps, options.StepSlack));
        }
        if (options.EnableBypass)
        {
            Add(report, Mark(RunRollout(spec, "bypass", rolloutLimit,
                (st, goal) => ChooseBypass(st, goal, distGoal)), canonicalSteps, options.StepSlack));
        }
        if (options.EnableNoShield)
        {
            Add(report, Mark(RunSolverPolicy(spec, "no_shield", options.SolveBudget,
                new SearchOptions { EnableShield = false }), canonicalSteps, options.StepSlack));
        }
        if (options.EnableShortTrunc)
        {
            PolicyResult shortTrunc = Mark(RunSolverPolicy(spec, "short_trunc", options.SolveBudget,
                new SearchOptions { MaxCutCells = Math.Max(1, options.ShortTruncK) }),
                canonicalSteps, options.StepSlack);
            Add(report, shortTrunc);
            if (shortTrunc.Status == "SOLVABLE")
            {
                report.ShortTruncSteps = shortTrunc.Steps;
                report.TruncationEconomyGap = shortTrunc.Steps - canonicalSteps;
            }
        }

        foreach (PolicyResult policy in report.Policies)
        {
            if (policy.Status == "UNKNOWN")
            {
                report.Estimated = true;
                continue;
            }
            report.Measured++;
            if (policy.Excluded)
            {
                report.Excluded++;
            }
        }
        report.ExclusionRate = report.Measured > 0
            ? report.Excluded / (double)report.Measured
            : 0.0;
        return report;
    }

    private static void Add(SimplePolicyReport report, PolicyResult result)
    {
        report.Policies.Add(result);
    }

    private static PolicyResult Mark(PolicyResult result, int canonicalSteps, int slack)
    {
        if (result.Status == "UNSOLVABLE" || result.Status == "FAILED")
        {
            result.Excluded = true;
        }
        else if (result.Status == "SOLVABLE")
        {
            result.Excluded = result.Steps > canonicalSteps + Math.Max(0, slack);
        }
        return result;
    }

    private static PolicyResult RunRollout(
        LevelSpec spec, string name, int stepLimit, Func<RuleState, Cell, Cell> choose)
    {
        var result = new PolicyResult { Name = name, Status = "UNKNOWN" };
        var state = new RuleState();
        state.Setup(spec);
        state.Start();
        var route = new StringBuilder();

        for (int i = 0; i < stepLimit; i++)
        {
            if (state.Head.Equals(spec.Goal))
            {
                result.Status = "SOLVABLE";
                result.Steps = state.GetSteps();
                result.Route = route.ToString();
                return result;
            }
            Cell dir = choose(state, spec.Goal);
            if (dir.Equals(Cell.Zero))
            {
                result.Status = "FAILED";
                result.Steps = state.GetSteps();
                result.Reason = "无合法移动";
                return result;
            }
            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                result.Status = "FAILED";
                result.Steps = state.GetSteps();
                result.Reason = "移动被拒绝";
                return result;
            }
            route.Append(CharForDir(dir));
            if (outcome.Won)
            {
                result.Status = "SOLVABLE";
                result.Steps = state.GetSteps();
                result.Route = route.ToString();
                return result;
            }
            if (outcome.DeadlockMsg.Length > 0)
            {
                result.Status = "FAILED";
                result.Steps = state.GetSteps();
                result.Reason = outcome.DeadlockMsg;
                return result;
            }
        }

        result.Status = "FAILED";
        result.Steps = state.GetSteps();
        result.Reason = "超过 rollout 步数上限";
        return result;
    }

    private static PolicyResult RunSolverPolicy(
        LevelSpec spec, string name, int budget, SearchOptions searchOptions)
    {
        var state = new RuleState();
        state.Setup(spec);
        SearchReport report = new ExactBfsSolver().SolveAStarReport(state, budget, searchOptions);
        return new PolicyResult
        {
            Name = name,
            Status = report.Status == "MODEL_ERROR" ? "FAILED" : report.Status,
            Steps = report.Steps,
            Route = report.Route,
            Reason = report.Reason,
        };
    }

    private static Cell ChooseBypass(RuleState state, Cell goal, Dictionary<Cell, int> distGoal)
    {
        Cell head = state.Head;
        Cell bestDir = Cell.Zero;
        int bestScore = int.MaxValue;
        bool hasWalk = false;

        foreach (Cell dir in Directions)
        {
            Cell next = head + dir;
            RuleState.MoveKind kind = state.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                continue;
            }
            if (kind == RuleState.MoveKind.Walk)
            {
                hasWalk = true;
            }
            int dist = distGoal.TryGetValue(next, out int d) ? d : 1 << 16;
            int penalty = MechPenalty(state, next);
            int score = dist + penalty * 4 + (kind == RuleState.MoveKind.Body ? 32 : 0);
            if (score < bestScore)
            {
                bestScore = score;
                bestDir = dir;
            }
        }

        if (!bestDir.Equals(Cell.Zero))
        {
            return bestDir;
        }
        return hasWalk ? Cell.Zero : MetricExtractor.ChooseTowardGoal(state, distGoal);
    }

    private static int MechPenalty(RuleState state, Cell cell)
    {
        if (!state.CoverSteps.TryGetValue(cell, out int coverStep))
        {
            return 0;
        }
        return coverStep <= state.GrowthCount + 2 ? 6 : 0;
    }

    private static char CharForDir(Cell dir)
    {
        if (dir.Equals(new Cell(-1, 0)))
        {
            return 'A';
        }
        if (dir.Equals(new Cell(1, 0)))
        {
            return 'D';
        }
        if (dir.Equals(new Cell(0, -1)))
        {
            return 'W';
        }
        return 'S';
    }
}
