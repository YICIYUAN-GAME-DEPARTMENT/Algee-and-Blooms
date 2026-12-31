using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：定向变异调度与花丛相关变异算子。
public static partial class FlowerEvolutionGenerator
{
    // ── 7 类身体-花丛定向变异算子 ──────────────────────────────────────

    private static LevelSpec Mutate(
        EvalCandidate parent, TierProfile profile, DeterministicRng rng, MechanicLoadout loadout,
        out bool usedCegis)
    {
        usedCegis = false;
        int newMechCount = loadout.NewCount;
        int newMechChance = newMechCount switch
        {
            1 => 22,
            2 => 30,
            3 => 36,
            _ => 0,
        };

        for (int tries = 0; tries < 4; tries++)
        {
            LevelSpec child = CloneSpec(parent.Spec);
            int roll = rng.NextInt(100);
            bool changed;

            if (parent.CheeseRoutes.Count > 0 && rng.NextInt(100) < 35)
            {
                changed = MutateSqueezeCounterexample(child, parent, profile, rng, loadout);
                if (changed) usedCegis = true;
            }
            else if (newMechCount > 0 && rng.NextInt(100) < newMechChance)
            {
                int slot = rng.NextInt(newMechCount);
                int idx = 0;
                changed = false;
                if (loadout.UseB)
                {
                    if (idx == slot) changed = MutateWilting(child, parent, profile, rng, loadout.IsCombo);
                    idx++;
                }
                if (loadout.UseA1)
                {
                    if (idx == slot) changed = MutateTriggered(child, parent, profile, rng, loadout.IsCombo);
                    idx++;
                }
                if (loadout.UseC)
                {
                    if (idx == slot) changed = MutateKeyDoor(child, parent, profile, rng, loadout.IsCombo);
                }
            }
            else if (roll < 24)
            {
                changed = MutateFlowerNudgeAndPhaseAlign(child, parent, profile, rng);
            }
            else if (roll < 39)
            {
                changed = MutateFlowerTimingTighten(child, parent, rng);
            }
            else if (roll < 50)
            {
                changed = MutateAddOrReplaceFlower(child, parent, profile, rng);
            }
            else if (roll < 62)
            {
                changed = MutateBodyLengthSqueeze(child, parent, profile, rng);
            }
            else if (roll < 80)
            {
                changed = MutateFood(child, parent, profile, rng);
            }
            else if (roll < 95)
            {
                changed = MutateObstacleSculpt(child, parent, rng);
            }
            else
            {
                changed = MutateEndpointShift(child, rng);
            }

            if (changed)
            {
                if (child.WiltingCells.Count > 0)
                {
                    SanitizeWiltingCells(child);
                }
                if (child.TriggeredBlooms.Count > 0)
                {
                    SanitizeTriggeredBlooms(child);
                }
                if (child.Doors.Count > 0 || child.Keys.Count > 0)
                {
                    SanitizeKeyDoorSpecs(child);
                }
                if (IsSpecValid(child))
                {
                    return child;
                }
            }
        }
        return null;
    }

    /// <summary>1. 花丛微移 + 相位对齐（~25%）：把花移向最优路线中段并把开花相位锁在身体停留瞬间。</summary>
    private static bool MutateFlowerNudgeAndPhaseAlign(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        if (spec.MechCenters.Count == 0)
        {
            return MutateAddOrReplaceFlower(spec, parent, profile, rng);
        }

        // 优先挑不活跃的花丛，否则随机选
        int mechIdx = PickMechPreferInactive(spec, parent.Trace, rng);
        bool avoidCorridorStack = parent.Metrics.GreedyPassedCount > 0;
        HashSet<Cell> staticPath = avoidCorridorStack ? ComputeStaticShortestPath(spec) : null;
        int corridorMechs = avoidCorridorStack
            ? CountMechsNearPath(spec, staticPath, excludeMechIdx: mechIdx)
            : 0;
        (Cell targetCell, int arriveStep) = PickMidRouteTarget(
            parent.Trace, spec, rng, avoidCorridorStack && corridorMechs >= 2 ? staticPath : null);

        var floorSet = new HashSet<Cell>(spec.Floor);
        var forbidden = BuildMechForbiddenSet(spec, excludeMechIdx: mechIdx);

        Cell oldCenter = spec.MechCenters[mechIdx];
        Cell newCenter = oldCenter;
        int mode = rng.NextInt(100);

        if (mode < 50)
        {
            // 朝路线目标格推进 1–2 格
            int bestDist = int.MaxValue;
            var candidates = new List<Cell>();
            for (int dy = -2; dy <= 2; dy++)
            {
                for (int dx = -2; dx <= 2; dx++)
                {
                    int stepDist = Math.Abs(dx) + Math.Abs(dy);
                    if (stepDist < 1 || stepDist > 2)
                    {
                        continue;
                    }
                    Cell c = new(oldCenter.X + dx, oldCenter.Y + dy);
                    if (!floorSet.Contains(c) || forbidden.Contains(c))
                    {
                        continue;
                    }
                    if (avoidCorridorStack && corridorMechs >= 2 && IsNearSet(c, staticPath, 1))
                    {
                        continue;
                    }
                    int d = Math.Abs(c.X - targetCell.X) + Math.Abs(c.Y - targetCell.Y);
                    if (d < bestDist)
                    {
                        bestDist = d;
                        candidates.Clear();
                        candidates.Add(c);
                    }
                    else if (d == bestDist)
                    {
                        candidates.Add(c);
                    }
                }
            }
            if (candidates.Count > 0)
            {
                newCenter = candidates[rng.NextInt(candidates.Count)];
            }
        }
        else if (mode < 82)
        {
            // 直接贴到路线目标格（距离 0 或 1），立造遮挡或抢门窗
            var near = CollectValidMechNeighbors(targetCell, 0, 2, floorSet, forbidden);
            if (avoidCorridorStack && corridorMechs >= 2)
            {
                var offPath = FilterNotNearSet(near, staticPath, 1);
                if (offPath.Count > 0)
                {
                    near = offPath;
                }
            }
            if (near.Count > 0)
            {
                newCenter = near[rng.NextInt(near.Count)];
            }
        }
        else
        {
            // 随机 1 格微移
            var near = CollectValidMechNeighbors(oldCenter, 1, 1, floorSet, forbidden);
            if (near.Count > 0)
            {
                newCenter = near[rng.NextInt(near.Count)];
            }
        }

        int interval = Math.Max(1, spec.GrowthInterval);
        int arrivePulse = Math.Max(1, (Math.Max(1, arriveStep) - 1) / interval + 1);
        int coverLv = MechanicShapes.CoverLevel(targetCell - newCenter);
        int phaseJitter = rng.NextInt(10) switch
        {
            < 6 => 0,
            < 8 => -1,
            _ => 1,
        };
        int alignedLevel = Math.Clamp(
            coverLv - arrivePulse + phaseJitter,
            MinMechInitialLevel,
            Math.Min(1, spec.MechanismCap));

        Cell savedCenter = spec.MechCenters[mechIdx];
        int savedLevel = spec.MechInitialLevels[mechIdx];
        spec.MechCenters[mechIdx] = newCenter;
        spec.MechInitialLevels[mechIdx] = alignedLevel;

        if (CountCoverCells(spec) > MaxCoverCells)
        {
            spec.MechCenters[mechIdx] = savedCenter;
            spec.MechInitialLevels[mechIdx] = savedLevel;
            return false;
        }
        return !newCenter.Equals(savedCenter) || alignedLevel != savedLevel;
    }

    /// <summary>2. 花丛节奏收紧（~18%）：调 initial_level ±1 或 GrowthInterval ±1。</summary>
    private static bool MutateFlowerTimingTighten(
        LevelSpec spec, EvalCandidate parent, DeterministicRng rng)
    {
        if (spec.MechCenters.Count == 0 || rng.NextInt(100) < 25)
        {
            int delta = rng.NextInt(100) < 60 ? -1 : 1;
            int nextInterval = Math.Clamp(spec.GrowthInterval + delta, 4, 7);
            if (nextInterval == spec.GrowthInterval)
            {
                nextInterval = Math.Clamp(spec.GrowthInterval - delta, 4, 7);
            }
            if (nextInterval == spec.GrowthInterval)
            {
                return false;
            }
            spec.GrowthInterval = nextInterval;
            return true;
        }

        int idx = rng.NextInt(spec.MechCenters.Count);
        if (parent.Trace.ActiveMechIndices.Count > 0 && rng.NextInt(100) < 65)
        {
            // 优先收紧已经参与交互的花丛，逼出紧度
            int pick = rng.NextInt(parent.Trace.ActiveMechIndices.Count);
            int k = 0;
            foreach (int a in parent.Trace.ActiveMechIndices)
            {
                if (k++ == pick && a < spec.MechCenters.Count)
                {
                    idx = a;
                    break;
                }
            }
        }

        int stepDelta = rng.NextInt(100) < 68 ? 1 : -1;
        int capLimit = Math.Min(MaxMechInitialLevel, spec.MechanismCap);
        int cur = spec.MechInitialLevels[idx];
        int next = Math.Clamp(cur + stepDelta, MinMechInitialLevel, capLimit);
        if (next == cur)
        {
            next = Math.Clamp(cur - stepDelta, MinMechInitialLevel, capLimit);
        }
        if (next == cur)
        {
            return false;
        }
        spec.MechInitialLevels[idx] = next;
        return true;
    }

    /// <summary>3. 新增或重定位花丛（~11%）：沿路线中段放花，或重定位不活跃花丛。</summary>
    private static bool MutateAddOrReplaceFlower(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        var floorSet = new HashSet<Cell>(spec.Floor);
        bool avoidCorridorStack = parent.Metrics.GreedyPassedCount > 0;
        HashSet<Cell> staticPath = avoidCorridorStack ? ComputeStaticShortestPath(spec) : null;
        int corridorMechs = avoidCorridorStack ? CountMechsNearPath(spec, staticPath, excludeMechIdx: -1) : 0;

        (Cell targetCell, int arriveStep) = PickMidRouteTarget(
            parent.Trace, spec, rng, avoidCorridorStack && corridorMechs >= 2 ? staticPath : null);
        int interval = Math.Max(1, spec.GrowthInterval);
        int arrivePulse = Math.Max(1, (Math.Max(1, arriveStep) - 1) / interval + 1);

        bool canAdd = spec.MechCenters.Count < profile.MaxMechs;
        bool hasInactive = spec.MechCenters.Count > parent.Trace.ActiveMechIndices.Count;

        if (canAdd && (!hasInactive || rng.NextInt(100) < 65))
        {
            var forbidden = BuildMechForbiddenSet(spec, excludeMechIdx: -1);
            var candidates = CollectValidMechNeighbors(targetCell, 0, 2, floorSet, forbidden);
            if (avoidCorridorStack && corridorMechs >= 2)
            {
                var offPath = FilterNotNearSet(candidates, staticPath, 1);
                if (offPath.Count > 0)
                {
                    candidates = offPath;
                }
            }
            if (candidates.Count == 0)
            {
                return false;
            }
            Cell chosen = candidates[rng.NextInt(candidates.Count)];
            int coverLv = MechanicShapes.CoverLevel(targetCell - chosen);
            int initLv = Math.Clamp(
                coverLv - arrivePulse,
                MinMechInitialLevel,
                Math.Min(1, spec.MechanismCap));

            spec.MechCenters.Add(chosen);
            spec.MechInitialLevels.Add(initLv);
            if (CountCoverCells(spec) > MaxCoverCells)
            {
                spec.MechCenters.RemoveAt(spec.MechCenters.Count - 1);
                spec.MechInitialLevels.RemoveAt(spec.MechInitialLevels.Count - 1);
                return false;
            }
            return true;
        }

        if (spec.MechCenters.Count == 0)
        {
            return false;
        }

        int replaceIdx = PickMechPreferInactive(spec, parent.Trace, rng);
        int replCorridorMechs = avoidCorridorStack
            ? CountMechsNearPath(spec, staticPath, excludeMechIdx: replaceIdx)
            : 0;
        var forbiddenReplace = BuildMechForbiddenSet(spec, excludeMechIdx: replaceIdx);
        var replCands = CollectValidMechNeighbors(targetCell, 0, 2, floorSet, forbiddenReplace);
        if (avoidCorridorStack && replCorridorMechs >= 2)
        {
            var offPath = FilterNotNearSet(replCands, staticPath, 1);
            if (offPath.Count > 0)
            {
                replCands = offPath;
            }
        }
        if (replCands.Count == 0)
        {
            return false;
        }
        Cell newPos = replCands[rng.NextInt(replCands.Count)];
        int newCoverLv = MechanicShapes.CoverLevel(targetCell - newPos);
        int newInitLv = Math.Clamp(
            newCoverLv - arrivePulse,
            MinMechInitialLevel,
            Math.Min(1, spec.MechanismCap));

        Cell oldPos = spec.MechCenters[replaceIdx];
        int oldLv = spec.MechInitialLevels[replaceIdx];
        spec.MechCenters[replaceIdx] = newPos;
        spec.MechInitialLevels[replaceIdx] = newInitLv;
        if (CountCoverCells(spec) > MaxCoverCells)
        {
            spec.MechCenters[replaceIdx] = oldPos;
            spec.MechInitialLevels[replaceIdx] = oldLv;
            return false;
        }
        return !newPos.Equals(oldPos) || newInitLv != oldLv;
    }
}
