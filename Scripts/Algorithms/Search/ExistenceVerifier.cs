namespace Growth.Algorithms.Search;

/// <summary>
/// v6.1 §2.3 存在性判定选项。
/// 只回答“是否存在 ≤Tmax 步的解”，不证明最短、不输出路线。
/// </summary>
public sealed class ExistenceOptions
{
    /// <summary>步数上界；超过即视为无解。</summary>
    public int Tmax = 64;
    /// <summary>搜索节点预算；耗尽返回 unknown（生成时按拒绝处理）。</summary>
    public int NodeBudget = 2_000_000;
    /// <summary>是否启用 shield 规则（与运行时 / 求解器口径一致）。</summary>
    public bool EnableShield = true;
}

/// <summary>存在性判定结果；status 与 LevelSpec.existence_status 契约一致。</summary>
public sealed class ExistenceResult
{
    public const string Solvable = "solvable";
    public const string Unsolvable = "unsolvable";
    public const string Unknown = "unknown";

    public string Status = Unknown;
    /// <summary>找到的见证长度（仅诊断；生成结果不落盘）。未找到为 -1。</summary>
    public int Steps = -1;
    public int States;
    public int Expanded;
    public long ElapsedMs;
    public string Reason = "";

    public bool Exists => Status == Solvable;
}

/// <summary>
/// 可复用的存在性探针：持有 RuleState + 求解器实例，避免高频 new RefCounted
/// 触发 Godot 原生崩溃（与 RouteFirstGenerator 的已知问题同源）。
/// 非线程安全；每个线程各持一个。
/// </summary>
public sealed class ExistenceProbe
{
    private readonly RuleState _state = new();
    private readonly ExactBfsSolver _solver = new();

    public ExistenceResult Verify(LevelSpec spec, int tmax, int nodeBudget = 2_000_000)
    {
        if (spec == null)
        {
            return new ExistenceResult { Status = ExistenceResult.Unknown, Reason = "缺少关卡 spec" };
        }
        _state.Setup(spec);
        return _solver.SolveExistence(_state, new ExistenceOptions
        {
            Tmax = tmax,
            NodeBudget = nodeBudget,
            EnableShield = _state.EnableShield,
        });
    }
}

/// <summary>
/// v6.1 存在性优先生成门：输入 LevelSpec + Tmax，输出 solvable / unsolvable / unknown。
/// 实际搜索复用 ExactBfsSolver 的状态转移（早停、无父指针、不重建路线），
/// 保证与 A* / 精确 BFS 的规则口径完全一致。
/// </summary>
public static class ExistenceVerifier
{
    [System.ThreadStatic] private static ExistenceProbe _probe;

    /// <summary>线程级复用探针；单次生成链路内反复判定不会产生 RefCounted 抖动。</summary>
    public static ExistenceProbe ThreadProbe => _probe ??= new ExistenceProbe();

    public static ExistenceResult Verify(LevelSpec spec, int tmax, int nodeBudget = 2_000_000)
    {
        return ThreadProbe.Verify(spec, tmax, nodeBudget);
    }

    public static ExistenceResult Verify(
        LevelSpec spec, ExistenceOptions options)
    {
        options ??= new ExistenceOptions();
        return Verify(spec, options.Tmax, options.NodeBudget);
    }

    /// <summary>调用方需保证 state 已完成 Setup；本方法只读，不会修改关卡。</summary>
    public static ExistenceResult Verify(RuleState state, int tmax, int nodeBudget = 2_000_000)
    {
        var options = new ExistenceOptions
        {
            Tmax = tmax,
            NodeBudget = nodeBudget,
            EnableShield = state != null && state.EnableShield,
        };
        return new ExactBfsSolver().SolveExistence(state, options);
    }
}
