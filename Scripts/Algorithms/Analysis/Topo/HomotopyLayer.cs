using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Analysis;

/// <summary>
/// v6.2 §2.4 Homotopy 层（实验）：静态自由空间上的环基穿越计数。
/// 只作为路线类签名，不作为硬可行性判据；默认关闭。
/// </summary>
public sealed class HomotopyLayer
{
    private readonly TopoGraph _graph;
    private readonly LevelSpec _spec;
    private readonly HashSet<long> _treeEdges = new();

    public HomotopyLayer(TopoGraph graph, LevelSpec spec)
    {
        _graph = graph;
        _spec = spec;
        BuildSpanningTree();
    }

    /// <summary>原始签名（当前坐标系）；同层比较可直接用。</summary>
    public string RawSignature(string route)
    {
        if (_graph.Count == 0 || string.IsNullOrEmpty(route))
        {
            return "homotopy:empty";
        }
        var state = new RuleState();
        state.Setup(_spec);
        state.Start();
        var counts = new Dictionary<string, int>(StringComparer.Ordinal);
        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = TopoTransforms.DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                return "homotopy:invalid";
            }
            Cell from = state.Head;
            Cell next = state.Head + dir;
            RuleState.MoveKind kind = state.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                return "homotopy:invalid";
            }
            state.StepCore(dir);
            Cell to = state.Head;
            int a = _graph.IndexOf(from);
            int b = _graph.IndexOf(to);
            if (a < 0 || b < 0 || _treeEdges.Contains(EdgeKey(a, b)))
            {
                continue;
            }
            Cell min = CompareCell(from, to) <= 0 ? from : to;
            Cell max = min.Equals(from) ? to : from;
            string key = $"{min.X},{min.Y}>{max.X},{max.Y}";
            int sign = from.Equals(min) ? 1 : -1;
            counts[key] = counts.TryGetValue(key, out int value) ? value + sign : sign;
        }
        var keys = new List<string>(counts.Keys);
        keys.Sort(StringComparer.Ordinal);
        var builder = new System.Text.StringBuilder();
        foreach (string key in keys)
        {
            if (counts[key] == 0)
            {
                continue;
            }
            builder.Append(key).Append(':').Append(counts[key]).Append(';');
        }
        return builder.Length == 0 ? "homotopy:trivial" : "homotopy:" + builder;
    }

    /// <summary>8 对称下取最小原始签名，用于变换不变性。</summary>
    public string CanonicalSignature(string route)
    {
        if (_graph.Count == 0 || string.IsNullOrEmpty(route))
        {
            return "homotopy:empty";
        }
        string best = null;
        for (int symmetry = 0; symmetry < TopoTransforms.Count; symmetry++)
        {
            LevelSpec transformed = TopoTransforms.TransformSpec(_spec, symmetry);
            string transformedRoute = TopoTransforms.TransformRoute(route, symmetry);
            var graph = TopoGraph.Build(transformed);
            var layer = new HomotopyLayer(graph, transformed);
            string signature = layer.RawSignature(transformedRoute);
            if (best == null || string.CompareOrdinal(signature, best) < 0)
            {
                best = signature;
            }
        }
        return best ?? "homotopy:empty";
    }

    public bool SameClass(string routeA, string routeB)
    {
        return string.Equals(CanonicalSignature(routeA), CanonicalSignature(routeB), StringComparison.Ordinal);
    }

    private void BuildSpanningTree()
    {
        if (_graph.Count == 0)
        {
            return;
        }
        var visited = new bool[_graph.Count];
        for (int root = 0; root < _graph.Count; root++)
        {
            if (visited[root])
            {
                continue;
            }
            visited[root] = true;
            var queue = new Queue<int>();
            queue.Enqueue(root);
            while (queue.Count > 0)
            {
                int current = queue.Dequeue();
                foreach (int next in _graph.Adj[current])
                {
                    if (visited[next])
                    {
                        continue;
                    }
                    visited[next] = true;
                    _treeEdges.Add(EdgeKey(current, next));
                    queue.Enqueue(next);
                }
            }
        }
    }

    private static int CompareCell(Cell a, Cell b)
    {
        int byX = a.X.CompareTo(b.X);
        return byX != 0 ? byX : a.Y.CompareTo(b.Y);
    }

    private static long EdgeKey(int a, int b)
    {
        int min = Math.Min(a, b);
        int max = Math.Max(a, b);
        return ((long)min << 32) | (uint)max;
    }
}
