using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// 求解结论契约（v6 §5.4）：区分“已证最优 / 有上界但未闭合 / 无解 / 预算耗尽”。
/// 不允许把预算耗尽（UNKNOWN）写成无解。
/// </summary>
public sealed class SearchReport
{
    /// <summary>SOLVABLE / UNSOLVABLE / UNKNOWN / MODEL_ERROR。</summary>
    public string Status = "UNKNOWN";

    public string Route = "";
    public int Steps;

    /// <summary>已知可行解步数；-1 = 无可行解。</summary>
    public int BestUpper = -1;

    /// <summary>已探索状态的最优代价下界；-1 = 未知。</summary>
    public int LowerBound = -1;

    /// <summary>best_upper - lower_bound；0 = 已证最优，-1 = 无上界或未知。</summary>
    public int Gap = -1;

    /// <summary>true 仅表示搜索空间已穷尽（无解证明或 incumbent 最优）。</summary>
    public bool Exhaustive;

    public string Reason = "";

    /// <summary>生成的状态数。</summary>
    public int States;

    /// <summary>实际展开的状态数。</summary>
    public int Expanded;

    public long ElapsedMs;

    public bool IncumbentUsed;

    public bool ShieldEnabled = true;

    public int MaxCutCells = -1;

    /// <summary>CountGoalStates 模式：代价 → 终点状态数（状态去重；作为多重解下界）。</summary>
    public System.Collections.Generic.Dictionary<int, int> GoalCountsByCost = new();

    public Godot.Collections.Dictionary ToDictionary()
    {
        return new Godot.Collections.Dictionary
        {
            { "status", Status },
            { "route", Route },
            { "steps", Steps },
            { "best_upper", BestUpper },
            { "lower_bound", LowerBound },
            { "gap", Gap },
            { "exhaustive", Exhaustive },
            { "reason", Reason },
            { "states", States },
            { "expanded", Expanded },
            { "elapsed_ms", ElapsedMs },
            { "incumbent_used", IncumbentUsed },
            { "shield_enabled", ShieldEnabled },
            { "max_cut_cells", MaxCutCells },
        };
    }
}
