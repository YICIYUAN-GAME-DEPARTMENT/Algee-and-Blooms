using System;
using System.Collections.Generic;
using Godot;
using Growth.Algorithms.Scoring;

namespace Growth.Algorithms.Generation;

/// <summary>
/// 生成结果的后置重型诊断（评分 v3 交互特征 / V6 承诺证书）。
/// 只追加诊断字段，不改变 spec / route / steps / 展示分。
/// 策略：QA（导出特征 qa）与 dev（编辑器特征 editor）默认开启；production 正式包默认关闭；
/// 也可由 GenerationService.SetDiagnosticsEnabled / GenerationJob 构造参数显式覆盖。
/// </summary>
public static class GenerationDiagnostics
{
    private static bool? _defaultEnabled;

    /// <summary>与 BuildInfo 渠道一致：qa / editor 默认开启，production 默认关闭。</summary>
    public static bool DefaultEnabled =>
        _defaultEnabled ??= OS.HasFeature("qa") || OS.HasFeature("editor");

    public static bool Resolve(bool? explicitEnabled)
    {
        return explicitEnabled ?? DefaultEnabled;
    }

    /// <summary>按开关执行全部后置诊断（先交互特征，再 V6 证书，顺序与旧 GenerationJob.Finish 一致）。</summary>
    public static void Attach(GenerationResult result, bool enabled)
    {
        if (!enabled)
        {
            return;
        }
        AttachInteractionFeatures(result);
        AttachV6Certificate(result);
    }

    /// <summary>为最终关卡附加评分 v3 交互特征（H / Deception / Cuts / Contention / L_tight）。</summary>
    public static void AttachInteractionFeatures(GenerationResult result)
    {
        if (result?.Spec == null || result.Solution == null
            || string.IsNullOrEmpty(result.Solution.Route))
        {
            return;
        }
        InteractionScore interaction = InteractionScore.Evaluate(result.Spec, result.Solution.Route);
        foreach (KeyValuePair<string, double> kv in interaction.ToDictionary())
        {
            result.Metrics["ix_" + kv.Key] = kv.Value;
        }
    }

    /// <summary>
    /// 只对最终选中结果计算一次 V6 证书；多重解用较小预算，超预算标记 estimated。
    /// 不改现有 Difficulty / ScoringVersion，避免在盲评前切换玩家可见分。
    /// </summary>
    public static void AttachV6Certificate(GenerationResult result)
    {
        if (result == null || !result.Success || result.Spec == null
            || result.Solution == null || string.IsNullOrEmpty(result.Solution.Route)
            || result.Certificate != null)
        {
            return;
        }
        var options = new V6ScoringOptions
        {
            // 路线优先 / 模板等旧模型保持 v6.1 证书口径；预算收敛以守住生成 p95。
            EnableMultiplicity = true,
            MultiplicityNodeBudget = 40_000,
            MultiplicityMaxCount = 500,
            EnableShieldNecessity = false,
        };
        V6Certificate cert = V6Scorer.Build(result.Spec, result.Solution.Route, options);
        result.Certificate = cert;
        result.Analysis = cert.Analysis;
        if (result.Metrics != null)
        {
            result.Metrics["v6_d_final"] = cert.DFinal;
            result.Metrics["v6_forced_cut"] = cert.MaxForcedCut;
            result.Metrics["v6_shield_cells"] = cert.ShieldCellTurns;
            result.Metrics["v6_multiplicity_optimal"] = cert.MultiplicityOptimal;
            result.Metrics["v6_multiplicity_estimated"] = cert.MultiplicityEstimated ? 1 : 0;
            result.Metrics["v6_m_multiplicity_abstract"] = cert.MultiplicityAbstract;
            result.Metrics["v6_m_multiplicity_abstract_estimated"] =
                cert.MultiplicityAbstractEstimated ? 1 : 0;
            result.Metrics["v6_node_count"] = cert.NodeCount;
            result.Metrics["v6_dag_depth"] = cert.DagDepth;
            result.Metrics["v6_node_entropy"] = cert.NodeEntropy;
            result.Metrics["v6_dv62"] = cert.DV62;
            result.Metrics["v6_analysis_version"] = cert.AnalysisVersion;
            result.Metrics["v6_band_code"] = BandCode(cert.Band);
        }
        if (result.Score?.Metrics != null)
        {
            foreach (KeyValuePair<string, double> kv in result.Metrics)
            {
                if (kv.Key.StartsWith("v6_", StringComparison.Ordinal))
                {
                    result.Score.Metrics[kv.Key] = kv.Value;
                }
            }
        }
    }

    private static int BandCode(string band)
    {
        return band switch
        {
            "hard" => 1,
            "expert" => 2,
            "expert+" => 3,
            _ => 0,
        };
    }
}
