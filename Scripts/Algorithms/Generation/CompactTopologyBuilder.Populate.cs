using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

// 职责：骨架落地入口、端点与食物摆放、基础参数初始化。
public static partial class CompactTopologyBuilder
{
    // ── 实体摆放与参数初始化 ─────────────────────────────────────

    private static bool TryPopulateSkeleton(
        LayoutDraft draft,
        CompactTopologyKind kind,
        string tier,
        DeterministicRng rng,
        out CompactSkeleton skeleton,
        out double penalty)
    {
        skeleton = null;
        penalty = double.PositiveInfinity;

        HashSet<Cell> walkable = WalkableSet(draft.Floor, draft.Obstacles);
        if (walkable.Count < 24 || !IsWalkableConnected(draft.Width, draft.Height, draft.Floor, draft.Obstacles))
        {
            return false;
        }

        int minEndpointDist = tier switch
        {
            "easy" => 5,
            "normal" => 6,
            _ => 7,
        };

        if (!PickEndpoints(draft, walkable, minEndpointDist, rng, out Cell spawn, out Cell goal, out List<Cell> staticPath))
        {
            return false;
        }

        Dictionary<Cell, int> distS = BfsDistWalkable(spawn, draft.Width, draft.Height, draft.Floor, draft.Obstacles);
        Dictionary<Cell, int> distE = BfsDistWalkable(goal, draft.Width, draft.Height, draft.Floor, draft.Obstacles);
        int staticDist = distS[goal];

        // 紧凑初始参数：收紧身长预算，避免超长管线白给通关；由演化器继续精调。
        int growthInterval = tier == "easy" ? 5 + rng.NextInt(2) : 4 + rng.NextInt(3); // 4..6
        int mechCap = tier == "easy" && walkable.Count <= 48 ? 3 : 4;
        (int minL0, int maxL0, int minGain, int maxGain) = tier switch
        {
            "easy" => (4, 6, 3, 4),
            "normal" => (4, 6, 3, 4),
            "hard" => (4, 5, 3, 4),
            _ => (4, 5, 3, 5), // expert
        };
        int initialMaxLen = minL0 + rng.NextInt(maxL0 - minL0 + 1);
        int foodLenGain = minGain + rng.NextInt(maxGain - minGain + 1);

        (int minFoods, int maxFoods) = tier switch
        {
            "easy" => (1, 2),
            "normal" => (2, 3),
            "hard" => (2, 4),
            _ => (3, 5),
        };
        int targetFoods = minFoods + rng.NextInt(maxFoods - minFoods + 1);
        List<Cell> foods = PlaceFoods(
            draft, kind, walkable, spawn, goal, staticPath, distS, distE,
            targetFoods, maxFoods, maxL0, maxGain, ref initialMaxLen, ref foodLenGain, rng);

        (int minMechs, int maxMechs) = tier switch
        {
            "easy" => (1, 1),
            "normal" => (1, 2),
            "hard" => (2, 3),
            _ => (2, 4),
        };
        int targetMechs = minMechs + rng.NextInt(maxMechs - minMechs + 1);
        PlaceMechanisms(
            draft, tier, walkable, spawn, goal, foods, staticPath, distS,
            targetMechs, initialMaxLen, foodLenGain, growthInterval, mechCap, rng,
            out List<Cell> mechCenters, out List<int> mechLevels, out int coverCount);

        if (mechCenters.Count < minMechs || coverCount > MaxFlowerCoverCells)
        {
            return false;
        }

        // 计算软指标罚分（0 表示完全命中所有理想区间）。
        double p = 0.0;
        if (walkable.Count < MinWalkableCells) p += (MinWalkableCells - walkable.Count) * 2.0;
        if (walkable.Count > MaxWalkableCells) p += (walkable.Count - MaxWalkableCells) * 2.0;
        double avgDeg = AverageWalkableDegree(draft.Floor, draft.Obstacles);
        if (avgDeg < TargetMinDegree) p += (TargetMinDegree - avgDeg) * 15.0;
        if (avgDeg > TargetMaxDegree) p += (avgDeg - TargetMaxDegree) * 15.0;
        if (FindFirstOpen3x3(draft.Width, draft.Height, draft.Floor, draft.Obstacles, out _, out _)) p += 50.0;
        if (draft.Floor.Count >= draft.Width * draft.Height - 2) p += 20.0;
        if (staticDist < minEndpointDist) p += (minEndpointDist - staticDist) * 10.0;
        if (initialMaxLen - 1 + foods.Count * foodLenGain < staticDist) p += 25.0;

        skeleton = new CompactSkeleton
        {
            Kind = kind,
            Width = draft.Width,
            Height = draft.Height,
            Floor = SortedCells(draft.Floor),
            Obstacles = new HashSet<Cell>(draft.Obstacles),
            Spawn = spawn,
            Goal = goal,
            Foods = foods,
            MechCenters = mechCenters,
            MechInitialLevels = mechLevels,
            InitialMaxLen = initialMaxLen,
            FoodLenGain = foodLenGain,
            GrowthInterval = growthInterval,
            MechanismCap = mechCap,
            TopologyTag = TopologyTagFor(kind),
        };
        penalty = p;
        return true;
    }

    private static bool PickEndpoints(
        LayoutDraft draft,
        HashSet<Cell> walkable,
        int minDist,
        DeterministicRng rng,
        out Cell spawn,
        out Cell goal,
        out List<Cell> path)
    {
        spawn = default;
        goal = default;
        path = null;

        List<Cell> allWalk = SortedCells(walkable);
        if (allWalk.Count < 2) return false;

        var spawnPool = new List<Cell>();
        foreach (Cell c in allWalk)
        {
            if (draft.PreferredSpawnZone.Contains(c))
            {
                spawnPool.Add(c);
            }
        }
        if (spawnPool.Count == 0) spawnPool.AddRange(allWalk);
        rng.Shuffle(spawnPool);

        int maxPreferredDist = Math.Max(minDist + 7, (draft.Width + draft.Height) - 1);
        int sampleLimit = Math.Min(spawnPool.Count, 14);
        var goodPairs = new List<(Cell S, Cell E, int Score)>();
        (Cell S, Cell E, int Dist) farthest = (allWalk[0], allWalk[^1], -1);

        for (int i = 0; i < sampleLimit; i++)
        {
            Cell s = spawnPool[i];
            Dictionary<Cell, int> dist = BfsDistWalkable(s, draft.Width, draft.Height, draft.Floor, draft.Obstacles);
            foreach (Cell e in allWalk)
            {
                if (e.Equals(s) || !dist.TryGetValue(e, out int d)) continue;
                if (d > farthest.Dist)
                {
                    farthest = (s, e, d);
                }
                if (d < minDist) continue;
                int score = Math.Min(d, maxPreferredDist) * 3;
                if (draft.PreferredGoalZone.Contains(e)) score += 10;
                if (WalkableDegree(s, draft.Floor, draft.Obstacles) >= 2) score += 2;
                if (WalkableDegree(e, draft.Floor, draft.Obstacles) >= 2) score += 2;
                goodPairs.Add((s, e, score));
            }
        }

        if (goodPairs.Count > 0)
        {
            goodPairs.Sort((a, b) => b.Score.CompareTo(a.Score));
            int topK = Math.Min(goodPairs.Count, 12);
            var chosen = goodPairs[rng.NextInt(topK)];
            spawn = chosen.S;
            goal = chosen.E;
        }
        else if (farthest.Dist >= 2)
        {
            spawn = farthest.S;
            goal = farthest.E;
        }
        else
        {
            return false;
        }

        path = BfsShortestPath(spawn, goal, draft.Width, draft.Height, draft.Floor, draft.Obstacles);
        return path != null && path.Count >= 3;
    }

    private static List<Cell> PlaceFoods(
        LayoutDraft draft,
        CompactTopologyKind kind,
        HashSet<Cell> walkable,
        Cell spawn,
        Cell goal,
        List<Cell> staticPath,
        Dictionary<Cell, int> distS,
        Dictionary<Cell, int> distE,
        int targetCount,
        int maxCount,
        int maxInitialMaxLen,
        int maxFoodLenGain,
        ref int initialMaxLen,
        ref int foodLenGain,
        DeterministicRng rng)
    {
        var pathSet = new HashSet<Cell>(staticPath);
        int staticDist = distS[goal];
        Dictionary<Cell, int> branches = ComputeSpawnBranches(
            spawn, draft.Width, draft.Height, draft.Floor, draft.Obstacles);
        bool emphasizeBranch = kind is CompactTopologyKind.TwinChamber or CompactTopologyKind.RingIsland;

        var chosen = new List<Cell>();
        var chosenSet = new HashSet<Cell> { spawn, goal };
        var coveredBranches = new HashSet<int>();
        var coveredSides = new HashSet<int>();
        List<Cell> candidates = SortedCells(walkable);

        int initialReach = initialMaxLen - 1;
        int currentReach = initialReach;

        for (int fi = 0; fi < targetCount; fi++)
        {
            Cell best = default;
            double bestScore = double.NegativeInfinity;
            bool found = false;

            int firstBranch = chosen.Count > 0 && branches.TryGetValue(chosen[0], out int fb) ? fb : -1;
            int firstSide = chosen.Count > 0 ? SignedSide(chosen[0], spawn, goal) : 0;

            foreach (Cell c in candidates)
            {
                if (chosenSet.Contains(c)) continue;
                if (!distS.TryGetValue(c, out int ds) || !distE.TryGetValue(c, out int de)) continue;

                // 若当前身长尚不够直达终点，前序食物必须落在当前可达步程内，保证静态可启动。
                bool needReachable = currentReach < staticDist;
                if (needReachable && ds > currentReach) continue;

                int detour = ds + de - staticDist;
                int bc = branches.TryGetValue(c, out int bval) ? bval : -1;
                int side = SignedSide(c, spawn, goal);
                int fwdDot = ForwardDot(c, spawn, goal);
                double score = 0.0;

                if (draft.PreferredFoodCells.Contains(c)) score += 5.5;
                if (pathSet.Contains(c))
                {
                    // 抑制把全部食物线性排在 S->E 最短路上导致白给。
                    score -= emphasizeBranch ? 6.5 : 4.5;
                }
                else
                {
                    score += 4.0 + Math.Min(detour, 6) * 1.15;
                }

                int deg = WalkableDegree(c, draft.Floor, draft.Obstacles);
                if (deg == 1) score += 4.5;       // 深袋尽头，强迫探袋折返
                else if (deg == 2) score += 1.8;  // 支路/走廊

                if (fi == 0)
                {
                    if (ds >= 2 && ds <= Math.Max(3, initialReach)) score += 2.0;
                    if (side != 0) score += emphasizeBranch ? 3.5 : 2.0;
                    if (fwdDot <= 0) score += emphasizeBranch ? 2.5 : 1.5;
                }
                else if (fi == 1)
                {
                    // 第 2 颗花瓣强烈倾向落在相对 Spawn 的不同分支 / 另一侧，开局即形成真实顺序抉择。
                    bool diffBranch = bc >= 0 && firstBranch >= 0 && bc != firstBranch;
                    bool oppSide = side != 0 && firstSide != 0 && side != firstSide;
                    if (diffBranch) score += emphasizeBranch ? 8.5 : 5.5;
                    if (oppSide) score += emphasizeBranch ? 8.5 : 5.5;
                    if (!diffBranch && !oppSide && bc == firstBranch && side == firstSide)
                    {
                        score -= emphasizeBranch ? 4.5 : 2.5;
                    }
                    if (ds >= 2 && ds <= initialReach)
                    {
                        score += emphasizeBranch ? 4.5 : 2.5;
                    }
                }
                else
                {
                    if (bc >= 0 && !coveredBranches.Contains(bc)) score += emphasizeBranch ? 4.5 : 3.0;
                    if (side != 0 && !coveredSides.Contains(side)) score += emphasizeBranch ? 4.5 : 3.0;
                }

                if (chosen.Count > 0)
                {
                    int minD = MinManhattan(c, chosen);
                    if (minD <= 1) score -= 5.5;
                    else if (minD == 2) score -= 2.0;
                }
                score += rng.NextDouble() * 2.2;

                if (!found || score > bestScore)
                {
                    bestScore = score;
                    best = c;
                    found = true;
                }
            }

            if (!found)
            {
                if (initialMaxLen < maxInitialMaxLen)
                {
                    initialMaxLen++;
                    initialReach++;
                    currentReach++;
                    fi--;
                    continue;
                }
                break;
            }

            chosen.Add(best);
            chosenSet.Add(best);
            if (branches.TryGetValue(best, out int chosenBranch) && chosenBranch >= 0)
            {
                coveredBranches.Add(chosenBranch);
            }
            int chosenSide = SignedSide(best, spawn, goal);
            if (chosenSide != 0)
            {
                coveredSides.Add(chosenSide);
            }
            currentReach += foodLenGain;
        }

        // 在档位紧凑预算上限内保证吃完食物可覆盖 staticDist（优先补可达分叉花瓣，其次才放宽参数）。
        while (currentReach < staticDist)
        {
            if (chosen.Count < maxCount)
            {
                Cell extra = default;
                double extraScore = double.NegativeInfinity;
                bool hasExtra = false;
                foreach (Cell c in candidates)
                {
                    if (chosenSet.Contains(c)) continue;
                    if (!distS.TryGetValue(c, out int ds) || ds > currentReach) continue;
                    double s = (pathSet.Contains(c) ? -3.0 : 3.0)
                        + (MinManhattan(c, chosen) >= 2 ? 2.0 : -2.0)
                        + rng.NextDouble();
                    if (!hasExtra || s > extraScore)
                    {
                        extraScore = s;
                        extra = c;
                        hasExtra = true;
                    }
                }
                if (hasExtra)
                {
                    chosen.Add(extra);
                    chosenSet.Add(extra);
                    currentReach += foodLenGain;
                    continue;
                }
            }
            if (foodLenGain < maxFoodLenGain && chosen.Count > 0)
            {
                foodLenGain++;
                currentReach += chosen.Count;
                continue;
            }
            if (initialMaxLen < maxInitialMaxLen)
            {
                initialMaxLen++;
                currentReach++;
                continue;
            }
            break;
        }

        return chosen;
    }
}
