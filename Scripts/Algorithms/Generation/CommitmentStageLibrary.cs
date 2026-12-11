using System;
using System.Collections.Generic;
using System.Text;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>承诺生成舞台：Spec + 规范路线 + 该舞台允许的 FC1 下限。</summary>
public sealed class CommitmentStageTemplate
{
    public string Id = "";
    public LevelSpec Spec;
    public string RouteHint = "";
    public int MinForcedCut;
    /// <summary>是否采用了手工见证路线（而不是求解器另找的规范解）。</summary>
    public bool WitnessUsed;
}

/// <summary>
/// A 方案多模板库：L5 / L6 / L7 三种舞台按 seed 选择。
/// 每个模板的规范路线只求一次并缓存，供参数变异复用。
/// </summary>
public static class CommitmentStageLibrary
{
    private enum Transform
    {
        Identity,
        MirrorX,
        MirrorY,
        Rotate180,
        Rotate90,
        Rotate270,
    }

    private const int TransformCount = 6;
    /// <summary>手工 L6 见证路线（33 步）：gate margin≤1 + 简单策略排除，hard band 的先验。</summary>
    private const string L6Witness = "DDDDDDWWSDDDDDDDDWWASSSSSDDDDSDDD";
    private static readonly string[] Ids = { "L4", "L5", "L6", "L7" };
    private static readonly Dictionary<string, CommitmentStageTemplate> Cache = new();
    private static readonly object CacheLock = new();

    public static CommitmentStageTemplate Get(long seed)
    {
        int index = (int)((ulong)seed % (ulong)Ids.Length);
        int transform = (int)(((ulong)seed / (ulong)Ids.Length) % (ulong)TransformCount);
        return GetById(Ids[index], (Transform)transform);
    }

    public static CommitmentStageTemplate GetById(string id)
    {
        return GetById(id, Transform.Identity);
    }

    /// <summary>按 seed 在指定舞台的 8 种朝向中选一种（hard/expert 质量分支用）。</summary>
    public static CommitmentStageTemplate GetVariant(string id, long seed)
    {
        int transform = (int)((ulong)seed % (ulong)TransformCount);
        return GetById(id, (Transform)transform);
    }

    private static CommitmentStageTemplate GetById(string id, Transform transform)
    {
        string key = id + "@" + transform;
        lock (CacheLock)
        {
            if (Cache.TryGetValue(key, out CommitmentStageTemplate cached))
            {
                return cached;
            }
            CommitmentStageTemplate template = Build(id, transform);
            Cache[key] = template;
            return template;
        }
    }

    private static CommitmentStageTemplate Build(string id, Transform transform)
    {
        LevelSpec baseSpec;
        int minForcedCut;
        switch (id)
        {
            case "L4":
                baseSpec = AsciiStageBuilder.Build(L4Map, 13, 4, "CommitmentL4", "normal",
                    9, 9, 3, 4, new[] { 0 });
                minForcedCut = 0;
                break;
            case "L5":
                baseSpec = AsciiStageBuilder.Build(L5Map, -2, -1, "CommitmentL5", "normal",
                    7, 4, 6, 4, new[] { 0, 0, 0 });
                minForcedCut = 0;
                break;
            case "L6":
                // 机关按地图行优先排序：(20,10)-2 / (15,12)-1 / (18,14)-2 / (28,15)-6。
                baseSpec = AsciiStageBuilder.Build(L6Map, 8, 7, "CommitmentL6", "hard",
                    3, 8, 6, 4, new[] { -2, -1, -2, -6 });
                minForcedCut = 0;
                break;
            default:
                baseSpec = RingStageBuilder.Build();
                minForcedCut = 8;
                break;
        }

        LevelSpec spec = TransformSpec(baseSpec, transform);
        var state = new RuleState();
        state.Setup(spec);
        SearchReport report = new ExactBfsSolver().SolveAStarReport(
            state, 2_000_000, new SearchOptions());
        string routeHint = report.Status == "SOLVABLE" ? report.Route : "";
        bool witnessUsed = false;
        if (id == "L6")
        {
            string witness = TransformRoute(L6Witness, transform);
            if (RouteReplay.Verify(state, witness, true, -1, -1, out _))
            {
                routeHint = witness;
                witnessUsed = true;
            }
        }
        return new CommitmentStageTemplate
        {
            Id = id + "@" + transform,
            Spec = spec,
            RouteHint = routeHint,
            MinForcedCut = minForcedCut,
            WitnessUsed = witnessUsed,
        };
    }

    private static string TransformRoute(string route, Transform transform)
    {
        if (transform == Transform.Identity)
        {
            return route;
        }
        var sb = new StringBuilder(route.Length);
        foreach (char ch in route)
        {
            char mapped = ch;
            switch (transform)
            {
                case Transform.MirrorX:
                    mapped = ch switch { 'A' => 'D', 'D' => 'A', _ => ch };
                    break;
                case Transform.MirrorY:
                    mapped = ch switch { 'W' => 'S', 'S' => 'W', _ => ch };
                    break;
                case Transform.Rotate180:
                    mapped = ch switch
                    {
                        'A' => 'D', 'D' => 'A', 'W' => 'S', 'S' => 'W', _ => ch,
                    };
                    break;
                case Transform.Rotate90:
                    mapped = ch switch
                    {
                        'D' => 'S', 'S' => 'A', 'A' => 'W', 'W' => 'D', _ => ch,
                    };
                    break;
                case Transform.Rotate270:
                    mapped = ch switch
                    {
                        'D' => 'W', 'W' => 'A', 'A' => 'S', 'S' => 'D', _ => ch,
                    };
                    break;
            }
            sb.Append(mapped);
        }
        return sb.ToString();
    }

    private static LevelSpec TransformSpec(LevelSpec src, Transform transform)
    {
        if (transform == Transform.Identity)
        {
            return src;
        }
        bool rotated = transform is Transform.Rotate90 or Transform.Rotate270;
        var copy = new LevelSpec
        {
            SchemaVersion = src.SchemaVersion,
            GeneratorVersion = src.GeneratorVersion,
            Seed = src.Seed,
            LevelId = src.LevelId,
            Name = src.Name + "@" + transform,
            Tier = src.Tier,
            Origin = src.Origin,
            Width = rotated ? src.Height : src.Width,
            Height = rotated ? src.Width : src.Height,
            Spawn = Map(src.Spawn),
            Goal = Map(src.Goal),
            InitialMaxLen = src.InitialMaxLen,
            FoodLenGain = src.FoodLenGain,
            GrowthInterval = src.GrowthInterval,
            MechanismCap = src.MechanismCap,
            TargetSteps = src.TargetSteps,
            GenerationSource = src.GenerationSource,
            BudgetUnits = src.BudgetUnits,
            ParamSignature = src.ParamSignature,
        };
        foreach (Cell c in src.Floor)
        {
            copy.Floor.Add(Map(c));
        }
        foreach (Cell c in src.Obstacles)
        {
            copy.Obstacles.Add(Map(c));
        }
        foreach (Cell c in src.Foods)
        {
            copy.Foods.Add(Map(c));
        }
        foreach (Cell c in src.MechCenters)
        {
            copy.MechCenters.Add(Map(c));
        }
        copy.MechInitialLevels.AddRange(src.MechInitialLevels);
        copy.Tags.AddRange(src.Tags);
        foreach (KeyValuePair<string, string> kv in src.TagEvidence)
        {
            copy.TagEvidence[kv.Key] = kv.Value;
        }
        return copy;

        Cell Map(Cell c)
        {
            int x = c.X;
            int y = c.Y;
            switch (transform)
            {
                case Transform.MirrorX:
                    x = 2 * src.Origin.X + src.Width - 1 - x;
                    break;
                case Transform.MirrorY:
                    y = 2 * src.Origin.Y + src.Height - 1 - y;
                    break;
                case Transform.Rotate180:
                    x = 2 * src.Origin.X + src.Width - 1 - x;
                    y = 2 * src.Origin.Y + src.Height - 1 - y;
                    break;
                case Transform.Rotate90:
                    x = src.Origin.X + (src.Height - 1 - (y - src.Origin.Y));
                    y = src.Origin.Y + (c.X - src.Origin.X);
                    break;
                case Transform.Rotate270:
                    x = src.Origin.X + (y - src.Origin.Y);
                    y = src.Origin.Y + (src.Width - 1 - (c.X - src.Origin.X));
                    break;
            }
            return new Cell(x, y);
        }
    }

    private static readonly string[] L4Map =
    {
        "      ......  ",
        "   ...........",
        " .....f.......",
        "...S......M...",
        "   ...........",
        "      ...f....",
        "          ..  ",
        "          ... ",
        "          ... ",
        "          ... ",
        "          ... ",
        "          ... ",
        "           E. ",
    };

    private static readonly string[] L5Map =
    {
        "      ..##..        ",
        "   ....####....###  ",
        "   ..#.........E##  ",
        " ...#......f.#..... ",
        ".......f....#.......",
        ".........M.#...M.##.",
        ".....##..........## ",
        "  .....#.f...f...#. ",
        "  ....S...........  ",
        "   ........M...#..  ",
        "     .##........    ",
    };

    private static readonly string[] L6Map =
    {
        "          ..###..        ",
        "         ........f.      ",
        "        .f........       ",
        "   .........M.....       ",
        "  #S.f....  .....        ",
        "####.. M..........       ",
        "   ##  ..............    ",
        "        ..M..####......E.",
        "         ...######..M..  ",
        "             ####        ",
    };
}
