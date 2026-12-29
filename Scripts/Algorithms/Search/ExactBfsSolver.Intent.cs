using System;
using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// ExactBfsSolver 的意图反例检验部分：
/// 在原规则下以 (完整游戏状态 × IntentMonitorState) 为乘积状态键搜索不满足目标意图的获胜路线，
/// 不设相对最短解的步数差上限。状态转移严格复用 ExactBfsSolver.Bfs.cs 的 TryAdvanceCore。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{
    private readonly struct MonitorStateKey : IEquatable<MonitorStateKey>
    {
        private readonly StateKey _baseKey;
        private readonly IntentMonitorState _monitor;

        public MonitorStateKey(StateKey baseKey, IntentMonitorState monitor)
        {
            _baseKey = baseKey;
            _monitor = monitor;
        }

        public bool Equals(MonitorStateKey other) =>
            _baseKey.Equals(other._baseKey) && _monitor.Equals(other._monitor);

        public override bool Equals(object obj) => obj is MonitorStateKey other && Equals(other);

        public override int GetHashCode()
        {
            unchecked
            {
                return (_baseKey.GetHashCode() * 397) ^ _monitor.GetHashCode();
            }
        }
    }

    public IntentCheckReport CheckIntent(
        RuleState state, IntentKind kind, int budget, int searchWeight = 1, Func<bool> cancelled = null)
    {
        ulong t0 = Time.GetTicksMsec();
        var report = new IntentCheckReport
        {
            IntentName = IntentMonitorKernel.ToName(kind),
        };

        if (cancelled?.Invoke() ?? false)
        {
            report.Status = IntentCheckReport.Unknown;
            report.Reason = "已取消";
            return FinishIntent(report, t0);
        }
        if (state == null)
        {
            report.Status = IntentCheckReport.Unknown;
            report.Reason = "缺少规则状态";
            return FinishIntent(report, t0);
        }

        Setup(state);
        _enableShield = state.EnableShield;
        _maxCutCells = -1;
        _noCutMode = kind == IntentKind.MustCut;
        RequiredFoodIndex = -1;

        if (_foodCells.Count > 31)
        {
            report.Reason = "食物超过 31 个，当前位图模型不支持";
            return FinishIntent(report, t0);
        }
        if (_coverCells.Count > 63)
        {
            report.Reason = "机关覆盖格超过 63，当前位图模型不支持";
            return FinishIntent(report, t0);
        }
        if (_wiltingCells.Count > 63)
        {
            report.Reason = "有效凋谢花丛超过 63 个，当前位图模型不支持";
            return FinishIntent(report, t0);
        }
        if (_triggeredSpecs.Count > 31)
        {
            report.Reason = "触发绽放花超过 31 组，当前求解位图模型不支持";
            return FinishIntent(report, t0);
        }
        if (_triggeredCells.Count > 63)
        {
            report.Reason = "触发绽放花覆盖格超过 63，当前求解位图模型不支持";
            return FinishIntent(report, t0);
        }
        if (_keySpecs.Count > 63 || _doors.Count > 63)
        {
            report.Reason = "钥匙或门超过 63 个，当前求解位图模型不支持";
            return FinishIntent(report, t0);
        }
        if (!NecessaryPass())
        {
            report.Status = IntentCheckReport.ProvenNecessary;
            report.Exhaustive = true;
            report.Reason = "静态闭包失败（关卡本身无解）";
            return FinishIntent(report, t0);
        }
        if (_noCutMode && !_spawn.Equals(_goal) && !NecessaryPassNoCut())
        {
            report.Status = IntentCheckReport.ProvenNecessary;
            report.Exhaustive = true;
            report.Reason = "禁截断割点死胡同闭包失败（所有通关解必截断）";
            return FinishIntent(report, t0);
        }

        int root = InitTrail(_spawn);
        if (!_spawn.Equals(_goal) && !AliveAfterMove(root, 0, _initialMaxLen, 0, _initialShieldMask))
        {
            report.Status = IntentCheckReport.ProvenNecessary;
            report.Exhaustive = true;
            report.Reason = "开局死局（关卡本身无解）";
            return FinishIntent(report, t0);
        }

        ulong initBBlocked = 0UL;
        for (int i = 0; i < _wiltingCells.Count; i++)
        {
            if (RuleKernel.IsShieldedAfterGrowth(_coverStep, _wiltingCells[i], 0))
            {
                initBBlocked |= 1UL << i;
            }
        }
        ulong initDoorBlocked = 0UL;
        for (int i = 0; i < _doors.Count && i < 63; i++)
        {
            if (RuleKernel.IsShieldedAfterGrowth(_coverStep, _doors[i].Cell, 0))
            {
                initDoorBlocked |= 1UL << i;
            }
        }

        IntentMonitorState initMonitor = IntentMonitorKernel.CreateInitial(kind, initBBlocked, initDoorBlocked);
        var start = new SearchState
        {
            TrailId = root,
            MaxLen = _initialMaxLen,
            ShieldedMask = _initialShieldMask,
            Mechanism = new MechanismState(0, ShieldVersionOf(_initialShieldMask, 0UL, _initialLockedDoorsMask)),
        };

        var states = new List<SearchState> { start };
        var monitors = new List<IntentMonitorState> { initMonitor };
        var costs = new List<int> { 0 };
        var visited = new HashSet<MonitorStateKey> { new(Key(start), initMonitor) };
        var queue = new PriorityQueue<int, (int F, int H, int Seq)>();
        int weight = Math.Max(1, searchWeight);
        int seq = 0;
        int startH = HeuristicState(start);
        if (startH >= RuleKernel.INF)
        {
            report.Status = IntentCheckReport.ProvenNecessary;
            report.Exhaustive = true;
            report.Reason = "静态目标/钥匙启发式判定无解";
            return FinishIntent(report, t0);
        }
        queue.Enqueue(0, (weight * startH, startH, seq++));

        int expanded = 0;
        LevelSpec specSnapshot = state.ToSpec();

        while (queue.Count > 0)
        {
            if (expanded >= Math.Max(1, budget))
            {
                report.Status = IntentCheckReport.Unknown;
                report.States = states.Count;
                report.Expanded = expanded;
                report.Exhaustive = false;
                report.Reason = "超出节点预算";
                return FinishIntent(report, t0);
            }
            if ((++expanded & 0x3FF) == 0 && (cancelled?.Invoke() ?? false))
            {
                report.Status = IntentCheckReport.Unknown;
                report.States = states.Count;
                report.Expanded = expanded;
                report.Exhaustive = false;
                report.Reason = "已取消";
                return FinishIntent(report, t0);
            }

            int idx = queue.Dequeue();
            SearchState s = states[idx];
            IntentMonitorState mon = monitors[idx];
            int cost = costs[idx];

            if (_tnCell[s.TrailId].Equals(_goal))
            {
                if (!mon.Done)
                {
                    string route = BuildRouteString(states, idx);
                    if (!RouteReplay.Verify(state, route, true, -1, -1, out string verifyWhy))
                    {
                        report.Status = IntentCheckReport.ModelError;
                        report.Reason = $"反例重放失败：{verifyWhy}";
                        report.States = states.Count;
                        report.Expanded = expanded;
                        return FinishIntent(report, t0);
                    }
                    IntentMonitorKernel.EvaluateRouteOnRuleState(
                        specSnapshot, route, kind, out bool replayOk, out bool satisfied, out string evalWhy);
                    if (!replayOk || satisfied)
                    {
                        report.Status = IntentCheckReport.ModelError;
                        report.Reason = !replayOk
                            ? $"反例独立重放失败：{evalWhy}"
                            : $"反例监视器漂移：独立重放判定已满足意图 {report.IntentName}";
                        report.CounterexampleRoute = route;
                        report.CounterexampleSteps = route.Length;
                        report.States = states.Count;
                        report.Expanded = expanded;
                        return FinishIntent(report, t0);
                    }

                    report.Status = IntentCheckReport.CheeseFound;
                    report.CounterexampleRoute = route;
                    report.CounterexampleSteps = route.Length;
                    report.States = states.Count;
                    report.Expanded = expanded;
                    report.Exhaustive = false;
                    report.Reason = $"找到违反 {report.IntentName} 的通关路线（{route.Length} 步）";
                    return FinishIntent(report, t0);
                }
                continue;
            }

            for (int di = 0; di < Directions.Length; di++)
            {
                if (!TryAdvanceCore(s, di, idx, true, out SearchState ns, out IntentStepEvidence ev))
                {
                    continue;
                }
                int walkedB = ev.Walked && _wiltingIndex.TryGetValue(ev.WalkedCell, out int wi) ? wi : -1;
                int walkedA1 = ev.Walked && _triggeredCellIndex.TryGetValue(ev.WalkedCell, out int ai) ? ai : -1;
                int walkedDoor = ev.Walked && _doorCellIndex.TryGetValue(ev.WalkedCell, out int doi) ? doi : -1;
                int nextTrailId = ns.TrailId;
                IntentMonitorState nextMon = IntentMonitorKernel.Advance(
                    kind, mon, in ev, walkedB, walkedA1, walkedDoor,
                    bitIdx => bitIdx >= 0 && bitIdx < _triggeredCells.Count
                        && FindInTrail(nextTrailId, _triggeredCells[bitIdx]) >= 0);

                // 单调吸收态剪枝：一旦已达成意图，后续不可能再退回未达成态，100% sound。
                if (nextMon.Done)
                {
                    continue;
                }

                var mKey = new MonitorStateKey(Key(ns), nextMon);
                if (!visited.Add(mKey))
                {
                    continue;
                }
                int nCost = cost + 1;
                int h = HeuristicState(ns);
                if (h >= RuleKernel.INF)
                {
                    continue;
                }
                states.Add(ns);
                monitors.Add(nextMon);
                costs.Add(nCost);
                queue.Enqueue(states.Count - 1, (nCost + weight * h, h, seq++));
            }
        }

        report.Status = IntentCheckReport.ProvenNecessary;
        report.States = states.Count;
        report.Expanded = expanded;
        report.Exhaustive = true;
        report.Reason = $"乘积状态穷尽，不存在违反 {report.IntentName} 的通关路线";
        return FinishIntent(report, t0);
    }

    private static IntentCheckReport FinishIntent(IntentCheckReport report, ulong t0)
    {
        report.ElapsedMs = (long)(Time.GetTicksMsec() - t0);
        return report;
    }
}
