using System;
using System.Threading;
using Godot;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>
/// v6.1 P3：生成后后台求规范路线。
/// 生成阶段只保证存在性，进入关卡后由本服务低优先级求解 route / steps / score；
/// 支持取消（新一关开始时尽快退出），不读写场景节点。
/// </summary>
public partial class CanonicalRouteSolver : RefCounted
{
    private const int DefaultBudget = 6_000_000;

    private Thread _worker;
    private int _budget = DefaultBudget;
    private volatile string _specJson = "";
    private volatile bool _done;
    private volatile bool _cancelled;
    private volatile string _status = "pending";
    private volatile string _route = "";
    private volatile int _steps;
    private volatile int _score;
    private volatile int _expanded;
    private int _elapsedMs;
    private volatile string _reason = "";
    private volatile string _analysisJson = "";

    public bool Done => _done;
    public string Status => _status;
    public string Route => _route;
    public int Steps => _steps;
    public int Score => _score;
    public int Expanded => _expanded;
    public int ElapsedMs => Volatile.Read(ref _elapsedMs);
    public string Reason => _reason;
    /// <summary>v6.2 SolutionAnalysis JSON；无分析时为空串。</summary>
    public string AnalysisJson => _analysisJson;

    /// <summary>启动一次后台求解；同一实例会先取消旧任务。</summary>
    public bool Begin(string specJson, int budget = DefaultBudget)
    {
        if (string.IsNullOrEmpty(specJson))
        {
            _status = "unknown";
            _reason = "缺少 spec";
            _done = true;
            return false;
        }
        Stop();
        _specJson = specJson;
        _budget = Math.Max(1, budget);
        _done = false;
        _cancelled = false;
        _status = "pending";
        _route = "";
        _steps = 0;
        _score = 0;
        _expanded = 0;
        _reason = "";
        _analysisJson = "";
        Volatile.Write(ref _elapsedMs, 0);

        _worker = new System.Threading.Thread(RunRoute)
        {
            IsBackground = true,
            Priority = System.Threading.ThreadPriority.BelowNormal,
            Name = "AlgeeRouteSolver",
        };
        _worker.Start();
        return true;
    }

    /// <summary>等待当前任务结束（工具 / 测试用）；返回最终 status。</summary>
    public string Wait()
    {
        if (_worker != null && _worker.IsAlive)
        {
            _worker.Join();
        }
        _worker = null;
        return _status;
    }

    /// <summary>请求取消并等待线程退出；可重复调用。</summary>
    public void Stop()
    {
        _cancelled = true;
        if (_worker != null && _worker.IsAlive)
        {
            _worker.Join();
        }
        _worker = null;
    }

    private void RunRoute()
    {
        ulong t0 = Time.GetTicksMsec();
        try
        {
            LevelSpec spec = LevelSpec.FromJson(_specJson);
            var state = new RuleState();
            state.Setup(spec);
            SearchReport report = new ExactBfsSolver().SolveAStarReport(
                state, _budget,
                new SearchOptions
                {
                    IgnoreTrace = true,
                    Cancelled = () => _cancelled,
                });
            _expanded = report.Expanded;

            if (report.Status == "SOLVABLE" && !string.IsNullOrEmpty(report.Route))
            {
                _route = report.Route;
                _steps = report.Steps;
                _reason = "";
                try
                {
                    V6Certificate cert = V6Scorer.Build(spec, report.Route, new V6ScoringOptions
                    {
                        EnableMultiplicity = false,
                        EnableShieldNecessity = false,
                        EnablePolicies = false,
                        EnableAnalysis = true,
                        AnalysisOptions = new AnalysisOptions
                        {
                            EnableMultiplicity = true,
                            MultiplicityNodeBudget = 120_000,
                            MultiplicityMaxRoutes = 48,
                            NearGap = 2,
                            TimeoutMs = 1500,
                            IgnoreTrace = true,
                        },
                    });
                    _score = (int)Math.Round(cert.DFinal);
                    _analysisJson = cert.Analysis?.ToJson() ?? "";
                }
                catch (Exception)
                {
                    // 证书失败不应让已经拿到的路线作废；评分退回 0，由 HUD 显示待补。
                    _score = 0;
                }
                // 状态最后写：确保 GDScript 看到 found 时 Done 也已为 true，避免轮询提前退出。
                _status = "found";
            }
            else
            {
                _status = "unknown";
                _reason = _cancelled ? "已取消" : report.Reason;
            }
        }
        catch (Exception ex)
        {
            _status = "unknown";
            _reason = ex.Message;
        }
        finally
        {
            Volatile.Write(ref _elapsedMs, (int)(Time.GetTicksMsec() - t0));
            _done = true;
        }
    }
}
