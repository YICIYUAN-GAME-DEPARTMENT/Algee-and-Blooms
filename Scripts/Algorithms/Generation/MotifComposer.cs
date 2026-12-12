using System;
using System.Collections.Generic;
using System.Text;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Generation.Motifs;

namespace Growth.Algorithms.Generation;

/// <summary>Motif 2.0 组合草稿：几何 + witness + 填充统计。</summary>
public sealed class MotifDraft
{
    public LevelSpec Spec;
    public string GadgetSequence = "";
    public int BranchCount;
    public double WalkableRatio;
    public int IsolatedFloor;
    public int FloorCells;
    public int StaticSteps;
    public string ParamKey = "";
    /// <summary>核心结构配方：不含随机盐 / 填充装饰，用于验收时区分“同一结构换皮”。</summary>
    public string CoreSignature = "";
}

/// <summary>
/// v6.2 §8.7 Motif 2.0 组合器：
///   NodeSignature 档位 → gadget 序列（端口衔接）→ 保护掩码 → 装饰填充
///   → 连通 / 可走比例校验 → witness 路线（含满身长 cut）→ 时序参数调优。
/// 组合器只产出舞台与 witness；最终规范解、目的节点与签名仍由求解器 / 分析器重算。
/// </summary>
public static class MotifComposer
{
    private const int MaxStageWidth = 48;
    private const int MaxStageHeight = 20;

    public static MotifDraft Compose(long seed, string tier, int attempt)
    {
        string safeTier = string.IsNullOrEmpty(tier) ? "normal" : tier.ToLowerInvariant();
        for (int fillBias = 0; fillBias < 3; fillBias++)
        {
            var rng = new DeterministicRng(
                (ulong)seed * 0xA24BAED4963EE407UL
                + (ulong)attempt * 0x9E3779B97F4A7C15UL
                + (ulong)fillBias * 0xC2B2AE3D27D4EB4FUL
                + 0x4D4F54494632UL);
            ulong salt = rng.NextU64();
            List<MotifGadget> gadgets = BuildSequence(safeTier, fillBias, rng, salt);
            List<PlacedGadget> placed = PlaceChain(gadgets);
            if (placed == null || placed.Count == 0)
            {
                continue;
            }
            MotifDraft draft = BuildDraft(seed, safeTier, attempt, placed, salt);
            if (draft == null)
            {
                continue;
            }
            if (!ValidateFill(draft))
            {
                continue;
            }
            return draft;
        }
        return null;
    }

    private static List<MotifGadget> BuildSequence(
        string tier, int fillBias, DeterministicRng rng, ulong salt)
    {
        var list = new List<MotifGadget>();
        switch (tier)
        {
            case "hard":
                list.Add(new MotifGadgets.StraightCorridor(3, 1));
                list.Add(new MotifGadgets.Spur(3, 1, 2, rng.NextInt(2) == 0, true));
                list.Add(new MotifGadgets.ElbowCorridor(3, 2, false));
                list.Add(new MotifGadgets.GateChoke(5, 2, -5, 0, false));
                list.Add(new MotifGadgets.Loop(5, 2, rng.NextInt(2) == 0));
                list.Add(new MotifGadgets.Room(6 + (fillBias % 2), 8, salt, true));
                list.Add(new MotifGadgets.Room(5, 7, salt >> 3, true));
                list.Add(new MotifGadgets.Spur(3, 1, 2, rng.NextInt(2) == 0, false));
                break;
            case "expert":
                list.Add(new MotifGadgets.StraightCorridor(3, 1));
                list.Add(new MotifGadgets.Loop(5, 2, true));
                list.Add(new MotifGadgets.Spur(3, 1, 2, false, true));
                list.Add(new MotifGadgets.ElbowCorridor(3, 2, false));
                list.Add(new MotifGadgets.GateChoke(6, 3, -5, 0, false));
                list.Add(new MotifGadgets.BypassLoop(5, 2, false));
                list.Add(new MotifGadgets.Room(7 + (fillBias % 2), 8, salt >> 3, true));
                list.Add(new MotifGadgets.Room(6, 7, salt >> 11, true));
                list.Add(new MotifGadgets.Spur(3, 1, 2, true, false));
                break;
            default:
                list.Add(new MotifGadgets.StraightCorridor(3, 1));
                list.Add(new MotifGadgets.Spur(3, 1, 1 + rng.NextInt(2), rng.NextInt(2) == 0, true));
                list.Add(new MotifGadgets.GateChoke(5, 2, -5, 0, false));
                list.Add(new MotifGadgets.Room(6 + (fillBias % 2), 7, salt, true));
                list.Add(new MotifGadgets.Room(5, 6, salt >> 3, true));
                list.Add(new MotifGadgets.PillarField(4, 3, salt >> 5));
                list.Add(new MotifGadgets.Spur(3, 1, 2, rng.NextInt(2) == 0, false));
                break;
        }
        return list;
    }

    private static List<PlacedGadget> PlaceChain(List<MotifGadget> gadgets)
    {
        var placed = new List<PlacedGadget>();
        var occupied = new HashSet<Cell>();
        Cell entry = new(0, 0);
        GadgetDir dir = GadgetDir.East;
        int foodsEaten = 0;
        int maxLenEstimate = 8;
        foreach (MotifGadget gadget in gadgets)
        {
            gadget.Post.ExitDir = gadget.ExitDir;
            gadget.Post.MaxLenDelta = gadget.Foods.Count > 0 ? 7 : 0;
            if (!gadget.Pre.Check(dir, 1, maxLenEstimate, foodsEaten))
            {
                return null;
            }
            if (placed.Count > 0)
            {
                Cell expected = placed[^1].Exit
                    + MotifGadget.DirStep(placed[^1].ExitDir);
                if (!entry.Equals(expected))
                {
                    return null;
                }
            }
            PlacedGadget instance = PlacedGadget.Place(gadget, entry, dir);
            foreach (Cell cell in instance.Cells)
            {
                if (occupied.Contains(cell))
                {
                    return null;
                }
            }
            occupied.UnionWith(instance.Cells);
            placed.Add(instance);
            foodsEaten += gadget.Foods.Count;
            maxLenEstimate += gadget.Post.MaxLenDelta;
            entry = instance.Exit + MotifGadget.DirStep(instance.ExitDir);
            dir = instance.ExitDir;
        }
        return placed;
    }

    private static MotifDraft BuildDraft(
        long seed, string tier, int attempt, List<PlacedGadget> placed, ulong salt)
    {
        int minX = int.MaxValue;
        int minY = int.MaxValue;
        int maxX = int.MinValue;
        int maxY = int.MinValue;
        foreach (PlacedGadget gadget in placed)
        {
            foreach (Cell cell in gadget.Cells)
            {
                minX = Math.Min(minX, cell.X);
                minY = Math.Min(minY, cell.Y);
                maxX = Math.Max(maxX, cell.X);
                maxY = Math.Max(maxY, cell.Y);
            }
        }
        int width = maxX - minX + 3;
        int height = maxY - minY + 3;
        if (width > MaxStageWidth || height > MaxStageHeight)
        {
            return null;
        }
        Cell Shift(Cell cell) => new(cell.X - minX + 1, cell.Y - minY + 1);

        var floor = new HashSet<Cell>();
        var obstacles = new HashSet<Cell>();
        var foods = new List<Cell>();
        var mechCenters = new List<Cell>();
        var mechLevels = new List<int>();
        int branches = 0;
        var sequence = new StringBuilder();
        foreach (PlacedGadget gadget in placed)
        {
            foreach (Cell cell in gadget.Cells)
            {
                floor.Add(Shift(cell));
            }
            foreach (Cell food in gadget.Foods)
            {
                Cell shifted = Shift(food);
                if (!foods.Contains(shifted))
                {
                    foods.Add(shifted);
                }
            }
            foreach (Cell obstacle in gadget.Obstacles)
            {
                obstacles.Add(Shift(obstacle));
            }
            for (int i = 0; i < gadget.MechCenters.Count; i++)
            {
                mechCenters.Add(Shift(gadget.MechCenters[i]));
                mechLevels.Add(i < gadget.MechLevels.Count ? gadget.MechLevels[i] : -3);
            }
            branches += gadget.Def.BranchCount;
            if (sequence.Length > 0)
            {
                sequence.Append('+');
            }
            sequence.Append(gadget.Def.ParamKey);
        }

        Cell spawn = Shift(placed[0].Entry);
        Cell goal = Shift(placed[^1].Exit);
        floor.Add(spawn);
        floor.Add(goal);
        foods.RemoveAll(cell => cell.Equals(spawn) || cell.Equals(goal));

        // ProtectedFill：机关周围保留掩码，其余区域贴着既有地面自然扩张，
        // 提升可走比例且不切断门喉（门仍是 spawn-goal 桥）。
        var gateNear = new HashSet<Cell>();
        foreach (Cell mech in mechCenters)
        {
            for (int dy = -3; dy <= 3; dy++)
            {
                for (int dx = -3; dx <= 3; dx++)
                {
                    gateNear.Add(new Cell(mech.X + dx, mech.Y + dy));
                }
            }
        }
        GrowDecor(floor, width, height, gateNear, salt);

        // 花簇只落在地板上：保护主路线 / 食物 / 机关 / 起终点，其余区域散布小簇隔断。
        var protectedCells = new HashSet<Cell>(gateNear);
        void ProtectWithNeighbors(Cell cell)
        {
            protectedCells.Add(cell);
            foreach (Cell next in GridModel.Neighbors(cell))
            {
                protectedCells.Add(next);
            }
        }
        ProtectWithNeighbors(spawn);
        ProtectWithNeighbors(goal);
        foreach (Cell food in foods)
        {
            ProtectWithNeighbors(food);
        }
        foreach (Cell mech in mechCenters)
        {
            ProtectWithNeighbors(mech);
        }
        ScatterObstacles(floor, obstacles, protectedCells, spawn, goal, width, height, salt);

        var walkable = new HashSet<Cell>(floor);
        walkable.ExceptWith(obstacles);
        int staticSteps = StaticDistance(walkable, width, height, spawn, goal);
        if (staticSteps <= 0)
        {
            return null;
        }
        int initialMaxLen = Math.Clamp(staticSteps, 4, 32);
        foreach (PlacedGadget gadget in placed)
        {
            if (gadget.Def.Kind != "Room")
            {
                continue;
            }
            Cell roomEntry = Shift(gadget.Entry);
            int roomDist = StaticDistance(walkable, width, height, spawn, roomEntry);
            if (roomDist > 0)
            {
                initialMaxLen = Math.Clamp(roomDist + 2, 6, 32);
            }
            break;
        }
        int foodGain = 7;

        var spec = new LevelSpec
        {
            SchemaVersion = 2,
            Seed = seed,
            LevelId = (int)(seed % int.MaxValue),
            Name = $"Motif2_{tier}_{attempt}",
            Tier = tier,
            Origin = Cell.Zero,
            Width = width,
            Height = height,
            Spawn = spawn,
            Goal = goal,
            InitialMaxLen = initialMaxLen,
            FoodLenGain = foodGain,
            GrowthInterval = 10,
            MechanismCap = 4,
            GenerationSource = "motif",
            Floor = new List<Cell>(floor),
            Obstacles = new List<Cell>(obstacles),
            Foods = foods,
            MechCenters = mechCenters,
            MechInitialLevels = mechLevels,
        };

        var draft = new MotifDraft
        {
            Spec = spec,
            GadgetSequence = sequence.ToString(),
            BranchCount = branches,
            FloorCells = walkable.Count,
            StaticSteps = staticSteps,
            ParamKey = $"{sequence}|Gain={foodGain}|W={width}|H={height}",
            CoreSignature = $"{tier}|{sequence}|Gain={foodGain}",
        };
        spec.ParamSignature = $"Motif2|{tier}|{draft.ParamKey}";
        return draft;
    }

    /// <summary>填充校验：连通性 / 孤立格 / 可走比例 / 起终点与实体落格。</summary>
    public static bool ValidateFill(MotifDraft draft)
    {
        LevelSpec spec = draft?.Spec;
        if (spec == null || spec.Floor.Count == 0)
        {
            return false;
        }
        var floor = new HashSet<Cell>(spec.Floor);
        var obstacles = new HashSet<Cell>(spec.Obstacles);
        var walkable = new HashSet<Cell>(floor);
        walkable.ExceptWith(obstacles);
        if (!walkable.Contains(spec.Spawn) || !walkable.Contains(spec.Goal))
        {
            return false;
        }
        foreach (Cell food in spec.Foods)
        {
            if (!walkable.Contains(food))
            {
                return false;
            }
        }
        foreach (Cell mech in spec.MechCenters)
        {
            // 机关中心可以是 X（floor + obstacle），只要求落在地板外形内。
            if (!floor.Contains(mech))
            {
                return false;
            }
        }

        var reached = new HashSet<Cell> { spec.Spawn };
        var queue = new Queue<Cell>();
        queue.Enqueue(spec.Spawn);
        while (queue.Count > 0)
        {
            Cell current = queue.Dequeue();
            foreach (Cell next in GridModel.Neighbors(current))
            {
                if (!walkable.Contains(next) || !reached.Add(next))
                {
                    continue;
                }
                queue.Enqueue(next);
            }
        }
        int isolated = walkable.Count - reached.Count;
        if (isolated > 0)
        {
            // 只移除不可达的普通地板；花簇底下的 floor 保留（它本身不可走）。
            spec.Floor.RemoveAll(cell => !reached.Contains(cell) && !obstacles.Contains(cell));
            spec.Obstacles.RemoveAll(cell => !spec.Floor.Contains(cell));
            floor = new HashSet<Cell>(spec.Floor);
            obstacles = new HashSet<Cell>(spec.Obstacles);
            walkable = new HashSet<Cell>(floor);
            walkable.ExceptWith(obstacles);
        }
        draft.IsolatedFloor = 0;
        draft.FloorCells = walkable.Count;
        double total = Math.Max(1, spec.Width * spec.Height);
        draft.WalkableRatio = walkable.Count / total;
        if (draft.WalkableRatio < 0.35 || draft.WalkableRatio > 0.70)
        {
            return false;
        }
        if (draft.BranchCount < 1 || draft.BranchCount > 3)
        {
            return false;
        }
        return spec.Width * spec.Height <= MaxStageWidth * MaxStageHeight;
    }

    /// <summary>
    /// 自然地散布花簇：只落在地板上、避开主路线 / 食物 / 机关 / 起终点，
    /// 每簇 1–3 格；每次加入后复核连通性，断开就回退。
    /// </summary>
    private static void ScatterObstacles(
        HashSet<Cell> floor, HashSet<Cell> obstacles, HashSet<Cell> protectedCells,
        Cell spawn, Cell goal, int width, int height, ulong salt)
    {
        var walkable = new HashSet<Cell>(floor);
        walkable.ExceptWith(obstacles);
        List<Cell> mainPath = BfsPath(walkable, spawn, goal);
        if (mainPath.Count == 0)
        {
            return;
        }
        foreach (Cell cell in mainPath)
        {
            protectedCells.Add(cell);
        }

        var candidates = new List<Cell>();
        foreach (Cell cell in floor)
        {
            if (obstacles.Contains(cell) || protectedCells.Contains(cell))
            {
                continue;
            }
            if (cell.X <= 0 || cell.Y <= 0
                || cell.X >= width - 1 || cell.Y >= height - 1)
            {
                continue;
            }
            candidates.Add(cell);
        }
        candidates.Sort((a, b) =>
        {
            int byY = a.Y.CompareTo(b.Y);
            return byY != 0 ? byY : a.X.CompareTo(b.X);
        });
        if (candidates.Count == 0)
        {
            return;
        }

        var rng = new DeterministicRng(salt ^ 0x0B57AC1E5EEDUL);
        int clusters = 2 + rng.NextInt(3);
        for (int c = 0; c < clusters && candidates.Count > 0; c++)
        {
            Cell seed = candidates[rng.NextInt(candidates.Count)];
            int size = 1 + rng.NextInt(3);
            var cluster = new List<Cell> { seed };
            for (int s = 1; s < size; s++)
            {
                var adjacent = new List<Cell>();
                foreach (Cell member in cluster)
                {
                    foreach (Cell next in GridModel.Neighbors(member))
                    {
                        if (candidates.Contains(next) && !cluster.Contains(next))
                        {
                            adjacent.Add(next);
                        }
                    }
                }
                if (adjacent.Count == 0)
                {
                    break;
                }
                cluster.Add(adjacent[rng.NextInt(adjacent.Count)]);
            }

            foreach (Cell cell in cluster)
            {
                obstacles.Add(cell);
                walkable.Remove(cell);
            }
            if (!AllReachable(floor, obstacles, spawn))
            {
                obstacles.ExceptWith(cluster);
                walkable.UnionWith(cluster);
                continue;
            }
            foreach (Cell cell in cluster)
            {
                candidates.Remove(cell);
            }
        }
    }

    private static List<Cell> BfsPath(HashSet<Cell> walkable, Cell from, Cell to)
    {
        var path = new List<Cell>();
        if (!walkable.Contains(from) || !walkable.Contains(to))
        {
            return path;
        }
        var prev = new Dictionary<Cell, Cell>();
        var visited = new HashSet<Cell> { from };
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell current = queue.Dequeue();
            if (current.Equals(to))
            {
                break;
            }
            foreach (Cell next in GridModel.Neighbors(current))
            {
                if (!walkable.Contains(next) || !visited.Add(next))
                {
                    continue;
                }
                prev[next] = current;
                queue.Enqueue(next);
            }
        }
        if (!visited.Contains(to))
        {
            return path;
        }
        Cell cursor = to;
        while (!cursor.Equals(from))
        {
            path.Add(cursor);
            if (!prev.TryGetValue(cursor, out cursor))
            {
                return new List<Cell>();
            }
        }
        path.Add(from);
        path.Reverse();
        return path;
    }

    private static bool AllReachable(HashSet<Cell> floor, HashSet<Cell> obstacles, Cell spawn)
    {
        int walkableCount = floor.Count - obstacles.Count;
        var reached = new HashSet<Cell> { spawn };
        var queue = new Queue<Cell>();
        queue.Enqueue(spawn);
        while (queue.Count > 0)
        {
            Cell current = queue.Dequeue();
            foreach (Cell next in GridModel.Neighbors(current))
            {
                if (!floor.Contains(next) || obstacles.Contains(next) || !reached.Add(next))
                {
                    continue;
                }
                queue.Enqueue(next);
            }
        }
        return reached.Count == walkableCount;
    }

    /// <summary>
    /// 环岛家族（L6 / L7 锚点）的装饰化：保留环岛 / 护盾 / 时序主结构，
    /// 只在路线外增加 1–2 条装饰死路与 2–4 个花簇，制造 seed 级差异。
    /// </summary>
    public static MotifDraft DecorateRingStage(
        LevelSpec baseSpec, string route, string stageId, string tier,
        long seed, int attempt)
    {
        if (baseSpec == null || string.IsNullOrEmpty(route))
        {
            return null;
        }
        LevelSpec spec = LevelSpec.FromJson(baseSpec.ToJson());
        spec.Seed = seed;
        spec.LevelId = (int)(seed % int.MaxValue);
        spec.Name = $"Motif2_Ring_{stageId}_{tier}_{attempt}";
        spec.Tier = tier;
        spec.GenerationSource = "motif";

        var floor = new HashSet<Cell>(spec.Floor);
        var obstacles = new HashSet<Cell>(spec.Obstacles);
        HashSet<Cell> routeCells = ReplayCells(spec, route);
        if (routeCells.Count == 0)
        {
            return null;
        }
        ulong salt = (ulong)seed * 0xD6E8FEB86659FD93UL
            + (ulong)attempt * 0x9E3779B97F4A7C15UL
            + (stageId == "L6" ? 0x4C36UL : 0x4C37UL);
        var rng = new DeterministicRng(salt ^ 0x52494E47UL);
        var protectedCells = new HashSet<Cell>(routeCells)
        {
            spec.Spawn,
            spec.Goal,
        };
        foreach (Cell food in spec.Foods)
        {
            protectedCells.Add(food);
        }
        foreach (Cell mech in spec.MechCenters)
        {
            protectedCells.Add(mech);
        }

        int spurs = AddDecorSpurs(spec, floor, obstacles, protectedCells, rng);
        AddDecorFlowers(spec, floor, obstacles, protectedCells, routeCells, rng);
        spec.Floor = new List<Cell>(floor);
        spec.Obstacles = new List<Cell>(obstacles);

        var walkable = new HashSet<Cell>(floor);
        walkable.ExceptWith(obstacles);
        int staticSteps = StaticDistance(
            walkable, spec.Width, spec.Height, spec.Spawn, spec.Goal);
        if (staticSteps <= 0)
        {
            return null;
        }
        spec.ParamSignature = $"Motif2|RingGate|{stageId}"
            + $"|L0={spec.InitialMaxLen}|Gain={spec.FoodLenGain}"
            + $"|I={spec.GrowthInterval}";
        var draft = new MotifDraft
        {
            Spec = spec,
            GadgetSequence = $"RingGate:{stageId}",
            BranchCount = Math.Clamp(1 + spurs, 1, 3),
            StaticSteps = staticSteps,
            FloorCells = walkable.Count,
            ParamKey = $"RingGate|{stageId}",
            CoreSignature = $"RingGate|{stageId}|{MotifRouteGenerator.HashStructure(baseSpec)}",
        };
        draft.WalkableRatio = walkable.Count
            / (double)Math.Max(1, spec.Width * spec.Height);
        bool valid = ValidateFill(draft);
        return valid ? draft : null;
    }

    private static HashSet<Cell> ReplayCells(LevelSpec spec, string route)
    {
        var cells = new HashSet<Cell>();
        string reason = "";
        var state = new RuleState();
        state.Setup(spec);
        state.Start();
        cells.Add(state.Head);
        foreach (char ch in route)
        {
            Cell dir = TopoTransforms.DirForChar(ch);
            if (dir.Equals(Cell.Zero))
            {
                return new HashSet<Cell>();
            }
            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                reason = "路线重放失败";
                break;
            }
            cells.Add(state.Head);
        }
        _ = reason;
        return cells;
    }

    private static int AddDecorSpurs(
        LevelSpec spec, HashSet<Cell> floor, HashSet<Cell> obstacles,
        HashSet<Cell> protectedCells, DeterministicRng rng)
    {
        int minX = spec.Origin.X;
        int minY = spec.Origin.Y;
        int maxX = minX + spec.Width - 1;
        int maxY = minY + spec.Height - 1;
        var candidates = new List<(Cell Base, Cell Tip)>();
        foreach (Cell baseCell in floor)
        {
            if (protectedCells.Contains(baseCell) || obstacles.Contains(baseCell))
            {
                continue;
            }
            foreach (Cell dir in GridModel.Neighbors(Cell.Zero))
            {
                Cell tip = baseCell + dir;
                if (tip.X < minX || tip.Y < minY || tip.X > maxX || tip.Y > maxY)
                {
                    continue;
                }
                if (floor.Contains(tip) || obstacles.Contains(tip))
                {
                    continue;
                }
                int support = 0;
                foreach (Cell neighbor in GridModel.Neighbors(tip))
                {
                    if (floor.Contains(neighbor))
                    {
                        support++;
                    }
                }
                if (support == 1)
                {
                    candidates.Add((baseCell, tip));
                }
            }
        }
        candidates.Sort((a, b) =>
        {
            int byY = a.Tip.Y.CompareTo(b.Tip.Y);
            return byY != 0 ? byY : a.Tip.X.CompareTo(b.Tip.X);
        });
        rng.Shuffle(candidates);
        int added = 0;
        foreach ((Cell Base, Cell Tip) in candidates)
        {
            _ = Base;
            if (added >= 2 || floor.Contains(Tip))
            {
                continue;
            }
            floor.Add(Tip);
            added++;
        }
        return added;
    }

    private static void AddDecorFlowers(
        LevelSpec spec, HashSet<Cell> floor, HashSet<Cell> obstacles,
        HashSet<Cell> protectedCells, HashSet<Cell> routeCells, DeterministicRng rng)
    {
        var candidates = new List<Cell>();
        foreach (Cell cell in floor)
        {
            if (protectedCells.Contains(cell) || obstacles.Contains(cell))
            {
                continue;
            }
            bool nearRoute = false;
            foreach (Cell neighbor in GridModel.Neighbors(cell))
            {
                if (routeCells.Contains(neighbor))
                {
                    nearRoute = true;
                    break;
                }
            }
            if (!nearRoute)
            {
                candidates.Add(cell);
            }
        }
        candidates.Sort((a, b) =>
        {
            int byY = a.Y.CompareTo(b.Y);
            return byY != 0 ? byY : a.X.CompareTo(b.X);
        });
        rng.Shuffle(candidates);
        int target = 2 + rng.NextInt(3);
        int added = 0;
        foreach (Cell cell in candidates)
        {
            obstacles.Add(cell);
            if (!AllReachable(floor, obstacles, spec.Spawn))
            {
                obstacles.Remove(cell);
                continue;
            }
            added++;
            if (added >= target)
            {
                break;
            }
        }
    }

    /// <summary>保护掩码外的确定性装饰填充：贴着现有地面生长，目标可走比例 46%–68%。</summary>
    private static void GrowDecor(
        HashSet<Cell> floor, int width, int height, HashSet<Cell> blocked, ulong salt)
    {
        int area = Math.Max(1, width * height);
        int targetMin = (int)(area * 0.46);
        int targetMax = (int)(area * 0.68);
        Cell[] dirs =
        {
            new(1, 0), new(-1, 0), new(0, 1), new(0, -1),
        };
        for (int pass = 0; pass < 10 && floor.Count < targetMin; pass++)
        {
            var snapshot = new List<Cell>(floor);
            foreach (Cell cell in snapshot)
            {
                foreach (Cell dir in dirs)
                {
                    Cell next = cell + dir;
                    if (next.X <= 0 || next.Y <= 0 || next.X >= width - 1 || next.Y >= height - 1)
                    {
                        continue;
                    }
                    if (floor.Contains(next) || blocked.Contains(next))
                    {
                        continue;
                    }
                    int support = 0;
                    foreach (Cell d in dirs)
                    {
                        if (floor.Contains(next + d))
                        {
                            support++;
                        }
                    }
                    // 至少两面贴地再扩张，避免长出细碎单格 / 毛刺。
                    if (support < 2)
                    {
                        continue;
                    }
                    int chance = floor.Count < targetMin ? 45 : 18;
                    if (Hash(next.X, next.Y, pass, salt) % 100 < (uint)chance)
                    {
                        floor.Add(next);
                    }
                    if (floor.Count >= targetMax)
                    {
                        return;
                    }
                }
            }
        }
    }

    private static uint Hash(int x, int y, int pass, ulong salt)
    {
        ulong h = salt
            ^ ((ulong)(uint)x * 0x9E3779B97F4A7C15UL)
            ^ ((ulong)(uint)y * 0xC2B2AE3D27D4EB4FUL)
            ^ ((ulong)(uint)pass * 0x165667B19E3779F9UL);
        h ^= h >> 33;
        h *= 0xFF51AFD7ED558CCDUL;
        h ^= h >> 33;
        return (uint)h;
    }

    private static int StaticDistance(
        HashSet<Cell> floor, int width, int height, Cell spawn, Cell goal)
    {
        _ = width;
        _ = height;
        if (!floor.Contains(spawn) || !floor.Contains(goal))
        {
            return -1;
        }
        var visited = new HashSet<Cell> { spawn };
        var queue = new Queue<(Cell Cell, int Dist)>();
        queue.Enqueue((spawn, 0));
        while (queue.Count > 0)
        {
            (Cell current, int dist) = queue.Dequeue();
            if (current.Equals(goal))
            {
                return dist;
            }
            foreach (Cell next in GridModel.Neighbors(current))
            {
                if (!floor.Contains(next) || !visited.Add(next))
                {
                    continue;
                }
                queue.Enqueue((next, dist + 1));
            }
        }
        return -1;
    }
}
