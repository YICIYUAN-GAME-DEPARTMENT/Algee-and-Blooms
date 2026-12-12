using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Analysis;

/// <summary>抽象多重解统计结果。</summary>
public sealed class MultiplicityResult
{
    public int MRoute;
    public int MAbstract;
    public int MCausal;
    public int LowerBound;
    public bool Estimated;
    public double Entropy;
    public int RoutesExamined;
    public string Reason = "";
}

/// <summary>
/// v6.2 §5：`m_route`（终点状态数，诊断）/ `m_abstract`（目的集合 ~0）/
/// `m_causal`（DAG 同构 ~）。预算耗尽只写下界并标记 Estimated。
/// </summary>
public static class AbstractMultiplicity
{
    public static MultiplicityResult Compute(
        LevelSpec spec,
        string optimalRoute,
        NodeGraph optimalGraph,
        TopoContext topo,
        AnalysisOptions options)
    {
        options ??= new AnalysisOptions();
        var result = new MultiplicityResult();
        if (!options.EnableMultiplicity)
        {
            result.MRoute = 1;
            result.MAbstract = 1;
            result.MCausal = 1;
            result.LowerBound = 1;
            result.Estimated = true;
            result.Reason = "多重解分析未启用";
            return result;
        }
        if (spec == null || string.IsNullOrEmpty(optimalRoute) || topo == null)
        {
            result.MAbstract = 1;
            result.MCausal = 1;
            result.LowerBound = 1;
            result.Estimated = true;
            result.Reason = "缺少 spec / route / topo";
            return result;
        }

        int optimalSteps = optimalRoute.Length;
        var watch = System.Diagnostics.Stopwatch.StartNew();
        var enumerator = new BoundedRouteEnumerator();
        BoundedRouteEnumerator.Result enumeration = enumerator.Enumerate(
            spec,
            optimalSteps + Math.Max(0, options.NearGap),
            options.MultiplicityNodeBudget,
            options.MultiplicityMaxRoutes,
            null,
            true,
            options.IgnoreTrace,
            Math.Max(200, options.TimeoutMs / 2));

        var routes = new List<string>();
        var seenRoutes = new HashSet<string>(StringComparer.Ordinal);
        if (seenRoutes.Add(optimalRoute))
        {
            routes.Add(optimalRoute);
        }
        foreach (string route in enumeration.Routes)
        {
            if (route.Length <= optimalSteps + Math.Max(0, options.NearGap)
                && seenRoutes.Add(route))
            {
                routes.Add(route);
            }
        }

        var signatures = new HashSet<string>(StringComparer.Ordinal);
        var causal = new HashSet<string>(StringComparer.Ordinal);
        var distribution = new Dictionary<string, int>(StringComparer.Ordinal);
        int examined = 0;
        foreach (string route in routes)
        {
            if (options.TimeoutMs > 0 && watch.ElapsedMilliseconds >= options.TimeoutMs)
            {
                break;
            }
            NodeGraph graph = NodeExtractor.Extract(spec, route, topo, null, options.Nodes);
            if (graph.ModelError)
            {
                continue;
            }
            NodeCanonicalizer.Apply(spec, graph);
            examined++;
            if (!string.IsNullOrEmpty(graph.WeakSignature))
            {
                signatures.Add(graph.WeakSignature);
                distribution[graph.WeakSignature] = distribution.TryGetValue(
                    graph.WeakSignature, out int count) ? count + 1 : 1;
            }
            if (!string.IsNullOrEmpty(graph.CanonicalHash))
            {
                causal.Add(graph.CanonicalHash);
            }
        }

        result.MRoute = Math.Max(enumeration.Count, routes.Count);
        result.MAbstract = Math.Max(1, signatures.Count);
        result.MCausal = Math.Max(1, causal.Count);
        result.LowerBound = result.MAbstract;
        result.RoutesExamined = examined;
        result.Estimated = enumeration.Truncated || examined == 0;
        if (enumeration.Truncated)
        {
            result.Reason = "近优路线枚举被预算截断（estimated 下界）";
        }
        else if (examined == 0)
        {
            result.Reason = "近优路线均无法提取节点图（estimated）";
        }
        result.Entropy = NormalizedEntropy(distribution, examined);
        _ = optimalGraph;
        return result;
    }

    private static double NormalizedEntropy(
        Dictionary<string, int> distribution, int total)
    {
        if (total <= 0 || distribution.Count <= 1)
        {
            return 0.0;
        }
        double entropy = 0.0;
        foreach (int count in distribution.Values)
        {
            double p = count / (double)total;
            if (p > 0.0)
            {
                entropy -= p * Math.Log(p);
            }
        }
        return Math.Clamp(entropy / Math.Log(distribution.Count), 0.0, 1.0);
    }
}
