using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：规格合法性 / 清理、静态统计、拓扑顺序与邻域判断工具。
public static partial class FlowerEvolutionGenerator
{
    private static string InferTopologyTag(LevelSpec spec)
    {
        if (spec.Tags != null)
        {
            foreach (string t in spec.Tags)
            {
                if (t is "ring_island" or "twin_chamber" or "pocket_corridor" or "cluster_pillar")
                {
                    return t;
                }
            }
        }
        if (!string.IsNullOrEmpty(spec.ParamSignature))
        {
            int bar = spec.ParamSignature.IndexOf('|');
            if (bar > 0)
            {
                return spec.ParamSignature.Substring(0, bar);
            }
        }
        return spec.Name ?? "";
    }

    private static CompactTopologyKind[] BuildTopologyOrder(string tier, DeterministicRng rng)
    {
        if (tier is "hard" or "expert")
        {
            var preferred = new[]
            {
                CompactTopologyKind.TwinChamber,
                CompactTopologyKind.RingIsland,
            };
            var secondary = new[]
            {
                CompactTopologyKind.ClusterPillar,
                CompactTopologyKind.PocketCorridor,
            };
            rng.Shuffle(preferred);
            rng.Shuffle(secondary);
            return rng.NextInt(100) < 70
                ? new[] { preferred[0], preferred[1], secondary[0], secondary[1] }
                : new[] { preferred[0], secondary[0], preferred[1], secondary[1] };
        }
        var order = new CompactTopologyKind[AllTopologies.Length];
        Array.Copy(AllTopologies, order, AllTopologies.Length);
        rng.Shuffle(order);
        return order;
    }

    private static bool IsNearAnyMech(Cell cell, List<Cell> mechCenters, int maxManhattan)
    {
        for (int i = 0; i < mechCenters.Count; i++)
        {
            Cell mc = mechCenters[i];
            if (Math.Abs(cell.X - mc.X) + Math.Abs(cell.Y - mc.Y) <= maxManhattan)
            {
                return true;
            }
        }
        return false;
    }

    private static bool IsAdjacentToSet(Cell cell, HashSet<Cell> set)
    {
        for (int i = 0; i < Dirs4.Length; i++)
        {
            if (set.Contains(cell + Dirs4[i]))
            {
                return true;
            }
        }
        return false;
    }

    private static bool FastReplayPasses(RuleState state, LevelSpec spec, string route)
    {
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();
        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                return false;
            }
            RuleState.StepOutcome o = state.StepCore(dir);
            if (!o.Accepted)
            {
                return false;
            }
            if (o.Won && i != route.Length - 1)
            {
                return false;
            }
            if (o.DeadlockMsg.Length > 0 && !o.Won)
            {
                return false;
            }
        }
        return state.Head.Equals(spec.Goal);
    }

    private static bool IsSpecValid(LevelSpec spec)
    {
        if (spec == null || spec.Floor.Count == 0 || spec.Spawn.Equals(spec.Goal))
        {
            return false;
        }
        if (spec.Width > 20 || spec.Height > 20)
        {
            return false;
        }
        var floorSet = new HashSet<Cell>(spec.Floor);
        var obstacleSet = new HashSet<Cell>(spec.Obstacles);
        if (!floorSet.Contains(spec.Spawn) || obstacleSet.Contains(spec.Spawn))
        {
            return false;
        }
        if (!floorSet.Contains(spec.Goal) || obstacleSet.Contains(spec.Goal))
        {
            return false;
        }
        var foodSet = new HashSet<Cell>();
        foreach (Cell f in spec.Foods)
        {
            if (!floorSet.Contains(f) || obstacleSet.Contains(f)
                || f.Equals(spec.Spawn) || f.Equals(spec.Goal) || !foodSet.Add(f))
            {
                return false;
            }
        }
        var mechSet = new HashSet<Cell>();
        foreach (Cell mc in spec.MechCenters)
        {
            if (!floorSet.Contains(mc) || mc.Equals(spec.Spawn) || mc.Equals(spec.Goal)
                || foodSet.Contains(mc) || !mechSet.Add(mc))
            {
                return false;
            }
        }
        if (spec.MechInitialLevels.Count != spec.MechCenters.Count)
        {
            return false;
        }
        if (spec.WiltingCells.Count > 0)
        {
            if (spec.WiltingCells.Count > 63)
            {
                return false;
            }
            var bSeen = new HashSet<Cell>();
            for (int i = 0; i < spec.WiltingCells.Count; i++)
            {
                Cell b = spec.WiltingCells[i];
                if (!floorSet.Contains(b) || obstacleSet.Contains(b)
                    || b.Equals(spec.Spawn) || b.Equals(spec.Goal)
                    || foodSet.Contains(b) || !bSeen.Add(b))
                {
                    return false;
                }
            }
        }
        if (spec.TriggeredBlooms != null && spec.TriggeredBlooms.Count > 0)
        {
            if (spec.TriggeredBlooms.Count > 31)
            {
                return false;
            }
            var trigSeen = new HashSet<Cell>();
            var walkableForA1 = BuildWalkableSet(spec);
            int totalA1Cells = 0;
            for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
            {
                TriggeredBloomSpec tb = spec.TriggeredBlooms[i];
                if (tb == null
                    || !floorSet.Contains(tb.Trigger) || obstacleSet.Contains(tb.Trigger)
                    || tb.Trigger.Equals(spec.Spawn) || tb.Trigger.Equals(spec.Goal)
                    || !trigSeen.Add(tb.Trigger))
                {
                    return false;
                }
                if (!floorSet.Contains(tb.Center) || obstacleSet.Contains(tb.Center)
                    || tb.Center.Equals(spec.Spawn) || tb.Center.Equals(spec.Goal))
                {
                    return false;
                }
                totalA1Cells += CountTriggeredCells(walkableForA1, spec.Spawn, spec.Goal, tb.Center, tb.Level);
            }
            if (totalA1Cells > 63)
            {
                return false;
            }
        }
        if ((spec.Keys != null && spec.Keys.Count > 0) || (spec.Doors != null && spec.Doors.Count > 0))
        {
            var cdUsed = new HashSet<Cell>();
            var kCounts = new Dictionary<int, int>();
            if (spec.Keys != null)
            {
                for (int i = 0; i < spec.Keys.Count; i++)
                {
                    KeySpec k = spec.Keys[i];
                    if (k == null || !floorSet.Contains(k.Cell) || obstacleSet.Contains(k.Cell)
                        || k.Cell.Equals(spec.Spawn) || k.Cell.Equals(spec.Goal)
                        || foodSet.Contains(k.Cell) || mechSet.Contains(k.Cell)
                        || !cdUsed.Add(k.Cell))
                    {
                        return false;
                    }
                    int kid = Math.Max(0, k.KeyId);
                    kCounts[kid] = kCounts.TryGetValue(kid, out int kc) ? kc + 1 : 1;
                }
            }
            if (spec.Doors != null)
            {
                for (int i = 0; i < spec.Doors.Count; i++)
                {
                    DoorSpec d = spec.Doors[i];
                    if (d == null || !floorSet.Contains(d.Cell) || obstacleSet.Contains(d.Cell)
                        || d.Cell.Equals(spec.Spawn) || d.Cell.Equals(spec.Goal)
                        || foodSet.Contains(d.Cell) || mechSet.Contains(d.Cell)
                        || !cdUsed.Add(d.Cell))
                    {
                        return false;
                    }
                    int did = Math.Max(0, d.KeyId);
                    if (!kCounts.TryGetValue(did, out int avail) || avail <= 0 || d.RequiredCount > avail)
                    {
                        return false;
                    }
                }
            }
        }
        return CountCoverCells(spec) <= MaxCoverCells;
    }

    private static void SanitizeSpec(LevelSpec spec, TierProfile profile)
    {
        spec.FoodLenGain = Math.Clamp(spec.FoodLenGain, 2, 5);
        while (spec.MechInitialLevels.Count < spec.MechCenters.Count)
        {
            spec.MechInitialLevels.Add(-2);
        }
        while (spec.MechInitialLevels.Count > spec.MechCenters.Count)
        {
            spec.MechInitialLevels.RemoveAt(spec.MechInitialLevels.Count - 1);
        }
        for (int i = 0; i < spec.MechInitialLevels.Count; i++)
        {
            spec.MechInitialLevels[i] = Math.Clamp(
                spec.MechInitialLevels[i],
                MinMechInitialLevel,
                Math.Min(MaxMechInitialLevel, spec.MechanismCap));
        }
        while (spec.MechCenters.Count > profile.MaxMechs)
        {
            int last = spec.MechCenters.Count - 1;
            spec.MechCenters.RemoveAt(last);
            spec.MechInitialLevels.RemoveAt(last);
        }
        while (spec.MechCenters.Count > 0 && CountCoverCells(spec) > MaxCoverCells)
        {
            int last = spec.MechCenters.Count - 1;
            spec.MechCenters.RemoveAt(last);
            spec.MechInitialLevels.RemoveAt(last);
        }
        if (spec.Doors.Count > 0 || spec.Keys.Count > 0)
        {
            SanitizeKeyDoorSpecs(spec);
        }
        if (spec.WiltingCells.Count > 0)
        {
            SanitizeWiltingCells(spec);
        }
        if (spec.TriggeredBlooms.Count > 0)
        {
            SanitizeTriggeredBlooms(spec);
        }
    }

    private static int CountCoverCells(LevelSpec spec)
    {
        if (spec.MechCenters.Count == 0)
        {
            return 0;
        }
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
        var floorSet = new HashSet<Cell>(spec.Floor);
        var covered = new HashSet<Cell>();
        foreach (Cell center in spec.MechCenters)
        {
            for (int dy = -2; dy <= 2; dy++)
            {
                for (int dx = -2; dx <= 2; dx++)
                {
                    Cell c = new(center.X + dx, center.Y + dy);
                    if (c.Equals(spec.Spawn) || c.Equals(spec.Goal) || !floorSet.Contains(c))
                    {
                        continue;
                    }
                    if (MechanicShapes.CoverLevel(new Cell(dx, dy)) <= cap)
                    {
                        covered.Add(c);
                    }
                }
            }
        }
        return covered.Count;
    }

    private static int ComputeStaticDist(LevelSpec spec)
    {
        var walkable = BuildWalkableSet(spec);
        if (!walkable.Contains(spec.Spawn) || !walkable.Contains(spec.Goal))
        {
            return 0;
        }
        if (spec.Spawn.Equals(spec.Goal))
        {
            return 0;
        }
        var visited = new HashSet<Cell> { spec.Spawn };
        var q = new Queue<(Cell Cell, int Dist)>();
        q.Enqueue((spec.Spawn, 0));
        while (q.Count > 0)
        {
            (Cell cur, int dist) = q.Dequeue();
            foreach (Cell d in Dirs4)
            {
                Cell n = cur + d;
                if (n.Equals(spec.Goal))
                {
                    return dist + 1;
                }
                if (walkable.Contains(n) && visited.Add(n))
                {
                    q.Enqueue((n, dist + 1));
                }
            }
        }
        return 0;
    }

    private static int CountWalkable(LevelSpec spec)
    {
        var obs = new HashSet<Cell>(spec.Obstacles);
        int count = 0;
        foreach (Cell c in spec.Floor)
        {
            if (!obs.Contains(c))
            {
                count++;
            }
        }
        return count;
    }

    private static HashSet<Cell> BuildWalkableSet(LevelSpec spec)
    {
        var obs = new HashSet<Cell>(spec.Obstacles);
        var walkable = new HashSet<Cell>(spec.Floor.Count);
        foreach (Cell c in spec.Floor)
        {
            if (!obs.Contains(c))
            {
                walkable.Add(c);
            }
        }
        return walkable;
    }

    private static int WalkableDegree(Cell c, HashSet<Cell> walkable)
    {
        int deg = 0;
        foreach (Cell d in Dirs4)
        {
            if (walkable.Contains(c + d))
            {
                deg++;
            }
        }
        return deg;
    }

    private static bool CreatesOpen3x3(
        Cell cell, HashSet<Cell> floorSet, HashSet<Cell> obstacleSet)
    {
        for (int oy = cell.Y - 2; oy <= cell.Y; oy++)
        {
            for (int ox = cell.X - 2; ox <= cell.X; ox++)
            {
                bool allOpen = true;
                for (int dy = 0; dy < 3 && allOpen; dy++)
                {
                    for (int dx = 0; dx < 3; dx++)
                    {
                        Cell p = new(ox + dx, oy + dy);
                        if (!floorSet.Contains(p) || obstacleSet.Contains(p))
                        {
                            allOpen = false;
                            break;
                        }
                    }
                }
                if (allOpen)
                {
                    return true;
                }
            }
        }
        return false;
    }
}
