using System.Collections.Generic;
using Growth.Algorithms.Scoring;

namespace Growth.Algorithms.Generation;

// 生成共享契约：从旧生成器文件（RouteFirstGenerator / PhysarumGenerator / ObstacleModels /
// GenerationPortfolio）抽出的中立类型，现役 evolution 与旧生成器共用；类型名、可访问性、
// 字段与构造签名保持不变。不要在本文件放生成算法。

/// <summary>生成配置（运行时按 seed 构建关卡时的输入）。</summary>
public sealed class GeneratorConfig
{
    public long Seed { get; set; }
    /// <summary>0 = 按 tier 从尺寸阶梯采样；>0 时固定尺寸（测试 / 工具用）。</summary>
    public int Width { get; set; }
    public int Height { get; set; }
    /// <summary>0 = 按难度带采样目标步数。</summary>
    public int TargetSteps { get; set; }
    /// <summary>-1 = 按难度带采样机关数量。</summary>
    public int MechanismCount { get; set; } = -1;
    public int MaxAttempts { get; set; } = 48;
    /// <summary>每个候选最多成功构建几次来逼近目标分（失败重试不计入）。</summary>
    public int SearchAttempts { get; set; } = 10;
    /// <summary>单次精确求解预算；运行时用默认值，直接单候选调用可下调。</summary>
    public int SolveBudget { get; set; } = 1_200_000;
    /// <summary>路线外移花瓣的探测求解预算。</summary>
    public int ProbeSolveBudget { get; set; } = 300_000;
    /// <summary>每关生成多少个候选，再按目标难度分选。</summary>
    public int Candidates { get; set; } = 4;
    public string Difficulty { get; set; } = "normal";
    /// <summary>障碍模型（v5 原型）：默认蓝噪声，可切换成噪声簇 / Poisson 簇 / 贴墙生长。</summary>
    public ObstacleModel ObstacleModel { get; set; } = ObstacleModel.BlueNoise;
    /// <summary>生成模型（v5 原型）：经典路线优先 / 黏菌枝干。</summary>
    public GeneratorModel GeneratorModel { get; set; } = GeneratorModel.RouteFirst;
    /// <summary>模板 id（仅 TemplateField 使用；空 = 按档位采样）。</summary>
    public string TemplateId { get; set; } = "";
    /// <summary>v4 调度来源（structured / noise / hybrid）；空 = 由生成引擎推导。</summary>
    public string GenerationSource { get; set; } = "";
    /// <summary>当前关卡序号（Portfolio 用 hash(seed, index) 选择引擎）。</summary>
    public int LevelIndex { get; set; }
    /// <summary>章节号（1=基础花，2+=含机关 B 凋谢花丛）。</summary>
    public int ActId { get; set; } = 1;
    /// <summary>是否对最终 Top-K 候选执行设计公平门（G3）。</summary>
    public bool EnableFairnessGate { get; set; } = true;
    /// <summary>
    /// 自适应预算：已进目标带且连续若干候选没有刷新最高质量时提前停止，
    /// 避免 easy/normal 为边际提升跑满全部候选；上限仍由 Candidates 决定。
    /// </summary>
    public bool AdaptiveBudget { get; set; } = true;
}

/// <summary>生成结果（成功时携带完整 LevelSpec、规范路线与评分）。</summary>
public sealed class GenerationResult
{
    public bool Success { get; set; }
    public LevelSpec Spec { get; set; }
    public LevelSolution Solution { get; set; }
    public LevelScore Score { get; set; }
    /// <summary>V6 承诺证书（只对最终选中结果计算；不改变现有展示分）。</summary>
    public V6Certificate Certificate { get; set; }
    /// <summary>v6.2 目的节点分析（有规范路线时填充；只用于证书 / bench / 缓存）。</summary>
    public Analysis.SolutionAnalysis Analysis { get; set; }
    /// <summary>v6.2 Motif 2.0 舞台元数据（gadget 序列 / 填充指标 / 签名匹配）。</summary>
    public MotifStageInfo Motif { get; set; }
    public Dictionary<string, double> Metrics { get; set; } = new();
    public string Reason { get; set; } = "";
    /// <summary>实际生成模式：template / fallback / route_first。</summary>
    public string GenerationMode { get; set; } = "route_first";
    /// <summary>模板 id（模板 / 降级时填写）。</summary>
    public string TemplateId { get; set; } = "route_first";
    public int Attempts { get; set; }
    /// <summary>本次生成的目标步数（真实最短路）。</summary>
    public int TargetSteps { get; set; }
    /// <summary>|真实步数 - TargetSteps|。</summary>
    public int TargetDelta { get; set; }
    /// <summary>目标分超出可达区间（最近格仍超出容差）。</summary>
    public bool TargetMiss { get; set; }
    /// <summary>本次存档占用格数（多样性代理）。</summary>
    public int ArchiveCells { get; set; }
    /// <summary>墙钟熔断触发（工作单元仍优先保证确定性）。</summary>
    public bool BudgetAborted { get; set; }
    /// <summary>实际消耗的工作单元（构建次数 × 面积折算）。</summary>
    public double WorkUnits { get; set; }
    /// <summary>v6.1 存在性状态：solvable / unsolvable / unknown；空 = 旧生成结果。</summary>
    public string ExistenceStatus { get; set; } = "";
    /// <summary>v6.1 路线状态：pending / found / unknown；空 = 由路线是否为空推导。</summary>
    public string RouteStatus { get; set; } = "";
    /// <summary>v6.1 存在性判定使用的步数上界。</summary>
    public int Tmax { get; set; }
    /// <summary>存在性见证步数（仅诊断，不保证最短）。</summary>
    public int ExistenceSteps { get; set; } = -1;
}

/// <summary>单次构建尝试（由生成任务逐次调用，保证分帧前后顺序一致）。</summary>
internal readonly struct AttemptResult
{
    public readonly bool Success;
    public readonly GenerationResult Candidate;
    public readonly string Reason;
    public readonly double AreaFactor;

    public AttemptResult(bool success, GenerationResult candidate, string reason, double areaFactor)
    {
        Success = success;
        Candidate = candidate;
        Reason = reason;
        AreaFactor = areaFactor;
    }
}
