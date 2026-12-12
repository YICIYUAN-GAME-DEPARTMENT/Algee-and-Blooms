using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation.Motifs;

/// <summary>gadget 端口方向（与路线方向字符一致：D/S/A/W）。</summary>
public enum GadgetDir
{
    East = 0,
    South = 1,
    West = 2,
    North = 3,
}

/// <summary>gadget 前置条件：组合器用它做身长 / 食物 / 时序的兼容检查。</summary>
public sealed class GadgetPrecondition
{
    /// <summary>进入 gadget 时身长至少为该值（0 = 不限制）。</summary>
    public int MinTrailLength;
    /// <summary>进入 gadget 时 max_len 至少为该值（0 = 不限制）。</summary>
    public int MinMaxLen;
    /// <summary>要求入口方向；null = 任意。</summary>
    public GadgetDir? EntryDir;
    /// <summary>要求此前已吃到至少 N 个食物。</summary>
    public int MinFoodsEaten;
    /// <summary>要求此时机关覆盖未封死主通道（组合器用 witness 复核）。</summary>
    public bool RequireGateOpen = true;

    public bool Check(GadgetDir entryDir, int trailLength, int maxLen, int foodsEaten)
    {
        if (EntryDir.HasValue && EntryDir.Value != entryDir)
        {
            return false;
        }
        if (MinTrailLength > 0 && trailLength < MinTrailLength)
        {
            return false;
        }
        if (MinMaxLen > 0 && maxLen < MinMaxLen)
        {
            return false;
        }
        return foodsEaten >= MinFoodsEaten;
    }
}

/// <summary>gadget 后置效果：供组合器检查下一段是否接得上。</summary>
public sealed class GadgetPostcondition
{
    /// <summary>离开时身长至少增加该值（食物 gadget 用）。</summary>
    public int TrailDelta;
    /// <summary>离开时 max_len 至少增加该值。</summary>
    public int MaxLenDelta;
    /// <summary>出口方向。</summary>
    public GadgetDir ExitDir = GadgetDir.East;
    /// <summary>该 gadget 是否产生（或被期望产生）Collect / Retract / Traverse 目的。</summary>
    public List<string> ExpectedPurposes = new();
}

/// <summary>
/// v6.2 §8.7 Motif 2.0 的局部结构基元。
/// 局部坐标以入口为 (0,0)、入口行进方向为 East；组合器负责旋转 / 平移 / 端口衔接。
/// gadged 只描述几何、食物、机关与前后置，不声明目的节点（节点仍由路线重放提取）。
/// </summary>
public abstract class MotifGadget
{
    public string Kind = "";
    public List<Cell> Cells { get; } = new();
    public List<Cell> Foods { get; } = new();
    /// <summary>地板上的花簇 / 隔断：这些格仍属于 floor，但叠加障碍物。</summary>
    public HashSet<Cell> ObstacleCells { get; } = new();
    public List<Cell> MechCenters { get; } = new();
    public List<int> MechLevels { get; } = new();
    /// <summary>保护掩码：这些格必须保留为 floor，填充不得覆盖。</summary>
    public HashSet<Cell> Protected { get; } = new();
    /// <summary>装饰死路数量（用于分路预算统计）。</summary>
    public int BranchCount;
    public Cell Entry = new(0, 0);
    public Cell Exit = new(0, 0);
    public GadgetDir ExitDir = GadgetDir.East;
    public GadgetPrecondition Pre = new();
    public GadgetPostcondition Post = new();
    public string ParamKey = "";

    protected void AddFloor(int x, int y)
    {
        var cell = new Cell(x, y);
        if (Cells.Contains(cell))
        {
            return;
        }
        Cells.Add(cell);
        Protected.Add(cell);
    }

    protected void AddFood(int x, int y)
    {
        var cell = new Cell(x, y);
        if (!Cells.Contains(cell))
        {
            AddFloor(x, y);
        }
        if (!Foods.Contains(cell))
        {
            Foods.Add(cell);
        }
    }

    /// <summary>地板上的花簇：保留 floor，同时叠加障碍物。</summary>
    protected void AddObstacle(int x, int y)
    {
        var cell = new Cell(x, y);
        if (!Cells.Contains(cell))
        {
            AddFloor(x, y);
        }
        ObstacleCells.Add(cell);
    }

    protected void AddMech(int x, int y, int level)
    {
        var cell = new Cell(x, y);
        if (!Cells.Contains(cell))
        {
            AddFloor(x, y);
        }
        MechCenters.Add(cell);
        MechLevels.Add(level);
    }

    /// <summary>把局部坐标按顺时针 90° × turns 旋转；入口 (0,0) 保持不变。</summary>
    public static Cell Rotate(Cell local, int turns)
    {
        int x = local.X;
        int y = local.Y;
        for (int i = 0; i < ((turns % 4) + 4) % 4; i++)
        {
            (x, y) = (-y, x);
        }
        return new Cell(x, y);
    }

    public static GadgetDir Rotate(GadgetDir dir, int turns)
    {
        return (GadgetDir)(((int)dir + turns) % 4);
    }

    public static Cell DirStep(GadgetDir dir)
    {
        return dir switch
        {
            GadgetDir.East => new Cell(1, 0),
            GadgetDir.South => new Cell(0, 1),
            GadgetDir.West => new Cell(-1, 0),
            _ => new Cell(0, -1),
        };
    }

    public static char DirChar(GadgetDir dir)
    {
        return dir switch
        {
            GadgetDir.East => 'D',
            GadgetDir.South => 'S',
            GadgetDir.West => 'A',
            _ => 'W',
        };
    }

    public static GadgetDir Opposite(GadgetDir dir)
    {
        return (GadgetDir)(((int)dir + 2) % 4);
    }
}

/// <summary>旋转 / 平移后的 gadget 实例。</summary>
public sealed class PlacedGadget
{
    public MotifGadget Def;
    public int Turns;
    public Cell Offset;
    public Cell Entry;
    public Cell Exit;
    public GadgetDir EntryDir;
    public GadgetDir ExitDir;
    public List<Cell> Cells = new();
    public List<Cell> Foods = new();
    public List<Cell> Obstacles = new();
    public List<Cell> MechCenters = new();
    public List<int> MechLevels = new();

    public static PlacedGadget Place(MotifGadget def, Cell entry, GadgetDir entryDir)
    {
        int turns = ((int)entryDir - (int)GadgetDir.East + 4) % 4;
        var placed = new PlacedGadget
        {
            Def = def,
            Turns = turns,
            Offset = entry,
            Entry = entry,
            EntryDir = entryDir,
            ExitDir = MotifGadget.Rotate(def.ExitDir, turns),
        };
        placed.Exit = entry + MotifGadget.Rotate(def.Exit, turns);
        foreach (Cell cell in def.Cells)
        {
            placed.Cells.Add(entry + MotifGadget.Rotate(cell, turns));
        }
        foreach (Cell food in def.Foods)
        {
            placed.Foods.Add(entry + MotifGadget.Rotate(food, turns));
        }
        foreach (Cell obstacle in def.ObstacleCells)
        {
            placed.Obstacles.Add(entry + MotifGadget.Rotate(obstacle, turns));
        }
        for (int i = 0; i < def.MechCenters.Count; i++)
        {
            placed.MechCenters.Add(entry + MotifGadget.Rotate(def.MechCenters[i], turns));
            placed.MechLevels.Add(i < def.MechLevels.Count ? def.MechLevels[i] : -3);
        }
        return placed;
    }
}

public static class MotifGadgets
{
    /// <summary>直走廊；可把食物放在主通道上（保证规范解会吃到）。</summary>
    public sealed class StraightCorridor : MotifGadget
    {
        public StraightCorridor(int length, int foodAt = -1)
        {
            Kind = "StraightCorridor";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = 1;
            length = Math.Max(2, length);
            for (int x = 0; x < length; x++)
            {
                AddFloor(x, 0);
            }
            Exit = new Cell(length - 1, 0);
            ExitDir = GadgetDir.East;
            if (foodAt >= 0 && foodAt < length)
            {
                AddFood(foodAt, 0);
            }
            BranchCount = 0;
            ParamKey = $"STR{length}" + (foodAt >= 0 ? $"f{foodAt}" : "");
        }
    }

    /// <summary>L 形折返（dogleg）：入口 / 出口同为 East，中段纵向偏移；组合器仍按端口旋转。</summary>
    public sealed class ElbowCorridor : MotifGadget
    {
        public ElbowCorridor(int armA, int armB, bool turnSouth)
        {
            Kind = "ElbowCorridor";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = armB + 2;
            armA = Math.Max(2, armA);
            armB = Math.Max(1, armB);
            for (int x = 0; x < armA; x++)
            {
                AddFloor(x, 0);
            }
            int sign = turnSouth ? 1 : -1;
            for (int i = 1; i <= armB; i++)
            {
                AddFloor(armA - 1, sign * i);
            }
            for (int x = armA; x <= armA + armB - 1; x++)
            {
                AddFloor(x, sign * armB);
            }
            Exit = new Cell(armA + armB - 1, sign * armB);
            ExitDir = GadgetDir.East;
            ParamKey = $"ELB{armA}x{armB}{(turnSouth ? "S" : "N")}";
        }
    }

    /// <summary>主通道 + 上方 / 下方环路；提供同伦分支与绕行选择。</summary>
    public sealed class Loop : MotifGadget
    {
        public Loop(int mainLen, int height, bool above = true, int foodOnLoop = -1)
        {
            Kind = "Loop";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = height + 3;
            mainLen = Math.Max(5, mainLen);
            height = Math.Max(1, height);
            for (int x = 0; x < mainLen; x++)
            {
                AddFloor(x, 0);
            }
            int sign = above ? -1 : 1;
            int x1 = 2;
            int x2 = mainLen - 3;
            for (int y = 1; y <= height; y++)
            {
                AddFloor(x1, sign * y);
                AddFloor(x2, sign * y);
            }
            for (int x = x1; x <= x2; x++)
            {
                AddFloor(x, sign * height);
            }
            if (foodOnLoop >= 0 && foodOnLoop < mainLen)
            {
                AddFood(foodOnLoop, sign * height);
            }
            Exit = new Cell(mainLen - 1, 0);
            ExitDir = GadgetDir.East;
            ParamKey = $"LOOP{mainLen}x{height}{(above ? "U" : "D")}"
                + (foodOnLoop >= 0 ? $"f{foodOnLoop}" : "");
        }
    }

    /// <summary>主通道 + 单侧死路；死路可放诱饵食物（不保证进规范解）。</summary>
    public sealed class Spur : MotifGadget
    {
        public Spur(int mainLen, int spurX, int spurLen, bool up, bool foodAtEnd)
        {
            Kind = "Spur";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = spurLen + 2;
            mainLen = Math.Max(3, mainLen);
            spurLen = Math.Max(1, spurLen);
            spurX = Math.Clamp(spurX, 1, mainLen - 2);
            for (int x = 0; x < mainLen; x++)
            {
                AddFloor(x, 0);
            }
            int sign = up ? -1 : 1;
            for (int i = 1; i <= spurLen; i++)
            {
                AddFloor(spurX, sign * i);
            }
            if (foodAtEnd)
            {
                AddFood(spurX, sign * spurLen);
            }
            Exit = new Cell(mainLen - 1, 0);
            ExitDir = GadgetDir.East;
            BranchCount = 1;
            Post.ExpectedPurposes.Add("Collect");
            ParamKey = $"SPUR{mainLen}@{spurX}x{spurLen}{(up ? "U" : "D")}"
                + (foodAtEnd ? "f" : "");
        }
    }

    /// <summary>房间 / 大厅：增加可走比例、分支与视觉层次；内部可留柱。</summary>
    public sealed class Room : MotifGadget
    {
        public Room(int width, int height, ulong salt, bool foodAtEntry = false)
        {
            Kind = "Room";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = 3;
            width = Math.Clamp(width, 4, 9);
            height = Math.Clamp(height, 3, 9);
            int top = -(height - 1) / 2;
            for (int x = 0; x < width; x++)
            {
                for (int y = top; y < top + height; y++)
                {
                    AddFloor(x, y);
                    if (y == 0)
                    {
                        continue;
                    }
                    // 内部花簇：仍属于 floor，只叠加障碍物，形成自然隔断。
                    bool pillar = x >= 2 && x <= width - 3
                        && ((salt >> ((x * 7 + (y + 8) * 3) & 31)) & 7UL) == 0;
                    if (pillar)
                    {
                        AddObstacle(x, y);
                    }
                }
            }
            Exit = new Cell(width - 1, 0);
            ExitDir = GadgetDir.East;
            if (foodAtEntry)
            {
                AddFood(0, 0);
            }
            ParamKey = $"ROOM{width}x{height}" + (foodAtEntry ? "f" : "");
        }
    }

    /// <summary>门喉：单元宽主通道 + 机关中心，可带旁路保证静态闭包。</summary>
    public sealed class GateChoke : MotifGadget
    {
        public GateChoke(int length, int gateX, int initialLevel, int bypassHeight, bool bypass)
        {
            Kind = "GateChoke";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = 1;
            length = Math.Max(5, length);
            gateX = Math.Clamp(gateX, 2, length - 3);
            for (int x = 0; x < length; x++)
            {
                AddFloor(x, 0);
            }
            AddMech(gateX, 0, initialLevel);
            if (bypass && bypassHeight > 0)
            {
                int x1 = Math.Max(1, gateX - 2);
                int x2 = Math.Min(length - 2, gateX + 2);
                for (int y = 1; y <= bypassHeight; y++)
                {
                    AddFloor(x1, -y);
                    AddFloor(x2, -y);
                }
                for (int x = x1; x <= x2; x++)
                {
                    AddFloor(x, -bypassHeight);
                }
            }
            Exit = new Cell(length - 1, 0);
            ExitDir = GadgetDir.East;
            Post.ExpectedPurposes.Add("Traverse");
            ParamKey = $"GATE{length}@{gateX}L{initialLevel}B{(bypass ? bypassHeight : 0)}";
        }
    }

    /// <summary>旁路环：主通道之外的第二条通路，用于静态闭包 / 同伦类。</summary>
    public sealed class BypassLoop : MotifGadget
    {
        public BypassLoop(int mainLen, int height, bool above = true)
        {
            Kind = "BypassLoop";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = height + 3;
            mainLen = Math.Max(6, mainLen);
            height = Math.Max(1, height);
            for (int x = 0; x < mainLen; x++)
            {
                AddFloor(x, 0);
            }
            int sign = above ? -1 : 1;
            int x1 = 1;
            int x2 = mainLen - 2;
            for (int y = 1; y <= height; y++)
            {
                AddFloor(x1, sign * y);
                AddFloor(x2, sign * y);
            }
            for (int x = x1; x <= x2; x++)
            {
                AddFloor(x, sign * height);
            }
            Exit = new Cell(mainLen - 1, 0);
            ExitDir = GadgetDir.East;
            ParamKey = $"BYPASS{mainLen}x{height}{(above ? "U" : "D")}";
        }
    }

    /// <summary>柱林 / 装饰大厅：只落在保护掩码外，增加障碍簇与分路。</summary>
    public sealed class PillarField : MotifGadget
    {
        public PillarField(int length, int height, ulong salt)
        {
            Kind = "PillarField";
            Pre.EntryDir = GadgetDir.East;
            Pre.MinMaxLen = 1;
            length = Math.Clamp(length, 4, 9);
            height = Math.Clamp(height, 2, 5);
            for (int x = 0; x < length; x++)
            {
                AddFloor(x, 0);
            }
            for (int x = 1; x < length - 1; x++)
            {
                for (int sign = -1; sign <= 1; sign += 2)
                {
                    for (int y = 1; y <= height; y++)
                    {
                        AddFloor(x, sign * y);
                        bool dense = ((salt >> ((x * 5 + y * 11 + (sign > 0 ? 3 : 0)) & 31)) & 7UL) == 0;
                        if (dense)
                        {
                            AddObstacle(x, sign * y);
                        }
                    }
                }
            }
            Exit = new Cell(length - 1, 0);
            ExitDir = GadgetDir.East;
            ParamKey = $"PILLAR{length}x{height}";
        }
    }
}
