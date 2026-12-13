using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices.JavaScript;
using System.Text.Json;
using System.Text.Json.Serialization;
using Growth.Algorithms;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Wasm;

/// <summary>
/// WebAssembly 导出入口：只读复用 Scripts/Algorithms/ 下的单一权威 C# 实现，
/// 提供随机关卡生成（种子 + 难度档 + 模型）与评分接口。
/// </summary>
public static partial class WasmEntry
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    [JSExport]
    public static int GetGeneratorVersion() => GenerationService.GeneratorVersion;

    [JSExport]
    public static string Generate(double seedInput, string tier, string model, string budgetTier)
    {
        var sw = Stopwatch.StartNew();
        long seed = (long)Math.Truncate(seedInput);
        string safeTier = string.IsNullOrWhiteSpace(tier) ? "normal" : tier.Trim().ToLowerInvariant();
        string safeModelKey = string.IsNullOrWhiteSpace(model) ? "evolution" : model.Trim().ToLowerInvariant();
        string safeBudget = string.IsNullOrWhiteSpace(budgetTier) ? "loading" : budgetTier.Trim().ToLowerInvariant();

        try
        {
            GeneratorModel requestedModel = ParseModel(safeModelKey);
            string sourceKey = "";
            GeneratorModel effectiveModel = requestedModel;
            if (requestedModel == GeneratorModel.Portfolio)
            {
                GenerationSource src = GenerationPortfolio.Choose(seed, 0, safeTier);
                sourceKey = GenerationPortfolio.Key(src);
                effectiveModel = src == GenerationSource.Structured
                    ? GeneratorModel.TemplateField
                    : GeneratorModel.RouteFirst;
            }

            var cfg = new GeneratorConfig
            {
                Seed = seed,
                Difficulty = safeTier,
                ObstacleModel = ObstacleModel.PoissonCluster,
                GeneratorModel = effectiveModel,
                GenerationSource = sourceKey,
                LevelIndex = 0,
                Candidates = effectiveModel switch
                {
                    GeneratorModel.TemplateField => 6,
                    GeneratorModel.Commitment => 1,
                    GeneratorModel.Existence => 1,
                    GeneratorModel.MotifRoute => 2,
                    GeneratorModel.FlowerEvolution => 1,
                    _ => 4,
                },
                SearchAttempts = effectiveModel is GeneratorModel.Commitment
                    or GeneratorModel.Existence or GeneratorModel.MotifRoute
                    or GeneratorModel.FlowerEvolution
                    ? 1
                    : 10,
            };

            GenerationBudget budget = GenerationBudget.For(GenerationBudget.ParseTier(safeBudget));
            var job = new GenerationJob(cfg, budget);
            GenerationResult result = job.RunToCompletion();
            sw.Stop();

            bool ok = result != null && result.Success && result.Spec != null;
            int score = result?.Score?.Difficulty ?? 0;
            bool isEvolution = result?.GenerationMode == "evolution" || safeModelKey == "evolution";
            string scoreTier = result?.Score != null
                ? (isEvolution
                    ? BranchScoreSchemes.TierForScore(score)
                    : (BandTier(result) ?? BranchScoreSchemes.TierForScore(score)))
                : "";

            var features = new Dictionary<string, double>();
            if (result?.Metrics != null)
            {
                foreach (KeyValuePair<string, double> kv in result.Metrics)
                {
                    if (kv.Key.StartsWith("ix_", StringComparison.Ordinal))
                    {
                        features[kv.Key.Substring(3)] = kv.Value;
                    }
                    else if (kv.Key is "fairness_auc" or "fairness_min"
                        || kv.Key.StartsWith("fair_", StringComparison.Ordinal)
                        || kv.Key.StartsWith("evo_", StringComparison.Ordinal))
                    {
                        features[kv.Key] = kv.Value;
                    }
                }
            }

            var payload = new Dictionary<string, object>
            {
                ["ok"] = ok,
                ["generator_version"] = GenerationService.GeneratorVersion,
                ["seed"] = seed,
                ["tier"] = safeTier,
                ["model"] = safeModelKey,
                ["generation_mode"] = result?.GenerationMode ?? safeModelKey,
                ["template_id"] = result?.TemplateId ?? "",
                ["spec_json"] = result?.Spec?.ToJson() ?? "",
                ["route"] = result?.Solution?.Route ?? "",
                ["steps"] = result?.Solution?.Steps ?? 0,
                ["score"] = score,
                ["score_tier"] = scoreTier,
                ["quality"] = result?.Score?.Quality ?? 0,
                ["scoring_version"] = result?.Score?.ScoringVersion ?? 0,
                ["tags"] = result?.Spec?.Tags ?? new List<string>(),
                ["features"] = features,
                ["target_steps"] = result?.TargetSteps ?? job.TargetSteps,
                ["target_delta"] = result?.TargetDelta ?? 0,
                ["target_miss"] = result?.TargetMiss ?? false,
                ["budget_aborted"] = result?.BudgetAborted ?? job.BudgetAborted,
                ["attempts"] = result?.Attempts ?? job.Attempts,
                ["work_units"] = result?.WorkUnits ?? job.WorkUnits,
                ["work_ms"] = Math.Round(job.MaxAttemptMilliseconds, 2),
                ["elapsed_ms"] = Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                ["reason"] = result?.Reason ?? "",
            };
            return JsonSerializer.Serialize(payload, JsonOptions);
        }
        catch (Exception ex)
        {
            sw.Stop();
            var errorPayload = new Dictionary<string, object>
            {
                ["ok"] = false,
                ["generator_version"] = GenerationService.GeneratorVersion,
                ["seed"] = seed,
                ["tier"] = safeTier,
                ["model"] = safeModelKey,
                ["elapsed_ms"] = Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                ["reason"] = ex.GetType().Name + ": " + ex.Message,
            };
            return JsonSerializer.Serialize(errorPayload, JsonOptions);
        }
    }

    [JSExport]
    public static string Score(string specJson, string route)
    {
        var sw = Stopwatch.StartNew();
        try
        {
            if (string.IsNullOrWhiteSpace(specJson))
            {
                return JsonSerializer.Serialize(new Dictionary<string, object>
                {
                    ["ok"] = false,
                    ["reason"] = "spec_json 为空",
                }, JsonOptions);
            }

            LevelSpec spec = LevelSpec.FromJson(specJson);
            string usedRoute = route ?? "";
            int solveStates = 0;

            if (string.IsNullOrWhiteSpace(usedRoute))
            {
                var st = new RuleState();
                st.Setup(spec);
                st.Start();
                var solver = new ExactBfsSolver();
                var solved = solver.SolveAStarReport(st, 200_000, new SearchOptions());
                if (solved.Status != "SOLVABLE" || string.IsNullOrEmpty(solved.Route))
                {
                    sw.Stop();
                    return JsonSerializer.Serialize(new Dictionary<string, object>
                    {
                        ["ok"] = false,
                        ["status"] = solved.Status,
                        ["elapsed_ms"] = Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                        ["reason"] = string.IsNullOrEmpty(solved.Reason) ? "未找到可用路线" : solved.Reason,
                    }, JsonOptions);
                }
                usedRoute = solved.Route;
                solveStates = solved.States;
            }

            var options = new MetricOptions();
            if (solveStates > 0)
            {
                options.SolveStatesOverride = solveStates;
                options.EnableSolveStates = false;
            }
            MetricVector vec = MetricExtractor.Extract(spec, usedRoute, options);
            BranchPosteriorFeatures branch = BranchPosteriorScorer.Extract(spec, usedRoute, spec.Seed);
            double raw = BranchScoreSchemes.Hybrid(branch, vec);
            int score = BranchScoreSchemes.ScoreForRaw(raw);
            string tier = BranchScoreSchemes.TierForScore(score);
            TagResult tagResult = LevelTagger.Tag(spec, usedRoute, vec, options);
            double quality = 100.0 * (0.5 * vec.MechNorm + 0.3 * vec.DetourNorm + 0.2 * vec.TightNorm);

            sw.Stop();
            return JsonSerializer.Serialize(new Dictionary<string, object>
            {
                ["ok"] = true,
                ["route"] = usedRoute,
                ["steps"] = usedRoute.Length,
                ["score"] = score,
                ["score_tier"] = tier,
                ["raw_d_v5"] = Math.Round(raw, 4),
                ["d_core"] = Math.Round(vec.DCore, 4),
                ["quality"] = (int)Math.Round(quality),
                ["scoring_version"] = 5,
                ["tags"] = tagResult.Tags,
                ["elapsed_ms"] = Math.Round(sw.Elapsed.TotalMilliseconds, 2),
            }, JsonOptions);
        }
        catch (Exception ex)
        {
            sw.Stop();
            return JsonSerializer.Serialize(new Dictionary<string, object>
            {
                ["ok"] = false,
                ["elapsed_ms"] = Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                ["reason"] = ex.GetType().Name + ": " + ex.Message,
            }, JsonOptions);
        }
    }

    [JSExport]
    public static string Solve(string specJson, int budget)
    {
        var sw = Stopwatch.StartNew();
        try
        {
            if (string.IsNullOrWhiteSpace(specJson))
            {
                return JsonSerializer.Serialize(new Dictionary<string, object>
                {
                    ["ok"] = false,
                    ["status"] = "ERROR",
                    ["reason"] = "spec_json 为空",
                }, JsonOptions);
            }

            LevelSpec spec = LevelSpec.FromJson(specJson);
            var st = new RuleState();
            st.Setup(spec);
            st.Start();

            int safeBudget = budget > 0 ? budget : 2_000_000;
            SearchReport report = new ExactBfsSolver().SolveAStarReport(
                st, safeBudget, new SearchOptions { IgnoreTrace = true });
            sw.Stop();

            bool ok = report.Status == "SOLVABLE" && !string.IsNullOrEmpty(report.Route);
            return JsonSerializer.Serialize(new Dictionary<string, object>
            {
                ["ok"] = ok,
                ["status"] = report.Status,
                ["route"] = report.Route ?? "",
                ["steps"] = report.Steps,
                ["states"] = report.States,
                ["elapsed_ms"] = Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                ["reason"] = report.Reason ?? "",
            }, JsonOptions);
        }
        catch (Exception ex)
        {
            sw.Stop();
            return JsonSerializer.Serialize(new Dictionary<string, object>
            {
                ["ok"] = false,
                ["status"] = "ERROR",
                ["elapsed_ms"] = Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                ["reason"] = ex.GetType().Name + ": " + ex.Message,
            }, JsonOptions);
        }
    }

    private static GeneratorModel ParseModel(string key) => key switch
    {
        "route" or "route_first" => GeneratorModel.RouteFirst,
        "template" or "template_field" => GeneratorModel.TemplateField,
        "portfolio" => GeneratorModel.Portfolio,
        "commitment" => GeneratorModel.Commitment,
        "existence" => GeneratorModel.Existence,
        "motif" or "motif_route" => GeneratorModel.MotifRoute,
        "evolution" or "flower_evolution" => GeneratorModel.FlowerEvolution,
        _ => GeneratorModel.FlowerEvolution,
    };

    private static string BandTier(GenerationResult result) => result?.Certificate?.Band switch
    {
        "hard" => "hard",
        "expert" or "expert+" => "expert",
        _ => null,
    };
}
