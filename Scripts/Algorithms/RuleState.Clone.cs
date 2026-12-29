using System.Collections.Generic;

namespace Growth.Algorithms;

/// <summary>
/// RuleState 的只读运行态快照属性与 CloneRuntime 深拷贝辅助（partial）。
/// 供 ExactBfsSolver.SolveAStarFromCurrent 与 RouteTimeline 使用，不修改原规则状态。
/// </summary>
public partial class RuleState
{
    internal IReadOnlySet<Cell> WiltedCellsSet => _wiltedCells;
    internal IReadOnlyDictionary<Cell, KeySpec> RemainingKeys => _remainingKeys;
    internal IReadOnlySet<Cell> Shielded => _shielded;
    internal IReadOnlySet<Cell> LockedDoorCellsReadOnly => _lockedDoorCells;
    internal int CurrentMaxLen => _maxLen;
    internal int CurrentSteps => _steps;
    internal int CurrentGrowth => _g;
    internal bool IsFinished => _finished;
    internal IReadOnlyList<Cell> MechCenters => _mechCenters;
    internal IReadOnlyList<int> MechInitialLevels => _mechInitialLevels;
    internal int MaxMechanismLevel => _maxMechanismLevel;

    /// <summary>
    /// 深拷贝当前静态配置与动态运行态，返回一个完全独立的新 RuleState（_distCache 置空重建）。
    /// </summary>
    internal RuleState CloneRuntime()
    {
        var copy = new RuleState();
        copy._grid.Origin = _grid.Origin;
        copy._grid.Width = _grid.Width;
        copy._grid.Height = _grid.Height;
        foreach (Cell c in _grid.Floor)
        {
            copy._grid.Floor.Add(c);
        }
        foreach (Cell c in _grid.Obstacles)
        {
            copy._grid.Obstacles.Add(c);
        }

        copy._spawn = _spawn;
        copy._goal = _goal;

        foreach (Cell c in _initialFoods) copy._initialFoods.Add(c);
        foreach (Cell c in _initialFoodList) copy._initialFoodList.Add(c);
        foreach (Cell c in _foods) copy._foods.Add(c);

        foreach (Cell c in _initialWiltingCells) copy._initialWiltingCells.Add(c);
        foreach (Cell c in _initialWiltingList) copy._initialWiltingList.Add(c);
        foreach (Cell c in _wiltedCells) copy._wiltedCells.Add(c);

        foreach (TriggeredBloomSpec tb in _triggeredSpecs) copy._triggeredSpecs.Add(tb);
        foreach (List<Cell> list in _triggeredTargets) copy._triggeredTargets.Add(new List<Cell>(list));
        foreach (KeyValuePair<Cell, List<int>> kv in _triggerPadIndex)
        {
            copy._triggerPadIndex[kv.Key] = new List<int>(kv.Value);
        }
        foreach (int idx in _triggeredIndices) copy._triggeredIndices.Add(idx);
        foreach (Cell c in _triggeredMechCells) copy._triggeredMechCells.Add(c);

        foreach (KeySpec k in _initialKeys) copy._initialKeys.Add(k);
        foreach (DoorSpec d in _doors) copy._doors.Add(d);
        foreach (KeyValuePair<Cell, KeySpec> kv in _remainingKeys) copy._remainingKeys[kv.Key] = kv.Value;
        foreach (KeyValuePair<int, int> kv in _collectedKeyCounts) copy._collectedKeyCounts[kv.Key] = kv.Value;
        foreach (Cell c in _lockedDoorCells) copy._lockedDoorCells.Add(c);

        foreach (Cell c in _mechCells) copy._mechCells.Add(c);
        foreach (Cell c in _shielded) copy._shielded.Add(c);
        foreach (KeyValuePair<Cell, int> kv in _coverStep) copy._coverStep[kv.Key] = kv.Value;

        foreach (Cell c in _mechCenters) copy._mechCenters.Add(c);
        foreach (int lv in _mechInitialLevels) copy._mechInitialLevels.Add(lv);
        foreach (Cell c in _trail) copy._trail.Add(c);

        copy._shieldVersion = _shieldVersion;
        copy._initialMaxLen = _initialMaxLen;
        copy._foodLenGain = _foodLenGain;
        copy._growthInterval = _growthInterval;
        copy._maxMechanismLevel = _maxMechanismLevel;
        copy._gMax = _gMax;

        copy._maxLen = _maxLen;
        copy._steps = _steps;
        copy._foodEaten = _foodEaten;
        copy._g = _g;
        copy._finished = _finished;

        copy.SuppressDeadlockChecks = SuppressDeadlockChecks;
        copy.SuppressPathCheck = SuppressPathCheck;
        copy._endOnDeadlock = _endOnDeadlock;
        copy.EnableShield = EnableShield;
        return copy;
    }
}
