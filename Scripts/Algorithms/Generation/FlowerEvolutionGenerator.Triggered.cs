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
    private const int MaxTotalTriggeredCells = 48;

    /// <summary>计算单个 A1 绽放项在当前棋盘可覆盖的有效格列表（排除 Spawn/Goal 与不可走格）。</summary>
    private static int CountTriggeredCells(
        HashSet<Cell> walkable, Cell spawn, Cell goal, Cell center, int level)
    {
        int clamped = Math.Clamp(level, 0, MechanicShapes.MaxLevel);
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
        // A1 踏板允许叠在 Food / Key 上（与 L11 同口径，逼出必经引爆）；仅禁 Spawn/Goal/B/Door/重复踏板。
        var forbidden = new HashSet<Cell>
        {
            spec.Spawn,
            spec.Goal,
        };
        foreach (Cell b in spec.WiltingCells) forbidden.Add(b);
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
        _ = profile;
        _ = isCombo;
        spec.TriggeredBlooms.Clear();
        var walkable = BuildWalkableSet(spec);
        if (walkable.Count < 8)
        {
            return;
        }

        // 组数与绽放等级和难度解耦：所有档位均可自然出现 1–2 组与 lv0..4（含大爆炸与连锁）
        int targetCount = rng.NextInt(100) < 48 ? 2 : 1;

        var staticPath = ComputeStaticShortestPath(spec);
        var pathDist = ComputeStaticDistMap(walkable, spec.Spawn);
        var goalDist = ComputeStaticDistMap(walkable, spec.Goal);
        var foodSet = new HashSet<Cell>(spec.Foods);
        var keySet = new HashSet<Cell>();
        foreach (KeySpec k in spec.Keys) keySet.Add(k.Cell);
        var flowerCover = ComputeCoveredWalkable(spec);
        int totalCells = 0;

        for (int g = 0; g < targetCount; g++)
        {
            var prevBlastCells = g > 0
                ? BuildA1BlastCells(walkable, spec.Spawn, spec.Goal, spec.TriggeredBlooms)
                : null;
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
                if (foodSet.Contains(c) || keySet.Contains(c)) sc += 10.0; // 优先叠在必经资源上（L11 口径）
                if (prevBlastCells != null && prevBlastCells.Contains(c)) sc += 11.0; // 优先孕育 A1->A1 连续大爆炸
                if (flowerCover.ContainsKey(c)) sc += 5.0; // 孕育粉花->A1 引信引爆
                if (staticPath.Contains(c)) sc += 7.0;
                else if (IsAdjacentToSet(c, staticPath)) sc += 4.5;
                int deg = WalkableDegree(c, walkable);
                if (deg <= 2) sc += 3.5;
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

            int lvRoll = rng.NextInt(100);
            int level = lvRoll < 10 ? 0 : lvRoll < 32 ? 1 : lvRoll < 60 ? 2 : lvRoll < 82 ? 3 : 4;

            Cell chosenCenter = PickInitialA1Center(
                spec, walkable, staticPath, pathDist, goalDist, chosenTrigger, level, rng,
                out int covCount);
            while (level > 0 && (covCount == 0 || totalCells + covCount > MaxTotalTriggeredCells))
            {
                level--;
                chosenCenter = PickInitialA1Center(
                    spec, walkable, staticPath, pathDist, goalDist, chosenTrigger, level, rng,
                    out covCount);
            }
            if (covCount == 0 || totalCells + covCount > MaxTotalTriggeredCells)
            {
                continue;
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

    private static HashSet<Cell> BuildA1BlastCells(
        HashSet<Cell> walkable, Cell spawn, Cell goal, List<TriggeredBloomSpec> blooms)
    {
        var set = new HashSet<Cell>();
        for (int i = 0; i < blooms.Count; i++)
        {
            TriggeredBloomSpec tb = blooms[i];
            if (tb == null) continue;
            int lv = Math.Clamp(tb.Level, 0, MechanicShapes.MaxLevel);
            for (int dy = -2; dy <= 2; dy++)
            {
                for (int dx = -2; dx <= 2; dx++)
                {
                    if (MechanicShapes.CoverLevel(new Cell(dx, dy)) > lv) continue;
                    Cell c = new(tb.Center.X + dx, tb.Center.Y + dy);
                    if (!c.Equals(spawn) && !c.Equals(goal) && walkable.Contains(c))
                    {
                        set.Add(c);
                    }
                }
            }
        }
        return set;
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
        var overlapTargets = new HashSet<Cell>(spec.WiltingCells);
        foreach (DoorSpec d in spec.Doors)
        {
            overlapTargets.Add(d.Cell);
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
            if (overlapTargets.Contains(c) || IsAdjacentToSet(c, overlapTargets)) sc += 6.0;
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
                || wiltSet.Contains(trig) || doorSet.Contains(trig)
                || !seenTriggers.Add(trig))
            {
                continue;
            }
            if (!floorSet.Contains(center) || obstacleSet.Contains(center)
                || center.Equals(spec.Spawn) || center.Equals(spec.Goal))
            {
                continue;
            }
            int lv = Math.Clamp(tb.Level, 0, MechanicShapes.MaxLevel);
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
        var foodSet = new HashSet<Cell>(spec.Foods);
        var keySet = new HashSet<Cell>();
        foreach (KeySpec k in spec.Keys) keySet.Add(k.Cell);
        var flowerCover = ComputeCoveredWalkable(spec);
        HashSet<Cell> otherBlast = null;
        if (spec.TriggeredBlooms.Count >= 2)
        {
            var others = new List<TriggeredBloomSpec>();
            for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
                if (i != idx) others.Add(spec.TriggeredBlooms[i]);
            otherBlast = BuildA1BlastCells(walkable, spec.Spawn, spec.Goal, others);
        }
        var cands = new List<(Cell Cell, double Score)>();
        foreach (Cell c in walkable)
        {
            if (forbidden.Contains(c) || c.Equals(spec.TriggeredBlooms[idx].Center))
            {
                continue;
            }
            double sc = 0.0;
            if (foodSet.Contains(c) || keySet.Contains(c)) sc += 10.0;
            if (otherBlast != null && otherBlast.Contains(c)) sc += 12.0; // A1->A1 连锁引爆
            if (flowerCover.ContainsKey(c)) sc += 6.0; // 粉花->A1 定时引信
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
        var overlapTargets = new HashSet<Cell>(spec.WiltingCells);
        foreach (DoorSpec d in spec.Doors) overlapTargets.Add(d.Cell);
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
            if (overlapTargets.Contains(c) || IsAdjacentToSet(c, overlapTargets)) sc += 6.0;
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
        _ = profile;
        _ = isCombo;
        int idx = rng.NextInt(spec.TriggeredBlooms.Count);
        TriggeredBloomSpec tb = spec.TriggeredBlooms[idx];
        int maxLv = MechanicShapes.MaxLevel;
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
        _ = profile;
        _ = isCombo;
        if (spec.TriggeredBlooms.Count < MaxTriggeredBlooms)
        {
            var forbidden = BuildTriggerForbiddenSet(spec, excludeIdx: -1);
            var triggers = new List<Cell>();
            var preferredTriggers = new List<Cell>();
            var prevBlast = BuildA1BlastCells(walkable, spec.Spawn, spec.Goal, spec.TriggeredBlooms);
            var foodSet = new HashSet<Cell>(spec.Foods);
            foreach (Cell c in walkable)
            {
                if (forbidden.Contains(c)) continue;
                triggers.Add(c);
                if (prevBlast.Contains(c) || foodSet.Contains(c)) preferredTriggers.Add(c);
            }
            if (triggers.Count == 0) return false;
            Cell trig = preferredTriggers.Count > 0 && rng.NextInt(100) < 65
                ? preferredTriggers[rng.NextInt(preferredTriggers.Count)]
                : triggers[rng.NextInt(triggers.Count)];
            var staticPath = ComputeStaticShortestPath(spec);
            var spawnDist = ComputeStaticDistMap(walkable, spec.Spawn);
            var goalDist = ComputeStaticDistMap(walkable, spec.Goal);
            int level = rng.NextInt(100) switch { < 15 => 1, < 50 => 2, < 82 => 3, _ => 4 };
            Cell center = PickInitialA1Center(
                spec, walkable, staticPath, spawnDist, goalDist, trig, level, rng, out int cnt);
            while (level > 0 && (cnt == 0 || CountTotalTriggeredCells(spec) + cnt > MaxTotalTriggeredCells))
            {
                level--;
                center = PickInitialA1Center(
                    spec, walkable, staticPath, spawnDist, goalDist, trig, level, rng, out cnt);
            }
            if (cnt == 0 || CountTotalTriggeredCells(spec) + cnt > MaxTotalTriggeredCells)
            {
                return false;
            }
            spec.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = trig, Center = center, Level = level });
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
        if (m.TriggeredChainCount >= 1)
        {
            score += 45.0 * scale; // A1->A1 连续大爆炸 / 粉花->A1 定时引信
        }
        if (m.TriggeredBloomCells >= 10 && (m.TriggeredNecessary || m.TriggeredBodyHole > 0))
        {
            score += 22.0 * scale;
        }
        if (m.TriggeredNecessary && m.TriggeredActivated == 0)
        {
            score += 12.0; // 迫使玩家绕开踩板的威胁型 A1
        }
        if (!m.TriggeredNecessary && m.TriggeredActivated == 0)
        {
            score -= 80.0; // 严罚纯摆设 A1
        }
        int inactive = Math.Max(0, spec.TriggeredBlooms.Count - m.ActiveTriggeredCount);
        score -= inactive * 14.0;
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
        int minKeep = loadout.IsCombo ? 0 : 1;
        for (int i = current.Spec.TriggeredBlooms.Count - 1;
            i >= 0 && current.Spec.TriggeredBlooms.Count > minKeep;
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
