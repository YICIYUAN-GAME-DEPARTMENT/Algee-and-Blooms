using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

public enum EvolutionBudgetMode
{
    Fast,      // Loading foreground: ~1.5–4s wall cap, 2 restarts, ~60 mutations each
    Deep,      // Plan B background prefetch: ~10–16s wall cap, 4 restarts (all 4 topologies), ~150 mutations each
    Bench,     // Offline / headless bench: deterministic iteration cap, generous wall cap
}

public sealed class FlowerEvolutionOptions
{
    public EvolutionBudgetMode Mode = EvolutionBudgetMode.Fast;
    public int Restarts = 0;            // 0 = use Mode default
    public int MutationsPerRestart = 0; // 0 = use Mode default
    public double MaxWallMs = 0;        // 0 = use Mode default
    public int ScreenSolveBudget = 80_000;
    public int CounterfactualBudget = 55_000;
    public int FinalSolveBudget = 800_000;
}

public sealed class FlowerEvolutionMetrics
{
    public string Topology = "";
    public int Steps;
    public int StaticDist;
    public int WalkableCells;
    public int Cuts;
    public int MaxCutLen;
    public int ShieldCellTurns;
    public int ShieldPulses;
    public int NearMissPulses;
    public bool ShieldNecessary;       // EnableShield=false -> UNSOLVABLE or steps >= full+2
    public bool ShieldHardRequired;    // EnableShield=false -> UNSOLVABLE
    public bool NoCutBlocked;          // MaxCutCells=0 -> UNSOLVABLE or steps >= full+2
    public bool ShortCutBlocked;       // MaxCutCells=1 -> UNSOLVABLE or steps >= full+2
    public int ActiveMechs;            // flowers that shield/bite/alter optimal route
    public int TightMechs;             // flowers where initial_level+1 flips to UNSOLVABLE
    public int DeadFoods;
    public int GreedyPassedCount;      // 0..4: how many naive human-proxy policies won
    public bool FirstFoodNonNearest;   // optimal route eats a strictly farther food from Spawn first
    public int MinInitialMechLevel;    // minimum initial_level across mechanisms (0 if none)
    public int UrgentMechs;            // count of mechanisms with initial_level >= -2
    public int InitialBodyBudget;      // InitialMaxLen + FoodLenGain (0 if unspecified)
    public double Fitness;
    public int Evaluations;
    public int AcceptedMutations;
    public long ElapsedMs;
    public string CoreHash = "";
}

public sealed class FlowerEvolutionResult
{
    public bool Success;
    public LevelSpec Spec;
    public string Route = "";
    public int Steps;
    public FlowerEvolutionMetrics Metrics = new();
    public string Reason = "";
}

/// <summary>
/// 身体 × 花丛交互进化收紧生成器：
/// 基于紧凑有机拓扑骨架，利用路线感知变异 + 层次化反事实评估（遮挡/截断/紧度）+ 简约剪枝，
/// 演化出强身体遮挡、强折返截断、紧开花节奏的高质量解谜关卡。
/// 纯数据计算，不访问节点 / 场景 / 信号；复用单个 RuleState 与 ExactBfsSolver 保证 RefCounted 安全。
/// </summary>
public static class FlowerEvolutionGenerator
{
    private const int MaxCoverCells = 56;
    private const int MinMechInitialLevel = -3;
    private const int MaxMechInitialLevel = 2;
    private const int MinWalkableCells = 28;

    private static readonly Cell[] Dirs4 =
    {
        new(-1, 0), new(1, 0), new(0, -1), new(0, 1),
    };

    private static readonly CompactTopologyKind[] AllTopologies =
    {
        CompactTopologyKind.RingIsland,
        CompactTopologyKind.TwinChamber,
        CompactTopologyKind.PocketCorridor,
        CompactTopologyKind.ClusterPillar,
    };

    private readonly struct TierProfile
    {
        public readonly string Name;
        public readonly int LooseMinSteps;
        public readonly int LooseMaxSteps;
        public readonly int IdealMinSteps;
        public readonly int IdealMaxSteps;
        public readonly int MinMechs;
        public readonly int MaxMechs;
        public readonly int MinFoods;
        public readonly int MaxFoods;
        public readonly int TargetCuts;
        public readonly int MaxInitialLen;

        public TierProfile(
            string name,
            int looseMinSteps, int looseMaxSteps,
            int idealMinSteps, int idealMaxSteps,
            int minMechs, int maxMechs,
            int minFoods, int maxFoods,
            int targetCuts,
            int maxInitialLen)
        {
            Name = name;
            LooseMinSteps = looseMinSteps;
            LooseMaxSteps = looseMaxSteps;
            IdealMinSteps = idealMinSteps;
            IdealMaxSteps = idealMaxSteps;
            MinMechs = minMechs;
            MaxMechs = maxMechs;
            MinFoods = minFoods;
            MaxFoods = maxFoods;
            TargetCuts = targetCuts;
            MaxInitialLen = maxInitialLen;
        }
    }

    private sealed class RouteTrace
    {
        public List<Cell> Heads = new();
        public List<int> TrailLens = new();
        public HashSet<Cell> Visited = new();
        public Dictionary<Cell, int> FirstStep = new();
        public HashSet<int> ActiveMechIndices = new();
        public List<Cell> UneatenFoods = new();
        public bool HasFirstFood;
        public Cell FirstFoodCell;
        public int FoodsEaten;
    }

    private sealed class EvalCandidate
    {
        public bool Solvable;
        public bool InBand;
        public bool CounterfactualsEvaluated;
        public LevelSpec Spec;
        public string Route = "";
        public FlowerEvolutionMetrics Metrics = new();
        public RouteTrace Trace = new();
    }

    private static TierProfile ProfileFor(string tier)
    {
        return (tier ?? "normal").ToLowerInvariant() switch
        {
            "easy" => new TierProfile(
                "easy", 8, 20, 10, 16, 1, 1, 1, 3, 1, 7),
            "hard" => new TierProfile(
                "hard", 16, 42, 20, 32, 1, 3, 2, 5, 2, 6),
            "expert" => new TierProfile(
                "expert", 22, 56, 26, 44, 2, 4, 2, 6, 3, 6),
            _ => new TierProfile(
                "normal", 12, 28, 14, 22, 1, 2, 1, 4, 1, 6),
        };
    }

    private static (int Restarts, int Mutations, double MaxWallMs) ResolveBudget(
        FlowerEvolutionOptions options, TierProfile profile)
    {
        (int defRestarts, int defMutations, double defWallMs) = options.Mode switch
        {
            EvolutionBudgetMode.Deep => (4, 150, 13_500.0),
            EvolutionBudgetMode.Bench => (4, 120, 30_000.0),
            _ => profile.Name == "expert"
                ? (3, 90, 3_500.0)
                : (2, 60, 3_000.0),
        };
        int restarts = options.Restarts > 0 ? options.Restarts : defRestarts;
        int mutations = options.MutationsPerRestart > 0 ? options.MutationsPerRestart : defMutations;
        double maxWallMs = options.MaxWallMs > 0 ? options.MaxWallMs : defWallMs;
        return (restarts, mutations, maxWallMs);
    }

    public static FlowerEvolutionResult Generate(
        long seed,
        string tier,
        FlowerEvolutionOptions options = null,
        Func<bool> cancelled = null)
    {
        var sw = Stopwatch.StartNew();
        options ??= new FlowerEvolutionOptions();
        TierProfile profile = ProfileFor(tier);
        (int restarts, int mutationsPerRestart, double maxWallMs) = ResolveBudget(options, profile);

        // 单次 Generate 只创建并复用 1 个 RuleState + 1 个 ExactBfsSolver，规避高频 new RefCounted 风险。
        var state = new RuleState();
        var solver = new ExactBfsSolver { RequiredFoodIndex = -1 };

        ulong baseSeed = MixSeed(seed, profile.Name);
        var masterRng = new DeterministicRng(baseSeed);

        CompactTopologyKind[] topoOrder = BuildTopologyOrder(profile.Name, masterRng);

        EvalCandidate globalBestInBand = null;
        EvalCandidate globalBestAny = null;
        int totalEvaluations = 0;
        int totalAccepted = 0;
        int completedRestarts = 0;

        bool IsCancelled() => cancelled != null && cancelled();
        bool WallExpired() => sw.Elapsed.TotalMilliseconds >= maxWallMs;

        for (int r = 0; r < restarts; r++)
        {
            if (IsCancelled() || (r > 0 && WallExpired()))
            {
                break;
            }

            CompactTopologyKind kind = topoOrder[r % topoOrder.Length];
            var restartRng = new DeterministicRng(
                baseSeed ^ ((ulong)(r + 1) * 0x9E3779B97F4A7C15UL) ^ 0xBF58476D1CE4E5B9UL);

            CompactSkeleton skeleton = CompactTopologyBuilder.Build(kind, profile.Name, restartRng);
            if (skeleton == null || skeleton.Floor.Count == 0)
            {
                continue;
            }

            string topologyTag = string.IsNullOrEmpty(skeleton.TopologyTag)
                ? kind.ToString().ToLowerInvariant()
                : skeleton.TopologyTag;

            LevelSpec startSpec = CompactTopologyBuilder.ToSpec(
                skeleton, seed, profile.Name, $"Evo_{profile.Name}_{topologyTag}_{r}");
            SanitizeSpec(startSpec, profile);

            EvalCandidate current = EnsureSolvableStart(
                startSpec, topologyTag, profile, options, state, solver,
                cancelled, ref totalEvaluations);
            if (current == null || !current.Solvable)
            {
                continue;
            }

            EvalCandidate restartBest = current;
            UpdateGlobalBest(current, ref globalBestInBand, ref globalBestAny);

            int stagnation = 0;
            for (int m = 0; m < mutationsPerRestart; m++)
            {
                if (IsCancelled() || WallExpired())
                {
                    break;
                }

                LevelSpec mutated = Mutate(current, profile, restartRng);
                if (mutated == null)
                {
                    continue;
                }

                bool allowCounterfactuals = !WallExpired() && !IsCancelled();
                EvalCandidate eval = EvaluateCandidate(
                    mutated, topologyTag, profile, options, state, solver,
                    allowCounterfactuals, cancelled, ref totalEvaluations);

                if (!eval.Solvable)
                {
                    stagnation++;
                    if (stagnation >= 18 && restartBest != null)
                    {
                        current = restartBest;
                        stagnation = 0;
                    }
                    continue;
                }

                double delta = eval.Metrics.Fitness - current.Metrics.Fitness;
                double progress = (double)m / Math.Max(1, mutationsPerRestart);
                double temp = 9.0 * (1.0 - progress) + 0.6;
                bool accept;
                if (delta > 0.001)
                {
                    accept = true;
                }
                else if (delta >= -0.001)
                {
                    accept = restartRng.NextDouble() < 0.35;
                }
                else
                {
                    accept = delta > -14.0 && restartRng.NextDouble() < Math.Exp(delta / temp);
                }

                if (accept)
                {
                    current = eval;
                    totalAccepted++;
                    if (delta > 0.001)
                    {
                        stagnation = 0;
                    }
                    else
                    {
                        stagnation++;
                    }
                }
                else
                {
                    stagnation++;
                }

                if (eval.Metrics.Fitness > restartBest.Metrics.Fitness)
                {
                    restartBest = eval;
                }
                UpdateGlobalBest(eval, ref globalBestInBand, ref globalBestAny);

                if (stagnation >= 18)
                {
                    current = restartBest;
                    stagnation = 0;
                }

                int minRestartsForJackpot = options.Mode == EvolutionBudgetMode.Deep ? 2 : 1;
                if (completedRestarts >= minRestartsForJackpot
                    && globalBestInBand != null
                    && IsJackpot(globalBestInBand, profile))
                {
                    break;
                }
            }

            completedRestarts++;
            int minCompletedForStop = options.Mode == EvolutionBudgetMode.Deep ? 2 : 1;
            if (completedRestarts >= minCompletedForStop
                && globalBestInBand != null
                && IsJackpot(globalBestInBand, profile))
            {
                break;
            }
        }

        EvalCandidate winner = globalBestInBand ?? globalBestAny;
        if (winner == null || !winner.Solvable || winner.Spec == null)
        {
            return new FlowerEvolutionResult
            {
                Success = false,
                Reason = IsCancelled() ? "进化生成已取消" : "未找到可解关卡",
                Metrics = new FlowerEvolutionMetrics
                {
                    Evaluations = totalEvaluations,
                    AcceptedMutations = totalAccepted,
                    ElapsedMs = sw.ElapsedMilliseconds,
                },
            };
        }

        // 后处理简约剪枝：移除无作用花丛与多余死食物（未取消且有余量时）
        if (!IsCancelled() && sw.Elapsed.TotalMilliseconds < maxWallMs + 1200.0)
        {
            winner = PruneWinner(
                winner, profile, options, state, solver, cancelled, ref totalEvaluations);
        }

        // 最终权威求解与路线重放验证
        FlowerEvolutionResult finalResult = FinalizeWinner(
            winner, seed, profile, options, state, solver, cancelled,
            totalEvaluations, totalAccepted, sw);
        return finalResult;
    }

    public static GenerationResult BuildGenerationResult(
        FlowerEvolutionResult evo, long seed, string tier)
    {
        TierProfile profile = ProfileFor(tier);
        if (evo == null || !evo.Success || evo.Spec == null || string.IsNullOrEmpty(evo.Route))
        {
            return new GenerationResult
            {
                Success = false,
                Reason = evo?.Reason ?? "进化生成失败",
                GenerationMode = "evolution",
                TemplateId = "evolution",
                RouteStatus = "unknown",
                ExistenceStatus = "unknown",
            };
        }

        LevelSpec spec = CloneSpec(evo.Spec);
        spec.SchemaVersion = 2;
        spec.Seed = seed;
        spec.Tier = profile.Name;
        spec.TargetSteps = evo.Steps;
        spec.GenerationSource = "evolution";
        spec.ParamSignature =
            $"{evo.Metrics.Topology}|L0={spec.InitialMaxLen}|G={spec.FoodLenGain}" +
            $"|I={spec.GrowthInterval}|cap={spec.MechanismCap}|K={spec.MechCenters.Count}";

        var tags = new List<string> { "body_flower" };
        if (!string.IsNullOrEmpty(evo.Metrics.Topology))
        {
            tags.Add(evo.Metrics.Topology);
        }
        if (evo.Metrics.ShieldHardRequired || evo.Metrics.ShieldNecessary)
        {
            tags.Add("shield_required");
        }
        if (evo.Metrics.NoCutBlocked)
        {
            tags.Add("forced_cut");
        }
        if (evo.Metrics.ShortCutBlocked || evo.Metrics.MaxCutLen >= 2)
        {
            tags.Add("big_cut");
        }
        if (evo.Metrics.TightMechs >= 1)
        {
            tags.Add("tight_timing");
        }
        if (evo.Metrics.GreedyPassedCount == 0)
        {
            tags.Add("anti_greedy");
        }
        if (evo.Metrics.FirstFoodNonNearest)
        {
            tags.Add("order_trap");
        }
        spec.Tags = tags;
        spec.TagEvidence = new Dictionary<string, string>
        {
            ["topology"] = evo.Metrics.Topology,
            ["shield"] = $"turns={evo.Metrics.ShieldCellTurns},pulses={evo.Metrics.ShieldPulses},hard={evo.Metrics.ShieldHardRequired}",
            ["cuts"] = $"count={evo.Metrics.Cuts},max={evo.Metrics.MaxCutLen},no_cut={evo.Metrics.NoCutBlocked},short={evo.Metrics.ShortCutBlocked}",
            ["mechs"] = $"active={evo.Metrics.ActiveMechs}/{spec.MechCenters.Count},tight={evo.Metrics.TightMechs},urgent={evo.Metrics.UrgentMechs}",
            ["greedy"] = $"passed={evo.Metrics.GreedyPassedCount}/4,non_near_food={evo.Metrics.FirstFoodNonNearest}",
            ["core_hash"] = evo.Metrics.CoreHash,
        };

        int difficultyScore = ComputeAbsoluteScore(evo.Metrics);
        int qualityScore = ComputeQualityScore(evo.Metrics);

        var metrics = new Dictionary<string, double>
        {
            ["evo_shield_turns"] = evo.Metrics.ShieldCellTurns,
            ["evo_shield_necessary"] = evo.Metrics.ShieldNecessary ? 1.0 : 0.0,
            ["evo_shield_hard"] = evo.Metrics.ShieldHardRequired ? 1.0 : 0.0,
            ["evo_no_cut_blocked"] = evo.Metrics.NoCutBlocked ? 1.0 : 0.0,
            ["evo_short_cut_blocked"] = evo.Metrics.ShortCutBlocked ? 1.0 : 0.0,
            ["evo_active_mechs"] = evo.Metrics.ActiveMechs,
            ["evo_tight_mechs"] = evo.Metrics.TightMechs,
            ["evo_cuts"] = evo.Metrics.Cuts,
            ["evo_max_cut"] = evo.Metrics.MaxCutLen,
            ["evo_dead_foods"] = evo.Metrics.DeadFoods,
            ["evo_greedy_passed"] = evo.Metrics.GreedyPassedCount,
            ["evo_first_food_non_nearest"] = evo.Metrics.FirstFoodNonNearest ? 1.0 : 0.0,
            ["evo_fitness"] = Math.Round(evo.Metrics.Fitness, 2),
            ["evo_evals"] = evo.Metrics.Evaluations,
        };

        var score = new LevelScore
        {
            Total = difficultyScore,
            Difficulty = difficultyScore,
            Quality = qualityScore,
            ScoringVersion = 5,
            Metrics = new Dictionary<string, double>(metrics),
            Tags = new List<string>(tags),
            TagEvidence = new Dictionary<string, string>(spec.TagEvidence),
            TargetSteps = evo.Steps,
            TargetMiss = false,
        };

        return new GenerationResult
        {
            Success = true,
            Spec = spec,
            Solution = new LevelSolution
            {
                Status = "SOLVABLE",
                Steps = evo.Steps,
                Route = evo.Route,
                SolverVersion = 1,
            },
            Score = score,
            Metrics = metrics,
            Reason = evo.Reason,
            GenerationMode = "evolution",
            TemplateId = string.IsNullOrEmpty(evo.Metrics.Topology) ? "evolution" : evo.Metrics.Topology,
            Attempts = evo.Metrics.Evaluations,
            TargetSteps = evo.Steps,
            TargetDelta = 0,
            TargetMiss = false,
            ExistenceStatus = "solvable",
            RouteStatus = "found",
            ExistenceSteps = evo.Steps,
            Tmax = evo.Steps,
        };
    }

    internal static RouteFirstGenerator.AttemptResult RunAttempt(
        GeneratorConfig cfg, int targetSteps, int cand, int attempt)
    {
        _ = targetSteps;
        GenerationTrace.Report("进化优化关卡");

        long effectiveSeed = cand == 0 && attempt == 0
            ? cfg.Seed
            : cfg.Seed ^ unchecked((long)((ulong)cand * 0x517CC1B727220A95UL
                + (ulong)attempt * 0x9E3779B97F4A7C15UL + 1UL));

        var opts = new FlowerEvolutionOptions
        {
            Mode = EvolutionBudgetMode.Fast,
        };

        FlowerEvolutionResult evo = Generate(
            effectiveSeed, cfg.Difficulty, opts, () => GenerationTrace.Cancelled);
        if (!evo.Success || evo.Spec == null)
        {
            return new RouteFirstGenerator.AttemptResult(
                false, null, string.IsNullOrEmpty(evo.Reason) ? "进化生成失败" : evo.Reason, 1.0);
        }

        GenerationResult gen = BuildGenerationResult(evo, cfg.Seed, cfg.Difficulty);
        if (!gen.Success || gen.Spec == null)
        {
            return new RouteFirstGenerator.AttemptResult(false, null, gen.Reason, 1.0);
        }

        gen.Spec.LevelId = cfg.LevelIndex;
        double areaFactor = GenerationBudget.AreaFactor(gen.Spec.Width, gen.Spec.Height);
        return new RouteFirstGenerator.AttemptResult(true, gen, "", areaFactor);
    }

    // ── 初始骨架可解保障 ───────────────────────────────────────────────

    private static EvalCandidate EnsureSolvableStart(
        LevelSpec startSpec,
        string topologyTag,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        LevelSpec working = CloneSpec(startSpec);
        for (int relax = 0; relax < 6; relax++)
        {
            if (cancelled != null && cancelled())
            {
                return null;
            }
            SanitizeSpec(working, profile);
            EvalCandidate eval = EvaluateCandidate(
                working, topologyTag, profile, options, state, solver,
                runCounterfactuals: relax == 0, cancelled, ref evalCounter);
            if (eval.Solvable)
            {
                return eval;
            }

            if (relax == 0)
            {
                // 先放宽花丛初始阶段到下限 -3，不急于放大初始身长
                for (int i = 0; i < working.MechInitialLevels.Count; i++)
                {
                    working.MechInitialLevels[i] = Math.Max(
                        MinMechInitialLevel, working.MechInitialLevels[i] - 1);
                }
                working.InitialMaxLen = Math.Min(profile.MaxInitialLen, working.InitialMaxLen + 1);
            }
            else if (relax == 1)
            {
                for (int i = 0; i < working.MechInitialLevels.Count; i++)
                {
                    working.MechInitialLevels[i] = MinMechInitialLevel;
                }
                working.FoodLenGain = Math.Min(5, working.FoodLenGain + 1);
                working.InitialMaxLen = Math.Min(profile.MaxInitialLen, working.InitialMaxLen + 1);
            }
            else if (relax == 2 && working.MechCenters.Count > 1)
            {
                int last = working.MechCenters.Count - 1;
                working.MechCenters.RemoveAt(last);
                working.MechInitialLevels.RemoveAt(last);
            }
            else if (relax == 3)
            {
                working.InitialMaxLen = Math.Min(profile.MaxInitialLen + 2, working.InitialMaxLen + 2);
                working.FoodLenGain = Math.Min(5, working.FoodLenGain + 1);
            }
            else
            {
                working.MechCenters.Clear();
                working.MechInitialLevels.Clear();
                int sDist = ComputeStaticDist(working);
                working.InitialMaxLen = Math.Max(working.InitialMaxLen, Math.Max(6, sDist + 2));
            }
        }
        return null;
    }

    // ── 层次化评估（快筛 → 重放指标 → 轻量反事实 → 适应度）────────────

    private static EvalCandidate EvaluateCandidate(
        LevelSpec spec,
        string topologyTag,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        bool runCounterfactuals,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        var result = new EvalCandidate
        {
            Spec = spec,
            Metrics = new FlowerEvolutionMetrics { Topology = topologyTag },
        };

        if (!IsSpecValid(spec))
        {
            return result;
        }

        evalCounter++;
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        var fullOpts = new SearchOptions
        {
            EnableShield = true,
            MaxCutCells = -1,
            IgnoreTrace = true,
            Cancelled = cancelled,
        };
        SearchReport full = solver.SolveAStarReport(state, options.ScreenSolveBudget, fullOpts);
        if (full.Status != "SOLVABLE" || string.IsNullOrEmpty(full.Route))
        {
            return result;
        }
        if (full.Steps < 4 || full.Steps > profile.LooseMaxSteps + 8)
        {
            return result;
        }

        // 第 2 步：快速重放收集轨迹、遮挡、险过、截断与食物指标
        RouteTrace trace = AnalyzeReplay(spec, full.Route, state, result.Metrics);
        if (trace == null)
        {
            return result;
        }

        result.Solvable = true;
        result.Route = full.Route;
        result.Trace = trace;
        result.InBand = full.Steps >= profile.LooseMinSteps && full.Steps <= profile.LooseMaxSteps;
        result.Metrics.Steps = full.Steps;
        result.Metrics.StaticDist = ComputeStaticDist(spec);
        result.Metrics.WalkableCells = CountWalkable(spec);
        PopulateBehaviorMetrics(spec, trace, full.Steps, state, result.Metrics);

        // 第 3 步：轻量反事实（仅在步数接近或位于目标区间内执行，避免早期短步浪费预算）
        int cfStepMargin = profile.Name == "expert" ? 5 : 3;
        bool eligibleForCf = runCounterfactuals
            && (cancelled == null || !cancelled())
            && full.Steps >= Math.Max(5, profile.LooseMinSteps - cfStepMargin)
            && full.Steps <= profile.LooseMaxSteps + 4;

        if (eligibleForCf)
        {
            RunCounterfactuals(
                spec, full.Route, full.Steps, profile, options, state, solver,
                result.Metrics, trace, cancelled);
            result.CounterfactualsEvaluated = true;
        }
        else
        {
            result.Metrics.ActiveMechs = trace.ActiveMechIndices.Count;
        }

        result.Metrics.Fitness = ComputeFitness(spec, result.Metrics, trace.FoodsEaten, profile);
        return result;
    }

    private static RouteTrace AnalyzeReplay(
        LevelSpec spec, string route, RuleState state, FlowerEvolutionMetrics metrics)
    {
        var trace = new RouteTrace();
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        int mechCount = spec.MechCenters.Count;
        int interval = Math.Max(1, spec.GrowthInterval);
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);

        trace.Heads.Add(spec.Spawn);
        trace.TrailLens.Add(1);
        trace.Visited.Add(spec.Spawn);
        trace.FirstStep[spec.Spawn] = 0;

        // 记录每个格子最后一次出现在身体上的步序，用于判定"险过开花"（刚离开或紧邻即闭合）
        var lastOccupiedStep = new Dictionary<Cell, int> { [spec.Spawn] = 0 };
        var shieldedMech = new bool[mechCount];
        var nearMissMech = new bool[mechCount];

        int cuts = 0;
        int maxCutLen = 0;
        int shieldCellTurns = 0;
        int shieldPulses = 0;
        int nearMissPulses = 0;

        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                return null;
            }
            int prevLen = state.Trail.Count;
            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                return null;
            }
            if (outcome.DeadlockMsg.Length > 0 && !outcome.Won)
            {
                return null;
            }

            int step = i + 1;
            if (outcome.AteFood && !trace.HasFirstFood)
            {
                trace.HasFirstFood = true;
                trace.FirstFoodCell = outcome.FoodCell;
            }
            if (outcome.Truncated)
            {
                int cutLen = prevLen - state.Trail.Count;
                if (cutLen > 0)
                {
                    cuts++;
                    if (cutLen > maxCutLen)
                    {
                        maxCutLen = cutLen;
                    }
                }
            }

            Cell head = state.Head;
            trace.Heads.Add(head);
            trace.TrailLens.Add(state.Trail.Count);
            trace.Visited.Add(head);
            if (!trace.FirstStep.ContainsKey(head))
            {
                trace.FirstStep[head] = step;
            }
            IReadOnlyList<Cell> trail = state.Trail;
            for (int t = 0; t < trail.Count; t++)
            {
                lastOccupiedStep[trail[t]] = step;
            }

            if (outcome.Grew)
            {
                int g = state.GrowthCount;
                IReadOnlyCollection<Cell> shielded = state.ShieldedCells;
                if (shielded.Count > 0)
                {
                    shieldCellTurns += shielded.Count;
                    shieldPulses++;
                    foreach (Cell sc in shielded)
                    {
                        MarkCoveringMechs(spec, sc, g, cap, shieldedMech);
                    }
                }

                if (outcome.AddedMechCells != null && outcome.AddedMechCells.Count > 0)
                {
                    bool pulseNearMiss = false;
                    foreach (Cell ac in outcome.AddedMechCells)
                    {
                        bool justLeft = lastOccupiedStep.TryGetValue(ac, out int lastSt)
                            && step - lastSt <= interval;
                        bool adjHead = Math.Abs(ac.X - head.X) + Math.Abs(ac.Y - head.Y) == 1;
                        if (justLeft || adjHead)
                        {
                            pulseNearMiss = true;
                            if (justLeft)
                            {
                                MarkCoveringMechs(spec, ac, g, cap, nearMissMech);
                            }
                        }
                    }
                    if (pulseNearMiss)
                    {
                        nearMissPulses++;
                    }
                }
            }
        }

        if (!state.Head.Equals(spec.Goal))
        {
            return null;
        }

        trace.FoodsEaten = state.GetFoodEaten();
        foreach (Cell f in state.RemainingFoods)
        {
            trace.UneatenFoods.Add(f);
        }

        for (int m = 0; m < mechCount; m++)
        {
            if (shieldedMech[m] || nearMissMech[m])
            {
                trace.ActiveMechIndices.Add(m);
            }
        }

        metrics.Cuts = cuts;
        metrics.MaxCutLen = maxCutLen;
        metrics.ShieldCellTurns = shieldCellTurns;
        metrics.ShieldPulses = shieldPulses;
        metrics.NearMissPulses = nearMissPulses;
        metrics.DeadFoods = Math.Max(0, spec.Foods.Count - trace.FoodsEaten);
        return trace;
    }

    private static void MarkCoveringMechs(
        LevelSpec spec, Cell cell, int g, int cap, bool[] flags)
    {
        for (int m = 0; m < spec.MechCenters.Count; m++)
        {
            if (flags[m])
            {
                continue;
            }
            int lv = MechanicShapes.CoverLevel(cell - spec.MechCenters[m]);
            if (lv > cap)
            {
                continue;
            }
            int initLv = m < spec.MechInitialLevels.Count ? spec.MechInitialLevels[m] : 0;
            int coverStep = Math.Max(0, lv - initLv);
            if (coverStep <= g)
            {
                flags[m] = true;
            }
        }
    }

    private static void RunCounterfactuals(
        LevelSpec spec,
        string fullRoute,
        int fullSteps,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        FlowerEvolutionMetrics metrics,
        RouteTrace trace,
        Func<bool> cancelled)
    {
        int cfBudget = options.CounterfactualBudget;

        // CF1: 关遮挡（仅当正例路线确实触发过遮挡时才需要求，否则原路线必然照常通过）
        if (metrics.ShieldCellTurns > 0 && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            var cfOpts = new SearchOptions
            {
                EnableShield = false,
                MaxCutCells = -1,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            SearchReport noShield = solver.SolveAStarReport(state, cfBudget, cfOpts);
            if (noShield.Status == "UNSOLVABLE")
            {
                metrics.ShieldHardRequired = true;
                metrics.ShieldNecessary = true;
            }
            else if (noShield.Status == "SOLVABLE")
            {
                metrics.ShieldNecessary = noShield.Steps >= fullSteps + 2;
            }
            else if (noShield.LowerBound >= fullSteps + 2)
            {
                metrics.ShieldNecessary = true;
            }
        }

        // CF2: 禁截断（仅当正例路线用过截断）
        if (metrics.Cuts > 0 && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            var cfOpts = new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = 0,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            SearchReport noCut = solver.SolveAStarReport(state, cfBudget, cfOpts);
            metrics.NoCutBlocked = noCut.Status == "UNSOLVABLE"
                || (noCut.Status == "SOLVABLE" && noCut.Steps >= fullSteps + 2)
                || (noCut.Status == "UNKNOWN" && noCut.LowerBound >= fullSteps + 2);
        }

        // CF3: 禁大截断（hard/expert 且正例用过 >=2 格截断）
        if (metrics.MaxCutLen >= 2
            && (profile.Name is "hard" or "expert")
            && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            var cfOpts = new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = 1,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            SearchReport shortCut = solver.SolveAStarReport(state, cfBudget, cfOpts);
            metrics.ShortCutBlocked = shortCut.Status == "UNSOLVABLE"
                || (shortCut.Status == "SOLVABLE" && shortCut.Steps >= fullSteps + 2)
                || (shortCut.Status == "UNKNOWN" && shortCut.LowerBound >= fullSteps + 2);
        }

        // CF4: 逐机关检查紧度（initial_level + 1 -> UNSOLVABLE）与活性（移除后最短路变短）
        int tightMechs = 0;
        int mechCount = spec.MechCenters.Count;
        if (mechCount > 0 && mechCount <= 4)
        {
            int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
            int mechCfBudget = Math.Max(15_000, cfBudget * 2 / 3);

            for (int m = 0; m < mechCount; m++)
            {
                if (cancelled != null && cancelled())
                {
                    break;
                }

                // 紧度检查：先用复用 RuleState O(steps) 快筛原路线是否仍通关
                int initLv = m < spec.MechInitialLevels.Count ? spec.MechInitialLevels[m] : 0;
                if (initLv < cap)
                {
                    LevelSpec tighter = CloneSpec(spec);
                    tighter.MechInitialLevels[m] = initLv + 1;
                    if (!FastReplayPasses(state, tighter, fullRoute))
                    {
                        state.EnableShield = true;
                        state.Setup(tighter);
                        state.Start();
                        var tightOpts = new SearchOptions
                        {
                            EnableShield = true,
                            MaxCutCells = -1,
                            IgnoreTrace = true,
                            Cancelled = cancelled,
                        };
                        SearchReport tightRep = solver.SolveAStarReport(state, mechCfBudget, tightOpts);
                        if (tightRep.Status == "UNSOLVABLE")
                        {
                            tightMechs++;
                            trace.ActiveMechIndices.Add(m);
                        }
                    }
                }

                // 活性检查：若尚未因遮挡/险过/紧度判活，则移除该机关看是否能找到更短解
                if (!trace.ActiveMechIndices.Contains(m) && (cancelled == null || !cancelled()))
                {
                    LevelSpec without = CloneSpec(spec);
                    without.MechCenters.RemoveAt(m);
                    if (m < without.MechInitialLevels.Count)
                    {
                        without.MechInitialLevels.RemoveAt(m);
                    }
                    state.EnableShield = true;
                    state.Setup(without);
                    state.Start();
                    var remOpts = new SearchOptions
                    {
                        EnableShield = true,
                        MaxCutCells = -1,
                        IncumbentRoute = fullRoute,
                        IgnoreTrace = true,
                        Cancelled = cancelled,
                    };
                    SearchReport remRep = solver.SolveAStarReport(state, mechCfBudget, remOpts);
                    if (remRep.Status == "SOLVABLE" && remRep.Steps < fullSteps)
                    {
                        trace.ActiveMechIndices.Add(m);
                    }
                }
            }
        }

        metrics.TightMechs = tightMechs;
        metrics.ActiveMechs = trace.ActiveMechIndices.Count;
    }

    private static double ComputeFitness(
        LevelSpec spec, FlowerEvolutionMetrics m, int foodsEaten, TierProfile p)
    {
        double score = 0.0;

        // 1. 步数区间与理想带梯度
        if (m.Steps < p.LooseMinSteps)
        {
            score -= 12.0 * (p.LooseMinSteps - m.Steps);
        }
        else if (m.Steps > p.LooseMaxSteps)
        {
            score -= 10.0 * (m.Steps - p.LooseMaxSteps);
        }
        else
        {
            score += 32.0;
            int distIdeal = 0;
            if (m.Steps < p.IdealMinSteps)
            {
                distIdeal = p.IdealMinSteps - m.Steps;
            }
            else if (m.Steps > p.IdealMaxSteps)
            {
                distIdeal = m.Steps - p.IdealMaxSteps;
            }
            double idealSlope = p.Name == "expert" && m.Steps < p.IdealMinSteps ? 3.2 : 2.2;
            score += Math.Max(0.0, 20.0 - idealSlope * distIdeal);
            if (p.Name == "expert" && distIdeal == 0)
            {
                score += Math.Min(m.Steps - p.IdealMinSteps, 10) * 0.6;
            }
        }

        // 2. 反奖励黑客：4 类直觉贪心代理全部失败才是真正有思考量的关卡
        bool antiGreedy = m.GreedyPassedCount == 0;
        if (antiGreedy)
        {
            score += p.Name switch
            {
                "easy" => 25.0,
                "normal" => 90.0,
                _ => 170.0,
            };
        }
        else if (m.GreedyPassedCount == 1)
        {
            score += p.Name switch
            {
                "easy" => 0.0,
                "normal" => -20.0,
                _ => -70.0,
            };
        }
        else
        {
            score += p.Name switch
            {
                "easy" => -20.0,
                "normal" => -100.0,
                _ => -180.0,
            };
        }

        // 3. 身体遮挡（上限 10 格回合，防走廊被动刷盾；贪心可过时遮挡奖励减半）
        double shieldScale = antiGreedy ? 1.0 : 0.5;
        score += Math.Min(m.ShieldCellTurns, 10) * 3.4 * shieldScale;
        score += Math.Min(m.ShieldPulses, 4) * 4.5 * shieldScale;
        if (m.ShieldNecessary)
        {
            score += (p.Name switch
            {
                "easy" => 18.0,
                "normal" => 36.0,
                "hard" => 56.0,
                _ => 68.0,
            }) * shieldScale;
        }
        if (m.ShieldHardRequired)
        {
            score += (p.Name switch
            {
                "easy" => 14.0,
                "normal" => 32.0,
                "hard" => 64.0,
                _ => 78.0,
            }) * shieldScale;
        }

        // 4. 折返、大截断与非最近花瓣顺序陷阱
        score += Math.Min(m.Cuts, p.TargetCuts + 2) * 4.0;
        if (m.MaxCutLen >= 3)
        {
            double bigCut = 40.0 + 12.0 * Math.Min(m.MaxCutLen - 2, 9);
            score += p.Name is "hard" or "expert" ? bigCut : bigCut * 0.5;
        }
        else if (m.MaxCutLen == 2)
        {
            score += p.Name is "hard" or "expert" ? 12.0 : 6.0;
        }

        if (m.NoCutBlocked)
        {
            double noCutBonus = p.Name switch
            {
                "easy" => 8.0,
                "normal" => 22.0,
                "hard" => 34.0,
                _ => 42.0,
            };
            // 仅 1 格小回退且贪心直接通关时不给高额免费分
            if (m.MaxCutLen <= 1 && !antiGreedy)
            {
                noCutBonus *= 0.35;
            }
            score += noCutBonus;
        }
        if (m.ShortCutBlocked)
        {
            score += p.Name switch
            {
                "hard" or "expert" => 130.0,
                "normal" => 40.0,
                _ => 15.0,
            };
        }
        if (m.FirstFoodNonNearest)
        {
            score += p.Name == "easy" ? 20.0 : 65.0;
        }

        // 5. 花丛活性、紧度、紧迫初始阶段与身长预算纪律
        score += Math.Min(m.ActiveMechs, p.MaxMechs) * 14.0;
        int inactiveMechs = Math.Max(0, spec.MechCenters.Count - m.ActiveMechs);
        score -= inactiveMechs * 12.0;
        score += Math.Min(m.TightMechs, 3) * (p.Name is "hard" or "expert" ? 22.0 : 14.0);
        score += Math.Min(m.NearMissPulses, 4) * 4.5;
        if (spec.MechCenters.Count > 0)
        {
            if (m.UrgentMechs >= 1)
            {
                score += Math.Min(m.UrgentMechs, 2) * 16.0;
            }
            else
            {
                score -= 18.0;
            }
        }
        if (p.Name is "hard" or "expert" && spec.InitialMaxLen + spec.FoodLenGain <= 10)
        {
            score += 22.0;
        }
        if (spec.InitialMaxLen > p.MaxInitialLen)
        {
            score -= 25.0 * (spec.InitialMaxLen - p.MaxInitialLen);
        }
        if (spec.FoodLenGain > 5)
        {
            score -= 15.0 * (spec.FoodLenGain - 5);
        }

        // 6. 绕行深度与食物洁净度
        int detour = Math.Max(0, m.Steps - m.StaticDist);
        score += Math.Min(detour, 18) * 1.5;
        if (detour <= 1 && p.Name != "easy")
        {
            score -= 16.0;
        }
        score += Math.Min(foodsEaten, 4) * 3.5;
        if (m.DeadFoods == 0)
        {
            score += 6.0;
        }
        else if (m.DeadFoods >= 2)
        {
            score -= (m.DeadFoods - 1) * 11.0;
        }

        // 7. 身体 × 花丛组合协同加分（仅在反贪心成立时全额生效）
        if (antiGreedy && m.ShieldHardRequired && m.NoCutBlocked)
        {
            score += p.Name is "hard" or "expert" ? 36.0 : 22.0;
        }
        if (antiGreedy && m.ShieldNecessary && m.TightMechs >= 1)
        {
            score += 18.0;
        }
        if (antiGreedy && m.ShortCutBlocked && m.ShieldHardRequired)
        {
            score += 32.0;
        }
        if (antiGreedy && m.ShieldHardRequired && m.MaxCutLen >= 3)
        {
            score += p.Name is "hard" or "expert" ? 28.0 : 14.0;
        }

        return score;
    }

    private static bool IsJackpot(EvalCandidate cand, TierProfile p)
    {
        FlowerEvolutionMetrics m = cand.Metrics;
        if (m.Steps < p.IdealMinSteps || m.Steps > p.IdealMaxSteps)
        {
            return false;
        }
        if (m.DeadFoods > 1)
        {
            return false;
        }
        return p.Name switch
        {
            "easy" => m.ActiveMechs >= 1
                && (m.ShieldNecessary || m.TightMechs >= 1 || m.NoCutBlocked),
            "normal" => m.GreedyPassedCount == 0 && m.ActiveMechs >= 1
                && cand.Spec.InitialMaxLen <= p.MaxInitialLen
                && (m.ShieldHardRequired || (m.ShieldNecessary && m.NoCutBlocked) || m.FirstFoodNonNearest),
            "hard" => m.GreedyPassedCount == 0 && m.ShieldHardRequired && m.NoCutBlocked
                && cand.Spec.InitialMaxLen <= p.MaxInitialLen
                && m.TightMechs >= 1 && m.ActiveMechs >= 2 && m.UrgentMechs >= 1,
            _ => m.GreedyPassedCount == 0 && m.ShieldHardRequired && m.NoCutBlocked
                && cand.Spec.InitialMaxLen <= p.MaxInitialLen
                && (m.ShortCutBlocked || m.MaxCutLen >= 3 || m.FirstFoodNonNearest)
                && m.TightMechs >= 2 && m.ActiveMechs >= 2 && m.UrgentMechs >= 1
                && ComputeAbsoluteScore(m) >= 66,
        };
    }

    // ── 7 类身体-花丛定向变异算子 ──────────────────────────────────────

    private static LevelSpec Mutate(
        EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        for (int tries = 0; tries < 4; tries++)
        {
            LevelSpec child = CloneSpec(parent.Spec);
            int roll = rng.NextInt(100);
            bool changed;

            if (roll < 24)
            {
                changed = MutateFlowerNudgeAndPhaseAlign(child, parent, profile, rng);
            }
            else if (roll < 39)
            {
                changed = MutateFlowerTimingTighten(child, parent, rng);
            }
            else if (roll < 50)
            {
                changed = MutateAddOrReplaceFlower(child, parent, profile, rng);
            }
            else if (roll < 62)
            {
                changed = MutateBodyLengthSqueeze(child, parent, profile, rng);
            }
            else if (roll < 80)
            {
                changed = MutateFood(child, parent, profile, rng);
            }
            else if (roll < 95)
            {
                changed = MutateObstacleSculpt(child, parent, rng);
            }
            else
            {
                changed = MutateEndpointShift(child, rng);
            }

            if (changed && IsSpecValid(child))
            {
                return child;
            }
        }
        return null;
    }

    /// <summary>1. 花丛微移 + 相位对齐（~25%）：把花移向最优路线中段并把开花相位锁在身体停留瞬间。</summary>
    private static bool MutateFlowerNudgeAndPhaseAlign(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        if (spec.MechCenters.Count == 0)
        {
            return MutateAddOrReplaceFlower(spec, parent, profile, rng);
        }

        // 优先挑不活跃的花丛，否则随机选
        int mechIdx = PickMechPreferInactive(spec, parent.Trace, rng);
        bool avoidCorridorStack = parent.Metrics.GreedyPassedCount > 0;
        HashSet<Cell> staticPath = avoidCorridorStack ? ComputeStaticShortestPath(spec) : null;
        int corridorMechs = avoidCorridorStack
            ? CountMechsNearPath(spec, staticPath, excludeMechIdx: mechIdx)
            : 0;
        (Cell targetCell, int arriveStep) = PickMidRouteTarget(
            parent.Trace, spec, rng, avoidCorridorStack && corridorMechs >= 2 ? staticPath : null);

        var floorSet = new HashSet<Cell>(spec.Floor);
        var forbidden = BuildMechForbiddenSet(spec, excludeMechIdx: mechIdx);

        Cell oldCenter = spec.MechCenters[mechIdx];
        Cell newCenter = oldCenter;
        int mode = rng.NextInt(100);

        if (mode < 50)
        {
            // 朝路线目标格推进 1–2 格
            int bestDist = int.MaxValue;
            var candidates = new List<Cell>();
            for (int dy = -2; dy <= 2; dy++)
            {
                for (int dx = -2; dx <= 2; dx++)
                {
                    int stepDist = Math.Abs(dx) + Math.Abs(dy);
                    if (stepDist < 1 || stepDist > 2)
                    {
                        continue;
                    }
                    Cell c = new(oldCenter.X + dx, oldCenter.Y + dy);
                    if (!floorSet.Contains(c) || forbidden.Contains(c))
                    {
                        continue;
                    }
                    if (avoidCorridorStack && corridorMechs >= 2 && IsNearSet(c, staticPath, 1))
                    {
                        continue;
                    }
                    int d = Math.Abs(c.X - targetCell.X) + Math.Abs(c.Y - targetCell.Y);
                    if (d < bestDist)
                    {
                        bestDist = d;
                        candidates.Clear();
                        candidates.Add(c);
                    }
                    else if (d == bestDist)
                    {
                        candidates.Add(c);
                    }
                }
            }
            if (candidates.Count > 0)
            {
                newCenter = candidates[rng.NextInt(candidates.Count)];
            }
        }
        else if (mode < 82)
        {
            // 直接贴到路线目标格（距离 0 或 1），立造遮挡或抢门窗
            var near = CollectValidMechNeighbors(targetCell, 0, 2, floorSet, forbidden);
            if (avoidCorridorStack && corridorMechs >= 2)
            {
                var offPath = FilterNotNearSet(near, staticPath, 1);
                if (offPath.Count > 0)
                {
                    near = offPath;
                }
            }
            if (near.Count > 0)
            {
                newCenter = near[rng.NextInt(near.Count)];
            }
        }
        else
        {
            // 随机 1 格微移
            var near = CollectValidMechNeighbors(oldCenter, 1, 1, floorSet, forbidden);
            if (near.Count > 0)
            {
                newCenter = near[rng.NextInt(near.Count)];
            }
        }

        int interval = Math.Max(1, spec.GrowthInterval);
        int arrivePulse = Math.Max(1, (Math.Max(1, arriveStep) - 1) / interval + 1);
        int coverLv = MechanicShapes.CoverLevel(targetCell - newCenter);
        int phaseJitter = rng.NextInt(10) switch
        {
            < 6 => 0,
            < 8 => -1,
            _ => 1,
        };
        int alignedLevel = Math.Clamp(
            coverLv - arrivePulse + phaseJitter,
            MinMechInitialLevel,
            Math.Min(1, spec.MechanismCap));

        Cell savedCenter = spec.MechCenters[mechIdx];
        int savedLevel = spec.MechInitialLevels[mechIdx];
        spec.MechCenters[mechIdx] = newCenter;
        spec.MechInitialLevels[mechIdx] = alignedLevel;

        if (CountCoverCells(spec) > MaxCoverCells)
        {
            spec.MechCenters[mechIdx] = savedCenter;
            spec.MechInitialLevels[mechIdx] = savedLevel;
            return false;
        }
        return !newCenter.Equals(savedCenter) || alignedLevel != savedLevel;
    }

    /// <summary>2. 花丛节奏收紧（~18%）：调 initial_level ±1 或 GrowthInterval ±1。</summary>
    private static bool MutateFlowerTimingTighten(
        LevelSpec spec, EvalCandidate parent, DeterministicRng rng)
    {
        if (spec.MechCenters.Count == 0 || rng.NextInt(100) < 25)
        {
            int delta = rng.NextInt(100) < 60 ? -1 : 1;
            int nextInterval = Math.Clamp(spec.GrowthInterval + delta, 4, 7);
            if (nextInterval == spec.GrowthInterval)
            {
                nextInterval = Math.Clamp(spec.GrowthInterval - delta, 4, 7);
            }
            if (nextInterval == spec.GrowthInterval)
            {
                return false;
            }
            spec.GrowthInterval = nextInterval;
            return true;
        }

        int idx = rng.NextInt(spec.MechCenters.Count);
        if (parent.Trace.ActiveMechIndices.Count > 0 && rng.NextInt(100) < 65)
        {
            // 优先收紧已经参与交互的花丛，逼出紧度
            int pick = rng.NextInt(parent.Trace.ActiveMechIndices.Count);
            int k = 0;
            foreach (int a in parent.Trace.ActiveMechIndices)
            {
                if (k++ == pick && a < spec.MechCenters.Count)
                {
                    idx = a;
                    break;
                }
            }
        }

        int stepDelta = rng.NextInt(100) < 68 ? 1 : -1;
        int capLimit = Math.Min(MaxMechInitialLevel, spec.MechanismCap);
        int cur = spec.MechInitialLevels[idx];
        int next = Math.Clamp(cur + stepDelta, MinMechInitialLevel, capLimit);
        if (next == cur)
        {
            next = Math.Clamp(cur - stepDelta, MinMechInitialLevel, capLimit);
        }
        if (next == cur)
        {
            return false;
        }
        spec.MechInitialLevels[idx] = next;
        return true;
    }

    /// <summary>3. 新增或重定位花丛（~11%）：沿路线中段放花，或重定位不活跃花丛。</summary>
    private static bool MutateAddOrReplaceFlower(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        var floorSet = new HashSet<Cell>(spec.Floor);
        bool avoidCorridorStack = parent.Metrics.GreedyPassedCount > 0;
        HashSet<Cell> staticPath = avoidCorridorStack ? ComputeStaticShortestPath(spec) : null;
        int corridorMechs = avoidCorridorStack ? CountMechsNearPath(spec, staticPath, excludeMechIdx: -1) : 0;

        (Cell targetCell, int arriveStep) = PickMidRouteTarget(
            parent.Trace, spec, rng, avoidCorridorStack && corridorMechs >= 2 ? staticPath : null);
        int interval = Math.Max(1, spec.GrowthInterval);
        int arrivePulse = Math.Max(1, (Math.Max(1, arriveStep) - 1) / interval + 1);

        bool canAdd = spec.MechCenters.Count < profile.MaxMechs;
        bool hasInactive = spec.MechCenters.Count > parent.Trace.ActiveMechIndices.Count;

        if (canAdd && (!hasInactive || rng.NextInt(100) < 65))
        {
            var forbidden = BuildMechForbiddenSet(spec, excludeMechIdx: -1);
            var candidates = CollectValidMechNeighbors(targetCell, 0, 2, floorSet, forbidden);
            if (avoidCorridorStack && corridorMechs >= 2)
            {
                var offPath = FilterNotNearSet(candidates, staticPath, 1);
                if (offPath.Count > 0)
                {
                    candidates = offPath;
                }
            }
            if (candidates.Count == 0)
            {
                return false;
            }
            Cell chosen = candidates[rng.NextInt(candidates.Count)];
            int coverLv = MechanicShapes.CoverLevel(targetCell - chosen);
            int initLv = Math.Clamp(
                coverLv - arrivePulse,
                MinMechInitialLevel,
                Math.Min(1, spec.MechanismCap));

            spec.MechCenters.Add(chosen);
            spec.MechInitialLevels.Add(initLv);
            if (CountCoverCells(spec) > MaxCoverCells)
            {
                spec.MechCenters.RemoveAt(spec.MechCenters.Count - 1);
                spec.MechInitialLevels.RemoveAt(spec.MechInitialLevels.Count - 1);
                return false;
            }
            return true;
        }

        if (spec.MechCenters.Count == 0)
        {
            return false;
        }

        int replaceIdx = PickMechPreferInactive(spec, parent.Trace, rng);
        int replCorridorMechs = avoidCorridorStack
            ? CountMechsNearPath(spec, staticPath, excludeMechIdx: replaceIdx)
            : 0;
        var forbiddenReplace = BuildMechForbiddenSet(spec, excludeMechIdx: replaceIdx);
        var replCands = CollectValidMechNeighbors(targetCell, 0, 2, floorSet, forbiddenReplace);
        if (avoidCorridorStack && replCorridorMechs >= 2)
        {
            var offPath = FilterNotNearSet(replCands, staticPath, 1);
            if (offPath.Count > 0)
            {
                replCands = offPath;
            }
        }
        if (replCands.Count == 0)
        {
            return false;
        }
        Cell newPos = replCands[rng.NextInt(replCands.Count)];
        int newCoverLv = MechanicShapes.CoverLevel(targetCell - newPos);
        int newInitLv = Math.Clamp(
            newCoverLv - arrivePulse,
            MinMechInitialLevel,
            Math.Min(1, spec.MechanismCap));

        Cell oldPos = spec.MechCenters[replaceIdx];
        int oldLv = spec.MechInitialLevels[replaceIdx];
        spec.MechCenters[replaceIdx] = newPos;
        spec.MechInitialLevels[replaceIdx] = newInitLv;
        if (CountCoverCells(spec) > MaxCoverCells)
        {
            spec.MechCenters[replaceIdx] = oldPos;
            spec.MechInitialLevels[replaceIdx] = oldLv;
            return false;
        }
        return !newPos.Equals(oldPos) || newInitLv != oldLv;
    }

    /// <summary>4. 身长压缩（~12%）：收紧 InitialMaxLen（3–6/7）或 FoodLenGain（2–5），杜绝超长蛇作弊。</summary>
    private static bool MutateBodyLengthSqueeze(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        int shrinkBias = parent.Metrics.GreedyPassedCount > 0 ? 78 : 65;
        if (rng.NextInt(100) < 58)
        {
            int delta = rng.NextInt(100) < shrinkBias ? -1 : 1;
            int next = Math.Clamp(spec.InitialMaxLen + delta, 3, profile.MaxInitialLen);
            if (next == spec.InitialMaxLen)
            {
                next = Math.Clamp(spec.InitialMaxLen - delta, 3, profile.MaxInitialLen);
            }
            if (next == spec.InitialMaxLen)
            {
                return false;
            }
            spec.InitialMaxLen = next;
            return true;
        }

        int maxGain = profile.Name is "hard" or "expert" && rng.NextInt(100) < 70 ? 4 : 5;
        int gDelta = rng.NextInt(100) < shrinkBias ? -1 : 1;
        int nextGain = Math.Clamp(spec.FoodLenGain + gDelta, 2, maxGain);
        if (nextGain == spec.FoodLenGain)
        {
            nextGain = Math.Clamp(spec.FoodLenGain - gDelta, 2, 5);
        }
        if (nextGain == spec.FoodLenGain)
        {
            return false;
        }
        spec.FoodLenGain = nextGain;
        return true;
    }

    /// <summary>5. 食物重排 / 增 / 删（~15%）：把花瓣推入深口袋或花丛覆盖区，清掉死诱饵。</summary>
    private static bool MutateFood(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        var walkable = BuildWalkableSet(spec);
        var mechSet = new HashSet<Cell>(spec.MechCenters);
        var foodSet = new HashSet<Cell>(spec.Foods);

        int op = rng.NextInt(100);
        // 优先删除过多死食物或按概率删除
        if ((spec.Foods.Count > profile.MinFoods && op >= 80)
            || (parent.Metrics.DeadFoods >= 2 && spec.Foods.Count > profile.MinFoods && op >= 65))
        {
            int removeIdx = -1;
            if (parent.Trace.UneatenFoods.Count > 0)
            {
                Cell dead = parent.Trace.UneatenFoods[rng.NextInt(parent.Trace.UneatenFoods.Count)];
                removeIdx = spec.Foods.IndexOf(dead);
            }
            if (removeIdx < 0)
            {
                removeIdx = rng.NextInt(spec.Foods.Count);
            }
            spec.Foods.RemoveAt(removeIdx);
            return true;
        }

        // 新增食物
        if (spec.Foods.Count < profile.MaxFoods && (spec.Foods.Count == 0 || op >= 55))
        {
            var pocketCands = new List<Cell>();
            var fallbackCands = new List<Cell>();
            foreach (Cell c in walkable)
            {
                if (c.Equals(spec.Spawn) || c.Equals(spec.Goal)
                    || foodSet.Contains(c) || mechSet.Contains(c))
                {
                    continue;
                }
                int deg = WalkableDegree(c, walkable);
                bool offRoute = !parent.Trace.Visited.Contains(c);
                bool nearMech = IsNearAnyMech(c, spec.MechCenters, 2);
                if (offRoute && (deg <= 2 || nearMech))
                {
                    pocketCands.Add(c);
                }
                else
                {
                    fallbackCands.Add(c);
                }
            }
            List<Cell> pool = pocketCands.Count > 0 ? pocketCands : fallbackCands;
            if (pool.Count == 0)
            {
                return false;
            }
            spec.Foods.Add(pool[rng.NextInt(pool.Count)]);
            return true;
        }

        // 重排已有食物（推向更深处或花丛旁 1–2 格）
        if (spec.Foods.Count == 0)
        {
            return false;
        }
        int fIdx = rng.NextInt(spec.Foods.Count);
        if (parent.Trace.UneatenFoods.Count > 0 && rng.NextInt(100) < 60)
        {
            Cell dead = parent.Trace.UneatenFoods[rng.NextInt(parent.Trace.UneatenFoods.Count)];
            int dIdx = spec.Foods.IndexOf(dead);
            if (dIdx >= 0)
            {
                fIdx = dIdx;
            }
        }
        Cell oldFood = spec.Foods[fIdx];
        var moves = new List<Cell>();
        for (int dy = -2; dy <= 2; dy++)
        {
            for (int dx = -2; dx <= 2; dx++)
            {
                int d = Math.Abs(dx) + Math.Abs(dy);
                if (d < 1 || d > 2)
                {
                    continue;
                }
                Cell c = new(oldFood.X + dx, oldFood.Y + dy);
                if (!walkable.Contains(c) || c.Equals(spec.Spawn) || c.Equals(spec.Goal)
                    || foodSet.Contains(c) || mechSet.Contains(c))
                {
                    continue;
                }
                moves.Add(c);
            }
        }
        if (moves.Count == 0)
        {
            return false;
        }

        // 偏好远离 Spawn、深口袋或花丛覆盖区旁的位置（诱导深遮挡与大折返）
        Cell bestMove = moves[rng.NextInt(moves.Count)];
        int sampleCount = Math.Min(4, moves.Count);
        int bestScore = int.MinValue;
        for (int s = 0; s < sampleCount; s++)
        {
            Cell cand = moves[rng.NextInt(moves.Count)];
            int sc = (Math.Abs(cand.X - spec.Spawn.X) + Math.Abs(cand.Y - spec.Spawn.Y))
                + (4 - WalkableDegree(cand, walkable)) * 2
                + (IsNearAnyMech(cand, spec.MechCenters, 2) ? 3 : 0);
            if (sc > bestScore)
            {
                bestScore = sc;
                bestMove = cand;
            }
        }
        spec.Foods[fIdx] = bestMove;
        return !bestMove.Equals(oldFood);
    }

    /// <summary>6. 障碍微雕（~10%）：堵住无聊旁路或凿开环路，始终保持可走连通。</summary>
    private static bool MutateObstacleSculpt(
        LevelSpec spec, EvalCandidate parent, DeterministicRng rng)
    {
        var floorSet = new HashSet<Cell>(spec.Floor);
        var obstacleSet = new HashSet<Cell>(spec.Obstacles);
        var walkable = BuildWalkableSet(spec);
        var protectedCells = new HashSet<Cell>(spec.Foods)
        {
            spec.Spawn,
            spec.Goal,
        };
        foreach (Cell mc in spec.MechCenters)
        {
            protectedCells.Add(mc);
        }

        bool tryAdd = walkable.Count > MinWalkableCells && rng.NextInt(100) < 52;
        if (tryAdd)
        {
            // 优先在路线紧邻的外侧格放障碍，收窄咽喉逼出持续遮挡
            var chokePreferred = new List<Cell>();
            var preferred = new List<Cell>();
            var others = new List<Cell>();
            foreach (Cell c in walkable)
            {
                if (protectedCells.Contains(c))
                {
                    continue;
                }
                int deg = WalkableDegree(c, walkable);
                if (!parent.Trace.Visited.Contains(c) && deg >= 2)
                {
                    if (IsAdjacentToSet(c, parent.Trace.Visited))
                    {
                        chokePreferred.Add(c);
                    }
                    else
                    {
                        preferred.Add(c);
                    }
                }
                else if (deg >= 3)
                {
                    others.Add(c);
                }
            }
            List<Cell> pool = chokePreferred.Count > 0 && rng.NextInt(100) < 70
                ? chokePreferred
                : (preferred.Count > 0 ? preferred : others);
            rng.Shuffle(pool);
            int limit = Math.Min(pool.Count, 8);
            for (int i = 0; i < limit; i++)
            {
                Cell c = pool[i];
                obstacleSet.Add(c);
                bool ok = CompactTopologyBuilder.IsWalkableConnected(
                    spec.Width, spec.Height, floorSet, obstacleSet);
                if (ok)
                {
                    spec.Obstacles.Add(c);
                    return true;
                }
                obstacleSet.Remove(c);
            }
            return false;
        }

        // 移除障碍开环路（优先紧邻已有轨迹的障碍，制造大截断回环，且不破坏 3×3 紧凑原则）
        if (spec.Obstacles.Count == 0)
        {
            return false;
        }
        var loopPreferred = new List<Cell>();
        var removable = new List<Cell>();
        foreach (Cell obs in spec.Obstacles)
        {
            if (protectedCells.Contains(obs))
            {
                continue;
            }
            int adjWalk = 0;
            bool adjRoute = false;
            foreach (Cell d in Dirs4)
            {
                Cell n = obs + d;
                if (walkable.Contains(n))
                {
                    adjWalk++;
                }
                if (parent.Trace.Visited.Contains(n))
                {
                    adjRoute = true;
                }
            }
            if (adjWalk >= 2)
            {
                if (adjRoute)
                {
                    loopPreferred.Add(obs);
                }
                else
                {
                    removable.Add(obs);
                }
            }
        }
        List<Cell> remPool = loopPreferred.Count > 0 && rng.NextInt(100) < 70
            ? loopPreferred
            : (removable.Count > 0 ? removable : loopPreferred);
        rng.Shuffle(remPool);
        int remLimit = Math.Min(remPool.Count, 8);
        for (int i = 0; i < remLimit; i++)
        {
            Cell obs = remPool[i];
            obstacleSet.Remove(obs);
            if (!CreatesOpen3x3(obs, floorSet, obstacleSet))
            {
                spec.Obstacles.Remove(obs);
                return true;
            }
            obstacleSet.Add(obs);
        }
        return false;
    }

    /// <summary>7. 起终点微移（~5%）：将 Spawn 或 Goal 移动 1 个正交可走格。</summary>
    private static bool MutateEndpointShift(LevelSpec spec, DeterministicRng rng)
    {
        var walkable = BuildWalkableSet(spec);
        var blocked = new HashSet<Cell>(spec.Foods);
        foreach (Cell mc in spec.MechCenters)
        {
            blocked.Add(mc);
        }

        bool moveSpawn = rng.NextInt(2) == 0;
        Cell origin = moveSpawn ? spec.Spawn : spec.Goal;
        Cell other = moveSpawn ? spec.Goal : spec.Spawn;
        blocked.Add(other);

        var cands = new List<Cell>();
        foreach (Cell d in Dirs4)
        {
            Cell next = origin + d;
            if (!walkable.Contains(next) || blocked.Contains(next))
            {
                continue;
            }
            int manhattan = Math.Abs(next.X - other.X) + Math.Abs(next.Y - other.Y);
            if (manhattan >= 4)
            {
                cands.Add(next);
            }
        }
        if (cands.Count == 0)
        {
            return false;
        }

        Cell chosen = cands[rng.NextInt(cands.Count)];
        if (moveSpawn)
        {
            spec.Spawn = chosen;
        }
        else
        {
            spec.Goal = chosen;
        }
        return true;
    }

    // ── 简约剪枝（去除无作用花丛与多余死食物）──────────────────────────

    private static EvalCandidate PruneWinner(
        EvalCandidate best,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        EvalCandidate current = best;

        // 1. 移除不活跃的花丛（保持 ActiveMechs 与 Fitness 不降）
        for (int i = current.Spec.MechCenters.Count - 1;
            i >= 0 && current.Spec.MechCenters.Count > profile.MinMechs;
            i--)
        {
            if (cancelled != null && cancelled())
            {
                break;
            }
            if (current.Trace.ActiveMechIndices.Contains(i))
            {
                continue;
            }
            LevelSpec prunedSpec = CloneSpec(current.Spec);
            prunedSpec.MechCenters.RemoveAt(i);
            if (i < prunedSpec.MechInitialLevels.Count)
            {
                prunedSpec.MechInitialLevels.RemoveAt(i);
            }

            EvalCandidate eval = EvaluateCandidate(
                prunedSpec, current.Metrics.Topology, profile, options, state, solver,
                runCounterfactuals: true, cancelled, ref evalCounter);
            if (eval.Solvable
                && (!current.InBand || eval.InBand)
                && eval.Metrics.ActiveMechs >= current.Metrics.ActiveMechs
                && eval.Metrics.Fitness >= current.Metrics.Fitness - 0.5)
            {
                current = eval;
            }
        }

        // 2. 移除超过 1 个的死食物
        var triedDead = new HashSet<Cell>();
        while (current.Metrics.DeadFoods > 1
            && current.Spec.Foods.Count > profile.MinFoods
            && (cancelled == null || !cancelled()))
        {
            Cell targetDead = Cell.Zero;
            bool found = false;
            foreach (Cell f in current.Trace.UneatenFoods)
            {
                if (!triedDead.Contains(f))
                {
                    targetDead = f;
                    found = true;
                    break;
                }
            }
            if (!found)
            {
                break;
            }
            triedDead.Add(targetDead);

            LevelSpec prunedSpec = CloneSpec(current.Spec);
            if (!prunedSpec.Foods.Remove(targetDead))
            {
                continue;
            }
            EvalCandidate eval = EvaluateCandidate(
                prunedSpec, current.Metrics.Topology, profile, options, state, solver,
                runCounterfactuals: true, cancelled, ref evalCounter);
            if (eval.Solvable
                && (!current.InBand || eval.InBand)
                && eval.Metrics.Fitness >= current.Metrics.Fitness - 0.5)
            {
                current = eval;
            }
        }

        return current;
    }

    // ── 最终权威求解与验证 ─────────────────────────────────────────────

    private static FlowerEvolutionResult FinalizeWinner(
        EvalCandidate winner,
        long seed,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        int totalEvaluations,
        int totalAccepted,
        Stopwatch sw)
    {
        LevelSpec spec = CloneSpec(winner.Spec);
        spec.Seed = seed;
        spec.Tier = profile.Name;
        string finalRoute = winner.Route;
        int finalSteps = winner.Metrics.Steps;
        FlowerEvolutionMetrics finalMetrics = CloneMetrics(winner.Metrics);

        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        if (cancelled == null || !cancelled())
        {
            var finalOpts = new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = -1,
                IncumbentRoute = winner.Route,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            SearchReport solved = solver.SolveAStarReport(state, options.FinalSolveBudget, finalOpts);
            bool routeChanged = solved.Status == "SOLVABLE"
                && !string.IsNullOrEmpty(solved.Route)
                && solved.Route != finalRoute;
            if (routeChanged)
            {
                finalRoute = solved.Route;
                finalSteps = solved.Steps;
            }
            if (routeChanged || !winner.CounterfactualsEvaluated)
            {
                finalMetrics = new FlowerEvolutionMetrics
                {
                    Topology = winner.Metrics.Topology,
                    Steps = finalSteps,
                    StaticDist = ComputeStaticDist(spec),
                    WalkableCells = CountWalkable(spec),
                };
                RouteTrace trace = AnalyzeReplay(spec, finalRoute, state, finalMetrics);
                if (trace != null && (cancelled == null || !cancelled()))
                {
                    PopulateBehaviorMetrics(spec, trace, finalSteps, state, finalMetrics);
                    RunCounterfactuals(
                        spec, finalRoute, finalSteps, profile, options, state, solver,
                        finalMetrics, trace, cancelled);
                    finalMetrics.Fitness = ComputeFitness(
                        spec, finalMetrics, trace.FoodsEaten, profile);
                }
            }
        }

        // 最终权威 RouteReplay.Verify 校验（杜绝任何未验证路线泄漏）
        state.EnableShield = true;
        state.Setup(spec);
        state.Start();
        if (!RouteReplay.Verify(state, finalRoute, true, -1, -1, out string verifyReason))
        {
            // 回退检查 winner.Route
            if (winner.Route != finalRoute
                && RouteReplay.Verify(state, winner.Route, true, -1, -1, out _))
            {
                finalRoute = winner.Route;
                finalSteps = winner.Route.Length;
                finalMetrics = CloneMetrics(winner.Metrics);
            }
            else
            {
                return new FlowerEvolutionResult
                {
                    Success = false,
                    Reason = "最终路线重放校验失败：" + verifyReason,
                    Metrics = new FlowerEvolutionMetrics
                    {
                        Topology = winner.Metrics.Topology,
                        Evaluations = totalEvaluations,
                        AcceptedMutations = totalAccepted,
                        ElapsedMs = sw.ElapsedMilliseconds,
                    },
                };
            }
        }

        finalMetrics.Steps = finalSteps;
        finalMetrics.Evaluations = totalEvaluations;
        finalMetrics.AcceptedMutations = totalAccepted;
        finalMetrics.ElapsedMs = sw.ElapsedMilliseconds;
        finalMetrics.CoreHash = ComputeCoreHash(spec);

        return new FlowerEvolutionResult
        {
            Success = true,
            Spec = spec,
            Route = finalRoute,
            Steps = finalSteps,
            Metrics = finalMetrics,
            Reason = winner.InBand ? "进化生成完成" : "进化生成完成（步数降级兜底）",
        };
    }

    // ── 辅助工具函数 ───────────────────────────────────────────────────

    private static void UpdateGlobalBest(
        EvalCandidate cand, ref EvalCandidate bestInBand, ref EvalCandidate bestAny)
    {
        if (!cand.Solvable)
        {
            return;
        }
        if (bestAny == null || cand.Metrics.Fitness > bestAny.Metrics.Fitness)
        {
            bestAny = cand;
        }
        if (cand.InBand && (bestInBand == null || cand.Metrics.Fitness > bestInBand.Metrics.Fitness))
        {
            bestInBand = cand;
        }
    }

    /// <summary>
    /// 离线审计入口：使用与演化器完全一致的重放、4 类贪心人类代理与反事实评估，
    /// 直接审计任意外部 LevelSpec（用于人工试玩 JSONL 校准与回归验证）。
    /// </summary>
    public static FlowerEvolutionMetrics AuditSpec(
        LevelSpec spec, string route = null, string tier = "hard")
    {
        var metrics = new FlowerEvolutionMetrics();
        if (spec == null || spec.Floor.Count == 0)
        {
            return metrics;
        }

        TierProfile profile = ProfileFor(tier);
        var state = new RuleState();
        var solver = new ExactBfsSolver { RequiredFoodIndex = -1 };
        metrics.Topology = InferTopologyTag(spec);

        string activeRoute = route;
        if (string.IsNullOrEmpty(activeRoute))
        {
            state.EnableShield = true;
            state.SuppressDeadlockChecks = false;
            state.SuppressPathCheck = false;
            state.Setup(spec);
            state.Start();
            SearchReport solved = solver.SolveAStarReport(state, 800_000, new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = -1,
                IgnoreTrace = true,
            });
            if (solved.Status != "SOLVABLE" || string.IsNullOrEmpty(solved.Route))
            {
                return metrics;
            }
            activeRoute = solved.Route;
        }

        RouteTrace trace = AnalyzeReplay(spec, activeRoute, state, metrics);
        if (trace == null)
        {
            return metrics;
        }

        metrics.Steps = activeRoute.Length;
        metrics.StaticDist = ComputeStaticDist(spec);
        metrics.WalkableCells = CountWalkable(spec);
        PopulateBehaviorMetrics(spec, trace, metrics.Steps, state, metrics);

        var auditOpts = new FlowerEvolutionOptions
        {
            CounterfactualBudget = 80_000,
        };
        RunCounterfactuals(
            spec, activeRoute, metrics.Steps, profile, auditOpts, state, solver,
            metrics, trace, cancelled: null);
        metrics.Fitness = ComputeFitness(spec, metrics, trace.FoodsEaten, profile);
        metrics.CoreHash = ComputeCoreHash(spec);
        return metrics;
    }

    // ── 4 类超快贪心人类代理 + 食物顺序反转 + 花丛紧迫度 ───────────────

    private static void PopulateBehaviorMetrics(
        LevelSpec spec, RouteTrace trace, int fullSteps, RuleState state, FlowerEvolutionMetrics metrics)
    {
        metrics.InitialBodyBudget = spec.InitialMaxLen + spec.FoodLenGain;

        // 1. 花丛初始阶段紧迫度
        if (spec.MechInitialLevels.Count == 0)
        {
            metrics.MinInitialMechLevel = 0;
            metrics.UrgentMechs = 0;
        }
        else
        {
            int minLv = int.MaxValue;
            int urgent = 0;
            for (int i = 0; i < spec.MechInitialLevels.Count; i++)
            {
                int lv = spec.MechInitialLevels[i];
                if (lv < minLv)
                {
                    minLv = lv;
                }
                if (lv >= -2)
                {
                    urgent++;
                }
            }
            metrics.MinInitialMechLevel = minLv == int.MaxValue ? 0 : minLv;
            metrics.UrgentMechs = urgent;
        }

        // 2. 非最近食物先吃判定（第 0 步存在距 Spawn 严格更近的其他未吃食物）
        metrics.FirstFoodNonNearest = ComputeFirstFoodNonNearest(spec, trace, state);

        // 3. 4 类直觉贪心人类代理（复用 RuleState，零 RefCounted 分配）
        metrics.GreedyPassedCount = EvaluateGreedyProxies(spec, fullSteps, state);
    }

    private static bool ComputeFirstFoodNonNearest(
        LevelSpec spec, RouteTrace trace, RuleState state)
    {
        if (!trace.HasFirstFood || spec.Foods.Count < 2)
        {
            return false;
        }
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();
        Dictionary<Cell, int> dist0 = state.Grid.BfsDistMap(spec.Spawn, state.MechCells);
        if (!dist0.TryGetValue(trace.FirstFoodCell, out int firstDist))
        {
            return false;
        }
        for (int i = 0; i < spec.Foods.Count; i++)
        {
            Cell f = spec.Foods[i];
            if (f.Equals(trace.FirstFoodCell))
            {
                continue;
            }
            if (dist0.TryGetValue(f, out int otherDist) && otherDist < firstDist)
            {
                return true;
            }
        }
        return false;
    }

    private enum GreedyPolicy
    {
        GoalFirst = 0,
        NearestFood = 1,
        SpawnNearestFood = 2,
        AvoidFlowers = 3,
    }

    private static int EvaluateGreedyProxies(LevelSpec spec, int fullSteps, RuleState state)
    {
        int w = spec.Width;
        int h = spec.Height;
        if (w <= 0 || h <= 0 || w * h > 4096)
        {
            return 0;
        }

        int maxSteps = Math.Max(fullSteps + 12, 20);
        int passed = 0;
        for (int p = 0; p < 4; p++)
        {
            if (RunGreedyRollout(spec, state, (GreedyPolicy)p, maxSteps))
            {
                passed++;
            }
        }
        return passed;
    }

    private static bool RunGreedyRollout(
        LevelSpec spec, RuleState state, GreedyPolicy policy, int maxSteps)
    {
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        int ox = spec.Origin.X;
        int oy = spec.Origin.Y;
        int w = spec.Width;
        int h = spec.Height;
        int area = w * h;

        var blockedArr = new bool[area];
        var trailIdxArr = new int[area];
        var distSpawn = new int[area];
        var distHead = new int[area];
        var bfsQueue = new int[area];
        var seenStates = new HashSet<(int HeadIdx, int TrailLen, int FoodCount, int G)>();

        for (int step = 0; step < maxSteps; step++)
        {
            if (state.Head.Equals(spec.Goal))
            {
                return true;
            }
            if (state.GetFinished())
            {
                return false;
            }

            int headIdx = (state.Head.Y - oy) * w + (state.Head.X - ox);
            if (!seenStates.Add((headIdx, state.Trail.Count, state.RemainingFoods.Count, state.GrowthCount)))
            {
                return false;
            }

            // 标记当前不可走格（非地板 / 静态障碍 / 已生效机关格）
            Array.Fill(blockedArr, true);
            foreach (Cell fc in spec.Floor)
            {
                int ix = fc.X - ox;
                int iy = fc.Y - oy;
                if ((uint)ix < (uint)w && (uint)iy < (uint)h)
                {
                    blockedArr[iy * w + ix] = false;
                }
            }
            foreach (Cell oc in spec.Obstacles)
            {
                int ix = oc.X - ox;
                int iy = oc.Y - oy;
                if ((uint)ix < (uint)w && (uint)iy < (uint)h)
                {
                    blockedArr[iy * w + ix] = true;
                }
            }
            foreach (Cell mc in state.MechCells)
            {
                int ix = mc.X - ox;
                int iy = mc.Y - oy;
                if ((uint)ix < (uint)w && (uint)iy < (uint)h)
                {
                    blockedArr[iy * w + ix] = true;
                }
            }

            // 从 Spawn 与 Head 跑平面数组 BFS（忽略自身身体）以选择直觉目标
            int spawnIdx = (spec.Spawn.Y - oy) * w + (spec.Spawn.X - ox);
            int goalIdx = (spec.Goal.Y - oy) * w + (spec.Goal.X - ox);
            if ((uint)spawnIdx >= (uint)area || (uint)goalIdx >= (uint)area)
            {
                return false;
            }

            FlatBfs(spawnIdx, w, h, blockedArr, distSpawn, bfsQueue);
            FlatBfs(headIdx, w, h, blockedArr, distHead, bfsQueue);

            int reach = state.GetMaxLen() - 1;
            bool goalReachable = distSpawn[goalIdx] >= 0 && distSpawn[goalIdx] <= reach;

            Cell target = Cell.Zero;
            bool hasTarget = SelectGreedyTarget(
                spec, state, policy, ox, oy, w, reach, goalReachable,
                distSpawn, distHead, out target);
            if (!hasTarget)
            {
                return false;
            }

            Cell dir = ChooseGreedyDirection(
                spec, state, policy, target, ox, oy, w, h,
                blockedArr, trailIdxArr, bfsQueue);
            if (dir.Equals(Cell.Zero))
            {
                return false;
            }

            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                return false;
            }
            if (outcome.Won)
            {
                return true;
            }
            if (outcome.DeadlockMsg.Length > 0)
            {
                return false;
            }
        }
        return state.Head.Equals(spec.Goal);
    }

    private static bool SelectGreedyTarget(
        LevelSpec spec,
        RuleState state,
        GreedyPolicy policy,
        int ox,
        int oy,
        int w,
        int reach,
        bool goalReachable,
        int[] distSpawn,
        int[] distHead,
        out Cell target)
    {
        target = Cell.Zero;
        int goalIdx = (spec.Goal.Y - oy) * w + (spec.Goal.X - ox);
        int goalFromHead = distHead[goalIdx];
        int goalFromSpawn = distSpawn[goalIdx];

        Cell bestHeadFood = Cell.Zero;
        int bestHeadFoodDist = int.MaxValue;
        int bestHeadFoodSpawn = int.MaxValue;

        Cell bestSpawnFood = Cell.Zero;
        int bestSpawnFoodDist = int.MaxValue;
        int bestSpawnFoodHead = int.MaxValue;

        foreach (Cell f in state.RemainingFoods)
        {
            int fx = f.X - ox;
            int fy = f.Y - oy;
            if ((uint)fx >= (uint)w || fy < 0)
            {
                continue;
            }
            int fi = fy * w + fx;
            if ((uint)fi >= (uint)distSpawn.Length)
            {
                continue;
            }
            int ds = distSpawn[fi];
            if (ds < 0 || ds > reach)
            {
                continue;
            }
            int dh = distHead[fi];
            if (dh < 0)
            {
                continue;
            }
            if (dh < bestHeadFoodDist
                || (dh == bestHeadFoodDist && ds < bestHeadFoodSpawn))
            {
                bestHeadFoodDist = dh;
                bestHeadFoodSpawn = ds;
                bestHeadFood = f;
            }
            if (ds < bestSpawnFoodDist
                || (ds == bestSpawnFoodDist && dh < bestSpawnFoodHead))
            {
                bestSpawnFoodDist = ds;
                bestSpawnFoodHead = dh;
                bestSpawnFood = f;
            }
        }

        if (policy is GreedyPolicy.GoalFirst or GreedyPolicy.AvoidFlowers)
        {
            if (goalReachable)
            {
                target = spec.Goal;
                return true;
            }
            if (bestHeadFoodDist < int.MaxValue)
            {
                target = bestHeadFood;
                return true;
            }
            return false;
        }

        if (policy == GreedyPolicy.NearestFood)
        {
            if (goalReachable && (bestHeadFoodDist == int.MaxValue || goalFromHead <= bestHeadFoodDist))
            {
                target = spec.Goal;
                return true;
            }
            if (bestHeadFoodDist < int.MaxValue)
            {
                target = bestHeadFood;
                return true;
            }
            if (goalReachable)
            {
                target = spec.Goal;
                return true;
            }
            return false;
        }

        // GreedySpawnNearestFood：先吃离 Spawn 最近的可达花瓣，再走向终点
        if (bestSpawnFoodDist < int.MaxValue
            && (!goalReachable || bestSpawnFoodDist < goalFromSpawn))
        {
            target = bestSpawnFood;
            return true;
        }
        if (goalReachable)
        {
            target = spec.Goal;
            return true;
        }
        if (bestSpawnFoodDist < int.MaxValue)
        {
            target = bestSpawnFood;
            return true;
        }
        return false;
    }

    private static Cell ChooseGreedyDirection(
        LevelSpec spec,
        RuleState state,
        GreedyPolicy policy,
        Cell target,
        int ox,
        int oy,
        int w,
        int h,
        bool[] blockedArr,
        int[] trailIdxArr,
        int[] bfsQueue)
    {
        IReadOnlyList<Cell> trail = state.Trail;
        int k = trail.Count;
        int maxLen = state.GetMaxLen();
        int area = w * h;
        int targetIdx = (target.Y - oy) * w + (target.X - ox);
        if ((uint)targetIdx >= (uint)area || blockedArr[targetIdx])
        {
            return Cell.Zero;
        }

        Array.Fill(trailIdxArr, -1);
        for (int i = 0; i < k; i++)
        {
            int ti = (trail[i].Y - oy) * w + (trail[i].X - ox);
            if ((uint)ti < (uint)area)
            {
                trailIdxArr[ti] = i;
            }
        }

        // 反向搜索从 Target 出发，遇到任意 trail[b] 停止扩张，一步算出所有分支点的直达代价
        var revCost = new int[area];
        var revSteps = new int[area];
        Array.Fill(revCost, int.MaxValue);
        Array.Fill(revSteps, -1);

        var branchCost = new int[k];
        var branchSteps = new int[k];
        var branchNextIdx = new int[k];
        Array.Fill(branchCost, int.MaxValue);
        Array.Fill(branchSteps, -1);
        Array.Fill(branchNextIdx, -1);

        bool avoidFlowers = policy == GreedyPolicy.AvoidFlowers;
        int nextG = state.GrowthCount + 1;

        revCost[targetIdx] = 0;
        revSteps[targetIdx] = 0;
        if (avoidFlowers)
        {
            var pq = new PriorityQueue<int, int>();
            pq.Enqueue(targetIdx, 0);
            while (pq.Count > 0)
            {
                pq.TryDequeue(out int cur, out int poppedCost);
                if (poppedCost != revCost[cur])
                {
                    continue;
                }
                int curCost = revCost[cur];
                int curSteps = revSteps[cur];
                int cx = cur % w;
                int cy = cur / w;
                for (int d = 0; d < 4; d++)
                {
                    int nx = cx + Dirs4[d].X;
                    int ny = cy + Dirs4[d].Y;
                    if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                    {
                        continue;
                    }
                    int ni = ny * w + nx;
                    if (blockedArr[ni])
                    {
                        continue;
                    }
                    int edgeW = 1;
                    Cell nc = new(nx + ox, ny + oy);
                    if (!nc.Equals(spec.Spawn) && !nc.Equals(spec.Goal)
                        && state.CoverSteps.TryGetValue(nc, out int cs) && cs <= nextG)
                    {
                        edgeW = 4;
                    }
                    int nCost = curCost + edgeW;
                    int nSteps = curSteps + 1;
                    int tb = trailIdxArr[ni];
                    if (tb >= 0)
                    {
                        if (nCost < branchCost[tb])
                        {
                            branchCost[tb] = nCost;
                            branchSteps[tb] = nSteps;
                            branchNextIdx[tb] = cur;
                        }
                        continue;
                    }
                    if (nCost < revCost[ni])
                    {
                        revCost[ni] = nCost;
                        revSteps[ni] = nSteps;
                        pq.Enqueue(ni, nCost);
                    }
                }
            }
        }
        else
        {
            int qHead = 0;
            int qTail = 0;
            bfsQueue[qTail++] = targetIdx;
            while (qHead < qTail)
            {
                int cur = bfsQueue[qHead++];
                int curSteps = revSteps[cur];
                int cx = cur % w;
                int cy = cur / w;
                for (int d = 0; d < 4; d++)
                {
                    int nx = cx + Dirs4[d].X;
                    int ny = cy + Dirs4[d].Y;
                    if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                    {
                        continue;
                    }
                    int ni = ny * w + nx;
                    if (blockedArr[ni])
                    {
                        continue;
                    }
                    int nSteps = curSteps + 1;
                    int tb = trailIdxArr[ni];
                    if (tb >= 0)
                    {
                        if (nSteps < branchCost[tb])
                        {
                            branchCost[tb] = nSteps;
                            branchSteps[tb] = nSteps;
                            branchNextIdx[tb] = cur;
                        }
                        continue;
                    }
                    if (revSteps[ni] < 0)
                    {
                        revSteps[ni] = nSteps;
                        revCost[ni] = nSteps;
                        bfsQueue[qTail++] = ni;
                    }
                }
            }
        }

        // 在所有满足身长上限 (b + 1) + branchSteps[b] <= maxLen 的分支点里选总代价最小者
        int bestTotal = int.MaxValue;
        Cell bestDir = Cell.Zero;
        Cell head = trail[k - 1];

        for (int b = k - 1; b >= 0; b--)
        {
            if (branchSteps[b] < 0 || (b + 1) + branchSteps[b] > maxLen)
            {
                continue;
            }
            if (b == k - 1)
            {
                int ni = branchNextIdx[b];
                Cell nextCell = new(ni % w + ox, ni / w + oy);
                if (branchCost[b] < bestTotal)
                {
                    bestTotal = branchCost[b];
                    bestDir = nextCell - head;
                }
            }
            else
            {
                // 找与 Head 相邻、且下标 >= b 的最小身体格（支持紧邻环切，否则沿身体退 1 格）
                int cutIdx = k - 2;
                for (int j = b; j <= k - 2; j++)
                {
                    if (Math.Abs(trail[j].X - head.X) + Math.Abs(trail[j].Y - head.Y) == 1)
                    {
                        cutIdx = j;
                        break;
                    }
                }
                int retractSteps = 1 + (cutIdx - b);
                int total = retractSteps + branchCost[b];
                if (total < bestTotal)
                {
                    bestTotal = total;
                    bestDir = trail[cutIdx] - head;
                }
            }
        }

        if (!bestDir.Equals(Cell.Zero))
        {
            return bestDir;
        }

        // 回退：若自身后段身体正好挡住去路，依次尝试退回到更早分支点 b（释放后段身体即可通过）
        for (int b = k - 2; b >= 0; b--)
        {
            int cutIdx = k - 2;
            for (int j = b; j <= k - 2; j++)
            {
                if (Math.Abs(trail[j].X - head.X) + Math.Abs(trail[j].Y - head.Y) == 1)
                {
                    cutIdx = j;
                    break;
                }
            }
            // 快速检查从 trail[b] 忽略 trail[b+1..] 是否可达 target 且不超身长
            int bIdx = (trail[b].Y - oy) * w + (trail[b].X - ox);
            int d = FlatBfsAvoidPrefix(bIdx, targetIdx, w, h, blockedArr, trailIdxArr, b, bfsQueue);
            if (d >= 0 && (b + 1) + d <= maxLen)
            {
                return trail[cutIdx] - head;
            }
        }

        return Cell.Zero;
    }

    private static void FlatBfs(
        int startIdx, int w, int h, bool[] blocked, int[] dist, int[] queue)
    {
        Array.Fill(dist, -1);
        if ((uint)startIdx >= (uint)(w * h))
        {
            return;
        }
        dist[startIdx] = 0;
        int qHead = 0;
        int qTail = 0;
        queue[qTail++] = startIdx;
        while (qHead < qTail)
        {
            int cur = queue[qHead++];
            int nd = dist[cur] + 1;
            int cx = cur % w;
            int cy = cur / w;
            for (int d = 0; d < 4; d++)
            {
                int nx = cx + Dirs4[d].X;
                int ny = cy + Dirs4[d].Y;
                if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                {
                    continue;
                }
                int ni = ny * w + nx;
                if (dist[ni] < 0 && !blocked[ni])
                {
                    dist[ni] = nd;
                    queue[qTail++] = ni;
                }
            }
        }
    }

    private static int FlatBfsAvoidPrefix(
        int startIdx, int targetIdx, int w, int h,
        bool[] blocked, int[] trailIdxArr, int prefixExclusive, int[] queue)
    {
        if (startIdx == targetIdx)
        {
            return 0;
        }
        var dist = new int[w * h];
        Array.Fill(dist, -1);
        dist[startIdx] = 0;
        int qHead = 0;
        int qTail = 0;
        queue[qTail++] = startIdx;
        while (qHead < qTail)
        {
            int cur = queue[qHead++];
            int nd = dist[cur] + 1;
            int cx = cur % w;
            int cy = cur / w;
            for (int d = 0; d < 4; d++)
            {
                int nx = cx + Dirs4[d].X;
                int ny = cy + Dirs4[d].Y;
                if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                {
                    continue;
                }
                int ni = ny * w + nx;
                if (ni == targetIdx)
                {
                    return nd;
                }
                if (dist[ni] >= 0 || blocked[ni])
                {
                    continue;
                }
                if (trailIdxArr[ni] >= 0 && trailIdxArr[ni] < prefixExclusive)
                {
                    continue;
                }
                dist[ni] = nd;
                queue[qTail++] = ni;
            }
        }
        return -1;
    }

    private static string InferTopologyTag(LevelSpec spec)
    {
        if (spec.Tags != null)
        {
            foreach (string t in spec.Tags)
            {
                if (t is "ring_island" or "twin_chamber" or "pocket_corridor" or "cluster_pillar")
                {
                    return t;
                }
            }
        }
        if (!string.IsNullOrEmpty(spec.ParamSignature))
        {
            int bar = spec.ParamSignature.IndexOf('|');
            if (bar > 0)
            {
                return spec.ParamSignature.Substring(0, bar);
            }
        }
        return spec.Name ?? "";
    }

    /// <summary>
    /// 档位无关的绝对 0–100 身体×花丛难度分（对齐 GameManager._score_tier：
    /// &lt;35 Easy / 35–47 Normal / 48–59 Hard / &gt;=60 Expert，标定自 14 关实测人工评分）。
    /// 反白给封顶：GreedyPassedCount &gt;= 2 封顶 34（Easy），== 1 封顶 45（Normal）；
    /// 遮挡回合上限 14 防刷盾，叠加非最近食物陷阱、大截断与紧度压力。
    /// </summary>
    public static int ComputeAbsoluteScore(FlowerEvolutionMetrics m)
    {
        if (m == null)
        {
            return 10;
        }
        int steps = Math.Max(0, m.Steps);
        int shieldTurns = Math.Max(0, m.ShieldCellTurns);
        int cuts = Math.Max(0, m.Cuts);
        int maxCut = Math.Max(0, m.MaxCutLen);
        int tight = Math.Max(0, m.TightMechs);
        int active = Math.Max(0, m.ActiveMechs);
        int deadFoods = Math.Max(0, m.DeadFoods);

        double stepTerm = 0.85 * Math.Max(0, Math.Min(steps, 48) - 6);

        double shieldTerm;
        bool shieldNec = m.ShieldNecessary || m.ShieldHardRequired;
        int cappedShield = Math.Min(shieldTurns, 14);
        if (m.ShieldHardRequired)
        {
            shieldTerm = Math.Max(2.0,
                0.5 + 4.8 * Math.Sqrt(Math.Max(0, cappedShield - 1)));
        }
        else if (shieldNec)
        {
            shieldTerm = Math.Max(1.5,
                0.5 + 3.1 * Math.Sqrt(Math.Max(0, cappedShield - 1)));
        }
        else
        {
            shieldTerm = 1.0 * Math.Sqrt(Math.Min(shieldTurns, 12));
        }

        double cutTerm = (m.NoCutBlocked ? 2.0 : 0.0)
            + (m.ShortCutBlocked ? 7.5 : 0.0)
            + 6.6 * Math.Log(Math.Max(1, Math.Min(maxCut, 16)))
            + 1.6 * Math.Sqrt(Math.Min(cuts, 12));

        double orderTerm = m.FirstFoodNonNearest ? 7.5 : 0.0;
        double mechTerm = 0.7 * Math.Min(tight, 4) + 0.4 * Math.Min(active, 4);

        double compressionTerm = m.StaticDist > 0
            ? Math.Clamp((double)steps / m.StaticDist - 1.0, 0.0, 2.5) * 1.1
            : 0.0;

        double deadPenalty = deadFoods > 1 ? (deadFoods - 1) * 2.5 : 0.0;

        double greedyTerm = m.GreedyPassedCount == 0
            ? 2.0
            : (m.GreedyPassedCount == 1 ? -3.0 : -6.0);
        // 紧迫无沉睡花的反贪心关卡（所有花 initial_level >= -3 且至少 1 朵 >= -2）获得真压力加分
        double urgentAntiGreedy = m.GreedyPassedCount == 0
            && m.UrgentMechs >= 1
            && m.MinInitialMechLevel >= -3
            ? 4.0
            : 0.0;
        // 沉睡花 + 超大身长预算但无大环切（旧版走廊堆长蛇模式）小幅折减
        double bloatPenalty = m.MinInitialMechLevel <= -4
            && m.InitialBodyBudget >= 14
            && m.MaxCutLen < 5
            ? 4.5
            : 0.0;
        int maxCap = m.GreedyPassedCount >= 2 ? 34 : (m.GreedyPassedCount == 1 ? 45 : 98);

        double raw = 8.0 + stepTerm + shieldTerm + cutTerm + orderTerm
            + mechTerm + compressionTerm + greedyTerm + urgentAntiGreedy
            - deadPenalty - bloatPenalty;
        return Math.Clamp((int)Math.Round(raw, MidpointRounding.AwayFromZero), 10, maxCap);
    }

    private static int ComputeQualityScore(FlowerEvolutionMetrics m)
    {
        if (m == null)
        {
            return 40;
        }
        double q = 40.0
            + (m.GreedyPassedCount == 0 ? 16.0 : m.GreedyPassedCount == 1 ? 0.0 : -14.0)
            + (m.ShieldHardRequired ? 16.0 : m.ShieldNecessary ? 9.0 : 0.0)
            + (m.FirstFoodNonNearest ? 8.0 : 0.0)
            + (m.NoCutBlocked ? 8.0 : 0.0)
            + (m.ShortCutBlocked ? 9.0 : m.MaxCutLen >= 3 ? 6.0 : 0.0)
            + Math.Min(Math.Max(0, m.TightMechs), 3) * 3.5
            + (m.DeadFoods == 0 ? 5.0 : m.DeadFoods > 1 ? -(m.DeadFoods - 1) * 8.0 : 0.0);
        return Math.Clamp((int)Math.Round(q, MidpointRounding.AwayFromZero), 15, 99);
    }

    private static CompactTopologyKind[] BuildTopologyOrder(string tier, DeterministicRng rng)
    {
        if (tier is "hard" or "expert")
        {
            var preferred = new[]
            {
                CompactTopologyKind.TwinChamber,
                CompactTopologyKind.RingIsland,
            };
            var secondary = new[]
            {
                CompactTopologyKind.ClusterPillar,
                CompactTopologyKind.PocketCorridor,
            };
            rng.Shuffle(preferred);
            rng.Shuffle(secondary);
            return rng.NextInt(100) < 70
                ? new[] { preferred[0], preferred[1], secondary[0], secondary[1] }
                : new[] { preferred[0], secondary[0], preferred[1], secondary[1] };
        }
        var order = new CompactTopologyKind[AllTopologies.Length];
        Array.Copy(AllTopologies, order, AllTopologies.Length);
        rng.Shuffle(order);
        return order;
    }

    private static bool IsNearAnyMech(Cell cell, List<Cell> mechCenters, int maxManhattan)
    {
        for (int i = 0; i < mechCenters.Count; i++)
        {
            Cell mc = mechCenters[i];
            if (Math.Abs(cell.X - mc.X) + Math.Abs(cell.Y - mc.Y) <= maxManhattan)
            {
                return true;
            }
        }
        return false;
    }

    private static bool IsAdjacentToSet(Cell cell, HashSet<Cell> set)
    {
        for (int i = 0; i < Dirs4.Length; i++)
        {
            if (set.Contains(cell + Dirs4[i]))
            {
                return true;
            }
        }
        return false;
    }

    private static bool FastReplayPasses(RuleState state, LevelSpec spec, string route)
    {
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();
        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                return false;
            }
            RuleState.StepOutcome o = state.StepCore(dir);
            if (!o.Accepted)
            {
                return false;
            }
            if (o.Won && i != route.Length - 1)
            {
                return false;
            }
            if (o.DeadlockMsg.Length > 0 && !o.Won)
            {
                return false;
            }
        }
        return state.Head.Equals(spec.Goal);
    }

    private static bool IsSpecValid(LevelSpec spec)
    {
        if (spec == null || spec.Floor.Count == 0 || spec.Spawn.Equals(spec.Goal))
        {
            return false;
        }
        var floorSet = new HashSet<Cell>(spec.Floor);
        var obstacleSet = new HashSet<Cell>(spec.Obstacles);
        if (!floorSet.Contains(spec.Spawn) || obstacleSet.Contains(spec.Spawn))
        {
            return false;
        }
        if (!floorSet.Contains(spec.Goal) || obstacleSet.Contains(spec.Goal))
        {
            return false;
        }
        var foodSet = new HashSet<Cell>();
        foreach (Cell f in spec.Foods)
        {
            if (!floorSet.Contains(f) || obstacleSet.Contains(f)
                || f.Equals(spec.Spawn) || f.Equals(spec.Goal) || !foodSet.Add(f))
            {
                return false;
            }
        }
        var mechSet = new HashSet<Cell>();
        foreach (Cell mc in spec.MechCenters)
        {
            if (!floorSet.Contains(mc) || mc.Equals(spec.Spawn) || mc.Equals(spec.Goal)
                || foodSet.Contains(mc) || !mechSet.Add(mc))
            {
                return false;
            }
        }
        if (spec.MechInitialLevels.Count != spec.MechCenters.Count)
        {
            return false;
        }
        return CountCoverCells(spec) <= MaxCoverCells;
    }

    private static void SanitizeSpec(LevelSpec spec, TierProfile profile)
    {
        spec.FoodLenGain = Math.Clamp(spec.FoodLenGain, 2, 5);
        while (spec.MechInitialLevels.Count < spec.MechCenters.Count)
        {
            spec.MechInitialLevels.Add(-2);
        }
        while (spec.MechInitialLevels.Count > spec.MechCenters.Count)
        {
            spec.MechInitialLevels.RemoveAt(spec.MechInitialLevels.Count - 1);
        }
        for (int i = 0; i < spec.MechInitialLevels.Count; i++)
        {
            spec.MechInitialLevels[i] = Math.Clamp(
                spec.MechInitialLevels[i],
                MinMechInitialLevel,
                Math.Min(MaxMechInitialLevel, spec.MechanismCap));
        }
        while (spec.MechCenters.Count > profile.MaxMechs)
        {
            int last = spec.MechCenters.Count - 1;
            spec.MechCenters.RemoveAt(last);
            spec.MechInitialLevels.RemoveAt(last);
        }
        while (spec.MechCenters.Count > 0 && CountCoverCells(spec) > MaxCoverCells)
        {
            int last = spec.MechCenters.Count - 1;
            spec.MechCenters.RemoveAt(last);
            spec.MechInitialLevels.RemoveAt(last);
        }
    }

    private static int CountCoverCells(LevelSpec spec)
    {
        if (spec.MechCenters.Count == 0)
        {
            return 0;
        }
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
        var floorSet = new HashSet<Cell>(spec.Floor);
        var covered = new HashSet<Cell>();
        foreach (Cell center in spec.MechCenters)
        {
            for (int dy = -2; dy <= 2; dy++)
            {
                for (int dx = -2; dx <= 2; dx++)
                {
                    Cell c = new(center.X + dx, center.Y + dy);
                    if (c.Equals(spec.Spawn) || c.Equals(spec.Goal) || !floorSet.Contains(c))
                    {
                        continue;
                    }
                    if (MechanicShapes.CoverLevel(new Cell(dx, dy)) <= cap)
                    {
                        covered.Add(c);
                    }
                }
            }
        }
        return covered.Count;
    }

    private static int ComputeStaticDist(LevelSpec spec)
    {
        var walkable = BuildWalkableSet(spec);
        if (!walkable.Contains(spec.Spawn) || !walkable.Contains(spec.Goal))
        {
            return 0;
        }
        if (spec.Spawn.Equals(spec.Goal))
        {
            return 0;
        }
        var visited = new HashSet<Cell> { spec.Spawn };
        var q = new Queue<(Cell Cell, int Dist)>();
        q.Enqueue((spec.Spawn, 0));
        while (q.Count > 0)
        {
            (Cell cur, int dist) = q.Dequeue();
            foreach (Cell d in Dirs4)
            {
                Cell n = cur + d;
                if (n.Equals(spec.Goal))
                {
                    return dist + 1;
                }
                if (walkable.Contains(n) && visited.Add(n))
                {
                    q.Enqueue((n, dist + 1));
                }
            }
        }
        return 0;
    }

    private static int CountWalkable(LevelSpec spec)
    {
        var obs = new HashSet<Cell>(spec.Obstacles);
        int count = 0;
        foreach (Cell c in spec.Floor)
        {
            if (!obs.Contains(c))
            {
                count++;
            }
        }
        return count;
    }

    private static HashSet<Cell> BuildWalkableSet(LevelSpec spec)
    {
        var obs = new HashSet<Cell>(spec.Obstacles);
        var walkable = new HashSet<Cell>(spec.Floor.Count);
        foreach (Cell c in spec.Floor)
        {
            if (!obs.Contains(c))
            {
                walkable.Add(c);
            }
        }
        return walkable;
    }

    private static int WalkableDegree(Cell c, HashSet<Cell> walkable)
    {
        int deg = 0;
        foreach (Cell d in Dirs4)
        {
            if (walkable.Contains(c + d))
            {
                deg++;
            }
        }
        return deg;
    }

    private static bool CreatesOpen3x3(
        Cell cell, HashSet<Cell> floorSet, HashSet<Cell> obstacleSet)
    {
        for (int oy = cell.Y - 2; oy <= cell.Y; oy++)
        {
            for (int ox = cell.X - 2; ox <= cell.X; ox++)
            {
                bool allOpen = true;
                for (int dy = 0; dy < 3 && allOpen; dy++)
                {
                    for (int dx = 0; dx < 3; dx++)
                    {
                        Cell p = new(ox + dx, oy + dy);
                        if (!floorSet.Contains(p) || obstacleSet.Contains(p))
                        {
                            allOpen = false;
                            break;
                        }
                    }
                }
                if (allOpen)
                {
                    return true;
                }
            }
        }
        return false;
    }

    private static int PickMechPreferInactive(
        LevelSpec spec, RouteTrace trace, DeterministicRng rng)
    {
        var inactive = new List<int>();
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            if (!trace.ActiveMechIndices.Contains(i))
            {
                inactive.Add(i);
            }
        }
        if (inactive.Count > 0 && rng.NextInt(100) < 70)
        {
            return inactive[rng.NextInt(inactive.Count)];
        }
        return rng.NextInt(spec.MechCenters.Count);
    }

    private static (Cell TargetCell, int ArriveStep) PickMidRouteTarget(
        RouteTrace trace, LevelSpec spec, DeterministicRng rng, HashSet<Cell> avoidNearPath = null)
    {
        if (trace.Heads.Count <= 2)
        {
            return (spec.Spawn, 1);
        }
        int last = trace.Heads.Count - 1;
        int lo = Math.Max(1, last / 5);
        int hi = Math.Max(lo, last * 4 / 5);

        // 采样 4 个中段步序，优先选窄通道（度数 ≤ 2）且身长已铺开的格；必要时避开静态最短主走廊
        var walkable = BuildWalkableSet(spec);
        Cell bestCell = trace.Heads[Math.Clamp(last / 2, 1, last - 1)];
        int bestStep = Math.Clamp(last / 2, 1, last - 1);
        int bestScore = int.MinValue;

        for (int s = 0; s < 5; s++)
        {
            int step = lo + rng.NextInt(hi - lo + 1);
            Cell cell = trace.Heads[step];
            if (cell.Equals(spec.Spawn) || cell.Equals(spec.Goal))
            {
                continue;
            }
            int deg = WalkableDegree(cell, walkable);
            int trailLen = step < trace.TrailLens.Count ? trace.TrailLens[step] : 1;
            int sc = (4 - deg) * 4 + Math.Min(trailLen, 8);
            if (avoidNearPath != null && avoidNearPath.Contains(cell))
            {
                sc -= 10;
            }
            if (sc > bestScore)
            {
                bestScore = sc;
                bestCell = cell;
                bestStep = step;
            }
        }
        return (bestCell, bestStep);
    }

    private static HashSet<Cell> ComputeStaticShortestPath(LevelSpec spec)
    {
        var pathSet = new HashSet<Cell>();
        var walkable = BuildWalkableSet(spec);
        if (!walkable.Contains(spec.Spawn) || !walkable.Contains(spec.Goal))
        {
            return pathSet;
        }
        var parent = new Dictionary<Cell, Cell>();
        var visited = new HashSet<Cell> { spec.Spawn };
        var q = new Queue<Cell>();
        q.Enqueue(spec.Spawn);
        bool found = false;
        while (q.Count > 0)
        {
            Cell cur = q.Dequeue();
            if (cur.Equals(spec.Goal))
            {
                found = true;
                break;
            }
            foreach (Cell d in Dirs4)
            {
                Cell n = cur + d;
                if (walkable.Contains(n) && visited.Add(n))
                {
                    parent[n] = cur;
                    q.Enqueue(n);
                }
            }
        }
        if (!found)
        {
            return pathSet;
        }
        Cell p = spec.Goal;
        pathSet.Add(p);
        while (parent.TryGetValue(p, out Cell prev))
        {
            p = prev;
            pathSet.Add(p);
        }
        return pathSet;
    }

    private static int CountMechsNearPath(LevelSpec spec, HashSet<Cell> pathSet, int excludeMechIdx)
    {
        if (pathSet == null || pathSet.Count == 0)
        {
            return 0;
        }
        int count = 0;
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            if (i == excludeMechIdx)
            {
                continue;
            }
            if (IsNearSet(spec.MechCenters[i], pathSet, 1))
            {
                count++;
            }
        }
        return count;
    }

    private static bool IsNearSet(Cell cell, HashSet<Cell> set, int maxManhattan)
    {
        if (set == null || set.Count == 0)
        {
            return false;
        }
        if (set.Contains(cell))
        {
            return true;
        }
        if (maxManhattan <= 0)
        {
            return false;
        }
        for (int i = 0; i < Dirs4.Length; i++)
        {
            if (set.Contains(cell + Dirs4[i]))
            {
                return true;
            }
        }
        return false;
    }

    private static List<Cell> FilterNotNearSet(List<Cell> cells, HashSet<Cell> set, int maxManhattan)
    {
        var outList = new List<Cell>(cells.Count);
        for (int i = 0; i < cells.Count; i++)
        {
            if (!IsNearSet(cells[i], set, maxManhattan))
            {
                outList.Add(cells[i]);
            }
        }
        return outList;
    }

    private static HashSet<Cell> BuildMechForbiddenSet(LevelSpec spec, int excludeMechIdx)
    {
        var forbidden = new HashSet<Cell>(spec.Foods)
        {
            spec.Spawn,
            spec.Goal,
        };
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            if (i != excludeMechIdx)
            {
                forbidden.Add(spec.MechCenters[i]);
            }
        }
        return forbidden;
    }

    private static List<Cell> CollectValidMechNeighbors(
        Cell center, int minDist, int maxDist, HashSet<Cell> floorSet, HashSet<Cell> forbidden)
    {
        var list = new List<Cell>();
        for (int dy = -maxDist; dy <= maxDist; dy++)
        {
            for (int dx = -maxDist; dx <= maxDist; dx++)
            {
                int d = Math.Abs(dx) + Math.Abs(dy);
                if (d < minDist || d > maxDist)
                {
                    continue;
                }
                Cell c = new(center.X + dx, center.Y + dy);
                if (floorSet.Contains(c) && !forbidden.Contains(c))
                {
                    list.Add(c);
                }
            }
        }
        return list;
    }

    private static LevelSpec CloneSpec(LevelSpec src)
    {
        var clone = new LevelSpec
        {
            SchemaVersion = src.SchemaVersion,
            GeneratorVersion = src.GeneratorVersion,
            Seed = src.Seed,
            LevelId = src.LevelId,
            Name = src.Name,
            Tier = src.Tier,
            Origin = src.Origin,
            Width = src.Width,
            Height = src.Height,
            Spawn = src.Spawn,
            Goal = src.Goal,
            InitialMaxLen = src.InitialMaxLen,
            FoodLenGain = src.FoodLenGain,
            GrowthInterval = src.GrowthInterval,
            MechanismCap = src.MechanismCap,
            TargetSteps = src.TargetSteps,
            GenerationSource = src.GenerationSource,
            BudgetUnits = src.BudgetUnits,
            ParamSignature = src.ParamSignature,
        };
        clone.Floor.AddRange(src.Floor);
        clone.Obstacles.AddRange(src.Obstacles);
        clone.Foods.AddRange(src.Foods);
        clone.MechCenters.AddRange(src.MechCenters);
        clone.MechInitialLevels.AddRange(src.MechInitialLevels);
        clone.Tags.AddRange(src.Tags);
        foreach (KeyValuePair<string, string> kv in src.TagEvidence)
        {
            clone.TagEvidence[kv.Key] = kv.Value;
        }
        return clone;
    }

    private static FlowerEvolutionMetrics CloneMetrics(FlowerEvolutionMetrics m)
    {
        return new FlowerEvolutionMetrics
        {
            Topology = m.Topology,
            Steps = m.Steps,
            StaticDist = m.StaticDist,
            WalkableCells = m.WalkableCells,
            Cuts = m.Cuts,
            MaxCutLen = m.MaxCutLen,
            ShieldCellTurns = m.ShieldCellTurns,
            ShieldPulses = m.ShieldPulses,
            NearMissPulses = m.NearMissPulses,
            ShieldNecessary = m.ShieldNecessary,
            ShieldHardRequired = m.ShieldHardRequired,
            NoCutBlocked = m.NoCutBlocked,
            ShortCutBlocked = m.ShortCutBlocked,
            ActiveMechs = m.ActiveMechs,
            TightMechs = m.TightMechs,
            DeadFoods = m.DeadFoods,
            GreedyPassedCount = m.GreedyPassedCount,
            FirstFoodNonNearest = m.FirstFoodNonNearest,
            MinInitialMechLevel = m.MinInitialMechLevel,
            UrgentMechs = m.UrgentMechs,
            InitialBodyBudget = m.InitialBodyBudget,
            Fitness = m.Fitness,
            Evaluations = m.Evaluations,
            AcceptedMutations = m.AcceptedMutations,
            ElapsedMs = m.ElapsedMs,
            CoreHash = m.CoreHash,
        };
    }

    /// <summary>确定性核心结构哈希（不含 seed / name / level_id），用于去重审计。</summary>
    private static string ComputeCoreHash(LevelSpec spec)
    {
        var sb = new StringBuilder(512);
        sb.Append("S:").Append(spec.Spawn.X).Append(',').Append(spec.Spawn.Y);
        sb.Append("|E:").Append(spec.Goal.X).Append(',').Append(spec.Goal.Y);
        sb.Append("|P:").Append(spec.InitialMaxLen)
            .Append(',').Append(spec.FoodLenGain)
            .Append(',').Append(spec.GrowthInterval)
            .Append(',').Append(spec.MechanismCap);

        AppendSortedCells(sb, "|F:", spec.Floor);
        AppendSortedCells(sb, "|O:", spec.Obstacles);
        AppendSortedCells(sb, "|D:", spec.Foods);

        var mechs = new List<(int Y, int X, int Level)>(spec.MechCenters.Count);
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            Cell mc = spec.MechCenters[i];
            int lv = i < spec.MechInitialLevels.Count ? spec.MechInitialLevels[i] : 0;
            mechs.Add((mc.Y, mc.X, lv));
        }
        mechs.Sort();
        sb.Append("|M:");
        for (int i = 0; i < mechs.Count; i++)
        {
            if (i > 0)
            {
                sb.Append(';');
            }
            sb.Append(mechs[i].X).Append(',').Append(mechs[i].Y).Append('@').Append(mechs[i].Level);
        }

        byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes(sb.ToString()));
        var hex = new StringBuilder(16);
        for (int i = 0; i < 8; i++)
        {
            hex.Append(hash[i].ToString("x2"));
        }
        return hex.ToString();
    }

    private static void AppendSortedCells(StringBuilder sb, string prefix, List<Cell> cells)
    {
        var sorted = new List<Cell>(cells);
        sorted.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));
        sb.Append(prefix);
        for (int i = 0; i < sorted.Count; i++)
        {
            if (i > 0)
            {
                sb.Append(';');
            }
            sb.Append(sorted[i].X).Append(',').Append(sorted[i].Y);
        }
    }

    private static ulong MixSeed(long seed, string tier)
    {
        ulong h = unchecked((ulong)seed) ^ 0x9E3779B97F4A7C15UL;
        foreach (char ch in tier)
        {
            h = (h ^ ch) * 0x100000001B3UL;
        }
        h ^= h >> 30;
        h *= 0xBF58476D1CE4E5B9UL;
        h ^= h >> 27;
        h *= 0x94D049BB133111EBUL;
        h ^= h >> 31;
        return h == 0 ? 1UL : h;
    }

    private static Cell DirForChar(char ch)
    {
        return ch switch
        {
            'A' => new Cell(-1, 0),
            'D' => new Cell(1, 0),
            'W' => new Cell(0, -1),
            'S' => new Cell(0, 1),
            _ => Cell.Zero,
        };
    }
}
