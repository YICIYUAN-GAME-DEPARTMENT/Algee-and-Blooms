using System;
using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

// 职责：PocketCorridor 与 ClusterPillar 两类拓扑原型构建。
public static partial class CompactTopologyBuilder
{
    /// <summary>
    /// 袋状曲廊（7x6–11x8）：蛇形主廊 + 2–4 条深度 2–4 的侧袋 + 1 条跨段捷径；
    /// 食物偏好深侧袋，花丛偏好路口/交汇点。
    /// </summary>
    private static LayoutDraft BuildPocketCorridor(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 9 + rng.NextInt(2),   // 9..10
            "normal" => 9 + rng.NextInt(2), // 9..10
            _ => 9 + rng.NextInt(3),        // 9..11
        };
        int h = 7 + rng.NextInt(2); // 7..8

        var draft = new LayoutDraft { Width = w, Height = h };
        // 先建大有机底板，默认全是障碍，再雕刻走廊与侧袋。
        CarveOrganicSilhouette(draft, rng, trimDepth: 1, edgeBites: 0);
        foreach (Cell c in draft.Floor)
        {
            draft.Obstacles.Add(c);
        }

        bool flipX = rng.NextInt(2) == 0;
        bool flipY = rng.NextInt(2) == 0;
        Cell MapPt(int x, int y) => new(
            Math.Clamp(flipX ? w - 1 - x : x, 0, w - 1),
            Math.Clamp(flipY ? h - 1 - y : y, 0, h - 1));

        // 1) 雕刻蛇形主廊（3–4 个折点，形成 S / Z 弯道）。
        int midX1 = Math.Clamp(w / 3 + rng.NextInt(2), 2, w - 4);
        int midX2 = Math.Clamp((2 * w) / 3 + rng.NextInt(2) - 1, midX1 + 2, w - 2);
        var waypoints = new List<Cell>
        {
            MapPt(1, 1 + rng.NextInt(2)),
            MapPt(midX1, 1 + rng.NextInt(2)),
            MapPt(midX1, h - 2 - rng.NextInt(2)),
            MapPt(midX2, h - 2 - rng.NextInt(2)),
            MapPt(midX2, 1 + rng.NextInt(2)),
            MapPt(w - 2, h - 2 - rng.NextInt(2)),
        };

        var spine = new List<Cell>();
        var spineSet = new HashSet<Cell>();
        for (int i = 0; i < waypoints.Count - 1; i++)
        {
            CarveSegment(draft, waypoints[i], waypoints[i + 1], spine, spineSet, rng);
        }

        // 选择性加宽部分主廊段落至 2 格宽（不构成 3x3 空地），提高可走格数与走位空间。
        var spineCopy = new List<Cell>(spine);
        rng.Shuffle(spineCopy);
        int widenBudget = Math.Max(8, w + h - 4);
        foreach (Cell sc in spineCopy)
        {
            if (widenBudget <= 0) break;
            Cell[] dirs = { new(1, 0), new(-1, 0), new(0, 1), new(0, -1) };
            rng.Shuffle(dirs);
            foreach (Cell d in dirs)
            {
                Cell nb = sc + d;
                if (nb.X < 0 || nb.Y < 0 || nb.X >= w || nb.Y >= h) continue;
                if (!draft.Floor.Contains(nb) || !draft.Obstacles.Contains(nb)) continue;
                draft.Obstacles.Remove(nb);
                if (HasOpen3x3Near(nb, w, h, draft.Floor, draft.Obstacles))
                {
                    draft.Obstacles.Add(nb);
                    continue;
                }
                widenBudget--;
                break;
            }
        }

        // 2) 雕刻 2–4 条深度 2–4 的深侧袋（绝不做 1 格短刺）。
        int targetPockets = tier switch
        {
            "easy" => 2 + rng.NextInt(2),   // 2..3
            "normal" => 3 + rng.NextInt(2), // 3..4
            _ => 3 + rng.NextInt(2),        // 3..4
        };
        var usedAnchors = new List<Cell>();
        var pocketCandidates = new List<Cell>(spine);
        rng.Shuffle(pocketCandidates);
        int pocketsCarved = 0;

        foreach (Cell anchor in pocketCandidates)
        {
            if (pocketsCarved >= targetPockets) break;
            if (MinManhattan(anchor, usedAnchors) < 2) continue;

            if (TryCarveDeepPocket(draft, anchor, 2 + rng.NextInt(3), rng, out List<Cell> pocket))
            {
                pocketsCarved++;
                usedAnchors.Add(anchor);
                draft.PreferredMechCells.Add(anchor);
                foreach (Cell n in GridModel.Neighbors(anchor))
                {
                    if (draft.Floor.Contains(n))
                    {
                        draft.PreferredMechCells.Add(n);
                    }
                }
                // 侧袋中深部作为优先食物格（非路口格）。
                for (int pi = 1; pi < pocket.Count; pi++)
                {
                    draft.PreferredFoodCells.Add(pocket[pi]);
                }
            }
        }

        // 3) 雕刻 1 条跨段捷径（连结图距离 >= 6 但曼哈顿距离 2..4 的两格），形成回环。
        TryCarveCrossLink(draft, rng);

        // 4) 若可走格仍不足 40，继续有限度拓宽主廊或加一条深袋（严格禁止 3x3 空地）。
        int safety = 0;
        while (CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells + 2 && safety++ < 80)
        {
            if (!TryExpandCorridorCell(draft, rng))
            {
                break;
            }
        }

        // 5) 裁剪外围远离可走区的死墙角，使轮廓紧致有机（保持包围盒范围）。
        TrimOuterDeadWalls(draft);

        // 起终点偏好主廊两端。
        if (spine.Count >= 6)
        {
            int endBand = Math.Max(3, spine.Count / 5);
            for (int i = 0; i < endBand; i++)
            {
                if (IsWalkable(spine[i], draft.Floor, draft.Obstacles))
                {
                    draft.PreferredSpawnZone.Add(spine[i]);
                }
                int rev = spine.Count - 1 - i;
                if (IsWalkable(spine[rev], draft.Floor, draft.Obstacles))
                {
                    draft.PreferredGoalZone.Add(spine[rev]);
                }
            }
        }

        // 交汇点（度 >= 3 的路口）补充进花丛偏好。
        foreach (Cell c in draft.Floor)
        {
            if (!draft.Obstacles.Contains(c) && WalkableDegree(c, draft.Floor, draft.Obstacles) >= 3)
            {
                draft.PreferredMechCells.Add(c);
            }
        }

        return draft;
    }

    /// <summary>
    /// 柱群（7x6–10x8）：有机轮廓 + 22–34% 聚簇型障碍柱/L墙，无 3×3 纯空地；
    /// 花丛优先中路核心区。
    /// </summary>
    private static LayoutDraft BuildClusterPillar(string tier, DeterministicRng rng)
    {
        int w = tier switch
        {
            "easy" => 9 + rng.NextInt(2),   // 9..10
            "normal" => 9 + rng.NextInt(2), // 9..10
            _ => 9 + rng.NextInt(2),        // 9..10
        };
        int h = tier == "easy"
            ? (w >= 10 ? 7 : 7 + rng.NextInt(2))
            : 7 + rng.NextInt(2); // 7..8

        var draft = new LayoutDraft { Width = w, Height = h };
        CarveOrganicSilhouette(draft, rng, trimDepth: 1 + rng.NextInt(2), edgeBites: 1 + rng.NextInt(2));

        double ratio = 0.22 + rng.NextDouble() * 0.12; // 22%..34%
        int targetObs = Math.Max(8, (int)Math.Round(draft.Floor.Count * ratio));
        int maxObsAllowed = Math.Max(targetObs, draft.Floor.Count - MinWalkableCells - 2);
        targetObs = Math.Min(targetObs, maxObsAllowed);

        var placedClusters = new List<Cell>();
        for (int tries = 0; tries < 90 && draft.Obstacles.Count < targetObs; tries++)
        {
            Cell[] tpl = PillarTemplates[rng.NextInt(PillarTemplates.Length)];
            int ax = 1 + rng.NextInt(Math.Max(1, w - 2));
            int ay = 1 + rng.NextInt(Math.Max(1, h - 2));

            var cells = new List<Cell>(tpl.Length);
            bool valid = true;
            foreach (Cell offset in tpl)
            {
                Cell c = new(ax + offset.X, ay + offset.Y);
                if (c.X < 0 || c.Y < 0 || c.X >= w || c.Y >= h
                    || !draft.Floor.Contains(c) || draft.Obstacles.Contains(c))
                {
                    valid = false;
                    break;
                }
                cells.Add(c);
            }
            if (!valid || draft.Obstacles.Count + cells.Count > maxObsAllowed)
            {
                continue;
            }

            // 柱簇间尽量留出 1 格通道，避免粘成一堵实心大墙。
            if (placedClusters.Count > 0 && tries < 60)
            {
                bool touchesExisting = false;
                foreach (Cell c in cells)
                {
                    foreach (Cell n in GridModel.Neighbors(c))
                    {
                        if (draft.Obstacles.Contains(n))
                        {
                            touchesExisting = true;
                            break;
                        }
                    }
                    if (touchesExisting) break;
                }
                if (touchesExisting) continue;
            }

            foreach (Cell c in cells)
            {
                draft.Obstacles.Add(c);
            }
            if (!IsWalkableConnected(w, h, draft.Floor, draft.Obstacles)
                || CountWalkable(draft.Floor, draft.Obstacles) < MinWalkableCells)
            {
                foreach (Cell c in cells)
                {
                    draft.Obstacles.Remove(c);
                }
                continue;
            }
            placedClusters.AddRange(cells);
        }

        // 中路核心区作为优先花位。
        int cxMin = Math.Max(1, w / 3);
        int cxMax = Math.Min(w - 2, (2 * w) / 3);
        int cyMin = Math.Max(1, h / 3);
        int cyMax = Math.Min(h - 2, (2 * h) / 3);
        foreach (Cell c in draft.Floor)
        {
            if (c.X >= cxMin && c.X <= cxMax && c.Y >= cyMin && c.Y <= cyMax
                && HasWalkableNeighbor(c, draft.Floor, draft.Obstacles))
            {
                draft.PreferredMechCells.Add(c);
            }
        }

        // 四角区域作为优先起终点对角。
        bool diagA = rng.NextInt(2) == 0;
        foreach (Cell c in draft.Floor)
        {
            if (draft.Obstacles.Contains(c)) continue;
            if (diagA)
            {
                if (c.X <= 2 && c.Y <= 2) draft.PreferredSpawnZone.Add(c);
                if (c.X >= w - 3 && c.Y >= h - 3) draft.PreferredGoalZone.Add(c);
            }
            else
            {
                if (c.X <= 2 && c.Y >= h - 3) draft.PreferredSpawnZone.Add(c);
                if (c.X >= w - 3 && c.Y <= 2) draft.PreferredGoalZone.Add(c);
            }
        }

        return draft;
    }
}
