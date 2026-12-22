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

/// <summary>CoreTests 分卷：覆盖锥 / 时间展开 / 危险场 / 公平门 / 交互指标 / 分数校准。</summary>
public partial class CoreTests : Node
{

    /// <summary>M1：覆盖锥（单中心 / cap / 初始阶段 / 并集）。</summary>
    private void TestCoverageCone()
    {
        var narrow = new CoverageCone(new Cell(5, 5), 0, 1);
        Check(narrow.StageAt(new Cell(5, 5)) == 0, "覆盖锥: 中心 stage=0");
        Check(narrow.StageAt(new Cell(6, 5)) == 1, "覆盖锥: 十字 stage=1");
        Check(narrow.StageAt(new Cell(6, 6)) == CoverageCone.Never, "覆盖锥: cap=1 不覆盖 3x3 角");
        Check(narrow.TimeAt(new Cell(6, 5), 3) == 3, "覆盖锥: 覆盖时刻 = stage×I");
        Check(narrow.TimeAt(new Cell(6, 6), 3) == CoverageCone.Never, "覆盖锥: 不覆盖格时刻为 Never");

        var wide = new CoverageCone(new Cell(0, 0), 1, 4);
        Check(wide.StageAt(new Cell(0, 0)) == 0, "覆盖锥: 初始阶段抵消中心");
        Check(wide.StageAt(new Cell(1, 0)) == 0, "覆盖锥: stage 不为负");
        Check(wide.StageAt(new Cell(1, 1)) == 1, "覆盖锥: 3x3 角 stage=1");
        Check(wide.StageAt(new Cell(2, 1)) == 3, "覆盖锥: 5x5 去角 stage=3");
        Check(wide.StageAt(new Cell(2, 2)) == CoverageCone.Never, "覆盖锥: 超出 cap 不覆盖");

        var union = CoverageCone.Union(new[]
        {
            new CoverageCone(new Cell(0, 0), 0, 4),
            new CoverageCone(new Cell(2, 0), 0, 4),
        });
        Check(union.TryGetValue(new Cell(1, 0), out int stage) && stage == 1,
            "覆盖锥: 并集取最小 stage");
        Check(!union.ContainsKey(new Cell(9, 9)), "覆盖锥: 并集不含远处格");
    }

    /// <summary>M1：R1 时间展开（Latest / slack / 可行核 / 单调性 / 食物层）。</summary>
    private void TestTimeExpandedModel()
    {
        var spec = MakeSpec(5, 5, new Cell(0, 0), new Cell(4, 0), 5, 6, 2, 4,
            foods: new[] { new Cell(2, 2), new Cell(4, 4) });
        var model = new TimeExpandedModel(spec, 20);

        Check(model.GrowthCount(0) == 0, "R1: g(0)=0");
        Check(model.GrowthCount(model.GrowthInterval) == 0, "R1: 无机关时 g_max=0");
        Check(model.GrowthCount(5) == 0, "R1: 未到周期不生长");
        Check(model.LengthAt(0) == 5 && model.LengthAt(2) == 9, "R1: L(k)=L0+ΔL·k");

        Check(model.IsReachable(0, 0, new Cell(0, 0)), "R1: 开局可达出生点");
        Check(!model.IsReachable(0, 0, new Cell(4, 4)), "R1: 开局不可达远处");
        Check(!model.IsReachable(0, 8, new Cell(4, 4)), "R1: 吃花层不进 k=0");
        Check(model.IsReachable(1, 8, new Cell(4, 4)), "R1: 进入食物格使 k=1");

        Check(model.LatestTime(0, new Cell(0, 0)) == 16, "R1: 空场 Latest(S)=T−dist");
        Check(model.LatestTime(0, new Cell(4, 4)) == 16, "R1: 后续吃花可扩大身长（Latest 取上界）");
        Check(model.LatestTime(0, new Cell(4, 4)) == model.LatestTime(2, new Cell(4, 4)),
            "R1: Latest 随 k 收敛到同一上界");
        Check(model.Slack(0, 0, new Cell(0, 0)) == 16, "R1: slack = Latest − t");

        var shortSpec = MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 2), 3, 6, 2, 4);
        var shortModel = new TimeExpandedModel(shortSpec, 20);
        Check(shortModel.LatestTime(0, new Cell(0, 0)) == -1, "R1: 身长不足时无法到达终点");
        Check(!shortModel.IsViable(0, 0, new Cell(0, 0)), "R1: 身长不足时开局不可行");

        int monotonicBreaks = 0;
        for (int y = 0; y < 5; y++)
        {
            for (int x = 0; x < 5; x++)
            {
                var cell = new Cell(x, y);
                for (int k = 0; k < model.FoodCount; k++)
                {
                    if (model.LatestTime(k + 1, cell) < model.LatestTime(k, cell))
                    {
                        monotonicBreaks++;
                    }
                }
            }
        }
        Check(monotonicBreaks == 0, $"R1: Latest 随 k 单调（逆向 {monotonicBreaks}）");

        // 单格走廊：侧边机关在第 3 步覆盖唯一通路 -> 只能开局后短窗口通过。
        var gateSpec = MakeSpec(5, 3, new Cell(0, 0), new Cell(4, 0), 12, 3, 2, 1,
            mechCenters: new[] { new Cell(2, 1) }, mechLevels: new[] { 0 },
            obstacles: new[]
            {
                new Cell(0, 1), new Cell(1, 1), new Cell(2, 1), new Cell(3, 1), new Cell(4, 1),
                new Cell(0, 2), new Cell(1, 2), new Cell(2, 2), new Cell(3, 2), new Cell(4, 2),
            });
        var gate = new TimeExpandedModel(gateSpec, 20);
        Check(gate.GrowthCount(3) == 1 && gate.CoverStageOf(new Cell(2, 0)) == 1,
            "R1: 走廊机关第 3 步生长");
        Check(gate.LatestTime(0, new Cell(0, 0)) == 1, "R1: 闸门只允许开局后短窗口通过");
        Check(gate.LatestTime(0, new Cell(1, 0)) == 2, "R1: 闸门前一格 Latest=2");
        Check(!gate.IsViable(0, 2, new Cell(0, 0)), "R1: 晚一步出发不可行");
        Check(gate.IsViable(0, 1, new Cell(1, 0)), "R1: 窗口内到达闸门前可行");
    }

    /// <summary>M1：R1 与 RuleState 的 coverStep / 覆盖时刻逐格一致，且真实路线前缀落在可行核内。</summary>
    private void TestTimeExpandedModelVsRuleState()
    {
        Dictionary<int, string> routes = LoadGoldenRoutes();
        foreach (int id in new[] { 4, 5 })
        {
            string specJson = FileAccess.GetFileAsString($"res://tests/fixtures/anchors/level_{id:00}.json");
            LevelSpec spec = LevelSpec.FromJson(specJson);
            var state = new RuleState();
            state.Setup(spec);
            if (!routes.TryGetValue(id, out string route))
            {
                Check(false, $"R1: L{id} 缺少黄金路线");
                continue;
            }
            int horizon = Math.Max(TimeExpandedModel.DefaultHorizon(spec), route.Length + 8);
            var model = new TimeExpandedModel(spec, horizon);

            Check(model.GMax == state.GMax, $"R1: L{id} g_max 与 RuleState 一致");
            int stageMismatch = 0;
            int timeMismatch = 0;
            int interval = Math.Max(spec.GrowthInterval, 1);
            for (int y = spec.Origin.Y; y < spec.Origin.Y + spec.Height; y++)
            {
                for (int x = spec.Origin.X; x < spec.Origin.X + spec.Width; x++)
                {
                    var cell = new Cell(x, y);
                    int expected = state.CoverSteps.TryGetValue(cell, out int coverStep)
                        ? coverStep
                        : TimeExpandedModel.INF;
                    if (model.CoverStageOf(cell) != expected)
                    {
                        stageMismatch++;
                    }
                    int expectedTime = expected >= TimeExpandedModel.INF
                        ? TimeExpandedModel.INF
                        : expected * interval;
                    if (model.CoverTimeOf(cell) != expectedTime)
                    {
                        timeMismatch++;
                    }
                }
            }
            Check(stageMismatch == 0, $"R1: L{id} coverStep 逐格一致（差异 {stageMismatch}）");
            Check(timeMismatch == 0, $"R1: L{id} 覆盖时刻逐格一致（差异 {timeMismatch}）");
            Check(model.CoverStageOf(spec.Spawn) == TimeExpandedModel.INF, $"R1: L{id} 出生点不被覆盖");
            Check(model.CoverStageOf(spec.Goal) == TimeExpandedModel.INF, $"R1: L{id} 终点不被覆盖");

            var replay = new RuleState();
            replay.Setup(spec);
            replay.Start();
            int k = 0;
            bool sound = true;
            for (int i = 0; i < route.Length; i++)
            {
                Vector2I dir = DirForChar(route[i]);
                var stepDir = new Cell(dir.X, dir.Y);
                Cell next = replay.Head + stepDir;
                RuleState.StepOutcome outcome = replay.StepCore(stepDir);
                if (!outcome.Accepted)
                {
                    sound = false;
                    break;
                }
                if (outcome.Truncated)
                {
                    // R1 不建模身体 / 截断；截断目标格的真实合法性无法在松弛层表达。
                    continue;
                }
                if (spec.Foods.Contains(next))
                {
                    k = Math.Min(k + 1, model.FoodCount);
                }
                if (!model.IsReachable(k, i + 1, replay.Head) || !model.IsViable(k, i + 1, replay.Head))
                {
                    sound = false;
                    break;
                }
            }
            Check(sound, $"R1: L{id} 真实路线前缀都在可行核内");
        }
    }

    /// <summary>M1：感知危险场（不穿墙、时间软化、确定性、值域）。</summary>
    private void TestDangerField()
    {
        var walled = MakeSpec(7, 3, new Cell(0, 2), new Cell(6, 2), 12, 6, 2, 4,
            mechCenters: new[] { new Cell(0, 0) }, mechLevels: new[] { 4 },
            obstacles: new[] { new Cell(3, 0), new Cell(3, 1), new Cell(3, 2) });
        var wallModel = new TimeExpandedModel(walled, 20);
        var wallField = new PerceivedDangerField(wallModel);
        Check(wallField.At(new Cell(1, 1), 0) > 0.0, "危险场: 机关附近有危险值");
        Check(wallField.At(new Cell(5, 1), 0) == 0.0, "危险场: 不穿墙扩散（墙后恒为 0）");

        var softened = MakeSpec(7, 1, new Cell(0, 0), new Cell(6, 0), 12, 3, 2, 4,
            mechCenters: new[] { new Cell(2, 0) }, mechLevels: new[] { 0 });
        var softModel = new TimeExpandedModel(softened, 20);
        var softField = new PerceivedDangerField(softModel);
        Check(softField.At(new Cell(3, 0), 0) < softField.At(new Cell(3, 0), 10),
            "危险场: 覆盖临近时危险升高");

        var repeatField = new PerceivedDangerField(softModel);
        int deterministicBreaks = 0;
        int rangeBreaks = 0;
        for (int t = 0; t <= softModel.Horizon; t++)
        {
            for (int x = 0; x < 7; x++)
            {
                var cell = new Cell(x, 0);
                double value = softField.At(cell, t);
                if (value < 0.0 || value > 1.0)
                {
                    rangeBreaks++;
                }
                if (Math.Abs(value - repeatField.At(cell, t)) > 1e-12)
                {
                    deterministicBreaks++;
                }
            }
        }
        Check(rangeBreaks == 0, "危险场: 值域在 [0,1]");
        Check(deterministicBreaks == 0, "危险场: 同输入同输出（确定性）");
    }

    /// <summary>M1：公平性（AUC 手算、无机关全 safe、时间陷阱判 unsafe）。</summary>
    private void TestFairness()
    {
        var ranked = new List<BranchSample>
        {
            new() { Perceived = 0.9, Unsafe = true },
            new() { Perceived = 0.8, Unsafe = false },
        };
        Check(Math.Abs(FairnessEvaluator.Auc(ranked) - 1.0) < 1e-9, "公平性: AUC 正确排序=1");
        ranked[0].Perceived = 0.2;
        Check(Math.Abs(FairnessEvaluator.Auc(ranked) - 0.0) < 1e-9, "公平性: AUC 反向=0");
        ranked[0].Perceived = 0.8;
        Check(Math.Abs(FairnessEvaluator.Auc(ranked) - 0.5) < 1e-9, "公平性: AUC 打平=0.5");
        Check(Math.Abs(FairnessEvaluator.Auc(
            new List<BranchSample> { new() { Perceived = 0.2, Unsafe = false } }) - 1.0) < 1e-9,
            "公平性: 全 safe 边界=1");
        Check(Math.Abs(FairnessEvaluator.Auc(
            new List<BranchSample> { new() { Perceived = 0.2, Unsafe = true } }) - 0.0) < 1e-9,
            "公平性: 全 unsafe 边界=0");

        var open = MakeSpec(5, 5, new Cell(0, 0), new Cell(4, 0), 12, 6, 2, 4);
        var openModel = new TimeExpandedModel(open, 20);
        var openReport = new FairnessEvaluator(open, openModel, new PerceivedDangerField(openModel))
            .Evaluate("DDDD");
        Check(openReport.BranchCount > 0, "公平性: 空场存在分支样本");
        Check(openReport.UnsafeCount == 0 && openReport.Auc == 1.0, "公平性: 空场无 unsafe 分支");
        Check(openReport.MinMuFair == 1.0 && openReport.Passed(), "公平性: 空场通过");

        // 时间陷阱：走廊旁的垂直死路在下一轮生长后入口被封，分支无法回溯。
        var trap = MakeSpec(7, 4, new Cell(0, 2), new Cell(6, 2), 12, 4, 2, 4,
            mechCenters: new[] { new Cell(3, 3) }, mechLevels: new[] { 0 },
            obstacles: new[]
            {
                new Cell(2, 0), new Cell(2, 1),
                new Cell(4, 0), new Cell(4, 1),
            });
        var trapModel = new TimeExpandedModel(trap, 24);
        var trapReport = new FairnessEvaluator(trap, trapModel, new PerceivedDangerField(trapModel))
            .Evaluate("DDDDDD");
        Check(trapReport.BranchCount > 0, "公平性: 陷阱关存在分支样本");
        Check(trapReport.UnsafeCount >= 1, "公平性: 时间陷阱分支被判 unsafe");
        Check(trapReport.Auc >= 0.0 && trapReport.Auc <= 1.0, "公平性: AUC 在 [0,1]");
        Check(trapReport.MinMuFair >= 0.0 && trapReport.MinMuFair <= 1.0, "公平性: μ_fair 在 [0,1]");
    }

    /// <summary>v4 设计公平门：支配差距 / 诱饵必败 / 机关必要。</summary>
    private void TestDesignFairnessGate()
    {
        // 1) 规范解比最优解长 4 步：应报告支配捷径。
        LevelSpec open = MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 0), 20, 99, 2, 0);
        var verifyOptions = new DesignFairnessOptions
        {
            AssumeCanonicalOptimal = false,
            Strict = false,
        };
        DesignFairnessReport dominated = DesignFairnessGate.Evaluate(open, "SSDDWW", verifyOptions);
        Check(dominated.DominanceGap == 4, $"公平门: 支配差距=4（实际 {dominated.DominanceGap}）");
        Check(!dominated.DominanceFree && !dominated.Passed, "公平门: 存在支配捷径时拒绝");

        DesignFairnessReport optimal = DesignFairnessGate.Evaluate(open, "DD", verifyOptions);
        Check(optimal.DominanceFree && optimal.CanonicalNearOptimal && optimal.Passed,
            "公平门: 最优规范解通过");

        // 2) 诱饵必败：吃 (0,2) 后最短胜利 6 步 > 2 + 2。
        LevelSpec decoy = MakeSpec(5, 5, new Cell(0, 0), new Cell(2, 0), 20, 99, 2, 0,
            foods: new[] { new Cell(0, 2) });
        var strictOptions = new DesignFairnessOptions
        {
            AssumeCanonicalOptimal = true,
            Strict = true,
        };
        DesignFairnessReport decoyReport = DesignFairnessGate.Evaluate(decoy, "DD", strictOptions);
        Check(decoyReport.DecoysChecked == 1 && decoyReport.DecoysProven == 1,
            "公平门: 必败诱饵被证明");
        Check(decoyReport.Passed, "公平门: 必败诱饵通过严格门");

        // 3) 无害诱饵：吃 (1,1) 后 4 步即可胜利（≤ 2 + 2），不算陷阱。
        LevelSpec harmless = MakeSpec(5, 5, new Cell(0, 0), new Cell(2, 0), 20, 99, 2, 0,
            foods: new[] { new Cell(1, 1) });
        DesignFairnessReport harmlessReport = DesignFairnessGate.Evaluate(harmless, "DD", strictOptions);
        Check(harmlessReport.DecoysHarmless == 1 && !harmlessReport.DecoyProofPassed,
            "公平门: 无害诱饵被识别");
        Check(!harmlessReport.Passed, "公平门: 严格模式拒绝无害诱饵");

        // 4) 机关必要：初始机关封住直路 (2,0)，删除后最优 6→4。
        LevelSpec gate = MakeSpec(5, 3, new Cell(0, 0), new Cell(4, 0), 20, 99, 2, 4,
            mechCenters: new[] { new Cell(2, 0) }, mechLevels: new[] { 0 });
        DesignFairnessReport gateReport = DesignFairnessGate.Evaluate(gate, "SDDDDW", strictOptions);
        Check(gateReport.GatesNecessary == 1 && gateReport.MaxGateStepDrop >= 2,
            $"公平门: 机关必要性 (drop={gateReport.MaxGateStepDrop})");
        Check(gateReport.Passed, "公平门: 必要机关通过严格门");
    }

    /// <summary>M4：交互指标（H / Deception / Cuts / Contention / L_tight）+ 基线扣除。</summary>
    private void TestInteractionMetrics()
    {
        Dictionary<int, string> routes = LoadGoldenRoutes();
        var options = new InteractionOptions { LookaheadCap = 8 };
        var dRaw = new double[6];
        var dInteraction = new double[6];
        for (int id = 1; id <= 5; id++)
        {
            string specJson = FileAccess.GetFileAsString($"res://tests/fixtures/anchors/level_{id:00}.json");
            LevelSpec spec = LevelSpec.FromJson(specJson);
            InteractionScore score = InteractionScore.Evaluate(spec, routes[id], options);
            dRaw[id] = score.Level.DRaw;
            dInteraction[id] = score.DInteraction;
            Check(score.Level.H >= 1 && score.Level.H <= 8, $"交互: L{id} H 在 [1,8]");
            Check(score.Level.Deception >= 0 && score.Level.Deception <= 1,
                $"交互: L{id} Deception 在 [0,1]");
            Check(score.Level.Cuts >= 0 && score.Level.Cuts <= 1, $"交互: L{id} Cuts 在 [0,1]");
            Check(score.Level.Contention >= 0 && score.Level.Contention <= 1,
                $"交互: L{id} Contention 在 [0,1]");
            Check(score.Level.LTight >= 0 && score.Level.LTight <= 1, $"交互: L{id} L_tight 在 [0,1]");
            GD.Print($"[IX] L{id} H={score.Level.H} Decep={score.Level.Deception:F3} " +
                $"Cuts={score.Level.Cuts:F3} Cont={score.Level.Contention:F3} " +
                $"LTight={score.Level.LTight:F3} D={score.Level.DRaw:F1} " +
                $"Base={score.Baseline.DRaw:F1} DInt={score.DInteraction:F1} " +
                $"trap={score.Level.AttractiveUnsafe}");
        }
        Check(dInteraction[1] < 0.01 && dInteraction[2] < 0.01 && dInteraction[3] < 0.01,
            $"交互: L1–L3 无机关，D_interaction≈0（{dInteraction[1]:F2}/{dInteraction[2]:F2}/{dInteraction[3]:F2}）");
        Check(dRaw[4] >= dRaw[1] && dRaw[5] >= dRaw[4] - 1e-9,
            $"交互: L4/L5 原始交互分不低（{dRaw[1]:F1}/{dRaw[4]:F1}/{dRaw[5]:F1}）");
        Check(dInteraction[5] > 0.0, "交互: L5 存在交互难度");

        var open = MakeSpec(5, 5, new Cell(0, 0), new Cell(4, 0), 12, 6, 2, 4);
        InteractionScore openScore = InteractionScore.Evaluate(open, "DDDD", options);
        Check(openScore.Level.DRaw < 10.0 && openScore.DInteraction < 0.01,
            $"交互: 空场直线交互≈0（D={openScore.Level.DRaw:F1}）");
    }

    /// <summary>M4：isotonic + 分段线性校准（单调、过锚点、倒挂被平滑）。</summary>
    private void TestScoreCalibration()
    {
        var calibration = ScoreCalibration.FromAnchors(new List<(double, double)>
        {
            (0, 5), (10, 15), (20, 30), (30, 40), (50, 75),
        });
        Check(Math.Abs(calibration.Map(-5) - 5) < 1e-9, "校准: 低于首锚取首分");
        Check(Math.Abs(calibration.Map(0) - 5) < 1e-9, "校准: 过首锚");
        Check(Math.Abs(calibration.Map(10) - 15) < 1e-9, "校准: 过第二锚");
        Check(Math.Abs(calibration.Map(50) - 75) < 1e-9, "校准: 过末锚");

        bool monotonic = true;
        double last = -1.0;
        for (double d = 0; d <= 60; d += 1.0)
        {
            double value = calibration.Map(d);
            if (value < last - 1e-9)
            {
                monotonic = false;
            }
            last = value;
        }
        Check(monotonic, "校准: 全程单调不减");

        var messy = ScoreCalibration.FromAnchors(new List<(double, double)>
        {
            (0, 30), (10, 10), (20, 20),
        });
        Check(messy.Map(0) <= messy.Map(10) + 1e-9 && messy.Map(10) <= messy.Map(20) + 1e-9,
            "校准: 倒挂锚点被平滑为单调");
    }
}
