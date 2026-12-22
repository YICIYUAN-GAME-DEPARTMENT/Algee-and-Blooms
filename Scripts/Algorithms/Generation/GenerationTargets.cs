using System;

namespace Growth.Algorithms.Generation;

/// <summary>
/// 生成任务共用的目标步数口径：按档位区间用确定性 RNG 采样（与 RouteFirstGenerator 的 Band 上下界一致）。
/// 从 GenerationJob 抽到中立位置，现役 evolution 任务与旧生成器任务共用，避免调用旧生成器静态方法。
/// </summary>
internal static class GenerationTargets
{
    /// <summary>档位的目标步数区间（与 RouteFirstGenerator.GetBand 的 MinSteps/MaxSteps 对齐）。</summary>
    public static (int Min, int Max) StepRange(string difficulty)
    {
        return difficulty switch
        {
            "easy" => (10, 12),
            "normal" => (14, 20),
            "hard" => (20, 28),
            "expert" => (26, 38),
            _ => (14, 20),
        };
    }

    public static int SampleTargetSteps(GeneratorConfig cfg)
    {
        if (cfg.TargetSteps > 0)
        {
            return cfg.TargetSteps;
        }
        (int min, int max) = StepRange(cfg.Difficulty);
        var rng = new DeterministicRng((ulong)cfg.Seed * 0xD6E8FEB86659FD93UL + TierSalt(cfg.Difficulty));
        return min + rng.NextInt(max - min + 1);
    }

    private static ulong TierSalt(string tier)
    {
        return tier switch
        {
            "easy" => 0x1UL,
            "normal" => 0x2UL,
            "hard" => 0x3UL,
            "expert" => 0x4UL,
            _ => 0x2UL,
        };
    }
}
