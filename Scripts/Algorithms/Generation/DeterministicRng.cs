using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

/// <summary>确定性 RNG（xorshift64*），保证同一 seed 跨平台/跨进程结果一致。</summary>
public sealed class DeterministicRng
{
    private ulong _state;

    public DeterministicRng(ulong seed)
    {
        _state = seed == 0 ? 0x9E3779B97F4A7C15UL : seed;
    }

    public ulong NextU64()
    {
        _state ^= _state >> 12;
        _state ^= _state << 25;
        _state ^= _state >> 27;
        return _state * 2685821657736338717UL;
    }

    public int NextInt(int maxExclusive)
    {
        return maxExclusive <= 0 ? 0 : (int)(NextU64() % (ulong)maxExclusive);
    }

    /// <summary>uniform [0, 1)。</summary>
    public double NextDouble()
    {
        return (NextU64() >> 11) * (1.0 / 9007199254740992.0);
    }

    public void Shuffle<T>(IList<T> list)
    {
        for (int i = list.Count - 1; i > 0; i--)
        {
            int j = NextInt(i + 1);
            (list[i], list[j]) = (list[j], list[i]);
        }
    }
}
