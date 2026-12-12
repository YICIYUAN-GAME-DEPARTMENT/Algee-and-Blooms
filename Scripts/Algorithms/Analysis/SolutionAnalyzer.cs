using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using Growth.Algorithms.Scoring;

namespace Growth.Algorithms.Analysis;

/// <summary>任意关分析选项；默认面向后台（2s 预算、预算耗尽标记 estimated）。</summary>
public sealed class AnalysisOptions
{
    public bool EnableMultiplicity = true;
    public int NearGap = 2;
    public int MultiplicityNodeBudget = 200_000;
    public int MultiplicityMaxRoutes = 64;
    public int TimeoutMs = 2000;
    public bool IgnoreTrace = true;
    public TopoOptions Topo = new();
    public NodeExtractionOptions Nodes = new();

    public AnalysisOptions Clone()
    {
        return new AnalysisOptions
        {
            EnableMultiplicity = EnableMultiplicity,
            NearGap = NearGap,
            MultiplicityNodeBudget = MultiplicityNodeBudget,
            MultiplicityMaxRoutes = MultiplicityMaxRoutes,
            TimeoutMs = TimeoutMs,
            IgnoreTrace = IgnoreTrace,
            Topo = Topo.Clone(),
            Nodes = Nodes,
        };
    }
}

/// <summary>
/// v6.2 §7 任意关求解入口：手编关 / 生成关 / 外部 spec 统一走同一条分析管线。
/// 全部纯数据；失败或预算耗尽返回 degraded，调用方回退 v6.1 路线多重解。
/// </summary>
public static class SolutionAnalyzer
{
    public static SolutionAnalysis Analyze(
        LevelSpec spec, string route, AnalysisOptions options = null)
    {
        options ??= new AnalysisOptions();
        var watch = Stopwatch.StartNew();
        if (spec == null || string.IsNullOrEmpty(route))
        {
            return SolutionAnalysis.Degraded("缺少 spec / route");
        }

        try
        {
            TopoContext topo = TopoContext.Build(spec, options.Topo);
            TopoValidationReport validation = topo.Validate(route);
            if (!validation.Ok)
            {
                SolutionAnalysis degraded = SolutionAnalysis.Degraded(
                    "拓扑审计失败: " + string.Join("; ", validation.Violations));
                ApplyTopo(degraded, validation);
                return degraded;
            }

            CommitmentReport commitment = CommitmentAnalyzer.Analyze(spec, route);
            if (!commitment.RouteValid)
            {
                SolutionAnalysis degraded = SolutionAnalysis.Degraded(
                    "路线重放失败: " + commitment.Reason);
                ApplyTopo(degraded, validation);
                return degraded;
            }

            NodeGraph graph = NodeExtractor.Extract(spec, route, topo, commitment, options.Nodes);
            if (graph.ModelError)
            {
                SolutionAnalysis degraded = SolutionAnalysis.Degraded(
                    "节点提取失败: " + graph.Reason);
                ApplyTopo(degraded, validation);
                return degraded;
            }
            NodeCanonicalizer.Apply(spec, graph);
            MultiplicityResult multiplicity = AbstractMultiplicity.Compute(
                spec, route, graph, topo, options);

            var analysis = new SolutionAnalysis
            {
                AnalysisVersion = 1,
                Status = "ok",
                Steps = route.Length,
                ReplayOk = true,
                NodeCount = graph.Nodes.Count,
                NodeTypes = graph.TypeCounts.Keys
                    .Select(kind => kind.ToString())
                    .OrderBy(name => name, StringComparer.Ordinal)
                    .ToList(),
                DagDepth = graph.Depth,
                MRoute = multiplicity.MRoute,
                MAbstract = multiplicity.MAbstract,
                MCausal = multiplicity.MCausal,
                MEstimated = multiplicity.Estimated,
                MAbstractLowerBound = multiplicity.LowerBound,
                NodeEntropy = multiplicity.Entropy,
                DecoyPressure = commitment.DecoyCount / (double)Math.Max(1, spec.Foods.Count),
                AbstractSignature = graph.WeakSignature,
                NodeGraphHash = graph.CanonicalHash,
                TopologyVersion = 1,
                Evidence = multiplicity.Estimated ? "Estimated" : "Proven",
                Reason = multiplicity.Reason,
            };
            ApplyTopo(analysis, validation);
            foreach (PurposeNode node in graph.Nodes)
            {
                analysis.Nodes.Add(new PurposeNodeDto
                {
                    Purpose = node.TypeName,
                    Region = node.Region,
                    Timing = node.Timing.ToString(),
                    Precondition = node.Precondition,
                    RequiresShield = node.RequiresShield,
                    AlignParity = node.AlignParity,
                    Approach = node.Approach.ToString(),
                    Cause = node.Cause,
                    CutLength = node.CutLength,
                    Step = node.Step,
                    X = node.Cell.X,
                    Y = node.Cell.Y,
                });
            }
            foreach (CausalEdge edge in graph.Edges)
            {
                analysis.Edges.Add(new CausalEdgeDto
                {
                    From = edge.From,
                    To = edge.To,
                    Kind = edge.Kind,
                });
            }

            NodeGraphScorer.Apply(analysis, 0.0, commitment.MinGateMargin);
            analysis.ElapsedMs = watch.ElapsedMilliseconds;
            if (options.TimeoutMs > 0 && watch.ElapsedMilliseconds > options.TimeoutMs)
            {
                analysis.MEstimated = true;
                analysis.Evidence = "Estimated";
                analysis.Reason = string.IsNullOrEmpty(analysis.Reason)
                    ? "分析超出超时预算（estimated）"
                    : analysis.Reason + "；分析超出超时预算";
            }
            return analysis;
        }
        catch (Exception ex)
        {
            return SolutionAnalysis.Degraded("分析异常: " + ex.Message);
        }
    }

    private static void ApplyTopo(SolutionAnalysis analysis, TopoValidationReport validation)
    {
        if (analysis == null || validation == null)
        {
            return;
        }
        analysis.TopoLayers = new List<string>(validation.EnabledLayers);
        analysis.TopologySignature = new Dictionary<string, string>(
            validation.Signatures, StringComparer.Ordinal);
    }
}
