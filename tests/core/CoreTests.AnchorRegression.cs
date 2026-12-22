using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading.Tasks;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Audit;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Model;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>CoreTests 分卷：路线重放 / 黄金关卡 / V6 锚点与 witness / 分数锚点 / 20×20 大尺寸。</summary>
public partial class CoreTests : Node
{

    private static bool ReplaySpec(LevelSpec spec, string route)
    {
        var st = new RuleState();
        st.Setup(spec);
        st.Start();
        foreach (char ch in route)
        {
            Godot.Collections.Dictionary step = st.Step(DirForChar(ch));
            if (!step["accepted"].AsBool()
                || (!step["won"].AsBool() && step["deadlock_msg"].AsString().Length > 0))
            {
                return false;
            }
        }
        return st.Head.Equals(spec.Goal);
    }

    /// <summary>差分：同一路线上 Step（Godot 字典）与 StepCore（纯 C#）逐步结果必须一致。</summary>
    private static bool ReplayBoth(LevelSpec spec, string route)
    {
        var viaStep = new RuleState();
        var viaCore = new RuleState();
        viaStep.Setup(spec);
        viaStep.Start();
        viaCore.Setup(spec);
        viaCore.Start();
        foreach (char ch in route)
        {
            Vector2I dir = DirForChar(ch);
            Godot.Collections.Dictionary a = viaStep.Step(dir);
            RuleState.StepOutcome b = viaCore.StepCore(new Cell(dir.X, dir.Y));
            Vector2I aFood = a["food_cell"].AsVector2I();
            if (a["accepted"].AsBool() != b.Accepted
                || a["truncated"].AsBool() != b.Truncated
                || a["ate_food"].AsBool() != b.AteFood
                || a["grew"].AsBool() != b.Grew
                || a["won"].AsBool() != b.Won
                || a["deadlock_msg"].AsString() != (b.DeadlockMsg ?? "")
                || a["steps"].AsInt32() != viaCore.GetSteps()
                || a["finished"].AsBool() != viaCore.GetFinished()
                || aFood.X != b.FoodCell.X
                || aFood.Y != b.FoodCell.Y)
            {
                return false;
            }
        }
        return viaStep.Head.Equals(viaCore.Head);
    }

    private async Task TestGoldenLevels()
    {
        string json = FileAccess.GetFileAsString("res://tests/fixtures/levels_expected.json");
        if (string.IsNullOrEmpty(json))
        {
            Check(false, "黄金路线: 无法读取 fixture");
            return;
        }

        var expected = new Dictionary<int, (string Status, int Steps, string Route)>();
        using (JsonDocument doc = JsonDocument.Parse(json))
        {
            foreach (JsonElement level in doc.RootElement.GetProperty("levels").EnumerateArray())
            {
                int id = level.GetProperty("level_id").GetInt32();
                expected[id] = (
                    level.GetProperty("status").GetString() ?? "",
                    level.GetProperty("steps").GetInt32(),
                    level.GetProperty("route").GetString() ?? "");
            }
        }

        foreach ((int id, string path) in LevelScenes)
        {
            PackedScene packed = GD.Load<PackedScene>(path);
            if (packed == null)
            {
                Check(false, $"黄金路线: 无法加载 {path}");
                continue;
            }

            Node level = packed.Instantiate();
            level.Set("story_start", "");
            level.Set("story_win", "");
            level.Set("story_fail", "");
            AddChild(level);
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);

            GodotObject state = level.Get("state").AsGodotObject();
            if (state == null)
            {
                Check(false, $"黄金路线: 关卡 {id} 未构建 LevelState");
                level.QueueFree();
                await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
                continue;
            }

            Godot.Collections.Dictionary result = state.Call("solve_exact", 800_000).AsGodotDictionary();
            string status = result.TryGetValue("status", out Variant statusValue) ? statusValue.AsString() : "";
            int steps = result.TryGetValue("steps", out Variant stepsValue) ? stepsValue.AsInt32() : -1;
            string route = result.TryGetValue("route", out Variant routeValue) ? routeValue.AsString() : "";

            Check(expected.TryGetValue(id, out var exp), $"黄金路线: 关卡 {id} 存在快照");
            Check(status == exp.Status, $"黄金路线: 关卡 {id} status={status}");
            Check(steps == exp.Steps, $"黄金路线: 关卡 {id} steps={steps}");
            Check(route == exp.Route, $"黄金路线: 关卡 {id} route={route}");

            Godot.Collections.Dictionary astar = state.Call("solve_astar", 2_000_000, "")
                .AsGodotDictionary();
            string astarStatus = astar.TryGetValue("status", out Variant astarStatusValue)
                ? astarStatusValue.AsString() : "";
            int astarSteps = astar.TryGetValue("steps", out Variant astarStepsValue)
                ? astarStepsValue.AsInt32() : -1;
            Check(astarStatus == exp.Status && astarSteps == exp.Steps,
                $"黄金路线: 关卡 {id} A* 与 BFS 一致（{astarStatus}/{astarSteps}）");

            state.Call("start");
            bool replayOk = true;
            foreach (char ch in exp.Route)
            {
                Vector2I dir = DirForChar(ch);
                GodotObject step = state.Call("step", dir).AsGodotObject();
                if (step == null || !step.Get("accepted").AsBool())
                {
                    replayOk = false;
                    break;
                }
            }
            Vector2I head = state.Get("head").AsVector2I();
            Vector2I goal = state.Get("goal_cell").AsVector2I();
            Check(replayOk && head == goal, $"黄金路线: 关卡 {id} 路线重放通关");

            level.QueueFree();
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
        }
    }

    /// <summary>V6 锚点：L1–L7 目标分 0/10/30/30/50/50/70，且 D_raw 严格递增。</summary>
    private void TestV6Anchors()
    {
        string json = FileAccess.GetFileAsString("res://tests/fixtures/v6_anchors.json");
        Check(!string.IsNullOrEmpty(json), "V6 锚点: 快照存在");
        if (string.IsNullOrEmpty(json))
        {
            return;
        }

        ScoreAnchors anchors = ScoreAnchors.FromJson(json);
        Check(anchors.ScoringVersion == 6, "V6 锚点: scoring_version=6");
        Check(anchors.Anchors.Count == 7, "V6 锚点: 7 条");
        int[] targets = { 0, 10, 30, 30, 50, 50, 70 };
        double lastD = double.MinValue;
        for (int i = 0; i < anchors.Anchors.Count; i++)
        {
            ScoreAnchor anchor = anchors.Anchors[i];
            Check(anchor.Id == $"L{i + 1}", $"V6 锚点: 第 {i + 1} 条为 L{i + 1}");
            Check(anchor.Score == targets[Math.Min(i, targets.Length - 1)],
                $"V6 锚点: {anchor.Id} 目标分 {anchor.Score}");
            Check(anchor.DRaw > lastD, $"V6 锚点: {anchor.Id} D_raw 严格递增");
            lastD = anchor.DRaw;
        }

        var spline = new ScoreSpline(anchors);
        foreach (ScoreAnchor anchor in anchors.Anchors)
        {
            Check(spline.InterpolateRounded(anchor.DRaw) == anchor.Score,
                $"V6 锚点: {anchor.Id} 样条映射 {anchor.Score}");
        }
    }

    /// <summary>L6/L7 玩家 witness 重放：确认 fixture 与当前关卡场景一致。</summary>
    private async Task TestV6WitnessReplay()
    {
        (int Id, string Path)[] levels =
        {
            (6, "res://Scenes/Levels/Level_06_ForbiddenGrowth.tscn"),
            (7, "res://Scenes/Levels/Level_07_RingRoad.tscn"),
        };

        foreach ((int id, string path) in levels)
        {
            string json = FileAccess.GetFileAsString($"res://tests/fixtures/witnesses/level_{id:00}.json");
            Check(!string.IsNullOrEmpty(json), $"Witness: L{id} fixture 存在");
            if (string.IsNullOrEmpty(json))
            {
                continue;
            }

            using JsonDocument doc = JsonDocument.Parse(json);
            string route = doc.RootElement.GetProperty("route").GetString() ?? "";
            int expectedSteps = doc.RootElement.GetProperty("steps").GetInt32();
            Check(route.Length == expectedSteps, $"Witness: L{id} 路线长度 {route.Length} == {expectedSteps}");

            PackedScene packed = GD.Load<PackedScene>(path);
            Check(packed != null, $"Witness: L{id} 场景可加载");
            if (packed == null)
            {
                continue;
            }

            Node level = packed.Instantiate();
            level.Set("story_start", "");
            level.Set("story_win", "");
            level.Set("story_fail", "");
            AddChild(level);
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);

            GodotObject state = level.Get("state").AsGodotObject();
            Check(state != null, $"Witness: L{id} LevelState 已构建");
            if (state != null)
            {
                state.Call("start");
                bool replayOk = true;
                foreach (char ch in route)
                {
                    GodotObject step = state.Call("step", DirForChar(ch)).AsGodotObject();
                    if (step == null || !step.Get("accepted").AsBool())
                    {
                        replayOk = false;
                        break;
                    }
                }
                Vector2I head = state.Get("head").AsVector2I();
                Vector2I goal = state.Get("goal_cell").AsVector2I();
                int steps = state.Get("steps").AsInt32();
                Check(replayOk && head == goal, $"Witness: L{id} 路线重放通关");
                Check(steps == expectedSteps, $"Witness: L{id} 步数 {steps} == {expectedSteps}");
            }

            level.QueueFree();
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
        }
    }

    private static Vector2I DirForChar(char ch)
    {
        return ch switch
        {
            'A' => new Vector2I(-1, 0),
            'D' => new Vector2I(1, 0),
            'W' => new Vector2I(0, -1),
            'S' => new Vector2I(0, 1),
            _ => Vector2I.Zero,
        };
    }

    /// <summary>锚点回归：原始值刻度下 5 关分数与难度档可复现。</summary>
    private void TestScoreAnchors()
    {
        string expectedJson = FileAccess.GetFileAsString("res://tests/fixtures/levels_expected.json");
        var routes = new Dictionary<int, string>();
        using (JsonDocument doc = JsonDocument.Parse(expectedJson))
        {
            foreach (JsonElement level in doc.RootElement.GetProperty("levels").EnumerateArray())
            {
                routes[level.GetProperty("level_id").GetInt32()] =
                    level.GetProperty("route").GetString() ?? "";
            }
        }

        string anchorsJson = FileAccess.GetFileAsString("res://tests/fixtures/score_anchors.json");
        Check(!string.IsNullOrEmpty(anchorsJson), "锚点: 快照存在");
        if (string.IsNullOrEmpty(anchorsJson))
        {
            return;
        }
        ScoreAnchors snapshot = ScoreAnchors.FromJson(anchorsJson);
        Check(snapshot.ScoringVersion == 5, "锚点: scoring_version=5");
        Check(snapshot.Anchors.Count == 6, "锚点: 6 条实测锚点");
        Check(snapshot.Anchors.Count == ScoreAnchors.Default.Anchors.Count, "锚点: 快照与内置数量一致");
        for (int i = 0; i < Math.Min(snapshot.Anchors.Count, ScoreAnchors.Default.Anchors.Count); i++)
        {
            ScoreAnchor a = snapshot.Anchors[i];
            ScoreAnchor b = ScoreAnchors.Default.Anchors[i];
            Check(a.Id == b.Id && a.Score == b.Score && Math.Abs(a.DRaw - b.DRaw) < 0.001,
                $"锚点: {a.Id} 快照与内置一致");
        }

        Check(BranchScoreSchemes.TierForScore(26) == "Easy", "档位: L2=26 为 Easy");
        Check(BranchScoreSchemes.TierForScore(45) == "Normal", "档位: L3=45 为 Normal");
        Check(BranchScoreSchemes.TierForScore(58) == "Hard", "档位: L5=58 为 Hard");
        Check(BranchScoreSchemes.TierForScore(60) == "Expert", "档位: 60 为 Expert");

        var targets = new Dictionary<int, int> { [1] = 18, [2] = 26, [3] = 45, [4] = 47, [5] = 58 };
        var tiers = new Dictionary<int, string>
        {
            [1] = "Easy", [2] = "Easy", [3] = "Normal", [4] = "Normal", [5] = "Hard",
        };
        var options = new MetricOptions
        {
            FunnelNodeBudget = 2_000_000,
            FunnelMaxCount = 200_000,
            SolveNodeBudget = 2_000_000,
            SolveStatesNodeBudget = 2_000_000,
            RequiredFoodNodeBudget = 2_000_000,
            EnableRequiredFood = true,
        };

        for (int id = 1; id <= 5; id++)
        {
            string specJson = FileAccess.GetFileAsString($"res://tests/fixtures/anchors/level_{id:00}.json");
            LevelSpec spec = LevelSpec.FromJson(specJson);
            Check(spec.Floor.Count > 0, $"锚点: L{id} spec dump 可读回");
            Check(!spec.Spawn.Equals(spec.Goal), $"锚点: L{id} S/E 不同");

            MetricVector v = MetricExtractor.Extract(spec, routes[id], options);
            Check(v.RouteValid, $"锚点: L{id} 规范路线重放合法");

            ScoreAnchor anchor = null;
            foreach (ScoreAnchor candidate in snapshot.Anchors)
            {
                if (candidate.Id == $"L{id}")
                {
                    anchor = candidate;
                    break;
                }
            }
            Check(anchor != null, $"锚点: L{id} 快照条目存在");
            double raw = 0;
            if (anchor != null)
            {
                BranchPosteriorFeatures branch = BranchPosteriorScorer.Extract(spec, routes[id]);
                raw = BranchScoreSchemes.Hybrid(branch, v);
                Check(Math.Abs(raw - anchor.DRaw) < 0.05,
                    $"锚点: L{id} 方案 C 原始值 {raw:F3} 与快照一致");
            }

            int score = BranchScoreSchemes.ScoreForRaw(raw);
            string tier = BranchScoreSchemes.TierForScore(score);
            Check(score == targets[id], $"锚点: L{id} 原始分 {score} == {targets[id]}");
            Check(tier == tiers[id], $"锚点: L{id} 难度档 {tier} == {tiers[id]}");
            GD.Print($"[Anchor] L{id} rawC={raw:F3} score={score}({tier}) " +
                $"dCore={v.DCore:F1} M14={v.M14FalseAffordance} CEst={(v.CEstimated ? 1 : 0)}");
        }
    }

    /// <summary>20×20 可生成 + 固定尺寸 + Loading 档开发机等效预算。</summary>
    private void TestLargeSize()
    {
        var cfg = new GeneratorConfig
        {
            Seed = 1,
            Difficulty = "expert",
            Width = 20,
            Height = 20,
            Candidates = 1,
            MaxAttempts = 16,
        };
        ulong t0 = Time.GetTicksUsec();
        GenerationResult result = RouteFirstGenerator.GenerateCore(cfg);
        double ms = (Time.GetTicksUsec() - t0) / 1000.0;
        Check(result.Success, $"大尺寸: 20×20 可生成（{ms:F0} ms）");
        if (!result.Success)
        {
            GD.PushError($"大尺寸: 20×20 失败 reason={result.Reason}");
            return;
        }
        GD.Print($"[Large] size={result.Spec.Width}x{result.Spec.Height} floor={result.Spec.Floor.Count} " +
            $"route={result.Solution.Route.Length} mechs={result.Spec.MechCenters.Count} " +
            $"param={result.Spec.ParamSignature} attempts={result.Attempts}");
        Check(result.Spec.Width == 20 && result.Spec.Height == 20, "大尺寸: 固定尺寸生效");
        Check(result.Spec.MechCenters.Count > 0, "大尺寸: 含机关");
        Check(ms < 1600.0, $"大尺寸: 20×20 耗时 {ms:F0} ms < 1600 ms（开发机 Loading 等效）");
    }
}
