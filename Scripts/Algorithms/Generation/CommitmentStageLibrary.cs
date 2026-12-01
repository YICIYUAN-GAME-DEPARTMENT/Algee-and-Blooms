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
    private static readonly string[] Ids = { "L5", "L6", "L7" };
    private static readonly Dictionary<string, CommitmentStageTemplate> Cache = new();
    private static readonly object CacheLock = new();

    public static CommitmentStageTemplate Get(long seed)
    {
        int index = (int)((ulong)seed % (ulong)Ids.Length);
        return GetById(Ids[index]);
    }

    public static CommitmentStageTemplate GetById(string id)
    {
        lock (CacheLock)
        {
            if (Cache.TryGetValue(id, out CommitmentStageTemplate cached))
            {
                return cached;
            }
            CommitmentStageTemplate template = Build(id);
            Cache[id] = template;
            return template;
        }
    }

    private static CommitmentStageTemplate Build(string id)
    {
        LevelSpec spec;
        int minForcedCut;
        switch (id)
        {
            case "L5":
                spec = AsciiStageBuilder.Build(L5Map, -2, -1, "CommitmentL5", "normal",
                    7, 4, 6, 4, new[] { 0, 0, 0 });
                minForcedCut = 0;
                break;
            case "L6":
                spec = AsciiStageBuilder.Build(L6Map, 8, 7, "CommitmentL6", "hard",
                    3, 8, 6, 4, new[] { -2, -1, -2, -6 });
                minForcedCut = 0;
                break;
            default:
                spec = RingStageBuilder.Build();
                minForcedCut = 8;
                break;
        }

        var state = new RuleState();
        state.Setup(spec);
        SearchReport report = new ExactBfsSolver().SolveAStarReport(
            state, 2_000_000, new SearchOptions());
        return new CommitmentStageTemplate
        {
            Id = id,
            Spec = spec,
            RouteHint = report.Status == "SOLVABLE" ? report.Route : "",
            MinForcedCut = minForcedCut,
        };
    }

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
