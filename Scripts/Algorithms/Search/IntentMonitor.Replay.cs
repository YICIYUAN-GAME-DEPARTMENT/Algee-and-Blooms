using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Search;

/// <summary>
/// IntentMonitorKernel 的独立 RuleState 重放与证据归因部分（partial）。
/// 供反例双重校验与小棋盘无剪枝穷举 Oracle 使用，确保与 ExactBfsSolver.TryAdvanceCore 严格同口径。
/// </summary>
internal static partial class IntentMonitorKernel
{
    public static void EvaluateRouteOnRuleState(
        LevelSpec spec, string route, IntentKind kind,
        out bool replayOk, out bool intentSatisfied, out string reason)
    {
        replayOk = false;
        intentSatisfied = false;
        reason = "";
        if (spec == null)
        {
            reason = "spec 为空";
            return;
        }

        var st = new RuleState();
        st.Setup(spec);
        st.Start();

        var index = BuildIndex(st);
        IntentMonitorState mon = ComputeInitialMonitor(st, index, kind);

        if (!string.IsNullOrEmpty(route))
        {
            for (int i = 0; i < route.Length; i++)
            {
                Cell dir = route[i] switch
                {
                    'A' => new Cell(-1, 0),
                    'D' => new Cell(1, 0),
                    'W' => new Cell(0, -1),
                    'S' => new Cell(0, 1),
                    _ => Cell.Zero,
                };
                if (dir.Equals(Cell.Zero))
                {
                    reason = $"非法方向字符 '{route[i]}'";
                    return;
                }

                IntentStepEvidence ev = StepRuleStateWithEvidence(st, index, dir, out RuleState.StepOutcome outcome);
                if (!outcome.Accepted)
                {
                    reason = $"第 {i + 1} 步被规则拒绝";
                    return;
                }
                if (outcome.DeadlockMsg.Length > 0 && !outcome.Won)
                {
                    reason = $"第 {i + 1} 步触发死局：{outcome.DeadlockMsg}";
                    return;
                }
                mon = AdvanceWithRuleState(st, index, kind, mon, in ev);
            }
        }

        if (!st.Head.Equals(spec.Goal))
        {
            reason = "路线终点不在目标格";
            return;
        }
        replayOk = true;
        intentSatisfied = mon.Done;
    }

    internal sealed class MonitorIndex
    {
        public readonly List<Cell> WiltingCells = new();
        public readonly Dictionary<Cell, int> WiltingIndex = new();
        public readonly List<Cell> TriggeredCells = new();
        public readonly Dictionary<Cell, int> TriggeredCellIndex = new();
        public readonly List<List<Cell>> TriggeredTargets = new();
        public readonly Dictionary<Cell, List<int>> TriggeredPadIndex = new();
        public Dictionary<Cell, ulong> A1ThreatenedResources = new();
        public readonly List<Cell> DoorCells = new();
        public readonly Dictionary<Cell, int> DoorIndex = new();
        public readonly Dictionary<Cell, int> CoverStep = new();
        public readonly HashSet<Cell> AllObstacles = new();
    }

    internal static MonitorIndex BuildIndex(RuleState st)
    {
        var idx = new MonitorIndex();
        foreach (KeyValuePair<Cell, int> kv in st.CoverSteps)
        {
            if (!st.Grid.Obstacles.Contains(kv.Key))
            {
                idx.CoverStep[kv.Key] = kv.Value;
            }
        }
        foreach (Cell oc in st.Grid.Obstacles)
        {
            idx.AllObstacles.Add(oc);
        }
        for (int i = 0; i < st.TriggeredSpecs.Count; i++)
        {
            TriggeredBloomSpec tb = st.TriggeredSpecs[i];
            List<Cell> targets = st.TriggeredTargets[i];
            idx.TriggeredTargets.Add(targets);
            if (!idx.TriggeredPadIndex.TryGetValue(tb.Trigger, out List<int> list))
            {
                list = new List<int>();
                idx.TriggeredPadIndex[tb.Trigger] = list;
            }
            list.Add(i);
            foreach (Cell tc in targets)
            {
                if (!idx.TriggeredCellIndex.ContainsKey(tc))
                {
                    idx.TriggeredCellIndex[tc] = idx.TriggeredCells.Count;
                    idx.TriggeredCells.Add(tc);
                }
            }
        }
        idx.A1ThreatenedResources = ComputeA1ThreatenedResources(
            st.Grid, st.Spawn, st.Goal, st.TriggeredTargets, st.InitialFoodList, st.InitialKeyList, st.DoorList);
        foreach (Cell b in st.InitialWiltingList)
        {
            if (idx.CoverStep.ContainsKey(b) || idx.TriggeredCellIndex.ContainsKey(b))
            {
                if (idx.WiltingCells.Count < 63)
                {
                    idx.WiltingIndex[b] = idx.WiltingCells.Count;
                    idx.WiltingCells.Add(b);
                }
            }
        }
        for (int i = 0; i < st.DoorList.Count && i < 63; i++)
        {
            Cell dc = st.DoorList[i].Cell;
            idx.DoorIndex[dc] = i;
            idx.DoorCells.Add(dc);
        }
        return idx;
    }

    internal static IntentMonitorState ComputeInitialMonitor(
        RuleState st, MonitorIndex idx, IntentKind kind)
    {
        ulong initB = 0UL;
        for (int i = 0; i < idx.WiltingCells.Count; i++)
        {
            if (RuleKernel.IsShieldedAfterGrowth(idx.CoverStep, idx.WiltingCells[i], 0))
            {
                initB |= 1UL << i;
            }
        }
        ulong initDoor = 0UL;
        for (int i = 0; i < idx.DoorCells.Count; i++)
        {
            if (RuleKernel.IsShieldedAfterGrowth(idx.CoverStep, idx.DoorCells[i], 0))
            {
                initDoor |= 1UL << i;
            }
        }
        return CreateInitial(kind, initB, initDoor);
    }

    /// <summary>在调用 RuleState.StepCore 前后采样状态，精确归因本步因果证据（不改变规则）。</summary>
    internal static IntentStepEvidence StepRuleStateWithEvidence(
        RuleState st, MonitorIndex idx, Cell dir, out RuleState.StepOutcome outcome)
    {
        var ev = new IntentStepEvidence();
        int prevLen = st.Trail.Count;
        var prevTrail = new HashSet<Cell>(st.Trail);
        var prevWilted = new HashSet<Cell>(st.WiltedCells);
        var prevLockedDoors = new HashSet<Cell>(st.LockedDoorCells);
        var prevShielded = new HashSet<Cell>(st.ShieldedCells);
        var prevRegularClaimed = new HashSet<Cell>();
        foreach (KeyValuePair<Cell, int> kv in idx.CoverStep)
        {
            if (RuleKernel.IsCoveredAt(idx.CoverStep, kv.Key, st.GrowthCount)
                && !prevShielded.Contains(kv.Key))
            {
                prevRegularClaimed.Add(kv.Key);
            }
        }
        var prevTriggeredClaimed = new HashSet<Cell>(st.TriggeredMechCells);
        var prevTriggeredIndices = new HashSet<int>(st.TriggeredIndices);
        ulong prevTriggeredMask = 0UL;
        foreach (int pIdx in prevTriggeredIndices)
        {
            if (pIdx >= 0 && pIdx < 31)
            {
                prevTriggeredMask |= 1UL << pIdx;
            }
        }

        outcome = st.StepCore(dir);
        if (!outcome.Accepted)
        {
            return ev;
        }

        bool moved = false;
        Cell movedCell = Cell.Zero;
        bool grew = false;
        for (int i = 0; i < outcome.Events.Count; i++)
        {
            RuleEvent re = outcome.Events[i];
            switch (re.Kind)
            {
                case RuleEventKind.Truncated:
                    ev.IsCut = true;
                    ev.CutLen = Math.Max(0, prevLen - st.Trail.Count);
                    break;
                case RuleEventKind.Moved:
                    moved = true;
                    movedCell = re.Cell;
                    ev.Walked = true;
                    ev.WalkedCell = re.Cell;
                    break;
                case RuleEventKind.FoodEaten:
                    if (idx.A1ThreatenedResources.TryGetValue(re.Cell, out ulong fPairs))
                    {
                        ev.PrecollectedA1PairsMask |= fPairs & ~prevTriggeredMask;
                    }
                    break;
                case RuleEventKind.KeyCollected:
                    if (idx.A1ThreatenedResources.TryGetValue(re.Cell, out ulong kPairs))
                    {
                        ev.PrecollectedA1PairsMask |= kPairs & ~prevTriggeredMask;
                    }
                    if (re.AddedMechCells != null)
                    {
                        for (int u = 0; u < re.AddedMechCells.Count; u++)
                        {
                            if (idx.DoorIndex.TryGetValue(re.AddedMechCells[u], out int di))
                            {
                                ev.DoorsUnlockedMask |= 1UL << di;
                            }
                        }
                    }
                    break;
                case RuleEventKind.Grew:
                    grew = true;
                    break;
            }
        }

        // Step 1: 移动触发的 A1（此时生长尚未发生）。
        var postMoveLockedDoors = new HashSet<Cell>(prevLockedDoors);
        if (ev.DoorsUnlockedMask != 0UL)
        {
            for (int i = 0; i < idx.DoorCells.Count; i++)
            {
                if ((ev.DoorsUnlockedMask & (1UL << i)) != 0UL)
                {
                    postMoveLockedDoors.Remove(idx.DoorCells[i]);
                }
            }
        }
        var postMoveWilted = new HashSet<Cell>(prevWilted);
        if (moved && idx.WiltingIndex.ContainsKey(movedCell))
        {
            postMoveWilted.Add(movedCell);
        }
        var postMoveTrail = new HashSet<Cell>(prevTrail);
        if (moved)
        {
            postMoveTrail.Add(movedCell);
        }
        var simTriggeredIndices = new HashSet<int>(prevTriggeredIndices);
        var simTriggeredClaimed = new HashSet<Cell>(prevTriggeredClaimed);
        if (moved && idx.TriggeredPadIndex.TryGetValue(movedCell, out List<int> movePads))
        {
            SimulateTriggeredEvidence(idx, movePads, postMoveTrail, postMoveWilted,
                postMoveLockedDoors, prevRegularClaimed, st.EnableShield, simTriggeredIndices, simTriggeredClaimed, ref ev);
        }

        // Step 2: 常规生长证据归因。
        var postGrowthRegularClaimed = new HashSet<Cell>(prevRegularClaimed);
        if (grew)
        {
            int ng = st.GrowthCount;
            var postShielded = new HashSet<Cell>(st.ShieldedCells);
            var postWilted = new HashSet<Cell>(st.WiltedCells);
            var postLockedDoors = new HashSet<Cell>(st.LockedDoorCells);
            postGrowthRegularClaimed.Clear();
            foreach (KeyValuePair<Cell, int> kv in idx.CoverStep)
            {
                if (RuleKernel.IsCoveredAt(idx.CoverStep, kv.Key, ng)
                    && !postShielded.Contains(kv.Key))
                {
                    postGrowthRegularClaimed.Add(kv.Key);
                }
            }
            if (st.EnableShield)
            {
                foreach (Cell tc in st.Trail)
                {
                    if (RuleKernel.IsShieldedAfterGrowth(idx.CoverStep, tc, ng))
                    {
                        ev.BodyShieldedRegular = true;
                        if (idx.WiltingIndex.TryGetValue(tc, out int bWi) && postWilted.Contains(tc))
                        {
                            ev.BodyShieldedBMask |= 1UL << bWi;
                        }
                    }
                }
            }
            for (int i = 0; i < idx.WiltingCells.Count; i++)
            {
                Cell bc = idx.WiltingCells[i];
                if (!postWilted.Contains(bc) && RuleKernel.IsShieldedAfterGrowth(idx.CoverStep, bc, ng))
                {
                    ev.BBlockedMask |= 1UL << i;
                }
            }
            for (int i = 0; i < idx.DoorCells.Count; i++)
            {
                Cell dc = idx.DoorCells[i];
                if (postLockedDoors.Contains(dc) && RuleKernel.IsShieldedAfterGrowth(idx.CoverStep, dc, ng))
                {
                    ev.DoorBlockedMask |= 1UL << i;
                }
            }

            // Step 3: 常规生长新增占格引发的 A1 连锁证据归因。
            var growthPads = new List<int>();
            foreach (Cell rc in postGrowthRegularClaimed)
            {
                if (!prevRegularClaimed.Contains(rc)
                    && idx.TriggeredPadIndex.TryGetValue(rc, out List<int> pads))
                {
                    growthPads.AddRange(pads);
                }
            }
            if (growthPads.Count > 0)
            {
                SimulateTriggeredEvidence(idx, growthPads, new HashSet<Cell>(st.Trail),
                    postWilted, postLockedDoors,
                    postGrowthRegularClaimed, st.EnableShield, simTriggeredIndices, simTriggeredClaimed, ref ev);
            }
        }

        return ev;
    }

    private static void SimulateTriggeredEvidence(
        MonitorIndex idx,
        List<int> seedPads,
        HashSet<Cell> trailSet,
        HashSet<Cell> wiltedSet,
        HashSet<Cell> lockedDoors,
        HashSet<Cell> regularClaimed,
        bool enableShield,
        HashSet<int> triggeredIndices,
        HashSet<Cell> triggeredClaimed,
        ref IntentStepEvidence ev)
    {
        var q = new Queue<int>();
        for (int i = 0; i < seedPads.Count; i++)
        {
            int sp = seedPads[i];
            if (triggeredIndices.Add(sp))
            {
                if (sp >= 0 && sp < 31)
                {
                    ev.TriggeredPairsMask |= 1UL << sp;
                }
                q.Enqueue(sp);
            }
        }
        while (q.Count > 0)
        {
            int pIdx = q.Dequeue();
            List<Cell> targets = idx.TriggeredTargets[pIdx];
            for (int ti = 0; ti < targets.Count; ti++)
            {
                Cell tc = targets[ti];
                if (regularClaimed.Contains(tc) || triggeredClaimed.Contains(tc))
                {
                    continue;
                }
                if (enableShield && trailSet.Contains(tc))
                {
                    ev.BodyShieldedA1 = true;
                    if (idx.TriggeredCellIndex.TryGetValue(tc, out int tci) && tci < 63)
                    {
                        ev.A1BodyHoleMask |= 1UL << tci;
                    }
                    if (idx.WiltingIndex.TryGetValue(tc, out int bWi) && wiltedSet.Contains(tc))
                    {
                        ev.BodyShieldedBMask |= 1UL << bWi;
                    }
                    continue;
                }
                if (idx.WiltingIndex.TryGetValue(tc, out int wi) && !wiltedSet.Contains(tc))
                {
                    ev.BBlockedMask |= 1UL << wi;
                    continue;
                }
                if (idx.DoorIndex.TryGetValue(tc, out int di) && lockedDoors.Contains(tc))
                {
                    ev.DoorBlockedMask |= 1UL << di;
                    continue;
                }
                triggeredClaimed.Add(tc);
                if (idx.TriggeredPadIndex.TryGetValue(tc, out List<int> chained))
                {
                    for (int ci = 0; ci < chained.Count; ci++)
                    {
                        int cIdx = chained[ci];
                        if (triggeredIndices.Add(cIdx))
                        {
                            if (cIdx >= 0 && cIdx < 31)
                            {
                                ev.TriggeredPairsMask |= 1UL << cIdx;
                            }
                            q.Enqueue(cIdx);
                        }
                    }
                }
            }
        }
    }

    internal static IntentMonitorState AdvanceWithRuleState(
        RuleState st, MonitorIndex idx, IntentKind kind, IntentMonitorState prev, in IntentStepEvidence ev)
    {
        int walkedB = ev.Walked && idx.WiltingIndex.TryGetValue(ev.WalkedCell, out int wi) ? wi : -1;
        int walkedA1 = ev.Walked && idx.TriggeredCellIndex.TryGetValue(ev.WalkedCell, out int ai) ? ai : -1;
        int walkedDoor = ev.Walked && idx.DoorIndex.TryGetValue(ev.WalkedCell, out int di) ? di : -1;
        return Advance(kind, prev, in ev, walkedB, walkedA1, walkedDoor, bitIdx =>
        {
            if (bitIdx < 0 || bitIdx >= idx.TriggeredCells.Count)
            {
                return false;
            }
            Cell target = idx.TriggeredCells[bitIdx];
            IReadOnlyList<Cell> trail = st.Trail;
            for (int t = 0; t < trail.Count; t++)
            {
                if (trail[t].Equals(target))
                {
                    return true;
                }
            }
            return false;
        });
    }
}
