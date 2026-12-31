using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：CEGIS 反例池收集、Deep 模式主动意图反例猎杀（Weighted CheckIntent）与差集定向挤压变异算子。
// 前台 Fast 仅消费零额外成本反例（贪心 / 低转弯 / no_cut / no_shield）；绝不阻塞加载屏。
public static partial class FlowerEvolutionGenerator
{
    private const int MaxCheeseRoutes = 4;
    private const int MaxIntentHuntsPerRestart = 6;

    private static void PopulateCheeseRoutes(EvalCandidate cand)
    {
        if (cand == null || cand.Metrics == null)
        {
            return;
        }
        cand.CheeseRoutes.Clear();
        AddUniqueCheese(cand.CheeseRoutes, cand.Metrics.GreedyCounterexampleRoute);
        AddUniqueCheese(cand.CheeseRoutes, cand.Metrics.LowTurnCounterexampleRoute);
        AddUniqueCheese(cand.CheeseRoutes, cand.Metrics.NoCutCounterexampleRoute);
        AddUniqueCheese(cand.CheeseRoutes, cand.Metrics.NoShieldCounterexampleRoute);
        AddUniqueCheese(cand.CheeseRoutes, cand.Metrics.IntentCounterexampleRoute);
    }

    private static void AddUniqueCheese(List<string> list, string route)
    {
        if (list.Count >= MaxCheeseRoutes || string.IsNullOrEmpty(route))
        {
            return;
        }
        for (int i = 0; i < list.Count; i++)
        {
            if (list[i] == route)
            {
                return;
            }
        }
        list.Add(route);
    }

    /// <summary>
    /// Deep / Bench 模式专用：对高潜候选运行低预算加权意图反例搜索（searchWeight=2），
    /// 找到逃课反例后写入反例池并施加轻度适应度扣分，引导下一轮变异定向挤压。
    /// </summary>
    private static bool HuntIntentCounterexamples(
        EvalCandidate cand,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int huntCount)
    {
        if (cand == null || !cand.Solvable || !cand.InBand
            || cand.Metrics.GreedyPassedCount > 0
            || huntCount >= MaxIntentHuntsPerRestart
            || (cancelled != null && cancelled()))
        {
            return false;
        }

        var kinds = new List<IntentKind>(6);
        if (cand.Metrics.Cuts > 0 && !cand.Metrics.NoCutHardRequired)
        {
            kinds.Add(IntentKind.MustCut);
        }
        if (cand.Spec.WiltingCells.Count > 0 && !cand.Metrics.WiltingPreserveProven)
        {
            kinds.Add(IntentKind.MustWiltingPreserveThenStep);
        }
        if (cand.Spec.TriggeredBlooms.Count > 0 && !cand.Metrics.A1PrecollectProven)
        {
            kinds.Add(IntentKind.MustA1Precollect);
        }
        if (cand.Spec.TriggeredBlooms.Count > 0 && !cand.Metrics.A1BodyHoleProven)
        {
            kinds.Add(IntentKind.MustA1BodyHole);
        }
        if (cand.Spec.Doors.Count > 0 && !cand.Metrics.DelayedUnlockProven)
        {
            kinds.Add(IntentKind.MustDelayedUnlock);
        }
        if (cand.Spec.Doors.Count > 0 && !cand.Metrics.LockedDoorBlockProven)
        {
            kinds.Add(IntentKind.MustLockedDoorBlock);
        }

        if (kinds.Count == 0)
        {
            return false;
        }

        huntCount++;
        bool foundAny = false;
        // 每次最多测 2 类意图，避免单个 restart 卡在反例搜索上
        int checkLimit = Math.Min(2, kinds.Count);
        int startOffset = huntCount % kinds.Count;
        for (int i = 0; i < checkLimit; i++)
        {
            if (cancelled != null && cancelled())
            {
                break;
            }
            IntentKind kind = kinds[(startOffset + i) % kinds.Count];
            state.EnableShield = true;
            state.Setup(cand.Spec);
            state.Start();
            IntentCheckReport rep = solver.CheckIntent(
                state, kind, budget: 20_000, searchWeight: 2, cancelled: cancelled);
            if (rep.Status == IntentCheckReport.CheeseFound
                && !string.IsNullOrEmpty(rep.CounterexampleRoute))
            {
                cand.Metrics.IntentCounterexampleRoute = rep.CounterexampleRoute;
                AddUniqueCheese(cand.CheeseRoutes, rep.CounterexampleRoute);
                cand.Metrics.Fitness -= 14.0;
                foundAny = true;
                break;
            }
        }
        return foundAny;
    }

    /// <summary>
    /// 差集定向挤压算子：对比反例路线与参考解，找到独用格（首选）或相位差格（次选），
    /// 优先用花期卡点、资源/机关移位、身长收紧挤压浅解，仅在均度健康时克制补 1 格障碍。
    /// </summary>
    private static bool MutateSqueezeCounterexample(
        LevelSpec spec,
        EvalCandidate parent,
        TierProfile profile,
        DeterministicRng rng,
        MechanicLoadout loadout)
    {
        if (parent == null || parent.CheeseRoutes.Count == 0 || spec == null)
        {
            return false;
        }

        var walkable = BuildWalkableSet(spec);
        var refFirst = parent.Trace?.FirstStep ?? new Dictionary<Cell, int>();
        var exclusiveHits = new Dictionary<Cell, (int Hits, int FirstCheeseStep)>();
        var phaseDiffHits = new Dictionary<Cell, (int Hits, int FirstCheeseStep)>();
        var cheeseEatenFoods = new List<Cell>();
        var cheeseKeys = new List<Cell>();

        var foodSet = new HashSet<Cell>(spec.Foods);
        var keySet = new HashSet<Cell>();
        for (int i = 0; i < spec.Keys.Count; i++) keySet.Add(spec.Keys[i].Cell);

        for (int r = 0; r < parent.CheeseRoutes.Count; r++)
        {
            string route = parent.CheeseRoutes[r];
            if (string.IsNullOrEmpty(route)) continue;
            Cell cur = spec.Spawn;
            var seen = new HashSet<Cell> { cur };
            for (int step = 1; step <= route.Length; step++)
            {
                Cell dir = DirForChar(route[step - 1]);
                if (dir.Equals(Cell.Zero)) break;
                cur += dir;
                if (!walkable.Contains(cur) || cur.Equals(spec.Spawn) || cur.Equals(spec.Goal))
                {
                    continue;
                }
                if (!seen.Add(cur))
                {
                    continue;
                }
                if (foodSet.Contains(cur) && !cheeseEatenFoods.Contains(cur))
                {
                    cheeseEatenFoods.Add(cur);
                }
                if (keySet.Contains(cur) && !cheeseKeys.Contains(cur))
                {
                    cheeseKeys.Add(cur);
                }
                if (!refFirst.TryGetValue(cur, out int refStep))
                {
                    if (exclusiveHits.TryGetValue(cur, out var ex))
                        exclusiveHits[cur] = (ex.Hits + 1, Math.Min(ex.FirstCheeseStep, step));
                    else
                        exclusiveHits[cur] = (1, step);
                }
                else if (Math.Abs(step - refStep) >= 2)
                {
                    if (phaseDiffHits.TryGetValue(cur, out var pd))
                        phaseDiffHits[cur] = (pd.Hits + 1, Math.Min(pd.FirstCheeseStep, step));
                    else
                        phaseDiffHits[cur] = (1, step);
                }
            }
        }

        // 优先挑击中反例最多且度数 >= 2 的独用格；无则退回相位差格
        Cell targetCell = Cell.Zero;
        int targetCheeseStep = 0;
        bool isExclusive = false;

        if (!PickBestSqueezeTarget(exclusiveHits, walkable, rng, out targetCell, out targetCheeseStep))
        {
            if (!PickBestSqueezeTarget(phaseDiffHits, walkable, rng, out targetCell, out targetCheeseStep))
            {
                return MutateBodyLengthSqueeze(spec, parent, profile, rng);
            }
        }
        else
        {
            isExclusive = true;
        }

        int roll = rng.NextInt(100);

        // 1) 40% 粉花相位卡点（最小破坏，首选）
        if (roll < 40 && spec.MechCenters.Count > 0)
        {
            if (TryPinFlowerOntoCheeseCell(spec, parent, walkable, targetCell, targetCheeseStep, rng))
            {
                return true;
            }
        }

        // 2) 25% 资源/机制移位（挪开反例先吃花瓣/钥匙，或瞄准 A1 / C）
        if (roll < 65)
        {
            if (loadout.UseA1 && spec.TriggeredBlooms.Count > 0 && rng.NextInt(2) == 0)
            {
                if (TryAimA1AtCheeseCell(spec, walkable, targetCell, rng))
                {
                    return true;
                }
            }
            if (loadout.UseC && spec.Doors.Count > 0 && isExclusive && rng.NextInt(2) == 0)
            {
                if (TryMoveDoorToCheeseCell(spec, walkable, targetCell, rng))
                {
                    return true;
                }
            }
            if (cheeseEatenFoods.Count > 0)
            {
                if (TryPushCheeseFoodDeeper(spec, walkable, cheeseEatenFoods[rng.NextInt(cheeseEatenFoods.Count)], rng))
                {
                    return true;
                }
            }
            if (spec.MechCenters.Count > 0
                && TryPinFlowerOntoCheeseCell(spec, parent, walkable, targetCell, targetCheeseStep, rng))
            {
                return true;
            }
        }

        // 3) 20% 身长/生长周期紧缩
        if (roll < 85)
        {
            if (MutateBodyLengthSqueeze(spec, parent, profile, rng))
            {
                return true;
            }
        }

        // 4) 15% 克制补障（兜底：仅对 A 类独用格，保持连通且平均度 >= 2.05 防退化为单走廊）
        if (isExclusive && walkable.Count > MinWalkableCells)
        {
            var protectedCells = new HashSet<Cell>(spec.Foods) { spec.Spawn, spec.Goal };
            foreach (Cell mc in spec.MechCenters) protectedCells.Add(mc);
            foreach (Cell b in spec.WiltingCells) protectedCells.Add(b);
            foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
            {
                if (tb != null) protectedCells.Add(tb.Trigger);
            }
            foreach (KeySpec k in spec.Keys) protectedCells.Add(k.Cell);
            foreach (DoorSpec d in spec.Doors) protectedCells.Add(d.Cell);

            if (!protectedCells.Contains(targetCell))
            {
                var floorSet = new HashSet<Cell>(spec.Floor);
                var obsSet = new HashSet<Cell>(spec.Obstacles) { targetCell };
                if (CompactTopologyBuilder.IsWalkableConnected(spec.Width, spec.Height, floorSet, obsSet)
                    && ComputeAvgWalkableDegree(floorSet, obsSet) >= 2.05)
                {
                    spec.Obstacles.Add(targetCell);
                    return true;
                }
            }
        }

        return MutateBodyLengthSqueeze(spec, parent, profile, rng);
    }

    private static bool PickBestSqueezeTarget(
        Dictionary<Cell, (int Hits, int FirstCheeseStep)> map,
        HashSet<Cell> walkable,
        DeterministicRng rng,
        out Cell chosen,
        out int cheeseStep)
    {
        chosen = Cell.Zero;
        cheeseStep = 0;
        if (map.Count == 0)
        {
            return false;
        }
        var cands = new List<(Cell Cell, int Step, int Score)>();
        foreach (KeyValuePair<Cell, (int Hits, int FirstCheeseStep)> kv in map)
        {
            int deg = WalkableDegree(kv.Key, walkable);
            int sc = kv.Value.Hits * 10 + (deg >= 2 ? 6 : 0) + (deg == 2 ? 3 : 0);
            cands.Add((kv.Key, kv.Value.FirstCheeseStep, sc));
        }
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        var pick = cands[rng.NextInt(Math.Min(3, cands.Count))];
        chosen = pick.Cell;
        cheeseStep = pick.Step;
        return true;
    }

    private static bool TryPinFlowerOntoCheeseCell(
        LevelSpec spec, EvalCandidate parent, HashSet<Cell> walkable,
        Cell targetCell, int cheeseStep, DeterministicRng rng)
    {
        int mechIdx = PickMechPreferInactive(spec, parent.Trace, rng);
        var floorSet = new HashSet<Cell>(spec.Floor);
        var forbidden = BuildMechForbiddenSet(spec, excludeMechIdx: mechIdx);
        var near = CollectValidMechNeighbors(targetCell, 0, 2, floorSet, forbidden);
        if (near.Count == 0)
        {
            return false;
        }
        Cell newCenter = near[rng.NextInt(near.Count)];
        int interval = Math.Max(1, spec.GrowthInterval);
        int cheesePulse = Math.Max(1, (Math.Max(1, cheeseStep) - 1) / interval + 1);
        int coverLv = MechanicShapes.CoverLevel(targetCell - newCenter);
        int alignedLv = Math.Clamp(
            coverLv - cheesePulse + 1,
            MinMechInitialLevel,
            Math.Min(MaxMechInitialLevel, spec.MechanismCap));

        Cell savedC = spec.MechCenters[mechIdx];
        int savedL = spec.MechInitialLevels[mechIdx];
        spec.MechCenters[mechIdx] = newCenter;
        spec.MechInitialLevels[mechIdx] = alignedLv;
        if (CountCoverCells(spec) > MaxCoverCells)
        {
            spec.MechCenters[mechIdx] = savedC;
            spec.MechInitialLevels[mechIdx] = savedL;
            return false;
        }
        return !newCenter.Equals(savedC) || alignedLv != savedL;
    }

    private static bool TryAimA1AtCheeseCell(
        LevelSpec spec, HashSet<Cell> walkable, Cell targetCell, DeterministicRng rng)
    {
        int idx = rng.NextInt(spec.TriggeredBlooms.Count);
        TriggeredBloomSpec tb = spec.TriggeredBlooms[idx];
        if (targetCell.Equals(tb.Trigger) || targetCell.Equals(tb.Center))
        {
            return false;
        }
        if (CountTriggeredCells(walkable, spec.Spawn, spec.Goal, targetCell, tb.Level) == 0)
        {
            return false;
        }
        tb.Center = targetCell;
        return true;
    }

    private static bool TryMoveDoorToCheeseCell(
        LevelSpec spec, HashSet<Cell> walkable, Cell targetCell, DeterministicRng rng)
    {
        var forbidden = BuildKeyDoorForbiddenSet(spec);
        if (forbidden.Contains(targetCell) || !walkable.Contains(targetCell))
        {
            return false;
        }
        int dIdx = rng.NextInt(spec.Doors.Count);
        DoorSpec door = spec.Doors[dIdx];
        Dictionary<Cell, int> preDoor = ComputeReachableWithoutDoors(
            walkable, spec.Spawn, new List<Cell> { targetCell });
        // 仅当该门关联钥匙在门前仍可达时移动，防止无意义自锁
        bool allKeysReachable = true;
        for (int i = 0; i < spec.Keys.Count; i++)
        {
            if (spec.Keys[i].KeyId == door.KeyId && !preDoor.ContainsKey(spec.Keys[i].Cell))
            {
                allKeysReachable = false;
                break;
            }
        }
        if (!allKeysReachable)
        {
            return false;
        }
        door.Cell = targetCell;
        return true;
    }

    private static bool TryPushCheeseFoodDeeper(
        LevelSpec spec, HashSet<Cell> walkable, Cell foodCell, DeterministicRng rng)
    {
        int fIdx = spec.Foods.IndexOf(foodCell);
        if (fIdx < 0)
        {
            return false;
        }
        var blocked = new HashSet<Cell>(spec.Foods) { spec.Spawn, spec.Goal };
        foreach (Cell mc in spec.MechCenters) blocked.Add(mc);
        foreach (Cell b in spec.WiltingCells) blocked.Add(b);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) blocked.Add(tb.Trigger);
        }
        foreach (KeySpec k in spec.Keys) blocked.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) blocked.Add(d.Cell);

        int baseDist = Math.Abs(foodCell.X - spec.Spawn.X) + Math.Abs(foodCell.Y - spec.Spawn.Y);
        var cands = new List<Cell>();
        for (int dy = -2; dy <= 2; dy++)
        {
            for (int dx = -2; dx <= 2; dx++)
            {
                int md = Math.Abs(dx) + Math.Abs(dy);
                if (md < 1 || md > 2) continue;
                Cell c = new(foodCell.X + dx, foodCell.Y + dy);
                if (!walkable.Contains(c) || blocked.Contains(c)) continue;
                int dist = Math.Abs(c.X - spec.Spawn.X) + Math.Abs(c.Y - spec.Spawn.Y);
                if (dist >= baseDist)
                {
                    cands.Add(c);
                }
            }
        }
        if (cands.Count == 0)
        {
            return false;
        }
        spec.Foods[fIdx] = cands[rng.NextInt(cands.Count)];
        return true;
    }

    private static double ComputeAvgWalkableDegree(HashSet<Cell> floorSet, HashSet<Cell> obsSet)
    {
        int count = 0;
        int degSum = 0;
        foreach (Cell c in floorSet)
        {
            if (obsSet.Contains(c)) continue;
            count++;
            for (int i = 0; i < Dirs4.Length; i++)
            {
                Cell n = c + Dirs4[i];
                if (floorSet.Contains(n) && !obsSet.Contains(n))
                {
                    degSum++;
                }
            }
        }
        return count > 0 ? (double)degSum / count : 0.0;
    }
}
