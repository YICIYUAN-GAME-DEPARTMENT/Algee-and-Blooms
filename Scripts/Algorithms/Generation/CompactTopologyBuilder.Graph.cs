using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

// 职责：连通性 / 均度等公开图查询与通用网格、坐标、BFS 工具。
public static partial class CompactTopologyBuilder
{
    public static bool IsWalkableConnected(
        int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (width <= 0 || height <= 0 || floor == null || floor.Count == 0)
        {
            return false;
        }
        Cell start = default;
        int walkableCount = 0;
        foreach (Cell c in floor)
        {
            if (c.X < 0 || c.Y < 0 || c.X >= width || c.Y >= height)
            {
                continue;
            }
            if (obstacles != null && obstacles.Contains(c))
            {
                continue;
            }
            if (walkableCount == 0)
            {
                start = c;
            }
            walkableCount++;
        }
        if (walkableCount == 0)
        {
            return false;
        }
        var visited = new HashSet<Cell>(walkableCount) { start };
        var queue = new Queue<Cell>();
        queue.Enqueue(start);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height)
                {
                    continue;
                }
                if (!floor.Contains(n) || (obstacles != null && obstacles.Contains(n)))
                {
                    continue;
                }
                if (visited.Add(n))
                {
                    queue.Enqueue(n);
                }
            }
        }
        return visited.Count == walkableCount;
    }

    public static double AverageWalkableDegree(HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (floor == null || floor.Count == 0)
        {
            return 0.0;
        }
        int walkableCount = 0;
        int degreeSum = 0;
        foreach (Cell c in floor)
        {
            if (obstacles != null && obstacles.Contains(c))
            {
                continue;
            }
            walkableCount++;
            foreach (Cell n in GridModel.Neighbors(c))
            {
                if (floor.Contains(n) && (obstacles == null || !obstacles.Contains(n)))
                {
                    degreeSum++;
                }
            }
        }
        return walkableCount == 0 ? 0.0 : (double)degreeSum / walkableCount;
    }

    // ── 通用网格工具 ─────────────────────────────────────────────

    private static string NormalizeTier(string tier)
    {
        return (tier ?? "").Trim().ToLowerInvariant() switch
        {
            "easy" => "easy",
            "hard" => "hard",
            "expert" => "expert",
            _ => "normal",
        };
    }

    private static string TopologyTagFor(CompactTopologyKind kind)
    {
        return kind switch
        {
            CompactTopologyKind.RingIsland => "ring_island",
            CompactTopologyKind.TwinChamber => "twin_chamber",
            CompactTopologyKind.PocketCorridor => "pocket_corridor",
            CompactTopologyKind.ClusterPillar => "cluster_pillar",
            _ => "ring_island",
        };
    }

    private static List<Cell> SortedCells(IEnumerable<Cell> cells)
    {
        var list = new List<Cell>(cells);
        list.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));
        return list;
    }

    private static HashSet<Cell> WalkableSet(HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        var walkable = new HashSet<Cell>(floor);
        walkable.ExceptWith(obstacles);
        return walkable;
    }

    private static int CountWalkable(HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int count = 0;
        foreach (Cell c in floor)
        {
            if (!obstacles.Contains(c)) count++;
        }
        return count;
    }

    private static bool IsWalkable(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        return floor.Contains(c) && !obstacles.Contains(c);
    }

    private static int WalkableDegree(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (!IsWalkable(c, floor, obstacles)) return 0;
        return WalkableNeighborCount(c, floor, obstacles);
    }

    private static int WalkableNeighborCount(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int deg = 0;
        foreach (Cell n in GridModel.Neighbors(c))
        {
            if (IsWalkable(n, floor, obstacles)) deg++;
        }
        return deg;
    }

    private static bool HasWalkableNeighbor(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        return WalkableNeighborCount(c, floor, obstacles) > 0;
    }

    private static int CountAdjacentObstacles(Cell c, HashSet<Cell> obstacles)
    {
        int count = 0;
        foreach (Cell n in GridModel.Neighbors(c))
        {
            if (obstacles.Contains(n)) count++;
        }
        return count;
    }

    /// <summary>1 格短刺判定：自身可走度 = 1，且唯一可走邻居的度 >= 3（区别于深度 >= 2 的深侧袋）。</summary>
    private static bool IsOneTileStub(Cell c, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        if (!IsWalkable(c, floor, obstacles)) return false;
        Cell sole = default;
        int deg = 0;
        foreach (Cell n in GridModel.Neighbors(c))
        {
            if (IsWalkable(n, floor, obstacles))
            {
                sole = n;
                deg++;
            }
        }
        if (deg != 1) return false;
        return WalkableDegree(sole, floor, obstacles) >= 3;
    }

    private static int CountAdjacentStubs(Cell blockedCell, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int stubs = 0;
        foreach (Cell n in GridModel.Neighbors(blockedCell))
        {
            if (IsOneTileStub(n, floor, obstacles)) stubs++;
        }
        return stubs;
    }

    private static bool FindFirstOpen3x3(
        int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles, out int px, out int py)
    {
        for (int y = 0; y <= height - 3; y++)
        {
            for (int x = 0; x <= width - 3; x++)
            {
                if (IsOpen3x3(x, y, floor, obstacles))
                {
                    px = x;
                    py = y;
                    return true;
                }
            }
        }
        px = -1;
        py = -1;
        return false;
    }

    private static bool HasOpen3x3Near(
        Cell c, int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        int y0 = Math.Max(0, c.Y - 2);
        int y1 = Math.Min(height - 3, c.Y);
        int x0 = Math.Max(0, c.X - 2);
        int x1 = Math.Min(width - 3, c.X);
        for (int y = y0; y <= y1; y++)
        {
            for (int x = x0; x <= x1; x++)
            {
                if (IsOpen3x3(x, y, floor, obstacles)) return true;
            }
        }
        return false;
    }

    private static bool IsOpen3x3(int x0, int y0, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        for (int dy = 0; dy < 3; dy++)
        {
            for (int dx = 0; dx < 3; dx++)
            {
                Cell c = new(x0 + dx, y0 + dy);
                if (!floor.Contains(c) || obstacles.Contains(c))
                {
                    return false;
                }
            }
        }
        return true;
    }

    private static bool SpansBoundingBox(HashSet<Cell> floor, int width, int height)
    {
        bool left = false, right = false, top = false, bottom = false;
        foreach (Cell c in floor)
        {
            if (c.X == 0) left = true;
            if (c.X == width - 1) right = true;
            if (c.Y == 0) top = true;
            if (c.Y == height - 1) bottom = true;
        }
        return left && right && top && bottom;
    }

    private static int MinManhattan(Cell c, IReadOnlyList<Cell> list)
    {
        if (list == null || list.Count == 0) return int.MaxValue;
        int best = int.MaxValue;
        for (int i = 0; i < list.Count; i++)
        {
            int d = Math.Abs(c.X - list[i].X) + Math.Abs(c.Y - list[i].Y);
            if (d < best) best = d;
        }
        return best;
    }

    private static Dictionary<Cell, int> BfsDistWalkable(
        Cell start, int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        var dist = new Dictionary<Cell, int> { [start] = 0 };
        var queue = new Queue<Cell>();
        queue.Enqueue(start);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            int nd = dist[cur] + 1;
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height) continue;
                if (dist.ContainsKey(n) || !floor.Contains(n) || obstacles.Contains(n)) continue;
                dist[n] = nd;
                queue.Enqueue(n);
            }
        }
        return dist;
    }

    private static List<Cell> BfsShortestPath(
        Cell start, Cell goal, int width, int height, HashSet<Cell> floor, HashSet<Cell> obstacles)
    {
        var parent = new Dictionary<Cell, Cell>();
        var seen = new HashSet<Cell> { start };
        var queue = new Queue<Cell>();
        queue.Enqueue(start);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            if (cur.Equals(goal))
            {
                var path = new List<Cell> { goal };
                Cell node = goal;
                while (!node.Equals(start))
                {
                    node = parent[node];
                    path.Add(node);
                }
                path.Reverse();
                return path;
            }
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height) continue;
                if (seen.Contains(n) || !floor.Contains(n) || obstacles.Contains(n)) continue;
                seen.Add(n);
                parent[n] = cur;
                queue.Enqueue(n);
            }
        }
        return null;
    }
}
