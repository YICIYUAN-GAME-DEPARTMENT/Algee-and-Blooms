using System;

namespace Growth.Algorithms;

/// <summary>
/// 机关状态键：生长次数 g + shield（身体遮挡）版本。
/// RuleState 的寻路距离缓存与 ExactBfsSolver 的 StateKey / 连通性缓存共用这一相等性定义，
/// 不再各自维护一套键字段。shield 版本只需在同一实例/同一轮搜索内唯一标识“遮挡组成”：
/// RuleState 在每次生长事件递增 _shieldVersion；求解器按 shield 位图 intern 版本号（同一位图同号）。
/// 任何会让 (g, shield) 变化的状态写入都必须同时更新本键，缓存才不会跨机关状态复用。
/// </summary>
internal readonly struct MechanismState : IEquatable<MechanismState>
{
    internal readonly int Growth;
    internal readonly int ShieldVersion;

    internal MechanismState(int growth, int shieldVersion)
    {
        Growth = growth;
        ShieldVersion = shieldVersion;
    }

    public bool Equals(MechanismState other)
    {
        return Growth == other.Growth && ShieldVersion == other.ShieldVersion;
    }

    public override bool Equals(object obj) => obj is MechanismState other && Equals(other);

    public override int GetHashCode()
    {
        unchecked
        {
            return (Growth * 397) ^ ShieldVersion;
        }
    }
}
