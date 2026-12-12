using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Scoring;

/// <summary>一次承诺事件（供证书 / 调试输出）。</summary>
public sealed class CommitmentEvent
{
    public string Type { get; set; } = "";
    public int Step { get; set; }
    public int Cells { get; set; }
    public string Detail { get; set; } = "";
}

/// <summary>机关门通过记录：t_close = coverStep × I，t_pass = 进入该格的步数。</summary>
public sealed class GateRecord
{
    public int Step { get; set; }
    public Cell Cell { get; set; }
    public int CoverStep { get; set; }
    public int TClose { get; set; }
    public int TPass { get; set; }
    public int Margin { get; set; }
}

/// <summary>承诺分析原始结果（规则重放得到，不含评分）。</summary>
public sealed class CommitmentReport
{
    public bool RouteValid;
    public string Reason { get; set; } = "";
    public int Steps;

    public int ForcedCutCount;
    public int MaxForcedCut;
    public int MaxForcedCutStep = -1;
    public int TacticalTrimCount;
    public int MaxTacticalCut;
    public double ForcedCutRatio;

    public int ShieldGrowths;
    public int ShieldCellTurns;
    public int ShieldUniqueCells;
    public double ShieldLoad;

    public int CoveredSteps;
    public int MinGateMargin = -1;
    public readonly List<GateRecord> Gates = new();

    public int MinSlack;
    public int EndSlack;
    public int FoodEaten;
    public int DecoyCount;
    public readonly List<Cell> UneatenFoods = new();

    public readonly List<CommitmentEvent> Events = new();
}

/// <summary>
/// V6 承诺分析（v6 §2–§4）：区分满身长强制截断与战术截断，记录 shield 格次与门时序。
/// 只做重放统计；评分 / band 由 V6Scorer 负责。
/// </summary>
public static class CommitmentAnalyzer
{
    public static CommitmentReport Analyze(LevelSpec spec, string route)
    {
        var report = new CommitmentReport();
        if (string.IsNullOrEmpty(route))
        {
            report.Reason = "路线为空";
            return report;
        }

        var state = new RuleState();
        state.Setup(spec);
        state.Start();

        var eaten = new HashSet<Cell>();
        var uniqueShield = new HashSet<Cell>();
        int minSlack = state.GetRemainingSteps();
        int growthInterval = Math.Max(spec.GrowthInterval, 1);

        for (int i = 0; i < route.Length; i++)
        {
            Cell head = state.Head;
            minSlack = Math.Min(minSlack, state.GetRemainingSteps());

            Cell dir = DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                report.Reason = $"第 {i + 1} 步非法方向：{route[i]}";
                return report;
            }

            Cell next = head + dir;
            RuleState.MoveKind kind = state.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                report.Reason = $"第 {i + 1} 步被拒绝";
                return report;
            }

            int trailCount = state.Trail.Count;
            int maxLen = state.GetMaxLen();
            if (kind == RuleState.MoveKind.Body)
            {
                int bodyIndex = IndexOf(state.Trail, next);
                int cut = trailCount - bodyIndex - 1;
                bool fullBody = trailCount >= maxLen;
                if (fullBody)
                {
                    report.ForcedCutCount++;
                    if (cut > report.MaxForcedCut)
                    {
                        report.MaxForcedCut = cut;
                        report.MaxForcedCutStep = i + 1;
                    }
                    report.Events.Add(new CommitmentEvent
                    {
                        Type = "FC1",
                        Step = i + 1,
                        Cells = cut,
                        Detail = $"满身长 {trailCount}/{maxLen} 截断 {cut} 格",
                    });
                }
                else
                {
                    report.TacticalTrimCount++;
                    report.MaxTacticalCut = Math.Max(report.MaxTacticalCut, cut);
                    report.Events.Add(new CommitmentEvent
                    {
                        Type = "TT1",
                        Step = i + 1,
                        Cells = cut,
                        Detail = $"战术截断 {cut} 格（{trailCount}/{maxLen}）",
                    });
                }
            }

            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                report.Reason = $"第 {i + 1} 步未被接受";
                return report;
            }
            if (outcome.AteFood)
            {
                eaten.Add(next);
            }
            if (outcome.Grew)
            {
                report.ShieldGrowths++;
                int shielded = state.ShieldedCells.Count;
                report.ShieldCellTurns += shielded;
                foreach (Cell c in state.ShieldedCells)
                {
                    uniqueShield.Add(c);
                }
                if (shielded > 0)
                {
                    report.Events.Add(new CommitmentEvent
                    {
                        Type = "SHIELD",
                        Step = i + 1,
                        Cells = shielded,
                        Detail = $"第 {state.GrowthCount} 次生长遮挡 {shielded} 格",
                    });
                }
            }

            Cell newHead = state.Head;
            if (state.CoverSteps.TryGetValue(newHead, out int coverStep))
            {
                int tClose = coverStep * growthInterval;
                int tPass = state.GetSteps();
                int margin = tClose - tPass;
                report.CoveredSteps++;
                report.Gates.Add(new GateRecord
                {
                    Step = i + 1,
                    Cell = newHead,
                    CoverStep = coverStep,
                    TClose = tClose,
                    TPass = tPass,
                    Margin = margin,
                });
                if (report.MinGateMargin < 0 || margin < report.MinGateMargin)
                {
                    report.MinGateMargin = margin;
                }
            }

            if (outcome.Won)
            {
                if (i != route.Length - 1)
                {
                    report.Reason = $"第 {i + 1} 步已通关，路线仍有剩余";
                    return report;
                }
                break;
            }
            if (outcome.DeadlockMsg.Length > 0)
            {
                report.Reason = $"第 {i + 1} 步判负：{outcome.DeadlockMsg}";
                return report;
            }
        }

        report.Steps = state.GetSteps();
        report.EndSlack = state.GetRemainingSteps();
        report.MinSlack = Math.Min(minSlack, report.EndSlack);
        report.FoodEaten = state.GetFoodEaten();
        report.ShieldUniqueCells = uniqueShield.Count;
        report.ShieldLoad = report.ShieldCellTurns / (double)Math.Max(1, report.Steps);
        int trimTotal = report.ForcedCutCount + report.TacticalTrimCount;
        report.ForcedCutRatio = trimTotal > 0 ? report.ForcedCutCount / (double)trimTotal : 0.0;

        foreach (Cell food in spec.Foods)
        {
            if (!eaten.Contains(food))
            {
                report.UneatenFoods.Add(food);
            }
        }
        report.DecoyCount = report.UneatenFoods.Count;

        report.RouteValid = state.Head.Equals(spec.Goal);
        if (!report.RouteValid)
        {
            report.Reason = "路线结束时未到终点";
        }
        return report;
    }

    private static int IndexOf(IReadOnlyList<Cell> trail, Cell cell)
    {
        for (int i = 0; i < trail.Count; i++)
        {
            if (trail[i].Equals(cell))
            {
                return i;
            }
        }
        return -1;
    }

    private static Cell DirForChar(char ch)
    {
        return ch switch
        {
            'A' => new Cell(-1, 0),
            'D' => new Cell(1, 0),
            'W' => new Cell(0, -1),
            'S' => new Cell(0, 1),
            _ => Cell.Zero,
        };
    }
}
