using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：离线审计入口、行为指标与贪心人类代理 rollout / 目标选择。
public static partial class FlowerEvolutionGenerator
{
    /// <summary>
    /// 离线审计入口：使用与演化器完全一致的重放、4 类贪心人类代理与反事实评估，
    /// 直接审计任意外部 LevelSpec（用于人工试玩 JSONL 校准与回归验证）。
    /// </summary>
    public static FlowerEvolutionMetrics AuditSpec(
        LevelSpec spec, string route = null, string tier = "hard")
    {
        var metrics = new FlowerEvolutionMetrics();
        if (spec == null || spec.Floor.Count == 0)
        {
            return metrics;
        }

        TierProfile profile = ProfileFor(tier);
        var state = new RuleState();
        var solver = new ExactBfsSolver { RequiredFoodIndex = -1 };
        metrics.Topology = InferTopologyTag(spec);

        string activeRoute = route;
        if (string.IsNullOrEmpty(activeRoute))
        {
            state.EnableShield = true;
            state.SuppressDeadlockChecks = false;
            state.SuppressPathCheck = false;
            state.Setup(spec);
            state.Start();
            SearchReport solved = solver.SolveAStarReport(state, 800_000, new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = -1,
                IgnoreTrace = true,
            });
            if (solved.Status != "SOLVABLE" || string.IsNullOrEmpty(solved.Route))
            {
                return metrics;
            }
            activeRoute = solved.Route;
        }

        RouteTrace trace = AnalyzeReplay(spec, activeRoute, state, metrics);
        if (trace == null)
        {
            return metrics;
        }

        metrics.Steps = activeRoute.Length;
        metrics.StaticDist = ComputeStaticDist(spec);
        metrics.WalkableCells = CountWalkable(spec);
        PopulateBehaviorMetrics(spec, trace, metrics.Steps, state, metrics);

        var auditOpts = new FlowerEvolutionOptions
        {
            CounterfactualBudget = 80_000,
        };
        RunCounterfactuals(
            spec, activeRoute, metrics.Steps, profile, auditOpts, state, solver,
            metrics, trace, cancelled: null);
        var auditLoadout = new MechanicLoadout(
            useB: spec.WiltingCells.Count > 0,
            useA1: spec.TriggeredBlooms.Count > 0,
            useC: spec.Doors.Count > 0 || spec.Keys.Count > 0);
        ComputeCouplingDensityAndFatigue(spec, trace, metrics, profile);
        metrics.Fitness = ComputeFitness(spec, metrics, trace.FoodsEaten, profile, auditLoadout);
        metrics.CoreHash = ComputeCoreHash(spec);
        return metrics;
    }

    // ── 4 类超快贪心人类代理 + 食物顺序反转 + 花丛紧迫度 ───────────────

    private static void PopulateBehaviorMetrics(
        LevelSpec spec, RouteTrace trace, int fullSteps, RuleState state, FlowerEvolutionMetrics metrics)
    {
        metrics.InitialBodyBudget = spec.InitialMaxLen + spec.FoodLenGain;

        // 1. 花丛初始阶段紧迫度
        if (spec.MechInitialLevels.Count == 0)
        {
            metrics.MinInitialMechLevel = 0;
            metrics.UrgentMechs = 0;
        }
        else
        {
            int minLv = int.MaxValue;
            int urgent = 0;
            for (int i = 0; i < spec.MechInitialLevels.Count; i++)
            {
                int lv = spec.MechInitialLevels[i];
                if (lv < minLv)
                {
                    minLv = lv;
                }
                if (lv >= -2)
                {
                    urgent++;
                }
            }
            metrics.MinInitialMechLevel = minLv == int.MaxValue ? 0 : minLv;
            metrics.UrgentMechs = urgent;
        }

        // 2. 非最近食物先吃判定（第 0 步存在距 Spawn 严格更近的其他未吃食物）
        metrics.FirstFoodNonNearest = ComputeFirstFoodNonNearest(spec, trace, state);

        // 3. 4 类直觉贪心人类代理（复用 RuleState，零 RefCounted 分配；同时收集失败代理吃过的有效诱饵花瓣）
        metrics.GreedyPassedCount = EvaluateGreedyProxies(
            spec, fullSteps, state, out bool greedyEvaluated, out string greedyRoute, out HashSet<Cell> trappedFoods);
        metrics.GreedyEvaluated = greedyEvaluated;
        metrics.GreedyCounterexampleRoute = greedyRoute;
        int effectiveTraps = 0;
        if (trappedFoods != null && trappedFoods.Count > 0 && trace.UneatenFoods != null)
        {
            for (int i = 0; i < trace.UneatenFoods.Count; i++)
            {
                if (trappedFoods.Contains(trace.UneatenFoods[i]))
                {
                    effectiveTraps++;
                }
            }
        }
        metrics.EffectiveTrapFoods = effectiveTraps;

        // 4. 2 类只读低转弯/不截断诊断探针（不计入 GreedyPassedCount，不影响绝对分公式）
        if (greedyEvaluated)
        {
            metrics.LowTurnProbePassed = EvaluateLowTurnProbes(
                spec, fullSteps, state, out string lowTurnRoute);
            metrics.LowTurnCounterexampleRoute = lowTurnRoute;
        }
        else
        {
            metrics.LowTurnProbePassed = 0;
            metrics.LowTurnCounterexampleRoute = "";
        }
    }

    private static bool ComputeFirstFoodNonNearest(
        LevelSpec spec, RouteTrace trace, RuleState state)
    {
        if (!trace.HasFirstFood || spec.Foods.Count < 2)
        {
            return false;
        }
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();
        Dictionary<Cell, int> dist0 = state.Grid.BfsDistMap(spec.Spawn, state.MechCells);
        if (!dist0.TryGetValue(trace.FirstFoodCell, out int firstDist))
        {
            return false;
        }
        for (int i = 0; i < spec.Foods.Count; i++)
        {
            Cell f = spec.Foods[i];
            if (f.Equals(trace.FirstFoodCell))
            {
                continue;
            }
            if (dist0.TryGetValue(f, out int otherDist) && otherDist < firstDist)
            {
                return true;
            }
        }
        return false;
    }

    private enum GreedyPolicy
    {
        GoalFirst = 0,
        NearestFood = 1,
        SpawnNearestFood = 2,
        AvoidFlowers = 3,
        LowTurnNoCut = 4,
        LowTurnOuter = 5,
    }

    private static int EvaluateGreedyProxies(
        LevelSpec spec, int fullSteps, RuleState state, out bool evaluated,
        out string firstWinRoute, out HashSet<Cell> failedEatenFoods)
    {
        firstWinRoute = "";
        failedEatenFoods = null;
        int w = spec.Width;
        int h = spec.Height;
        if (w <= 0 || h <= 0 || w * h > 4096)
        {
            evaluated = false;
            return 0;
        }

        evaluated = true;
        int maxSteps = Math.Max(fullSteps + 12, 20);
        int passed = 0;
        for (int p = 0; p < 4; p++)
        {
            if (RunGreedyRollout(spec, state, (GreedyPolicy)p, maxSteps, out string route, out HashSet<Cell> eaten))
            {
                if (firstWinRoute.Length == 0) firstWinRoute = route;
                passed++;
            }
            else if (eaten != null && eaten.Count > 0)
            {
                failedEatenFoods ??= new HashSet<Cell>();
                foreach (Cell f in eaten)
                {
                    failedEatenFoods.Add(f);
                }
            }
        }
        return passed;
    }

    private static int EvaluateLowTurnProbes(
        LevelSpec spec, int fullSteps, RuleState state, out string firstWinRoute)
    {
        firstWinRoute = "";
        int maxSteps = Math.Max(fullSteps + 24, 32);
        int passed = 0;
        if (RunGreedyRollout(spec, state, GreedyPolicy.LowTurnNoCut, maxSteps, out string r1, out _))
        {
            if (firstWinRoute.Length == 0) firstWinRoute = r1;
            passed++;
        }
        if (RunGreedyRollout(spec, state, GreedyPolicy.LowTurnOuter, maxSteps, out string r2, out _))
        {
            if (firstWinRoute.Length == 0) firstWinRoute = r2;
            passed++;
        }
        return passed;
    }

    private static bool RunGreedyRollout(
        LevelSpec spec, RuleState state, GreedyPolicy policy, int maxSteps,
        out string winRoute, out HashSet<Cell> eatenFoods)
    {
        winRoute = "";
        eatenFoods = null;
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        int ox = spec.Origin.X;
        int oy = spec.Origin.Y;
        int w = spec.Width;
        int h = spec.Height;
        int area = w * h;

        var blockedArr = new bool[area];
        var trailIdxArr = new int[area];
        var distSpawn = new int[area];
        var distHead = new int[area];
        var bfsQueue = new int[area];
        var seenStates = new HashSet<string>(StringComparer.Ordinal);
        var keySb = new StringBuilder(128);
        var routeSb = new StringBuilder(Math.Min(maxSteps, 128));
        var sortBuf = new List<int>(32);

        for (int step = 0; step < maxSteps; step++)
        {
            if (state.Head.Equals(spec.Goal))
            {
                winRoute = routeSb.ToString();
                return true;
            }
            if (state.GetFinished())
            {
                return false;
            }

            int headIdx = (state.Head.Y - oy) * w + (state.Head.X - ox);
            if (!seenStates.Add(BuildGreedyStateKey(state, ox, oy, w, keySb, sortBuf)))
            {
                return false;
            }

            // 标记当前不可走格（非地板 / 静态障碍 / 已生效机关格 / 当前锁定门）
            Array.Fill(blockedArr, true);
            foreach (Cell fc in spec.Floor)
            {
                int ix = fc.X - ox;
                int iy = fc.Y - oy;
                if ((uint)ix < (uint)w && (uint)iy < (uint)h)
                {
                    blockedArr[iy * w + ix] = false;
                }
            }
            foreach (Cell oc in spec.Obstacles)
            {
                int ix = oc.X - ox;
                int iy = oc.Y - oy;
                if ((uint)ix < (uint)w && (uint)iy < (uint)h)
                {
                    blockedArr[iy * w + ix] = true;
                }
            }
            foreach (Cell mc in state.MechCells)
            {
                int ix = mc.X - ox;
                int iy = mc.Y - oy;
                if ((uint)ix < (uint)w && (uint)iy < (uint)h)
                {
                    blockedArr[iy * w + ix] = true;
                }
            }
            foreach (Cell dc in state.LockedDoorCells)
            {
                int ix = dc.X - ox;
                int iy = dc.Y - oy;
                if ((uint)ix < (uint)w && (uint)iy < (uint)h)
                {
                    blockedArr[iy * w + ix] = true;
                }
            }

            // 从 Spawn 与 Head 跑平面数组 BFS（忽略自身身体）以选择直觉目标
            int spawnIdx = (spec.Spawn.Y - oy) * w + (spec.Spawn.X - ox);
            int goalIdx = (spec.Goal.Y - oy) * w + (spec.Goal.X - ox);
            if ((uint)spawnIdx >= (uint)area || (uint)goalIdx >= (uint)area)
            {
                return false;
            }

            FlatBfs(spawnIdx, w, h, blockedArr, distSpawn, bfsQueue);
            FlatBfs(headIdx, w, h, blockedArr, distHead, bfsQueue);

            int reach = state.GetMaxLen() - 1;
            bool goalReachable = distSpawn[goalIdx] >= 0 && distSpawn[goalIdx] <= reach;

            Cell target = Cell.Zero;
            bool hasTarget = SelectGreedyTarget(
                spec, state, policy, ox, oy, w, reach, goalReachable,
                distSpawn, distHead, out target);
            if (!hasTarget)
            {
                return false;
            }

            Cell dir = ChooseGreedyDirection(
                spec, state, policy, target, ox, oy, w, h,
                blockedArr, trailIdxArr, bfsQueue);
            if (dir.Equals(Cell.Zero))
            {
                return false;
            }

            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                return false;
            }
            if (outcome.AteFood)
            {
                eatenFoods ??= new HashSet<Cell>();
                eatenFoods.Add(outcome.FoodCell);
            }
            routeSb.Append(CharForDir(dir));
            if (outcome.Won)
            {
                winRoute = routeSb.ToString();
                return true;
            }
            if (outcome.DeadlockMsg.Length > 0)
            {
                return false;
            }
        }
        if (state.Head.Equals(spec.Goal))
        {
            winRoute = routeSb.ToString();
            return true;
        }
        return false;
    }

    private static char CharForDir(Cell dir)
    {
        if (dir.X < 0) return 'A';
        if (dir.X > 0) return 'D';
        if (dir.Y < 0) return 'W';
        return 'S';
    }

    private static string BuildGreedyStateKey(
        RuleState state, int ox, int oy, int w, StringBuilder sb, List<int> sortBuf)
    {
        sb.Clear();
        sb.Append(state.GrowthCount)
            .Append(':')
            .Append(state.GetSteps() % Math.Max(1, state.GrowthInterval))
            .Append(':')
            .Append(state.GetMaxLen())
            .Append(':')
            .Append(state.GetTriggeredMask())
            .Append("|T:");

        IReadOnlyList<Cell> trail = state.Trail;
        for (int i = 0; i < trail.Count; i++)
        {
            if (i > 0) sb.Append(',');
            sb.Append((trail[i].Y - oy) * w + (trail[i].X - ox));
        }

        AppendSortedCellIndices(sb, "|F:", state.RemainingFoods, ox, oy, w, sortBuf);
        AppendSortedCellIndices(sb, "|S:", state.ShieldedCells, ox, oy, w, sortBuf);
        AppendSortedCellIndices(sb, "|W:", state.WiltedCells, ox, oy, w, sortBuf);
        AppendSortedCellIndices(sb, "|D:", state.LockedDoorCells, ox, oy, w, sortBuf);
        if (state.RemainingKeys.Count > 0)
        {
            AppendSortedCellIndices(sb, "|K:", state.RemainingKeys.Keys, ox, oy, w, sortBuf);
        }
        if (state.TriggeredIndices.Count > 31)
        {
            sortBuf.Clear();
            foreach (int ti in state.TriggeredIndices) sortBuf.Add(ti);
            sortBuf.Sort();
            sb.Append("|A:");
            for (int i = 0; i < sortBuf.Count; i++)
            {
                if (i > 0) sb.Append(',');
                sb.Append(sortBuf[i]);
            }
        }
        return sb.ToString();
    }

    private static void AppendSortedCellIndices(
        StringBuilder sb, string prefix, IEnumerable<Cell> cells,
        int ox, int oy, int w, List<int> sortBuf)
    {
        if (cells == null)
        {
            return;
        }
        sortBuf.Clear();
        foreach (Cell c in cells)
        {
            sortBuf.Add((c.Y - oy) * w + (c.X - ox));
        }
        if (sortBuf.Count == 0)
        {
            return;
        }
        sortBuf.Sort();
        sb.Append(prefix);
        for (int i = 0; i < sortBuf.Count; i++)
        {
            if (i > 0) sb.Append(',');
            sb.Append(sortBuf[i]);
        }
    }

    private static bool SelectGreedyTarget(
        LevelSpec spec,
        RuleState state,
        GreedyPolicy policy,
        int ox,
        int oy,
        int w,
        int reach,
        bool goalReachable,
        int[] distSpawn,
        int[] distHead,
        out Cell target)
    {
        target = Cell.Zero;
        int goalIdx = (spec.Goal.Y - oy) * w + (spec.Goal.X - ox);
        int goalFromHead = distHead[goalIdx];
        int goalFromSpawn = distSpawn[goalIdx];

        Cell bestHeadFood = Cell.Zero;
        int bestHeadFoodDist = int.MaxValue;
        int bestHeadFoodSpawn = int.MaxValue;

        Cell bestSpawnFood = Cell.Zero;
        int bestSpawnFoodDist = int.MaxValue;
        int bestSpawnFoodHead = int.MaxValue;

        foreach (Cell f in state.RemainingFoods)
        {
            int fx = f.X - ox;
            int fy = f.Y - oy;
            if ((uint)fx >= (uint)w || fy < 0)
            {
                continue;
            }
            int fi = fy * w + fx;
            if ((uint)fi >= (uint)distSpawn.Length)
            {
                continue;
            }
            int ds = distSpawn[fi];
            if (ds < 0 || ds > reach)
            {
                continue;
            }
            int dh = distHead[fi];
            if (dh < 0)
            {
                continue;
            }
            if (dh < bestHeadFoodDist
                || (dh == bestHeadFoodDist && ds < bestHeadFoodSpawn))
            {
                bestHeadFoodDist = dh;
                bestHeadFoodSpawn = ds;
                bestHeadFood = f;
            }
            if (ds < bestSpawnFoodDist
                || (ds == bestSpawnFoodDist && dh < bestSpawnFoodHead))
            {
                bestSpawnFoodDist = ds;
                bestSpawnFoodHead = dh;
                bestSpawnFood = f;
            }
        }

        // 机关 C 钥匙感知：存在锁门且终点尚不可达时，让贪心代理先去拿可达钥匙（防假 100% Anti-Greedy）
        Cell bestHeadKey = Cell.Zero;
        int bestHeadKeyDist = int.MaxValue;
        int bestHeadKeySpawn = int.MaxValue;

        Cell bestSpawnKey = Cell.Zero;
        int bestSpawnKeyDist = int.MaxValue;
        int bestSpawnKeyHead = int.MaxValue;

        if (state.LockedDoorCells.Count > 0 && !goalReachable && state.RemainingKeys.Count > 0)
        {
            foreach (Cell k in state.RemainingKeys.Keys)
            {
                int kx = k.X - ox;
                int ky = k.Y - oy;
                if ((uint)kx >= (uint)w || ky < 0)
                {
                    continue;
                }
                int ki = ky * w + kx;
                if ((uint)ki >= (uint)distSpawn.Length)
                {
                    continue;
                }
                int ds = distSpawn[ki];
                if (ds < 0 || ds > reach)
                {
                    continue;
                }
                int dh = distHead[ki];
                if (dh < 0)
                {
                    continue;
                }
                if (dh < bestHeadKeyDist
                    || (dh == bestHeadKeyDist && ds < bestHeadKeySpawn))
                {
                    bestHeadKeyDist = dh;
                    bestHeadKeySpawn = ds;
                    bestHeadKey = k;
                }
                if (ds < bestSpawnKeyDist
                    || (ds == bestSpawnKeyDist && dh < bestSpawnKeyHead))
                {
                    bestSpawnKeyDist = ds;
                    bestSpawnKeyHead = dh;
                    bestSpawnKey = k;
                }
            }
        }

        if (policy is GreedyPolicy.GoalFirst or GreedyPolicy.AvoidFlowers
            or GreedyPolicy.LowTurnNoCut or GreedyPolicy.LowTurnOuter)
        {
            if (goalReachable)
            {
                target = spec.Goal;
                return true;
            }
            if (bestHeadKeyDist < int.MaxValue)
            {
                target = bestHeadKey;
                return true;
            }
            if (bestHeadFoodDist < int.MaxValue)
            {
                target = bestHeadFood;
                return true;
            }
            return false;
        }

        if (policy == GreedyPolicy.NearestFood)
        {
            if (goalReachable && (bestHeadFoodDist == int.MaxValue || goalFromHead <= bestHeadFoodDist))
            {
                target = spec.Goal;
                return true;
            }
            if (bestHeadKeyDist < int.MaxValue
                && (bestHeadFoodDist == int.MaxValue || bestHeadKeyDist < bestHeadFoodDist))
            {
                target = bestHeadKey;
                return true;
            }
            if (bestHeadFoodDist < int.MaxValue)
            {
                target = bestHeadFood;
                return true;
            }
            if (goalReachable)
            {
                target = spec.Goal;
                return true;
            }
            return false;
        }

        // GreedySpawnNearestFood：先吃离 Spawn 最近的可达花瓣，再走向终点（锁门挡路时也考虑可达钥匙）
        if (bestSpawnFoodDist < int.MaxValue
            && (!goalReachable || bestSpawnFoodDist < goalFromSpawn))
        {
            if (bestSpawnKeyDist < int.MaxValue && bestSpawnKeyDist < bestSpawnFoodDist)
            {
                target = bestSpawnKey;
                return true;
            }
            target = bestSpawnFood;
            return true;
        }
        if (bestSpawnKeyDist < int.MaxValue)
        {
            target = bestSpawnKey;
            return true;
        }
        if (goalReachable)
        {
            target = spec.Goal;
            return true;
        }
        if (bestSpawnFoodDist < int.MaxValue)
        {
            target = bestSpawnFood;
            return true;
        }
        return false;
    }
}
