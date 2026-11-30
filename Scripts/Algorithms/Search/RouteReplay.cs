using System;

namespace Growth.Algorithms.Search;

/// <summary>
/// 路线重放校验：搜索 / 生成返回的路线必须在同一 RuleState 规则下通关。
/// 可选开启 shield / 截断上限等审计约束，保证反事实结论与正例同口径。
/// </summary>
internal static class RouteReplay
{
    public static bool Verify(
        RuleState state,
        string route,
        bool enableShield,
        int maxCutCells,
        int requiredFoodIndex,
        out string reason)
    {
        reason = "";
        if (string.IsNullOrEmpty(route))
        {
            reason = "路线为空";
            return false;
        }

        var probe = new RuleState();
        probe.Setup(state.ToSpec());
        probe.EnableShield = enableShield;
        probe.Start();

        int steps = route.Length;
        for (int i = 0; i < steps; i++)
        {
            Cell dir = DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                reason = $"非法方向字符：{route[i]}";
                return false;
            }

            Cell next = probe.Head + dir;
            RuleState.MoveKind kind = probe.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                reason = $"第 {i + 1} 步被拒绝";
                return false;
            }
            if (kind == RuleState.MoveKind.Body && maxCutCells >= 0)
            {
                int bodyIndex = FindInTrail(probe.Trail, next);
                int cut = probe.Trail.Count - (bodyIndex + 1);
                if (cut > maxCutCells)
                {
                    reason = $"第 {i + 1} 步截断 {cut} 格 > 上限 {maxCutCells}";
                    return false;
                }
            }

            RuleState.StepOutcome outcome = probe.StepCore(dir);
            if (!outcome.Accepted)
            {
                reason = $"第 {i + 1} 步未被接受";
                return false;
            }
            if (outcome.Won && i != steps - 1)
            {
                reason = $"第 {i + 1} 步已通关，路线仍有剩余";
                return false;
            }
            if (outcome.DeadlockMsg.Length > 0 && !outcome.Won)
            {
                reason = $"第 {i + 1} 步判负：{outcome.DeadlockMsg}";
                return false;
            }
        }

        if (!probe.Head.Equals(state.Goal))
        {
            reason = "路线结束时未到终点";
            return false;
        }
        if (requiredFoodIndex >= 0 && !probe.HasEatenInitialFood(requiredFoodIndex))
        {
            reason = $"路线未吃必需食物 #{requiredFoodIndex}";
            return false;
        }
        return true;
    }

    private static int FindInTrail(System.Collections.Generic.IReadOnlyList<Cell> trail, Cell cell)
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
