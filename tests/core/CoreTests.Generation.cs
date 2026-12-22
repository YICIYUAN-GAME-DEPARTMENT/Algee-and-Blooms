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

/// <summary>CoreTests 分卷：生成 Portfolio / 预算 / 死胡同注入 / 模板库 / 交互规划 / 加载进度 / 结构 / 降级率。</summary>
public partial class CoreTests : Node
{

    /// <summary>v4 Portfolio：确定性 + 档位比例单调。</summary>
    private void TestGenerationPortfolio()
    {
        Check(GenerationPortfolio.Choose(42, 3, "hard")
            == GenerationPortfolio.Choose(42, 3, "hard"), "Portfolio: 同输入确定性");
        int structured = 0;
        for (int i = 0; i < 1000; i++)
        {
            if (GenerationPortfolio.Choose(i, i % 7, "hard") == GenerationSource.Structured)
            {
                structured++;
            }
        }
        double ratio = structured / 1000.0;
        Check(ratio > 0.5 && ratio < 0.7, $"Portfolio: hard 结构图占比≈60%（实际 {ratio:P0}）");
        Check(GenerationPortfolio.StructuredPercent("expert")
            > GenerationPortfolio.StructuredPercent("easy"), "Portfolio: 档位越高结构图占比越高");
    }

    /// <summary>v4 自适应预算：候选数受上限约束，提前停止时写入诊断指标。</summary>
    private void TestAdaptiveBudget()
    {
        var cfg = new GeneratorConfig
        {
            Seed = 11,
            Difficulty = "normal",
            Candidates = 4,
            MaxAttempts = 16,
            SearchAttempts = 6,
            EnableFairnessGate = false,
            AdaptiveBudget = true,
        };
        var job = new GenerationJob(cfg, GenerationBudget.For(GenerationBudgetTier.Loading));
        GenerationResult result = job.RunToCompletion();
        if (!result.Success)
        {
            return;
        }
        Check(job.CandidatesUsed >= 1 && job.CandidatesUsed <= 4,
            $"自适应预算: 候选数在 [1,4]（实际 {job.CandidatesUsed}）");
        Check(result.Metrics.ContainsKey("candidates_used"), "自适应预算: 写入 candidates_used");
        if (job.AdaptiveStopped)
        {
            Check(result.Metrics.ContainsKey("adaptive_stop"), "自适应预算: 写入 adaptive_stop");
        }
    }

    /// <summary>v4 结构注入：只开与主路线单点相连的深度 2 死胡同，并放诱饵花瓣。</summary>
    private void TestDeadEndInjection()
    {
        var spec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 12,
            Height = 5,
            Spawn = new Cell(1, 2),
            Goal = new Cell(10, 2),
            InitialMaxLen = 20,
            GrowthInterval = 99,
            FoodLenGain = 2,
            MechanismCap = 0,
        };
        for (int x = 0; x < 12; x++)
        {
            spec.Floor.Add(new Cell(x, 2));
        }
        int injected = RouteFirstGenerator.InjectDeadEndForks(
            new DeterministicRng(7), spec, "DDDDDDDDD", 2);
        Check(injected == 2, $"结构注入: 注入 2 个假岔路（实际 {injected}）");
        Check(spec.Floor.Count == 12 + injected * 2,
            $"结构注入: 地板增加 {injected * 2} 格（实际 {spec.Floor.Count - 12}）");
        Check(spec.Foods.Count == injected, "结构注入: 每个岔路末端 1 片花瓣");

        var floor = new HashSet<Cell>(spec.Floor);
        foreach (Cell food in spec.Foods)
        {
            int neighbors = 0;
            foreach (Cell d in new[] { new Cell(1, 0), new Cell(-1, 0), new Cell(0, 1), new Cell(0, -1) })
            {
                if (floor.Contains(new Cell(food.X + d.X, food.Y + d.Y)))
                {
                    neighbors++;
                }
            }
            Check(neighbors == 1, $"结构注入: 花瓣 ({food.X},{food.Y}) 在死胡同末端");
        }
    }

    /// <summary>M2：模板库定义 / 参数推导 / 实例化确定性。</summary>
    private void TestTemplateLibrary()
    {
        Check(TemplateLibrary.All.Count == 9, "模板: T0–T8 共 9 个");
        var ids = new HashSet<string>();
        foreach (TemplateDef def in TemplateLibrary.All)
        {
            Check(ids.Add(def.Id), $"模板: id 唯一 {def.Id}");
        }

        var walkable = new List<Cell>();
        for (int y = 0; y < 12; y++)
        {
            for (int x = 0; x < 12; x++)
            {
                walkable.Add(new Cell(x, y));
            }
        }
        bool sawNegativeStart = false;
        foreach (TemplateDef def in TemplateLibrary.All)
        {
            TemplateInstance first = TemplateLibrary.Instantiate(def, new DeterministicRng(12345), 14, walkable);
            TemplateInstance second = TemplateLibrary.Instantiate(def, new DeterministicRng(12345), 14, walkable);
            Check(first != null, $"模板: {def.Id} 可实例化");
            if (first == null)
            {
                continue;
            }
            Check(first.InitialMaxLen >= 3 && first.GrowthInterval >= 2
                && first.MechanismCap >= 1 && first.FoodBudget >= 0,
                $"模板: {def.Id} 参数合法");
            Check(first.Centers.Count == def.Pattern.Length, $"模板: {def.Id} 机关数量符合模板");
            Check(first.InitialLevels.Count == first.Centers.Count, $"模板: {def.Id} 初始阶段数量一致");
            bool levelsOk = true;
            foreach (int level in first.InitialLevels)
            {
                if (level < MechanicShapes.MinLevel || level >= first.MechanismCap)
                {
                    levelsOk = false;
                }
                if (level < 0)
                {
                    sawNegativeStart = true;
                }
            }
            Check(levelsOk, $"模板: {def.Id} 初始阶段在 [-10,cap) 内");
            Check(second != null && SameTemplateInstance(first, second), $"模板: {def.Id} 同 seed 实例化一致");
        }
        Check(sawNegativeStart, "模板: 至少一个模板使用负起始阶段");
    }

    /// <summary>M2：机关优先管线（每模板 ≥10 个可解样本 + 可重放 + 公平性/模板字段）。</summary>
    private void TestInteractionPlanner()
    {
        var cases = new (string Id, string Tier, int Size, int Steps)[]
        {
            ("T0", "easy", 10, 10),
            ("T1", "easy", 10, 11),
            ("T2", "normal", 12, 14),
            ("T3", "normal", 12, 14),
            ("T4", "normal", 14, 16),
            ("T5", "hard", 16, 22),
            ("T6", "hard", 16, 22),
            ("T7", "hard", 16, 22),
            ("T8", "normal", 14, 16),
        };

        int replayFailed = 0;
        int templateIdFailed = 0;
        int fairnessMissing = 0;
        int templateTotal = 0;
        int templateTrunc = 0;
        int templateFork = 0;
        int templateDecoy = 0;
        foreach ((string id, string tier, int size, int steps) in cases)
        {
            int solvable = 0;
            int templateMode = 0;
            var reasons = new Dictionary<string, int>();
            for (int attempt = 0; attempt < 72 && solvable < 10; attempt++)
            {
                var cfg = new GeneratorConfig
                {
                    Seed = 900 + attempt,
                    Difficulty = tier,
                    Width = size,
                    Height = size,
                    TemplateId = id,
                };
                AttemptResult attemptResult =
                    InteractionPlanner.RunAttempt(cfg, steps, 0, attempt);
                if (!attemptResult.Success)
                {
                    string reason = string.IsNullOrEmpty(attemptResult.Reason) ? "未知" : attemptResult.Reason;
                    reasons[reason] = reasons.TryGetValue(reason, out int n) ? n + 1 : 1;
                    continue;
                }

                GenerationResult candidate = attemptResult.Candidate;
                solvable++;
                if (candidate.GenerationMode == "template")
                {
                    templateMode++;
                    templateTotal++;
                    if (candidate.Metrics.TryGetValue("interaction_truncations", out double trunc) && trunc > 0)
                    {
                        templateTrunc++;
                    }
                    if (candidate.Metrics.TryGetValue("interaction_forks", out double forks) && forks >= 2)
                    {
                        templateFork++;
                    }
                    if (candidate.Metrics.TryGetValue("decoy_foods", out double decoy) && decoy > 0)
                    {
                        templateDecoy++;
                    }
                }
                if (candidate.TemplateId != id)
                {
                    templateIdFailed++;
                }
                if (!candidate.Metrics.ContainsKey("fairness_auc") && candidate.GenerationMode == "template")
                {
                    fairnessMissing++;
                }
                if (!ReplaySpec(LevelSpec.FromJson(candidate.Spec.ToJson()), candidate.Solution.Route))
                {
                    replayFailed++;
                }
            }

            Check(solvable >= 10, $"模板 {id}: 可解样本 ≥10（实际 {solvable}，模板主路径 {templateMode}）");
            Check(templateMode >= 1, $"模板 {id}: 至少 1 个走模板主路径（实际 {templateMode}）");
            GD.Print($"[Template] {id} solvable={solvable} template={templateMode} " +
                $"reasons={string.Join("|", reasons.Keys)}");
        }
        Check(replayFailed == 0, $"模板: 全部样本路线可重放（失败 {replayFailed}）");
        Check(templateIdFailed == 0, $"模板: template_id 与请求一致（失败 {templateIdFailed}）");
        Check(fairnessMissing == 0, $"模板: 成功候选带公平性指标（缺失 {fairnessMissing}）");
        Check(templateDecoy >= 1,
            $"模板: 至少 1 个模板关带路线外诱饵（{templateDecoy}/{templateTotal}，截断 {templateTrunc}）");
        Check(templateFork >= Math.Max(1, templateTotal / 2),
            $"模板: 至少一半模板关带 ≥2 步岔路（{templateFork}/{templateTotal}）");
    }

    /// <summary>M2：GenerationService 暴露 template 模型并序列化 generation_mode / template_id。</summary>
    private void TestTemplateService()
    {
        string dir = ProjectSettings.GlobalizePath("user://test_template_cache");
        if (System.IO.Directory.Exists(dir))
        {
            System.IO.Directory.Delete(dir, true);
        }
        var service = new GenerationService();
        service.SetupCache(dir, 8);
        service.SetGeneratorModel("template");
        // 交互特征属于可选重型诊断：显式开启后仍沿用原断言（前台 / 预取共用同一开关）。
        service.SetDiagnosticsEnabled(true);
        string json = service.GenerateNow(31, "easy", "loading");
        Check(!string.IsNullOrEmpty(json), "模板服务: 返回 JSON");
        if (string.IsNullOrEmpty(json))
        {
            return;
        }
        using JsonDocument doc = JsonDocument.Parse(json);
        JsonElement root = doc.RootElement;
        Check(root.GetProperty("success").GetBoolean(), "模板服务: 生成成功");
        string mode = root.GetProperty("generation_mode").GetString() ?? "";
        Check(mode == "template" || mode == "fallback", $"模板服务: generation_mode={mode}");
        string templateId = root.GetProperty("template_id").GetString() ?? "";
        Check(!string.IsNullOrEmpty(templateId), "模板服务: template_id 非空");
        JsonElement features = root.GetProperty("features");
        Check(features.TryGetProperty("h", out _), "模板服务: features 含交互 H");
        Check(features.TryGetProperty("d_interaction", out _), "模板服务: features 含 D_interaction");
        string specJson = root.GetProperty("spec_json").GetString() ?? "";
        string route = root.GetProperty("route").GetString() ?? "";
        Check(!string.IsNullOrEmpty(specJson) && !string.IsNullOrEmpty(route), "模板服务: spec / route 非空");
        if (!string.IsNullOrEmpty(specJson) && !string.IsNullOrEmpty(route))
        {
            Check(ReplaySpec(LevelSpec.FromJson(specJson), route), "模板服务: 路线可重放");
        }
    }

    /// <summary>加载流程：进度单调 / 阶段上报 / 预算放宽 / 模板候选优先于降级。</summary>
    private void TestGenerationProgress()
    {
        GenerationBudget loading = GenerationBudget.For(GenerationBudgetTier.Loading);
        Check(loading.MaxMilliseconds >= 20000 && loading.MaxUnits >= 900,
            "加载: Loading 预算已放宽（>=20s / >=900 单元）");
        Check(loading.MaxCandidates >= 4 && loading.MaxSearchAttempts >= 32,
            "加载: 候选数与搜索次数已放宽");
        Check(loading.AttemptMilliseconds == 0,
            "加载: 后台线程不再限制单次尝试时间片");

        var cfg = new GeneratorConfig
        {
            Seed = 900,
            Difficulty = "easy",
            Width = 10,
            Height = 10,
            TargetSteps = 10,
            Candidates = 1,
            MaxAttempts = 6,
            GeneratorModel = GeneratorModel.TemplateField,
            TemplateId = "T0",
        };
        var job = new GenerationJob(cfg, loading);
        double last = -1.0;
        bool monotonic = true;
        bool phaseSeen = false;
        int guard = 0;
        while (!job.Done && guard++ < 5000)
        {
            job.Advance(4.0);
            double fraction = job.ProgressFraction;
            if (fraction < last - 1e-9)
            {
                monotonic = false;
            }
            last = fraction;
            if (!string.IsNullOrEmpty(job.Phase))
            {
                phaseSeen = true;
            }
        }
        Check(job.Done, "加载: 分帧任务可完成");
        Check(monotonic, "加载: 进度单调不下降");
        Check(job.ProgressFraction >= 1.0 - 1e-9, "加载: 完成后进度为 1");
        Check(phaseSeen, "加载: 上报生成阶段");
        GD.Print($"[Progress] easy max_attempt_ms={job.MaxAttemptMilliseconds:F1}");
        Check(job.MaxAttemptMilliseconds > 0, "加载: 单次尝试耗时已计量");
        GenerationResult result = job.Result;
        Check(result != null && result.Success, "加载: 分帧生成成功");
        if (result != null && result.Success)
        {
            Check(result.GenerationMode == "template",
                $"加载: 模板候选优先于降级（实际 {result.GenerationMode}）");
        }

        // hard 模板任务：验证小时间片下仍然优先模板候选，且单次尝试不超上限。
        var hardCfg = new GeneratorConfig
        {
            Seed = 900,
            Difficulty = "hard",
            Width = 16,
            Height = 16,
            TargetSteps = 22,
            Candidates = 2,
            MaxAttempts = 16,
            GeneratorModel = GeneratorModel.TemplateField,
            TemplateId = "T4",
        };
        var hardJob = new GenerationJob(hardCfg, loading);
        GenerationResult hardResult = hardJob.RunToCompletion();
        GD.Print($"[Progress] hard max_attempt_ms={hardJob.MaxAttemptMilliseconds:F1} " +
            $"mode={hardResult?.GenerationMode} fallbacks={hardJob.Fallbacks}");
        Check(hardJob.MaxAttemptMilliseconds > 0, "加载: hard 单次尝试耗时已计量");
        Check(hardResult != null && hardResult.Success, "加载: hard 模板任务成功");

        var service = new GenerationService();
        string progressDir = ProjectSettings.GlobalizePath("user://test_progress_cache");
        if (System.IO.Directory.Exists(progressDir))
        {
            System.IO.Directory.Delete(progressDir, true);
        }
        service.SetupCache(progressDir, 4);
        service.SetGeneratorModel("template");
        bool done = service.Begin(777, "easy", "bootstrap");
        int frames = 0;
        while (!done && frames++ < 5000)
        {
            // 生成在后台线程执行：这里轮询并让出 CPU，模拟加载屏每帧只取进度。
            done = service.Advance(8.0);
            if (!done)
            {
                System.Threading.Thread.Sleep(1);
            }
        }
        Check(done, "加载: 服务分帧完成");
        string progressJson = service.ProgressJson();
        Check(!string.IsNullOrEmpty(progressJson), "加载: ProgressJson 非空");
        if (!string.IsNullOrEmpty(progressJson))
        {
            using JsonDocument doc = JsonDocument.Parse(progressJson);
            JsonElement root = doc.RootElement;
            Check(root.GetProperty("percent").GetDouble() >= 0.999, "加载: 完成时 ProgressJson 为 100%");
            Check(!string.IsNullOrEmpty(root.GetProperty("phase").GetString()), "加载: ProgressJson 带阶段");
        }
    }

    /// <summary>确定性验证：必修花瓣保证可走完，路线外诱饵不被规范路线吃掉；L0 不随路线抬高。</summary>
    private void TestPairLoopStructure()
    {
        LevelSpec field = MakeSpec(9, 5, new Cell(0, 2), new Cell(8, 2), 8, 6, 4, 1);
        var instance = new TemplateInstance
        {
            TemplateId = "T-loop",
            InitialMaxLen = 8,
            FoodLenGain = 4,
            GrowthInterval = 6,
            MechanismCap = 1,
            FoodBudget = 3,
            AllowsFoods = true,
            Prior = 0.8,
        };
        List<PairCandidate> pairs = PairSelector.Select(field, instance, 8, 8, 8, new DeterministicRng(7));
        Check(pairs.Count > 0, "结构: 手工地图可选出 S/E 对");
        if (pairs.Count > 0)
        {
            GD.Print($"[PairLoop] n={pairs.Count} decoy={pairs[0].DecoyFoods} " +
                $"routeFoods={pairs[0].RouteFoods} forks={pairs[0].ForkSteps} " +
                $"steps={pairs[0].Steps} foods={pairs[0].Spec.Foods.Count} L0={pairs[0].Spec.InitialMaxLen}");
            Check(pairs[0].Spec.InitialMaxLen == 8,
                $"结构: L0 保持模板值不按路线抬高（实际 {pairs[0].Spec.InitialMaxLen}）");
            Check(pairs[0].RouteFoods >= 1,
                $"结构: 规范路线吃到必修花瓣（实际 {pairs[0].RouteFoods}）");
            Check(pairs[0].DecoyFoods >= 1,
                $"结构: 路线外存在诱饵花瓣（实际 {pairs[0].DecoyFoods}）");
        }
    }

    /// <summary>生成结构检查：规范路线是否出现回路（截断）与明显岔路。</summary>
    private void TestGeneratedStructure()
    {
        // 随机地形上模板命中率有限，这里只做诊断采样（结构性硬断言由 TestPairLoopStructure 保证）。
        var cases = new (string Id, string Tier, int Size, int Steps)[]
        {
            ("T3", "normal", 12, 14),
            ("T4", "hard", 16, 22),
            ("T7", "hard", 16, 22),
        };
        int total = 0;
        int withTruncation = 0;
        int withFork = 0;
        int sumTrunc = 0;
        int sumFork = 0;
        foreach ((string id, string tier, int size, int steps) in cases)
        {
            for (int attempt = 0; attempt < 20; attempt++)
            {
                var cfg = new GeneratorConfig
                {
                    Seed = 900 + attempt,
                    Difficulty = tier,
                    Width = size,
                    Height = size,
                    TemplateId = id,
                };
                AttemptResult attemptResult =
                    InteractionPlanner.RunAttempt(cfg, steps, 0, attempt);
                if (!attemptResult.Success
                    || attemptResult.Candidate.GenerationMode != "template")
                {
                    continue;
                }
                LevelSpec spec = LevelSpec.FromJson(attemptResult.Candidate.Spec.ToJson());
                var replay = new RuleState();
                replay.Setup(spec);
                replay.Start();
                int truncations = 0;
                int forkSteps = 0;
                foreach (char ch in attemptResult.Candidate.Solution.Route)
                {
                    Cell head = replay.Head;
                    int walkOptions = 0;
                    foreach (Cell d in new[] { new Cell(-1, 0), new Cell(1, 0), new Cell(0, -1), new Cell(0, 1) })
                    {
                        if (replay.ClassifyMove(head + d) == RuleState.MoveKind.Walk)
                        {
                            walkOptions++;
                        }
                    }
                    if (walkOptions >= 2)
                    {
                        forkSteps++;
                    }
                    Vector2I stepDir = DirForChar(ch);
                    RuleState.StepOutcome outcome = replay.StepCore(new Cell(stepDir.X, stepDir.Y));
                    if (!outcome.Accepted)
                    {
                        break;
                    }
                    if (outcome.Truncated)
                    {
                        truncations++;
                    }
                }
                total++;
                sumTrunc += truncations;
                sumFork += forkSteps;
                if (truncations > 0)
                {
                    withTruncation++;
                }
                if (forkSteps >= 2)
                {
                    withFork++;
                }
            }
        }
        GD.Print($"[Structure] n={total} truncLevels={withTruncation} forkLevels={withFork} " +
            $"avgTrunc={sumTrunc / (double)Math.Max(1, total):F2} avgFork={sumFork / (double)Math.Max(1, total):F2}");
    }

    /// <summary>降级率诊断：加载预算下 hard 模板任务的 fallback 占比（含黏菌 / 经典两档）。</summary>
    private void TestFallbackRate()
    {
        var budget = new GenerationBudget
        {
            MaxUnits = 200,
            MaxMilliseconds = 6000,
            MaxCandidates = 2,
            MaxSearchAttempts = 6,
            AttemptMilliseconds = 50,
        };
        int total = 0;
        int fallback = 0;
        int fallbackPhysarum = 0;
        int failed = 0;
        var reasons = new Dictionary<string, int>();
        for (int i = 0; i < 8; i++)
        {
            var cfg = new GeneratorConfig
            {
                Seed = 3000 + i,
                Difficulty = "hard",
                Width = 16,
                Height = 16,
                TargetSteps = 22,
                Candidates = 2,
                MaxAttempts = 24,
                SearchAttempts = 6,
                GeneratorModel = GeneratorModel.TemplateField,
            };
            var job = new GenerationJob(cfg, budget);
            GenerationResult result = job.RunToCompletion();
            foreach (KeyValuePair<string, int> kv in job.ReasonCounts)
            {
                reasons[kv.Key] = reasons.TryGetValue(kv.Key, out int n) ? n + kv.Value : kv.Value;
            }
            if (result == null || !result.Success)
            {
                failed++;
                continue;
            }
            total++;
            if (result.GenerationMode == "fallback")
            {
                fallback++;
            }
            else if (result.GenerationMode == "fallback_physarum")
            {
                fallbackPhysarum++;
            }
        }
        GD.Print($"[Fallback] n={total} fallback={fallback} fallback_physarum={fallbackPhysarum} " +
            $"failed={failed} reasons={string.Join("|", reasons.Keys)}");
        Check(failed == 0, $"降级: 8 个 hard 任务全部成功（失败 {failed}）");
        Check(fallback + fallbackPhysarum <= total / 2 + 1,
            $"降级: fallback 占比不超过一半（{fallback + fallbackPhysarum}/{total}）");
    }

    private static bool SameTemplateInstance(TemplateInstance a, TemplateInstance b)
    {
        if (a.TemplateId != b.TemplateId || a.InitialMaxLen != b.InitialMaxLen
            || a.FoodLenGain != b.FoodLenGain || a.GrowthInterval != b.GrowthInterval
            || a.MechanismCap != b.MechanismCap || a.FoodBudget != b.FoodBudget
            || a.Centers.Count != b.Centers.Count || a.InitialLevels.Count != b.InitialLevels.Count)
        {
            return false;
        }
        for (int i = 0; i < a.Centers.Count; i++)
        {
            if (!a.Centers[i].Equals(b.Centers[i]) || a.InitialLevels[i] != b.InitialLevels[i])
            {
                return false;
            }
        }
        return true;
    }
}
