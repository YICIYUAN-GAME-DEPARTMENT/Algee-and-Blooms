using System;
using System.Collections.Generic;
using System.Text;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// ExactBfsSolver 的 A* 收尾与辅助部分：终点状态计数收尾、预算耗尽下界、incumbent 重放校验、启发式与路线字符串格式化。搜索状态与规则口径来自共享 partial（RuleKernel）。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{
    /// <summary>
    /// 终点状态计数收尾：统计 f ≤ maxCost 的终点状态数；exhaustive=false 表示预算截断，
    /// 计数是下界，不能当作全局无解。
    /// </summary>
    private static void FinishCounting(
        SearchReport report,
        PriorityQueue<int, (int F, int H, int Seq)> queue,
        List<SearchState> states,
        List<int> costs,
        List<StateKey> keys,
        List<bool> closed,
        Dictionary<StateKey, int> bestCost,
        int expanded,
        bool exhaustive)
    {
        report.States = states.Count;
        report.Expanded = expanded;
        report.Exhaustive = exhaustive;

        int minCost = int.MaxValue;
        foreach (System.Collections.Generic.KeyValuePair<int, int> kv in report.GoalCountsByCost)
        {
            if (kv.Key < minCost)
            {
                minCost = kv.Key;
            }
        }

        if (minCost != int.MaxValue)
        {
            report.Status = "SOLVABLE";
            report.Steps = minCost;
            report.BestUpper = minCost;
            report.LowerBound = minCost;
            report.Gap = exhaustive ? 0 : -1;
            report.Reason = exhaustive
                ? "终点状态计数完成"
                : "终点状态计数（预算耗尽，下界）";
            return;
        }

        report.Status = "UNKNOWN";
        report.Gap = -1;
        report.LowerBound = exhaustive
            ? -1
            : PeekOpenLowerBound(queue, states, costs, keys, closed, bestCost);
        report.Reason = exhaustive
            ? "范围内无终点"
            : "超出节点预算（终点状态计数下界）";
    }

    private void CloseWithBudget(
        SearchReport report,
        PriorityQueue<int, (int F, int H, int Seq)> queue,
        List<SearchState> states,
        List<int> costs,
        List<StateKey> keys,
        List<bool> closed,
        Dictionary<StateKey, int> bestCost,
        int expanded,
        bool weighted = false)
    {
        int lower = weighted
            ? -1
            : PeekOpenLowerBound(queue, states, costs, keys, closed, bestCost);
        report.LowerBound = lower;
        report.States = states.Count;
        report.Expanded = expanded;
        if (report.BestUpper >= 0)
        {
            report.Status = "SOLVABLE";
            report.Steps = report.BestUpper;
            report.Gap = weighted
                ? -1
                : (lower >= 0 && lower <= report.BestUpper ? report.BestUpper - lower : 0);
            report.Reason = weighted
                ? "超出节点预算（Weighted A* incumbent 保留）"
                : "超出节点预算（incumbent 保留）";
        }
        else
        {
            report.Status = "UNKNOWN";
            report.Gap = -1;
            report.Reason = "超出节点预算";
        }
    }

    private static int PeekOpenLowerBound(
        PriorityQueue<int, (int F, int H, int Seq)> queue,
        List<SearchState> states,
        List<int> costs,
        List<StateKey> keys,
        List<bool> closed,
        Dictionary<StateKey, int> bestCost)
    {
        int best = int.MaxValue;
        foreach ((int idx, (int F, int H, int Seq) priority) in queue.UnorderedItems)
        {
            if (idx < 0 || idx >= states.Count || closed[idx])
            {
                continue;
            }
            StateKey key = keys[idx];
            if (!bestCost.TryGetValue(key, out int cost) || cost != costs[idx])
            {
                continue;
            }
            if (priority.F < best)
            {
                best = priority.F;
            }
        }
        return best == int.MaxValue ? -1 : best;
    }

    private SearchReport FinishVerified(SearchReport report, RuleState state, ulong t0)
    {
        if (report.BestUpper >= 0
            && !RouteReplay.Verify(state, report.Route, _enableShield, _maxCutCells,
                RequiredFoodIndex, out string reason))
        {
            report.Status = "MODEL_ERROR";
            report.Reason = $"路线重放失败：{reason}";
        }
        return Finish(report, t0);
    }

    private static SearchReport Finish(SearchReport report, ulong t0)
    {
        report.ElapsedMs = (long)(Time.GetTicksMsec() - t0);
        return report;
    }

    private int Heuristic(Cell cell)
    {
        _staticDistToGoal ??= RuleKernel.BfsStaticDistances(_grid, _goal, _spawn, _goal, new HashSet<Cell>());
        return _staticDistToGoal.TryGetValue(cell, out int dist) ? dist : RuleKernel.INF;
    }

    private string BuildRouteString(List<SearchState> states, int idx)
    {
        var dirs = new List<int>();
        int cur = idx;
        while (cur >= 0)
        {
            SearchState st = states[cur];
            if (st.Parent >= 0)
            {
                dirs.Add(st.DirIndex);
            }
            cur = st.Parent;
        }
        dirs.Reverse();
        var route = new StringBuilder();
        foreach (int di in dirs)
        {
            route.Append(DirChars[di]);
        }
        return route.ToString();
    }
}
