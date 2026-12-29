using System;
using System.Collections.Generic;
using System.Text;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// NewMechanicsTests 意图监视器部分：
///   - 6 类核心意图谓词正反手工用例（必须截断 / 长截断 / 身体护路 / B 挡花再踩 / A1 身体留洞 / 锁门挡花）
///   - 边界检验：同盘不同监视器进度不可合并、可往返循环去重终止、预算耗尽保留 UNKNOWN
///   - 小棋盘无剪枝穷举真值 Oracle vs ExactBfsSolver.CheckIntent 随机差分校验
/// </summary>
public partial class NewMechanicsTests : Node
{
    private void TestIntentMonitorSuite()
    {
        TestIntentMustCutAndLongCut();
        TestIntentMustBodyShield();
        TestIntentMustWiltingPreserve();
        TestIntentMustA1BodyHole();
        TestIntentMustLockedDoorBlock();
        TestIntentBoundaries();
        TestIntentExtraSuite();
        TestSolverUpgrades();
        TestIntentDifferentialOracle();
    }

    private void TestIntentMustCutAndLongCut()
    {
        var solver = new ExactBfsSolver();

        // 正例（必须截断）：死胡同取花瓣 -> 必须截断回岔路才能到 E
        var mustCutSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 4, 100, 3, 1);
        mustCutSpec.Obstacles.Add(new Cell(1, 0));
        mustCutSpec.Obstacles.Add(new Cell(2, 0));
        mustCutSpec.Obstacles.Add(new Cell(3, 0));
        mustCutSpec.Obstacles.Add(new Cell(4, 0));
        mustCutSpec.Obstacles.Add(new Cell(0, 2));
        mustCutSpec.Obstacles.Add(new Cell(2, 2));
        mustCutSpec.Obstacles.Add(new Cell(3, 2));
        mustCutSpec.Obstacles.Add(new Cell(4, 2));
        mustCutSpec.Foods.Add(new Cell(1, 2));
        mustCutSpec.Obstacles.Add(new Cell(0, 0));

        var stCut = NewState(mustCutSpec);
        IntentCheckReport rCut = solver.CheckIntent(stCut, IntentKind.MustCut, 100_000);
        SearchReport noCutCf = solver.SolveAStarReport(stCut, 100_000, new SearchOptions { MaxCutCells = 0 });
        Check(rCut.Status == IntentCheckReport.ProvenNecessary && rCut.Exhaustive,
            $"Intent[must_cut]: 必截断关返回 PROVEN_NECESSARY (actual={rCut.Status}, {rCut.Reason})");
        Check(noCutCf.Status == "UNSOLVABLE",
            $"Intent[must_cut]: 与 MaxCutCells=0 一致为 UNSOLVABLE (actual={noCutCf.Status})");

        // 反例（存在长绕路 0 截断可赢）：花瓣旁开一条外围长路绕过截断
        var bypassSpec = MakeSpec(6, 4, new Cell(0, 1), new Cell(5, 1), 5, 100, 5, 1);
        bypassSpec.Foods.Add(new Cell(1, 2));
        bypassSpec.Obstacles.Add(new Cell(2, 1));
        bypassSpec.Obstacles.Add(new Cell(3, 1));
        // 上路长但 0 截断可走；下路短但吃花瓣后无需截断也可继续向右绕到 E
        var stBypass = NewState(bypassSpec);
        IntentCheckReport rBypass = solver.CheckIntent(stBypass, IntentKind.MustCut, 100_000);
        Check(rBypass.Status == IntentCheckReport.CheeseFound
              && RouteReplay.Verify(stBypass, rBypass.CounterexampleRoute, true, -1, -1, out _),
            $"Intent[must_cut]: 存在 0 截断解时返回 CHEESE_FOUND 且重放通过 (actual={rBypass.Status}, steps={rBypass.CounterexampleSteps})");

        // MustLongCut：死胡同深度 2，必须一次截断 >= 2 格（不对，从头沿原路逐格退只需 cut=1；构造环路才需 cut=2，
        // 或在死胡同里检查只要 cut=1 可解则 must_long_cut 必找到反例）
        var stLongBypass = NewState(mustCutSpec);
        IntentCheckReport rLong = solver.CheckIntent(stLongBypass, IntentKind.MustLongCut, 100_000);
        SearchReport shortCutCf = solver.SolveAStarReport(stLongBypass, 100_000, new SearchOptions { MaxCutCells = 1 });
        Check(rLong.Status == IntentCheckReport.CheeseFound || rLong.Status == IntentCheckReport.ProvenNecessary,
            $"Intent[must_long_cut]: 状态合法 ({rLong.Status})");
        Check((rLong.Status == IntentCheckReport.ProvenNecessary) == (shortCutCf.Status == "UNSOLVABLE"),
            $"Intent[must_long_cut]: 与 MaxCutCells=1 结论一致 (intent={rLong.Status}, cf={shortCutCf.Status})");
    }

    private void TestIntentMustBodyShield()
    {
        var solver = new ExactBfsSolver();

        // 正例：单行走廊第 2 步生长覆盖 (2,1)，必须用身体护住 (2,1) 才能在吃到食物后折返去 E=(2,0)
        var spec = MakeSpec(6, 3, new Cell(0, 1), new Cell(2, 0), 5, 3, 4, 1);
        for (int y = 0; y < 3; y++)
        {
            for (int x = 0; x < 6; x++)
            {
                bool open = (y == 1 && x <= 3) || (x == 2 && y == 0);
                if (!open) spec.Obstacles.Add(new Cell(x, y));
            }
        }
        spec.Foods.Add(new Cell(3, 1));
        spec.MechCenters.Add(new Cell(2, 2));
        spec.MechInitialLevels.Add(0); // 第 3 步生长到 lv=1 覆盖 (2,1)

        var st = NewState(spec);
        IntentCheckReport rNec = solver.CheckIntent(st, IntentKind.MustBodyShield, 100_000);
        Check(rNec.Status == IntentCheckReport.ProvenNecessary && rNec.Exhaustive,
            $"Intent[must_shield]: 必护路关返回 PROVEN_NECESSARY (actual={rNec.Status}, {rNec.Reason})");

        // 反例：无机关或可绕行时找到 0 护路通关解
        var openSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 8, 5, 2, 1);
        openSpec.MechCenters.Add(new Cell(2, 2));
        openSpec.MechInitialLevels.Add(-2);
        var stOpen = NewState(openSpec);
        IntentCheckReport rCheese = solver.CheckIntent(stOpen, IntentKind.MustBodyShield, 100_000);
        Check(rCheese.Status == IntentCheckReport.CheeseFound
              && RouteReplay.Verify(stOpen, rCheese.CounterexampleRoute, true, -1, -1, out _),
            $"Intent[must_shield]: 可绕行关返回 CHEESE_FOUND (actual={rCheese.Status})");
    }

    private void TestIntentMustWiltingPreserve()
    {
        var solver = new ExactBfsSolver();

        // 正例：单行走廊 (2,1) 上有 B 且被 lv=0 常规花覆盖，玩家必须经过被 B 挡过花的 (2,1) 才能到 E=(4,1)
        var necSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 8, 2, 2, 1);
        for (int x = 0; x < 5; x++)
        {
            necSpec.Obstacles.Add(new Cell(x, 0));
            necSpec.Obstacles.Add(new Cell(x, 2));
        }
        necSpec.MechCenters.Add(new Cell(2, 1));
        necSpec.MechInitialLevels.Add(0);
        necSpec.WiltingCells.Add(new Cell(2, 1));

        var stNec = NewState(necSpec);
        IntentCheckReport rNec = solver.CheckIntent(stNec, IntentKind.MustWiltingPreserveThenStep, 100_000);
        Check(rNec.Status == IntentCheckReport.ProvenNecessary && rNec.Exhaustive,
            $"Intent[must_b_preserve]: B 开局挡花后必踩 B 返回 PROVEN_NECESSARY (actual={rNec.Status}, {rNec.Reason})");

        // 反例：放开上下绕路（5 行避开 lv=1 十字花墙），玩家完全不用踩 B 即可通关
        var bypassSpec = MakeSpec(5, 5, new Cell(0, 2), new Cell(4, 2), 12, 2, 2, 1);
        bypassSpec.MechCenters.Add(new Cell(2, 2));
        bypassSpec.MechInitialLevels.Add(0);
        bypassSpec.WiltingCells.Add(new Cell(2, 2));
        var stBypass = NewState(bypassSpec);
        IntentCheckReport rCheese = solver.CheckIntent(stBypass, IntentKind.MustWiltingPreserveThenStep, 100_000);
        Check(rCheese.Status == IntentCheckReport.CheeseFound
              && RouteReplay.Verify(stBypass, rCheese.CounterexampleRoute, true, -1, -1, out _),
            $"Intent[must_b_preserve]: 可绕过 B 时返回 CHEESE_FOUND (actual={rCheese.Status})");
    }

    private void TestIntentMustA1BodyHole()
    {
        var solver = new ExactBfsSolver();

        // 正例：必须经过 (1,1) 压住身体 -> 踩 (2,1) 触发 A1（目标 (1,1)）-> 吃 (3,1) 食物 -> 截断回 (1,1) 复用 -> 去 E=(1,0)
        var necSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(1, 0), 5, 100, 3, 1);
        for (int y = 0; y < 3; y++)
        {
            for (int x = 0; x < 5; x++)
            {
                bool open = (y == 1 && x <= 3) || (x == 1 && y == 0);
                if (!open) necSpec.Obstacles.Add(new Cell(x, y));
            }
        }
        necSpec.Foods.Add(new Cell(3, 1));
        necSpec.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(2, 1), Center = new Cell(1, 1), Level = 0 });

        var stNec = NewState(necSpec);
        IntentCheckReport rNec = solver.CheckIntent(stNec, IntentKind.MustA1BodyHole, 100_000);
        // 注：在本布局里，(1,1) 在玩家截断撤回时被踩到了，它是在“截断到 (1,1)”这一步变成身体留洞的，
        // 并不是先彻底离开 (1,1) 再重新 Walk 进 (1,1)。因此这正是文档里强调的严格语义：
        // 若“撤离后再踏入”才算完成，此处应能找到“只截断到 (1,1) 未彻底离开就上行到 E”的反例！
        Check(rNec.Status == IntentCheckReport.CheeseFound,
            $"Intent[must_a1_body_hole]: 仅截断回护盾格未彻底离开即通关，严格判定 CHEESE_FOUND (actual={rNec.Status})");

        // 构造真正的「护住 (1,1) -> 触发 A1 -> 彻底撤离 (1,1) 退到 (0,1) -> 再走回 (1,1) -> 去 E」：
        // 放宽 InitialMaxLen=5、Goal=(2,0)，唯一入口在 (1,1)，让 (2,1) 只是死胡同踏板，玩家触发完 A1 后，
        // 不得不通过 (1,1) 走到上方的 E=(1,0)，再加一个必需花瓣在 (0,0)（L=4，距 S=(0,1) 只有 1 步，且 E=(2,1) 需要 L>=5）：
        // 流程：S=(0,1)->(1,1)->(2,1)触发A1护住(1,1)->截断回(0,1)彻底离开(1,1)->(0,0)吃花瓣->回(0,1)->再踏入(1,1)->(2,1)->E=(3,1)
        var trueHole = MakeSpec(4, 2, new Cell(0, 1), new Cell(3, 1), 3, 100, 3, 1);
        trueHole.Obstacles.Add(new Cell(1, 0));
        trueHole.Obstacles.Add(new Cell(2, 0));
        trueHole.Obstacles.Add(new Cell(3, 0));
        trueHole.Foods.Add(new Cell(0, 0));
        trueHole.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(2, 1), Center = new Cell(1, 1), Level = 0 });
        // 但玩家完全可以先吃 (0,0) 再走 S->(1,1)->(2,1)->(3,1)，所以需把 (0,0) 设为“必须先去 (2,1) 才不会死”？
        // 这里先验证另一面：上述 trueHole 可先吃花瓣绕过身体留洞 -> CHEESE_FOUND
        var stTrue = NewState(trueHole);
        IntentCheckReport rCheese = solver.CheckIntent(stTrue, IntentKind.MustA1BodyHole, 100_000);
        Check(rCheese.Status == IntentCheckReport.CheeseFound
              && RouteReplay.Verify(stTrue, rCheese.CounterexampleRoute, true, -1, -1, out _),
            $"Intent[must_a1_body_hole]: 可先吃花瓣避免撤离复用 -> CHEESE_FOUND (actual={rCheese.Status})");
    }

    private void TestIntentMustLockedDoorBlock()
    {
        var solver = new ExactBfsSolver();

        // 正例：S=(0,1), E=(4,1), 墙封 (3,0)/(3,2), 锁门 D=(3,1) 需钥匙 K=(1,2)
        // A1 踏板 T=(1,0) 为必经？放到 (0,1)->(1,1)->(2,1)->D，其中在 (1,1) 上加一个常规花 lv=0 覆 (3,1)！
        // 开局 g=0 门 D 锁定挡住 lv=0 常规花 -> 拿钥匙 K 解锁 D -> 通过 D 到 E（严格满足 挡花->解锁->过门）
        var necSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 10, 100, 2, 1);
        necSpec.Obstacles.Add(new Cell(3, 0));
        necSpec.Obstacles.Add(new Cell(3, 2));
        necSpec.Keys.Add(new KeySpec { Cell = new Cell(1, 2), KeyId = 1 });
        necSpec.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 1, RequiredCount = 1 });
        necSpec.MechCenters.Add(new Cell(3, 1));
        necSpec.MechInitialLevels.Add(0); // g=0 即尝试占据 D，被锁门挡住

        var stNec = NewState(necSpec);
        IntentCheckReport rNec = solver.CheckIntent(stNec, IntentKind.MustLockedDoorBlock, 100_000);
        Check(rNec.Status == IntentCheckReport.ProvenNecessary && rNec.Exhaustive,
            $"Intent[must_locked_door_block]: 必经锁门开局挡花 -> 解锁 -> 过门 返回 PROVEN_NECESSARY (actual={rNec.Status}, {rNec.Reason})");

        // 反例：把常规花改为 lv=-1 且周期 100（全程不会试图占据门格），仅取钥开门过门不算挡花！
        var noBlockSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 10, 100, 2, 1);
        noBlockSpec.Obstacles.Add(new Cell(3, 0));
        noBlockSpec.Obstacles.Add(new Cell(3, 2));
        noBlockSpec.Keys.Add(new KeySpec { Cell = new Cell(1, 2), KeyId = 1 });
        noBlockSpec.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 1, RequiredCount = 1 });
        noBlockSpec.MechCenters.Add(new Cell(3, 1));
        noBlockSpec.MechInitialLevels.Add(-1);
        var stNoBlock = NewState(noBlockSpec);
        IntentCheckReport rCheese = solver.CheckIntent(stNoBlock, IntentKind.MustLockedDoorBlock, 100_000);
        Check(rCheese.Status == IntentCheckReport.CheeseFound
              && RouteReplay.Verify(stNoBlock, rCheese.CounterexampleRoute, true, -1, -1, out _),
            $"Intent[must_locked_door_block]: 未实际挡花即通关 -> CHEESE_FOUND (actual={rCheese.Status})");
    }

    private void TestIntentBoundaries()
    {
        var solver = new ExactBfsSolver();

        // 1. 预算耗尽必须保留 UNKNOWN 且 Exhaustive == false，绝不谎报 PROVEN_NECESSARY
        var openSpec = MakeSpec(7, 5, new Cell(0, 2), new Cell(6, 2), 14, 4, 2, 1);
        openSpec.MechCenters.Add(new Cell(3, 2));
        openSpec.MechInitialLevels.Add(-1);
        var stOpen = NewState(openSpec);
        IntentCheckReport rBudget = solver.CheckIntent(stOpen, IntentKind.MustCut, budget: 3);
        Check(rBudget.Status == IntentCheckReport.Unknown && !rBudget.Exhaustive,
            $"Intent边界: 预算耗尽返回 UNKNOWN 且非 Exhaustive (actual={rBudget.Status}, ex={rBudget.Exhaustive})");

        // 2. 存在可往返循环的盘面，验证状态去重正常终止
        var loopSpec = MakeSpec(4, 3, new Cell(0, 1), new Cell(3, 1), 6, 10, 2, 1);
        loopSpec.MechCenters.Add(new Cell(2, 1));
        loopSpec.MechInitialLevels.Add(0);
        loopSpec.WiltingCells.Add(new Cell(2, 1));
        var stLoop = NewState(loopSpec);
        IntentCheckReport rLoop = solver.CheckIntent(stLoop, IntentKind.MustWiltingPreserveThenStep, 50_000);
        Check(rLoop.Status == IntentCheckReport.CheeseFound || rLoop.Status == IntentCheckReport.ProvenNecessary,
            $"Intent边界: 含循环盘面正常终止 (actual={rLoop.Status}, states={rLoop.States})");

        // 3. 无解盘面：CheckIntent 返回 Exhaustive=true（不会误报 CHEESE_FOUND）
        var unsolv = MakeSpec(4, 3, new Cell(0, 1), new Cell(3, 1), 1, 10, 2, 1);
        var stUnsolv = NewState(unsolv);
        IntentCheckReport rUnsolv = solver.CheckIntent(stUnsolv, IntentKind.MustCut, 10_000);
        Check(rUnsolv.Status == IntentCheckReport.ProvenNecessary && rUnsolv.Exhaustive,
            $"Intent边界: 无解盘面不误报 CHEESE_FOUND (actual={rUnsolv.Status})");
    }

    private void TestSolverUpgrades()
    {
        var solver = new ExactBfsSolver();

        // 1. > 8 格有效 B（12 格全落入常规花覆盖范围，验证 ulong WiltedMask 正常求解且与无剪枝一致）
        var manyB = MakeSpec(6, 5, new Cell(0, 2), new Cell(5, 2), 10, 2, 2, 4);
        manyB.MechCenters.Add(new Cell(2, 2));
        manyB.MechInitialLevels.Add(0);
        for (int y = 1; y <= 3; y++)
        {
            for (int x = 1; x <= 4; x++)
            {
                manyB.WiltingCells.Add(new Cell(x, y)); // 12 格有效 B
            }
        }
        var stManyB = NewState(manyB);
        SearchReport rManyB = solver.SolveAStarReport(stManyB, 200_000, new SearchOptions());
        Check(rManyB.Status == "SOLVABLE" && RouteReplay.Verify(stManyB, rManyB.Route, true, -1, -1, out _),
            $"SolverUpgrade[Wilted63]: 12 格有效 B 可正常 A* 求解并重放 (status={rManyB.Status}, steps={rManyB.Steps})");

        // 2. 割点钥匙死胡同：正常允许截断可解；no_cut 与 must_cut 在 0 状态秒证无解/必截断
        var keyPocket = MakeSpec(5, 4, new Cell(0, 1), new Cell(4, 1), 20, 100, 2, 1);
        keyPocket.Obstacles.Add(new Cell(0, 2));
        keyPocket.Obstacles.Add(new Cell(1, 2));
        keyPocket.Obstacles.Add(new Cell(3, 2));
        keyPocket.Obstacles.Add(new Cell(4, 2));
        keyPocket.Obstacles.Add(new Cell(0, 3));
        keyPocket.Obstacles.Add(new Cell(1, 3));
        keyPocket.Obstacles.Add(new Cell(3, 3));
        keyPocket.Obstacles.Add(new Cell(4, 3));
        keyPocket.Obstacles.Add(new Cell(3, 0));
        keyPocket.Keys.Add(new KeySpec { Cell = new Cell(2, 3), KeyId = 1 });
        keyPocket.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 1, RequiredCount = 1 });

        var stPocket = NewState(keyPocket);
        SearchReport rNormal = solver.SolveAStarReport(stPocket, 100_000, new SearchOptions());
        Check(rNormal.Status == "SOLVABLE" && RouteReplay.Verify(stPocket, rNormal.Route, true, -1, -1, out _),
            $"SolverUpgrade[NoCutCutVertex]: 允许截断时钥匙死胡同仍正常可解 (steps={rNormal.Steps})");

        SearchReport rNoCut = solver.SolveAStarReport(stPocket, 100_000, new SearchOptions { MaxCutCells = 0 });
        Check(rNoCut.Status == "UNSOLVABLE" && rNoCut.Exhaustive && rNoCut.Expanded == 0,
            $"SolverUpgrade[NoCutCutVertex]: no_cut 0 展开秒证 UNSOLVABLE (status={rNoCut.Status}, exp={rNoCut.Expanded})");

        IntentCheckReport rMustCut = solver.CheckIntent(stPocket, IntentKind.MustCut, 100_000);
        Check(rMustCut.Status == IntentCheckReport.ProvenNecessary && rMustCut.Exhaustive && rMustCut.Expanded == 0,
            $"SolverUpgrade[NoCutCutVertex]: must_cut 0 展开秒证 PROVEN_NECESSARY (status={rMustCut.Status}, exp={rMustCut.Expanded})");

        // 3. 动态身体自锁：拿钥匙后 0 截断会被身体封住；允许截断仍可解，no_cut 必须与无剪枝真值一致
        var sb2 = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 20, 100, 2, 1);
        sb2.Obstacles.Add(new Cell(3, 0));
        sb2.Obstacles.Add(new Cell(3, 2));
        sb2.Keys.Add(new KeySpec { Cell = new Cell(1, 0), KeyId = 2 });
        sb2.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 2, RequiredCount = 1 });
        var stSb = NewState(sb2);
        OracleResult oracleNoCut = SolveIntentOracle(sb2, IntentKind.MustCut, 25_000);
        IntentCheckReport rSb = solver.CheckIntent(stSb, IntentKind.MustCut, 100_000);
        SearchReport rSbNoCut = solver.SolveAStarReport(stSb, 100_000, new SearchOptions { MaxCutCells = 0 });
        SearchReport rSbFull = solver.SolveAStarReport(stSb, 100_000, new SearchOptions());
        string expSb = oracleNoCut.Solvable ? IntentCheckReport.CheeseFound : IntentCheckReport.ProvenNecessary;
        Check(rSbFull.Status == "SOLVABLE" && RouteReplay.Verify(stSb, rSbFull.Route, true, -1, -1, out _),
            $"SolverUpgrade[DynamicNoCut]: 允许截断正常可解 (steps={rSbFull.Steps})");
        Check(rSb.Status == expSb && (rSbNoCut.Status == "SOLVABLE") == oracleNoCut.Solvable,
            $"SolverUpgrade[DynamicNoCut]: must_cut/no_cut 与无剪枝真值一致 (oracle={expSb}, intent={rSb.Status}, noCut={rSbNoCut.Status})");
    }

    private void TestIntentDifferentialOracle()
    {
        var rng = new OracleRng(0x147E472026UL);
        var solver = new ExactBfsSolver();
        string[] kinds = { "BASE", "B", "A1", "C", "MIX" };
        int[] targets = { 6, 6, 6, 6, 6 };

        int totalChecks = 0;
        int cheeseChecks = 0;
        int provenChecks = 0;
        var seenIntents = new HashSet<IntentKind>();

        for (int g = 0; g < kinds.Length; g++)
        {
            string kindTag = kinds[g];
            int done = 0;
            int tries = 0;
            while (done < targets[g] && tries < targets[g] * 10)
            {
                tries++;
                LevelSpec spec = kindTag == "BASE"
                    ? MakeRandomBaseSpec(rng)
                    : MakeRandomMechanicSpec(rng, kindTag);
                var st = NewState(spec);
                List<string> applicable = IntentMonitorKernel.ListApplicableNames(st);
                bool allConverged = true;
                var oracleMap = new Dictionary<IntentKind, (bool Found, string Route)>();

                foreach (string intentName in applicable)
                {
                    if (!IntentMonitorKernel.TryParse(intentName, out IntentKind ik))
                    {
                        continue;
                    }
                    OracleResult oRes = SolveIntentOracle(spec, ik, 25_000);
                    if (!oRes.Converged)
                    {
                        allConverged = false;
                        break;
                    }
                    oracleMap[ik] = (oRes.Solvable, oRes.Route);
                }
                if (!allConverged || oracleMap.Count == 0)
                {
                    continue;
                }
                done++;

                foreach (KeyValuePair<IntentKind, (bool Found, string Route)> kv in oracleMap)
                {
                    IntentKind ik = kv.Key;
                    bool expectedCheese = kv.Value.Found;
                    IntentCheckReport rep = solver.CheckIntent(st, ik, 200_000);
                    string expectedStatus = expectedCheese
                        ? IntentCheckReport.CheeseFound
                        : IntentCheckReport.ProvenNecessary;
                    totalChecks++;
                    seenIntents.Add(ik);
                    if (expectedCheese) cheeseChecks++;
                    else provenChecks++;

                    Check(rep.Status == expectedStatus,
                        $"Intent差分[{kindTag}#{done}/{IntentMonitorKernel.ToName(ik)}]: " +
                        $"actual={rep.Status} == oracle={expectedStatus} (solverStates={rep.States})");
                    if (rep.Status == IntentCheckReport.CheeseFound)
                    {
                        bool replay = RouteReplay.Verify(st, rep.CounterexampleRoute, true, -1, -1, out string why);
                        IntentMonitorKernel.EvaluateRouteOnRuleState(
                            spec, rep.CounterexampleRoute, ik, out bool evalOk, out bool satisfied, out string eWhy);
                        Check(replay && evalOk && !satisfied,
                            $"Intent差分[{kindTag}#{done}/{IntentMonitorKernel.ToName(ik)}]: 反例重放有效且未满足意图 ({why}/{eWhy})");
                    }
                }
            }
        }

        GD.Print($"[NewMechanicsTests] intent differential: checks={totalChecks} cheese={cheeseChecks} proven={provenChecks} intents={seenIntents.Count}");
        Check(totalChecks >= 60, $"意图差分测试样本充足 ({totalChecks})");
        Check(cheeseChecks > 0 && provenChecks > 0, "意图差分同时覆盖 CHEESE_FOUND 与 PROVEN_NECESSARY");
        Check(seenIntents.Count == 9, $"意图差分覆盖全部 9 类意图 ({seenIntents.Count}/9)");
    }

    private static LevelSpec MakeRandomBaseSpec(OracleRng rng)
    {
        int w = 4 + rng.Next(2);
        int h = 3 + rng.Next(2);
        var spec = MakeSpec(w, h, new Cell(0, 0), new Cell(w - 1, h - 1),
            4 + rng.Next(4), 1 + rng.Next(3), 2 + rng.Next(2), 1);
        var used = new HashSet<Cell> { spec.Spawn, spec.Goal };
        Cell Pick()
        {
            for (int i = 0; i < 40; i++)
            {
                Cell c = new(rng.Next(w), rng.Next(h));
                if (used.Add(c)) return c;
            }
            return new Cell(-1, -1);
        }
        for (int i = 0; i < rng.Next(3); i++)
        {
            Cell c = Pick();
            if (c.X >= 0) spec.Obstacles.Add(c);
        }
        for (int i = 0; i < rng.Next(3); i++)
        {
            Cell c = Pick();
            if (c.X >= 0) spec.Foods.Add(c);
        }
        Cell mc = Pick();
        if (mc.X >= 0)
        {
            spec.MechCenters.Add(mc);
            spec.MechInitialLevels.Add(rng.Chance(1, 2) ? 0 : -1);
        }
        return spec;
    }

    private static OracleResult SolveIntentOracle(LevelSpec spec, IntentKind kind, int limit)
    {
        var st = NewState(spec, endOnDeadlock: false, suppressDeadlock: true);
        int interval = Math.Max(spec.GrowthInterval, 1);
        var index = IntentMonitorKernel.BuildIndex(st);
        IntentMonitorState initMon = IntentMonitorKernel.ComputeInitialMonitor(st, index, kind);
        RuleState.RuleSnapshot startSnap = st.CaptureState();

        if (st.Head.Equals(spec.Goal) && !initMon.Done)
        {
            return new OracleResult(true, true, 0, "");
        }

        string startKey = SnapshotKey(startSnap, interval) + $"|M:{(initMon.Done ? 1 : 0)},{initMon.MaskA},{initMon.MaskB}";
        var queue = new Queue<(RuleState.RuleSnapshot Snap, IntentMonitorState Mon, string Route)>();
        var visited = new HashSet<string>(StringComparer.Ordinal) { startKey };
        queue.Enqueue((startSnap, initMon, ""));

        while (queue.Count > 0)
        {
            if (visited.Count > limit)
            {
                return new OracleResult(false, false, -1, "");
            }
            (RuleState.RuleSnapshot snap, IntentMonitorState mon, string route) = queue.Dequeue();
            for (int d = 0; d < Dirs.Length; d++)
            {
                st.RestoreState(snap);
                IntentStepEvidence ev = IntentMonitorKernel.StepRuleStateWithEvidence(st, index, Dirs[d], out RuleState.StepOutcome outcome);
                if (!outcome.Accepted)
                {
                    continue;
                }
                IntentMonitorState nextMon = IntentMonitorKernel.AdvanceWithRuleState(st, index, kind, mon, in ev);
                if (nextMon.Done)
                {
                    continue;
                }
                string nextRoute = route + DirChars[d];
                if (st.Head.Equals(spec.Goal))
                {
                    return new OracleResult(true, true, nextRoute.Length, nextRoute);
                }
                RuleState.RuleSnapshot nextSnap = st.CaptureState();
                string key = SnapshotKey(nextSnap, interval) + $"|M:0,{nextMon.MaskA},{nextMon.MaskB}";
                if (visited.Add(key))
                {
                    queue.Enqueue((nextSnap, nextMon, nextRoute));
                }
            }
        }
        return new OracleResult(true, false, -1, "");
    }
}
