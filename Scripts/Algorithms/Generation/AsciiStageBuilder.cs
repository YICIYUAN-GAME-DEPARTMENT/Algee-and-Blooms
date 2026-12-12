using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

/// <summary>把紧凑 ASCII 舞台转成 LevelSpec；# 障碍，S/E 起终点，f 食物，M 机关，X 障碍+机关。</summary>
public static class AsciiStageBuilder
{
    public static LevelSpec Build(
        string[] map, int originX, int originY, string name, string tier,
        int initialMaxLen, int foodLenGain, int growthInterval, int mechanismCap,
        int[] mechLevels)
    {
        if (map == null || map.Length == 0)
        {
            throw new ArgumentException("空舞台模板");
        }
        var spec = new LevelSpec
        {
            SchemaVersion = 2,
            GeneratorVersion = 0,
            Seed = 0,
            LevelId = 0,
            Name = name,
            Tier = tier,
            Origin = new Cell(originX, originY),
            Width = map[0].Length,
            Height = map.Length,
            InitialMaxLen = initialMaxLen,
            FoodLenGain = foodLenGain,
            GrowthInterval = growthInterval,
            MechanismCap = mechanismCap,
            GenerationSource = "commitment",
        };

        var mechCenters = new List<Cell>();
        for (int row = 0; row < map.Length; row++)
        {
            string line = map[row];
            if (line.Length != spec.Width)
            {
                throw new InvalidOperationException($"舞台行宽不一致: row={row}");
            }
            for (int col = 0; col < line.Length; col++)
            {
                Cell cell = new(originX + col, originY + row);
                switch (line[col])
                {
                    case '#':
                        // 与手编关卡一致：障碍格也计入 Floor（可走判定由 Obstacles 否决）。
                        spec.Floor.Add(cell);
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
            spec.MechInitialLevels.Add(
                mechLevels != null && i < mechLevels.Length ? mechLevels[i] : -3);
        }
        return spec;
    }
}
