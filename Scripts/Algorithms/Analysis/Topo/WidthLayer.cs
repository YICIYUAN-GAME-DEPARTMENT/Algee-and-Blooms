using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Analysis;

/// <summary>
/// v6.2 §2.4 Width 层（研究）：静态图树宽上界 + BFS 分隔集。
/// 只用于子问题 / 报告，不替代完整 BFS；默认关闭。
/// </summary>
public sealed class WidthLayer
{
    private readonly TopoGraph _graph;
    private readonly LevelSpec _spec;

    public int Treewidth { get; private set; }
    public List<Cell> Separator { get; private set; } = new();
    public string Signature { get; private set; } = "";

    public WidthLayer(TopoGraph graph, LevelSpec spec)
    {
        _graph = graph;
        _spec = spec;
        Treewidth = EstimateTreewidth();
        Separator = FindSeparator();
        Signature = $"width:tw={Treewidth};sep={Separator.Count}";
    }

    /// <summary>min-degree 消元上界；只作可分析性指标。</summary>
    private int EstimateTreewidth()
    {
        if (_graph.Count == 0)
        {
            return 0;
        }
        var adjacency = new List<HashSet<int>>(_graph.Count);
        for (int i = 0; i < _graph.Count; i++)
        {
            adjacency.Add(new HashSet<int>(_graph.Adj[i]));
        }
        var removed = new bool[_graph.Count];
        int width = 0;
        for (int step = 0; step < _graph.Count; step++)
        {
            int best = -1;
            int bestDegree = int.MaxValue;
            for (int i = 0; i < adjacency.Count; i++)
            {
                if (removed[i])
                {
                    continue;
                }
                int degree = adjacency[i].Count;
                if (degree < bestDegree)
                {
                    bestDegree = degree;
                    best = i;
                }
            }
            if (best < 0)
            {
                break;
            }
            width = Math.Max(width, bestDegree);
            var neighbors = new List<int>(adjacency[best]);
            foreach (int a in neighbors)
            {
                adjacency[a].Remove(best);
                foreach (int b in neighbors)
                {
                    if (a != b)
                    {
                        adjacency[a].Add(b);
                    }
                }
            }
            removed[best] = true;
            adjacency[best].Clear();
        }
        return width;
    }

    /// <summary>从出生点 BFS 分层，取中间层中前沿最小的层作为分隔集。</summary>
    private List<Cell> FindSeparator()
    {
        var result = new List<Cell>();
        int start = _graph.IndexOf(_spec.Spawn);
        if (start < 0)
        {
            return result;
        }
        var level = new int[_graph.Count];
        for (int i = 0; i < level.Length; i++)
        {
            level[i] = -1;
        }
        var queue = new Queue<int>();
        level[start] = 0;
        queue.Enqueue(start);
        int maxLevel = 0;
        while (queue.Count > 0)
        {
            int current = queue.Dequeue();
            foreach (int next in _graph.Adj[current])
            {
                if (level[next] >= 0)
                {
                    continue;
                }
                level[next] = level[current] + 1;
                maxLevel = Math.Max(maxLevel, level[next]);
                queue.Enqueue(next);
            }
        }
        int bestLevel = -1;
        int bestCount = int.MaxValue;
        for (int l = 1; l < maxLevel; l++)
        {
            int count = 0;
            for (int i = 0; i < level.Length; i++)
            {
                if (level[i] == l)
                {
                    count++;
                }
            }
            if (count > 0 && count < bestCount)
            {
                bestCount = count;
                bestLevel = l;
            }
        }
        if (bestLevel >= 0)
        {
            for (int i = 0; i < level.Length; i++)
            {
                if (level[i] == bestLevel)
                {
                    result.Add(_graph.CellAt(i));
                }
            }
        }
        return result;
    }
}
