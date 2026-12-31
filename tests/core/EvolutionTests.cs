using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Threading;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Search;
using Growth.Tools;

namespace Growth.Tests;

/// <summary>
/// 演化生成器 / 64-bit ShieldedMask / CompactTopologyBuilder / Plan B 后台预生成自动化测试套件。
/// 运行：godot --headless --path . res://tests/core/EvolutionTests.tscn
/// </summary>
public partial class EvolutionTests : Node
{
    private static Script _ruleStateScript;
    private static Script _exactSolverScript;

    private int _passed;
    private int _failed;

    public override void _Ready()
    {
        _ruleStateScript = GD.Load<Script>("res://Scripts/Algorithms/RuleState.cs");
        _exactSolverScript = GD.Load<Script>("res://Scripts/Algorithms/Search/ExactBfsSolver.cs");

        TestShieldedMask64Bit();
        TestSolverCancellationAndIgnoreTrace();
        TestCompactTopologyBuilder();
        TestAbsoluteScoreAnchors();
        TestHumanCalibration14Levels();
        TestGreedyStateKeyAndHardNoCut();
        TestAct2WiltingEvolution();
        TestAct3TriggeredEvolution();
        TestAct4KeyDoorEvolution();
        TestFreeRandomMixEvolution();
        TestWeightedAStarSoundness();
        TestCrossMechanicCouplingDensityAndFatigue();
        TestCegisSqueezeAndAdoptedSoftStop();
        TestV34DecoupledMechanicsAndScoring();
        TestFlowerEvolutionGenerator();
        TestPlanBPrefetchEndToEnd();

        GD.Print($"=== EvolutionTests: {_passed} passed, {_failed} failed ===");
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

    /// <summary>
    /// 回归测试：当花朵覆盖格数在 33..63 之间时，ulong ShieldedMask 不应发生 32-bit 移位回绕。
    /// 构造 3 朵 cap=4 的花，前两朵位于左侧产生 >32 个覆盖格，第三朵的中心/十字格索引 >= 32，
    /// 玩家必须在第一轮生长时用身体挡住该高索引格，否则通道被封死。
    /// </summary>
    private void TestShieldedMask64Bit()
    {
        var spec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 11,
            Height = 7,
            Spawn = new Cell(0, 3),
            Goal = new Cell(10, 3),
            InitialMaxLen = 14,
            FoodLenGain = 2,
            GrowthInterval = 5,
            MechanismCap = 4,
        };
        for (int y = 0; y < spec.Height; y++)
        {
            for (int x = 0; x < spec.Width; x++)
            {
                spec.Floor.Add(new Cell(x, y));
            }
        }
        // 在 x=7 建一堵垂直墙，仅留 (7,3) 作为唯一通道口。
        for (int y = 0; y < spec.Height; y++)
        {
            if (y != 3)
            {
                spec.Obstacles.Add(new Cell(7, y));
            }
        }
        // 前两朵花在 x=2, y=1 和 x=2, y=5 (初始阶段 -10，永不构成障碍，但占据 >32 个 coverCells 索引)。
        // 第三朵花核心在 (7,4) 障碍上，初始阶段 0 -> 第 5 步生长 lv1 覆盖唯一门格 (7,3)！
        // 玩家从 (0,3) 走 7 步到 (7,3) 来不及，但如果 Spawn 在 (3,3)，第 4 步到达 (7,3) 就能在第 5 步盾住！
        spec.Spawn = new Cell(3, 3);
        spec.MechCenters.Add(new Cell(1, 1));
        spec.MechInitialLevels.Add(-3);
        spec.MechCenters.Add(new Cell(1, 5));
        spec.MechInitialLevels.Add(-3);
        spec.MechCenters.Add(new Cell(7, 4));
        spec.MechInitialLevels.Add(0);

        var state = new RuleState();
        state.Setup(spec);
        int coverCount = state.CoverSteps.Count;
        Check(coverCount > 32 && coverCount <= 63,
            $"Shield64: 覆盖格数在 33..63 之间 (actual={coverCount})");

        var solver = new ExactBfsSolver();
        SearchReport fullReport = solver.SolveAStarReport(state, 200_000, new SearchOptions
        {
            EnableShield = true,
            IgnoreTrace = true,
        });
        Check(fullReport.Status == "SOLVABLE",
            $"Shield64: EnableShield=true 可解 (status={fullReport.Status}, steps={fullReport.Steps})");
        if (fullReport.Status == "SOLVABLE")
        {
            bool replayOk = RouteReplay.Verify(state, fullReport.Route, true, -1, -1, out string reason);
            Check(replayOk, $"Shield64: 返回路线在 RuleState 下合法重放 ({reason})");
        }

        // 关闭 shield 后，第 5 步 (7,3) 被花朵覆盖且无法阻挡；
        // 但如果第 4 步走到 (7,3) 后第 5 步走到 (8,3) 已经穿过了 (7,3)！
        // 为了让盾住 (7,3) 本身绝对必要（不能直接穿过去），让玩家必须先穿过 (7,3) 吃到 (8,3) 再在生长后折返？
        // 更简单：让 Goal 在 (7,2) 并且 (7,2) 只有从 (7,3) 进入，玩家在第 4 步占住 (7,3) 后第 5 步走到 (7,2) 恰在生长瞬间需要经过 (7,3) -> 换一个强制盾场景：
        // 玩家第 5 步正好停在 (7,3)（需要从 (2,3) 走 5 步到 (7,3)），生长发生在第 5 步结算：
        // 规则里先走第 5 步到 (7,3)，随后第 5 步生长：EnableShield=true 时 (7,3) 被 trail 挡住；EnableShield=false 时 (7,3) 被覆盖（或下步无法停留）。
        // 验证：把 Spawn 放 (2,3)，GrowthInterval=5 -> 第 5 步刚好踏上 (7,3)，且前方 (8,3) 是必经之路，(7,4) 初始阶段 0 在第 5 步生长覆盖 (7,3) 和 (8,4) 等；
        // 放一朵花在 (8,4) 初始阶段 0 -> 第 5 步生长覆盖 (8,3)！而玩家第 5 步刚到 (7,3)，第 6 步才能到 (8,3)，
        // 如果玩家提前在第 5 步停在 (8,3) 需要 6 步来不及；如果在 (7,3) 放一朵花在 (6,4) 并在 (7,3) 后有 Food 必须回头，
        // 让我们直接构造：Spawn=(3,3), Goal=(3,1), 墙隔开，(7,3) 后有唯一 Food=(8,3) 且 InitialMaxLen=6, FoodLenGain=2。
        // 不论怎样，再测一个显式高索引位被盾住的场景：Spawn=(2,3), Goal=(9,3), 唯一门 (6,3) 被第 3 朵花 (6,4) lv=0 在第 4 步覆盖，
        // 玩家第 4 步正好到达 (6,3)（盾住 (6,3)）；如果不允许盾，门在更早被封或身体被截。
        // 构造严格需要高索引格 (>=32) shield 的关卡：
        // 通道 y=3: S=(2,3) -> (3,3) -> (4,3) -> (5,3) -> (6,3) -> f=(7,3)（第 5 步吃到食物并身长 5->9）
        // 此时身体正好铺在 (6,3) 上，第 3 朵花 (6,4) lv=0 在第 5 步生长试图覆盖 (6,3)！
        // 唯一通往终点 E=(6,1) 的出口在 (6,3)->(6,2)->(6,1)。
        // EnableShield=true：身体盾住 (6,3)，第 6 步截断回 (6,3) 再上行到 E（8 步通关）！
        // EnableShield=false：(6,3) 被花占领，玩家被困死在 (7,3) 无法返回（UNSOLVABLE）！
        var spec2 = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 11,
            Height = 7,
            Spawn = new Cell(2, 3),
            Goal = new Cell(6, 1),
            InitialMaxLen = 6,
            FoodLenGain = 4,
            GrowthInterval = 5,
            MechanismCap = 4,
        };
        for (int y = 0; y < spec2.Height; y++)
        {
            for (int x = 0; x < spec2.Width; x++)
            {
                spec2.Floor.Add(new Cell(x, y));
            }
        }
        // 只保留 y=3 (x=2..7) 和 (6,2), (6,1) 可走，其余全部设为障碍，确保 (6,3) 是唯一必经返程门
        var openCells = new HashSet<Cell>
        {
            new(2, 3), new(3, 3), new(4, 3), new(5, 3), new(6, 3), new(7, 3),
            new(6, 2), new(6, 1),
            // 给左侧两朵填充花留出可走地板，使其产生 >32 个 coverCells（不与主通道连通）
        };
        for (int y = 0; y < spec2.Height; y++)
        {
            for (int x = 0; x < spec2.Width; x++)
            {
                var c = new Cell(x, y);
                if (x <= 4 && y != 3 && y != 2) openCells.Add(c);
            }
        }
        for (int y = 0; y < spec2.Height; y++)
        {
            for (int x = 0; x < spec2.Width; x++)
            {
                var c = new Cell(x, y);
                if (!openCells.Contains(c))
                {
                    spec2.Obstacles.Add(c);
                }
            }
        }
        spec2.Foods.Add(new Cell(7, 3));
        // 两朵左侧填充花（各 21 格覆盖，但位于障碍/隔离区，初始阶段 -5）使总 coverCells > 32
        spec2.MechCenters.Add(new Cell(2, 0));
        spec2.MechInitialLevels.Add(-5);
        spec2.MechCenters.Add(new Cell(2, 6));
        spec2.MechInitialLevels.Add(-5);
        // 第 3 朵花在 (6,4) lv=0 -> 第 5 步覆盖 (6,3)，索引必 >= 32（或高索引位）
        spec2.MechCenters.Add(new Cell(6, 4));
        spec2.MechInitialLevels.Add(0);
        // 让 (6,1) 距离 S=(2,3) 曼哈顿=6，而 InitialMaxLen=6 时 trail=(2,3)..(6,1) 共 7 格 > 6！
        // 因此不吃 (7,3) 的食物根本够不到 E=(6,1)，必须先走到 (7,3) 吃食物并同时盾住 (6,3)！

        var state2 = new RuleState();
        state2.Setup(spec2);
        Check(state2.CoverSteps.Count > 32 && state2.CoverSteps.Count <= 63,
            $"Shield64-strict: 覆盖格数 > 32 (actual={state2.CoverSteps.Count})");

        SearchReport rWithShield = solver.SolveAStarReport(state2, 200_000, new SearchOptions
        {
            EnableShield = true,
            IgnoreTrace = true,
        });
        SearchReport rNoShield = solver.SolveAStarReport(state2, 200_000, new SearchOptions
        {
            EnableShield = false,
            IgnoreTrace = true,
        });
        Check(rWithShield.Status == "SOLVABLE",
            $"Shield64-strict: EnableShield=true 可解 (status={rWithShield.Status}, route={rWithShield.Route})");
        Check(rNoShield.Status == "UNSOLVABLE",
            $"Shield64-strict: EnableShield=false 必无解 (status={rNoShield.Status})");
        if (rWithShield.Status == "SOLVABLE")
        {
            Check(RouteReplay.Verify(state2, rWithShield.Route, true, -1, -1, out string why),
                $"Shield64-strict: 路线重放通过 ({why})");
            bool noShieldValid = RouteReplay.Verify(state2, rWithShield.Route, false, -1, -1, out _);
            Check(!noShieldValid,
                $"Shield64-strict: 路线在 EnableShield=false 下不合法 (replayNoShield={noShieldValid})");
        }
    }

    private void TestSolverCancellationAndIgnoreTrace()
    {
        // 确认 SearchOptions.Cancelled 与 IgnoreTrace 在 SolveAStarReport 中正常工作。
        var spec = CompactTopologyBuilder.ToSpec(
            CompactTopologyBuilder.Build(CompactTopologyKind.RingIsland, "hard", new DeterministicRng(7)),
            7, "hard", "CancelTest");
        var state = new RuleState();
        state.Setup(spec);
        var solver = new ExactBfsSolver();

        SearchReport cancelled = solver.SolveAStarReport(state, 500_000, new SearchOptions
        {
            IgnoreTrace = true,
            Cancelled = () => true,
        });
        Check(cancelled.Status != "SOLVABLE",
            $"SolverCancel: 立即取消返回非 SOLVABLE (status={cancelled.Status})");
    }

    private void TestCompactTopologyBuilder()
    {
        CompactTopologyKind[] kinds =
        {
            CompactTopologyKind.RingIsland,
            CompactTopologyKind.TwinChamber,
            CompactTopologyKind.PocketCorridor,
            CompactTopologyKind.ClusterPillar,
        };
        string[] tiers = { "easy", "normal", "hard", "expert" };

        int totalChecked = 0;
        int allValid = 0;
        var probe = new RuleState();

        foreach (CompactTopologyKind kind in kinds)
        {
            foreach (string tier in tiers)
            {
                for (long seed = 1; seed <= 3; seed++)
                {
                    totalChecked++;
                    ulong topoSeed = (ulong)(seed * 31 + (int)kind);
                    CompactSkeleton sk = CompactTopologyBuilder.Build(kind, tier, new DeterministicRng(topoSeed));
                    CompactSkeleton sk2 = CompactTopologyBuilder.Build(kind, tier, new DeterministicRng(topoSeed));
                    if (sk == null)
                    {
                        Check(false, $"Topo {kind}/{tier}/s={seed}: 非空");
                        continue;
                    }

                    var floorSet = new HashSet<Cell>(sk.Floor);
                    bool connected = CompactTopologyBuilder.IsWalkableConnected(sk.Width, sk.Height, floorSet, sk.Obstacles);
                    double avgDeg = CompactTopologyBuilder.AverageWalkableDegree(floorSet, sk.Obstacles);
                    int walkable = 0;
                    foreach (Cell c in floorSet)
                    {
                        if (!sk.Obstacles.Contains(c)) walkable++;
                    }

                    bool entitiesOk = floorSet.Contains(sk.Spawn) && !sk.Obstacles.Contains(sk.Spawn)
                        && floorSet.Contains(sk.Goal) && !sk.Obstacles.Contains(sk.Goal)
                        && !sk.Spawn.Equals(sk.Goal);
                    foreach (Cell f in sk.Foods)
                    {
                        if (!floorSet.Contains(f) || sk.Obstacles.Contains(f) || f.Equals(sk.Spawn) || f.Equals(sk.Goal))
                        {
                            entitiesOk = false;
                        }
                    }
                    foreach (Cell m in sk.MechCenters)
                    {
                        if (!floorSet.Contains(m) || m.Equals(sk.Spawn) || m.Equals(sk.Goal) || sk.Foods.Contains(m))
                        {
                            entitiesOk = false;
                        }
                    }

                    bool noOpen3x3 = !HasOpen3x3(floorSet, sk.Obstacles);
                    LevelSpec spec = CompactTopologyBuilder.ToSpec(sk, seed, tier, $"Test_{kind}_{tier}_{seed}");
                    LevelSpec spec2 = CompactTopologyBuilder.ToSpec(sk2, seed, tier, $"Test_{kind}_{tier}_{seed}");
                    bool deterministic = spec.ToJson() == spec2.ToJson();

                    probe.Setup(spec);
                    bool coverSafe = probe.CoverSteps.Count <= 63;

                    bool ok = connected && entitiesOk && noOpen3x3 && deterministic && coverSafe
                        && walkable >= 20 && walkable <= 120
                        && sk.MechCenters.Count == sk.MechInitialLevels.Count
                        && avgDeg >= 1.5 && avgDeg <= 3.3;

                    if (ok)
                    {
                        allValid++;
                    }
                    else
                    {
                        Check(false, $"Topo {kind}/{tier}/s={seed}: conn={connected} ent={entitiesOk} " +
                            $"no3x3={noOpen3x3} det={deterministic} cov={probe.CoverSteps.Count} " +
                            $"walk={walkable} deg={avgDeg:F2}");
                    }
                }
            }
        }
        Check(allValid == totalChecked, $"CompactTopologyBuilder: 4 拓扑 x 4 档位 x 3 seed 全部合法 ({allValid}/{totalChecked})");
    }

    private void TestAbsoluteScoreAnchors()
    {
        // 5 个人类实测打分锚点（session_2026-12-12T22-19-31.jsonl）：要求严格单调且误差 <= 6 分
        var a30 = new FlowerEvolutionMetrics
        {
            Steps = 18, ShieldHardRequired = false, ShieldNecessary = false, ShieldCellTurns = 10,
            NoCutBlocked = true, Cuts = 1, MaxCutLen = 1, TightMechs = 3, ActiveMechs = 3,
        };
        var a40 = new FlowerEvolutionMetrics
        {
            Steps = 26, ShieldHardRequired = true, ShieldNecessary = true, ShieldCellTurns = 3,
            NoCutBlocked = true, Cuts = 6, MaxCutLen = 1, TightMechs = 3, ActiveMechs = 3,
        };
        var a50 = new FlowerEvolutionMetrics
        {
            Steps = 26, ShieldHardRequired = true, ShieldNecessary = true, ShieldCellTurns = 14,
            NoCutBlocked = true, Cuts = 4, MaxCutLen = 1, TightMechs = 3, ActiveMechs = 3,
        };
        var a60 = new FlowerEvolutionMetrics
        {
            Steps = 31, ShieldHardRequired = true, ShieldNecessary = true, ShieldCellTurns = 18,
            NoCutBlocked = true, Cuts = 7, MaxCutLen = 1, TightMechs = 2, ActiveMechs = 2,
        };
        var a70 = new FlowerEvolutionMetrics
        {
            Steps = 29, ShieldHardRequired = true, ShieldNecessary = true, ShieldCellTurns = 15,
            NoCutBlocked = true, Cuts = 1, MaxCutLen = 11, TightMechs = 2, ActiveMechs = 2,
        };

        int s30 = FlowerEvolutionGenerator.ComputeAbsoluteScore(a30);
        int s40 = FlowerEvolutionGenerator.ComputeAbsoluteScore(a40);
        int s50 = FlowerEvolutionGenerator.ComputeAbsoluteScore(a50);
        int s60 = FlowerEvolutionGenerator.ComputeAbsoluteScore(a60);
        int s70 = FlowerEvolutionGenerator.ComputeAbsoluteScore(a70);

        GD.Print($"  [AbsScore Anchors] 30->{s30}, 40->{s40}, 50->{s50}, 60->{s60}, 70->{s70}");
        Check(s30 < s40 && s40 < s50 && s50 < s60 && s60 < s70,
            $"AbsScore: 5 个人类锚点严格单调 ({s30} < {s40} < {s50} < {s60} < {s70})");
        Check(Math.Abs(s30 - 30) <= 6, $"AbsScore: 锚点 30 误差 <=6 (actual={s30})");
        Check(Math.Abs(s40 - 40) <= 6, $"AbsScore: 锚点 40 误差 <=6 (actual={s40})");
        Check(Math.Abs(s50 - 50) <= 6, $"AbsScore: 锚点 50 误差 <=6 (actual={s50})");
        Check(Math.Abs(s60 - 60) <= 6, $"AbsScore: 锚点 60 误差 <=6 (actual={s60})");
        Check(Math.Abs(s70 - 70) <= 6, $"AbsScore: 锚点 70 误差 <=6 (actual={s70})");

        // 未打分 5 次尝试通关样本 (44814948) 应落 ~65-75
        int sWin5 = FlowerEvolutionGenerator.ComputeAbsoluteScore(new FlowerEvolutionMetrics
        {
            Steps = 33, ShieldHardRequired = true, ShieldNecessary = true, ShieldCellTurns = 18,
            NoCutBlocked = true, Cuts = 8, MaxCutLen = 3, TightMechs = 3, ActiveMechs = 3,
        });
        Check(sWin5 >= 62 && sWin5 <= 78, $"AbsScore: 5-try win 44814948 落 62..78 (actual={sWin5})");

        // 典型 Normal 关（16步 shH=1 shT=6 cuts=2 maxCut=1）应落在 Normal 档 (35..47)，不再饱和到 65
        int sNormal = FlowerEvolutionGenerator.ComputeAbsoluteScore(new FlowerEvolutionMetrics
        {
            Steps = 16, ShieldHardRequired = true, ShieldNecessary = true, ShieldCellTurns = 6,
            NoCutBlocked = true, Cuts = 2, MaxCutLen = 1, TightMechs = 2, ActiveMechs = 2,
        });
        Check(sNormal >= 35 && sNormal <= 47, $"AbsScore: 典型 Normal 落 35..47 (actual={sNormal})");

        // 简单 Easy 关应 < 35
        int sEasy = FlowerEvolutionGenerator.ComputeAbsoluteScore(new FlowerEvolutionMetrics
        {
            Steps = 10, ShieldHardRequired = false, ShieldNecessary = false, ShieldCellTurns = 0,
            NoCutBlocked = false, Cuts = 0, MaxCutLen = 0, TightMechs = 0, ActiveMechs = 1,
        });
        Check(sEasy >= 10 && sEasy < 35, $"AbsScore: 简单 Easy < 35 (actual={sEasy})");

        // 极限 Deep Expert 关（ScoringVersion 6 无封顶）应达 >= 75 且 <= 300
        int sExtreme = FlowerEvolutionGenerator.ComputeAbsoluteScore(new FlowerEvolutionMetrics
        {
            Steps = 44, StaticDist = 14, ShieldHardRequired = true, ShieldNecessary = true,
            ShieldCellTurns = 26, NoCutBlocked = true, ShortCutBlocked = true,
            Cuts = 10, MaxCutLen = 11, TightMechs = 4, ActiveMechs = 4,
            GreedyPassedCount = 0, FirstFoodNonNearest = true, UrgentMechs = 3,
        });
        Check(sExtreme >= 75 && sExtreme <= 300, $"AbsScore: 极限 Expert 落 75..300 (actual={sExtreme})");

        // 反刷分上限：GreedyPassedCount >= 2 必须被封顶 <= 36；GreedyPassedCount == 1 必须 <= 46
        int sWhiteGive = FlowerEvolutionGenerator.ComputeAbsoluteScore(new FlowerEvolutionMetrics
        {
            Steps = 32, StaticDist = 12, ShieldHardRequired = true, ShieldNecessary = true,
            ShieldCellTurns = 30, NoCutBlocked = true, Cuts = 5, MaxCutLen = 1,
            TightMechs = 4, ActiveMechs = 4, GreedyPassedCount = 2,
        });
        Check(sWhiteGive <= 36, $"AbsScore: GreedyPassed>=2 封顶 <=36 (actual={sWhiteGive})");

        int sGreedy1 = FlowerEvolutionGenerator.ComputeAbsoluteScore(new FlowerEvolutionMetrics
        {
            Steps = 32, StaticDist = 12, ShieldHardRequired = true, ShieldNecessary = true,
            ShieldCellTurns = 24, NoCutBlocked = true, Cuts = 5, MaxCutLen = 3,
            TightMechs = 3, ActiveMechs = 3, GreedyPassedCount = 1,
        });
        Check(sGreedy1 <= 46, $"AbsScore: GreedyPassed==1 封顶 <=46 (actual={sGreedy1})");
    }

    private void TestHumanCalibration14Levels()
    {
        List<EvolutionBench.RatedRecord> records = EvolutionBench.LoadHumanRatedRecords();
        var humanVals = new List<double>();
        var scoreVals = new List<double>();
        var bySeed = new Dictionary<long, (int Human, int NewScore, FlowerEvolutionMetrics Metrics)>();

        foreach (EvolutionBench.RatedRecord rec in records)
        {
            FlowerEvolutionMetrics m = FlowerEvolutionGenerator.AuditSpec(rec.Spec, rec.Route, rec.Tier);
            int score = FlowerEvolutionGenerator.ComputeAbsoluteScore(m);
            humanVals.Add(rec.HumanScore);
            scoreVals.Add(score);
            bySeed[rec.Seed] = (rec.HumanScore, score, m);
        }

        Check(bySeed.Count >= 14, $"Calibration14: 加载全部 14 关真实人类评分 (actual={bySeed.Count})");
        if (bySeed.Count < 14) return;

        double mae = EvolutionBench.MeanAbsError(humanVals, scoreVals);
        double spearman = EvolutionBench.Spearman(humanVals, scoreVals);
        GD.Print($"  [Calibration14] n={bySeed.Count} MAE={mae:F2} Spearman={spearman:F3}");

        Check(spearman >= 0.70, $"Calibration14: Spearman >= 0.70 (actual={spearman:F3})");
        Check(mae <= 8.0, $"Calibration14: MAE <= 8.0 (actual={mae:F2})");
        if (bySeed.TryGetValue(586115205, out var s586))
        {
            Check(s586.NewScore <= 42, $"Calibration14: 586115205 降回 <=42 (actual={s586.NewScore}, greedy={s586.Metrics.GreedyPassedCount})");
        }
        if (bySeed.TryGetValue(611469669, out var s611))
        {
            Check(s611.NewScore <= 42, $"Calibration14: 611469669 降回 <=42 (actual={s611.NewScore}, greedy={s611.Metrics.GreedyPassedCount})");
        }
        if (bySeed.TryGetValue(116780594, out var s116))
        {
            Check(s116.NewScore >= 44 && s116.NewScore <= 60, $"Calibration14: 116780594 落 44..60 (actual={s116.NewScore})");
        }
        if (bySeed.TryGetValue(137766950, out var s137))
        {
            Check(s137.NewScore >= 64, $"Calibration14: 137766950 >= 64 (actual={s137.NewScore})");
        }
    }

    private void TestFlowerEvolutionGenerator()
    {
        var probe = new RuleState();
        foreach (string tier in new[] { "easy", "normal", "hard", "expert" })
        {
            FlowerEvolutionResult res = FlowerEvolutionGenerator.Generate(
                42, tier, new FlowerEvolutionOptions { Mode = EvolutionBudgetMode.Fast });
            Check(res != null && res.Success && res.Spec != null && !string.IsNullOrEmpty(res.Route),
                $"EvoGen {tier}: Fast 生成成功 (reason={res?.Reason})");
            if (res == null || !res.Success || res.Spec == null) continue;

            probe.Setup(res.Spec);
            Check(RouteReplay.Verify(probe, res.Route, true, -1, -1, out string why),
                $"EvoGen {tier}: 路线重放通过 ({why})");
            Check(!string.IsNullOrEmpty(res.Metrics?.CoreHash),
                $"EvoGen {tier}: CoreHash 非空");

            GenerationResult genRes = FlowerEvolutionGenerator.BuildGenerationResult(res, 42, tier);
            Check(genRes != null && genRes.Success && genRes.GenerationMode == "evolution",
                $"EvoGen {tier}: BuildGenerationResult 元数据完整");
            int absScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(res.Metrics);
            Check(genRes?.Score != null && genRes.Score.Total == absScore && genRes.Score.Difficulty == absScore,
                $"EvoGen {tier}: Score 与 ComputeAbsoluteScore 一致 ({genRes?.Score?.Total} == {absScore})");
            Check(genRes?.Metrics != null
                && genRes.Metrics.ContainsKey("evo_greedy_passed")
                && genRes.Metrics.ContainsKey("evo_first_food_non_nearest"),
                $"EvoGen {tier}: Metrics 含 evo_greedy_passed / evo_first_food_non_nearest");
            Check(genRes?.Score != null && genRes.Score.Total >= 10 && genRes.Score.Total <= 300,
                $"EvoGen {tier}: Score.Total 合理 ({genRes?.Score?.Total})");
        }

        // 确定性测试（Bench 模式无 wall-clock 抖动）
        var benchOpts = new FlowerEvolutionOptions
        {
            Mode = EvolutionBudgetMode.Bench,
            Restarts = 2,
            MutationsPerRestart = 25,
            MaxWallMs = 60_000,
        };
        FlowerEvolutionResult d1 = FlowerEvolutionGenerator.Generate(77, "normal", benchOpts);
        FlowerEvolutionResult d2 = FlowerEvolutionGenerator.Generate(77, "normal", benchOpts);
        Check(d1.Success && d2.Success && d1.Metrics.CoreHash == d2.Metrics.CoreHash && d1.Route == d2.Route,
            "EvoGen: Bench 模式同 seed 完全确定性");

        // 取消回调测试
        var sw = Stopwatch.StartNew();
        int checks = 0;
        FlowerEvolutionResult cancelled = FlowerEvolutionGenerator.Generate(
            99, "expert",
            new FlowerEvolutionOptions { Mode = EvolutionBudgetMode.Deep },
            () => ++checks > 2);
        sw.Stop();
        Check(sw.ElapsedMilliseconds < 5_000,
            $"EvoGen: 取消回调快速返回 ({sw.ElapsedMilliseconds}ms, success={cancelled?.Success})");
    }

    private void TestPlanBPrefetchEndToEnd()
    {
        string tempDir = Path.Combine(
            ProjectSettings.GlobalizePath("user://"),
            $"evo_prefetch_test_{System.Environment.ProcessId}_{DateTime.UtcNow.Ticks}");
        Directory.CreateDirectory(tempDir);

        var svc = new GenerationService();
        try
        {
            Check(GenerationService.GeneratorVersion >= 30,
                $"Prefetch: GeneratorVersion >= 30 (actual={GenerationService.GeneratorVersion})");
            int cap = svc.SetupCache(tempDir, 20);
            Check(cap == 20, $"Prefetch: SetupCache 成功 ({cap})");
            string genKey = svc.SetGeneratorModel("evolution");
            Check(genKey == "evolution", $"Prefetch: SetGeneratorModel(\"evolution\") -> {genKey}");
            // 诊断属于可选重型审计：显式开启后验证预取与前台口径一致。
            svc.SetDiagnosticsEnabled(true);

            // 1. 后台 Prefetch 到缓存，主线程不阻塞
            const long seed1 = 1001;
            bool alreadyCached = svc.Prefetch(seed1, "normal", 1);
            Check(!alreadyCached, "Prefetch: 首次预生成未命中缓存，启动后台线程");

            var swWait = Stopwatch.StartNew();
            bool prefetchDone = false;
            bool prefetchCached = false;
            while (swWait.ElapsedMilliseconds < 30_000)
            {
                using JsonDocument st = JsonDocument.Parse(svc.PrefetchStatusJson());
                bool active = st.RootElement.GetProperty("active").GetBoolean();
                prefetchDone = st.RootElement.GetProperty("done").GetBoolean();
                prefetchCached = st.RootElement.GetProperty("cached").GetBoolean();
                if (!active && prefetchDone)
                {
                    break;
                }
                Thread.Sleep(50);
            }
            Check(prefetchDone && prefetchCached,
                $"Prefetch: 后台预生成完成并入缓存 ({swWait.ElapsedMilliseconds}ms, done={prefetchDone}, cached={prefetchCached})");

            // 2. 紧接着 Begin(seed1) 必须 0ms 缓存命中 (from_cache=true)
            var swHit = Stopwatch.StartNew();
            bool instantHit = svc.Begin(seed1, "normal", "loading");
            swHit.Stop();
            Check(instantHit, $"Prefetch: Begin 命中缓存立即返回 true ({swHit.ElapsedMilliseconds}ms)");
            Check(swHit.ElapsedMilliseconds < 200,
                $"Prefetch: 缓存命中耗时极低 ({swHit.ElapsedMilliseconds}ms)");

            using (JsonDocument stDoc = JsonDocument.Parse(svc.StatusJson()))
            using (JsonDocument resDoc = JsonDocument.Parse(svc.ResultJson()))
            {
                bool ok = resDoc.RootElement.GetProperty("success").GetBoolean();
                bool fromCache = svc.FromCache() && stDoc.RootElement.GetProperty("from_cache").GetBoolean();
                int cachedScore = resDoc.RootElement.GetProperty("score").GetInt32();
                string cachedScoreTier = resDoc.RootElement.GetProperty("score_tier").GetString() ?? "";
                string expectedTier = cachedScore < 35 ? "easy"
                    : cachedScore < 48 ? "normal"
                    : cachedScore < 60 ? "hard" : "expert";
                Check(cachedScoreTier.Equals(expectedTier, StringComparison.OrdinalIgnoreCase),
                    $"Prefetch: score_tier 与绝对分一致 (score={cachedScore}, tier={cachedScoreTier}, expected={expectedTier})");
                bool hasEvoGreedy = resDoc.RootElement.TryGetProperty("features", out JsonElement featEl)
                    && featEl.TryGetProperty("evo_greedy_passed", out _)
                    && featEl.TryGetProperty("evo_first_food_non_nearest", out _);
                Check(hasEvoGreedy, "Prefetch: CachedGeneration.features 保留 evo_greedy_passed / evo_first_food_non_nearest");
                bool hasInteraction = featEl.TryGetProperty("h", out _);
                bool hasCert = resDoc.RootElement.TryGetProperty("certificate", out JsonElement certEl)
                    && certEl.ValueKind == JsonValueKind.Object;
                Check(hasInteraction && hasCert,
                    $"Prefetch: 诊断开启时预取与前台一致附带 interaction/certificate (ix_h={hasInteraction}, cert={hasCert})");
                string specJson = resDoc.RootElement.GetProperty("spec_json").GetString() ?? "";
                string route = resDoc.RootElement.GetProperty("route").GetString() ?? "";
                Check(ok && fromCache, $"Prefetch: ResultJson success={ok}, from_cache={fromCache}");
                if (ok && !string.IsNullOrEmpty(specJson) && !string.IsNullOrEmpty(route))
                {
                    var probe = new RuleState();
                    probe.Setup(LevelSpec.FromJson(specJson));
                    Check(RouteReplay.Verify(probe, route, true, -1, -1, out string why),
                        $"Prefetch: 缓存关卡路线重放通过 ({why})");
                }
            }

            // 3. Smart Handoff: Prefetch 尚未完成时直接 Begin 同一 (seed, tier)
            const long seed2 = 1002;
            svc.Prefetch(seed2, "normal", 2);
            Thread.Sleep(30); // 让后台线程启动
            bool hit2 = svc.Begin(seed2, "normal", "loading");
            if (!hit2)
            {
                string progJson = svc.ProgressJson();
                GD.Print($"  [Prefetch handoff progress] {progJson}");
                var swHandoff = Stopwatch.StartNew();
                while (!svc.Advance(4.0) && swHandoff.ElapsedMilliseconds < 30_000)
                {
                    Thread.Sleep(30);
                }
            }
            using (JsonDocument resDoc2 = JsonDocument.Parse(svc.ResultJson()))
            {
                bool ok2 = resDoc2.RootElement.GetProperty("success").GetBoolean();
                string specJson2 = resDoc2.RootElement.GetProperty("spec_json").GetString() ?? "";
                string route2 = resDoc2.RootElement.GetProperty("route").GetString() ?? "";
                Check(ok2 && !string.IsNullOrEmpty(route2),
                    $"Prefetch Handoff: 承接预生成成功 (success={ok2}, instantHit={hit2})");
                if (ok2 && !string.IsNullOrEmpty(specJson2) && !string.IsNullOrEmpty(route2))
                {
                    var probe = new RuleState();
                    probe.Setup(LevelSpec.FromJson(specJson2));
                    Check(RouteReplay.Verify(probe, route2, true, -1, -1, out string why),
                        $"Prefetch Handoff: 承接关卡路线重放通过 ({why})");
                }
            }

            // 4. StopPrefetch() 干净取消无挂起无异常
            const long seed3 = 1003;
            svc.Prefetch(seed3, "expert", 3);
            Thread.Sleep(80);
            var swStop = Stopwatch.StartNew();
            svc.StopPrefetch();
            swStop.Stop();
            using (JsonDocument stAfterStop = JsonDocument.Parse(svc.PrefetchStatusJson()))
            {
                bool activeAfter = stAfterStop.RootElement.GetProperty("active").GetBoolean();
                Check(!activeAfter && swStop.ElapsedMilliseconds < 5_000,
                    $"Prefetch Stop: StopPrefetch 干净退出 (active={activeAfter}, {swStop.ElapsedMilliseconds}ms)");
            }

            // 5. 失配 seed 时 Begin 自动抢占停止旧 Prefetch
            const long seed4 = 1004;
            const long seed5 = 1005;
            svc.Prefetch(seed4, "expert", 4);
            Thread.Sleep(50);
            bool hit5 = svc.Begin(seed5, "easy", "loading");
            var swPreempt = Stopwatch.StartNew();
            while (!hit5 && !svc.Advance(4.0) && swPreempt.ElapsedMilliseconds < 20_000)
            {
                Thread.Sleep(30);
            }
            using (JsonDocument resDoc5 = JsonDocument.Parse(svc.ResultJson()))
            {
                bool ok5 = resDoc5.RootElement.GetProperty("success").GetBoolean();
                Check(ok5, $"Prefetch Preempt: 失配 seed 前台 Begin 抢占并成功 ({swPreempt.ElapsedMilliseconds}ms)");
            }

            // 6. 显式关闭诊断：evolution 前台路径不再计算交互特征 / V6 证书，玩家字段仍完整可重放
            svc.StopPrefetch();
            svc.SetGeneratorModel("evolution");
            svc.SetDiagnosticsEnabled(false);
            const long seed6 = 1006;
            string json6 = svc.GenerateNow(seed6, "normal", "loading");
            using (JsonDocument doc6 = JsonDocument.Parse(json6))
            {
                JsonElement root6 = doc6.RootElement;
                bool ok6 = root6.GetProperty("success").GetBoolean();
                bool cert6 = root6.TryGetProperty("certificate", out JsonElement certEl6)
                    && certEl6.ValueKind == JsonValueKind.Object;
                bool ix6 = root6.TryGetProperty("features", out JsonElement featEl6)
                    && featEl6.TryGetProperty("h", out _);
                Check(ok6 && !cert6 && !ix6,
                    $"DiagnosticsOff: evolution 前台不输出 certificate / ix (ok={ok6}, cert={cert6}, ix_h={ix6})");
                string specJson6 = root6.GetProperty("spec_json").GetString() ?? "";
                string route6 = root6.GetProperty("route").GetString() ?? "";
                bool replay6 = false;
                if (ok6 && !string.IsNullOrEmpty(specJson6) && !string.IsNullOrEmpty(route6))
                {
                    var probe = new RuleState();
                    probe.Setup(LevelSpec.FromJson(specJson6));
                    replay6 = RouteReplay.Verify(probe, route6, true, -1, -1, out _);
                }
                Check(replay6, "DiagnosticsOff: 关闭诊断后关卡结果仍可重放");
            }
            svc.SetDiagnosticsAuto();
        }
        finally
        {
            svc.StopPrefetch();
            svc.Cancel();
            try
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, true);
                }
            }
            catch
            {
                // 临时目录清理失败不影响测试判定
            }
        }
    }

    private static bool HasOpen3x3(HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        bool IsWalkable(Cell c) => floor.Contains(c) && !obstacles.Contains(c);
        foreach (Cell c in floor)
        {
            if (obstacles.Contains(c)) continue;
            bool all9 = true;
            for (int dy = 0; dy < 3 && all9; dy++)
            {
                for (int dx = 0; dx < 3; dx++)
                {
                    if (!IsWalkable(new Cell(c.X + dx, c.Y + dy)))
                    {
                        all9 = false;
                        break;
                    }
                }
            }
            if (all9) return true;
        }
        return false;
    }
}
