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

    /// <summary>A* 展开一步；审计开关与 BFS 保持同一规则口径。</summary>
    private bool TryAdvance(SearchState s, int di, int parentIdx, out SearchState ns)
    {
        ns = null;
        Cell headCell = _tnCell[s.TrailId];
        Cell d = Directions[di];
        Cell next = new(headCell.X + d.X, headCell.Y + d.Y);
        int body = FindInTrail(s.TrailId, next);
        RuleKernel.RuleMoveKind kind = RuleKernel.ClassifyMove(_grid, next, body >= 0,
            _tnDepth[s.TrailId], s.MaxLen, _spawn, _goal, _coverStep, s.Mechanism.Growth,
            new RuleKernel.ShieldMaskLookup(_coverIndex, s.ShieldedMask));
        if (kind == RuleKernel.RuleMoveKind.Rejected)
        {
            return false;
        }

        int nt;
        int foodMask = s.FoodMask;
        int wiltedMask = s.WiltedMask;
        int ml = s.MaxLen;

        if (kind == RuleKernel.RuleMoveKind.Body)
        {
            if (_maxCutCells >= 0)
            {
                int cut = _tnDepth[s.TrailId] - _tnDepth[body];
                if (cut > _maxCutCells)
                {
                    return false;
                }
            }
            nt = body;
        }
        else
        {
            nt = Push(s.TrailId, next);
            if (_foodIndex.TryGetValue(next, out int fi))
            {
                int bit = 1 << fi;
                if ((foodMask & bit) == 0)
                {
                    foodMask |= bit;
                    ml = RuleKernel.MaxLenAfterFood(ml, _foodLenGain);
                }
            }
            if (_wiltingIndex.TryGetValue(next, out int wi))
            {
                wiltedMask |= 1 << wi;
            }
        }

        int nextStep = s.Phase + 1;
        bool grows = RuleKernel.IsGrowthStep(nextStep, _interval);
        int phase = grows ? 0 : nextStep;
        int ng = s.Mechanism.Growth;
        int nVersion = s.Mechanism.ShieldVersion;
        ulong nShield = s.ShieldedMask;
        if (grows)
        {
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
                    }
                    cur = _tnParent[cur];
                }
            }
            for (int wi = 0; wi < _wiltingCells.Count; wi++)
            {
                if ((wiltedMask & (1 << wi)) != 0)
                {
                    continue;
                }
                Cell b = _wiltingCells[wi];
                if (_coverIndex.TryGetValue(b, out int ci)
                    && RuleKernel.IsShieldedAfterGrowth(_coverStep, b, ng))
                {
                    nShield |= 1UL << ci;
                }
            }
            nVersion = ShieldVersionOf(nShield);
        }

        Cell nHead = _tnCell[nt];
        bool isWin = nHead.Equals(_goal);
        if (!isWin && !AliveAfterMove(nt, foodMask, ml, ng, nShield))
        {
            return false;
        }

        ns = new SearchState
        {
            TrailId = nt,
            FoodMask = foodMask,
            WiltedMask = wiltedMask,
            ShieldedMask = nShield,
            Mechanism = new MechanismState(ng, nVersion),
            Phase = phase,
            MaxLen = ml,
            Parent = parentIdx,
            DirIndex = di,
        };
        return true;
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
