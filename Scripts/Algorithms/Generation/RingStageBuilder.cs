using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

/// <summary>
/// 运行时环岛舞台模板：替代测试 fixture，供 CommitmentSynthesizer 作为 base stage。
/// 当前为固定环岛几何，后续可扩展为程序化变尺寸 / 变形。
/// </summary>
public static class RingStageBuilder
{
    private static readonly string[] Map =
    {
        "     ###...              ",
        "   ####.....             ",
        " .....f...f..            ",
        ".....####....###         ",
        "...######......f.        ",
        " ..f...#X......          ",
        "  ..##.#.....            ",
        "     f.....              ",
        "   #...............#     ",
        " ####S....##...M.#.#...E.",
        "    #...#####...##.....  ",
    };

    private static readonly int[] MechInitialLevels = { -3, -6 };

    public static LevelSpec Build()
    {
        const int originX = 7;
        const int originY = 6;
        var spec = new LevelSpec
        {
            SchemaVersion = 2,
            GeneratorVersion = 0,
            Seed = 0,
            LevelId = 0,
            Name = "RingStage",
            Tier = "expert",
            Origin = new Cell(originX, originY),
            Width = Map[0].Length,
            Height = Map.Length,
            InitialMaxLen = 7,
            FoodLenGain = 5,
            GrowthInterval = 6,
            MechanismCap = 4,
            GenerationSource = "commitment",
        };

        var mechCenters = new List<Cell>();
        for (int row = 0; row < Map.Length; row++)
        {
            string line = Map[row];
            if (line.Length != spec.Width)
            {
                throw new InvalidOperationException($"RingStageBuilder 行宽不一致: row={row}");
            }
            for (int col = 0; col < line.Length; col++)
            {
                Cell cell = new(originX + col, originY + row);
                char symbol = line[col];
                switch (symbol)
                {
                    case '#':
                        spec.Obstacles.Add(cell);
                        break;
                    case 'S':
                        spec.Floor.Add(cell);
                        spec.Spawn = cell;
                        break;
                    case 'E':
                        spec.Floor.Add(cell);
                        spec.Goal = cell;
                        break;
                    case 'f':
                        spec.Floor.Add(cell);
                        spec.Foods.Add(cell);
                        break;
                    case 'M':
                        spec.Floor.Add(cell);
                        mechCenters.Add(cell);
                        break;
                    case 'X':
                        // 花簇中心：与手编关一致，保留 floor 再叠加 obstacle。
                        spec.Floor.Add(cell);
                        spec.Obstacles.Add(cell);
                        mechCenters.Add(cell);
                        break;
                    case '.':
                        spec.Floor.Add(cell);
                        break;
                }
            }
        }

        spec.MechCenters.AddRange(mechCenters);
        for (int i = 0; i < mechCenters.Count; i++)
        {
            spec.MechInitialLevels.Add(i < MechInitialLevels.Length ? MechInitialLevels[i] : -3);
        }
        return spec;
    }
}
