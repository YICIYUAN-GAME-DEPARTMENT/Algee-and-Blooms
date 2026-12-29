using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>
/// FlowerEvolutionGenerator 的机关 A1（一次性踩踏绽放花）扩展部分（partial）。
/// 包含：骨架放置、合法性清理、路线引导变异、反事实（清空全部 A1）、适应度激励与冗余组剪枝。
/// </summary>
public static partial class FlowerEvolutionGenerator
{
    private const int MaxTriggeredBlooms = 2;
    private const int MaxTotalTriggeredCells = 24;

    /// <summary>计算单个 A1 绽放项在当前棋盘可覆盖的有效格列表（排除 Spawn/Goal 与不可走格）。</summary>
    private static int CountTriggeredCells(
        HashSet<Cell> walkable, Cell spawn, Cell goal, Cell center, int level)
    {
        int clamped = Math.Clamp(level, 0, 2);
        int count = 0;
        for (int dy = -2; dy <= 2; dy++)
        {
            for (int dx = -2; dx <= 2; dx++)
            {
                if (MechanicShapes.CoverLevel(new Cell(dx, dy)) > clamped)
                {
                    continue;
                }
                Cell c = new(center.X + dx, center.Y + dy);
                if (c.Equals(spawn) || c.Equals(goal) || !walkable.Contains(c))
                {
                    continue;
                }
                count++;
            }
        }
        return count;
    }

    private static int CountTotalTriggeredCells(LevelSpec spec)
    {
        if (spec == null || spec.TriggeredBlooms == null || spec.TriggeredBlooms.Count == 0)
        {
            return 0;
        }
        var walkable = BuildWalkableSet(spec);
        int total = 0;
        for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
        {
            TriggeredBloomSpec tb = spec.TriggeredBlooms[i];
            if (tb != null)
            {
                total += CountTriggeredCells(walkable, spec.Spawn, spec.Goal, tb.Center, tb.Level);
            }
        }
        return total;
    }

    private static HashSet<Cell> BuildTriggerForbiddenSet(LevelSpec spec, int excludeIdx)
    {
        var forbidden = new HashSet<Cell>(spec.Foods)
        {
            spec.Spawn,
            spec.Goal,
        };
        foreach (Cell b in spec.WiltingCells) forbidden.Add(b);
        foreach (KeySpec k in spec.Keys) forbidden.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) forbidden.Add(d.Cell);
        for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
        {
            if (i != excludeIdx && spec.TriggeredBlooms[i] != null)
            {
                forbidden.Add(spec.TriggeredBlooms[i].Trigger);
            }
        }
        return forbidden;
    }

    private static void PlaceInitialTriggeredBlooms(
        LevelSpec spec, TierProfile profile, DeterministicRng rng, bool isCombo)
    {
        spec.TriggeredBlooms.Clear();
        var walkable = BuildWalkableSet(spec);
        if (walkable.Count < 8)
        {
            return;
        }

        int targetCount = isCombo
            ? 1
            : (profile.Name is "hard" or "expert" && rng.NextInt(100) < 45 ? 2 : 1);

        var staticPath = ComputeStaticShortestPath(spec);
        var pathDist = ComputeStaticDistMap(walkable, spec.Spawn);
        var goalDist = ComputeStaticDistMap(walkable, spec.Goal);
        int totalCells = 0;

        for (int g = 0; g < targetCount; g++)
        {
            var triggerForbidden = BuildTriggerForbiddenSet(spec, excludeIdx: -1);
            var triggerCands = new List<(Cell Cell, double Score)>();
            foreach (Cell c in walkable)
            {
                if (triggerForbidden.Contains(c))
                {
                    continue;
                }
                if (!pathDist.TryGetValue(c, out int ds) || ds < 1)
                {
                    continue;
                }
                int dg = goalDist.TryGetValue(c, out int dv) ? dv : 99;
                if (dg < 2)
                {
                    continue;
                }
                double sc = 0.0;
                if (staticPath.Contains(c)) sc += 7.0;
                else if (IsAdjacentToSet(c, staticPath)) sc += 4.5;
                int deg = WalkableDegree(c, walkable);
                if (deg <= 2) sc += 3.5;
                // 偏向中前段踩板，让爆点有时间影响后续路线
                if (ds >= 2 && ds <= Math.Max(4, spec.InitialMaxLen)) sc += 3.0;
                sc += rng.NextDouble() * 3.0;
                triggerCands.Add((c, sc));
            }
            if (triggerCands.Count == 0)
            {
                break;
            }
            triggerCands.Sort((a, b) => b.Score.CompareTo(a.Score));
            Cell chosenTrigger = triggerCands[rng.NextInt(Math.Min(4, triggerCands.Count))].Cell;

            int level = profile.Name is "hard" or "expert" && !isCombo && targetCount == 1 && rng.NextInt(100) < 20
                ? 2
                : (rng.NextInt(100) < 70 ? 1 : 0);

            Cell chosenCenter = PickInitialA1Center(
                spec, walkable, staticPath, pathDist, goalDist, chosenTrigger, level, rng,
                out int covCount);
            if (covCount == 0 || totalCells + covCount > MaxTotalTriggeredCells)
            {
                if (level > 0)
                {
                    level = 0;
                    chosenCenter = PickInitialA1Center(
                        spec, walkable, staticPath, pathDist, goalDist, chosenTrigger, level, rng,
                        out covCount);
                }
                if (covCount == 0 || totalCells + covCount > MaxTotalTriggeredCells)
                {
                    continue;
                }
            }

            spec.TriggeredBlooms.Add(new TriggeredBloomSpec
            {
                Trigger = chosenTrigger,
                Center = chosenCenter,
                Level = level,
            });
            totalCells += covCount;
        }
    }

    private static Cell PickInitialA1Center(
        LevelSpec spec,
        HashSet<Cell> walkable,
        HashSet<Cell> staticPath,
        Dictionary<Cell, int> spawnDist,
        Dictionary<Cell, int> goalDist,
        Cell trigger,
        int level,
        DeterministicRng rng,
        out int bestCount)
    {
        bestCount = 0;
        var resourceTargets = new HashSet<Cell>(spec.Foods);
        foreach (KeySpec k in spec.Keys)
        {
            resourceTargets.Add(k.Cell);
        }

        // 50% 偏好威胁资源（孕育 precollect），50% 偏好阻塞后半段咽喉（孕育 body_hole / 绕道）
        bool preferResource = resourceTargets.Count > 0 && rng.NextInt(100) < 50;
        var cands = new List<(Cell Cell, double Score, int Count)>();

        foreach (Cell c in walkable)
        {
            if (c.Equals(spec.Spawn) || c.Equals(spec.Goal) || c.Equals(trigger))
            {
                continue;
            }
            int cnt = CountTriggeredCells(walkable, spec.Spawn, spec.Goal, c, level);
            if (cnt == 0)
            {
                continue;
            }
            int tDist = Math.Abs(c.X - trigger.X) + Math.Abs(c.Y - trigger.Y);
            double sc = 0.0;
            if (preferResource)
            {
                if (resourceTargets.Contains(c)) sc += 12.0;
                else if (IsAdjacentToSet(c, resourceTargets)) sc += 8.0;
            }
            else
            {
                if (staticPath.Contains(c)) sc += 9.0;
                else if (IsAdjacentToSet(c, staticPath)) sc += 5.0;
                int deg = WalkableDegree(c, walkable);
                if (deg <= 2) sc += 5.0;
                if (goalDist.TryGetValue(c, out int dg) && dg <= 4) sc += 4.0;
            }
            if (tDist <= 1) sc -= 8.0; // 避免踩中立刻原地压死，留出 detour / body-hole 余地
            else if (tDist >= 2 && tDist <= 5) sc += 3.0;
            if (spawnDist.TryGetValue(c, out int ds) && ds >= 2) sc += 1.5;
            sc += rng.NextDouble() * 3.0;
            cands.Add((c, sc, cnt));
        }

        if (cands.Count == 0)
        {
            return Cell.Zero;
        }
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        int pick = rng.NextInt(Math.Min(4, cands.Count));
        bestCount = cands[pick].Count;
        return cands[pick].Cell;
    }

    private static Dictionary<Cell, int> ComputeStaticDistMap(HashSet<Cell> walkable, Cell origin)
    {
        var dist = new Dictionary<Cell, int>();
        if (!walkable.Contains(origin))
        {
            return dist;
        }
        dist[origin] = 0;
        var q = new Queue<Cell>();
        q.Enqueue(origin);
        while (q.Count > 0)
        {
            Cell cur = q.Dequeue();
            int nextD = dist[cur] + 1;
            for (int i = 0; i < Dirs4.Length; i++)
            {
                Cell n = cur + Dirs4[i];
                if (walkable.Contains(n) && !dist.ContainsKey(n))
                {
                    dist[n] = nextD;
                    q.Enqueue(n);
                }
            }
        }
        return dist;
    }

    private static void SanitizeTriggeredBlooms(LevelSpec spec)
    {
        if (spec == null || spec.TriggeredBlooms == null || spec.TriggeredBlooms.Count == 0)
        {
            return;
        }
        var floorSet = new HashSet<Cell>(spec.Floor);
        var obstacleSet = new HashSet<Cell>(spec.Obstacles);
        var walkable = BuildWalkableSet(spec);
        var foodSet = new HashSet<Cell>(spec.Foods);
        var wiltSet = new HashSet<Cell>(spec.WiltingCells);
        var keySet = new HashSet<Cell>();
        foreach (KeySpec k in spec.Keys) keySet.Add(k.Cell);
        var doorSet = new HashSet<Cell>();
        foreach (DoorSpec d in spec.Doors) doorSet.Add(d.Cell);

        var seenTriggers = new HashSet<Cell>();
        var kept = new List<TriggeredBloomSpec>(spec.TriggeredBlooms.Count);
        int totalCells = 0;

        for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
        {
            if (kept.Count >= MaxTriggeredBlooms)
            {
                break;
            }
            TriggeredBloomSpec tb = spec.TriggeredBlooms[i];
            if (tb == null)
            {
                continue;
            }
            Cell trig = tb.Trigger;
            Cell center = tb.Center;
            if (!walkable.Contains(trig) || trig.Equals(spec.Spawn) || trig.Equals(spec.Goal)
                || foodSet.Contains(trig) || wiltSet.Contains(trig)
                || keySet.Contains(trig) || doorSet.Contains(trig)
                || !seenTriggers.Add(trig))
            {
                continue;
            }
            if (!floorSet.Contains(center) || obstacleSet.Contains(center)
                || center.Equals(spec.Spawn) || center.Equals(spec.Goal))
            {
                continue;
            }
            int lv = Math.Clamp(tb.Level, 0, 2);
            int cnt = CountTriggeredCells(walkable, spec.Spawn, spec.Goal, center, lv);
            while (lv > 0 && (cnt == 0 || totalCells + cnt > MaxTotalTriggeredCells))
            {
                lv--;
                cnt = CountTriggeredCells(walkable, spec.Spawn, spec.Goal, center, lv);
            }
            if (cnt == 0 || totalCells + cnt > MaxTotalTriggeredCells)
            {
                continue;
            }
            kept.Add(new TriggeredBloomSpec { Trigger = trig, Center = center, Level = lv });
            totalCells += cnt;
        }
        spec.TriggeredBlooms.Clear();
        spec.TriggeredBlooms.AddRange(kept);
    }

    private static bool MutateTriggered(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng, bool isCombo)
    {
        var walkable = BuildWalkableSet(spec);
        if (spec.TriggeredBlooms.Count == 0)
        {
            PlaceInitialTriggeredBlooms(spec, profile, rng, isCombo);
            return spec.TriggeredBlooms.Count > 0;
        }

        int roll = rng.NextInt(100);
        if (roll < 30)
        {
            return MutateShiftA1Trigger(spec, parent, walkable, rng);
        }
        if (roll < 65)
        {
            return MutateShiftA1Center(spec, parent, walkable, rng);
        }
        if (roll < 80)
        {
            return MutateA1Level(spec, profile, walkable, rng, isCombo);
        }
        if (roll < 95)
        {
            return MutateAddOrReplaceA1(spec, parent, profile, walkable, rng, isCombo);
        }
        if (spec.TriggeredBlooms.Count > 1)
        {
            for (int i = spec.TriggeredBlooms.Count - 1; i >= 0; i--)
            {
                if (!parent.Trace.ActiveTriggeredIndices.Contains(i))
                {
                    spec.TriggeredBlooms.RemoveAt(i);
                    return true;
                }
            }
        }
        return MutateShiftA1Center(spec, parent, walkable, rng);
    }

    private static bool MutateShiftA1Trigger(
        LevelSpec spec, EvalCandidate parent, HashSet<Cell> walkable, DeterministicRng rng)
    {
        int idx = rng.NextInt(spec.TriggeredBlooms.Count);
        var forbidden = BuildTriggerForbiddenSet(spec, excludeIdx: idx);
        var cands = new List<(Cell Cell, double Score)>();
        foreach (Cell c in walkable)
        {
            if (forbidden.Contains(c) || c.Equals(spec.TriggeredBlooms[idx].Center))
            {
                continue;
            }
            double sc = 0.0;
            if (parent.Trace.Visited.Contains(c)) sc += 7.0;
            else if (IsAdjacentToSet(c, parent.Trace.Visited)) sc += 4.5;
            if (WalkableDegree(c, walkable) <= 2) sc += 3.0;
            sc += rng.NextDouble() * 3.0;
            cands.Add((c, sc));
        }
        if (cands.Count == 0)
        {
            return false;
        }
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        spec.TriggeredBlooms[idx].Trigger = cands[rng.NextInt(Math.Min(4, cands.Count))].Cell;
        return true;
    }

    private static bool MutateShiftA1Center(
        LevelSpec spec, EvalCandidate parent, HashSet<Cell> walkable, DeterministicRng rng)
    {
        int idx = rng.NextInt(spec.TriggeredBlooms.Count);
        TriggeredBloomSpec tb = spec.TriggeredBlooms[idx];
        var resourceTargets = new HashSet<Cell>(spec.Foods);
        foreach (KeySpec k in spec.Keys) resourceTargets.Add(k.Cell);
        var goalDist = ComputeStaticDistMap(walkable, spec.Goal);

        var cands = new List<(Cell Cell, double Score)>();
        foreach (Cell c in walkable)
        {
            if (c.Equals(spec.Spawn) || c.Equals(spec.Goal) || c.Equals(tb.Trigger) || c.Equals(tb.Center))
            {
                continue;
            }
            if (CountTriggeredCells(walkable, spec.Spawn, spec.Goal, c, tb.Level) == 0)
            {
                continue;
            }
            double sc = 0.0;
            if (parent.Trace.Visited.Contains(c)) sc += 8.0;
            if (resourceTargets.Contains(c)) sc += 10.0;
            else if (IsAdjacentToSet(c, resourceTargets)) sc += 5.0;
            if (WalkableDegree(c, walkable) <= 2) sc += 5.0;
            if (goalDist.TryGetValue(c, out int dg) && dg <= 3) sc += 4.0;
            sc += rng.NextDouble() * 3.0;
            cands.Add((c, sc));
        }
        if (cands.Count == 0)
        {
            return false;
        }
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        spec.TriggeredBlooms[idx].Center = cands[rng.NextInt(Math.Min(4, cands.Count))].Cell;
        return true;
    }

    private static bool MutateA1Level(
        LevelSpec spec, TierProfile profile, HashSet<Cell> walkable, DeterministicRng rng, bool isCombo)
    {
        int idx = rng.NextInt(spec.TriggeredBlooms.Count);
        TriggeredBloomSpec tb = spec.TriggeredBlooms[idx];
        int maxLv = profile.Name is "hard" or "expert" && !isCombo ? 2 : 1;
        int delta = rng.NextInt(100) < 60 ? 1 : -1;
        int next = Math.Clamp(tb.Level + delta, 0, maxLv);
        if (next == tb.Level)
        {
            next = Math.Clamp(tb.Level - delta, 0, maxLv);
        }
        if (next == tb.Level)
        {
            return false;
        }
        int saved = tb.Level;
        tb.Level = next;
        if (CountTotalTriggeredCells(spec) > MaxTotalTriggeredCells
            || CountTriggeredCells(walkable, spec.Spawn, spec.Goal, tb.Center, next) == 0)
        {
            tb.Level = saved;
            return false;
        }
        return true;
    }

    private static bool MutateAddOrReplaceA1(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, HashSet<Cell> walkable,
        DeterministicRng rng, bool isCombo)
    {
        int maxGroups = isCombo ? 1 : (profile.Name is "hard" or "expert" ? MaxTriggeredBlooms : 1);
        if (spec.TriggeredBlooms.Count < maxGroups)
        {
            var forbidden = BuildTriggerForbiddenSet(spec, excludeIdx: -1);
            var triggers = new List<Cell>();
            foreach (Cell c in walkable)
            {
                if (!forbidden.Contains(c)) triggers.Add(c);
            }
            if (triggers.Count == 0) return false;
            Cell trig = triggers[rng.NextInt(triggers.Count)];
            var staticPath = ComputeStaticShortestPath(spec);
            var spawnDist = ComputeStaticDistMap(walkable, spec.Spawn);
            var goalDist = ComputeStaticDistMap(walkable, spec.Goal);
            Cell center = PickInitialA1Center(
                spec, walkable, staticPath, spawnDist, goalDist, trig, 1, rng, out int cnt);
            if (cnt == 0 || CountTotalTriggeredCells(spec) + cnt > MaxTotalTriggeredCells)
            {
                center = PickInitialA1Center(
                    spec, walkable, staticPath, spawnDist, goalDist, trig, 0, rng, out cnt);
                if (cnt == 0 || CountTotalTriggeredCells(spec) + cnt > MaxTotalTriggeredCells)
                {
                    return false;
                }
                spec.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = trig, Center = center, Level = 0 });
                return true;
            }
            spec.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = trig, Center = center, Level = 1 });
            return true;
        }
        return MutateShiftA1Center(spec, parent, walkable, rng);
    }

    private static void RunTriggeredCounterfactual(
        LevelSpec spec,
        string fullRoute,
        int fullSteps,
        int cfBudget,
        RuleState state,
        ExactBfsSolver solver,
        FlowerEvolutionMetrics metrics,
        Func<bool> cancelled)
    {
        if (spec.TriggeredBlooms.Count == 0 || (cancelled != null && cancelled()))
        {
            return;
        }
        LevelSpec noA1 = CloneSpec(spec);
        noA1.TriggeredBlooms.Clear();
        state.EnableShield = true;
        state.Setup(noA1);
        state.Start();
        var cfOpts = new SearchOptions
        {
            EnableShield = true,
            MaxCutCells = -1,
            IncumbentRoute = fullRoute,
            IgnoreTrace = true,
            Cancelled = cancelled,
        };
        SearchReport rep = solver.SolveAStarReport(state, Math.Min(cfBudget, 35_000), cfOpts);
        if (rep.Status == "SOLVABLE")
        {
            metrics.TriggeredNecessary = rep.Steps <= fullSteps - 2;
        }
    }

    private static double ComputeTriggeredFitness(
        LevelSpec spec, FlowerEvolutionMetrics m, TierProfile p, bool useA1)
    {
        if (!useA1)
        {
            return 0.0;
        }
        if (spec.TriggeredBlooms.Count == 0)
        {
            return -45.0;
        }
        double scale = m.GreedyPassedCount == 0 ? 1.0 : 0.5;
        double score = 0.0;
        if (m.TriggeredNecessary)
        {
            score += (p.Name is "hard" or "expert" ? 58.0 : 36.0) * scale;
        }
        if (m.TriggeredActivated >= 1)
        {
            score += 16.0;
        }
        if (m.TriggeredBloomCells >= 1)
        {
            score += 10.0;
        }
        if (m.TriggeredBodyHole >= 1)
        {
            score += 32.0 * scale;
        }
        if (m.TriggeredNecessary && m.TriggeredActivated == 0)
        {
            score += 12.0; // 迫使玩家绕开踩板的威胁型 A1
        }
        if (!m.TriggeredNecessary && m.TriggeredActivated == 0)
        {
            score -= 18.0;
        }
        int inactive = Math.Max(0, spec.TriggeredBlooms.Count - m.ActiveTriggeredCount);
        score -= inactive * 10.0;
        return score;
    }

    private static EvalCandidate PruneDeadTriggeredBlooms(
        EvalCandidate current,
        TierProfile profile,
        FlowerEvolutionOptions options,
        MechanicLoadout loadout,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        for (int i = current.Spec.TriggeredBlooms.Count - 1;
            i >= 0 && current.Spec.TriggeredBlooms.Count > 1;
            i--)
        {
            if (cancelled != null && cancelled())
            {
                break;
            }
            if (current.Trace.ActiveTriggeredIndices.Contains(i))
            {
                continue;
            }
            LevelSpec prunedSpec = CloneSpec(current.Spec);
            prunedSpec.TriggeredBlooms.RemoveAt(i);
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
