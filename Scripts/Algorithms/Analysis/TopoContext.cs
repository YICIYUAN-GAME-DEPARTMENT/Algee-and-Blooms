using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Analysis;

/// <summary>v6.2 并列拓扑层开关；默认只开 parity / phase / cut / contraction。</summary>
public sealed class TopoOptions
{
    public bool Parity = true;
    public bool Phase = true;
    public bool Cut = true;
    public bool Contraction = true;
    /// <summary>实验层：默认关闭，只作路线类签名。</summary>
    public bool Homotopy = false;
    /// <summary>研究层：默认关闭，只作子问题 / 报告。</summary>
    public bool Width = false;

    public TopoOptions Clone()
    {
        return (TopoOptions)MemberwiseClone();
    }
}

/// <summary>拓扑校验结果；硬失败只来自 parity / phase / cut / contraction。</summary>
public sealed class TopoValidationReport
{
    public bool Ok = true;
    public readonly List<string> Violations = new();
    public readonly List<string> EnabledLayers = new();
    public readonly Dictionary<string, string> Signatures = new(StringComparer.Ordinal);

    public void Fail(string reason)
    {
        Ok = false;
        Violations.Add(reason);
    }
}

/// <summary>
/// 静态自由空间图：地板格（排除障碍）的 4 邻接图。
/// 供 Cut / Contraction / Homotopy / Width 共用，不读取运行时身体状态。
/// </summary>
public sealed class TopoGraph
{
    public readonly List<Cell> Cells = new();
    public readonly Dictionary<Cell, int> Index = new();
    public readonly List<List<int>> Adj = new();

    public int Count => Cells.Count;

    public static TopoGraph Build(LevelSpec spec)
    {
        var graph = new TopoGraph();
        if (spec == null)
        {
            return graph;
        }

        var obstacles = new HashSet<Cell>(spec.Obstacles);
        bool hasFloor = spec.Floor.Count > 0;
        int endX = spec.Origin.X + Math.Max(spec.Width, 1);
        int endY = spec.Origin.Y + Math.Max(spec.Height, 1);
        var floor = hasFloor ? new HashSet<Cell>(spec.Floor) : null;

        for (int y = spec.Origin.Y; y < endY; y++)
        {
            for (int x = spec.Origin.X; x < endX; x++)
            {
                var cell = new Cell(x, y);
                if (obstacles.Contains(cell))
                {
                    continue;
                }
                if (floor != null && !floor.Contains(cell))
                {
                    continue;
                }
                graph.Index[cell] = graph.Cells.Count;
                graph.Cells.Add(cell);
                graph.Adj.Add(new List<int>());
            }
        }

        for (int i = 0; i < graph.Cells.Count; i++)
        {
            Cell cell = graph.Cells[i];
            foreach (Cell n in GridModel.Neighbors(cell))
            {
                if (graph.Index.TryGetValue(n, out int j))
                {
                    graph.Adj[i].Add(j);
                }
            }
        }
        return graph;
    }

    public bool Contains(Cell cell)
    {
        return Index.ContainsKey(cell);
    }

    public int IndexOf(Cell cell)
    {
        return Index.TryGetValue(cell, out int index) ? index : -1;
    }

    public Cell CellAt(int index)
    {
        return index >= 0 && index < Cells.Count ? Cells[index] : Cell.Zero;
    }
}

/// <summary>
/// v6.2 分析上下文：静态图 + 各层签名 + 路线校验。
/// 各层可独立关闭；关闭后不影响 RuleState / Exists。
/// </summary>
public sealed class TopoContext
{
    public LevelSpec Spec { get; private set; }
    public TopoOptions Options { get; private set; }
    public TopoGraph Graph { get; private set; }
    public CutLayer Cut { get; private set; }
    public ContractionLayer Contraction { get; private set; }
    public HomotopyLayer Homotopy { get; private set; }
    public WidthLayer Width { get; private set; }
    public Dictionary<Cell, int> CoverSteps { get; private set; } = new();

    public static TopoContext Build(LevelSpec spec, TopoOptions options = null)
    {
        var context = new TopoContext
        {
            Spec = spec,
            Options = options ?? new TopoOptions(),
        };
        context.Graph = TopoGraph.Build(spec);
        context.CoverSteps = BuildCoverSteps(spec);
        // Cut 始终构建：NodeExtractor 需要 region；关闭时只是不做 cut 校验。
        context.Cut = new CutLayer(context.Graph, spec, context.CoverSteps);
        context.Contraction = context.Options.Contraction
            ? new ContractionLayer(context.Graph, spec, context.CoverSteps, context.Cut)
            : null;
        context.Homotopy = context.Options.Homotopy
            ? new HomotopyLayer(context.Graph, spec)
            : null;
        context.Width = context.Options.Width
            ? new WidthLayer(context.Graph, spec)
            : null;
        return context;
    }

    private static Dictionary<Cell, int> BuildCoverSteps(LevelSpec spec)
    {
        var map = new Dictionary<Cell, int>();
        if (spec == null)
        {
            return map;
        }
        var state = new RuleState();
        state.Setup(spec);
        foreach (KeyValuePair<Cell, int> kv in state.CoverSteps)
        {
            map[kv.Key] = kv.Value;
        }
        return map;
    }

    /// <summary>
    /// 路线级拓扑校验：parity / phase / cut / contraction 为硬失败；
    /// homotopy / width 只写签名，不阻断。
    /// </summary>
    public TopoValidationReport Validate(string route)
    {
        var report = new TopoValidationReport();
        if (Spec == null || string.IsNullOrEmpty(route))
        {
            report.Fail("缺少 spec / route");
            return report;
        }

        if (Options.Parity || Options.Phase)
        {
            report.EnabledLayers.Add("parity");
            ParityAuditReport audit = ParityPhaseLayer.Audit(Spec, route);
            if (!audit.Ok)
            {
                foreach (string violation in audit.Violations)
                {
                    report.Fail(violation);
                }
            }
            report.Signatures["parity"] = audit.Ok ? "ok" : "error";
            report.Signatures["phase"] = $"I={Math.Max(Spec.GrowthInterval, 1)}";
        }

        if (Options.Cut)
        {
            report.EnabledLayers.Add("cut");
            CutReport cut = Cut.ValidateRoute(route, false);
            if (!cut.Ok)
            {
                foreach (string violation in cut.Violations)
                {
                    report.Fail(violation);
                }
            }
            report.Signatures["cut"] = Cut.Signature;
        }

        if (Options.Contraction && Contraction != null)
        {
            report.EnabledLayers.Add("contraction");
            ContractionReport contraction = Contraction.ValidateRoute(route);
            if (!contraction.Ok)
            {
                report.Fail(contraction.Reason);
            }
            report.Signatures["contraction"] = Contraction.Signature;
        }

        if (Options.Homotopy && Homotopy != null)
        {
            report.EnabledLayers.Add("homotopy");
            report.Signatures["homotopy"] = Homotopy.CanonicalSignature(route);
        }

        if (Options.Width && Width != null)
        {
            report.EnabledLayers.Add("width");
            report.Signatures["width"] = Width.Signature;
        }

        return report;
    }
}
