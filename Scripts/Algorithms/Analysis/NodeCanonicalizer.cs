using System;
using System.Collections.Generic;
using System.Text;

namespace Growth.Algorithms.Analysis;

/// <summary>
/// v6.2 §4.3 节点规范化：弱签名（同层目的集合）+ 8 对称下最小 DAG hash。
/// region / timing / precondition 已写入节点身份；实现方式与顺序不进入弱等价。
/// </summary>
public static class NodeCanonicalizer
{
    public static void Apply(LevelSpec spec, NodeGraph graph)
    {
        if (graph == null)
        {
            return;
        }
        graph.Reindex();
        var labels = new List<string>();
        foreach (PurposeNode node in graph.Nodes)
        {
            labels.Add(node.IdentityKey);
        }
        labels.Sort(StringComparer.Ordinal);
        graph.WeakSignature = string.Join(";", labels);

        string best = null;
        for (int symmetry = 0; symmetry < TopoTransforms.Count; symmetry++)
        {
            string hash = HashUnderSymmetry(spec, graph, symmetry);
            if (best == null || string.CompareOrdinal(hash, best) < 0)
            {
                best = hash;
            }
        }
        graph.CanonicalHash = best ?? "";
    }

    private static string HashUnderSymmetry(LevelSpec spec, NodeGraph graph, int symmetry)
    {
        Cell spawn = spec?.Spawn ?? Cell.Zero;
        var entries = new List<(string Label, int Original)>(graph.Nodes.Count);
        for (int i = 0; i < graph.Nodes.Count; i++)
        {
            PurposeNode node = graph.Nodes[i];
            Cell relative = TopoTransforms.TransformRelative(node.Cell - spawn, symmetry);
            string label = $"{node.Purpose}|{relative.X},{relative.Y}|{node.Timing}|" +
                $"{node.Precondition}|{(node.RequiresShield ? 1 : 0)}";
            entries.Add((label, i));
        }
        entries.Sort((a, b) =>
        {
            int byLabel = string.CompareOrdinal(a.Label, b.Label);
            return byLabel != 0 ? byLabel : a.Original.CompareTo(b.Original);
        });

        var rank = new int[graph.Nodes.Count];
        var builder = new StringBuilder();
        for (int i = 0; i < entries.Count; i++)
        {
            rank[entries[i].Original] = i;
            builder.Append(entries[i].Label).Append('\n');
        }

        var edges = new List<string>();
        foreach (CausalEdge edge in graph.Edges)
        {
            if (edge.From < 0 || edge.From >= rank.Length
                || edge.To < 0 || edge.To >= rank.Length)
            {
                continue;
            }
            edges.Add($"{rank[edge.From]}>{rank[edge.To]}:{edge.Kind}");
        }
        edges.Sort(StringComparer.Ordinal);
        foreach (string edge in edges)
        {
            builder.Append(edge).Append('\n');
        }
        return Fnv1a(builder.ToString());
    }

    private static string Fnv1a(string text)
    {
        ulong hash = 14695981039346656037UL;
        foreach (char ch in text)
        {
            hash ^= ch;
            hash *= 1099511628211UL;
        }
        return hash.ToString("x16");
    }
}
