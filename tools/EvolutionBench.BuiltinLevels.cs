using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Search;

namespace Growth.Tools;

public partial class EvolutionBench : Node
{
    private sealed class BuiltinLevelRow
    {
        public int Id;
        public string Name = "";
        public int Act;
        public int Steps;
        public int Walk;
        public int AuditScore;
        public int FullScore;
        public FlowerEvolutionMetrics Metrics;
        public List<string> ProvenIntents = new();
        public int ExactExpanded;
        public string ExactStatus = "";
        public int FoodCount;
        public int MechCount;
    }

    private async Task RunBuiltinLevelsAsync()
    {
        var paths = ListBuiltinLevelScenes();
        var rows = new List<BuiltinLevelRow>();
        var solver = new ExactBfsSolver { RequiredFoodIndex = -1 };
        var probe = new RuleState();

        foreach (string path in paths)
        {
            PackedScene packed = GD.Load<PackedScene>(path);
            if (packed == null)
            {
                GD.PushWarning($"[Builtin] 无法加载 {path}");
                continue;
            }
            Node level = packed.Instantiate();
            level.Set("story_start", "");
            level.Set("story_win", "");
            level.Set("story_fail", "");
            AddChild(level);
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);

            int levelId = level.Get("level_id").AsInt32();
            string levelName = level.Get("level_name").AsString();
            int actId = level.Get("act_id").AsInt32();

            GodotObject stObj = level.Get("state").AsGodotObject();
            RuleState core = stObj?.Get("_core").As<RuleState>();
            if (core == null)
            {
                GD.PushError($"[Builtin] L{levelId} ({path}) 无法提取 RuleState");
                level.QueueFree();
                await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
                continue;
            }

            LevelSpec spec = core.ToSpec();
            string witness = LoadBuiltinWitness(levelId);

            // 1. 精确 A*（先不带 incumbent 测量真实展开量，若预算耗尽则回退带 witness）
            probe.EnableShield = true;
            probe.SuppressDeadlockChecks = false;
            probe.SuppressPathCheck = false;
            probe.Setup(spec);
            probe.Start();
            SearchReport exact = solver.SolveAStarReport(probe, 800_000, new SearchOptions
            {
                EnableShield = true,
                MaxCutCells = -1,
                IgnoreTrace = true,
            });
            if (exact.Status != "SOLVABLE" && !string.IsNullOrEmpty(witness))
            {
                probe.Setup(spec);
                probe.Start();
                exact = solver.SolveAStarReport(probe, 800_000, new SearchOptions
                {
                    EnableShield = true,
                    MaxCutCells = -1,
                    IncumbentRoute = witness,
                    IgnoreTrace = true,
                });
            }

            string route = exact.Status == "SOLVABLE" && !string.IsNullOrEmpty(exact.Route)
                ? exact.Route
                : witness;

            FlowerEvolutionMetrics m = FlowerEvolutionGenerator.AuditSpec(spec, route, "hard");
            int auditScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(m);

            // 2. 对齐 FinalizeWinner：注入真实展开量 + 90k 意图严证
            m.FinalExpanded = exact.Expanded;
            var proven = new List<string>();
            int intentBudget = 90_000;

            if (spec.WiltingCells.Count > 0 && m.WiltingPreservedThenStepped > 0)
            {
                probe.Setup(spec);
                probe.Start();
                IntentCheckReport r = solver.CheckIntent(probe, IntentKind.MustWiltingPreserveThenStep, intentBudget);
                if (r.Status == IntentCheckReport.ProvenNecessary) { m.WiltingPreserveProven = true; proven.Add("bPres"); }
            }
            if (spec.TriggeredBlooms.Count > 0 && m.TriggeredBodyHole > 0)
            {
                probe.Setup(spec);
                probe.Start();
                IntentCheckReport r = solver.CheckIntent(probe, IntentKind.MustA1BodyHole, intentBudget);
                if (r.Status == IntentCheckReport.ProvenNecessary) { m.A1BodyHoleProven = true; proven.Add("a1Hole"); }
            }
            if (spec.TriggeredBlooms.Count > 0 && m.TriggeredActivated > 0)
            {
                probe.Setup(spec);
                probe.Start();
                IntentCheckReport r = solver.CheckIntent(probe, IntentKind.MustA1Precollect, intentBudget);
                if (r.Status == IntentCheckReport.ProvenNecessary) { m.A1PrecollectProven = true; proven.Add("a1Pre"); }
            }
            if (spec.Doors.Count > 0 && m.DoorsCrossed > 0)
            {
                probe.Setup(spec);
                probe.Start();
                IntentCheckReport r = solver.CheckIntent(probe, IntentKind.MustLockedDoorBlock, intentBudget);
                if (r.Status == IntentCheckReport.ProvenNecessary) { m.LockedDoorBlockProven = true; proven.Add("doorBlk"); }
            }
            if (spec.Doors.Count > 0 && m.KeysCollected > 0)
            {
                probe.Setup(spec);
                probe.Start();
                IntentCheckReport r = solver.CheckIntent(probe, IntentKind.MustDelayedUnlock, intentBudget);
                if (r.Status == IntentCheckReport.ProvenNecessary) { m.DelayedUnlockProven = true; proven.Add("delUnlock"); }
            }

            // 重新统计必要机制数（保持与 FinalizeWinner 同口径）
            int necTypes = 0;
            if (m.ShieldNecessary || m.ShieldHardRequired) necTypes++;
            if (m.NoCutBlocked || m.ShortCutBlocked) necTypes++;
            if (m.WiltingNecessary || m.WiltingHardRequired || m.WiltingPreserveProven) necTypes++;
            if (m.TriggeredNecessary || m.A1BodyHoleProven || m.A1PrecollectProven) necTypes++;
            if (m.DoorNecessary || m.LockedDoorBlockProven || m.DelayedUnlockProven) necTypes++;
            m.NecessaryMechanicTypes = necTypes;

            int fullScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(m);

            rows.Add(new BuiltinLevelRow
            {
                Id = levelId,
                Name = levelName,
                Act = actId,
                Steps = m.Steps,
                Walk = m.WalkableCells,
                AuditScore = auditScore,
                FullScore = fullScore,
                Metrics = m,
                ProvenIntents = proven,
                ExactExpanded = exact.Expanded,
                ExactStatus = exact.Status,
                FoodCount = spec.Foods.Count,
                MechCount = spec.MechCenters.Count,
            });

            level.QueueFree();
            await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
        }

        rows.Sort((a, b) => a.Id.CompareTo(b.Id));
        GD.Print("");
        GD.Print("=== Built-in L1..L13 Current Scoring (v33 / ScoringVersion 6) ===");
        GD.Print("| ID | Name | Act | Steps | Walk | Audit | Full(Tier) | Greedy | LT | Cuts(Max) | ShT/ShH | NoCutH | M/B/A1/C | dbg/wba/thr | necT | Dens | Fat | Exp | Proven |");
        GD.Print("|----|------|-----|-------|------|-------|------------|--------|----|-----------|---------|--------|----------|-------------|------|------|-----|-----|--------|");
        foreach (BuiltinLevelRow row in rows)
        {
            FlowerEvolutionMetrics m = row.Metrics;
            string tier = ScoreTierLabel(row.FullScore);
            string provenStr = row.ProvenIntents.Count > 0 ? string.Join(",", row.ProvenIntents) : "-";
            GD.Print(
                $"| L{row.Id} | {row.Name} | {row.Act} | {row.Steps} | {row.Walk} | {row.AuditScore} | **{row.FullScore}({tier})** | " +
                $"{m.GreedyPassedCount}/4 | {m.LowTurnProbePassed}/2 | {m.Cuts}({m.MaxCutLen}) | {m.ShieldCellTurns}/{B(m.ShieldHardRequired)} | {B(m.NoCutHardRequired)} | " +
                $"{row.MechCount}/{m.WiltingCount}/{m.TriggeredCount}/{m.DoorCount} | {m.DoorBlockedGrowthCount}/{m.WiltingBlockedA1Count}/{m.A1ThreatenedResourceCount} | {m.NecessaryMechanicTypes} | " +
                $"{m.PuzzleDensity:F2} | {m.Fatigue:F1} | {row.ExactExpanded} | {provenStr} |");
        }
        GD.Print($"=== Builtin Done: {rows.Count} levels ===");
        GetTree().Quit(0);
    }

    private static List<string> ListBuiltinLevelScenes()
    {
        var outPaths = new List<string>();
        using DirAccess dir = DirAccess.Open("res://Scenes/Levels");
        if (dir == null) return outPaths;
        dir.ListDirBegin();
        string fname = dir.GetNext();
        while (!string.IsNullOrEmpty(fname))
        {
            if (!dir.CurrentIsDir())
            {
                string clean = fname.TrimSuffix(".remap");
                if (clean.StartsWith("Level_", StringComparison.Ordinal)
                    && clean.EndsWith(".tscn", StringComparison.Ordinal)
                    && clean != "LevelTemplate.tscn")
                {
                    outPaths.Add($"res://Scenes/Levels/{clean}");
                }
            }
            fname = dir.GetNext();
        }
        dir.ListDirEnd();
        outPaths.Sort(StringComparer.Ordinal);
        return outPaths;
    }

    private static string LoadBuiltinWitness(int levelId)
    {
        string witnessPath = $"res://tests/fixtures/witnesses/level_{levelId:00}.json";
        if (Godot.FileAccess.FileExists(witnessPath))
        {
            string raw = Godot.FileAccess.GetFileAsString(witnessPath);
            Variant parsed = Json.ParseString(raw);
            if (parsed.VariantType == Variant.Type.Dictionary)
            {
                var d = parsed.AsGodotDictionary();
                if (d.ContainsKey("route")) return d["route"].AsString();
            }
        }
        return "";
    }

    private void RunPlaytestAudit()
    {
        string path = ProjectSettings.GlobalizePath("res://data/telemetry/events-2026-12-30.jsonl");
        if (!File.Exists(path))
        {
            GD.PushError($"[Playtest] 未找到 {path}");
            GetTree().Quit(1);
            return;
        }
        string[] lines = File.ReadAllLines(path);
        JsonElement? lastLevel = null;
        var levelByAttempt = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        var ratings = new List<(string AttemptId, int Score, string Notes)>();

        foreach (string raw in lines)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            using JsonDocument doc = JsonDocument.Parse(raw);
            JsonElement root = doc.RootElement;
            string ev = root.TryGetProperty("event", out JsonElement evEl) ? (evEl.GetString() ?? "") : "";
            if (ev == "level_start" && root.TryGetProperty("level", out JsonElement lvEl))
            {
                lastLevel = lvEl.Clone();
            }
            else if (ev == "level_end" && root.TryGetProperty("data", out JsonElement dEl))
            {
                string aid = dEl.TryGetProperty("attempt_id", out JsonElement aEl) ? (aEl.GetString() ?? "") : "";
                if (!string.IsNullOrEmpty(aid) && lastLevel.HasValue)
                {
                    levelByAttempt[aid] = lastLevel.Value;
                }
            }
            else if (ev == "rating_submitted" && root.TryGetProperty("data", out JsonElement rEl))
            {
                bool skipped = rEl.TryGetProperty("skipped", out JsonElement skEl) && skEl.ValueKind == JsonValueKind.True;
                if (skipped) continue;
                string aid = rEl.TryGetProperty("attempt_id", out JsonElement aEl) ? (aEl.GetString() ?? "") : "";
                int hs = rEl.TryGetProperty("score", out JsonElement sEl) ? (int)Math.Round(sEl.GetDouble()) : -1;
                string notes = rEl.TryGetProperty("notes", out JsonElement nEl) ? (nEl.GetString() ?? "") : "";
                if (!string.IsNullOrEmpty(aid) && hs >= 0) ratings.Add((aid, hs, notes));
            }
        }

        var solver = new ExactBfsSolver { RequiredFoodIndex = -1 };
        var probe = new RuleState();
        var humans = new List<double>();
        var olds = new List<double>();
        var news = new List<double>();

        GD.Print($"=== Playtest 2026-12-30 Re-scoring (ScoringVersion 7, n={ratings.Count}) ===");
        GD.Print("| Seed | Tier | Human | OldV33 | NewV34 | Err | Exp | TrapF | ShT/ShH | B/A1/C | Chain | Notes |");
        GD.Print("|------|------|-------|--------|--------|-----|-----|-------|---------|--------|-------|-------|");

        foreach (var (aid, human, notes) in ratings)
        {
            if (!levelByAttempt.TryGetValue(aid, out JsonElement lv)) continue;
            long seed = lv.TryGetProperty("seed", out JsonElement sdEl) ? (long)Math.Round(sdEl.GetDouble()) : 0;
            string tier = lv.TryGetProperty("tier", out JsonElement tEl) ? (tEl.GetString() ?? "hard") : "hard";
            int oldAlgo = lv.TryGetProperty("algorithm_score", out JsonElement oaEl) ? (int)Math.Round(oaEl.GetDouble()) : 0;
            if (!lv.TryGetProperty("spec", out JsonElement specEl) || specEl.ValueKind != JsonValueKind.Object) continue;
            LevelSpec spec = LevelSpec.FromJson(specEl.GetRawText());

            probe.EnableShield = true;
            probe.Setup(spec);
            probe.Start();
            SearchReport exact = solver.SolveAStarReport(probe, 800_000, new SearchOptions { EnableShield = true, MaxCutCells = -1, IgnoreTrace = true });
            string route = exact.Status == "SOLVABLE" ? exact.Route : null;
            FlowerEvolutionMetrics m = FlowerEvolutionGenerator.AuditSpec(spec, route, tier);
            m.FinalExpanded = exact.Expanded;

            int newScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(m);
            humans.Add(human);
            olds.Add(oldAlgo);
            news.Add(newScore);

            GD.Print($"| {seed} | {tier} | {human} | {oldAlgo} | **{newScore}** | {newScore - human:+0;-0;0} | {exact.Expanded} | {m.EffectiveTrapFoods} | {m.ShieldCellTurns}/{B(m.ShieldHardRequired)} | {m.WiltingCount}/{m.TriggeredCount}/{m.DoorCount} | {m.TriggeredChainCount} | {notes} |");
        }
        if (humans.Count > 0)
        {
            GD.Print($"Summary: OldV33 MAE={MeanAbsError(humans, olds):F2} | NewV34 MAE={MeanAbsError(humans, news):F2}, Spearman={Spearman(humans, news):F3}");
        }
        GetTree().Quit(0);
    }
}
