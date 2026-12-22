using System;
using System.Collections.Generic;
using System.Text;
using Godot;
using Growth.Algorithms;

namespace Growth.Tests;

/// <summary>
/// RuleKernelParityTests 的独立 oracle（重构前口径）与文本格式化 / 方向选择辅助。
/// 与主文件同属一个 partial 测试类；不调用生产规则复算，只作为对拍基准。
/// </summary>
public partial class RuleKernelParityTests
{
    // ── 独立 oracle（重构前口径） ─────────────────────────────
    private struct StepFacts
    {
        public bool Accepted;
        public bool Truncated;
        public bool AteFood;
        public Cell FoodCell;
        public bool Grew;
        public bool Won;
        public bool Finished;
        public string DeadlockMsg;
        public List<Cell> AddedMechCells;
    }

    private sealed class Oracle
    {
        private const int Inf = 1 << 30;
        private readonly GridModel _grid;
        private readonly Cell _spawn;
        private readonly Cell _goal;
        private readonly Dictionary<Cell, int> _coverStep = new();
        private readonly List<Cell> _initialFoods = new();
        private readonly List<Cell> _mechCenters = new();
        private readonly List<int> _mechInitialLevels = new();
        private readonly int _initialMaxLen;
        private readonly int _foodLenGain;
        private readonly int _growthInterval;
        private readonly int _maxMechLevel;
        private readonly int _gMax;

        internal List<Cell> Trail = new();
        internal HashSet<Cell> Foods = new();
        internal HashSet<Cell> Shielded = new();
        internal HashSet<Cell> MechCells = new();
        internal int MaxLen;
        internal int Steps;
        internal int FoodEaten;
        internal int G;
        internal int ShieldVersion;
        internal bool Finished;
        internal bool EnableShield = true;
        internal bool EndOnDeadlock = true;
        internal bool SuppressDeadlockChecks;
        internal bool SuppressPathCheck;

        internal Oracle(LevelSpec spec)
        {
            _grid = new GridModel(spec.Origin, spec.Width, spec.Height);
            foreach (Cell c in spec.Floor) _grid.Floor.Add(c);
            foreach (Cell c in spec.Obstacles) _grid.Obstacles.Add(c);
            _spawn = spec.Spawn;
            _goal = spec.Goal;
            _initialMaxLen = Math.Max(spec.InitialMaxLen, 1);
            _growthInterval = Math.Max(spec.GrowthInterval, 1);
            _foodLenGain = spec.FoodLenGain;
            _maxMechLevel = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
            foreach (Cell c in spec.Foods) _initialFoods.Add(c);
            foreach (Cell c in spec.MechCenters) _mechCenters.Add(c);
            _gMax = 0;
            for (int i = 0; i < _mechCenters.Count; i++)
            {
                int a = i < spec.MechInitialLevels.Count ? spec.MechInitialLevels[i] : 0;
                a = Math.Clamp(a, MechanicShapes.MinLevel, _maxMechLevel);
                _mechInitialLevels.Add(a);
                _gMax = Math.Max(_gMax, _maxMechLevel - a);
            }
            BuildCoverStep();
        }

        private void BuildCoverStep()
        {
            _coverStep.Clear();
            if (_mechCenters.Count == 0) return;
            int endX = _grid.Origin.X + _grid.Width;
            int endY = _grid.Origin.Y + _grid.Height;
            for (int y = _grid.Origin.Y; y < endY; y++)
            {
                for (int x = _grid.Origin.X; x < endX; x++)
                {
                    Cell c = new Cell(x, y);
                    if (c.Equals(_spawn) || c.Equals(_goal)) continue;
                    if (!_grid.IsFloor(c)) continue;
                    int best = Inf;
                    for (int i = 0; i < _mechCenters.Count; i++)
                    {
                        int lv = MechanicShapes.CoverLevel(c - _mechCenters[i]);
                        if (lv > _maxMechLevel) continue;
                        int cs = Math.Max(0, lv - _mechInitialLevels[i]);
                        if (cs < best) best = cs;
                    }
                    if (best <= _gMax) _coverStep[c] = best;
                }
            }
        }

        internal Cell Head => Trail.Count > 0 ? Trail[^1] : _spawn;
        internal Cell Goal => _goal;

        internal void Start()
        {
            Trail.Clear();
            Trail.Add(_spawn);
            MaxLen = _initialMaxLen;
            Steps = 0;
            FoodEaten = 0;
            G = 0;
            ShieldVersion = 0;
            Finished = false;
            Shielded.Clear();
            Foods.Clear();
            foreach (Cell f in _initialFoods) Foods.Add(f);
            RefreshMechCells();
        }

        internal Oracle Clone()
        {
            var copy = (Oracle)MemberwiseClone();
            copy.Trail = new List<Cell>(Trail);
            copy.Foods = new HashSet<Cell>(Foods);
            copy.Shielded = new HashSet<Cell>(Shielded);
            copy.MechCells = new HashSet<Cell>(MechCells);
            return copy;
        }

        private int CoverStepOf(Cell c) => _coverStep.TryGetValue(c, out int v) ? v : Inf;

        internal List<Cell> GetClaimedCells()
        {
            var list = new List<Cell>();
            foreach (KeyValuePair<Cell, int> kv in _coverStep)
            {
                if (kv.Value <= G && !Shielded.Contains(kv.Key)) list.Add(kv.Key);
            }
            return list;
        }

        private void RefreshMechCells()
        {
            MechCells.Clear();
            foreach (Cell c in GetClaimedCells())
            {
                if (_grid.InBounds(c)) MechCells.Add(c);
            }
        }

        internal List<Cell> GetFutureRangeCells()
        {
            var list = new List<Cell>();
            foreach (KeyValuePair<Cell, int> kv in _coverStep)
            {
                if (kv.Value > G + 1 && !MechCells.Contains(kv.Key)) list.Add(kv.Key);
            }
            return list;
        }

        internal HashSet<Cell> GetNextGrowthCells()
        {
            var set = new HashSet<Cell>();
            foreach (KeyValuePair<Cell, int> kv in _coverStep)
            {
                if (kv.Value == G + 1 && !MechCells.Contains(kv.Key)) set.Add(kv.Key);
            }
            foreach (Cell c in Shielded)
            {
                if (!MechCells.Contains(c)) set.Add(c);
            }
            return set;
        }

        internal int GetMaxMechLevel()
        {
            if (_mechInitialLevels.Count == 0) return 0;
            int lv = int.MinValue;
            foreach (int a in _mechInitialLevels) lv = Math.Max(lv, Math.Min(a + G, _maxMechLevel));
            return lv;
        }

        internal List<int> GetMechLevels()
        {
            var list = new List<int>();
            foreach (int a in _mechInitialLevels) list.Add(Math.Min(a + G, _maxMechLevel));
            return list;
        }

        internal bool HasMechanisms => _mechCenters.Count > 0;
        internal int GetRemainingSteps() => Math.Max(MaxLen - Trail.Count, 0);
        internal int GetGrowthCountdown() => _growthInterval - (Steps % _growthInterval);

        internal RuleState.MoveKind ClassifyMove(Cell next)
        {
            if (!_grid.InBounds(next)) return RuleState.MoveKind.Rejected;
            if (Trail.Contains(next)) return RuleState.MoveKind.Body;
            if (_grid.IsBlocked(next, MechCells)) return RuleState.MoveKind.Rejected;
            if (Trail.Count >= MaxLen) return RuleState.MoveKind.Rejected;
            return RuleState.MoveKind.Walk;
        }

        private List<Cell> Grow()
        {
            var before = new HashSet<Cell>(GetClaimedCells());
            G = Math.Min(G + 1, _gMax);
            ShieldVersion++;
            Shielded.Clear();
            if (EnableShield)
            {
                foreach (Cell c in Trail)
                {
                    if (CoverStepOf(c) <= G) Shielded.Add(c);
                }
            }
            RefreshMechCells();
            var added = new List<Cell>();
            foreach (Cell c in GetClaimedCells())
            {
                if (!before.Contains(c)) added.Add(c);
            }
            return added;
        }

        internal string CheckDeadlock()
        {
            if (Finished || Head.Equals(_goal)) return "";
            if (!SuppressPathCheck && !_grid.HasPath(Head, _goal, MechCells)) return NoPathMessage;
            if (Trail.Count < MaxLen) return "";
            int reach = MaxLen - 1;
            Dictionary<Cell, int> dist = _grid.BfsDistMap(_spawn, MechCells);
            if (dist.TryGetValue(_goal, out int goalDist) && goalDist <= reach) return "";
            foreach (Cell f in Foods)
            {
                if (dist.TryGetValue(f, out int foodDist) && foodDist <= reach) return "";
            }
            return OutOfReachMessage;
        }

        internal StepFacts Step(Cell dir)
        {
            var outcome = new StepFacts { FoodCell = Cell.Zero, DeadlockMsg = "", AddedMechCells = null };
            if (Finished)
            {
                outcome.Finished = true;
                return outcome;
            }
            Cell next = new Cell(Head.X + dir.X, Head.Y + dir.Y);
            RuleState.MoveKind kind = ClassifyMove(next);
            if (kind == RuleState.MoveKind.Body)
            {
                int bodyIdx = Trail.IndexOf(next);
                Trail.RemoveRange(bodyIdx + 1, Trail.Count - bodyIdx - 1);
                Steps += 1;
                outcome.Accepted = true;
                outcome.Truncated = true;
            }
            else if (kind == RuleState.MoveKind.Walk)
            {
                Trail.Add(next);
                if (Foods.Remove(next))
                {
                    FoodEaten += 1;
                    MaxLen += _foodLenGain;
                    outcome.AteFood = true;
                    outcome.FoodCell = next;
                }
                Steps += 1;
                outcome.Accepted = true;
            }

            if (outcome.Accepted)
            {
                if (Steps > 0 && Steps % _growthInterval == 0)
                {
                    outcome.Grew = true;
                    outcome.AddedMechCells = Grow();
                }
                if (Head.Equals(_goal))
                {
                    outcome.Won = true;
                    Finished = true;
                }
                else if (!SuppressDeadlockChecks)
                {
                    outcome.DeadlockMsg = CheckDeadlock();
                    if (outcome.DeadlockMsg.Length > 0 && EndOnDeadlock) Finished = true;
                }
            }
            outcome.Finished = Finished;
            return outcome;
        }

        internal string Snapshot()
        {
            return SnapshotText(MaxLen, Steps, FoodEaten, Finished, Head,
                Trail, GetClaimedCells(), GetFutureRangeCells(), GetNextGrowthCells(),
                GetMaxMechLevel(), GetMechLevels(), HasMechanisms, GetRemainingSteps(), GetGrowthCountdown(),
                G, Foods, Shielded, MechCells);
        }

        internal string Key()
        {
            var sb = new StringBuilder();
            foreach (Cell c in Trail) sb.Append(c.X).Append(',').Append(c.Y).Append(';');
            sb.Append('|');
            AppendSortedKey(sb, Foods);
            sb.Append('|');
            AppendSortedKey(sb, Shielded);
            sb.Append('|');
            AppendSortedKey(sb, MechCells);
            sb.Append('|').Append(MaxLen).Append('|').Append(Steps % _growthInterval).Append('|').Append(G);
            return sb.ToString();
        }

        private static void AppendSortedKey(StringBuilder sb, IEnumerable<Cell> cells)
        {
            var list = new List<Cell>(cells);
            list.Sort((a, b) => a.X != b.X ? a.X.CompareTo(b.X) : a.Y.CompareTo(b.Y));
            foreach (Cell c in list) sb.Append(c.X).Append(',').Append(c.Y).Append(';');
        }
    }

    // ── 文本格式化 / 共享断言 ─────────────────────────────────
    private static string CellText(Cell c) => "(" + c.X + "," + c.Y + ")";

    private static void AppendCells(StringBuilder sb, IEnumerable<Cell> cells)
    {
        foreach (Cell c in cells) sb.Append(CellText(c));
    }

    private static void AppendSortedCells(StringBuilder sb, IEnumerable<Cell> cells)
    {
        var list = new List<Cell>(cells);
        list.Sort((a, b) => a.X != b.X ? a.X.CompareTo(b.X) : a.Y.CompareTo(b.Y));
        AppendCells(sb, list);
    }

    private static List<Cell> GodotCells(Godot.Collections.Array arr)
    {
        var list = new List<Cell>(arr.Count);
        foreach (Variant v in arr)
        {
            Vector2I p = v.AsVector2I();
            list.Add(new Cell(p.X, p.Y));
        }
        return list;
    }

    private static string SnapshotText(
        int maxLen, int steps, int foodEaten, bool finished, Cell head,
        IEnumerable<Cell> trail, IEnumerable<Cell> claimed, IEnumerable<Cell> future, IEnumerable<Cell> next,
        int maxMechLevel, IEnumerable<int> levels, bool hasMechanisms, int remainingSteps, int growthCountdown,
        int growthCount, IEnumerable<Cell> foods, IEnumerable<Cell> shielded, IEnumerable<Cell> mechCells)
    {
        var sb = new StringBuilder();
        sb.Append("max=").Append(maxLen).Append(";steps=").Append(steps).Append(";eaten=").Append(foodEaten)
            .Append(";fin=").Append(finished ? '1' : '0').Append(";head=").Append(CellText(head));
        sb.Append(";trail=");
        AppendCells(sb, trail);
        sb.Append(";claimed=");
        AppendSortedCells(sb, claimed);
        sb.Append(";future=");
        AppendSortedCells(sb, future);
        sb.Append(";next=");
        AppendSortedCells(sb, next);
        sb.Append(";maxMech=").Append(maxMechLevel).Append(";levels=");
        bool first = true;
        foreach (int lv in levels)
        {
            if (!first) sb.Append(',');
            first = false;
            sb.Append(lv);
        }
        sb.Append(";hasMech=").Append(hasMechanisms ? '1' : '0');
        sb.Append(";remain=").Append(remainingSteps).Append(";countdown=").Append(growthCountdown);
        sb.Append(";g=").Append(growthCount);
        sb.Append(";foods=");
        AppendSortedCells(sb, foods);
        sb.Append(";shielded=");
        AppendSortedCells(sb, shielded);
        sb.Append(";mech=");
        AppendSortedCells(sb, mechCells);
        return sb.ToString();
    }

    private static string StateText(RuleState st)
    {
        var levels = new List<int>();
        foreach (Variant v in st.GetMechLevels()) levels.Add(v.AsInt32());
        return SnapshotText(st.GetMaxLen(), st.GetSteps(), st.GetFoodEaten(), st.GetFinished(), st.Head,
            GodotCells(st.GetTrail()), GodotCells(st.GetClaimedCells()), GodotCells(st.GetFutureRangeCells()),
            GodotCells(st.GetNextGrowthCells()), st.GetMaxMechLevel(), levels, st.HasMechanisms(),
            st.GetRemainingSteps(), st.GetGrowthCountdown(), st.GrowthCount, st.RemainingFoods,
            st.ShieldedCells, st.MechCells);
    }

    private static string OutcomeText(bool accepted, bool truncated, bool ateFood, Cell foodCell, bool grew, bool won,
        string deadlockMsg, IEnumerable<Cell> added, IEnumerable<Cell> trail, int maxLen, int steps, bool finished)
    {
        var sb = new StringBuilder();
        sb.Append(accepted ? '1' : '0').Append(truncated ? '1' : '0').Append(ateFood ? '1' : '0');
        sb.Append('@').Append(foodCell.X).Append(',').Append(foodCell.Y);
        sb.Append(grew ? '1' : '0').Append(won ? '1' : '0');
        sb.Append(";msg=").Append(deadlockMsg ?? "").Append(";added=");
        AppendCells(sb, added);
        sb.Append(";trail=");
        AppendCells(sb, trail);
        sb.Append(";max=").Append(maxLen).Append(";steps=").Append(steps).Append(";fin=").Append(finished ? '1' : '0');
        return sb.ToString();
    }

    private static string OutcomeText(Godot.Collections.Dictionary res)
    {
        Vector2I food = res["food_cell"].AsVector2I();
        return OutcomeText(
            res["accepted"].AsBool(), res["truncated"].AsBool(), res["ate_food"].AsBool(),
            new Cell(food.X, food.Y), res["grew"].AsBool(), res["won"].AsBool(),
            res["deadlock_msg"].AsString(), GodotCells(res["added_mech_cells"].AsGodotArray()),
            GodotCells(res["trail"].AsGodotArray()), res["max_len"].AsInt32(), res["steps"].AsInt32(),
            res["finished"].AsBool());
    }

    private static string OutcomeText(RuleState st, RuleState.StepOutcome o)
    {
        return OutcomeText(o.Accepted, o.Truncated, o.AteFood, o.FoodCell, o.Grew, o.Won, o.DeadlockMsg ?? "",
            o.AddedMechCells ?? new List<Cell>(), GodotCells(st.GetTrail()), st.GetMaxLen(), st.GetSteps(),
            st.GetFinished());
    }

    private static string FactsText(StepFacts f, Oracle o)
    {
        return OutcomeText(f.Accepted, f.Truncated, f.AteFood, f.FoodCell, f.Grew, f.Won, f.DeadlockMsg ?? "",
            f.AddedMechCells ?? new List<Cell>(), o.Trail, o.MaxLen, o.Steps, o.Finished);
    }

    private static (RuleState State, Oracle Oracle) NewPair(LevelSpec spec, bool enableShield = true,
        bool endOnDeadlock = true, bool suppressPathCheck = false, bool suppressDeadlockChecks = false)
    {
        var st = new RuleState();
        st.Setup(spec);
        st.EnableShield = enableShield;
        st.SetEndOnDeadlock(endOnDeadlock);
        st.SuppressPathCheck = suppressPathCheck;
        st.SuppressDeadlockChecks = suppressDeadlockChecks;
        st.Start();
        var oracle = new Oracle(spec)
        {
            EnableShield = enableShield,
            EndOnDeadlock = endOnDeadlock,
            SuppressPathCheck = suppressPathCheck,
            SuppressDeadlockChecks = suppressDeadlockChecks,
        };
        oracle.Start();
        return (st, oracle);
    }

    private void CompareSnapshot(RuleState st, Oracle oracle, string tag)
    {
        string actual = StateText(st);
        string expected = oracle.Snapshot();
        Check(actual == expected, $"{tag}: state snapshot mismatch\n  rule={actual}\n  orac={expected}");
    }

    private StepFacts ExpectStep(RuleState st, Oracle oracle, Cell dir, string tag)
    {
        Godot.Collections.Dictionary res = st.Step(new Vector2I(dir.X, dir.Y));
        StepFacts facts = oracle.Step(dir);
        string actual = OutcomeText(res);
        string expected = FactsText(facts, oracle);
        Check(actual == expected, $"{tag}: Step outcome mismatch\n  rule={actual}\n  orac={expected}");
        CompareSnapshot(st, oracle, tag);
        string ruleDeadlock = st.CheckDeadlock();
        string oracleDeadlock = oracle.CheckDeadlock();
        Check(ruleDeadlock == oracleDeadlock, $"{tag}: CheckDeadlock rule='{ruleDeadlock}' orac='{oracleDeadlock}'");
        return facts;
    }

    private static Cell ChooseDirection(Rng rng, Oracle oracle)
    {
        int roll = rng.Next(100);
        if (roll < 20)
        {
            Cell head = oracle.Head;
            var bodyDirs = new List<Cell>();
            for (int i = 0; i < oracle.Trail.Count - 1; i++)
            {
                Cell c = oracle.Trail[i];
                int dx = c.X - head.X;
                int dy = c.Y - head.Y;
                if (Math.Abs(dx) + Math.Abs(dy) == 1) bodyDirs.Add(new Cell(dx, dy));
            }
            if (bodyDirs.Count > 0) return bodyDirs[rng.Next(bodyDirs.Count)];
        }
        if (roll < 55)
        {
            Cell head = oracle.Head;
            Cell bestDir = Cell.Zero;
            int best = int.MaxValue;
            int ties = 0;
            foreach ((int dx, int dy) in Dirs)
            {
                Cell n = new Cell(head.X + dx, head.Y + dy);
                if (oracle.ClassifyMove(n) == RuleState.MoveKind.Rejected) continue;
                int dist = Math.Abs(n.X - oracle.Goal.X) + Math.Abs(n.Y - oracle.Goal.Y);
                if (dist < best) { best = dist; bestDir = new Cell(dx, dy); ties = 1; }
                else if (dist == best)
                {
                    ties++;
                    if (rng.Next(ties) == 0) bestDir = new Cell(dx, dy);
                }
            }
            if (best != int.MaxValue) return bestDir;
        }
        if (roll < 80)
        {
            var valid = new List<Cell>();
            foreach ((int dx, int dy) in Dirs)
            {
                Cell n = new Cell(oracle.Head.X + dx, oracle.Head.Y + dy);
                if (oracle.ClassifyMove(n) != RuleState.MoveKind.Rejected) valid.Add(new Cell(dx, dy));
            }
            if (valid.Count > 0) return valid[rng.Next(valid.Count)];
        }
        (int ddx, int ddy) = Dirs[rng.Next(Dirs.Length)];
        return new Cell(ddx, ddy);
    }

}
