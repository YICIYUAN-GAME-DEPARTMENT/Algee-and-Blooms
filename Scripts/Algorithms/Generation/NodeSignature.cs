using System;
using System.Collections.Generic;
using System.Linq;
using Growth.Algorithms.Analysis;

namespace Growth.Algorithms.Generation;

/// <summary>目的签名匹配结果。</summary>
public sealed class SignatureMatch
{
    public bool Matched;
    /// <summary>多重解为估计下界时仍可放行，但标记估计。</summary>
    public bool Estimated;
    public string Reason = "";
}

/// <summary>
/// v6.2 §8.2 目的签名模板：描述生成目标“要哪些目的、几个节点、多深、多少解类”。
/// 只作生成选择，不直接声明节点；节点仍由后台路线重放提取。
/// </summary>
public sealed class NodeSignature
{
    public string Tier = "normal";
    public HashSet<PurposeKind> RequiredPurposes = new();
    public bool RequireShield;
    public int MinNodes = 1;
    public int MaxNodes = 8;
    public int MinDagDepth = 1;
    public int MaxAbstract = 4;
    public int DecoyBudget = 1;

    public static NodeSignature ForTier(string tier)
    {
        return (tier ?? "normal").ToLowerInvariant() switch
        {
            "hard" => new NodeSignature
            {
                Tier = "hard",
                RequiredPurposes = new HashSet<PurposeKind>
                {
                    PurposeKind.Collect, PurposeKind.Retract, PurposeKind.Traverse,
                },
                RequireShield = false,
                MinNodes = 3,
                MaxNodes = 10,
                MinDagDepth = 2,
                MaxAbstract = 4,
                DecoyBudget = 2,
            },
            "expert" => new NodeSignature
            {
                Tier = "expert",
                RequiredPurposes = new HashSet<PurposeKind>
                {
                    PurposeKind.Collect, PurposeKind.Retract, PurposeKind.Traverse,
                },
                RequireShield = false,
                MinNodes = 3,
                MaxNodes = 12,
                MinDagDepth = 2,
                MaxAbstract = 4,
                DecoyBudget = 3,
            },
            _ => new NodeSignature
            {
                Tier = "normal",
                RequiredPurposes = new HashSet<PurposeKind>
                {
                    PurposeKind.Collect, PurposeKind.Traverse,
                },
                MinNodes = 1,
                MaxNodes = 8,
                MinDagDepth = 1,
                MaxAbstract = 6,
                DecoyBudget = 1,
            },
        };
    }

    public SignatureMatch Match(SolutionAnalysis analysis)
    {
        var result = new SignatureMatch();
        if (analysis == null || !analysis.IsUsable)
        {
            result.Reason = "分析不可用";
            return result;
        }

        var types = new HashSet<PurposeKind>();
        foreach (string name in analysis.NodeTypes)
        {
            if (Enum.TryParse(name, out PurposeKind kind))
            {
                types.Add(kind);
            }
        }
        foreach (PurposeKind required in RequiredPurposes)
        {
            if (!types.Contains(required))
            {
                result.Reason = $"缺少目的 {required}";
                return result;
            }
        }
        if (analysis.NodeCount < MinNodes || analysis.NodeCount > MaxNodes)
        {
            result.Reason = $"节点数 {analysis.NodeCount} 不在 [{MinNodes},{MaxNodes}]";
            return result;
        }
        if (analysis.DagDepth < MinDagDepth)
        {
            result.Reason = $"DAG 深度 {analysis.DagDepth} < {MinDagDepth}";
            return result;
        }
        if (RequireShield && !analysis.Nodes.Any(node => node.RequiresShield))
        {
            result.Reason = "缺少 requires_shield";
            return result;
        }
        if (!analysis.MEstimated && analysis.MAbstract > MaxAbstract)
        {
            result.Reason = $"m_abstract {analysis.MAbstract} > {MaxAbstract}";
            return result;
        }

        result.Matched = true;
        result.Estimated = analysis.MEstimated;
        result.Reason = analysis.MEstimated ? "签名匹配（多重解为估计）" : "签名匹配";
        return result;
    }
}
