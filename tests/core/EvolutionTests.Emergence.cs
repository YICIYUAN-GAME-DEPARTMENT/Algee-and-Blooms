using System;
using System.Collections.Generic;
using System.Diagnostics;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// 无模板高难涌现（v33 / ScoringVersion 6）专项测试：
/// Weighted A* 可采纳性守卫、跨机关因果耦合 / 谜题密度 / 疲劳度、无封顶评分、20×20 红线与 SoftStop 优雅收口。
/// </summary>
public partial class EvolutionTests : Node
{
    private void TestWeightedAStarSoundness()
    {
        var probe = new RuleState();
        var solver = new ExactBfsSolver();

        // 1. 可解图：Weighted A* (16/10) 必须返回可重放合法解，且 Gap == -1 / Exhaustive == false / LowerBound == -1
        var spec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 7,
            Height = 5,
            Spawn = new Cell(0, 2),
            Goal = new Cell(6, 2),
            InitialMaxLen = 6,
            FoodLenGain = 4,
            GrowthInterval = 5,
            MechanismCap = 2,
        };
        for (int y = 0; y < spec.Height; y++)
            for (int x = 0; x < spec.Width; x++)
                spec.Floor.Add(new Cell(x, y));
        spec.Obstacles.Add(new Cell(3, 1));
        spec.Obstacles.Add(new Cell(3, 2));
        spec.Foods.Add(new Cell(2, 3));
        spec.MechCenters.Add(new Cell(4, 2));
        spec.MechInitialLevels.Add(-2);

        probe.Setup(spec);
        probe.Start();
        SearchReport exact = solver.SolveAStarReport(probe, 200_000, new SearchOptions
        {
            EnableShield = true,
            MaxCutCells = -1,
            IgnoreTrace = true,
        });
        probe.Setup(spec);
        probe.Start();
        SearchReport weighted = solver.SolveAStarReport(probe, 200_000, new SearchOptions
        {
            EnableShield = true,
            MaxCutCells = -1,
            IgnoreTrace = true,
            HeuristicWeightNum = 16,
            HeuristicWeightDen = 10,
        });

        Check(exact.Status == "SOLVABLE" && exact.Gap == 0,
            $"WeightedAStar: 精确 A* 基准最优 (status={exact.Status}, steps={exact.Steps}, gap={exact.Gap})");
        Check(weighted.Status == "SOLVABLE"
              && weighted.Gap == -1
              && weighted.LowerBound == -1
              && !weighted.Exhaustive
              && weighted.Steps >= exact.Steps
              && RouteReplay.Verify(probe, weighted.Route, true, -1, -1, out string wWhy),
            $"WeightedAStar: 加权解合法且绝不谎报最优 (steps={weighted.Steps}>={exact.Steps}, gap={weighted.Gap}, lb={weighted.LowerBound}, exh={weighted.Exhaustive})");

        // 2. 无解图：Weighted A* 开集耗尽仍须可靠返回 UNSOLVABLE
        var unsolv = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 5,
            Height = 3,
            Spawn = new Cell(0, 1),
            Goal = new Cell(4, 1),
            InitialMaxLen = 3,
            FoodLenGain = 2,
            GrowthInterval = 10,
            MechanismCap = 1,
        };
        for (int y = 0; y < unsolv.Height; y++)
            for (int x = 0; x < unsolv.Width; x++)
                unsolv.Floor.Add(new Cell(x, y));
        unsolv.Obstacles.Add(new Cell(2, 0));
        unsolv.Obstacles.Add(new Cell(2, 1));
        unsolv.Obstacles.Add(new Cell(2, 2));

        probe.Setup(unsolv);
        probe.Start();
        SearchReport wUnsolv = solver.SolveAStarReport(probe, 100_000, new SearchOptions
        {
            IgnoreTrace = true,
            HeuristicWeightNum = 17,
            HeuristicWeightDen = 10,
        });
        Check(wUnsolv.Status == "UNSOLVABLE" && wUnsolv.Exhaustive,
            $"WeightedAStar: 无解图可靠返回 UNSOLVABLE (status={wUnsolv.Status}, exh={wUnsolv.Exhaustive})");
    }

    private void TestCrossMechanicCouplingDensityAndFatigue()
    {
        // 1. 构造高密、跨机关因果耦合（锁门挡花 + B 挡 A1 + 多机制必要）样本，验证突破 100+
        var coupledMetrics = new FlowerEvolutionMetrics
        {
            Steps = 54,
            StaticDist = 16,
            WalkableCells = 60,
            Cuts = 7,
            MaxCutLen = 6,
            ShieldCellTurns = 18,
            ShieldPulses = 5,
            ShieldNecessary = true,
            ShieldHardRequired = true,
            NoCutBlocked = true,
            NoCutHardRequired = true,
            ShortCutBlocked = true,
            ActiveMechs = 3,
            TightMechs = 3,
            UrgentMechs = 2,
            GreedyPassedCount = 0,
            FirstFoodNonNearest = true,
            WiltingNecessary = true,
            WiltingPreserveProven = true,
            TriggeredNecessary = true,
            A1BodyHoleProven = true,
            DoorNecessary = true,
            LockedDoorBlockProven = true,
            DelayedUnlockProven = true,
            DoorBlockedGrowthCount = 1,
            WiltingBlockedA1Count = 1,
            A1ThreatenedResourceCount = 2,
            LocalOverlapPairs = 4,
            NecessaryMechanicTypes = 5,
            PuzzleDensity = 4.2,
            FinalExpanded = 90_000,
        };
        int coupledScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(coupledMetrics);
        Check(coupledScore >= 150 && coupledScore <= 300,
            $"EmergenceScore: 全耦合深渊关突破 150+ (actual={coupledScore})");

        // 2. 低密度又臭又长关应明显低于同基础特征的高密紧凑关
        var bloatedMetrics = new FlowerEvolutionMetrics
        {
            Steps = 60,
            StaticDist = 30,
            WalkableCells = 140,
            Cuts = 1,
            MaxCutLen = 2,
            ShieldCellTurns = 10,
            ShieldHardRequired = true,
            ShieldNecessary = true,
            NoCutBlocked = true,
            ActiveMechs = 2,
            TightMechs = 2,
            GreedyPassedCount = 0,
            DoorNecessary = true,
            PuzzleDensity = 0.85,
        };
        var tightMetrics = new FlowerEvolutionMetrics
        {
            Steps = 60,
            StaticDist = 16,
            WalkableCells = 55,
            Cuts = 6,
            MaxCutLen = 5,
            ShieldCellTurns = 10,
            ShieldHardRequired = true,
            ShieldNecessary = true,
            NoCutBlocked = true,
            ActiveMechs = 2,
            TightMechs = 2,
            GreedyPassedCount = 0,
            DoorNecessary = true,
            PuzzleDensity = 3.5,
        };
        int sBloated = FlowerEvolutionGenerator.ComputeAbsoluteScore(bloatedMetrics);
        int sTight = FlowerEvolutionGenerator.ComputeAbsoluteScore(tightMetrics);
        Check(sTight > sBloated + 20,
            $"EmergenceDensity: 高密紧凑关分远高于低密空跑 (tight={sTight}, bloated={sBloated})");

        // 3. AuditSpec 真实重放捕获「锁门挡 A1 绽放后解锁通过」+「疲劳度计算」
        var doorBlockSpec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 6,
            Height = 4,
            Spawn = new Cell(0, 1),
            Goal = new Cell(5, 1),
            InitialMaxLen = 12,
            FoodLenGain = 3,
            GrowthInterval = 20,
            MechanismCap = 1,
        };
        for (int y = 0; y < doorBlockSpec.Height; y++)
            for (int x = 0; x < doorBlockSpec.Width; x++)
                doorBlockSpec.Floor.Add(new Cell(x, y));
        doorBlockSpec.Obstacles.Add(new Cell(3, 0));
        doorBlockSpec.Obstacles.Add(new Cell(3, 2));
        doorBlockSpec.Obstacles.Add(new Cell(3, 3));
        doorBlockSpec.Keys.Add(new KeySpec { Cell = new Cell(2, 3), KeyId = 0 });
        doorBlockSpec.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 0, RequiredCount = 1 });
        doorBlockSpec.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(1, 2),
            Center = new Cell(3, 1),
            Level = 0,
        });

        FlowerEvolutionMetrics audited = FlowerEvolutionGenerator.AuditSpec(doorBlockSpec, "DSSDWWDDD", "normal");
        Check(audited.Fatigue > 0 && audited.PuzzleDensity >= 0 && audited.DoorBlockedGrowthCount >= 1,
            $"CouplingAudit: 锁门挡花与疲劳/密度正常产出 (fat={audited.Fatigue:F1}, dens={audited.PuzzleDensity:F2}, dbg={audited.DoorBlockedGrowthCount})");

        // 4. 确认 LowTurn 探针未接入封顶（按用户要求暂搁置）
        var lowTurnOnly = new FlowerEvolutionMetrics
        {
            Steps = 44, StaticDist = 14, ShieldHardRequired = true, ShieldNecessary = true,
            ShieldCellTurns = 26, NoCutBlocked = true, ShortCutBlocked = true,
            Cuts = 10, MaxCutLen = 11, TightMechs = 4, ActiveMechs = 4,
            GreedyPassedCount = 0, LowTurnProbePassed = 2, FirstFoodNonNearest = true, UrgentMechs = 3,
        };
        int sNoLt = FlowerEvolutionGenerator.ComputeAbsoluteScore(new FlowerEvolutionMetrics
        {
            Steps = 44, StaticDist = 14, ShieldHardRequired = true, ShieldNecessary = true,
            ShieldCellTurns = 26, NoCutBlocked = true, ShortCutBlocked = true,
            Cuts = 10, MaxCutLen = 11, TightMechs = 4, ActiveMechs = 4,
            GreedyPassedCount = 0, LowTurnProbePassed = 0, FirstFoodNonNearest = true, UrgentMechs = 3,
        });
        int sWithLt = FlowerEvolutionGenerator.ComputeAbsoluteScore(lowTurnOnly);
        Check(sWithLt == sNoLt,
            $"LowTurnDeferred: LowTurn 暂不接入封顶 (noLt={sNoLt}, withLt={sWithLt})");
    }

    private void TestCegisSqueezeAndAdoptedSoftStop()
    {
        var probe = new RuleState();
        // 1. 验证 Act 0 自由混搭 4 档 Fast 均 <= 20x20 且 100% 可重放通关
        foreach (string tier in new[] { "easy", "normal", "hard", "expert" })
        {
            FlowerEvolutionResult res = FlowerEvolutionGenerator.Generate(
                20261231, tier, new FlowerEvolutionOptions { ActId = 0, Mode = EvolutionBudgetMode.Fast });
            Check(res.Success && res.Spec != null && res.Spec.Width <= 20 && res.Spec.Height <= 20,
                $"EmergenceSize: [{tier}] 生成成功且尺寸 <=20x20 ({res.Spec?.Width}x{res.Spec?.Height})");
            if (res.Success && res.Spec != null)
            {
                probe.Setup(res.Spec);
                Check(RouteReplay.Verify(probe, res.Route, true, -1, -1, out string why),
                    $"EmergenceReplay: [{tier}] 重放通过 ({why})");
            }
        }

        // 2. SoftStop 软收口：在 150ms 后触发软收口，即使 Deep expert 默认 50s 预算也应迅速优雅返回可解解
        var sw = Stopwatch.StartNew();
        FlowerEvolutionResult softRes = FlowerEvolutionGenerator.Generate(
            777, "expert", new FlowerEvolutionOptions
            {
                ActId = 0,
                Mode = EvolutionBudgetMode.Deep,
                SoftStop = () => sw.ElapsedMilliseconds >= 150,
            });
        sw.Stop();
        Check(softRes.Success && softRes.Spec != null && sw.ElapsedMilliseconds < 12_000,
            $"SoftStop: 提前软收口优雅产出可解关卡 (ok={softRes.Success}, elapsed={sw.ElapsedMilliseconds}ms, reason={softRes.Reason})");
    }

    private void TestV34DecoupledMechanicsAndScoring()
    {
        var probe = new RuleState();

        // 1. A1 踏板叠放 Food + lv4 + A1->A1 连续大爆炸 链式触发计数
        var chainSpec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 7,
            Height = 6,
            Spawn = new Cell(0, 3),
            Goal = new Cell(6, 3),
            InitialMaxLen = 14,
            FoodLenGain = 4,
            GrowthInterval = 30,
            MechanismCap = 4,
        };
        for (int y = 0; y < chainSpec.Height; y++)
            for (int x = 0; x < chainSpec.Width; x++)
                chainSpec.Floor.Add(new Cell(x, y));
        chainSpec.Foods.Add(new Cell(1, 3)); // 踏板叠在必吃花瓣上
        chainSpec.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(1, 3),
            Center = new Cell(2, 0),
            Level = 4, // 21 格大爆炸（覆盖 (2,1), 不堵主干 y=3: (0,3)->CoverLevel=5 > 4）
        });
        chainSpec.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(2, 1), // 被 A1-1 覆盖引发连锁
            Center = new Cell(4, 5),
            Level = 1,
        });
        FlowerEvolutionMetrics chainOk = FlowerEvolutionGenerator.AuditSpec(chainSpec, "DDDDDD", "easy");
        Check(chainOk.TriggeredChainCount >= 1 && chainOk.TriggeredBloomCells >= 1,
            $"V34A1: lv4 + 叠放花瓣 + 连锁引爆统计正常 (chain={chainOk.TriggeredChainCount}, cells={chainOk.TriggeredBloomCells})");

        // 2. 同 KeyId 递进阈值门（Req=1, 2, 3）+ 3 把钥匙端到端合法重放与疲劳递增
        var progSpec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 8,
            Height = 3,
            Spawn = new Cell(0, 1),
            Goal = new Cell(7, 1),
            InitialMaxLen = 14,
            FoodLenGain = 4,
            GrowthInterval = 40,
            MechanismCap = 1,
        };
        for (int y = 0; y < progSpec.Height; y++)
            for (int x = 0; x < progSpec.Width; x++)
                progSpec.Floor.Add(new Cell(x, y));
        progSpec.Obstacles.Add(new Cell(2, 0)); progSpec.Obstacles.Add(new Cell(2, 2));
        progSpec.Obstacles.Add(new Cell(4, 0)); progSpec.Obstacles.Add(new Cell(4, 2));
        progSpec.Obstacles.Add(new Cell(6, 0)); progSpec.Obstacles.Add(new Cell(6, 2));
        progSpec.Keys.Add(new KeySpec { Cell = new Cell(1, 0), KeyId = 0 });
        progSpec.Keys.Add(new KeySpec { Cell = new Cell(3, 0), KeyId = 0 });
        progSpec.Keys.Add(new KeySpec { Cell = new Cell(5, 0), KeyId = 0 });
        progSpec.Doors.Add(new DoorSpec { Cell = new Cell(2, 1), KeyId = 0, RequiredCount = 1 });
        progSpec.Doors.Add(new DoorSpec { Cell = new Cell(4, 1), KeyId = 0, RequiredCount = 2 });
        progSpec.Doors.Add(new DoorSpec { Cell = new Cell(6, 1), KeyId = 0, RequiredCount = 3 });
        probe.Setup(progSpec);
        string progRoute = "DWSDDWSDDWSDD";
        bool progOk = RouteReplay.Verify(probe, progRoute, true, -1, -1, out string progWhy);
        Check(progOk, $"V34C: 同 KeyId 递进阈值门 (1->2->3) 重放通过 ({progWhy})");

        // 3. 低展开单线多机关关（模拟 765036063 exp=61）严禁虚高突破 100
        var lowExpCoupled = new FlowerEvolutionMetrics
        {
            Steps = 30, StaticDist = 14, WalkableCells = 55,
            Cuts = 5, MaxCutLen = 1, ShieldCellTurns = 30, ShieldHardRequired = true, ShieldNecessary = true,
            NoCutBlocked = true, NoCutHardRequired = true, ActiveMechs = 4, TightMechs = 4, UrgentMechs = 2,
            GreedyPassedCount = 0, WiltingNecessary = true, WiltingHardRequired = true, WiltingPreserveProven = true,
            DoorNecessary = true, LockedDoorBlockProven = true, DelayedUnlockProven = true, DoorBlockedGrowthCount = 1,
            NecessaryMechanicTypes = 4, PuzzleDensity = 3.85, FinalExpanded = 61,
        };
        int lowExpScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(lowExpCoupled);
        Check(lowExpScore <= 92,
            $"V34Scoring: 单线低展开多机关不虚高破百 (actual={lowExpScore} <= 92)");

        // 4. 校验 A1->A1 摆设零分与连锁加分区分
        var baseAct = new FlowerEvolutionMetrics
        {
            Steps = 30, StaticDist = 14, WalkableCells = 55, Cuts = 5, MaxCutLen = 3,
            ShieldCellTurns = 12, ShieldHardRequired = true, ShieldNecessary = true,
            NoCutBlocked = true, ActiveMechs = 2, TightMechs = 2, GreedyPassedCount = 0,
            FinalExpanded = 5000,
        };
        var withChain = new FlowerEvolutionMetrics
        {
            Steps = 30, StaticDist = 14, WalkableCells = 55, Cuts = 5, MaxCutLen = 3,
            ShieldCellTurns = 12, ShieldHardRequired = true, ShieldNecessary = true,
            NoCutBlocked = true, ActiveMechs = 2, TightMechs = 2, GreedyPassedCount = 0,
            FinalExpanded = 5000, TriggeredChainCount = 1, TriggeredBloomCells = 16,
        };
        int sBase = FlowerEvolutionGenerator.ComputeAbsoluteScore(baseAct);
        int sChain = FlowerEvolutionGenerator.ComputeAbsoluteScore(withChain);
        Check(sChain >= sBase + 6,
            $"V34Scoring: A1 连锁大爆炸显著高于无连锁基线 (base={sBase}, chain={sChain})");
    }
}
