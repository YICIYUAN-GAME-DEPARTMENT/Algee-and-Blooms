using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：路线 / 几何邻域工具、规格与指标克隆、核心哈希。
public static partial class FlowerEvolutionGenerator
{
    private static int PickMechPreferInactive(
        LevelSpec spec, RouteTrace trace, DeterministicRng rng)
    {
        var inactive = new List<int>();
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            if (!trace.ActiveMechIndices.Contains(i))
            {
                inactive.Add(i);
            }
        }
        if (inactive.Count > 0 && rng.NextInt(100) < 70)
        {
            return inactive[rng.NextInt(inactive.Count)];
        }
        return rng.NextInt(spec.MechCenters.Count);
    }

    private static (Cell TargetCell, int ArriveStep) PickMidRouteTarget(
        RouteTrace trace, LevelSpec spec, DeterministicRng rng, HashSet<Cell> avoidNearPath = null)
    {
        if (trace.Heads.Count <= 2)
        {
            return (spec.Spawn, 1);
        }
        int last = trace.Heads.Count - 1;
        int lo = Math.Max(1, last / 5);
        int hi = Math.Max(lo, last * 4 / 5);

        // 采样 4 个中段步序，优先选窄通道（度数 ≤ 2）且身长已铺开的格；必要时避开静态最短主走廊
        var walkable = BuildWalkableSet(spec);
        Cell bestCell = trace.Heads[Math.Clamp(last / 2, 1, last - 1)];
        int bestStep = Math.Clamp(last / 2, 1, last - 1);
        int bestScore = int.MinValue;

        for (int s = 0; s < 5; s++)
        {
            int step = lo + rng.NextInt(hi - lo + 1);
            Cell cell = trace.Heads[step];
            if (cell.Equals(spec.Spawn) || cell.Equals(spec.Goal))
            {
                continue;
            }
            int deg = WalkableDegree(cell, walkable);
            int trailLen = step < trace.TrailLens.Count ? trace.TrailLens[step] : 1;
            int sc = (4 - deg) * 4 + Math.Min(trailLen, 8);
            if (avoidNearPath != null && avoidNearPath.Contains(cell))
            {
                sc -= 10;
            }
            if (sc > bestScore)
            {
                bestScore = sc;
                bestCell = cell;
                bestStep = step;
            }
        }
        return (bestCell, bestStep);
    }

    private static HashSet<Cell> ComputeStaticShortestPath(LevelSpec spec)
    {
        var pathSet = new HashSet<Cell>();
        var walkable = BuildWalkableSet(spec);
        if (!walkable.Contains(spec.Spawn) || !walkable.Contains(spec.Goal))
        {
            return pathSet;
        }
        var parent = new Dictionary<Cell, Cell>();
        var visited = new HashSet<Cell> { spec.Spawn };
        var q = new Queue<Cell>();
        q.Enqueue(spec.Spawn);
        bool found = false;
        while (q.Count > 0)
        {
            Cell cur = q.Dequeue();
            if (cur.Equals(spec.Goal))
            {
                found = true;
                break;
            }
            foreach (Cell d in Dirs4)
            {
                Cell n = cur + d;
                if (walkable.Contains(n) && visited.Add(n))
                {
                    parent[n] = cur;
                    q.Enqueue(n);
                }
            }
        }
        if (!found)
        {
            return pathSet;
        }
        Cell p = spec.Goal;
        pathSet.Add(p);
        while (parent.TryGetValue(p, out Cell prev))
        {
            p = prev;
            pathSet.Add(p);
        }
        return pathSet;
    }

    private static int CountMechsNearPath(LevelSpec spec, HashSet<Cell> pathSet, int excludeMechIdx)
    {
        if (pathSet == null || pathSet.Count == 0)
        {
            return 0;
        }
        int count = 0;
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            if (i == excludeMechIdx)
            {
                continue;
            }
            if (IsNearSet(spec.MechCenters[i], pathSet, 1))
            {
                count++;
            }
        }
        return count;
    }

    private static bool IsNearSet(Cell cell, HashSet<Cell> set, int maxManhattan)
    {
        if (set == null || set.Count == 0)
        {
            return false;
        }
        if (set.Contains(cell))
        {
            return true;
        }
        if (maxManhattan <= 0)
        {
            return false;
        }
        for (int i = 0; i < Dirs4.Length; i++)
        {
            if (set.Contains(cell + Dirs4[i]))
            {
                return true;
            }
        }
        return false;
    }

    private static List<Cell> FilterNotNearSet(List<Cell> cells, HashSet<Cell> set, int maxManhattan)
    {
        var outList = new List<Cell>(cells.Count);
        for (int i = 0; i < cells.Count; i++)
        {
            if (!IsNearSet(cells[i], set, maxManhattan))
            {
                outList.Add(cells[i]);
            }
        }
        return outList;
    }

    private static HashSet<Cell> BuildMechForbiddenSet(LevelSpec spec, int excludeMechIdx)
    {
        var forbidden = new HashSet<Cell>(spec.Foods)
        {
            spec.Spawn,
            spec.Goal,
        };
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            if (i != excludeMechIdx)
            {
                forbidden.Add(spec.MechCenters[i]);
            }
        }
        foreach (Cell b in spec.WiltingCells) forbidden.Add(b);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) forbidden.Add(tb.Trigger);
        }
        foreach (KeySpec k in spec.Keys) forbidden.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) forbidden.Add(d.Cell);
        return forbidden;
    }

    private static List<Cell> CollectValidMechNeighbors(
        Cell center, int minDist, int maxDist, HashSet<Cell> floorSet, HashSet<Cell> forbidden)
    {
        var list = new List<Cell>();
        for (int dy = -maxDist; dy <= maxDist; dy++)
        {
            for (int dx = -maxDist; dx <= maxDist; dx++)
            {
                int d = Math.Abs(dx) + Math.Abs(dy);
                if (d < minDist || d > maxDist)
                {
                    continue;
                }
                Cell c = new(center.X + dx, center.Y + dy);
                if (floorSet.Contains(c) && !forbidden.Contains(c))
                {
                    list.Add(c);
                }
            }
        }
        return list;
    }

    /// <summary>全字段深拷贝统一走 LevelSpecOps.Clone（列表 / 字典均为新容器）。</summary>
    private static LevelSpec CloneSpec(LevelSpec src)
    {
        return LevelSpecOps.Clone(src);
    }

    private static FlowerEvolutionMetrics CloneMetrics(FlowerEvolutionMetrics m)
    {
        return new FlowerEvolutionMetrics
        {
            Topology = m.Topology,
            Steps = m.Steps,
            StaticDist = m.StaticDist,
            WalkableCells = m.WalkableCells,
            Cuts = m.Cuts,
            MaxCutLen = m.MaxCutLen,
            ShieldCellTurns = m.ShieldCellTurns,
            ShieldPulses = m.ShieldPulses,
            NearMissPulses = m.NearMissPulses,
            ShieldNecessary = m.ShieldNecessary,
            ShieldHardRequired = m.ShieldHardRequired,
            NoCutBlocked = m.NoCutBlocked,
            ShortCutBlocked = m.ShortCutBlocked,
            ActiveMechs = m.ActiveMechs,
            TightMechs = m.TightMechs,
            DeadFoods = m.DeadFoods,
            GreedyPassedCount = m.GreedyPassedCount,
            GreedyEvaluated = m.GreedyEvaluated,
            LowTurnProbePassed = m.LowTurnProbePassed,
            NoCutHardRequired = m.NoCutHardRequired,
            ShortCutHardRequired = m.ShortCutHardRequired,
            NoCutStatus = m.NoCutStatus,
            NoCutCounterexampleSteps = m.NoCutCounterexampleSteps,
            NoCutCounterexampleRoute = m.NoCutCounterexampleRoute,
            NoShieldStatus = m.NoShieldStatus,
            NoShieldCounterexampleSteps = m.NoShieldCounterexampleSteps,
            NoShieldCounterexampleRoute = m.NoShieldCounterexampleRoute,
            GreedyCounterexampleRoute = m.GreedyCounterexampleRoute,
            LowTurnCounterexampleRoute = m.LowTurnCounterexampleRoute,
            IntentCounterexampleRoute = m.IntentCounterexampleRoute,
            FirstFoodNonNearest = m.FirstFoodNonNearest,
            MinInitialMechLevel = m.MinInitialMechLevel,
            UrgentMechs = m.UrgentMechs,
            InitialBodyBudget = m.InitialBodyBudget,
            WiltingCount = m.WiltingCount,
            WiltingBlocks = m.WiltingBlocks,
            WiltingStepped = m.WiltingStepped,
            WiltingPreservedThenStepped = m.WiltingPreservedThenStepped,
            WiltingNecessary = m.WiltingNecessary,
            WiltingHardRequired = m.WiltingHardRequired,
            WiltingPreserveProven = m.WiltingPreserveProven,
            TriggeredCount = m.TriggeredCount,
            ActiveTriggeredCount = m.ActiveTriggeredCount,
            TriggeredActivated = m.TriggeredActivated,
            TriggeredBloomCells = m.TriggeredBloomCells,
            TriggeredBodyHole = m.TriggeredBodyHole,
            TriggeredChainCount = m.TriggeredChainCount,
            TriggeredNecessary = m.TriggeredNecessary,
            A1BodyHoleProven = m.A1BodyHoleProven,
            A1PrecollectProven = m.A1PrecollectProven,
            EffectiveTrapFoods = m.EffectiveTrapFoods,
            DoorCount = m.DoorCount,
            KeyCount = m.KeyCount,
            DoorsUnlocked = m.DoorsUnlocked,
            DoorsCrossed = m.DoorsCrossed,
            KeysCollected = m.KeysCollected,
            DoorNecessary = m.DoorNecessary,
            LockedDoorBlockProven = m.LockedDoorBlockProven,
            DelayedUnlockProven = m.DelayedUnlockProven,
            ScreenExpanded = m.ScreenExpanded,
            FinalExpanded = m.FinalExpanded,
            DoorBlockedGrowthCount = m.DoorBlockedGrowthCount,
            WiltingBlockedA1Count = m.WiltingBlockedA1Count,
            A1ThreatenedResourceCount = m.A1ThreatenedResourceCount,
            LocalOverlapPairs = m.LocalOverlapPairs,
            NecessaryMechanicTypes = m.NecessaryMechanicTypes,
            PuzzleDensity = m.PuzzleDensity,
            Fatigue = m.Fatigue,
            FatigueSoftCap = m.FatigueSoftCap,
            CegisSqueezedCount = m.CegisSqueezedCount,
            Fitness = m.Fitness,
            Evaluations = m.Evaluations,
            AcceptedMutations = m.AcceptedMutations,
            ElapsedMs = m.ElapsedMs,
            CoreHash = m.CoreHash,
        };
    }

    /// <summary>确定性核心结构哈希（不含 seed / name / level_id），用于去重审计。</summary>
    private static string ComputeCoreHash(LevelSpec spec)
    {
        var sb = new StringBuilder(512);
        sb.Append("S:").Append(spec.Spawn.X).Append(',').Append(spec.Spawn.Y);
        sb.Append("|E:").Append(spec.Goal.X).Append(',').Append(spec.Goal.Y);
        sb.Append("|P:").Append(spec.InitialMaxLen)
            .Append(',').Append(spec.FoodLenGain)
            .Append(',').Append(spec.GrowthInterval)
            .Append(',').Append(spec.MechanismCap);

        AppendSortedCells(sb, "|F:", spec.Floor);
        AppendSortedCells(sb, "|O:", spec.Obstacles);
        AppendSortedCells(sb, "|D:", spec.Foods);
        if (spec.WiltingCells.Count > 0)
        {
            AppendSortedCells(sb, "|B:", spec.WiltingCells);
        }
        if (spec.TriggeredBlooms.Count > 0)
        {
            var a1s = new List<(int TY, int TX, int CY, int CX, int Lv)>(spec.TriggeredBlooms.Count);
            foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
            {
                if (tb != null)
                {
                    a1s.Add((tb.Trigger.Y, tb.Trigger.X, tb.Center.Y, tb.Center.X, tb.Level));
                }
            }
            a1s.Sort();
            sb.Append("|A1:");
            for (int i = 0; i < a1s.Count; i++)
            {
                if (i > 0) sb.Append(';');
                sb.Append(a1s[i].TX).Append(',').Append(a1s[i].TY)
                    .Append('>').Append(a1s[i].CX).Append(',').Append(a1s[i].CY)
                    .Append('@').Append(a1s[i].Lv);
            }
        }
        if (spec.Doors.Count > 0 || spec.Keys.Count > 0)
        {
            var keys = new List<(int Id, int Y, int X)>(spec.Keys.Count);
            foreach (KeySpec k in spec.Keys)
            {
                if (k != null) keys.Add((k.KeyId, k.Cell.Y, k.Cell.X));
            }
            keys.Sort();
            var doors = new List<(int Id, int Req, int Y, int X)>(spec.Doors.Count);
            foreach (DoorSpec d in spec.Doors)
            {
                if (d != null) doors.Add((d.KeyId, d.RequiredCount, d.Cell.Y, d.Cell.X));
            }
            doors.Sort();
            sb.Append("|C:");
            for (int i = 0; i < keys.Count; i++)
            {
                if (i > 0) sb.Append(';');
                sb.Append('K').Append(keys[i].Id).Append(':').Append(keys[i].X).Append(',').Append(keys[i].Y);
            }
            sb.Append('/');
            for (int i = 0; i < doors.Count; i++)
            {
                if (i > 0) sb.Append(';');
                sb.Append('D').Append(doors[i].Id).Append('x').Append(doors[i].Req)
                    .Append(':').Append(doors[i].X).Append(',').Append(doors[i].Y);
            }
        }

        var mechs = new List<(int Y, int X, int Level)>(spec.MechCenters.Count);
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            Cell mc = spec.MechCenters[i];
            int lv = i < spec.MechInitialLevels.Count ? spec.MechInitialLevels[i] : 0;
            mechs.Add((mc.Y, mc.X, lv));
        }
        mechs.Sort();
        sb.Append("|M:");
        for (int i = 0; i < mechs.Count; i++)
        {
            if (i > 0)
            {
                sb.Append(';');
            }
            sb.Append(mechs[i].X).Append(',').Append(mechs[i].Y).Append('@').Append(mechs[i].Level);
        }

        byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes(sb.ToString()));
        var hex = new StringBuilder(16);
        for (int i = 0; i < 8; i++)
        {
            hex.Append(hash[i].ToString("x2"));
        }
        return hex.ToString();
    }

    private static void AppendSortedCells(StringBuilder sb, string prefix, List<Cell> cells)
    {
        var sorted = new List<Cell>(cells);
        sorted.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));
        sb.Append(prefix);
        for (int i = 0; i < sorted.Count; i++)
        {
            if (i > 0)
            {
                sb.Append(';');
            }
            sb.Append(sorted[i].X).Append(',').Append(sorted[i].Y);
        }
    }

    private static ulong MixSeed(long seed, string tier)
    {
        ulong h = unchecked((ulong)seed) ^ 0x9E3779B97F4A7C15UL;
        foreach (char ch in tier)
        {
            h = (h ^ ch) * 0x100000001B3UL;
        }
        h ^= h >> 30;
        h *= 0xBF58476D1CE4E5B9UL;
        h ^= h >> 27;
        h *= 0x94D049BB133111EBUL;
        h ^= h >> 31;
        return h == 0 ? 1UL : h;
    }

    private static Cell DirForChar(char ch)
    {
        return ch switch
        {
            'A' => new Cell(-1, 0),
            'D' => new Cell(1, 0),
            'W' => new Cell(0, -1),
            'S' => new Cell(0, 1),
            _ => Cell.Zero,
        };
    }
}
