using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>
/// FlowerEvolutionGenerator 的机关 B（凋谢阻挡花丛）扩展部分（partial）。
/// 严格限定于 ActId &gt;= 2：Act 1 零改动、零 B 格、零适应度偏移。
/// 包含：骨架放置、清理校验、路线引导变异、反事实（移除全部 B）、适应度激励与死 B 剪枝。
/// </summary>
public static partial class FlowerEvolutionGenerator
{
    private const int MaxWiltingCells = 6;

    private static (int MinB, int MaxB) WiltingBoundsForTier(string tier, bool isCombo = false, bool hasA1 = false)
    {
        if (hasA1)
        {
            return (2, MaxWiltingCells);
        }
        if (isCombo)
        {
            return tier switch
            {
                "easy" => (1, 1),
                "normal" => (1, 2),
                "hard" => (1, 2),
                "expert" => (2, 3),
                _ => (1, 2),
            };
        }
        return tier switch
        {
            "easy" => (1, 2),
            "normal" => (2, 3),
            "hard" => (2, 4),
            "expert" => (3, 5),
            _ => (2, 3),
        };
    }

    /// <summary>计算所有可走格（排除 S/E）中会被至少一朵常规花丛覆盖的格及其最早 coverStep。</summary>
    private static Dictionary<Cell, int> ComputeCoveredWalkable(LevelSpec spec)
    {
        var result = new Dictionary<Cell, int>();
        if (spec == null || spec.MechCenters.Count == 0)
        {
            return result;
        }
        var walkable = BuildWalkableSet(spec);
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
        for (int m = 0; m < spec.MechCenters.Count; m++)
        {
            Cell center = spec.MechCenters[m];
            int initLv = m < spec.MechInitialLevels.Count ? spec.MechInitialLevels[m] : 0;
            for (int dy = -2; dy <= 2; dy++)
            {
                for (int dx = -2; dx <= 2; dx++)
                {
                    Cell c = new(center.X + dx, center.Y + dy);
                    if (c.Equals(spec.Spawn) || c.Equals(spec.Goal) || !walkable.Contains(c))
                    {
                        continue;
                    }
                    int lv = MechanicShapes.CoverLevel(new Cell(dx, dy));
                    if (lv > cap)
                    {
                        continue;
                    }
                    int coverStep = Math.Max(0, lv - initLv);
                    if (!result.TryGetValue(c, out int existing) || coverStep < existing)
                    {
                        result[c] = coverStep;
                    }
                }
            }
        }
        return result;
    }

    private static void PlaceInitialWiltingCells(
        LevelSpec spec, TierProfile profile, DeterministicRng rng, bool isCombo = false)
    {
        spec.WiltingCells.Clear();
        Dictionary<Cell, int> covered = ComputeCoveredWalkable(spec);
        if (covered.Count == 0)
        {
            return;
        }
        (int minB, int maxB) = WiltingBoundsForTier(profile.Name, isCombo, spec.TriggeredBlooms.Count > 0);
        int targetB = minB + (maxB > minB ? rng.NextInt(maxB - minB + 1) : 0);

        var walkable = BuildWalkableSet(spec);
        var foodSet = new HashSet<Cell>(spec.Foods);
        foreach (KeySpec k in spec.Keys) foodSet.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) foodSet.Add(d.Cell);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) foodSet.Add(tb.Trigger);
        }
        var mechSet = new HashSet<Cell>(spec.MechCenters);
        var staticPath = ComputeStaticShortestPath(spec);

        var pool = new List<Cell>(covered.Keys);
        pool.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));

        var chosen = new List<Cell>();
        for (int k = 0; k < targetB; k++)
        {
            Cell best = default;
            double bestScore = double.NegativeInfinity;
            bool found = false;
            foreach (Cell c in pool)
            {
                if (chosen.Contains(c) || foodSet.Contains(c) || mechSet.Contains(c))
                {
                    continue;
                }
                int deg = WalkableDegree(c, walkable);
                int coverStep = covered[c];
                double sc = 0.0;
                if (deg <= 2) sc += 8.0;
                else if (deg == 3) sc += 3.0;
                if (coverStep <= 2) sc += 6.0;
                else if (coverStep <= 4) sc += 3.0;
                if (staticPath.Contains(c)) sc += 5.0;
                else if (IsAdjacentToSet(c, staticPath)) sc += 3.0;
                int distSpawn = Math.Abs(c.X - spec.Spawn.X) + Math.Abs(c.Y - spec.Spawn.Y);
                if (distSpawn <= 1) sc -= 6.0;
                if (chosen.Count > 0)
                {
                    bool wellSpaced = true;
                    foreach (Cell prev in chosen)
                    {
                        if (Math.Abs(c.X - prev.X) + Math.Abs(c.Y - prev.Y) < 2)
                        {
                            wellSpaced = false;
                            break;
                        }
                    }
                    if (wellSpaced) sc += 2.0;
                }
                sc += rng.NextDouble() * 2.5;
                if (!found || sc > bestScore)
                {
                    bestScore = sc;
                    best = c;
                    found = true;
                }
            }
            if (!found)
            {
                break;
            }
            chosen.Add(best);
        }
        spec.WiltingCells.AddRange(chosen);
    }

    private static void SanitizeWiltingCells(LevelSpec spec)
    {
        if (spec == null || spec.WiltingCells.Count == 0)
        {
            return;
        }
        Dictionary<Cell, int> covered = ComputeCoveredWalkable(spec);
        var foodSet = new HashSet<Cell>(spec.Foods);
        foreach (KeySpec k in spec.Keys) foodSet.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) foodSet.Add(d.Cell);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) foodSet.Add(tb.Trigger);
        }
        var seen = new HashSet<Cell>();
        var kept = new List<Cell>(spec.WiltingCells.Count);
        for (int i = 0; i < spec.WiltingCells.Count; i++)
        {
            Cell c = spec.WiltingCells[i];
            if (kept.Count >= MaxWiltingCells)
            {
                break;
            }
            if (!covered.ContainsKey(c) || foodSet.Contains(c) || c.Equals(spec.Spawn) || c.Equals(spec.Goal))
            {
                continue;
            }
            if (seen.Add(c))
            {
                kept.Add(c);
            }
        }
        spec.WiltingCells.Clear();
        spec.WiltingCells.AddRange(kept);
    }

    private static bool MutateWilting(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng, bool isCombo = false)
    {
        (int minB, int maxB) = WiltingBoundsForTier(profile.Name, isCombo);
        Dictionary<Cell, int> covered = ComputeCoveredWalkable(spec);
        if (covered.Count == 0)
        {
            return false;
        }
        int roll = rng.NextInt(100);
        if (roll < 55)
        {
            return MutateAddOrShiftWilting(spec, parent, covered, maxB, rng);
        }
        if (roll < 85 && spec.WiltingCells.Count > 0 && spec.MechCenters.Count > 0)
        {
            return MutateAlignFlowerOntoWilting(spec, parent, rng);
        }
        if (spec.WiltingCells.Count > minB)
        {
            for (int i = spec.WiltingCells.Count - 1; i >= 0; i--)
            {
                if (!parent.Trace.ActiveWiltingCells.Contains(spec.WiltingCells[i]))
                {
                    spec.WiltingCells.RemoveAt(i);
                    return true;
                }
            }
        }
        return MutateAddOrShiftWilting(spec, parent, covered, maxB, rng);
    }

    private static bool MutateAddOrShiftWilting(
        LevelSpec spec, EvalCandidate parent, Dictionary<Cell, int> covered, int maxB, DeterministicRng rng)
    {
        var walkable = BuildWalkableSet(spec);
        var existing = new HashSet<Cell>(spec.WiltingCells);
        var foodSet = new HashSet<Cell>(spec.Foods);
        foreach (KeySpec k in spec.Keys) foodSet.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) foodSet.Add(d.Cell);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) foodSet.Add(tb.Trigger);
        }
        var mechSet = new HashSet<Cell>(spec.MechCenters);

        var candidates = new List<(Cell Cell, double Score)>();
        foreach (KeyValuePair<Cell, int> kv in covered)
        {
            Cell c = kv.Key;
            if (existing.Contains(c) || foodSet.Contains(c) || mechSet.Contains(c))
            {
                continue;
            }
            double sc = 0.0;
            if (parent.Trace.Visited.Contains(c)) sc += 8.0;
            int deg = WalkableDegree(c, walkable);
            if (deg <= 2) sc += 6.0;
            else if (deg == 3) sc += 2.0;
            if (kv.Value <= 2) sc += 4.0;
            else if (kv.Value <= 4) sc += 2.0;
            sc += rng.NextDouble() * 3.0;
            candidates.Add((c, sc));
        }
        if (candidates.Count == 0)
        {
            return false;
        }
        candidates.Sort((a, b) => b.Score.CompareTo(a.Score));
        int pickIdx = rng.NextInt(Math.Min(3, candidates.Count));
        Cell target = candidates[pickIdx].Cell;

        if (spec.WiltingCells.Count < maxB)
        {
            spec.WiltingCells.Add(target);
            return true;
        }
        // 已达上限：替换一个不活跃的 B 格
        for (int i = 0; i < spec.WiltingCells.Count; i++)
        {
            if (!parent.Trace.ActiveWiltingCells.Contains(spec.WiltingCells[i]))
            {
                spec.WiltingCells[i] = target;
                return true;
            }
        }
        int replaceIdx = rng.NextInt(spec.WiltingCells.Count);
        spec.WiltingCells[replaceIdx] = target;
        return true;
    }

    private static bool MutateAlignFlowerOntoWilting(
        LevelSpec spec, EvalCandidate parent, DeterministicRng rng)
    {
        Cell b = spec.WiltingCells[rng.NextInt(spec.WiltingCells.Count)];
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
        int interval = Math.Max(1, spec.GrowthInterval);
        int firstStep = parent.Trace.FirstStep.TryGetValue(b, out int st) ? st : Math.Max(2, interval);
        int maxCoverStep = Math.Max(0, (firstStep - 1) / interval);

        var coveringMechs = new List<(int Idx, int Lv)>();
        for (int m = 0; m < spec.MechCenters.Count; m++)
        {
            int lv = MechanicShapes.CoverLevel(b - spec.MechCenters[m]);
            if (lv <= cap)
            {
                coveringMechs.Add((m, lv));
            }
        }
        if (coveringMechs.Count == 0)
        {
            return false;
        }
        (int mechIdx, int coverLv) = coveringMechs[rng.NextInt(coveringMechs.Count)];
        int targetInitLv = Math.Clamp(coverLv - maxCoverStep, MinMechInitialLevel, Math.Min(1, cap));
        if (spec.MechInitialLevels[mechIdx] == targetInitLv)
        {
            int nudged = Math.Clamp(targetInitLv + 1, MinMechInitialLevel, Math.Min(1, cap));
            if (nudged == targetInitLv) return false;
            spec.MechInitialLevels[mechIdx] = nudged;
            return true;
        }
        spec.MechInitialLevels[mechIdx] = targetInitLv;
        return true;
    }

    private static void RunWiltingCounterfactual(
        LevelSpec spec,
        int fullSteps,
        int cfBudget,
        RuleState state,
        ExactBfsSolver solver,
        FlowerEvolutionMetrics metrics,
        Func<bool> cancelled)
    {
        if (spec.WiltingCells.Count == 0 || metrics.WiltingBlocks <= 0 || (cancelled != null && cancelled()))
        {
            return;
        }
        LevelSpec noB = CloneSpec(spec);
        noB.WiltingCells.Clear();
        state.EnableShield = true;
        state.Setup(noB);
        state.Start();
        var cfOpts = new SearchOptions
        {
            EnableShield = true,
            MaxCutCells = -1,
            IgnoreTrace = true,
            Cancelled = cancelled,
        };
        SearchReport rep = solver.SolveAStarReport(state, cfBudget, cfOpts);
        if (rep.Status == "UNSOLVABLE")
        {
            metrics.WiltingHardRequired = true;
            metrics.WiltingNecessary = true;
        }
        else if (rep.Status == "SOLVABLE")
        {
            metrics.WiltingNecessary = rep.Steps >= fullSteps + 2;
        }
        else if (rep.LowerBound >= fullSteps + 2)
        {
            metrics.WiltingNecessary = true;
        }
    }

    private static double ComputeWiltingFitness(
        LevelSpec spec, FlowerEvolutionMetrics m, TierProfile p, bool useB)
    {
        if (!useB)
        {
            return 0.0;
        }
        if (spec.WiltingCells.Count == 0)
        {
            return -65.0;
        }
        double score = 0.0;
        score += Math.Min(m.WiltingBlocks, 4) * 9.0;
        score += Math.Min(m.WiltingPreservedThenStepped, 3) * 18.0;
        score += Math.Min(m.WiltingStepped, 3) * 5.0;
        if (m.WiltingNecessary)
        {
            score += p.Name is "hard" or "expert" ? 55.0 : 38.0;
        }
        if (m.WiltingHardRequired)
        {
            score += p.Name is "hard" or "expert" ? 45.0 : 28.0;
        }
        int activeB = Math.Min(spec.WiltingCells.Count, Math.Max(m.WiltingBlocks > 0 ? 1 : 0, m.WiltingStepped));
        int inactiveB = Math.Max(0, spec.WiltingCells.Count - activeB);
        score -= inactiveB * 14.0;
        return score;
    }

    private static EvalCandidate PruneDeadWiltingCells(
        EvalCandidate current,
        TierProfile profile,
        FlowerEvolutionOptions options,
        MechanicLoadout loadout,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        for (int i = current.Spec.WiltingCells.Count - 1;
            i >= 0 && current.Spec.WiltingCells.Count > 1;
            i--)
        {
            if (cancelled != null && cancelled())
            {
                break;
            }
            if (current.Trace.ActiveWiltingCells.Contains(current.Spec.WiltingCells[i]))
            {
                continue;
            }
            LevelSpec prunedSpec = CloneSpec(current.Spec);
            prunedSpec.WiltingCells.RemoveAt(i);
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
