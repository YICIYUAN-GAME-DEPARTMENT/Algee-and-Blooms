using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：初始骨架可解兜底、候选层次化评估、真实重放指标与反事实求解。
public static partial class FlowerEvolutionGenerator
{
    // ── 初始骨架可解保障 ───────────────────────────────────────────────

    private static EvalCandidate EnsureSolvableStart(
        LevelSpec startSpec,
        string topologyTag,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        LevelSpec working = CloneSpec(startSpec);
        for (int relax = 0; relax < 6; relax++)
        {
            if (cancelled != null && cancelled())
            {
                return null;
            }
            SanitizeSpec(working, profile);
            EvalCandidate eval = EvaluateCandidate(
                working, topologyTag, profile, options, state, solver,
                runCounterfactuals: relax == 0, cancelled, ref evalCounter);
            if (eval.Solvable)
            {
                return eval;
            }

            if (relax == 0)
            {
                // 先放宽花丛初始阶段到下限 -3，不急于放大初始身长
                for (int i = 0; i < working.MechInitialLevels.Count; i++)
                {
                    working.MechInitialLevels[i] = Math.Max(
                        MinMechInitialLevel, working.MechInitialLevels[i] - 1);
                }
                working.InitialMaxLen = Math.Min(profile.MaxInitialLen, working.InitialMaxLen + 1);
            }
            else if (relax == 1)
            {
                for (int i = 0; i < working.MechInitialLevels.Count; i++)
                {
                    working.MechInitialLevels[i] = MinMechInitialLevel;
                }
                working.FoodLenGain = Math.Min(5, working.FoodLenGain + 1);
                working.InitialMaxLen = Math.Min(profile.MaxInitialLen, working.InitialMaxLen + 1);
            }
            else if (relax == 2 && working.MechCenters.Count > 1)
            {
                int last = working.MechCenters.Count - 1;
                working.MechCenters.RemoveAt(last);
                working.MechInitialLevels.RemoveAt(last);
            }
            else if (relax == 3)
            {
                working.InitialMaxLen = Math.Min(profile.MaxInitialLen + 2, working.InitialMaxLen + 2);
                working.FoodLenGain = Math.Min(5, working.FoodLenGain + 1);
            }
            else
            {
                working.MechCenters.Clear();
                working.MechInitialLevels.Clear();
                int sDist = ComputeStaticDist(working);
                working.InitialMaxLen = Math.Max(working.InitialMaxLen, Math.Max(6, sDist + 2));
            }
        }
        return null;
    }

    // ── 层次化评估（快筛 → 重放指标 → 轻量反事实 → 适应度）────────────

    private static EvalCandidate EvaluateCandidate(
        LevelSpec spec,
        string topologyTag,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        bool runCounterfactuals,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        var result = new EvalCandidate
        {
            Spec = spec,
            Metrics = new FlowerEvolutionMetrics { Topology = topologyTag },
        };

        if (!IsSpecValid(spec))
        {
            return result;
        }

        evalCounter++;
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        var fullOpts = new SearchOptions
        {
            EnableShield = true,
            MaxCutCells = -1,
            IgnoreTrace = true,
            Cancelled = cancelled,
        };
        SearchReport full = solver.SolveAStarReport(state, options.ScreenSolveBudget, fullOpts);
        if (full.Status != "SOLVABLE" || string.IsNullOrEmpty(full.Route))
        {
            return result;
        }
        if (full.Steps < 4 || full.Steps > profile.LooseMaxSteps + 8)
        {
            return result;
        }

        // 第 2 步：快速重放收集轨迹、遮挡、险过、截断与食物指标
        RouteTrace trace = AnalyzeReplay(spec, full.Route, state, result.Metrics);
        if (trace == null)
        {
            return result;
        }

        result.Solvable = true;
        result.Route = full.Route;
        result.Trace = trace;
        result.InBand = full.Steps >= profile.LooseMinSteps && full.Steps <= profile.LooseMaxSteps;
        result.Metrics.Steps = full.Steps;
        result.Metrics.StaticDist = ComputeStaticDist(spec);
        result.Metrics.WalkableCells = CountWalkable(spec);
        PopulateBehaviorMetrics(spec, trace, full.Steps, state, result.Metrics);

        // 第 3 步：轻量反事实（仅在步数接近或位于目标区间内执行，避免早期短步浪费预算）
        int cfStepMargin = profile.Name == "expert" ? 5 : 3;
        bool eligibleForCf = runCounterfactuals
            && (cancelled == null || !cancelled())
            && full.Steps >= Math.Max(5, profile.LooseMinSteps - cfStepMargin)
            && full.Steps <= profile.LooseMaxSteps + 4;

        if (eligibleForCf)
        {
            RunCounterfactuals(
                spec, full.Route, full.Steps, profile, options, state, solver,
                result.Metrics, trace, cancelled);
            result.CounterfactualsEvaluated = true;
        }
        else
        {
            result.Metrics.ActiveMechs = trace.ActiveMechIndices.Count;
        }

        result.Metrics.Fitness = ComputeFitness(spec, result.Metrics, trace.FoodsEaten, profile);
        return result;
    }

    private static RouteTrace AnalyzeReplay(
        LevelSpec spec, string route, RuleState state, FlowerEvolutionMetrics metrics)
    {
        var trace = new RouteTrace();
        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        int mechCount = spec.MechCenters.Count;
        int interval = Math.Max(1, spec.GrowthInterval);
        int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);

        trace.Heads.Add(spec.Spawn);
        trace.TrailLens.Add(1);
        trace.Visited.Add(spec.Spawn);
        trace.FirstStep[spec.Spawn] = 0;

        // 记录每个格子最后一次出现在身体上的步序，用于判定"险过开花"（刚离开或紧邻即闭合）
        var lastOccupiedStep = new Dictionary<Cell, int> { [spec.Spawn] = 0 };
        var shieldedMech = new bool[mechCount];
        var nearMissMech = new bool[mechCount];

        int cuts = 0;
        int maxCutLen = 0;
        int shieldCellTurns = 0;
        int shieldPulses = 0;
        int nearMissPulses = 0;

        for (int i = 0; i < route.Length; i++)
        {
            Cell dir = DirForChar(route[i]);
            if (dir.Equals(Cell.Zero))
            {
                return null;
            }
            int prevLen = state.Trail.Count;
            RuleState.StepOutcome outcome = state.StepCore(dir);
            if (!outcome.Accepted)
            {
                return null;
            }
            if (outcome.DeadlockMsg.Length > 0 && !outcome.Won)
            {
                return null;
            }

            int step = i + 1;
            if (outcome.AteFood && !trace.HasFirstFood)
            {
                trace.HasFirstFood = true;
                trace.FirstFoodCell = outcome.FoodCell;
            }
            if (outcome.Truncated)
            {
                int cutLen = prevLen - state.Trail.Count;
                if (cutLen > 0)
                {
                    cuts++;
                    if (cutLen > maxCutLen)
                    {
                        maxCutLen = cutLen;
                    }
                }
            }

            Cell head = state.Head;
            trace.Heads.Add(head);
            trace.TrailLens.Add(state.Trail.Count);
            trace.Visited.Add(head);
            if (!trace.FirstStep.ContainsKey(head))
            {
                trace.FirstStep[head] = step;
            }
            IReadOnlyList<Cell> trail = state.Trail;
            for (int t = 0; t < trail.Count; t++)
            {
                lastOccupiedStep[trail[t]] = step;
            }

            if (outcome.Grew)
            {
                int g = state.GrowthCount;
                IReadOnlyCollection<Cell> shielded = state.ShieldedCells;
                if (shielded.Count > 0)
                {
                    shieldCellTurns += shielded.Count;
                    shieldPulses++;
                    foreach (Cell sc in shielded)
                    {
                        MarkCoveringMechs(spec, sc, g, cap, shieldedMech);
                    }
                }

                if (outcome.AddedMechCells != null && outcome.AddedMechCells.Count > 0)
                {
                    bool pulseNearMiss = false;
                    foreach (Cell ac in outcome.AddedMechCells)
                    {
                        bool justLeft = lastOccupiedStep.TryGetValue(ac, out int lastSt)
                            && step - lastSt <= interval;
                        bool adjHead = Math.Abs(ac.X - head.X) + Math.Abs(ac.Y - head.Y) == 1;
                        if (justLeft || adjHead)
                        {
                            pulseNearMiss = true;
                            if (justLeft)
                            {
                                MarkCoveringMechs(spec, ac, g, cap, nearMissMech);
                            }
                        }
                    }
                    if (pulseNearMiss)
                    {
                        nearMissPulses++;
                    }
                }
            }
        }

        if (!state.Head.Equals(spec.Goal))
        {
            return null;
        }

        trace.FoodsEaten = state.GetFoodEaten();
        foreach (Cell f in state.RemainingFoods)
        {
            trace.UneatenFoods.Add(f);
        }

        for (int m = 0; m < mechCount; m++)
        {
            if (shieldedMech[m] || nearMissMech[m])
            {
                trace.ActiveMechIndices.Add(m);
            }
        }

        metrics.Cuts = cuts;
        metrics.MaxCutLen = maxCutLen;
        metrics.ShieldCellTurns = shieldCellTurns;
        metrics.ShieldPulses = shieldPulses;
        metrics.NearMissPulses = nearMissPulses;
        metrics.DeadFoods = Math.Max(0, spec.Foods.Count - trace.FoodsEaten);
        return trace;
    }

    private static void MarkCoveringMechs(
        LevelSpec spec, Cell cell, int g, int cap, bool[] flags)
    {
        for (int m = 0; m < spec.MechCenters.Count; m++)
        {
            if (flags[m])
            {
                continue;
            }
            int lv = MechanicShapes.CoverLevel(cell - spec.MechCenters[m]);
            if (lv > cap)
            {
                continue;
            }
            int initLv = m < spec.MechInitialLevels.Count ? spec.MechInitialLevels[m] : 0;
            int coverStep = Math.Max(0, lv - initLv);
            if (coverStep <= g)
            {
                flags[m] = true;
            }
        }
    }

    private static void RunCounterfactuals(
        LevelSpec spec,
        string fullRoute,
        int fullSteps,
        TierProfile profile,
        FlowerEvolutionOptions options,
        RuleState state,
        ExactBfsSolver solver,
        FlowerEvolutionMetrics metrics,
        RouteTrace trace,
        Func<bool> cancelled)
    {
        int cfBudget = options.CounterfactualBudget;

        // CF1: 关遮挡（仅当正例路线确实触发过遮挡时才需要求，否则原路线必然照常通过）
        if (metrics.ShieldCellTurns > 0 && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            var cfOpts = new SearchOptions
            {
                EnableShield = false,
                MaxCutCells = -1,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            SearchReport noShield = solver.SolveAStarReport(state, cfBudget, cfOpts);
            if (noShield.Status == "UNSOLVABLE")
            {
                metrics.ShieldHardRequired = true;
                metrics.ShieldNecessary = true;
            }
            else if (noShield.Status == "SOLVABLE")
            {
                metrics.ShieldNecessary = noShield.Steps >= fullSteps + 2;
            }
            else if (noShield.LowerBound >= fullSteps + 2)
            {
                metrics.ShieldNecessary = true;
            }
        }

        // CF2: 禁截断（仅当正例路线用过截断）
        if (metrics.Cuts > 0 && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            var cfOpts = new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = 0,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            SearchReport noCut = solver.SolveAStarReport(state, cfBudget, cfOpts);
            metrics.NoCutBlocked = noCut.Status == "UNSOLVABLE"
                || (noCut.Status == "SOLVABLE" && noCut.Steps >= fullSteps + 2)
                || (noCut.Status == "UNKNOWN" && noCut.LowerBound >= fullSteps + 2);
        }

        // CF3: 禁大截断（hard/expert 且正例用过 >=2 格截断）
        if (metrics.MaxCutLen >= 2
            && (profile.Name is "hard" or "expert")
            && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            var cfOpts = new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = 1,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            SearchReport shortCut = solver.SolveAStarReport(state, cfBudget, cfOpts);
            metrics.ShortCutBlocked = shortCut.Status == "UNSOLVABLE"
                || (shortCut.Status == "SOLVABLE" && shortCut.Steps >= fullSteps + 2)
                || (shortCut.Status == "UNKNOWN" && shortCut.LowerBound >= fullSteps + 2);
        }

        // CF4: 逐机关检查紧度（initial_level + 1 -> UNSOLVABLE）与活性（移除后最短路变短）
        int tightMechs = 0;
        int mechCount = spec.MechCenters.Count;
        if (mechCount > 0 && mechCount <= 4)
        {
            int cap = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);
            int mechCfBudget = Math.Max(15_000, cfBudget * 2 / 3);

            for (int m = 0; m < mechCount; m++)
            {
                if (cancelled != null && cancelled())
                {
                    break;
                }

                // 紧度检查：先用复用 RuleState O(steps) 快筛原路线是否仍通关
                int initLv = m < spec.MechInitialLevels.Count ? spec.MechInitialLevels[m] : 0;
                if (initLv < cap)
                {
                    LevelSpec tighter = CloneSpec(spec);
                    tighter.MechInitialLevels[m] = initLv + 1;
                    if (!FastReplayPasses(state, tighter, fullRoute))
                    {
                        state.EnableShield = true;
                        state.Setup(tighter);
                        state.Start();
                        var tightOpts = new SearchOptions
                        {
                            EnableShield = true,
                            MaxCutCells = -1,
                            IgnoreTrace = true,
                            Cancelled = cancelled,
                        };
                        SearchReport tightRep = solver.SolveAStarReport(state, mechCfBudget, tightOpts);
                        if (tightRep.Status == "UNSOLVABLE")
                        {
                            tightMechs++;
                            trace.ActiveMechIndices.Add(m);
                        }
                    }
                }

                // 活性检查：若尚未因遮挡/险过/紧度判活，则移除该机关看是否能找到更短解
                if (!trace.ActiveMechIndices.Contains(m) && (cancelled == null || !cancelled()))
                {
                    LevelSpec without = CloneSpec(spec);
                    without.MechCenters.RemoveAt(m);
                    if (m < without.MechInitialLevels.Count)
                    {
                        without.MechInitialLevels.RemoveAt(m);
                    }
                    state.EnableShield = true;
                    state.Setup(without);
                    state.Start();
                    var remOpts = new SearchOptions
                    {
                        EnableShield = true,
                        MaxCutCells = -1,
                        IncumbentRoute = fullRoute,
                        IgnoreTrace = true,
                        Cancelled = cancelled,
                    };
                    SearchReport remRep = solver.SolveAStarReport(state, mechCfBudget, remOpts);
                    if (remRep.Status == "SOLVABLE" && remRep.Steps < fullSteps)
                    {
                        trace.ActiveMechIndices.Add(m);
                    }
                }
            }
        }

        metrics.TightMechs = tightMechs;
        metrics.ActiveMechs = trace.ActiveMechIndices.Count;
    }
}
