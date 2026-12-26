using System;
using System.Collections.Generic;

namespace Growth.Algorithms;

/// <summary>
/// 共享规则内核（RuleState 与 ExactBfsSolver 共同调用，基础规则的唯一定义处）。
/// 负责：机关覆盖时刻表、可走/机关占格判定（含身体遮挡 shield）、移动分类与吃食增益、
/// 生长节拍与护盾刷新判定、死局判定、基于同一可走判定的 BFS 连通性。
/// 不负责：状态存储（RuleState 用集合/列表，求解器用轨迹树/位图）、搜索顺序、预算与缓存生命周期。
/// 玩法权威仍见 docs/design/功能需求文档.md §4.1–4.5；规则调整只改本内核及调用方的状态写入。
/// </summary>
internal static class RuleKernel
{
    internal const int INF = 1 << 30;

    internal const string DeadlockNoPathMessage = "无路可走… 重开吧";
    internal const string DeadlockOutOfReachMessage = "管道不够长啊… 摘不到蓝花也捡不到花瓣";

    /// <summary>移动分类（与 RuleState.MoveKind 同值；求解器不再另造语义）。</summary>
    internal enum RuleMoveKind
    {
        Rejected,
        Body,
        Walk,
    }

    /// <summary>死局分类：None=仍可继续；NoPath=头→终点无通路；OutOfReach=身长已满且 E/食物均超可达半径。</summary>
    internal enum DeadlockKind
    {
        None,
        NoPath,
        OutOfReach,
    }

    // ── 机关覆盖时刻表（由 RuleState.Setup 调用；求解器只读 RuleState.CoverSteps） ──
    /// <summary>
    /// 计算每格第一次被机关覆盖的生长次数：只写 floor 内且不是 S/E 的格；
    /// 与旧 RuleState.BuildCoverStep 完全同序（y 外层 / x 内层，字典插入顺序也被下游数组顺序依赖）。
    /// </summary>
    internal static void BuildCoverSchedule(GridModel grid, Cell spawn, Cell goal,
        IReadOnlyList<Cell> centers, IReadOnlyList<int> initialLevels, int maxMechanismLevel, int gMax,
        Dictionary<Cell, int> result)
    {
        result.Clear();
        if (centers.Count == 0)
        {
            return;
        }
        int endX = grid.Origin.X + grid.Width;
        int endY = grid.Origin.Y + grid.Height;
        for (int y = grid.Origin.Y; y < endY; y++)
        {
            for (int x = grid.Origin.X; x < endX; x++)
            {
                Cell c = new(x, y);
                if (c.Equals(spawn) || c.Equals(goal))
                {
                    continue;
                }
                if (!grid.IsFloor(c))
                {
                    continue;
                }
                int best = INF;
                for (int i = 0; i < centers.Count; i++)
                {
                    int step = CoverStepForCenter(centers[i], initialLevels[i], c, maxMechanismLevel);
                    if (step < best)
                    {
                        best = step;
                    }
                }
                if (best <= gMax)
                {
                    result[c] = best;
                }
            }
        }
    }

    private static int CoverStepForCenter(Cell center, int initialLevel, Cell cell, int maxMechanismLevel)
    {
        int lv = MechanicShapes.CoverLevel(cell - center);
        if (lv > maxMechanismLevel)
        {
            return INF;
        }
        return Math.Max(0, lv - initialLevel);
    }

    /// <summary>
    /// 计算机关 A1（触发绽放花）在给定中心与固定等级下可覆盖的有效地板格（排除越界、非地板、障碍与 S/E）。
    /// 复用 MechanicShapes.CoverLevel 八边形形状表，y 外层 / x 内层保证顺序确定性。
    /// </summary>
    internal static List<Cell> BuildTriggeredBloomCells(GridModel grid, Cell spawn, Cell goal, Cell center, int level)
    {
        var cells = new List<Cell>();
        int clamped = Math.Clamp(level, 0, MechanicShapes.MaxLevel);
        (int _, int k) = MechanicShapes.Radius(clamped);
        for (int dy = -k; dy <= k; dy++)
        {
            for (int dx = -k; dx <= k; dx++)
            {
                Cell d = new(dx, dy);
                if (MechanicShapes.CoverLevel(d) > clamped)
                {
                    continue;
                }
                Cell c = new(center.X + dx, center.Y + dy);
                if (c.Equals(spawn) || c.Equals(goal))
                {
                    continue;
                }
                if (!grid.InBounds(c) || !grid.IsFloor(c) || grid.Obstacles.Contains(c))
                {
                    continue;
                }
                cells.Add(c);
            }
        }
        return cells;
    }

    // ── 可走 / 机关占格（唯一 Blocked 口径） ─────────────────────
    /// <summary>shield（身体遮挡）查询抽象；RuleState 传集合视图，求解器传 cover 位图视图。</summary>
    internal interface IShieldLookup
    {
        bool IsShielded(Cell cell);
    }

    /// <summary>额外瞬发阻挡查询抽象（如机关 A1 已绽放的永久占格）；无扩展阻挡时传 EmptyExtraBlocked。</summary>
    internal interface IExtraBlockedLookup
    {
        bool IsExtraBlocked(Cell cell);
    }

    internal readonly struct EmptyExtraBlocked : IExtraBlockedLookup
    {
        public bool IsExtraBlocked(Cell cell) => false;
    }

    internal readonly struct ExtraBlockedSetLookup : IExtraBlockedLookup
    {
        private readonly IReadOnlySet<Cell> _cells;

        internal ExtraBlockedSetLookup(IReadOnlySet<Cell> cells)
        {
            _cells = cells;
        }

        public bool IsExtraBlocked(Cell cell) => _cells != null && _cells.Contains(cell);
    }

    internal readonly struct ExtraBlockedMaskLookup : IExtraBlockedLookup
    {
        private readonly IReadOnlyDictionary<Cell, int> _index;
        private readonly ulong _mask;

        internal ExtraBlockedMaskLookup(IReadOnlyDictionary<Cell, int> index, ulong mask)
        {
            _index = index;
            _mask = mask;
        }

        public bool IsExtraBlocked(Cell cell)
        {
            return _mask != 0UL && _index != null && _index.TryGetValue(cell, out int i) && (_mask & (1UL << i)) != 0UL;
        }
    }

    internal readonly struct CombinedExtraBlockedLookup<TFirst, TSecond> : IExtraBlockedLookup
        where TFirst : struct, IExtraBlockedLookup
        where TSecond : struct, IExtraBlockedLookup
    {
        private readonly TFirst _first;
        private readonly TSecond _second;

        internal CombinedExtraBlockedLookup(TFirst first, TSecond second)
        {
            _first = first;
            _second = second;
        }

        public bool IsExtraBlocked(Cell cell) => _first.IsExtraBlocked(cell) || _second.IsExtraBlocked(cell);
    }

    /// <summary>RuleState 的 shielded 集合视图。</summary>
    internal readonly struct ShieldSetLookup : IShieldLookup
    {
        private readonly IReadOnlySet<Cell> _cells;

        internal ShieldSetLookup(IReadOnlySet<Cell> cells)
        {
            _cells = cells;
        }

        public bool IsShielded(Cell cell) => _cells.Contains(cell);
    }

    /// <summary>求解器的 shielded 位图视图（位序 = Setup 时建立的 cover 索引）。</summary>
    internal readonly struct ShieldMaskLookup : IShieldLookup
    {
        private readonly IReadOnlyDictionary<Cell, int> _coverIndex;
        private readonly ulong _mask;

        internal ShieldMaskLookup(IReadOnlyDictionary<Cell, int> coverIndex, ulong mask)
        {
            _coverIndex = coverIndex;
            _mask = mask;
        }

        public bool IsShielded(Cell cell)
        {
            return _coverIndex.TryGetValue(cell, out int index) && (_mask & (1UL << index)) != 0;
        }
    }

    /// <summary>该格在 growth 次生长后是否已被机关覆盖（coverStep ≤ g）。</summary>
    internal static bool IsCoveredAt(IReadOnlyDictionary<Cell, int> coverStep, Cell cell, int growth)
    {
        return coverStep.TryGetValue(cell, out int step) && step <= growth;
    }

    /// <summary>
    /// 唯一的可走判定：越界 / 非地板 / 障碍 / 机关占格（已覆盖且未被 shield，或已触发的 A1 永久占格）不可走；
    /// 起点与终点永不被机关挡住（覆盖时刻表本身也不含 S/E）。
    /// </summary>
    internal static bool IsBlocked<TShield>(GridModel grid, Cell cell, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded)
        where TShield : struct, IShieldLookup
    {
        return IsBlocked(grid, cell, spawn, goal, coverStep, growth, shielded, default(EmptyExtraBlocked));
    }

    internal static bool IsBlocked<TShield, TExtra>(GridModel grid, Cell cell, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        if (!grid.InBounds(cell))
        {
            return true;
        }
        if (!grid.IsFloor(cell))
        {
            return true;
        }
        if (grid.Obstacles.Contains(cell))
        {
            return true;
        }
        if (cell.Equals(spawn) || cell.Equals(goal))
        {
            return false;
        }
        if (extraBlocked.IsExtraBlocked(cell))
        {
            return true;
        }
        if (!IsCoveredAt(coverStep, cell, growth))
        {
            return false;
        }
        return !shielded.IsShielded(cell);
    }

    // ── 移动分类 / 吃食增益 / 生长节拍 / 护盾刷新 ───────────────
    /// <summary>
    /// 移动分类：越界 → Rejected；踏入自身 → Body（截断）；机关/障碍/地板 → Rejected；
    /// 身长已达上限（trailLength ≥ maxLen）→ Rejected；否则 Walk。
    /// 调用方负责把 Body 落到自己的轨迹表示（列表截断 / 轨迹树回到祖先节点）并计 1 步。
    /// </summary>
    internal static RuleMoveKind ClassifyMove<TShield>(GridModel grid, Cell next, bool inTrail,
        int trailLength, int maxLen, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded)
        where TShield : struct, IShieldLookup
    {
        return ClassifyMove(grid, next, inTrail, trailLength, maxLen, spawn, goal, coverStep, growth, shielded,
            default(EmptyExtraBlocked));
    }

    internal static RuleMoveKind ClassifyMove<TShield, TExtra>(GridModel grid, Cell next, bool inTrail,
        int trailLength, int maxLen, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        if (!grid.InBounds(next))
        {
            return RuleMoveKind.Rejected;
        }
        if (inTrail)
        {
            return RuleMoveKind.Body;
        }
        if (IsBlocked(grid, next, spawn, goal, coverStep, growth, shielded, extraBlocked))
        {
            return RuleMoveKind.Rejected;
        }
        if (trailLength >= maxLen)
        {
            return RuleMoveKind.Rejected;
        }
        return RuleMoveKind.Walk;
    }

    /// <summary>吃到食物后的身长：固定 +foodLenGain（每条食物只结算一次）。</summary>
    internal static int MaxLenAfterFood(int maxLen, int foodLenGain)
    {
        return maxLen + foodLenGain;
    }

    /// <summary>步数推进后是否触发本轮生长（每 growthInterval 步，从 1 开始计）。</summary>
    internal static bool IsGrowthStep(int steps, int growthInterval)
    {
        return steps > 0 && steps % growthInterval == 0;
    }

    /// <summary>生长次数 +1，封顶 gMax；封顶后仍算一次生长事件（shield 会重算）。</summary>
    internal static int NextGrowth(int growth, int gMax)
    {
        return Math.Min(growth + 1, gMax);
    }

    /// <summary>生长后重算 shield：仍在轨迹上的格若已被覆盖（coverStep ≤ 新 g）则记入 shielded。</summary>
    internal static bool IsShieldedAfterGrowth(IReadOnlyDictionary<Cell, int> coverStep, Cell trailCell, int growth)
    {
        return IsCoveredAt(coverStep, trailCell, growth);
    }

    // ── 死局判定（唯一口径；RuleState 转文案，求解器转剪枝） ──────
    internal static int ReachLimit(int maxLen)
    {
        return maxLen - 1;
    }

    internal static bool WithinReach(IReadOnlyDictionary<Cell, int> dist, Cell cell, int limit)
    {
        return dist.TryGetValue(cell, out int d) && d <= limit;
    }

    /// <summary>
    /// 死局判定（顺序即规则）：
    /// 1) 已终结或头部在终点 → 无死局；
    /// 2) 开启路径检查且头部→终点无通路 → NoPath；
    /// 3) 身长未满（轨迹长度 &lt; maxLen）→ 无死局（还能长）；
    /// 4) 身长已满：从 S 出发在机关占格之外的水域里，若终点或任一未吃食物距离 ≤ maxLen-1 → 仍活；否则 OutOfReach。
    /// </summary>
    internal static DeadlockKind EvaluateDeadlock(bool isFinished, bool isGoalHead, bool checkPath,
        bool hasPathToGoal, int trailLength, int maxLen, bool goalWithinReach, bool foodWithinReach)
    {
        if (isFinished || isGoalHead)
        {
            return DeadlockKind.None;
        }
        if (checkPath && !hasPathToGoal)
        {
            return DeadlockKind.NoPath;
        }
        if (trailLength < maxLen)
        {
            return DeadlockKind.None;
        }
        if (goalWithinReach || foodWithinReach)
        {
            return DeadlockKind.None;
        }
        return DeadlockKind.OutOfReach;
    }

    internal static string DeadlockMessage(DeadlockKind kind)
    {
        return kind switch
        {
            DeadlockKind.NoPath => DeadlockNoPathMessage,
            DeadlockKind.OutOfReach => DeadlockOutOfReachMessage,
            _ => "",
        };
    }

    // ── 连通性 BFS（共用同一 IsBlocked 口径） ───────────────────
    /// <summary>
    /// from → to 是否连通（忽略身长/自身身体，与旧 GridModel.HasPath 等价）。
    /// from 本身被机关占用时仍从它的可走邻格出发（shield_off 审计头部被占的口径）。
    /// </summary>
    internal static bool HasPath<TShield>(GridModel grid, Cell from, Cell to, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded)
        where TShield : struct, IShieldLookup
    {
        return HasPath(grid, from, to, spawn, goal, coverStep, growth, shielded, default(EmptyExtraBlocked));
    }

    internal static bool HasPath<TShield, TExtra>(GridModel grid, Cell from, Cell to, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        if (!grid.InBounds(from) || !grid.InBounds(to))
        {
            return false;
        }
        if (IsBlocked(grid, to, spawn, goal, coverStep, growth, shielded, extraBlocked))
        {
            return false;
        }
        if (from.Equals(to))
        {
            return true;
        }
        var visited = new HashSet<Cell> { from };
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.Equals(to))
                {
                    return true;
                }
                if (visited.Add(n) && !IsBlocked(grid, n, spawn, goal, coverStep, growth, shielded, extraBlocked))
                {
                    queue.Enqueue(n);
                }
            }
        }
        return false;
    }

    /// <summary>以 from 为源的最短步数（可走格 = !IsBlocked；忽略自身身体；与旧 GridModel.BfsDistMap 等价）。</summary>
    internal static Dictionary<Cell, int> BfsDistances<TShield>(GridModel grid, Cell from, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded)
        where TShield : struct, IShieldLookup
    {
        return BfsDistances(grid, from, spawn, goal, coverStep, growth, shielded, default(EmptyExtraBlocked));
    }

    internal static Dictionary<Cell, int> BfsDistances<TShield, TExtra>(GridModel grid, Cell from, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        var dist = new Dictionary<Cell, int>();
        if (!grid.InBounds(from))
        {
            return dist;
        }
        dist[from] = 0;
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            int nextDist = dist[cur] + 1;
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (dist.ContainsKey(n) || IsBlocked(grid, n, spawn, goal, coverStep, growth, shielded, extraBlocked))
                {
                    continue;
                }
                dist[n] = nextDist;
                queue.Enqueue(n);
            }
        }
        return dist;
    }

    /// <summary>从 from 出发沿可走格可达的区域（求解器从 E 反向 BFS 得“能到 E 的格集合”；忽略 from 自身是否被占）。</summary>
    internal static HashSet<Cell> BfsRegion<TShield>(GridModel grid, Cell from, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded)
        where TShield : struct, IShieldLookup
    {
        return BfsRegion(grid, from, spawn, goal, coverStep, growth, shielded, default(EmptyExtraBlocked));
    }

    internal static HashSet<Cell> BfsRegion<TShield, TExtra>(GridModel grid, Cell from, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        var seen = new HashSet<Cell> { from };
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (seen.Contains(n) || IsBlocked(grid, n, spawn, goal, coverStep, growth, shielded, extraBlocked))
                {
                    continue;
                }
                seen.Add(n);
                queue.Enqueue(n);
            }
        }
        return seen;
    }

    /// <summary>
    /// 钥匙门连通闭包（RuleState.CheckDeadlock 与 ExactBfsSolver.AliveAfterMove 共用唯一口径）：
    /// 从 from 出发，按当前已持钥匙集解锁门并跑 BFS；若触达未拾取钥匙则加入临时钥匙集继续解锁，
    /// 循环至不动点后判定是否可达 to。保守（sound）且永不误判死局。
    /// </summary>
    internal static bool HasPathWithKeyClosure<TShield, TExtra>(GridModel grid, Cell from, Cell to, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked,
        IReadOnlyList<KeySpec> remainingKeys, IReadOnlyList<DoorSpec> doors, IReadOnlyDictionary<int, int> collectedCounts)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        return EvaluatePathWithKeyClosure(grid, from, to, spawn, goal, coverStep, growth, shielded, extraBlocked,
            remainingKeys, doors, collectedCounts, out _);
    }

    /// <summary>
    /// 与 HasPathWithKeyClosure 共用唯一实现：同时输出第 1 轮（初始锁定门集合下）的连通分量，
    /// 供求解器缓存同一分量内所有格子的闭包可达结果。
    /// </summary>
    internal static bool EvaluatePathWithKeyClosure<TShield, TExtra>(GridModel grid, Cell from, Cell to, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked,
        IReadOnlyList<KeySpec> remainingKeys, IReadOnlyList<DoorSpec> doors, IReadOnlyDictionary<int, int> collectedCounts,
        out HashSet<Cell> initialComponent)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        initialComponent = null;
        if (doors == null || doors.Count == 0)
        {
            return HasPath(grid, from, to, spawn, goal, coverStep, growth, shielded, extraBlocked);
        }
        if (!grid.InBounds(from) || !grid.InBounds(to))
        {
            return false;
        }
        var simCounts = collectedCounts != null ? new Dictionary<int, int>(collectedCounts) : new Dictionary<int, int>();
        bool[] picked = remainingKeys != null && remainingKeys.Count > 0 ? new bool[remainingKeys.Count] : Array.Empty<bool>();
        var lockedDoors = new HashSet<Cell>();
        bool isFirstRound = true;
        while (true)
        {
            lockedDoors.Clear();
            for (int i = 0; i < doors.Count; i++)
            {
                DoorSpec door = doors[i];
                int have = simCounts.TryGetValue(door.KeyId, out int cnt) ? cnt : 0;
                if (have < door.RequiredCount)
                {
                    lockedDoors.Add(door.Cell);
                }
            }
            var combined = new CombinedExtraBlockedLookup<TExtra, ExtraBlockedSetLookup>(extraBlocked, new ExtraBlockedSetLookup(lockedDoors));
            if (IsBlocked(grid, to, spawn, goal, coverStep, growth, shielded, combined))
            {
                // 目标格自身被堵死（不可能，因 goal 永不被挡，但保持防御性）
                return false;
            }
            HashSet<Cell> reached = BfsRegion(grid, from, spawn, goal, coverStep, growth, shielded, combined);
            if (isFirstRound)
            {
                isFirstRound = false;
                if (!IsBlocked(grid, from, spawn, goal, coverStep, growth, shielded, combined))
                {
                    initialComponent = reached;
                }
            }
            if (reached.Contains(to))
            {
                return true;
            }
            bool progressed = false;
            if (remainingKeys != null)
            {
                for (int i = 0; i < remainingKeys.Count; i++)
                {
                    if (picked[i])
                    {
                        continue;
                    }
                    KeySpec k = remainingKeys[i];
                    if (reached.Contains(k.Cell))
                    {
                        picked[i] = true;
                        simCounts[k.KeyId] = (simCounts.TryGetValue(k.KeyId, out int cur) ? cur : 0) + 1;
                        progressed = true;
                    }
                }
            }
            if (!progressed)
            {
                return false;
            }
        }
    }

    /// <summary>
    /// 满身长时的钥匙门不动点距离图（从 spawn 出发，在 maxLen - 1 步半径内迭代收集可达钥匙并解锁门）。
    /// 供 CanReachGoalOrFoodWithKeyClosure 与求解器距离图缓存共用唯一实现。
    /// </summary>
    internal static Dictionary<Cell, int> BfsDistancesWithKeyClosure<TShield, TExtra>(GridModel grid, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked,
        int maxLen, IReadOnlyList<KeySpec> remainingKeys, IReadOnlyList<DoorSpec> doors, IReadOnlyDictionary<int, int> collectedCounts)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        int limit = ReachLimit(maxLen);
        var simCounts = collectedCounts != null ? new Dictionary<int, int>(collectedCounts) : new Dictionary<int, int>();
        bool[] picked = remainingKeys != null && remainingKeys.Count > 0 ? new bool[remainingKeys.Count] : Array.Empty<bool>();
        var lockedDoors = new HashSet<Cell>();
        while (true)
        {
            lockedDoors.Clear();
            if (doors != null)
            {
                for (int i = 0; i < doors.Count; i++)
                {
                    DoorSpec door = doors[i];
                    int have = simCounts.TryGetValue(door.KeyId, out int cnt) ? cnt : 0;
                    if (have < door.RequiredCount)
                    {
                        lockedDoors.Add(door.Cell);
                    }
                }
            }
            var combined = new CombinedExtraBlockedLookup<TExtra, ExtraBlockedSetLookup>(extraBlocked, new ExtraBlockedSetLookup(lockedDoors));
            Dictionary<Cell, int> dist = BfsDistances(grid, spawn, spawn, goal, coverStep, growth, shielded, combined);
            bool progressed = false;
            if (remainingKeys != null)
            {
                for (int i = 0; i < remainingKeys.Count; i++)
                {
                    if (picked[i])
                    {
                        continue;
                    }
                    KeySpec k = remainingKeys[i];
                    if (WithinReach(dist, k.Cell, limit))
                    {
                        picked[i] = true;
                        simCounts[k.KeyId] = (simCounts.TryGetValue(k.KeyId, out int cur) ? cur : 0) + 1;
                        progressed = true;
                    }
                }
            }
            if (!progressed)
            {
                return dist;
            }
        }
    }

    /// <summary>
    /// 满身长时的钥匙门身长闭包（RuleState.CheckDeadlock 与 ExactBfsSolver.AliveAfterMove 共用唯一口径）：
    /// 从 spawn 出发在 maxLen - 1 步半径内迭代收集可达钥匙并解锁对应门；
    /// 一旦在不动点前触达 goal 或任一未吃食物即返回 true（未死局），否则返回 false（OutOfReach）。
    /// </summary>
    internal static bool CanReachGoalOrFoodWithKeyClosure<TShield, TExtra>(GridModel grid, Cell spawn, Cell goal,
        IReadOnlyDictionary<Cell, int> coverStep, int growth, TShield shielded, TExtra extraBlocked,
        int maxLen, IReadOnlyList<Cell> remainingFoods,
        IReadOnlyList<KeySpec> remainingKeys, IReadOnlyList<DoorSpec> doors, IReadOnlyDictionary<int, int> collectedCounts)
        where TShield : struct, IShieldLookup
        where TExtra : struct, IExtraBlockedLookup
    {
        int limit = ReachLimit(maxLen);
        Dictionary<Cell, int> dist = BfsDistancesWithKeyClosure(grid, spawn, goal, coverStep, growth,
            shielded, extraBlocked, maxLen, remainingKeys, doors, collectedCounts);
        if (WithinReach(dist, goal, limit))
        {
            return true;
        }
        if (remainingFoods != null)
        {
            for (int i = 0; i < remainingFoods.Count; i++)
            {
                if (WithinReach(dist, remainingFoods[i], limit))
                {
                    return true;
                }
            }
        }
        return false;
    }

    // ── 静态 BFS（忽略机关时刻表；求解器预处理 / 启发式使用） ────
    /// <summary>静态不可走：越界 / 非地板 / 障碍 / extraBlocked；起点终点永不静态堵死。</summary>
    internal static bool IsStaticallyBlocked(GridModel grid, Cell cell, Cell spawn, Cell goal,
        IReadOnlySet<Cell> extraBlocked)
    {
        if (!grid.InBounds(cell))
        {
            return true;
        }
        if (!grid.IsFloor(cell))
        {
            return true;
        }
        if (grid.Obstacles.Contains(cell))
        {
            return true;
        }
        if (cell.Equals(spawn) || cell.Equals(goal))
        {
            return false;
        }
        return extraBlocked.Contains(cell);
    }

    /// <summary>静态 BFS 最短步数（旧求解器 BfsStatic 的同一口径）。</summary>
    internal static Dictionary<Cell, int> BfsStaticDistances(GridModel grid, Cell from, Cell spawn, Cell goal,
        IReadOnlySet<Cell> extraBlocked)
    {
        var dist = new Dictionary<Cell, int> { [from] = 0 };
        var queue = new Queue<Cell>();
        queue.Enqueue(from);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            int nextDist = dist[cur] + 1;
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (dist.ContainsKey(n) || IsStaticallyBlocked(grid, n, spawn, goal, extraBlocked))
                {
                    continue;
                }
                dist[n] = nextDist;
                queue.Enqueue(n);
            }
        }
        return dist;
    }
}
