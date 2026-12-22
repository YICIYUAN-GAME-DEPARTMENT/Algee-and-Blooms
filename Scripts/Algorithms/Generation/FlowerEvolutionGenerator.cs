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
public static partial class FlowerEvolutionGenerator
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

    internal static AttemptResult RunAttempt(
        GeneratorConfig cfg, int targetSteps, int cand, int attempt,
        EvolutionBudgetMode mode = EvolutionBudgetMode.Fast,
        Func<bool> cancelled = null)
    {
        _ = targetSteps;
        GenerationTrace.Report("进化优化关卡");

        long effectiveSeed = cand == 0 && attempt == 0
            ? cfg.Seed
            : cfg.Seed ^ unchecked((long)((ulong)cand * 0x517CC1B727220A95UL
                + (ulong)attempt * 0x9E3779B97F4A7C15UL + 1UL));

        var opts = new FlowerEvolutionOptions
        {
            Mode = mode,
        };

        FlowerEvolutionResult evo = Generate(
            effectiveSeed, cfg.Difficulty, opts, cancelled ?? (() => GenerationTrace.Cancelled));
        if (!evo.Success || evo.Spec == null)
        {
            return new AttemptResult(
                false, null, string.IsNullOrEmpty(evo.Reason) ? "进化生成失败" : evo.Reason, 1.0);
        }

        GenerationResult gen = BuildGenerationResult(evo, cfg.Seed, cfg.Difficulty);
        if (!gen.Success || gen.Spec == null)
        {
            return new AttemptResult(false, null, gen.Reason, 1.0);
        }

        gen.Spec.LevelId = cfg.LevelIndex;
        double areaFactor = GenerationBudget.AreaFactor(gen.Spec.Width, gen.Spec.Height);
        return new AttemptResult(true, gen, "", areaFactor);
    }
}
