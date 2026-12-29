using System;
using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// ExactBfsSolver 的严格剪枝与可采纳启发式部分：
///   1) 仅限严禁截断模式（_noCutMode == true，即 MaxCutCells == 0 或 IntentKind.MustCut）：
///      - Block-Cut Tree 求简单 S->E 路径核心格集合 _noCutCoreCells（排除割点死胡同）；
///      - 静态钥匙-门 + 食物-身长迭代闭包 NecessaryPassNoCut；
///      - 动态「身体即障碍」死局剪枝 AliveAfterMoveNoCut。
///      正常模式（允许截断）绝不执行以上任何身体障碍剪枝。
///   2) 对所有模式（含任意长截断）均 100% 可采纳的状态启发式 HeuristicState：
///      - 融合基础终点距离、必需食物距离、身长不足时的最近剩余花瓣下界、与锁门割集最近的必经钥匙下界。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{
    private sealed class DoorBoundaryInfo
    {
        public HashSet<Cell> ReachGoal = new();
        public List<int> BoundaryDoors = new();
    }

    // ── 1. 禁截断模式：Block-Cut Tree 求简单路径核心格 U_core ─────────────
    private HashSet<Cell> ComputeNoCutCoreCells()
    {
        var core = new HashSet<Cell>();
        var cells = new List<Cell>();
        var idMap = new Dictionary<Cell, int>();
        var adj = new List<List<int>>();

        int endX = _grid.Origin.X + _grid.Width;
        int endY = _grid.Origin.Y + _grid.Height;
        for (int y = _grid.Origin.Y; y < endY; y++)
        {
            for (int x = _grid.Origin.X; x < endX; x++)
            {
                Cell c = new(x, y);
                if (!_grid.IsFloor(c) || _grid.Obstacles.Contains(c))
                {
                    continue;
                }
                idMap[c] = cells.Count;
                cells.Add(c);
                adj.Add(new List<int>(4));
            }
        }
        if (!idMap.TryGetValue(_spawn, out int startId) || !idMap.TryGetValue(_goal, out int goalId))
        {
            return core;
        }
        if (startId == goalId)
        {
            core.Add(_spawn);
            return core;
        }

        for (int u = 0; u < cells.Count; u++)
        {
            Cell cu = cells[u];
            for (int d = 0; d < Directions.Length; d++)
            {
                Cell cv = cu + Directions[d];
                if (idMap.TryGetValue(cv, out int v))
                {
                    adj[u].Add(v);
                }
            }
        }

        // 迭代 Tarjan 提取以 startId 所在连通分量内的全部双连通分量（按边栈切块，含桥边 2 点块）
        int n = cells.Count;
        var disc = new int[n];
        var low = new int[n];
        var parent = new int[n];
        var nextEdge = new int[n];
        Array.Fill(parent, -1);
        var edgeStack = new Stack<(int U, int V)>();
        var callStack = new Stack<int>();
        var blocks = new List<HashSet<int>>();
        int timer = 1;

        disc[startId] = low[startId] = timer++;
        callStack.Push(startId);

        while (callStack.Count > 0)
        {
            int u = callStack.Peek();
            if (nextEdge[u] < adj[u].Count)
            {
                int v = adj[u][nextEdge[u]++];
                if (disc[v] == 0)
                {
                    parent[v] = u;
                    edgeStack.Push((u, v));
                    disc[v] = low[v] = timer++;
                    callStack.Push(v);
                }
                else if (v != parent[u] && disc[v] < disc[u])
                {
                    edgeStack.Push((u, v));
                    if (disc[v] < low[u])
                    {
                        low[u] = disc[v];
                    }
                }
            }
            else
            {
                callStack.Pop();
                int p = parent[u];
                if (p >= 0)
                {
                    if (low[u] < low[p])
                    {
                        low[p] = low[u];
                    }
                    if (low[u] >= disc[p])
                    {
                        var block = new HashSet<int>();
                        while (edgeStack.Count > 0)
                        {
                            (int eu, int ev) = edgeStack.Pop();
                            block.Add(eu);
                            block.Add(ev);
                            if (eu == p && ev == u)
                            {
                                break;
                            }
                        }
                        blocks.Add(block);
                    }
                }
            }
        }

        if (disc[goalId] == 0)
        {
            return core;
        }

        // 构造 Block-Cut 树：0..n-1 为顶点，n..n+blocks.Count-1 为双连通分量节点
        int totalNodes = n + blocks.Count;
        var treeAdj = new List<int>[totalNodes];
        for (int i = 0; i < totalNodes; i++)
        {
            treeAdj[i] = new List<int>();
        }
        for (int b = 0; b < blocks.Count; b++)
        {
            int bNode = n + b;
            foreach (int v in blocks[b])
            {
                treeAdj[bNode].Add(v);
                treeAdj[v].Add(bNode);
            }
        }

        // 在 Block-Cut 树上 BFS 找 startId -> goalId 的唯一路径，收集路径经过的全部 block 的顶点并集
        var treePrev = new int[totalNodes];
        Array.Fill(treePrev, -1);
        var q = new Queue<int>();
        treePrev[startId] = startId;
        q.Enqueue(startId);
        while (q.Count > 0)
        {
            int cur = q.Dequeue();
            if (cur == goalId)
            {
                break;
            }
            List<int> neigh = treeAdj[cur];
            for (int i = 0; i < neigh.Count; i++)
            {
                int nb = neigh[i];
                if (treePrev[nb] == -1)
                {
                    treePrev[nb] = cur;
                    q.Enqueue(nb);
                }
            }
        }
        if (treePrev[goalId] == -1)
        {
            return core;
        }

        int trace = goalId;
        core.Add(_spawn);
        core.Add(_goal);
        while (trace != startId)
        {
            if (trace >= n)
            {
                foreach (int v in blocks[trace - n])
                {
                    core.Add(cells[v]);
                }
            }
            else
            {
                core.Add(cells[trace]);
            }
            trace = treePrev[trace];
        }
        return core;
    }

    // ── 2. 禁截断模式：基于 U_core 的钥匙-门 + 食物-身长迭代静态闭包 ──────
    private bool NecessaryPassNoCut()
    {
        _noCutCoreCells = ComputeNoCutCoreCells();
        if (!_noCutCoreCells.Contains(_spawn) || !_noCutCoreCells.Contains(_goal))
        {
            return false;
        }

        var blocked = new HashSet<Cell>();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (kv.Value <= 0 && !_allWiltingCells.Contains(kv.Key) && !_allDoorCells.Contains(kv.Key))
            {
                blocked.Add(kv.Key);
            }
        }

        var collectedCounts = new Dictionary<int, int>();
        var takenKeys = new HashSet<int>();
        var eatenFoods = new HashSet<int>();
        int maxLen = _initialMaxLen;

        bool changed = true;
        while (changed)
        {
            changed = false;
            var lockedDoors = new HashSet<Cell>();
            for (int i = 0; i < _doors.Count; i++)
            {
                DoorSpec d = _doors[i];
                int have = collectedCounts.TryGetValue(d.KeyId, out int cnt) ? cnt : 0;
                if (have < d.RequiredCount)
                {
                    lockedDoors.Add(d.Cell);
                }
            }

            var dist = new Dictionary<Cell, int> { [_spawn] = 0 };
            var q = new Queue<Cell>();
            q.Enqueue(_spawn);
            while (q.Count > 0)
            {
                Cell cur = q.Dequeue();
                int cd = dist[cur];
                for (int d = 0; d < Directions.Length; d++)
                {
                    Cell nb = cur + Directions[d];
                    if (dist.ContainsKey(nb) || !_noCutCoreCells.Contains(nb))
                    {
                        continue;
                    }
                    if (!nb.Equals(_spawn) && !nb.Equals(_goal)
                        && (blocked.Contains(nb) || lockedDoors.Contains(nb)))
                    {
                        continue;
                    }
                    dist[nb] = cd + 1;
                    q.Enqueue(nb);
                }
            }

            int reach = maxLen - 1;
            for (int i = 0; i < _foodCells.Count; i++)
            {
                if (eatenFoods.Contains(i))
                {
                    continue;
                }
                if (dist.TryGetValue(_foodCells[i], out int fd) && fd <= reach)
                {
                    eatenFoods.Add(i);
                    maxLen += _foodLenGain;
                    changed = true;
                }
            }
            for (int i = 0; i < _keySpecs.Count; i++)
            {
                if (takenKeys.Contains(i))
                {
                    continue;
                }
                KeySpec k = _keySpecs[i];
                if (_noCutCoreCells.Contains(k.Cell) && dist.TryGetValue(k.Cell, out int kd) && kd <= reach)
                {
                    takenKeys.Add(i);
                    collectedCounts[k.KeyId] = (collectedCounts.TryGetValue(k.KeyId, out int c) ? c : 0) + 1;
                    changed = true;
                }
            }

            if (!changed)
            {
                return dist.TryGetValue(_goal, out int gd) && gd <= maxLen - 1;
            }
        }
        return false;
    }

    // ── 3. 禁截断模式：身体即障碍的动态死局剪枝（仅 _noCutMode 下调用） ───
    private bool AliveAfterMoveNoCut(
        int trailId, int g, ulong shieldedMask, ulong triggeredCellsMask, ulong keyMask)
    {
        Cell head = _tnCell[trailId];
        var bodySet = new HashSet<Cell>();
        int cur = _tnParent[trailId];
        while (cur >= 0)
        {
            bodySet.Add(_tnCell[cur]);
            cur = _tnParent[cur];
        }

        var shield = new RuleKernel.ShieldMaskLookup(_coverIndex, shieldedMask);
        var triggered = new RuleKernel.ExtraBlockedMaskLookup(_triggeredCellIndex, triggeredCellsMask);

        var collectedCounts = new Dictionary<int, int>();
        var remainingKeys = new List<KeySpec>();
        for (int i = 0; i < _keySpecs.Count; i++)
        {
            KeySpec k = _keySpecs[i];
            if ((keyMask & (1UL << i)) != 0UL)
            {
                collectedCounts[k.KeyId] = (collectedCounts.TryGetValue(k.KeyId, out int c) ? c : 0) + 1;
            }
            else if (!bodySet.Contains(k.Cell) && (_noCutCoreCells == null || _noCutCoreCells.Contains(k.Cell)))
            {
                remainingKeys.Add(k);
            }
        }

        var taken = new HashSet<int>();
        bool changed = true;
        while (changed)
        {
            changed = false;
            var lockedDoors = new HashSet<Cell>();
            for (int i = 0; i < _doors.Count; i++)
            {
                DoorSpec d = _doors[i];
                int have = collectedCounts.TryGetValue(d.KeyId, out int cnt) ? cnt : 0;
                if (have < d.RequiredCount)
                {
                    lockedDoors.Add(d.Cell);
                }
            }

            var visited = new HashSet<Cell> { head };
            var q = new Queue<Cell>();
            q.Enqueue(head);
            while (q.Count > 0)
            {
                Cell c = q.Dequeue();
                if (c.Equals(_goal))
                {
                    return true;
                }
                for (int d = 0; d < Directions.Length; d++)
                {
                    Cell nb = c + Directions[d];
                    if (visited.Contains(nb) || bodySet.Contains(nb))
                    {
                        continue;
                    }
                    if (_noCutCoreCells != null && !_noCutCoreCells.Contains(nb))
                    {
                        continue;
                    }
                    if (!nb.Equals(_goal))
                    {
                        if (lockedDoors.Contains(nb)
                            || RuleKernel.IsBlocked(_grid, nb, _spawn, _goal, _coverStep, g, shield, triggered))
                        {
                            continue;
                        }
                    }
                    visited.Add(nb);
                    q.Enqueue(nb);
                }
            }

            for (int i = 0; i < remainingKeys.Count; i++)
            {
                if (taken.Contains(i))
                {
                    continue;
                }
                KeySpec k = remainingKeys[i];
                if (visited.Contains(k.Cell))
                {
                    taken.Add(i);
                    collectedCounts[k.KeyId] = (collectedCounts.TryGetValue(k.KeyId, out int c) ? c : 0) + 1;
                    changed = true;
                }
            }
        }
        return false;
    }

    // ── 4. 通用 100% 可采纳启发式（含允许任意长截断） ─────────────────────
    private int HeuristicState(SearchState s)
    {
        Cell head = _tnCell[s.TrailId];
        if (head.Equals(_goal))
        {
            return 0;
        }
        int best = Heuristic(head);
        if (best >= RuleKernel.INF)
        {
            return RuleKernel.INF;
        }

        // A) 指定必吃食物（RequiredFoodIndex）
        if (RequiredFoodIndex >= 0 && RequiredFoodIndex < _foodCells.Count
            && (s.FoodMask & (1 << RequiredFoodIndex)) == 0)
        {
            int reqH = StaticDistViaFood(head, RequiredFoodIndex);
            if (reqH >= RuleKernel.INF)
            {
                return RuleKernel.INF;
            }
            if (reqH > best)
            {
                best = reqH;
            }
        }

        // B) 当前身长空场也够不到终点时，必须至少再吃 1 片剩余花瓣
        if (_foodCells.Count > 0)
        {
            _staticDistFromSpawn ??= RuleKernel.BfsStaticDistances(_grid, _spawn, _spawn, _goal, new HashSet<Cell>());
            if (_staticDistFromSpawn.TryGetValue(_goal, out int spawnToGoal) && spawnToGoal > s.MaxLen - 1)
            {
                int minFoodH = RuleKernel.INF;
                for (int i = 0; i < _foodCells.Count; i++)
                {
                    if ((s.FoodMask & (1 << i)) != 0)
                    {
                        continue;
                    }
                    int via = StaticDistViaFood(head, i);
                    if (via < minFoodH)
                    {
                        minFoodH = via;
                    }
                }
                if (minFoodH >= RuleKernel.INF)
                {
                    return RuleKernel.INF;
                }
                if (minFoodH > best)
                {
                    best = minFoodH;
                }
            }
        }

        // C) 锁定门割集下界：head 无法在不打开某扇边界锁门的情况下到达终点
        if (_doors.Count > 0)
        {
            ulong lockedMask = ComputeLockedDoorsMask(s.KeyMask);
            if (lockedMask != 0UL)
            {
                DoorBoundaryInfo info = GetDoorBoundaryInfo(lockedMask);
                if (!info.ReachGoal.Contains(head))
                {
                    int minDoorH = RuleKernel.INF;
                    for (int bi = 0; bi < info.BoundaryDoors.Count; bi++)
                    {
                        int di = info.BoundaryDoors[bi];
                        DoorSpec door = _doors[di];
                        ulong groupMask = _keyGroupMasks.TryGetValue(door.KeyId, out ulong gm) ? gm : 0UL;
                        int have = System.Numerics.BitOperations.PopCount(s.KeyMask & groupMask);
                        int avail = System.Numerics.BitOperations.PopCount(~s.KeyMask & groupMask);
                        if (have + avail < door.RequiredCount)
                        {
                            continue;
                        }
                        Dictionary<Cell, int> distFromDoor = GetStaticDistFromDoor(di);
                        if (!distFromDoor.TryGetValue(_goal, out int doorToGoal))
                        {
                            continue;
                        }
                        for (int ki = 0; ki < _keySpecs.Count && ki < 63; ki++)
                        {
                            if ((s.KeyMask & (1UL << ki)) != 0UL || _keySpecs[ki].KeyId != door.KeyId)
                            {
                                continue;
                            }
                            Dictionary<Cell, int> distFromKey = GetStaticDistFromKey(ki);
                            if (!distFromKey.TryGetValue(head, out int headToKey)
                                || !distFromKey.TryGetValue(door.Cell, out int keyToDoor))
                            {
                                continue;
                            }
                            int total = headToKey + keyToDoor + doorToGoal;
                            if (total < minDoorH)
                            {
                                minDoorH = total;
                            }
                        }
                    }
                    if (minDoorH >= RuleKernel.INF)
                    {
                        return RuleKernel.INF;
                    }
                    if (minDoorH > best)
                    {
                        best = minDoorH;
                    }
                }
            }
        }

        return best;
    }

    private int StaticDistViaFood(Cell head, int foodIdx)
    {
        Dictionary<Cell, int> dist = GetStaticDistFromFood(foodIdx);
        if (!dist.TryGetValue(head, out int hToF) || !dist.TryGetValue(_goal, out int fToG))
        {
            return RuleKernel.INF;
        }
        return hToF + fToG;
    }

    private Dictionary<Cell, int> GetStaticDistFromFood(int foodIdx)
    {
        if (_staticDistFromFood == null)
        {
            _staticDistFromFood = new List<Dictionary<Cell, int>>(_foodCells.Count);
            for (int i = 0; i < _foodCells.Count; i++) _staticDistFromFood.Add(null);
        }
        return _staticDistFromFood[foodIdx] ??=
            RuleKernel.BfsStaticDistances(_grid, _foodCells[foodIdx], _spawn, _goal, new HashSet<Cell>());
    }

    private Dictionary<Cell, int> GetStaticDistFromKey(int keyIdx)
    {
        if (_staticDistFromKey == null)
        {
            _staticDistFromKey = new List<Dictionary<Cell, int>>(_keySpecs.Count);
            for (int i = 0; i < _keySpecs.Count; i++) _staticDistFromKey.Add(null);
        }
        return _staticDistFromKey[keyIdx] ??=
            RuleKernel.BfsStaticDistances(_grid, _keySpecs[keyIdx].Cell, _spawn, _goal, new HashSet<Cell>());
    }

    private Dictionary<Cell, int> GetStaticDistFromDoor(int doorIdx)
    {
        if (_staticDistFromDoor == null)
        {
            _staticDistFromDoor = new List<Dictionary<Cell, int>>(_doors.Count);
            for (int i = 0; i < _doors.Count; i++) _staticDistFromDoor.Add(null);
        }
        return _staticDistFromDoor[doorIdx] ??=
            RuleKernel.BfsStaticDistances(_grid, _doors[doorIdx].Cell, _spawn, _goal, new HashSet<Cell>());
    }

    private DoorBoundaryInfo GetDoorBoundaryInfo(ulong lockedMask)
    {
        if (_doorBoundaryCache.TryGetValue(lockedMask, out DoorBoundaryInfo cached))
        {
            return cached;
        }
        var locked = new HashSet<Cell>();
        for (int i = 0; i < _doors.Count && i < 63; i++)
        {
            if ((lockedMask & (1UL << i)) != 0UL)
            {
                locked.Add(_doors[i].Cell);
            }
        }
        Dictionary<Cell, int> dist = RuleKernel.BfsStaticDistances(_grid, _goal, _spawn, _goal, locked);
        var info = new DoorBoundaryInfo();
        foreach (Cell c in dist.Keys)
        {
            info.ReachGoal.Add(c);
        }
        for (int i = 0; i < _doors.Count && i < 63; i++)
        {
            if ((lockedMask & (1UL << i)) == 0UL)
            {
                continue;
            }
            Cell dc = _doors[i].Cell;
            for (int d = 0; d < Directions.Length; d++)
            {
                if (info.ReachGoal.Contains(dc + Directions[d]))
                {
                    info.BoundaryDoors.Add(i);
                    break;
                }
            }
        }
        _doorBoundaryCache[lockedMask] = info;
        return info;
    }
}
