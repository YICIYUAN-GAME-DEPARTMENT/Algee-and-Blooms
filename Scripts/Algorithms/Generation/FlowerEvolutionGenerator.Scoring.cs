using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

// 职责：适应度计算、简约剪枝、最终求解验证与绝对分映射。
public static partial class FlowerEvolutionGenerator
{
    private static double ComputeFitness(
        LevelSpec spec, FlowerEvolutionMetrics m, int foodsEaten, TierProfile p, MechanicLoadout loadout = default)
    {
        double score = 0.0;

        // 1. 步数区间与理想带梯度（上限改由 FatigueSoftCap 动态软刹车接管，不再粗暴硬压）
        if (m.Steps < p.LooseMinSteps)
        {
            score -= 12.0 * (p.LooseMinSteps - m.Steps);
        }
        else if (m.Steps > p.LooseMaxSteps)
        {
            score -= 3.5 * (m.Steps - p.LooseMaxSteps);
        }
        else
        {
            score += 32.0;
            int distIdeal = 0;
            if (m.Steps < p.IdealMinSteps)
            {
                distIdeal = p.IdealMinSteps - m.Steps;
            }
            else if (m.Steps > p.IdealMaxSteps)
            {
                distIdeal = m.Steps - p.IdealMaxSteps;
            }
            double idealSlope = p.Name == "expert" && m.Steps < p.IdealMinSteps ? 3.0 : 1.8;
            score += Math.Max(0.0, 20.0 - idealSlope * distIdeal);
            if (p.Name == "expert" && distIdeal == 0)
            {
                score += Math.Min(m.Steps - p.IdealMinSteps, 16) * 0.6;
            }
        }

        // 2. 反奖励黑客：4 类直觉贪心代理全部失败才是真正有思考量的关卡
        bool antiGreedy = m.GreedyPassedCount == 0;
        if (antiGreedy)
        {
            score += p.Name switch
            {
                "easy" => 25.0,
                "normal" => 90.0,
                _ => 170.0,
            };
        }
        else if (m.GreedyPassedCount == 1)
        {
            score += p.Name switch
            {
                "easy" => 0.0,
                "normal" => -20.0,
                _ => -70.0,
            };
        }
        else
        {
            score += p.Name switch
            {
                "easy" => -20.0,
                "normal" => -100.0,
                _ => -180.0,
            };
        }

        // 3. 身体遮挡（上限 10 格回合，防走廊被动刷盾；贪心可过时遮挡奖励减半）
        double shieldScale = antiGreedy ? 1.0 : 0.5;
        score += Math.Min(m.ShieldCellTurns, 10) * 3.4 * shieldScale;
        score += Math.Min(m.ShieldPulses, 4) * 4.5 * shieldScale;
        if (m.ShieldNecessary)
        {
            score += (p.Name switch
            {
                "easy" => 18.0,
                "normal" => 36.0,
                "hard" => 56.0,
                _ => 68.0,
            }) * shieldScale;
        }
        if (m.ShieldHardRequired)
        {
            score += (p.Name switch
            {
                "easy" => 14.0,
                "normal" => 32.0,
                "hard" => 64.0,
                _ => 78.0,
            }) * shieldScale;
        }

        // 4. 折返、大截断与非最近花瓣顺序陷阱
        score += Math.Min(m.Cuts, p.TargetCuts + 2) * 4.0;
        if (m.MaxCutLen >= 3)
        {
            double bigCut = 40.0 + 12.0 * Math.Min(m.MaxCutLen - 2, 9);
            score += p.Name is "hard" or "expert" ? bigCut : bigCut * 0.5;
        }
        else if (m.MaxCutLen == 2)
        {
            score += p.Name is "hard" or "expert" ? 12.0 : 6.0;
        }

        if (m.NoCutBlocked)
        {
            double noCutBonus = p.Name switch
            {
                "easy" => 8.0,
                "normal" => 22.0,
                "hard" => 34.0,
                _ => 42.0,
            };
            // 仅 1 格小回退且贪心直接通关时不给高额免费分
            if (m.MaxCutLen <= 1 && !antiGreedy)
            {
                noCutBonus *= 0.35;
            }
            score += noCutBonus;
        }
        if (m.ShortCutBlocked)
        {
            score += p.Name switch
            {
                "hard" or "expert" => 130.0,
                "normal" => 40.0,
                _ => 15.0,
            };
        }
        if (m.FirstFoodNonNearest)
        {
            score += p.Name == "easy" ? 20.0 : 65.0;
        }

        // 5. 花丛活性、紧度、紧迫初始阶段与身长预算纪律
        score += Math.Min(m.ActiveMechs, p.MaxMechs) * 14.0;
        int inactiveMechs = Math.Max(0, spec.MechCenters.Count - m.ActiveMechs);
        score -= inactiveMechs * 12.0;
        score += Math.Min(m.TightMechs, 3) * (p.Name is "hard" or "expert" ? 22.0 : 14.0);
        score += Math.Min(m.NearMissPulses, 4) * 4.5;
        if (spec.MechCenters.Count > 0)
        {
            if (m.UrgentMechs >= 1)
            {
                score += Math.Min(m.UrgentMechs, 2) * 16.0;
            }
            else
            {
                score -= 18.0;
            }
        }
        if (p.Name is "hard" or "expert" && spec.InitialMaxLen + spec.FoodLenGain <= 10)
        {
            score += 22.0;
        }
        if (spec.InitialMaxLen > p.MaxInitialLen)
        {
            score -= 25.0 * (spec.InitialMaxLen - p.MaxInitialLen);
        }
        if (spec.FoodLenGain > 5)
        {
            score -= 15.0 * (spec.FoodLenGain - 5);
        }

        // 6. 绕行深度与食物洁净度
        int detour = Math.Max(0, m.Steps - m.StaticDist);
        score += Math.Min(detour, 18) * 1.5;
        if (detour <= 1 && p.Name != "easy")
        {
            score -= 16.0;
        }
        score += Math.Min(foodsEaten, 4) * 3.5;
        score += Math.Min(m.EffectiveTrapFoods, 2) * 28.0; // 真诱饵花瓣（贪心必吃、最优解避开）
        int nonTrapDead = Math.Max(0, m.DeadFoods - m.EffectiveTrapFoods);
        if (nonTrapDead == 0)
        {
            score += 6.0;
        }
        else if (nonTrapDead >= 2)
        {
            score -= (nonTrapDead - 1) * 11.0;
        }

        // 7. 身体 × 花丛组合协同加分（仅在反贪心成立时全额生效）
        if (antiGreedy && m.ShieldHardRequired && m.NoCutBlocked)
        {
            score += p.Name is "hard" or "expert" ? 36.0 : 22.0;
        }
        if (antiGreedy && m.ShieldNecessary && m.TightMechs >= 1)
        {
            score += 18.0;
        }
        if (antiGreedy && m.ShortCutBlocked && m.ShieldHardRequired)
        {
            score += 32.0;
        }
        if (antiGreedy && m.ShieldHardRequired && m.MaxCutLen >= 3)
        {
            score += p.Name is "hard" or "expert" ? 28.0 : 14.0;
        }

        score += ComputeWiltingFitness(spec, m, p, loadout.UseB);
        score += ComputeTriggeredFitness(spec, m, p, loadout.UseA1);
        score += ComputeKeyDoorFitness(spec, m, p, loadout.UseC);
        score += ComputeCouplingAndFatigueFitness(spec, m, p);

        // 8. 软门禁落位区间：温和引导各档落入期望绝对分区，expert 无上限持续激励冲向 100–200+
        int absScore = ComputeAbsoluteScore(m);
        score += p.Name switch
        {
            "easy" => absScore > 36 ? -(absScore - 36) * 3.5 : 0.0,
            "normal" => absScore < 35 ? -(35 - absScore) * 2.5 : (absScore > 52 ? -(absScore - 52) * 2.5 : 0.0),
            "hard" => absScore < 48 ? -(48 - absScore) * 3.5 : (absScore > 88 ? -(absScore - 88) * 0.8 : 0.0),
            _ => absScore < 70 ? -(70 - absScore) * 3.0 : Math.Min(absScore - 75, 160) * 1.4,
        };
        return score;
    }

    private static bool IsJackpot(EvalCandidate cand, TierProfile p, EvolutionBudgetMode mode = EvolutionBudgetMode.Fast)
    {
        FlowerEvolutionMetrics m = cand.Metrics;
        if (m.Steps < p.IdealMinSteps || m.Steps > p.IdealMaxSteps)
        {
            return false;
        }
        if (m.DeadFoods > 1)
        {
            return false;
        }
        int absScore = ComputeAbsoluteScore(m);
        bool deepMode = mode == EvolutionBudgetMode.Deep;
        return p.Name switch
        {
            "easy" => m.ActiveMechs >= 1
                && (m.ShieldNecessary || m.TightMechs >= 1 || m.NoCutBlocked),
            "normal" => m.GreedyPassedCount == 0 && m.ActiveMechs >= 1
                && cand.Spec.InitialMaxLen <= p.MaxInitialLen
                && (m.ShieldHardRequired || (m.ShieldNecessary && m.NoCutBlocked) || m.FirstFoodNonNearest),
            "hard" => m.GreedyPassedCount == 0 && m.ShieldHardRequired && m.NoCutBlocked
                && cand.Spec.InitialMaxLen <= p.MaxInitialLen
                && m.TightMechs >= 1 && m.ActiveMechs >= 2 && m.UrgentMechs >= 1
                && absScore >= (deepMode ? 64 : 52)
                && (!deepMode || cand.CheeseRoutes.Count == 0),
            _ => m.GreedyPassedCount == 0 && m.ShieldHardRequired && m.NoCutBlocked
                && cand.Spec.InitialMaxLen <= p.MaxInitialLen
                && (m.ShortCutBlocked || m.MaxCutLen >= 3 || m.FirstFoodNonNearest)
                && m.TightMechs >= 2 && m.ActiveMechs >= 2 && m.UrgentMechs >= 1
                && (!deepMode || cand.CheeseRoutes.Count == 0)
                && absScore >= (deepMode ? 105 : 72)
                && (!deepMode
                    || m.TriggeredChainCount >= 1
                    || m.EffectiveTrapFoods >= 1
                    || m.DoorBlockedGrowthCount > 0
                    || m.WiltingBlockedA1Count > 0
                    || m.FinalExpanded >= 2_000),
        };
    }

    // ── 简约剪枝（去除无作用花丛与多余死食物）──────────────────────────

    private static EvalCandidate PruneWinner(
        EvalCandidate best,
        TierProfile profile,
        FlowerEvolutionOptions options,
        MechanicLoadout loadout,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        ref int evalCounter)
    {
        EvalCandidate current = best;

        // 1. 移除不活跃的花丛（保持 ActiveMechs 与 Fitness 不降）
        for (int i = current.Spec.MechCenters.Count - 1;
            i >= 0 && current.Spec.MechCenters.Count > profile.MinMechs;
            i--)
        {
            if (cancelled != null && cancelled())
            {
                break;
            }
            if (current.Trace.ActiveMechIndices.Contains(i))
            {
                continue;
            }
            LevelSpec prunedSpec = CloneSpec(current.Spec);
            prunedSpec.MechCenters.RemoveAt(i);
            if (i < prunedSpec.MechInitialLevels.Count)
            {
                prunedSpec.MechInitialLevels.RemoveAt(i);
            }

            EvalCandidate eval = EvaluateCandidate(
                prunedSpec, current.Metrics.Topology, profile, options, loadout, state, solver,
                runCounterfactuals: true, cancelled, ref evalCounter);
            if (eval.Solvable
                && (!current.InBand || eval.InBand)
                && eval.Metrics.ActiveMechs >= current.Metrics.ActiveMechs
                && eval.Metrics.Fitness >= current.Metrics.Fitness - 0.5)
            {
                current = eval;
            }
        }

        // 2. 移除超过 1 个的死食物
        var triedDead = new HashSet<Cell>();
        while (current.Metrics.DeadFoods > 1
            && current.Spec.Foods.Count > profile.MinFoods
            && (cancelled == null || !cancelled()))
        {
            Cell targetDead = Cell.Zero;
            bool found = false;
            foreach (Cell f in current.Trace.UneatenFoods)
            {
                if (!triedDead.Contains(f))
                {
                    targetDead = f;
                    found = true;
                    break;
                }
            }
            if (!found)
            {
                break;
            }
            triedDead.Add(targetDead);

            LevelSpec prunedSpec = CloneSpec(current.Spec);
            if (!prunedSpec.Foods.Remove(targetDead))
            {
                continue;
            }
            EvalCandidate eval = EvaluateCandidate(
                prunedSpec, current.Metrics.Topology, profile, options, loadout, state, solver,
                runCounterfactuals: true, cancelled, ref evalCounter);
            if (eval.Solvable
                && (!current.InBand || eval.InBand)
                && eval.Metrics.Fitness >= current.Metrics.Fitness - 0.5)
            {
                current = eval;
            }
        }

        // 3. 移除无作用的多余新机关（B / A1 / C，各自至少保留 1 个）
        if (loadout.UseB && current.Spec.WiltingCells.Count > 1)
        {
            current = PruneDeadWiltingCells(
                current, profile, options, loadout, state, solver, cancelled, ref evalCounter);
        }
        if (loadout.UseA1 && current.Spec.TriggeredBlooms.Count > 1)
        {
            current = PruneDeadTriggeredBlooms(
                current, profile, options, loadout, state, solver, cancelled, ref evalCounter);
        }
        if (loadout.UseC && current.Spec.Doors.Count > 1)
        {
            current = PruneDeadKeyDoors(
                current, profile, options, loadout, state, solver, cancelled, ref evalCounter);
        }

        return current;
    }

    // ── 最终权威求解与验证 ─────────────────────────────────────────────

    private static FlowerEvolutionResult FinalizeWinner(
        EvalCandidate winner,
        long seed,
        TierProfile profile,
        FlowerEvolutionOptions options,
        MechanicLoadout loadout,
        RuleState state,
        ExactBfsSolver solver,
        Func<bool> cancelled,
        int totalEvaluations,
        int totalAccepted,
        Stopwatch sw)
    {
        LevelSpec spec = CloneSpec(winner.Spec);
        spec.Seed = seed;
        spec.Tier = profile.Name;
        string finalRoute = winner.Route;
        int finalSteps = winner.Metrics.Steps;
        FlowerEvolutionMetrics finalMetrics = CloneMetrics(winner.Metrics);

        state.EnableShield = true;
        state.SuppressDeadlockChecks = false;
        state.SuppressPathCheck = false;
        state.Setup(spec);
        state.Start();

        if (cancelled == null || !cancelled())
        {
            var finalOpts = new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = -1,
                IncumbentRoute = winner.Route,
                IgnoreTrace = true,
                Cancelled = cancelled,
            };
            int finalBudget = ResolveFinalBudget(options, profile);
            SearchReport solved = solver.SolveAStarReport(state, finalBudget, finalOpts);
            int finalExpanded = solved.Expanded;
            bool routeChanged = solved.Status == "SOLVABLE"
                && !string.IsNullOrEmpty(solved.Route)
                && solved.Route != finalRoute;
            if (routeChanged)
            {
                finalRoute = solved.Route;
                finalSteps = solved.Steps;
            }
            if (routeChanged || !winner.CounterfactualsEvaluated)
            {
                finalMetrics = new FlowerEvolutionMetrics
                {
                    Topology = winner.Metrics.Topology,
                    Steps = finalSteps,
                    StaticDist = ComputeStaticDist(spec),
                    WalkableCells = CountWalkable(spec),
                    ScreenExpanded = winner.Metrics.ScreenExpanded,
                    FinalExpanded = finalExpanded,
                    CegisSqueezedCount = winner.Metrics.CegisSqueezedCount,
                };
                RouteTrace trace = AnalyzeReplay(spec, finalRoute, state, finalMetrics);
                if (trace != null && (cancelled == null || !cancelled()))
                {
                    PopulateBehaviorMetrics(spec, trace, finalSteps, state, finalMetrics);
                    RunCounterfactuals(
                        spec, finalRoute, finalSteps, profile, options, state, solver,
                        finalMetrics, trace, cancelled);
                    ComputeCouplingDensityAndFatigue(spec, trace, finalMetrics, profile);
                    finalMetrics.Fitness = ComputeFitness(
                        spec, finalMetrics, trace.FoodsEaten, profile, loadout);
                }
            }
            else
            {
                finalMetrics.FinalExpanded = finalExpanded;
            }
        }

        // 最终有界意图验证（仅在对应机关存在且正例触发时运行；Deep/Bench 提至 90k 解决 P4 blkP/dP 过早 UNKNOWN）
        int intentBudget = options.Mode == EvolutionBudgetMode.Fast ? 45_000 : 90_000;
        if (spec.WiltingCells.Count > 0 && finalMetrics.WiltingPreservedThenStepped > 0
            && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            IntentCheckReport bRep = solver.CheckIntent(
                state, IntentKind.MustWiltingPreserveThenStep, intentBudget, cancelled: cancelled);
            finalMetrics.WiltingPreserveProven = bRep.Status == IntentCheckReport.ProvenNecessary;
        }
        if (spec.TriggeredBlooms.Count > 0 && finalMetrics.TriggeredBodyHole > 0
            && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            IntentCheckReport a1HoleRep = solver.CheckIntent(
                state, IntentKind.MustA1BodyHole, intentBudget, cancelled: cancelled);
            finalMetrics.A1BodyHoleProven = a1HoleRep.Status == IntentCheckReport.ProvenNecessary;
        }
        if (spec.TriggeredBlooms.Count > 0 && finalMetrics.TriggeredActivated > 0
            && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            IntentCheckReport a1PreRep = solver.CheckIntent(
                state, IntentKind.MustA1Precollect, intentBudget, cancelled: cancelled);
            finalMetrics.A1PrecollectProven = a1PreRep.Status == IntentCheckReport.ProvenNecessary;
        }
        if (spec.Doors.Count > 0 && finalMetrics.DoorsCrossed > 0
            && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            IntentCheckReport blkRep = solver.CheckIntent(
                state, IntentKind.MustLockedDoorBlock, intentBudget, cancelled: cancelled);
            finalMetrics.LockedDoorBlockProven = blkRep.Status == IntentCheckReport.ProvenNecessary;
        }
        if (spec.Doors.Count > 0 && finalMetrics.KeysCollected > 0
            && (cancelled == null || !cancelled()))
        {
            state.EnableShield = true;
            state.Setup(spec);
            state.Start();
            IntentCheckReport delRep = solver.CheckIntent(
                state, IntentKind.MustDelayedUnlock, intentBudget, cancelled: cancelled);
            finalMetrics.DelayedUnlockProven = delRep.Status == IntentCheckReport.ProvenNecessary;
        }
        // 严证意图完成后回刷必要机制数与密度（保证与 BuildGenerationResult 一致）
        RouteTrace finalTrace = AnalyzeReplay(spec, finalRoute, state, new FlowerEvolutionMetrics());
        if (finalTrace != null)
        {
            ComputeCouplingDensityAndFatigue(spec, finalTrace, finalMetrics, profile);
        }

        // 最终权威 RouteReplay.Verify 校验（杜绝任何未验证路线泄漏）
        state.EnableShield = true;
        state.Setup(spec);
        state.Start();
        if (!RouteReplay.Verify(state, finalRoute, true, -1, -1, out string verifyReason))
        {
            // 回退检查 winner.Route
            if (winner.Route != finalRoute
                && RouteReplay.Verify(state, winner.Route, true, -1, -1, out _))
            {
                finalRoute = winner.Route;
                finalSteps = winner.Route.Length;
                finalMetrics = CloneMetrics(winner.Metrics);
            }
            else
            {
                return new FlowerEvolutionResult
                {
                    Success = false,
                    Reason = "最终路线重放校验失败：" + verifyReason,
                    Metrics = new FlowerEvolutionMetrics
                    {
                        Topology = winner.Metrics.Topology,
                        Evaluations = totalEvaluations,
                        AcceptedMutations = totalAccepted,
                        ElapsedMs = sw.ElapsedMilliseconds,
                    },
                };
            }
        }

        finalMetrics.Steps = finalSteps;
        finalMetrics.Evaluations = totalEvaluations;
        finalMetrics.AcceptedMutations = totalAccepted;
        finalMetrics.ElapsedMs = sw.ElapsedMilliseconds;
        finalMetrics.CoreHash = ComputeCoreHash(spec);

        return new FlowerEvolutionResult
        {
            Success = true,
            Spec = spec,
            Route = finalRoute,
            Steps = finalSteps,
            Metrics = finalMetrics,
            Reason = winner.InBand ? "进化生成完成" : "进化生成完成（步数降级兜底）",
        };
    }

    // ── 辅助工具函数 ───────────────────────────────────────────────────

    private static void UpdateGlobalBest(
        EvalCandidate cand, ref EvalCandidate bestInBand, ref EvalCandidate bestAny)
    {
        if (!cand.Solvable)
        {
            return;
        }
        if (bestAny == null || cand.Metrics.Fitness > bestAny.Metrics.Fitness)
        {
            bestAny = cand;
        }
        if (cand.InBand && (bestInBand == null || cand.Metrics.Fitness > bestInBand.Metrics.Fitness))
        {
            bestInBand = cand;
        }
    }

    /// <summary>
    /// 档位无关的绝对 0–100 身体×花丛难度分（对齐 GameManager._score_tier：
    /// &lt;35 Easy / 35–47 Normal / 48–59 Hard / &gt;=60 Expert，标定自 14 关实测人工评分）。
    /// 反白给封顶：GreedyPassedCount &gt;= 2 封顶 34（Easy），== 1 封顶 45（Normal）；
    /// 遮挡回合上限 14 防刷盾，叠加非最近食物陷阱、大截断与紧度压力。
    /// </summary>
    public static int ComputeAbsoluteScore(FlowerEvolutionMetrics m)
    {
        if (m == null)
        {
            return 10;
        }
        int steps = Math.Max(0, m.Steps);
        int shieldTurns = Math.Max(0, m.ShieldCellTurns) + Math.Max(0, m.TriggeredBodyHole) * 2;
        int cuts = Math.Max(0, m.Cuts);
        int maxCut = Math.Max(0, m.MaxCutLen);
        int tight = Math.Max(0, m.TightMechs);
        int active = Math.Max(0, m.ActiveMechs);
        int nonTrapDead = Math.Max(0, m.DeadFoods - m.EffectiveTrapFoods);

        double stepTerm = 0.85 * Math.Max(0, Math.Min(steps, 48) - 6);

        double shieldTerm;
        bool shieldNec = m.ShieldNecessary || m.ShieldHardRequired;
        int cappedShield = Math.Min(shieldTurns, 14);
        if (m.ShieldHardRequired)
        {
            shieldTerm = Math.Max(2.0,
                0.5 + 4.8 * Math.Sqrt(Math.Max(0, cappedShield - 1)));
        }
        else if (shieldNec)
        {
            shieldTerm = Math.Max(1.5,
                0.5 + 3.1 * Math.Sqrt(Math.Max(0, cappedShield - 1)));
        }
        else
        {
            shieldTerm = 1.0 * Math.Sqrt(Math.Min(shieldTurns, 12));
        }

        double cutTerm = (m.NoCutBlocked ? 2.0 : 0.0)
            + (m.ShortCutBlocked ? 7.5 : 0.0)
            + 6.6 * Math.Log(Math.Max(1, Math.Min(maxCut, 16)))
            + 1.6 * Math.Sqrt(Math.Min(cuts, 12));

        double orderTerm = m.FirstFoodNonNearest ? 7.5 : 0.0;
        double mechTerm = 0.7 * Math.Min(tight, 4) + 0.4 * Math.Min(active, 4);

        double compressionTerm = m.StaticDist > 0
            ? Math.Clamp((double)steps / m.StaticDist - 1.0, 0.0, 2.5) * 1.1
            : 0.0;

        double deadPenalty = nonTrapDead > 1 ? (nonTrapDead - 1) * 2.5 : 0.0;

        double greedyTerm = m.GreedyPassedCount == 0
            ? 2.0
            : (m.GreedyPassedCount == 1 ? -3.0 : -6.0);
        // 紧迫无沉睡花的反贪心关卡（所有花 initial_level >= -3 且至少 1 朵 >= -2）获得真压力加分
        double urgentAntiGreedy = m.GreedyPassedCount == 0
            && m.UrgentMechs >= 1
            && m.MinInitialMechLevel >= -3
            ? 4.0
            : 0.0;
        // 沉睡花 + 超大身长预算但无大环切（旧版走廊堆长蛇模式）小幅折减
        double bloatPenalty = m.MinInitialMechLevel <= -4
            && m.InitialBodyBudget >= 14
            && m.MaxCutLen < 5
            ? 4.5
            : 0.0;
        int maxCap = m.GreedyPassedCount >= 2 ? 34 : (m.GreedyPassedCount == 1 ? 45 : 300);

        double raw = 8.0 + stepTerm + shieldTerm + cutTerm + orderTerm
            + mechTerm + compressionTerm + greedyTerm + urgentAntiGreedy
            - deadPenalty - bloatPenalty;

        // ── ScoringVersion 7：去虚高涌现层（单类封顶 + 次线性阻尼 + 有效诱饵 + 分支展开对数项）──
        // 彻底移除多机关种类暴击与重复叠算；低展开单线推导关严控不冲进 100+ 大师/深渊。
        if (m.GreedyPassedCount == 0)
        {
            double overflow = 0.0;
            int exp = Math.Max(m.FinalExpanded, m.ScreenExpanded);

            // 深步数延展（受谜题密度调制，防低密空跑刷分）
            if (steps > 48)
            {
                double densFactor = m.PuzzleDensity > 0
                    ? Math.Clamp(m.PuzzleDensity / 2.2, 0.20, 1.35)
                    : 1.0;
                overflow += (steps - 48) * 0.65 * densFactor;
            }

            // 单类新机关合并封顶（普通打卡/摆设近零，反直觉活用才给分）+ 次线性阻尼
            double bDepth = Math.Min(7.0,
                (m.WiltingHardRequired ? 5.0 : m.WiltingNecessary ? 3.0 : 0.0)
                + (m.WiltingPreserveProven || m.WiltingBlockedA1Count > 0 ? 2.0 : 0.0));
            double cDepth = Math.Min(8.0,
                (m.DoorNecessary ? 3.0 : 0.0)
                + (m.DoorBlockedGrowthCount > 0 || m.LockedDoorBlockProven || m.DelayedUnlockProven ? 5.0 : 0.0));
            double a1Depth = Math.Min(14.0,
                (m.TriggeredNecessary ? 3.0 : 0.0)
                + (m.A1BodyHoleProven || m.TriggeredBodyHole >= 2 ? 5.0 : m.TriggeredBodyHole >= 1 ? 3.0 : 0.0)
                + (m.A1PrecollectProven || m.A1ThreatenedResourceCount >= 2 ? 4.0 : 0.0)
                + (m.TriggeredChainCount >= 1 ? 6.0 : 0.0)
                + (m.TriggeredBloomCells >= 12 ? 3.0 : 0.0));
            double rawMech = bDepth + cDepth + a1Depth;
            overflow += Math.Min(rawMech, 16.0) + Math.Max(0.0, rawMech - 16.0) * 0.40;

            // 有效诱饵误导加分（贪心代理必吃、最优解避开）
            overflow += Math.Min(m.EffectiveTrapFoods, 2) * 4.5;

            // 搜索树分支平滑对数项（核心区隔单线推导 vs 多分支高难推理）
            if (exp >= 256)
            {
                overflow += Math.Min(24.0, Math.Log2(exp / 256.0) * 1.6);
            }

            // 谜题密度加分大幅收紧（上限 +8），保留低密空跑压分
            if (m.PuzzleDensity > 2.4)
            {
                overflow += Math.Min(m.PuzzleDensity - 2.4, 2.5) * 3.2;
            }
            if (steps >= 40 && m.PuzzleDensity > 0 && m.PuzzleDensity < 1.2)
            {
                overflow -= 12.0;
            }

            raw += overflow;

            // 低分支单线推导护栏：确知终局展开 < 250 时不得冲进 100+ 大师/深渊
            if (exp > 0 && exp < 250 && raw > 92.0)
            {
                raw = 92.0;
            }
        }

        return Math.Clamp((int)Math.Round(raw, MidpointRounding.AwayFromZero), 10, maxCap);
    }

    private static int ComputeQualityScore(FlowerEvolutionMetrics m)
    {
        if (m == null)
        {
            return 40;
        }
        double q = 40.0
            + (m.GreedyPassedCount == 0 ? 16.0 : m.GreedyPassedCount == 1 ? 0.0 : -14.0)
            + (m.ShieldHardRequired ? 16.0 : m.ShieldNecessary ? 9.0 : 0.0)
            + (m.FirstFoodNonNearest ? 8.0 : 0.0)
            + (m.NoCutBlocked ? 8.0 : 0.0)
            + (m.ShortCutBlocked ? 9.0 : m.MaxCutLen >= 3 ? 6.0 : 0.0)
            + Math.Min(Math.Max(0, m.TightMechs), 3) * 3.5
            + (m.DeadFoods == 0 ? 5.0 : m.DeadFoods > 1 ? -(m.DeadFoods - 1) * 8.0 : 0.0)
            + (m.PuzzleDensity >= 2.2 && m.DeadFoods == 0 ? 6.0 : 0.0);
        if (m.FatigueSoftCap > 0.0 && m.Fatigue > m.FatigueSoftCap)
        {
            q -= Math.Min(18.0, (m.Fatigue - m.FatigueSoftCap) * 0.45);
        }
        return Math.Clamp((int)Math.Round(q, MidpointRounding.AwayFromZero), 15, 99);
    }
}
