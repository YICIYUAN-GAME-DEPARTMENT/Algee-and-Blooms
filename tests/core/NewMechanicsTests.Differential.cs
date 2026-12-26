using System;
using System.Collections.Generic;
using System.Text;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Audit;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>
/// NewMechanicsTests 差分部分：小棋盘无剪枝穷举真值 BFS vs ExactBfsSolver（BFS / A* / Existence），
/// 以及 RuleState.CheckDeadlock 保守性（Soundness）校验。
/// </summary>
public partial class NewMechanicsTests : Node
{
    private const int OracleNodeLimit = 50_000;
    private const int SolverBudget = 200_000;

    private sealed class OracleRng
    {
        private ulong _state;

        public OracleRng(ulong seed)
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
        public bool Chance(int num, int den) => Next(den) < num;
    }

    private readonly struct OracleResult
    {
        public readonly bool Converged;
        public readonly bool Solvable;
        public readonly int Steps;
        public readonly string Route;

        public OracleResult(bool converged, bool solvable, int steps, string route)
        {
            Converged = converged;
            Solvable = solvable;
            Steps = steps;
            Route = route;
        }
    }

    private void TestDifferentialSuite()
    {
        var rng = new OracleRng(0xBA1C2026UL);
        int compared = 0;
        int solvableCount = 0;
        int unsolvableCount = 0;
        int soundChecks = 0;
        var solver = new ExactBfsSolver();

        string[] kinds = { "B", "A1", "C", "MIX" };
        int[] counts = { 8, 8, 10, 10 };

        for (int g = 0; g < kinds.Length; g++)
        {
            string kind = kinds[g];
            int target = counts[g];
            int done = 0;
            int tries = 0;
            while (done < target && tries < target * 8)
            {
                tries++;
                LevelSpec spec = MakeRandomMechanicSpec(rng, kind);
                OracleResult oracle = SolveOracle(spec, OracleNodeLimit);
                if (!oracle.Converged)
                {
                    continue;
                }
                done++;
                compared++;
                if (oracle.Solvable) solvableCount++;
                else unsolvableCount++;

                string label = $"差分[{kind}#{done}]";
                var st = NewState(spec);
                string expectedStatus = oracle.Solvable ? "SOLVABLE" : "UNSOLVABLE";

                // 1. Exact BFS
                Godot.Collections.Dictionary bfs = solver.Solve(st, SolverBudget);
                string bfsStatus = bfs["status"].AsString();
                Check(bfsStatus == expectedStatus, $"{label}: BFS 状态 {bfsStatus} == 真值 {expectedStatus}");
                if (oracle.Solvable && bfsStatus == "SOLVABLE")
                {
                    int bfsSteps = bfs["steps"].AsInt32();
                    string bfsRoute = bfs["route"].AsString();
                    Check(bfsSteps == oracle.Steps, $"{label}: BFS 最短步数 {bfsSteps} == 真值 {oracle.Steps}");
                    Check(RouteReplay.Verify(st, bfsRoute, true, -1, -1, out string why),
                        $"{label}: BFS 路线重放通过 ({why})");
                }

                // 2. A*
                SearchReport astar = solver.SolveAStarReport(st, SolverBudget, new SearchOptions());
                Check(astar.Status == expectedStatus, $"{label}: A* 状态 {astar.Status} == 真值 {expectedStatus}");
                if (oracle.Solvable && astar.Status == "SOLVABLE")
                {
                    Check(astar.Steps == oracle.Steps, $"{label}: A* 最短步数 {astar.Steps} == 真值 {oracle.Steps}");
                    Check(RouteReplay.Verify(st, astar.Route, true, -1, -1, out string why),
                        $"{label}: A* 路线重放通过 ({why})");
                }

                // 3. Existence
                int tmax = oracle.Solvable ? oracle.Steps : 12;
                ExistenceResult ex = solver.SolveExistence(st, new ExistenceOptions { Tmax = tmax, NodeBudget = SolverBudget });
                string expEx = oracle.Solvable ? ExistenceResult.Solvable : ExistenceResult.Unsolvable;
                Check(ex.Status == expEx, $"{label}: Existence(T={tmax}) {ex.Status} == {expEx}");
                if (oracle.Solvable && oracle.Steps > 0)
                {
                    ExistenceResult exTight = solver.SolveExistence(st,
                        new ExistenceOptions { Tmax = oracle.Steps - 1, NodeBudget = SolverBudget });
                    Check(exTight.Status == ExistenceResult.Unsolvable,
                        $"{label}: Existence(T={oracle.Steps - 1}) 应无解，实际 {exTight.Status}");
                }

                // 4. 死局保守性：真值最优路线上每一步未赢前均不得误判死局
                if (oracle.Solvable)
                {
                    var live = NewState(spec);
                    bool neverFalseDead = true;
                    for (int i = 0; i < oracle.Route.Length; i++)
                    {
                        Cell dir = DirFromChar(oracle.Route[i]);
                        RuleState.StepOutcome stepOut = live.StepCore(dir);
                        if (!stepOut.Accepted || (stepOut.DeadlockMsg.Length > 0 && !stepOut.Won))
                        {
                            neverFalseDead = false;
                            break;
                        }
                        soundChecks++;
                    }
                    Check(neverFalseDead && live.Head.Equals(spec.Goal),
                        $"{label}: CheckDeadlock 在真值最优路线上零误判");
                }
            }
        }

        GD.Print($"[NewMechanicsTests] differential: compared={compared} solvable={solvableCount} unsolvable={unsolvableCount} soundChecks={soundChecks}");
        Check(compared >= 30, $"差分测试收敛样本充足（{compared}）");
        Check(solvableCount > 0 && unsolvableCount > 0, "差分测试同时覆盖可解与无解棋盘");
    }

    private static LevelSpec MakeRandomMechanicSpec(OracleRng rng, string kind)
    {
        int w = 4 + rng.Next(2); // 4 or 5
        int h = 3 + rng.Next(2); // 3 or 4
        var spec = MakeSpec(w, h, new Cell(0, 0), new Cell(w - 1, h - 1),
            4 + rng.Next(4), 1 + rng.Next(3), 2 + rng.Next(2), 1);
        var used = new HashSet<Cell> { spec.Spawn, spec.Goal };

        Cell Pick()
        {
            for (int i = 0; i < 60; i++)
            {
                Cell c = new(rng.Next(w), rng.Next(h));
                if (used.Add(c)) return c;
            }
            return new Cell(-1, -1);
        }

        // 0..2 obstacles
        int obsCount = rng.Next(3);
        for (int i = 0; i < obsCount; i++)
        {
            Cell c = Pick();
            if (c.X >= 0) spec.Obstacles.Add(c);
        }
        // 0..2 foods
        int foodCount = rng.Next(3);
        for (int i = 0; i < foodCount; i++)
        {
            Cell c = Pick();
            if (c.X >= 0) spec.Foods.Add(c);
        }
        // 0..1 regular mechanism
        if (kind == "B" || kind == "MIX" || rng.Chance(1, 2))
        {
            Cell mc = Pick();
            if (mc.X >= 0)
            {
                spec.MechCenters.Add(mc);
                spec.MechInitialLevels.Add(rng.Chance(1, 2) ? 0 : -1);
            }
        }
        // B
        if (kind == "B" || kind == "MIX")
        {
            int bCount = 1 + rng.Next(2);
            for (int i = 0; i < bCount; i++)
            {
                Cell bc = Pick();
                if (bc.X >= 0) spec.WiltingCells.Add(bc);
            }
        }
        // A1
        if (kind == "A1" || kind == "MIX")
        {
            int aCount = kind == "A1" ? 1 + rng.Next(2) : 1;
            for (int i = 0; i < aCount; i++)
            {
                Cell pad = new(rng.Next(w), rng.Next(h));
                Cell ctr = new(rng.Next(w), rng.Next(h));
                spec.TriggeredBlooms.Add(new TriggeredBloomSpec { Trigger = pad, Center = ctr, Level = rng.Next(2) });
            }
        }
        // C
        if (kind == "C" || kind == "MIX")
        {
            int kCount = kind == "C" ? 1 + rng.Next(2) : 1;
            int keyId = rng.Next(2);
            for (int i = 0; i < kCount; i++)
            {
                Cell kc = Pick();
                if (kc.X >= 0) spec.Keys.Add(new KeySpec { Cell = kc, KeyId = keyId });
            }
            Cell dc = Pick();
            if (dc.X >= 0)
            {
                int req = rng.Chance(1, 3) ? 0 : Math.Min(kCount, 1 + rng.Next(kCount));
                spec.Doors.Add(new DoorSpec { Cell = dc, KeyId = keyId, RequiredCount = req });
            }
        }
        return spec;
    }

    private static OracleResult SolveOracle(LevelSpec spec, int limit)
    {
        var st = NewState(spec, endOnDeadlock: false, suppressDeadlock: true);
        int interval = Math.Max(spec.GrowthInterval, 1);
        var startSnap = st.CaptureState();
        if (st.Head.Equals(spec.Goal))
        {
            return new OracleResult(true, true, 0, "");
        }
        string startKey = SnapshotKey(startSnap, interval);
        var queue = new Queue<(RuleState.RuleSnapshot Snap, string Route)>();
        var visited = new HashSet<string> { startKey };
        queue.Enqueue((startSnap, ""));

        while (queue.Count > 0)
        {
            if (visited.Count > limit)
            {
                return new OracleResult(false, false, -1, "");
            }
            var (snap, route) = queue.Dequeue();
            for (int di = 0; di < Dirs.Length; di++)
            {
                st.RestoreState(snap);
                RuleState.StepOutcome o = st.StepCore(Dirs[di]);
                if (!o.Accepted)
                {
                    continue;
                }
                string nextRoute = route + DirChars[di];
                if (o.Won || st.Head.Equals(spec.Goal))
                {
                    return new OracleResult(true, true, nextRoute.Length, nextRoute);
                }
                var nextSnap = st.CaptureState();
                string key = SnapshotKey(nextSnap, interval);
                if (visited.Add(key))
                {
                    queue.Enqueue((nextSnap, nextRoute));
                }
            }
        }
        return new OracleResult(true, false, -1, "");
    }

    private static string SnapshotKey(RuleState.RuleSnapshot s, int interval)
    {
        var sb = new StringBuilder(128);
        sb.Append(s.G).Append('|').Append(s.Steps % interval).Append('|').Append(s.MaxLen).Append('|');
        foreach (Cell c in s.Trail) sb.Append(c.X).Append(',').Append(c.Y).Append(';');
        sb.Append('|');
        AppendSorted(sb, s.Foods);
        sb.Append('|');
        AppendSorted(sb, s.WiltedCells);
        sb.Append('|');
        var idxs = new List<int>(s.TriggeredIndices);
        idxs.Sort();
        foreach (int idx in idxs) sb.Append(idx).Append(',');
        sb.Append('|');
        AppendSorted(sb, s.TriggeredMechCells);
        sb.Append('|');
        AppendSorted(sb, s.RemainingKeys.Keys);
        sb.Append('|');
        AppendSorted(sb, s.LockedDoorCells);
        sb.Append('|');
        AppendSorted(sb, s.Shielded);
        return sb.ToString();
    }

    private static void AppendSorted(StringBuilder sb, IEnumerable<Cell> cells)
    {
        var list = new List<Cell>(cells);
        list.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));
        foreach (Cell c in list) sb.Append(c.X).Append(',').Append(c.Y).Append(';');
    }

    private static Cell DirFromChar(char ch)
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
}
