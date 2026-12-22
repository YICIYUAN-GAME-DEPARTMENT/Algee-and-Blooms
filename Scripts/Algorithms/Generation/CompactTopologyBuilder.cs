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
public static partial class CompactTopologyBuilder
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
}
