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

/// <summary>CoreTests 分卷：A* 与审计 / V6 证书 / 承诺合成 / 批次 / 生成模型 / 舞台模板。</summary>
public partial class CoreTests : Node
{

    /// <summary>A* 契约 + 反事实审计开关（v6 S0）。</summary>
    private void TestSearchAStarAndAudit()
    {
        RuleState st = MakeState(4, 4, new Vector2I(0, 0), new Vector2I(3, 3),
            new Godot.Collections.Array(), new Godot.Collections.Array(), new Godot.Collections.Array(),
            8, 6, 2, 4);
        st.Start();

        Godot.Collections.Dictionary bfs = new ExactBfsSolver().Solve(st, 200_000);
        st.Start();
        SearchReport astar = new ExactBfsSolver().SolveAStarReport(st, 200_000, new SearchOptions());
        Check(bfs["status"].AsString() == "SOLVABLE", "A*: 对照片段 BFS 可解");
        Check(astar.Status == "SOLVABLE" && astar.Steps == bfs["steps"].AsInt32(),
            $"A*: 与 BFS 步数一致（{astar.Status}/{astar.Steps} vs {bfs["steps"].AsInt32()}）");
        Check(astar.Gap == 0 && astar.BestUpper == astar.Steps, "A*: 找到终点时 gap=0");
        Check(RouteReplay.Verify(st, astar.Route, true, -1, -1, out _), "A*: 返回路线重放通关");

        SearchReport tiny = new ExactBfsSolver().SolveAStarReport(st, 1, new SearchOptions());
        Check(tiny.Status == "UNKNOWN", "A*: 预算耗尽返回 UNKNOWN");
        Check(!tiny.Exhaustive, "A*: 预算耗尽不宣称穷尽");

        SearchReport incumbent = new ExactBfsSolver().SolveAStarReport(st, 200_000,
            new SearchOptions { IncumbentRoute = astar.Route });
        Check(incumbent.IncumbentUsed && incumbent.BestUpper == astar.Steps,
            "A*: incumbent 被接受并作为上界");
        Check(incumbent.Gap == 0, "A*: incumbent 最优时 gap=0");

        var runner = new CounterfactualRunner();
        Godot.Collections.Dictionary shieldOff = runner.RunShieldOff(st, 5_000, "");
        Check(shieldOff["kind"].AsString() == "shield_off", "审计: shield_off 类型");
        Check(!shieldOff["shield_enabled"].AsBool(), "审计: shield_off 关闭身体遮挡");

        Godot.Collections.Dictionary shortTrunc = runner.RunShortTruncOnly(st, 5_000, 1, "");
        Check(shortTrunc["kind"].AsString() == "short_trunc_only", "审计: short_trunc_only 类型");
        Check(shortTrunc["max_cut_cells"].AsInt32() == 1, "审计: short_trunc_only 截断上限生效");

        RuleState mech = MakeState(5, 5, new Vector2I(0, 0), new Vector2I(4, 4),
            new Godot.Collections.Array(),
            new Godot.Collections.Array { new Vector2I(2, 2) },
            new Godot.Collections.Array { 0 },
            5, 3, 2, 2);
        mech.Start();
        Godot.Collections.Dictionary gate = runner.RunGateShift(mech, 5_000, 1, "");
        Check(gate["kind"].AsString() == "gate_shift", "审计: gate_shift 类型");
        Check(gate["param"].AsInt32() == 1, "审计: gate_shift 位移参数");
    }

    /// <summary>V6 承诺分析 / 证书 / 多重解：用 L1–L7 锚点打印并校验关键正反例。</summary>
    private void TestV6Certificates()
    {
        var routes = new Dictionary<int, string>();
        string goldenJson = FileAccess.GetFileAsString("res://tests/fixtures/levels_expected.json");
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
            string witnessJson = FileAccess.GetFileAsString($"res://tests/fixtures/witnesses/level_{id:00}.json");
            if (!string.IsNullOrEmpty(witnessJson))
            {
                using JsonDocument doc = JsonDocument.Parse(witnessJson);
                routes[id] = doc.RootElement.GetProperty("route").GetString() ?? "";
            }
        }

        var anchorD = new Dictionary<int, double>();
        string anchorJson = FileAccess.GetFileAsString("res://tests/fixtures/v6_anchors.json");
        if (!string.IsNullOrEmpty(anchorJson))
        {
            using JsonDocument doc = JsonDocument.Parse(anchorJson);
            foreach (JsonElement anchor in doc.RootElement.GetProperty("anchors").EnumerateArray())
            {
                anchorD[int.Parse(anchor.GetProperty("id").GetString()!.Substring(1))] =
                    anchor.GetProperty("d_raw").GetDouble();
            }
        }

        var options = new V6ScoringOptions
        {
            EnableMultiplicity = true,
            MultiplicityNodeBudget = 800_000,
            MultiplicityMaxCount = 5_000,
            EnableShieldNecessity = true,
            CounterfactualBudget = 6_000_000,
            EnablePolicies = true,
            PolicyOptions = new SimplePolicyOptions
            {
                SolveBudget = 2_000_000,
                ShortTruncK = 8,
            },
        };

        V6Certificate l6 = null;
        V6Certificate l7 = null;
        for (int id = 1; id <= 7; id++)
        {
            string specJson = FileAccess.GetFileAsString($"res://tests/fixtures/anchors/level_{id:00}.json");
            Check(!string.IsNullOrEmpty(specJson), $"V6: L{id} spec 可读");
            if (string.IsNullOrEmpty(specJson) || !routes.TryGetValue(id, out string route))
            {
                continue;
            }

            LevelSpec spec = LevelSpec.FromJson(specJson);
            V6Certificate cert = V6Scorer.Build(spec, route, options);
            if (id == 6)
            {
                l6 = cert;
            }
            if (id == 7)
            {
                l7 = cert;
            }

            GD.Print($"[V6] L{id} band={cert.Band} D={cert.DFinal:F1} struct={cert.DStruct:F1} " +
                $"forced={cert.ForcedCutCount}/{cert.MaxForcedCut} tactical={cert.TacticalTrimCount}/{cert.MaxTacticalCut} " +
                $"shield={cert.ShieldGrowths}growth/{cert.ShieldCellTurns}cell necc={cert.ShieldNecessity}" +
                $"({cert.ShieldNecessityMeasured}/{cert.ShieldNecessityEstimated}) " +
                $"gates={cert.GateCount}/margin={cert.MinGateMargin} " +
                $"mult={cert.MultiplicityOptimal}+{cert.MultiplicityNear} est={cert.MultiplicityEstimated} " +
                $"slack={cert.MinSlack} " +
                $"policies={cert.PolicyExcluded}/{cert.PolicyMeasured} shortTruncGap={cert.TruncationEconomyGap}");
            Check(cert.ReplayOk, $"V6: L{id} 规范路线重放合法");
            if (anchorD.TryGetValue(id, out double expectedD))
            {
                Check(Math.Abs(cert.DFinal - expectedD) < 0.3,
                    $"V6: L{id} D_final {cert.DFinal:F2} 与锚点 {expectedD:F2} 一致");
            }
        }

        Check(l7 != null && l7.MaxForcedCut >= 20, "V6: L7 满身长强制截断 >= 20");
        Check(l6 != null && l6.MaxForcedCut == 0 && l6.MaxTacticalCut >= 5,
            "V6: L6 大截断是战术截断（MaxForcedCut=0）");
        Check(l6 != null && l6.MultiplicityOptimal > 1 && !l6.MultiplicityEstimated,
            "V6: L6 多重解 >=2 且计数精确");
        Check(l7 != null && l7.MultiplicityOptimal >= 1,
            "V6: L7 至少找到 1 个最优终点状态");
        Check(l6 != null && l6.GateCount > 0 && l6.MinGateMargin <= 1 && l6.PolicyExcluded >= 3,
            "V6: L6 门余量 + 简单策略排除（TE1 证据）");
        Check(l7 != null && l7.TruncationEconomyGap == 2,
            "V6: L7 短截断比规范解多 2 步（TE2）");
        Check(l7 != null && l7.Commitments.Exists(c => c.Type == "TE2"),
            "V6: L7 证书含 TE2");
    }

    /// <summary>S2 原型：环岛 base stage → 参数采样 → FC1 + Π_simple 证据筛选。</summary>
    private void TestCommitmentSynthesizer()
    {
        string specJson = FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_07.json");
        string witnessJson = FileAccess.GetFileAsString("res://tests/fixtures/witnesses/level_07.json");
        Check(!string.IsNullOrEmpty(specJson) && !string.IsNullOrEmpty(witnessJson),
            "Synth: L7 base stage + witness 可读");
        if (string.IsNullOrEmpty(specJson) || string.IsNullOrEmpty(witnessJson))
        {
            return;
        }

        LevelSpec baseStage = LevelSpec.FromJson(specJson);
        using JsonDocument doc = JsonDocument.Parse(witnessJson);
        string baseRoute = doc.RootElement.GetProperty("route").GetString() ?? "";

        LevelSpec ring = RingStageBuilder.Build();
        Check(ring.Floor.Count + ring.Obstacles.Count == 152 && ring.Obstacles.Count == 43
            && ring.Foods.Count == 5 && ring.MechCenters.Count == 2,
            $"RingStageBuilder: floor+obs={ring.Floor.Count + ring.Obstacles.Count} " +
            $"obstacles={ring.Obstacles.Count} foods={ring.Foods.Count} mech={ring.MechCenters.Count}");
        Check(ring.Spawn.Equals(new Cell(12, 15)) && ring.Goal.Equals(new Cell(30, 15)),
            "RingStageBuilder: spawn/goal 与 L7 一致");
        var ringState = new RuleState();
        ringState.Setup(ring);
        Check(RouteReplay.Verify(ringState, baseRoute, true, -1, -1, out _),
            "RingStageBuilder: L7 witness 在运行时模板上重放通过");

        var options = new CommitmentSynthOptions
        {
            Attempts = 6,
            IncludeBaseCandidate = false,
            ScreenBudget = 2_000_000,
            PolicySolveBudget = 2_000_000,
            MultiplicityNodeBudget = 500_000,
            PreserveBodyParams = true,
            IntervalDeltaMin = -1,
            IntervalDeltaMax = 1,
            MechDeltaMin = -1,
            MechDeltaMax = 1,
        };
        CommitmentSynthResult result = CommitmentSynthesizer.GenerateFromBase(
            baseStage, baseRoute, 12345, options);
        Check(result.Success, $"Synth: 生成成功（{result.Reason}）");
        if (!result.Success)
        {
            return;
        }
        Check(result.Spec != null && result.Certificate != null, "Synth: 返回 spec + certificate");
        Check(result.Attempts > 1, "Synth: 变异候选成功（非 base 回显）");
        Check(result.Certificate.MaxForcedCut >= 8,
            $"Synth: FC1={result.Certificate.MaxForcedCut} >= 8");
        Check(result.Certificate.TruncationEconomyGap > 0 || result.Certificate.PolicyExcluded >= 2,
            "Synth: 具备 TE2 或 Π_simple 排除证据");
        Check(result.Certificate.Band is "hard" or "expert" or "expert+",
            $"Synth: band={result.Certificate.Band}");
        GD.Print($"[Synth] attempts={result.Attempts} steps={result.Steps} " +
            $"band={result.Certificate.Band} FC1={result.Certificate.MaxForcedCut} " +
            $"policy={result.Certificate.PolicyExcluded}/{result.Certificate.PolicyMeasured} " +
            $"gap={result.Certificate.TruncationEconomyGap} D={result.Certificate.DFinal:F1}");

        CommitmentSynthResult runtime = CommitmentSynthesizer.Generate(777, new CommitmentSynthOptions
        {
            Attempts = 1,
            IncludeBaseCandidate = true,
            ScreenBudget = 2_000_000,
            PolicySolveBudget = 1_000_000,
            MultiplicityNodeBudget = 300_000,
        });
        Check(runtime.Success && runtime.Certificate != null,
            $"Synth: 运行时 RingStageBuilder 路径成功（{runtime.Reason}）");
        if (runtime.Success)
        {
            GD.Print($"[SynthRuntime] steps={runtime.Steps} band={runtime.Certificate.Band} " +
                $"FC1={runtime.Certificate.MaxForcedCut}");
        }
    }

    /// <summary>S2 原型批次：多 seed 下承诺优先生成的成功率与 band 分布。</summary>
    private void TestCommitmentBatch()
    {
        string specJson = FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_07.json");
        string witnessJson = FileAccess.GetFileAsString("res://tests/fixtures/witnesses/level_07.json");
        if (string.IsNullOrEmpty(specJson) || string.IsNullOrEmpty(witnessJson))
        {
            Check(false, "SynthBatch: base fixture 缺失");
            return;
        }
        LevelSpec baseStage = LevelSpec.FromJson(specJson);
        using JsonDocument doc = JsonDocument.Parse(witnessJson);
        string baseRoute = doc.RootElement.GetProperty("route").GetString() ?? "";
        var options = new CommitmentSynthOptions
        {
            Attempts = 6,
            IncludeBaseCandidate = false,
            ScreenBudget = 2_000_000,
            PolicySolveBudget = 1_000_000,
            MultiplicityNodeBudget = 300_000,
            PreserveBodyParams = true,
        };

        int ok = 0;
        int expert = 0;
        const int seeds = 30;
        for (int seed = 1; seed <= seeds; seed++)
        {
            CommitmentSynthResult result = CommitmentSynthesizer.GenerateFromBase(
                baseStage, baseRoute, seed, options);
            if (!result.Success)
            {
                continue;
            }
            ok++;
            if (result.Certificate != null
                && result.Certificate.Band is "expert" or "expert+")
            {
                expert++;
            }
        }
        GD.Print($"[SynthBatch] success={ok}/{seeds} expert={expert}");
        Check(ok >= 1, $"SynthBatch: 至少 1 个 seed 成功（{ok}/{seeds}）");
        Check(expert >= 1, $"SynthBatch: 至少 1 个 expert（{expert}/{seeds}）");
    }

    /// <summary>GeneratorModel.Commitment 接入 GenerationJob 的端到端验证。</summary>
    private void TestCommitmentGenerationModel()
    {
        var cfg = new GeneratorConfig
        {
            Seed = 4244,
            Difficulty = "expert",
            GeneratorModel = GeneratorModel.Commitment,
            Candidates = 1,
            SearchAttempts = 1,
        };
        GenerationResult result = new GenerationJob(
            cfg, GenerationBudget.Unlimited(), diagnosticsEnabled: true).RunToCompletion();
        Check(result.Success, $"CommitmentModel: 生成成功（{result.Reason}）");
        if (!result.Success)
        {
            return;
        }
        Check(result.GenerationMode == "commitment", $"CommitmentModel: mode={result.GenerationMode}");
        Check(result.Certificate != null,
            "CommitmentModel: certificate 存在");
        Check(result.Certificate.Band is "normal" or "hard" or "expert" or "expert+",
            $"CommitmentModel: band={result.Certificate.Band}");
        GD.Print($"[CommitmentModel] steps={result.Solution.Steps} " +
            $"band={result.Certificate.Band} FC1={result.Certificate.MaxForcedCut} " +
            $"score={result.Score?.Difficulty}");
    }

    private void TestCommitmentStageTemplates()
    {
        foreach (string id in new[] { "L4", "L5", "L6", "L7" })
        {
            CommitmentStageTemplate stage = CommitmentStageLibrary.GetById(id);
            var options = new CommitmentSynthOptions
            {
                Attempts = 1,
                IncludeBaseCandidate = true,
                ScreenBudget = 2_000_000,
                PolicySolveBudget = 2_000_000,
                MultiplicityNodeBudget = 300_000,
                MinForcedCut = stage.MinForcedCut,
            };
            CommitmentSynthResult result = CommitmentSynthesizer.GenerateFromBase(
                stage.Spec, stage.RouteHint, 1, options);
            GD.Print($"[StageTemplate] {id} success={result.Success} reason={result.Reason} " +
                $"steps={result.Steps} band={result.Certificate?.Band} " +
                $"fc1={result.Certificate?.MaxForcedCut} " +
                $"policy={result.Certificate?.PolicyExcluded}/{result.Certificate?.PolicyMeasured}");
            Check(result.Success, $"StageTemplate: {id} identity 成功（{result.Reason}）");
        }
    }

    private void TestCommitmentSmokeSeeds()
    {
        foreach (long seed in new[] { 20261125L, 20261126L, 20261127L, 20261128L })
        {
            var cfg = new GeneratorConfig
            {
                Seed = seed,
                Difficulty = "expert",
                GeneratorModel = GeneratorModel.Commitment,
                Candidates = 1,
                SearchAttempts = 1,
            };
            var watch = System.Diagnostics.Stopwatch.StartNew();
            GenerationResult result = RouteFirstGenerator.GenerateCore(cfg);
            watch.Stop();
            GD.Print($"[CommitSeeds] seed={seed} success={result.Success} " +
                $"steps={result.Solution?.Steps} mode={result.GenerationMode} " +
                $"reason={result.Reason} ms={watch.Elapsed.TotalMilliseconds:F0}");
            Check(result.Success, $"CommitSeeds: seed={seed} 成功（{result.Reason}）");
        }
    }
}
