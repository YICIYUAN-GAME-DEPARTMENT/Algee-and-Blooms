using System;

namespace Growth.Algorithms.Search;

/// <summary>
/// 求解 / 审计选项。默认值与运行时规则一致；反事实字段只在工具 / 测试 / 生成验证中使用。
/// </summary>
public sealed class SearchOptions
{
    /// <summary>false = shield_off 反事实：生长时不记录身体遮挡的机关格。</summary>
    public bool EnableShield = true;

    /// <summary>单次截断最多允许砍掉的格数；-1 = 不限制（正常规则）。</summary>
    public int MaxCutCells = -1;

    /// <summary>已知上界路线（A* 的 incumbent）；空串 = 无。</summary>
    public string IncumbentRoute = "";

    /// <summary>true = 统计代价 ≤ MaxCost 的终点状态数（多重解下界），不提前返回首个终点。</summary>
    public bool CountGoalStates;

    /// <summary>CountGoalStates 的代价上限；int.MaxValue = 不限制。</summary>
    public int MaxCost = int.MaxValue;

    /// <summary>忽略生成任务的全局取消 / 时间片（后台解路线使用，避免被生成任务误杀）。</summary>
    public bool IgnoreTrace;

    /// <summary>外部取消回调（每 1024 次展开检查一次）；null = 不检查。</summary>
    public Func<bool> Cancelled;

    /// <summary>Weighted A* 整数有理权重分子（默认 1 = 精确 A*）。</summary>
    public int HeuristicWeightNum = 1;

    /// <summary>Weighted A* 整数有理权重分母（默认 1 = 精确 A*；确保 num &gt;= den &gt;= 1）。</summary>
    public int HeuristicWeightDen = 1;
}
