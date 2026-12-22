using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading.Tasks;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Audit;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Model;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>CoreTests 分卷：生成辅助夹具 / 标签 / MAP-Elites / 后台任务 / 黏菌 / 缓存 / 生成器。</summary>
public partial class CoreTests : Node
{

    /// <summary>构造可重复的测试关卡（矩形地板 + 可选障碍 / 食物 / 机关）。</summary>
    private static LevelSpec MakeSpec(
        int width,
        int height,
        Cell spawn,
        Cell goal,
        int maxLen,
        int interval,
        int gain,
        int cap,
        IEnumerable<Cell> foods = null,
        IEnumerable<Cell> mechCenters = null,
        IEnumerable<int> mechLevels = null,
        IEnumerable<Cell> obstacles = null,
        int targetSteps = 0)
    {
        var spec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = width,
            Height = height,
            Spawn = spawn,
            Goal = goal,
            InitialMaxLen = maxLen,
            GrowthInterval = interval,
            FoodLenGain = gain,
            MechanismCap = cap,
            TargetSteps = targetSteps,
        };
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; x++)
            {
                spec.Floor.Add(new Cell(x, y));
            }
        }
        if (obstacles != null)
        {
            spec.Obstacles.AddRange(obstacles);
        }
        if (foods != null)
        {
            spec.Foods.AddRange(foods);
        }
        if (mechCenters != null)
        {
            spec.MechCenters.AddRange(mechCenters);
        }
        if (mechLevels != null)
        {
            spec.MechInitialLevels.AddRange(mechLevels);
        }
        return spec;
    }

    private static Dictionary<int, string> LoadGoldenRoutes()
    {
        var routes = new Dictionary<int, string>();
        string json = FileAccess.GetFileAsString("res://tests/fixtures/levels_expected.json");
        if (string.IsNullOrEmpty(json))
        {
            return routes;
        }
        using JsonDocument doc = JsonDocument.Parse(json);
        foreach (JsonElement level in doc.RootElement.GetProperty("levels").EnumerateArray())
        {
            routes[level.GetProperty("level_id").GetInt32()] =
                level.GetProperty("route").GetString() ?? "";
        }
        return routes;
    }

    /// <summary>标签分类器：无机关样例 + 重复分类一致。</summary>
    private void TestTagger()
    {
        var spec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 10,
            Height = 10,
            Spawn = new Cell(0, 0),
            Goal = new Cell(5, 0),
            InitialMaxLen = 12,
            FoodLenGain = 2,
            GrowthInterval = 6,
            MechanismCap = 4,
        };
        for (int y = 0; y < 10; y++)
        {
            for (int x = 0; x < 10; x++)
            {
                spec.Floor.Add(new Cell(x, y));
            }
        }

        var options = new MetricOptions
        {
            EnableFalseAffordance = false,
            EnableFunnel = false,
            EnableNaiveStrategies = false,
        };
        MetricVector v = MetricExtractor.Extract(spec, "DDDDD", options);
        TagResult first = LevelTagger.Tag(spec, "DDDDD", v, options);
        TagResult second = LevelTagger.Tag(spec, "DDDDD", v, options);
        Check(first.Tags.Contains("no_mechanism"), "标签: 无机关标签");
        Check(first.Evidence.ContainsKey("no_mechanism"), "标签: 证据字段完整");
        Check(first.Tags.Count == second.Tags.Count, "标签: 重复分类数量一致");
        for (int i = 0; i < first.Tags.Count; i++)
        {
            Check(first.Tags[i] == second.Tags[i], $"标签: 重复分类第 {i} 项一致");
        }
    }

    /// <summary>MAP-Elites 存档（S5）：步骤目标、同格去重、选格、target_miss 回退。</summary>
    private void TestMapElites()
    {
        var archive = new MapElitesArchive(10);
        archive.Add(MakeArchiveResult(70, 12, 10, 1.0, 0.1, 50));
        archive.Add(MakeArchiveResult(75, 12, 10, 1.0, 0.1, 40));
        Check(archive.Count == 1, "存档: 相同描述符去重为 1 格");

        GenerationResult hit = archive.Select(out int delta, out bool miss);
        Check(hit != null && hit.Solution.Steps == 10 && hit.Score.Quality == 50,
            "存档: 同格保留质量更高的候选");
        Check(!miss && delta == 0, $"存档: 命中目标步数（delta={delta} miss={miss}）");

        archive.Add(MakeArchiveResult(60, 18, 4, 2.0, 0.5, 90));
        Check(archive.Count == 2, "存档: 不同描述符占用新格");
        GenerationResult best = archive.Select(out int delta2, out bool miss2);
        Check(best != null && best.Solution.Steps == 10 && delta2 == 0 && !miss2,
            "存档: 选格取离目标步数最近的格子");

        var farArchive = new MapElitesArchive(30);
        farArchive.Add(MakeArchiveResult(70, 12, 8, 1.0, 0.1, 50));
        farArchive.Add(MakeArchiveResult(80, 18, 10, 2.0, 0.5, 90));
        GenerationResult fallback = farArchive.Select(out int delta3, out bool miss3);
        Check(fallback != null && fallback.Solution.Steps == 10 && delta3 == 20 && miss3,
            "存档: 目标步数不可达时回退最近格并记 target_miss");

        var empty = new MapElitesArchive(10);
        Check(empty.Select(out _, out _) == null && empty.Count == 0, "存档: 空存档返回 null");
    }

    private static GenerationResult MakeArchiveResult(int score, int width, int steps,
        double minSlack, double mechPressure, int quality)
    {
        var spec = new LevelSpec { Width = width, Height = width };
        return new GenerationResult
        {
            Success = true,
            Spec = spec,
            Solution = new LevelSolution { Status = "SOLVABLE", Steps = steps, Route = "" },
            Score = new LevelScore { Difficulty = score, Quality = quality },
            Metrics = new Dictionary<string, double>
            {
                ["min_slack"] = minSlack,
                ["mech_pressure"] = mechPressure,
            },
        };
    }

    /// <summary>分帧任务（S6）：与同步生成逐字一致、按单元熔断仍返回可重放终态。</summary>
    private void TestGenerationJob()
    {
        foreach ((long seed, string tier) in new[] { (7L, "normal"), (42L, "expert") })
        {
            var cfg = new GeneratorConfig { Seed = seed, Difficulty = tier, Candidates = 2 };
            GenerationResult direct = RouteFirstGenerator.GenerateCore(cfg);
            GenerationResult sync = new GenerationJob(cfg, GenerationBudget.Unlimited()).RunToCompletion();
            Check(direct.Success && sync.Success, $"任务: {seed}/{tier} 同步生成成功");
            Check(sync.Spec.ToJson() == direct.Spec.ToJson()
                && sync.Solution.Route == direct.Solution.Route,
                $"任务: {seed}/{tier} 与 GenerateCore 逐字一致");

            // 诊断开关只影响后置诊断字段，不改变 spec / route / 展示分。
            GenerationResult plain = new GenerationJob(
                new GeneratorConfig { Seed = seed, Difficulty = tier, Candidates = 2 },
                GenerationBudget.Unlimited(), diagnosticsEnabled: false).RunToCompletion();
            Check(plain.Success && plain.Spec.ToJson() == direct.Spec.ToJson()
                && plain.Solution.Route == direct.Solution.Route
                && plain.Score.Difficulty == direct.Score.Difficulty
                && plain.Score.Quality == direct.Score.Quality,
                $"任务: {seed}/{tier} 关闭诊断不改变 spec / route / 分数");

            var slicedCfg = new GeneratorConfig { Seed = seed, Difficulty = tier, Candidates = 2 };
            var sliced = new GenerationJob(slicedCfg, GenerationBudget.Unlimited());
            int guard = 0;
            while (!sliced.Done && guard++ < 10000)
            {
                sliced.Advance(1.0);
            }
            Check(sliced.Done, $"任务: {seed}/{tier} 1ms 分帧可完成");
            Check(sliced.Result != null && sliced.Result.Spec.ToJson() == sync.Spec.ToJson()
                && sliced.Result.Solution.Route == sync.Solution.Route,
                $"任务: {seed}/{tier} 1ms 分帧结果一致");
        }

        var budget = new GenerationBudget { MaxUnits = 2, MaxCandidates = 1 };
        var capped = new GenerationJob(
            new GeneratorConfig { Seed = 1, Difficulty = "easy", TargetSteps = 1 }, budget);
        GenerationResult cappedResult = capped.RunToCompletion();
        Check(capped.Done && capped.BudgetAborted, "任务: 工作单元上限触发熔断");
        Check(cappedResult != null && (cappedResult.Success || !string.IsNullOrEmpty(cappedResult.Reason)),
            "任务: 熔断仍返回终态结果");
        if (cappedResult != null && cappedResult.Success)
        {
            Check(ReplaySpec(LevelSpec.FromJson(cappedResult.Spec.ToJson()), cappedResult.Solution.Route),
                "任务: 熔断返回的关卡可重放");
        }
    }

    /// <summary>黏菌枝干生成（v5）：normal/expert 可出关、路线可重放、枝干指标随结果返回。</summary>
    private void TestPhysarumGenerator()
    {
        foreach ((long seed, string tier) in new[] { (1L, "normal"), (3L, "expert") })
        {
            var cfg = new GeneratorConfig
            {
                Seed = seed,
                Difficulty = tier,
                GeneratorModel = GeneratorModel.Physarum,
                ObstacleModel = ObstacleModel.PoissonCluster,
            };
            var job = new GenerationJob(cfg, GenerationBudget.For(GenerationBudgetTier.Loading));
            GenerationResult result = job.RunToCompletion();
            Check(result != null && result.Success, $"黏菌: {seed}/{tier} 生成成功");
            if (result == null || !result.Success)
            {
                continue;
            }
            Check(ReplaySpec(LevelSpec.FromJson(result.Spec.ToJson()), result.Solution.Route),
                $"黏菌: {seed}/{tier} 路线可重放通关");
            Check(result.Metrics.TryGetValue("branch_top", out double top) && top > 0,
                $"黏菌: {seed}/{tier} 返回枝干粗壮度");
            Check(result.Metrics.TryGetValue("branch_ratio", out double ratio) && ratio >= 0 && ratio <= 1,
                $"黏菌: {seed}/{tier} 次/主枝干比值在 [0,1]");
        }
    }

    /// <summary>生成缓存与服务（S6）：LRU、命中逐字一致、缓存路线可重放。</summary>
    private void TestGenerationCache()
    {
        string dir = ProjectSettings.GlobalizePath("user://test_generation_cache");
        var cache = new GenerationCache(dir, 2);
        cache.Clear();
        cache.Put(1, "easy", 1, "{\"a\":1}");
        Check(cache.TryGet(1, "easy", 1, out string json) && json.Contains("\"a\""), "缓存: 写入后可读");
        cache.Put(2, "easy", 1, "{}");
        cache.Put(3, "easy", 1, "{}");
        Check(cache.Count == 2, $"缓存: LRU 容量 2（实际 {cache.Count}）");

        var service = new GenerationService();
        service.SetupCache(dir, 10);
        string generated = service.GenerateNow(11, "easy", "bootstrap");
        Check(!string.IsNullOrEmpty(generated), "服务: 同步生成返回 JSON");

        var service2 = new GenerationService();
        service2.SetupCache(dir, 10);
        bool hit = service2.Begin(11, "easy", "bootstrap");
        Check(hit && service2.FromCache(), "服务: 相同 seed/tier 缓存命中");
        Check(service2.ResultJson() == generated, "服务: 缓存内容逐字一致");

        using JsonDocument doc = JsonDocument.Parse(generated);
        JsonElement root = doc.RootElement;
        Check(root.GetProperty("success").GetBoolean(), "服务: 生成结果 success=true");
        string specJson = root.GetProperty("spec_json").GetString() ?? "";
        string route = root.GetProperty("route").GetString() ?? "";
        Check(!string.IsNullOrEmpty(specJson) && !string.IsNullOrEmpty(route), "服务: spec / route 非空");
        if (!string.IsNullOrEmpty(specJson) && !string.IsNullOrEmpty(route))
        {
            Check(ReplaySpec(LevelSpec.FromJson(specJson), route), "服务: 生成路线可重放通关");
        }
        Check(root.GetProperty("work_units").GetDouble() > 0, "服务: 工作单元已计量");
        cache.Clear();
    }

    private void TestGenerator()
    {
        var bands = new[] { "easy", "normal", "hard" };
        var scoresByBand = new Dictionary<string, List<int>>();
        var timings = new List<double>();
        int failed = 0;
        int replayFailed = 0;
        int differentialFailed = 0;
        int specFieldFailed = 0;
        int targetFieldFailed = 0;
        int targetDeltaSum = 0;
        int targetSamples = 0;
        var signatures = new HashSet<string>();
        var sizes = new HashSet<int>();

        foreach (string band in bands)
        {
            var scores = new List<int>();
            for (long seed = 1; seed <= 60; seed++)
            {
                var cfg = new GeneratorConfig
                {
                    Seed = seed,
                    Difficulty = band,
                    Candidates = 1,
                    MaxAttempts = 32,
                };
                ulong t0 = Time.GetTicksUsec();
                GenerationResult result = RouteFirstGenerator.GenerateCore(cfg);
                timings.Add((Time.GetTicksUsec() - t0) / 1000.0);
                if (!result.Success)
                {
                    failed++;
                    if (failed <= 5)
                    {
                        GD.PushError($"生成失败: band={band} seed={seed} reason={result.Reason}");
                    }
                    continue;
                }

                LevelSpec spec = LevelSpec.FromJson(result.Spec.ToJson());
                if (!ReplaySpec(spec, result.Solution.Route))
                {
                    replayFailed++;
                    if (replayFailed <= 5)
                    {
                        GD.PushError($"生成重放失败: band={band} seed={seed} route={result.Solution.Route}");
                    }
                    continue;
                }
                if (!ReplayBoth(spec, result.Solution.Route))
                {
                    differentialFailed++;
                    if (differentialFailed <= 5)
                    {
                        GD.PushError($"StepCore 差分失败: band={band} seed={seed}");
                    }
                    continue;
                }
                signatures.Add(result.Spec.ParamSignature);
                sizes.Add(Math.Max(result.Spec.Width, result.Spec.Height));
                if (result.Spec.SchemaVersion != 2 || string.IsNullOrEmpty(result.Spec.ParamSignature))
                {
                    specFieldFailed++;
                }
                if (result.Spec.TargetSteps != result.TargetSteps
                    || result.TargetSteps <= 0)
                {
                    targetFieldFailed++;
                }
                targetDeltaSum += result.TargetDelta;
                targetSamples++;
                scores.Add(result.Score.Difficulty);
            }
            scoresByBand[band] = scores;
        }

        Check(failed == 0, $"生成: 180 个 seed 全部成功（失败 {failed}）");
        Check(replayFailed == 0, $"生成: 全部路线可重放通关（失败 {replayFailed}）");
        Check(differentialFailed == 0, $"生成: Step 与 StepCore 逐步一致（失败 {differentialFailed}）");
        Check(specFieldFailed == 0, $"生成: v2 字段完整（失败 {specFieldFailed}）");
        Check(targetFieldFailed == 0, $"生成: 目标步数 / 分级字段完整（失败 {targetFieldFailed}）");
        double targetMeanDelta = targetDeltaSum / (double)Math.Max(1, targetSamples);
        Check(targetMeanDelta <= 6.0, $"生成: 平均目标步数偏差 {targetMeanDelta:F1} <= 6");
        Check(signatures.Count >= 20, $"生成: 参数签名多样化（{signatures.Count} 种）");
        Check(sizes.Count >= 3, $"生成: 尺寸多样化（{sizes.Count} 种）");
        GD.Print($"生成参数: 签名 {signatures.Count} 种，尺寸 {string.Join(",", sizes)}");

        var all = new List<int>();
        foreach (string band in bands)
        {
            List<int> scores = scoresByBand[band];
            all.AddRange(scores);
            double mean = 0;
            foreach (int s in scores)
            {
                mean += s;
            }
            mean /= Math.Max(1, scores.Count);
            GD.Print($"生成分布: {band} n={scores.Count} mean={mean:F1}");
        }

        if (all.Count > 1)
        {
            int min = int.MaxValue;
            int max = int.MinValue;
            double mean = 0;
            foreach (int s in all)
            {
                min = Math.Min(min, s);
                max = Math.Max(max, s);
                mean += s;
            }
            mean /= all.Count;
            double variance = 0;
            foreach (int s in all)
            {
                variance += (s - mean) * (s - mean);
            }
            variance /= all.Count;
            double stddev = Math.Sqrt(variance);
            GD.Print($"生成分布: 全体 n={all.Count} min={min} max={max} mean={mean:F1} stddev={stddev:F1}");

            Check(max - min >= 15, $"生成: 难度分范围 {max - min} >= 15");
            Check(stddev >= 4.0, $"生成: 难度分标准差 {stddev:F1} >= 4");
            double meanEasy = Mean(scoresByBand["easy"]);
            double meanHard = Mean(scoresByBand["hard"]);
            Check(meanHard >= meanEasy + 5.0, $"生成: hard 均值 {meanHard:F1} 高于 easy {meanEasy:F1} 至少 5");
        }

        if (timings.Count > 0)
        {
            timings.Sort();
            double avg = 0;
            foreach (double t in timings)
            {
                avg += t;
            }
            avg /= timings.Count;
            double p95 = timings[Math.Min(timings.Count - 1, (int)(timings.Count * 0.95))];
            GD.Print($"生成性能: avg={avg:F2} ms p95={p95:F2} ms max={timings[^1]:F2} ms");
            Check(p95 < 500.0, $"生成性能: p95 {p95:F2} ms < 500 ms（含枝干评分；Loading 预算 10s）");
        }
    }

    private static double Mean(List<int> values)
    {
        if (values.Count == 0)
        {
            return 0;
        }
        double sum = 0;
        foreach (int v in values)
        {
            sum += v;
        }
        return sum / values.Count;
    }
}
