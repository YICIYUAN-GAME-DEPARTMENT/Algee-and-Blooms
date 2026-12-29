using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Audit;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// 新机关 B（凋谢阻挡花丛）/ A1（一次性触发绽放花）/ C（钥匙与门）专项契约与回归测试：
///   - 本文件：B / A1 / C 定向规则测试、死局闭包、L8–L10 演示关端到端 A* 求解与重放；
///   - NewMechanicsTests.Differential.cs：小棋盘无剪枝穷举真值 vs ExactBfsSolver 随机差分与死局保守性校验。
/// 运行：godot --headless --path . res://tests/core/NewMechanicsTests.tscn
/// </summary>
public partial class NewMechanicsTests : Node
{
    private const string NoPathMessage = "无路可走… 重开吧";
    private const string OutOfReachMessage = "管道不够长啊… 摘不到蓝花也捡不到花瓣";

    private static readonly Cell[] Dirs =
    {
        new(-1, 0), new(1, 0), new(0, -1), new(0, 1),
    };

    private static readonly string[] DirChars = { "A", "D", "W", "S" };

    private int _passed;
    private int _failed;

    public override async void _Ready()
    {
        Node gm = GetNode("/root/GameManager");
        gm.Set("automation_run", true);

        TestWiltingBloom();
        TestTriggeredBloom();
        TestKeysAndDoors();
        TestDifferentialSuite();
        TestIntentMonitorSuite();
        TestHintAndCurrentStateSuite();
        await TestDemoLevelsAsync();

        GD.Print($"=== NewMechanicsTests: {_passed} checks passed, {_failed} failed ===");
        GetTree().Quit(_failed == 0 ? 0 : 1);
    }

    private void Check(bool condition, string name)
    {
        if (condition)
        {
            _passed++;
        }
        else
        {
            _failed++;
            GD.PushError("FAIL " + name);
        }
    }

    private static LevelSpec MakeSpec(int width, int height, Cell spawn, Cell goal,
        int maxLen, int interval, int gain, int cap)
    {
        var spec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = width,
            Height = height,
            Spawn = spawn,
            Goal = goal,
            InitialMaxLen = maxLen,
            GrowthInterval = interval,
            FoodLenGain = gain,
            MechanismCap = cap,
        };
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; x++)
            {
                spec.Floor.Add(new Cell(x, y));
            }
        }
        return spec;
    }

    private static RuleState NewState(LevelSpec spec, bool endOnDeadlock = true, bool suppressDeadlock = false)
    {
        var st = new RuleState();
        st.Setup(spec);
        st.SetEndOnDeadlock(endOnDeadlock);
        st.SuppressDeadlockChecks = suppressDeadlock;
        st.Start();
        return st;
    }

    private static bool ContainsCell(Godot.Collections.Array arr, Cell target)
    {
        Vector2I tv = new(target.X, target.Y);
        foreach (Variant v in arr)
        {
            if (v.AsVector2I() == tv)
            {
                return true;
            }
        }
        return false;
    }

    // ── 1. 机关 B（凋谢阻挡花丛）────────────────────────────────
    private void TestWiltingBloom()
    {
        // B1: 初始 lv >= 0 时，未凋谢 B 格阻挡常规花占格且可走；踩入发 Wilted，
        // 身体停留期间仍由身体护盾保护；截断离开后下次生长花丛长入。
        var spec = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 8, 2, 2, 1);
        spec.MechCenters.Add(new Cell(2, 1));
        spec.MechInitialLevels.Add(0);
        spec.WiltingCells.Add(new Cell(2, 1));

        var st = NewState(spec, suppressDeadlock: true);
        Check(!ContainsCell(st.GetClaimedCells(), new Cell(2, 1)), "B1: 开局未凋谢 B 格挡住 lv=0 常规花");

        RuleState.StepOutcome s1 = st.StepCore(new Cell(1, 0)); // (1,1)
        Check(s1.Accepted && !ContainsCell(st.GetWiltedCells(), new Cell(2, 1)), "B1: 未踩入前 B 格未凋谢");

        RuleState.StepOutcome s2 = st.StepCore(new Cell(1, 0)); // (2,1) 踩入 + 第 2 步生长
        bool sawWilted = false;
        foreach (RuleEvent ev in s2.Events)
        {
            if (ev.Kind == RuleEventKind.Wilted && ev.Cell.Equals(new Cell(2, 1))) sawWilted = true;
        }
        Check(sawWilted, "B1: 踏入 B 格触发 Wilted 事件");
        Check(ContainsCell(st.GetWiltedCells(), new Cell(2, 1)), "B1: B 格已标记凋谢");
        Check(!ContainsCell(st.GetClaimedCells(), new Cell(2, 1)), "B1: 身体仍停留在 B 格时由常规护盾保护");

        st.StepCore(new Cell(-1, 0)); // 截断撤回至 (1,1)
        st.StepCore(new Cell(0, -1)); // 第 4 步满级刷新
        Check(ContainsCell(st.GetClaimedCells(), new Cell(2, 1)), "B1: 离开后满级刷新，花丛长入已凋谢 B 格");

        // B2: 未凋谢 B 格挡住 A1 绽放；凋谢后再次触发（另一踏板）不再阻挡。
        var spec2 = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 10, 100, 2, 1);
        spec2.WiltingCells.Add(new Cell(3, 1));
        spec2.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(1, 0), Center = new Cell(3, 1), Level = 0 });
        var st2 = NewState(spec2, suppressDeadlock: true);
        st2.StepCore(new Cell(0, -1)); // (0,0)
        st2.StepCore(new Cell(1, 0));  // (1,0) 触发 A1，目标 (3,1) 被未凋谢 B 格挡住
        Check(!ContainsCell(st2.GetTriggeredClaimedCells(), new Cell(3, 1)), "B2: 未凋谢 B 格挡住 A1 绽放");

        // B3: ToSpec / ResetToSpec 往返保留 WiltingCells
        LevelSpec roundTrip = st.ToSpec();
        Check(roundTrip.WiltingCells.Count == 1 && roundTrip.WiltingCells[0].Equals(new Cell(2, 1)),
            "B3: ToSpec 保留 WiltingCells");
        st.ResetToSpec(roundTrip);
        Check(st.GetWiltedCells().Count == 0 && !ContainsCell(st.GetClaimedCells(), new Cell(2, 1)),
            "B3: ResetToSpec 重置凋谢状态与初始护盾");
    }

    // ── 2. 机关 A1（一次性触发绽放花）───────────────────────────
    private void TestTriggeredBloom()
    {
        // A1-1: 非生长步即时阻挡目标格并失效 _distCache，立刻触发死局
        var trap = MakeSpec(4, 3, new Cell(0, 1), new Cell(3, 1), 8, 100, 2, 1);
        trap.Obstacles.Add(new Cell(2, 0));
        trap.Obstacles.Add(new Cell(2, 2));
        trap.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(1, 1), Center = new Cell(2, 1), Level = 0 });
        var st = NewState(trap);
        Check(st.CheckDeadlock() == "", "A1-1: 触发前存在通往终点路径");
        RuleState.StepOutcome o = st.StepCore(new Cell(1, 0)); // (1,1) 触发封死 (2,1)
        Check(o.DeadlockMsg == NoPathMessage, "A1-1: 非生长步触发立刻封路判 NoPath");
        Check(ContainsCell(st.GetTriggeredClaimedCells(), new Cell(2, 1))
              && !ContainsCell(st.GetRegularClaimedCells(), new Cell(2, 1))
              && ContainsCell(st.GetClaimedCells(), new Cell(2, 1)),
            "A1-1: Regular/Triggered 分离且 Claimed 为并集");

        // A1-2: 触发瞬间被玩家身体占据的目标格跳过且以后永不补占
        var bodySkip = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 10, 100, 2, 1);
        bodySkip.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(2, 1), Center = new Cell(1, 1), Level = 0 });
        var st2 = NewState(bodySkip, suppressDeadlock: true);
        st2.StepCore(new Cell(1, 0)); // (1,1) 身体占住目标格
        st2.StepCore(new Cell(1, 0)); // (2,1) 踏板触发
        Check(!ContainsCell(st2.GetTriggeredClaimedCells(), new Cell(1, 1)), "A1-2: 触发瞬间身体占住的目标格跳过");
        st2.StepCore(new Cell(-1, 0)); // 截断到 (1,1)
        st2.StepCore(new Cell(-1, 0)); // 截断回 (0,1)，离开 (1,1)
        Check(!ContainsCell(st2.GetTriggeredClaimedCells(), new Cell(1, 1)), "A1-2: 离开后永不补占");

        // A1-3: 常规花丛长到未触发踏板 -> 边沿连锁 A1 -> 覆盖第二踏板触发二次连锁
        var chain = MakeSpec(6, 3, new Cell(0, 0), new Cell(5, 2), 10, 1, 2, 1);
        chain.MechCenters.Add(new Cell(2, 1));
        chain.MechInitialLevels.Add(-1); // 第 1 步生长到 lv=0 占领 (2,1)
        chain.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(2, 1), Center = new Cell(3, 1), Level = 0 });
        chain.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(3, 1), Center = new Cell(4, 1), Level = 0 });
        var st3 = NewState(chain, suppressDeadlock: true);
        RuleState.StepOutcome chOut = st3.StepCore(new Cell(1, 0));
        int triggerEvents = 0;
        foreach (RuleEvent ev in chOut.Events)
        {
            if (ev.Kind == RuleEventKind.TriggeredBloom) triggerEvents++;
        }
        Check(triggerEvents == 2, $"A1-3: 常规生长边沿连锁触发 2 组 A1（实际 {triggerEvents}）");
        Check(ContainsCell(st3.GetRegularClaimedCells(), new Cell(2, 1))
              && ContainsCell(st3.GetTriggeredClaimedCells(), new Cell(3, 1))
              && ContainsCell(st3.GetTriggeredClaimedCells(), new Cell(4, 1)),
            "A1-3: 常规花与两段连锁 A1 占格正确");

        // A1-4: 保护格不变式：不覆盖 Spawn / Goal / 障碍 / 锁定门
        var protect = MakeSpec(5, 3, new Cell(0, 1), new Cell(2, 1), 10, 100, 2, 1);
        protect.Obstacles.Add(new Cell(1, 0));
        protect.Doors.Add(new DoorSpec { Cell = new Cell(1, 2), KeyId = 1, RequiredCount = 1 });
        protect.Keys.Add(new KeySpec { Cell = new Cell(4, 0), KeyId = 1 });
        protect.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(0, 0), Center = new Cell(1, 1), Level = 1 });
        var st4 = NewState(protect, suppressDeadlock: true);
        st4.StepCore(new Cell(0, -1)); // 踏入 (0,0) 触发
        Check(!ContainsCell(st4.GetTriggeredClaimedCells(), new Cell(0, 1))
              && !ContainsCell(st4.GetTriggeredClaimedCells(), new Cell(2, 1))
              && !ContainsCell(st4.GetTriggeredClaimedCells(), new Cell(1, 0))
              && !ContainsCell(st4.GetTriggeredClaimedCells(), new Cell(1, 2)),
            "A1-4: A1 不覆盖 Spawn/Goal/障碍/锁定门");
    }

    // ── 3. 机关 C（钥匙与门）────────────────────────────────────
    private void TestKeysAndDoors()
    {
        // C1: 多钥匙门 (required=2) 与 ALL 门 (required=0)
        var spec = MakeSpec(6, 3, new Cell(0, 1), new Cell(5, 1), 12, 2, 2, 1);
        spec.Obstacles.Add(new Cell(3, 0));
        spec.Obstacles.Add(new Cell(3, 2));
        spec.Keys.Add(new KeySpec { Cell = new Cell(1, 0), KeyId = 1 });
        spec.Keys.Add(new KeySpec { Cell = new Cell(2, 0), KeyId = 1 });
        spec.Keys.Add(new KeySpec { Cell = new Cell(1, 2), KeyId = 2 });
        spec.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 1, RequiredCount = 2 });
        spec.Doors.Add(new DoorSpec { Cell = new Cell(4, 1), KeyId = 2, RequiredCount = 0 });
        spec.MechCenters.Add(new Cell(3, 1));
        spec.MechInitialLevels.Add(0); // lv=0 试图盖门 (3,1)

        var st = NewState(spec, suppressDeadlock: true);
        Check(st.GetDoorRequiredCount(0) == 2 && st.GetDoorRequiredCount(1) == 1, "C1: 门所需钥匙数解析正确（含 ALL=0）");
        Check(!st.IsDoorUnlocked(0) && !st.IsDoorUnlocked(1), "C1: 开局两扇门均锁定");
        Check(!ContainsCell(st.GetRegularClaimedCells(), new Cell(3, 1)), "C1: 锁定门阻挡常规花覆盖");
        Check(st.CheckDeadlock() == "", "C1: 门锁着但钥匙可达，不判死局");

        st.StepCore(new Cell(0, -1)); // (0,0)
        st.StepCore(new Cell(1, 0));  // (1,0) 拾取 key1 #1 + 生长
        Check(st.GetCollectedKeyCount(1) == 1 && !st.IsDoorUnlocked(0), "C1: 仅 1 把 key1 未解锁 2 钥匙门");
        Check(!ContainsCell(st.GetRegularClaimedCells(), new Cell(3, 1)), "C1: 未解锁门继续阻挡常规花");

        st.StepCore(new Cell(1, 0));  // (2,0) 拾取 key1 #2 -> 解锁门 (3,1)
        Check(st.IsDoorUnlocked(0) && !st.IsDoorUnlocked(1), "C1: 集齐 2 把 key1 解锁门 0");
        st.StepCore(new Cell(-1, 0)); // 第 4 步满级刷新，已解锁门 (3,1) 被花长入
        Check(ContainsCell(st.GetRegularClaimedCells(), new Cell(3, 1)), "C1: 解锁后的门在下次刷新可被常规花覆盖");

        // C2: 钥匙被常规花覆盖后无法拾取，且门锁死导致死局 NoPath
        var deadKey = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 10, 1, 2, 1);
        deadKey.Obstacles.Add(new Cell(3, 0));
        deadKey.Obstacles.Add(new Cell(3, 2));
        deadKey.Keys.Add(new KeySpec { Cell = new Cell(2, 0), KeyId = 0 });
        deadKey.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 0, RequiredCount = 1 });
        deadKey.MechCenters.Add(new Cell(2, 0));
        deadKey.MechInitialLevels.Add(-1); // 第 1 步生长封死钥匙
        var st2 = NewState(deadKey);
        RuleState.StepOutcome deadOut = st2.StepCore(new Cell(0, -1)); // (0,0)
        Check(deadOut.DeadlockMsg == NoPathMessage, "C2: 钥匙被花封死导致门永不可开 -> NoPath");

        // C3: 满身长钥匙门闭包：钥匙与门后终点均在 L-1 步内 -> 不判死局；钥匙超出 L-1 步 -> OutOfReach
        var reachOk = MakeSpec(5, 3, new Cell(0, 1), new Cell(4, 1), 5, 100, 2, 1);
        reachOk.Obstacles.Add(new Cell(3, 0));
        reachOk.Obstacles.Add(new Cell(3, 2));
        reachOk.Keys.Add(new KeySpec { Cell = new Cell(1, 0), KeyId = 0 }); // 距 S=2 <= 4
        reachOk.Doors.Add(new DoorSpec { Cell = new Cell(3, 1), KeyId = 0, RequiredCount = 1 });
        var st3 = NewState(reachOk);
        Check(st3.CheckDeadlock() == "", "C3: 满身长闭包：钥匙与门后终点均在 L-1 内时不误判死局");

        var reachBad = MakeSpec(6, 3, new Cell(0, 1), new Cell(5, 1), 4, 100, 2, 1);
        reachBad.Obstacles.Add(new Cell(4, 0));
        reachBad.Obstacles.Add(new Cell(4, 2));
        reachBad.Keys.Add(new KeySpec { Cell = new Cell(4, 0) + new Cell(-1, 0), KeyId = 0 }); // (3,0) 距 S=4 > 3
        reachBad.Doors.Add(new DoorSpec { Cell = new Cell(4, 1), KeyId = 0, RequiredCount = 1 });
        var st4 = NewState(reachBad);
        st4.StepCore(new Cell(1, 0));
        st4.StepCore(new Cell(1, 0));
        RuleState.StepOutcome oob = st4.StepCore(new Cell(1, 0)); // len=4 == maxLen
        Check(oob.DeadlockMsg == OutOfReachMessage, "C3: 满身长闭包：钥匙超出 L-1 且无其他可达食物 -> OutOfReach");
    }

    // ── 4. 手编演示关 L8–L13 端到端求解、黄金路线与重放 ──────────────
    private async Task TestDemoLevelsAsync()
    {
        string[] paths =
        {
            "res://Scenes/Levels/Level_08_ItsRoad.tscn",
            "res://Scenes/Levels/Level_09_WhyCant.tscn",
            "res://Scenes/Levels/Level_10_TriggeredBloomPair.tscn",
            "res://Scenes/Levels/Level_11_ContiningExplode.tscn",
            "res://Scenes/Levels/Level_12_Door&Keys.tscn",
            "res://Scenes/Levels/Level_13_DooooorS.tscn",
        };
        foreach (string path in paths)
        {
            PackedScene packed = GD.Load<PackedScene>(path);
            Check(packed != null, $"演示关可加载: {path}");
            if (packed == null) continue;

            Node level = packed.Instantiate();
            level.Set("story_start", "");
            level.Set("story_win", "");
            level.Set("story_fail", "");
            int levelId = level.Get("level_id").AsInt32();
            AddChild(level);
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);

            GodotObject st = level.Get("state").AsGodotObject();
            Check(st != null, $"演示关构建 LevelState: {path}");
            if (st != null)
            {
                string witnessPath = $"res://tests/fixtures/witnesses/level_{levelId:00}.json";
                if (FileAccess.FileExists(witnessPath))
                {
                    string wJson = FileAccess.GetFileAsString(witnessPath);
                    Variant parsed = Json.ParseString(wJson);
                    if (parsed.VariantType == Variant.Type.Dictionary)
                    {
                        Godot.Collections.Dictionary wd = parsed.AsGodotDictionary();
                        string wRoute = wd["route"].AsString();
                        int wSteps = wd["steps"].AsInt32();
                        st.Call("start");
                        bool wOk = wRoute.Length == wSteps;
                        for (int i = 0; wOk && i < wRoute.Length; i++)
                        {
                            GodotObject wr = st.Call("step", DirVec(wRoute[i])).AsGodotObject();
                            bool wAcc = wr.Get("accepted").AsBool();
                            bool wWon = wr.Get("won").AsBool();
                            string wDl = wr.Get("deadlock_msg").AsString();
                            if (!wAcc || (wDl.Length > 0 && !wWon))
                            {
                                wOk = false;
                            }
                        }
                        Vector2I wHead = st.Get("head").AsVector2I();
                        Vector2I wGoal = st.Get("goal_cell").AsVector2I();
                        Check(wOk && wHead == wGoal, $"演示关黄金路线重放通关: L{levelId} ({witnessPath})");
                        st.Call("start");
                    }
                }
                Godot.Collections.Dictionary solved = st.Call("solve_astar", 6_000_000, "").AsGodotDictionary();
                string status = solved["status"].AsString();
                string route = solved["route"].AsString();
                int steps = solved["steps"].AsInt32();
                if (path.Contains("Level_10_TriggeredBloomPair"))
                {
                    Godot.Collections.Array p0 = st.Call("get_triggered_preview_cells", 0).AsGodotArray();
                    Check(p0.Count > 0, $"演示关 A1 预览格就绪: {path}");
                }
                Check(status == "SOLVABLE" && route.Length == steps && steps > 0,
                    $"演示关 A* 可解: {path} status={status} steps={steps}");
                if (status == "SOLVABLE")
                {
                    st.Call("start");
                    bool ok = true;
                    for (int i = 0; i < route.Length; i++)
                    {
                        Vector2I dir = DirVec(route[i]);
                        GodotObject res = st.Call("step", dir).AsGodotObject();
                        bool accepted = res.Get("accepted").AsBool();
                        bool won = res.Get("won").AsBool();
                        string dl = res.Get("deadlock_msg").AsString();
                        if (!accepted || (dl.Length > 0 && !won))
                        {
                            ok = false;
                            break;
                        }
                    }
                    Vector2I head = st.Get("head").AsVector2I();
                    Vector2I goal = st.Get("goal_cell").AsVector2I();
                    Check(ok && head == goal, $"演示关路线重放通关: {path}");
                }
            }

            RemoveChild(level);
            level.Free();
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
        }
    }

    private static Vector2I DirVec(char ch)
    {
        return ch switch
        {
            'A' => Vector2I.Left,
            'D' => Vector2I.Right,
            'W' => Vector2I.Up,
            'S' => Vector2I.Down,
            _ => Vector2I.Zero,
        };
    }
}
