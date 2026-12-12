using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Tools;

/// <summary>
/// GeneratorBench — 生成器 headless 跑批（S0 基线工具）。
/// 运行：
///   godot --headless --path . res://tools/GeneratorBench.tscn -- \
///     --seeds=60 --tiers=easy,normal,hard --out=res://tests/fixtures/bench
/// 输出：
///   bench_gv{N}.json   逐 seed 确定性数据（键序固定、无时间戳，可 diff）
///   summary_gv{N}.json 汇总统计（含耗时，允许浮动）
/// `--seeds` 为**每个 tier** 的 seed 数；默认 3 tier × 60 = 180。
/// v6.1 存在性-only 模式：
///   godot --headless --path . res://tools/GeneratorBench.tscn -- \
///     --mode=existence --seeds=100 --families=OpenPath,FoodChain,ObstacleDetour,MechPulse
/// 输出 existence_gv{N}.json / existence_summary_gv{N}.json。
/// </summary>
public partial class GeneratorBench : Node
{
    private const int ScoringVersion = 2;
    // 长跑批时保持 C# RefCounted 脚本资源存活，避免原生脚本缓存被回收后
    // 在 new RuleState() / new ExactBfsSolver() 时触发 script.is_null()。
    private static Script _ruleStateScript;
    private static Script _exactSolverScript;
    private static readonly string[] TagNames =
    {
        "false_shortcut", "gate_sequence", "forced_truncation", "overshoot_return",
        "mirror_fork", "mutual_exclusion", "body_key", "last_gasp",
        "tight_budget", "no_mechanism", "dense_maze",
    };

    // 编辑器 F6 运行参数：没有命令行 --mode 时使用这些 Inspector 值。
    [Export] public string Mode { get; set; } = "abstract";
    [Export] public string Levels { get; set; } = "1-7";
    [Export] public int Seeds { get; set; } = 100;
    [Export] public string Tiers { get; set; } = "hard,expert";
    [Export] public string Generator { get; set; } = "motif";
    [Export] public string OutDir { get; set; } = "res://tests/fixtures/analysis";
    [Export] public int AnalysisNodes { get; set; } = 200_000;
    [Export] public int AnalysisRoutes { get; set; } = 64;
    [Export] public int AnalysisMs { get; set; } = 2_000;
    [Export] public int SolveNodes { get; set; } = 2_000_000;
    [Export] public string Model { get; set; } = "poisson";
    [Export] public int Width { get; set; }
    [Export] public int Height { get; set; }
    [Export] public int Candidates { get; set; } = 1;
    [Export] public int Attempts { get; set; } = 32;
    [Export] public int Search { get; set; } = 10;
    [Export] public string Budget { get; set; } = "unlimited";
    [Export] public int Genver { get; set; } = GenerationService.GeneratorVersion;
    [Export] public int Determinism { get; set; } = 1;
    [Export] public int Gate { get; set; } = 1;
    [Export] public int Adaptive { get; set; } = 1;
    [Export] public string Stage { get; set; } = "L6";
    [Export] public string Families { get; set; } = "OpenPath,FoodChain,ObstacleDetour,MechPulse";
    [Export] public int ExistBudget { get; set; } = 2_000_000;
    [Export] public int Score { get; set; }
    [Export] public int ScoreBudget { get; set; } = 4_000_000;

    public override void _Ready()
    {
        _ruleStateScript = GD.Load<Script>("res://Scripts/Algorithms/RuleState.cs");
        _exactSolverScript = GD.Load<Script>(
            "res://Scripts/Algorithms/Search/ExactBfsSolver.cs");
        Dictionary<string, string> args = ParseArgs(OS.GetCmdlineUserArgs());
        if (!args.ContainsKey("mode"))
        {
            args = EditorArgs();
            GD.Print("[GeneratorBench] 未检测到命令行 --mode，使用 Inspector 参数：" +
                $"mode={Mode} levels={Levels} seeds={Seeds} tiers={Tiers} generator={Generator}");
        }
        int seedsPerTier = GetInt(args, "seeds", 60);
        string[] tiers = GetString(args, "tiers", "easy,normal,hard")
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        string outDir = GetString(args, "out", "res://tests/fixtures/bench");
        int width = GetInt(args, "width", 0);
        int height = GetInt(args, "height", 0);
        int candidates = GetInt(args, "candidates", 1);
        int maxAttempts = GetInt(args, "attempts", 32);
        int searchAttempts = GetInt(args, "search", 10);
        string budgetName = GetString(args, "budget", "unlimited");
        GenerationBudget genBudget = budgetName is "unlimited" or "none"
            ? GenerationBudget.Unlimited()
            : GenerationBudget.For(GenerationBudget.ParseTier(budgetName));
        int genver = GetInt(args, "genver", GenerationService.GeneratorVersion);
        bool checkDeterminism = GetInt(args, "determinism", 1) != 0;
        bool gate = GetInt(args, "gate", 1) != 0;
        bool adaptive = GetInt(args, "adaptive", 1) != 0;
        string modelName = GetString(args, "model", "poisson");
        ObstacleModel obstacleModel = modelName switch
        {
            "blue_noise" or "blue" => ObstacleModel.BlueNoise,
            "noise_cluster" or "noise" => ObstacleModel.NoiseCluster,
            "wall_growth" or "wall" => ObstacleModel.WallGrowth,
            _ => ObstacleModel.PoissonCluster,
        };
        GeneratorModel genModel = GetString(args, "generator", "route_first") switch
        {
            "template" or "structured" => GeneratorModel.TemplateField,
            "physarum" or "flow" => GeneratorModel.Physarum,
            "portfolio" or "hybrid" or "auto" => GeneratorModel.Portfolio,
            "commitment" or "ring" => GeneratorModel.Commitment,
            "motif" or "motif_route" or "purpose" => GeneratorModel.MotifRoute,
            _ => GeneratorModel.RouteFirst,
        };

        string mode = GetString(args, "mode", "generate");
        if (mode is "abstract" or "analysis" or "v62")
        {
            RunAbstractBench(args, seedsPerTier, outDir, genver);
            return;
        }
        if (mode is "existence" or "exists" or "existence_only")
        {
            RunExistenceBench(args, seedsPerTier, outDir, genver);
            return;
        }
        if (mode is "commitment" or "commit")
        {
            RunCommitmentBench(args, seedsPerTier, outDir, genver);
            return;
        }

        if (tiers.Length == 0)
        {
            GD.PushError("GeneratorBench: --tiers 为空");
            GetTree().Quit(1);
            return;
        }

        var seedRows = new JsonArray();
        var timings = new List<double>();
        var perTier = new Dictionary<string, List<int>>();
        foreach (string tier in tiers)
        {
            perTier[tier] = new List<int>();
        }

        int ok = 0;
        int failed = 0;
        bool determinismOk = true;
        var sizeCounts = new Dictionary<string, int>(StringComparer.Ordinal);
        var tagCounts = new Dictionary<string, int>(StringComparer.Ordinal);
        var allScores = new List<int>();
        var targetDeltas = new List<int>();
        var targetTotals = new Dictionary<string, int>(StringComparer.Ordinal);
        var targetMisses = new Dictionary<string, int>(StringComparer.Ordinal);
        int targetMissCount = 0;
        var workUnits = new List<double>();
        var stepValues = new List<int>();
        int budgetAborted = 0;
        var reasonCounts = new Dictionary<string, int>(StringComparer.Ordinal);
        var sourceCounts = new Dictionary<string, int>(StringComparer.Ordinal);
        var routeSet = new HashSet<string>(StringComparer.Ordinal);
        var stepSet = new HashSet<int>();
        var specSet = new HashSet<string>(StringComparer.Ordinal);
        var endpointAgg = new Dictionary<string, EndpointAgg>(StringComparer.Ordinal);
        foreach (string tag in TagNames)
        {
            tagCounts[tag] = 0;
        }

        foreach (string tier in tiers)
        {
            int tierOk = 0;
            for (long seed = 1; seed <= seedsPerTier; seed++)
            {
                var cfg = new GeneratorConfig
                {
                    Seed = seed,
                    Width = width,
                    Height = height,
                    Difficulty = tier,
                    Candidates = candidates,
                    MaxAttempts = maxAttempts,
                    SearchAttempts = searchAttempts,
                    GeneratorModel = genModel,
                    ObstacleModel = obstacleModel,
                    LevelIndex = (int)(seed - 1),
                    EnableFairnessGate = gate,
                    AdaptiveBudget = adaptive,
                };

                var watch = Stopwatch.StartNew();
                var job = new GenerationJob(cfg, genBudget);
                GenerationResult result = job.RunToCompletion();
                watch.Stop();
                timings.Add(watch.Elapsed.TotalMilliseconds);
                foreach (KeyValuePair<string, int> rc in job.ReasonCounts)
                {
                    reasonCounts[rc.Key] = reasonCounts.TryGetValue(rc.Key, out int rn)
                        ? rn + rc.Value
                        : rc.Value;
                }

                var row = new JsonObject
                {
                    ["seed"] = seed,
                    ["tier"] = tier,
                    ["width"] = width,
                    ["height"] = height,
                };

                if (!result.Success)
                {
                    row["status"] = "gen_fail";
                    row["reason"] = result.Reason;
                    row["attempts_used"] = result.Attempts;
                    failed++;
                    seedRows.Add(row);
                    continue;
                }

                string specJson = result.Spec.ToJson();
                bool same = true;
                if (checkDeterminism)
                {
                    var secondCfg = new GeneratorConfig
                    {
                        Seed = seed,
                        Width = width,
                        Height = height,
                        Difficulty = tier,
                        Candidates = candidates,
                        MaxAttempts = maxAttempts,
                        SearchAttempts = searchAttempts,
                        GeneratorModel = genModel,
                        ObstacleModel = obstacleModel,
                        LevelIndex = (int)(seed - 1),
                        EnableFairnessGate = gate,
                        AdaptiveBudget = adaptive,
                    };
                    var secondJob = new GenerationJob(secondCfg, genBudget);
                    GenerationResult second = secondJob.RunToCompletion();
                    same = second.Success
                        && second.Spec.ToJson() == specJson
                        && second.Solution.Route == result.Solution.Route;
                }
                determinismOk &= same;

                bool replayOk = Replay(specJson, result.Solution.Route);
                row["status"] = replayOk ? "ok" : "replay_fail";
                row["width"] = result.Spec.Width;
                row["height"] = result.Spec.Height;
                row["schema_version"] = result.Spec.SchemaVersion;
                row["tier_label"] = result.Spec.Tier;
                row["generation_source"] = result.Spec.GenerationSource;
                row["param_signature"] = result.Spec.ParamSignature;
                row["target_steps"] = result.Spec.TargetSteps;
                row["attempts_used"] = result.Attempts;
                row["steps"] = result.Solution.Steps;
                row["floor_count"] = result.Spec.Floor.Count;
                row["food_count"] = result.Spec.Foods.Count;
                row["mech_count"] = result.Spec.MechCenters.Count;
                row["route"] = result.Solution.Route;
                row["metrics"] = MetricsToJson(result.Metrics);
                var tagsArr = new JsonArray();
                foreach (string tag in result.Spec.Tags)
                {
                    tagsArr.Add(tag);
                    tagCounts[tag] = tagCounts.TryGetValue(tag, out int tc) ? tc + 1 : 1;
                }
                row["tags"] = tagsArr;
                var evidenceObj = new JsonObject();
                foreach (KeyValuePair<string, string> kv in result.Spec.TagEvidence)
                {
                    evidenceObj[kv.Key] = kv.Value;
                }
                row["tag_evidence"] = evidenceObj;
                row["score"] = result.Score?.Difficulty ?? 0;
                row["quality"] = result.Score?.Quality ?? 0;
                row["target_steps"] = result.TargetSteps;
                row["target_delta"] = result.TargetDelta;
                row["target_miss"] = result.TargetMiss;
                row["archive_cells"] = result.ArchiveCells;
                row["budget_aborted"] = result.BudgetAborted;
                row["work_units"] = Round3(result.WorkUnits);
                row["ms"] = Round3(watch.Elapsed.TotalMilliseconds);
                row["spec_sha256"] = Sha256(specJson);
                row["deterministic"] = same;

                EndpointDiag diag = AnalyzeEndpoints(result.Spec, result.Solution.Route);
                row["spawn"] = new JsonArray(diag.Spawn.X, diag.Spawn.Y);
                row["goal"] = new JsonArray(diag.Goal.X, diag.Goal.Y);
                row["spawn_margin"] = diag.SpawnMargin;
                row["goal_margin"] = diag.GoalMargin;
                row["spawn_degree"] = diag.SpawnDegree;
                row["goal_degree"] = diag.GoalDegree;
                row["separation"] = diag.Separation;
                row["loop_rank"] = diag.LoopRank;
                row["choice_cells"] = diag.ChoiceCells;
                var decoyArr = new JsonArray();
                foreach (double offset in diag.DecoyOffsets)
                {
                    decoyArr.Add(Round3(offset));
                }
                row["decoy_offsets"] = decoyArr;

                if (replayOk)
                {
                    ok++;
                    tierOk++;
                    int score = result.Score?.Difficulty ?? 0;
                    perTier[tier].Add(score);
                    allScores.Add(score);
                    workUnits.Add(result.WorkUnits);
                    if (result.BudgetAborted)
                    {
                        budgetAborted++;
                    }
                    if (result.TargetSteps > 0)
                    {
                        targetDeltas.Add(result.TargetDelta);
                        targetTotals[tier] = targetTotals.TryGetValue(tier, out int tt) ? tt + 1 : 1;
                        if (result.TargetMiss)
                        {
                            targetMissCount++;
                            targetMisses[tier] = targetMisses.TryGetValue(tier, out int tm) ? tm + 1 : 1;
                        }
                    }
                    stepValues.Add(result.Solution.Steps);
                    routeSet.Add(result.Solution.Route);
                    stepSet.Add(result.Solution.Steps);
                    specSet.Add(Sha256(specJson));
                    if (!endpointAgg.TryGetValue(tier, out EndpointAgg agg))
                    {
                        agg = new EndpointAgg();
                        endpointAgg[tier] = agg;
                    }
                    agg.Add(diag);
                    string sizeKey = $"{result.Spec.Width}x{result.Spec.Height}";
                    sizeCounts[sizeKey] = sizeCounts.TryGetValue(sizeKey, out int sc) ? sc + 1 : 1;
                    string source = result.Spec.GenerationSource;
                    if (!string.IsNullOrEmpty(source))
                    {
                        sourceCounts[source] = sourceCounts.TryGetValue(source, out int src) ? src + 1 : 1;
                    }
                }
                else
                {
                    failed++;
                }
                seedRows.Add(row);
            }
            GD.Print($"[GeneratorBench] tier={tier} seeds={seedsPerTier} ok={tierOk} fail={seedsPerTier - tierOk}");
        }

        var bench = new JsonObject
        {
            ["meta"] = new JsonObject
            {
                ["generator_version"] = genver,
                ["scoring_version"] = ScoringVersion,
                ["seeds_per_tier"] = seedsPerTier,
                ["tiers"] = ToJsonArray(tiers),
                ["width"] = width,
                ["height"] = height,
                ["candidates"] = candidates,
                ["max_attempts"] = maxAttempts,
                ["search_attempts"] = searchAttempts,
                ["budget_tier"] = budgetName,
                ["generator"] = genModel.ToString(),
                ["model"] = modelName,
                ["gate"] = gate,
                ["adaptive"] = adaptive,
                ["determinism_checked"] = checkDeterminism,
            },
            ["seeds"] = seedRows,
        };

        var sortedTimings = new List<double>(timings);
        sortedTimings.Sort();
        double avg = Mean(sortedTimings);
        var summary = new JsonObject
        {
            ["generator_version"] = genver,
            ["scoring_version"] = ScoringVersion,
            ["seeds_per_tier"] = seedsPerTier,
            ["tiers"] = ToJsonArray(tiers),
            ["n"] = seedRows.Count,
            ["ok"] = ok,
            ["fail"] = failed,
            ["determinism_ok"] = determinismOk,
            ["ms"] = new JsonObject
            {
                ["avg"] = Round3(avg),
                ["p50"] = Round3(Percentile(sortedTimings, 0.50)),
                ["p95"] = Round3(Percentile(sortedTimings, 0.95)),
                ["max"] = Round3(sortedTimings.Count > 0 ? sortedTimings[^1] : 0),
            },
            ["per_tier"] = PerTierJson(perTier, seedsPerTier),
            ["score_hist"] = ScoreHistJson(perTier),
            ["score_hist5"] = ScoreHist5Json(allScores),
            ["score_stats"] = ScoreStatsJson(allScores),
            ["step_stats"] = StepStatsJson(stepValues),
            ["target"] = TargetJson(targetTotals, targetMisses, targetMissCount, targetDeltas),
            ["budget"] = BudgetJson(workUnits, budgetAborted),
            ["size_hist"] = SizeHistJson(sizeCounts),
            ["tag_coverage"] = TagCoverageJson(tagCounts, ok),
            ["fail_reasons"] = ReasonJson(reasonCounts),
            ["source_counts"] = SizeHistJson(sourceCounts),
            ["diversity"] = new JsonObject
            {
                ["unique_routes"] = routeSet.Count,
                ["unique_steps"] = stepSet.Count,
                ["unique_specs"] = specSet.Count,
            },
            ["endpoint_stats"] = EndpointStatsJson(endpointAgg),
            ["determinism_checked"] = checkDeterminism,
            ["budget_tier"] = budgetName,
            ["search_attempts"] = searchAttempts,
            ["adaptive"] = adaptive,
        };

        string benchPath = outDir.TrimEnd('/') + $"/bench_gv{genver}.json";
        string summaryPath = outDir.TrimEnd('/') + $"/summary_gv{genver}.json";
        WriteJson(benchPath, bench);
        WriteJson(summaryPath, summary);

        GD.Print($"[GeneratorBench] n={seedRows.Count} ok={ok} fail={failed} determinism={determinismOk}");
        GD.Print($"[GeneratorBench] diversity routes={routeSet.Count} steps={stepSet.Count} specs={specSet.Count}");
        GD.Print($"[GeneratorBench] ms avg={avg:F2} p50={Percentile(sortedTimings, 0.50):F2} " +
                 $"p95={Percentile(sortedTimings, 0.95):F2} max={(sortedTimings.Count > 0 ? sortedTimings[^1] : 0):F2}");
        if (allScores.Count > 0)
        {
            var stats = ScoreStats(allScores);
            GD.Print($"[GeneratorBench] score mean={stats.Mean:F1} median={stats.Median:F1} " +
                     $"sd={stats.StdDev:F1} skew={stats.Skew:F2} min={stats.Min} max={stats.Max} " +
                     $"mode5={stats.ModeBucket5}");
            ScoreStatsResult stepStats = ScoreStats(stepValues);
            GD.Print($"[GeneratorBench] steps min={stepStats.Min} median={stepStats.Median:F0} max={stepStats.Max}");
            GD.Print($"[GeneratorBench] target miss={targetMissCount / (double)Math.Max(1, targetDeltas.Count):P1} " +
                     $"mean_delta={(targetDeltas.Count > 0 ? targetDeltas.Sum() / (double)targetDeltas.Count : 0):F1}");
        }
        if (reasonCounts.Count > 0)
        {
            foreach (KeyValuePair<string, int> kv in reasonCounts.OrderByDescending(kv => kv.Value).Take(5))
            {
                GD.Print($"[GeneratorBench] fail_reason {kv.Key} x{kv.Value}");
            }
        }
        GD.Print($"[GeneratorBench] out={benchPath}");

        GetTree().Quit(failed == 0 && determinismOk ? 0 : 1);
    }

    /// <summary>
    /// v6.1 P0/P1 存在性-only 跑批：逐族逐 seed 生成结构，只过 Exists(L, Tmax)，
    /// 不求解路线、不计算证书 / 多重解 / band。
    /// </summary>
    private void RunExistenceBench(
        Dictionary<string, string> args, int seedsPerFamily, string outDir, int genver)
    {
        string familyArg = GetString(
            args, "families",
            "OpenPath,FoodChain,ObstacleDetour,MechPulse,FoodGate,LongBodyGate,RingForcedCut");
        bool checkDeterminism = GetInt(args, "determinism", 1) != 0;
        int budget = GetInt(args, "exist_budget", 2_000_000);
        bool scoreRoutes = GetInt(args, "score", 0) != 0;
        int scoreBudget = GetInt(args, "score_budget", 4_000_000);
        var families = new List<ExistenceFamily>();
        foreach (string raw in familyArg.Split(',',
            StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            if (!ExistenceFamilyGenerator.TryParseFamily(raw, out ExistenceFamily family))
            {
                GD.PushError($"GeneratorBench: 未知生成族 {raw}");
                GetTree().Quit(1);
                return;
            }
            if (!ExistenceFamilyGenerator.IsImplemented(family))
            {
                GD.PushError($"GeneratorBench: 族 {family} 尚未实现（P2）");
                GetTree().Quit(1);
                return;
            }
            families.Add(family);
        }
        if (families.Count == 0)
        {
            GD.PushError("GeneratorBench: --families 为空");
            GetTree().Quit(1);
            return;
        }

        var rows = new JsonArray();
        var timings = new List<double>();
        var existTimings = new List<double>();
        var stepsByFamily = new Dictionary<string, List<int>>(StringComparer.Ordinal);
        var bandsByFamily = new Dictionary<string, Dictionary<string, int>>(StringComparer.Ordinal);
        int ok = 0;
        int failed = 0;
        bool determinismOk = true;
        foreach (ExistenceFamily family in families)
        {
            int familyOk = 0;
            var steps = new List<int>();
            var bands = new Dictionary<string, int>(StringComparer.Ordinal);
            for (long seed = 1; seed <= seedsPerFamily; seed++)
            {
                var watch = Stopwatch.StartNew();
                FamilyGenerationResult result = ExistenceFamilyGenerator.Generate(
                    family, seed, new FamilyGenerationOptions { NodeBudget = budget });
                watch.Stop();
                timings.Add(watch.Elapsed.TotalMilliseconds);

                var row = new JsonObject
                {
                    ["family"] = family.ToString(),
                    ["seed"] = seed,
                    ["ms"] = Round3(watch.Elapsed.TotalMilliseconds),
                };
                if (!result.Success)
                {
                    row["status"] = "gen_fail";
                    row["attempts"] = result.Attempts;
                    row["tmax"] = result.Tmax;
                    row["reason"] = result.Reason;
                    if (result.LastSpec != null)
                    {
                        row["last_spec_json"] = result.LastSpec.ToJson();
                    }
                    failed++;
                    rows.Add(row);
                    continue;
                }

                string specJson = result.Spec.ToJson();
                bool same = true;
                if (checkDeterminism)
                {
                    FamilyGenerationResult second = ExistenceFamilyGenerator.Generate(
                        family, seed, new FamilyGenerationOptions { NodeBudget = budget });
                    same = second.Success && second.Spec.ToJson() == specJson;
                }
                determinismOk &= same;

                row["status"] = "ok";
                row["tmax"] = result.Tmax;
                row["existence_status"] = result.Existence?.Status ?? "unknown";
                row["steps"] = result.Existence?.Steps ?? -1;
                row["exist_ms"] = result.Existence?.ElapsedMs ?? 0;
                row["exist_states"] = result.Existence?.States ?? 0;
                row["exist_expanded"] = result.Existence?.Expanded ?? 0;
                row["attempts"] = result.Attempts;
                row["width"] = result.Spec.Width;
                row["height"] = result.Spec.Height;
                row["v"] = result.Spec.Floor.Count;
                row["foods"] = result.Spec.Foods.Count;
                row["obstacles"] = result.Spec.Obstacles.Count;
                row["mechs"] = result.Spec.MechCenters.Count;
                row["param_signature"] = result.Spec.ParamSignature;
                row["spec_sha256"] = Sha256(specJson);
                row["deterministic"] = same;
                if (scoreRoutes)
                {
                    var solveState = new RuleState();
                    solveState.Setup(result.Spec);
                    SearchReport solved = new ExactBfsSolver().SolveAStarReport(
                        solveState, scoreBudget, new SearchOptions());
                    string band = "unsolved";
                    double dFinal = 0;
                    int fc1 = 0;
                    int te2 = 0;
                    if (solved.Status == "SOLVABLE" && !string.IsNullOrEmpty(solved.Route))
                    {
                        V6Certificate cert = V6Scorer.Build(result.Spec, solved.Route,
                            new V6ScoringOptions
                            {
                                EnableMultiplicity = true,
                                MultiplicityNodeBudget = 120_000,
                                MultiplicityMaxCount = 1_000,
                                EnableShieldNecessity = false,
                                EnablePolicies = false,
                            });
                        band = cert.Band;
                        dFinal = cert.DFinal;
                        fc1 = cert.MaxForcedCut;
                        te2 = cert.TruncationEconomyGap;
                    }
                    row["band"] = band;
                    row["d_final"] = Round3(dFinal);
                    row["fc1"] = fc1;
                    row["te2"] = te2;
                    row["solve_steps"] = solved.Steps;
                    row["route"] = solved.Route;
                    row["spec_json"] = specJson;
                    bands[band] = bands.TryGetValue(band, out int bn) ? bn + 1 : 1;
                }
                existTimings.Add(result.Existence?.ElapsedMs ?? 0);
                steps.Add(result.Existence?.Steps ?? 0);
                ok++;
                familyOk++;
                rows.Add(row);
            }
            steps.Sort();
            stepsByFamily[family.ToString()] = steps;
            bandsByFamily[family.ToString()] = bands;
            string bandText = bands.Count > 0
                ? " bands=[" + string.Join(" ",
                    bands.OrderBy(kv => kv.Key, StringComparer.Ordinal)
                        .Select(kv => $"{kv.Key}:{kv.Value}")) + "]"
                : "";
            GD.Print($"[ExistenceBench] family={family} seeds={seedsPerFamily} " +
                $"ok={familyOk} fail={seedsPerFamily - familyOk}{bandText}");
        }

        var sorted = new List<double>(timings);
        sorted.Sort();
        var sortedExist = new List<double>(existTimings);
        sortedExist.Sort();
        var perFamily = new JsonObject();
        foreach (ExistenceFamily family in families)
        {
            List<int> steps = stepsByFamily[family.ToString()];
            var bands = bandsByFamily.TryGetValue(family.ToString(), out Dictionary<string, int> b)
                ? b : new Dictionary<string, int>();
            var bandJson = new JsonObject();
            int hardPlus = 0;
            foreach (KeyValuePair<string, int> kv in bands.OrderBy(kv => kv.Key, StringComparer.Ordinal))
            {
                bandJson[kv.Key] = kv.Value;
                if (kv.Key is "hard" or "expert" or "expert+")
                {
                    hardPlus += kv.Value;
                }
            }
            perFamily[family.ToString()] = new JsonObject
            {
                ["n"] = steps.Count,
                ["steps_min"] = steps.Count > 0 ? steps[0] : 0,
                ["steps_mean"] = steps.Count > 0 ? Round3(steps.Average()) : 0,
                ["steps_max"] = steps.Count > 0 ? steps[^1] : 0,
                ["bands"] = bandJson,
                ["hard_plus_ratio"] = bands.Count > 0 ? Round3(hardPlus / (double)steps.Count) : 0,
            };
        }

        var bench = new JsonObject
        {
            ["meta"] = new JsonObject
            {
                ["mode"] = "existence",
                ["generator_version"] = genver,
                ["seeds_per_family"] = seedsPerFamily,
                ["families"] = ToJsonArray(families.Select(f => f.ToString())),
                ["exist_budget"] = budget,
                ["determinism_checked"] = checkDeterminism,
                ["scored"] = scoreRoutes,
            },
            ["seeds"] = rows,
        };
        var summary = new JsonObject
        {
            ["mode"] = "existence",
            ["generator_version"] = genver,
            ["seeds_per_family"] = seedsPerFamily,
            ["families"] = ToJsonArray(families.Select(f => f.ToString())),
            ["n"] = rows.Count,
            ["ok"] = ok,
            ["fail"] = failed,
            ["determinism_ok"] = determinismOk,
            ["ms"] = new JsonObject
            {
                ["avg"] = Round3(Mean(sorted)),
                ["p50"] = Round3(Percentile(sorted, 0.50)),
                ["p95"] = Round3(Percentile(sorted, 0.95)),
                ["max"] = Round3(sorted.Count > 0 ? sorted[^1] : 0),
            },
            ["exist_ms"] = new JsonObject
            {
                ["avg"] = Round3(Mean(sortedExist)),
                ["p50"] = Round3(Percentile(sortedExist, 0.50)),
                ["p95"] = Round3(Percentile(sortedExist, 0.95)),
                ["max"] = Round3(sortedExist.Count > 0 ? sortedExist[^1] : 0),
            },
            ["per_family"] = perFamily,
            ["determinism_checked"] = checkDeterminism,
            ["scored"] = scoreRoutes,
        };

        string benchPath = outDir.TrimEnd('/') + $"/existence_gv{genver}.json";
        string summaryPath = outDir.TrimEnd('/') + $"/existence_summary_gv{genver}.json";
        WriteJson(benchPath, bench);
        WriteJson(summaryPath, summary);

        GD.Print($"[ExistenceBench] n={rows.Count} ok={ok} fail={failed} determinism={determinismOk}");
        GD.Print($"[ExistenceBench] ms avg={Mean(sorted):F2} p95={Percentile(sorted, 0.95):F2}");
        GD.Print($"[ExistenceBench] exist_ms avg={Mean(sortedExist):F2} " +
            $"p95={Percentile(sortedExist, 0.95):F2}");
        GD.Print($"[ExistenceBench] out={benchPath}");
        GetTree().Quit(failed == 0 && determinismOk ? 0 : 1);
    }

    /// <summary>
    /// v6.2 抽象分析跑批：
    ///   --mode=abstract --levels=1-7
    ///   --mode=abstract --seeds=100 --tiers=hard,expert
    /// 输出 abstract_gv{N}.json / abstract_summary_gv{N}.json。
    /// </summary>
    private void RunAbstractBench(
        Dictionary<string, string> args, int seeds, string outDir, int genver)
    {
        string levelsArg = GetString(args, "levels", "");
        string generator = GetString(args, "generator", "existence");
        string[] tiers = GetString(args, "tiers", "hard,expert")
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        int solveBudget = GetInt(args, "solve_nodes", 2_000_000);
        int analysisNodes = GetInt(args, "analysis_nodes", 200_000);
        int analysisRoutes = GetInt(args, "analysis_routes", 64);
        int analysisMs = GetInt(args, "analysis_ms", 2000);
        bool checkDeterminism = GetInt(args, "determinism", 1) != 0;

        var routes = LoadAnchorRoutes();
        var rows = new JsonArray();
        var timings = new List<double>();
        int ok = 0;
        int failed = 0;
        int analysisOk = 0;
        int estimated = 0;
        var bands = new Dictionary<string, int>(StringComparer.Ordinal);
        var specHashes = new HashSet<string>(StringComparer.Ordinal);
        var coreHashes = new HashSet<string>(StringComparer.Ordinal);
        var paramSignatures = new HashSet<string>(StringComparer.Ordinal);
        var motifRows = 0;
        int branchSum = 0;
        double ratioSum = 0;
        int isolatedTotal = 0;
        int signatureMatches = 0;
        int shortcuts = 0;

        void AnalyzeOne(
            string source, int levelId, long seed, string tier, LevelSpec spec, string route,
            GenerationResult generated = null, double elapsedMs = -1)
        {
            if (spec == null || string.IsNullOrEmpty(route))
            {
                failed++;
                rows.Add(new JsonObject
                {
                    ["source"] = source,
                    ["level"] = levelId,
                    ["seed"] = seed,
                    ["tier"] = tier,
                    ["status"] = "fail",
                    ["reason"] = "缺少 spec / route",
                });
                return;
            }
            var watch = Stopwatch.StartNew();
            SolutionAnalysis analysis;
            V6Certificate cert;
            if (generated?.Analysis != null && generated.Certificate != null)
            {
                analysis = generated.Analysis;
                cert = generated.Certificate;
            }
            else
            {
                var options = new AnalysisOptions
                {
                    EnableMultiplicity = true,
                    MultiplicityNodeBudget = analysisNodes,
                    MultiplicityMaxRoutes = analysisRoutes,
                    NearGap = 2,
                    TimeoutMs = analysisMs,
                    IgnoreTrace = true,
                    Nodes = new NodeExtractionOptions { IncludeBridgeTraverse = source == "level" },
                };
                analysis = SolutionAnalyzer.Analyze(spec, route, options);
                cert = V6Scorer.Build(spec, route, new V6ScoringOptions
                {
                    EnableMultiplicity = false,
                    EnableAnalysis = true,
                    PrecomputedAnalysis = analysis,
                    AnalysisOptions = options,
                });
            }
            watch.Stop();
            double measuredMs = elapsedMs >= 0 ? elapsedMs : watch.Elapsed.TotalMilliseconds;
            timings.Add(measuredMs);

            var row = new JsonObject
            {
                ["source"] = source,
                ["level"] = levelId,
                ["seed"] = seed,
                ["tier"] = tier,
                ["status"] = analysis?.Status ?? "null",
                ["evidence"] = analysis?.Evidence ?? "",
                ["steps"] = route.Length,
                ["node_count"] = analysis?.NodeCount ?? 0,
                ["node_types"] = ToJsonArray(analysis?.NodeTypes ?? new List<string>()),
                ["dag_depth"] = analysis?.DagDepth ?? 0,
                ["m_route"] = analysis?.MRoute ?? 0,
                ["m_abstract"] = analysis?.MAbstract ?? 0,
                ["m_causal"] = analysis?.MCausal ?? 0,
                ["m_estimated"] = analysis?.MEstimated ?? true,
                ["m_lower_bound"] = analysis?.MAbstractLowerBound ?? 0,
                ["node_entropy"] = Round3(analysis?.NodeEntropy ?? 0),
                ["abstract_signature"] = analysis?.AbstractSignature ?? "",
                ["node_graph_hash"] = analysis?.NodeGraphHash ?? "",
                ["band"] = cert.Band,
                ["dv62"] = Round3(cert.DV62),
                ["ms"] = Round3(measuredMs),
                ["reason"] = analysis?.Reason ?? "",
            };
            MotifStageInfo motif = generated?.Motif;
            if (motif != null)
            {
                motifRows++;
                specHashes.Add(motif.SpecHash);
                coreHashes.Add(motif.CoreHash);
                paramSignatures.Add(motif.ParamSignature);
                branchSum += motif.BranchCount;
                ratioSum += motif.WalkableRatio;
                isolatedTotal += motif.IsolatedFloor;
                if (motif.SignatureMatched)
                {
                    signatureMatches++;
                }
                if (motif.Shortcut)
                {
                    shortcuts++;
                }
                row["gadget_sequence"] = motif.GadgetSequence;
                row["param_signature"] = motif.ParamSignature;
                row["spec_hash"] = motif.SpecHash;
                row["core_hash"] = motif.CoreHash;
                row["branch_count"] = motif.BranchCount;
                row["walkable_ratio"] = Round3(motif.WalkableRatio);
                row["isolated_floor"] = motif.IsolatedFloor;
                row["signature_match"] = motif.SignatureMatched;
                row["signature_estimated"] = motif.SignatureEstimated;
                row["signature_reason"] = motif.SignatureReason;
                row["shortcut"] = motif.Shortcut;
                row["gate_margin"] = motif.GateMargin;
                row["static_steps"] = motif.StaticSteps;
            }
            rows.Add(row);

            if (analysis != null && analysis.IsUsable)
            {
                analysisOk++;
                ok++;
                if (analysis.MEstimated)
                {
                    estimated++;
                }
                string band = cert.Band;
                bands[band] = bands.TryGetValue(band, out int count) ? count + 1 : 1;
            }
            else
            {
                failed++;
            }
        }

        if (!string.IsNullOrEmpty(levelsArg))
        {
            foreach (int id in ParseLevelIds(levelsArg))
            {
                string specJson = Godot.FileAccess.GetFileAsString($"res://tests/fixtures/anchors/level_{id:00}.json");
                if (string.IsNullOrEmpty(specJson))
                {
                    continue;
                }
                LevelSpec spec = LevelSpec.FromJson(specJson);
                string route = routes.TryGetValue(id, out string known) ? known : "";
                if (string.IsNullOrEmpty(route))
                {
                    var state = new RuleState();
                    state.Setup(spec);
                    SearchReport report = new ExactBfsSolver().SolveAStarReport(
                        state, solveBudget, new SearchOptions { IgnoreTrace = true });
                    route = report.Status == "SOLVABLE" ? report.Route : "";
                }
                AnalyzeOne("level", id, id, "handmade", spec, route);
            }
        }
        else
        {
            foreach (string tier in tiers)
            {
                for (long seed = 1; seed <= Math.Max(0, seeds); seed++)
                {
                    GenerationResult generated;
                    var genWatch = Stopwatch.StartNew();
                    if (generator is "motif" or "motif_route" or "purpose")
                    {
                        generated = MotifRouteGenerator.Generate(seed, tier,
                            new MotifRouteGenerator.Options { Attempts = 4 });
                    }
                    else
                    {
                        var cfg = new GeneratorConfig
                        {
                            Seed = seed,
                            Difficulty = tier,
                            GeneratorModel = GeneratorModel.Existence,
                            Candidates = 1,
                            SearchAttempts = 1,
                            EnableFairnessGate = false,
                        };
                        var job = new GenerationJob(cfg, GenerationBudget.Unlimited());
                        generated = job.RunToCompletion();
                    }
                    genWatch.Stop();
                    if (generated == null || !generated.Success || generated.Spec == null)
                    {
                        failed++;
                        rows.Add(new JsonObject
                        {
                            ["source"] = "seed",
                            ["seed"] = seed,
                            ["tier"] = tier,
                            ["status"] = "fail",
                            ["reason"] = generated?.Reason ?? "生成失败",
                        });
                        continue;
                    }
                    string route = generated.Solution?.Route ?? "";
                    if (string.IsNullOrEmpty(route))
                    {
                        var state = new RuleState();
                        state.Setup(generated.Spec);
                        SearchReport report = new ExactBfsSolver().SolveAStarReport(
                            state, solveBudget, new SearchOptions { IgnoreTrace = true });
                        route = report.Status == "SOLVABLE" ? report.Route : "";
                    }
                    AnalyzeOne("seed", 0, seed, tier, generated.Spec, route, generated,
                        genWatch.Elapsed.TotalMilliseconds);
                    if (checkDeterminism && seed <= 3)
                    {
                        GenerationResult repeat;
                        if (generator is "motif" or "motif_route" or "purpose")
                        {
                            repeat = MotifRouteGenerator.Generate(seed, tier,
                                new MotifRouteGenerator.Options { Attempts = 4 });
                        }
                        else
                        {
                            var cfg = new GeneratorConfig
                            {
                                Seed = seed,
                                Difficulty = tier,
                                GeneratorModel = GeneratorModel.Existence,
                                Candidates = 1,
                                SearchAttempts = 1,
                                EnableFairnessGate = false,
                            };
                            repeat = new GenerationJob(cfg, GenerationBudget.Unlimited())
                                .RunToCompletion();
                        }
                        bool same = repeat?.Spec?.ToJson() == generated.Spec.ToJson();
                        rows.Add(new JsonObject
                        {
                            ["source"] = "determinism",
                            ["seed"] = seed,
                            ["tier"] = tier,
                            ["status"] = same ? "ok" : "mismatch",
                        });
                        if (!same)
                        {
                            failed++;
                        }
                    }
                }
            }
        }

        var ordered = timings.OrderBy(value => value).ToList();
        var bandsJson = new JsonObject();
        foreach (KeyValuePair<string, int> kv in bands.OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            bandsJson[kv.Key] = kv.Value;
        }
        var summary = new JsonObject
        {
            ["mode"] = "abstract",
            ["generator_version"] = genver,
            ["levels"] = levelsArg,
            ["generator"] = generator,
            ["tiers"] = ToJsonArray(tiers),
            ["n"] = rows.Count,
            ["ok"] = ok,
            ["fail"] = failed,
            ["analysis_ok"] = analysisOk,
            ["estimated"] = estimated,
            ["bands"] = bandsJson,
            ["motif"] = new JsonObject
            {
                ["rows"] = motifRows,
                ["unique_spec_rate"] = motifRows > 0
                    ? Round3(specHashes.Count / (double)motifRows)
                    : 0,
                ["unique_core_rate"] = motifRows > 0
                    ? Round3(coreHashes.Count / (double)motifRows)
                    : 0,
                ["unique_param_rate"] = motifRows > 0
                    ? Round3(paramSignatures.Count / (double)motifRows)
                    : 0,
                ["avg_branch_count"] = motifRows > 0
                    ? Round3(branchSum / (double)motifRows)
                    : 0,
                ["avg_walkable_ratio"] = motifRows > 0
                    ? Round3(ratioSum / motifRows)
                    : 0,
                ["isolated_floor_total"] = isolatedTotal,
                ["signature_match_rate"] = motifRows > 0
                    ? Round3(signatureMatches / (double)motifRows)
                    : 0,
                ["shortcut_rate"] = motifRows > 0
                    ? Round3(shortcuts / (double)motifRows)
                    : 0,
            },
            ["ms"] = new JsonObject
            {
                ["avg"] = Round3(Mean(ordered)),
                ["p50"] = Round3(Percentile(ordered, 0.50)),
                ["p95"] = Round3(Percentile(ordered, 0.95)),
                ["max"] = Round3(ordered.Count > 0 ? ordered[^1] : 0),
            },
            ["determinism_checked"] = checkDeterminism,
        };
        var bench = new JsonObject
        {
            ["meta"] = new JsonObject
            {
                ["mode"] = "abstract",
                ["generator_version"] = genver,
                ["levels"] = levelsArg,
                ["generator"] = generator,
                ["tiers"] = ToJsonArray(tiers),
                ["analysis_nodes"] = analysisNodes,
                ["analysis_routes"] = analysisRoutes,
                ["analysis_ms"] = analysisMs,
            },
            ["rows"] = rows,
        };

        string suffix = string.IsNullOrEmpty(levelsArg)
            ? $"{string.Join("-", tiers)}_s{seeds}"
            : "levels";
        string benchPath = outDir.TrimEnd('/') + $"/abstract_{suffix}_gv{genver}.json";
        string summaryPath = outDir.TrimEnd('/') + $"/abstract_summary_{suffix}_gv{genver}.json";
        WriteJson(benchPath, bench);
        WriteJson(summaryPath, summary);

        GD.Print($"[AbstractBench] n={rows.Count} ok={ok} fail={failed} " +
            $"analysis_ok={analysisOk} estimated={estimated}");
        if (motifRows > 0)
        {
            GD.Print($"[AbstractBench] motif rows={motifRows} " +
                $"unique_spec={specHashes.Count / (double)motifRows:P1} " +
                $"unique_core={coreHashes.Count / (double)motifRows:P1} " +
                $"signature={signatureMatches / (double)motifRows:P1} " +
                $"branches={branchSum / (double)motifRows:F2} " +
                $"walkable={ratioSum / motifRows:P1} " +
                $"isolated={isolatedTotal} shortcut={shortcuts / (double)motifRows:P1}");
        }
        GD.Print($"[AbstractBench] ms avg={Mean(ordered):F2} p95={Percentile(ordered, 0.95):F2}");
        GD.Print($"[AbstractBench] out={benchPath}");
        GetTree().Quit(failed == 0 ? 0 : 1);
    }

    private static Dictionary<int, string> LoadAnchorRoutes()
    {
        var routes = new Dictionary<int, string>();
        string goldenJson = Godot.FileAccess.GetFileAsString("res://tests/fixtures/levels_expected.json");
        if (!string.IsNullOrEmpty(goldenJson))
        {
            using JsonDocument doc = JsonDocument.Parse(goldenJson);
            foreach (JsonElement level in doc.RootElement.GetProperty("levels").EnumerateArray())
            {
                routes[level.GetProperty("level_id").GetInt32()] =
                    level.GetProperty("route").GetString() ?? "";
            }
        }
        foreach (int id in new[] { 6, 7 })
        {
            string witnessJson = Godot.FileAccess.GetFileAsString(
                $"res://tests/fixtures/witnesses/level_{id:00}.json");
            if (string.IsNullOrEmpty(witnessJson))
            {
                continue;
            }
            using JsonDocument doc = JsonDocument.Parse(witnessJson);
            routes[id] = doc.RootElement.GetProperty("route").GetString() ?? "";
        }
        return routes;
    }

    private static List<int> ParseLevelIds(string value)
    {
        var ids = new List<int>();
        if (string.IsNullOrEmpty(value) || value.Equals("all", StringComparison.OrdinalIgnoreCase))
        {
            for (int i = 1; i <= 7; i++)
            {
                ids.Add(i);
            }
            return ids;
        }
        foreach (string part in value.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            int dash = part.IndexOf('-');
            if (dash > 0
                && int.TryParse(part[..dash], out int from)
                && int.TryParse(part[(dash + 1)..], out int to))
            {
                for (int i = Math.Min(from, to); i <= Math.Max(from, to); i++)
                {
                    ids.Add(i);
                }
            }
            else if (int.TryParse(part, out int id))
            {
                ids.Add(id);
            }
        }
        return ids;
    }

    /// <summary>
    /// 承诺舞台质量跑批：--mode=commitment --stage=L6|L7。
    /// 直接输出证书证据（band / FC1 / gate / policy / multiplicity），用于诊断为什么没到 hard。
    /// </summary>
    private void RunCommitmentBench(
        Dictionary<string, string> args, int seeds, string outDir, int genver)
    {
        string stage = GetString(args, "stage", "L6").ToUpperInvariant();
        bool checkDeterminism = GetInt(args, "determinism", 1) != 0;
        var rows = new JsonArray();
        var timings = new List<double>();
        var bands = new Dictionary<string, int>(StringComparer.Ordinal);
        int ok = 0;
        int failed = 0;
        bool determinismOk = true;
        for (long seed = 1; seed <= seeds; seed++)
        {
            var watch = Stopwatch.StartNew();
            CommitmentSynthResult synth = CommitmentSynthesizer.Generate(
                seed, QualityCommitmentOptions(), stage);
            watch.Stop();
            timings.Add(watch.Elapsed.TotalMilliseconds);

            var row = new JsonObject
            {
                ["seed"] = seed,
                ["stage"] = stage,
                ["ms"] = Round3(watch.Elapsed.TotalMilliseconds),
            };
            if (!synth.Success || synth.Certificate == null || synth.Spec == null)
            {
                row["status"] = "fail";
                row["reason"] = synth.Reason;
                failed++;
                rows.Add(row);
                continue;
            }

            V6Certificate cert = synth.Certificate;
            row["status"] = "ok";
            row["band"] = cert.Band;
            row["d_final"] = Round3(cert.DFinal);
            row["fc1"] = cert.MaxForcedCut;
            row["gates"] = cert.GateCount;
            row["gate_margin"] = cert.MinGateMargin;
            row["policy_excluded"] = cert.PolicyExcluded;
            row["policy_measured"] = cert.PolicyMeasured;
            row["multiplicity"] = cert.MultiplicityOptimal;
            row["mult_estimated"] = cert.MultiplicityEstimated;
            row["te2"] = cert.TruncationEconomyGap;
            row["steps"] = synth.Steps;
            row["spec"] = synth.Spec.Name;
            row["witness"] = CommitmentStageLibrary.GetVariant(stage, seed).WitnessUsed;

            bool same = true;
            if (checkDeterminism)
            {
                CommitmentSynthResult again = CommitmentSynthesizer.Generate(
                    seed, QualityCommitmentOptions(), stage);
                same = again.Success && again.Spec != null
                    && again.Spec.ToJson() == synth.Spec.ToJson();
            }
            row["deterministic"] = same;
            determinismOk &= same;
            bands[cert.Band] = bands.TryGetValue(cert.Band, out int n) ? n + 1 : 1;
            ok++;
            rows.Add(row);
            GD.Print($"[CommitmentBench] seed={seed} stage={stage} band={cert.Band} " +
                $"D={cert.DFinal:F1} FC1={cert.MaxForcedCut} gates={cert.GateCount}/{cert.MinGateMargin} " +
                $"policy={cert.PolicyExcluded}/{cert.PolicyMeasured} mult={cert.MultiplicityOptimal} " +
                $"ms={watch.Elapsed.TotalMilliseconds:F0}");
        }

        var sorted = new List<double>(timings);
        sorted.Sort();
        var bandJson = new JsonObject();
        foreach (KeyValuePair<string, int> kv in bands.OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            bandJson[kv.Key] = kv.Value;
        }
        var bench = new JsonObject
        {
            ["meta"] = new JsonObject
            {
                ["mode"] = "commitment",
                ["stage"] = stage,
                ["seeds"] = seeds,
                ["generator_version"] = genver,
                ["determinism_checked"] = checkDeterminism,
            },
            ["seeds"] = rows,
        };
        var summary = new JsonObject
        {
            ["mode"] = "commitment",
            ["stage"] = stage,
            ["n"] = rows.Count,
            ["ok"] = ok,
            ["fail"] = failed,
            ["determinism_ok"] = determinismOk,
            ["bands"] = bandJson,
            ["ms"] = new JsonObject
            {
                ["avg"] = Round3(Mean(sorted)),
                ["p95"] = Round3(Percentile(sorted, 0.95)),
                ["max"] = Round3(sorted.Count > 0 ? sorted[^1] : 0),
            },
        };
        string benchPath = outDir.TrimEnd('/') + $"/commitment_{stage.ToLowerInvariant()}_gv{genver}.json";
        string summaryPath = outDir.TrimEnd('/')
            + $"/commitment_{stage.ToLowerInvariant()}_summary_gv{genver}.json";
        WriteJson(benchPath, bench);
        WriteJson(summaryPath, summary);
        GD.Print($"[CommitmentBench] stage={stage} n={rows.Count} ok={ok} fail={failed} " +
            $"determinism={determinismOk} bands=[{string.Join(" ",
                bands.OrderBy(kv => kv.Key, StringComparer.Ordinal)
                    .Select(kv => $"{kv.Key}:{kv.Value}"))}]");
        GD.Print($"[CommitmentBench] ms avg={Mean(sorted):F2} p95={Percentile(sorted, 0.95):F2}");
        GetTree().Quit(failed == 0 && determinismOk ? 0 : 1);
    }

    private static CommitmentSynthOptions QualityCommitmentOptions()
    {
        return new CommitmentSynthOptions
        {
            Attempts = 3,
            IncludeBaseCandidate = false,
            ScreenBudget = 1_500_000,
            PolicySolveBudget = 2_000_000,
            MultiplicityNodeBudget = 300_000,
            PreserveBodyParams = true,
            IntervalDeltaMin = -2,
            IntervalDeltaMax = 2,
            MechDeltaMin = -2,
            MechDeltaMax = 2,
        };
    }

    private sealed class EndpointDiag
    {
        public Cell Spawn;
        public Cell Goal;
        public int SpawnMargin;
        public int GoalMargin;
        public int SpawnDegree;
        public int GoalDegree;
        public int Separation;
        public int LoopRank;
        public int ChoiceCells;
        public List<double> DecoyOffsets = new();
    }

    private sealed class EndpointAgg
    {
        public int Count;
        public int SpawnMarginSum;
        public int GoalMarginSum;
        public int SpawnDegSum;
        public int GoalDegSum;
        public int SeparationSum;
        public int LoopRankSum;
        public int ChoiceCellsSum;
        public int DecoyCount;
        public int DecoyNearStart;

        public void Add(EndpointDiag d)
        {
            Count++;
            SpawnMarginSum += d.SpawnMargin;
            GoalMarginSum += d.GoalMargin;
            SpawnDegSum += d.SpawnDegree;
            GoalDegSum += d.GoalDegree;
            SeparationSum += d.Separation;
            LoopRankSum += d.LoopRank;
            ChoiceCellsSum += d.ChoiceCells;
            DecoyCount += d.DecoyOffsets.Count;
            foreach (double offset in d.DecoyOffsets)
            {
                if (offset < 1.0 / 3.0)
                {
                    DecoyNearStart++;
                }
            }
        }
    }

    /// <summary>
    /// 端点 / 诱饵诊断：到可走区外接框的边距、度数、静态度数环边、路线可选步，
    /// 以及每片诱饵花瓣在路线上的最近位置（0 = 起点侧，1 = 终点侧）。
    /// </summary>
    private static EndpointDiag AnalyzeEndpoints(LevelSpec spec, string route)
    {
        var diag = new EndpointDiag { Spawn = spec.Spawn, Goal = spec.Goal };
        var walkable = new HashSet<Cell>();
        foreach (Cell c in spec.Floor)
        {
            if (!spec.Obstacles.Contains(c))
            {
                walkable.Add(c);
            }
        }
        if (walkable.Count == 0)
        {
            return diag;
        }
        int minX = int.MaxValue;
        int minY = int.MaxValue;
        int maxX = int.MinValue;
        int maxY = int.MinValue;
        foreach (Cell c in walkable)
        {
            minX = Math.Min(minX, c.X);
            minY = Math.Min(minY, c.Y);
            maxX = Math.Max(maxX, c.X);
            maxY = Math.Max(maxY, c.Y);
        }

        int Margin(Cell c)
        {
            return Math.Min(Math.Min(c.X - minX, maxX - c.X), Math.Min(c.Y - minY, maxY - c.Y));
        }

        int Degree(Cell c)
        {
            int deg = 0;
            foreach (Cell n in GridModel.Neighbors(c))
            {
                if (walkable.Contains(n))
                {
                    deg++;
                }
            }
            return deg;
        }

        diag.SpawnMargin = Margin(spec.Spawn);
        diag.GoalMargin = Margin(spec.Goal);
        diag.SpawnDegree = Degree(spec.Spawn);
        diag.GoalDegree = Degree(spec.Goal);
        diag.Separation = Math.Abs(spec.Spawn.X - spec.Goal.X) + Math.Abs(spec.Spawn.Y - spec.Goal.Y);
        int degreeSum = 0;
        foreach (Cell c in walkable)
        {
            degreeSum += Degree(c);
        }
        diag.LoopRank = degreeSum / 2 - walkable.Count + 1;

        var routeCells = new List<Cell> { spec.Spawn };
        Cell head = spec.Spawn;
        foreach (char ch in route)
        {
            Vector2I step = DirFor(ch);
            head += new Cell(step.X, step.Y);
            routeCells.Add(head);
        }
        var grid = new GridModel(spec.Origin, spec.Width, spec.Height);
        foreach (Cell c in spec.Floor)
        {
            grid.Floor.Add(c);
        }
        foreach (Cell c in spec.Obstacles)
        {
            grid.Obstacles.Add(c);
        }
        Dictionary<Cell, int> distGoal = grid.BfsDistMap(spec.Goal, new HashSet<Cell>());
        var onRoute = new HashSet<Cell>(routeCells);
        for (int i = 1; i < routeCells.Count; i++)
        {
            Cell cell = routeCells[i];
            if (!distGoal.TryGetValue(cell, out int d))
            {
                continue;
            }
            int options = 0;
            foreach (Cell n in GridModel.Neighbors(cell))
            {
                if (walkable.Contains(n) && distGoal.TryGetValue(n, out int dn) && dn == d - 1)
                {
                    options++;
                }
            }
            if (options >= 2)
            {
                diag.ChoiceCells++;
            }
        }

        int steps = Math.Max(route.Length, 1);
        foreach (Cell food in spec.Foods)
        {
            if (onRoute.Contains(food))
            {
                continue;
            }
            int nearestIndex = 0;
            int nearest = int.MaxValue;
            for (int i = 0; i < routeCells.Count; i++)
            {
                int md = Math.Abs(routeCells[i].X - food.X) + Math.Abs(routeCells[i].Y - food.Y);
                if (md < nearest)
                {
                    nearest = md;
                    nearestIndex = i;
                }
                if (nearest == 0)
                {
                    break;
                }
            }
            diag.DecoyOffsets.Add(nearestIndex / (double)steps);
        }
        return diag;
    }

    private static JsonObject EndpointStatsJson(Dictionary<string, EndpointAgg> agg)
    {
        var obj = new JsonObject();
        foreach (string tier in agg.Keys.OrderBy(k => k, StringComparer.Ordinal))
        {
            EndpointAgg a = agg[tier];
            int n = Math.Max(1, a.Count);
            obj[tier] = new JsonObject
            {
                ["n"] = a.Count,
                ["avg_spawn_margin"] = Round3(a.SpawnMarginSum / (double)n),
                ["avg_goal_margin"] = Round3(a.GoalMarginSum / (double)n),
                ["avg_spawn_degree"] = Round3(a.SpawnDegSum / (double)n),
                ["avg_goal_degree"] = Round3(a.GoalDegSum / (double)n),
                ["avg_separation"] = Round3(a.SeparationSum / (double)n),
                ["avg_loop_rank"] = Round3(a.LoopRankSum / (double)n),
                ["avg_choice_cells"] = Round3(a.ChoiceCellsSum / (double)n),
                ["decoy_count"] = a.DecoyCount,
                ["decoy_near_start_ratio"] = a.DecoyCount > 0
                    ? Round3(a.DecoyNearStart / (double)a.DecoyCount)
                    : 0,
            };
        }
        return obj;
    }

    private static bool Replay(string specJson, string route)
    {
        LevelSpec spec = LevelSpec.FromJson(specJson);
        var state = new RuleState();
        state.Setup(spec);
        state.Start();
        foreach (char ch in route)
        {
            Godot.Collections.Dictionary step = state.Step(DirFor(ch));
            if (!step["accepted"].AsBool()
                || (!step["won"].AsBool() && step["deadlock_msg"].AsString().Length > 0))
            {
                return false;
            }
        }
        return state.Head.Equals(spec.Goal);
    }

    private static Vector2I DirFor(char ch)
    {
        return ch switch
        {
            'A' => new Vector2I(-1, 0),
            'D' => new Vector2I(1, 0),
            'W' => new Vector2I(0, -1),
            'S' => new Vector2I(0, 1),
            _ => Vector2I.Zero,
        };
    }

    private static JsonObject MetricsToJson(Dictionary<string, double> metrics)
    {
        var obj = new JsonObject();
        foreach (KeyValuePair<string, double> kv in metrics.OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            obj[kv.Key] = Round3(kv.Value);
        }
        return obj;
    }

    private static JsonObject PerTierJson(Dictionary<string, List<int>> perTier, int seedsPerTier)
    {
        var obj = new JsonObject();
        foreach (string tier in perTier.Keys.OrderBy(k => k, StringComparer.Ordinal))
        {
            List<int> scores = perTier[tier];
            var values = scores.Select(s => (double)s).ToList();
            double mean = Mean(values);
            obj[tier] = new JsonObject
            {
                ["n"] = scores.Count,
                ["ok"] = scores.Count,
                ["fail"] = Math.Max(0, seedsPerTier - scores.Count),
                ["ok_ratio"] = seedsPerTier > 0 ? Round3(scores.Count / (double)seedsPerTier) : 0,
                ["min"] = scores.Count > 0 ? scores.Min() : 0,
                ["max"] = scores.Count > 0 ? scores.Max() : 0,
                ["mean"] = Round3(mean),
                ["stddev"] = Round3(StdDev(values, mean)),
            };
        }
        return obj;
    }

    private static JsonObject ReasonJson(Dictionary<string, int> counts)
    {
        var obj = new JsonObject();
        foreach (KeyValuePair<string, int> kv in counts.OrderByDescending(kv => kv.Value)
                     .ThenBy(kv => kv.Key, StringComparer.Ordinal))
        {
            obj[kv.Key] = kv.Value;
        }
        return obj;
    }

    private static JsonObject ScoreHistJson(Dictionary<string, List<int>> perTier)
    {
        var counts = new SortedDictionary<int, int>();
        foreach (List<int> scores in perTier.Values)
        {
            foreach (int score in scores)
            {
                int bucket = Math.Max(0, score) / 10 * 10;
                counts[bucket] = counts.TryGetValue(bucket, out int n) ? n + 1 : 1;
            }
        }
        var obj = new JsonObject();
        foreach (KeyValuePair<int, int> kv in counts)
        {
            obj[$"{kv.Key}-{kv.Key + 9}"] = kv.Value;
        }
        return obj;
    }

    private static JsonObject SizeHistJson(Dictionary<string, int> counts)
    {
        var obj = new JsonObject();
        foreach (KeyValuePair<string, int> kv in counts.OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            obj[kv.Key] = kv.Value;
        }
        return obj;
    }

    private static JsonObject TagCoverageJson(Dictionary<string, int> counts, int total)
    {
        var obj = new JsonObject();
        foreach (KeyValuePair<string, int> kv in counts.OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            obj[kv.Key] = new JsonObject
            {
                ["count"] = kv.Value,
                ["ratio"] = total > 0 ? Round3(kv.Value / (double)total) : 0,
            };
        }
        return obj;
    }

    private static JsonObject ScoreHist5Json(List<int> scores)
    {
        var counts = new SortedDictionary<int, int>();
        foreach (int score in scores)
        {
            int bucket = Math.Max(0, score) / 5 * 5;
            counts[bucket] = counts.TryGetValue(bucket, out int n) ? n + 1 : 1;
        }
        var obj = new JsonObject();
        foreach (KeyValuePair<int, int> kv in counts)
        {
            obj[$"{kv.Key}-{kv.Key + 4}"] = kv.Value;
        }
        return obj;
    }

    private readonly struct ScoreStatsResult
    {
        public readonly double Mean;
        public readonly double Median;
        public readonly double StdDev;
        public readonly double Skew;
        public readonly int Min;
        public readonly int Max;
        public readonly int ModeBucket5;
        public readonly double P05;
        public readonly double P95;

        public ScoreStatsResult(double mean, double median, double stdDev, double skew,
            int min, int max, int modeBucket5, double p05, double p95)
        {
            Mean = mean;
            Median = median;
            StdDev = stdDev;
            Skew = skew;
            Min = min;
            Max = max;
            ModeBucket5 = modeBucket5;
            P05 = p05;
            P95 = p95;
        }
    }

    private static ScoreStatsResult ScoreStats(List<int> scores)
    {
        if (scores.Count == 0)
        {
            return new ScoreStatsResult(0, 0, 0, 0, 0, 0, 0, 0, 0);
        }
        var values = new List<double>(scores.Count);
        foreach (int s in scores)
        {
            values.Add(s);
        }
        double mean = Mean(values);
        double stdDev = StdDev(values, mean);
        double skew = 0;
        if (stdDev > 0)
        {
            double m3 = 0;
            foreach (double v in values)
            {
                m3 += Math.Pow(v - mean, 3);
            }
            skew = (m3 / values.Count) / Math.Pow(stdDev, 3);
        }
        var sorted = new List<int>(scores);
        sorted.Sort();
        double median = sorted.Count % 2 == 0
            ? (sorted[sorted.Count / 2 - 1] + sorted[sorted.Count / 2]) / 2.0
            : sorted[sorted.Count / 2];

        var counts = new SortedDictionary<int, int>();
        foreach (int score in scores)
        {
            int bucket = Math.Max(0, score) / 5 * 5;
            counts[bucket] = counts.TryGetValue(bucket, out int n) ? n + 1 : 1;
        }
        int modeBucket = 0;
        int modeCount = -1;
        foreach (KeyValuePair<int, int> kv in counts)
        {
            if (kv.Value > modeCount)
            {
                modeCount = kv.Value;
                modeBucket = kv.Key;
            }
        }
        return new ScoreStatsResult(mean, median, stdDev, skew,
            sorted[0], sorted[^1], modeBucket, sorted[(int)(sorted.Count * 0.05)], sorted[(int)(sorted.Count * 0.95)]);
    }

    private static JsonObject ScoreStatsJson(List<int> scores)
    {
        ScoreStatsResult stats = ScoreStats(scores);
        return new JsonObject
        {
            ["n"] = scores.Count,
            ["mean"] = Round3(stats.Mean),
            ["median"] = Round3(stats.Median),
            ["stddev"] = Round3(stats.StdDev),
            ["skew"] = Round3(stats.Skew),
            ["min"] = stats.Min,
            ["max"] = stats.Max,
            ["p05"] = stats.P05,
            ["p95"] = stats.P95,
            ["mode_bucket_5"] = $"{stats.ModeBucket5}-{stats.ModeBucket5 + 4}",
        };
    }

    private static JsonObject StepStatsJson(List<int> steps)
    {
        ScoreStatsResult stats = ScoreStats(steps);
        return new JsonObject
        {
            ["n"] = steps.Count,
            ["mean"] = Round3(stats.Mean),
            ["median"] = Round3(stats.Median),
            ["stddev"] = Round3(stats.StdDev),
            ["min"] = stats.Min,
            ["max"] = stats.Max,
            ["p05"] = stats.P05,
            ["p95"] = stats.P95,
        };
    }

    private static JsonObject TargetJson(Dictionary<string, int> totals, Dictionary<string, int> misses,
        int missCount, List<int> deltas)
    {
        var perTier = new JsonObject();
        foreach (string tier in totals.Keys.OrderBy(k => k, StringComparer.Ordinal))
        {
            int total = totals[tier];
            int miss = misses.TryGetValue(tier, out int m) ? m : 0;
            perTier[tier] = new JsonObject
            {
                ["n"] = total,
                ["miss"] = miss,
                ["miss_ratio"] = total > 0 ? Round3(miss / (double)total) : 0,
            };
        }
        return new JsonObject
        {
            ["n"] = deltas.Count,
            ["miss"] = missCount,
            ["miss_ratio"] = deltas.Count > 0 ? Round3(missCount / (double)deltas.Count) : 0,
            ["mean_delta"] = deltas.Count > 0 ? Round3(deltas.Sum() / (double)deltas.Count) : 0,
            ["per_tier"] = perTier,
        };
    }

    private static JsonObject BudgetJson(List<double> units, int aborted)
    {
        var sorted = new List<double>(units);
        sorted.Sort();
        return new JsonObject
        {
            ["aborted"] = aborted,
            ["aborted_ratio"] = units.Count > 0 ? Round3(aborted / (double)units.Count) : 0,
            ["units_mean"] = units.Count > 0 ? Round3(units.Sum() / units.Count) : 0,
            ["units_p95"] = Round3(Percentile(sorted, 0.95)),
            ["units_max"] = Round3(sorted.Count > 0 ? sorted[^1] : 0),
        };
    }

    private static JsonArray ToJsonArray(IEnumerable<string> values)
    {
        var arr = new JsonArray();
        foreach (string value in values)
        {
            arr.Add(value);
        }
        return arr;
    }

    private static double Mean(List<double> values)
    {
        if (values.Count == 0)
        {
            return 0;
        }
        double sum = 0;
        foreach (double v in values)
        {
            sum += v;
        }
        return sum / values.Count;
    }

    private static double StdDev(List<double> values, double mean)
    {
        if (values.Count == 0)
        {
            return 0;
        }
        double variance = 0;
        foreach (double v in values)
        {
            variance += (v - mean) * (v - mean);
        }
        return Math.Sqrt(variance / values.Count);
    }

    /// <summary>与 CoreTests 同口径：索引 = (int)(count * p)，clamp 到末尾。</summary>
    private static double Percentile(List<double> sorted, double p)
    {
        if (sorted.Count == 0)
        {
            return 0;
        }
        int index = Math.Min(sorted.Count - 1, (int)(sorted.Count * p));
        return sorted[index];
    }

    private static double Round3(double value)
    {
        return Math.Round(value, 3, MidpointRounding.AwayFromZero);
    }

    private static string Sha256(string text)
    {
        byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes(text));
        return Convert.ToHexString(hash).ToLowerInvariant();
    }

    private static void WriteJson(string resPath, JsonNode node)
    {
        string globalPath = ProjectSettings.GlobalizePath(resPath);
        string dir = Path.GetDirectoryName(globalPath);
        if (!string.IsNullOrEmpty(dir))
        {
            Directory.CreateDirectory(dir);
        }
        var options = new JsonSerializerOptions { WriteIndented = true };
        File.WriteAllText(globalPath, node.ToJsonString(options) + "\n", new UTF8Encoding(false));
    }

    /// <summary>把 Inspector 导出参数转成与命令行一致的字典（编辑器 F6 用）。</summary>
    private Dictionary<string, string> EditorArgs()
    {
        return new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["mode"] = Mode,
            ["levels"] = Levels,
            ["seeds"] = Seeds.ToString(),
            ["tiers"] = Tiers,
            ["generator"] = Generator,
            ["out"] = OutDir,
            ["analysis_nodes"] = AnalysisNodes.ToString(),
            ["analysis_routes"] = AnalysisRoutes.ToString(),
            ["analysis_ms"] = AnalysisMs.ToString(),
            ["solve_nodes"] = SolveNodes.ToString(),
            ["model"] = Model,
            ["width"] = Width.ToString(),
            ["height"] = Height.ToString(),
            ["candidates"] = Candidates.ToString(),
            ["attempts"] = Attempts.ToString(),
            ["search"] = Search.ToString(),
            ["budget"] = Budget,
            ["genver"] = Genver.ToString(),
            ["determinism"] = Determinism.ToString(),
            ["gate"] = Gate.ToString(),
            ["adaptive"] = Adaptive.ToString(),
            ["stage"] = Stage,
            ["families"] = Families,
            ["exist_budget"] = ExistBudget.ToString(),
            ["score"] = Score.ToString(),
            ["score_budget"] = ScoreBudget.ToString(),
        };
    }

    private static Dictionary<string, string> ParseArgs(string[] args)
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (string arg in args)
        {
            if (!arg.StartsWith("--", StringComparison.Ordinal))
            {
                continue;
            }
            int eq = arg.IndexOf('=');
            if (eq < 0)
            {
                map[arg[2..]] = "1";
            }
            else
            {
                map[arg[2..eq]] = arg[(eq + 1)..];
            }
        }
        return map;
    }

    private static int GetInt(Dictionary<string, string> args, string key, int fallback)
    {
        return args.TryGetValue(key, out string raw) && int.TryParse(raw, out int value) ? value : fallback;
    }

    private static string GetString(Dictionary<string, string> args, string key, string fallback)
    {
        return args.TryGetValue(key, out string raw) && !string.IsNullOrEmpty(raw) ? raw : fallback;
    }
}
