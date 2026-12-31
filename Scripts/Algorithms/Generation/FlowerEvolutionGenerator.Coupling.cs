using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：跨机关因果耦合、局部空间重叠、谜题密度（PuzzleDensity）与疲劳度（Fatigue）动态软上限模型。
// 纯数据、无固定谜题模板；与 Difficulty 分离正交（Difficulty 衡量硬核深度，Fatigue 控制演化甜点区）。
public static partial class FlowerEvolutionGenerator
{
    private static void ComputeCouplingDensityAndFatigue(
        LevelSpec spec, RouteTrace trace, FlowerEvolutionMetrics m, TierProfile profile)
    {
        if (spec == null || m == null)
        {
            return;
        }

        var walkable = BuildWalkableSet(spec);

        // 1. A1 目标覆格威胁的关键资源数（钥匙 / 门 / 实际吃掉的花瓣）
        var a1TargetCells = new HashSet<Cell>();
        var a1ZoneCells = new HashSet<Cell>();
        if (spec.TriggeredBlooms != null && spec.TriggeredBlooms.Count > 0)
        {
            for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
            {
                TriggeredBloomSpec tb = spec.TriggeredBlooms[i];
                if (tb == null)
                {
                    continue;
                }
                a1ZoneCells.Add(tb.Trigger);
                int lv = Math.Clamp(tb.Level, 0, MechanicShapes.MaxLevel);
                for (int dy = -2; dy <= 2; dy++)
                {
                    for (int dx = -2; dx <= 2; dx++)
                    {
                        if (MechanicShapes.CoverLevel(new Cell(dx, dy)) > lv)
                        {
                            continue;
                        }
                        Cell c = new(tb.Center.X + dx, tb.Center.Y + dy);
                        if (c.Equals(spec.Spawn) || c.Equals(spec.Goal) || !walkable.Contains(c))
                        {
                            continue;
                        }
                        a1TargetCells.Add(c);
                        a1ZoneCells.Add(c);
                    }
                }
            }
        }

        int threatenedResources = 0;
        if (a1TargetCells.Count > 0)
        {
            var uneaten = trace != null && trace.UneatenFoods != null
                ? new HashSet<Cell>(trace.UneatenFoods)
                : new HashSet<Cell>();
            for (int i = 0; i < spec.Keys.Count; i++)
            {
                if (a1TargetCells.Contains(spec.Keys[i].Cell))
                {
                    threatenedResources++;
                }
            }
            for (int i = 0; i < spec.Doors.Count; i++)
            {
                if (a1TargetCells.Contains(spec.Doors[i].Cell))
                {
                    threatenedResources++;
                }
            }
            for (int i = 0; i < spec.Foods.Count; i++)
            {
                Cell f = spec.Foods[i];
                if (!uneaten.Contains(f) && a1TargetCells.Contains(f))
                {
                    threatenedResources++;
                }
            }
        }
        m.A1ThreatenedResourceCount = threatenedResources;

        // 2. 4 类活跃区（普通粉花 / B / A1 / C）两两局部重叠对数（共享格或曼哈顿距离 <= 2）
        var flowerZone = new HashSet<Cell>();
        if (spec.MechCenters.Count > 0)
        {
            int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
            for (int i = 0; i < spec.MechCenters.Count; i++)
            {
                Cell mc = spec.MechCenters[i];
                for (int dy = -2; dy <= 2; dy++)
                {
                    for (int dx = -2; dx <= 2; dx++)
                    {
                        if (MechanicShapes.CoverLevel(new Cell(dx, dy)) > cap)
                        {
                            continue;
                        }
                        Cell c = new(mc.X + dx, mc.Y + dy);
                        if (walkable.Contains(c) && !c.Equals(spec.Spawn) && !c.Equals(spec.Goal))
                        {
                            flowerZone.Add(c);
                        }
                    }
                }
            }
        }
        var bZone = new HashSet<Cell>(spec.WiltingCells);
        var cZone = new HashSet<Cell>();
        for (int i = 0; i < spec.Keys.Count; i++) cZone.Add(spec.Keys[i].Cell);
        for (int i = 0; i < spec.Doors.Count; i++) cZone.Add(spec.Doors[i].Cell);

        var zones = new[] { flowerZone, bZone, a1ZoneCells, cZone };
        int overlapPairs = 0;
        for (int i = 0; i < zones.Length; i++)
        {
            if (zones[i].Count == 0) continue;
            for (int j = i + 1; j < zones.Length; j++)
            {
                if (zones[j].Count == 0) continue;
                if (ZonesNear(zones[i], zones[j], 2))
                {
                    overlapPairs++;
                }
            }
        }
        m.LocalOverlapPairs = overlapPairs;

        // 3. 同时必要/生效的独立机制种类数（0..5）
        int necTypes = 0;
        if (m.ShieldNecessary || m.ShieldHardRequired) necTypes++;
        if (m.NoCutBlocked || m.ShortCutBlocked) necTypes++;
        if (m.WiltingNecessary || m.WiltingHardRequired || m.WiltingPreserveProven) necTypes++;
        if (m.TriggeredNecessary || m.A1BodyHoleProven || m.A1PrecollectProven) necTypes++;
        if (m.DoorNecessary || m.LockedDoorBlockProven || m.DelayedUnlockProven) necTypes++;
        m.NecessaryMechanicTypes = necTypes;

        // 4. 谜题密度（空间交互密度 × 步效密度 × 大图衰减系数）
        double interactions =
            Math.Min(m.Cuts, 14) * 1.1
            + Math.Min(m.ShieldPulses, 8) * 1.2
            + m.ActiveMechs * 1.0
            + m.TightMechs * 1.2
            + m.WiltingPreservedThenStepped * 1.5
            + m.TriggeredBodyHole * 1.8
            + m.DoorsCrossed * 1.2
            + m.DoorBlockedGrowthCount * 2.2
            + m.WiltingBlockedA1Count * 2.2
            + m.A1ThreatenedResourceCount * 1.4
            + m.LocalOverlapPairs * 0.9;

        int safeWalk = Math.Max(1, m.WalkableCells);
        int safeSteps = Math.Max(1, m.Steps);
        double spatialDensity = interactions / Math.Max(1.0, safeWalk / 14.0);
        double stepEfficiency = Math.Clamp(interactions / Math.Max(1.0, safeSteps / 7.5), 0.35, 1.80);
        double sizeFactor = (spec.Width > 20 || spec.Height > 20)
            ? 0.55
            : (m.WalkableCells > 105 ? 0.80 : 1.0);
        // 几何平均保持密度随交互量线性增长（典型区间 1.0..5.0），避免交互量被平方放大。
        m.PuzzleDensity = Math.Round(Math.Sqrt(spatialDensity * stepEfficiency) * sizeFactor, 2);

        // 5. 疲劳度（认知组合倍率 × 低密空跑倍率 + 重开非线性抬头 + 扫视杂音）
        int activeNewTypes = (spec.WiltingCells.Count > 0 ? 1 : 0)
            + (spec.TriggeredBlooms.Count > 0 ? 1 : 0)
            + (spec.Doors.Count > 0 ? 1 : 0);
        var distinctKeyIds = new HashSet<int>();
        for (int i = 0; i < spec.Doors.Count; i++)
        {
            distinctKeyIds.Add(spec.Doors[i].KeyId);
        }
        int extraPairs = Math.Max(0, spec.TriggeredBlooms.Count - 1)
            + Math.Max(0, distinctKeyIds.Count - 1);
        double mCombo = 1.0 + 0.20 * activeNewTypes + 0.08 * extraPairs
            + 0.06 * Math.Max(0, spec.Keys.Count - 1);
        double mBloat = stepEfficiency < 0.85
            ? Math.Clamp(1.0 + (0.85 - stepEfficiency) * 0.70, 1.0, 1.35)
            : (stepEfficiency > 1.20 ? 0.92 : 1.0);
        double pRestart = m.Steps > 45
            ? 0.25 * Math.Pow(m.Steps - 45, 1.2) * (1.0 + 0.08 * Math.Min(m.TightMechs, 4))
            : 0.0;
        int totalEntities = spec.MechCenters.Count + spec.WiltingCells.Count
            + spec.TriggeredBlooms.Count + spec.Doors.Count + spec.Keys.Count + spec.Foods.Count;
        double pClutter = (m.WalkableCells > 95 ? (m.WalkableCells - 95) * 0.25 : 0.0)
            + (spec.Width > 20 || spec.Height > 20 ? 15.0 : 0.0)
            + Math.Max(0, m.DeadFoods - 1) * 4.0
            + Math.Max(0, spec.Keys.Count - 2) * 3.0
            + Math.Max(0, totalEntities - 8) * 1.5;

        m.Fatigue = Math.Round(m.Steps * mCombo * mBloat + pRestart + pClutter, 1);
        m.FatigueSoftCap = profile.FatigueSoftCap;
    }

    private static bool ZonesNear(HashSet<Cell> a, HashSet<Cell> b, int maxManhattan)
    {
        HashSet<Cell> small = a.Count <= b.Count ? a : b;
        HashSet<Cell> large = a.Count <= b.Count ? b : a;
        foreach (Cell c in small)
        {
            if (large.Contains(c))
            {
                return true;
            }
        }
        foreach (Cell ca in small)
        {
            for (int dy = -maxManhattan; dy <= maxManhattan; dy++)
            {
                int rem = maxManhattan - Math.Abs(dy);
                for (int dx = -rem; dx <= rem; dx++)
                {
                    if (dx == 0 && dy == 0) continue;
                    if (large.Contains(new Cell(ca.X + dx, ca.Y + dy)))
                    {
                        return true;
                    }
                }
            }
        }
        return false;
    }

    private static double ComputeCouplingAndFatigueFitness(
        LevelSpec spec, FlowerEvolutionMetrics m, TierProfile p)
    {
        double coupScale = m.GreedyPassedCount == 0 ? 1.0 : 0.35;
        double score = 0.0;

        // 1. 跨机关因果耦合奖励
        score += Math.Min(m.DoorBlockedGrowthCount, 2) * 48.0 * coupScale;
        score += Math.Min(m.WiltingBlockedA1Count, 2) * 42.0 * coupScale;
        score += Math.Min(m.A1ThreatenedResourceCount, 3) * 22.0 * coupScale;
        score += Math.Min(m.LocalOverlapPairs, 4) * 14.0 * coupScale;

        double comboBonus = m.NecessaryMechanicTypes switch
        {
            2 => 35.0,
            3 => 85.0,
            >= 4 => 140.0,
            _ => 0.0,
        };
        score += comboBonus * coupScale;

        // 2. 谜题密度奖惩（鼓励短小精悍、压制又臭又长）
        if (p.Name is "hard" or "expert" && m.PuzzleDensity >= 2.0)
        {
            score += Math.Min(m.PuzzleDensity - 1.5, 4.5) * 18.0;
        }
        if (m.Steps >= 36 && m.PuzzleDensity < 1.25)
        {
            score -= 55.0;
        }
        else if (m.WalkableCells > 105 && m.PuzzleDensity < 1.70)
        {
            score -= 40.0;
        }

        // 3. 疲劳度动态软刹车（平滑递增，不硬拒绝；允许极致耦合略超甜点区）
        if (p.FatigueSoftCap > 0.0 && m.Fatigue > p.FatigueSoftCap)
        {
            double excess = m.Fatigue - p.FatigueSoftCap;
            double tier1Cap = p.FatigueSoftCap * 0.30;
            if (excess <= tier1Cap)
            {
                score -= excess * 1.8;
            }
            else
            {
                score -= tier1Cap * 1.8 + (excess - tier1Cap) * 3.5;
            }
        }

        // 尺寸红线双保险（IsSpecValid 已拦 >20×20，此处保留防御）
        if (spec.Width > 20 || spec.Height > 20)
        {
            score -= 120.0;
        }

        return score;
    }

    private static double ComputeKeyDoorFitness(
        LevelSpec spec, FlowerEvolutionMetrics m, TierProfile p, bool useC)
    {
        if (!useC)
        {
            return 0.0;
        }
        if (spec.Doors.Count == 0 || spec.Keys.Count == 0)
        {
            return -50.0;
        }
        double scale = m.GreedyPassedCount == 0 ? 1.0 : 0.5;
        double score = 0.0;
        if (m.DoorNecessary)
        {
            score += (p.Name is "hard" or "expert" ? 72.0 : 46.0) * scale;
        }
        if (m.DoorsCrossed >= 1)
        {
            score += 20.0;
        }
        if (m.KeysCollected >= 1)
        {
            score += 10.0;
        }
        if (m.DoorsCrossed >= 2)
        {
            score += 18.0;
        }
        if (m.DoorNecessary && m.NoCutBlocked)
        {
            score += 24.0;
        }
        int uncrossedDoors = Math.Max(0, spec.Doors.Count - m.DoorsCrossed);
        int uncollectedKeys = Math.Max(0, spec.Keys.Count - m.KeysCollected);
        score -= uncrossedDoors * 18.0;
        score -= uncollectedKeys * 12.0;
        return score;
    }

    private static EvalCandidate PruneDeadKeyDoors(
        EvalCandidate current,
        TierProfile profile,
        FlowerEvolutionOptions options,
        MechanicLoadout loadout,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        for (int i = current.Spec.Doors.Count - 1;
            i >= 0 && current.Spec.Doors.Count > 1;
            i--)
        {
            if (cancelled != null && cancelled())
            {
                break;
            }
            if (current.Trace.CrossedDoorCells.Contains(current.Spec.Doors[i].Cell))
            {
                continue;
            }
            LevelSpec prunedSpec = CloneSpec(current.Spec);
            int keyId = prunedSpec.Doors[i].KeyId;
            prunedSpec.Doors.RemoveAt(i);
            if (!prunedSpec.Doors.Exists(d => d.KeyId == keyId))
            {
                prunedSpec.Keys.RemoveAll(k => k.KeyId == keyId);
            }
            EvalCandidate eval = EvaluateCandidate(
                prunedSpec, current.Metrics.Topology, profile, options, loadout, state, solver,
                runCounterfactuals: true, cancelled, ref evalCounter);
            if (eval.Solvable
                && (!current.InBand || eval.InBand)
                && eval.Metrics.Fitness >= current.Metrics.Fitness - 0.5)
            {
                current = eval;
            }
        }
        return current;
    }
}
