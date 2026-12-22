using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

// 职责：拓扑修复与结构不变量保障（剪枝、破 3×3、去短刺、调均度 / 面积）。
public static partial class CompactTopologyBuilder
{
    // ── 拓扑修复与结构不变量保障 ─────────────────────────────────

    private static void PolishTopology(LayoutDraft draft, CompactTopologyKind kind, DeterministicRng rng)
    {
        draft.Obstacles.IntersectWith(draft.Floor);
        (double minDeg, double maxDeg) = kind == CompactTopologyKind.PocketCorridor
            ? (2.10, 2.58)
            : (2.12, 2.68);

        for (int pass = 0; pass < 8; pass++)
        {
            bool changed = false;
            changed |= PruneDisconnectedWalkable(draft);
            changed |= BreakOpen3x3Patches(draft, rng);
            changed |= RemoveOneTileStubs(draft);
            changed |= TuneDegreeAndArea(draft, minDeg, maxDeg, rng);
            if (!changed)
            {
                break;
            }
        }
        PruneDisconnectedWalkable(draft);
        BreakOpen3x3Patches(draft, rng);
        RemoveOneTileStubs(draft);
        draft.Obstacles.IntersectWith(draft.Floor);
    }

    private static bool PruneDisconnectedWalkable(LayoutDraft draft)
    {
        HashSet<Cell> walkable = WalkableSet(draft.Floor, draft.Obstacles);
        if (walkable.Count == 0) return false;

        var visited = new HashSet<Cell>();
        List<Cell> largest = null;
        var allComponents = new List<List<Cell>>();

        foreach (Cell start in SortedCells(walkable))
        {
            if (visited.Contains(start)) continue;
            var comp = new List<Cell>();
            var q = new Queue<Cell>();
            visited.Add(start);
            q.Enqueue(start);
            while (q.Count > 0)
            {
                Cell cur = q.Dequeue();
                comp.Add(cur);
                foreach (Cell n in GridModel.Neighbors(cur))
                {
                    if (walkable.Contains(n) && visited.Add(n))
                    {
                        q.Enqueue(n);
                    }
                }
            }
            allComponents.Add(comp);
            if (largest == null || comp.Count > largest.Count)
            {
                largest = comp;
            }
        }

        if (allComponents.Count <= 1) return false;
        foreach (List<Cell> comp in allComponents)
        {
            if (ReferenceEquals(comp, largest)) continue;
            foreach (Cell c in comp)
            {
                draft.Obstacles.Add(c);
            }
        }
        return true;
    }

    private static bool BreakOpen3x3Patches(LayoutDraft draft, DeterministicRng rng)
    {
        bool any = false;
        for (int guard = 0; guard < 64; guard++)
        {
            if (!FindFirstOpen3x3(draft.Width, draft.Height, draft.Floor, draft.Obstacles, out int px, out int py))
            {
                break;
            }

            // 选一个破块格：优先中心或贴邻已有障碍的格（避免孤点），且不破坏连通性。
            Cell best = default;
            int bestScore = int.MinValue;
            bool found = false;
            for (int dy = 0; dy < 3; dy++)
            {
                for (int dx = 0; dx < 3; dx++)
                {
                    Cell c = new(px + dx, py + dy);
                    if (draft.ProtectedWalkable.Contains(c)) continue;
                    draft.Obstacles.Add(c);
                    bool ok = IsWalkableConnected(draft.Width, draft.Height, draft.Floor, draft.Obstacles);
                    int stubsCreated = ok ? CountAdjacentStubs(c, draft.Floor, draft.Obstacles) : 99;
                    draft.Obstacles.Remove(c);
                    if (!ok) continue;

                    int adjObs = CountAdjacentObstacles(c, draft.Obstacles);
                    int score = (dx == 1 && dy == 1 ? 4 : 0) + adjObs * 3 - stubsCreated * 6 + rng.NextInt(2);
                    if (!found || score > bestScore)
                    {
                        bestScore = score;
                        best = c;
                        found = true;
                    }
                }
            }

            if (!found)
            {
                // 极端保护冲突：放宽保护选中心。
                best = new Cell(px + 1, py + 1);
                draft.ProtectedWalkable.Remove(best);
            }
            draft.Obstacles.Add(best);
            any = true;
        }
        return any;
    }

    private static bool RemoveOneTileStubs(LayoutDraft draft)
    {
        bool any = false;
        for (int guard = 0; guard < 64; guard++)
        {
            bool removedThisPass = false;
            foreach (Cell c in SortedCells(WalkableSet(draft.Floor, draft.Obstacles)))
            {
                if (draft.ProtectedWalkable.Contains(c)) continue;
                if (!IsOneTileStub(c, draft.Floor, draft.Obstacles)) continue;

                bool onBoundary = false;
                foreach (Cell n in GridModel.Neighbors(c))
                {
                    if (!draft.Floor.Contains(n))
                    {
                        onBoundary = true;
                        break;
                    }
                }
                if (onBoundary)
                {
                    draft.Floor.Remove(c);
                    if (!SpansBoundingBox(draft.Floor, draft.Width, draft.Height))
                    {
                        draft.Floor.Add(c);
                        draft.Obstacles.Add(c);
                    }
                }
                else
                {
                    draft.Obstacles.Add(c);
                }
                removedThisPass = true;
                any = true;
            }
            if (!removedThisPass) break;
        }
        return any;
    }

    private static bool TuneDegreeAndArea(
        LayoutDraft draft, double minDeg, double maxDeg, DeterministicRng rng)
    {
        bool any = false;
        int w = draft.Width;
        int h = draft.Height;

        // 1) 均度过高或可走格过多：补障碍（优先高连通格且贴邻障碍）。
        for (int i = 0; i < 32; i++)
        {
            int walkCount = CountWalkable(draft.Floor, draft.Obstacles);
            double deg = AverageWalkableDegree(draft.Floor, draft.Obstacles);
            if (deg <= maxDeg && walkCount <= MaxWalkableCells) break;
            if (walkCount <= MinWalkableCells) break;

            var cands = new List<Cell>();
            foreach (Cell c in draft.Floor)
            {
                if (draft.Obstacles.Contains(c) || draft.ProtectedWalkable.Contains(c)) continue;
                if (WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
                {
                    cands.Add(c);
                }
            }
            cands = SortedCells(new HashSet<Cell>(cands));
            rng.Shuffle(cands);
            bool placed = false;
            foreach (Cell c in cands)
            {
                draft.Obstacles.Add(c);
                if (IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                    && CountAdjacentStubs(c, draft.Floor, draft.Obstacles) == 0)
                {
                    placed = true;
                    any = true;
                    break;
                }
                draft.Obstacles.Remove(c);
            }
            if (!placed) break;
        }

        // 2) 均度过低或可走格过少：适度打通障碍格（不产生 3x3 纯空地）。
        for (int i = 0; i < 32; i++)
        {
            int walkCount = CountWalkable(draft.Floor, draft.Obstacles);
            double deg = AverageWalkableDegree(draft.Floor, draft.Obstacles);
            if (deg >= minDeg && walkCount >= MinWalkableCells) break;
            if (walkCount >= MaxWalkableCells) break;

            var cands = new List<Cell>();
            foreach (Cell obs in draft.Obstacles)
            {
                if (draft.ProtectedObstacles.Contains(obs)) continue;
                int wn = WalkableNeighborCount(obs, draft.Floor, draft.Obstacles);
                if (wn >= 2 || (walkCount < MinWalkableCells && wn >= 1))
                {
                    cands.Add(obs);
                }
            }
            cands = SortedCells(new HashSet<Cell>(cands));
            rng.Shuffle(cands);
            bool opened = false;
            foreach (Cell obs in cands)
            {
                draft.Obstacles.Remove(obs);
                if (!HasOpen3x3Near(obs, w, h, draft.Floor, draft.Obstacles)
                    && !IsOneTileStub(obs, draft.Floor, draft.Obstacles))
                {
                    opened = true;
                    any = true;
                    break;
                }
                draft.Obstacles.Add(obs);
            }
            if (!opened) break;
        }

        return any;
    }
}
