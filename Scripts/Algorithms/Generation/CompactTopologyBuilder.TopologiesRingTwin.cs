using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

// 职责：RingIsland 与 TwinChamber 两类拓扑原型构建。
public static partial class CompactTopologyBuilder
{
    /// <summary>
    /// 环岛（8x7–11x9）：有机轮廓 + 1–2 个非对称中岛 + 1–2 处侧袋；
    /// 环道宽度 1–2 格，天然适合绕岛闭合大截断与岛缘花丛穿道。
    /// </summary>
    private static LayoutDraft BuildRingIsland(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 8 + rng.NextInt(2),   // 8..9
            "normal" => 9 + rng.NextInt(2), // 9..10
            _ => 9 + rng.NextInt(3),        // 9..11
        };
        int h = tier switch
        {
            "easy" => 7 + rng.NextInt(2),   // 7..8
            "normal" => 7 + rng.NextInt(2), // 7..8
            _ => 8 + rng.NextInt(2),        // 8..9
        };

        var draft = new LayoutDraft { Width = w, Height = h };
        CarveOrganicSilhouette(draft, rng, trimDepth: 2, edgeBites: 1 + rng.NextInt(2));

        // 主岛：避开最外圈 1–2 格，保留完整可走环道。
        int iw = w >= 10 ? 2 + rng.NextInt(2) : 2;
        int ih = h >= 8 ? 2 + rng.NextInt(2) : 2;
        int x0 = Math.Clamp((w - iw) / 2 + rng.NextInt(3) - 1, 2, w - iw - 2);
        int y0 = Math.Clamp((h - ih) / 2 + rng.NextInt(3) - 1, 2, h - ih - 2);

        var islandCells = new List<Cell>();
        for (int y = y0; y < y0 + ih; y++)
        {
            for (int x = x0; x < x0 + iw; x++)
            {
                Cell c = new(x, y);
                if (draft.Floor.Contains(c))
                {
                    draft.Obstacles.Add(c);
                    draft.ProtectedObstacles.Add(c);
                    islandCells.Add(c);
                }
            }
        }

        // 非对称凸起（L/T 伸臂），让左右/上下环道宽度不同。
        var armCandidates = new List<Cell>();
        foreach (Cell c in islandCells)
        {
            foreach (Cell n in GridModel.Neighbors(c))
            {
                if (n.X >= 2 && n.X <= w - 3 && n.Y >= 2 && n.Y <= h - 3
                    && draft.Floor.Contains(n) && !draft.Obstacles.Contains(n))
                {
                    armCandidates.Add(n);
                }
            }
        }
        armCandidates = SortedCells(new HashSet<Cell>(armCandidates));
        rng.Shuffle(armCandidates);
        int extraArms = 1 + rng.NextInt(2);
        for (int i = 0; i < armCandidates.Count && extraArms > 0; i++)
        {
            Cell arm = armCandidates[i];
            draft.Obstacles.Add(arm);
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles))
            {
                draft.Obstacles.Remove(arm);
            }
            else
            {
                islandCells.Add(arm);
                extraArms--;
            }
        }

        // 大盘或高难加第二座副岛（2–3 格），形成双环 / 8 字通道。
        bool wantSecondIsland = w >= 10 || (tier is "hard" or "expert") || rng.NextInt(2) == 0;
        if (wantSecondIsland)
        {
            var secCandidates = new List<Cell>();
            for (int y = 2; y <= h - 3; y++)
            {
                for (int x = 2; x <= w - 3; x++)
                {
                    Cell c = new(x, y);
                    if (!draft.Floor.Contains(c) || draft.Obstacles.Contains(c))
                    {
                        continue;
                    }
                    int minD = MinManhattan(c, islandCells);
                    if (minD >= 2 && minD <= 4)
                    {
                        secCandidates.Add(c);
                    }
                }
            }
            rng.Shuffle(secCandidates);
            foreach (Cell anchor in secCandidates)
            {
                Cell partner = rng.NextInt(2) == 0
                    ? new Cell(anchor.X + 1, anchor.Y)
                    : new Cell(anchor.X, anchor.Y + 1);
                if (partner.X > w - 3 || partner.Y > h - 3
                    || !draft.Floor.Contains(partner) || draft.Obstacles.Contains(partner))
                {
                    continue;
                }
                if (MinManhattan(partner, islandCells) < 2)
                {
                    continue;
                }
                draft.Obstacles.Add(anchor);
                draft.Obstacles.Add(partner);
                if (IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                    && CountWalkable(draft.Floor, draft.Obstacles) >= MinWalkableCells + 4)
                {
                    islandCells.Add(anchor);
                    islandCells.Add(partner);
                    break;
                }
                draft.Obstacles.Remove(anchor);
                draft.Obstacles.Remove(partner);
            }
        }

        // 外缘 1–2 处短墙齿，形成侧袋并打散 3x3 空地。
        AddEdgeTeeth(draft, 1 + rng.NextInt(2), rng);

        // 优先花位：岛边缘（岛自身邻近环道格 + 紧邻岛的环道格）。
        foreach (Cell c in islandCells)
        {
            if (HasWalkableNeighbor(c, draft.Floor, draft.Obstacles))
            {
                draft.PreferredMechCells.Add(c);
            }
            foreach (Cell n in GridModel.Neighbors(c))
            {
                if (IsWalkable(n, draft.Floor, draft.Obstacles))
                {
                    draft.PreferredMechCells.Add(n);
                }
            }
        }

        // 优先侧袋食物：外缘贴墙角。
        foreach (Cell c in draft.Floor)
        {
            if (!draft.Obstacles.Contains(c) && WalkableDegree(c, draft.Floor, draft.Obstacles) <= 2)
            {
                draft.PreferredFoodCells.Add(c);
            }
        }

        // 起终点偏好：环岛对侧。
        bool horizontalSplit = rng.NextInt(2) == 0;
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c))
            {
                continue;
            }
            if (horizontalSplit)
            {
                if (c.X <= 2) draft.PreferredSpawnZone.Add(c);
                if (c.X >= w - 3) draft.PreferredGoalZone.Add(c);
            }
            else
            {
                if (c.Y <= 2) draft.PreferredSpawnZone.Add(c);
                if (c.Y >= h - 3) draft.PreferredGoalZone.Add(c);
            }
        }

        return draft;
    }

    /// <summary>
    /// 双/三腔室（8x6–12x8）：锯齿隔墙切出 2–3 个紧凑腔室，留 1–2 道 1–2 格窄门；
    /// 初始花丛优先放在门旁（负初始等级 -4..-1），引导抢门或身体挡花守门。
    /// </summary>
    private static LayoutDraft BuildTwinChamber(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 9 + rng.NextInt(2),   // 9..10
            "normal" => 9 + rng.NextInt(3), // 9..11
            _ => 10 + rng.NextInt(3),       // 10..12
        };
        int h = tier switch
        {
            "easy" => w >= 10 ? 6 + rng.NextInt(2) : 7, // 10x6..10x7 or 9x7 (>= 60 cells)
            "normal" => 7 + rng.NextInt(2),             // 7..8
            _ => 7 + rng.NextInt(2),                    // 7..8
        };

        var draft = new LayoutDraft { Width = w, Height = h };
        CarveOrganicSilhouette(draft, rng, trimDepth: 1 + rng.NextInt(2), edgeBites: 1);

        bool verticalDivider = w >= h + 2 || rng.NextInt(4) != 0;
        int dividerCount = verticalDivider && w >= 11 && (tier is "hard" or "expert") && rng.NextInt(2) == 0
            ? 2
            : 1;

        var gateCells = new List<Cell>();
        var dividerWallCells = new List<Cell>();

        if (verticalDivider)
        {
            for (int d = 0; d < dividerCount; d++)
            {
                int baseX = dividerCount == 1
                    ? w / 2 + rng.NextInt(3) - 1
                    : (d == 0 ? Math.Max(3, w / 3) : Math.Min(w - 4, (2 * w) / 3));
                baseX = Math.Clamp(baseX, 3, w - 4);

                int[] wallX = new int[h];
                int curOffset = 0;
                for (int y = 0; y < h; y++)
                {
                    if (y > 0 && rng.NextInt(3) == 0)
                    {
                        curOffset = Math.Clamp(curOffset + (rng.NextInt(2) == 0 ? -1 : 1), -1, 1);
                    }
                    wallX[y] = Math.Clamp(baseX + curOffset, 2, w - 3);
                }

                // 决定 1 道或 2 道门。
                bool twoGates = dividerCount == 1 && h >= 7
                    && (tier == "easy" ? rng.NextInt(3) != 0 : rng.NextInt(2) == 0);
                var gateRows = new HashSet<int>();
                if (twoGates)
                {
                    int topGate = 1 + rng.NextInt(Math.Max(1, h / 2 - 1));
                    int botGate = Math.Clamp(h - 2 - rng.NextInt(Math.Max(1, h / 2 - 1)), topGate + 3, h - 2);
                    gateRows.Add(topGate);
                    gateRows.Add(botGate);
                }
                else
                {
                    int gateY = 1 + rng.NextInt(Math.Max(1, h - 2));
                    gateRows.Add(gateY);
                    if (tier == "easy" && h >= 7 && rng.NextInt(2) == 0 && gateY + 1 < h - 1)
                    {
                        gateRows.Add(gateY + 1);
                    }
                }

                for (int y = 0; y < h; y++)
                {
                    Cell c = new(wallX[y], y);
                    if (gateRows.Contains(y))
                    {
                        draft.Floor.Add(c);
                        draft.Obstacles.Remove(c);
                        gateCells.Add(c);
                        ProtectGateTriplet(draft, c, verticalDivider: true);
                        continue;
                    }
                    if (draft.Floor.Contains(c))
                    {
                        draft.Obstacles.Add(c);
                        draft.ProtectedObstacles.Add(c);
                        dividerWallCells.Add(c);
                    }
                    // 防斜向穿透：锯齿折弯处补 1 格连接。
                    if (y > 0 && wallX[y] != wallX[y - 1]
                        && !gateRows.Contains(y - 1))
                    {
                        Cell bridge = new(wallX[y - 1], y);
                        if (draft.Floor.Contains(bridge) && !draft.ProtectedWalkable.Contains(bridge))
                        {
                            draft.Obstacles.Add(bridge);
                            draft.ProtectedObstacles.Add(bridge);
                            dividerWallCells.Add(bridge);
                        }
                    }
                }
            }

            // 起终点分居左右两端腔室。
            int leftMax = dividerCount == 1 ? w / 2 - 2 : w / 3 - 1;
            int rightMin = dividerCount == 1 ? w / 2 + 2 : (2 * w) / 3 + 1;
            bool swap = rng.NextInt(2) == 0;
            foreach (Cell c in draft.Floor)
            {
                if (draft.Obstacles.Contains(c)) continue;
                if (c.X <= Math.Max(1, leftMax))
                {
                    (swap ? draft.PreferredGoalZone : draft.PreferredSpawnZone).Add(c);
                }
                else if (c.X >= Math.Min(w - 2, rightMin))
                {
                    (swap ? draft.PreferredSpawnZone : draft.PreferredGoalZone).Add(c);
                }
            }
        }
        else
        {
            int baseY = Math.Clamp(h / 2 + rng.NextInt(3) - 1, 2, h - 3);
            int[] wallY = new int[w];
            int curOffset = 0;
            for (int x = 0; x < w; x++)
            {
                if (x > 0 && rng.NextInt(3) == 0)
                {
                    curOffset = Math.Clamp(curOffset + (rng.NextInt(2) == 0 ? -1 : 1), -1, 1);
                }
                wallY[x] = Math.Clamp(baseY + curOffset, 2, h - 3);
            }

            bool twoGates = w >= 9 && rng.NextInt(2) == 0;
            var gateCols = new HashSet<int>();
            if (twoGates)
            {
                int leftGate = 1 + rng.NextInt(Math.Max(1, w / 2 - 2));
                int rightGate = Math.Clamp(w - 2 - rng.NextInt(Math.Max(1, w / 2 - 2)), leftGate + 3, w - 2);
                gateCols.Add(leftGate);
                gateCols.Add(rightGate);
            }
            else
            {
                int gateX = 2 + rng.NextInt(Math.Max(1, w - 4));
                gateCols.Add(gateX);
            }

            for (int x = 0; x < w; x++)
            {
                Cell c = new(x, wallY[x]);
                if (gateCols.Contains(x))
                {
                    draft.Floor.Add(c);
                    draft.Obstacles.Remove(c);
                    gateCells.Add(c);
                    ProtectGateTriplet(draft, c, verticalDivider: false);
                    continue;
                }
                if (draft.Floor.Contains(c))
                {
                    draft.Obstacles.Add(c);
                    draft.ProtectedObstacles.Add(c);
                    dividerWallCells.Add(c);
                }
                if (x > 0 && wallY[x] != wallY[x - 1] && !gateCols.Contains(x - 1))
                {
                    Cell bridge = new(x, wallY[x - 1]);
                    if (draft.Floor.Contains(bridge) && !draft.ProtectedWalkable.Contains(bridge))
                    {
                        draft.Obstacles.Add(bridge);
                        draft.ProtectedObstacles.Add(bridge);
                        dividerWallCells.Add(bridge);
                    }
                }
            }

            bool swap = rng.NextInt(2) == 0;
            foreach (Cell c in draft.Floor)
            {
                if (draft.Obstacles.Contains(c)) continue;
                if (c.Y <= Math.Max(1, baseY - 2))
                {
                    (swap ? draft.PreferredGoalZone : draft.PreferredSpawnZone).Add(c);
                }
                else if (c.Y >= Math.Min(h - 2, baseY + 2))
                {
                    (swap ? draft.PreferredSpawnZone : draft.PreferredGoalZone).Add(c);
                }
            }
        }

        // 各腔室内撒 2–4 格小柱/墙齿，打破空房间。
        AddChamberNubs(draft, 2 + rng.NextInt(3), rng);

        // 优先花位：门旁隔墙格 & 紧邻门的腔室入口格。
        foreach (Cell g in gateCells)
        {
            foreach (Cell n in GridModel.Neighbors(g))
            {
                if (draft.Floor.Contains(n))
                {
                    draft.PreferredMechCells.Add(n);
                }
            }
            for (int dy = -1; dy <= 1; dy++)
            {
                for (int dx = -1; dx <= 1; dx++)
                {
                    Cell diag = new(g.X + dx, g.Y + dy);
                    if (draft.Floor.Contains(diag) && !diag.Equals(g))
                    {
                        draft.PreferredMechCells.Add(diag);
                    }
                }
            }
        }
        foreach (Cell wCell in dividerWallCells)
        {
            if (MinManhattan(wCell, gateCells) <= 2 && HasWalkableNeighbor(wCell, draft.Floor, draft.Obstacles))
            {
                draft.PreferredMechCells.Add(wCell);
            }
        }

        // 优先食物位：远离门的腔室角落。
        foreach (Cell c in draft.Floor)
        {
            if (!draft.Obstacles.Contains(c) && MinManhattan(c, gateCells) >= 3)
            {
                draft.PreferredFoodCells.Add(c);
            }
        }

        return draft;
    }
}
