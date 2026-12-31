using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>
/// FlowerEvolutionGenerator 的机关 C（钥匙与门）扩展部分（partial）。
/// 包含：咽喉/割点门位选择、门前侧口袋钥匙摆放（杜绝自锁）、清理校验、
/// 路线引导变异、反事实（清空门与钥匙）、适应度激励与冗余门/钥匙剪枝。
/// </summary>
public static partial class FlowerEvolutionGenerator
{
    private const int MaxDoors = 4;
    private const int MaxKeys = 5;

    private static Dictionary<Cell, int> ComputeReachableWithoutDoors(
        HashSet<Cell> walkable, Cell spawn, ICollection<Cell> blockedDoors)
    {
        var dist = new Dictionary<Cell, int>();
        if (!walkable.Contains(spawn))
        {
            return dist;
        }
        var blocked = blockedDoors != null && blockedDoors.Count > 0
            ? new HashSet<Cell>(blockedDoors)
            : null;
        if (blocked != null && blocked.Contains(spawn))
        {
            return dist;
        }
        dist[spawn] = 0;
        var q = new Queue<Cell>();
        q.Enqueue(spawn);
        while (q.Count > 0)
        {
            Cell cur = q.Dequeue();
            int nextD = dist[cur] + 1;
            for (int i = 0; i < Dirs4.Length; i++)
            {
                Cell n = cur + Dirs4[i];
                if (!walkable.Contains(n) || (blocked != null && blocked.Contains(n)) || dist.ContainsKey(n))
                {
                    continue;
                }
                dist[n] = nextD;
                q.Enqueue(n);
            }
        }
        return dist;
    }

    private static HashSet<Cell> BuildKeyDoorForbiddenSet(LevelSpec spec)
    {
        var forbidden = new HashSet<Cell>(spec.Foods)
        {
            spec.Spawn,
            spec.Goal,
        };
        foreach (Cell mc in spec.MechCenters) forbidden.Add(mc);
        foreach (Cell b in spec.WiltingCells) forbidden.Add(b);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) forbidden.Add(tb.Trigger);
        }
        foreach (KeySpec k in spec.Keys) forbidden.Add(k.Cell);
        foreach (DoorSpec d in spec.Doors) forbidden.Add(d.Cell);
        return forbidden;
    }

    private static void PlaceInitialKeyDoors(
        LevelSpec spec, TierProfile profile, DeterministicRng rng, bool isCombo)
    {
        spec.Keys.Clear();
        spec.Doors.Clear();

        var walkable = BuildWalkableSet(spec);
        var staticPath = ComputeStaticShortestPath(spec);
        if (walkable.Count < 10 || staticPath.Count < 4)
        {
            return;
        }

        var spawnDist = ComputeStaticDistMap(walkable, spec.Spawn);
        var goalDist = ComputeStaticDistMap(walkable, spec.Goal);
        int baseGoalDist = spawnDist.TryGetValue(spec.Goal, out int bgd) ? bgd : -1;
        if (baseGoalDist < 3)
        {
            return;
        }

        // 门数与钥匙数（0..5）与难度解耦：所有档位均可出现多钥单门或同 KeyId 递进门链（1->2->3）
        int targetDoors = rng.NextInt(100) switch { < 55 => 1, < 85 => 2, _ => 3 };

        // 第 1 扇门（KeyId = 0）优先落在高割断强度的咽喉/主干格
        Cell door1 = PickChokeDoorCell(spec, walkable, staticPath, spawnDist, goalDist, baseGoalDist, rng);
        if (door1.Equals(Cell.Zero))
        {
            return;
        }
        spec.Doors.Add(new DoorSpec { Cell = door1, KeyId = 0, RequiredCount = 1 });

        var door1Blocked = new List<Cell> { door1 };
        Dictionary<Cell, int> preDoor1 = ComputeReachableWithoutDoors(walkable, spec.Spawn, door1Blocked);
        int maxKeyReach = Math.Max(5, spec.InitialMaxLen + spec.FoodLenGain + 2);
        Cell key1 = PickPocketKeyCell(spec, walkable, staticPath, preDoor1, maxKeyReach, rng);
        if (key1.Equals(Cell.Zero))
        {
            spec.Doors.Clear();
            return;
        }
        spec.Keys.Add(new KeySpec { Cell = key1, KeyId = 0 });

        if (targetDoors == 1)
        {
            // 允许单门配 2..3 把同组钥匙（RequiredCount = 2..3）
            if (rng.NextInt(100) < 35 && spec.Keys.Count < MaxKeys)
            {
                int extraTarget = rng.NextInt(100) < 30 ? 2 : 1;
                for (int e = 0; e < extraTarget && spec.Keys.Count < MaxKeys; e++)
                {
                    Cell extraKey = PickPocketKeyCell(spec, walkable, staticPath, preDoor1, maxKeyReach + 2, rng);
                    if (extraKey.Equals(Cell.Zero)) break;
                    spec.Keys.Add(new KeySpec { Cell = extraKey, KeyId = 0 });
                    spec.Doors[0].RequiredCount++;
                }
            }
            return;
        }

        // 第 2..targetDoors 扇门：55% 采用同 KeyId 递进阈值门（Req=2,3...），45% 采用独立 KeyId
        for (int di = 1; di < targetDoors && spec.Doors.Count < MaxDoors && spec.Keys.Count < MaxKeys; di++)
        {
            bool progressive = rng.NextInt(100) < 55;
            Cell doorN = PickChokeDoorCell(spec, walkable, staticPath, spawnDist, goalDist, baseGoalDist, rng);
            if (doorN.Equals(Cell.Zero)) break;
            if (progressive)
            {
                int baseKeyId = spec.Doors[0].KeyId;
                int existingMaxReq = 0;
                int keyCountForId = 0;
                foreach (DoorSpec ds in spec.Doors)
                    if (ds.KeyId == baseKeyId && ds.RequiredCount > existingMaxReq) existingMaxReq = ds.RequiredCount;
                foreach (KeySpec ks in spec.Keys)
                    if (ks.KeyId == baseKeyId) keyCountForId++;
                int nextReq = Math.Max(existingMaxReq, keyCountForId) + 1;
                if (nextReq > MaxKeys) break;
                spec.Doors.Add(new DoorSpec { Cell = doorN, KeyId = baseKeyId, RequiredCount = nextReq });
                Dictionary<Cell, int> preDoorN = ComputeReachableWithoutDoors(walkable, spec.Spawn, new List<Cell> { doorN });
                bool addedAll = true;
                while (keyCountForId < nextReq && spec.Keys.Count < MaxKeys)
                {
                    Cell kn = PickPocketKeyCell(spec, walkable, staticPath, preDoorN, maxKeyReach + 4, rng);
                    if (kn.Equals(Cell.Zero)) { addedAll = false; break; }
                    spec.Keys.Add(new KeySpec { Cell = kn, KeyId = baseKeyId });
                    keyCountForId++;
                }
                if (!addedAll || keyCountForId < nextReq)
                {
                    spec.Doors.RemoveAt(spec.Doors.Count - 1);
                }
            }
            else
            {
                int nextKeyId = 1;
                while (spec.Doors.Exists(d => d.KeyId == nextKeyId)) nextKeyId++;
                spec.Doors.Add(new DoorSpec { Cell = doorN, KeyId = nextKeyId, RequiredCount = 1 });
                Dictionary<Cell, int> preDoorN = ComputeReachableWithoutDoors(walkable, spec.Spawn, new List<Cell> { doorN });
                Cell kn = PickPocketKeyCell(spec, walkable, staticPath, preDoorN, maxKeyReach + 4, rng);
                if (kn.Equals(Cell.Zero))
                {
                    spec.Doors.RemoveAt(spec.Doors.Count - 1);
                }
                else
                {
                    spec.Keys.Add(new KeySpec { Cell = kn, KeyId = nextKeyId });
                }
            }
        }
    }

    private static Cell PickChokeDoorCell(
        LevelSpec spec,
        HashSet<Cell> walkable,
        HashSet<Cell> staticPath,
        Dictionary<Cell, int> spawnDist,
        Dictionary<Cell, int> goalDist,
        int baseGoalDist,
        DeterministicRng rng)
    {
        var forbidden = BuildKeyDoorForbiddenSet(spec);
        HashSet<Cell> flowerAndA1Cover = BuildFlowerAndA1CoverSet(spec, walkable);
        var cands = new List<(Cell Cell, double Score)>();

        foreach (Cell c in staticPath)
        {
            if (forbidden.Contains(c))
            {
                continue;
            }
            if (!spawnDist.TryGetValue(c, out int ds) || ds < 2)
            {
                continue;
            }
            if (!goalDist.TryGetValue(c, out int dg) || dg < 1)
            {
                continue;
            }
            Dictionary<Cell, int> without = ComputeReachableWithoutDoors(
                walkable, spec.Spawn, new List<Cell> { c });
            int detour = without.TryGetValue(spec.Goal, out int newDist) ? newDist - baseGoalDist : 12;
            int deg = WalkableDegree(c, walkable);
            double sc = detour * 2.5 + (4 - deg) * 4.0 + Math.Min(ds, 6) * 0.5;
            if (flowerAndA1Cover.Contains(c)) sc += 9.0;
            if (detour <= 0) sc -= 8.0;
            sc += rng.NextDouble() * 2.5;
            cands.Add((c, sc));
        }

        if (cands.Count == 0)
        {
            return Cell.Zero;
        }
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        int pick = rng.NextInt(Math.Min(4, cands.Count));
        return cands[pick].Cell;
    }

    private static HashSet<Cell> BuildFlowerAndA1CoverSet(LevelSpec spec, HashSet<Cell> walkable)
    {
        var cover = new HashSet<Cell>();
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            Cell mc = spec.MechCenters[i];
            for (int dy = -2; dy <= 2; dy++)
            {
                for (int dx = -2; dx <= 2; dx++)
                {
                    if (MechanicShapes.CoverLevel(new Cell(dx, dy)) > cap) continue;
                    Cell c = new(mc.X + dx, mc.Y + dy);
                    if (walkable.Contains(c)) cover.Add(c);
                }
            }
        }
        if (spec.TriggeredBlooms != null)
        {
            for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
            {
                TriggeredBloomSpec tb = spec.TriggeredBlooms[i];
                if (tb == null) continue;
                int lv = Math.Clamp(tb.Level, 0, 2);
                for (int dy = -2; dy <= 2; dy++)
                {
                    for (int dx = -2; dx <= 2; dx++)
                    {
                        if (MechanicShapes.CoverLevel(new Cell(dx, dy)) > lv) continue;
                        Cell c = new(tb.Center.X + dx, tb.Center.Y + dy);
                        if (walkable.Contains(c)) cover.Add(c);
                    }
                }
            }
        }
        return cover;
    }

    private static Cell PickPocketKeyCell(
        LevelSpec spec,
        HashSet<Cell> walkable,
        HashSet<Cell> staticPath,
        Dictionary<Cell, int> preDoorDist,
        int maxReach,
        DeterministicRng rng)
    {
        var forbidden = BuildKeyDoorForbiddenSet(spec);
        var cands = new List<(Cell Cell, double Score)>();

        foreach (KeyValuePair<Cell, int> kv in preDoorDist)
        {
            Cell c = kv.Key;
            if (forbidden.Contains(c))
            {
                continue;
            }
            int ds = kv.Value;
            if (ds < 1 || ds > maxReach + 4)
            {
                continue;
            }
            double sc = 0.0;
            if (!staticPath.Contains(c)) sc += 9.0; // 优先侧口袋，逼出真实绕路
            int deg = WalkableDegree(c, walkable);
            if (deg == 1) sc += 7.0;
            else if (deg == 2) sc += 4.5;
            if (ds >= 2 && ds <= maxReach) sc += 4.0;
            else sc -= 3.0;
            sc += rng.NextDouble() * 3.0;
            cands.Add((c, sc));
        }

        if (cands.Count == 0)
        {
            return Cell.Zero;
        }
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        int pick = rng.NextInt(Math.Min(5, cands.Count));
        return cands[pick].Cell;
    }

    private static void SanitizeKeyDoorSpecs(LevelSpec spec)
    {
        if (spec == null)
        {
            return;
        }
        if ((spec.Keys == null || spec.Keys.Count == 0) && (spec.Doors == null || spec.Doors.Count == 0))
        {
            return;
        }

        var walkable = BuildWalkableSet(spec);
        var baseForbidden = new HashSet<Cell>(spec.Foods)
        {
            spec.Spawn,
            spec.Goal,
        };
        foreach (Cell mc in spec.MechCenters) baseForbidden.Add(mc);
        foreach (Cell b in spec.WiltingCells) baseForbidden.Add(b);
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms)
        {
            if (tb != null) baseForbidden.Add(tb.Trigger);
        }

        var usedCells = new HashSet<Cell>();
        var validKeys = new List<KeySpec>();
        var keyCounts = new Dictionary<int, int>();

        if (spec.Keys != null)
        {
            for (int i = 0; i < spec.Keys.Count && validKeys.Count < MaxKeys; i++)
            {
                KeySpec k = spec.Keys[i];
                if (k == null || !walkable.Contains(k.Cell) || baseForbidden.Contains(k.Cell)
                    || !usedCells.Add(k.Cell))
                {
                    continue;
                }
                int id = Math.Max(0, k.KeyId);
                validKeys.Add(new KeySpec { Cell = k.Cell, KeyId = id });
                keyCounts[id] = keyCounts.TryGetValue(id, out int c) ? c + 1 : 1;
            }
        }

        var validDoors = new List<DoorSpec>();
        var activeKeyIds = new HashSet<int>();
        if (spec.Doors != null)
        {
            for (int i = 0; i < spec.Doors.Count && validDoors.Count < MaxDoors; i++)
            {
                DoorSpec d = spec.Doors[i];
                if (d == null || !walkable.Contains(d.Cell) || baseForbidden.Contains(d.Cell))
                {
                    continue;
                }
                int id = Math.Max(0, d.KeyId);
                if (!keyCounts.TryGetValue(id, out int available) || available <= 0)
                {
                    continue;
                }
                if (!usedCells.Add(d.Cell))
                {
                    continue;
                }
                int req = d.RequiredCount <= 0 ? available : Math.Clamp(d.RequiredCount, 1, available);
                validDoors.Add(new DoorSpec { Cell = d.Cell, KeyId = id, RequiredCount = req });
                activeKeyIds.Add(id);
            }
        }

        // 移除没有对应门的孤立钥匙
        validKeys.RemoveAll(k => !activeKeyIds.Contains(k.KeyId));

        spec.Keys.Clear();
        spec.Keys.AddRange(validKeys);
        spec.Doors.Clear();
        spec.Doors.AddRange(validDoors);
    }

    private static bool MutateKeyDoor(
        LevelSpec spec, EvalCandidate parent, TierProfile profile, DeterministicRng rng, bool isCombo)
    {
        if (spec.Doors.Count == 0 || spec.Keys.Count == 0)
        {
            PlaceInitialKeyDoors(spec, profile, rng, isCombo);
            return spec.Doors.Count > 0 && spec.Keys.Count > 0;
        }

        var walkable = BuildWalkableSet(spec);
        var staticPath = ComputeStaticShortestPath(spec);
        int roll = rng.NextInt(100);

        if (roll < 30)
        {
            return MutateRelocateKey(spec, walkable, staticPath, rng);
        }
        if (roll < 56)
        {
            return MutateRelocateDoor(spec, parent, walkable, staticPath, rng);
        }
        if (roll < 74 && spec.MechCenters.Count > 0)
        {
            if (MutateAlignFlowerOntoDoor(spec, parent, rng))
            {
                return true;
            }
            return MutateRelocateDoor(spec, parent, walkable, staticPath, rng);
        }
        if (roll < 84)
        {
            return MutateDoorRequiredCount(spec, walkable, staticPath, rng, isCombo);
        }
        if (roll < 93 && spec.Doors.Count < MaxDoors && spec.Keys.Count < MaxKeys)
        {
            return MutateAddSecondDoor(spec, walkable, staticPath, rng);
        }
        if (spec.Doors.Count > 1)
        {
            int removeIdx = spec.Doors.Count - 1;
            for (int i = spec.Doors.Count - 1; i >= 0; i--)
            {
                if (!parent.Trace.CrossedDoorCells.Contains(spec.Doors[i].Cell))
                {
                    removeIdx = i;
                    break;
                }
            }
            int removedKeyId = spec.Doors[removeIdx].KeyId;
            spec.Doors.RemoveAt(removeIdx);
            bool stillUsed = spec.Doors.Exists(d => d.KeyId == removedKeyId);
            if (!stillUsed)
            {
                spec.Keys.RemoveAll(k => k.KeyId == removedKeyId);
            }
            return true;
        }
        return MutateRelocateKey(spec, walkable, staticPath, rng);
    }

    private static bool MutateRelocateKey(
        LevelSpec spec, HashSet<Cell> walkable, HashSet<Cell> staticPath, DeterministicRng rng)
    {
        int kIdx = rng.NextInt(spec.Keys.Count);
        KeySpec key = spec.Keys[kIdx];
        var sameIdDoors = new List<Cell>();
        for (int i = 0; i < spec.Doors.Count; i++)
        {
            if (spec.Doors[i].KeyId == key.KeyId) sameIdDoors.Add(spec.Doors[i].Cell);
        }
        Dictionary<Cell, int> preDoor = ComputeReachableWithoutDoors(walkable, spec.Spawn, sameIdDoors);
        int maxReach = Math.Max(6, spec.InitialMaxLen + spec.FoodLenGain + 4);
        Cell next = PickPocketKeyCell(spec, walkable, staticPath, preDoor, maxReach, rng);
        if (next.Equals(Cell.Zero) || next.Equals(key.Cell))
        {
            return false;
        }
        key.Cell = next;
        return true;
    }

    private static bool MutateRelocateDoor(
        LevelSpec spec, EvalCandidate parent, HashSet<Cell> walkable, HashSet<Cell> staticPath, DeterministicRng rng)
    {
        int dIdx = rng.NextInt(spec.Doors.Count);
        DoorSpec door = spec.Doors[dIdx];
        var spawnDist = ComputeStaticDistMap(walkable, spec.Spawn);
        var goalDist = ComputeStaticDistMap(walkable, spec.Goal);
        int baseGoalDist = spawnDist.TryGetValue(spec.Goal, out int bgd) ? bgd : -1;
        if (baseGoalDist < 3)
        {
            return false;
        }

        // 候选门位优先来自静态最短路或当前最优路线中后段
        var candidatePool = new HashSet<Cell>(staticPath);
        if (parent.Trace.Heads.Count > 4)
        {
            int lo = Math.Max(1, parent.Trace.Heads.Count / 4);
            int hi = parent.Trace.Heads.Count - 2;
            for (int i = lo; i <= hi; i++) candidatePool.Add(parent.Trace.Heads[i]);
        }

        var forbidden = BuildKeyDoorForbiddenSet(spec);
        HashSet<Cell> flowerAndA1Cover = BuildFlowerAndA1CoverSet(spec, walkable);
        var cands = new List<(Cell Cell, double Score)>();
        foreach (Cell c in candidatePool)
        {
            if (forbidden.Contains(c) || c.Equals(door.Cell)) continue;
            if (!spawnDist.TryGetValue(c, out int ds) || ds < 2) continue;
            if (!goalDist.TryGetValue(c, out int dg) || dg < 1) continue;
            Dictionary<Cell, int> without = ComputeReachableWithoutDoors(
                walkable, spec.Spawn, new List<Cell> { c });
            int detour = without.TryGetValue(spec.Goal, out int nd) ? nd - baseGoalDist : 12;
            double sc = detour * 2.5 + (4 - WalkableDegree(c, walkable)) * 3.5 + rng.NextDouble() * 3.0;
            if (flowerAndA1Cover.Contains(c)) sc += 9.0;
            cands.Add((c, sc));
        }
        if (cands.Count == 0)
        {
            return false;
        }
        cands.Sort((a, b) => b.Score.CompareTo(a.Score));
        Cell newDoor = cands[rng.NextInt(Math.Min(4, cands.Count))].Cell;
        door.Cell = newDoor;

        // 校验同 KeyId 钥匙是否仍在门前可达，不在则自动重选到门前口袋
        Dictionary<Cell, int> preDoor = ComputeReachableWithoutDoors(
            walkable, spec.Spawn, new List<Cell> { newDoor });
        int maxReach = Math.Max(6, spec.InitialMaxLen + spec.FoodLenGain + 4);
        for (int i = 0; i < spec.Keys.Count; i++)
        {
            if (spec.Keys[i].KeyId == door.KeyId && !preDoor.ContainsKey(spec.Keys[i].Cell))
            {
                Cell movedKey = PickPocketKeyCell(spec, walkable, staticPath, preDoor, maxReach, rng);
                if (!movedKey.Equals(Cell.Zero))
                {
                    spec.Keys[i].Cell = movedKey;
                }
            }
        }
        return true;
    }

    private static bool MutateDoorRequiredCount(
        LevelSpec spec, HashSet<Cell> walkable, HashSet<Cell> staticPath, DeterministicRng rng, bool isCombo)
    {
        _ = isCombo;
        if (spec.Doors.Count == 0)
        {
            return false;
        }
        DoorSpec door = spec.Doors[rng.NextInt(spec.Doors.Count)];
        var keysForId = new List<int>();
        for (int i = 0; i < spec.Keys.Count; i++)
        {
            if (spec.Keys[i].KeyId == door.KeyId) keysForId.Add(i);
        }

        bool tryIncrease = spec.Keys.Count < MaxKeys && door.RequiredCount < MaxKeys
            && (door.RequiredCount <= 1 || rng.NextInt(100) < 55);
        if (tryIncrease)
        {
            if (door.RequiredCount < keysForId.Count)
            {
                door.RequiredCount++;
                return true;
            }
            Dictionary<Cell, int> preDoor = ComputeReachableWithoutDoors(
                walkable, spec.Spawn, new List<Cell> { door.Cell });
            Cell extra = PickPocketKeyCell(
                spec, walkable, staticPath, preDoor, Math.Max(6, spec.InitialMaxLen + spec.FoodLenGain + 4), rng);
            if (extra.Equals(Cell.Zero))
            {
                return false;
            }
            spec.Keys.Add(new KeySpec { Cell = extra, KeyId = door.KeyId });
            door.RequiredCount = keysForId.Count + 1;
            return true;
        }
        if (door.RequiredCount >= 2)
        {
            door.RequiredCount--;
            bool stillNeeded = spec.Doors.Exists(d => d.KeyId == door.KeyId && d.RequiredCount >= keysForId.Count);
            if (!stillNeeded && keysForId.Count > 1)
            {
                spec.Keys.RemoveAt(keysForId[^1]);
            }
            return true;
        }
        return false;
    }

    private static bool MutateAddSecondDoor(
        LevelSpec spec, HashSet<Cell> walkable, HashSet<Cell> staticPath, DeterministicRng rng)
    {
        var spawnDist = ComputeStaticDistMap(walkable, spec.Spawn);
        var goalDist = ComputeStaticDistMap(walkable, spec.Goal);
        int baseGoalDist = spawnDist.TryGetValue(spec.Goal, out int bgd) ? bgd : -1;
        if (baseGoalDist < 4) return false;
        Cell doorN = PickChokeDoorCell(spec, walkable, staticPath, spawnDist, goalDist, baseGoalDist, rng);
        if (doorN.Equals(Cell.Zero)) return false;

        // 55% 概率走同 KeyId 递进阈值门链（1->2->3...），45% 独立新 KeyId
        if (spec.Doors.Count > 0 && rng.NextInt(100) < 55)
        {
            int targetKeyId = spec.Doors[rng.NextInt(spec.Doors.Count)].KeyId;
            int maxReq = 0;
            int keyCount = 0;
            foreach (DoorSpec d in spec.Doors)
                if (d.KeyId == targetKeyId && d.RequiredCount > maxReq) maxReq = d.RequiredCount;
            foreach (KeySpec k in spec.Keys)
                if (k.KeyId == targetKeyId) keyCount++;
            int nextReq = Math.Max(maxReq, keyCount) + 1;
            if (nextReq <= MaxKeys && spec.Keys.Count < MaxKeys)
            {
                Dictionary<Cell, int> preDoor = ComputeReachableWithoutDoors(
                    walkable, spec.Spawn, new List<Cell> { doorN });
                Cell extraKey = PickPocketKeyCell(
                    spec, walkable, staticPath, preDoor, Math.Max(8, spec.InitialMaxLen + spec.FoodLenGain + 6), rng);
                if (!extraKey.Equals(Cell.Zero))
                {
                    spec.Doors.Add(new DoorSpec { Cell = doorN, KeyId = targetKeyId, RequiredCount = nextReq });
                    spec.Keys.Add(new KeySpec { Cell = extraKey, KeyId = targetKeyId });
                    return true;
                }
            }
        }

        int nextKeyId = 1;
        while (spec.Doors.Exists(d => d.KeyId == nextKeyId)) nextKeyId++;
        spec.Doors.Add(new DoorSpec { Cell = doorN, KeyId = nextKeyId, RequiredCount = 1 });
        Dictionary<Cell, int> preDoor2 = ComputeReachableWithoutDoors(
            walkable, spec.Spawn, new List<Cell> { doorN });
        Cell key2 = PickPocketKeyCell(
            spec, walkable, staticPath, preDoor2, Math.Max(8, spec.InitialMaxLen + spec.FoodLenGain + 6), rng);
        if (key2.Equals(Cell.Zero))
        {
            spec.Doors.RemoveAt(spec.Doors.Count - 1);
            return false;
        }
        spec.Keys.Add(new KeySpec { Cell = key2, KeyId = nextKeyId });
        return true;
    }

    /// <summary>将某朵粉花移近并对齐到门格在解锁前被覆盖的脉冲，自然孕育锁门挡花与延迟开门。</summary>
    private static bool MutateAlignFlowerOntoDoor(
        LevelSpec spec, EvalCandidate parent, DeterministicRng rng)
    {
        if (spec.Doors.Count == 0 || spec.MechCenters.Count == 0)
        {
            return false;
        }
        Cell doorCell = spec.Doors[rng.NextInt(spec.Doors.Count)].Cell;
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
        int interval = Math.Max(1, spec.GrowthInterval);
        int crossStep = parent.Trace.FirstStep.TryGetValue(doorCell, out int st)
            ? st
            : Math.Max(interval + 2, interval * 2);
        int arrivePulse = Math.Max(1, (Math.Max(1, crossStep - 2) - 1) / interval + 1);

        int pickedMech = -1;
        for (int m = 0; m < spec.MechCenters.Count; m++)
        {
            if (MechanicShapes.CoverLevel(doorCell - spec.MechCenters[m]) <= cap)
            {
                pickedMech = m;
                break;
            }
        }
        if (pickedMech < 0)
        {
            pickedMech = PickMechPreferInactive(spec, parent.Trace, rng);
            var floorSet = new HashSet<Cell>(spec.Floor);
            var forbidden = BuildMechForbiddenSet(spec, excludeMechIdx: pickedMech);
            var near = CollectValidMechNeighbors(doorCell, 1, 2, floorSet, forbidden);
            if (near.Count == 0)
            {
                return false;
            }
            Cell savedC = spec.MechCenters[pickedMech];
            int savedL = spec.MechInitialLevels[pickedMech];
            Cell newC = near[rng.NextInt(near.Count)];
            int lv = MechanicShapes.CoverLevel(doorCell - newC);
            int alignedLv = Math.Clamp(lv - Math.Max(1, arrivePulse - 1), MinMechInitialLevel, Math.Min(1, cap));
            spec.MechCenters[pickedMech] = newC;
            spec.MechInitialLevels[pickedMech] = alignedLv;
            if (CountCoverCells(spec) > MaxCoverCells)
            {
                spec.MechCenters[pickedMech] = savedC;
                spec.MechInitialLevels[pickedMech] = savedL;
                return false;
            }
            return !newC.Equals(savedC) || alignedLv != savedL;
        }
        else
        {
            int lv = MechanicShapes.CoverLevel(doorCell - spec.MechCenters[pickedMech]);
            int alignedLv = Math.Clamp(lv - Math.Max(1, arrivePulse - 1), MinMechInitialLevel, Math.Min(1, cap));
            if (spec.MechInitialLevels[pickedMech] == alignedLv)
            {
                alignedLv = Math.Clamp(alignedLv + 1, MinMechInitialLevel, Math.Min(1, cap));
            }
            if (spec.MechInitialLevels[pickedMech] == alignedLv)
            {
                return false;
            }
            spec.MechInitialLevels[pickedMech] = alignedLv;
            return true;
        }
    }

    private static void RunKeyDoorCounterfactual(
        LevelSpec spec,
        string fullRoute,
        int fullSteps,
        int cfBudget,
        RuleState state,
        ExactBfsSolver solver,
        FlowerEvolutionMetrics metrics,
        Func<bool> cancelled)
    {
        if (spec.Doors.Count == 0 || (cancelled != null && cancelled()))
        {
            return;
        }
        LevelSpec noC = CloneSpec(spec);
        noC.Doors.Clear();
        noC.Keys.Clear();
        state.EnableShield = true;
        state.Setup(noC);
        state.Start();
        var cfOpts = new SearchOptions
        {
            EnableShield = true,
            MaxCutCells = -1,
            IncumbentRoute = fullRoute,
            IgnoreTrace = true,
            Cancelled = cancelled,
        };
        SearchReport rep = solver.SolveAStarReport(state, Math.Min(cfBudget, 35_000), cfOpts);
        if (rep.Status == "SOLVABLE")
        {
            metrics.DoorNecessary = rep.Steps <= fullSteps - 2;
        }
    }
}
