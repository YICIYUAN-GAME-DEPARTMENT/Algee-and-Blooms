using System;
using System.Linq;
using Growth.Algorithms.Analysis;

namespace Growth.Algorithms.Scoring;

/// <summary>
/// v6.2 §9 节点评分：D_nodes / D_info / D_exec，并按初始权重合成 D_v62。
/// 只写证书 / bench；玩家可见分仍走 v6.1。
/// </summary>
public static class NodeGraphScorer
{
    public static void Apply(SolutionAnalysis analysis, double dStruct, int minGateMargin)
    {
        if (analysis == null)
        {
            return;
        }
        double countScore = Math.Clamp(analysis.NodeCount / 6.0, 0.0, 1.0);
        double typeScore = Math.Clamp((analysis.NodeTypes.Count - 1) / 2.0, 0.0, 1.0);
        double depthScore = Math.Clamp((analysis.DagDepth - 1) / 3.0, 0.0, 1.0);
        analysis.DNodes = 100.0 * Math.Clamp(
            0.45 * countScore + 0.30 * typeScore + 0.25 * depthScore, 0.0, 1.0);

        analysis.DInfo = 100.0 * Math.Clamp(
            0.7 * Math.Clamp(analysis.NodeEntropy, 0.0, 1.0)
            + 0.3 * Math.Clamp(analysis.DecoyPressure, 0.0, 1.0), 0.0, 1.0);

        bool hasLongCut = analysis.Nodes.Any(n =>
            n.Purpose == "Retract" && n.CutLength >= 3);
        bool hasAnyCut = analysis.Nodes.Any(n => n.Purpose == "Retract");
        double cutScore = hasLongCut ? 1.0 : (hasAnyCut ? 0.4 : 0.0);
        double gateScore = minGateMargin < 0
            ? 0.0
            : Math.Clamp(1.0 - minGateMargin / 4.0, 0.0, 1.0);
        double execScore = Math.Clamp(
            0.5 * Math.Clamp(analysis.Steps / 40.0, 0.0, 1.0)
            + 0.3 * cutScore
            + 0.2 * gateScore, 0.0, 1.0);
        analysis.DExec = 100.0 * execScore;

        double structNorm = Math.Clamp(dStruct / 95.0 * 100.0, 0.0, 100.0);
        analysis.DV62 = Math.Clamp(
            0.45 * structNorm
            + 0.30 * analysis.DNodes
            + 0.15 * analysis.DInfo
            + 0.10 * analysis.DExec, 0.0, 100.0);
    }
}
