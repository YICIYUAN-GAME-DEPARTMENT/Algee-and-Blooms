using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

// 职责：花丛机制摆放、激活安全校验与覆盖 / 分支辅助。
public static partial class CompactTopologyBuilder
{
    private static void PlaceMechanisms(
        LayoutDraft draft,
        string tier,
        HashSet<Cell> walkable,
        Cell spawn,
        Cell goal,
        List<Cell> foods,
        List<Cell> staticPath,
        Dictionary<Cell, int> distS,
        int targetCount,
        int initialMaxLen,
        int foodLenGain,
        int growthInterval,
        int mechCap,
        DeterministicRng rng,
        out List<Cell> mechCenters,
        out List<int> mechLevels,
        out int coverCount)
    {
        mechCenters = new List<Cell>();
        mechLevels = new List<int>();
        var coveredWalkable = new HashSet<Cell>();
        var turn0Blocked = new HashSet<Cell>();

        var forbidden = new HashSet<Cell>(foods) { spawn, goal };
        var foodSet = new HashSet<Cell>(foods);
        List<Cell> pool = SortedCells(draft.Floor);
        bool highTier = tier is "hard" or "expert";
        bool activePlaced = false;

        for (int mi = 0; mi < targetCount; mi++)
        {
            Cell best = default;
            int bestArrival = 1;
            double bestScore = double.NegativeInfinity;
            HashSet<Cell> bestNewCover = null;
            bool found = false;

            foreach (Cell c in pool)
            {
                if (forbidden.Contains(c)) continue;

                // 计算该花心邻近可走格距 Spawn 的最短距离（花心可落在障碍上）。
                int arrival = ArrivalDistFromSpawn(c, walkable, distS);
                if (arrival < 0) continue;

                // 计算新增的可走覆盖格，确保总覆盖格 <= 58（优先 <= 54）。
                HashSet<Cell> added = ComputeNewCoverCells(c, walkable, spawn, goal, mechCap, coveredWalkable);
                if (added.Count == 0 && coveredWalkable.Count == 0) continue;
                if (coveredWalkable.Count + added.Count > MaxFlowerCoverCells) continue;

                int distToPath = MinManhattan(c, staticPath);
                int pathOverlap = CountPathCover(c, staticPath, mechCap);
                double score = 0.0;

                if (draft.PreferredMechCells.Contains(c)) score += 9.0;
                if (distToPath == 1) score += 6.5;
                else if (distToPath == 2) score += 5.0;
                else if (distToPath == 0) score += 3.5;
                else if (distToPath == 3) score += 1.0;
                else score -= distToPath * 1.5;

                score += Math.Min(pathOverlap, 6) * 1.2;
                if (coveredWalkable.Count + added.Count > PreferredFlowerCoverCells)
                {
                    score -= 4.0;
                }
                if (arrival <= 1) score -= 5.0;
                if (mechCenters.Count > 0)
                {
                    int minD = MinManhattan(c, mechCenters);
                    if (minD <= 1) score -= 9.0;
                    else if (minD == 2) score -= 3.5;
                    else if (minD >= 3 && minD <= 6) score += 2.0;
                }
                score += rng.NextDouble() * 2.5;

                if (!found || score > bestScore)
                {
                    bestScore = score;
                    best = c;
                    bestArrival = arrival;
                    bestNewCover = added;
                    found = true;
                }
            }

            if (!found)
            {
                break;
            }

            mechCenters.Add(best);
            forbidden.Add(best);

            // 更紧迫的初始花期：永远落在 [-3..0]，高档位偶发 1 朵 0/+1 开局已激活花丛。
            int rawSteps = Math.Max(1, bestArrival / Math.Max(1, growthInterval));
            int level = -Math.Clamp(rawSteps, 1, 3);

            bool tryActive = !activePlaced && bestArrival >= 2
                && ((highTier && rng.NextInt(100) < 45)
                    || (!highTier && rng.NextInt(100) < 25));
            if (tryActive)
            {
                int candidateLevel = highTier && bestArrival >= 3 && rng.NextInt(100) < 45 ? 1 : 0;
                if (IsActiveStartSafe(
                    draft, walkable, spawn, goal, foods, foodSet, best, candidateLevel,
                    initialMaxLen, foodLenGain, turn0Blocked, out HashSet<Cell> addedTurn0))
                {
                    level = candidateLevel;
                    turn0Blocked.UnionWith(addedTurn0);
                    activePlaced = true;
                }
                else if (candidateLevel == 1 && IsActiveStartSafe(
                    draft, walkable, spawn, goal, foods, foodSet, best, 0,
                    initialMaxLen, foodLenGain, turn0Blocked, out HashSet<Cell> addedLv0))
                {
                    level = 0;
                    turn0Blocked.UnionWith(addedLv0);
                    activePlaced = true;
                }
            }

            mechLevels.Add(level);
            if (bestNewCover != null)
            {
                coveredWalkable.UnionWith(bestNewCover);
            }
        }

        coverCount = coveredWalkable.Count;
    }

    private static bool IsActiveStartSafe(
        LayoutDraft draft,
        HashSet<Cell> walkable,
        Cell spawn,
        Cell goal,
        List<Cell> foods,
        HashSet<Cell> foodSet,
        Cell center,
        int level,
        int initialMaxLen,
        int foodLenGain,
        HashSet<Cell> existingTurn0Blocked,
        out HashSet<Cell> newlyBlocked)
    {
        newlyBlocked = new HashSet<Cell>();
        if (level < 0) return true;

        (int r, int k) = MechanicShapes.Radius(level);
        for (int dy = -k; dy <= k; dy++)
        {
            for (int dx = -k; dx <= k; dx++)
            {
                if (Math.Abs(dx) + Math.Abs(dy) > r) continue;
                Cell c = new(center.X + dx, center.Y + dy);
                if (MechanicShapes.CoverLevel(c - center) > level) continue;
                if (!walkable.Contains(c)) continue;
                if (c.Equals(spawn) || c.Equals(goal) || foodSet.Contains(c))
                {
                    return false;
                }
                newlyBlocked.Add(c);
            }
        }

        if (newlyBlocked.Count == 0)
        {
            return true;
        }

        var blocked = new HashSet<Cell>(draft.Obstacles);
        blocked.UnionWith(existingTurn0Blocked);
        blocked.UnionWith(newlyBlocked);

        Dictionary<Cell, int> dist0 = BfsDistWalkable(spawn, draft.Width, draft.Height, draft.Floor, blocked);
        if (!dist0.TryGetValue(goal, out int goalDist))
        {
            return false;
        }

        // 校验开局静态闭包：仍能借食物射程够到终点，避免 0 步死局。
        int len = initialMaxLen;
        var remaining = new List<Cell>(foods);
        bool changed = true;
        while (changed)
        {
            changed = false;
            for (int i = remaining.Count - 1; i >= 0; i--)
            {
                if (dist0.TryGetValue(remaining[i], out int fd) && fd <= len - 1)
                {
                    remaining.RemoveAt(i);
                    len += foodLenGain;
                    changed = true;
                }
            }
        }
        return goalDist <= len - 1;
    }

    private static Dictionary<Cell, int> ComputeSpawnBranches(
        Cell spawn, int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        var branch = new Dictionary<Cell, int> { [spawn] = -1 };
        var queue = new Queue<Cell>();
        int bid = 0;
        foreach (Cell n in GridModel.Neighbors(spawn))
        {
            if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height) continue;
            if (!floor.Contains(n) || obstacles.Contains(n)) continue;
            branch[n] = bid++;
            queue.Enqueue(n);
        }
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            int b = branch[cur];
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height) continue;
                if (branch.ContainsKey(n) || !floor.Contains(n) || obstacles.Contains(n)) continue;
                branch[n] = b;
                queue.Enqueue(n);
            }
        }
        return branch;
    }

    private static int SignedSide(Cell c, Cell spawn, Cell goal)
    {
        int gx = goal.X - spawn.X;
        int gy = goal.Y - spawn.Y;
        int cross = (c.X - spawn.X) * gy - (c.Y - spawn.Y) * gx;
        return Math.Sign(cross);
    }

    private static int ForwardDot(Cell c, Cell spawn, Cell goal)
    {
        return (c.X - spawn.X) * (goal.X - spawn.X) + (c.Y - spawn.Y) * (goal.Y - spawn.Y);
    }

    private static int ArrivalDistFromSpawn(Cell c, HashSet<Cell> walkable, Dictionary<Cell, int> distS)
    {
        if (walkable.Contains(c) && distS.TryGetValue(c, out int direct))
        {
            return direct;
        }
        int best = int.MaxValue;
        foreach (Cell n in GridModel.Neighbors(c))
        {
            if (distS.TryGetValue(n, out int d) && d < best)
            {
                best = d;
            }
        }
        return best == int.MaxValue ? -1 : best;
    }

    private static HashSet<Cell> ComputeNewCoverCells(
        Cell center,
        HashSet<Cell> walkable,
        Cell spawn,
        Cell goal,
        int mechCap,
        HashSet<Cell> alreadyCovered)
    {
        var added = new HashSet<Cell>();
        (int r, int k) = MechanicShapes.Radius(mechCap);
        for (int dy = -k; dy <= k; dy++)
        {
            for (int dx = -k; dx <= k; dx++)
            {
                if (Math.Abs(dx) + Math.Abs(dy) > r) continue;
                Cell c = new(center.X + dx, center.Y + dy);
                if (c.Equals(spawn) || c.Equals(goal)) continue;
                if (!walkable.Contains(c) || alreadyCovered.Contains(c)) continue;
                if (MechanicShapes.CoverLevel(c - center) <= mechCap)
                {
                    added.Add(c);
                }
            }
        }
        return added;
    }

    private static int CountPathCover(Cell center, List<Cell> path, int mechCap)
    {
        int count = 0;
        int checkCap = Math.Min(mechCap, 3);
        foreach (Cell p in path)
        {
            if (MechanicShapes.CoverLevel(p - center) <= checkCap)
            {
                count++;
            }
        }
        return count;
    }
}
