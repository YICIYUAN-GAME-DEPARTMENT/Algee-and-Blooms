using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Growth.Algorithms.Analysis;

/// <summary>目的节点 JSON 快照（只读分析层）。</summary>
public sealed class PurposeNodeDto
{
    public string Purpose { get; set; } = "";
    public string Region { get; set; } = "";
    public string Timing { get; set; } = "";
    public string Precondition { get; set; } = "";
    public bool RequiresShield { get; set; }
    public bool AlignParity { get; set; }
    public string Approach { get; set; } = "";
    public string Cause { get; set; } = "";
    public int CutLength { get; set; }
    public int Step { get; set; }
    public int X { get; set; }
    public int Y { get; set; }
}

/// <summary>因果边 JSON 快照。</summary>
public sealed class CausalEdgeDto
{
    public int From { get; set; }
    public int To { get; set; }
    public string Kind { get; set; } = "";
}

/// <summary>
/// v6.2 §10 SolutionAnalysis 数据契约。
/// 只用于证书 / bench / 后台分析；不改变运行时 LevelSpec 与玩家可见分。
/// </summary>
public sealed class SolutionAnalysis
{
    public int AnalysisVersion { get; set; } = 1;
    /// <summary>ok / degraded；degraded 时回退 v6.1 口径。</summary>
    public string Status { get; set; } = "ok";
    public string Reason { get; set; } = "";
    public int Steps { get; set; }
    public bool ReplayOk { get; set; }
    public int NodeCount { get; set; }
    public List<string> NodeTypes { get; set; } = new();
    public int DagDepth { get; set; }
    public int MRoute { get; set; }
    public int MAbstract { get; set; }
    public int MCausal { get; set; }
    public bool MEstimated { get; set; }
    public int MAbstractLowerBound { get; set; }
    public double NodeEntropy { get; set; }
    public double DecoyPressure { get; set; }
    public string AbstractSignature { get; set; } = "";
    public string NodeGraphHash { get; set; } = "";
    public int TopologyVersion { get; set; } = 1;
    public List<string> TopoLayers { get; set; } = new();
    public Dictionary<string, string> TopologySignature { get; set; } = new();
    public List<PurposeNodeDto> Nodes { get; set; } = new();
    public List<CausalEdgeDto> Edges { get; set; } = new();
    /// <summary>Proven / Estimated / Unsupported。</summary>
    public string Evidence { get; set; } = "Proven";
    public long ElapsedMs { get; set; }
    public double DNodes { get; set; }
    public double DInfo { get; set; }
    public double DExec { get; set; }
    public double DV62 { get; set; }

    [JsonIgnore]
    public bool IsUsable => Status == "ok";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        WriteIndented = true,
    };

    public string ToJson()
    {
        return JsonSerializer.Serialize(this, JsonOptions);
    }

    public static SolutionAnalysis FromJson(string json)
    {
        if (string.IsNullOrEmpty(json))
        {
            return null;
        }
        return JsonSerializer.Deserialize<SolutionAnalysis>(json, JsonOptions);
    }

    public static SolutionAnalysis Degraded(string reason)
    {
        return new SolutionAnalysis
        {
            Status = "degraded",
            Reason = reason ?? "",
            Evidence = "Unsupported",
            MEstimated = true,
            MAbstract = 1,
            MAbstractLowerBound = 1,
            MCausal = 1,
        };
    }
}
