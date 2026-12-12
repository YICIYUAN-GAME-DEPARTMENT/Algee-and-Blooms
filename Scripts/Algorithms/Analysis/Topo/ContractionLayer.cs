using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Analysis;

/// <summary>Contraction 层路线校验结果。</summary>
public sealed class ContractionReport
{
    public bool Ok = true;
    public string Reason = "";
    public int ExpandedLength;
    public int EdgesTraversed;
}

/// <summary>
/// v6.2 §2.4 Contraction 层：度 2 走廊收缩、平行边合并、死胡同剪枝。
/// 食物 / 门 / 机关 / 割点 / 起终点进入保护集，对应 spur 不被误剪。
/// </summary>
public sealed class ContractionLayer
{
    private sealed class Edge
    {
        public int From;
        public int To;
        public int Length;
        public List<int> Path = new();
        public bool Removed;
    }

    private readonly TopoGraph _graph;
    private readonly LevelSpec _spec;
    private readonly bool[] _protected;
    private readonly bool[] _junction;
    private readonly List<Edge> _edges = new();
    private readonly Dictionary<long, int> _stepEdge = new();
    private int _pruned;

    public string Signature { get; private set; } = "";

    public ContractionLayer(
        TopoGraph graph,
        LevelSpec spec,
        Dictionary<Cell, int> coverSteps,
        CutLayer cut)
    {
        _graph = graph;
        _spec = spec;
        _protected = new bool[graph.Count];
        _junction = new bool[graph.Count];
        MarkProtected(coverSteps, cut);
        Build();
    }

    public ContractionReport ValidateRoute(string route)
    {
        var report = new ContractionReport();
        if (_graph.Count == 0 || string.IsNullOrEmpty(route))
        {
            report.Ok = false;
            report.Reason = "Contraction: 缺少静态图 / 路线";
            return report;
        }

        var state = new RuleState();
        state.Setup(_spec);
        state.Start();
        int sum = 0;
        int used = 0;
        int lastEdge = -1;
        int groupStart = 0;
        var usedEdges = new HashSet<int>();
        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = TopoTransforms.DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                report.Ok = false;
                report.Reason = $"Contraction: 第 {i + 1} 步非法方向";
                return report;
            }
            Cell next = state.Head + dir;
            RuleState.MoveKind kind = state.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                report.Ok = false;
                report.Reason = $"Contraction: 第 {i + 1} 步被拒绝";
                return report;
            }
            Cell from = state.Head;
            state.StepCore(dir);
            int fromIndex = _graph.IndexOf(from);
            int toIndex = _graph.IndexOf(state.Head);
            if (fromIndex < 0 || toIndex < 0
                || !_stepEdge.TryGetValue(StepKey(fromIndex, toIndex), out int edgeIndex))
            {
                report.Ok = false;
                report.Reason = $"Contraction: 第 {i + 1} 步不在收缩图上（可能是被剪枝的装饰死路）";
                return report;
            }
            Edge edge = _edges[edgeIndex];
            if (edge.Removed)
            {
                report.Ok = false;
                report.Reason = $"Contraction: 第 {i + 1} 步使用已剪枝走廊";
                return report;
            }
            if (edgeIndex != lastEdge)
            {
                if (lastEdge >= 0)
                {
                    sum += i - groupStart;
                }
                groupStart = i;
                lastEdge = edgeIndex;
            }
            used++;
            usedEdges.Add(edgeIndex);
        }
        if (lastEdge >= 0)
        {
            sum += route.Length - groupStart;
        }

        report.ExpandedLength = sum;
        report.EdgesTraversed = usedEdges.Count;
        if (sum != route.Length)
        {
            report.Ok = false;
            report.Reason = $"Contraction: 展开长度 {sum} != 路线长度 {route.Length}";
            return report;
        }
        if (sum % 2 != route.Length % 2)
        {
            report.Ok = false;
            report.Reason = "Contraction: 展开前后奇偶不一致";
            return report;
        }
        return report;
    }

    private void MarkProtected(Dictionary<Cell, int> coverSteps, CutLayer cut)
    {
        void Protect(Cell cell)
        {
            int index = _graph.IndexOf(cell);
            if (index >= 0)
            {
                _protected[index] = true;
            }
        }

        Protect(_spec.Spawn);
        Protect(_spec.Goal);
        foreach (Cell food in _spec.Foods)
        {
            Protect(food);
        }
        foreach (Cell center in _spec.MechCenters)
        {
            Protect(center);
        }
        if (coverSteps != null)
        {
            foreach (Cell gate in coverSteps.Keys)
            {
                Protect(gate);
            }
        }
        for (int i = 0; i < _graph.Count; i++)
        {
            if (cut != null && cut.IsArticulation(_graph.CellAt(i)))
            {
                _protected[i] = true;
            }
        }
    }

    private void Build()
    {
        if (_graph.Count == 0)
        {
            Signature = "contract:empty";
            return;
        }

        for (int i = 0; i < _graph.Count; i++)
        {
            _junction[i] = _protected[i] || _graph.Adj[i].Count != 2;
        }

        for (int start = 0; start < _graph.Count; start++)
        {
            if (!_junction[start])
            {
                continue;
            }
            foreach (int first in _graph.Adj[start])
            {
                int previous = start;
                int current = first;
                var path = new List<int> { start, current };
                int guard = 0;
                while (!_junction[current] && guard++ <= _graph.Count)
                {
                    int next = -1;
                    foreach (int candidate in _graph.Adj[current])
                    {
                        if (candidate != previous)
                        {
                            next = candidate;
                            break;
                        }
                    }
                    if (next < 0)
                    {
                        break;
                    }
                    previous = current;
                    current = next;
                    path.Add(current);
                }
                if (!_junction[current] || path.Count < 2)
                {
                    continue;
                }
                AddEdge(path);
            }
        }

        PruneDeadEnds();
        int active = 0;
        foreach (Edge edge in _edges)
        {
            if (edge.Removed)
            {
                _pruned++;
            }
            else
            {
                active++;
            }
        }
        int junctions = 0;
        for (int i = 0; i < _junction.Length; i++)
        {
            if (_junction[i])
            {
                junctions++;
            }
        }
        Signature = $"contract:nodes={junctions};edges={active};pruned={_pruned}";
    }

    private void AddEdge(List<int> path)
    {
        int from = path[0];
        int to = path[^1];
        var edge = NewEdge(from, to, path);
        int index = _edges.Count;
        _edges.Add(edge);
        RegisterMappings(edge, index);
    }

    private static Edge NewEdge(int from, int to, List<int> path)
    {
        return new Edge
        {
            From = from,
            To = to,
            Length = path.Count - 1,
            Path = new List<int>(path),
        };
    }

    private void RegisterMappings(Edge edge, int index)
    {
        for (int i = 0; i + 1 < edge.Path.Count; i++)
        {
            int a = edge.Path[i];
            int b = edge.Path[i + 1];
            _stepEdge[StepKey(a, b)] = index;
            _stepEdge[StepKey(b, a)] = index;
        }
    }

    private void RemoveEdgeMappings(Edge edge)
    {
        for (int i = 0; i + 1 < edge.Path.Count; i++)
        {
            int a = edge.Path[i];
            int b = edge.Path[i + 1];
            _stepEdge.Remove(StepKey(a, b));
            _stepEdge.Remove(StepKey(b, a));
        }
    }

    private void PruneDeadEnds()
    {
        var degree = new int[_graph.Count];
        var alive = new bool[_graph.Count];
        for (int i = 0; i < degree.Length; i++)
        {
            alive[i] = _junction[i];
        }
        foreach (Edge edge in _edges)
        {
            if (edge.Removed)
            {
                continue;
            }
            degree[edge.From]++;
            degree[edge.To]++;
            alive[edge.From] = true;
            alive[edge.To] = true;
        }

        var queue = new Queue<int>();
        for (int i = 0; i < degree.Length; i++)
        {
            if (alive[i] && degree[i] == 1 && !_protected[i])
            {
                queue.Enqueue(i);
            }
        }
        while (queue.Count > 0)
        {
            int node = queue.Dequeue();
            if (!alive[node] || degree[node] != 1 || _protected[node])
            {
                continue;
            }
            Edge found = null;
            int foundIndex = -1;
            for (int i = 0; i < _edges.Count; i++)
            {
                Edge edge = _edges[i];
                if (edge.Removed)
                {
                    continue;
                }
                if (edge.From == node || edge.To == node)
                {
                    found = edge;
                    foundIndex = i;
                    break;
                }
            }
            if (found == null)
            {
                continue;
            }
            found.Removed = true;
            RemoveEdgeMappings(found);
            int other = found.From == node ? found.To : found.From;
            degree[node]--;
            degree[other]--;
            if (degree[other] == 1 && !_protected[other])
            {
                queue.Enqueue(other);
            }
            _ = foundIndex;
        }
    }

    private static long EndpointKey(int a, int b)
    {
        int min = Math.Min(a, b);
        int max = Math.Max(a, b);
        return ((long)min << 32) | (uint)max;
    }

    private static long StepKey(int a, int b)
    {
        return ((long)a << 32) | (uint)b;
    }
}
