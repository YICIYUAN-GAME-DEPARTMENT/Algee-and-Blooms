namespace Growth.Algorithms.Generation;

// 生成模型 / 障碍模型 / 生成来源枚举：从中立契约抽离，旧生成器文件不再持有共享定义。

/// <summary>生成模型（v5 起可在游戏内切换）。</summary>
public enum GeneratorModel
{
    /// <summary>经典路线优先：先定最短路线，再排花 / 机关 / 封路。</summary>
    RouteFirst,
    /// <summary>黏菌枝干：先算模糊枝干网络，选最粗枝干做假主干，真解落在次粗枝干。</summary>
    Physarum,
    /// <summary>机关优先 + 模板（v3）：先放机关场，再选 S/E 与见证路线。</summary>
    TemplateField,
    /// <summary>v4 Portfolio：按档位比例在结构化模板与噪波负型之间确定性调度。</summary>
    Portfolio,
    /// <summary>v6 承诺优先：环岛舞台 + FC1/门时序 + Π_simple 证书筛选。</summary>
    Commitment,
    /// <summary>v6.1 存在性优先：七族结构采样，只过 Exists(L, Tmax)，路线由后台补齐。</summary>
    Existence,
    /// <summary>v6.2 基元组合：目的骨架 + 随机填充 + 求解 + 签名匹配。</summary>
    MotifRoute,
    /// <summary>身体×花海演化生成：多拓扑演化收紧 + 反事实护盾/截断门控 + 后台预取。</summary>
    FlowerEvolution,
}

/// <summary>障碍物生成模型（v5 原型，可按需选择）。</summary>
public enum ObstacleModel
{
    /// <summary>最小间距蓝噪声散布（旧方案，容易有网格感）。</summary>
    BlueNoise,
    /// <summary>低频率值噪声 + 排序取高值：成片岩群，最接近 L5。</summary>
    NoiseCluster,
    /// <summary>Poisson 簇过程：父点 + 高斯子点，疏密不均。</summary>
    PoissonCluster,
    /// <summary>从洞壁向内生长 1–3 格，形成贴墙岩牙。</summary>
    WallGrowth,
}

/// <summary>v4 生成来源：结构图 / 噪波负型 / 两者混合（混合留待双引擎真正并行后启用）。</summary>
public enum GenerationSource
{
    Structured,
    Noise,
    Hybrid,
}
