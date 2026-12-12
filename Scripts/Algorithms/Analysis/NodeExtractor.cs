using System;
using System.Collections.Generic;
using Growth.Algorithms.Scoring;

namespace Growth.Algorithms.Analysis;

/// <summary>节点提取选项。</summary>
public sealed class NodeExtractionOptions
{
    /// <summary>门余量 ≤ 该值时才把过门计为 Traverse 节点。</summary>
    public int MaxGateMarginForNode = 1;
    /// <summary>截断达到该长度才计为 Retract（否则作为 align 属性）。</summary>
    public int MinLongCut = 3;
    /// <summary>是否把跨 spawn-goal 桥也计为 Traverse。</summary>
    public bool IncludeBridgeTraverse = true;
    /// <summary>deadline 回退的前瞻步数。</summary>
    public int TightGateLookahead = 6;
}

/// <summary>
/// v6.2 §4：从规范路线重放提取目的节点。
/// 只生成 Traverse / Collect / Retract；Advance 不成节点，Align / Shield 降为属性/前置边。
/// </summary>
public static class NodeExtractor
{
    private sealed class StepInfo
    {
        public int T;
        public Cell HeadBefore;
        public Cell HeadAfter;
        public int TrailLenBefore;
        public int TrailLenAfter;
        public int MaxLenBefore;
        public int MaxLenAfter;
        public RuleState.MoveKind Kind;
        public bool AteFood;
        public Cell Food;
        public int FoodIndex = -1;
        public bool Grew;
        public int G;
        public bool Won;
        public string Deadlock = "";
        public int BodyIndex = -1;
        public int CutLength;
        public bool FullBody;
        public HashSet<Cell> ShieldedBefore = new();
        public HashSet<Cell> ShieldedAfter = new();
        public bool Gate;
        public int GateMargin;
        public bool GateShielded;
    }

    public static NodeGraph Extract(
        LevelSpec spec,
        string route,
        TopoContext topo,
        CommitmentReport commitment = null,
        NodeExtractionOptions options = null)
    {
        options ??= new NodeExtractionOptions();
        var graph = new NodeGraph();
        if (spec == null || string.IsNullOrEmpty(route) || topo == null)
        {
            graph.ModelError = true;
            graph.Reason = "缺少 spec / route / topo";
            return graph;
        }

        var steps = Replay(spec, route, topo, out string replayReason);
        if (steps == null)
        {
            graph.ModelError = true;
            graph.Reason = replayReason;
            return graph;
        }
        _ = commitment;

        var nodes = new List<PurposeNode>();
        bool alignPending = false;
        int interval = Math.Max(spec.GrowthInterval, 1);

        for (int i = 0; i < steps.Count; i++)
        {
            StepInfo step = steps[i];

            if (step.AteFood)
            {
                FoodApproach approach = ClassifyApproach(topo, steps, i);
                if (FoodNecessary(steps, i))
                {
                    var node = new PurposeNode
                    {
                        Purpose = PurposeKind.Collect,
                        Region = FoodRegion(step.Food, step.FoodIndex, topo),
                        Timing = new TimingClass(step.T % 2, step.T % interval, -1),
                        Precondition = ApproachKey(approach) + (alignPending ? "+align" : ""),
                        Approach = approach,
                        AlignParity = alignPending,
                        Step = step.T,
                        Cell = step.Food,
                        FoodIndex = step.FoodIndex,
                    };
                    nodes.Add(node);
                    alignPending = false;
                }
            }

            if (step.Kind == RuleState.MoveKind.Body)
            {
                bool tightGateLater = HasTightGateLater(steps, i, options.TightGateLookahead);
                bool needed = step.FullBody
                    || step.CutLength >= options.MinLongCut
                    || tightGateLater;
                if (needed)
                {
                    string cause = step.FullBody
                        ? "forced"
                        : (tightGateLater ? "deadline" : "replan");
                    var node = new PurposeNode
                    {
                        Purpose = PurposeKind.Retract,
                        Region = topo.Cut.RegionOf(step.HeadBefore),
                        Timing = new TimingClass(step.T % 2, step.T % interval, -1),
                        Precondition = cause + (alignPending ? "+align" : ""),
                        Cause = cause,
                        CutLength = step.CutLength,
                        AlignParity = alignPending,
                        Step = step.T,
                        Cell = step.HeadAfter,
                    };
                    nodes.Add(node);
                    alignPending = false;
                }
                else
                {
                    alignPending = true;
                }
            }

            bool gateNodeCreated = false;
            if (step.Gate)
            {
                int window = ParityPhaseLayer.GateWindow(step.GateMargin);
                bool needed = step.GateMargin <= options.MaxGateMarginForNode
                    || step.GateShielded
                    || topo.Cut.IsGateOnCut(step.HeadAfter);
                if (needed)
                {
                    var node = new PurposeNode
                    {
                        Purpose = PurposeKind.Traverse,
                        Region = "G" + step.HeadAfter,
                        Timing = new TimingClass(step.T % 2, step.T % interval, window),
                        Precondition = (step.GateShielded ? "shield" : "open")
                            + (alignPending ? "+align" : ""),
                        RequiresShield = step.GateShielded,
                        AlignParity = alignPending,
                        Step = step.T,
                        Cell = step.HeadAfter,
                    };
                    nodes.Add(node);
                    gateNodeCreated = true;
                    alignPending = false;
                }
            }

            if (!gateNodeCreated && options.IncludeBridgeTraverse
                && topo.Cut.IsSpawnGoalBridge(step.HeadBefore, step.HeadAfter))
            {
                var node = new PurposeNode
                {
                    Purpose = PurposeKind.Traverse,
                    Region = topo.Cut.RegionOf(step.HeadAfter),
                    Timing = new TimingClass(step.T % 2, step.T % interval, -1),
                    Precondition = "bridge" + (alignPending ? "+align" : ""),
                    AlignParity = alignPending,
                    Step = step.T,
                    Cell = step.HeadAfter,
                };
                nodes.Add(node);
                alignPending = false;
            }
        }

        MergeAdjacent(nodes);
        graph.Nodes.AddRange(nodes);
        graph.Reindex();
        AddCausalEdges(graph);
        graph.ComputeShape();
        if (graph.HasCycle)
        {
            graph.ModelError = true;
            graph.Reason = "目的节点 DAG 出现环";
        }
        return graph;
    }

    private static List<StepInfo> Replay(
        LevelSpec spec, string route, TopoContext topo, out string reason)
    {
        reason = "";
        var state = new RuleState();
        state.Setup(spec);
        state.Start();
        int interval = Math.Max(spec.GrowthInterval, 1);
        var steps = new List<StepInfo>(route.Length);

        for (int i = 0; i < route.Length; i++)
        {
            int t = i + 1;
            Cell dir = TopoTransforms.DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                reason = $"第 {t} 步非法方向";
                return null;
            }
            Cell next = state.Head + dir;
            RuleState.MoveKind kind = state.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                reason = $"第 {t} 步被拒绝";
                return null;
            }

            var step = new StepInfo
            {
                T = t,
                HeadBefore = state.Head,
                TrailLenBefore = state.Trail.Count,
                MaxLenBefore = state.GetMaxLen(),
                Kind = kind,
                ShieldedBefore = new HashSet<Cell>(state.ShieldedCells),
            };
            if (kind == RuleState.MoveKind.Body)
            {
                step.BodyIndex = IndexOf(state.Trail, next);
                step.CutLength = step.TrailLenBefore - 1 - step.BodyIndex;
                step.FullBody = step.TrailLenBefore >= step.MaxLenBefore;
            }

            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                reason = $"第 {t} 步未被接受";
                return null;
            }
            step.HeadAfter = state.Head;
            step.TrailLenAfter = state.Trail.Count;
            step.MaxLenAfter = state.GetMaxLen();
            step.AteFood = outcome.AteFood;
            step.Food = outcome.FoodCell;
            if (step.AteFood)
            {
                step.FoodIndex = IndexOf(state.InitialFoodList, step.Food);
            }
            step.Grew = outcome.Grew;
            step.G = state.GrowthCount;
            step.Won = outcome.Won;
            step.Deadlock = outcome.DeadlockMsg ?? "";
            step.ShieldedAfter = new HashSet<Cell>(state.ShieldedCells);
            if (topo.CoverSteps.TryGetValue(step.HeadAfter, out int coverStep))
            {
                step.Gate = true;
                step.GateMargin = coverStep * interval - t;
                step.GateShielded = step.ShieldedBefore.Contains(step.HeadAfter);
            }
            steps.Add(step);

            if (step.Won && i != route.Length - 1)
            {
                reason = $"第 {t} 步已通关但路线仍有剩余";
                return null;
            }
            if (step.Deadlock.Length > 0 && !step.Won)
            {
                reason = $"第 {t} 步判负：{step.Deadlock}";
                return null;
            }
        }

        if (!state.Head.Equals(spec.Goal))
        {
            reason = "路线结束时未到终点";
            return null;
        }
        return steps;
    }

    private static FoodApproach ClassifyApproach(
        TopoContext topo, List<StepInfo> steps, int index)
    {
        StepInfo step = steps[index];
        int foodIndex = topo.Graph.IndexOf(step.Food);
        if (foodIndex < 0)
        {
            return FoodApproach.Blocked;
        }
        int degree = topo.Graph.Adj[foodIndex].Count;
        if (degree <= 1)
        {
            return FoodApproach.Spur;
        }
        if (index + 1 >= steps.Count)
        {
            return FoodApproach.OnPath;
        }
        Cell entry = step.HeadBefore;
        Cell exit = steps[index + 1].HeadAfter;
        if (exit.Equals(entry))
        {
            return FoodApproach.Spur;
        }
        return HasAlternatePath(topo.Graph, entry, exit, step.Food)
            ? FoodApproach.Loop
            : FoodApproach.OnPath;
    }

    private static bool HasAlternatePath(
        TopoGraph graph, Cell from, Cell to, Cell blocked)
    {
        int start = graph.IndexOf(from);
        int target = graph.IndexOf(to);
        int block = graph.IndexOf(blocked);
        if (start < 0 || target < 0)
        {
            return false;
        }
        var visited = new HashSet<int> { start };
        var queue = new Queue<int>();
        queue.Enqueue(start);
        while (queue.Count > 0)
        {
            int current = queue.Dequeue();
            foreach (int next in graph.Adj[current])
            {
                if (next == block || !visited.Add(next))
                {
                    continue;
                }
                if (next == target)
                {
                    return true;
                }
                queue.Enqueue(next);
            }
        }
        return false;
    }

    private static bool FoodNecessary(List<StepInfo> steps, int index)
    {
        int maxLenBefore = steps[index].MaxLenBefore;
        for (int j = index + 1; j < steps.Count; j++)
        {
            if (steps[j].TrailLenAfter > maxLenBefore)
            {
                return true;
            }
            if (steps[j].Kind == RuleState.MoveKind.Body
                && steps[j].TrailLenBefore > maxLenBefore)
            {
                return true;
            }
        }
        return false;
    }

    private static bool HasTightGateLater(List<StepInfo> steps, int index, int lookahead)
    {
        int end = Math.Min(steps.Count, index + 1 + Math.Max(1, lookahead));
        for (int j = index + 1; j < end; j++)
        {
            if (steps[j].Gate && steps[j].GateMargin <= 1)
            {
                return true;
            }
        }
        return false;
    }

    private static string ApproachKey(FoodApproach approach)
    {
        return approach switch
        {
            FoodApproach.Spur => "spur",
            FoodApproach.Loop => "loop",
            FoodApproach.OnPath => "on_path",
            FoodApproach.Blocked => "blocked",
            _ => "none",
        };
    }

    private static string FoodRegion(Cell food, int foodIndex, TopoContext topo)
    {
        if (foodIndex >= 0)
        {
            return "F" + foodIndex;
        }
        return "F@" + topo.Cut.RegionOf(food);
    }

    private static void MergeAdjacent(List<PurposeNode> nodes)
    {
        if (nodes.Count < 2)
        {
            return;
        }
        var merged = new List<PurposeNode> { nodes[0] };
        for (int i = 1; i < nodes.Count; i++)
        {
            PurposeNode last = merged[^1];
            PurposeNode current = nodes[i];
            if (last.IdentityKey == current.IdentityKey)
            {
                last.RequiresShield |= current.RequiresShield;
                last.AlignParity |= current.AlignParity;
                last.CutLength = Math.Max(last.CutLength, current.CutLength);
                continue;
            }
            merged.Add(current);
        }
        nodes.Clear();
        nodes.AddRange(merged);
    }

    private static void AddCausalEdges(NodeGraph graph)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);

        void Add(int from, int to, string kind)
        {
            if (from < 0 || to < 0 || from >= graph.Nodes.Count || to >= graph.Nodes.Count
                || from == to)
            {
                return;
            }
            string key = from + ">" + to + ":" + kind;
            if (!seen.Add(key))
            {
                return;
            }
            graph.Edges.Add(new CausalEdge { From = from, To = to, Kind = kind });
        }

        for (int i = 0; i < graph.Nodes.Count; i++)
        {
            PurposeNode node = graph.Nodes[i];
            if (node.Purpose == PurposeKind.Collect)
            {
                for (int j = i + 1; j < graph.Nodes.Count; j++)
                {
                    if (graph.Nodes[j].Purpose is PurposeKind.Retract or PurposeKind.Traverse)
                    {
                        Add(i, j, "food_enables");
                        break;
                    }
                }
            }
            if (node.Purpose == PurposeKind.Traverse && node.RequiresShield)
            {
                Add(i - 1, i, "requires_shield");
            }
            if (node.AlignParity)
            {
                Add(i - 1, i, "align_parity");
            }
            if (node.Purpose == PurposeKind.Retract && node.Cause == "deadline")
            {
                for (int j = i + 1; j < graph.Nodes.Count; j++)
                {
                    if (graph.Nodes[j].Purpose == PurposeKind.Traverse)
                    {
                        Add(i, j, "retract_deadline");
                        break;
                    }
                }
            }
        }
    }

    private static int IndexOf(IReadOnlyList<Cell> cells, Cell target)
    {
        for (int i = 0; i < cells.Count; i++)
        {
            if (cells[i].Equals(target))
            {
                return i;
            }
        }
        return -1;
    }
}
