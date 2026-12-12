using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Analysis;

/// <summary>P1–P7 奇偶 / 时间不变量审计结果。</summary>
public sealed class ParityAuditReport
{
    public bool Ok = true;
    public readonly List<string> Violations = new();
    public readonly List<int> CutSteps = new();
    public readonly List<int> GrowthSteps = new();
    public readonly List<int> FoodSteps = new();
    public int Steps;
}

/// <summary>
/// v6.2 §2.1 / §6.1：头部颜色、轨迹索引、截断奇数、食物步奇偶、生长时刻。
/// 失败视为 MODEL_ERROR，不进入评分。
/// </summary>
public static class ParityPhaseLayer
{
    public static int Color(Cell cell)
    {
        int value = (cell.X + cell.Y) % 2;
        return value < 0 ? value + 2 : value;
    }

    /// <summary>相对出生点的二着色；权威口径要求 χ(spawn)=0。</summary>
    public static int ColorRelative(Cell cell, Cell spawn)
    {
        int value = (cell.X + cell.Y - spawn.X - spawn.Y) % 2;
        return value < 0 ? value + 2 : value;
    }

    public static int GateWindow(int margin)
    {
        if (margin <= 0)
        {
            return 0;
        }
        return margin <= 1 ? 1 : 2;
    }

    public static ParityAuditReport Audit(LevelSpec spec, string route)
    {
        var report = new ParityAuditReport();
        if (spec == null || string.IsNullOrEmpty(route))
        {
            report.Ok = false;
            report.Violations.Add("缺少 spec / route");
            return report;
        }

        var state = new RuleState();
        state.Setup(spec);
        state.Start();
        int interval = Math.Max(spec.GrowthInterval, 1);

        for (int i = 0; i < route.Length; i++)
        {
            int t = i + 1;
            Cell head = state.Head;
            int trailLen = state.Trail.Count;

            if (ColorRelative(head, spec.Spawn) != (t - 1) % 2)
            {
                report.Ok = false;
                report.Violations.Add($"P1 第 {t} 步头色 {ColorRelative(head, spec.Spawn)} != {(t - 1) % 2}");
                return report;
            }
            if ((trailLen - 1) % 2 != (t - 1) % 2)
            {
                report.Ok = false;
                report.Violations.Add($"P3 第 {t} 步轨迹长度 {trailLen} 与步数奇偶不一致");
                return report;
            }
            for (int k = 0; k < trailLen; k++)
            {
                if (ColorRelative(state.Trail[k], spec.Spawn) != k % 2)
                {
                    report.Ok = false;
                    report.Violations.Add($"P2 第 {t} 步轨迹索引 {k} 颜色不匹配");
                    return report;
                }
            }

            Cell dir = TopoTransforms.DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                report.Ok = false;
                report.Violations.Add($"第 {t} 步非法方向 {route[i]}");
                return report;
            }

            Cell next = head + dir;
            RuleState.MoveKind kind = state.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                report.Ok = false;
                report.Violations.Add($"第 {t} 步被拒绝");
                return report;
            }

            int bodyIndex = -1;
            int cut = 0;
            if (kind == RuleState.MoveKind.Body)
            {
                bodyIndex = IndexOf(state.Trail, next);
                cut = trailLen - 1 - bodyIndex;
                if (cut <= 0 || cut % 2 == 0)
                {
                    report.Ok = false;
                    report.Violations.Add($"P7 第 {t} 步截断长度 {cut} 不是正奇数");
                    return report;
                }
                if (bodyIndex % 2 != t % 2)
                {
                    report.Ok = false;
                    report.Violations.Add($"P4 第 {t} 步截断索引 {bodyIndex} 与步数奇偶不一致");
                    return report;
                }
                report.CutSteps.Add(t);
            }

            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                report.Ok = false;
                report.Violations.Add($"第 {t} 步未被接受");
                return report;
            }
            if (ColorRelative(state.Head, spec.Spawn) != t % 2)
            {
                report.Ok = false;
                report.Violations.Add($"P1 第 {t} 步后头色 {ColorRelative(state.Head, spec.Spawn)} != {t % 2}");
                return report;
            }
            if (outcome.AteFood)
            {
                if (ColorRelative(outcome.FoodCell, spec.Spawn) != t % 2)
                {
                    report.Ok = false;
                    report.Violations.Add($"P5 第 {t} 步食物颜色与步数奇偶不一致");
                    return report;
                }
                report.FoodSteps.Add(t);
            }
            if (outcome.Grew)
            {
                if (t % interval != 0)
                {
                    report.Ok = false;
                    report.Violations.Add($"P6 第 {t} 步生长但不在周期上");
                    return report;
                }
                report.GrowthSteps.Add(t);
            }
            if (outcome.Won && i != route.Length - 1)
            {
                report.Ok = false;
                report.Violations.Add($"第 {t} 步已通关但路线仍有剩余");
                return report;
            }
            if (outcome.DeadlockMsg.Length > 0 && !outcome.Won)
            {
                report.Ok = false;
                report.Violations.Add($"第 {t} 步判负：{outcome.DeadlockMsg}");
                return report;
            }
        }

        report.Steps = state.GetSteps();
        if (!state.Head.Equals(spec.Goal))
        {
            report.Ok = false;
            report.Violations.Add("路线结束时未到终点");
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
}
