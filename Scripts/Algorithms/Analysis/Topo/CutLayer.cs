using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Analysis;

/// <summary>Cut 层路线校验结果。</summary>
public sealed class CutReport
{
    public bool Ok = true;
    public readonly List<string> Violations = new();
    public readonly List<Cell> Gates = new();
    public readonly List<string> ArticulationSequence = new();
}

/// <summary>
/// v6.2 §2.4 Cut 层：静态块-割点结构（割点 / 桥 / 区域 id）。
/// 只基于 LevelSpec 的地板与障碍；不算机关生长后的动态自由空间。
/// </summary>
public sealed class CutLayer
{
    private readonly TopoGraph _graph;
    private readonly LevelSpec _spec;
    private readonly Dictionary<Cell, int> _coverSteps;
    private readonly HashSet<int> _articulation = new();
    private readonly HashSet<long> _bridges = new();
    private readonly HashSet<long> _spawnGoalBridges = new();
    private readonly List<(int A, int B)> _bridgePairs = new();
    private readonly int[] _region;
    private int _componentCount;

    public string Signature { get; private set; } = "";

    public CutLayer(TopoGraph graph, LevelSpec spec, Dictionary<Cell, int> coverSteps)
    {
        _graph = graph;
        _spec = spec;
        _coverSteps = coverSteps ?? new Dictionary<Cell, int>();
        _region = new int[graph.Count];
        for (int i = 0; i < _region.Length; i++)
        {
            _region[i] = -1;
        }
        Build();
    }

    public bool IsArticulation(Cell cell)
    {
        int index = _graph.IndexOf(cell);
        return index >= 0 && _articulation.Contains(index);
    }

    public bool IsBridge(Cell a, Cell b)
    {
        int ia = _graph.IndexOf(a);
        int ib = _graph.IndexOf(b);
        return ia >= 0 && ib >= 0 && _bridges.Contains(EdgeKey(ia, ib));
    }

    public bool IsSpawnGoalBridge(Cell a, Cell b)
    {
        int ia = _graph.IndexOf(a);
        int ib = _graph.IndexOf(b);
        return ia >= 0 && ib >= 0 && _spawnGoalBridges.Contains(EdgeKey(ia, ib));
    }

    public bool IsGateOnCut(Cell cell)
    {
        if (!_coverSteps.ContainsKey(cell))
        {
            return false;
        }
        if (IsArticulation(cell))
        {
            return true;
        }
        int index = _graph.IndexOf(cell);
        if (index < 0)
        {
            return false;
        }
        foreach (int neighbor in _graph.Adj[index])
        {
            if (_bridges.Contains(EdgeKey(index, neighbor)))
            {
                return true;
            }
        }
        return false;
    }

    public string RegionOf(Cell cell)
    {
        int index = _graph.IndexOf(cell);
        if (index < 0)
        {
            return "R_off";
        }
        return "R" + _region[index];
    }

    public List<Cell> GateCandidates()
    {
        var result = new List<Cell>();
        var seen = new HashSet<Cell>();
        foreach (int index in _articulation)
        {
            Cell cell = _graph.CellAt(index);
            if (!cell.Equals(_spec.Spawn) && !cell.Equals(_spec.Goal) && seen.Add(cell))
            {
                result.Add(cell);
            }
        }
        foreach ((int a, int b) in _bridgePairs)
        {
            Cell ca = _graph.CellAt(a);
            Cell cb = _graph.CellAt(b);
            if (!ca.Equals(_spec.Spawn) && !ca.Equals(_spec.Goal) && seen.Add(ca))
            {
                result.Add(ca);
            }
            if (!cb.Equals(_spec.Spawn) && !cb.Equals(_spec.Goal) && seen.Add(cb))
            {
                result.Add(cb);
            }
        }
        result.Sort((x, y) =>
        {
            int byX = x.X.CompareTo(y.X);
            return byX != 0 ? byX : x.Y.CompareTo(y.Y);
        });
        return result;
    }

    public CutReport ValidateRoute(string route, bool strictGateOnCut)
    {
        var report = new CutReport();
        if (_graph.Count == 0 || string.IsNullOrEmpty(route))
        {
            report.Ok = false;
            report.Violations.Add("Cut: 缺少静态图 / 路线");
            return report;
        }

        var state = new RuleState();
        state.Setup(_spec);
        state.Start();
        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = TopoTransforms.DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                report.Ok = false;
                report.Violations.Add($"Cut: 第 {i + 1} 步非法方向");
                return report;
            }
            Cell next = state.Head + dir;
            RuleState.MoveKind kind = state.ClassifyMove(next);
            if (kind == RuleState.MoveKind.Rejected)
            {
                report.Ok = false;
                report.Violations.Add($"Cut: 第 {i + 1} 步被拒绝");
                return report;
            }
            Cell from = state.Head;
            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                report.Ok = false;
                report.Violations.Add($"Cut: 第 {i + 1} 步未被接受");
                return report;
            }
            Cell to = state.Head;
            if (IsArticulation(to))
            {
                report.ArticulationSequence.Add("A:" + to);
            }
            if (IsBridge(from, to))
            {
                report.ArticulationSequence.Add("B:" + from + ">" + to);
            }
            if (_coverSteps.ContainsKey(to))
            {
                report.Gates.Add(to);
                if (strictGateOnCut && !IsGateOnCut(to))
                {
                    report.Ok = false;
                    report.Violations.Add($"Cut: 门 {to} 不在割点 / 桥上");
                }
            }
        }
        return report;
    }

    private void Build()
    {
        if (_graph.Count == 0)
        {
            Signature = "cut:empty";
            return;
        }

        int n = _graph.Count;
        int[] disc = new int[n];
        int[] low = new int[n];
        bool[] visited = new bool[n];
        for (int i = 0; i < n; i++)
        {
            disc[i] = -1;
        }
        int timer = 0;

        void Dfs(int u, int parent)
        {
            visited[u] = true;
            disc[u] = low[u] = timer++;
            int children = 0;
            foreach (int v in _graph.Adj[u])
            {
                if (v == parent)
                {
                    continue;
                }
                if (!visited[v])
                {
                    children++;
                    Dfs(v, u);
                    low[u] = Math.Min(low[u], low[v]);
                    if (low[v] > disc[u])
                    {
                        _bridges.Add(EdgeKey(u, v));
                        _bridgePairs.Add((Math.Min(u, v), Math.Max(u, v)));
                    }
                    if (parent != -1 && low[v] >= disc[u])
                    {
                        _articulation.Add(u);
                    }
                }
                else
                {
                    low[u] = Math.Min(low[u], disc[v]);
                }
            }
            if (parent == -1 && children > 1)
            {
                _articulation.Add(u);
            }
        }

        for (int i = 0; i < n; i++)
        {
            if (!visited[i])
            {
                Dfs(i, -1);
            }
        }

        int spawnIndex = _graph.IndexOf(_spec.Spawn);
        int goalIndex = _graph.IndexOf(_spec.Goal);
        foreach ((int a, int b) in _bridgePairs)
        {
            if (spawnIndex < 0 || goalIndex < 0)
            {
                break;
            }
            if (ConnectedWithout(a, b, spawnIndex, goalIndex))
            {
                continue;
            }
            _spawnGoalBridges.Add(EdgeKey(a, b));
        }

        AssignRegions();
        Signature = $"cut:art={_articulation.Count};bridge={_bridges.Count};region={_componentCount}";
    }

    private bool ConnectedWithout(int removeA, int removeB, int from, int to)
    {
        if (from == to)
        {
            return true;
        }
        var visited = new bool[_graph.Count];
        var queue = new Queue<int>();
        visited[from] = true;
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            int current = queue.Dequeue();
            foreach (int next in _graph.Adj[current])
            {
                if ((current == removeA && next == removeB)
                    || (current == removeB && next == removeA))
                {
                    continue;
                }
                if (visited[next])
                {
                    continue;
                }
                if (next == to)
                {
                    return true;
                }
                visited[next] = true;
                queue.Enqueue(next);
            }
        }
        return false;
    }

    private void AssignRegions()
    {
        int n = _graph.Count;
        for (int i = 0; i < n; i++)
        {
            _region[i] = -1;
        }

        var components = new List<List<int>>();
        for (int i = 0; i < n; i++)
        {
            if (_articulation.Contains(i) || _region[i] >= 0)
            {
                continue;
            }
            var component = new List<int>();
            var queue = new Queue<int>();
            _region[i] = -2;
            queue.Enqueue(i);
            while (queue.Count > 0)
            {
                int current = queue.Dequeue();
                component.Add(current);
                foreach (int next in _graph.Adj[current])
                {
                    if (_articulation.Contains(next) || _region[next] != -1)
                    {
                        continue;
                    }
                    _region[next] = -2;
                    queue.Enqueue(next);
                }
            }
            components.Add(component);
        }

        components.Sort((a, b) => a[0].CompareTo(b[0]));
        for (int c = 0; c < components.Count; c++)
        {
            foreach (int index in components[c])
            {
                _region[index] = c;
            }
        }

        var articulationOrder = new List<int>(_articulation);
        articulationOrder.Sort();
        int nextRegion = components.Count;
        foreach (int index in articulationOrder)
        {
            _region[index] = nextRegion++;
        }
        _componentCount = nextRegion;
    }

    private static long EdgeKey(int a, int b)
    {
        int min = Math.Min(a, b);
        int max = Math.Max(a, b);
        return ((long)min << 32) | (uint)max;
    }
}
