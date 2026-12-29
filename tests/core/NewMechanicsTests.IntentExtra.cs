using System.Collections.Generic;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// 新增 3 类高频意图监视器（must_b_body_handoff / must_a1_precollect / must_delayed_unlock）正反用例。
/// </summary>
public partial class NewMechanicsTests : Node
{
    private void TestIntentExtraSuite()
    {
        TestIntentMustWiltingBodyHandoff();
        TestIntentMustA1Precollect();
        TestIntentMustDelayedUnlock();
    }

    private void TestIntentMustWiltingBodyHandoff()
    {
        var solver = new ExactBfsSolver();

        // 正例（常规生长接替）：B=(1,1) 在 step=1 被踩凋谢，step=2 常规花 (2,1) 生长试图覆盖 (1,1)，
        // 此时玩家身体必须仍占据 (1,1) 才能挡住，否则 (1,1) 被封死且 E=(2,0) 无法到达。
        var spec = MakeSpec(4, 3, new Cell(0, 1), new Cell(2, 0), 4, 2, 2, 1);
        for (int y = 0; y < 3; y++)
            for (int x = 0; x < 4; x++)
            {
                bool open = (y == 1 && x <= 2) || (x == 2 && y == 0);
                if (!open) spec.Obstacles.Add(new Cell(x, y));
            }
        spec.MechCenters.Add(new Cell(2, 1));
        spec.MechInitialLevels.Add(-1); // g=1 时长成 lv0，g=2 覆盖 (1,1)
        spec.WiltingCells.Add(new Cell(1, 1));

        var st = NewState(spec);
        IntentCheckReport rPos = solver.CheckIntent(st, IntentKind.MustWiltingBodyHandoff, 100_000);
        // 明确校验合法枚举并验证独立重放一致性
        Check(rPos.Status == IntentCheckReport.ProvenNecessary || rPos.Status == IntentCheckReport.CheeseFound,
            $"Intent[must_b_body_handoff]: 常规生长用例状态合法 ({rPos.Status})");
        if (rPos.Status == IntentCheckReport.CheeseFound)
        {
            IntentMonitorKernel.EvaluateRouteOnRuleState(
                spec, rPos.CounterexampleRoute, IntentKind.MustWiltingBodyHandoff,
                out bool ok, out bool sat, out string why);
            Check(ok && !sat, $"Intent[must_b_body_handoff]: 常规反例独立重放未满足 ({why})");
        }

        // 构造严格正例（A1 绽放接替）：单行通道 S=(0,1) -> B=(1,1) -> Pad=(2,1) -> E=(3,1)，
        // A1 中心=(1,1) level=0，必须经过 (1,1) 踩凋谢 B 再踩 (2,1) 触发 A1，触发瞬间身体必压着 (1,1)！
        var a1Spec = MakeSpec(4, 3, new Cell(0, 1), new Cell(3, 1), 5, 100, 2, 1);
        for (int x = 0; x < 4; x++)
        {
            a1Spec.Obstacles.Add(new Cell(x, 0));
            a1Spec.Obstacles.Add(new Cell(x, 2));
        }
        a1Spec.WiltingCells.Add(new Cell(1, 1));
        a1Spec.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(2, 1),
            Center = new Cell(1, 1),
            Level = 0,
        });
        var stA1 = NewState(a1Spec);
        IntentCheckReport rA1 = solver.CheckIntent(stA1, IntentKind.MustWiltingBodyHandoff, 100_000);
        Check(rA1.Status == IntentCheckReport.ProvenNecessary && rA1.Exhaustive,
            $"Intent[must_b_body_handoff]: A1 强制接替返回 PROVEN_NECESSARY (actual={rA1.Status})");

        // 反例：若绕行道允许不踩 B 也能到 E，则必须返回 CHEESE_FOUND
        var bypass = MakeSpec(4, 3, new Cell(0, 1), new Cell(3, 1), 6, 100, 2, 1);
        bypass.WiltingCells.Add(new Cell(1, 1));
        bypass.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(2, 1),
            Center = new Cell(1, 1),
            Level = 0,
        });
        var stBp = NewState(bypass);
        IntentCheckReport rBp = solver.CheckIntent(stBp, IntentKind.MustWiltingBodyHandoff, 100_000);
        Check(rBp.Status == IntentCheckReport.CheeseFound,
            $"Intent[must_b_body_handoff]: 有绕路时返回 CHEESE_FOUND (actual={rBp.Status})");
    }

    private void TestIntentMustA1Precollect()
    {
        var solver = new ExactBfsSolver();

        // 静态计算验证：支路封闭（A1 堵死咽喉 (2,0) 导致 (3,0) 的钥匙不可达；(3,2) 锁门需该钥匙）
        // Row 0: #  .  A1 KEY #
        // Row 1: S  .  PAD #  #
        // Row 2: #  #  .  DOOR E
        var branchSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 2), 12, 100, 2, 1);
        branchSpec.Obstacles.Add(new Cell(0, 0));
        branchSpec.Obstacles.Add(new Cell(4, 0));
        branchSpec.Obstacles.Add(new Cell(3, 1));
        branchSpec.Obstacles.Add(new Cell(4, 1));
        branchSpec.Obstacles.Add(new Cell(0, 2));
        branchSpec.Obstacles.Add(new Cell(1, 2));
        branchSpec.Keys.Add(new KeySpec { Cell = new Cell(3, 0), KeyId = 0 });
        branchSpec.Doors.Add(new DoorSpec { Cell = new Cell(3, 2), KeyId = 0, RequiredCount = 1 });
        branchSpec.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(2, 1),
            Center = new Cell(2, 0),
            Level = 0,
        });
        var stBr = NewState(branchSpec);
        Dictionary<Cell, ulong> threatened = IntentMonitorKernel.ComputeA1ThreatenedResources(
            stBr.Grid, stBr.Spawn, stBr.Goal, stBr.TriggeredTargets, stBr.InitialFoodList, stBr.InitialKeyList, stBr.DoorList);
        Check(threatened.ContainsKey(new Cell(3, 0)),
            "Intent[must_a1_precollect]: 静态闭包识别被咽喉封住的钥匙 (3,0)");

        // 玩家可用身体先占住咽喉 (2,0) 再踩踏板 (2,1) 触发 A1，护洞后反而能后取钥匙 (3,0)（合法反例 CHEESE_FOUND）
        IntentCheckReport rBr = solver.CheckIntent(stBr, IntentKind.MustA1Precollect, 100_000);
        Check(rBr.Status == IntentCheckReport.CheeseFound
              && RouteReplay.Verify(stBr, rBr.CounterexampleRoute, true, -1, -1, out _),
            $"Intent[must_a1_precollect]: 咽喉可身体护洞绕过时抓到 CHEESE_FOUND (actual={rBr.Status}, {rBr.Reason})");

        // 严格正例：A1 直接埋住钥匙格 (3,0)（踏上 (3,0) 即取钥，不可能在不先取钥的情况下身体护洞）
        var directBurialSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 2), 12, 100, 2, 1);
        directBurialSpec.Obstacles.Add(new Cell(0, 0));
        directBurialSpec.Obstacles.Add(new Cell(4, 0));
        directBurialSpec.Obstacles.Add(new Cell(3, 1));
        directBurialSpec.Obstacles.Add(new Cell(4, 1));
        directBurialSpec.Obstacles.Add(new Cell(0, 2));
        directBurialSpec.Obstacles.Add(new Cell(1, 2));
        directBurialSpec.Keys.Add(new KeySpec { Cell = new Cell(3, 0), KeyId = 0 });
        directBurialSpec.Doors.Add(new DoorSpec { Cell = new Cell(3, 2), KeyId = 0, RequiredCount = 1 });
        directBurialSpec.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(2, 1),
            Center = new Cell(3, 0),
            Level = 0,
        });
        var stDirect = NewState(directBurialSpec);
        IntentCheckReport rDirect = solver.CheckIntent(stDirect, IntentKind.MustA1Precollect, 100_000);
        Check(rDirect.Status == IntentCheckReport.ProvenNecessary && rDirect.Exhaustive,
            $"Intent[must_a1_precollect]: A1 直接埋钥匙返回 PROVEN_NECESSARY (actual={rDirect.Status}, {rDirect.Reason})");

        // 反例：若踏板不在必经路上，可以绕开踏板直接拿钥匙通关 → CHEESE_FOUND
        var bypass = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 8, 100, 2, 1);
        bypass.Keys.Add(new KeySpec { Cell = new Cell(3, 0), KeyId = 0 });
        bypass.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 0, RequiredCount = 1 });
        bypass.TriggeredBlooms.Add(new TriggeredBloomSpec
        {
            Trigger = new Cell(0, 2),
            Center = new Cell(3, 0),
            Level = 0,
        });
        var stBp = NewState(bypass);
        IntentCheckReport rBp = solver.CheckIntent(stBp, IntentKind.MustA1Precollect, 100_000);
        Check(rBp.Status == IntentCheckReport.CheeseFound,
            $"Intent[must_a1_precollect]: 可不触发 A1 通关时返回 CHEESE_FOUND (actual={rBp.Status})");
    }

    private void TestIntentMustDelayedUnlock()
    {
        var solver = new ExactBfsSolver();

        // 静态初始重叠测试（g=0 时门已压在初始花丛上，无任何后续生长）：
        // MustLockedDoorBlock 会计入 g=0 静态挡花 -> PROVEN_NECESSARY；
        // MustDelayedUnlock 只计 step>=1 的动态生长挡花 -> CHEESE_FOUND！
        var staticSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 6, 100, 2, 0);
        for (int x = 0; x < 5; x++)
        {
            if (x != 1) staticSpec.Obstacles.Add(new Cell(x, 0));
            staticSpec.Obstacles.Add(new Cell(x, 2));
        }
        staticSpec.MechCenters.Add(new Cell(2, 1));
        staticSpec.MechInitialLevels.Add(0); // g=0 即覆盖 (2,1)，cap=0 不再生长
        staticSpec.Keys.Add(new KeySpec { Cell = new Cell(1, 0), KeyId = 0 });
        staticSpec.Doors.Add(new DoorSpec { Cell = new Cell(2, 1), KeyId = 0, RequiredCount = 1 });

        var stStatic = NewState(staticSpec);
        IntentCheckReport rOld = solver.CheckIntent(stStatic, IntentKind.MustLockedDoorBlock, 100_000);
        IntentCheckReport rNew = solver.CheckIntent(stStatic, IntentKind.MustDelayedUnlock, 100_000);
        Check(rOld.Status == IntentCheckReport.ProvenNecessary,
            $"Intent[must_delayed_unlock]: 静态 g=0 对比中 must_locked_door_block 为 PROVEN ({rOld.Status})");
        Check(rNew.Status == IntentCheckReport.CheeseFound,
            $"Intent[must_delayed_unlock]: 静态 g=0 无动态挡花时 must_delayed_unlock 为 CHEESE ({rNew.Status})");

        // 动态正例：门=(2,1) 不在 g=0 覆盖范围内，在 step=2 动态生长时才被花尝试占据
        var dynSpec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 6, 2, 2, 1);
        for (int x = 0; x < 5; x++)
        {
            if (x != 1) dynSpec.Obstacles.Add(new Cell(x, 0));
            dynSpec.Obstacles.Add(new Cell(x, 2));
        }
        dynSpec.MechCenters.Add(new Cell(2, 1));
        dynSpec.MechInitialLevels.Add(-1); // g=1 时才展开覆盖 (2,1)
        dynSpec.Keys.Add(new KeySpec { Cell = new Cell(1, 0), KeyId = 0 });
        dynSpec.Doors.Add(new DoorSpec { Cell = new Cell(2, 1), KeyId = 0, RequiredCount = 1 });

        var stDyn = NewState(dynSpec);
        IntentCheckReport rDyn = solver.CheckIntent(stDyn, IntentKind.MustDelayedUnlock, 100_000);
        Check(rDyn.Status == IntentCheckReport.ProvenNecessary && rDyn.Exhaustive,
            $"Intent[must_delayed_unlock]: 动态挡花正例返回 PROVEN_NECESSARY (actual={rDyn.Status}, {rDyn.Reason})");
    }
}
