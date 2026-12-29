using System;
using System.Collections.Generic;
using System.Text;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// ExactBfsSolver 的 BFS / 统一状态转移部分：存在性收尾 FinishExistence、BFS/A*/存在性共用的 TryAdvance、BFS 结果字典 MakeResult / Result。规则判定与死局口径全部委托 RuleKernel，本文件不定义规则。
/// </summary>
public partial class ExactBfsSolver : RefCounted
{
    private static ExistenceResult FinishExistence(ExistenceResult result, ulong t0)
    {
        result.ElapsedMs = (long)(Time.GetTicksMsec() - t0);
        return result;
    }

    /// <summary>A* / BFS / 存在性共用的单步转移入口（零证据分配）。</summary>
    private bool TryAdvance(SearchState s, int di, int parentIdx, out SearchState ns)
    {
        return TryAdvanceCore(s, di, parentIdx, false, out ns, out _);
    }

    /// <summary>
    /// 唯一权威单步转移实现。captureEvidence == true 时同步记录因果归因证据供 IntentMonitor 消费；
    /// 其余搜索路径传 false 保持零额外开销。
    /// </summary>
    private bool TryAdvanceCore(
        SearchState s, int di, int parentIdx, bool captureEvidence,
        out SearchState ns, out IntentStepEvidence evidence)
    {
        ns = null;
        evidence = default;
        Cell headCell = _tnCell[s.TrailId];
        Cell d = Directions[di];
        Cell next = new(headCell.X + d.X, headCell.Y + d.Y);
        int body = FindInTrail(s.TrailId, next);
        ulong prevLockedDoorsMask = ComputeLockedDoorsMask(s.KeyMask);
        var moveExtraBlocked = new RuleKernel.CombinedExtraBlockedLookup<RuleKernel.ExtraBlockedMaskLookup, RuleKernel.ExtraBlockedMaskLookup>(
            new RuleKernel.ExtraBlockedMaskLookup(_triggeredCellIndex, s.TriggeredCellsMask),
            new RuleKernel.ExtraBlockedMaskLookup(_doorCellIndex, prevLockedDoorsMask));
        RuleKernel.RuleMoveKind kind = RuleKernel.ClassifyMove(_grid, next, body >= 0,
            _tnDepth[s.TrailId], s.MaxLen, _spawn, _goal, _coverStep, s.Mechanism.Growth,
            new RuleKernel.ShieldMaskLookup(_coverIndex, s.ShieldedMask),
            moveExtraBlocked);
        if (kind == RuleKernel.RuleMoveKind.Rejected)
        {
            return false;
        }

        int nt;
        int foodMask = s.FoodMask;
        ulong wiltedMask = s.WiltedMask;
        int triggeredMask = s.TriggeredMask;
        ulong keyMask = s.KeyMask;
        ulong lockedDoorsMask = prevLockedDoorsMask;
        ulong triggeredCellsMask = s.TriggeredCellsMask;
        int ml = s.MaxLen;

        if (kind == RuleKernel.RuleMoveKind.Body)
        {
            int cut = _tnDepth[s.TrailId] - _tnDepth[body];
            if (_maxCutCells >= 0 && cut > _maxCutCells)
            {
                return false;
            }
            if (captureEvidence)
            {
                evidence.IsCut = true;
                evidence.CutLen = cut;
            }
            nt = body;
        }
        else
        {
            if (_noCutMode && _noCutCoreCells != null && !_noCutCoreCells.Contains(next))
            {
                return false;
            }
            nt = Push(s.TrailId, next);
            if (captureEvidence)
            {
                evidence.Walked = true;
                evidence.WalkedCell = next;
            }
            int prevTriggeredMask = triggeredMask;
            if (_foodIndex.TryGetValue(next, out int fi))
            {
                int bit = 1 << fi;
                if ((foodMask & bit) == 0)
                {
                    foodMask |= bit;
                    ml = RuleKernel.MaxLenAfterFood(ml, _foodLenGain);
                    if (captureEvidence && _a1ThreatenedResources.TryGetValue(next, out ulong fPairs))
                    {
                        evidence.PrecollectedA1PairsMask |= fPairs & ~(ulong)(uint)prevTriggeredMask;
                    }
                }
            }
            if (_keyCellIndex.TryGetValue(next, out int ki))
            {
                ulong kBit = 1UL << ki;
                if ((keyMask & kBit) == 0UL)
                {
                    keyMask |= kBit;
                    lockedDoorsMask = ComputeLockedDoorsMask(keyMask);
                    if (captureEvidence)
                    {
                        evidence.DoorsUnlockedMask |= prevLockedDoorsMask & ~lockedDoorsMask;
                        if (_a1ThreatenedResources.TryGetValue(next, out ulong kPairs))
                        {
                            evidence.PrecollectedA1PairsMask |= kPairs & ~(ulong)(uint)prevTriggeredMask;
                        }
                    }
                }
            }
            if (_wiltingIndex.TryGetValue(next, out int wi))
            {
                wiltedMask |= 1UL << wi;
            }
            ExpandTriggeredFromCell(next, nt, wiltedMask, lockedDoorsMask, s.Mechanism.Growth, s.ShieldedMask,
                ref triggeredMask, ref triggeredCellsMask, captureEvidence, ref evidence);
        }

        int nextStep = s.Phase + 1;
        bool grows = RuleKernel.IsGrowthStep(nextStep, _interval);
        int phase = grows ? 0 : nextStep;
        int ng = s.Mechanism.Growth;
        int nVersion = s.Mechanism.ShieldVersion;
        ulong nShield = s.ShieldedMask;
        if (grows)
        {
            int prevG = ng;
            ulong prevShield = nShield;
            ng = RuleKernel.NextGrowth(ng, _gMax);
            nShield = 0UL;
            if (_enableShield)
            {
                int cur = nt;
                while (cur >= 0)
                {
                    Cell c = _tnCell[cur];
                    if (_coverIndex.TryGetValue(c, out int ci)
                        && RuleKernel.IsShieldedAfterGrowth(_coverStep, c, ng))
                    {
                        nShield |= 1UL << ci;
                        if (captureEvidence)
                        {
                            evidence.BodyShieldedRegular = true;
                            if (_wiltingIndex.TryGetValue(c, out int bWi) && (wiltedMask & (1UL << bWi)) != 0UL)
                            {
                                evidence.BodyShieldedBMask |= 1UL << bWi;
                            }
                        }
                    }
                    cur = _tnParent[cur];
                }
            }
            for (int wi = 0; wi < _wiltingCells.Count; wi++)
            {
                if ((wiltedMask & (1UL << wi)) != 0UL)
                {
                    continue;
                }
                Cell b = _wiltingCells[wi];
                if (_coverIndex.TryGetValue(b, out int ci)
                    && RuleKernel.IsShieldedAfterGrowth(_coverStep, b, ng))
                {
                    nShield |= 1UL << ci;
                    if (captureEvidence)
                    {
                        evidence.BBlockedMask |= 1UL << wi;
                    }
                }
            }
            for (int di2 = 0; di2 < _doors.Count && di2 < 63; di2++)
            {
                if ((lockedDoorsMask & (1UL << di2)) == 0UL)
                {
                    continue;
                }
                Cell dc = _doors[di2].Cell;
                if (_coverIndex.TryGetValue(dc, out int ci)
                    && RuleKernel.IsShieldedAfterGrowth(_coverStep, dc, ng))
                {
                    nShield |= 1UL << ci;
                    if (captureEvidence)
                    {
                        evidence.DoorBlockedMask |= 1UL << di2;
                    }
                }
            }
            ExpandTriggeredFromRegularGrowth(prevG, prevShield, ng, nShield, nt, wiltedMask, lockedDoorsMask,
                ref triggeredMask, ref triggeredCellsMask, captureEvidence, ref evidence);
            nVersion = ShieldVersionOf(nShield, triggeredCellsMask, lockedDoorsMask);
        }
        else if (triggeredCellsMask != s.TriggeredCellsMask || lockedDoorsMask != prevLockedDoorsMask)
        {
            nVersion = ShieldVersionOf(nShield, triggeredCellsMask, lockedDoorsMask);
        }

        Cell nHead = _tnCell[nt];
        bool isWin = nHead.Equals(_goal);
        if (!isWin && !AliveAfterMove(nt, foodMask, ml, ng, nShield, triggeredCellsMask, keyMask))
        {
            return false;
        }

        ns = new SearchState
        {
            TrailId = nt,
            FoodMask = foodMask,
            WiltedMask = wiltedMask,
            TriggeredMask = triggeredMask,
            KeyMask = keyMask,
            ShieldedMask = nShield,
            TriggeredCellsMask = triggeredCellsMask,
            Mechanism = new MechanismState(ng, nVersion),
            Phase = phase,
            MaxLen = ml,
            Parent = parentIdx,
            DirIndex = di,
        };
        return true;
    }

    private void ExpandTriggeredFromCell(Cell seedCell, int trailId, ulong wiltedMask, ulong lockedDoorsMask, int curG, ulong curShield,
        ref int triggeredMask, ref ulong triggeredCellsMask, bool captureEvidence, ref IntentStepEvidence evidence)
    {
        if (!_triggeredPadIndex.TryGetValue(seedCell, out List<int> padIndices))
        {
            return;
        }
        Span<int> pending = stackalloc int[32];
        int head = 0;
        int tail = 0;
        for (int pi = 0; pi < padIndices.Count; pi++)
        {
            int idx = padIndices[pi];
            int bit = 1 << idx;
            if ((triggeredMask & bit) == 0)
            {
                triggeredMask |= bit;
                if (captureEvidence && idx < 31)
                {
                    evidence.TriggeredPairsMask |= 1UL << idx;
                }
                pending[tail++] = idx;
            }
        }
        if (tail > 0)
        {
            ExpandTriggeredQueue(pending, ref head, ref tail, trailId, wiltedMask, lockedDoorsMask, curG, curShield,
                ref triggeredMask, ref triggeredCellsMask, captureEvidence, ref evidence);
        }
    }

    private void ExpandTriggeredFromRegularGrowth(int prevG, ulong prevShield, int curG, ulong curShield,
        int trailId, ulong wiltedMask, ulong lockedDoorsMask, ref int triggeredMask, ref ulong triggeredCellsMask,
        bool captureEvidence, ref IntentStepEvidence evidence)
    {
        if (_triggeredSpecs.Count == 0)
        {
            return;
        }
        Span<int> pending = stackalloc int[32];
        int head = 0;
        int tail = 0;
        for (int i = 0; i < _triggeredSpecs.Count; i++)
        {
            int bit = 1 << i;
            if ((triggeredMask & bit) != 0)
            {
                continue;
            }
            Cell pad = _triggeredSpecs[i].Trigger;
            if (!_coverIndex.TryGetValue(pad, out int padCi))
            {
                continue;
            }
            bool wasRegular = RuleKernel.IsCoveredAt(_coverStep, pad, prevG) && (prevShield & (1UL << padCi)) == 0;
            bool nowRegular = RuleKernel.IsCoveredAt(_coverStep, pad, curG) && (curShield & (1UL << padCi)) == 0;
            if (!wasRegular && nowRegular)
            {
                triggeredMask |= bit;
                if (captureEvidence && i < 31)
                {
                    evidence.TriggeredPairsMask |= 1UL << i;
                }
                pending[tail++] = i;
            }
        }
        if (tail > 0)
        {
            ExpandTriggeredQueue(pending, ref head, ref tail, trailId, wiltedMask, lockedDoorsMask, curG, curShield,
                ref triggeredMask, ref triggeredCellsMask, captureEvidence, ref evidence);
        }
    }

    private void ExpandTriggeredQueue(Span<int> pending, ref int head, ref int tail, int trailId, ulong wiltedMask,
        ulong lockedDoorsMask, int curG, ulong curShield, ref int triggeredMask, ref ulong triggeredCellsMask,
        bool captureEvidence, ref IntentStepEvidence evidence)
    {
        while (head < tail)
        {
            int idx = pending[head++];
            List<Cell> targets = _triggeredTargets[idx];
            for (int ti = 0; ti < targets.Count; ti++)
            {
                Cell tc = targets[ti];
                if (_coverIndex.TryGetValue(tc, out int rci)
                    && RuleKernel.IsCoveredAt(_coverStep, tc, curG)
                    && (curShield & (1UL << rci)) == 0)
                {
                    continue;
                }
                if (!_triggeredCellIndex.TryGetValue(tc, out int tci))
                {
                    continue;
                }
                ulong tcBit = 1UL << tci;
                if ((triggeredCellsMask & tcBit) != 0)
                {
                    continue;
                }
                if (_enableShield && FindInTrail(trailId, tc) >= 0)
                {
                    if (captureEvidence)
                    {
                        evidence.BodyShieldedA1 = true;
                        evidence.A1BodyHoleMask |= tcBit;
                        if (_wiltingIndex.TryGetValue(tc, out int bWi) && (wiltedMask & (1UL << bWi)) != 0UL)
                        {
                            evidence.BodyShieldedBMask |= 1UL << bWi;
                        }
                    }
                    continue;
                }
                if (_wiltingIndex.TryGetValue(tc, out int bIdx) && (wiltedMask & (1UL << bIdx)) == 0UL)
                {
                    if (captureEvidence)
                    {
                        evidence.BBlockedMask |= 1UL << bIdx;
                    }
                    continue;
                }
                if (_doorCellIndex.TryGetValue(tc, out int dIdx) && (lockedDoorsMask & (1UL << dIdx)) != 0UL)
                {
                    if (captureEvidence)
                    {
                        evidence.DoorBlockedMask |= 1UL << dIdx;
                    }
                    continue;
                }
                triggeredCellsMask |= tcBit;
                if (_triggeredPadIndex.TryGetValue(tc, out List<int> chained))
                {
                    for (int ci = 0; ci < chained.Count; ci++)
                    {
                        int cIdx = chained[ci];
                        int cBit = 1 << cIdx;
                        if ((triggeredMask & cBit) == 0)
                        {
                            triggeredMask |= cBit;
                            if (captureEvidence && cIdx < 31)
                            {
                                evidence.TriggeredPairsMask |= 1UL << cIdx;
                            }
                            pending[tail++] = cIdx;
                        }
                    }
                }
            }
        }
    }

    private Godot.Collections.Dictionary MakeResult(List<SearchState> queue, int idx)
    {
        var dirs = new List<int>();
        int cur = idx;
        while (cur >= 0)
        {
            SearchState s = queue[cur];
            if (s.Parent >= 0)
            {
                dirs.Add(s.DirIndex);
            }
            cur = s.Parent;
        }
        dirs.Reverse();
        var route = new StringBuilder();
        foreach (int di in dirs)
        {
            route.Append(DirChars[di]);
        }
        SearchState last = queue[idx];
        return new Godot.Collections.Dictionary
        {
            { "status", "SOLVABLE" },
            { "steps", dirs.Count },
            { "route", route.ToString() },
            { "states", queue.Count },
            { "max_len", last.MaxLen },
        };
    }

    private static Godot.Collections.Dictionary Result(string status, int states, string reason)
    {
        return new Godot.Collections.Dictionary
        {
            { "status", status },
            { "states", states },
            { "reason", reason },
        };
    }
}
