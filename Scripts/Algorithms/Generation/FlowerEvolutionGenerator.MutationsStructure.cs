using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：身长 / 食物 / 障碍 / 起终点等结构变异算子。
public static partial class FlowerEvolutionGenerator
{
    /// <summary>4. 身长压缩（~12%）：收紧 InitialMaxLen（3–6/7）或 FoodLenGain（2–5），杜绝超长蛇作弊。</summary>
    private static bool MutateBodyLengthSqueeze(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        int shrinkBias = parent.Metrics.GreedyPassedCount > 0 ? 78 : 65;
        if (rng.NextInt(100) < 58)
        {
            int delta = rng.NextInt(100) < shrinkBias ? -1 : 1;
            int next = Math.Clamp(spec.InitialMaxLen + delta, 3, profile.MaxInitialLen);
            if (next == spec.InitialMaxLen)
            {
                next = Math.Clamp(spec.InitialMaxLen - delta, 3, profile.MaxInitialLen);
            }
            if (next == spec.InitialMaxLen)
            {
                return false;
            }
            spec.InitialMaxLen = next;
            return true;
        }

        int maxGain = profile.Name is "hard" or "expert" && rng.NextInt(100) < 70 ? 4 : 5;
        int gDelta = rng.NextInt(100) < shrinkBias ? -1 : 1;
        int nextGain = Math.Clamp(spec.FoodLenGain + gDelta, 2, maxGain);
        if (nextGain == spec.FoodLenGain)
        {
            nextGain = Math.Clamp(spec.FoodLenGain - gDelta, 2, 5);
        }
        if (nextGain == spec.FoodLenGain)
        {
            return false;
        }
        spec.FoodLenGain = nextGain;
        return true;
    }

    /// <summary>5. 食物重排 / 增 / 删（~15%）：把花瓣推入深口袋或花丛覆盖区，清掉死诱饵。</summary>
    private static bool MutateFood(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng)
    {
        var walkable = BuildWalkableSet(spec);
        var mechSet = new HashSet<Cell>(spec.MechCenters);
        foreach (Cell b in spec.WiltingCells) mechSet.Add(b);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) mechSet.Add(tb.Trigger);
        }
        foreach (KeySpec k in spec.Keys) mechSet.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) mechSet.Add(d.Cell);
        var foodSet = new HashSet<Cell>(spec.Foods);

        int op = rng.NextInt(100);
        // 优先删除过多死食物或按概率删除
        if ((spec.Foods.Count > profile.MinFoods && op >= 80)
            || (parent.Metrics.DeadFoods >= 2 && spec.Foods.Count > profile.MinFoods && op >= 65))
        {
            int removeIdx = -1;
            if (parent.Trace.UneatenFoods.Count > 0)
            {
                Cell dead = parent.Trace.UneatenFoods[rng.NextInt(parent.Trace.UneatenFoods.Count)];
                removeIdx = spec.Foods.IndexOf(dead);
            }
            if (removeIdx < 0)
            {
                removeIdx = rng.NextInt(spec.Foods.Count);
            }
            spec.Foods.RemoveAt(removeIdx);
            return true;
        }

        // 新增食物
        if (spec.Foods.Count < profile.MaxFoods && (spec.Foods.Count == 0 || op >= 55))
        {
            var pocketCands = new List<Cell>();
            var fallbackCands = new List<Cell>();
            foreach (Cell c in walkable)
            {
                if (c.Equals(spec.Spawn) || c.Equals(spec.Goal)
                    || foodSet.Contains(c) || mechSet.Contains(c))
                {
                    continue;
                }
                int deg = WalkableDegree(c, walkable);
                bool offRoute = !parent.Trace.Visited.Contains(c);
                bool nearMech = IsNearAnyMech(c, spec.MechCenters, 2);
                if (offRoute && (deg <= 2 || nearMech))
                {
                    pocketCands.Add(c);
                }
                else
                {
                    fallbackCands.Add(c);
                }
            }
            List<Cell> pool = pocketCands.Count > 0 ? pocketCands : fallbackCands;
            if (pool.Count == 0)
            {
                return false;
            }
            spec.Foods.Add(pool[rng.NextInt(pool.Count)]);
            return true;
        }

        // 重排已有食物（推向更深处或花丛旁 1–2 格）
        if (spec.Foods.Count == 0)
        {
            return false;
        }
        int fIdx = rng.NextInt(spec.Foods.Count);
        if (parent.Trace.UneatenFoods.Count > 0 && rng.NextInt(100) < 60)
        {
            Cell dead = parent.Trace.UneatenFoods[rng.NextInt(parent.Trace.UneatenFoods.Count)];
            int dIdx = spec.Foods.IndexOf(dead);
            if (dIdx >= 0)
            {
                fIdx = dIdx;
            }
        }
        Cell oldFood = spec.Foods[fIdx];
        var moves = new List<Cell>();
        for (int dy = -2; dy <= 2; dy++)
        {
            for (int dx = -2; dx <= 2; dx++)
            {
                int d = Math.Abs(dx) + Math.Abs(dy);
                if (d < 1 || d > 2)
                {
                    continue;
                }
                Cell c = new(oldFood.X + dx, oldFood.Y + dy);
                if (!walkable.Contains(c) || c.Equals(spec.Spawn) || c.Equals(spec.Goal)
                    || foodSet.Contains(c) || mechSet.Contains(c))
                {
                    continue;
                }
                moves.Add(c);
            }
        }
        if (moves.Count == 0)
        {
            return false;
        }

        // 偏好远离 Spawn、深口袋或花丛覆盖区旁的位置（诱导深遮挡与大折返）
        Cell bestMove = moves[rng.NextInt(moves.Count)];
        int sampleCount = Math.Min(4, moves.Count);
        int bestScore = int.MinValue;
        for (int s = 0; s < sampleCount; s++)
        {
            Cell cand = moves[rng.NextInt(moves.Count)];
            int sc = (Math.Abs(cand.X - spec.Spawn.X) + Math.Abs(cand.Y - spec.Spawn.Y))
                + (4 - WalkableDegree(cand, walkable)) * 2
                + (IsNearAnyMech(cand, spec.MechCenters, 2) ? 3 : 0);
            if (sc > bestScore)
            {
                bestScore = sc;
                bestMove = cand;
            }
        }
        spec.Foods[fIdx] = bestMove;
        return !bestMove.Equals(oldFood);
    }

    /// <summary>6. 障碍微雕（~10%）：堵住无聊旁路或凿开环路，始终保持可走连通。</summary>
    private static bool MutateObstacleSculpt(
        LevelSpec spec, EvalCandidate parent, DeterministicRng rng)
    {
        var floorSet = new HashSet<Cell>(spec.Floor);
        var obstacleSet = new HashSet<Cell>(spec.Obstacles);
        var walkable = BuildWalkableSet(spec);
        var protectedCells = new HashSet<Cell>(spec.Foods)
        {
            spec.Spawn,
            spec.Goal,
        };
        foreach (Cell mc in spec.MechCenters)
        {
            protectedCells.Add(mc);
        }
        foreach (Cell b in spec.WiltingCells) protectedCells.Add(b);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) protectedCells.Add(tb.Trigger);
        }
        foreach (KeySpec k in spec.Keys) protectedCells.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) protectedCells.Add(d.Cell);

        bool tryAdd = walkable.Count > MinWalkableCells && rng.NextInt(100) < 52;
        if (tryAdd)
        {
            // 优先在路线紧邻的外侧格放障碍，收窄咽喉逼出持续遮挡
            var chokePreferred = new List<Cell>();
            var preferred = new List<Cell>();
            var others = new List<Cell>();
            foreach (Cell c in walkable)
            {
                if (protectedCells.Contains(c))
                {
                    continue;
                }
                int deg = WalkableDegree(c, walkable);
                if (!parent.Trace.Visited.Contains(c) && deg >= 2)
                {
                    if (IsAdjacentToSet(c, parent.Trace.Visited))
                    {
                        chokePreferred.Add(c);
                    }
                    else
                    {
                        preferred.Add(c);
                    }
                }
                else if (deg >= 3)
                {
                    others.Add(c);
                }
            }
            List<Cell> pool = chokePreferred.Count > 0 && rng.NextInt(100) < 70
                ? chokePreferred
                : (preferred.Count > 0 ? preferred : others);
            rng.Shuffle(pool);
            int limit = Math.Min(pool.Count, 8);
            for (int i = 0; i < limit; i++)
            {
                Cell c = pool[i];
                obstacleSet.Add(c);
                bool ok = CompactTopologyBuilder.IsWalkableConnected(
                    spec.Width, spec.Height, floorSet, obstacleSet);
                if (ok)
                {
                    spec.Obstacles.Add(c);
                    return true;
                }
                obstacleSet.Remove(c);
            }
            return false;
        }

        // 移除障碍开环路（优先紧邻已有轨迹的障碍，制造大截断回环，且不破坏 3×3 紧凑原则）
        if (spec.Obstacles.Count == 0)
        {
            return false;
        }
        var loopPreferred = new List<Cell>();
        var removable = new List<Cell>();
        foreach (Cell obs in spec.Obstacles)
        {
            if (protectedCells.Contains(obs))
            {
                continue;
            }
            int adjWalk = 0;
            bool adjRoute = false;
            foreach (Cell d in Dirs4)
            {
                Cell n = obs + d;
                if (walkable.Contains(n))
                {
                    adjWalk++;
                }
                if (parent.Trace.Visited.Contains(n))
                {
                    adjRoute = true;
                }
            }
            if (adjWalk >= 2)
            {
                if (adjRoute)
                {
                    loopPreferred.Add(obs);
                }
                else
                {
                    removable.Add(obs);
                }
            }
        }
        List<Cell> remPool = loopPreferred.Count > 0 && rng.NextInt(100) < 70
            ? loopPreferred
            : (removable.Count > 0 ? removable : loopPreferred);
        rng.Shuffle(remPool);
        int remLimit = Math.Min(remPool.Count, 8);
        for (int i = 0; i < remLimit; i++)
        {
            Cell obs = remPool[i];
            obstacleSet.Remove(obs);
            if (!CreatesOpen3x3(obs, floorSet, obstacleSet))
            {
                spec.Obstacles.Remove(obs);
                return true;
            }
            obstacleSet.Add(obs);
        }
        return false;
    }

    /// <summary>7. 起终点微移（~5%）：将 Spawn 或 Goal 移动 1 个正交可走格。</summary>
    private static bool MutateEndpointShift(LevelSpec spec, DeterministicRng rng)
    {
        var walkable = BuildWalkableSet(spec);
        var blocked = new HashSet<Cell>(spec.Foods);
        foreach (Cell mc in spec.MechCenters)
        {
            blocked.Add(mc);
        }
        foreach (Cell b in spec.WiltingCells) blocked.Add(b);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) blocked.Add(tb.Trigger);
        }
        foreach (KeySpec k in spec.Keys) blocked.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) blocked.Add(d.Cell);

        bool moveSpawn = rng.NextInt(2) == 0;
        Cell origin = moveSpawn ? spec.Spawn : spec.Goal;
        Cell other = moveSpawn ? spec.Goal : spec.Spawn;
        blocked.Add(other);

        var cands = new List<Cell>();
        foreach (Cell d in Dirs4)
        {
            Cell next = origin + d;
            if (!walkable.Contains(next) || blocked.Contains(next))
            {
                continue;
            }
            int manhattan = Math.Abs(next.X - other.X) + Math.Abs(next.Y - other.Y);
            if (manhattan >= 4)
            {
                cands.Add(next);
            }
        }
        if (cands.Count == 0)
        {
            return false;
        }

        Cell chosen = cands[rng.NextInt(cands.Count)];
        if (moveSpawn)
        {
            spec.Spawn = chosen;
        }
        else
        {
            spec.Goal = chosen;
        }
        return true;
    }
}
