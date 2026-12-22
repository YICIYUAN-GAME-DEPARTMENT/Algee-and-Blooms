using System;
using System.Collections.Generic;
using System.Text;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// 共享规则内核专项对拍：重构前（旧 RuleState / ExactBfsSolver 各自实现）与重构后都应通过。
/// 测试内自带独立 oracle（按重构前口径逐条实现，不调用生产规则复算），覆盖：
/// 固定种子随机小棋盘的走法/截断/吃食/生长/护盾/死局、缓存失效与实例复用、
/// 求解器（BFS / A* / 存在性）与穷举 oracle 的最短步数对拍、重放校验、审计选项。
/// 运行：godot --headless --path . tests/core/RuleKernelParityTests.tscn
/// </summary>
public partial class RuleKernelParityTests : Node
{
    private const string NoPathMessage = "无路可走… 重开吧";
    private const string OutOfReachMessage = "管道不够长啊… 摘不到蓝花也捡不到花瓣";
    // 重构前（HEAD 87ff939 旧 RuleState / ExactBfsSolver 各自实现）与重构后旧/新实现跑出的可观测指纹一致。
    private static readonly ulong ExpectedFingerprint = 0x2521539C84D639F0UL;

    private int _passed;
    private int _failed;

    private static readonly (int Dx, int Dy)[] Dirs = { (-1, 0), (1, 0), (0, -1), (0, 1) };

    public override void _Ready()
    {
        TestStepResultContract();
        TestFixedDeadlockScenarios();
        TestSequencesAgainstOracle();
        TestStateReuseAndSnapshot();
        TestSolverAgainstExhaustiveOracle();
        TestSolverInstanceReuse();
        TestAuditOptionsParity();
        TestFixedSeedFingerprint();

        GD.Print($"=== RuleKernelParityTests: {_passed} checks passed, {_failed} failed ===");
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

    private static void Section(string name)
    {
        GD.Print("[parity] " + name);
    }

    // ── 确定性随机 / 棋盘生成 ──────────────────────────────────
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

    private static LevelSpec MakeSpec(int width, int height, Cell spawn, Cell goal, int maxLen, int interval, int gain, int cap,
        IEnumerable<Cell> obstacles = null, IEnumerable<Cell> foods = null,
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
        if (obstacles != null) spec.Obstacles.AddRange(obstacles);
        if (foods != null) spec.Foods.AddRange(foods);
        if (mechCenters != null) spec.MechCenters.AddRange(mechCenters);
        if (mechLevels != null) spec.MechInitialLevels.AddRange(mechLevels);
        return spec;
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
        var spec = MakeSpec(width, height, spawn, goal, 2 + rng.Next(3), 2 + rng.Next(2), 1 + rng.Next(3), 1 + rng.Next(3));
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

    private static LevelSpec MakeSmallSolverSpec(Rng rng, int width, int height)
    {
        Cell[] corners =
        {
            new Cell(0, 0), new Cell(width - 1, 0), new Cell(0, height - 1), new Cell(width - 1, height - 1),
        };
        Cell spawn = corners[rng.Next(corners.Length)];
        var used = new HashSet<Cell> { spawn };
        Cell goal = new Cell(width - 1 - spawn.X, height - 1 - spawn.Y);
        if (goal.Equals(spawn)) goal = new Cell(spawn.X, 0);
        for (int tries = 0; tries < 100; tries++)
        {
            Cell candidate = new Cell(rng.Next(width), rng.Next(height));
            if (candidate.Equals(spawn) || used.Contains(candidate)) continue;
            if (Math.Abs(candidate.X - spawn.X) + Math.Abs(candidate.Y - spawn.Y) < 2) continue;
            goal = candidate;
            break;
        }
        used.Add(goal);
        var spec = MakeSpec(width, height, spawn, goal, 2 + rng.Next(2), 2 + rng.Next(2), 1 + rng.Next(2), 1 + rng.Next(2));
        int obstacles = rng.Next(2);
        for (int i = 0; i < obstacles; i++)
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0) spec.Obstacles.Add(c);
        }
        if (rng.Chance(1, 2))
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0) spec.Foods.Add(c);
        }
        if (rng.Chance(1, 2))
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0)
            {
                spec.MechCenters.Add(c);
                spec.MechInitialLevels.Add(rng.Chance(1, 4) ? -1 : rng.Next(2));
            }
        }
        return spec;
    }

    /// <summary>穷举 oracle 可承受的小棋盘：3x3 / 3x4，身长 2–3，食物至多 1，机关至多 1。</summary>
    private static LevelSpec MakeTinySolverSpec(Rng rng, int width, int height)
    {
        Cell[] corners =
        {
            new Cell(0, 0), new Cell(width - 1, 0), new Cell(0, height - 1), new Cell(width - 1, height - 1),
        };
        Cell spawn = corners[rng.Next(corners.Length)];
        var used = new HashSet<Cell> { spawn };
        Cell goal = new Cell(width - 1 - spawn.X, height - 1 - spawn.Y);
        if (goal.Equals(spawn)) goal = new Cell(spawn.X, 0);
        for (int tries = 0; tries < 100; tries++)
        {
            Cell candidate = new Cell(rng.Next(width), rng.Next(height));
            if (candidate.Equals(spawn) || used.Contains(candidate)) continue;
            if (Math.Abs(candidate.X - spawn.X) + Math.Abs(candidate.Y - spawn.Y) < 1) continue;
            goal = candidate;
            break;
        }
        used.Add(goal);
        var spec = MakeSpec(width, height, spawn, goal, 2 + rng.Next(2), 3, 1, 1);
        if (rng.Chance(1, 3))
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0) spec.Obstacles.Add(c);
        }
        if (rng.Chance(1, 2))
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0) spec.Foods.Add(c);
        }
        if (rng.Chance(1, 3))
        {
            Cell c = PickUnused(rng, width, height, used);
            if (c.X >= 0)
            {
                spec.MechCenters.Add(c);
                spec.MechInitialLevels.Add(rng.Next(2));
            }
        }
        return spec;
    }

    // ── 1. Step 结果字典契约 ─────────────────────────────────
    private void TestStepResultContract()
    {
        var spec = MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 2), 3, 2, 1, 1,
            null, new[] { new Cell(1, 0) }, new[] { new Cell(1, 1) }, new[] { 0 });
        var st = new RuleState();
        st.Setup(spec);
        st.Start();

        Godot.Collections.Dictionary r1 = st.Step(new Vector2I(1, 0));
        string[] keys =
        {
            "accepted", "truncated", "ate_food", "food_cell", "grew", "won", "deadlock_msg",
            "added_mech_cells", "trail", "max_len", "steps", "finished", "events",
        };
        bool allKeys = r1.Count == keys.Length;
        foreach (string key in keys) allKeys &= r1.ContainsKey(key);
        Check(allKeys, "结果字典: 旧 12 字段 + events 齐全（无多无缺）");
        Check(r1["accepted"].AsBool() && r1["ate_food"].AsBool()
              && r1["food_cell"].AsVector2I() == new Vector2I(1, 0), "结果字典: accepted / ate_food / food_cell");
        Check(r1["max_len"].AsInt32() == 4 && r1["steps"].AsInt32() == 1
              && !r1["truncated"].AsBool() && !r1["grew"].AsBool(), "结果字典: 步数 / 身长增益 / 未生长");
        Check(r1["added_mech_cells"].AsGodotArray().Count == 0 && r1["deadlock_msg"].AsString() == ""
              && !r1["finished"].AsBool(), "结果字典: 未生长时空数组 / 无死局 / 未终结");

        Godot.Collections.Dictionary r2 = st.Step(new Vector2I(1, 0));
        Check(r2["accepted"].AsBool() && r2["grew"].AsBool() && r2["added_mech_cells"].AsGodotArray().Count == 3,
            "结果字典: 第 2 步触发机关生长并返回新增占格");
        Check(r2["deadlock_msg"].AsString() == NoPathMessage && r2["finished"].AsBool(),
            "结果字典: 生长封路死亡信息 + finished");

        Godot.Collections.Dictionary r3 = st.Step(new Vector2I(0, 1));
        Check(!r3["accepted"].AsBool() && r3["steps"].AsInt32() == 2 && r3["trail"].AsGodotArray().Count == 3
              && r3["deadlock_msg"].AsString() == "" && r3["added_mech_cells"].AsGodotArray().Count == 0,
            "结果字典: 终结后的拒绝步不改状态");

        // 截断字段
        var truncSpec = MakeSpec(4, 4, new Cell(0, 0), new Cell(3, 3), 5, 100, 2, 0);
        var ts = new RuleState();
        ts.Setup(truncSpec);
        ts.Start();
        ts.Step(new Vector2I(1, 0));
        ts.Step(new Vector2I(1, 0));
        Godot.Collections.Dictionary tr = ts.Step(new Vector2I(-1, 0));
        Check(tr["accepted"].AsBool() && tr["truncated"].AsBool() && !tr["grew"].AsBool()
              && tr["trail"].AsGodotArray().Count == 2 && tr["steps"].AsInt32() == 3
              && tr["max_len"].AsInt32() == 5, "结果字典: 截断步 accepted/truncated/trail/steps");

        // 胜利字段（到终点不报死局；随后 finished 锁死）
        var winSpec = MakeSpec(3, 3, new Cell(0, 0), new Cell(1, 0), 3, 100, 2, 0);
        var ws = new RuleState();
        ws.Setup(winSpec);
        ws.Start();
        Godot.Collections.Dictionary w = ws.Step(new Vector2I(1, 0));
        Check(w["accepted"].AsBool() && w["won"].AsBool() && w["finished"].AsBool()
              && w["deadlock_msg"].AsString() == "" && w["steps"].AsInt32() == 1, "结果字典: won / finished / 无死局");
    }

    // ── 2. 固定死局场景与开关 ─────────────────────────────────
    private void TestFixedDeadlockScenarios()
    {
        var far = MakeSpec(6, 6, new Cell(0, 0), new Cell(5, 5), 2, 100, 2, 0);
        var (st, o) = NewPair(far);
        Check(st.CheckDeadlock() == "" && o.CheckDeadlock() == "", "死局: 初始身长未满不判死局");
        StepFacts f1 = ExpectStep(st, o, new Cell(1, 0), "死局-OutOfReach 第1步");
        Check(f1.DeadlockMsg == OutOfReachMessage && f1.Accepted && st.GetFinished(),
            "死局: 身长满且目标不可达 → OutOfReach 并终结");
        StepFacts f2 = ExpectStep(st, o, new Cell(0, 1), "死局-OutOfReach 终结后");
        Check(!f2.Accepted, "死局: 默认判负后拒绝后续移动");

        var (stLoose, oLoose) = NewPair(far, endOnDeadlock: false);
        StepFacts g1 = ExpectStep(stLoose, oLoose, new Cell(1, 0), "死局-非终结 第1步");
        Check(g1.DeadlockMsg == OutOfReachMessage && !stLoose.GetFinished(),
            "死局: SetEndOnDeadlock(false) 只上报不锁死");
        StepFacts g2 = ExpectStep(stLoose, oLoose, new Cell(-1, 0), "死局-非终结 回踏身体");
        Check(g2.Accepted && g2.Truncated && g2.DeadlockMsg == ""
              && !stLoose.GetFinished(), "死局: 判负后回踏缩短轨迹解除死局");

        var trap = MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 2), 9, 1, 2, 1,
            null, null, new[] { new Cell(1, 1) }, new[] { 0 });
        var (st3, o3) = NewPair(trap);
        StepFacts t1 = ExpectStep(st3, o3, new Cell(1, 0), "死局-NoPath 第1步");
        Check(t1.DeadlockMsg == NoPathMessage && t1.Grew && t1.AddedMechCells.Count == 3
              && st3.GetFinished(), "死局: 生长封路 → NoPath 并终结");

        var (st4, o4) = NewPair(trap, suppressPathCheck: true);
        StepFacts t2 = ExpectStep(st4, o4, new Cell(1, 0), "死局-SuppressPathCheck 第1步");
        Check(t2.DeadlockMsg == "" && !st4.GetFinished(),
            "死局: SuppressPathCheck 跳过封路检查（仅保留身长检查）");
        ExpectStep(st4, o4, new Cell(1, 0), "死局-SuppressPathCheck 第2步");

        var (st5, o5) = NewPair(trap, enableShield: false);
        StepFacts t3 = ExpectStep(st5, o5, new Cell(1, 0), "死局-EnableShield=false 第1步");
        Check(t3.DeadlockMsg == NoPathMessage && st5.GetClaimedCells().Count == 5
              && st5.ShieldedCells.Count == 0, "死局: shield_off 时不记录遮挡（身体格照常被占）");

        var winSpec = MakeSpec(3, 3, new Cell(0, 0), new Cell(1, 0), 3, 100, 2, 0);
        var (st6, o6) = NewPair(winSpec);
        StepFacts w = ExpectStep(st6, o6, new Cell(1, 0), "胜利优先于死局");
        Check(w.Won && w.DeadlockMsg == "" && st6.GetFinished(), "死局: 到达终点优先判胜，不产生死局文案");
    }

    // ── 3. 固定种子随机走法序列对拍 ──────────────────────────
    private void TestSequencesAgainstOracle()
    {
        var rng = new Rng(0xC0FFEE1234UL);
        int checkedSteps = 0;
        int truncated = 0, ateFood = 0, grew = 0, won = 0, rejected = 0;
        int noPath = 0, outOfReach = 0, shieldOffSteps = 0, suppressPathSteps = 0;
        int looseSteps = 0, suppressDeadlockSteps = 0;
        for (int b = 0; b < 28; b++)
        {
            int w = 3 + rng.Next(3);
            int h = 3 + rng.Next(3);
            LevelSpec spec = MakeRandomSpec(rng, w, h, rng.Next(4), rng.Next(4), rng.Next(3));
            bool enableShield = b % 6 != 5;
            bool suppressPath = b % 7 == 6;
            bool endOnDeadlock = b % 5 != 4;
            bool suppressDeadlock = b % 9 == 8;
            var (st, o) = NewPair(spec, enableShield, endOnDeadlock, suppressPath, suppressDeadlock);
            var (stCore, _) = NewPair(spec, enableShield, endOnDeadlock, suppressPath, suppressDeadlock);
            CompareSnapshot(st, o, $"seq b{b} start");
            for (int step = 0; step < 32; step++)
            {
                Cell dir = ChooseDirection(rng, o);
                foreach ((int dx, int dy) in Dirs)
                {
                    Cell nd = o.Head + new Cell(dx, dy);
                    RuleState.MoveKind expectedKind = o.ClassifyMove(nd);
                    RuleState.MoveKind actualKind = stCore.ClassifyMove(nd);
                    Check(actualKind == expectedKind,
                        $"seq b{b} s{step}: ClassifyMove({dx},{dy}) rule={actualKind} orac={expectedKind}");
                }
                RuleState.StepOutcome core = stCore.StepCore(dir);
                Godot.Collections.Dictionary res = st.Step(new Vector2I(dir.X, dir.Y));
                StepFacts facts = o.Step(dir);
                string expectedText = FactsText(facts, o);
                Check(OutcomeText(stCore, core) == expectedText,
                    $"seq b{b} s{step}: StepCore outcome mismatch\n  core={OutcomeText(stCore, core)}\n  orac={expectedText}");
                Check(OutcomeText(res) == expectedText,
                    $"seq b{b} s{step}: Step outcome mismatch\n  rule={OutcomeText(res)}\n  orac={expectedText}");
                CompareSnapshot(st, o, $"seq b{b} s{step}");
                CompareSnapshot(stCore, o, $"seq b{b} s{step} core");
                Check(st.CheckDeadlock() == o.CheckDeadlock(),
                    $"seq b{b} s{step}: CheckDeadlock rule='{st.CheckDeadlock()}' orac='{o.CheckDeadlock()}'");
                checkedSteps++;
                if (facts.Accepted)
                {
                    if (facts.Truncated) truncated++;
                    if (facts.AteFood) ateFood++;
                    if (facts.Grew) grew++;
                    if (facts.Won) won++;
                }
                else rejected++;
                if (facts.DeadlockMsg == NoPathMessage) noPath++;
                else if (facts.DeadlockMsg == OutOfReachMessage) outOfReach++;
                if (!enableShield) shieldOffSteps++;
                if (suppressPath) suppressPathSteps++;
                if (!endOnDeadlock) looseSteps++;
                if (suppressDeadlock) suppressDeadlockSteps++;
                if (facts.Won || facts.Finished) break;
            }
        }
        Section($"随机走法序列对拍: {checkedSteps} 步（截断 {truncated} / 吃食 {ateFood} / 生长 {grew} / 胜利 {won} / 拒绝 {rejected} / 无路 {noPath} / 长度不足 {outOfReach}）");
        Check(checkedSteps > 300, $"走法序列对拍步数充足（{checkedSteps}）");
        Check(truncated > 0 && ateFood > 0 && grew > 0 && won > 0 && rejected > 0,
            "走法序列覆盖：截断/吃食/生长/胜利/拒绝");
        Check(noPath > 0 && outOfReach > 0, "走法序列覆盖：两类死局");
        Check(shieldOffSteps > 0 && suppressPathSteps > 0 && looseSteps > 0 && suppressDeadlockSteps > 0,
            "走法序列覆盖：shield_off / SuppressPathCheck / 非终结死局 / SuppressDeadlockChecks");
    }

    // ── 4. RuleState 复用（Setup/Reset/ Start）与快照恢复 ─────
    private void TestStateReuseAndSnapshot()
    {
        var rng = new Rng(0x5EED1234UL);
        var reused = new RuleState();
        int checkedSteps = 0;
        for (int b = 0; b < 10; b++)
        {
            LevelSpec spec = MakeRandomSpec(rng, 3 + rng.Next(3), 3 + rng.Next(3),
                rng.Next(4), rng.Next(3), rng.Next(2));
            reused.ResetToSpec(spec);
            var (fresh, oracle) = NewPair(spec);
            CompareSnapshot(reused, oracle, $"reuse b{b} start");
            for (int s = 0; s < 24; s++)
            {
                Cell dir = ChooseDirection(rng, oracle);
                Godot.Collections.Dictionary r1 = reused.Step(new Vector2I(dir.X, dir.Y));
                Godot.Collections.Dictionary r2 = fresh.Step(new Vector2I(dir.X, dir.Y));
                StepFacts facts = oracle.Step(dir);
                string expected = FactsText(facts, oracle);
                Check(OutcomeText(r1) == expected && OutcomeText(r2) == expected,
                    $"reuse b{b} s{s}: reused/fresh outcome mismatch");
                CompareSnapshot(reused, oracle, $"reuse b{b} s{s} reused");
                CompareSnapshot(fresh, oracle, $"reuse b{b} s{s} fresh");
                Check(reused.CheckDeadlock() == oracle.CheckDeadlock(),
                    $"reuse b{b} s{s}: reused CheckDeadlock mismatch");
                checkedSteps++;
                if (facts.Won || facts.Finished) break;
            }
            reused.Start();
            var oracle2 = new Oracle(spec);
            oracle2.Start();
            CompareSnapshot(reused, oracle2, $"reuse b{b} after Start");
        }
        Section($"RuleState 复用对拍: 10 boards / {checkedSteps} 步");

        // 快照恢复后 _distCache 清空，后续死局判定仍与 oracle 一致
        var snapSpec = MakeSpec(5, 5, new Cell(0, 0), new Cell(4, 4), 6, 2, 2, 2,
            new[] { new Cell(2, 4), new Cell(4, 2) }, new[] { new Cell(1, 0) },
            new[] { new Cell(2, 2) }, new[] { 0 });
        var (sst, so) = NewPair(snapSpec);
        var srng = new Rng(0x5A95A07UL);
        for (int i = 0; i < 4; i++) ExpectStep(sst, so, ChooseDirection(srng, so), $"snapshot prefix {i}");
        RuleState.RuleSnapshot snap = sst.CaptureState();
        Oracle prefixOracle = so.Clone();
        for (int i = 0; i < 4; i++) ExpectStep(sst, so, ChooseDirection(srng, so), $"snapshot drift {i}");
        sst.RestoreState(snap);
        CompareSnapshot(sst, prefixOracle, "snapshot restore");
        Check(sst.CheckDeadlock() == prefixOracle.CheckDeadlock(), "snapshot restore: CheckDeadlock 重建缓存");
        for (int i = 0; i < 4; i++) ExpectStep(sst, prefixOracle, ChooseDirection(srng, prefixOracle), $"snapshot resume {i}");
    }

    // ── 5. 求解器 vs 穷举 oracle ──────────────────────────────
    private static int OracleShortest(LevelSpec spec, int maxStates, bool enableShield, int maxCutCells, out bool exact)
    {
        var start = new Oracle(spec) { EnableShield = enableShield };
        start.Start();
        exact = false;
        if (start.Head.Equals(start.Goal)) { exact = true; return 0; }
        // 求解器把“开局已死局”直接判 UNSOLVABLE（与 RuleState 初始 CheckDeadlock 同口径）。
        if (start.CheckDeadlock().Length > 0) { exact = true; return -1; }

        var queue = new Queue<(Oracle State, int Cost)>();
        var visited = new HashSet<string> { start.Key() };
        queue.Enqueue((start, 0));
        while (queue.Count > 0)
        {
            if (visited.Count > maxStates) return -1;
            (Oracle cur, int cost) = queue.Dequeue();
            foreach ((int dx, int dy) in Dirs)
            {
                Cell dir = new Cell(dx, dy);
                Oracle next = cur.Clone();
                Cell nextCell = new Cell(next.Head.X + dx, next.Head.Y + dy);
                RuleState.MoveKind kind = next.ClassifyMove(nextCell);
                if (kind == RuleState.MoveKind.Rejected) continue;
                if (kind == RuleState.MoveKind.Body && maxCutCells >= 0)
                {
                    int bodyIdx = next.Trail.IndexOf(nextCell);
                    int cut = next.Trail.Count - (bodyIdx + 1);
                    if (cut > maxCutCells) continue;
                }
                StepFacts facts = next.Step(dir);
                if (!facts.Accepted) continue;
                if (facts.Won) { exact = true; return cost + 1; }
                if (facts.Finished || facts.DeadlockMsg.Length > 0) continue;
                if (visited.Add(next.Key())) queue.Enqueue((next, cost + 1));
            }
        }
        exact = true;
        return -1;
    }

    private static int ReplayRoute(LevelSpec spec, string route, out string reason)
    {
        var st = new RuleState();
        st.Setup(spec);
        st.Start();
        reason = "";
        for (int i = 0; i < route.Length; i++)
        {
            Cell d = DirForChar(route[i]);
            if (d.Equals(Cell.Zero)) { reason = $"非法方向字符 {route[i]}"; return -1; }
            Godot.Collections.Dictionary res = st.Step(new Vector2I(d.X, d.Y));
            if (!res["accepted"].AsBool()) { reason = $"第 {i + 1} 步被拒绝"; return -1; }
            if (res["won"].AsBool() && i != route.Length - 1) { reason = $"第 {i + 1} 步提前通关"; return -1; }
            if (res["deadlock_msg"].AsString().Length > 0 && !res["won"].AsBool())
            {
                reason = $"第 {i + 1} 步死局：{res["deadlock_msg"].AsString()}";
                return -1;
            }
        }
        if (!st.Head.Equals(spec.Goal)) { reason = "路线结束未到终点"; return -1; }
        return st.GetSteps();
    }

    private static Cell DirForChar(char ch)
    {
        return ch switch
        {
            'A' => new Cell(-1, 0),
            'D' => new Cell(1, 0),
            'W' => new Cell(0, -1),
            'S' => new Cell(0, 1),
            _ => Cell.Zero,
        };
    }

    private static string BfsText(Godot.Collections.Dictionary d)
    {
        var sb = new StringBuilder();
        sb.Append(d["status"].AsString()).Append('|').Append(d["states"].AsInt32());
        if (d.ContainsKey("steps"))
        {
            sb.Append('|').Append(d["steps"].AsInt32()).Append('|').Append(d["route"].AsString())
                .Append('|').Append(d["max_len"].AsInt32());
        }
        sb.Append('|').Append(d.ContainsKey("reason") ? d["reason"].AsString() : "");
        return sb.ToString();
    }

    private static string ReportText(SearchReport r)
    {
        return $"{r.Status}|{r.Steps}|{r.BestUpper}|{r.LowerBound}|{r.Gap}|{(r.Exhaustive ? 1 : 0)}|{r.Reason}|{r.States}|{r.Expanded}|{(r.IncumbentUsed ? 1 : 0)}|{r.Route}|{(r.ShieldEnabled ? 1 : 0)}|{r.MaxCutCells}";
    }

    private static string ExistenceText(ExistenceResult e)
    {
        return $"{e.Status}|{e.Steps}|{e.States}|{e.Expanded}|{e.Reason}";
    }

    private void TestSolverAgainstExhaustiveOracle()
    {
        var rng = new Rng(0x50A7E5UL);
        var probe = new ExistenceProbe();
        int solvableCount = 0, unsolvableCount = 0, exactCount = 0;
        const int solverBudget = 2_000_000;

        void Run(LevelSpec spec, string tag)
        {
            var state = new RuleState();
            state.Setup(spec);
            state.Start();
            Godot.Collections.Dictionary bfs = new ExactBfsSolver().Solve(state, solverBudget);
            string bfsStatus = bfs["status"].AsString();
            state.Start();
            SearchReport astar = new ExactBfsSolver().SolveAStarReport(state, solverBudget, new SearchOptions());
            int shortest = OracleShortest(spec, 80_000, true, -1, out bool exact);

            if (bfsStatus == "SOLVABLE")
            {
                solvableCount++;
                int steps = bfs["steps"].AsInt32();
                string route = bfs["route"].AsString();
                Check(route.Length == steps, $"{tag}: BFS 路线长度==步数");
                string replayWhy;
                int replaySteps = ReplayRoute(spec, route, out replayWhy);
                Check(replaySteps == steps, $"{tag}: BFS 路线经 RuleState 重放通关（{replayWhy}）");
                Check(astar.Status == "SOLVABLE" && astar.Steps == steps && astar.Gap == 0,
                    $"{tag}: A* 与 BFS 步数一致（A*={astar.Status}/{astar.Steps} BFS={steps}）");
                Check(RouteReplay.Verify(state, astar.Route, true, -1, -1, out string why),
                    $"{tag}: A* 路线重放校验（{why}）");
                if (exact)
                {
                    exactCount++;
                    Check(steps == shortest, $"{tag}: BFS 最短步数={steps} 与穷举 oracle={shortest} 一致");
                }
            }
            else if (bfsStatus == "UNSOLVABLE")
            {
                unsolvableCount++;
                if (exact) Check(shortest < 0, $"{tag}: 求解器判 UNSOLVABLE，但穷举 oracle 找到 {shortest} 步解");
            }
            else
            {
                Check(false, $"{tag}: BFS 返回意外状态 {bfsStatus}（{bfs["reason"].AsString()}）");
            }

            if (exact)
            {
                if (shortest >= 0)
                {
                    Check(bfsStatus == "SOLVABLE", $"{tag}: 穷举 oracle 有解({shortest})，求解器应为 SOLVABLE");
                    Check(astar.Status == "SOLVABLE" && astar.Steps == shortest && astar.BestUpper == shortest,
                        $"{tag}: A* 最短={astar.Status}/{astar.Steps} 应与 oracle={shortest} 一致");
                    ExistenceResult ex = probe.Verify(spec, shortest, solverBudget);
                    Check(ex.Status == ExistenceResult.Solvable && ex.Steps == shortest,
                        $"{tag}: 存在性 Tmax={shortest} 应 solvable/{shortest}，实际 {ex.Status}/{ex.Steps}");
                    if (shortest > 0)
                    {
                        ExistenceResult exShort = probe.Verify(spec, shortest - 1, solverBudget);
                        Check(exShort.Status == ExistenceResult.Unsolvable,
                            $"{tag}: 存在性 Tmax={shortest - 1} 应 unsolvable，实际 {exShort.Status}");
                    }
                }
                else
                {
                    Check(bfsStatus == "UNSOLVABLE" && astar.Status == "UNSOLVABLE" && astar.Exhaustive
                          && astar.BestUpper == -1, $"{tag}: 无解时 BFS/A* 均应为穷尽 UNSOLVABLE（{astar.Status}/{astar.Reason}）");
                    ExistenceResult ex = probe.Verify(spec, 16, solverBudget);
                    Check(ex.Status == ExistenceResult.Unsolvable,
                        $"{tag}: 无解时存在性应 unsolvable，实际 {ex.Status}/{ex.Reason}");
                }
            }
        }

        for (int b = 0; b < 8; b++)
        {
            int w = 3;
            int h = 3 + rng.Next(2);
            Run(MakeTinySolverSpec(rng, w, h), $"solver tiny b{b} {w}x{h}");
        }
        for (int b = 0; b < 2; b++)
        {
            int w = 3 + rng.Next(2);
            int h = 3 + rng.Next(2);
            Run(MakeSmallSolverSpec(rng, w, h), $"solver medium b{b} {w}x{h}");
        }
        Run(MakeSpec(4, 4, new Cell(0, 0), new Cell(3, 3), 3, 3, 2, 1,
            new[] { new Cell(2, 3), new Cell(3, 2) }), "solver 封死终点");
        Run(MakeSpec(3, 3, new Cell(0, 0), new Cell(2, 2), 5, 100, 2, 0), "solver 直线可解");
        Section($"求解器 vs 穷举 oracle: solvable={solvableCount} unsolvable={unsolvableCount} exact={exactCount}");
        Check(solvableCount > 0 && unsolvableCount > 0, "求解器对拍覆盖：有解与无解");
        Check(exactCount >= 5, $"求解器对拍有足够多穷举确认的棋盘（{exactCount}）");
    }

    // ── 6. 求解器实例复用 / 缓存失效 ──────────────────────────
    private void TestSolverInstanceReuse()
    {
        var rng = new Rng(0xCAFE5A17UL);
        var reused = new ExactBfsSolver();
        int compared = 0;
        const int budget = 400_000;
        for (int i = 0; i < 12; i++)
        {
            LevelSpec spec = MakeSmallSolverSpec(rng, 3 + rng.Next(2), 3 + rng.Next(2));
            var state = new RuleState();
            state.Setup(spec);

            state.Start();
            Godot.Collections.Dictionary freshBfs = new ExactBfsSolver().Solve(state, budget);
            state.Start();
            SearchReport freshAstar = new ExactBfsSolver().SolveAStarReport(state, budget, new SearchOptions());
            state.Start();
            var exOptions = new ExistenceOptions { Tmax = 14, NodeBudget = budget };
            ExistenceResult freshEx = new ExactBfsSolver().SolveExistence(state, exOptions);
            state.Start();
            SearchReport freshOff = new ExactBfsSolver().SolveAStarReport(state, budget,
                new SearchOptions { EnableShield = false });
            state.Start();
            SearchReport freshCut = new ExactBfsSolver().SolveAStarReport(state, budget,
                new SearchOptions { MaxCutCells = 1 });

            state.Start();
            Godot.Collections.Dictionary reusedBfs = reused.Solve(state, budget);
            state.Start();
            SearchReport reusedAstar = reused.SolveAStarReport(state, budget, new SearchOptions());
            state.Start();
            ExistenceResult reusedEx = reused.SolveExistence(state, exOptions);
            state.Start();
            SearchReport reusedOff = reused.SolveAStarReport(state, budget,
                new SearchOptions { EnableShield = false });
            state.Start();
            SearchReport reusedCut = reused.SolveAStarReport(state, budget,
                new SearchOptions { MaxCutCells = 1 });
            state.Start();
            SearchReport reusedAgain = reused.SolveAStarReport(state, budget, new SearchOptions());

            Check(BfsText(reusedBfs) == BfsText(freshBfs), $"reuse b{i}: BFS 与全新实例一致\n  reused={BfsText(reusedBfs)}\n  fresh={BfsText(freshBfs)}");
            Check(ReportText(reusedAstar) == ReportText(freshAstar), $"reuse b{i}: A* 与全新实例一致\n  reused={ReportText(reusedAstar)}\n  fresh={ReportText(freshAstar)}");
            Check(ReportText(reusedAgain) == ReportText(freshAstar), $"reuse b{i}: 复用后再次默认 A* 一致");
            Check(ExistenceText(reusedEx) == ExistenceText(freshEx), $"reuse b{i}: 存在性 与全新实例一致\n  reused={ExistenceText(reusedEx)}\n  fresh={ExistenceText(freshEx)}");
            Check(ReportText(reusedOff) == ReportText(freshOff), $"reuse b{i}: shield_off A* 与全新实例一致");
            Check(ReportText(reusedCut) == ReportText(freshCut), $"reuse b{i}: MaxCutCells A* 与全新实例一致");
            compared++;
        }
        Section($"求解器实例复用对拍: {compared} boards × (BFS/A*/存在性/两个审计选项)");
    }

    // ── 7. 审计选项（shield_off / MaxCutCells）对拍 ───────────
    private void TestAuditOptionsParity()
    {
        var rng = new Rng(0xA0D17UL);
        int compared = 0;
        for (int i = 0; i < 4; i++)
        {
            LevelSpec spec = MakeRandomSpec(rng, 4, 4, 1 + rng.Next(2), 1 + rng.Next(2), 1);
            // shield_off：用 RuleState.EnableShield=false 驱动 BFS 与 A*
            var state = new RuleState();
            state.Setup(spec);
            state.EnableShield = false;
            state.Start();
            Godot.Collections.Dictionary bfsOff = new ExactBfsSolver().Solve(state, 500_000);
            state.Start();
            SearchReport astarOff = new ExactBfsSolver().SolveAStarReport(state, 500_000, new SearchOptions());
            int shortest = OracleShortest(spec, 80_000, false, -1, out bool exact);
            Check(astarOff.ShieldEnabled == false && bfsOff["status"].AsString() == astarOff.Status,
                $"audit b{i}: shield_off 的 BFS/A* 状态一致且报告 ShieldEnabled=false");
            Check(astarOff.Steps == (bfsOff.ContainsKey("steps") ? bfsOff["steps"].AsInt32() : 0) || astarOff.Status != "SOLVABLE",
                $"audit b{i}: shield_off BFS/A* 步数一致");
            if (exact)
            {
                if (shortest >= 0)
                {
                    Check(astarOff.Status == "SOLVABLE" && astarOff.Steps == shortest,
                        $"audit b{i}: shield_off A* 步数={astarOff.Steps} 应等于 oracle={shortest}");
                    Check(RouteReplay.Verify(state, astarOff.Route, false, -1, -1, out string why),
                        $"audit b{i}: shield_off 路线重放（{why}）");
                }
                else
                {
                    Check(astarOff.Status == "UNSOLVABLE" && astarOff.Exhaustive,
                        $"audit b{i}: shield_off 无解应对齐 oracle（{astarOff.Status}）");
                }
            }

            // 用 SearchOptions.EnableShield=false 覆盖默认 true 状态
            var stateOn = new RuleState();
            stateOn.Setup(spec);
            stateOn.Start();
            SearchReport optionsOff = new ExactBfsSolver().SolveAStarReport(stateOn, 500_000,
                new SearchOptions { EnableShield = false });
            Check(ReportText(optionsOff) == ReportText(astarOff),
                $"audit b{i}: SearchOptions.EnableShield=false 与 RuleState.EnableShield=false 一致");
            Check(optionsOff.ShieldEnabled == false, $"audit b{i}: options shield_off 报告字段");

            // MaxCutCells=1
            stateOn.EnableShield = true;
            stateOn.Start();
            SearchReport cut = new ExactBfsSolver().SolveAStarReport(stateOn, 500_000,
                new SearchOptions { MaxCutCells = 1 });
            int cutShortest = OracleShortest(spec, 80_000, true, 1, out bool cutExact);
            Check(cut.MaxCutCells == 1, $"audit b{i}: MaxCutCells 报告字段");
            if (cutExact)
            {
                if (cutShortest >= 0)
                {
                    Check(cut.Status == "SOLVABLE" && cut.Steps == cutShortest,
                        $"audit b{i}: MaxCutCells=1 A*={cut.Status}/{cut.Steps} 应等于 oracle={cutShortest}");
                    Check(RouteReplay.Verify(stateOn, cut.Route, true, 1, -1, out string why),
                        $"audit b{i}: MaxCutCells=1 路线重放（{why}）");
                }
                else
                {
                    Check(cut.Status == "UNSOLVABLE" && cut.Exhaustive,
                        $"audit b{i}: MaxCutCells=1 无解应对齐 oracle（{cut.Status}）");
                }
            }
            compared++;
        }
        Section($"审计选项对拍: {compared} boards × (shield_off / MaxCutCells=1)");
    }

    // ── 8. 固定种子可观测指纹（重构前后必须逐位一致） ──────────
    private static void HashText(ref ulong hash, string text)
    {
        unchecked
        {
            hash ^= 0x9E3779B97F4A7C15UL;
            hash *= 1099511628211UL;
            foreach (char ch in text)
            {
                hash ^= ch;
                hash *= 1099511628211UL;
            }
        }
    }

    private void TestFixedSeedFingerprint()
    {
        ulong hash = 14695981039346656037UL;
        for (int b = 0; b < 10; b++)
        {
            var rng = new Rng(0xF00D0000UL + (ulong)b);
            LevelSpec spec = MakeSmallSolverSpec(rng, 3 + rng.Next(2), 3 + rng.Next(2));
            var st = new RuleState();
            st.Setup(spec);
            st.Start();
            var oracle = new Oracle(spec);
            oracle.Start();
            for (int s = 0; s < 24; s++)
            {
                Cell dir = ChooseDirection(rng, oracle);
                Godot.Collections.Dictionary res = st.Step(new Vector2I(dir.X, dir.Y));
                oracle.Step(dir);
                HashText(ref hash, OutcomeText(res));
                HashText(ref hash, StateText(st));
            }
            var s2 = new RuleState();
            s2.Setup(spec);
            s2.Start();
            Godot.Collections.Dictionary bfs = new ExactBfsSolver().Solve(s2, 300_000);
            s2.Start();
            SearchReport astar = new ExactBfsSolver().SolveAStarReport(s2, 300_000, new SearchOptions());
            HashText(ref hash, BfsText(bfs));
            HashText(ref hash, ReportText(astar));
        }
        GD.Print($"[parity] fixed-seed fingerprint = 0x{hash:X16}");
        if (ExpectedFingerprint != 0)
        {
            Check(hash == ExpectedFingerprint, $"固定种子指纹一致: 0x{hash:X16} == 0x{ExpectedFingerprint:X16}");
        }
    }
}
