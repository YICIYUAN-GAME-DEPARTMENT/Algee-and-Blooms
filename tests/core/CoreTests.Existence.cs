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

/// <summary>CoreTests 分卷：存在性验证 / 族 / expert 族 / 规范路线 / 存在性生成模型 / 路线管线。</summary>
public partial class CoreTests : Node
{

    /// <summary>
    /// v6.1 P0：L1–L7 固定参数在各自 Tmax 下必须存在解；
    /// 收紧 Tmax 必须拒绝，预算耗尽必须返回 unknown 而不是谎报无解。
    /// </summary>
    private void TestExistenceVerifier()
    {
        int[] tmaxByLevel = { 0, 9, 12, 19, 17, 19, 33, 50 };
        int[] expectedSteps = { 0, 9, 12, 19, 17, 19, 33, 50 };
        int solvable = 0;
        for (int id = 1; id <= 7; id++)
        {
            string specJson = FileAccess.GetFileAsString($"res://tests/fixtures/anchors/level_{id:00}.json");
            Check(!string.IsNullOrEmpty(specJson), $"Existence: L{id} spec 可读");
            if (string.IsNullOrEmpty(specJson))
            {
                continue;
            }

            LevelSpec spec = LevelSpec.FromJson(specJson);
            ExistenceResult result = ExistenceVerifier.Verify(spec, tmaxByLevel[id]);
            Check(result.Status == ExistenceResult.Solvable,
                $"Existence: L{id} Tmax={tmaxByLevel[id]} solvable（{result.Status}/{result.Reason}）");
            Check(result.Steps == expectedSteps[id],
                $"Existence: L{id} 见证 {result.Steps} 步 == {expectedSteps[id]}");
            solvable += result.Exists ? 1 : 0;
            GD.Print($"[Existence] L{id} status={result.Status} steps={result.Steps} " +
                $"states={result.States} expanded={result.Expanded} ms={result.ElapsedMs}");
        }
        Check(solvable == 7, "Existence: L1–L7 全部 solvable");

        string l1Json = FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_01.json");
        if (!string.IsNullOrEmpty(l1Json))
        {
            LevelSpec l1 = LevelSpec.FromJson(l1Json);
            ExistenceResult tight = ExistenceVerifier.Verify(l1, 4);
            Check(tight.Status == ExistenceResult.Unsolvable,
                $"Existence: L1 Tmax=4 收紧后 unsolvable（{tight.Status}）");
        }

        var walled = new LevelSpec
        {
            SchemaVersion = 2,
            Width = 5,
            Height = 5,
            Spawn = new Cell(0, 0),
            Goal = new Cell(4, 4),
            InitialMaxLen = 10,
            FoodLenGain = 1,
            GrowthInterval = 99,
            MechanismCap = 4,
        };
        for (int y = 0; y < 5; y++)
        {
            for (int x = 0; x < 5; x++)
            {
                walled.Floor.Add(new Cell(x, y));
            }
        }
        walled.Obstacles.Add(new Cell(3, 4));
        walled.Obstacles.Add(new Cell(4, 3));
        ExistenceResult unreachable = ExistenceVerifier.Verify(walled, 50);
        Check(unreachable.Status == ExistenceResult.Unsolvable,
            $"Existence: 终点被围死 -> unsolvable（{unreachable.Status}）");

        string l7Json = FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_07.json");
        if (!string.IsNullOrEmpty(l7Json))
        {
            LevelSpec l7 = LevelSpec.FromJson(l7Json);
            ExistenceResult budget = ExistenceVerifier.Verify(l7, 50, 1);
            Check(budget.Status == ExistenceResult.Unknown,
                $"Existence: 预算熔断 -> unknown（{budget.Status}）");
        }
    }

    /// <summary>v6.1 P1：L1–L4 生成族的结构不变量、存在性接受与确定性。</summary>
    private void TestExistenceFamilies()
    {
        int totalOk = 0;
        foreach (ExistenceFamily family in ExistenceFamilyGenerator.P1Families)
        {
            int ok = 0;
            for (long seed = 1; seed <= 6; seed++)
            {
                long familySeed = seed * 1000 + 17;
                FamilyGenerationResult result =
                    ExistenceFamilyGenerator.Generate(family, familySeed);
                Check(result.Success,
                    $"Family {family} seed={familySeed}: 存在性通过（{result.Reason}）");
                if (!result.Success)
                {
                    continue;
                }
                ok++;
                totalOk++;

                LevelSpec spec = result.Spec;
                Check(result.Existence != null && result.Existence.Status == ExistenceResult.Solvable,
                    $"Family {family} seed={familySeed}: existence_status=solvable");
                Check(result.Existence.Steps >= 0 && result.Existence.Steps <= result.Tmax,
                    $"Family {family} seed={familySeed}: 见证 {result.Existence.Steps} ≤ Tmax {result.Tmax}");
                Check(spec.GenerationSource == "existence",
                    $"Family {family} seed={familySeed}: generation_source=existence");
                Check(spec.Spawn.Equals(spec.Goal) == false,
                    $"Family {family} seed={familySeed}: s/g 不同");

                switch (family)
                {
                    case ExistenceFamily.OpenPath:
                        Check(spec.Foods.Count == 0 && spec.Obstacles.Count == 0
                            && spec.MechCenters.Count == 0 && spec.InitialMaxLen == 12,
                            "Family OpenPath: 无食物 / 障碍 / 机关，L0=12");
                        Check(spec.Width * spec.Height >= 40 && spec.Width * spec.Height <= 60,
                            $"Family OpenPath: V={spec.Width * spec.Height} ∈ [40,60]");
                        break;
                    case ExistenceFamily.FoodChain:
                        Check(spec.Foods.Count is >= 1 and <= 2 && spec.MechCenters.Count == 0
                            && spec.InitialMaxLen == 3 && spec.FoodLenGain == 4,
                            $"Family FoodChain: F={spec.Foods.Count} 无机关 L0=3 Δ=4");
                        Check(spec.Width * spec.Height >= 55 && spec.Width * spec.Height <= 75,
                            $"Family FoodChain: V={spec.Width * spec.Height} ∈ [55,75]");
                        break;
                    case ExistenceFamily.ObstacleDetour:
                        Check(spec.Obstacles.Count is >= 1 and <= 4
                            && spec.Foods.Count is >= 1 and <= 2 && spec.MechCenters.Count == 0,
                            $"Family ObstacleDetour: O={spec.Obstacles.Count} F={spec.Foods.Count}");
                        Check(spec.Width * spec.Height >= 65 && spec.Width * spec.Height <= 85,
                            $"Family ObstacleDetour: V={spec.Width * spec.Height} ∈ [65,85]");
                        break;
                    case ExistenceFamily.MechPulse:
                        Check(spec.MechCenters.Count == 1
                            && spec.GrowthInterval is >= 3 and <= 4
                            && spec.Foods.Count is >= 1 and <= 3
                            && spec.InitialMaxLen == 9 && spec.FoodLenGain == 9,
                            $"Family MechPulse: K=1 I={spec.GrowthInterval} L0=9 Δ=9");
                        Check(spec.Width * spec.Height >= 75 && spec.Width * spec.Height <= 95,
                            $"Family MechPulse: V={spec.Width * spec.Height} ∈ [75,95]");
                        break;
                }
            }
            Check(ok == 6, $"Family {family}: 6/6 生成成功");

            FamilyGenerationResult first =
                ExistenceFamilyGenerator.Generate(family, 1017);
            FamilyGenerationResult again =
                ExistenceFamilyGenerator.Generate(family, 1017);
            Check(first.Success && again.Success && first.Spec.ToJson() == again.Spec.ToJson(),
                $"Family {family}: 同 seed 同 spec（确定性）");
        }
        Check(totalOk == 24, "Family: P1 四族共 24 个候选全部通过存在性");
    }

    /// <summary>v6.1 P2：L5–L7 生成族的结构不变量与存在性接受。</summary>
    private void TestExistenceExpertFamilies()
    {
        var families = new[]
        {
            ExistenceFamily.FoodGate,
            ExistenceFamily.LongBodyGate,
            ExistenceFamily.RingForcedCut,
        };
        int totalOk = 0;
        foreach (ExistenceFamily family in families)
        {
            int ok = 0;
            for (long seed = 1; seed <= 3; seed++)
            {
                long familySeed = seed * 7919 + 13;
                FamilyGenerationResult result =
                    ExistenceFamilyGenerator.Generate(family, familySeed);
                Check(result.Success,
                    $"ExpertFamily {family} seed={familySeed}: 存在性通过（{result.Reason}）");
                if (!result.Success)
                {
                    continue;
                }
                ok++;
                totalOk++;

                LevelSpec spec = result.Spec;
                int v = spec.Width * spec.Height;
                Check(result.Existence != null
                    && result.Existence.Status == ExistenceResult.Solvable
                    && result.Existence.Steps <= result.Tmax,
                    $"ExpertFamily {family} seed={familySeed}: 见证 {result.Existence?.Steps} ≤ {result.Tmax}");

                switch (family)
                {
                    case ExistenceFamily.FoodGate:
                        Check(v is >= 130 and <= 160,
                            $"ExpertFamily FoodGate: V={v} ∈ [130,160]");
                        Check(spec.Foods.Count is >= 3 and <= 5
                            && spec.MechCenters.Count is >= 2 and <= 4
                            && spec.GrowthInterval == 6,
                            $"ExpertFamily FoodGate: F={spec.Foods.Count} K={spec.MechCenters.Count} I=6");
                        Check(ObstacleRatio(spec) is >= 0.12 and <= 0.23,
                            $"ExpertFamily FoodGate: 障碍率 {ObstacleRatio(spec):P0}");
                        break;
                    case ExistenceFamily.LongBodyGate:
                        Check(v is >= 90 and <= 110,
                            $"ExpertFamily LongBodyGate: V={v} ∈ [90,110]");
                        Check(spec.Foods.Count is >= 2 and <= 4
                            && spec.MechCenters.Count is >= 3 and <= 5
                            && spec.GrowthInterval == 6,
                            $"ExpertFamily LongBodyGate: F={spec.Foods.Count} K={spec.MechCenters.Count}");
                        Check(spec.InitialMaxLen is >= 2 and <= 4
                            && spec.FoodLenGain is >= 7 and <= 9,
                            $"ExpertFamily LongBodyGate: L0={spec.InitialMaxLen} Δ={spec.FoodLenGain}");
                        Check(spec.MechInitialLevels.Count > 0
                            && spec.MechInitialLevels.TrueForAll(a => a is >= -6 and <= -2),
                            "ExpertFamily LongBodyGate: 机关初始阶段 ∈ [-6,-2]");
                        break;
                    case ExistenceFamily.RingForcedCut:
                        Check(spec.Floor.Count is >= 90 and <= 140,
                            $"ExpertFamily RingForcedCut: V(floor)={spec.Floor.Count} ∈ [90,140]");
                        Check(spec.Foods.Count is >= 4 and <= 6
                            && spec.MechCenters.Count == 2
                            && spec.GrowthInterval == 6,
                            $"ExpertFamily RingForcedCut: F={spec.Foods.Count} K={spec.MechCenters.Count}");
                        Check(spec.InitialMaxLen is >= 6 and <= 8
                            && spec.FoodLenGain is >= 4 and <= 6,
                            $"ExpertFamily RingForcedCut: L0={spec.InitialMaxLen} Δ={spec.FoodLenGain}");
                        Check(spec.Obstacles.Contains(new Cell(spec.Width / 2, spec.Height / 2)),
                            "ExpertFamily RingForcedCut: 中心岛存在（环岛骨架）");
                        break;
                }
            }
            Check(ok == 3, $"ExpertFamily {family}: 3/3 生成成功");

            FamilyGenerationResult first =
                ExistenceFamilyGenerator.Generate(family, 7919 + 13);
            FamilyGenerationResult again =
                ExistenceFamilyGenerator.Generate(family, 7919 + 13);
            Check(first.Success && again.Success
                && first.Spec.ToJson() == again.Spec.ToJson(),
                $"ExpertFamily {family}: 同 seed 同 spec（确定性）");
        }
        Check(totalOk == 9, "ExpertFamily: P2 三族共 9 个候选全部通过存在性");
    }

    private static double ObstacleRatio(LevelSpec spec)
    {
        int cells = spec.Width * spec.Height;
        return cells > 0 ? spec.Obstacles.Count / (double)cells : 0;
    }

    /// <summary>v6.1 P3：后台规范路线服务能独立求解、重放合法并支持取消。</summary>
    private void TestCanonicalRouteSolver()
    {
        string specJson = FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_07.json");
        Check(!string.IsNullOrEmpty(specJson), "RouteSolver: L7 spec 可读");
        if (string.IsNullOrEmpty(specJson))
        {
            return;
        }

        var solver = new CanonicalRouteSolver();
        Check(solver.Begin(specJson), "RouteSolver: Begin 启动后台线程");
        string status = solver.Wait();
        Check(status == "found", $"RouteSolver: status=found（{status}/{solver.Reason}）");
        Check(solver.Steps == 50 && solver.Route.Length == 50,
            $"RouteSolver: steps={solver.Steps} route_len={solver.Route.Length}");
        Check(solver.Score > 0, $"RouteSolver: score={solver.Score}");

        var state = new RuleState();
        state.Setup(LevelSpec.FromJson(specJson));
        Check(RouteReplay.Verify(state, solver.Route, true, -1, -1, out _),
            "RouteSolver: 后台路线重放合法");
        GD.Print($"[RouteSolver] status={status} steps={solver.Steps} score={solver.Score} " +
            $"expanded={solver.Expanded} ms={solver.ElapsedMs}");

        var cancelled = new CanonicalRouteSolver();
        cancelled.Begin(specJson);
        cancelled.Stop();
        Check(cancelled.Status == "unknown",
            $"RouteSolver: 立即取消 -> unknown（{cancelled.Status}）");
    }

    /// <summary>v6.1 P4：存在性生成模型只输出 spec + pending，不等待路线。</summary>
    private void TestExistenceGenerationModel()
    {
        foreach (string tier in new[] { "normal", "expert" })
        {
            var cfg = new GeneratorConfig
            {
                Seed = 424242,
                Difficulty = tier,
                GeneratorModel = GeneratorModel.Existence,
                Candidates = 1,
                SearchAttempts = 1,
                EnableFairnessGate = true,
            };
            // 证书属于可选重型诊断：显式开启后保留原断言。
            var job = new GenerationJob(cfg, GenerationBudget.Unlimited(), diagnosticsEnabled: true);
            GenerationResult result = job.RunToCompletion();
            Check(result.Success, $"ExistenceModel {tier}: 生成成功（{result.Reason}）");
            if (!result.Success)
            {
                continue;
            }
            if (tier == "expert")
            {
                // 质量分支：expert 走 Commitment 环岛合成，直接带路线与证书。
                Check(result.GenerationMode == "commitment",
                    $"ExistenceModel expert: generation_mode={result.GenerationMode}");
                Check(result.Solution != null && !string.IsNullOrEmpty(result.Solution.Route),
                    "ExistenceModel expert: 带规范路线");
                Check(result.Certificate != null
                    && result.Certificate.Band is "hard" or "expert" or "expert+",
                    $"ExistenceModel expert: band={result.Certificate?.Band}");
                Check(result.Certificate != null && result.Certificate.MaxForcedCut > 0,
                    $"ExistenceModel expert: FC1={result.Certificate?.MaxForcedCut}");
            }
            else
            {
                Check(result.GenerationMode == "existence"
                    && result.ExistenceStatus == "solvable"
                    && result.RouteStatus == "pending",
                    $"ExistenceModel {tier}: existence=solvable / route=pending");
                Check(result.Spec != null && result.Spec.GenerationSource == "existence",
                    "ExistenceModel: generation_source=existence");
                Check(result.Solution != null && string.IsNullOrEmpty(result.Solution.Route)
                    && result.Solution.Steps == 0,
                    "ExistenceModel: 生成阶段不输出路线");
                Check(result.Tmax > 0 && result.ExistenceSteps >= 0,
                    $"ExistenceModel: Tmax={result.Tmax} witness={result.ExistenceSteps}");
            }
            GD.Print($"[ExistenceModel] tier={tier} mode={result.GenerationMode} " +
                $"family={result.TemplateId} band={result.Certificate?.Band} " +
                $"tmax={result.Tmax} witness={result.ExistenceSteps}");
        }
    }

    /// <summary>v6.1 P3+P4：pending 结果后台补路线并写回缓存，二次加载命中 found。</summary>
    private void TestExistenceRoutePipeline()
    {
        string cacheDir = ProjectSettings.GlobalizePath("user://test_existence_route_cache");
        new GenerationCache(cacheDir, 4).Clear();

        var service = new GenerationService();
        service.SetupCache(cacheDir, 4);
        service.SetGeneratorModel("existence");
        string json = service.GenerateNow(20261202, "normal", "loading");
        Check(!string.IsNullOrEmpty(json), "RoutePipeline: 生成结果可读");
        if (string.IsNullOrEmpty(json))
        {
            return;
        }

        using (JsonDocument doc = JsonDocument.Parse(json))
        {
            JsonElement root = doc.RootElement;
            Check(root.GetProperty("route_status").GetString() == "pending",
                "RoutePipeline: 生成阶段 route_status=pending");
            Check(root.GetProperty("route").GetString() == "",
                "RoutePipeline: 生成阶段 route 为空");
            Check(root.GetProperty("existence_status").GetString() == "solvable",
                "RoutePipeline: existence_status=solvable");
        }

        string status = "pending";
        for (int i = 0; i < 500 && status == "pending"; i++)
        {
            System.Threading.Thread.Sleep(10);
            using JsonDocument poll = JsonDocument.Parse(service.PollRoute());
            status = poll.RootElement.GetProperty("status").GetString() ?? "unknown";
        }
        Check(status == "found", $"RoutePipeline: 后台求解 status={status}");

        using (JsonDocument patched = JsonDocument.Parse(service.ResultJson()))
        {
            JsonElement root = patched.RootElement;
            Check(root.GetProperty("route_status").GetString() == "found",
                "RoutePipeline: 路线完成后 route_status=found");
            Check((root.GetProperty("route").GetString() ?? "").Length > 0,
                "RoutePipeline: 路线已写回");
            Check(root.GetProperty("steps").GetInt32() > 0,
                "RoutePipeline: 步数已写回");
        }

        var reload = new GenerationService();
        reload.SetupCache(cacheDir, 4);
        reload.SetGeneratorModel("existence");
        Check(reload.Begin(20261202, "normal", "loading"),
            "RoutePipeline: 二次加载缓存命中");
        using (JsonDocument cached = JsonDocument.Parse(reload.ResultJson()))
        {
            Check(cached.RootElement.GetProperty("route_status").GetString() == "found",
                "RoutePipeline: 缓存中的路线状态为 found");
        }
    }
}
