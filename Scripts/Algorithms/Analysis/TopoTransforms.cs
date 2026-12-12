using System;

namespace Growth.Algorithms.Analysis;

/// <summary>
/// 8 种网格对称变换（平移不变由调用方先减去 pivot）。
/// 用于节点规范化与 Homotopy 变换不变性测试。
/// </summary>
public static class TopoTransforms
{
    public const int Count = 8;

    public static Cell TransformRelative(Cell v, int symmetry)
    {
        return (symmetry & 7) switch
        {
            0 => new Cell(v.X, v.Y),
            1 => new Cell(-v.X, v.Y),
            2 => new Cell(v.X, -v.Y),
            3 => new Cell(-v.X, -v.Y),
            4 => new Cell(v.Y, v.X),
            5 => new Cell(-v.Y, v.X),
            6 => new Cell(v.Y, -v.X),
            7 => new Cell(-v.Y, -v.X),
            _ => v,
        };
    }

    public static Cell TransformCell(Cell cell, Cell pivot, int symmetry)
    {
        Cell relative = TransformRelative(cell - pivot, symmetry);
        return relative + pivot;
    }

    public static Cell TransformDirection(Cell dir, int symmetry)
    {
        return TransformRelative(dir, symmetry);
    }

    public static Cell DirForChar(char ch)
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

    public static char CharForDir(Cell dir)
    {
        if (dir.Equals(new Cell(-1, 0)))
        {
            return 'A';
        }
        if (dir.Equals(new Cell(1, 0)))
        {
            return 'D';
        }
        if (dir.Equals(new Cell(0, -1)))
        {
            return 'W';
        }
        if (dir.Equals(new Cell(0, 1)))
        {
            return 'S';
        }
        return '?';
    }

    /// <summary>把路线按对称变换成新路线（方向是相对量）。</summary>
    public static string TransformRoute(string route, int symmetry)
    {
        if (string.IsNullOrEmpty(route))
        {
            return "";
        }
        var chars = new char[route.Length];
        for (int i = 0; i < route.Length; i++)
        {
            chars[i] = CharForDir(TransformDirection(DirForChar(route[i]), symmetry));
        }
        return new string(chars);
    }

    /// <summary>构造变换后的 spec（origin 归一到 0），供 Homotopy 等层重建静态图。</summary>
    public static LevelSpec TransformSpec(LevelSpec spec, int symmetry)
    {
        var transformed = new LevelSpec
        {
            SchemaVersion = spec.SchemaVersion,
            GeneratorVersion = spec.GeneratorVersion,
            Seed = spec.Seed,
            LevelId = spec.LevelId,
            Name = spec.Name,
            Tier = spec.Tier,
            InitialMaxLen = spec.InitialMaxLen,
            FoodLenGain = spec.FoodLenGain,
            GrowthInterval = spec.GrowthInterval,
            MechanismCap = spec.MechanismCap,
            TargetSteps = spec.TargetSteps,
            GenerationSource = spec.GenerationSource,
        };
        Cell pivot = spec.Origin;
        int minX = int.MaxValue;
        int minY = int.MaxValue;
        int maxX = int.MinValue;
        int maxY = int.MinValue;

        Cell Map(Cell cell)
        {
            Cell mapped = TransformCell(cell, pivot, symmetry);
            minX = Math.Min(minX, mapped.X);
            minY = Math.Min(minY, mapped.Y);
            maxX = Math.Max(maxX, mapped.X);
            maxY = Math.Max(maxY, mapped.Y);
            return mapped;
        }

        var floor = new System.Collections.Generic.List<Cell>();
        var obstacles = new System.Collections.Generic.List<Cell>();
        var foods = new System.Collections.Generic.List<Cell>();
        var mechCenters = new System.Collections.Generic.List<Cell>();
        foreach (Cell c in spec.Floor)
        {
            floor.Add(Map(c));
        }
        foreach (Cell c in spec.Obstacles)
        {
            obstacles.Add(Map(c));
        }
        foreach (Cell c in spec.Foods)
        {
            foods.Add(Map(c));
        }
        foreach (Cell c in spec.MechCenters)
        {
            mechCenters.Add(Map(c));
        }
        Cell spawn = Map(spec.Spawn);
        Cell goal = Map(spec.Goal);
        if (minX == int.MaxValue)
        {
            minX = 0;
            minY = 0;
            maxX = Math.Max(spec.Width - 1, 0);
            maxY = Math.Max(spec.Height - 1, 0);
        }

        int shiftX = minX;
        int shiftY = minY;
        transformed.Origin = new Cell(0, 0);
        transformed.Width = Math.Max(maxX - minX + 1, 1);
        transformed.Height = Math.Max(maxY - minY + 1, 1);
        transformed.Spawn = new Cell(spawn.X - shiftX, spawn.Y - shiftY);
        transformed.Goal = new Cell(goal.X - shiftX, goal.Y - shiftY);
        foreach (Cell c in floor)
        {
            transformed.Floor.Add(new Cell(c.X - shiftX, c.Y - shiftY));
        }
        foreach (Cell c in obstacles)
        {
            transformed.Obstacles.Add(new Cell(c.X - shiftX, c.Y - shiftY));
        }
        foreach (Cell c in foods)
        {
            transformed.Foods.Add(new Cell(c.X - shiftX, c.Y - shiftY));
        }
        foreach (Cell c in mechCenters)
        {
            transformed.MechCenters.Add(new Cell(c.X - shiftX, c.Y - shiftY));
        }
        transformed.MechInitialLevels.AddRange(spec.MechInitialLevels);
        return transformed;
    }
}
