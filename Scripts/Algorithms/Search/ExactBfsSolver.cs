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
/// 状态转移/死局/可走性统一委托 RuleKernel（与 RuleState 共用同一权威定义）；
/// 本类只负责搜索表示、预算、降级与缓存（StateKey / 连通性缓存共用 MechanismState）。
/// 分文件：本文件 = 公共 API；.Bfs = 统一状态转移与结果；.AStar = A* 收尾/启发式；.StateCache = 共享状态与缓存。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{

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
        if (_wiltingCells.Count > 63)
        {
            return Result("UNKNOWN", 0, "有效凋谢花丛超过 63 个，当前位图模型不支持");
        }
        if (_triggeredSpecs.Count > 31)
        {
            return Result("UNKNOWN", 0, "触发绽放花超过 31 组，当前求解位图模型不支持");
        }
        if (_triggeredCells.Count > 63)
        {
            return Result("UNKNOWN", 0, "触发绽放花覆盖格超过 63，当前求解位图模型不支持");
        }
        if (_keySpecs.Count > 63 || _doors.Count > 63)
        {
            return Result("UNKNOWN", 0, "钥匙或门超过 63 个，当前求解位图模型不支持");
        }
        if (!NecessaryPass())
        {
            return Result("UNSOLVABLE", 0, "静态闭包失败");
        }

        int root = InitTrail(_spawn);
        var start = new SearchState
        {
            TrailId = root,
            MaxLen = _initialMaxLen,
            ShieldedMask = _initialShieldMask,
            Mechanism = new MechanismState(0, ShieldVersionOf(_initialShieldMask, 0UL, _initialLockedDoorsMask)),
        };

        // 开局死局检查（与游戏 _ready 末尾一致）
        if (!_spawn.Equals(_goal) && !AliveAfterMove(root, 0, _initialMaxLen, 0, _initialShieldMask))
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
                // 与 A* / 存在性共用同一状态转移（TryAdvance）；Solve 不再内联第二份规则。
                if (!TryAdvance(s, di, sIdx, out SearchState ns))
                {
                    continue;
                }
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
        if (_wiltingCells.Count > 63)
        {
            result.Reason = "有效凋谢花丛超过 63 个，当前位图模型不支持";
            return FinishExistence(result, t0);
        }
        if (_triggeredSpecs.Count > 31)
        {
            result.Reason = "触发绽放花超过 31 组，当前求解位图模型不支持";
            return FinishExistence(result, t0);
        }
        if (_triggeredCells.Count > 63)
        {
            result.Reason = "触发绽放花覆盖格超过 63，当前求解位图模型不支持";
            return FinishExistence(result, t0);
        }
        if (_keySpecs.Count > 63 || _doors.Count > 63)
        {
            result.Reason = "钥匙或门超过 63 个，当前求解位图模型不支持";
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
        if (!AliveAfterMove(root, 0, _initialMaxLen, 0, _initialShieldMask))
        {
            result.Status = ExistenceResult.Unsolvable;
            result.States = 1;
            result.Reason = "开局死局";
            return FinishExistence(result, t0);
        }

        var start = new SearchState
        {
            TrailId = root,
            MaxLen = _initialMaxLen,
            ShieldedMask = _initialShieldMask,
            Mechanism = new MechanismState(0, ShieldVersionOf(_initialShieldMask, 0UL, _initialLockedDoorsMask)),
        };
        var states = new List<SearchState> { start };
        var costs = new List<int> { 0 };
        var keys = new List<StateKey> { Key(start) };
        var closed = new List<bool> { false };
        var bestCost = new Dictionary<StateKey, int> { [Key(start)] = 0 };
        var queue = new PriorityQueue<int, (int F, int Seq)>();
        int seq = 0;
        int startH = HeuristicState(start);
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
                int h = HeuristicState(ns);
                // f = 已走步数 + 可采纳下界；f > Tmax 的分支不可能在限内到达。
                if (h >= RuleKernel.INF || nCost + h > tmax)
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
        _noCutMode = _maxCutCells == 0;
        bool counting = options.CountGoalStates;
        int maxCost = counting ? options.MaxCost : int.MaxValue;
        int wDen = Math.Max(1, options.HeuristicWeightDen);
        int wNum = Math.Max(wDen, options.HeuristicWeightNum);
        bool weighted = !counting && wNum > wDen;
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
        if (_wiltingCells.Count > 63)
        {
            report.Status = "UNKNOWN";
            report.Reason = "有效凋谢花丛超过 63 个，当前位图模型不支持";
            return Finish(report, t0);
        }
        if (_triggeredSpecs.Count > 31)
        {
            report.Status = "UNKNOWN";
            report.Reason = "触发绽放花超过 31 组，当前求解位图模型不支持";
            return Finish(report, t0);
        }
        if (_triggeredCells.Count > 63)
        {
            report.Status = "UNKNOWN";
            report.Reason = "触发绽放花覆盖格超过 63，当前求解位图模型不支持";
            return Finish(report, t0);
        }
        if (_keySpecs.Count > 63 || _doors.Count > 63)
        {
            report.Status = "UNKNOWN";
            report.Reason = "钥匙或门超过 63 个，当前求解位图模型不支持";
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
        if (_noCutMode && !_spawn.Equals(_goal) && !NecessaryPassNoCut())
        {
            report.Status = "UNSOLVABLE";
            report.Exhaustive = true;
            report.Reason = "禁截断割点死胡同闭包失败";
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
        var start = new SearchState
        {
            TrailId = root,
            MaxLen = _initialMaxLen,
            ShieldedMask = _initialShieldMask,
            Mechanism = new MechanismState(0, ShieldVersionOf(_initialShieldMask, 0UL, _initialLockedDoorsMask)),
        };
        StateKey startKey = Key(start);

        if (!_spawn.Equals(_goal) && !AliveAfterMove(root, 0, _initialMaxLen, 0, _initialShieldMask))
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

        int startH = HeuristicState(start);
        int startExactF = startH >= RuleKernel.INF ? RuleKernel.INF : startH;
        int startQueueF = startH >= RuleKernel.INF ? RuleKernel.INF : (weighted ? wNum * startH : startH);
        bool pushStart = startH < RuleKernel.INF && (counting
            ? startExactF <= maxCost
            : report.BestUpper < 0 || startExactF < report.BestUpper);
        if (pushStart)
        {
            states.Add(start);
            costs.Add(0);
            keys.Add(startKey);
            closed.Add(false);
            bestCost[startKey] = 0;
            queue.Enqueue(0, (startQueueF, startH, seq++));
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
                    CloseWithBudget(report, queue, states, costs, keys, closed, bestCost, expanded, weighted);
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
                        CloseWithBudget(report, queue, states, costs, keys, closed, bestCost, expanded, weighted);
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
                        CloseWithBudget(report, queue, states, costs, keys, closed, bestCost, expanded, weighted);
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
                if (weighted)
                {
                    report.LowerBound = -1;
                    report.Gap = -1;
                    report.Exhaustive = false;
                    report.Reason = "Weighted A* 首次弹出终点（可行上界）";
                }
                else
                {
                    report.LowerBound = report.BestUpper;
                    report.Gap = 0;
                    report.Exhaustive = false;
                    report.Reason = "A* 首次弹出终点（已证最优）";
                }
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
                int h = HeuristicState(ns);
                if (h >= RuleKernel.INF)
                {
                    continue;
                }
                int exactF = nCost + h;
                if (counting)
                {
                    if (exactF > maxCost)
                    {
                        continue;
                    }
                }
                else if (report.BestUpper >= 0 && exactF >= report.BestUpper)
                {
                    continue;
                }
                if (bestCost.TryGetValue(nKey, out int existing) && existing <= nCost)
                {
                    continue;
                }
                int queueF = weighted ? wDen * nCost + wNum * h : exactF;
                bestCost[nKey] = nCost;
                states.Add(ns);
                costs.Add(nCost);
                keys.Add(nKey);
                closed.Add(false);
                queue.Enqueue(states.Count - 1, (queueF, h, seq++));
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

    // ══════════════════════════════════════════════════════════════════
    // 重构说明（2026-12-22 · 消除 RuleState 与 ExactBfsSolver 的基础规则重复）
    //
    // 旧实现（已由共享内核 RuleKernel 取代，以下为口径存档，不再保留可执行副本）：
    //   • Solve() 的 BFS 主循环内联了一整段与 TryAdvance 相同的状态转移：
    //     边界/身体/Blocked/身长上限 → 截断或 Push → 吃食 bit 与 ml += _foodLenGain →
    //     phase = (s.Phase + 1) % _interval，phase==0 时 ng = Math.Min(ng + 1, _gMax)、
    //     重扫轨迹树重建 shielded 位图 → 到达终点或 !AliveAfterMove 剪枝 → 构造 SearchState。
    //     现已删除该内联副本，Solve 直接调用 TryAdvance(s, di, sIdx, out ns)。
    //   • 私有 Blocked：内联 InBounds / IsFloor / Obstacles / S,E 豁免 / coverStep ≤ g /
    //     cover 位图 shielded 判定；现调用 RuleKernel.IsBlocked + ShieldMaskLookup。
    //   • 私有 AliveAfterMove：用 conn.ReachGoal / HasReachableNeighbor 判通路，
    //     再用 conn.DistS 判 E / 未吃食物距离 ≤ ml - 1；现构造事实后调用
    //     RuleKernel.EvaluateDeadlock（与 RuleState.CheckDeadlock 同一决策函数）。
    //   • 私有 BfsRegion / BfsDist / BfsStatic / StaticBlocked：各写一份 BFS 与静态阻挡；
    //     现分别调用 RuleKernel.BfsRegion / BfsDistances / BfsStaticDistances /
    //     IsStaticallyBlocked（与 RuleState 的 HasPath/BfsDistances 同一可走口径）。
    //   • 缓存键与 StateKey 原先各自保存 (G, ShieldedMask) / (int G, int ShieldVersion)；
    //     现统一为 MechanismState（Growth + ShieldVersion；求解器按 shield 位图 intern 版本号）。
    //
    // 为什么取代：RuleState 是规则权威，求解器只应负责搜索与缓存。旧实现在本类复制了
    // 移动/截断/吃食/生长/护盾/死局/连通性的全部规则，并且与 RuleState 各有一份
    // “头部被机关占用时是否仍算活”“shield 重算”的细节，任何规则调整都要双改且容易漂移；
    // 收口到 RuleKernel 后，BFS / A* / 存在性共用同一状态转移 TryAdvance 与同一规则函数，
    // 返回字段、路线、步数、预算与降级语义保持不变。
    // ══════════════════════════════════════════════════════════════════
}
