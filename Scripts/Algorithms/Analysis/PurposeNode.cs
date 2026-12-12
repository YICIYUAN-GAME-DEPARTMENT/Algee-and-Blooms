using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Analysis;

/// <summary>v6.2 §3.2 最小目的基元。</summary>
public enum PurposeKind
{
    Traverse,
    Collect,
    Retract,
}

/// <summary>v6.2 §3.5 食物接近方式；由局部静态图决定，不能只由食物奇偶推断。</summary>
public enum FoodApproach
{
    None,
    OnPath,
    Spur,
    Loop,
    Blocked,
}

/// <summary>
/// v6.2 §3.1 timing_class：奇偶 + 生长相位 + 门窗口。
/// GateWindow：-1=非门，0=已关/需 shield，1=余量 ≤1，2=余量 ≥2。
/// </summary>
public readonly struct TimingClass : IEquatable<TimingClass>
{
    public readonly int Parity;
    public readonly int Phase;
    public readonly int GateWindow;

    public TimingClass(int parity, int phase, int gateWindow)
    {
        Parity = parity;
        Phase = phase;
        GateWindow = gateWindow;
    }

    public static TimingClass None => new(-1, -1, -1);

    public bool IsNone => Parity < 0;

    public bool Equals(TimingClass other)
    {
        return Parity == other.Parity && Phase == other.Phase && GateWindow == other.GateWindow;
    }

    public override bool Equals(object obj)
    {
        return obj is TimingClass other && Equals(other);
    }

    public override int GetHashCode()
    {
        return HashCode.Combine(Parity, Phase, GateWindow);
    }

    public override string ToString()
    {
        return IsNone ? "none" : $"{Parity}/{Phase}/{GateWindow}";
    }
}

/// <summary>
/// 一个目的节点。实现方式（cut(1) / cut(k≥3) / walk / loop / wait）不进入弱等价身份，
/// 只进入 D_exec；Align / Shield 作为属性或前置边。
/// </summary>
public sealed class PurposeNode
{
    public int Index;
    public PurposeKind Purpose;
    public string Region = "";
    public TimingClass Timing = TimingClass.None;
    public string Precondition = "";
    public bool RequiresShield;
    public bool AlignParity;
    public FoodApproach Approach = FoodApproach.None;
    public string Cause = "";
    public int CutLength;
    public int Step;
    public Cell Cell;
    public int FoodIndex = -1;

    public string TypeName => Purpose.ToString();

    public string IdentityKey
    {
        get
        {
            string key = $"{Purpose}|{Region}|{Timing}|{Precondition}";
            return RequiresShield ? key + "|shield" : key;
        }
    }

    public PurposeNode CloneShallow()
    {
        return (PurposeNode)MemberwiseClone();
    }
}

/// <summary>因果边：from 早于 to；kind 记录前置关系类型。</summary>
public sealed class CausalEdge
{
    public int From;
    public int To;
    public string Kind = "";
}

/// <summary>目的节点 DAG；节点只含 Traverse / Collect / Retract。</summary>
public sealed class NodeGraph
{
    public readonly List<PurposeNode> Nodes = new();
    public readonly List<CausalEdge> Edges = new();
    public readonly Dictionary<PurposeKind, int> TypeCounts = new();
    public bool HasCycle;
    public int Depth;
    public bool ModelError;
    public string Reason = "";
    public string WeakSignature = "";
    public string CanonicalHash = "";

    public void Reindex()
    {
        for (int i = 0; i < Nodes.Count; i++)
        {
            Nodes[i].Index = i;
        }
    }

    public void ComputeShape()
    {
        TypeCounts.Clear();
        foreach (PurposeNode node in Nodes)
        {
            TypeCounts[node.Purpose] = TypeCounts.TryGetValue(node.Purpose, out int count)
                ? count + 1
                : 1;
        }

        int n = Nodes.Count;
        var indegree = new int[n];
        var adjacency = new List<int>[n];
        for (int i = 0; i < n; i++)
        {
            adjacency[i] = new List<int>();
        }
        foreach (CausalEdge edge in Edges)
        {
            if (edge.From < 0 || edge.From >= n || edge.To < 0 || edge.To >= n
                || edge.From == edge.To)
            {
                continue;
            }
            adjacency[edge.From].Add(edge.To);
            indegree[edge.To]++;
        }

        var queue = new Queue<int>();
        var depth = new int[n];
        for (int i = 0; i < n; i++)
        {
            depth[i] = 1;
            if (indegree[i] == 0)
            {
                queue.Enqueue(i);
            }
        }
        int processed = 0;
        while (queue.Count > 0)
        {
            int current = queue.Dequeue();
            processed++;
            foreach (int next in adjacency[current])
            {
                depth[next] = Math.Max(depth[next], depth[current] + 1);
                if (--indegree[next] == 0)
                {
                    queue.Enqueue(next);
                }
            }
        }
        HasCycle = processed != n;
        Depth = 0;
        foreach (int value in depth)
        {
            Depth = Math.Max(Depth, value);
        }
    }
}
