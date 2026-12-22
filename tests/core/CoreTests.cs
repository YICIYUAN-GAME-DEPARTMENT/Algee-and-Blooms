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

/// <summary>
/// 引擎内 headless 断言场景：C# 规则 / 求解器回归。
/// 运行：godot --headless --path . tests/core/CoreTests.tscn
/// 退出码：0=全部通过，1=存在失败。
/// </summary>
public partial class CoreTests : Node
{
    private int _passed;
    private int _failed;

    private static readonly (int Id, string Path)[] LevelScenes =
    {
        (1, "res://Scenes/Levels/Level_01_move.tscn"),
        (2, "res://Scenes/Levels/Level_02_petals.tscn"),
        (3, "res://Scenes/Levels/Level_03_obstacles.tscn"),
        (4, "res://Scenes/Levels/Level_04_GrowingFlowers.tscn"),
        (5, "res://Scenes/Levels/Level_05_CounterIt.tscn"),
    };

    public override async void _Ready()
    {
        TestMechanicShapes();
        TestMovementAndTruncation();
        TestFood();
        TestGrowthAndShield();
        TestNegativeMechLevels();
        TestParams();
        TestLevelSpecV2();
        TestMetrics();
        TestCoverageCone();
        TestTimeExpandedModel();
        TestTimeExpandedModelVsRuleState();
        TestDangerField();
        TestFairness();
        TestDesignFairnessGate();
        TestGenerationPortfolio();
        TestDeadEndInjection();
        TestAdaptiveBudget();
        TestTemplateLibrary();
        TestInteractionPlanner();
        TestTemplateService();
        TestGenerationProgress();
        TestInteractionMetrics();
        TestScoreCalibration();
        TestPairLoopStructure();
        TestFallbackRate();
        TestGeneratedStructure();
        TestTagger();
        TestMapElites();
        TestGenerationJob();
        TestPhysarumGenerator();
        TestGenerationCache();
        TestGenerator();
        await TestGoldenLevels();
        TestSearchAStarAndAudit();
        TestV6Certificates();
        TestCommitmentSynthesizer();
        TestCommitmentBatch();
        TestCommitmentGenerationModel();
        TestCommitmentStageTemplates();
        TestCommitmentSmokeSeeds();
        TestExistenceVerifier();
        TestExistenceFamilies();
        TestExistenceExpertFamilies();
        TestCanonicalRouteSolver();
        TestExistenceGenerationModel();
        TestExistenceRoutePipeline();
        TestV6Anchors();
        await TestV6WitnessReplay();
        TestScoreAnchors();
        TestLargeSize();
        TestV62All();

        GD.Print($"=== CoreTests: {_passed} passed, {_failed} failed ===");
        GetTree().Quit(_failed == 0 ? 0 : 1);
    }

    private void Check(bool condition, string name)
    {
        if (condition)
        {
            _passed++;
            GD.Print($"PASS {name}");
        }
        else
        {
            _failed++;
            GD.PushError($"FAIL {name}");
        }
    }

    private static Godot.Collections.Array RectFloor(int width, int height)
    {
        var cells = new Godot.Collections.Array();
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; x++)
            {
                cells.Add(new Vector2I(x, y));
            }
        }
        return cells;
    }

    private static RuleState MakeState(
        int width,
        int height,
        Vector2I spawn,
        Vector2I goal,
        Godot.Collections.Array foods,
        Godot.Collections.Array mechCenters,
        Godot.Collections.Array mechLevels,
        int maxLen,
        int interval,
        int gain,
        int cap)
    {
        var state = new RuleState();
        state.Setup(
            new Vector2I(0, 0),
            new Vector2I(width, height),
            RectFloor(width, height),
            new Godot.Collections.Array(),
            spawn,
            goal,
            foods,
            mechCenters,
            mechLevels,
            maxLen,
            interval,
            gain,
            cap);
        return state;
    }

    private void TestMechanicShapes()
    {
        Check(MechanicShapes.CoverLevel(new Cell(0, 0)) == 0, "形状: 中心=0");
        Check(MechanicShapes.CoverLevel(new Cell(1, 0)) == 1, "形状: 十字=1");
        Check(MechanicShapes.CoverLevel(new Cell(1, 1)) == 2, "形状: 3x3 角=2");
        Check(MechanicShapes.CoverLevel(new Cell(2, 0)) == 3, "形状: 菱形边=3");
        Check(MechanicShapes.CoverLevel(new Cell(2, 1)) == 4, "形状: 5x5 去角=4");
        Check(MechanicShapes.CoverLevel(new Cell(2, 2)) == 6, "形状: 5x5 角=6");
        Check(MechanicShapes.CoverLevel(new Cell(3, 0)) == 5, "形状: 菱形外=5");
    }

    private void TestMovementAndTruncation()
    {
        // 食物放在 (0,1) 防止"身长达上限且 E 超出 L 半径"触发死局，从而能测到身长上限与截断。
        var foods = new Godot.Collections.Array { new Vector2I(0, 1) };
        RuleState st = MakeState(5, 5, new Vector2I(0, 0), new Vector2I(4, 4),
            foods, new Godot.Collections.Array(), new Godot.Collections.Array(),
            3, 6, 2, 4);
        st.Start();

        Check(st.Step(new Vector2I(1, 0))["accepted"].AsBool(), "移动: 第 1 步");
        Check(st.Step(new Vector2I(1, 0))["accepted"].AsBool(), "移动: 第 2 步");
        Check(!st.Step(new Vector2I(1, 0))["accepted"].AsBool(), "移动: 身长达上限拒绝");
        Check(st.GetSteps() == 2, "移动: 无效移动不计步");
        Check(st.GetTrail().Count == 3, "移动: 轨迹长度 3");

        Godot.Collections.Dictionary trunc = st.Step(new Vector2I(-1, 0));
        Check(trunc["accepted"].AsBool() && trunc["truncated"].AsBool(), "截断: 踏入身体");
        Check(st.GetSteps() == 3, "截断: 计 1 步");
        Check(st.GetTrail().Count == 2, "截断: 轨迹回缩");
    }

    private void TestFood()
    {
        var foods = new Godot.Collections.Array { new Vector2I(1, 0) };
        RuleState st = MakeState(5, 5, new Vector2I(0, 0), new Vector2I(4, 4),
            foods, new Godot.Collections.Array(), new Godot.Collections.Array(),
            3, 6, 2, 4);
        st.Start();

        Godot.Collections.Dictionary res = st.Step(new Vector2I(1, 0));
        Check(res["accepted"].AsBool() && res["ate_food"].AsBool(), "食物: 吃到");
        Check(st.GetMaxLen() == 5, "食物: 身长 +2");
        Check(st.GetFoodEaten() == 1, "食物: 计数");
    }

    private void TestGrowthAndShield()
    {
        var centers = new Godot.Collections.Array { new Vector2I(1, 1) };
        var levels = new Godot.Collections.Array { 0 };
        RuleState st = MakeState(5, 5, new Vector2I(0, 0), new Vector2I(4, 4),
            new Godot.Collections.Array(), centers, levels,
            9, 3, 2, 1);
        st.Start();

        st.Step(new Vector2I(1, 0));
        st.Step(new Vector2I(1, 0));
        st.Step(new Vector2I(1, 0));
        Check(st.GetMaxMechLevel() == 1, "机关: 第 3 步生长到 lv1");
        Check(st.GetClaimedCells().Count == 4, "机关: 身体挡住中心格（shielded）");

        st.Step(new Vector2I(-1, 0));
        st.Step(new Vector2I(-1, 0));
        st.Step(new Vector2I(-1, 0));
        Check(st.GetClaimedCells().Count == 5, "机关: 满级后刷新补占中心格");
    }

    /// <summary>负初始阶段：不占格、每周期 +1、到 0 才开始覆盖；R1 时刻表同步。</summary>
    private void TestNegativeMechLevels()
    {
        Check(MechanicShapes.MinLevel == -10, "负阶段: MinLevel=-10");
        LevelSpec spec = MakeSpec(5, 5, new Cell(0, 0), new Cell(4, 4), 20, 2, 2, 1,
            mechCenters: new[] { new Cell(2, 2) }, mechLevels: new[] { -2 });
        var state = new RuleState();
        state.Setup(spec);
        state.Start();

        Check(state.GetMechLevels()[0].AsInt32() == -2, "负阶段: 开局阶段 -2");
        Check(state.GetMaxMechLevel() == -2, "负阶段: 最大阶段为负");
        Check(state.GetClaimedCells().Count == 0, "负阶段: 开局不占格");
        Check(state.CoverSteps.TryGetValue(new Cell(2, 2), out int centerStage) && centerStage == 2,
            "负阶段: 核心覆盖阶段后移 2 次");

        state.Step(new Vector2I(1, 0));
        state.Step(new Vector2I(1, 0));
        Check(state.GetMechLevels()[0].AsInt32() == -1, "负阶段: 一轮生长后 -1");
        Check(state.GetClaimedCells().Count == 0, "负阶段: -1 仍不占格");

        state.Step(new Vector2I(1, 0));
        state.Step(new Vector2I(1, 0));
        Check(state.GetMechLevels()[0].AsInt32() == 0, "负阶段: 两轮生长后到 0");
        Check(state.GetClaimedCells().Count == 1, "负阶段: 0 级只占核心");

        state.Step(new Vector2I(0, 1));
        state.Step(new Vector2I(0, 1));
        Check(state.GetMechLevels()[0].AsInt32() == 1, "负阶段: 三轮生长后 1");
        Check(state.GetClaimedCells().Count == 5, "负阶段: 1 级占十字 5 格");

        var model = new TimeExpandedModel(spec, 20);
        model.TryIndexOf(new Cell(2, 2), out int centerIndex);
        Check(model.CoverStageOf(new Cell(2, 2)) == 2, "负阶段: R1 覆盖阶段与 RuleState 一致");
        Check(!model.IsMechAt(1, centerIndex), "负阶段: R1 一轮生长后未覆盖核心");
        Check(model.IsMechAt(2, centerIndex), "负阶段: R1 两轮生长后覆盖核心");
    }

    /// <summary>参数采样可行域（§8.2）与签名格式。</summary>
    private void TestParams()
    {
        Check(ParamSampler.Feasible(3, 4, 4, 1, 8, 0), "参数: 短图可行组合");
        Check(!ParamSampler.Feasible(7, 2, 8, 4, 8, 0), "参数: 大 L0 + 短图拒绝");
        Check(!ParamSampler.Feasible(3, 2, 8, 4, 12, 0), "参数: 周期装不下 cap 拒绝");
        Check(!ParamSampler.Feasible(3, 4, 4, 1, 8, 6), "参数: 地板不足拒绝");
        Check(ParamSampler.Feasible(6, 2, 4, 2, 12, 0), "参数: 中段可行组合");
        Check(ParamSampler.Feasible(7, 4, 4, 4, 38, 0), "参数: 20×20 长路线可行");

        var rng = new DeterministicRng(42);
        ParamSet param = ParamSampler.Sample(rng, 16, 2);
        Check(param != null, "参数: 采样成功");
        if (param != null)
        {
            Check(param.InitialMaxLen >= 3 && param.InitialMaxLen <= 7, "参数: L0 在 3–7");
            Check(param.FoodLenGain >= 2 && param.FoodLenGain <= 4, "参数: Gain 在 2–4");
            Check(param.GrowthInterval >= 4 && param.GrowthInterval <= 8, "参数: I 在 4–8");
            Check(param.MechanismCap >= 1 && param.MechanismCap <= 4, "参数: cap 在 1–4");
            Check(param.InitialLevels.Count == 2, "参数: 机关初始阶段数量");
            Check(param.Signature.Split('|').Length == 5, "参数: 签名格式");
        }
    }

    /// <summary>LevelSpec schema v2 往返与 v1 兼容。</summary>
    private void TestLevelSpecV2()
    {
        var spec = new LevelSpec
        {
            Seed = 7,
            Tier = "hard",
            Width = 14,
            Height = 14,
            Origin = new Cell(-2, -3),
            Spawn = new Cell(0, 0),
            Goal = new Cell(3, 3),
            InitialMaxLen = 5,
            FoodLenGain = 3,
            GrowthInterval = 6,
            MechanismCap = 2,
            TargetSteps = 16,
            BudgetUnits = 12,
            ParamSignature = "5|3|6|2|0,1",
            Tags = { "tight_budget", "gate_sequence" },
            TagEvidence = { ["gate_sequence"] = "g=2" },
        };
        spec.Floor.Add(new Cell(0, 0));
        spec.Floor.Add(new Cell(3, 3));
        spec.Foods.Add(new Cell(1, 1));
        spec.MechCenters.Add(new Cell(2, 2));
        spec.MechInitialLevels.Add(1);

        LevelSpec back = LevelSpec.FromJson(spec.ToJson());
        Check(back.SchemaVersion == 2, "Schema: v2 往返版本");
        Check(back.Tier == "hard", "Schema: tier 往返");
        Check(back.ParamSignature == "5|3|6|2|0,1", "Schema: 参数签名往返");
        Check(back.TargetSteps == 16 && back.BudgetUnits == 12, "Schema: 目标步数 / 预算往返");
        Check(back.Tags.Count == 2 && back.TagEvidence.Count == 1, "Schema: 标签与证据往返");

        string v1Json = FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_01.json");
        LevelSpec v1 = LevelSpec.FromJson(v1Json);
        Check(v1.SchemaVersion == 1, "Schema: v1 快照读回");
        Check(v1.Tags.Count == 0 && v1.TagEvidence.Count == 0, "Schema: v1 标签默认空");
        Check(v1.ParamSignature == "", "Schema: v1 签名默认空");
    }

    /// <summary>指标提取器手算单测（空场直线）+ RuleState 快照往返。</summary>
    private void TestMetrics()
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
        Check(v.RouteValid, "指标: 空场路线合法");
        Check(v.M01Steps == 5, "指标: M01 steps=5");
        Check(v.M02MinSlack == 6, "指标: M02 min_slack=6");
        Check(v.M03EndSlack == 6, "指标: M03 end_slack=6");
        Check(Math.Abs(v.M04FoodTightness) < 1e-9, "指标: M04 无食物=0");
        Check(Math.Abs(v.M05LenBuffer - 2.0) < 1e-9, "指标: M05 len_buffer=2");
        Check(v.M06ForcedTruncations == 0, "指标: M06=0");
        Check(Math.Abs(v.M07DetourRatio - 1.0) < 1e-9, "指标: M07 detour=1");
        Check(Math.Abs(v.M08CorridorRatio) < 1e-9, "指标: M08 corridor=0");
        Check(Math.Abs(v.M09Branching - 2.8) < 1e-9, "指标: M09 branching=2.8");
        Check(Math.Abs(v.M10Openness - 1.0) < 1e-9, "指标: M10 openness=1");
        Check(v.M12GateLayers == 0, "指标: M12 无机关=0");
        Check(!v.M13LateGrowth, "指标: M13 无生长");
        Check(v.M16FunnelWidth == 0 && !v.FunnelMeasured, "指标: M16 关闭时不参与评分");
        Check(v.M19Size == 10, "指标: M19 size=10");
        Check(v.M18ChoiceEntropy > 7.0, "指标: M18 熵>7");

        var state = new RuleState();
        state.Setup(spec);
        state.Start();
        state.Step(new Vector2I(1, 0));
        state.Step(new Vector2I(1, 0));
        RuleState.RuleSnapshot snapshot = state.CaptureState();
        int stepsBefore = state.GetSteps();
        Cell headBefore = state.Head;
        state.Step(new Vector2I(1, 0));
        state.Step(new Vector2I(-1, 0));
        state.RestoreState(snapshot);
        Check(state.GetSteps() == stepsBefore && state.Head.Equals(headBefore),
            "指标: 快照恢复 trail/steps/head");
    }
}
