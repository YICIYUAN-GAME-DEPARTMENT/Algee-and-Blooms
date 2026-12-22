using Growth.Algorithms.Analysis;
using Growth.Algorithms.Scoring;

namespace Growth.Algorithms.Generation;

/// <summary>缓存 / GDScript 传输用的生成结果快照（snake_case）。</summary>
/// <remarks>字段顺序即 JSON 输出顺序；字段名由 SnakeCaseLower 策略决定，勿重排。</remarks>
public sealed class CachedGeneration
{
    public long Seed { get; set; }
    public string Tier { get; set; } = "";
    public string ObstacleModel { get; set; } = "";
    public string GeneratorModel { get; set; } = "";
    public int GeneratorVersion { get; set; }
    public bool Success { get; set; }
    public string SpecJson { get; set; } = "";
    public string Route { get; set; } = "";
    /// <summary>template / physarum / fallback_physarum / fallback / route_first。</summary>
    public string GenerationMode { get; set; } = "";
    /// <summary>模板 id（模板或降级时填写）。</summary>
    public string TemplateId { get; set; } = "";
    /// <summary>v4 调度来源：structured / noise / hybrid。</summary>
    public string GenerationSource { get; set; } = "";
    public int Steps { get; set; }
    public int Score { get; set; }
    public string ScoreTier { get; set; } = "";
    public int ScoringVersion { get; set; }
    /// <summary>V6 承诺证书（最终结果；与展示分分开）。</summary>
    public Scoring.V6Certificate Certificate { get; set; }
    /// <summary>v6.2 目的节点分析（路线找到后补齐；可为空）。</summary>
    public SolutionAnalysis SolutionAnalysis { get; set; }
    public System.Collections.Generic.List<string> Tags { get; set; } = new();
    /// <summary>评分 v3 交互特征（H / Deception / Cuts / Contention / L_tight 等）。</summary>
    public System.Collections.Generic.Dictionary<string, double> Features { get; set; } = new();
    public int TargetSteps { get; set; }
    public int TargetDelta { get; set; }
    public bool TargetMiss { get; set; }
    public bool BudgetAborted { get; set; }
    public int Attempts { get; set; }
    public double WorkUnits { get; set; }
    public string Reason { get; set; } = "";
    /// <summary>v6.1 存在性状态：solvable / unsolvable / unknown。</summary>
    public string ExistenceStatus { get; set; } = "";
    /// <summary>v6.1 路线状态：pending / found / unknown。</summary>
    public string RouteStatus { get; set; } = "";
    /// <summary>v6.1 存在性判定使用的步数上界。</summary>
    public int Tmax { get; set; }
    /// <summary>存在性见证步数（仅诊断）。</summary>
    public int ExistenceSteps { get; set; } = -1;
}
