using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：贪心方向选择与扁平网格 BFS 辅助。
public static partial class FlowerEvolutionGenerator
{
    private static Cell ChooseGreedyDirection(
        LevelSpec spec,
        RuleState state,
        GreedyPolicy policy,
        Cell target,
        int ox,
        int oy,
        int w,
        int h,
        bool[] blockedArr,
        int[] trailIdxArr,
        int[] bfsQueue)
    {
        IReadOnlyList<Cell> trail = state.Trail;
        int k = trail.Count;
        int maxLen = state.GetMaxLen();
        int area = w * h;
        int targetIdx = (target.Y - oy) * w + (target.X - ox);
        if ((uint)targetIdx >= (uint)area || blockedArr[targetIdx])
        {
            return Cell.Zero;
        }

        Array.Fill(trailIdxArr, -1);
        for (int i = 0; i < k; i++)
        {
            int ti = (trail[i].Y - oy) * w + (trail[i].X - ox);
            if ((uint)ti < (uint)area)
            {
                trailIdxArr[ti] = i;
            }
        }

        // 反向搜索从 Target 出发，遇到任意 trail[b] 停止扩张，一步算出所有分支点的直达代价
        var revCost = new int[area];
        var revSteps = new int[area];
        Array.Fill(revCost, int.MaxValue);
        Array.Fill(revSteps, -1);

        var branchCost = new int[k];
        var branchSteps = new int[k];
        var branchNextIdx = new int[k];
        Array.Fill(branchCost, int.MaxValue);
        Array.Fill(branchSteps, -1);
        Array.Fill(branchNextIdx, -1);

        bool avoidFlowers = policy == GreedyPolicy.AvoidFlowers;
        bool lowTurnNoCut = policy == GreedyPolicy.LowTurnNoCut;
        bool lowTurnOuter = policy == GreedyPolicy.LowTurnOuter;
        int nextG = state.GrowthCount + 1;
        Cell head = trail[k - 1];
        Cell prevDir = k >= 2 ? head - trail[k - 2] : Cell.Zero;

        revCost[targetIdx] = 0;
        revSteps[targetIdx] = 0;
        if (avoidFlowers || lowTurnOuter)
        {
            var pq = new PriorityQueue<int, int>();
            pq.Enqueue(targetIdx, 0);
            while (pq.Count > 0)
            {
                pq.TryDequeue(out int cur, out int poppedCost);
                if (poppedCost != revCost[cur])
                {
                    continue;
                }
                int curCost = revCost[cur];
                int curSteps = revSteps[cur];
                int cx = cur % w;
                int cy = cur / w;
                for (int d = 0; d < 4; d++)
                {
                    int nx = cx + Dirs4[d].X;
                    int ny = cy + Dirs4[d].Y;
                    if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                    {
                        continue;
                    }
                    int ni = ny * w + nx;
                    if (blockedArr[ni])
                    {
                        continue;
                    }
                    int edgeW = 1;
                    Cell nc = new(nx + ox, ny + oy);
                    if (avoidFlowers
                        && !nc.Equals(spec.Spawn) && !nc.Equals(spec.Goal)
                        && state.CoverSteps.TryGetValue(nc, out int cs) && cs <= nextG)
                    {
                        edgeW = 4;
                    }
                    else if (lowTurnOuter && !prevDir.Equals(Cell.Zero) && trailIdxArr[ni] != k - 1)
                    {
                        // 对靠近内侧格加小代价，偏向延续外围平滑长走廊
                        if (nx == 0 || nx == w - 1 || ny == 0 || ny == h - 1)
                        {
                            edgeW = 1;
                        }
                        else
                        {
                            edgeW = 2;
                        }
                    }
                    int nCost = curCost + edgeW;
                    int nSteps = curSteps + 1;
                    int tb = trailIdxArr[ni];
                    if (tb >= 0)
                    {
                        if (lowTurnOuter && tb == k - 1 && !prevDir.Equals(Cell.Zero))
                        {
                            Cell firstStep = new(cx + ox - head.X, cy + oy - head.Y);
                            if (!firstStep.Equals(prevDir))
                            {
                                nCost += 2;
                            }
                        }
                        if (nCost < branchCost[tb])
                        {
                            branchCost[tb] = nCost;
                            branchSteps[tb] = nSteps;
                            branchNextIdx[tb] = cur;
                        }
                        continue;
                    }
                    if (nCost < revCost[ni])
                    {
                        revCost[ni] = nCost;
                        revSteps[ni] = nSteps;
                        pq.Enqueue(ni, nCost);
                    }
                }
            }
        }
        else
        {
            int qHead = 0;
            int qTail = 0;
            bfsQueue[qTail++] = targetIdx;
            while (qHead < qTail)
            {
                int cur = bfsQueue[qHead++];
                int curSteps = revSteps[cur];
                int cx = cur % w;
                int cy = cur / w;
                for (int d = 0; d < 4; d++)
                {
                    int nx = cx + Dirs4[d].X;
                    int ny = cy + Dirs4[d].Y;
                    if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                    {
                        continue;
                    }
                    int ni = ny * w + nx;
                    if (blockedArr[ni])
                    {
                        continue;
                    }
                    int nSteps = curSteps + 1;
                    int tb = trailIdxArr[ni];
                    if (tb >= 0)
                    {
                        if (nSteps < branchCost[tb])
                        {
                            branchCost[tb] = nSteps;
                            branchSteps[tb] = nSteps;
                            branchNextIdx[tb] = cur;
                        }
                        continue;
                    }
                    if (revSteps[ni] < 0)
                    {
                        revSteps[ni] = nSteps;
                        revCost[ni] = nSteps;
                        bfsQueue[qTail++] = ni;
                    }
                }
            }
        }

        // LowTurnNoCut：只允许从头部前进且优先延续当前朝向（最小转弯，禁止截断）
        if (lowTurnNoCut)
        {
            int bestNoCutCost = int.MaxValue;
            Cell bestNoCutDir = Cell.Zero;
            for (int d = 0; d < 4; d++)
            {
                Cell dir = Dirs4[d];
                Cell nc = head + dir;
                int nx = nc.X - ox;
                int ny = nc.Y - oy;
                if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                {
                    continue;
                }
                int ni = ny * w + nx;
                if (blockedArr[ni] || trailIdxArr[ni] >= 0 || revSteps[ni] < 0)
                {
                    continue;
                }
                if (k + 1 + revSteps[ni] > maxLen)
                {
                    continue;
                }
                int turnPenalty = (!prevDir.Equals(Cell.Zero) && !dir.Equals(prevDir)) ? 3 : 0;
                int total = revSteps[ni] + turnPenalty;
                if (total < bestNoCutCost)
                {
                    bestNoCutCost = total;
                    bestNoCutDir = dir;
                }
            }
            return bestNoCutDir;
        }

        // 在所有满足身长上限 (b + 1) + branchSteps[b] <= maxLen 的分支点里选总代价最小者
        int bestTotal = int.MaxValue;
        Cell bestDir = Cell.Zero;

        for (int b = k - 1; b >= 0; b--)
        {
            if (branchSteps[b] < 0 || (b + 1) + branchSteps[b] > maxLen)
            {
                continue;
            }
            if (b == k - 1)
            {
                int ni = branchNextIdx[b];
                Cell nextCell = new(ni % w + ox, ni / w + oy);
                if (branchCost[b] < bestTotal)
                {
                    bestTotal = branchCost[b];
                    bestDir = nextCell - head;
                }
            }
            else
            {
                // 找与 Head 相邻、且下标 >= b 的最小身体格（支持紧邻环切，否则沿身体退 1 格）
                int cutIdx = k - 2;
                for (int j = b; j <= k - 2; j++)
                {
                    if (Math.Abs(trail[j].X - head.X) + Math.Abs(trail[j].Y - head.Y) == 1)
                    {
                        cutIdx = j;
                        break;
                    }
                }
                int retractSteps = 1 + (cutIdx - b);
                int cutPenalty = lowTurnOuter ? 6 : 0;
                int total = retractSteps + branchCost[b] + cutPenalty;
                if (total < bestTotal)
                {
                    bestTotal = total;
                    bestDir = trail[cutIdx] - head;
                }
            }
        }

        if (!bestDir.Equals(Cell.Zero) || lowTurnNoCut)
        {
            return bestDir;
        }

        // 回退：若自身后段身体正好挡住去路，依次尝试退回到更早分支点 b（释放后段身体即可通过）
        for (int b = k - 2; b >= 0; b--)
        {
            int cutIdx = k - 2;
            for (int j = b; j <= k - 2; j++)
            {
                if (Math.Abs(trail[j].X - head.X) + Math.Abs(trail[j].Y - head.Y) == 1)
                {
                    cutIdx = j;
                    break;
                }
            }
            // 快速检查从 trail[b] 忽略 trail[b+1..] 是否可达 target 且不超身长
            int bIdx = (trail[b].Y - oy) * w + (trail[b].X - ox);
            int d = FlatBfsAvoidPrefix(bIdx, targetIdx, w, h, blockedArr, trailIdxArr, b, bfsQueue);
            if (d >= 0 && (b + 1) + d <= maxLen)
            {
                return trail[cutIdx] - head;
            }
        }

        return Cell.Zero;
    }

    private static void FlatBfs(
        int startIdx, int w, int h, bool[] blocked, int[] dist, int[] queue)
    {
        Array.Fill(dist, -1);
        if ((uint)startIdx >= (uint)(w * h))
        {
            return;
        }
        dist[startIdx] = 0;
        int qHead = 0;
        int qTail = 0;
        queue[qTail++] = startIdx;
        while (qHead < qTail)
        {
            int cur = queue[qHead++];
            int nd = dist[cur] + 1;
            int cx = cur % w;
            int cy = cur / w;
            for (int d = 0; d < 4; d++)
            {
                int nx = cx + Dirs4[d].X;
                int ny = cy + Dirs4[d].Y;
                if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                {
                    continue;
                }
                int ni = ny * w + nx;
                if (dist[ni] < 0 && !blocked[ni])
                {
                    dist[ni] = nd;
                    queue[qTail++] = ni;
                }
            }
        }
    }

    private static int FlatBfsAvoidPrefix(
        int startIdx, int targetIdx, int w, int h,
        bool[] blocked, int[] trailIdxArr, int prefixExclusive, int[] queue)
    {
        if (startIdx == targetIdx)
        {
            return 0;
        }
        var dist = new int[w * h];
        Array.Fill(dist, -1);
        dist[startIdx] = 0;
        int qHead = 0;
        int qTail = 0;
        queue[qTail++] = startIdx;
        while (qHead < qTail)
        {
            int cur = queue[qHead++];
            int nd = dist[cur] + 1;
            int cx = cur % w;
            int cy = cur / w;
            for (int d = 0; d < 4; d++)
            {
                int nx = cx + Dirs4[d].X;
                int ny = cy + Dirs4[d].Y;
                if ((uint)nx >= (uint)w || (uint)ny >= (uint)h)
                {
                    continue;
                }
                int ni = ny * w + nx;
                if (ni == targetIdx)
                {
                    return nd;
                }
                if (dist[ni] >= 0 || blocked[ni])
                {
                    continue;
                }
                if (trailIdxArr[ni] >= 0 && trailIdxArr[ni] < prefixExclusive)
                {
                    continue;
                }
                dist[ni] = nd;
                queue[qTail++] = ni;
            }
        }
        return -1;
    }
}
