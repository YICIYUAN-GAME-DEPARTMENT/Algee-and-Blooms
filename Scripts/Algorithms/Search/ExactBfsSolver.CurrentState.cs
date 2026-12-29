using System;
using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// ExactBfsSolver 的残局（当前运行态）A* 求解扩展。
/// 直接从玩家当前的身体轨迹、剩余食物、凋谢 B、触发 A1、已拿钥匙/锁门、护盾格、生长次数 g 与相位出发求解；
/// 不修改传入的 RuleState。返回字段与 SolveAStar 完全一致。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{
    /// <summary>从当前运行态求剩余最优解（GDScript 调用入口）。</summary>
    public Godot.Collections.Dictionary SolveAStarFromCurrent(RuleState state, int maxStates)
    {
        return SolveAStarFromCurrentReport(state, maxStates).ToDictionary();
    }

    public SearchReport SolveAStarFromCurrentReport(RuleState state, int budget)
    {
        ulong t0 = Time.GetTicksMsec();
        var report = new SearchReport();
        if (state == null)
        {
            report.Status = "UNKNOWN";
            report.Reason = "缺少规则状态";
            return Finish(report, t0);
        }

        Setup(state);
        _enableShield = state.EnableShield;
        _maxCutCells = -1;
        _noCutMode = false;
        _noCutCoreCells = null;
        RequiredFoodIndex = -1;
        report.ShieldEnabled = _enableShield;
        report.MaxCutCells = _maxCutCells;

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
            report.Reason = "钥匙或门超过 63 个，当前位图模型不支持";
            return Finish(report, t0);
        }

        if (state.Head.Equals(_goal))
        {
            report.Status = "SOLVABLE";
            report.Steps = 0;
            report.BestUpper = 0;
            report.LowerBound = 0;
            report.Gap = 0;
            report.Route = "";
            report.Exhaustive = true;
            report.Reason = "当前已在终点";
            return Finish(report, t0);
        }

        // 构建当前轨迹持久化栈
        int tid;
        if (state.Trail.Count == 0)
        {
            tid = InitTrail(_spawn);
        }
        else
        {
            tid = InitTrail(state.Trail[0]);
            for (int i = 1; i < state.Trail.Count; i++)
            {
                tid = Push(tid, state.Trail[i]);
            }
        }

        // 还原全部运行态位图
        int foodMask = 0;
        for (int i = 0; i < _foodCells.Count; i++)
        {
            if (state.HasEatenInitialFood(i))
            {
                foodMask |= 1 << i;
            }
        }

        ulong wiltedMask = 0UL;
        for (int i = 0; i < _wiltingCells.Count; i++)
        {
            if (state.WiltedCellsSet.Contains(_wiltingCells[i]))
            {
                wiltedMask |= 1UL << i;
            }
        }

        int triggeredMask = 0;
        foreach (int idx in state.TriggeredIndices)
        {
            if (idx >= 0 && idx < 31)
            {
                triggeredMask |= 1 << idx;
            }
        }

        ulong triggeredCellsMask = 0UL;
        foreach (Cell tc in state.TriggeredMechCells)
        {
            if (_triggeredCellIndex.TryGetValue(tc, out int tci) && tci < 63)
            {
                triggeredCellsMask |= 1UL << tci;
            }
        }

        ulong keyMask = 0UL;
        for (int i = 0; i < _keySpecs.Count; i++)
        {
            if (!state.RemainingKeys.ContainsKey(_keySpecs[i].Cell))
            {
                keyMask |= 1UL << i;
            }
        }

        ulong shieldedMask = 0UL;
        foreach (Cell sc in state.Shielded)
        {
            if (_coverIndex.TryGetValue(sc, out int ci) && ci < 63)
            {
                shieldedMask |= 1UL << ci;
            }
        }

        ulong lockedDoorsMask = ComputeLockedDoorsMask(keyMask);
        int g = state.CurrentGrowth;
        int ml = state.CurrentMaxLen;
        int phase = _interval > 0 ? (state.CurrentSteps % _interval) : 0;

        if (!AliveAfterMove(tid, foodMask, ml, g, shieldedMask, triggeredCellsMask, keyMask))
        {
            report.Status = "UNSOLVABLE";
            report.Exhaustive = true;
            report.LowerBound = -1;
            report.States = 1;
            report.Reason = "当前状态死局";
            return Finish(report, t0);
        }

        var start = new SearchState
        {
            TrailId = tid,
            FoodMask = foodMask,
            WiltedMask = wiltedMask,
            TriggeredMask = triggeredMask,
            KeyMask = keyMask,
            ShieldedMask = shieldedMask,
            TriggeredCellsMask = triggeredCellsMask,
            Mechanism = new MechanismState(g, ShieldVersionOf(shieldedMask, triggeredCellsMask, lockedDoorsMask)),
            Phase = phase,
            MaxLen = ml,
            Parent = -1,
            DirIndex = 0,
        };

        var states = new List<SearchState>();
        var costs = new List<int>();
        var keys = new List<StateKey>();
        var closed = new List<bool>();
        var bestCost = new Dictionary<StateKey, int>();
        var queue = new PriorityQueue<int, (int F, int H, int Seq)>();
        int seq = 0;
        int expanded = 0;

        StateKey startKey = Key(start);
        int startH = HeuristicState(start);
        if (startH >= RuleKernel.INF)
        {
            report.Status = "UNSOLVABLE";
            report.Exhaustive = true;
            report.LowerBound = -1;
            report.States = 1;
            report.Reason = "当前状态无法到达终点";
            return Finish(report, t0);
        }

        states.Add(start);
        costs.Add(0);
        keys.Add(startKey);
        closed.Add(false);
        bestCost[startKey] = 0;
        queue.Enqueue(0, (startH, startH, seq++));

        int safeBudget = Math.Max(1, budget);
        while (queue.Count > 0)
        {
            if (expanded >= safeBudget)
            {
                CloseWithBudget(report, queue, states, costs, keys, closed, bestCost, expanded);
                return Finish(report, t0);
            }
            expanded++;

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
                string route = BuildRouteString(states, idx);
                report.BestUpper = cost;
                report.Route = route;
                report.Steps = cost;
                report.LowerBound = cost;
                report.Gap = 0;
                report.Exhaustive = false;
                report.States = states.Count;
                report.Expanded = expanded;
                if (!VerifyRouteFromCurrent(state, route, out string err))
                {
                    report.Status = "MODEL_ERROR";
                    report.Reason = $"残局路线重放失败：{err}";
                }
                else
                {
                    report.Status = "SOLVABLE";
                    report.Reason = "残局 A* 首次弹出终点（已证最优）";
                }
                return Finish(report, t0);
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
                if (bestCost.TryGetValue(nKey, out int existing) && existing <= nCost)
                {
                    continue;
                }
                bestCost[nKey] = nCost;
                states.Add(ns);
                costs.Add(nCost);
                keys.Add(nKey);
                closed.Add(false);
                queue.Enqueue(states.Count - 1, (nCost + h, h, seq++));
            }
        }

        report.Status = "UNSOLVABLE";
        report.Exhaustive = true;
        report.LowerBound = -1;
        report.States = states.Count;
        report.Expanded = expanded;
        report.Reason = "当前状态耗尽无解";
        return Finish(report, t0);
    }

    private static bool VerifyRouteFromCurrent(RuleState origin, string route, out string error)
    {
        RuleState sim = origin.CloneRuntime();
        sim.SetEndOnDeadlock(true);
        for (int i = 0; i < route.Length; i++)
        {
            char ch = route[i];
            Cell d = ch switch
            {
                'A' => new Cell(-1, 0),
                'D' => new Cell(1, 0),
                'W' => new Cell(0, -1),
                'S' => new Cell(0, 1),
                _ => Cell.Zero,
            };
            if (d.Equals(Cell.Zero))
            {
                error = $"非法方向字符 '{ch}' (step {i})";
                return false;
            }
            RuleState.StepOutcome outcome = sim.StepCore(d);
            if (outcome.Events.Count == 0)
            {
                error = $"步骤 {i} ({ch}) 被规则拒绝";
                return false;
            }
        }
        if (!sim.Head.Equals(sim.Goal))
        {
            error = $"终点未到达（停在 {sim.Head.X},{sim.Head.Y}）";
            return false;
        }
        error = "";
        return true;
    }
}
