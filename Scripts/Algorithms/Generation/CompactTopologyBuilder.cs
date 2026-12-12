using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

public enum CompactTopologyKind
{
    RingIsland,
    TwinChamber,
    PocketCorridor,
    ClusterPillar,
}

public sealed class CompactSkeleton
{
    public CompactTopologyKind Kind;
    public int Width;
    public int Height;
    public List<Cell> Floor = new();
    public HashSet<Cell> Obstacles = new();
    public Cell Spawn;
    public Cell Goal;
    public List<Cell> Foods = new();
    public List<Cell> MechCenters = new();
    public List<int> MechInitialLevels = new();
    public int InitialMaxLen;
    public int FoodLenGain;
    public int GrowthInterval;
    public int MechanismCap = 4;
    public string TopologyTag = "";
}

/// <summary>
/// 紧凑有机拓扑骨架构建器：产出 4 类面向“身体 × 花丛”交互的小棋盘骨架
/// （RingIsland / TwinChamber / PocketCorridor / ClusterPillar）。
/// 保证单连通、无 3×3 纯空地、无 1 格悬空/死胡同刺、均度 ~2.1–2.7、
/// 花丛覆盖格 ≤ 58，且初始参数保证静态可达以便演化器收紧。
/// </summary>
public static class CompactTopologyBuilder
{
    private const int MinWalkableCells = 40;
    private const int MaxWalkableCells = 95;
    private const double TargetMinDegree = 2.10;
    private const double TargetMaxDegree = 2.70;
    private const int MaxFlowerCoverCells = 58;
    private const int PreferredFlowerCoverCells = 54;

    private static readonly Cell[][] PillarTemplates =
    {
        new[] { new Cell(0, 0), new Cell(1, 0) },
        new[] { new Cell(0, 0), new Cell(0, 1) },
        new[] { new Cell(0, 0), new Cell(1, 0), new Cell(0, 1) },
        new[] { new Cell(0, 0), new Cell(1, 0), new Cell(1, 1) },
        new[] { new Cell(0, 0), new Cell(0, 1), new Cell(1, 1) },
        new[] { new Cell(1, 0), new Cell(0, 1), new Cell(1, 1) },
        new[] { new Cell(0, 0), new Cell(1, 0), new Cell(2, 0) },
        new[] { new Cell(0, 0), new Cell(0, 1), new Cell(0, 2) },
        new[] { new Cell(0, 0), new Cell(1, 0), new Cell(0, 1), new Cell(1, 1) },
    };

    private sealed class LayoutDraft
    {
        public int Width;
        public int Height;
        public HashSet<Cell> Floor = new();
        public HashSet<Cell> Obstacles = new();
        public HashSet<Cell> ProtectedWalkable = new();
        public HashSet<Cell> ProtectedObstacles = new();
        public HashSet<Cell> PreferredSpawnZone = new();
        public HashSet<Cell> PreferredGoalZone = new();
        public HashSet<Cell> PreferredFoodCells = new();
        public HashSet<Cell> PreferredMechCells = new();
    }

    public static CompactSkeleton Build(CompactTopologyKind kind, string tier, DeterministicRng rng)
    {
        string safeTier = NormalizeTier(tier);
        rng ??= new DeterministicRng(0x517CC1B727220A95UL);

        CompactSkeleton best = null;
        double bestPenalty = double.PositiveInfinity;

        for (int attempt = 0; attempt < 28; attempt++)
        {
            LayoutDraft draft = BuildRawLayout(kind, safeTier, rng);
            if (draft == null)
            {
                continue;
            }
            PolishTopology(draft, kind, rng);
            if (!TryPopulateSkeleton(draft, kind, safeTier, rng, out CompactSkeleton sk, out double penalty))
            {
                continue;
            }
            if (penalty <= 0.001)
            {
                return sk;
            }
            if (penalty < bestPenalty)
            {
                bestPenalty = penalty;
                best = sk;
            }
        }

        if (best != null)
        {
            return best;
        }

        // 兜底：使用确定性尺寸重试基础环岛/柱群并强制修补。
        LayoutDraft fallback = BuildFallbackLayout(kind, safeTier, rng);
        PolishTopology(fallback, kind, rng);
        TryPopulateSkeleton(fallback, kind, safeTier, rng, out CompactSkeleton fbSk, out _);
        return fbSk ?? BuildMinimalEmergencySkeleton(kind, safeTier);
    }

    public static LevelSpec ToSpec(CompactSkeleton sk, long seed, string tier, string name)
    {
        if (sk == null)
        {
            throw new ArgumentNullException(nameof(sk));
        }

        string safeTier = NormalizeTier(tier);
        var floorSet = new HashSet<Cell>(sk.Floor);
        foreach (Cell obs in sk.Obstacles)
        {
            floorSet.Add(obs);
        }
        floorSet.Add(sk.Spawn);
        floorSet.Add(sk.Goal);
        foreach (Cell food in sk.Foods)
        {
            floorSet.Add(food);
        }
        foreach (Cell mech in sk.MechCenters)
        {
            floorSet.Add(mech);
        }

        List<Cell> floorList = SortedCells(floorSet);
        List<Cell> obstacleList = SortedCells(sk.Obstacles);
        int walkableCount = floorList.Count - obstacleList.Count;

        var spec = new LevelSpec
        {
            SchemaVersion = 2,
            GeneratorVersion = 1,
            Seed = seed,
            LevelId = (int)((ulong)seed & 0x3FFFFFFFUL),
            Name = string.IsNullOrEmpty(name) ? $"Compact_{sk.Kind}_{seed}" : name,
            Tier = safeTier,
            Origin = Cell.Zero,
            Width = sk.Width,
            Height = sk.Height,
            Spawn = sk.Spawn,
            Goal = sk.Goal,
            InitialMaxLen = sk.InitialMaxLen,
            FoodLenGain = sk.FoodLenGain,
            GrowthInterval = sk.GrowthInterval,
            MechanismCap = sk.MechanismCap,
            GenerationSource = "evolution",
            ParamSignature =
                $"{sk.TopologyTag}|W={sk.Width}x{sk.Height}|Walk={walkableCount}" +
                $"|F={sk.Foods.Count}|K={sk.MechCenters.Count}" +
                $"|L0={sk.InitialMaxLen}|G={sk.FoodLenGain}|I={sk.GrowthInterval}|C={sk.MechanismCap}",
        };
        spec.Floor.AddRange(floorList);
        spec.Obstacles.AddRange(obstacleList);
        spec.Foods.AddRange(sk.Foods);
        spec.MechCenters.AddRange(sk.MechCenters);
        spec.MechInitialLevels.AddRange(sk.MechInitialLevels);
        return spec;
    }

    public static bool IsWalkableConnected(
        int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (width <= 0 || height <= 0 || floor == null || floor.Count == 0)
        {
            return false;
        }
        Cell start = default;
        int walkableCount = 0;
        foreach (Cell c in floor)
        {
            if (c.X < 0 || c.Y < 0 || c.X >= width || c.Y >= height)
            {
                continue;
            }
            if (obstacles != null && obstacles.Contains(c))
            {
                continue;
            }
            if (walkableCount == 0)
            {
                start = c;
            }
            walkableCount++;
        }
        if (walkableCount == 0)
        {
            return false;
        }
        var visited = new HashSet<Cell>(walkableCount) { start };
        var queue = new Queue<Cell>();
        queue.Enqueue(start);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height)
                {
                    continue;
                }
                if (!floor.Contains(n) || (obstacles != null && obstacles.Contains(n)))
                {
                    continue;
                }
                if (visited.Add(n))
                {
                    queue.Enqueue(n);
                }
            }
        }
        return visited.Count == walkableCount;
    }

    public static double AverageWalkableDegree(HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (floor == null || floor.Count == 0)
        {
            return 0.0;
        }
        int walkableCount = 0;
        int degreeSum = 0;
        foreach (Cell c in floor)
        {
            if (obstacles != null && obstacles.Contains(c))
            {
                continue;
            }
            walkableCount++;
            foreach (Cell n in GridModel.Neighbors(c))
            {
                if (floor.Contains(n) && (obstacles == null || !obstacles.Contains(n)))
                {
                    degreeSum++;
                }
            }
        }
        return walkableCount == 0 ? 0.0 : (double)degreeSum / walkableCount;
    }

    // ── 四类拓扑原型构建 ─────────────────────────────────────────

    private static LayoutDraft BuildRawLayout(
        CompactTopologyKind kind, string tier, DeterministicRng rng)
    {
        return kind switch
        {
            CompactTopologyKind.RingIsland => BuildRingIsland(tier, rng),
            CompactTopologyKind.TwinChamber => BuildTwinChamber(tier, rng),
            CompactTopologyKind.PocketCorridor => BuildPocketCorridor(tier, rng),
            CompactTopologyKind.ClusterPillar => BuildClusterPillar(tier, rng),
            _ => BuildRingIsland(tier, rng),
        };
    }

    /// <summary>
    /// 环岛（8x7–11x9）：有机轮廓 + 1–2 个非对称中岛 + 1–2 处侧袋；
    /// 环道宽度 1–2 格，天然适合绕岛闭合大截断与岛缘花丛穿道。
    /// </summary>
    private static LayoutDraft BuildRingIsland(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 8 + rng.NextInt(2),   // 8..9
            "normal" => 9 + rng.NextInt(2), // 9..10
            _ => 9 + rng.NextInt(3),        // 9..11
        };
        int h = tier switch
        {
            "easy" => 7 + rng.NextInt(2),   // 7..8
            "normal" => 7 + rng.NextInt(2), // 7..8
            _ => 8 + rng.NextInt(2),        // 8..9
        };

        var draft = new LayoutDraft { Width = w, Height = h };
        CarveOrganicSilhouette(draft, rng, trimDepth: 2, edgeBites: 1 + rng.NextInt(2));

        // 主岛：避开最外圈 1–2 格，保留完整可走环道。
        int iw = w >= 10 ? 2 + rng.NextInt(2) : 2;
        int ih = h >= 8 ? 2 + rng.NextInt(2) : 2;
        int x0 = Math.Clamp((w - iw) / 2 + rng.NextInt(3) - 1, 2, w - iw - 2);
        int y0 = Math.Clamp((h - ih) / 2 + rng.NextInt(3) - 1, 2, h - ih - 2);

        var islandCells = new List<Cell>();
        for (int y = y0; y < y0 + ih; y++)
        {
            for (int x = x0; x < x0 + iw; x++)
            {
                Cell c = new(x, y);
                if (draft.Floor.Contains(c))
                {
                    draft.Obstacles.Add(c);
                    draft.ProtectedObstacles.Add(c);
                    islandCells.Add(c);
                }
            }
        }

        // 非对称凸起（L/T 伸臂），让左右/上下环道宽度不同。
        var armCandidates = new List<Cell>();
        foreach (Cell c in islandCells)
        {
            foreach (Cell n in GridModel.Neighbors(c))
            {
                if (n.X >= 2 && n.X <= w - 3 && n.Y >= 2 && n.Y <= h - 3
                    && draft.Floor.Contains(n) && !draft.Obstacles.Contains(n))
                {
                    armCandidates.Add(n);
                }
            }
        }
        armCandidates = SortedCells(new HashSet<Cell>(armCandidates));
        rng.Shuffle(armCandidates);
        int extraArms = 1 + rng.NextInt(2);
        for (int i = 0; i < armCandidates.Count && extraArms > 0; i++)
        {
            Cell arm = armCandidates[i];
            draft.Obstacles.Add(arm);
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles))
            {
                draft.Obstacles.Remove(arm);
            }
            else
            {
                islandCells.Add(arm);
                extraArms--;
            }
        }

        // 大盘或高难加第二座副岛（2–3 格），形成双环 / 8 字通道。
        bool wantSecondIsland = w >= 10 || (tier is "hard" or "expert") || rng.NextInt(2) == 0;
        if (wantSecondIsland)
        {
            var secCandidates = new List<Cell>();
            for (int y = 2; y <= h - 3; y++)
            {
                for (int x = 2; x <= w - 3; x++)
                {
                    Cell c = new(x, y);
                    if (!draft.Floor.Contains(c) || draft.Obstacles.Contains(c))
                    {
                        continue;
                    }
                    int minD = MinManhattan(c, islandCells);
                    if (minD >= 2 && minD <= 4)
                    {
                        secCandidates.Add(c);
                    }
                }
            }
            rng.Shuffle(secCandidates);
            foreach (Cell anchor in secCandidates)
            {
                Cell partner = rng.NextInt(2) == 0
                    ? new Cell(anchor.X + 1, anchor.Y)
                    : new Cell(anchor.X, anchor.Y + 1);
                if (partner.X > w - 3 || partner.Y > h - 3
                    || !draft.Floor.Contains(partner) || draft.Obstacles.Contains(partner))
                {
                    continue;
                }
                if (MinManhattan(partner, islandCells) < 2)
                {
                    continue;
                }
                draft.Obstacles.Add(anchor);
                draft.Obstacles.Add(partner);
                if (IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                    && CountWalkable(draft.Floor, draft.Obstacles) >= MinWalkableCells + 4)
                {
                    islandCells.Add(anchor);
                    islandCells.Add(partner);
                    break;
                }
                draft.Obstacles.Remove(anchor);
                draft.Obstacles.Remove(partner);
            }
        }

        // 外缘 1–2 处短墙齿，形成侧袋并打散 3x3 空地。
        AddEdgeTeeth(draft, 1 + rng.NextInt(2), rng);

        // 优先花位：岛边缘（岛自身邻近环道格 + 紧邻岛的环道格）。
        foreach (Cell c in islandCells)
        {
            if (HasWalkableNeighbor(c, draft.Floor, draft.Obstacles))
            {
                draft.PreferredMechCells.Add(c);
            }
            foreach (Cell n in GridModel.Neighbors(c))
            {
                if (IsWalkable(n, draft.Floor, draft.Obstacles))
                {
                    draft.PreferredMechCells.Add(n);
                }
            }
        }

        // 优先侧袋食物：外缘贴墙角。
        foreach (Cell c in draft.Floor)
        {
            if (!draft.Obstacles.Contains(c) && WalkableDegree(c, draft.Floor, draft.Obstacles) <= 2)
            {
                draft.PreferredFoodCells.Add(c);
            }
        }

        // 起终点偏好：环岛对侧。
        bool horizontalSplit = rng.NextInt(2) == 0;
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c))
            {
                continue;
            }
            if (horizontalSplit)
            {
                if (c.X <= 2) draft.PreferredSpawnZone.Add(c);
                if (c.X >= w - 3) draft.PreferredGoalZone.Add(c);
            }
            else
            {
                if (c.Y <= 2) draft.PreferredSpawnZone.Add(c);
                if (c.Y >= h - 3) draft.PreferredGoalZone.Add(c);
            }
        }

        return draft;
    }

    /// <summary>
    /// 双/三腔室（8x6–12x8）：锯齿隔墙切出 2–3 个紧凑腔室，留 1–2 道 1–2 格窄门；
    /// 初始花丛优先放在门旁（负初始等级 -4..-1），引导抢门或身体挡花守门。
    /// </summary>
    private static LayoutDraft BuildTwinChamber(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 9 + rng.NextInt(2),   // 9..10
            "normal" => 9 + rng.NextInt(3), // 9..11
            _ => 10 + rng.NextInt(3),       // 10..12
        };
        int h = tier switch
        {
            "easy" => w >= 10 ? 6 + rng.NextInt(2) : 7, // 10x6..10x7 or 9x7 (>= 60 cells)
            "normal" => 7 + rng.NextInt(2),             // 7..8
            _ => 7 + rng.NextInt(2),                    // 7..8
        };

        var draft = new LayoutDraft { Width = w, Height = h };
        CarveOrganicSilhouette(draft, rng, trimDepth: 1 + rng.NextInt(2), edgeBites: 1);

        bool verticalDivider = w >= h + 2 || rng.NextInt(4) != 0;
        int dividerCount = verticalDivider && w >= 11 && (tier is "hard" or "expert") && rng.NextInt(2) == 0
            ? 2
            : 1;

        var gateCells = new List<Cell>();
        var dividerWallCells = new List<Cell>();

        if (verticalDivider)
        {
            for (int d = 0; d < dividerCount; d++)
            {
                int baseX = dividerCount == 1
                    ? w / 2 + rng.NextInt(3) - 1
                    : (d == 0 ? Math.Max(3, w / 3) : Math.Min(w - 4, (2 * w) / 3));
                baseX = Math.Clamp(baseX, 3, w - 4);

                int[] wallX = new int[h];
                int curOffset = 0;
                for (int y = 0; y < h; y++)
                {
                    if (y > 0 && rng.NextInt(3) == 0)
                    {
                        curOffset = Math.Clamp(curOffset + (rng.NextInt(2) == 0 ? -1 : 1), -1, 1);
                    }
                    wallX[y] = Math.Clamp(baseX + curOffset, 2, w - 3);
                }

                // 决定 1 道或 2 道门。
                bool twoGates = dividerCount == 1 && h >= 7
                    && (tier == "easy" ? rng.NextInt(3) != 0 : rng.NextInt(2) == 0);
                var gateRows = new HashSet<int>();
                if (twoGates)
                {
                    int topGate = 1 + rng.NextInt(Math.Max(1, h / 2 - 1));
                    int botGate = Math.Clamp(h - 2 - rng.NextInt(Math.Max(1, h / 2 - 1)), topGate + 3, h - 2);
                    gateRows.Add(topGate);
                    gateRows.Add(botGate);
                }
                else
                {
                    int gateY = 1 + rng.NextInt(Math.Max(1, h - 2));
                    gateRows.Add(gateY);
                    if (tier == "easy" && h >= 7 && rng.NextInt(2) == 0 && gateY + 1 < h - 1)
                    {
                        gateRows.Add(gateY + 1);
                    }
                }

                for (int y = 0; y < h; y++)
                {
                    Cell c = new(wallX[y], y);
                    if (gateRows.Contains(y))
                    {
                        draft.Floor.Add(c);
                        draft.Obstacles.Remove(c);
                        gateCells.Add(c);
                        ProtectGateTriplet(draft, c, verticalDivider: true);
                        continue;
                    }
                    if (draft.Floor.Contains(c))
                    {
                        draft.Obstacles.Add(c);
                        draft.ProtectedObstacles.Add(c);
                        dividerWallCells.Add(c);
                    }
                    // 防斜向穿透：锯齿折弯处补 1 格连接。
                    if (y > 0 && wallX[y] != wallX[y - 1]
                        && !gateRows.Contains(y - 1))
                    {
                        Cell bridge = new(wallX[y - 1], y);
                        if (draft.Floor.Contains(bridge) && !draft.ProtectedWalkable.Contains(bridge))
                        {
                            draft.Obstacles.Add(bridge);
                            draft.ProtectedObstacles.Add(bridge);
                            dividerWallCells.Add(bridge);
                        }
                    }
                }
            }

            // 起终点分居左右两端腔室。
            int leftMax = dividerCount == 1 ? w / 2 - 2 : w / 3 - 1;
            int rightMin = dividerCount == 1 ? w / 2 + 2 : (2 * w) / 3 + 1;
            bool swap = rng.NextInt(2) == 0;
            foreach (Cell c in draft.Floor)
            {
                if (draft.Obstacles.Contains(c)) continue;
                if (c.X <= Math.Max(1, leftMax))
                {
                    (swap ? draft.PreferredGoalZone : draft.PreferredSpawnZone).Add(c);
                }
                else if (c.X >= Math.Min(w - 2, rightMin))
                {
                    (swap ? draft.PreferredSpawnZone : draft.PreferredGoalZone).Add(c);
                }
            }
        }
        else
        {
            int baseY = Math.Clamp(h / 2 + rng.NextInt(3) - 1, 2, h - 3);
            int[] wallY = new int[w];
            int curOffset = 0;
            for (int x = 0; x < w; x++)
            {
                if (x > 0 && rng.NextInt(3) == 0)
                {
                    curOffset = Math.Clamp(curOffset + (rng.NextInt(2) == 0 ? -1 : 1), -1, 1);
                }
                wallY[x] = Math.Clamp(baseY + curOffset, 2, h - 3);
            }

            bool twoGates = w >= 9 && rng.NextInt(2) == 0;
            var gateCols = new HashSet<int>();
            if (twoGates)
            {
                int leftGate = 1 + rng.NextInt(Math.Max(1, w / 2 - 2));
                int rightGate = Math.Clamp(w - 2 - rng.NextInt(Math.Max(1, w / 2 - 2)), leftGate + 3, w - 2);
                gateCols.Add(leftGate);
                gateCols.Add(rightGate);
            }
            else
            {
                int gateX = 2 + rng.NextInt(Math.Max(1, w - 4));
                gateCols.Add(gateX);
            }

            for (int x = 0; x < w; x++)
            {
                Cell c = new(x, wallY[x]);
                if (gateCols.Contains(x))
                {
                    draft.Floor.Add(c);
                    draft.Obstacles.Remove(c);
                    gateCells.Add(c);
                    ProtectGateTriplet(draft, c, verticalDivider: false);
                    continue;
                }
                if (draft.Floor.Contains(c))
                {
                    draft.Obstacles.Add(c);
                    draft.ProtectedObstacles.Add(c);
                    dividerWallCells.Add(c);
                }
                if (x > 0 && wallY[x] != wallY[x - 1] && !gateCols.Contains(x - 1))
                {
                    Cell bridge = new(x, wallY[x - 1]);
                    if (draft.Floor.Contains(bridge) && !draft.ProtectedWalkable.Contains(bridge))
                    {
                        draft.Obstacles.Add(bridge);
                        draft.ProtectedObstacles.Add(bridge);
                        dividerWallCells.Add(bridge);
                    }
                }
            }

            bool swap = rng.NextInt(2) == 0;
            foreach (Cell c in draft.Floor)
            {
                if (draft.Obstacles.Contains(c)) continue;
                if (c.Y <= Math.Max(1, baseY - 2))
                {
                    (swap ? draft.PreferredGoalZone : draft.PreferredSpawnZone).Add(c);
                }
                else if (c.Y >= Math.Min(h - 2, baseY + 2))
                {
                    (swap ? draft.PreferredSpawnZone : draft.PreferredGoalZone).Add(c);
                }
            }
        }

        // 各腔室内撒 2–4 格小柱/墙齿，打破空房间。
        AddChamberNubs(draft, 2 + rng.NextInt(3), rng);

        // 优先花位：门旁隔墙格 & 紧邻门的腔室入口格。
        foreach (Cell g in gateCells)
        {
            foreach (Cell n in GridModel.Neighbors(g))
            {
                if (draft.Floor.Contains(n))
                {
                    draft.PreferredMechCells.Add(n);
                }
            }
            for (int dy = -1; dy <= 1; dy++)
            {
                for (int dx = -1; dx <= 1; dx++)
                {
                    Cell diag = new(g.X + dx, g.Y + dy);
                    if (draft.Floor.Contains(diag) && !diag.Equals(g))
                    {
                        draft.PreferredMechCells.Add(diag);
                    }
                }
            }
        }
        foreach (Cell wCell in dividerWallCells)
        {
            if (MinManhattan(wCell, gateCells) <= 2 && HasWalkableNeighbor(wCell, draft.Floor, draft.Obstacles))
            {
                draft.PreferredMechCells.Add(wCell);
            }
        }

        // 优先食物位：远离门的腔室角落。
        foreach (Cell c in draft.Floor)
        {
            if (!draft.Obstacles.Contains(c) && MinManhattan(c, gateCells) >= 3)
            {
                draft.PreferredFoodCells.Add(c);
            }
        }

        return draft;
    }

    /// <summary>
    /// 袋状曲廊（7x6–11x8）：蛇形主廊 + 2–4 条深度 2–4 的侧袋 + 1 条跨段捷径；
    /// 食物偏好深侧袋，花丛偏好路口/交汇点。
    /// </summary>
    private static LayoutDraft BuildPocketCorridor(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 9 + rng.NextInt(2),   // 9..10
            "normal" => 9 + rng.NextInt(2), // 9..10
            _ => 9 + rng.NextInt(3),        // 9..11
        };
        int h = 7 + rng.NextInt(2); // 7..8

        var draft = new LayoutDraft { Width = w, Height = h };
        // 先建大有机底板，默认全是障碍，再雕刻走廊与侧袋。
        CarveOrganicSilhouette(draft, rng, trimDepth: 1, edgeBites: 0);
        foreach (Cell c in draft.Floor)
        {
            draft.Obstacles.Add(c);
        }

        bool flipX = rng.NextInt(2) == 0;
        bool flipY = rng.NextInt(2) == 0;
        Cell MapPt(int x, int y) => new(
            Math.Clamp(flipX ? w - 1 - x : x, 0, w - 1),
            Math.Clamp(flipY ? h - 1 - y : y, 0, h - 1));

        // 1) 雕刻蛇形主廊（3–4 个折点，形成 S / Z 弯道）。
        int midX1 = Math.Clamp(w / 3 + rng.NextInt(2), 2, w - 4);
        int midX2 = Math.Clamp((2 * w) / 3 + rng.NextInt(2) - 1, midX1 + 2, w - 2);
        var waypoints = new List<Cell>
        {
            MapPt(1, 1 + rng.NextInt(2)),
            MapPt(midX1, 1 + rng.NextInt(2)),
            MapPt(midX1, h - 2 - rng.NextInt(2)),
            MapPt(midX2, h - 2 - rng.NextInt(2)),
            MapPt(midX2, 1 + rng.NextInt(2)),
            MapPt(w - 2, h - 2 - rng.NextInt(2)),
        };

        var spine = new List<Cell>();
        var spineSet = new HashSet<Cell>();
        for (int i = 0; i < waypoints.Count - 1; i++)
        {
            CarveSegment(draft, waypoints[i], waypoints[i + 1], spine, spineSet, rng);
        }

        // 选择性加宽部分主廊段落至 2 格宽（不构成 3x3 空地），提高可走格数与走位空间。
        var spineCopy = new List<Cell>(spine);
        rng.Shuffle(spineCopy);
        int widenBudget = Math.Max(8, w + h - 4);
        foreach (Cell sc in spineCopy)
        {
            if (widenBudget <= 0) break;
            Cell[] dirs = { new(1, 0), new(-1, 0), new(0, 1), new(0, -1) };
            rng.Shuffle(dirs);
            foreach (Cell d in dirs)
            {
                Cell nb = sc + d;
                if (nb.X < 0 || nb.Y < 0 || nb.X >= w || nb.Y >= h) continue;
                if (!draft.Floor.Contains(nb) || !draft.Obstacles.Contains(nb)) continue;
                draft.Obstacles.Remove(nb);
                if (HasOpen3x3Near(nb, w, h, draft.Floor, draft.Obstacles))
                {
                    draft.Obstacles.Add(nb);
                    continue;
                }
                widenBudget--;
                break;
            }
        }

        // 2) 雕刻 2–4 条深度 2–4 的深侧袋（绝不做 1 格短刺）。
        int targetPockets = tier switch
        {
            "easy" => 2 + rng.NextInt(2),   // 2..3
            "normal" => 3 + rng.NextInt(2), // 3..4
            _ => 3 + rng.NextInt(2),        // 3..4
        };
        var usedAnchors = new List<Cell>();
        var pocketCandidates = new List<Cell>(spine);
        rng.Shuffle(pocketCandidates);
        int pocketsCarved = 0;

        foreach (Cell anchor in pocketCandidates)
        {
            if (pocketsCarved >= targetPockets) break;
            if (MinManhattan(anchor, usedAnchors) < 2) continue;

            if (TryCarveDeepPocket(draft, anchor, 2 + rng.NextInt(3), rng, out List<Cell> pocket))
            {
                pocketsCarved++;
                usedAnchors.Add(anchor);
                draft.PreferredMechCells.Add(anchor);
                foreach (Cell n in GridModel.Neighbors(anchor))
                {
                    if (draft.Floor.Contains(n))
                    {
                        draft.PreferredMechCells.Add(n);
                    }
                }
                // 侧袋中深部作为优先食物格（非路口格）。
                for (int pi = 1; pi < pocket.Count; pi++)
                {
                    draft.PreferredFoodCells.Add(pocket[pi]);
                }
            }
        }

        // 3) 雕刻 1 条跨段捷径（连结图距离 >= 6 但曼哈顿距离 2..4 的两格），形成回环。
        TryCarveCrossLink(draft, rng);

        // 4) 若可走格仍不足 40，继续有限度拓宽主廊或加一条深袋（严格禁止 3x3 空地）。
        int safety = 0;
        while (CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells + 2 && safety++ < 80)
        {
            if (!TryExpandCorridorCell(draft, rng))
            {
                break;
            }
        }

        // 5) 裁剪外围远离可走区的死墙角，使轮廓紧致有机（保持包围盒范围）。
        TrimOuterDeadWalls(draft);

        // 起终点偏好主廊两端。
        if (spine.Count >= 6)
        {
            int endBand = Math.Max(3, spine.Count / 5);
            for (int i = 0; i < endBand; i++)
            {
                if (IsWalkable(spine[i], draft.Floor, draft.Obstacles))
                {
                    draft.PreferredSpawnZone.Add(spine[i]);
                }
                int rev = spine.Count - 1 - i;
                if (IsWalkable(spine[rev], draft.Floor, draft.Obstacles))
                {
                    draft.PreferredGoalZone.Add(spine[rev]);
                }
            }
        }

        // 交汇点（度 >= 3 的路口）补充进花丛偏好。
        foreach (Cell c in draft.Floor)
        {
            if (!draft.Obstacles.Contains(c) && WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
            {
                draft.PreferredMechCells.Add(c);
            }
        }

        return draft;
    }

    /// <summary>
    /// 柱群（7x6–10x8）：有机轮廓 + 22–34% 聚簇型障碍柱/L墙，无 3×3 纯空地；
    /// 花丛优先中路核心区。
    /// </summary>
    private static LayoutDraft BuildClusterPillar(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 9 + rng.NextInt(2),   // 9..10
            "normal" => 9 + rng.NextInt(2), // 9..10
            _ => 9 + rng.NextInt(2),        // 9..10
        };
        int h = tier == "easy"
            ? (w >= 10 ? 7 : 7 + rng.NextInt(2))
            : 7 + rng.NextInt(2); // 7..8

        var draft = new LayoutDraft { Width = w, Height = h };
        CarveOrganicSilhouette(draft, rng, trimDepth: 1 + rng.NextInt(2), edgeBites: 1 + rng.NextInt(2));

        double ratio = 0.22 + rng.NextDouble() * 0.12; // 22%..34%
        int targetObs = Math.Max(8, (int)Math.Round(draft.Floor.Count * ratio));
        int maxObsAllowed = Math.Max(targetObs, draft.Floor.Count - MinWalkableCells - 2);
        targetObs = Math.Min(targetObs, maxObsAllowed);

        var placedClusters = new List<Cell>();
        for (int tries = 0; tries < 90 && draft.Obstacles.Count < targetObs; tries++)
        {
            Cell[] tpl = PillarTemplates[rng.NextInt(PillarTemplates.Length)];
            int ax = 1 + rng.NextInt(Math.Max(1, w - 2));
            int ay = 1 + rng.NextInt(Math.Max(1, h - 2));

            var cells = new List<Cell>(tpl.Length);
            bool valid = true;
            foreach (Cell offset in tpl)
            {
                Cell c = new(ax + offset.X, ay + offset.Y);
                if (c.X < 0 || c.Y < 0 || c.X >= w || c.Y >= h
                    || !draft.Floor.Contains(c) || draft.Obstacles.Contains(c))
                {
                    valid = false;
                    break;
                }
                cells.Add(c);
            }
            if (!valid || draft.Obstacles.Count + cells.Count > maxObsAllowed)
            {
                continue;
            }

            // 柱簇间尽量留出 1 格通道，避免粘成一堵实心大墙。
            if (placedClusters.Count > 0 && tries < 60)
            {
                bool touchesExisting = false;
                foreach (Cell c in cells)
                {
                    foreach (Cell n in GridModel.Neighbors(c))
                    {
                        if (draft.Obstacles.Contains(n))
                        {
                            touchesExisting = true;
                            break;
                        }
                    }
                    if (touchesExisting) break;
                }
                if (touchesExisting) continue;
            }

            foreach (Cell c in cells)
            {
                draft.Obstacles.Add(c);
            }
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                || CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells)
            {
                foreach (Cell c in cells)
                {
                    draft.Obstacles.Remove(c);
                }
                continue;
            }
            placedClusters.AddRange(cells);
        }

        // 中路核心区作为优先花位。
        int cxMin = Math.Max(1, w / 3);
        int cxMax = Math.Min(w - 2, (2 * w) / 3);
        int cyMin = Math.Max(1, h / 3);
        int cyMax = Math.Min(h - 2, (2 * h) / 3);
        foreach (Cell c in draft.Floor)
        {
            if (c.X >= cxMin && c.X <= cxMax && c.Y >= cyMin && c.Y <= cyMax
                && HasWalkableNeighbor(c, draft.Floor, draft.Obstacles))
            {
                draft.PreferredMechCells.Add(c);
            }
        }

        // 四角区域作为优先起终点对角。
        bool diagA = rng.NextInt(2) == 0;
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c)) continue;
            if (diagA)
            {
                if (c.X <= 2 && c.Y <= 2) draft.PreferredSpawnZone.Add(c);
                if (c.X >= w - 3 && c.Y >= h - 3) draft.PreferredGoalZone.Add(c);
            }
            else
            {
                if (c.X <= 2 && c.Y >= h - 3) draft.PreferredSpawnZone.Add(c);
                if (c.X >= w - 3 && c.Y <= 2) draft.PreferredGoalZone.Add(c);
            }
        }

        return draft;
    }

    // ── 有机轮廓 & 走廊雕刻辅助 ─────────────────────────────────

    private static void CarveOrganicSilhouette(
        LayoutDraft draft, DeterministicRng rng, int trimDepth, int edgeBites)
    {
        int w = draft.Width;
        int h = draft.Height;
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                draft.Floor.Add(new Cell(x, y));
            }
        }

        // 四个角做非对称削角（每次削 1–3 格），保证不是矩形大盒子。
        int[] cornerMasks = { 0, 1, 2, 3 };
        rng.Shuffle(cornerMasks);
        int cornersToTrim = 3 + rng.NextInt(2); // 3 or 4 corners
        for (int i = 0; i < cornersToTrim; i++)
        {
            int corner = cornerMasks[i];
            int cx = (corner & 1) == 0 ? 0 : w - 1;
            int cy = (corner & 2) == 0 ? 0 : h - 1;
            int dx = cx == 0 ? 1 : -1;
            int dy = cy == 0 ? 1 : -1;

            draft.Floor.Remove(new Cell(cx, cy));
            if (trimDepth >= 2 && rng.NextInt(3) != 0)
            {
                if (rng.NextInt(2) == 0)
                {
                    draft.Floor.Remove(new Cell(cx + dx, cy));
                }
                else
                {
                    draft.Floor.Remove(new Cell(cx, cy + dy));
                }
            }
            if (trimDepth >= 2 && w >= 10 && h >= 8 && rng.NextInt(3) == 0)
            {
                draft.Floor.Remove(new Cell(cx + dx, cy));
                draft.Floor.Remove(new Cell(cx, cy + dy));
            }
        }

        // 1–2 处边缘浅咬口（1–2 格），让轮廓更有手绘感。
        for (int b = 0; b < edgeBites; b++)
        {
            int side = rng.NextInt(4);
            Cell bite = side switch
            {
                0 => new Cell(2 + rng.NextInt(Math.Max(1, w - 4)), 0),
                1 => new Cell(2 + rng.NextInt(Math.Max(1, w - 4)), h - 1),
                2 => new Cell(0, 2 + rng.NextInt(Math.Max(1, h - 4))),
                _ => new Cell(w - 1, 2 + rng.NextInt(Math.Max(1, h - 4))),
            };
            draft.Floor.Remove(bite);
            if (!SpansBoundingBox(draft.Floor, w, h)
                || !IsWalkableConnected(w, h, draft.Floor, draft.Obstacles))
            {
                draft.Floor.Add(bite);
            }
        }
    }

    private static void AddEdgeTeeth(LayoutDraft draft, int count, DeterministicRng rng)
    {
        int w = draft.Width;
        int h = draft.Height;
        var rim = new List<Cell>();
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c)) continue;
            bool onRim = c.X == 0 || c.Y == 0 || c.X == w - 1 || c.Y == h - 1;
            if (onRim && WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
            {
                rim.Add(c);
            }
        }
        rim = SortedCells(new HashSet<Cell>(rim));
        rng.Shuffle(rim);
        int placed = 0;
        foreach (Cell c in rim)
        {
            if (placed >= count) break;
            draft.Obstacles.Add(c);
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                || CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells + 2)
            {
                draft.Obstacles.Remove(c);
                continue;
            }
            placed++;
        }
    }

    private static void ProtectGateTriplet(LayoutDraft draft, Cell gate, bool verticalDivider)
    {
        draft.ProtectedWalkable.Add(gate);
        if (verticalDivider)
        {
            Cell left = new(gate.X - 1, gate.Y);
            Cell right = new(gate.X + 1, gate.Y);
            if (left.X >= 0) { draft.Floor.Add(left); draft.Obstacles.Remove(left); draft.ProtectedWalkable.Add(left); }
            if (right.X < draft.Width) { draft.Floor.Add(right); draft.Obstacles.Remove(right); draft.ProtectedWalkable.Add(right); }
        }
        else
        {
            Cell up = new(gate.X, gate.Y - 1);
            Cell down = new(gate.X, gate.Y + 1);
            if (up.Y >= 0) { draft.Floor.Add(up); draft.Obstacles.Remove(up); draft.ProtectedWalkable.Add(up); }
            if (down.Y < draft.Height) { draft.Floor.Add(down); draft.Obstacles.Remove(down); draft.ProtectedWalkable.Add(down); }
        }
    }

    private static void AddChamberNubs(LayoutDraft draft, int count, DeterministicRng rng)
    {
        int w = draft.Width;
        int h = draft.Height;
        var candidates = new List<Cell>();
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c) || draft.ProtectedWalkable.Contains(c)) continue;
            if (WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
            {
                candidates.Add(c);
            }
        }
        candidates = SortedCells(new HashSet<Cell>(candidates));
        rng.Shuffle(candidates);
        int placed = 0;
        foreach (Cell c in candidates)
        {
            if (placed >= count) break;
            draft.Obstacles.Add(c);
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                || CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells + 2)
            {
                draft.Obstacles.Remove(c);
                continue;
            }
            placed++;
        }
    }

    private static void CarveSegment(
        LayoutDraft draft, Cell from, Cell to, List<Cell> spine, HashSet<Cell> spineSet, DeterministicRng rng)
    {
        Cell cur = from;
        void CarveCell(Cell c)
        {
            draft.Floor.Add(c);
            draft.Obstacles.Remove(c);
            if (spineSet.Add(c))
            {
                spine.Add(c);
            }
        }

        CarveCell(cur);
        while (!cur.Equals(to))
        {
            bool moveX;
            if (cur.X == to.X) moveX = false;
            else if (cur.Y == to.Y) moveX = true;
            else moveX = rng.NextInt(2) == 0;

            cur = moveX
                ? new Cell(cur.X + Math.Sign(to.X - cur.X), cur.Y)
                : new Cell(cur.X, cur.Y + Math.Sign(to.Y - cur.Y));
            CarveCell(cur);
        }
    }

    private static bool TryCarveDeepPocket(
        LayoutDraft draft, Cell anchor, int depth, DeterministicRng rng, out List<Cell> pocket)
    {
        pocket = new List<Cell>();
        Cell[] dirs = { new(1, 0), new(-1, 0), new(0, 1), new(0, -1) };
        rng.Shuffle(dirs);

        foreach (Cell d in dirs)
        {
            var carved = new List<Cell>();
            Cell cur = anchor;
            Cell curDir = d;
            for (int step = 0; step < depth; step++)
            {
                if (step >= 2 && rng.NextInt(2) == 0)
                {
                    // 允许在第 3 格拐 90° 形成 L 型深袋。
                    Cell perp = curDir.X != 0
                        ? new Cell(0, rng.NextInt(2) == 0 ? 1 : -1)
                        : new Cell(rng.NextInt(2) == 0 ? 1 : -1, 0);
                    Cell turn = cur + perp;
                    if (CanCarvePocketCell(draft, turn, cur, carved))
                    {
                        curDir = perp;
                    }
                }
                Cell next = cur + curDir;
                if (!CanCarvePocketCell(draft, next, cur, carved))
                {
                    break;
                }
                carved.Add(next);
                cur = next;
            }

            if (carved.Count >= 2)
            {
                foreach (Cell c in carved)
                {
                    draft.Floor.Add(c);
                    draft.Obstacles.Remove(c);
                }
                pocket = carved;
                return true;
            }
        }
        return false;
    }

    private static bool CanCarvePocketCell(
        LayoutDraft draft, Cell cell, Cell prev, List<Cell> alreadyCarved)
    {
        if (cell.X < 0 || cell.Y < 0 || cell.X >= draft.Width || cell.Y >= draft.Height)
        {
            return false;
        }
        if (!draft.Floor.Contains(cell) || !draft.Obstacles.Contains(cell))
        {
            return false;
        }
        if (alreadyCarved.Contains(cell))
        {
            return false;
        }
        // 除了上一步格 prev 外，不与其他可走格邻接，确保它是真正的独立深袋。
        foreach (Cell n in GridModel.Neighbors(cell))
        {
            if (n.Equals(prev)) continue;
            if (IsWalkable(n, draft.Floor, draft.Obstacles) || alreadyCarved.Contains(n))
            {
                return false;
            }
        }
        return true;
    }

    private static void TryCarveCrossLink(LayoutDraft draft, DeterministicRng rng)
    {
        List<Cell> walkable = SortedCells(WalkableSet(draft.Floor, draft.Obstacles));
        if (walkable.Count < 12) return;
        rng.Shuffle(walkable);

        foreach (Cell a in walkable)
        {
            Dictionary<Cell, int> dist = BfsDistWalkable(a, draft.Width, draft.Height, draft.Floor, draft.Obstacles);
            foreach (Cell d in new[] { new Cell(1, 0), new Cell(-1, 0), new Cell(0, 1), new Cell(0, -1) })
            {
                for (int gap = 1; gap <= 2; gap++)
                {
                    Cell b = new(a.X + d.X * (gap + 1), a.Y + d.Y * (gap + 1));
                    if (!dist.TryGetValue(b, out int gd) || gd < 6)
                    {
                        continue;
                    }
                    bool allBlocked = true;
                    var bridge = new List<Cell>(gap);
                    for (int k = 1; k <= gap; k++)
                    {
                        Cell m = new(a.X + d.X * k, a.Y + d.Y * k);
                        if (!draft.Floor.Contains(m) || !draft.Obstacles.Contains(m))
                        {
                            allBlocked = false;
                            break;
                        }
                        bridge.Add(m);
                    }
                    if (!allBlocked) continue;

                    foreach (Cell m in bridge)
                    {
                        draft.Obstacles.Remove(m);
                    }
                    bool bad3x3 = false;
                    foreach (Cell m in bridge)
                    {
                        if (HasOpen3x3Near(m, draft.Width, draft.Height, draft.Floor, draft.Obstacles))
                        {
                            bad3x3 = true;
                            break;
                        }
                    }
                    if (bad3x3)
                    {
                        foreach (Cell m in bridge)
                        {
                            draft.Obstacles.Add(m);
                        }
                        continue;
                    }

                    draft.PreferredMechCells.Add(a);
                    draft.PreferredMechCells.Add(b);
                    foreach (Cell m in bridge)
                    {
                        draft.PreferredMechCells.Add(m);
                    }
                    return;
                }
            }
        }
    }

    private static bool TryExpandCorridorCell(LayoutDraft draft, DeterministicRng rng)
    {
        var candidates = new List<Cell>();
        foreach (Cell obs in draft.Obstacles)
        {
            int walkNeighbors = 0;
            foreach (Cell n in GridModel.Neighbors(obs))
            {
                if (IsWalkable(n, draft.Floor, draft.Obstacles))
                {
                    walkNeighbors++;
                }
            }
            if (walkNeighbors >= 1 && walkNeighbors <= 2)
            {
                candidates.Add(obs);
            }
        }
        candidates = SortedCells(new HashSet<Cell>(candidates));
        rng.Shuffle(candidates);
        foreach (Cell c in candidates)
        {
            draft.Obstacles.Remove(c);
            if (!HasOpen3x3Near(c, draft.Width, draft.Height, draft.Floor, draft.Obstacles)
                && !IsOneTileStub(c, draft.Floor, draft.Obstacles))
            {
                return true;
            }
            draft.Obstacles.Add(c);
        }
        return false;
    }

    private static void TrimOuterDeadWalls(LayoutDraft draft)
    {
        int w = draft.Width;
        int h = draft.Height;
        var toRemove = new List<Cell>();
        foreach (Cell obs in draft.Obstacles)
        {
            bool touchesWalkable8 = false;
            for (int dy = -1; dy <= 1 && !touchesWalkable8; dy++)
            {
                for (int dx = -1; dx <= 1; dx++)
                {
                    if (dx == 0 && dy == 0) continue;
                    Cell n = new(obs.X + dx, obs.Y + dy);
                    if (IsWalkable(n, draft.Floor, draft.Obstacles))
                    {
                        touchesWalkable8 = true;
                        break;
                    }
                }
            }
            if (!touchesWalkable8)
            {
                toRemove.Add(obs);
            }
        }
        toRemove = SortedCells(new HashSet<Cell>(toRemove));
        foreach (Cell c in toRemove)
        {
            draft.Floor.Remove(c);
            draft.Obstacles.Remove(c);
            if (!SpansBoundingBox(draft.Floor, w, h))
            {
                draft.Floor.Add(c);
                draft.Obstacles.Add(c);
            }
        }
    }

    // ── 拓扑修复与结构不变量保障 ─────────────────────────────────

    private static void PolishTopology(LayoutDraft draft, CompactTopologyKind kind, DeterministicRng rng)
    {
        draft.Obstacles.IntersectWith(draft.Floor);
        (double minDeg, double maxDeg) = kind == CompactTopologyKind.PocketCorridor
            ? (2.10, 2.58)
            : (2.12, 2.68);

        for (int pass = 0; pass < 8; pass++)
        {
            bool changed = false;
            changed |= PruneDisconnectedWalkable(draft);
            changed |= BreakOpen3x3Patches(draft, rng);
            changed |= RemoveOneTileStubs(draft);
            changed |= TuneDegreeAndArea(draft, minDeg, maxDeg, rng);
            if (!changed)
            {
                break;
            }
        }
        PruneDisconnectedWalkable(draft);
        BreakOpen3x3Patches(draft, rng);
        RemoveOneTileStubs(draft);
        draft.Obstacles.IntersectWith(draft.Floor);
    }

    private static bool PruneDisconnectedWalkable(LayoutDraft draft)
    {
        HashSet<Cell> walkable = WalkableSet(draft.Floor, draft.Obstacles);
        if (walkable.Count == 0) return false;

        var visited = new HashSet<Cell>();
        List<Cell> largest = null;
        var allComponents = new List<List<Cell>>();

        foreach (Cell start in SortedCells(walkable))
        {
            if (visited.Contains(start)) continue;
            var comp = new List<Cell>();
            var q = new Queue<Cell>();
            visited.Add(start);
            q.Enqueue(start);
            while (q.Count > 0)
            {
                Cell cur = q.Dequeue();
                comp.Add(cur);
                foreach (Cell n in GridModel.Neighbors(cur))
                {
                    if (walkable.Contains(n) && visited.Add(n))
                    {
                        q.Enqueue(n);
                    }
                }
            }
            allComponents.Add(comp);
            if (largest == null || comp.Count > largest.Count)
            {
                largest = comp;
            }
        }

        if (allComponents.Count <= 1) return false;
        foreach (List<Cell> comp in allComponents)
        {
            if (ReferenceEquals(comp, largest)) continue;
            foreach (Cell c in comp)
            {
                draft.Obstacles.Add(c);
            }
        }
        return true;
    }

    private static bool BreakOpen3x3Patches(LayoutDraft draft, DeterministicRng rng)
    {
        bool any = false;
        for (int guard = 0; guard < 64; guard++)
        {
            if (!FindFirstOpen3x3(draft.Width, draft.Height, draft.Floor, draft.Obstacles, out int px, out int py))
            {
                break;
            }

            // 选一个破块格：优先中心或贴邻已有障碍的格（避免孤点），且不破坏连通性。
            Cell best = default;
            int bestScore = int.MinValue;
            bool found = false;
            for (int dy = 0; dy < 3; dy++)
            {
                for (int dx = 0; dx < 3; dx++)
                {
                    Cell c = new(px + dx, py + dy);
                    if (draft.ProtectedWalkable.Contains(c)) continue;
                    draft.Obstacles.Add(c);
                    bool ok = IsWalkableConnected(draft.Width, draft.Height, draft.Floor, draft.Obstacles);
                    int stubsCreated = ok ? CountAdjacentStubs(c, draft.Floor, draft.Obstacles) : 99;
                    draft.Obstacles.Remove(c);
                    if (!ok) continue;

                    int adjObs = CountAdjacentObstacles(c, draft.Obstacles);
                    int score = (dx == 1 && dy == 1 ? 4 : 0) + adjObs * 3 - stubsCreated * 6 + rng.NextInt(2);
                    if (!found || score > bestScore)
                    {
                        bestScore = score;
                        best = c;
                        found = true;
                    }
                }
            }

            if (!found)
            {
                // 极端保护冲突：放宽保护选中心。
                best = new Cell(px + 1, py + 1);
                draft.ProtectedWalkable.Remove(best);
            }
            draft.Obstacles.Add(best);
            any = true;
        }
        return any;
    }

    private static bool RemoveOneTileStubs(LayoutDraft draft)
    {
        bool any = false;
        for (int guard = 0; guard < 64; guard++)
        {
            bool removedThisPass = false;
            foreach (Cell c in SortedCells(WalkableSet(draft.Floor, draft.Obstacles)))
            {
                if (draft.ProtectedWalkable.Contains(c)) continue;
                if (!IsOneTileStub(c, draft.Floor, draft.Obstacles)) continue;

                bool onBoundary = false;
                foreach (Cell n in GridModel.Neighbors(c))
                {
                    if (!draft.Floor.Contains(n))
                    {
                        onBoundary = true;
                        break;
                    }
                }
                if (onBoundary)
                {
                    draft.Floor.Remove(c);
                    if (!SpansBoundingBox(draft.Floor, draft.Width, draft.Height))
                    {
                        draft.Floor.Add(c);
                        draft.Obstacles.Add(c);
                    }
                }
                else
                {
                    draft.Obstacles.Add(c);
                }
                removedThisPass = true;
                any = true;
            }
            if (!removedThisPass) break;
        }
        return any;
    }

    private static bool TuneDegreeAndArea(
        LayoutDraft draft, double minDeg, double maxDeg, DeterministicRng rng)
    {
        bool any = false;
        int w = draft.Width;
        int h = draft.Height;

        // 1) 均度过高或可走格过多：补障碍（优先高连通格且贴邻障碍）。
        for (int i = 0; i < 32; i++)
        {
            int walkCount = CountWalkable(draft.Floor, draft.Obstacles);
            double deg = AverageWalkableDegree(draft.Floor, draft.Obstacles);
            if (deg <= maxDeg && walkCount <= MaxWalkableCells) break;
            if (walkCount <= MinWalkableCells) break;

            var cands = new List<Cell>();
            foreach (Cell c in draft.Floor)
            {
                if (draft.Obstacles.Contains(c) || draft.ProtectedWalkable.Contains(c)) continue;
                if (WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
                {
                    cands.Add(c);
                }
            }
            cands = SortedCells(new HashSet<Cell>(cands));
            rng.Shuffle(cands);
            bool placed = false;
            foreach (Cell c in cands)
            {
                draft.Obstacles.Add(c);
                if (IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                    && CountAdjacentStubs(c, draft.Floor, draft.Obstacles) == 0)
                {
                    placed = true;
                    any = true;
                    break;
                }
                draft.Obstacles.Remove(c);
            }
            if (!placed) break;
        }

        // 2) 均度过低或可走格过少：适度打通障碍格（不产生 3x3 纯空地）。
        for (int i = 0; i < 32; i++)
        {
            int walkCount = CountWalkable(draft.Floor, draft.Obstacles);
            double deg = AverageWalkableDegree(draft.Floor, draft.Obstacles);
            if (deg >= minDeg && walkCount >= MinWalkableCells) break;
            if (walkCount >= MaxWalkableCells) break;

            var cands = new List<Cell>();
            foreach (Cell obs in draft.Obstacles)
            {
                if (draft.ProtectedObstacles.Contains(obs)) continue;
                int wn = WalkableNeighborCount(obs, draft.Floor, draft.Obstacles);
                if (wn >= 2 || (walkCount < MinWalkableCells && wn >= 1))
                {
                    cands.Add(obs);
                }
            }
            cands = SortedCells(new HashSet<Cell>(cands));
            rng.Shuffle(cands);
            bool opened = false;
            foreach (Cell obs in cands)
            {
                draft.Obstacles.Remove(obs);
                if (!HasOpen3x3Near(obs, w, h, draft.Floor, draft.Obstacles)
                    && !IsOneTileStub(obs, draft.Floor, draft.Obstacles))
                {
                    opened = true;
                    any = true;
                    break;
                }
                draft.Obstacles.Add(obs);
            }
            if (!opened) break;
        }

        return any;
    }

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

    // ── 兜底构造 ────────────────────────────────────────────────

    private static LayoutDraft BuildFallbackLayout(
        CompactTopologyKind kind, string tier, DeterministicRng rng)
    {
        // 确定性中等尺寸环岛 / 双腔基底，确保 40–60 可走格且完全满足约束。
        return kind switch
        {
            CompactTopologyKind.TwinChamber => BuildTwinChamber(tier, rng),
            CompactTopologyKind.ClusterPillar => BuildClusterPillar(tier, rng),
            _ => BuildRingIsland(tier, rng),
        };
    }

    private static CompactSkeleton BuildMinimalEmergencySkeleton(CompactTopologyKind kind, string tier)
    {
        // 9x7 确定性有机环岛，42 可走格，0 个 3x3 空地，0 短刺，均度 ~2.38。
        const int w = 9;
        const int h = 7;
        string[] map =
        {
            "  .....  ",
            " ...#... ",
            "..##..#..",
            "..##.....",
            "....##...",
            " ..#.... ",
            "  .....  ",
        };
        var floor = new HashSet<Cell>();
        var obstacles = new HashSet<Cell>();
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                char ch = map[y][x];
                if (ch == ' ') continue;
                Cell c = new(x, y);
                floor.Add(c);
                if (ch == '#') obstacles.Add(c);
            }
        }
        return new CompactSkeleton
        {
            Kind = kind,
            Width = w,
            Height = h,
            Floor = SortedCells(floor),
            Obstacles = obstacles,
            Spawn = new Cell(1, 1),
            Goal = new Cell(7, 4),
            Foods = new List<Cell> { new(5, 0), new(1, 5) },
            MechCenters = new List<Cell> { new(4, 3) },
            MechInitialLevels = new List<int> { -2 },
            InitialMaxLen = 5,
            FoodLenGain = 4,
            GrowthInterval = 5,
            MechanismCap = 4,
            TopologyTag = TopologyTagFor(kind),
        };
    }

    // ── 通用网格工具 ─────────────────────────────────────────────

    private static string NormalizeTier(string tier)
    {
        return (tier ?? "").Trim().ToLowerInvariant() switch
        {
            "easy" => "easy",
            "hard" => "hard",
            "expert" => "expert",
            _ => "normal",
        };
    }

    private static string TopologyTagFor(CompactTopologyKind kind)
    {
        return kind switch
        {
            CompactTopologyKind.RingIsland => "ring_island",
            CompactTopologyKind.TwinChamber => "twin_chamber",
            CompactTopologyKind.PocketCorridor => "pocket_corridor",
            CompactTopologyKind.ClusterPillar => "cluster_pillar",
            _ => "ring_island",
        };
    }

    private static List<Cell> SortedCells(IEnumerable<Cell> cells)
    {
        var list = new List<Cell>(cells);
        list.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));
        return list;
    }

    private static HashSet<Cell> WalkableSet(HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        var walkable = new HashSet<Cell>(floor);
        walkable.ExceptWith(obstacles);
        return walkable;
    }

    private static int CountWalkable(HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int count = 0;
        foreach (Cell c in floor)
        {
            if (!obstacles.Contains(c)) count++;
        }
        return count;
    }

    private static bool IsWalkable(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        return floor.Contains(c) && !obstacles.Contains(c);
    }

    private static int WalkableDegree(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (!IsWalkable(c, floor, obstacles)) return 0;
        return WalkableNeighborCount(c, floor, obstacles);
    }

    private static int WalkableNeighborCount(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int deg = 0;
        foreach (Cell n in GridModel.Neighbors(c))
        {
            if (IsWalkable(n, floor, obstacles)) deg++;
        }
        return deg;
    }

    private static bool HasWalkableNeighbor(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        return WalkableNeighborCount(c, floor, obstacles) > 0;
    }

    private static int CountAdjacentObstacles(Cell c, HashSet<Cell> obstacles)
    {
        int count = 0;
        foreach (Cell n in GridModel.Neighbors(c))
        {
            if (obstacles.Contains(n)) count++;
        }
        return count;
    }

    /// <summary>1 格短刺判定：自身可走度 = 1，且唯一可走邻居的度 >= 3（区别于深度 >= 2 的深侧袋）。</summary>
    private static bool IsOneTileStub(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (!IsWalkable(c, floor, obstacles)) return false;
        Cell sole = default;
        int deg = 0;
        foreach (Cell n in GridModel.Neighbors(c))
        {
            if (IsWalkable(n, floor, obstacles))
            {
                sole = n;
                deg++;
            }
        }
        if (deg != 1) return false;
        return WalkableDegree(sole, floor, obstacles) >= 3;
    }

    private static int CountAdjacentStubs(Cell blockedCell, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int stubs = 0;
        foreach (Cell n in GridModel.Neighbors(blockedCell))
        {
            if (IsOneTileStub(n, floor, obstacles)) stubs++;
        }
        return stubs;
    }

    private static bool FindFirstOpen3x3(
        int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles, out int px, out int py)
    {
        for (int y = 0; y <= height - 3; y++)
        {
            for (int x = 0; x <= width - 3; x++)
            {
                if (IsOpen3x3(x, y, floor, obstacles))
                {
                    px = x;
                    py = y;
                    return true;
                }
            }
        }
        px = -1;
        py = -1;
        return false;
    }

    private static bool HasOpen3x3Near(
        Cell c, int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int y0 = Math.Max(0, c.Y - 2);
        int y1 = Math.Min(height - 3, c.Y);
        int x0 = Math.Max(0, c.X - 2);
        int x1 = Math.Min(width - 3, c.X);
        for (int y = y0; y <= y1; y++)
        {
            for (int x = x0; x <= x1; x++)
            {
                if (IsOpen3x3(x, y, floor, obstacles)) return true;
            }
        }
        return false;
    }

    private static bool IsOpen3x3(int x0, int y0, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        for (int dy = 0; dy < 3; dy++)
        {
            for (int dx = 0; dx < 3; dx++)
            {
                Cell c = new(x0 + dx, y0 + dy);
                if (!floor.Contains(c) || obstacles.Contains(c))
                {
                    return false;
                }
            }
        }
        return true;
    }

    private static bool SpansBoundingBox(HashSet<Cell> floor, int width, int height)
    {
        bool left = false, right = false, top = false, bottom = false;
        foreach (Cell c in floor)
        {
            if (c.X == 0) left = true;
            if (c.X == width - 1) right = true;
            if (c.Y == 0) top = true;
            if (c.Y == height - 1) bottom = true;
        }
        return left && right && top && bottom;
    }

    private static int MinManhattan(Cell c, IReadOnlyList<Cell> list)
    {
        if (list == null || list.Count == 0) return int.MaxValue;
        int best = int.MaxValue;
        for (int i = 0; i < list.Count; i++)
        {
            int d = Math.Abs(c.X - list[i].X) + Math.Abs(c.Y - list[i].Y);
            if (d < best) best = d;
        }
        return best;
    }

    private static Dictionary<Cell, int> BfsDistWalkable(
        Cell start, int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        var dist = new Dictionary<Cell, int> { [start] = 0 };
        var queue = new Queue<Cell>();
        queue.Enqueue(start);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            int nd = dist[cur] + 1;
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height) continue;
                if (dist.ContainsKey(n) || !floor.Contains(n) || obstacles.Contains(n)) continue;
                dist[n] = nd;
                queue.Enqueue(n);
            }
        }
        return dist;
    }

    private static List<Cell> BfsShortestPath(
        Cell start, Cell goal, int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        var parent = new Dictionary<Cell, Cell>();
        var seen = new HashSet<Cell> { start };
        var queue = new Queue<Cell>();
        queue.Enqueue(start);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            if (cur.Equals(goal))
            {
                var path = new List<Cell> { goal };
                Cell node = goal;
                while (!node.Equals(start))
                {
                    node = parent[node];
                    path.Add(node);
                }
                path.Reverse();
                return path;
            }
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height) continue;
                if (seen.Contains(n) || !floor.Contains(n) || obstacles.Contains(n)) continue;
                seen.Add(n);
                parent[n] = cur;
                queue.Enqueue(n);
            }
        }
        return null;
    }
}
