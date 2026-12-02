using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>承诺生成舞台：Spec + 规范路线 + 该舞台允许的 FC1 下限。</summary>
public sealed class CommitmentStageTemplate
{
    public string Id = "";
    public LevelSpec Spec;
    public string RouteHint = "";
    public int MinForcedCut;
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
    }

    private static readonly string[] Ids = { "L4", "L5", "L6", "L7" };
    private static readonly Dictionary<string, CommitmentStageTemplate> Cache = new();
    private static readonly object CacheLock = new();

    public static CommitmentStageTemplate Get(long seed)
    {
        int index = (int)((ulong)seed % (ulong)Ids.Length);
        int transform = (int)(((ulong)seed / (ulong)Ids.Length) % 4UL);
        return GetById(Ids[index], (Transform)transform);
    }

    public static CommitmentStageTemplate GetById(string id)
    {
        return GetById(id, Transform.Identity);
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
        return new CommitmentStageTemplate
        {
            Id = id + "@" + transform,
            Spec = spec,
            RouteHint = report.Status == "SOLVABLE" ? report.Route : "",
            MinForcedCut = minForcedCut,
        };
    }

    private static LevelSpec TransformSpec(LevelSpec src, Transform transform)
    {
        if (transform == Transform.Identity)
        {
            return src;
        }
        var copy = new LevelSpec
        {
            SchemaVersion = src.SchemaVersion,
            GeneratorVersion = src.GeneratorVersion,
            Seed = src.Seed,
            LevelId = src.LevelId,
            Name = src.Name + "@" + transform,
            Tier = src.Tier,
            Origin = src.Origin,
            Width = src.Width,
            Height = src.Height,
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
            if (transform is Transform.MirrorX or Transform.Rotate180)
            {
                x = 2 * src.Origin.X + src.Width - 1 - x;
            }
            if (transform is Transform.MirrorY or Transform.Rotate180)
            {
                y = 2 * src.Origin.Y + src.Height - 1 - y;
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
