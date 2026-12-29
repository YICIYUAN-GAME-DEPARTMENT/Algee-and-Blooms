using System;
using System.Collections.Generic;
using System.Text.Json;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// EvolutionTests 审计诊断部分：拆清硬无截断与软反例路线、宽图 GreedyEvaluated 边界校验。
/// </summary>
public partial class EvolutionTests : Node
{
    private void TestGreedyStateKeyAndHardNoCut()
    {
        // 1. 短解需截断、外围长路 0 截断可通关：NoCutHardRequired=false，保存合法反例路线
        var bypass = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 6,
            Height = 4,
            Spawn = new Cell(0, 1),
            Goal = new Cell(5, 1),
            InitialMaxLen = 5,
            FoodLenGain = 5,
            GrowthInterval = 100,
            MechanismCap = 1,
        };
        for (int y = 0; y < bypass.Height; y++)
        {
            for (int x = 0; x < bypass.Width; x++)
            {
                bypass.Floor.Add(new Cell(x, y));
            }
        }
        bypass.Foods.Add(new Cell(1, 2));
        bypass.Obstacles.Add(new Cell(2, 1));
        bypass.Obstacles.Add(new Cell(3, 1));
        var probe = new RuleState();
        probe.Setup(bypass);
        var solver = new ExactBfsSolver();
        SearchReport noCutRep = solver.SolveAStarReport(probe, 200_000, new SearchOptions { MaxCutCells = 0 });
        Check(noCutRep.Status == "SOLVABLE",
            $"HardNoCut: 绕路关 MaxCutCells=0 应可解 (actual={noCutRep.Status}, steps={noCutRep.Steps})");

        // 2. 严格必截断关：NoCutHardRequired=true 且 NoCutStatus=UNSOLVABLE
        var mustCut = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 5,
            Height = 3,
            Spawn = new Cell(0, 1),
            Goal = new Cell(4, 1),
            InitialMaxLen = 4,
            FoodLenGain = 3,
            GrowthInterval = 100,
            MechanismCap = 1,
        };
        for (int y = 0; y < mustCut.Height; y++)
        {
            for (int x = 0; x < mustCut.Width; x++)
            {
                mustCut.Floor.Add(new Cell(x, y));
            }
        }
        mustCut.Obstacles.Add(new Cell(0, 0));
        mustCut.Obstacles.Add(new Cell(1, 0));
        mustCut.Obstacles.Add(new Cell(2, 0));
        mustCut.Obstacles.Add(new Cell(3, 0));
        mustCut.Obstacles.Add(new Cell(4, 0));
        mustCut.Obstacles.Add(new Cell(0, 2));
        mustCut.Obstacles.Add(new Cell(2, 2));
        mustCut.Obstacles.Add(new Cell(3, 2));
        mustCut.Obstacles.Add(new Cell(4, 2));
        mustCut.Foods.Add(new Cell(1, 2));

        FlowerEvolutionMetrics mMust = FlowerEvolutionGenerator.AuditSpec(mustCut, null, "normal");
        Check(mMust.NoCutBlocked && mMust.NoCutHardRequired && mMust.NoCutStatus == "UNSOLVABLE",
            $"HardNoCut: 必截断关应为 hard required (blocked={mMust.NoCutBlocked}, hard={mMust.NoCutHardRequired}, status={mMust.NoCutStatus})");
        Check(mMust.GreedyEvaluated, "GreedyKey: 正常尺寸关卡 GreedyEvaluated=true");

        // 3. 构造「合法含截断路线 + 存在 0 截断替代解」校验 AuditSpec 拆清字段
        var softNoCut = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 6,
            Height = 4,
            Spawn = new Cell(0, 0),
            Goal = new Cell(5, 0),
            InitialMaxLen = 6,
            FoodLenGain = 6,
            GrowthInterval = 100,
            MechanismCap = 1,
        };
        for (int y = 0; y < softNoCut.Height; y++)
        {
            for (int x = 0; x < softNoCut.Width; x++)
            {
                softNoCut.Floor.Add(new Cell(x, y));
            }
        }
        softNoCut.Obstacles.Add(new Cell(1, 0));
        softNoCut.Obstacles.Add(new Cell(2, 0));
        softNoCut.Obstacles.Add(new Cell(3, 0));
        softNoCut.Obstacles.Add(new Cell(4, 0));
        softNoCut.Foods.Add(new Cell(0, 1));
        string routeWithCut = "SDASDDDDDWW";
        probe.Setup(softNoCut);
        bool validWithCut = RouteReplay.Verify(probe, routeWithCut, true, -1, -1, out _);
        if (validWithCut)
        {
            FlowerEvolutionMetrics mSoft = FlowerEvolutionGenerator.AuditSpec(softNoCut, routeWithCut, "normal");
            Check(!mSoft.NoCutHardRequired
                  && mSoft.NoCutStatus == "SOLVABLE"
                  && !string.IsNullOrEmpty(mSoft.NoCutCounterexampleRoute)
                  && RouteReplay.Verify(probe, mSoft.NoCutCounterexampleRoute, true, -1, -1, out _),
                $"HardNoCut: 存在 0 截断解时 NoCutHardRequired=false 且反例重放通过 " +
                $"(hard={mSoft.NoCutHardRequired}, status={mSoft.NoCutStatus}, steps={mSoft.NoCutCounterexampleSteps})");
        }
        else
        {
            Check(false, $"HardNoCut: 构造 routeWithCut 无效 ({routeWithCut})");
        }

        // 4. 宽图边界：w*h > 4096 时 GreedyEvaluated 必须为 false（不把未评估误报为已评估 0 通过）
        var hugeSpec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 65,
            Height = 65,
            Spawn = new Cell(0, 0),
            Goal = new Cell(2, 0),
            InitialMaxLen = 6,
            FoodLenGain = 2,
            GrowthInterval = 10,
            MechanismCap = 1,
        };
        hugeSpec.Floor.Add(new Cell(0, 0));
        hugeSpec.Floor.Add(new Cell(1, 0));
        hugeSpec.Floor.Add(new Cell(2, 0));
        FlowerEvolutionMetrics mHuge = FlowerEvolutionGenerator.AuditSpec(hugeSpec, "DD", "easy");
        Check(!mHuge.GreedyEvaluated && mHuge.GreedyPassedCount == 0 && mHuge.LowTurnProbePassed == 0,
            $"GreedyKey: w*h>4096 时 GreedyEvaluated=false (eval={mHuge.GreedyEvaluated}, g={mHuge.GreedyPassedCount})");
    }

    private void TestAct2WiltingEvolution()
    {
        var probe = new RuleState();

        // 1. Act 1 回归隔离：严禁产生 B 格
        FlowerEvolutionResult act1Res = FlowerEvolutionGenerator.Generate(
            20261230, "normal", new FlowerEvolutionOptions { ActId = 1, Mode = EvolutionBudgetMode.Fast });
        Check(act1Res.Success && act1Res.Spec != null && act1Res.Spec.WiltingCells.Count == 0,
            $"Act2B: Act 1 严禁产出 B 格 (ok={act1Res.Success}, B={act1Res.Spec?.WiltingCells.Count ?? -1})");

        // 2. Act 2 批量生成校验（normal + hard 各 3 个种子）
        int totalOk = 0;
        int withB = 0;
        int withBlocks = 0;
        string[] tiers = { "normal", "hard" };
        long[] seeds = { 101, 202, 303 };
        foreach (string tier in tiers)
        {
            foreach (long seed in seeds)
            {
                FlowerEvolutionResult res = FlowerEvolutionGenerator.Generate(
                    seed, tier, new FlowerEvolutionOptions { ActId = 2, Mode = EvolutionBudgetMode.Fast });
                if (!res.Success || res.Spec == null)
                {
                    continue;
                }
                totalOk++;
                probe.Setup(res.Spec);
                bool replayOk = RouteReplay.Verify(probe, res.Route, true, -1, -1, out string why);
                Check(replayOk, $"Act2B: [{tier}/{seed}] 重放通过 ({why})");

                if (res.Spec.WiltingCells.Count > 0)
                {
                    withB++;
                    var floorSet = new System.Collections.Generic.HashSet<Cell>(res.Spec.Floor);
                    var obsSet = new System.Collections.Generic.HashSet<Cell>(res.Spec.Obstacles);
                    bool allValid = true;
                    foreach (Cell bc in res.Spec.WiltingCells)
                    {
                        if (!floorSet.Contains(bc) || obsSet.Contains(bc)
                            || bc.Equals(res.Spec.Spawn) || bc.Equals(res.Spec.Goal))
                        {
                            allValid = false;
                            break;
                        }
                    }
                    Check(allValid, $"Act2B: [{tier}/{seed}] B 格全部合法");
                }
                if (res.Metrics.WiltingBlocks > 0)
                {
                    withBlocks++;
                }
            }
        }
        Check(totalOk == 6, $"Act2B: 6/6 种子生成成功 (actual={totalOk}/6)");
        Check(withB >= 5, $"Act2B: 绝大多数 Act 2 种子含 B 格 (actual={withB}/6)");
        Check(withBlocks >= 1, $"Act2B: 至少 1 个种子实现 B 实际挡花 (actual={withBlocks}/6)");

        // 3. GenerationService.SetActId(2) 端到端序列化校验
        var svc = new GenerationService();
        svc.SetGeneratorModel("evolution");
        svc.SetActId(2);
        string json = svc.GenerateNow(777, "normal", "loading");
        bool svcOk = false;
        int svcWilting = -1;
        if (!string.IsNullOrEmpty(json))
        {
            using System.Text.Json.JsonDocument doc = System.Text.Json.JsonDocument.Parse(json);
            bool okFlag = (doc.RootElement.TryGetProperty("ok", out System.Text.Json.JsonElement okEl) && okEl.GetBoolean())
                || (doc.RootElement.TryGetProperty("success", out System.Text.Json.JsonElement sEl) && sEl.GetBoolean());
            string specJson = doc.RootElement.TryGetProperty("spec_json", out System.Text.Json.JsonElement sjEl)
                ? (sjEl.GetString() ?? "") : "";
            if (okFlag && !string.IsNullOrEmpty(specJson))
            {
                LevelSpec parsedSpec = LevelSpec.FromJson(specJson);
                svcWilting = parsedSpec.WiltingCells.Count;
                svcOk = svcWilting > 0;
            }
        }
        Check(svcOk, $"Act2B: GenerationService(act=2) 序列化输出成功且含 B 格 (B={svcWilting})");
    }

    private void TestAct3TriggeredEvolution()
    {
        var probe = new RuleState();
        // 1. Act 1 回归隔离：严禁产生 A1 / C
        FlowerEvolutionResult act1Res = FlowerEvolutionGenerator.Generate(
            20261231, "normal", new FlowerEvolutionOptions { ActId = 1, Mode = EvolutionBudgetMode.Fast });
        Check(act1Res.Success && act1Res.Spec != null
                && act1Res.Spec.TriggeredBlooms.Count == 0
                && act1Res.Spec.Doors.Count == 0
                && act1Res.Spec.Keys.Count == 0,
            $"Act3A1: Act 1 严禁产出 A1/C (A1={act1Res.Spec?.TriggeredBlooms.Count ?? -1}, D={act1Res.Spec?.Doors.Count ?? -1})");

        // 2. Act 3 批量校验（normal/hard 各 3 种子）
        int totalOk = 0;
        int withA1 = 0;
        foreach (string tier in new[] { "normal", "hard" })
        {
            foreach (long seed in new long[] { 111, 222, 333 })
            {
                FlowerEvolutionResult res = FlowerEvolutionGenerator.Generate(
                    seed, tier, new FlowerEvolutionOptions { ActId = 3, Mode = EvolutionBudgetMode.Fast });
                if (!res.Success || res.Spec == null) continue;
                totalOk++;
                probe.Setup(res.Spec);
                bool replayOk = RouteReplay.Verify(probe, res.Route, true, -1, -1, out string why);
                Check(replayOk, $"Act3A1: [{tier}/{seed}] 重放通过 ({why})");
                if (res.Spec.TriggeredBlooms.Count > 0) withA1++;
                Check(res.Spec.Doors.Count == 0 && res.Spec.Keys.Count == 0,
                    $"Act3A1: [{tier}/{seed}] Act 3 不混入 C 机关");
            }
        }
        Check(totalOk == 6, $"Act3A1: 6/6 种子生成成功 (actual={totalOk}/6)");
        Check(withA1 >= 4, $"Act3A1: 绝大多数 Act 3 种子含 A1 踩板 (actual={withA1}/6)");

        // 3. GenerationService.SetActId(3) 端到端校验
        var svc = new GenerationService();
        svc.SetGeneratorModel("evolution");
        svc.SetActId(3);
        string json = svc.GenerateNow(3030, "normal", "loading");
        bool svcOk = false;
        int svcA1 = -1;
        if (!string.IsNullOrEmpty(json))
        {
            using JsonDocument doc = JsonDocument.Parse(json);
            bool okFlag = (doc.RootElement.TryGetProperty("ok", out JsonElement okEl) && okEl.GetBoolean())
                || (doc.RootElement.TryGetProperty("success", out JsonElement sEl) && sEl.GetBoolean());
            string specJson = doc.RootElement.TryGetProperty("spec_json", out JsonElement sjEl)
                ? (sjEl.GetString() ?? "") : "";
            if (okFlag && !string.IsNullOrEmpty(specJson))
            {
                LevelSpec parsed = LevelSpec.FromJson(specJson);
                svcA1 = parsed.TriggeredBlooms.Count;
                svcOk = okFlag && (svcA1 > 0 || parsed.WiltingCells.Count > 0);
            }
        }
        Check(svcOk, $"Act3A1: GenerationService(act=3) 序列化输出成功 (A1={svcA1})");
    }

    private void TestAct4KeyDoorEvolution()
    {
        var probe = new RuleState();
        int totalOk = 0;
        int withC = 0;
        int validPairs = 0;
        foreach (string tier in new[] { "normal", "hard" })
        {
            foreach (long seed in new long[] { 401, 502, 603 })
            {
                FlowerEvolutionResult res = FlowerEvolutionGenerator.Generate(
                    seed, tier, new FlowerEvolutionOptions { ActId = 4, Mode = EvolutionBudgetMode.Fast });
                if (!res.Success || res.Spec == null) continue;
                totalOk++;
                probe.Setup(res.Spec);
                bool replayOk = RouteReplay.Verify(probe, res.Route, true, -1, -1, out string why);
                Check(replayOk, $"Act4C: [{tier}/{seed}] 重放通过 ({why})");
                if (res.Spec.Doors.Count > 0)
                {
                    withC++;
                    bool allMatch = true;
                    foreach (DoorSpec d in res.Spec.Doors)
                    {
                        int keysForId = 0;
                        foreach (KeySpec k in res.Spec.Keys)
                        {
                            if (k.KeyId == d.KeyId) keysForId++;
                        }
                        if (keysForId < Math.Max(1, d.RequiredCount)) allMatch = false;
                    }
                    if (allMatch) validPairs++;
                    Check(allMatch, $"Act4C: [{tier}/{seed}] 每扇门钥匙配对充足");
                }
            }
        }
        Check(totalOk == 6, $"Act4C: 6/6 种子生成成功 (actual={totalOk}/6)");
        Check(withC >= 3, $"Act4C: 多数 Act 4 种子含钥匙门 (actual={withC}/6)");
        Check(validPairs == withC, $"Act4C: 全部钥匙门配对合法 ({validPairs}/{withC})");

        var svc = new GenerationService();
        svc.SetGeneratorModel("evolution");
        svc.SetActId(4);
        string json = svc.GenerateNow(4040, "hard", "loading");
        bool svcOk = false;
        int svcDoors = -1;
        if (!string.IsNullOrEmpty(json))
        {
            using JsonDocument doc = JsonDocument.Parse(json);
            bool okFlag = (doc.RootElement.TryGetProperty("ok", out JsonElement okEl) && okEl.GetBoolean())
                || (doc.RootElement.TryGetProperty("success", out JsonElement sEl) && sEl.GetBoolean());
            string specJson = doc.RootElement.TryGetProperty("spec_json", out JsonElement sjEl)
                ? (sjEl.GetString() ?? "") : "";
            if (okFlag && !string.IsNullOrEmpty(specJson))
            {
                LevelSpec parsed = LevelSpec.FromJson(specJson);
                svcDoors = parsed.Doors.Count;
                svcOk = okFlag && (svcDoors > 0 || parsed.TriggeredBlooms.Count > 0 || parsed.WiltingCells.Count > 0);
            }
        }
        Check(svcOk, $"Act4C: GenerationService(act=4) 序列化输出成功 (Doors={svcDoors})");
    }

    private void TestFreeRandomMixEvolution()
    {
        var probe = new RuleState();
        int totalOk = 0;
        bool sawB = false, sawA1 = false, sawC = false;
        var combos = new HashSet<string>(StringComparer.Ordinal);
        string[] tiers = { "easy", "normal", "hard", "expert" };
        long[] seeds = { 10, 20, 30 };
        foreach (string tier in tiers)
        {
            foreach (long seed in seeds)
            {
                FlowerEvolutionResult res = FlowerEvolutionGenerator.Generate(
                    seed, tier, new FlowerEvolutionOptions { ActId = 0, Mode = EvolutionBudgetMode.Fast });
                if (!res.Success || res.Spec == null) continue;
                totalOk++;
                probe.Setup(res.Spec);
                bool replayOk = RouteReplay.Verify(probe, res.Route, true, -1, -1, out string why);
                Check(replayOk, $"FreeMix: [{tier}/{seed}] 重放通过 ({why})");
                bool b = res.Spec.WiltingCells.Count > 0;
                bool a = res.Spec.TriggeredBlooms.Count > 0;
                bool c = res.Spec.Doors.Count > 0;
                if (b) sawB = true;
                if (a) sawA1 = true;
                if (c) sawC = true;
                combos.Add((b ? "B" : "") + (a ? "A" : "") + (c ? "C" : ""));
            }
        }
        Check(totalOk == 12, $"FreeMix: 12/12 自由随机种子成功 (actual={totalOk}/12)");
        Check(sawB && sawA1 && sawC, $"FreeMix: 覆盖 B/A1/C 全部三类机关 (B={sawB}, A1={sawA1}, C={sawC})");
        Check(combos.Count >= 3, $"FreeMix: 产出 >=3 种机制组合 (actual={combos.Count})");

        var svc = new GenerationService();
        svc.SetGeneratorModel("evolution");
        svc.SetActId(0);
        string json = svc.GenerateNow(9090, "expert", "loading");
        bool svcOk = false;
        if (!string.IsNullOrEmpty(json))
        {
            using JsonDocument doc = JsonDocument.Parse(json);
            bool okFlag = (doc.RootElement.TryGetProperty("ok", out JsonElement okEl) && okEl.GetBoolean())
                || (doc.RootElement.TryGetProperty("success", out JsonElement sEl) && sEl.GetBoolean());
            string specJson = doc.RootElement.TryGetProperty("spec_json", out JsonElement sjEl)
                ? (sjEl.GetString() ?? "") : "";
            svcOk = okFlag && !string.IsNullOrEmpty(specJson);
        }
        Check(svcOk, "FreeMix: GenerationService(act=0) 端到端序列化成功");
    }
}
