using System.Collections.Generic;

namespace Growth.Algorithms.Generation;

/// <summary>生成任务内部统一接口：分帧 / 同步推进与状态读取；由 GenerationJob 门面转发。</summary>
internal interface IGenerationJob
{
    bool Done { get; }
    bool BudgetAborted { get; }
    int Attempts { get; }
    double WorkUnits { get; }
    int TargetSteps { get; }
    bool AdaptiveStopped { get; }
    int CandidatesUsed { get; }
    GenerationResult Result { get; }
    IReadOnlyDictionary<string, int> ReasonCounts { get; }
    string Phase { get; }
    int Fallbacks { get; }
    double MaxAttemptMilliseconds { get; }
    double ProgressFraction { get; }
    double Advance(double frameBudgetMs);
    GenerationResult RunToCompletion();
}
