using System;
using System.Collections.Generic;
using Godot;
using Growth.Algorithms.Generation;

namespace Growth.Algorithms.Search;

/// <summary>
/// 有界胜利路线枚举器（M16 funnel_width 使用）。
/// 在真实 RuleState 上 DFS，限制长度与节点预算；返回长度 ≤ maxSteps 的胜利路线数（状态去重，数量级近似）。
/// 不改动 ExactBfsSolver 的 UNKNOWN / 最短解语义，两者互不替代。
/// </summary>
public sealed class BoundedRouteEnumerator
{
    public sealed class Result
    {
        public int Count { get; set; }
        public bool Truncated { get; set; }
        public int Nodes { get; set; }
        /// <summary>按（胜利路线长度 → 条数）分组；用于最优 / 近优多重解统计。</summary>
        public Dictionary<int, int> CountBySteps { get; set; } = new();
        /// <summary>CollectRoutes=true 时收集到的代表路线（每个状态去重后一条）。</summary>
        public List<string> Routes { get; set; } = new();
    }

    private static readonly Cell[] Directions =
    {
        new(-1, 0), new(1, 0), new(0, -1), new(0, 1),
    };

    private readonly struct StateKey : IEquatable<StateKey>
    {
        private readonly ulong _trailHash;
        private readonly ulong _foodMask;
        private readonly ulong _shieldMask;
        private readonly int _g;
        private readonly int _phase;

        public StateKey(ulong trailHash, ulong foodMask, ulong shieldMask, int g, int phase)
        {
            _trailHash = trailHash;
            _foodMask = foodMask;
            _shieldMask = shieldMask;
            _g = g;
            _phase = phase;
        }

        public bool Equals(StateKey other)
        {
            return _trailHash == other._trailHash
                && _foodMask == other._foodMask
                && _shieldMask == other._shieldMask
                && _g == other._g
                && _phase == other._phase;
        }

        public override bool Equals(object obj) => obj is StateKey other && Equals(other);

        public override int GetHashCode()
        {
            unchecked
            {
                ulong h = 14695981039346656037UL;
                h = (h ^ _trailHash) * 1099511628211UL;
                h = (h ^ _foodMask) * 1099511628211UL;
                h = (h ^ _shieldMask) * 1099511628211UL;
                h = (h ^ (uint)_g) * 1099511628211UL;
                h = (h ^ (uint)_phase) * 1099511628211UL;
                return (int)(h ^ (h >> 32));
            }
        }
    }

    private readonly Dictionary<Cell, int> _foodIndex = new();
    private readonly Dictionary<Cell, int> _coverIndex = new();
    private readonly HashSet<StateKey> _visited = new();
    private readonly Dictionary<Cell, int> _distToGoal = new();

    private RuleState _state;
    private Cell _goal;
    private int _interval = 1;
    private int _nodeBudget;
    private int _maxSteps;
    private int _maxCount;
    private int _nodes;
    private int _count;
    private bool _truncated;
    private readonly Dictionary<int, int> _countBySteps = new();
    private bool _collectRoutes;
    private bool _ignoreTrace;
    private int _maxRoutes;
    private char[] _path;
    private readonly List<string> _routes = new();
    private int _maxMilliseconds;
    private long _startedTicks;

    public Result Enumerate(LevelSpec spec, int maxSteps, int nodeBudget, int maxCount = 2000,
        RuleState reusableState = null, bool collectRoutes = false, bool ignoreTrace = false,
        int maxMilliseconds = 0)
    {
        var result = new Result();
        if (maxSteps < 1)
        {
            return result;
        }

        _state = reusableState ?? new RuleState();
        _state.SuppressDeadlockChecks = true;
        _state.SuppressPathCheck = true;
        _state.ResetToSpec(spec);
        _goal = spec.Goal;
        _interval = Math.Max(spec.GrowthInterval, 1);
        _nodeBudget = Math.Max(nodeBudget, 1);
        _maxSteps = maxSteps;
        _maxCount = Math.Max(maxCount, 1);
        _nodes = 0;
        _count = 0;
        _truncated = false;
        _countBySteps.Clear();
        _visited.Clear();
        _collectRoutes = collectRoutes;
        _ignoreTrace = ignoreTrace;
        _maxRoutes = Math.Max(maxCount, 1);
        _routes.Clear();
        _path = _collectRoutes ? new char[Math.Max(_maxSteps, 1)] : null;
        _maxMilliseconds = Math.Max(0, maxMilliseconds);
        _startedTicks = System.Diagnostics.Stopwatch.GetTimestamp();

        BuildIndexes(spec);
        BuildDistToGoal(spec);

        Dfs(_state, 0);

        result.Count = _count;
        result.Truncated = _truncated;
        result.Nodes = _nodes;
        result.CountBySteps = new Dictionary<int, int>(_countBySteps);
        result.Routes = _collectRoutes ? new List<string>(_routes) : new List<string>();
        return result;
    }

    private void BuildIndexes(LevelSpec spec)
    {
        _foodIndex.Clear();
        foreach (Cell food in spec.Foods)
        {
            if (!_foodIndex.ContainsKey(food))
            {
                _foodIndex[food] = _foodIndex.Count;
            }
        }
        _coverIndex.Clear();
        foreach (KeyValuePair<Cell, int> kv in _state.CoverSteps)
        {
            if (!_coverIndex.ContainsKey(kv.Key))
            {
                _coverIndex[kv.Key] = _coverIndex.Count;
            }
        }
    }

    private void BuildDistToGoal(LevelSpec spec)
    {
        var grid = new GridModel(spec.Origin, spec.Width, spec.Height);
        foreach (Cell c in spec.Floor)
        {
            grid.Floor.Add(c);
        }
        foreach (Cell c in spec.Obstacles)
        {
            grid.Obstacles.Add(c);
        }
        _distToGoal.Clear();
        var empty = new HashSet<Cell>();
        foreach (KeyValuePair<Cell, int> kv in grid.BfsDistMap(spec.Goal, empty))
        {
            _distToGoal[kv.Key] = kv.Value;
        }
    }

    private void Dfs(RuleState st, int steps)
    {
        if (_truncated)
        {
            return;
        }
        _nodes++;
        if (_nodes > _nodeBudget)
        {
            _truncated = true;
            return;
        }
        if ((_nodes & 0x1FF) == 0 && !_ignoreTrace && GenerationTrace.Expired)
        {
            _truncated = true;
            return;
        }
        if (_maxMilliseconds > 0 && (_nodes & 0x1FF) == 0)
        {
            double elapsedMs = (System.Diagnostics.Stopwatch.GetTimestamp() - _startedTicks)
                * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
            if (elapsedMs >= _maxMilliseconds)
            {
                _truncated = true;
                return;
            }
        }
        if (st.Head.Equals(_goal))
        {
            _count++;
            _countBySteps[steps] = _countBySteps.TryGetValue(steps, out int bySteps)
                ? bySteps + 1
                : 1;
            if (_collectRoutes && _path != null)
            {
                _routes.Add(new string(_path, 0, Math.Min(steps, _path.Length)));
                if (_routes.Count >= _maxRoutes)
                {
                    _truncated = true;
                }
            }
            if (_count >= _maxCount)
            {
                _truncated = true;
            }
            return;
        }
        if (steps >= _maxSteps)
        {
            return;
        }
        if (_distToGoal.TryGetValue(st.Head, out int toGoal) && steps + toGoal > _maxSteps)
        {
            return;
        }

        var key = new StateKey(
            TrailHash(st.Trail),
            FoodMask(st),
            ShieldMask(st),
            st.GrowthCount,
            st.GetSteps() % _interval);
        if (!_visited.Add(key))
        {
            return;
        }

        // 按静态终点距离排序：先找到可行解，再在预算内继续枚举；
        // 不改变计数语义，只改善截断时的下界质量。
        Cell[] ordered = new Cell[4];
        int orderedCount = 0;
        foreach (Cell dir in Directions)
        {
            Cell next = new(st.Head.X + dir.X, st.Head.Y + dir.Y);
            if (st.ClassifyMove(next) == RuleState.MoveKind.Rejected)
            {
                continue;
            }
            ordered[orderedCount++] = dir;
        }
        for (int i = 1; i < orderedCount; i++)
        {
            Cell sortKey = ordered[i];
            int keyDist = DistToGoal(st.Head + sortKey);
            int j = i - 1;
            while (j >= 0 && DistToGoal(st.Head + ordered[j]) > keyDist)
            {
                ordered[j + 1] = ordered[j];
                j--;
            }
            ordered[j + 1] = sortKey;
        }

        for (int i = 0; i < orderedCount; i++)
        {
            Cell dir = ordered[i];
            if (_path != null && steps < _path.Length)
            {
                _path[steps] = CharForDir(dir);
            }
            RuleState.RuleSnapshot snapshot = st.CaptureState();
            st.Step(new Vector2I(dir.X, dir.Y));
            Dfs(st, steps + 1);
            st.RestoreState(snapshot);
            if (_truncated)
            {
                return;
            }
        }
    }

    private static char CharForDir(Cell dir)
    {
        if (dir.Equals(new Cell(-1, 0)))
        {
            return 'A';
        }
        if (dir.Equals(new Cell(1, 0)))
        {
            return 'D';
        }
        if (dir.Equals(new Cell(0, -1)))
        {
            return 'W';
        }
        if (dir.Equals(new Cell(0, 1)))
        {
            return 'S';
        }
        return '?';
    }

    private int DistToGoal(Cell cell)
    {
        return _distToGoal.TryGetValue(cell, out int dist) ? dist : int.MaxValue;
    }

    private ulong FoodMask(RuleState st)
    {
        ulong mask = 0;
        foreach (Cell food in st.RemainingFoods)
        {
            if (_foodIndex.TryGetValue(food, out int index) && index < 64)
            {
                mask |= 1UL << index;
            }
        }
        return mask;
    }

    private ulong ShieldMask(RuleState st)
    {
        ulong mask = 0;
        foreach (Cell cell in st.ShieldedCells)
        {
            if (_coverIndex.TryGetValue(cell, out int index) && index < 64)
            {
                mask |= 1UL << index;
            }
        }
        return mask;
    }

    private static ulong TrailHash(IReadOnlyList<Cell> trail)
    {
        ulong h = 14695981039346656037UL;
        foreach (Cell c in trail)
        {
            h = (h ^ (uint)c.X) * 1099511628211UL;
            h = (h ^ (uint)c.Y) * 1099511628211UL;
        }
        return h;
    }
}
