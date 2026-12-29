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
    public int ActId = 1;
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
    public bool GreedyEvaluated = true;
    public int LowTurnProbePassed;     // 0..2: read-only low-turn/no-cut diagnostic probes
    public bool NoCutHardRequired;     // MaxCutCells=0 -> UNSOLVABLE
    public bool ShortCutHardRequired;  // MaxCutCells=1 -> UNSOLVABLE
    public string NoCutStatus = "";
    public int NoCutCounterexampleSteps = -1;
    public string NoCutCounterexampleRoute = "";
    public string NoShieldStatus = "";
    public int NoShieldCounterexampleSteps = -1;
    public string NoShieldCounterexampleRoute = "";
    public bool FirstFoodNonNearest;   // optimal route eats a strictly farther food from Spawn first
    public int MinInitialMechLevel;    // minimum initial_level across mechanisms (0 if none)
    public int UrgentMechs;            // count of mechanisms with initial_level >= -2
    public int InitialBodyBudget;      // InitialMaxLen + FoodLenGain (0 if unspecified)
    public int WiltingCount;
    public int WiltingBlocks;
    public int WiltingStepped;
    public int WiltingPreservedThenStepped;
    public bool WiltingNecessary;
    public bool WiltingHardRequired;
    public bool WiltingPreserveProven;
    public int TriggeredCount;
    public int ActiveTriggeredCount;
    public int TriggeredActivated;
    public int TriggeredBloomCells;
    public int TriggeredBodyHole;
    public bool TriggeredNecessary;
    public bool A1BodyHoleProven;
    public bool A1PrecollectProven;
    public int DoorCount;
    public int KeyCount;
    public int DoorsUnlocked;
    public int DoorsCrossed;
    public int KeysCollected;
    public bool DoorNecessary;
    public bool LockedDoorBlockProven;
    public bool DelayedUnlockProven;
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
        public HashSet<Cell> ActiveWiltingCells = new();
        public HashSet<int> ActiveTriggeredIndices = new();
        public HashSet<Cell> CollectedKeyCells = new();
        public HashSet<Cell> CrossedDoorCells = new();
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

    private readonly struct MechanicLoadout
    {
        public static readonly MechanicLoadout None = default;

        public readonly bool UseB;
        public readonly bool UseA1;
        public readonly bool UseC;

        public int NewCount => (UseB ? 1 : 0) + (UseA1 ? 1 : 0) + (UseC ? 1 : 0);
        public bool IsCombo => NewCount >= 2;

        public MechanicLoadout(bool useB, bool useA1, bool useC)
        {
            UseB = useB;
            UseA1 = useA1;
            UseC = useC;
        }
    }

    /// <summary>
    /// 按 (actId, tier, rng) 在 restart 循环前一次性确定性采样本关机制组合。
    /// 同一 (seed, tier, actId) 所有 restart 共享同一 loadout，确保按难度软范围递进混搭且公平竞争。
    /// </summary>
    private static MechanicLoadout ResolveMechanicLoadout(int actId, string tier, DeterministicRng rng)
    {
        string t = (tier ?? "normal").ToLowerInvariant();
        if (actId == 1)
        {
            return MechanicLoadout.None;
        }
        if (actId == 2)
        {
            return new MechanicLoadout(useB: true, useA1: false, useC: false);
        }
        if (actId == 3)
        {
            int r = rng.NextInt(100);
            return t switch
            {
                "easy" => r < 70 ? new(false, true, false) : r < 85 ? new(true, false, false) : new(true, true, false),
                "normal" => r < 50 ? new(false, true, false) : r < 60 ? new(true, false, false) : new(true, true, false),
                "hard" => r < 30 ? new(false, true, false) : r < 35 ? new(true, false, false) : new(true, true, false),
                _ => r < 20 ? new(false, true, false) : new(true, true, false),
            };
        }
        if (actId == 4)
        {
            int r = rng.NextInt(100);
            if (t == "easy")
            {
                if (r < 55) return new(false, false, true);
                if (r < 65) return new(false, true, false);
                if (r < 75) return new(true, false, false);
                return rng.NextInt(2) == 0 ? new(true, false, true) : new(false, true, true);
            }
            if (t == "normal")
            {
                if (r < 30) return new(false, false, true);
                if (r < 38) return new(false, true, false);
                if (r < 45) return new(true, false, false);
                if (r < 90) return rng.NextInt(2) == 0 ? new(true, false, true) : new(false, true, true);
                return new(true, true, true);
            }
            if (t == "hard")
            {
                if (r < 20) return new(false, false, true);
                if (r < 70)
                {
                    int p = rng.NextInt(100);
                    return p < 40 ? new(true, false, true) : p < 80 ? new(false, true, true) : new(true, true, false);
                }
                return new(true, true, true);
            }
            if (r < 15) return new(false, false, true);
            if (r < 55)
            {
                int p = rng.NextInt(100);
                return p < 40 ? new(true, false, true) : p < 80 ? new(false, true, true) : new(true, true, false);
            }
            return new(true, true, true);
        }

        // actId == 0：自由随机全混搭（机制池 {B, A1, C} 均匀无章节偏向，4 档软范围递进）
        int roll = rng.NextInt(100);
        int count = t switch
        {
            "easy" => roll < 15 ? 0 : roll < 75 ? 1 : 2,
            "normal" => roll < 8 ? 0 : roll < 50 ? 1 : roll < 88 ? 2 : 3,
            "hard" => roll < 5 ? 0 : roll < 30 ? 1 : roll < 75 ? 2 : 3,
            _ => roll < 5 ? 0 : roll < 20 ? 1 : roll < 55 ? 2 : 3,
        };
        if (count == 0) return MechanicLoadout.None;
        if (count == 3) return new(true, true, true);
        var pool = new[] { 0, 1, 2 };
        rng.Shuffle(pool);
        bool b = false, a1 = false, c = false;
        for (int i = 0; i < count; i++)
        {
            if (pool[i] == 0) b = true;
            else if (pool[i] == 1) a1 = true;
            else c = true;
        }
        return new(b, a1, c);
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
        var masterRng = new DeterministicRng(baseSeed ^ ((ulong)(options.ActId + 1) * 0xD6E8FEB86659FD93UL));
        MechanicLoadout loadout = ResolveMechanicLoadout(options.ActId, profile.Name, masterRng);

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
            // 骨架初始化顺序：C（门+钥匙）→ B（凋谢花，避开门/钥匙）→ A1（踩踏绽放，避开 B/门/钥匙，可瞄准食物/钥匙）
            if (loadout.UseC)
            {
                PlaceInitialKeyDoors(startSpec, profile, restartRng, loadout.IsCombo);
            }
            if (loadout.UseB)
            {
                PlaceInitialWiltingCells(startSpec, profile, restartRng, loadout.IsCombo);
            }
            if (loadout.UseA1)
            {
                PlaceInitialTriggeredBlooms(startSpec, profile, restartRng, loadout.IsCombo);
            }
            SanitizeSpec(startSpec, profile);

            EvalCandidate current = EnsureSolvableStart(
                startSpec, topologyTag, profile, options, loadout, state, solver,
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

                LevelSpec mutated = Mutate(current, profile, restartRng, loadout);
                if (mutated == null)
                {
                    continue;
                }

                bool allowCounterfactuals = !WallExpired() && !IsCancelled();
                EvalCandidate eval = EvaluateCandidate(
                    mutated, topologyTag, profile, options, loadout, state, solver,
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

        // 后处理简约剪枝：移除无作用花丛、多余死食物与无作用新机关（未取消且有余量时）
        if (!IsCancelled() && sw.Elapsed.TotalMilliseconds < maxWallMs + 1200.0)
        {
            winner = PruneWinner(
                winner, profile, options, loadout, state, solver, cancelled, ref totalEvaluations);
        }

        // 最终权威求解与路线重放验证
        FlowerEvolutionResult finalResult = FinalizeWinner(
            winner, seed, profile, options, loadout, state, solver, cancelled,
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
            $"|I={spec.GrowthInterval}|cap={spec.MechanismCap}|K={spec.MechCenters.Count}" +
            (spec.WiltingCells.Count > 0 ? $"|B={spec.WiltingCells.Count}" : "") +
            (spec.TriggeredBlooms.Count > 0 ? $"|A1={spec.TriggeredBlooms.Count}" : "") +
            (spec.Doors.Count > 0 ? $"|C={spec.Doors.Count}/{spec.Keys.Count}" : "");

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
        if (spec.WiltingCells.Count > 0)
        {
            tags.Add("wilting_bloom");
            if (evo.Metrics.WiltingNecessary || evo.Metrics.WiltingHardRequired)
            {
                tags.Add("wilting_required");
            }
            if (evo.Metrics.WiltingPreserveProven)
            {
                tags.Add("wilting_preserve");
            }
        }
        if (spec.TriggeredBlooms.Count > 0)
        {
            tags.Add("triggered_bloom");
            if (evo.Metrics.TriggeredNecessary)
            {
                tags.Add("triggered_required");
            }
            if (evo.Metrics.A1BodyHoleProven)
            {
                tags.Add("a1_body_hole");
            }
            if (evo.Metrics.A1PrecollectProven)
            {
                tags.Add("a1_precollect");
            }
        }
        if (spec.Doors.Count > 0)
        {
            tags.Add("key_door");
            if (evo.Metrics.DoorNecessary)
            {
                tags.Add("door_required");
            }
            if (evo.Metrics.LockedDoorBlockProven)
            {
                tags.Add("door_block_proven");
            }
            if (evo.Metrics.DelayedUnlockProven)
            {
                tags.Add("delayed_unlock");
            }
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
        if (spec.WiltingCells.Count > 0)
        {
            spec.TagEvidence["wilting"] =
                $"count={spec.WiltingCells.Count},blocks={evo.Metrics.WiltingBlocks},stepped={evo.Metrics.WiltingStepped},pres={evo.Metrics.WiltingPreservedThenStepped},nec={evo.Metrics.WiltingNecessary},hard={evo.Metrics.WiltingHardRequired},proven={evo.Metrics.WiltingPreserveProven}";
        }
        if (spec.TriggeredBlooms.Count > 0)
        {
            spec.TagEvidence["triggered"] =
                $"count={spec.TriggeredBlooms.Count},act={evo.Metrics.TriggeredActivated},cells={evo.Metrics.TriggeredBloomCells},hole={evo.Metrics.TriggeredBodyHole},nec={evo.Metrics.TriggeredNecessary},holeP={evo.Metrics.A1BodyHoleProven},preP={evo.Metrics.A1PrecollectProven}";
        }
        if (spec.Doors.Count > 0)
        {
            spec.TagEvidence["key_door"] =
                $"doors={spec.Doors.Count},keys={spec.Keys.Count},crossed={evo.Metrics.DoorsCrossed},keysCol={evo.Metrics.KeysCollected},nec={evo.Metrics.DoorNecessary},blkP={evo.Metrics.LockedDoorBlockProven},delP={evo.Metrics.DelayedUnlockProven}";
        }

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
        if (spec.WiltingCells.Count > 0)
        {
            metrics["evo_wilting_count"] = spec.WiltingCells.Count;
            metrics["evo_wilting_blocks"] = evo.Metrics.WiltingBlocks;
            metrics["evo_wilting_necessary"] = evo.Metrics.WiltingNecessary ? 1.0 : 0.0;
            metrics["evo_wilting_hard"] = evo.Metrics.WiltingHardRequired ? 1.0 : 0.0;
            metrics["evo_wilting_preserve_proven"] = evo.Metrics.WiltingPreserveProven ? 1.0 : 0.0;
        }
        if (spec.TriggeredBlooms.Count > 0)
        {
            metrics["evo_triggered_count"] = spec.TriggeredBlooms.Count;
            metrics["evo_triggered_activated"] = evo.Metrics.TriggeredActivated;
            metrics["evo_triggered_body_hole"] = evo.Metrics.TriggeredBodyHole;
            metrics["evo_triggered_necessary"] = evo.Metrics.TriggeredNecessary ? 1.0 : 0.0;
            metrics["evo_a1_hole_proven"] = evo.Metrics.A1BodyHoleProven ? 1.0 : 0.0;
            metrics["evo_a1_precollect_proven"] = evo.Metrics.A1PrecollectProven ? 1.0 : 0.0;
        }
        if (spec.Doors.Count > 0)
        {
            metrics["evo_door_count"] = spec.Doors.Count;
            metrics["evo_key_count"] = spec.Keys.Count;
            metrics["evo_doors_crossed"] = evo.Metrics.DoorsCrossed;
            metrics["evo_keys_collected"] = evo.Metrics.KeysCollected;
            metrics["evo_door_necessary"] = evo.Metrics.DoorNecessary ? 1.0 : 0.0;
            metrics["evo_door_block_proven"] = evo.Metrics.LockedDoorBlockProven ? 1.0 : 0.0;
            metrics["evo_delayed_unlock_proven"] = evo.Metrics.DelayedUnlockProven ? 1.0 : 0.0;
        }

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
            ActId = Math.Clamp(cfg.ActId, 0, 4),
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
