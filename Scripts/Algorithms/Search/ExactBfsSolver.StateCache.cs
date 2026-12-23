using System;
using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// ExactBfsSolver 的共享状态与缓存部分：SearchState / Connectivity / StateKey、只读快照字段、轨迹持久化栈、机关 shield 版本与连通性/死局缓存、静态必要条件、状态键。规则判定委托 RuleKernel。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{
    private static readonly Cell[] Directions =
    {
        new(-1, 0), new(1, 0), new(0, -1), new(0, 1),
    };

    private static readonly string[] DirChars = { "A", "D", "W", "S" };

    private sealed class SearchState
    {
        public int TrailId;
        public int FoodMask;
        public int WiltedMask;
        public int TriggeredMask;
        public ulong ShieldedMask;
        public ulong TriggeredCellsMask;
        public MechanismState Mechanism;
        public int Phase;
        public int MaxLen = 3;
        public int Parent = -1;
        public int DirIndex;
    }

    private sealed class Connectivity
    {
        public HashSet<Cell> ReachGoal = new();
        public Dictionary<Cell, int> DistS = new();
    }

    private readonly struct BlockedMasksKey : IEquatable<BlockedMasksKey>
    {
        private readonly ulong _shielded;
        private readonly ulong _triggered;

        public BlockedMasksKey(ulong shielded, ulong triggered)
        {
            _shielded = shielded;
            _triggered = triggered;
        }

        public bool Equals(BlockedMasksKey other) => _shielded == other._shielded && _triggered == other._triggered;
        public override bool Equals(object obj) => obj is BlockedMasksKey other && Equals(other);

        public override int GetHashCode()
        {
            unchecked
            {
                return (_shielded.GetHashCode() * 397) ^ _triggered.GetHashCode();
            }
        }
    }

    private readonly struct StateKey : IEquatable<StateKey>
    {
        private readonly int _trailId;
        private readonly int _foodMask;
        private readonly int _wiltedMask;
        private readonly int _triggeredMask;
        private readonly MechanismState _mechanism;
        private readonly int _phase;

        public StateKey(int trailId, int foodMask, int wiltedMask, int triggeredMask, MechanismState mechanism, int phase)
        {
            _trailId = trailId;
            _foodMask = foodMask;
            _wiltedMask = wiltedMask;
            _triggeredMask = triggeredMask;
            _mechanism = mechanism;
            _phase = phase;
        }

        public bool Equals(StateKey other)
        {
            return _trailId == other._trailId
                && _foodMask == other._foodMask
                && _wiltedMask == other._wiltedMask
                && _triggeredMask == other._triggeredMask
                && _mechanism.Equals(other._mechanism)
                && _phase == other._phase;
        }

        public override bool Equals(object obj) => obj is StateKey other && Equals(other);

        public override int GetHashCode()
        {
            unchecked
            {
                int h = (int)2166136261;
                h = (h ^ _trailId) * 16777619;
                h = (h ^ _foodMask) * 16777619;
                h = (h ^ _wiltedMask) * 16777619;
                h = (h ^ _triggeredMask) * 16777619;
                h = (h ^ _mechanism.Growth) * 16777619;
                h = (h ^ _mechanism.ShieldVersion) * 16777619;
                h = (h ^ _phase) * 16777619;
                return h;
            }
        }
    }

    private GridModel _grid = new(Cell.Zero, 1, 1);
    private Cell _spawn = Cell.Zero;
    private Cell _goal = Cell.Zero;
    private Dictionary<Cell, int> _coverStep = new();
    private readonly List<Cell> _coverCells = new();
    private readonly Dictionary<Cell, int> _coverIndex = new();
    private readonly List<Cell> _foodCells = new();
    private readonly Dictionary<Cell, int> _foodIndex = new();
    private readonly List<Cell> _wiltingCells = new();
    private readonly Dictionary<Cell, int> _wiltingIndex = new();
    private readonly HashSet<Cell> _allWiltingCells = new();
    private readonly List<TriggeredBloomSpec> _triggeredSpecs = new();
    private readonly List<List<Cell>> _triggeredTargets = new();
    private readonly Dictionary<Cell, List<int>> _triggeredPadIndex = new();
    private readonly List<Cell> _triggeredCells = new();
    private readonly Dictionary<Cell, int> _triggeredCellIndex = new();
    private ulong _initialShieldMask;
    private int _initialMaxLen = 3;
    private int _foodLenGain = 2;
    private int _interval = 6;
    private int _gMax;
    private bool _enableShield = true;
    private int _maxCutCells = -1;
    private Dictionary<Cell, int> _staticDistToGoal;

    private readonly List<Cell> _tnCell = new();
    private readonly List<int> _tnParent = new();
    private readonly List<int> _tnDepth = new();
    private readonly Dictionary<long, int> _tnMap = new();

    private readonly Dictionary<MechanismState, Connectivity> _connCache = new();
    /// <summary>(shield 位图, A1 触发占格位图) → 版本号（同一轮搜索内双射；供 StateKey / _connCache 复用 MechanismState 键）。</summary>
    private readonly Dictionary<BlockedMasksKey, int> _shieldVersions = new();
    private int _nextShieldVersion;

    // ── 初始化 ────────────────────────────────────────────────
    private void Setup(RuleState state)
    {
        _grid = state.Grid;
        _spawn = state.Spawn;
        _goal = state.Goal;
        _coverStep = new Dictionary<Cell, int>(state.CoverSteps);
        _initialMaxLen = state.InitialMaxLen;
        _foodLenGain = state.FoodLenGain;
        _interval = state.GrowthInterval;
        _gMax = state.GMax;
        _enableShield = state.EnableShield;
        _maxCutCells = -1;
        _staticDistToGoal = null;

        _coverCells.Clear();
        _coverIndex.Clear();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (_grid.Obstacles.Contains(kv.Key))
            {
                continue; // 障碍格永远不可走，不需要进 shielded 位图
            }
            _coverIndex[kv.Key] = _coverCells.Count;
            _coverCells.Add(kv.Key);
        }

        _foodCells.Clear();
        _foodIndex.Clear();
        foreach (Cell f in state.InitialFoodList)
        {
            _foodIndex[f] = _foodCells.Count;
            _foodCells.Add(f);
        }

        // 构建机关 A1 踏板索引与目标格位图索引（独立于 _coverIndex，不挤占常规 63 格配额）。
        _triggeredSpecs.Clear();
        _triggeredTargets.Clear();
        _triggeredPadIndex.Clear();
        _triggeredCells.Clear();
        _triggeredCellIndex.Clear();
        for (int i = 0; i < state.TriggeredSpecs.Count; i++)
        {
            TriggeredBloomSpec tb = state.TriggeredSpecs[i];
            _triggeredSpecs.Add(tb);
            List<Cell> targets = state.TriggeredTargets[i];
            _triggeredTargets.Add(targets);
            if (!_triggeredPadIndex.TryGetValue(tb.Trigger, out List<int> list))
            {
                list = new List<int>();
                _triggeredPadIndex[tb.Trigger] = list;
            }
            list.Add(i);
            foreach (Cell tc in targets)
            {
                if (!_triggeredCellIndex.ContainsKey(tc))
                {
                    _triggeredCellIndex[tc] = _triggeredCells.Count;
                    _triggeredCells.Add(tc);
                }
            }
        }

        // 只为落在常规花丛覆盖范围 或 A1 触发目标范围内（且非障碍）的有效 B 格分配 WiltedMask bit。
        _wiltingCells.Clear();
        _wiltingIndex.Clear();
        _allWiltingCells.Clear();
        _initialShieldMask = 0UL;
        foreach (Cell b in state.InitialWiltingList)
        {
            _allWiltingCells.Add(b);
            bool inRegular = _coverIndex.TryGetValue(b, out int ci);
            bool inTriggered = _triggeredCellIndex.ContainsKey(b);
            if (inRegular || inTriggered)
            {
                _wiltingIndex[b] = _wiltingCells.Count;
                _wiltingCells.Add(b);
                if (inRegular && RuleKernel.IsShieldedAfterGrowth(_coverStep, b, 0))
                {
                    _initialShieldMask |= 1UL << ci;
                }
            }
        }

        _connCache.Clear();
        _shieldVersions.Clear();
        _shieldVersions[new BlockedMasksKey(0UL, 0UL)] = 0;
        _nextShieldVersion = 1;
    }

    // ── 轨迹持久化栈 ──────────────────────────────────────────
    private int InitTrail(Cell root)
    {
        _tnCell.Clear();
        _tnParent.Clear();
        _tnDepth.Clear();
        _tnMap.Clear();
        _tnCell.Add(root);
        _tnParent.Add(-1);
        _tnDepth.Add(1);
        return 0;
    }

    private int Push(int parentId, Cell c)
    {
        long key = (long)parentId * 65536 + CellIndex(c);
        if (_tnMap.TryGetValue(key, out int existing))
        {
            return existing;
        }
        int id = _tnCell.Count;
        _tnCell.Add(c);
        _tnParent.Add(parentId);
        _tnDepth.Add(_tnDepth[parentId] + 1);
        _tnMap[key] = id;
        return id;
    }

    private int FindInTrail(int id, Cell c)
    {
        int cur = id;
        while (cur >= 0)
        {
            if (_tnCell[cur].Equals(c))
            {
                return cur;
            }
            cur = _tnParent[cur];
        }
        return -1;
    }

    private int CellIndex(Cell c)
    {
        return (c.Y - _grid.Origin.Y) * _grid.Width + (c.X - _grid.Origin.X);
    }

    // ── 死局（规则判定委托共享内核 RuleKernel；本类只保留搜索表示与缓存） ──
    /// <summary>与 RuleState.CheckDeadlock 同口径（共享 RuleKernel.EvaluateDeadlock），但用搜索态自己的连通性缓存。</summary>
    private bool AliveAfterMove(int trailId, int foodMask, int ml, int g, ulong shieldedMask, ulong triggeredCellsMask = 0UL)
    {
        Connectivity conn = EnsureConnectivity(g, shieldedMask, triggeredCellsMask);
        Cell h = _tnCell[trailId];
        // 与 RuleState.CheckDeadlock 对齐：头部自身可能被机关占用（shield_off 审计），
        // 但只要存在一个可走邻格能到终点，仍不算死局（RuleKernel.HasPath 同口径）。
        bool hasPath = conn.ReachGoal.Contains(h) || HasReachableNeighbor(h, conn.ReachGoal);
        int trailLength = _tnDepth[trailId];
        bool goalWithinReach = false;
        bool foodWithinReach = false;
        if (hasPath && trailLength >= ml)
        {
            int limit = RuleKernel.ReachLimit(ml);
            goalWithinReach = RuleKernel.WithinReach(conn.DistS, _goal, limit);
            if (!goalWithinReach)
            {
                for (int i = 0; i < _foodCells.Count; i++)
                {
                    if ((foodMask & (1 << i)) != 0)
                    {
                        continue;
                    }
                    if (RuleKernel.WithinReach(conn.DistS, _foodCells[i], limit))
                    {
                        foodWithinReach = true;
                        break;
                    }
                }
            }
        }
        return RuleKernel.EvaluateDeadlock(false, false, true, hasPath, trailLength, ml,
            goalWithinReach, foodWithinReach) == RuleKernel.DeadlockKind.None;
    }

    private bool HasReachableNeighbor(Cell cell, HashSet<Cell> reachGoal)
    {
        foreach (Cell n in GridModel.Neighbors(cell))
        {
            if (reachGoal.Contains(n))
            {
                return true;
            }
        }
        return false;
    }

    /// <summary>缓存每个 MechanismState（g + shield/A1占格版本）的：能到 E 的格集合、从 S 出发的距离。</summary>
    private Connectivity EnsureConnectivity(int g, ulong shieldedMask, ulong triggeredCellsMask)
    {
        var key = new MechanismState(g, ShieldVersionOf(shieldedMask, triggeredCellsMask));
        if (_connCache.TryGetValue(key, out Connectivity cached))
        {
            return cached;
        }
        var shield = new RuleKernel.ShieldMaskLookup(_coverIndex, shieldedMask);
        var extra = new RuleKernel.ExtraBlockedMaskLookup(_triggeredCellIndex, triggeredCellsMask);
        var rec = new Connectivity
        {
            ReachGoal = RuleKernel.BfsRegion(_grid, _goal, _spawn, _goal, _coverStep, g, shield, extra),
            DistS = RuleKernel.BfsDistances(_grid, _spawn, _spawn, _goal, _coverStep, g, shield, extra),
        };
        _connCache[key] = rec;
        return rec;
    }

    /// <summary>同一轮搜索内 (shield 位图, A1 占格位图) 与版本号的双射（新组合分配新版本，旧组合复用旧版本）。</summary>
    private int ShieldVersionOf(ulong shieldedMask, ulong triggeredCellsMask = 0UL)
    {
        var key = new BlockedMasksKey(shieldedMask, triggeredCellsMask);
        if (_shieldVersions.TryGetValue(key, out int version))
        {
            return version;
        }
        version = _nextShieldVersion++;
        _shieldVersions[key] = version;
        return version;
    }

    // ── 静态必要条件 ──────────────────────────────────────────
    /// <summary>
    /// 最宽松障碍集（只算 cover_step=0 的初始机关格）都吃不到 E -> 必然无解。
    /// tmax 额外约束最短步数（存在性门使用；默认不限）。
    /// </summary>
    private bool NecessaryPass(int tmax = int.MaxValue)
    {
        var blocked = new HashSet<Cell>();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (kv.Value <= 0 && !_allWiltingCells.Contains(kv.Key))
            {
                blocked.Add(kv.Key);
            }
        }
        Dictionary<Cell, int> dist = RuleKernel.BfsStaticDistances(_grid, _spawn, _spawn, _goal, blocked);
        int l = _initialMaxLen;
        var remaining = new List<Cell>(_foodCells);
        bool changed = true;
        while (changed)
        {
            changed = false;
            for (int i = remaining.Count - 1; i >= 0; i--)
            {
                Cell f = remaining[i];
                if (dist.TryGetValue(f, out int fd) && fd <= l - 1)
                {
                    remaining.RemoveAt(i);
                    l += _foodLenGain;
                    changed = true;
                }
            }
        }
        return dist.TryGetValue(_goal, out int goalDist) && goalDist <= Math.Min(l - 1, tmax);
    }

    // ── 结果 ──────────────────────────────────────────────────
    private StateKey Key(SearchState s)
    {
        return new StateKey(s.TrailId, s.FoodMask, s.WiltedMask, s.TriggeredMask, s.Mechanism, s.Phase);
    }
}
