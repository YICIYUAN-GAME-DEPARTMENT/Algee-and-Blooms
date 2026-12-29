using System;
using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms;

/// <summary>
/// 玩法规则唯一实现（由 GDScript LevelState 迁移）。
/// 权威规则：docs/design/功能需求文档.md §4.1–4.5。
/// 只做纯数据计算，不访问节点 / 场景 / 信号；GDScript 侧 LevelState.gd 仅作适配转发。
/// 基础规则判定（移动/截断/吃食/生长/护盾/死局/连通性）统一委托共享内核 RuleKernel；
/// 本类负责运行态存储、机关状态写入与 GDScript 既有返回契约（字段/步数/文案不变）。
/// </summary>
public partial class RuleState : RefCounted
{
    private GridModel _grid = new(Cell.Zero, 1, 1);
    private Cell _spawn = Cell.Zero;
    private Cell _goal = Cell.Zero;

    private readonly HashSet<Cell> _initialFoods = new();
    private readonly List<Cell> _initialFoodList = new();
    private readonly HashSet<Cell> _foods = new();
    private readonly HashSet<Cell> _initialWiltingCells = new();
    private readonly List<Cell> _initialWiltingList = new();
    private readonly HashSet<Cell> _wiltedCells = new();
    private readonly List<TriggeredBloomSpec> _triggeredSpecs = new();
    private readonly List<List<Cell>> _triggeredTargets = new();
    private readonly Dictionary<Cell, List<int>> _triggerPadIndex = new();
    private readonly HashSet<int> _triggeredIndices = new();
    private readonly HashSet<Cell> _triggeredMechCells = new();
    private readonly List<KeySpec> _initialKeys = new();
    private readonly List<DoorSpec> _doors = new();
    private readonly Dictionary<Cell, KeySpec> _remainingKeys = new();
    private readonly Dictionary<int, int> _collectedKeyCounts = new();
    private readonly HashSet<Cell> _lockedDoorCells = new();
    private readonly HashSet<Cell> _mechCells = new();
    private readonly HashSet<Cell> _shielded = new();
    private readonly Dictionary<Cell, int> _coverStep = new();

    private readonly List<Cell> _mechCenters = new();
    private readonly List<int> _mechInitialLevels = new();
    private readonly List<Cell> _trail = new();

    /// <summary>从 S 出发的距离缓存；key = MechanismState（生长次数 g + shield 版本，与求解器共用同一键类型）。机关/挡格不变时可复用。</summary>
    private readonly Dictionary<MechanismState, Dictionary<Cell, int>> _distCache = new();
    private int _shieldVersion;

    private int _initialMaxLen = 3;
    private int _foodLenGain = 2;
    private int _growthInterval = 6;
    private int _maxMechanismLevel = MechanicShapes.MaxLevel;
    private int _gMax;

    private int _maxLen = 3;
    private int _steps;
    private int _foodEaten;
    private int _g;
    private bool _finished;
    /// <summary>生成器随机行走时关闭"胜负/死局"判定，仅模拟移动与生长。</summary>
    internal bool SuppressDeadlockChecks;
    /// <summary>生成校验时跳过 head→E 连通性 BFS（路线剩余段本身就是通路），只保留身长达上限的检查。</summary>
    internal bool SuppressPathCheck;

    /// <summary>
    /// 死局后是否终结本局。true（默认：求解 / 生成 / 测试口径）= 判负后拒绝后续移动；
    /// false（仅表现层使用）= 判负只上报 DeadlockMsg，仍允许继续移动。
    /// </summary>
    private bool _endOnDeadlock = true;

    /// <summary>
    /// 审计开关（默认 true）。false = shield_off 反事实：生长时不记录身体遮挡的机关格。
    /// 只供求解 / 生成验证 / 测试使用，运行时永远保持默认。
    /// </summary>
    public bool EnableShield { get; set; } = true;

    /// <summary>表现层关闭「死局即终结」；死局判定与上报不变，只影响是否锁死后续移动。</summary>
    public void SetEndOnDeadlock(bool enabled)
    {
        _endOnDeadlock = enabled;
    }

    // ── 供同程序集内的求解器读取静态数据 ─────────────────────────
    internal GridModel Grid => _grid;
    internal Cell Spawn => _spawn;
    internal Cell Goal => _goal;
    internal IReadOnlyList<Cell> InitialFoodList => _initialFoodList;
    internal IReadOnlyCollection<Cell> InitialFoods => _initialFoods;
    internal IReadOnlyList<Cell> InitialWiltingList => _initialWiltingList;
    internal IReadOnlyCollection<Cell> InitialWiltingCells => _initialWiltingCells;
    internal IReadOnlyCollection<Cell> WiltedCells => _wiltedCells;
    internal IReadOnlyList<TriggeredBloomSpec> TriggeredSpecs => _triggeredSpecs;
    internal IReadOnlyList<List<Cell>> TriggeredTargets => _triggeredTargets;
    internal IReadOnlySet<int> TriggeredIndices => _triggeredIndices;
    internal IReadOnlySet<Cell> TriggeredMechCells => _triggeredMechCells;
    internal IReadOnlyList<KeySpec> InitialKeyList => _initialKeys;
    internal IReadOnlyList<DoorSpec> DoorList => _doors;
    internal IReadOnlyDictionary<Cell, int> CoverSteps => _coverStep;
    internal int InitialMaxLen => _initialMaxLen;
    internal int FoodLenGain => _foodLenGain;
    internal int GrowthInterval => _growthInterval;
    internal int GMax => _gMax;
    internal IReadOnlySet<Cell> MechCells => _mechCells;
    internal IReadOnlyList<Cell> Trail => _trail;

    public Cell Head => _trail.Count > 0 ? _trail[^1] : _spawn;

    /// <summary>
    /// 兼容入口（13 参数）：已无现役调用；保留签名并转由 LevelSpecOpsDocument 构造同一份 LevelSpec，
    /// 不在此处另写字段搬运或第二套校验。新代码应通过 LevelSpecAdapter → SetupFromSpec。
    /// </summary>
    public void Setup(
        Vector2I origin,
        Vector2I size,
        Godot.Collections.Array floorCells,
        Godot.Collections.Array obstacleCells,
        Vector2I spawn,
        Vector2I goal,
        Godot.Collections.Array foods,
        Godot.Collections.Array mechCenters,
        Godot.Collections.Array mechInitialLevels,
        int maxLen,
        int growthInterval,
        int foodLenGain,
        int mechCap)
    {
        var document = new LevelSpecOpsDocument();
        string error = document.LoadFromScene(0, "", origin, size, floorCells, obstacleCells,
            spawn, goal, foods, mechCenters, mechInitialLevels,
            maxLen, growthInterval, foodLenGain, mechCap);
        if (!string.IsNullOrEmpty(error))
        {
            GD.PushError("RuleState.Setup: " + error);
            return;
        }
        Setup(document.Spec);
    }

    /// <summary>由 GDScript 唯一的 LevelSpec 适配文档初始化；规则只读其中的 LevelSpec 静态字段。</summary>
    public bool SetupFromSpec(LevelSpecOpsDocument document)
    {
        if (document == null || !document.Loaded)
        {
            // 可预期的边界拒绝：由调用方（LevelState.setup_from_spec）上报错误，这里只返回失败。
            return false;
        }
        Setup(document.Spec);
        return true;
    }

    /// <summary>由 LevelSpec 注入静态数据（生成器 / 测试与 GDScript 适配层共用）。</summary>
    internal void Setup(LevelSpec spec)
    {
        // 复用 GridModel 与集合，避免每次候选 / 每次重放重建（ResetToSpec 依赖此行为）。
        _grid.Origin = spec.Origin;
        _grid.Width = spec.Width;
        _grid.Height = spec.Height;
        _grid.Floor.Clear();
        _grid.Obstacles.Clear();
        foreach (Cell c in spec.Floor)
        {
            _grid.Floor.Add(c);
        }
        foreach (Cell c in spec.Obstacles)
        {
            _grid.Obstacles.Add(c);
        }

        _spawn = spec.Spawn;
        _goal = spec.Goal;

        _initialFoods.Clear();
        _initialFoodList.Clear();
        foreach (Cell c in spec.Foods)
        {
            _initialFoods.Add(c);
            _initialFoodList.Add(c);
        }

        _initialWiltingCells.Clear();
        _initialWiltingList.Clear();
        if (spec.WiltingCells != null)
        {
            foreach (Cell c in spec.WiltingCells)
            {
                if (_initialWiltingCells.Add(c))
                {
                    _initialWiltingList.Add(c);
                }
            }
        }

        _triggeredSpecs.Clear();
        _triggeredTargets.Clear();
        _triggerPadIndex.Clear();
        if (spec.TriggeredBlooms != null)
        {
            for (int i = 0; i < spec.TriggeredBlooms.Count; i++)
            {
                TriggeredBloomSpec tb = spec.TriggeredBlooms[i];
                if (tb == null)
                {
                    continue;
                }
                int idx = _triggeredSpecs.Count;
                int clampedLv = Math.Clamp(tb.Level, 0, MechanicShapes.MaxLevel);
                _triggeredSpecs.Add(new TriggeredBloomSpec
                {
                    Trigger = tb.Trigger,
                    Center = tb.Center,
                    Level = clampedLv,
                });
                _triggeredTargets.Add(RuleKernel.BuildTriggeredBloomCells(_grid, _spawn, _goal, tb.Center, clampedLv));
                if (!_triggerPadIndex.TryGetValue(tb.Trigger, out List<int> list))
                {
                    list = new List<int>();
                    _triggerPadIndex[tb.Trigger] = list;
                }
                list.Add(idx);
            }
        }

        _initialKeys.Clear();
        var keyCountsById = new Dictionary<int, int>();
        var seenKeyCells = new HashSet<Cell>();
        if (spec.Keys != null)
        {
            for (int i = 0; i < spec.Keys.Count; i++)
            {
                KeySpec k = spec.Keys[i];
                if (k == null || k.Cell.Equals(_spawn) || k.Cell.Equals(_goal) || _grid.Obstacles.Contains(k.Cell))
                {
                    continue;
                }
                if (!seenKeyCells.Add(k.Cell))
                {
                    continue;
                }
                int keyId = Math.Max(0, k.KeyId);
                _initialKeys.Add(new KeySpec { Cell = k.Cell, KeyId = keyId });
                keyCountsById[keyId] = (keyCountsById.TryGetValue(keyId, out int cnt) ? cnt : 0) + 1;
            }
        }

        _doors.Clear();
        var seenDoorCells = new HashSet<Cell>();
        if (spec.Doors != null)
        {
            for (int i = 0; i < spec.Doors.Count; i++)
            {
                DoorSpec d = spec.Doors[i];
                if (d == null || d.Cell.Equals(_spawn) || d.Cell.Equals(_goal) || _grid.Obstacles.Contains(d.Cell))
                {
                    continue;
                }
                if (!seenDoorCells.Add(d.Cell))
                {
                    continue;
                }
                int keyId = Math.Max(0, d.KeyId);
                int totalForId = keyCountsById.TryGetValue(keyId, out int cnt) ? cnt : 0;
                int resolvedReq = d.RequiredCount > 0 ? d.RequiredCount : Math.Max(1, totalForId);
                _doors.Add(new DoorSpec { Cell = d.Cell, KeyId = keyId, RequiredCount = resolvedReq });
            }
        }

        _initialMaxLen = Math.Max(spec.InitialMaxLen, 1);
        _growthInterval = Math.Max(spec.GrowthInterval, 1);
        _foodLenGain = spec.FoodLenGain;
        _maxMechanismLevel = Math.Clamp(spec.MechanismCap, 0, MechanicShapes.MaxLevel);

        _mechCenters.Clear();
        foreach (Cell c in spec.MechCenters)
        {
            _mechCenters.Add(c);
        }

        _mechInitialLevels.Clear();
        _gMax = 0;
        for (int i = 0; i < _mechCenters.Count; i++)
        {
            int a = i < spec.MechInitialLevels.Count ? spec.MechInitialLevels[i] : 0;
            // 允许负初始阶段（最低 MechanicShapes.MinLevel）：负值不覆盖任何格，只作生长倒计时。
            a = Math.Clamp(a, MechanicShapes.MinLevel, _maxMechanismLevel);
            _mechInitialLevels.Add(a);
            _gMax = Math.Max(_gMax, _maxMechanismLevel - a);
        }

        _distCache.Clear();
        _shieldVersion = 0;
        BuildCoverStep();
    }

    /// <summary>重置到关卡开局（可重复调用）；返回初始占格（供表现层播"范围初建"动画）。</summary>
    public Godot.Collections.Array Start()
    {
        _trail.Clear();
        _trail.Add(_spawn);
        _maxLen = _initialMaxLen;
        _steps = 0;
        _foodEaten = 0;
        _g = 0;
        _shielded.Clear();
        _wiltedCells.Clear();
        _triggeredIndices.Clear();
        _triggeredMechCells.Clear();
        _remainingKeys.Clear();
        _collectedKeyCounts.Clear();
        _lockedDoorCells.Clear();
        _distCache.Clear();
        _shieldVersion = 0;
        _finished = false;
        _foods.Clear();
        foreach (Cell f in _initialFoods)
        {
            _foods.Add(f);
        }
        foreach (KeySpec k in _initialKeys)
        {
            _remainingKeys[k.Cell] = k;
        }
        foreach (DoorSpec d in _doors)
        {
            _lockedDoorCells.Add(d.Cell);
        }
        foreach (Cell b in _initialWiltingCells)
        {
            if (RuleKernel.IsShieldedAfterGrowth(_coverStep, b, _g))
            {
                _shielded.Add(b);
            }
        }
        foreach (Cell d in _lockedDoorCells)
        {
            if (RuleKernel.IsShieldedAfterGrowth(_coverStep, d, _g))
            {
                _shielded.Add(d);
            }
        }
        RefreshMechCells();
        return ToGodotArray(GetRegularClaimedCellsInternal());
    }

    /// <summary>复用实例：重置静态数据并回到开局（生成器每候选使用，避免反复 new）。</summary>
    internal void ResetToSpec(LevelSpec spec)
    {
        Setup(spec);
        Start();
    }

    /// <summary>一次方向输入（GDScript 适配层）：内部走 StepCore，再转 Godot 字典。</summary>
    public Godot.Collections.Dictionary Step(Vector2I dir)
    {
        StepOutcome outcome = StepCore(new Cell(dir.X, dir.Y));
        var res = new Godot.Collections.Dictionary
        {
            { "accepted", outcome.Accepted },
            { "truncated", outcome.Truncated },
            { "ate_food", outcome.AteFood },
            { "food_cell", new Vector2I(outcome.FoodCell.X, outcome.FoodCell.Y) },
            { "grew", outcome.Grew },
            { "won", outcome.Won },
            { "deadlock_msg", outcome.DeadlockMsg ?? "" },
            { "added_mech_cells", ToGodotArray(outcome.AddedMechCells ?? EmptyCellList) },
            { "trail", GetTrail() },
            { "max_len", _maxLen },
            { "steps", _steps },
            { "finished", _finished },
            { "events", ToGodotEvents(outcome.Events) },
        };
        return res;
    }

    private static readonly List<Cell> EmptyCellList = new();

    /// <summary>纯 C# 单步结果；生成器 / 求解器 / 差分测试用，不分配 Godot 对象。</summary>
    internal struct StepOutcome
    {
        /// <summary>规范结果：按因果发生顺序排列的事件流（无效/已结束为空）。</summary>
        public IReadOnlyList<RuleEvent> Events;

        // ── 旧字段兼容：全部从 Events 派生，保持原有 C# 调用方与测试语义 ──
        private bool Has(RuleEventKind kind)
        {
            if (Events == null) return false;
            for (int i = 0; i < Events.Count; i++)
            {
                if (Events[i].Kind == kind) return true;
            }
            return false;
        }

        private bool TryGet(RuleEventKind kind, out RuleEvent found)
        {
            if (Events != null)
            {
                for (int i = 0; i < Events.Count; i++)
                {
                    RuleEvent ev = Events[i];
                    if (ev.Kind == kind)
                    {
                        found = ev;
                        return true;
                    }
                }
            }
            found = default;
            return false;
        }

        public bool Accepted => Has(RuleEventKind.Moved) || Has(RuleEventKind.Truncated);
        public bool Truncated => Has(RuleEventKind.Truncated);
        public bool AteFood => Has(RuleEventKind.FoodEaten);
        public Cell FoodCell => TryGet(RuleEventKind.FoodEaten, out RuleEvent food) ? food.Cell : Cell.Zero;
        public bool Grew => Has(RuleEventKind.Grew);
        public bool Won => Has(RuleEventKind.Won);
        public string DeadlockMsg => TryGet(RuleEventKind.Deadlocked, out RuleEvent deadlock) ? deadlock.Message : "";
        public List<Cell> AddedMechCells => TryGet(RuleEventKind.Grew, out RuleEvent grow) ? grow.AddedMechCells : null;
    }

    /// <summary>
    /// 纯 C# 单步；语义与旧 Step 完全一致（先移动、后生长、再胜负 / 死局）。
    /// 2026-12-23 StepResult 事件流重构：旧实现把 Accepted / Truncated / AteFood / Grew / Won /
    /// DeadlockMsg / AddedMechCells 分别写在若干布尔分支里，Step 字典、LevelState 与表现层再逐字段读取，
    /// 新增机制容易漏接且难以表达因果顺序。现在本方法只按顺序追加 RuleEvent：
    ///   Moved 或 Truncated → FoodEaten(可选) → Grew(可选，新增格为空也发) → Won 或 Deadlocked(至多一个)。
    /// StepOutcome 旧字段已改为从同一事件流派生的只读属性；未接受 / 已结束返回空事件。
    /// </summary>
    internal StepOutcome StepCore(Cell dir)
    {
        if (_finished)
        {
            return new StepOutcome { Events = Array.Empty<RuleEvent>() };
        }

        Cell next = new Cell(Head.X + dir.X, Head.Y + dir.Y);
        MoveKind kind = ClassifyMove(next);
        if (kind == MoveKind.Rejected)
        {
            return new StepOutcome { Events = Array.Empty<RuleEvent>() };
        }

        var events = new List<RuleEvent>(4);
        if (kind == MoveKind.Body)
        {
            // 情况 B：踏入自身身体 -> 截断到该格
            int bodyIdx = _trail.IndexOf(next);
            _trail.RemoveRange(bodyIdx + 1, _trail.Count - bodyIdx - 1);
            _steps += 1;
            events.Add(RuleEvent.Truncated(next));
        }
        else
        {
            // 情况 A：可走格且身体未达硬上限
            _trail.Add(next);
            events.Add(RuleEvent.Moved(next));
            if (_foods.Remove(next))
            {
                _foodEaten += 1;
                _maxLen = RuleKernel.MaxLenAfterFood(_maxLen, _foodLenGain);
                events.Add(RuleEvent.FoodEaten(next));
            }
            if (_remainingKeys.TryGetValue(next, out KeySpec pickedKey))
            {
                _remainingKeys.Remove(next);
                int newCount = (_collectedKeyCounts.TryGetValue(pickedKey.KeyId, out int cur) ? cur : 0) + 1;
                _collectedKeyCounts[pickedKey.KeyId] = newCount;
                var unlocked = new List<Cell>();
                for (int di = 0; di < _doors.Count; di++)
                {
                    DoorSpec door = _doors[di];
                    if (door.KeyId == pickedKey.KeyId && newCount >= door.RequiredCount && _lockedDoorCells.Remove(door.Cell))
                    {
                        unlocked.Add(door.Cell);
                    }
                }
                if (unlocked.Count > 0)
                {
                    _shieldVersion++;
                }
                events.Add(RuleEvent.KeyCollected(next, unlocked));
            }
            if (_initialWiltingCells.Contains(next) && _wiltedCells.Add(next))
            {
                events.Add(RuleEvent.Wilted(next));
            }
            TriggerPadsFromCell(next, events);
            _steps += 1;
        }

        if (RuleKernel.IsGrowthStep(_steps, _growthInterval))
        {
            List<Cell> grewAdded = Grow();
            events.Add(RuleEvent.Grew(grewAdded));
            TriggerPadsFromCells(grewAdded, events);
        }
        if (Head.Equals(_goal))
        {
            events.Add(RuleEvent.Won());
            _finished = true;
        }
        else if (!SuppressDeadlockChecks)
        {
            string deadlock = CheckDeadlock();
            if (deadlock.Length > 0)
            {
                events.Add(RuleEvent.Deadlocked(deadlock));
                if (_endOnDeadlock)
                {
                    _finished = true;
                }
            }
        }
        return new StepOutcome { Events = events };
    }

    internal enum MoveKind
    {
        Rejected,
        Body,
        Walk,
    }

    /// <summary>不改变状态地判定一步的结果类型（生成器随机行走使用）。</summary>
    internal MoveKind ClassifyMove(Cell next)
    {
        var extraBlocked = new RuleKernel.CombinedExtraBlockedLookup<RuleKernel.ExtraBlockedSetLookup, RuleKernel.ExtraBlockedSetLookup>(
            new RuleKernel.ExtraBlockedSetLookup(_triggeredMechCells),
            new RuleKernel.ExtraBlockedSetLookup(_lockedDoorCells));
        RuleKernel.RuleMoveKind kind = RuleKernel.ClassifyMove(_grid, next, _trail.Contains(next),
            _trail.Count, _maxLen, _spawn, _goal, _coverStep, _g,
            new RuleKernel.ShieldSetLookup(_shielded),
            extraBlocked);
        return kind switch
        {
            RuleKernel.RuleMoveKind.Body => MoveKind.Body,
            RuleKernel.RuleMoveKind.Walk => MoveKind.Walk,
            _ => MoveKind.Rejected,
        };
    }

    /// <summary>当前机关实际占格（= 常规周期生长花占格 ∪ 已触发的 A1 永久占格）。</summary>
    public Godot.Collections.Array GetClaimedCells()
    {
        return ToGodotArray(GetClaimedCellsInternal());
    }

    /// <summary>当前常规周期生长花的实际占格（供 MechanismCells 层独立渲染）。</summary>
    public Godot.Collections.Array GetRegularClaimedCells()
    {
        return ToGodotArray(GetRegularClaimedCellsInternal());
    }

    /// <summary>当前已触发的机关 A1 实际占格（供 TriggeredBloomCells 层独立渲染）。</summary>
    public Godot.Collections.Array GetTriggeredClaimedCells()
    {
        return ToGodotArray(_triggeredMechCells);
    }

    /// <summary>未来还将覆盖但暂未轮到下次生长的地板格（coverStep > _g + 1，或被未凋谢花丛/锁门压住的覆盖格，排除已占格）。</summary>
    public Godot.Collections.Array GetFutureRangeCells()
    {
        var outCells = new List<Cell>();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (!_mechCells.Contains(kv.Key) && (kv.Value > _g + 1 || IsUnwiltedBloom(kv.Key) || _lockedDoorCells.Contains(kv.Key)))
            {
                outCells.Add(kv.Key);
            }
        }
        return ToGodotArray(outCells);
    }

    /// <summary>下次生长即刻占领的地板格（coverStep == _g + 1，以及已腾空的被遮挡格；排除未凋谢花丛与未解锁门）。</summary>
    public Godot.Collections.Array GetNextGrowthCells()
    {
        var outSet = new HashSet<Cell>();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (kv.Value == _g + 1 && !_mechCells.Contains(kv.Key) && !IsUnwiltedBloom(kv.Key) && !_lockedDoorCells.Contains(kv.Key))
            {
                outSet.Add(kv.Key);
            }
        }
        foreach (Cell c in _shielded)
        {
            if (!_mechCells.Contains(c) && !IsUnwiltedBloom(c) && !_lockedDoorCells.Contains(c))
            {
                outSet.Add(c);
            }
        }
        return ToGodotArray(outSet);
    }

    public Godot.Collections.Array GetTrail()
    {
        return ToGodotArray(_trail);
    }

    /// <summary>死局检查；返回空串表示仍可继续（胜利由调用方优先处理）。</summary>
    public string CheckDeadlock()
    {
        bool isFinished = _finished;
        bool headIsGoal = Head.Equals(_goal);
        bool hasPath = true;
        bool goalWithinReach = false;
        bool foodWithinReach = false;
        if (!isFinished && !headIsGoal)
        {
            var shieldLookup = new RuleKernel.ShieldSetLookup(_shielded);
            var triggeredLookup = new RuleKernel.ExtraBlockedSetLookup(_triggeredMechCells);
            if (_doors.Count == 0)
            {
                if (!SuppressPathCheck)
                {
                    hasPath = RuleKernel.HasPath(_grid, Head, _goal, _spawn, _goal, _coverStep, _g,
                        shieldLookup, triggeredLookup);
                }
                if (hasPath && _trail.Count >= _maxLen)
                {
                    var distKey = new MechanismState(_g, _shieldVersion);
                    if (!_distCache.TryGetValue(distKey, out Dictionary<Cell, int> dist))
                    {
                        dist = RuleKernel.BfsDistances(_grid, _spawn, _spawn, _goal, _coverStep, _g,
                            shieldLookup, triggeredLookup);
                        _distCache[distKey] = dist;
                    }
                    int reach = RuleKernel.ReachLimit(_maxLen);
                    goalWithinReach = RuleKernel.WithinReach(dist, _goal, reach);
                    if (!goalWithinReach)
                    {
                        foreach (Cell f in _foods)
                        {
                            if (RuleKernel.WithinReach(dist, f, reach))
                            {
                                foodWithinReach = true;
                                break;
                            }
                        }
                    }
                }
            }
            else
            {
                var remainingKeyList = new List<KeySpec>(_remainingKeys.Values);
                if (!SuppressPathCheck)
                {
                    hasPath = RuleKernel.HasPathWithKeyClosure(_grid, Head, _goal, _spawn, _goal, _coverStep, _g,
                        shieldLookup, triggeredLookup, remainingKeyList, _doors, _collectedKeyCounts);
                }
                if (hasPath && _trail.Count >= _maxLen)
                {
                    var remainingFoodList = new List<Cell>(_foods);
                    goalWithinReach = RuleKernel.CanReachGoalOrFoodWithKeyClosure(_grid, _spawn, _goal, _coverStep, _g,
                        shieldLookup, triggeredLookup, _maxLen, remainingFoodList, remainingKeyList, _doors, _collectedKeyCounts);
                }
            }
        }
        RuleKernel.DeadlockKind kind = RuleKernel.EvaluateDeadlock(
            isFinished, headIsGoal, !SuppressPathCheck, hasPath, _trail.Count, _maxLen,
            goalWithinReach, foodWithinReach);
        return RuleKernel.DeadlockMessage(kind);
    }

    public int GetRemainingSteps()
    {
        return Math.Max(_maxLen - _trail.Count, 0);
    }

    public int GetGrowthCountdown()
    {
        return _growthInterval - (_steps % _growthInterval);
    }

    public int GetMaxMechLevel()
    {
        if (_mechInitialLevels.Count == 0)
        {
            return 0;
        }
        int lv = int.MinValue;
        foreach (int a in _mechInitialLevels)
        {
            lv = Math.Max(lv, Math.Min(a + _g, _maxMechanismLevel));
        }
        return lv;
    }

    /// <summary>各机关当前阶段（按中心顺序；负值表示尚未激活）。</summary>
    public Godot.Collections.Array GetMechLevels()
    {
        var levels = new Godot.Collections.Array();
        foreach (int a in _mechInitialLevels)
        {
            levels.Add(Math.Min(a + _g, _maxMechanismLevel));
        }
        return levels;
    }

    public bool HasMechanisms()
    {
        return _mechCenters.Count > 0;
    }

    public int GetMaxLen()
    {
        return _maxLen;
    }

    public int GetSteps()
    {
        return _steps;
    }

    public bool GetFinished()
    {
        return _finished;
    }

    public int GetFoodLenGain()
    {
        return _foodLenGain;
    }

    public int GetFoodEaten()
    {
        return _foodEaten;
    }

    /// <summary>行走中补一片花瓣（相位排花）；直接生效，不需要整条重放。</summary>
    internal bool AddFood(Cell cell)
    {
        if (_initialFoods.Contains(cell))
        {
            return false;
        }
        _initialFoods.Add(cell);
        _initialFoodList.Add(cell);
        _foods.Add(cell);
        return true;
    }

    /// <summary>当前生长次数（封顶 gMax）；供指标 / 枚举器读取。</summary>
    internal int GrowthCount => _g;

    /// <summary>当前剩余食物（已吃掉的不在集合内）。</summary>
    internal IReadOnlyCollection<Cell> RemainingFoods => _foods;

    /// <summary>按 InitialFoodList 下标判断是否已吃（审计 / 路线校验用）。</summary>
    internal bool HasEatenInitialFood(int index)
    {
        return index >= 0 && index < _initialFoodList.Count && !_foods.Contains(_initialFoodList[index]);
    }

    /// <summary>导出为 LevelSpec（反事实克隆 / 路线重放用）。</summary>
    internal LevelSpec ToSpec()
    {
        var spec = new LevelSpec
        {
            Origin = _grid.Origin,
            Width = _grid.Width,
            Height = _grid.Height,
            Spawn = _spawn,
            Goal = _goal,
            InitialMaxLen = _initialMaxLen,
            FoodLenGain = _foodLenGain,
            GrowthInterval = _growthInterval,
            MechanismCap = _maxMechanismLevel,
        };
        spec.Floor.AddRange(_grid.Floor);
        spec.Obstacles.AddRange(_grid.Obstacles);
        spec.Foods.AddRange(_initialFoodList);
        spec.MechCenters.AddRange(_mechCenters);
        spec.MechInitialLevels.AddRange(_mechInitialLevels);
        spec.WiltingCells.AddRange(_initialWiltingList);
        foreach (TriggeredBloomSpec tb in _triggeredSpecs)
        {
            spec.TriggeredBlooms.Add(new TriggeredBloomSpec
            {
                Trigger = tb.Trigger,
                Center = tb.Center,
                Level = tb.Level,
            });
        }
        foreach (KeySpec k in _initialKeys)
        {
            spec.Keys.Add(new KeySpec { Cell = k.Cell, KeyId = k.KeyId });
        }
        foreach (DoorSpec d in _doors)
        {
            spec.Doors.Add(new DoorSpec { Cell = d.Cell, KeyId = d.KeyId, RequiredCount = d.RequiredCount });
        }
        return spec;
    }

    /// <summary>当前被身体遮挡的机关格（生长时跳过、之后补占）。</summary>
    internal IReadOnlyCollection<Cell> ShieldedCells => _shielded;

    /// <summary>当前仍处于锁定状态的门格（供代理 / 诊断无分配读取）。</summary>
    internal IReadOnlyCollection<Cell> LockedDoorCells => _lockedDoorCells;

    /// <summary>运行态快照（有界枚举 / 差分测试用）；静态数据（地板 / 机关 / 食物）不在快照内。</summary>
    internal sealed class RuleSnapshot
    {
        internal List<Cell> Trail;
        internal HashSet<Cell> Foods;
        internal HashSet<Cell> WiltedCells;
        internal HashSet<int> TriggeredIndices;
        internal HashSet<Cell> TriggeredMechCells;
        internal Dictionary<Cell, KeySpec> RemainingKeys;
        internal Dictionary<int, int> CollectedKeyCounts;
        internal HashSet<Cell> LockedDoorCells;
        internal HashSet<Cell> Shielded;
        internal HashSet<Cell> MechCells;
        internal int ShieldVersion;
        internal int MaxLen;
        internal int Steps;
        internal int FoodEaten;
        internal int G;
        internal bool Finished;
    }

    internal RuleSnapshot CaptureState()
    {
        return new RuleSnapshot
        {
            Trail = new List<Cell>(_trail),
            Foods = new HashSet<Cell>(_foods),
            WiltedCells = new HashSet<Cell>(_wiltedCells),
            TriggeredIndices = new HashSet<int>(_triggeredIndices),
            TriggeredMechCells = new HashSet<Cell>(_triggeredMechCells),
            RemainingKeys = new Dictionary<Cell, KeySpec>(_remainingKeys),
            CollectedKeyCounts = new Dictionary<int, int>(_collectedKeyCounts),
            LockedDoorCells = new HashSet<Cell>(_lockedDoorCells),
            Shielded = new HashSet<Cell>(_shielded),
            MechCells = new HashSet<Cell>(_mechCells),
            ShieldVersion = _shieldVersion,
            MaxLen = _maxLen,
            Steps = _steps,
            FoodEaten = _foodEaten,
            G = _g,
            Finished = _finished,
        };
    }

    internal void RestoreState(RuleSnapshot snapshot)
    {
        _trail.Clear();
        _trail.AddRange(snapshot.Trail);
        _foods.Clear();
        foreach (Cell c in snapshot.Foods)
        {
            _foods.Add(c);
        }
        _wiltedCells.Clear();
        if (snapshot.WiltedCells != null)
        {
            foreach (Cell c in snapshot.WiltedCells)
            {
                _wiltedCells.Add(c);
            }
        }
        _triggeredIndices.Clear();
        if (snapshot.TriggeredIndices != null)
        {
            foreach (int idx in snapshot.TriggeredIndices)
            {
                _triggeredIndices.Add(idx);
            }
        }
        _triggeredMechCells.Clear();
        if (snapshot.TriggeredMechCells != null)
        {
            foreach (Cell c in snapshot.TriggeredMechCells)
            {
                _triggeredMechCells.Add(c);
            }
        }
        _remainingKeys.Clear();
        if (snapshot.RemainingKeys != null)
        {
            foreach (KeyValuePair<Cell, KeySpec> kv in snapshot.RemainingKeys)
            {
                _remainingKeys[kv.Key] = kv.Value;
            }
        }
        _collectedKeyCounts.Clear();
        if (snapshot.CollectedKeyCounts != null)
        {
            foreach (KeyValuePair<int, int> kv in snapshot.CollectedKeyCounts)
            {
                _collectedKeyCounts[kv.Key] = kv.Value;
            }
        }
        _lockedDoorCells.Clear();
        if (snapshot.LockedDoorCells != null)
        {
            foreach (Cell c in snapshot.LockedDoorCells)
            {
                _lockedDoorCells.Add(c);
            }
        }
        _shielded.Clear();
        foreach (Cell c in snapshot.Shielded)
        {
            _shielded.Add(c);
        }
        _mechCells.Clear();
        foreach (Cell c in snapshot.MechCells)
        {
            _mechCells.Add(c);
        }
        _shieldVersion = snapshot.ShieldVersion;
        _maxLen = snapshot.MaxLen;
        _steps = snapshot.Steps;
        _foodEaten = snapshot.FoodEaten;
        _g = snapshot.G;
        _finished = snapshot.Finished;
        _distCache.Clear();
    }

    // ── 机关：覆盖时刻表 ─────────────────────────────────────────
    private void BuildCoverStep()
    {
        RuleKernel.BuildCoverSchedule(_grid, _spawn, _goal, _mechCenters, _mechInitialLevels,
            _maxMechanismLevel, _gMax, _coverStep);
    }

    /// <summary>边沿触发单格踏板并展开确定性连锁（玩家踩踏或花藤新覆盖到未触发踏板时调用）。</summary>
    private void TriggerPadsFromCell(Cell seedCell, List<RuleEvent> events)
    {
        if (!_triggerPadIndex.TryGetValue(seedCell, out List<int> padIndices))
        {
            return;
        }
        var queue = new Queue<int>();
        for (int i = 0; i < padIndices.Count; i++)
        {
            int idx = padIndices[i];
            if (_triggeredIndices.Add(idx))
            {
                queue.Enqueue(idx);
            }
        }
        TriggerPadsChain(queue, events);
    }

    /// <summary>常规生长新增占格若覆盖到未触发踏板，按边沿触发规则展开连锁。</summary>
    private void TriggerPadsFromCells(List<Cell> seedCells, List<RuleEvent> events)
    {
        if (seedCells == null || seedCells.Count == 0 || _triggerPadIndex.Count == 0)
        {
            return;
        }
        var queue = new Queue<int>();
        for (int i = 0; i < seedCells.Count; i++)
        {
            if (!_triggerPadIndex.TryGetValue(seedCells[i], out List<int> padIndices))
            {
                continue;
            }
            for (int pi = 0; pi < padIndices.Count; pi++)
            {
                int idx = padIndices[pi];
                if (_triggeredIndices.Add(idx))
                {
                    queue.Enqueue(idx);
                }
            }
        }
        TriggerPadsChain(queue, events);
    }

    private void TriggerPadsChain(Queue<int> queue, List<RuleEvent> events)
    {
        while (queue.Count > 0)
        {
            int idx = queue.Dequeue();
            var added = new List<Cell>();
            List<Cell> targets = _triggeredTargets[idx];
            for (int ti = 0; ti < targets.Count; ti++)
            {
                Cell tc = targets[ti];
                if (_mechCells.Contains(tc) || _triggeredMechCells.Contains(tc))
                {
                    continue;
                }
                if (EnableShield && _trail.Contains(tc))
                {
                    continue;
                }
                if (IsUnwiltedBloom(tc) || _lockedDoorCells.Contains(tc))
                {
                    continue;
                }
                _triggeredMechCells.Add(tc);
                _mechCells.Add(tc);
                added.Add(tc);
                if (_triggerPadIndex.TryGetValue(tc, out List<int> chained))
                {
                    for (int ci = 0; ci < chained.Count; ci++)
                    {
                        int cIdx = chained[ci];
                        if (_triggeredIndices.Add(cIdx))
                        {
                            queue.Enqueue(cIdx);
                        }
                    }
                }
            }
            if (added.Count > 0)
            {
                _shieldVersion++;
            }
            events.Add(RuleEvent.TriggeredBloom(_triggeredSpecs[idx].Trigger, added));
        }
    }

    private List<Cell> GetRegularClaimedCellsInternal()
    {
        var outCells = new List<Cell>();
        foreach (KeyValuePair<Cell, int> kv in _coverStep)
        {
            if (RuleKernel.IsCoveredAt(_coverStep, kv.Key, _g) && !_shielded.Contains(kv.Key))
            {
                outCells.Add(kv.Key);
            }
        }
        return outCells;
    }

    private List<Cell> GetClaimedCellsInternal()
    {
        var outCells = GetRegularClaimedCellsInternal();
        var seen = new HashSet<Cell>(outCells);
        foreach (Cell tc in _triggeredMechCells)
        {
            if (seen.Add(tc))
            {
                outCells.Add(tc);
            }
        }
        return outCells;
    }

    /// <summary>生长一次：阶段 +1（封顶），重算被身体挡住的格；返回本次常规花新增占格。</summary>
    private List<Cell> Grow()
    {
        var before = new HashSet<Cell>(GetRegularClaimedCellsInternal());
        _g = RuleKernel.NextGrowth(_g, _gMax);
        _shieldVersion++;
        _shielded.Clear();
        if (EnableShield)
        {
            foreach (Cell c in _trail)
            {
                if (RuleKernel.IsShieldedAfterGrowth(_coverStep, c, _g))
                {
                    _shielded.Add(c);
                }
            }
        }
        foreach (Cell b in _initialWiltingCells)
        {
            if (!_wiltedCells.Contains(b) && RuleKernel.IsShieldedAfterGrowth(_coverStep, b, _g))
            {
                _shielded.Add(b);
            }
        }
        foreach (Cell d in _lockedDoorCells)
        {
            if (RuleKernel.IsShieldedAfterGrowth(_coverStep, d, _g))
            {
                _shielded.Add(d);
            }
        }
        RefreshMechCells();

        var added = new List<Cell>();
        foreach (Cell c in GetRegularClaimedCellsInternal())
        {
            if (!before.Contains(c))
            {
                added.Add(c);
            }
        }
        return added;
    }

    private void RefreshMechCells()
    {
        _mechCells.Clear();
        foreach (Cell c in GetClaimedCellsInternal())
        {
            if (_grid.InBounds(c))
            {
                _mechCells.Add(c);
            }
        }
    }

    private static Godot.Collections.Array ToGodotArray(IEnumerable<Cell> cells)
    {
        var arr = new Godot.Collections.Array();
        foreach (Cell c in cells)
        {
            arr.Add(new Vector2I(c.X, c.Y));
        }
        return arr;
    }

    /// <summary>GDScript 边界：每个事件一个 Dictionary；kind 使用稳定 snake_case，载荷只带该事件自己的数据。</summary>
    private static Godot.Collections.Array ToGodotEvents(IReadOnlyList<RuleEvent> events)
    {
        var arr = new Godot.Collections.Array();
        if (events == null)
        {
            return arr;
        }
        foreach (RuleEvent ev in events)
        {
            var item = new Godot.Collections.Dictionary
            {
                { "kind", RuleEventKindName(ev.Kind) },
            };
            switch (ev.Kind)
            {
                case RuleEventKind.Moved:
                case RuleEventKind.Truncated:
                case RuleEventKind.FoodEaten:
                case RuleEventKind.Wilted:
                    item["cell"] = new Vector2I(ev.Cell.X, ev.Cell.Y);
                    break;
                case RuleEventKind.TriggeredBloom:
                    item["cell"] = new Vector2I(ev.Cell.X, ev.Cell.Y);
                    item["added_mech_cells"] = ToGodotArray(ev.AddedMechCells ?? EmptyCellList);
                    break;
                case RuleEventKind.KeyCollected:
                    item["cell"] = new Vector2I(ev.Cell.X, ev.Cell.Y);
                    item["unlocked_doors"] = ToGodotArray(ev.AddedMechCells ?? EmptyCellList);
                    break;
                case RuleEventKind.Grew:
                    item["added_mech_cells"] = ToGodotArray(ev.AddedMechCells ?? EmptyCellList);
                    break;
                case RuleEventKind.Deadlocked:
                    item["message"] = ev.Message ?? "";
                    break;
            }
            arr.Add(item);
        }
        return arr;
    }

    private bool IsUnwiltedBloom(Cell cell)
    {
        return _initialWiltingCells.Contains(cell) && !_wiltedCells.Contains(cell);
    }

    /// <summary>已凋谢的 B 格列表（供表现层同步或测试读取）。</summary>
    public Godot.Collections.Array GetWiltedCells()
    {
        return ToGodotArray(_wiltedCells);
    }

    /// <summary>第 index 组 A1 是否已触发（无组数上限）。</summary>
    public bool IsTriggeredIndex(int index)
    {
        return _triggeredIndices.Contains(index);
    }

    /// <summary>兼容旧接口：前 31 组已触发 A1 的位掩码。</summary>
    public int GetTriggeredMask()
    {
        int mask = 0;
        foreach (int idx in _triggeredIndices)
        {
            if (idx >= 0 && idx < 31)
            {
                mask |= 1 << idx;
            }
        }
        return mask;
    }

    /// <summary>第 index 组 A1 的有效绽放预览格（地板内且非障碍/S/E）。</summary>
    public Godot.Collections.Array GetTriggeredPreviewCells(int index)
    {
        if (index < 0 || index >= _triggeredTargets.Count)
        {
            return new Godot.Collections.Array();
        }
        return ToGodotArray(_triggeredTargets[index]);
    }

    /// <summary>指定 key_id 当前已拾取的钥匙数量。</summary>
    public int GetCollectedKeyCount(int keyId)
    {
        return _collectedKeyCounts.TryGetValue(keyId, out int cnt) ? cnt : 0;
    }

    /// <summary>第 index 扇门解析后的开门所需钥匙数量（0 已被解析为该组钥匙总数）。</summary>
    public int GetDoorRequiredCount(int index)
    {
        if (index < 0 || index >= _doors.Count)
        {
            return 1;
        }
        return _doors[index].RequiredCount;
    }

    /// <summary>第 index 扇门当前是否已解锁。</summary>
    public bool IsDoorUnlocked(int index)
    {
        if (index < 0 || index >= _doors.Count)
        {
            return true;
        }
        return !_lockedDoorCells.Contains(_doors[index].Cell);
    }

    /// <summary>当前仍处于锁定状态的门格列表。</summary>
    public Godot.Collections.Array GetLockedDoorCells()
    {
        return ToGodotArray(_lockedDoorCells);
    }

    private static string RuleEventKindName(RuleEventKind kind)
    {
        return kind switch
        {
            RuleEventKind.Moved => "moved",
            RuleEventKind.Truncated => "truncated",
            RuleEventKind.FoodEaten => "food_eaten",
            RuleEventKind.Wilted => "wilted",
            RuleEventKind.TriggeredBloom => "triggered_bloom",
            RuleEventKind.KeyCollected => "key_collected",
            RuleEventKind.Grew => "grew",
            RuleEventKind.Won => "won",
            RuleEventKind.Deadlocked => "deadlocked",
            _ => "unknown",
        };
    }

    // ══════════════════════════════════════════════════════════════════
    // 重构说明（2026-12-22 · 消除 RuleState 与 ExactBfsSolver 的基础规则重复）
    //
    // 旧实现（已由共享内核 RuleKernel 取代，以下为口径存档，不再保留可执行副本）：
    //   • ClassifyMove：内联「越界 → Rejected；_trail.Contains → Body；
    //     _grid.IsBlocked(next, _mechCells) → Rejected；_trail.Count >= _maxLen → Rejected；否则 Walk」。
    //   • StepCore：内联 _steps > 0 && _steps % _growthInterval == 0 触发 Grow()；
    //     吃食 _maxLen += _foodLenGain。
    //   • Grow() 护盾：foreach (Cell c in _trail) if (GetCoverStep(c) <= _g) _shielded.Add(c);
    //     以及 _g = Math.Min(_g + 1, _gMax)；GetClaimedCellsInternal 用 kv.Value <= _g && !_shielded。
    //   • BuildCoverStep / MechCoverStep：按 (y,x) 顺序遍历地板格，取各中心
    //     Math.Max(0, MechanicShapes.CoverLevel(c - center) - initialLevel) 的最小值（≤ gMax 才记录）。
    //   • CheckDeadlock：if (_finished || Head.Equals(_goal)) return "";
    //     if (!SuppressPathCheck && !_grid.HasPath(Head, _goal, _mechCells)) return "无路可走… 重开吧";
    //     if (_trail.Count < _maxLen) return ""; 否则以 (g, _shieldVersion) 缓存
    //     _grid.BfsDistMap(_spawn, _mechCells)，判断 E / 任一食物距离 ≤ _maxLen - 1；
    //     都不在则返回 "管道不够长啊… 摘不到蓝花也捡不到花瓣"。
    //
    // 为什么取代：RuleState 是玩法规则权威，但 ExactBfsSolver 曾逐条复制了同一套
    // 移动/截断/吃食/生长/护盾/死局规则（Blocked、AliveAfterMove、BfsRegion、BfsDist 以及
    // Solve() 内联的整段状态转移），两边各自演化出现过口径细微差别（头部被机关占用时的通路判断、
    // shield 重算等）。现在统一调用 RuleKernel 的同一组纯函数：
    //   RuleKernel.ClassifyMove / IsBlocked / MaxLenAfterFood / IsGrowthStep / NextGrowth /
    //   IsShieldedAfterGrowth / EvaluateDeadlock / HasPath / BfsDistances / BfsRegion /
    //   BuildCoverSchedule；缓存键统一为 MechanismState（g + shield 版本）。
    // RuleState 仍负责状态存储与 GDScript 可见结果（字典字段、文案、步数、生长/死局终结等不变）；
    // 求解器只保留自己的搜索表示与缓存，不再定义第二份规则。
    // 旧 GDScript 规则副本（如 GridSystem.gd 的历史判定）按用户要求原样保留、不接入现役流程。
    // ══════════════════════════════════════════════════════════════════
    //
    // ══════════════════════════════════════════════════════════════════
    // 重构说明（2026-12-23 · StepResult 从并行布尔字段改为有序规则事件流）
    //
    // 旧 StepOutcome 字段布局（已替换为 Events + 从事件流派生的只读属性）：
    //   internal struct StepOutcome
    //   {
    //       public bool Accepted;
    //       public bool Truncated;
    //       public bool AteFood;
    //       public Cell FoodCell;
    //       public bool Grew;
    //       public bool Won;
    //       public string DeadlockMsg;
    //       public List<Cell> AddedMechCells;
    //   }
    //
    // 旧 StepCore 主体（行为存档；现役由 RuleStepEvent.cs 的 RuleEventKind / RuleEvent 与下方 StepCore 事件流取代）：
    //   internal StepOutcome StepCore(Cell dir)
    //   {
    //       var outcome = new StepOutcome
    //       {
    //           FoodCell = Cell.Zero,
    //           DeadlockMsg = "",
    //           AddedMechCells = null,
    //       };
    //       if (_finished)
    //       {
    //           return outcome;
    //       }
    //       Cell next = new Cell(Head.X + dir.X, Head.Y + dir.Y);
    //       MoveKind kind = ClassifyMove(next);
    //       if (kind == MoveKind.Body)
    //       {
    //           // 情况 B：踏入自身身体 -> 截断到该格
    //           int bodyIdx = _trail.IndexOf(next);
    //           _trail.RemoveRange(bodyIdx + 1, _trail.Count - bodyIdx - 1);
    //           _steps += 1;
    //           outcome.Accepted = true;
    //           outcome.Truncated = true;
    //       }
    //       else if (kind == MoveKind.Walk)
    //       {
    //           // 情况 A：可走格且身体未达硬上限
    //           _trail.Add(next);
    //           if (_foods.Remove(next))
    //           {
    //               _foodEaten += 1;
    //               _maxLen = RuleKernel.MaxLenAfterFood(_maxLen, _foodLenGain);
    //               outcome.AteFood = true;
    //               outcome.FoodCell = next;
    //           }
    //           _steps += 1;
    //           outcome.Accepted = true;
    //       }
    //       if (outcome.Accepted)
    //       {
    //           if (RuleKernel.IsGrowthStep(_steps, _growthInterval))
    //           {
    //               outcome.Grew = true;
    //               outcome.AddedMechCells = Grow();
    //           }
    //           if (Head.Equals(_goal))
    //           {
    //               outcome.Won = true;
    //               _finished = true;
    //           }
    //           else if (!SuppressDeadlockChecks)
    //           {
    //               outcome.DeadlockMsg = CheckDeadlock();
    //               if (outcome.DeadlockMsg.Length > 0 && _endOnDeadlock)
    //               {
    //                   _finished = true;
    //               }
    //           }
    //       }
    //       return outcome;
    //   }
    //
    // 为什么改为事件流：旧实现的 Accepted / Truncated / AteFood / Grew / Won / DeadlockMsg 是彼此独立的
    // 布尔与字段，Step 字典、LevelState.StepResult 与 Level._step 又各自按这些字段分支；同一事实存在多处
    // 真相，新增机制时需同时改 StepOutcome、StepCore、Step 字典、GDScript 适配与表现层，且无法表达
    // 「先移动 → 吃食 → 生长 → 胜负判定」的因果顺序（旧 Level._step 的吃食信号甚至先于 player_moved）。
    // 现役对应：RuleEventKind / RuleEvent（Scripts/Algorithms/RuleStepEvent.cs）定义事件与载荷；
    // StepCore 只按顺序追加 Moved|Truncated → FoodEaten(可选) → Grew(可选，空新增格也发) → Won|Deadlocked(至多一个)；
    // StepOutcome 旧字段保留为从 Events 派生的只读属性；RuleState.Step 的字典保留旧 12 字段并追加 events 数组，
    // 由 LevelState 映射为具名 StepEvent 枚举，Level._step 只按事件顺序消费。未接受 / 已结束仍返回空事件。
    // ══════════════════════════════════════════════════════════════════
}
