using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

// 职责：有机轮廓、牙齿、腔室、走廊 / 侧袋 / 跨段捷径等布局雕刻。
public static partial class CompactTopologyBuilder
{
    // ── 有机轮廓 & 走廊雕刻辅助 ─────────────────────────────────

    private static void CarveOrganicSilhouette(
        LayoutDraft draft, DeterministicRng rng, int trimDepth, int edgeBites)
    {
        int w = draft.Width;
        int h = draft.Height;
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                draft.Floor.Add(new Cell(x, y));
            }
        }

        // 四个角做非对称削角（每次削 1–3 格），保证不是矩形大盒子。
        int[] cornerMasks = { 0, 1, 2, 3 };
        rng.Shuffle(cornerMasks);
        int cornersToTrim = 3 + rng.NextInt(2); // 3 or 4 corners
        for (int i = 0; i < cornersToTrim; i++)
        {
            int corner = cornerMasks[i];
            int cx = (corner & 1) == 0 ? 0 : w - 1;
            int cy = (corner & 2) == 0 ? 0 : h - 1;
            int dx = cx == 0 ? 1 : -1;
            int dy = cy == 0 ? 1 : -1;

            draft.Floor.Remove(new Cell(cx, cy));
            if (trimDepth >= 2 && rng.NextInt(3) != 0)
            {
                if (rng.NextInt(2) == 0)
                {
                    draft.Floor.Remove(new Cell(cx + dx, cy));
                }
                else
                {
                    draft.Floor.Remove(new Cell(cx, cy + dy));
                }
            }
            if (trimDepth >= 2 && w >= 10 && h >= 8 && rng.NextInt(3) == 0)
            {
                draft.Floor.Remove(new Cell(cx + dx, cy));
                draft.Floor.Remove(new Cell(cx, cy + dy));
            }
        }

        // 1–2 处边缘浅咬口（1–2 格），让轮廓更有手绘感。
        for (int b = 0; b < edgeBites; b++)
        {
            int side = rng.NextInt(4);
            Cell bite = side switch
            {
                0 => new Cell(2 + rng.NextInt(Math.Max(1, w - 4)), 0),
                1 => new Cell(2 + rng.NextInt(Math.Max(1, w - 4)), h - 1),
                2 => new Cell(0, 2 + rng.NextInt(Math.Max(1, h - 4))),
                _ => new Cell(w - 1, 2 + rng.NextInt(Math.Max(1, h - 4))),
            };
            draft.Floor.Remove(bite);
            if (!SpansBoundingBox(draft.Floor, w, h)
                || !IsWalkableConnected(w, h, draft.Floor, draft.Obstacles))
            {
                draft.Floor.Add(bite);
            }
        }
    }

    private static void AddEdgeTeeth(LayoutDraft draft, int count, DeterministicRng rng)
    {
        int w = draft.Width;
        int h = draft.Height;
        var rim = new List<Cell>();
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c)) continue;
            bool onRim = c.X == 0 || c.Y == 0 || c.X == w - 1 || c.Y == h - 1;
            if (onRim && WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
            {
                rim.Add(c);
            }
        }
        rim = SortedCells(new HashSet<Cell>(rim));
        rng.Shuffle(rim);
        int placed = 0;
        foreach (Cell c in rim)
        {
            if (placed >= count) break;
            draft.Obstacles.Add(c);
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                || CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells + 2)
            {
                draft.Obstacles.Remove(c);
                continue;
            }
            placed++;
        }
    }

    private static void ProtectGateTriplet(LayoutDraft draft, Cell gate, bool verticalDivider)
    {
        draft.ProtectedWalkable.Add(gate);
        if (verticalDivider)
        {
            Cell left = new(gate.X - 1, gate.Y);
            Cell right = new(gate.X + 1, gate.Y);
            if (left.X >= 0) { draft.Floor.Add(left); draft.Obstacles.Remove(left); draft.ProtectedWalkable.Add(left); }
            if (right.X < draft.Width) { draft.Floor.Add(right); draft.Obstacles.Remove(right); draft.ProtectedWalkable.Add(right); }
        }
        else
        {
            Cell up = new(gate.X, gate.Y - 1);
            Cell down = new(gate.X, gate.Y + 1);
            if (up.Y >= 0) { draft.Floor.Add(up); draft.Obstacles.Remove(up); draft.ProtectedWalkable.Add(up); }
            if (down.Y < draft.Height) { draft.Floor.Add(down); draft.Obstacles.Remove(down); draft.ProtectedWalkable.Add(down); }
        }
    }

    private static void AddChamberNubs(LayoutDraft draft, int count, DeterministicRng rng)
    {
        int w = draft.Width;
        int h = draft.Height;
        var candidates = new List<Cell>();
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c) || draft.ProtectedWalkable.Contains(c)) continue;
            if (WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
            {
                candidates.Add(c);
            }
        }
        candidates = SortedCells(new HashSet<Cell>(candidates));
        rng.Shuffle(candidates);
        int placed = 0;
        foreach (Cell c in candidates)
        {
            if (placed >= count) break;
            draft.Obstacles.Add(c);
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                || CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells + 2)
            {
                draft.Obstacles.Remove(c);
                continue;
            }
            placed++;
        }
    }

    private static void CarveSegment(
        LayoutDraft draft, Cell from, Cell to, List<Cell> spine, HashSet<Cell> spineSet, DeterministicRng rng)
    {
        Cell cur = from;
        void CarveCell(Cell c)
        {
            draft.Floor.Add(c);
            draft.Obstacles.Remove(c);
            if (spineSet.Add(c))
            {
                spine.Add(c);
            }
        }

        CarveCell(cur);
        while (!cur.Equals(to))
        {
            bool moveX;
            if (cur.X == to.X) moveX = false;
            else if (cur.Y == to.Y) moveX = true;
            else moveX = rng.NextInt(2) == 0;

            cur = moveX
                ? new Cell(cur.X + Math.Sign(to.X - cur.X), cur.Y)
                : new Cell(cur.X, cur.Y + Math.Sign(to.Y - cur.Y));
            CarveCell(cur);
        }
    }

    private static bool TryCarveDeepPocket(
        LayoutDraft draft, Cell anchor, int depth, DeterministicRng rng, out List<Cell> pocket)
    {
        pocket = new List<Cell>();
        Cell[] dirs = { new(1, 0), new(-1, 0), new(0, 1), new(0, -1) };
        rng.Shuffle(dirs);

        foreach (Cell d in dirs)
        {
            var carved = new List<Cell>();
            Cell cur = anchor;
            Cell curDir = d;
            for (int step = 0; step < depth; step++)
            {
                if (step >= 2 && rng.NextInt(2) == 0)
                {
                    // 允许在第 3 格拐 90° 形成 L 型深袋。
                    Cell perp = curDir.X != 0
                        ? new Cell(0, rng.NextInt(2) == 0 ? 1 : -1)
                        : new Cell(rng.NextInt(2) == 0 ? 1 : -1, 0);
                    Cell turn = cur + perp;
                    if (CanCarvePocketCell(draft, turn, cur, carved))
                    {
                        curDir = perp;
                    }
                }
                Cell next = cur + curDir;
                if (!CanCarvePocketCell(draft, next, cur, carved))
                {
                    break;
                }
                carved.Add(next);
                cur = next;
            }

            if (carved.Count >= 2)
            {
                foreach (Cell c in carved)
                {
                    draft.Floor.Add(c);
                    draft.Obstacles.Remove(c);
                }
                pocket = carved;
                return true;
            }
        }
        return false;
    }

    private static bool CanCarvePocketCell(
        LayoutDraft draft, Cell cell, Cell prev, List<Cell> alreadyCarved)
    {
        if (cell.X < 0 || cell.Y < 0 || cell.X >= draft.Width || cell.Y >= draft.Height)
        {
            return false;
        }
        if (!draft.Floor.Contains(cell) || !draft.Obstacles.Contains(cell))
        {
            return false;
        }
        if (alreadyCarved.Contains(cell))
        {
            return false;
        }
        // 除了上一步格 prev 外，不与其他可走格邻接，确保它是真正的独立深袋。
        foreach (Cell n in GridModel.Neighbors(cell))
        {
            if (n.Equals(prev)) continue;
            if (IsWalkable(n, draft.Floor, draft.Obstacles) || alreadyCarved.Contains(n))
            {
                return false;
            }
        }
        return true;
    }

    private static void TryCarveCrossLink(LayoutDraft draft, DeterministicRng rng)
    {
        List<Cell> walkable = SortedCells(WalkableSet(draft.Floor, draft.Obstacles));
        if (walkable.Count < 12) return;
        rng.Shuffle(walkable);

        foreach (Cell a in walkable)
        {
            Dictionary<Cell, int> dist = BfsDistWalkable(a, draft.Width, draft.Height, draft.Floor, draft.Obstacles);
            foreach (Cell d in new[] { new Cell(1, 0), new Cell(-1, 0), new Cell(0, 1), new Cell(0, -1) })
            {
                for (int gap = 1; gap <= 2; gap++)
                {
                    Cell b = new(a.X + d.X * (gap + 1), a.Y + d.Y * (gap + 1));
                    if (!dist.TryGetValue(b, out int gd) || gd < 6)
                    {
                        continue;
                    }
                    bool allBlocked = true;
                    var bridge = new List<Cell>(gap);
                    for (int k = 1; k <= gap; k++)
                    {
                        Cell m = new(a.X + d.X * k, a.Y + d.Y * k);
                        if (!draft.Floor.Contains(m) || !draft.Obstacles.Contains(m))
                        {
                            allBlocked = false;
                            break;
                        }
                        bridge.Add(m);
                    }
                    if (!allBlocked) continue;

                    foreach (Cell m in bridge)
                    {
                        draft.Obstacles.Remove(m);
                    }
                    bool bad3x3 = false;
                    foreach (Cell m in bridge)
                    {
                        if (HasOpen3x3Near(m, draft.Width, draft.Height, draft.Floor, draft.Obstacles))
                        {
                            bad3x3 = true;
                            break;
                        }
                    }
                    if (bad3x3)
                    {
                        foreach (Cell m in bridge)
                        {
                            draft.Obstacles.Add(m);
                        }
                        continue;
                    }

                    draft.PreferredMechCells.Add(a);
                    draft.PreferredMechCells.Add(b);
                    foreach (Cell m in bridge)
                    {
                        draft.PreferredMechCells.Add(m);
                    }
                    return;
                }
            }
        }
    }

    private static bool TryExpandCorridorCell(LayoutDraft draft, DeterministicRng rng)
    {
        var candidates = new List<Cell>();
        foreach (Cell obs in draft.Obstacles)
        {
            int walkNeighbors = 0;
            foreach (Cell n in GridModel.Neighbors(obs))
            {
                if (IsWalkable(n, draft.Floor, draft.Obstacles))
                {
                    walkNeighbors++;
                }
            }
            if (walkNeighbors >= 1 && walkNeighbors <= 2)
            {
                candidates.Add(obs);
            }
        }
        candidates = SortedCells(new HashSet<Cell>(candidates));
        rng.Shuffle(candidates);
        foreach (Cell c in candidates)
        {
            draft.Obstacles.Remove(c);
            if (!HasOpen3x3Near(c, draft.Width, draft.Height, draft.Floor, draft.Obstacles)
                && !IsOneTileStub(c, draft.Floor, draft.Obstacles))
            {
                return true;
            }
            draft.Obstacles.Add(c);
        }
        return false;
    }

    private static void TrimOuterDeadWalls(LayoutDraft draft)
    {
        int w = draft.Width;
        int h = draft.Height;
        var toRemove = new List<Cell>();
        foreach (Cell obs in draft.Obstacles)
        {
            bool touchesWalkable8 = false;
            for (int dy = -1; dy <= 1 && !touchesWalkable8; dy++)
            {
                for (int dx = -1; dx <= 1; dx++)
                {
                    if (dx == 0 && dy == 0) continue;
                    Cell n = new(obs.X + dx, obs.Y + dy);
                    if (IsWalkable(n, draft.Floor, draft.Obstacles))
                    {
                        touchesWalkable8 = true;
                        break;
                    }
                }
            }
            if (!touchesWalkable8)
            {
                toRemove.Add(obs);
            }
        }
        toRemove = SortedCells(new HashSet<Cell>(toRemove));
        foreach (Cell c in toRemove)
        {
            draft.Floor.Remove(c);
            draft.Obstacles.Remove(c);
            if (!SpansBoundingBox(draft.Floor, w, h))
            {
                draft.Floor.Add(c);
                draft.Obstacles.Add(c);
            }
        }
    }
}
