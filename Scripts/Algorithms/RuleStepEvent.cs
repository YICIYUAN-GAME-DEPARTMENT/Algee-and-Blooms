using System.Collections.Generic;

namespace Growth.Algorithms;

/// <summary>
/// 单步规则事件的种类；枚举顺序不代表执行顺序，执行顺序由 StepOutcome.Events 的列表顺序表达。
/// 后续新增机关只追加一种事件（及对应载荷），不改变既有事件含义。
/// </summary>
internal enum RuleEventKind
{
    Moved,
    Truncated,
    FoodEaten,
    Wilted,
    TriggeredBloom,
    KeyCollected,
    Grew,
    Won,
    Deadlocked,
}

/// <summary>
/// 轻量规则事件值类型。不同事件只读取自己对应的载荷：
///   Moved / Truncated：Cell = 移动后的头部格；
///   FoodEaten：Cell = 被吃掉的食物格；
///   Wilted：Cell = 被踩凋谢的花丛格；
///   TriggeredBloom：Cell = 踩中的踏板格，AddedMechCells = 本次瞬发绽放实际占领的格列表；
///   KeyCollected：Cell = 拾取的钥匙格，AddedMechCells = 本次新解锁的门格列表（可空）；
///   Grew：AddedMechCells = 本次新增机关占格（即使空列表也代表发生了生长）；
///   Won：无载荷；
///   Deadlocked：Message = 规则内核给出的死局文案。
/// </summary>
internal readonly struct RuleEvent
{
    public readonly RuleEventKind Kind;
    public readonly Cell Cell;
    public readonly List<Cell> AddedMechCells;
    public readonly string Message;

    private RuleEvent(RuleEventKind kind, Cell cell, List<Cell> addedMechCells, string message)
    {
        Kind = kind;
        Cell = cell;
        AddedMechCells = addedMechCells;
        Message = message;
    }

    public static RuleEvent Moved(Cell cell) => new(RuleEventKind.Moved, cell, null, "");

    public static RuleEvent Truncated(Cell cell) => new(RuleEventKind.Truncated, cell, null, "");

    public static RuleEvent FoodEaten(Cell cell) => new(RuleEventKind.FoodEaten, cell, null, "");

    public static RuleEvent Wilted(Cell cell) => new(RuleEventKind.Wilted, cell, null, "");

    public static RuleEvent TriggeredBloom(Cell triggerCell, List<Cell> addedMechCells) =>
        new(RuleEventKind.TriggeredBloom, triggerCell, addedMechCells, "");

    public static RuleEvent KeyCollected(Cell keyCell, List<Cell> unlockedDoors) =>
        new(RuleEventKind.KeyCollected, keyCell, unlockedDoors, "");

    public static RuleEvent Grew(List<Cell> addedMechCells) =>
        new(RuleEventKind.Grew, Cell.Zero, addedMechCells, "");

    public static RuleEvent Won() => new(RuleEventKind.Won, Cell.Zero, null, "");

    public static RuleEvent Deadlocked(string message) =>
        new(RuleEventKind.Deadlocked, Cell.Zero, null, message ?? "");
}
