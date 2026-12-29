using System;
using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>设计意图谓词类型（覆盖第 1–4 幕核心技巧）。</summary>
public enum IntentKind
{
    MustCut,
    MustLongCut,
    MustBodyShield,
    MustWiltingPreserveThenStep,
    MustWiltingBodyHandoff,
    MustA1BodyHole,
    MustA1Precollect,
    MustLockedDoorBlock,
    MustDelayedUnlock,
}

/// <summary>
/// 小型有限状态机进度（与完整游戏状态组成乘积状态键）。
/// Done == true 一律规范化为 Completed，防止已完成态分裂。
/// </summary>
public readonly struct IntentMonitorState : IEquatable<IntentMonitorState>
{
    public static readonly IntentMonitorState Completed = new(true, 0UL, 0UL);
    public static readonly IntentMonitorState Initial = new(false, 0UL, 0UL);

    public readonly bool Done;
    public readonly ulong MaskA;
    public readonly ulong MaskB;

    private IntentMonitorState(bool done, ulong maskA, ulong maskB)
    {
        Done = done;
        MaskA = done ? 0UL : maskA;
        MaskB = done ? 0UL : maskB;
    }

    public static IntentMonitorState Create(bool done, ulong maskA, ulong maskB)
    {
        return done ? Completed : new IntentMonitorState(false, maskA, maskB);
    }

    public bool Equals(IntentMonitorState other)
    {
        return Done == other.Done && MaskA == other.MaskA && MaskB == other.MaskB;
    }

    public override bool Equals(object obj) => obj is IntentMonitorState other && Equals(other);

    public override int GetHashCode()
    {
        unchecked
        {
            int h = Done ? 1 : 0;
            h = (h * 397) ^ MaskA.GetHashCode();
            h = (h * 397) ^ MaskB.GetHashCode();
            return h;
        }
    }
}

/// <summary>单步转移内的精确因果归因证据（由 TryAdvanceCore 或 RuleState 重放产出）。</summary>
internal struct IntentStepEvidence
{
    public bool IsCut;
    public int CutLen;
    public bool Walked;
    public Cell WalkedCell;
    public bool BodyShieldedRegular;
    public bool BodyShieldedA1;
    public ulong BBlockedMask;
    public ulong BodyShieldedBMask;
    public ulong A1BodyHoleMask;
    public ulong PrecollectedA1PairsMask;
    public ulong TriggeredPairsMask;
    public ulong DoorBlockedMask;
    public ulong DoorsUnlockedMask;
}

/// <summary>意图反例检验报告（区分找到反例 / 已证必要 / 预算或证据不足 / 模型错误）。</summary>
public sealed class IntentCheckReport
{
    public const string CheeseFound = "CHEESE_FOUND";
    public const string ProvenNecessary = "PROVEN_NECESSARY";
    public const string Unknown = "UNKNOWN";
    public const string ModelError = "MODEL_ERROR";

    public string Status = Unknown;
    public string IntentName = "";
    public string CounterexampleRoute = "";
    public int CounterexampleSteps = -1;
    public int States;
    public int Expanded;
    public bool Exhaustive;
    public long ElapsedMs;
    public string Reason = "";

    public Godot.Collections.Dictionary ToDictionary()
    {
        return new Godot.Collections.Dictionary
        {
            { "status", Status },
            { "intent", IntentName },
            { "counterexample_route", CounterexampleRoute },
            { "counterexample_steps", CounterexampleSteps },
            { "states", States },
            { "expanded", Expanded },
            { "exhaustive", Exhaustive },
            { "elapsed_ms", ElapsedMs },
            { "reason", Reason },
        };
    }
}

/// <summary>
/// 意图监视器统一内核：求解器（乘积状态搜索）与独立 RuleState 重放（反例复核 / 无剪枝 Oracle）共用同一套转移口径。
/// 独立重放与证据归因见 IntentMonitor.Replay.cs。
/// </summary>
internal static partial class IntentMonitorKernel
{
    public static readonly IntentKind[] AllKinds =
    {
        IntentKind.MustCut,
        IntentKind.MustLongCut,
        IntentKind.MustBodyShield,
        IntentKind.MustWiltingPreserveThenStep,
        IntentKind.MustWiltingBodyHandoff,
        IntentKind.MustA1BodyHole,
        IntentKind.MustA1Precollect,
        IntentKind.MustLockedDoorBlock,
        IntentKind.MustDelayedUnlock,
    };

    public static string ToName(IntentKind kind) => kind switch
    {
        IntentKind.MustCut => "must_cut",
        IntentKind.MustLongCut => "must_long_cut",
        IntentKind.MustBodyShield => "must_shield",
        IntentKind.MustWiltingPreserveThenStep => "must_b_preserve",
        IntentKind.MustWiltingBodyHandoff => "must_b_body_handoff",
        IntentKind.MustA1BodyHole => "must_a1_body_hole",
        IntentKind.MustA1Precollect => "must_a1_precollect",
        IntentKind.MustLockedDoorBlock => "must_locked_door_block",
        IntentKind.MustDelayedUnlock => "must_delayed_unlock",
        _ => "unknown",
    };

    public static bool TryParse(string raw, out IntentKind kind)
    {
        switch ((raw ?? "").Trim().ToLowerInvariant())
        {
            case "must_cut":
                kind = IntentKind.MustCut;
                return true;
            case "must_long_cut":
                kind = IntentKind.MustLongCut;
                return true;
            case "must_shield":
                kind = IntentKind.MustBodyShield;
                return true;
            case "must_b_preserve":
                kind = IntentKind.MustWiltingPreserveThenStep;
                return true;
            case "must_b_body_handoff":
                kind = IntentKind.MustWiltingBodyHandoff;
                return true;
            case "must_a1_body_hole":
                kind = IntentKind.MustA1BodyHole;
                return true;
            case "must_a1_precollect":
                kind = IntentKind.MustA1Precollect;
                return true;
            case "must_locked_door_block":
                kind = IntentKind.MustLockedDoorBlock;
                return true;
            case "must_delayed_unlock":
                kind = IntentKind.MustDelayedUnlock;
                return true;
            default:
                kind = default;
                return false;
        }
    }

    public static IntentMonitorState CreateInitial(
        IntentKind kind, ulong initialBBlockedMask, ulong initialDoorBlockedMask)
    {
        return kind switch
        {
            IntentKind.MustWiltingPreserveThenStep => IntentMonitorState.Create(false, initialBBlockedMask, 0UL),
            IntentKind.MustLockedDoorBlock => IntentMonitorState.Create(false, initialDoorBlockedMask, 0UL),
            // MustDelayedUnlock 只计 step >= 1 的动态生长/绽放挡花，初始 g=0 静态重叠不预置。
            _ => IntentMonitorState.Initial,
        };
    }

    public static IntentMonitorState Advance(
        IntentKind kind,
        IntentMonitorState prev,
        in IntentStepEvidence ev,
        int walkedWiltingIdx,
        int walkedA1CellIdx,
        int walkedDoorIdx,
        Func<int, bool> isA1CellStillInTrail)
    {
        if (prev.Done)
        {
            return IntentMonitorState.Completed;
        }

        switch (kind)
        {
            case IntentKind.MustCut:
                return ev.IsCut && ev.CutLen >= 1
                    ? IntentMonitorState.Completed
                    : IntentMonitorState.Initial;

            case IntentKind.MustLongCut:
                return ev.IsCut && ev.CutLen >= 2
                    ? IntentMonitorState.Completed
                    : IntentMonitorState.Initial;

            case IntentKind.MustBodyShield:
                return ev.BodyShieldedRegular || ev.BodyShieldedA1
                    ? IntentMonitorState.Completed
                    : IntentMonitorState.Initial;

            case IntentKind.MustWiltingPreserveThenStep:
            {
                if (ev.Walked && walkedWiltingIdx >= 0 && (prev.MaskA & (1UL << walkedWiltingIdx)) != 0UL)
                {
                    return IntentMonitorState.Completed;
                }
                return IntentMonitorState.Create(false, prev.MaskA | ev.BBlockedMask, 0UL);
            }

            case IntentKind.MustWiltingBodyHandoff:
                return ev.BodyShieldedBMask != 0UL
                    ? IntentMonitorState.Completed
                    : IntentMonitorState.Initial;

            case IntentKind.MustA1BodyHole:
            {
                if (ev.Walked && walkedA1CellIdx >= 0 && (prev.MaskB & (1UL << walkedA1CellIdx)) != 0UL)
                {
                    return IntentMonitorState.Completed;
                }
                ulong maskA = prev.MaskA;
                ulong maskB = prev.MaskB;
                if (ev.IsCut && maskA != 0UL)
                {
                    ulong remaining = maskA;
                    while (remaining != 0UL)
                    {
                        ulong lsb = remaining & (~remaining + 1UL);
                        int bitIdx = System.Numerics.BitOperations.TrailingZeroCount(lsb);
                        remaining ^= lsb;
                        if (!isA1CellStillInTrail(bitIdx))
                        {
                            maskA &= ~lsb;
                            maskB |= lsb;
                        }
                    }
                }
                maskA |= ev.A1BodyHoleMask & ~maskB;
                return IntentMonitorState.Create(false, maskA, maskB);
            }

            case IntentKind.MustA1Precollect:
            {
                ulong maskA = prev.MaskA | ev.PrecollectedA1PairsMask;
                if ((ev.TriggeredPairsMask & maskA) != 0UL)
                {
                    return IntentMonitorState.Completed;
                }
                return IntentMonitorState.Create(false, maskA, 0UL);
            }

            case IntentKind.MustLockedDoorBlock:
            case IntentKind.MustDelayedUnlock:
            {
                if (ev.Walked && walkedDoorIdx >= 0 && (prev.MaskB & (1UL << walkedDoorIdx)) != 0UL)
                {
                    return IntentMonitorState.Completed;
                }
                ulong maskB = prev.MaskB | (ev.DoorsUnlockedMask & prev.MaskA);
                ulong maskA = prev.MaskA | ev.DoorBlockedMask;
                return IntentMonitorState.Create(false, maskA, maskB);
            }

            default:
                return prev;
        }
    }

    /// <summary>
    /// 静态计算哪些食物/钥匙会被某组 A1 绽放直接埋住或静态切断通路。
    /// 对于钥匙 k，若某扇门 d 在不拿 k 的情况下不可能解锁（同组总数 - 1 &lt; RequiredCount），则把 d 视为静态阻挡。
    /// 返回 cell -> 受威胁的 A1 组位掩码（bit p）。求解器与独立重放共用同一实现。
    /// </summary>
    internal static Dictionary<Cell, ulong> ComputeA1ThreatenedResources(
        GridModel grid,
        Cell spawn,
        Cell goal,
        IReadOnlyList<List<Cell>> triggeredTargets,
        IReadOnlyList<Cell> foods,
        IReadOnlyList<KeySpec> keys,
        IReadOnlyList<DoorSpec> doors = null)
    {
        var map = new Dictionary<Cell, ulong>();
        if (grid == null || triggeredTargets == null || triggeredTargets.Count == 0)
        {
            return map;
        }
        bool hasFoods = foods != null && foods.Count > 0;
        bool hasKeys = keys != null && keys.Count > 0;
        if (!hasFoods && !hasKeys)
        {
            return map;
        }

        var emptyBlocked = new HashSet<Cell>();
        Dictionary<Cell, int> baseReach = RuleKernel.BfsStaticDistances(grid, spawn, spawn, goal, emptyBlocked);

        Dictionary<int, int> keyCounts = null;
        if (hasKeys && doors != null && doors.Count > 0)
        {
            keyCounts = new Dictionary<int, int>();
            for (int i = 0; i < keys.Count; i++)
            {
                int kid = keys[i].KeyId;
                keyCounts[kid] = (keyCounts.TryGetValue(kid, out int c) ? c : 0) + 1;
            }
        }

        int pairCount = Math.Min(triggeredTargets.Count, 31);
        for (int p = 0; p < pairCount; p++)
        {
            List<Cell> targets = triggeredTargets[p];
            if (targets == null || targets.Count == 0)
            {
                continue;
            }
            var blocked = new HashSet<Cell>(targets);
            Dictionary<Cell, int> afterReach = RuleKernel.BfsStaticDistances(grid, spawn, spawn, goal, blocked);
            ulong bit = 1UL << p;
            if (hasFoods)
            {
                for (int i = 0; i < foods.Count; i++)
                {
                    Cell f = foods[i];
                    if (baseReach.ContainsKey(f) && !afterReach.ContainsKey(f))
                    {
                        map[f] = (map.TryGetValue(f, out ulong cur) ? cur : 0UL) | bit;
                    }
                }
            }
            if (hasKeys)
            {
                for (int i = 0; i < keys.Count; i++)
                {
                    KeySpec k = keys[i];
                    Cell kc = k.Cell;
                    if (!baseReach.ContainsKey(kc))
                    {
                        continue;
                    }
                    bool threatened = !afterReach.ContainsKey(kc);
                    if (!threatened && keyCounts != null)
                    {
                        var keyBlocked = new HashSet<Cell>(blocked);
                        bool addedDoor = false;
                        int totalForId = keyCounts.TryGetValue(k.KeyId, out int cnt) ? cnt : 0;
                        for (int di = 0; di < doors.Count; di++)
                        {
                            DoorSpec d = doors[di];
                            if (d.KeyId == k.KeyId && totalForId - 1 < d.RequiredCount)
                            {
                                keyBlocked.Add(d.Cell);
                                addedDoor = true;
                            }
                        }
                        if (addedDoor)
                        {
                            Dictionary<Cell, int> keyReach = RuleKernel.BfsStaticDistances(grid, spawn, spawn, goal, keyBlocked);
                            threatened = !keyReach.ContainsKey(kc);
                        }
                    }
                    if (threatened)
                    {
                        map[kc] = (map.TryGetValue(kc, out ulong cur) ? cur : 0UL) | bit;
                    }
                }
            }
        }
        return map;
    }

    public static List<string> ListApplicableNames(RuleState state)
    {
        var list = new List<string> { "must_cut", "must_long_cut" };
        if (state == null)
        {
            return list;
        }
        bool hasRegular = state.CoverSteps.Count > 0;
        bool hasA1 = state.TriggeredSpecs.Count > 0;
        bool hasB = state.InitialWiltingList.Count > 0;
        bool hasDoor = state.DoorList.Count > 0;
        if (hasRegular || hasA1)
        {
            list.Add("must_shield");
        }
        if (hasB && (hasRegular || hasA1))
        {
            list.Add("must_b_preserve");
            list.Add("must_b_body_handoff");
        }
        if (hasA1)
        {
            list.Add("must_a1_body_hole");
            if (ComputeA1ThreatenedResources(
                    state.Grid, state.Spawn, state.Goal,
                    state.TriggeredTargets, state.InitialFoodList, state.InitialKeyList, state.DoorList).Count > 0)
            {
                list.Add("must_a1_precollect");
            }
        }
        if (hasDoor && (hasRegular || hasA1))
        {
            list.Add("must_locked_door_block");
            list.Add("must_delayed_unlock");
        }
        return list;
    }
}
