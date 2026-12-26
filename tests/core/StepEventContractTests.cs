using System;
using System.Collections.Generic;
using System.Text;
using Godot;
using Growth.Algorithms;

namespace Growth.Tests;

/// <summary>
/// StepResult 有序规则事件专项契约：普通移动、截断、吃食、生长（有/无新增格）、胜利、死局、
/// 生长+死局、生长+胜利的事件顺序与载荷；旧字段由事件流派生；拒绝/已结束空事件；
/// RuleState.Step(Vector2I) 的 Godot 字典 events 与 StepCore 固定种子随机对拍。
/// 运行：godot --headless --path . tests/core/StepEventContractTests.tscn
/// </summary>
public partial class StepEventContractTests : Node
{
    private const string NoPathMessage = "无路可走… 重开吧";
    private const string OutOfReachMessage = "管道不够长啊… 摘不到蓝花也捡不到花瓣";

    private static readonly string[] OldKeys =
    {
        "accepted", "truncated", "ate_food", "food_cell", "grew", "won", "deadlock_msg",
        "added_mech_cells", "trail", "max_len", "steps", "finished",
    };

    private static readonly (int Dx, int Dy)[] Dirs = { (-1, 0), (1, 0), (0, -1), (0, 1) };

    private int _passed;
    private int _failed;

    public override void _Ready()
    {
        TestMoveAndReject();
        TestTruncation();
        TestFoodEaten();
        TestGrowthEvents();
        TestWinAndGrowthWin();
        TestDeadlockAndGrowthDeadlock();
        TestNewMechanicEvents();
        TestLevelStateEventBoundary();
        TestGodotDictionaryMatchesCore();

        GD.Print($"=== StepEventContractTests: {_passed} checks passed, {_failed} failed ===");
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

    // ── 测试棋盘 ─────────────────────────────────────────────
    private static LevelSpec MakeSpec(int width, int height, Cell spawn, Cell goal, int maxLen, int interval, int gain, int cap,
        IEnumerable<Cell> foods = null, IEnumerable<Cell> obstacles = null,
        IEnumerable<Cell> mechCenters = null, IEnumerable<int> mechLevels = null)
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
        if (foods != null) spec.Foods.AddRange(foods);
        if (obstacles != null) spec.Obstacles.AddRange(obstacles);
        if (mechCenters != null) spec.MechCenters.AddRange(mechCenters);
        if (mechLevels != null) spec.MechInitialLevels.AddRange(mechLevels);
        return spec;
    }

    private static RuleState NewState(LevelSpec spec, bool enableShield = true, bool endOnDeadlock = true,
        bool suppressPathCheck = false, bool suppressDeadlockChecks = false)
    {
        var st = new RuleState();
        st.Setup(spec);
        st.EnableShield = enableShield;
        st.SetEndOnDeadlock(endOnDeadlock);
        st.SuppressPathCheck = suppressPathCheck;
        st.SuppressDeadlockChecks = suppressDeadlockChecks;
        st.Start();
        return st;
    }

    private static LevelSpec MakeTrapSpec()
    {
        return MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 2), 9, 1, 2, 1,
            mechCenters: new[] { new Cell(1, 1) }, mechLevels: new[] { 0 });
    }

    // ── 断言辅助 ─────────────────────────────────────────────
    private static string KindName(RuleEventKind kind)
    {
        return kind switch
        {
            RuleEventKind.Moved => "moved",
            RuleEventKind.Truncated => "truncated",
            RuleEventKind.FoodEaten => "food_eaten",
            RuleEventKind.Wilted => "wilted",
            RuleEventKind.TriggeredBloom => "triggered_bloom",
            RuleEventKind.KeyCollected => "key_collected",
            RuleEventKind.Grew => "grew",
            RuleEventKind.Won => "won",
            RuleEventKind.Deadlocked => "deadlocked",
            _ => "unknown",
        };
    }

    private static string KindNames(IReadOnlyList<RuleEvent> events)
    {
        var sb = new StringBuilder();
        if (events == null) return "<null>";
        for (int i = 0; i < events.Count; i++)
        {
            if (i > 0) sb.Append(',');
            sb.Append(KindName(events[i].Kind));
        }
        return sb.ToString();
    }

    private static bool SameCells(List<Cell> a, List<Cell> b)
    {
        if (a == null || b == null) return a == b;
        if (a.Count != b.Count) return false;
        for (int i = 0; i < a.Count; i++)
        {
            if (!a[i].Equals(b[i])) return false;
        }
        return true;
    }

    private void CheckKinds(RuleState.StepOutcome outcome, string name, params RuleEventKind[] expected)
    {
        bool ok = outcome.Events != null && outcome.Events.Count == expected.Length;
        if (ok)
        {
            for (int i = 0; i < expected.Length; i++) ok &= outcome.Events[i].Kind == expected[i];
        }
        var expectedText = new StringBuilder();
        for (int i = 0; i < expected.Length; i++)
        {
            if (i > 0) expectedText.Append(',');
            expectedText.Append(KindName(expected[i]));
        }
        Check(ok, $"{name}: 事件顺序应为 [{expectedText}]，实际 [{KindNames(outcome.Events)}]");
    }

    /// <summary>顺序/唯一性契约 + StepOutcome 旧字段由同一事件流派生（测试独立复算）。</summary>
    private void CheckOutcomeInvariants(RuleState.StepOutcome o, string name)
    {
        bool orderOk = o.Events != null;
        bool accepted = false, truncated = false, ate = false, grew = false, won = false;
        Cell food = Cell.Zero;
        string msg = "";
        List<Cell> added = null;
        int moveCount = 0, foodCount = 0, growCount = 0, terminalCount = 0;
        if (o.Events != null)
        {
            for (int i = 0; i < o.Events.Count; i++)
            {
                RuleEvent ev = o.Events[i];
                switch (ev.Kind)
                {
                    case RuleEventKind.Moved:
                        if (i != 0 || moveCount != 0) orderOk = false;
                        accepted = true; moveCount++;
                        break;
                    case RuleEventKind.Truncated:
                        if (i != 0 || moveCount != 0) orderOk = false;
                        accepted = true; truncated = true; moveCount++;
                        break;
                    case RuleEventKind.FoodEaten:
                        if (moveCount != 1 || foodCount != 0 || terminalCount != 0) orderOk = false;
                        ate = true; food = ev.Cell; foodCount++;
                        break;
                    case RuleEventKind.Wilted:
                        if (moveCount != 1 || growCount != 0 || terminalCount != 0) orderOk = false;
                        break;
                    case RuleEventKind.TriggeredBloom:
                        if (moveCount != 1 || terminalCount != 0 || ev.AddedMechCells == null) orderOk = false;
                        break;
                    case RuleEventKind.KeyCollected:
                        if (moveCount != 1 || growCount != 0 || terminalCount != 0 || ev.AddedMechCells == null) orderOk = false;
                        break;
                    case RuleEventKind.Grew:
                        if (moveCount != 1 || growCount != 0 || terminalCount != 0) orderOk = false;
                        grew = true; added = ev.AddedMechCells; growCount++;
                        if (added == null) orderOk = false;
                        break;
                    case RuleEventKind.Won:
                        if (moveCount != 1 || terminalCount != 0) orderOk = false;
                        won = true; terminalCount++;
                        break;
                    case RuleEventKind.Deadlocked:
                        if (moveCount != 1 || terminalCount != 0 || string.IsNullOrEmpty(ev.Message)) orderOk = false;
                        msg = ev.Message ?? ""; terminalCount++;
                        break;
                    default:
                        orderOk = false;
                        break;
                }
                if (terminalCount > 0 && i != o.Events.Count - 1) orderOk = false;
            }
            if (moveCount > 1 || foodCount > 1 || growCount > 1 || terminalCount > 1) orderOk = false;
        }
        Check(orderOk, name + ": 事件顺序合法且每类至多一次");

        bool fieldsOk = o.Accepted == accepted && o.Truncated == truncated && o.AteFood == ate
            && o.FoodCell.Equals(food) && o.Grew == grew && o.Won == won
            && (o.DeadlockMsg ?? "") == msg && SameCells(o.AddedMechCells, added);
        Check(fieldsOk, name + ": StepOutcome 旧字段全部由事件流派生一致");
        if (o.Events != null && o.Events.Count == 0)
        {
            Check(!o.Accepted && !o.Truncated && !o.AteFood && !o.Grew && !o.Won
                  && o.FoodCell.Equals(Cell.Zero) && o.DeadlockMsg == "" && o.AddedMechCells == null,
                name + ": 空事件对应旧字段默认值");
        }
    }

    private static string EventText(IReadOnlyList<RuleEvent> events)
    {
        var sb = new StringBuilder();
        if (events == null) return "";
        foreach (RuleEvent ev in events)
        {
            sb.Append(KindName(ev.Kind)).Append('|');
            switch (ev.Kind)
            {
                case RuleEventKind.Moved:
                case RuleEventKind.Truncated:
                case RuleEventKind.FoodEaten:
                case RuleEventKind.Wilted:
                    sb.Append(ev.Cell.X).Append(',').Append(ev.Cell.Y);
                    break;
                case RuleEventKind.TriggeredBloom:
                case RuleEventKind.KeyCollected:
                    sb.Append(ev.Cell.X).Append(',').Append(ev.Cell.Y).Append(':');
                    if (ev.AddedMechCells != null)
                    {
                        for (int i = 0; i < ev.AddedMechCells.Count; i++)
                        {
                            if (i > 0) sb.Append(',');
                            sb.Append(ev.AddedMechCells[i].X).Append(':').Append(ev.AddedMechCells[i].Y);
                        }
                    }
                    break;
                case RuleEventKind.Grew:
                    if (ev.AddedMechCells != null)
                    {
                        for (int i = 0; i < ev.AddedMechCells.Count; i++)
                        {
                            if (i > 0) sb.Append(',');
                            sb.Append(ev.AddedMechCells[i].X).Append(':').Append(ev.AddedMechCells[i].Y);
                        }
                    }
                    break;
                case RuleEventKind.Deadlocked:
                    sb.Append(ev.Message ?? "");
                    break;
            }
            sb.Append(';');
        }
        return sb.ToString();
    }

    private static string DictEventText(Godot.Collections.Array events)
    {
        var sb = new StringBuilder();
        foreach (Variant item in events)
        {
            Godot.Collections.Dictionary d = item.AsGodotDictionary();
            string kind = d["kind"].AsString();
            sb.Append(kind).Append('|');
            switch (kind)
            {
                case "moved":
                case "truncated":
                case "food_eaten":
                case "wilted":
                    Vector2I cell = d["cell"].AsVector2I();
                    sb.Append(cell.X).Append(',').Append(cell.Y);
                    break;
                case "triggered_bloom":
                    Vector2I tCell = d["cell"].AsVector2I();
                    sb.Append(tCell.X).Append(',').Append(tCell.Y).Append(':');
                    Godot.Collections.Array tAdded = d["added_mech_cells"].AsGodotArray();
                    for (int i = 0; i < tAdded.Count; i++)
                    {
                        if (i > 0) sb.Append(',');
                        Vector2I c = tAdded[i].AsVector2I();
                        sb.Append(c.X).Append(':').Append(c.Y);
                    }
                    break;
                case "key_collected":
                    Vector2I kCell = d["cell"].AsVector2I();
                    sb.Append(kCell.X).Append(',').Append(kCell.Y).Append(':');
                    Godot.Collections.Array unlocked = d["unlocked_doors"].AsGodotArray();
                    for (int i = 0; i < unlocked.Count; i++)
                    {
                        if (i > 0) sb.Append(',');
                        Vector2I c = unlocked[i].AsVector2I();
                        sb.Append(c.X).Append(':').Append(c.Y);
                    }
                    break;
                case "grew":
                    Godot.Collections.Array added = d["added_mech_cells"].AsGodotArray();
                    for (int i = 0; i < added.Count; i++)
                    {
                        if (i > 0) sb.Append(',');
                        Vector2I c = added[i].AsVector2I();
                        sb.Append(c.X).Append(':').Append(c.Y);
                    }
                    break;
                case "deadlocked":
                    sb.Append(d["message"].AsString());
                    break;
            }
            sb.Append(';');
        }
        return sb.ToString();
    }

    private void CheckStepEventDictShape(Godot.Collections.Array events, string name)
    {
        bool ok = true;
        foreach (Variant item in events)
        {
            if (item.VariantType != Variant.Type.Dictionary) { ok = false; continue; }
            Godot.Collections.Dictionary d = item.AsGodotDictionary();
            if (!d.ContainsKey("kind")) { ok = false; continue; }
            string kind = d["kind"].AsString();
            switch (kind)
            {
                case "moved":
                case "truncated":
                case "food_eaten":
                case "wilted":
                    ok &= d.Count == 2 && d.ContainsKey("cell") && d["cell"].VariantType == Variant.Type.Vector2I;
                    break;
                case "triggered_bloom":
                    ok &= d.Count == 3 && d.ContainsKey("cell") && d["cell"].VariantType == Variant.Type.Vector2I
                          && d.ContainsKey("added_mech_cells") && d["added_mech_cells"].VariantType == Variant.Type.Array;
                    break;
                case "key_collected":
                    ok &= d.Count == 3 && d.ContainsKey("cell") && d["cell"].VariantType == Variant.Type.Vector2I
                          && d.ContainsKey("unlocked_doors") && d["unlocked_doors"].VariantType == Variant.Type.Array;
                    break;
                case "grew":
                    ok &= d.Count == 2 && d.ContainsKey("added_mech_cells")
                          && d["added_mech_cells"].VariantType == Variant.Type.Array;
                    break;
                case "won":
                    ok &= d.Count == 1;
                    break;
                case "deadlocked":
                    ok &= d.Count == 2 && d.ContainsKey("message") && d["message"].VariantType == Variant.Type.String;
                    break;
                default:
                    ok = false;
                    break;
            }
        }
        Check(ok, name + ": 事件字典 kind 为稳定 snake_case 且载荷键/类型正确");
    }

    private void CheckStepDictContract(Godot.Collections.Dictionary res, string name, int expectedCount)
    {
        bool allOld = true;
        foreach (string key in OldKeys) allOld &= res.ContainsKey(key);
        Check(allOld && res.ContainsKey("events") && res.Count == expectedCount,
            name + ": 旧 12 字段 + events 齐全且无多余键");
        Check(res["events"].VariantType == Variant.Type.Array, name + ": events 是 Array");
        CheckStepEventDictShape(res["events"].AsGodotArray(), name);
    }

    private void CheckStepDictMatchesOutcome(RuleState.StepOutcome expected, Godot.Collections.Dictionary res, string name)
    {
        Godot.Collections.Array events = res["events"].AsGodotArray();
        Check(EventText(expected.Events) == DictEventText(events), name + ": Step 字典 events 与 StepCore 事件顺序/载荷一致");
        bool oldOk = res["accepted"].AsBool() == expected.Accepted
            && res["truncated"].AsBool() == expected.Truncated
            && res["ate_food"].AsBool() == expected.AteFood
            && res["food_cell"].AsVector2I() == new Vector2I(expected.FoodCell.X, expected.FoodCell.Y)
            && res["grew"].AsBool() == expected.Grew
            && res["won"].AsBool() == expected.Won
            && res["deadlock_msg"].AsString() == (expected.DeadlockMsg ?? "");
        Godot.Collections.Array added = res["added_mech_cells"].AsGodotArray();
        int expectedAddedCount = expected.AddedMechCells?.Count ?? 0;
        oldOk &= added.Count == expectedAddedCount;
        if (oldOk && expected.AddedMechCells != null)
        {
            for (int i = 0; i < expected.AddedMechCells.Count; i++)
            {
                Vector2I c = added[i].AsVector2I();
                oldOk &= c == new Vector2I(expected.AddedMechCells[i].X, expected.AddedMechCells[i].Y);
            }
        }
        Check(oldOk, name + ": Step 字典旧字段与 StepCore 旧字段一致");
    }

    private void CheckStepDictKinds(Godot.Collections.Dictionary res, string name, params string[] expected)
    {
        Godot.Collections.Array events = res["events"].AsGodotArray();
        var sb = new StringBuilder();
        for (int i = 0; i < expected.Length; i++)
        {
            if (i > 0) sb.Append(',');
            sb.Append(expected[i]);
        }
        var actual = new StringBuilder();
        for (int i = 0; i < events.Count; i++)
        {
            if (i > 0) actual.Append(',');
            actual.Append(events[i].AsGodotDictionary()["kind"].AsString());
        }
        Check(actual.ToString() == sb.ToString(), $"{name}: events kind 顺序应为 [{sb}]，实际 [{actual}]");
    }

    // ── 1. 普通移动 / 拒绝 ─────────────────────────────────────
    private void TestMoveAndReject()
    {
        var spec = MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 2), 3, 100, 2, 0);
        var st = NewState(spec);
        RuleState.StepOutcome moved = st.StepCore(new Cell(1, 0));
        CheckKinds(moved, "普通移动", RuleEventKind.Moved);
        CheckOutcomeInvariants(moved, "普通移动");
        Check(moved.Events[0].Cell.Equals(new Cell(1, 0)), "普通移动: Moved 载荷=新头部");
        Check(moved.Accepted && !moved.Truncated && !moved.AteFood && !moved.Grew && !moved.Won
              && moved.DeadlockMsg == "" && moved.AddedMechCells == null && moved.FoodCell.Equals(Cell.Zero),
            "普通移动: 旧字段语义");

        RuleState.StepOutcome rejected = st.StepCore(new Cell(0, -1));
        CheckKinds(rejected, "越界拒绝", Array.Empty<RuleEventKind>());
        CheckOutcomeInvariants(rejected, "越界拒绝");
        Check(!rejected.Accepted && rejected.FoodCell.Equals(Cell.Zero) && rejected.AddedMechCells == null
              && st.GetSteps() == 1 && st.GetTrail().Count == 2, "越界拒绝: 空事件且不改状态");

        var dictState = NewState(spec);
        Godot.Collections.Dictionary res = dictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(res, "Step 字典普通移动", 13);
        CheckStepDictMatchesOutcome(moved, res, "普通移动");
        CheckStepDictKinds(res, "Step 字典普通移动", "moved");
        Godot.Collections.Dictionary rej = dictState.Step(new Vector2I(0, -1));
        CheckStepDictContract(rej, "Step 字典拒绝", 13);
        CheckStepDictKinds(rej, "Step 字典拒绝");
        Check(!rej["accepted"].AsBool() && rej["events"].AsGodotArray().Count == 0
              && rej["steps"].AsInt32() == 1 && rej["deadlock_msg"].AsString() == "",
            "Step 字典拒绝: 空 events 且旧字段默认");
    }

    // ── 2. 截断 ────────────────────────────────────────────────
    private void TestTruncation()
    {
        var spec = MakeSpec(4, 4, new Cell(0, 0), new Cell(3, 3), 5, 100, 2, 0);
        var st = NewState(spec);
        st.StepCore(new Cell(1, 0));
        st.StepCore(new Cell(1, 0));
        RuleState.StepOutcome o = st.StepCore(new Cell(-1, 0));
        CheckKinds(o, "截断", RuleEventKind.Truncated);
        CheckOutcomeInvariants(o, "截断");
        Check(o.Events[0].Cell.Equals(new Cell(1, 0)), "截断: Truncated 载荷=新头部");
        Check(o.Accepted && o.Truncated && !o.AteFood && !o.Grew && !o.Won && o.DeadlockMsg == ""
              && o.AddedMechCells == null && st.GetTrail().Count == 2 && st.GetSteps() == 3 && st.GetMaxLen() == 5,
            "截断: 旧字段/轨迹/步数/最大长度");

        var dictState = NewState(spec);
        dictState.StepCore(new Cell(1, 0));
        dictState.StepCore(new Cell(1, 0));
        Godot.Collections.Dictionary res = dictState.Step(new Vector2I(-1, 0));
        CheckStepDictContract(res, "Step 字典截断", 13);
        CheckStepDictMatchesOutcome(o, res, "截断");
        CheckStepDictKinds(res, "Step 字典截断", "truncated");
    }

    // ── 3. 吃食 ────────────────────────────────────────────────
    private void TestFoodEaten()
    {
        var spec = MakeSpec(4, 4, new Cell(0, 0), new Cell(3, 3), 3, 100, 2, 0,
            foods: new[] { new Cell(1, 0) });
        var st = NewState(spec);
        RuleState.StepOutcome o = st.StepCore(new Cell(1, 0));
        CheckKinds(o, "吃食", RuleEventKind.Moved, RuleEventKind.FoodEaten);
        CheckOutcomeInvariants(o, "吃食");
        Check(o.Events[0].Cell.Equals(new Cell(1, 0)) && o.Events[1].Cell.Equals(new Cell(1, 0)),
            "吃食: Moved/FoodEaten 载荷同为该格");
        Check(o.Accepted && o.AteFood && o.FoodCell.Equals(new Cell(1, 0)) && !o.Grew && !o.Won
              && o.DeadlockMsg == "" && o.AddedMechCells == null
              && st.GetMaxLen() == 5 && st.GetSteps() == 1 && st.GetTrail().Count == 2,
            "吃食: 旧字段/身长增益/轨迹");

        var dictState = NewState(spec);
        Godot.Collections.Dictionary res = dictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(res, "Step 字典吃食", 13);
        CheckStepDictMatchesOutcome(o, res, "吃食");
        CheckStepDictKinds(res, "Step 字典吃食", "moved", "food_eaten");
        Godot.Collections.Dictionary foodEv = res["events"].AsGodotArray()[1].AsGodotDictionary();
        Check(foodEv["cell"].AsVector2I() == new Vector2I(1, 0), "吃食: Step 字典 food_eaten.cell 载荷");
    }

    // ── 4. 生长：有/无新增格 ──────────────────────────────────
    private void TestGrowthEvents()
    {
        var noNewSpec = MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 2), 9, 1, 2, 0);
        var st = NewState(noNewSpec);
        RuleState.StepOutcome emptyGrow = st.StepCore(new Cell(1, 0));
        CheckKinds(emptyGrow, "生长（无新增格）", RuleEventKind.Moved, RuleEventKind.Grew);
        CheckOutcomeInvariants(emptyGrow, "生长（无新增格）");
        Check(emptyGrow.Grew && emptyGrow.AddedMechCells != null && emptyGrow.AddedMechCells.Count == 0
              && emptyGrow.Events[1].AddedMechCells != null && emptyGrow.Events[1].AddedMechCells.Count == 0
              && !emptyGrow.Won && emptyGrow.DeadlockMsg == "",
            "生长（无新增格）: 仍发 Grew，载荷为空列表而非 null");
        var dictState = NewState(noNewSpec);
        Godot.Collections.Dictionary res = dictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(res, "Step 字典生长无新格", 13);
        CheckStepDictMatchesOutcome(emptyGrow, res, "生长无新格");
        CheckStepDictKinds(res, "Step 字典生长无新格", "moved", "grew");
        Godot.Collections.Dictionary growEv = res["events"].AsGodotArray()[1].AsGodotDictionary();
        Check(growEv["added_mech_cells"].AsGodotArray().Count == 0, "Step 字典生长: added_mech_cells=[] 存在");

        var trapSpec = MakeTrapSpec();
        var trapState = NewState(trapSpec, suppressDeadlockChecks: true);
        RuleState.StepOutcome newCells = trapState.StepCore(new Cell(1, 0));
        CheckKinds(newCells, "生长（有新增格）", RuleEventKind.Moved, RuleEventKind.Grew);
        CheckOutcomeInvariants(newCells, "生长（有新增格）");
        Check(newCells.Grew && newCells.AddedMechCells != null && newCells.AddedMechCells.Count == 3
              && SameCells(newCells.AddedMechCells, newCells.Events[1].AddedMechCells)
              && !newCells.Won && newCells.DeadlockMsg == "",
            "生长（有新增格）: Grew 载荷=3 个新增占格且与旧字段一致");
        var dictTrap = NewState(trapSpec, suppressDeadlockChecks: true);
        Godot.Collections.Dictionary trapRes = dictTrap.Step(new Vector2I(1, 0));
        CheckStepDictContract(trapRes, "Step 字典生长有新格", 13);
        CheckStepDictMatchesOutcome(newCells, trapRes, "生长有新格");
        CheckStepDictKinds(trapRes, "Step 字典生长有新格", "moved", "grew");
    }

    // ── 5. 胜利 / 生长+胜利 ───────────────────────────────────
    private void TestWinAndGrowthWin()
    {
        var winSpec = MakeSpec(3, 3, new Cell(0, 0), new Cell(1, 0), 3, 100, 2, 0);
        var st = NewState(winSpec);
        RuleState.StepOutcome o = st.StepCore(new Cell(1, 0));
        CheckKinds(o, "胜利", RuleEventKind.Moved, RuleEventKind.Won);
        CheckOutcomeInvariants(o, "胜利");
        Check(o.Accepted && o.Won && !o.Grew && o.DeadlockMsg == "" && st.GetFinished() && st.GetSteps() == 1,
            "胜利: 旧字段/终结");
        RuleState.StepOutcome after = st.StepCore(new Cell(1, 0));
        CheckKinds(after, "胜利后已结束", Array.Empty<RuleEventKind>());
        CheckOutcomeInvariants(after, "胜利后已结束");
        Check(!after.Accepted && after.DeadlockMsg == "" && after.AddedMechCells == null && st.GetSteps() == 1,
            "胜利后: 空事件且不改状态");
        var dictState = NewState(winSpec);
        Godot.Collections.Dictionary res = dictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(res, "Step 字典胜利", 13);
        CheckStepDictMatchesOutcome(o, res, "胜利");
        CheckStepDictKinds(res, "Step 字典胜利", "moved", "won");
        Godot.Collections.Dictionary afterRes = dictState.Step(new Vector2I(-1, 0));
        Check(afterRes["events"].AsGodotArray().Count == 0 && !afterRes["accepted"].AsBool()
              && afterRes["steps"].AsInt32() == 1, "Step 字典胜利后: 空 events 且步骤不变");

        var growWinSpec = MakeSpec(3, 3, new Cell(0, 0), new Cell(1, 0), 3, 1, 2, 0);
        var gs = NewState(growWinSpec);
        RuleState.StepOutcome go = gs.StepCore(new Cell(1, 0));
        CheckKinds(go, "生长+胜利", RuleEventKind.Moved, RuleEventKind.Grew, RuleEventKind.Won);
        CheckOutcomeInvariants(go, "生长+胜利");
        Check(go.Grew && go.AddedMechCells != null && go.AddedMechCells.Count == 0 && go.Won
              && go.DeadlockMsg == "" && gs.GetFinished(),
            "生长+胜利: Grew 在 Won 前、无 Deadlocked（胜利优先）");
        var growWinDict = NewState(growWinSpec);
        Godot.Collections.Dictionary growWinRes = growWinDict.Step(new Vector2I(1, 0));
        CheckStepDictContract(growWinRes, "Step 字典生长+胜利", 13);
        CheckStepDictMatchesOutcome(go, growWinRes, "生长+胜利");
        CheckStepDictKinds(growWinRes, "Step 字典生长+胜利", "moved", "grew", "won");
    }

    // ── 6. 死局 / 生长+死局 ───────────────────────────────────
    private void TestDeadlockAndGrowthDeadlock()
    {
        var farSpec = MakeSpec(6, 6, new Cell(0, 0), new Cell(5, 5), 2, 100, 2, 0);
        var st = NewState(farSpec);
        RuleState.StepOutcome o = st.StepCore(new Cell(1, 0));
        CheckKinds(o, "死局", RuleEventKind.Moved, RuleEventKind.Deadlocked);
        CheckOutcomeInvariants(o, "死局");
        Check(o.Accepted && o.DeadlockMsg == OutOfReachMessage && !o.Grew && !o.Won
              && o.AddedMechCells == null && st.GetFinished(), "死局: 载荷=OutOfReach 文案且终结");
        RuleState.StepOutcome after = st.StepCore(new Cell(0, 1));
        CheckKinds(after, "死局终结后", Array.Empty<RuleEventKind>());
        CheckOutcomeInvariants(after, "死局终结后");
        Check(!after.Accepted && after.DeadlockMsg == "" && after.AddedMechCells == null && st.GetSteps() == 1,
            "死局终结后: 空事件且不改状态");
        var dictState = NewState(farSpec);
        Godot.Collections.Dictionary res = dictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(res, "Step 字典死局", 13);
        CheckStepDictMatchesOutcome(o, res, "死局");
        CheckStepDictKinds(res, "Step 字典死局", "moved", "deadlocked");
        Check(res["events"].AsGodotArray()[1].AsGodotDictionary()["message"].AsString() == OutOfReachMessage,
            "死局: Step 字典 deadlocked.message 载荷");

        var loose = NewState(farSpec, endOnDeadlock: false);
        RuleState.StepOutcome looseOutcome = loose.StepCore(new Cell(1, 0));
        CheckKinds(looseOutcome, "非终结死局", RuleEventKind.Moved, RuleEventKind.Deadlocked);
        CheckOutcomeInvariants(looseOutcome, "非终结死局");
        Check(looseOutcome.DeadlockMsg == OutOfReachMessage && !loose.GetFinished(),
            "非终结死局: 仍发 Deadlocked 事件，finished 仍为 false");

        var trapSpec = MakeTrapSpec();
        var trapState = NewState(trapSpec);
        RuleState.StepOutcome to = trapState.StepCore(new Cell(1, 0));
        CheckKinds(to, "生长+死局", RuleEventKind.Moved, RuleEventKind.Grew, RuleEventKind.Deadlocked);
        CheckOutcomeInvariants(to, "生长+死局");
        Check(to.Grew && to.AddedMechCells != null && to.AddedMechCells.Count == 3
              && to.DeadlockMsg == NoPathMessage && !to.Won && trapState.GetFinished(),
            "生长+死局: Grew 在 Deadlocked 前且载荷/终结正确");
        var trapDict = NewState(trapSpec);
        Godot.Collections.Dictionary trapRes = trapDict.Step(new Vector2I(1, 0));
        CheckStepDictContract(trapRes, "Step 字典生长+死局", 13);
        CheckStepDictMatchesOutcome(to, trapRes, "生长+死局");
        CheckStepDictKinds(trapRes, "Step 字典生长+死局", "moved", "grew", "deadlocked");

        var quiet = NewState(trapSpec, suppressDeadlockChecks: true);
        RuleState.StepOutcome quietOutcome = quiet.StepCore(new Cell(1, 0));
        CheckKinds(quietOutcome, "SuppressDeadlockChecks", RuleEventKind.Moved, RuleEventKind.Grew);
        CheckOutcomeInvariants(quietOutcome, "SuppressDeadlockChecks");
    }

    // ── 6.5 新机关（B / A1 / C）事件顺序与载荷契约 ─────────────
    private void TestNewMechanicEvents()
    {
        GDScript adapterScript = GD.Load<GDScript>("res://Scripts/Systems/LevelSpecAdapter.gd");
        GDScript levelStateScript = GD.Load<GDScript>("res://Scripts/Systems/LevelState.gd");

        // 机关 B：踏入未凋谢花丛 -> [moved, wilted]
        LevelSpec bSpec = MakeSpec(4, 3, new Cell(0, 0), new Cell(3, 2), 6, 100, 2, 1);
        bSpec.WiltingCells.Add(new Cell(1, 0));
        var bCore = NewState(bSpec);
        RuleState.StepOutcome bOut = bCore.StepCore(new Cell(1, 0));
        CheckKinds(bOut, "机关B凋谢", RuleEventKind.Moved, RuleEventKind.Wilted);
        CheckOutcomeInvariants(bOut, "机关B凋谢");
        Check(bOut.Events[1].Cell.Equals(new Cell(1, 0)), "机关B凋谢: cell 载荷正确");
        var bDictState = NewState(bSpec);
        Godot.Collections.Dictionary bRes = bDictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(bRes, "Step 字典机关B", 13);
        CheckStepDictMatchesOutcome(bOut, bRes, "机关B凋谢");
        GodotObject bAdapter = adapterScript.Call("from_generated_json", bSpec.ToJson()).AsGodotObject();
        GodotObject bLs = levelStateScript.New().AsGodotObject();
        bLs.Call("setup_from_spec", bAdapter);
        bLs.Call("start");
        GodotObject bLsRes = bLs.Call("step", new Vector2I(1, 0)).AsGodotObject();
        Godot.Collections.Array bEvs = bLsRes.Get("events").AsGodotArray();
        Check(bEvs.Count == 2 && bEvs[1].AsGodotObject().Get("kind").AsInt32() == 6
              && bEvs[1].AsGodotObject().Get("cell").AsVector2I() == new Vector2I(1, 0),
            "GDScript StepEvent: 机关B WILTED 枚举=6 且 cell 正确");

        // 机关 A1：踏入踏板 -> [moved, triggered_bloom]
        LevelSpec aSpec = MakeSpec(5, 4, new Cell(0, 0), new Cell(4, 3), 8, 100, 2, 1);
        aSpec.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = new Cell(1, 0), Center = new Cell(3, 1), Level = 1 });
        var aCore = NewState(aSpec);
        RuleState.StepOutcome aOut = aCore.StepCore(new Cell(1, 0));
        CheckKinds(aOut, "机关A1触发", RuleEventKind.Moved, RuleEventKind.TriggeredBloom);
        CheckOutcomeInvariants(aOut, "机关A1触发");
        Check(aOut.Events[1].Cell.Equals(new Cell(1, 0)) && aOut.Events[1].AddedMechCells.Count > 0,
            "机关A1触发: 踏板 cell 与 added_mech_cells 非空");
        var aDictState = NewState(aSpec);
        Godot.Collections.Dictionary aRes = aDictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(aRes, "Step 字典机关A1", 13);
        CheckStepDictMatchesOutcome(aOut, aRes, "机关A1触发");
        GodotObject aAdapter = adapterScript.Call("from_generated_json", aSpec.ToJson()).AsGodotObject();
        GodotObject aLs = levelStateScript.New().AsGodotObject();
        aLs.Call("setup_from_spec", aAdapter);
        aLs.Call("start");
        GodotObject aLsRes = aLs.Call("step", new Vector2I(1, 0)).AsGodotObject();
        Godot.Collections.Array aEvs = aLsRes.Get("events").AsGodotArray();
        Check(aEvs.Count == 2 && aEvs[1].AsGodotObject().Get("kind").AsInt32() == 7
              && aEvs[1].AsGodotObject().Get("added_mech_cells").AsGodotArray().Count == aOut.Events[1].AddedMechCells.Count,
            "GDScript StepEvent: 机关A1 TRIGGERED_BLOOM 枚举=7 且载荷一致");

        // 机关 C：第 1 把钥匙未开门 / 第 2 把钥匙解锁门 -> [moved, key_collected]
        LevelSpec cSpec = MakeSpec(5, 3, new Cell(0, 0), new Cell(4, 2), 10, 100, 2, 1);
        cSpec.Keys.Add(new KeySpec { Cell = new Cell(1, 0), KeyId = 1 });
        cSpec.Keys.Add(new KeySpec { Cell = new Cell(2, 0), KeyId = 1 });
        cSpec.Doors.Add(new DoorSpec { Cell = new Cell(4, 1), KeyId = 1, RequiredCount = 2 });
        var cCore = NewState(cSpec);
        RuleState.StepOutcome cOut1 = cCore.StepCore(new Cell(1, 0));
        CheckKinds(cOut1, "机关C拾取(未开门)", RuleEventKind.Moved, RuleEventKind.KeyCollected);
        CheckOutcomeInvariants(cOut1, "机关C拾取(未开门)");
        Check(cOut1.Events[1].AddedMechCells.Count == 0, "机关C拾取(未开门): unlocked_doors 为空");
        RuleState.StepOutcome cOut2 = cCore.StepCore(new Cell(1, 0));
        CheckKinds(cOut2, "机关C拾取(开门)", RuleEventKind.Moved, RuleEventKind.KeyCollected);
        CheckOutcomeInvariants(cOut2, "机关C拾取(开门)");
        Check(cOut2.Events[1].AddedMechCells.Count == 1 && cOut2.Events[1].AddedMechCells[0].Equals(new Cell(4, 1)),
            "机关C拾取(开门): unlocked_doors 含门格");

        var cDictState = NewState(cSpec);
        Godot.Collections.Dictionary cRes1 = cDictState.Step(new Vector2I(1, 0));
        Godot.Collections.Dictionary cRes2 = cDictState.Step(new Vector2I(1, 0));
        CheckStepDictContract(cRes1, "Step 字典机关C(1)", 13);
        CheckStepDictContract(cRes2, "Step 字典机关C(2)", 13);
        CheckStepDictMatchesOutcome(cOut1, cRes1, "机关C拾取(未开门)");
        CheckStepDictMatchesOutcome(cOut2, cRes2, "机关C拾取(开门)");

        GodotObject cAdapter = adapterScript.Call("from_generated_json", cSpec.ToJson()).AsGodotObject();
        GodotObject cLs = levelStateScript.New().AsGodotObject();
        cLs.Call("setup_from_spec", cAdapter);
        cLs.Call("start");
        GodotObject cLs1 = cLs.Call("step", new Vector2I(1, 0)).AsGodotObject();
        GodotObject cLs2 = cLs.Call("step", new Vector2I(1, 0)).AsGodotObject();
        Godot.Collections.Array cEvs1 = cLs1.Get("events").AsGodotArray();
        Godot.Collections.Array cEvs2 = cLs2.Get("events").AsGodotArray();
        Check(cEvs1.Count == 2 && cEvs1[1].AsGodotObject().Get("kind").AsInt32() == 8
              && cEvs1[1].AsGodotObject().Get("unlocked_doors").AsGodotArray().Count == 0,
            "GDScript StepEvent: 机关C KEY_COLLECTED(1) 枚举=8 且未解锁");
        Check(cEvs2.Count == 2 && cEvs2[1].AsGodotObject().Get("kind").AsInt32() == 8
              && cEvs2[1].AsGodotObject().Get("unlocked_doors").AsGodotArray().Count == 1,
            "GDScript StepEvent: 机关C KEY_COLLECTED(2) 解锁门格");
    }

    // ── 7. GDScript LevelState 边界：snake_case → 具名 StepEvent，旧字段由事件填充 ──
    private void TestLevelStateEventBoundary()
    {
        LevelSpec spec = MakeSpec(4, 4, new Cell(0, 0), new Cell(3, 3), 3, 2, 2, 0,
            foods: new[] { new Cell(1, 0) });
        GDScript adapterScript = GD.Load<GDScript>("res://Scripts/Systems/LevelSpecAdapter.gd");
        GodotObject adapter = adapterScript.Call("from_generated_json", spec.ToJson()).AsGodotObject();
        Check(adapter != null, "GDScript LevelState: LevelSpecAdapter 构造成功");
        GDScript levelStateScript = GD.Load<GDScript>("res://Scripts/Systems/LevelState.gd");
        GodotObject levelState = levelStateScript.New().AsGodotObject();
        levelState.Call("setup_from_spec", adapter);
        levelState.Call("start");

        GodotObject res = levelState.Call("step", new Vector2I(1, 0)).AsGodotObject();
        Godot.Collections.Array events = res.Get("events").AsGodotArray();
        Check(events.Count == 2, "GDScript StepResult: 吃食步 events 数=2");
        if (events.Count == 2)
        {
            GodotObject e0 = events[0].AsGodotObject();
            GodotObject e1 = events[1].AsGodotObject();
            Check(e0.Get("kind").AsInt32() == 0 && e0.Get("cell").AsVector2I() == new Vector2I(1, 0),
                "GDScript StepEvent[0]: kind=MOVED, cell=新头部");
            Check(e1.Get("kind").AsInt32() == 2 && e1.Get("cell").AsVector2I() == new Vector2I(1, 0),
                "GDScript StepEvent[1]: kind=FOOD_EATEN, cell=食物格");
            Check(e0.Get("added_mech_cells").AsGodotArray().Count == 0 && e0.Get("message").AsString() == "",
                "GDScript StepEvent 未用载荷保持默认值");
        }
        Check(res.Get("accepted").AsBool() && res.Get("ate_food").AsBool()
              && res.Get("food_cell").AsVector2I() == new Vector2I(1, 0) && !res.Get("grew").AsBool(),
            "GDScript StepResult: 旧字段由事件填充（吃食）");

        GodotObject res2 = levelState.Call("step", new Vector2I(1, 0)).AsGodotObject();
        Godot.Collections.Array events2 = res2.Get("events").AsGodotArray();
        Check(events2.Count == 2 && events2[1].AsGodotObject().Get("kind").AsInt32() == 3,
            "GDScript StepResult: 第 2 步 Moved → Grew（kind=GREW）");
        Check(res2.Get("grew").AsBool() && res2.Get("added_mech_cells").AsGodotArray().Count == 0,
            "GDScript StepResult: Grew 事件空列表也填充 grew");

        GodotObject rej = levelState.Call("step", new Vector2I(0, -1)).AsGodotObject();
        Check(rej.Get("events").AsGodotArray().Count == 0 && !rej.Get("accepted").AsBool()
              && rej.Get("deadlock_msg").AsString() == "" && rej.Get("food_cell").AsVector2I() == Vector2I.Zero,
            "GDScript StepResult: 拒绝步空 events 且旧字段默认");
    }

    // ── 7. 固定种子随机序列：Step 字典 events 与 StepCore 对拍 ──
    private sealed class Rng
    {
        private ulong _state;
        public Rng(ulong seed)
        {
            _state = seed * 0x9E3779B97F4A7C15UL + 0x123456789UL;
            if (_state == 0) _state = 1;
            NextUInt();
        }
        public uint NextUInt()
        {
            _state ^= _state << 13;
            _state ^= _state >> 7;
            _state ^= _state << 17;
            return (uint)(_state >> 32);
        }
        public int Next(int max) => max <= 1 ? 0 : (int)(NextUInt() % (uint)max);
        public bool Chance(int numerator, int denominator) => Next(denominator) < numerator;
    }

    private static Cell PickUnused(Rng rng, int width, int height, HashSet<Cell> used)
    {
        for (int tries = 0; tries < 200; tries++)
        {
            Cell c = new Cell(rng.Next(width), rng.Next(height));
            if (used.Add(c)) return c;
        }
        return new Cell(-1, -1);
    }

    private static LevelSpec MakeRandomSpec(Rng rng, int width, int height, int obstacleCount, int foodCount, int mechCount)
    {
        Cell[] corners =
        {
            new Cell(0, 0), new Cell(width - 1, 0), new Cell(0, height - 1), new Cell(width - 1, height - 1),
        };
        Cell spawn = corners[rng.Next(corners.Length)];
        var used = new HashSet<Cell> { spawn };
        Cell goal = new Cell(width - 1 - spawn.X, height - 1 - spawn.Y);
        if (goal.Equals(spawn)) goal = new Cell(spawn.X, 0);
        int minDist = Math.Max(2, Math.Min(width, height) - 1);
        for (int tries = 0; tries < 200; tries++)
        {
            Cell candidate = new Cell(rng.Next(width), rng.Next(height));
            if (candidate.Equals(spawn) || used.Contains(candidate)) continue;
            if (Math.Abs(candidate.X - spawn.X) + Math.Abs(candidate.Y - spawn.Y) < minDist) continue;
            goal = candidate;
            break;
        }
        used.Add(goal);
        var spec = MakeSpec(width, height, spawn, goal, 2 + rng.Next(3), 1 + rng.Next(4), 1 + rng.Next(3), 1 + rng.Next(3));
        for (int i = 0; i < obstacleCount; i++)
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0) spec.Obstacles.Add(c);
        }
        for (int i = 0; i < foodCount; i++)
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0) spec.Foods.Add(c);
        }
        for (int i = 0; i < mechCount; i++)
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X < 0) continue;
            spec.MechCenters.Add(c);
            spec.MechInitialLevels.Add(rng.Chance(1, 5) ? -1 - rng.Next(2) : rng.Next(2));
        }
        return spec;
    }

    private void TestGodotDictionaryMatchesCore()
    {
        var rng = new Rng(0xE7E17001UL);
        int checkedSteps = 0, eventCount = 0, emptyCount = 0, grewEmpty = 0, grewWithCells = 0;
        var seen = new HashSet<RuleEventKind>();
        for (int b = 0; b < 24; b++)
        {
            int w = 3 + rng.Next(3);
            int h = 3 + rng.Next(3);
            LevelSpec spec = MakeRandomSpec(rng, w, h, rng.Next(4), rng.Next(4), rng.Next(3));
            bool enableShield = b % 6 != 5;
            bool suppressPath = b % 7 == 6;
            bool endOnDeadlock = b % 5 != 4;
            bool suppressDeadlock = b % 9 == 8;
            var coreState = NewState(spec, enableShield, endOnDeadlock, suppressPath, suppressDeadlock);
            var dictState = NewState(spec, enableShield, endOnDeadlock, suppressPath, suppressDeadlock);
            for (int s = 0; s < 30; s++)
            {
                (int dx, int dy) = Dirs[rng.Next(Dirs.Length)];
                Cell dir = new Cell(dx, dy);
                RuleState.StepOutcome core = coreState.StepCore(dir);
                Godot.Collections.Dictionary dict = dictState.Step(new Vector2I(dx, dy));
                string context = $"随机 b{b} s{s} dir=({dx},{dy})";
                CheckOutcomeInvariants(core, context);
                Godot.Collections.Array events = dict["events"].AsGodotArray();
                CheckStepEventDictShape(events, context);
                Check(EventText(core.Events) == DictEventText(events), context + ": Step 字典 events 与 StepCore 事件顺序/载荷一致");
                CheckStepDictMatchesOutcome(core, dict, context);
                Check(dict["steps"].AsInt32() == coreState.GetSteps() && dict["max_len"].AsInt32() == coreState.GetMaxLen()
                      && dict["finished"].AsBool() == coreState.GetFinished(), context + ": 步数/最大长度/终结状态一致");
                eventCount += core.Events.Count;
                if (core.Events.Count == 0) emptyCount++;
                foreach (RuleEvent ev in core.Events)
                {
                    seen.Add(ev.Kind);
                    if (ev.Kind == RuleEventKind.Grew)
                    {
                        if (ev.AddedMechCells != null && ev.AddedMechCells.Count == 0) grewEmpty++;
                        else grewWithCells++;
                    }
                }
                checkedSteps++;
                if (coreState.GetFinished()) break;
            }
        }
        GD.Print($"[StepEventContract] random: {checkedSteps} steps, {eventCount} events, empty={emptyCount}, grewEmpty={grewEmpty}, grewWithCells={grewWithCells}");
        Check(checkedSteps > 200, $"随机对拍步数充足（{checkedSteps}）");
        Check(seen.Count == 6, $"随机序列覆盖六类事件（actual={seen.Count}）");
        Check(grewEmpty > 0 && grewWithCells > 0, "随机序列覆盖 Grew 有/无新增格");
        Check(emptyCount > 0, "随机序列覆盖拒绝/已结束空事件");
    }
}
