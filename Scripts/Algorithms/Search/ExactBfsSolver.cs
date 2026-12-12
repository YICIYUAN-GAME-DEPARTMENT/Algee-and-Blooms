using System;
using System.Collections.Generic;
using System.Text;
using Godot;
using Growth.Algorithms.Generation;

namespace Growth.Algorithms.Search;

/// <summary>
/// 精确 BFS 求解器（由 tools/LevelSolver.gd 内的 GDScript 求解器迁移）。
/// 状态 = (轨迹栈节点, 已吃食物掩码, shielded 掩码, 生长次数 g, 生长周期相位)；
/// 机关用 cover_step 的"开花时刻表"表达；方向顺序与旧版一致（LEFT, RIGHT, UP, DOWN）。
/// 只读 RuleState 的静态数据，不修改它。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{
    private const int INF = 1 << 30;

    private static readonly Cell[] Directions =
    {
        new(-1, 0), new(1, 0), new(0, -1), new(0, 1),
    };

    private static readonly string[] DirChars = { "A", "D", "W", "S" };

    private sealed class SearchState
    {
        public int TrailId;
        public int FoodMask;
        public ulong ShieldedMask;
        public int G;
        public int Phase;
        public int MaxLen = 3;
        public int Parent = -1;
        public int DirIndex;
    }

    private sealed class Connectivity
    {
        public HashSet<Cell> ReachGoal = new();
        public Dictionary<Cell, int> DistS = new();
    }

    private readonly struct StateKey : IEquatable<StateKey>
    {
        private readonly int _trailId;
        private readonly int _foodMask;
        private readonly ulong _shieldedMask;
        private readonly int _g;
        private readonly int _phase;

        public StateKey(int trailId, int foodMask, ulong shieldedMask, int g, int phase)
        {
            _trailId = trailId;
            _foodMask = foodMask;
            _shieldedMask = shieldedMask;
            _g = g;
            _phase = phase;
        }

        public bool Equals(StateKey other)
        {
            return _trailId == other._trailId
                && _foodMask == other._foodMask
                && _shieldedMask == other._shieldedMask
                && _g == other._g
                && _phase == other._phase;
        }

        public override bool Equals(object obj) => obj is StateKey other && Equals(other);

        public override int GetHashCode()
        {
            unchecked
            {
                int h = (int)2166136261;
                h = (h ^ _trailId) * 16777619;
                h = (h ^ _foodMask) * 16777619;
                h = (h ^ (int)_shieldedMask) * 16777619;
                h = (h ^ (int)(_shieldedMask >> 32)) * 16777619;
                h = (h ^ _g) * 16777619;
                h = (h ^ _phase) * 16777619;
                return h;
            }
        }
    }

    private GridModel _grid = new(Cell.Zero, 1, 1);
    private Cell _spawn = Cell.Zero;
    private Cell _goal = Cell.Zero;
    private Dictionary<Cell, int> _coverStep = new();
    private readonly List<Cell> _coverCells = new();
    private readonly Dictionary<Cell, int> _coverIndex = new();
    private readonly List<Cell> _foodCells = new();
    private readonly Dictionary<Cell, int> _foodIndex = new();
    private int _initialMaxLen = 3;
    private int _foodLenGain = 2;
    private int _interval = 6;
    private int _gMax;
    private bool _enableShield = true;
    private int _maxCutCells = -1;
    private Dictionary<Cell, int> _staticDistToGoal;

    private readonly List<Cell> _tnCell = new();
    private readonly List<int> _tnParent = new();
    private readonly List<int> _tnDepth = new();
    private readonly Dictionary<long, int> _tnMap = new();

    private readonly Dictionary<(int G, ulong Shielded), Connectivity> _connCache = new();

    /// <summary>
    /// 要求胜利时必须已吃指定食物（按 InitialFoodList / LevelSpec.Foods 下标）；-1 = 不要求。
    /// 用于设计公平门的“诱饵必败”证明：只接受吃完诱饵后仍能到终点的路线。
    /// </summary>
    public int RequiredFoodIndex { get; set; } = -1;

    /// <summary>求解入口。status: SOLVABLE / UNSOLVABLE / UNKNOWN。</summary>
    public Godot.Collections.Dictionary Solve(RuleState state, int budget)
    {
        Setup(state);
        if (RequiredFoodIndex >= _foodCells.Count)
        {
            return Result("UNKNOWN", 0, "必需食物下标超出范围");
        }
        if (_foodCells.Count > 31)
        {
            return Result("UNKNOWN", 0, "食物超过 31 个，当前位图模型不支持");
        }
        if (_coverCells.Count > 63)
        {
            return Result("UNKNOWN", 0, "机关覆盖格超过 63，当前位图模型不支持");
        }
        if (!NecessaryPass())
        {
            return Result("UNSOLVABLE", 0, "静态闭包失败");
        }

        int root = InitTrail(_spawn);
        var start = new SearchState { TrailId = root, MaxLen = _initialMaxLen };

        // 开局死局检查（与游戏 _ready 末尾一致）
        if (!_spawn.Equals(_goal) && !AliveAfterMove(root, 0, _initialMaxLen, 0, 0UL))
        {
            return Result("UNSOLVABLE", 0, "开局死局");
        }

        var queue = new List<SearchState> { start };
        var visited = new Dictionary<StateKey, int> { [Key(start)] = 0 };
        int qi = 0;
        int expansions = 0;

        while (qi < queue.Count)
        {
            if (queue.Count > budget)
            {
                return Result("UNKNOWN", queue.Count, "超出节点预算");
            }
            if ((++expansions & 0x3FF) == 0 && GenerationTrace.Expired)
            {
                return Result("UNKNOWN", queue.Count, "超出单次尝试时间片");
            }

            SearchState s = queue[qi];
            int sIdx = qi;
            qi++;

            Cell headCell = _tnCell[s.TrailId];
            if (headCell.Equals(_goal))
            {
                if (RequiredFoodIndex < 0 || (s.FoodMask & (1 << RequiredFoodIndex)) != 0)
                {
                    return MakeResult(queue, sIdx);
                }
                // 到达终点但还没吃必需食物：游戏已结束，不再展开，继续搜索其它状态。
                continue;
            }

            for (int di = 0; di < Directions.Length; di++)
            {
                Cell d = Directions[di];
                Cell n = new(headCell.X + d.X, headCell.Y + d.Y);
                if (!_grid.InBounds(n))
                {
                    continue;
                }

                int body = FindInTrail(s.TrailId, n);
                int nt;
                int foodMask = s.FoodMask;
                int ml = s.MaxLen;

                if (body >= 0)
                {
                    // 踏入自身身体 -> 截断（审计模式可限制单次截断格数）
                    if (_maxCutCells >= 0 && _tnDepth[s.TrailId] - _tnDepth[body] > _maxCutCells)
                    {
                        continue;
                    }
                    nt = body;
                }
                else
                {
                    if (Blocked(n, s.G, s.ShieldedMask))
                    {
                        continue;
                    }
                    if (_tnDepth[s.TrailId] >= s.MaxLen)
                    {
                        continue;
                    }
                    nt = Push(s.TrailId, n);
                    if (_foodIndex.TryGetValue(n, out int fi))
                    {
                        int bit = 1 << fi;
                        if ((foodMask & bit) == 0)
                        {
                            foodMask |= bit;
                            ml += _foodLenGain;
                        }
                    }
                }

                int phase = (s.Phase + 1) % _interval;
                int ng = s.G;
                ulong nShield = s.ShieldedMask;
                if (phase == 0)
                {
                    ng = Math.Min(ng + 1, _gMax);
                    nShield = 0UL;
                    if (_enableShield)
                    {
                        int cur = nt;
                        while (cur >= 0)
                        {
                            Cell c = _tnCell[cur];
                            if (_coverIndex.TryGetValue(c, out int ci) && _coverStep[c] <= ng)
                            {
                                nShield |= 1UL << ci;
                            }
                            cur = _tnParent[cur];
                        }
                    }
                }

                Cell nHead = _tnCell[nt];
                bool isWin = nHead.Equals(_goal);
                if (!isWin && !AliveAfterMove(nt, foodMask, ml, ng, nShield))
                {
                    continue;
                }

                var ns = new SearchState
                {
                    TrailId = nt,
                    FoodMask = foodMask,
                    ShieldedMask = nShield,
                    G = ng,
                    Phase = phase,
                    MaxLen = ml,
                    Parent = sIdx,
                    DirIndex = di,
                };
                StateKey key = Key(ns);
                if (!visited.ContainsKey(key))
                {
                    visited[key] = queue.Count;
                    queue.Add(ns);
                }
            }
        }

        return Result("UNSOLVABLE", queue.Count, "状态耗尽");
    }

    /// <summary>
    /// v6.1 存在性门：只判定是否存在 ≤ Tmax 步的解。
    /// 最佳优先（f = g + 静态最短路）早停；不保存路线父指针、不重建路线；
    /// 预算耗尽返回 unknown（生成时按拒绝处理）。
    /// 状态转移复用与 A* / 精确 BFS 相同的 TryAdvance / AliveAfterMove，保证规则口径一致。
    /// </summary>
    public ExistenceResult SolveExistence(RuleState state, ExistenceOptions options)
    {
        options ??= new ExistenceOptions();
        ulong t0 = Time.GetTicksMsec();
        var result = new ExistenceResult();
        int tmax = options.Tmax;
        int budget = Math.Max(1, options.NodeBudget);

        if (state == null)
        {
            result.Reason = "缺少规则状态";
            return FinishExistence(result, t0);
        }

        Setup(state);
        _enableShield = state.EnableShield && options.EnableShield;
        _maxCutCells = -1;

        if (tmax < 0)
        {
            result.Reason = "Tmax 非法";
            return FinishExistence(result, t0);
        }
        if (_foodCells.Count > 31)
        {
            result.Reason = "食物超过 31 个，当前位图模型不支持";
            return FinishExistence(result, t0);
        }
        if (_coverCells.Count > 63)
        {
            result.Reason = "机关覆盖格超过 63，当前位图模型不支持";
            return FinishExistence(result, t0);
        }
        if (_spawn.Equals(_goal))
        {
            result.Status = ExistenceResult.Solvable;
            result.Steps = 0;
            result.States = 1;
            result.Reason = "起点即终点";
            return FinishExistence(result, t0);
        }
        if (tmax == 0)
        {
            result.Status = ExistenceResult.Unsolvable;
            result.States = 1;
            result.Reason = "Tmax 为 0，无法到达终点";
            return FinishExistence(result, t0);
        }
        if (!NecessaryPass(tmax))
        {
            result.Status = ExistenceResult.Unsolvable;
            result.Reason = "静态闭包失败";
            return FinishExistence(result, t0);
        }

        int root = InitTrail(_spawn);
        if (!AliveAfterMove(root, 0, _initialMaxLen, 0, 0UL))
        {
            result.Status = ExistenceResult.Unsolvable;
            result.States = 1;
            result.Reason = "开局死局";
            return FinishExistence(result, t0);
        }

        var start = new SearchState { TrailId = root, MaxLen = _initialMaxLen };
        var states = new List<SearchState> { start };
        var costs = new List<int> { 0 };
        var keys = new List<StateKey> { Key(start) };
        var closed = new List<bool> { false };
        var bestCost = new Dictionary<StateKey, int> { [Key(start)] = 0 };
        var queue = new PriorityQueue<int, (int F, int Seq)>();
        int seq = 0;
        int startH = Heuristic(_spawn);
        if (startH > tmax)
        {
            result.Status = ExistenceResult.Unsolvable;
            result.States = 1;
            result.Reason = "Tmax 不足";
            return FinishExistence(result, t0);
        }
        queue.Enqueue(0, (startH, seq++));
        int expanded = 0;

        while (queue.Count > 0)
        {
            if (expanded >= budget)
            {
                result.Status = ExistenceResult.Unknown;
                result.States = states.Count;
                result.Expanded = expanded;
                result.Reason = "超出节点预算";
                return FinishExistence(result, t0);
            }
            if ((++expanded & 0x3FF) == 0 && GenerationTrace.Expired)
            {
                result.Status = ExistenceResult.Unknown;
                result.States = states.Count;
                result.Expanded = expanded;
                result.Reason = "超出单次尝试时间片";
                return FinishExistence(result, t0);
            }

            int idx = queue.Dequeue();
            if (idx < 0 || idx >= states.Count || closed[idx])
            {
                continue;
            }
            SearchState s = states[idx];
            int cost = costs[idx];
            StateKey key = keys[idx];
            if (!bestCost.TryGetValue(key, out int bestKnown) || bestKnown != cost)
            {
                continue;
            }
            closed[idx] = true;

            if (_tnCell[s.TrailId].Equals(_goal))
            {
                result.Status = ExistenceResult.Solvable;
                result.Steps = cost;
                result.States = states.Count;
                result.Expanded = expanded;
                result.Reason = "存在性见证";
                return FinishExistence(result, t0);
            }

            for (int di = 0; di < Directions.Length; di++)
            {
                if (!TryAdvance(s, di, -1, out SearchState ns))
                {
                    continue;
                }
                int nCost = cost + 1;
                if (nCost > tmax)
                {
                    continue;
                }
                Cell nHead = _tnCell[ns.TrailId];
                int h = Heuristic(nHead);
                // f = 已走步数 + 静态最短路（可采纳下界）；f > Tmax 的分支不可能在限内到达。
                if (nCost + h > tmax)
                {
                    continue;
                }
                StateKey nKey = Key(ns);
                if (bestCost.TryGetValue(nKey, out int existing) && existing <= nCost)
                {
                    continue;
                }
                bestCost[nKey] = nCost;
                states.Add(ns);
                costs.Add(nCost);
                keys.Add(nKey);
                closed.Add(false);
                queue.Enqueue(states.Count - 1, (nCost + h, seq++));
            }
        }

        result.Status = ExistenceResult.Unsolvable;
        result.States = states.Count;
        result.Expanded = expanded;
        result.Reason = "Tmax 内状态耗尽";
        return FinishExistence(result, t0);
    }

    private static ExistenceResult FinishExistence(ExistenceResult result, ulong t0)
    {
        result.ElapsedMs = (long)(Time.GetTicksMsec() - t0);
        return result;
    }

    /// <summary>
    /// A* + incumbent（v6 §5.1）。h = 静态最短路（忽略身体 / 机关 / 长度），保证可采纳。
    /// 预算耗尽只返回 UNKNOWN + best_upper/lower_bound/gap；不谎报无解。
    /// </summary>
    public Godot.Collections.Dictionary SolveAStar(RuleState state, int budget, string incumbentRoute)
    {
        var options = new SearchOptions { IncumbentRoute = incumbentRoute ?? "" };
        return SolveAStarReport(state, budget, options).ToDictionary();
    }

    public Godot.Collections.Dictionary SolveAStar(RuleState state, int budget)
    {
        return SolveAStarReport(state, budget, null).ToDictionary();
    }

    public SearchReport SolveAStarReport(RuleState state, int budget, SearchOptions options)
    {
        ulong t0 = Time.GetTicksMsec();
        options ??= new SearchOptions();
        var report = new SearchReport();

        if (options.Cancelled?.Invoke() ?? false)
        {
            report.Status = "UNKNOWN";
            report.Reason = "已取消";
            return Finish(report, t0);
        }

        Setup(state);
        _enableShield = state.EnableShield && options.EnableShield;
        _maxCutCells = options.MaxCutCells;
        bool counting = options.CountGoalStates;
        int maxCost = counting ? options.MaxCost : int.MaxValue;
        report.ShieldEnabled = _enableShield;
        report.MaxCutCells = _maxCutCells;

        if (RequiredFoodIndex >= _foodCells.Count)
        {
            report.Status = "UNKNOWN";
            report.Reason = "必需食物下标超出范围";
            return Finish(report, t0);
        }
        if (_foodCells.Count > 31)
        {
            report.Status = "UNKNOWN";
            report.Reason = "食物超过 31 个，当前位图模型不支持";
            return Finish(report, t0);
        }
        if (_coverCells.Count > 63)
        {
            report.Status = "UNKNOWN";
            report.Reason = "机关覆盖格超过 63，当前位图模型不支持";
            return Finish(report, t0);
        }
        if (!NecessaryPass())
        {
            report.Status = "UNSOLVABLE";
            report.Exhaustive = true;
            report.Reason = "静态闭包失败";
            report.LowerBound = -1;
            return Finish(report, t0);
        }

        if (!counting && !string.IsNullOrEmpty(options.IncumbentRoute)
            && RouteReplay.Verify(state, options.IncumbentRoute, _enableShield, _maxCutCells,
                RequiredFoodIndex, out _))
        {
            report.BestUpper = options.IncumbentRoute.Length;
            report.Route = options.IncumbentRoute;
            report.Steps = report.BestUpper;
            report.IncumbentUsed = true;
        }

        int root = InitTrail(_spawn);
        var start = new SearchState { TrailId = root, MaxLen = _initialMaxLen };
        StateKey startKey = Key(start);

        if (!_spawn.Equals(_goal) && !AliveAfterMove(root, 0, _initialMaxLen, 0, 0UL))
        {
            report.Status = "UNSOLVABLE";
            report.Exhaustive = true;
            report.Reason = "开局死局";
            return Finish(report, t0);
        }
        if (_spawn.Equals(_goal))
        {
            report.Status = "SOLVABLE";
            report.Steps = 0;
            report.BestUpper = 0;
            report.LowerBound = 0;
            report.Gap = 0;
            report.Exhaustive = true;
            report.Reason = "起点即终点";
            return Finish(report, t0);
        }

        var states = new List<SearchState>();
        var costs = new List<int>();
        var keys = new List<StateKey>();
        var closed = new List<bool>();
        var bestCost = new Dictionary<StateKey, int>();
        var queue = new PriorityQueue<int, (int F, int H, int Seq)>();
        int seq = 0;
        int expanded = 0;

        int startH = Heuristic(_spawn);
        int startF = startH;
        bool pushStart = counting
            ? startF <= maxCost
            : report.BestUpper < 0 || startF < report.BestUpper;
        if (pushStart)
        {
            states.Add(start);
            costs.Add(0);
            keys.Add(startKey);
            closed.Add(false);
            bestCost[startKey] = 0;
            queue.Enqueue(0, (startF, startH, seq++));
        }

        while (queue.Count > 0)
        {
            if (expanded >= budget)
            {
                if (counting)
                {
                    FinishCounting(report, queue, states, costs, keys, closed, bestCost, expanded, false);
                }
                else
                {
                    CloseWithBudget(report, queue, states, costs, keys, closed, bestCost, expanded);
                }
                return Finish(report, t0);
            }
            if ((++expanded & 0x3FF) == 0)
            {
                if (options.Cancelled?.Invoke() ?? false)
                {
                    if (counting)
                    {
                        FinishCounting(report, queue, states, costs, keys, closed, bestCost, expanded, false);
                    }
                    else
                    {
                        CloseWithBudget(report, queue, states, costs, keys, closed, bestCost, expanded);
                    }
                    report.Reason = "已取消";
                    return Finish(report, t0);
                }
                if (!options.IgnoreTrace && GenerationTrace.Expired)
                {
                    if (counting)
                    {
                        FinishCounting(report, queue, states, costs, keys, closed, bestCost, expanded, false);
                        report.Reason = "超出单次尝试时间片（终点状态计数下界）";
                    }
                    else
                    {
                        CloseWithBudget(report, queue, states, costs, keys, closed, bestCost, expanded);
                        report.Reason = "超出单次尝试时间片";
                    }
                    return Finish(report, t0);
                }
            }

            int idx = queue.Dequeue();
            if (idx < 0 || idx >= states.Count || closed[idx])
            {
                continue;
            }
            SearchState s = states[idx];
            int cost = costs[idx];
            StateKey key = keys[idx];
            if (!bestCost.TryGetValue(key, out int bestKnown) || bestKnown != cost)
            {
                continue;
            }
            if (!counting && report.BestUpper >= 0 && cost >= report.BestUpper)
            {
                continue;
            }
            closed[idx] = true;

            if (_tnCell[s.TrailId].Equals(_goal)
                && (RequiredFoodIndex < 0 || (s.FoodMask & (1 << RequiredFoodIndex)) != 0))
            {
                if (counting)
                {
                    if (cost <= maxCost)
                    {
                        report.GoalCountsByCost[cost] = report.GoalCountsByCost.TryGetValue(
                            cost, out int goalCount) ? goalCount + 1 : 1;
                        if (report.BestUpper < 0 || cost < report.BestUpper)
                        {
                            report.BestUpper = cost;
                            report.Steps = cost;
                        }
                    }
                    continue;
                }
                if (report.BestUpper < 0 || cost < report.BestUpper)
                {
                    report.BestUpper = cost;
                    report.Route = BuildRouteString(states, idx);
                    report.Steps = cost;
                    report.IncumbentUsed = false;
                }
                report.Status = "SOLVABLE";
                report.LowerBound = report.BestUpper;
                report.Gap = 0;
                report.Exhaustive = false;
                report.Reason = "A* 首次弹出终点（已证最优）";
                report.States = states.Count;
                report.Expanded = expanded;
                return FinishVerified(report, state, t0);
            }

            for (int di = 0; di < Directions.Length; di++)
            {
                if (!TryAdvance(s, di, idx, out SearchState ns))
                {
                    continue;
                }
                int nCost = cost + 1;
                StateKey nKey = Key(ns);
                int h = Heuristic(_tnCell[ns.TrailId]);
                int f = nCost + h;
                if (counting)
                {
                    if (f > maxCost)
                    {
                        continue;
                    }
                }
                else if (report.BestUpper >= 0 && f >= report.BestUpper)
                {
                    continue;
                }
                if (bestCost.TryGetValue(nKey, out int existing) && existing <= nCost)
                {
                    continue;
                }
                bestCost[nKey] = nCost;
                states.Add(ns);
                costs.Add(nCost);
                keys.Add(nKey);
                closed.Add(false);
                queue.Enqueue(states.Count - 1, (f, h, seq++));
            }
        }

        if (counting)
        {
            FinishCounting(report, queue, states, costs, keys, closed, bestCost, expanded, true);
            return Finish(report, t0);
        }

        if (report.BestUpper >= 0)
        {
            report.Status = "SOLVABLE";
            report.Steps = report.BestUpper;
            report.LowerBound = report.BestUpper;
            report.Gap = 0;
            report.Exhaustive = true;
            report.Reason = "开集耗尽，incumbent 最优";
            report.States = states.Count;
            report.Expanded = expanded;
            return FinishVerified(report, state, t0);
        }

        report.Status = "UNSOLVABLE";
        report.Exhaustive = true;
        report.LowerBound = -1;
        report.Reason = "状态耗尽";
        report.States = states.Count;
        report.Expanded = expanded;
        return Finish(report, t0);
    }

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
        int expanded)
    {
        int lower = PeekOpenLowerBound(queue, states, costs, keys, closed, bestCost);
        report.LowerBound = lower;
        report.States = states.Count;
        report.Expanded = expanded;
        if (report.BestUpper >= 0)
        {
            report.Status = "SOLVABLE";
            report.Steps = report.BestUpper;
            report.Gap = lower >= 0 && lower <= report.BestUpper
                ? report.BestUpper - lower
                : 0;
            report.Reason = "超出节点预算（incumbent 保留）";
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
        _staticDistToGoal ??= BfsStatic(_goal, new HashSet<Cell>());
        return _staticDistToGoal.TryGetValue(cell, out int dist) ? dist : 1 << 20;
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

    /// <summary>A* 展开一步；审计开关与 BFS 保持同一规则口径。</summary>
    private bool TryAdvance(SearchState s, int di, int parentIdx, out SearchState ns)
    {
        ns = null;
        Cell headCell = _tnCell[s.TrailId];
        Cell d = Directions[di];
        Cell n = new(headCell.X + d.X, headCell.Y + d.Y);
        if (!_grid.InBounds(n))
        {
            return false;
        }

        int body = FindInTrail(s.TrailId, n);
        int nt;
        int foodMask = s.FoodMask;
        int ml = s.MaxLen;

        if (body >= 0)
        {
            if (_maxCutCells >= 0)
            {
                int cut = _tnDepth[s.TrailId] - _tnDepth[body];
                if (cut > _maxCutCells)
                {
                    return false;
                }
            }
            nt = body;
        }
        else
        {
            if (Blocked(n, s.G, s.ShieldedMask))
            {
                return false;
            }
            if (_tnDepth[s.TrailId] >= s.MaxLen)
            {
                return false;
            }
            nt = Push(s.TrailId, n);
            if (_foodIndex.TryGetValue(n, out int fi))
            {
                int bit = 1 << fi;
                if ((foodMask & bit) == 0)
                {
                    foodMask |= bit;
                    ml += _foodLenGain;
                }
            }
        }

        int phase = (s.Phase + 1) % _interval;
        int ng = s.G;
        ulong nShield = s.ShieldedMask;
        if (phase == 0)
        {
            ng = Math.Min(ng + 1, _gMax);
            nShield = 0UL;
            if (_enableShield)
            {
                int cur = nt;
                while (cur >= 0)
                {
                    Cell c = _tnCell[cur];
                    if (_coverIndex.TryGetValue(c, out int ci) && _coverStep[c] <= ng)
                    {
                        nShield |= 1UL << ci;
                    }
                    cur = _tnParent[cur];
                }
            }
        }

        Cell nHead = _tnCell[nt];
        bool isWin = nHead.Equals(_goal);
        if (!isWin && !AliveAfterMove(nt, foodMask, ml, ng, nShield))
        {
            return false;
        }

        ns = new SearchState
        {
            TrailId = nt,
            FoodMask = foodMask,
            ShieldedMask = nShield,
            G = ng,
            Phase = phase,
            MaxLen = ml,
            Parent = parentIdx,
            DirIndex = di,
        };
        return true;
    }

    // ── 初始化 ────────────────────────────────────────────────
    private void Setup(RuleState state)
    {
        _grid = state.Grid;
        _spawn = state.Spawn;
        _goal = state.Goal;
        _coverStep = new Dictionary<Cell, int>(state.CoverSteps);
        _initialMaxLen = state.InitialMaxLen;
        _foodLenGain = state.FoodLenGain;
        _interval = state.GrowthInterval;
        _gMax = state.GMax;
        _enableShield = state.EnableShield;
        _maxCutCells = -1;
        _staticDistToGoal = null;

        _coverCells.Clear();
        _coverIndex.Clear();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (_grid.Obstacles.Contains(kv.Key))
            {
                continue; // 障碍格永远不可走，不需要进 shielded 位图
            }
            _coverIndex[kv.Key] = _coverCells.Count;
            _coverCells.Add(kv.Key);
        }

        _foodCells.Clear();
        _foodIndex.Clear();
        foreach (Cell f in state.InitialFoodList)
        {
            _foodIndex[f] = _foodCells.Count;
            _foodCells.Add(f);
        }

        _connCache.Clear();
    }

    // ── 轨迹持久化栈 ──────────────────────────────────────────
    private int InitTrail(Cell root)
    {
        _tnCell.Clear();
        _tnParent.Clear();
        _tnDepth.Clear();
        _tnMap.Clear();
        _tnCell.Add(root);
        _tnParent.Add(-1);
        _tnDepth.Add(1);
        return 0;
    }

    private int Push(int parentId, Cell c)
    {
        long key = (long)parentId * 65536 + CellIndex(c);
        if (_tnMap.TryGetValue(key, out int existing))
        {
            return existing;
        }
        int id = _tnCell.Count;
        _tnCell.Add(c);
        _tnParent.Add(parentId);
        _tnDepth.Add(_tnDepth[parentId] + 1);
        _tnMap[key] = id;
        return id;
    }

    private int FindInTrail(int id, Cell c)
    {
        int cur = id;
        while (cur >= 0)
        {
            if (_tnCell[cur].Equals(c))
            {
                return cur;
            }
            cur = _tnParent[cur];
        }
        return -1;
    }

    private int CellIndex(Cell c)
    {
        return (c.Y - _grid.Origin.Y) * _grid.Width + (c.X - _grid.Origin.X);
    }

    // ── 可走性 / 死局 ────────────────────────────────────────
    private bool Blocked(Cell c, int g, ulong shieldedMask)
    {
        if (!_grid.InBounds(c))
        {
            return true;
        }
        if (!_grid.IsFloor(c))
        {
            return true;
        }
        if (_grid.Obstacles.Contains(c))
        {
            return true;
        }
        if (c.Equals(_spawn) || c.Equals(_goal))
        {
            return false;
        }
        int cs = _coverStep.TryGetValue(c, out int v) ? v : INF;
        if (cs > g)
        {
            return false;
        }
        if (_coverIndex.TryGetValue(c, out int idx) && (shieldedMask & (1UL << idx)) != 0)
        {
            return false;
        }
        return true;
    }

    /// <summary>与 RuleState.CheckDeadlock 同口径，但用搜索态自己的障碍集。</summary>
    private bool AliveAfterMove(int trailId, int foodMask, int ml, int g, ulong shieldedMask)
    {
        Connectivity conn = EnsureConnectivity(g, shieldedMask);
        Cell h = _tnCell[trailId];
        // 与 RuleState.CheckDeadlock 对齐：头部自身可能被机关占用（shield_off 审计），
        // 但只要存在一个可走邻格能到终点，仍不算死局。
        if (!conn.ReachGoal.Contains(h) && !HasReachableNeighbor(h, conn.ReachGoal))
        {
            return false;
        }
        if (_tnDepth[trailId] < ml)
        {
            return true;
        }
        int limit = ml - 1;
        if (conn.DistS.TryGetValue(_goal, out int goalDist) && goalDist <= limit)
        {
            return true;
        }
        for (int i = 0; i < _foodCells.Count; i++)
        {
            if ((foodMask & (1 << i)) != 0)
            {
                continue;
            }
            if (conn.DistS.TryGetValue(_foodCells[i], out int foodDist) && foodDist <= limit)
            {
                return true;
            }
        }
        return false;
    }

    private bool HasReachableNeighbor(Cell cell, HashSet<Cell> reachGoal)
    {
        foreach (Cell n in GridModel.Neighbors(cell))
        {
            if (reachGoal.Contains(n))
            {
                return true;
            }
        }
        return false;
    }

    /// <summary>缓存每个 (g, shieldedMask) 的：能到 E 的格集合、从 S 出发的距离。</summary>
    private Connectivity EnsureConnectivity(int g, ulong shieldedMask)
    {
        var key = (g, shieldedMask);
        if (_connCache.TryGetValue(key, out Connectivity cached))
        {
            return cached;
        }
        var rec = new Connectivity
        {
            ReachGoal = BfsRegion(_goal, g, shieldedMask),
            DistS = BfsDist(_spawn, g, shieldedMask),
        };
        _connCache[key] = rec;
        return rec;
    }

    private HashSet<Cell> BfsRegion(Cell from, int g, ulong shieldedMask)
    {
        var seen = new HashSet<Cell> { from };
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (seen.Contains(n) || Blocked(n, g, shieldedMask))
                {
                    continue;
                }
                seen.Add(n);
                queue.Enqueue(n);
            }
        }
        return seen;
    }

    private Dictionary<Cell, int> BfsDist(Cell from, int g, ulong shieldedMask)
    {
        var dist = new Dictionary<Cell, int> { [from] = 0 };
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (dist.ContainsKey(n) || Blocked(n, g, shieldedMask))
                {
                    continue;
                }
                dist[n] = dist[cur] + 1;
                queue.Enqueue(n);
            }
        }
        return dist;
    }

    // ── 静态必要条件 ──────────────────────────────────────────
    /// <summary>
    /// 最宽松障碍集（只算 cover_step=0 的初始机关格）都吃不到 E -> 必然无解。
    /// tmax 额外约束最短步数（存在性门使用；默认不限）。
    /// </summary>
    private bool NecessaryPass(int tmax = int.MaxValue)
    {
        var blocked = new HashSet<Cell>();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (kv.Value <= 0)
            {
                blocked.Add(kv.Key);
            }
        }
        Dictionary<Cell, int> dist = BfsStatic(_spawn, blocked);
        int l = _initialMaxLen;
        var remaining = new List<Cell>(_foodCells);
        bool changed = true;
        while (changed)
        {
            changed = false;
            for (int i = remaining.Count - 1; i >= 0; i--)
            {
                Cell f = remaining[i];
                if (dist.TryGetValue(f, out int fd) && fd <= l - 1)
                {
                    remaining.RemoveAt(i);
                    l += _foodLenGain;
                    changed = true;
                }
            }
        }
        return dist.TryGetValue(_goal, out int goalDist) && goalDist <= Math.Min(l - 1, tmax);
    }

    private Dictionary<Cell, int> BfsStatic(Cell from, HashSet<Cell> extra)
    {
        var dist = new Dictionary<Cell, int> { [from] = 0 };
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (dist.ContainsKey(n) || StaticBlocked(n, extra))
                {
                    continue;
                }
                dist[n] = dist[cur] + 1;
                queue.Enqueue(n);
            }
        }
        return dist;
    }

    private bool StaticBlocked(Cell c, HashSet<Cell> extra)
    {
        if (!_grid.InBounds(c))
        {
            return true;
        }
        if (!_grid.IsFloor(c))
        {
            return true;
        }
        if (_grid.Obstacles.Contains(c))
        {
            return true;
        }
        if (c.Equals(_spawn) || c.Equals(_goal))
        {
            return false;
        }
        return extra.Contains(c);
    }

    // ── 结果 ──────────────────────────────────────────────────
    private StateKey Key(SearchState s)
    {
        return new StateKey(s.TrailId, s.FoodMask, s.ShieldedMask, s.G, s.Phase);
    }

    private Godot.Collections.Dictionary MakeResult(List<SearchState> queue, int idx)
    {
        var dirs = new List<int>();
        int cur = idx;
        while (cur >= 0)
        {
            SearchState s = queue[cur];
            if (s.Parent >= 0)
            {
                dirs.Add(s.DirIndex);
            }
            cur = s.Parent;
        }
        dirs.Reverse();
        var route = new StringBuilder();
        foreach (int di in dirs)
        {
            route.Append(DirChars[di]);
        }
        SearchState last = queue[idx];
        return new Godot.Collections.Dictionary
        {
            { "status", "SOLVABLE" },
            { "steps", dirs.Count },
            { "route", route.ToString() },
            { "states", queue.Count },
            { "max_len", last.MaxLen },
        };
    }

    private static Godot.Collections.Dictionary Result(string status, int states, string reason)
    {
        return new Godot.Collections.Dictionary
        {
            { "status", status },
            { "states", states },
            { "reason", reason },
        };
    }
}
