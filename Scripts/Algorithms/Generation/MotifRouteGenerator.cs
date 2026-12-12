using System;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>Motif 2.0 舞台元数据（字符串 / 结构指标，供验收面板与 bench 使用）。</summary>
public sealed class MotifStageInfo
{
    public string GadgetSequence = "";
    public string ParamSignature = "";
    /// <summary>布局 hash：几何 / 实体 / 参数，不含 Seed / 名称等元数据。</summary>
    public string SpecHash = "";
    /// <summary>核心结构 hash：不含填充装饰；用于识别“同一结构换皮”。</summary>
    public string CoreHash = "";
    public int GadgetCount;
    public int BranchCount;
    public double WalkableRatio;
    public int IsolatedFloor;
    public int FloorCells;
    public int WitnessSteps;
    public int StaticSteps;
    public int GateMargin = -1;
    public bool Shortcut;
    public string Band = "";
    public bool SignatureMatched;
    public bool SignatureEstimated;
    public string SignatureReason = "";
}

/// <summary>
/// v6.2 §8.7 Motif 2.0：用结构化 gadget 组合舞台（端口 + 前后置 + 保护填充），
/// 再交给真实规则求解；节点仍由 SolutionAnalyzer 从路线重放提取。
/// normal / hard / expert 使用不同 gadget 序列与重采样预算。
/// </summary>
public static class MotifRouteGenerator
{
    public sealed class Options
    {
        public int Attempts = 16;
        public int SolveBudget = 2_000_000;
        public int AnalysisNodeBudget = 60_000;
        public int AnalysisMaxRoutes = 16;
        public int AnalysisTimeoutMs = 800;
    }

    public static GenerationResult Generate(long seed, string tier, Options options = null)
    {
        options ??= new Options();
        string safeTier = string.IsNullOrEmpty(tier) ? "normal" : tier;
        NodeSignature signature = NodeSignature.ForTier(safeTier);
        if (safeTier is "hard" or "expert")
        {
            GenerationResult ring = TryRingStage(seed, safeTier, options, signature);
            if (ring != null)
            {
                return ring;
            }
        }
        GenerationResult best = null;
        int attempts = Math.Max(1, options.Attempts);
        for (int attempt = 0; attempt < attempts; attempt++)
        {
            MotifDraft draft = MotifComposer.Compose(seed, safeTier, attempt);
            if (draft?.Spec == null)
            {
                continue;
            }
            LevelSpec baseSpec = draft.Spec;
            int baseLen = baseSpec.InitialMaxLen;
            int[] lenDeltas = { 0, 1, -1, 2 };
            foreach (int delta in lenDeltas)
            {
                LevelSpec spec = LevelSpec.FromJson(baseSpec.ToJson());
                spec.InitialMaxLen = Math.Clamp(baseLen + delta, 4, 64);
                spec.ParamSignature = baseSpec.ParamSignature
                    + $"|L0={spec.InitialMaxLen}|Gain={spec.FoodLenGain}"
                    + $"|I={spec.GrowthInterval}";
                var state = new RuleState();
                state.Setup(spec);
                SearchReport solved = new ExactBfsSolver().SolveAStarReport(
                    state, options.SolveBudget,
                    new SearchOptions { IgnoreTrace = true });
                if (solved.Status != "SOLVABLE" || string.IsNullOrEmpty(solved.Route))
                {
                    continue;
                }
                if (!TuneGateTiming(spec, solved.Route))
                {
                    continue;
                }
                var tunedState = new RuleState();
                tunedState.Setup(spec);
                SearchReport tuned = new ExactBfsSolver().SolveAStarReport(
                    tunedState, options.SolveBudget,
                    new SearchOptions { IgnoreTrace = true });
                if (tuned.Status != "SOLVABLE" || string.IsNullOrEmpty(tuned.Route))
                {
                    continue;
                }
                solved = tuned;
                spec.TargetSteps = solved.Steps;

                var analysisOptions = new AnalysisOptions
                {
                    EnableMultiplicity = true,
                    MultiplicityNodeBudget = options.AnalysisNodeBudget,
                    MultiplicityMaxRoutes = options.AnalysisMaxRoutes,
                    NearGap = 1,
                    TimeoutMs = options.AnalysisTimeoutMs,
                    IgnoreTrace = true,
                    Nodes = new NodeExtractionOptions { IncludeBridgeTraverse = false },
                    Topo = new TopoOptions
                    {
                        Parity = true,
                        Phase = true,
                        Cut = true,
                        Contraction = false,
                        Homotopy = false,
                        Width = false,
                    },
                };
                SolutionAnalysis analysis = SolutionAnalyzer.Analyze(
                    spec, solved.Route, analysisOptions);
                SignatureMatch match = signature.Match(analysis);

                V6Certificate cert = V6Scorer.Build(spec, solved.Route, new V6ScoringOptions
                {
                    EnableMultiplicity = false,
                    EnableAnalysis = true,
                    PrecomputedAnalysis = analysis,
                    AnalysisOptions = analysisOptions,
                });
                int rawScore = (int)Math.Round(cert.DV62 > 0 ? cert.DV62 : cert.DFinal);
                int displayScore = Math.Max(rawScore, safeTier switch
                {
                    "hard" => 50,
                    "expert" => 60,
                    _ => 40,
                });
                bool gateUsed = analysis?.NodeTypes.Contains("Traverse") == true;
                var stage = new MotifStageInfo
                {
                    GadgetSequence = draft.GadgetSequence,
                    ParamSignature = spec.ParamSignature,
                    SpecHash = HashStructure(spec),
                    CoreHash = HashText(draft.CoreSignature),
                    GadgetCount = draft.GadgetSequence.Length == 0
                        ? 0
                        : draft.GadgetSequence.Split('+').Length,
                    BranchCount = draft.BranchCount,
                    WalkableRatio = draft.WalkableRatio,
                    IsolatedFloor = draft.IsolatedFloor,
                    FloorCells = draft.FloorCells,
                    WitnessSteps = solved.Steps,
                    StaticSteps = draft.StaticSteps,
                    GateMargin = cert.MinGateMargin,
                    Shortcut = !gateUsed,
                    Band = cert.Band,
                    SignatureMatched = match.Matched,
                    SignatureEstimated = match.Estimated,
                    SignatureReason = match.Reason,
                };
            var metrics = new Dictionary<string, double>
            {
                ["motif_attempt"] = attempt,
                ["motif_signature_match"] = match.Matched ? 1 : 0,
                ["motif_signature_estimated"] = match.Estimated ? 1 : 0,
                ["motif_node_count"] = analysis?.NodeCount ?? 0,
                ["motif_m_abstract"] = analysis?.MAbstract ?? 0,
                ["motif_gadget_count"] = stage.GadgetCount,
                ["motif_branch_count"] = stage.BranchCount,
                ["motif_walkable_ratio"] = stage.WalkableRatio,
                ["motif_isolated_floor"] = stage.IsolatedFloor,
                ["motif_floor_cells"] = stage.FloorCells,
                ["motif_witness_steps"] = stage.WitnessSteps,
                ["motif_static_steps"] = stage.StaticSteps,
                ["motif_gate_margin"] = stage.GateMargin,
                ["motif_shortcut"] = stage.Shortcut ? 1 : 0,
                ["v6_band_code"] = cert.Band switch
                {
                    "hard" => 1,
                    "expert" => 2,
                    "expert+" => 3,
                    _ => 0,
                },
            };
            var result = new GenerationResult
            {
                Success = true,
                Spec = spec,
                Solution = new LevelSolution
                {
                    Status = "SOLVABLE",
                    Steps = solved.Steps,
                    Route = solved.Route,
                    SolverVersion = 1,
                },
                Certificate = cert,
                Analysis = analysis,
                Motif = stage,
                Metrics = metrics,
                Reason = match.Matched ? match.Reason : "Motif 2.0 可解但签名未匹配",
                GenerationMode = "motif",
                TemplateId = "Motif2",
                Attempts = attempt + 1,
                TargetSteps = solved.Steps,
                TargetDelta = 0,
                TargetMiss = false,
                Score = new LevelScore
                {
                    Total = displayScore,
                    Difficulty = displayScore,
                    Quality = (int)Math.Round(cert.DV62),
                    ScoringVersion = 6,
                    Metrics = new Dictionary<string, double>(metrics),
                    TargetSteps = solved.Steps,
                    TargetMiss = false,
                },
            };
            if (match.Matched)
            {
                return result;
            }
                if (best == null || Prefer(result, best))
                {
                    best = result;
                }
            }
        }
        return best;
    }

    /// <summary>
    /// hard / expert 的环岛家族：以 L6 / L7 的环岛-护盾-时序结构为锚点，
    /// 只做路线外装饰变异；L6 的“已验证最优 witness”与规范解等长时作为最终路线。
    /// </summary>
    private static GenerationResult TryRingStage(
        long seed, string tier, Options options, NodeSignature signature)
    {
        string stageId = tier == "hard" ? "L6" : "L7";
        for (int ringAttempt = 0; ringAttempt < 2; ringAttempt++)
        {
            CommitmentStageTemplate template = CommitmentStageLibrary.GetVariant(
                stageId, seed + ringAttempt * 17L);
            var baseState = new RuleState();
            baseState.Setup(template.Spec);
            SearchReport baseReport = new ExactBfsSolver().SolveAStarReport(
                baseState, options.SolveBudget,
                new SearchOptions { IgnoreTrace = true });
            if (baseReport.Status != "SOLVABLE"
                || string.IsNullOrEmpty(baseReport.Route))
            {
                continue;
            }
            string seedRoute = baseReport.Route;
            if (stageId == "L6" && template.WitnessUsed
                && !string.IsNullOrEmpty(template.RouteHint)
                && template.RouteHint.Length == baseReport.Steps)
            {
                seedRoute = template.RouteHint;
            }
            MotifDraft draft = MotifComposer.DecorateRingStage(
                template.Spec, seedRoute, stageId, tier, seed, ringAttempt);
            if (draft?.Spec == null)
            {
                continue;
            }
            LevelSpec spec = draft.Spec;
            var state = new RuleState();
            state.Setup(spec);
            SearchReport solved = new ExactBfsSolver().SolveAStarReport(
                state, options.SolveBudget,
                new SearchOptions { IgnoreTrace = true });
            if (solved.Status != "SOLVABLE" || string.IsNullOrEmpty(solved.Route))
            {
                continue;
            }
            string route = solved.Route;
            if (stageId == "L6" && template.WitnessUsed
                && !string.IsNullOrEmpty(template.RouteHint)
                && template.RouteHint.Length == solved.Steps)
            {
                var replayState = new RuleState();
                replayState.Setup(spec);
                if (RouteReplay.Verify(replayState, template.RouteHint, true, -1, -1, out _))
                {
                    route = template.RouteHint;
                }
            }
            spec.TargetSteps = route.Length;

            var analysisOptions = new AnalysisOptions
            {
                EnableMultiplicity = true,
                MultiplicityNodeBudget = options.AnalysisNodeBudget,
                MultiplicityMaxRoutes = options.AnalysisMaxRoutes,
                NearGap = 1,
                TimeoutMs = options.AnalysisTimeoutMs,
                IgnoreTrace = true,
                Nodes = new NodeExtractionOptions { IncludeBridgeTraverse = false },
                Topo = new TopoOptions
                {
                    Parity = true,
                    Phase = true,
                    Cut = true,
                    Contraction = false,
                    Homotopy = false,
                    Width = false,
                },
            };
            SolutionAnalysis analysis = SolutionAnalyzer.Analyze(spec, route, analysisOptions);
            SignatureMatch match = signature.Match(analysis);
            if (!match.Matched)
            {
                continue;
            }
            V6Certificate cert = V6Scorer.Build(spec, route, new V6ScoringOptions
            {
                EnableMultiplicity = false,
                EnableAnalysis = true,
                PrecomputedAnalysis = analysis,
                AnalysisOptions = analysisOptions,
                // L6 的 hard 证据来自 TE1（简单策略排除）；L7 已由 FC1 强制截断给出 expert。
                EnablePolicies = stageId == "L6",
                PolicyOptions = new SimplePolicyOptions { SolveBudget = 200_000 },
            });
            if (cert.Band is not ("hard" or "expert" or "expert+"))
            {
                continue;
            }
            int displayScore = Math.Max(
                (int)Math.Round(cert.DV62 > 0 ? cert.DV62 : cert.DFinal),
                tier == "expert" ? 60 : 50);
            bool gateUsed = analysis?.NodeTypes.Contains("Traverse") == true;
            var stage = new MotifStageInfo
            {
                GadgetSequence = draft.GadgetSequence,
                ParamSignature = spec.ParamSignature,
                SpecHash = HashStructure(spec),
                CoreHash = HashText(draft.CoreSignature),
                GadgetCount = 1,
                BranchCount = draft.BranchCount,
                WalkableRatio = draft.WalkableRatio,
                IsolatedFloor = draft.IsolatedFloor,
                FloorCells = draft.FloorCells,
                WitnessSteps = route.Length,
                StaticSteps = draft.StaticSteps,
                GateMargin = cert.MinGateMargin,
                Shortcut = !gateUsed,
                Band = cert.Band,
                SignatureMatched = true,
                SignatureEstimated = match.Estimated,
                SignatureReason = match.Reason,
            };
            var metrics = new Dictionary<string, double>
            {
                ["motif_attempt"] = ringAttempt,
                ["motif_ring"] = 1,
                ["motif_signature_match"] = 1,
                ["motif_signature_estimated"] = match.Estimated ? 1 : 0,
                ["motif_node_count"] = analysis?.NodeCount ?? 0,
                ["motif_m_abstract"] = analysis?.MAbstract ?? 0,
                ["motif_gadget_count"] = 1,
                ["motif_branch_count"] = stage.BranchCount,
                ["motif_walkable_ratio"] = stage.WalkableRatio,
                ["motif_isolated_floor"] = stage.IsolatedFloor,
                ["motif_floor_cells"] = stage.FloorCells,
                ["motif_witness_steps"] = stage.WitnessSteps,
                ["motif_static_steps"] = stage.StaticSteps,
                ["motif_gate_margin"] = stage.GateMargin,
                ["motif_shortcut"] = stage.Shortcut ? 1 : 0,
                ["v6_band_code"] = cert.Band switch
                {
                    "hard" => 1,
                    "expert" => 2,
                    "expert+" => 3,
                    _ => 0,
                },
            };
            return new GenerationResult
            {
                Success = true,
                Spec = spec,
                Solution = new LevelSolution
                {
                    Status = "SOLVABLE",
                    Steps = route.Length,
                    Route = route,
                    SolverVersion = 1,
                },
                Certificate = cert,
                Analysis = analysis,
                Motif = stage,
                Metrics = metrics,
                Reason = match.Reason + "（RingGate 锚点）",
                GenerationMode = "motif",
                TemplateId = "Motif2Ring",
                Attempts = ringAttempt + 1,
                TargetSteps = route.Length,
                TargetDelta = 0,
                TargetMiss = false,
                Score = new LevelScore
                {
                    Total = displayScore,
                    Difficulty = displayScore,
                    Quality = (int)Math.Round(cert.DV62),
                    ScoringVersion = 6,
                    Metrics = new Dictionary<string, double>(metrics),
                    TargetSteps = route.Length,
                    TargetMiss = false,
                },
            };
        }
        return null;
    }

    /// <summary>
    /// 把门调到“规范路线刚通过后 1 步关闭”：coverG * I = t_gate + 1。
    /// 这样 NodeExtractor 能提取 Traverse(timed)，且不依赖 bridge 泛化。
    /// </summary>
    private static bool TuneGateTiming(LevelSpec spec, string route)
    {
        if (spec.MechCenters.Count == 0 || string.IsNullOrEmpty(route))
        {
            return false;
        }
        Cell gate = spec.MechCenters[0];
        var state = new RuleState();
        state.Setup(spec);
        state.Start();
        int gateStep = -1;
        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = TopoTransforms.DirForChar(route[i]);
            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                return false;
            }
            if (state.Head.Equals(gate))
            {
                gateStep = i + 1;
                break;
            }
        }
        if (gateStep <= 0)
        {
            return false;
        }
        int need = gateStep + 1;
        for (int interval = 6; interval <= 12; interval++)
        {
            if (need % interval != 0)
            {
                continue;
            }
            int coverG = need / interval;
            if (coverG < 1 || coverG > 10)
            {
                continue;
            }
            spec.GrowthInterval = interval;
            for (int i = 0; i < spec.MechInitialLevels.Count; i++)
            {
                spec.MechInitialLevels[i] = -coverG;
            }
            return true;
        }
        return false;
    }

    /// <summary>未匹配时优先保留分析可用、节点更多、结构分更高的候选。</summary>
    private static bool Prefer(GenerationResult candidate, GenerationResult current)
    {
        int candidateNodes = candidate.Analysis?.NodeCount ?? 0;
        int currentNodes = current.Analysis?.NodeCount ?? 0;
        if (candidateNodes != currentNodes)
        {
            return candidateNodes > currentNodes;
        }
        return candidate.Certificate.DV62 > current.Certificate.DV62;
    }

    /// <summary>
    /// 布局 hash：只覆盖几何 / 实体 / 玩法参数，不含 Seed / 名称 / 档位 / 来源等元数据，
    /// 避免“同一张图换 seed”被误判为不同结构。
    /// </summary>
    internal static string HashStructure(LevelSpec spec)
    {
        if (spec == null)
        {
            return "";
        }
        var builder = new StringBuilder(256);
        builder.Append(spec.Width).Append('x').Append(spec.Height)
            .Append('@').Append(spec.Origin.X).Append(',').Append(spec.Origin.Y)
            .Append("|S=").Append(spec.Spawn.X).Append(',').Append(spec.Spawn.Y)
            .Append("|G=").Append(spec.Goal.X).Append(',').Append(spec.Goal.Y)
            .Append("|L0=").Append(spec.InitialMaxLen)
            .Append("|Gain=").Append(spec.FoodLenGain)
            .Append("|I=").Append(spec.GrowthInterval)
            .Append("|cap=").Append(spec.MechanismCap);
        AppendCells(builder, "|F=", spec.Floor);
        AppendCells(builder, "|O=", spec.Obstacles);
        AppendCells(builder, "|Food=", spec.Foods);
        AppendMechs(builder, spec);
        return HashText(builder.ToString());
    }

    private static void AppendCells(StringBuilder builder, string tag, List<Cell> cells)
    {
        var copy = new List<Cell>(cells ?? new List<Cell>());
        copy.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));
        builder.Append(tag);
        for (int i = 0; i < copy.Count; i++)
        {
            if (i > 0)
            {
                builder.Append(';');
            }
            builder.Append(copy[i].X).Append(',').Append(copy[i].Y);
        }
    }

    private static void AppendMechs(StringBuilder builder, LevelSpec spec)
    {
        var pairs = new List<(Cell Cell, int Level)>();
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            int level = i < spec.MechInitialLevels.Count ? spec.MechInitialLevels[i] : 0;
            pairs.Add((spec.MechCenters[i], level));
        }
        pairs.Sort((a, b) =>
        {
            int byY = a.Cell.Y.CompareTo(b.Cell.Y);
            if (byY != 0)
            {
                return byY;
            }
            int byX = a.Cell.X.CompareTo(b.Cell.X);
            return byX != 0 ? byX : a.Level.CompareTo(b.Level);
        });
        builder.Append("|M=");
        for (int i = 0; i < pairs.Count; i++)
        {
            if (i > 0)
            {
                builder.Append(';');
            }
            builder.Append(pairs[i].Cell.X).Append(',').Append(pairs[i].Cell.Y)
                .Append(':').Append(pairs[i].Level);
        }
    }

    internal static string HashText(string text)
    {
        byte[] bytes = SHA256.HashData(Encoding.UTF8.GetBytes(text ?? ""));
        var builder = new StringBuilder(16);
        for (int i = 0; i < 8; i++)
        {
            builder.Append(bytes[i].ToString("x2"));
        }
        return builder.ToString();
    }

    internal static RouteFirstGenerator.AttemptResult RunAttempt(
        GeneratorConfig cfg, int targetSteps, int cand, int attempt)
    {
        _ = targetSteps;
        long seed = cfg.Seed + (long)cand * 1_000_003L + attempt;
        GenerationResult result = Generate(seed, cfg.Difficulty);
        return result != null && result.Success
            ? new RouteFirstGenerator.AttemptResult(true, result, "", 1.0)
            : new RouteFirstGenerator.AttemptResult(false, null, "Motif 2.0 未找到可解舞台", 1.0);
    }
}
