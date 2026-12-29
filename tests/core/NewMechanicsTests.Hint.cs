using System.Collections.Generic;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// 残局当前态求解（SolveAStarFromCurrent）与 RouteTimeline 专项测试（partial）。
/// </summary>
public partial class NewMechanicsTests
{
    private void TestHintAndCurrentStateSuite()
    {
        TestSolveAStarFromCurrentMatchesMidRoute();
        TestSolveAStarFromCurrentAtGoalAndDeadlock();
        TestSolveAStarFromCurrentWithNewMechanics();
        TestRouteTimelineBuildAndImmutability();
    }

    private void TestSolveAStarFromCurrentMatchesMidRoute()
    {
        // 5x3 小棋盘，含食物与常规花机关，验证中途每步求解长度递减且可完整重放
        var floor = new List<Cell>();
        for (int y = 0; y < 3; y++)
            for (int x = 0; x < 5; x++)
                floor.Add(new Cell(x, y));

        var spec = new LevelSpec
        {
            LevelId = 9001,
            Name = "HintMid",
            Origin = Cell.Zero,
            Width = 5,
            Height = 3,
            Floor = floor,
            Obstacles = new List<Cell> { new(2, 1) },
            Spawn = new Cell(0, 1),
            Goal = new Cell(4, 1),
            Foods = new List<Cell> { new(2, 0) },
            MechCenters = new List<Cell> { new(3, 2) },
            MechInitialLevels = new List<int> { 0 },
            InitialMaxLen = 4,
            FoodLenGain = 3,
            GrowthInterval = 4,
            MechanismCap = 3,
        };

        var st = new RuleState();
        st.Setup(spec);
        st.Start();
        st.SetEndOnDeadlock(false);

        var solver = new ExactBfsSolver();
        SearchReport full = solver.SolveAStarReport(st, 200_000, null);
        Check(full.Status == "SOLVABLE" && full.Route.Length > 0, "HintMid full route solvable");

        for (int i = 0; i < full.Route.Length; i++)
        {
            SearchReport cur = solver.SolveAStarFromCurrentReport(st, 200_000);
            Check(cur.Status == "SOLVABLE", $"HintMid current solvable at step {i}");
            Check(cur.Steps == full.Route.Length - i, $"HintMid remaining steps exact at step {i}: {cur.Steps} vs {full.Route.Length - i}");
            Cell d = CharToDir(full.Route[i]);
            RuleState.StepOutcome ev = st.StepCore(d);
            Check(ev.Events.Count > 0, $"HintMid advance step {i} accepted");
        }
        SearchReport atGoal = solver.SolveAStarFromCurrentReport(st, 50_000);
        Check(atGoal.Status == "SOLVABLE" && atGoal.Steps == 0 && atGoal.Route == "", "HintMid at goal returns 0 steps");
    }

    private void TestSolveAStarFromCurrentAtGoalAndDeadlock()
    {
        // 死胡同棋盘：走入死路且身长满限无食物 → 残局应返回 UNSOLVABLE
        var floor = new List<Cell>
        {
            new(0, 0), new(1, 0), new(2, 0), new(3, 0),
            new(0, 1), new(0, 2), new(0, 3),
        };
        var spec = new LevelSpec
        {
            LevelId = 9002,
            Name = "HintDead",
            Origin = Cell.Zero,
            Width = 4,
            Height = 4,
            Floor = floor,
            Obstacles = new List<Cell>(),
            Spawn = new Cell(0, 0),
            Goal = new Cell(3, 0),
            Foods = new List<Cell>(),
            MechCenters = new List<Cell>(),
            MechInitialLevels = new List<int>(),
            InitialMaxLen = 3,
            FoodLenGain = 2,
            GrowthInterval = 6,
            MechanismCap = 3,
        };
        var st = new RuleState();
        st.Setup(spec);
        st.Start();
        st.SetEndOnDeadlock(false);

        st.StepCore(new Cell(0, 1));
        st.StepCore(new Cell(0, 2)); // 此时长 3 == max_len 3，且偏离目标无食物
        var solver = new ExactBfsSolver();
        SearchReport res = solver.SolveAStarFromCurrentReport(st, 50_000);
        Check(res.Status == "UNSOLVABLE", $"HintDead reports UNSOLVABLE (got {res.Status}: {res.Reason})");
    }

    private void TestSolveAStarFromCurrentWithNewMechanics()
    {
        // 含 B 凋谢花、A1 触发花、C 钥匙/门 的中途态求解
        var floor = new List<Cell>();
        for (int y = 0; y < 3; y++)
            for (int x = 0; x < 6; x++)
                floor.Add(new Cell(x, y));

        var spec = new LevelSpec
        {
            LevelId = 9003,
            Name = "HintNewMech",
            Origin = Cell.Zero,
            Width = 6,
            Height = 3,
            Floor = floor,
            Obstacles = new List<Cell> { new(3, 0), new(3, 2) },
            Spawn = new Cell(0, 1),
            Goal = new Cell(5, 1),
            Foods = new List<Cell> { new(1, 0) },
            MechCenters = new List<Cell>(),
            MechInitialLevels = new List<int>(),
            WiltingCells = new List<Cell> { new(1, 2) },
            TriggeredBlooms = new List<TriggeredBloomSpec>
            {
                new() { Trigger = new Cell(2, 1), Center = new Cell(4, 0), Level = 0 }
            },
            Keys = new List<KeySpec> { new() { Cell = new Cell(2, 0), KeyId = 0 } },
            Doors = new List<DoorSpec> { new() { Cell = new Cell(3, 1), KeyId = 0, RequiredCount = 1 } },
            InitialMaxLen = 4,
            FoodLenGain = 4,
            GrowthInterval = 6,
            MechanismCap = 3,
        };

        var st = new RuleState();
        st.Setup(spec);
        st.Start();
        st.SetEndOnDeadlock(false);

        // 先走两步：踩凋谢 B、拿食物并拿钥匙、触发 A1
        st.StepCore(new Cell(1, 0));
        st.StepCore(new Cell(0, 1));  // (1,2) B 凋谢
        st.StepCore(new Cell(0, -1)); // 回踩截断
        var solver = new ExactBfsSolver();
        SearchReport r1 = solver.SolveAStarFromCurrentReport(st, 200_000);
        Check(r1.Status == "SOLVABLE" && r1.Route.Length > 0, $"HintNewMech mid-state solvable (got {r1.Status}: {r1.Reason})");

        // 走过 A1 踏板 (2,1) 后再测一次（已含 triggered_mask + wilted_mask）
        st.StepCore(new Cell(1, 0)); // (2,1) 触发 A1
        SearchReport r2 = solver.SolveAStarFromCurrentReport(st, 200_000);
        Check(r2.Status == "SOLVABLE" && r2.Route.Length > 0, $"HintNewMech after A1 solvable (got {r2.Status}: {r2.Reason})");
    }

    private void TestRouteTimelineBuildAndImmutability()
    {
        var floor = new List<Cell>();
        for (int y = 0; y < 3; y++)
            for (int x = 0; x < 5; x++)
                floor.Add(new Cell(x, y));

        var spec = new LevelSpec
        {
            LevelId = 9004,
            Name = "TimelineCut",
            Origin = Cell.Zero,
            Width = 5,
            Height = 3,
            Floor = floor,
            Obstacles = new List<Cell>(),
            Spawn = new Cell(0, 1),
            Goal = new Cell(4, 1),
            Foods = new List<Cell> { new(2, 1) },
            MechCenters = new List<Cell> { new(2, 0) },
            MechInitialLevels = new List<int> { 0 },
            InitialMaxLen = 6,
            FoodLenGain = 2,
            GrowthInterval = 3,
            MechanismCap = 2,
        };

        var st = new RuleState();
        st.Setup(spec);
        st.Start();
        st.SetEndOnDeadlock(false);
        string beforeHead = $"{st.Head.X},{st.Head.Y}";
        int beforeSteps = st.CurrentSteps;
        int beforeTrailLen = st.Trail.Count;

        // 走 D, D(food), W, A(grow), S(回踩), D, D, D -> 验证截断/食物/生长/无副作用
        string route = "DDDSWAAWDDDD";
        // 用简单合法含截断路线：D(1,1) -> D(2,1,food) -> S(2,2) -> W(2,1,cut!) -> D(3,1) -> D(4,1,goal)
        route = "DDSWDD";
        var builder = new RouteTimeline();
        Godot.Collections.Dictionary tl = builder.Build(st, route);

        Check((bool)tl["valid"], "RouteTimeline valid on cut+food+grow route");
        Check((int)tl["total_steps"] == route.Length, "RouteTimeline total_steps matches route length");
        var frames = (Godot.Collections.Array)tl["frames"];
        Check(frames.Count == route.Length + 1, "RouteTimeline frames count = len + 1");

        var cutSteps = (Godot.Collections.Array)tl["cut_steps"];
        Check(cutSteps.Count == 1 && (int)cutSteps[0] == 4, $"RouteTimeline detects cut at step 4 (got {cutSteps.Count})");

        var f2 = (Godot.Collections.Dictionary)frames[2];
        Check((bool)f2["ate_food"], "RouteTimeline records food_eaten on step 2");
        var f3 = (Godot.Collections.Dictionary)frames[3];
        Check((bool)f3["grew"], "RouteTimeline records grew on step 3");
        var f4 = (Godot.Collections.Dictionary)frames[4];
        Check((bool)f4["is_cut"], "RouteTimeline records is_cut on step 4");
        var f4Trail = (Godot.Collections.Array<Vector2I>)f4["trail"];
        Check(f4Trail.Count == 3, $"RouteTimeline trail trimmed to 3 after cut (got {f4Trail.Count})");
        var f6 = (Godot.Collections.Dictionary)frames[6];
        Check((bool)f6["won"] && (string)f6["event_tag"] == "goal", "RouteTimeline records won on final step");

        // 确认原 RuleState 未被修改
        Check($"{st.Head.X},{st.Head.Y}" == beforeHead && st.CurrentSteps == beforeSteps && st.Trail.Count == beforeTrailLen,
            "RouteTimeline leaves source RuleState completely unmutated");
    }

    private static Cell CharToDir(char ch) => ch switch
    {
        'A' => new Cell(-1, 0),
        'D' => new Cell(1, 0),
        'W' => new Cell(0, -1),
        'S' => new Cell(0, 1),
        _ => Cell.Zero,
    };
}
