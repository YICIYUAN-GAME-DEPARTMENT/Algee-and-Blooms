using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Search;

namespace Growth.Tools;

/// <summary>
/// EvolutionBench — Body-Flower 演化生成器 headless 评测与 14 关人类打分校准工具。
/// 运行：
///   godot --headless --path . res://tools/EvolutionBench.tscn -- --mode=calibrate
///   godot --headless --path . res://tools/EvolutionBench.tscn -- --seeds=10 --tiers=normal,hard,expert --mode=fast
///   godot --headless --path . res://tools/EvolutionBench.tscn -- --seeds=6 --tiers=hard,expert --mode=deep
/// </summary>
public partial class EvolutionBench : Node
{
    // 长跑批前主线程预载并保活 C# RefCounted 脚本，避免原生脚本缓存被回收触发 script.is_null()。
    private static Script _ruleStateScript;
    private static Script _exactSolverScript;

    [Export] public int Seeds { get; set; } = 10;
    [Export] public int SeedStart { get; set; } = 1;
    [Export] public string Tiers { get; set; } = "normal,hard,expert";
    [Export] public string Mode { get; set; } = "fast";
    [Export] public int Samples { get; set; } = 3;

    private sealed class SampleRecord
    {
        public string Tier = "";
        public long Seed;
        public FlowerEvolutionResult Result;
    }

    public sealed class RatedRecord
    {
        public string RatingId = "";
        public long Seed;
        public string Tier = "";
        public string TemplateId = "";
        public int Attempts;
        public int HumanScore;
        public int OldAlgoScore;
        public string Route = "";
        public LevelSpec Spec;
    }

    public override void _Ready()
    {
        _ruleStateScript = GD.Load<Script>("res://Scripts/Algorithms/RuleState.cs");
        _exactSolverScript = GD.Load<Script>("res://Scripts/Algorithms/Search/ExactBfsSolver.cs");

        Dictionary<string, string> args = ParseArgs(OS.GetCmdlineUserArgs());
        string modeRaw = GetString(args, "mode", Mode).Trim().ToLowerInvariant();
        if (modeRaw is "calibrate" or "calibration" or "human")
        {
            RunHumanCalibration();
            return;
        }
        if (modeRaw is "builtin" or "levels")
        {
            _ = RunBuiltinLevelsAsync();
            return;
        }
        if (modeRaw is "playtest" or "today")
        {
            RunPlaytestAudit();
            return;
        }

        int seeds = GetInt(args, "seeds", Seeds);
        int seedStart = GetInt(args, "seed-start", SeedStart);
        string[] tiers = GetString(args, "tiers", Tiers)
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        int sampleCount = GetInt(args, "samples", Samples);
        int restarts = GetInt(args, "restarts", 0);
        int mutations = GetInt(args, "mutations", 0);
        double maxWallMs = GetDouble(args, "wall-ms", 0);
        int actId = Math.Clamp(GetInt(args, "act", 1), 0, 4);

        EvolutionBudgetMode budgetMode = modeRaw switch
        {
            "deep" => EvolutionBudgetMode.Deep,
            "bench" => EvolutionBudgetMode.Bench,
            _ => EvolutionBudgetMode.Fast,
        };

        if (tiers.Length == 0 || seeds <= 0)
        {
            GD.PushError("[EvolutionBench] --tiers 或 --seeds 参数无效");
            GetTree().Quit(1);
            return;
        }

        GD.Print($"=== EvolutionBench act={actId} mode={budgetMode} seeds={seeds} (start={seedStart}) tiers={string.Join(",", tiers)} ===");

        var tableLines = new List<string>
        {
            "| Tier | Ok | Unique | Score(Min-Max) | >=100% | >=150% | Greedy0% | LowTurn0% | AvgDens | AvgFat | ScBlk% | ShHard% | NoCut% | Steps | Cuts(Max) | ShT | Coup | Cegis | Exp50 | p50ms | p95ms |",
            "|------|----|--------|----------------|--------|--------|----------|-----------|---------|--------|--------|---------|--------|-------|-----------|-----|------|-------|-------|-------|-------|",
        };
        var topoLines = new List<string>();
        var allSamples = new List<SampleRecord>();
        var replayProbe = new RuleState();

        int totalRuns = 0;
        int totalOk = 0;
        int totalReplayOk = 0;

        foreach (string tier in tiers)
        {
            int ok = 0;
            int replayOk = 0;
            var hashes = new HashSet<string>(StringComparer.Ordinal);
            var timings = new List<double>();
            var topoCounts = new Dictionary<string, int>(StringComparer.Ordinal);
            var scoreTierCounts = new Dictionary<string, int>(StringComparer.Ordinal);

            double sumSteps = 0;
            double sumWalk = 0;
            double sumScore = 0;
            int minScore = int.MaxValue;
            int maxScore = int.MinValue;
            double sumL0 = 0;
            double sumGain = 0;
            double sumCuts = 0;
            double sumMaxCut = 0;
            double sumShieldTurns = 0;
            int greedy0Count = 0;
            int lowTurn0Count = 0;
            int score100Count = 0;
            int score150Count = 0;
            double sumDens = 0;
            double sumFat = 0;
            int coupCount = 0;
            int totalCegis = 0;
            var expandedList = new List<double>();
            int nonNearFoodCount = 0;
            int shieldNecCount = 0;
            int shieldHardCount = 0;
            int noCutBlkCount = 0;
            int shortCutBlkCount = 0;
            double sumActiveMechs = 0;
            double sumTightMechs = 0;
            double sumDeadFoods = 0;
            double sumFitness = 0;
            double sumWilting = 0;
            int bNecCount = 0;
            int bHardCount = 0;
            int bPresProvenCount = 0;
            int hasB = 0, hasA1 = 0, hasC = 0;
            int a1NecCount = 0, a1HoleP = 0, a1PreP = 0;
            int cNecCount = 0, cBlkP = 0, cDelP = 0;
            var comboCounts = new Dictionary<string, int>(StringComparer.Ordinal);

            SampleRecord bestForTier = null;

            for (int i = 0; i < seeds; i++)
            {
                long seed = seedStart + i;
                totalRuns++;
                var opts = new FlowerEvolutionOptions
                {
                    ActId = actId,
                    Mode = budgetMode,
                    Restarts = restarts,
                    MutationsPerRestart = mutations,
                    MaxWallMs = maxWallMs,
                };

                var sw = Stopwatch.StartNew();
                FlowerEvolutionResult res = FlowerEvolutionGenerator.Generate(seed, tier, opts);
                sw.Stop();
                double elapsedMs = sw.Elapsed.TotalMilliseconds;
                timings.Add(elapsedMs);

                if (res == null || !res.Success || res.Spec == null || string.IsNullOrEmpty(res.Route))
                {
                    GD.Print($"  [{tier}] seed={seed} FAIL reason={res?.Reason ?? "null"} ({elapsedMs:F0}ms)");
                    continue;
                }

                ok++;
                totalOk++;

                replayProbe.Setup(res.Spec);
                bool verified = RouteReplay.Verify(replayProbe, res.Route, true, -1, -1, out string replayReason);
                if (verified)
                {
                    replayOk++;
                    totalReplayOk++;
                }
                else
                {
                    GD.PushError($"[EvolutionBench] [{tier}] seed={seed} REPLAY FAIL: {replayReason}");
                }

                FlowerEvolutionMetrics m = res.Metrics ?? new FlowerEvolutionMetrics();
                string hash = string.IsNullOrEmpty(m.CoreHash) ? $"empty_{seed}" : m.CoreHash;
                hashes.Add(hash);

                string topo = string.IsNullOrEmpty(m.Topology) ? "Unknown" : m.Topology;
                topoCounts[topo] = topoCounts.TryGetValue(topo, out int c) ? c + 1 : 1;

                int absScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(m);
                sumScore += absScore;
                if (absScore < minScore) minScore = absScore;
                if (absScore > maxScore) maxScore = absScore;
                string sTier = ScoreTierLabel(absScore);
                scoreTierCounts[sTier] = scoreTierCounts.TryGetValue(sTier, out int stc) ? stc + 1 : 1;

                sumSteps += res.Steps;
                sumWalk += m.WalkableCells;
                sumL0 += res.Spec.InitialMaxLen;
                sumGain += res.Spec.FoodLenGain;
                sumCuts += m.Cuts;
                sumMaxCut += m.MaxCutLen;
                sumShieldTurns += m.ShieldCellTurns;
                if (m.GreedyPassedCount == 0) greedy0Count++;
                if (m.LowTurnProbePassed == 0) lowTurn0Count++;
                if (absScore >= 100) score100Count++;
                if (absScore >= 150) score150Count++;
                sumDens += m.PuzzleDensity;
                sumFat += m.Fatigue;
                if (m.DoorBlockedGrowthCount > 0 || m.WiltingBlockedA1Count > 0 || m.NecessaryMechanicTypes >= 3) coupCount++;
                totalCegis += m.CegisSqueezedCount;
                expandedList.Add(Math.Max(m.FinalExpanded, m.ScreenExpanded));
                if (m.FirstFoodNonNearest) nonNearFoodCount++;
                if (m.ShieldNecessary) shieldNecCount++;
                if (m.ShieldHardRequired) shieldHardCount++;
                if (m.NoCutBlocked) noCutBlkCount++;
                if (m.ShortCutBlocked) shortCutBlkCount++;
                sumActiveMechs += m.ActiveMechs;
                sumTightMechs += m.TightMechs;
                sumDeadFoods += m.DeadFoods;
                sumFitness += m.Fitness;
                sumWilting += m.WiltingCount;
                if (m.WiltingNecessary) bNecCount++;
                if (m.WiltingHardRequired) bHardCount++;
                if (m.WiltingPreserveProven) bPresProvenCount++;
                bool fB = res.Spec.WiltingCells.Count > 0;
                bool fA1 = res.Spec.TriggeredBlooms.Count > 0;
                bool fC = res.Spec.Doors.Count > 0;
                if (fB) hasB++;
                if (fA1) hasA1++;
                if (fC) hasC++;
                if (m.TriggeredNecessary) a1NecCount++;
                if (m.A1BodyHoleProven) a1HoleP++;
                if (m.A1PrecollectProven) a1PreP++;
                if (m.DoorNecessary) cNecCount++;
                if (m.LockedDoorBlockProven) cBlkP++;
                if (m.DelayedUnlockProven) cDelP++;
                string comboKey = (fB ? "B" : "") + (fA1 ? "A" : "") + (fC ? "C" : "");
                if (comboKey.Length == 0) comboKey = "Base";
                comboCounts[comboKey] = comboCounts.TryGetValue(comboKey, out int ckc) ? ckc + 1 : 1;

                string mSuffix = "";
                if (actId == 0 || actId >= 2)
                {
                    if (fB) mSuffix += $" B={m.WiltingCount}({m.WiltingBlocks}/{m.WiltingPreservedThenStepped}) bN={B(m.WiltingNecessary)} bP={B(m.WiltingPreserveProven)}";
                    if (fA1) mSuffix += $" A1={m.TriggeredCount}(a={m.TriggeredActivated},h={m.TriggeredBodyHole}) aN={B(m.TriggeredNecessary)} hP={B(m.A1BodyHoleProven)} pP={B(m.A1PrecollectProven)}";
                    if (fC) mSuffix += $" C={m.DoorCount}/{m.KeyCount}(x={m.DoorsCrossed},k={m.KeysCollected}) cN={B(m.DoorNecessary)} blkP={B(m.LockedDoorBlockProven)} dP={B(m.DelayedUnlockProven)}";
                }
                GD.Print($"  [{tier}] seed={seed} ok score={absScore}({sTier}) g={m.GreedyPassedCount} lt={m.LowTurnProbePassed} " +
                    $"dens={m.PuzzleDensity:F2} fat={m.Fatigue:F0}/{m.FatigueSoftCap:F0} " +
                    $"nnF={B(m.FirstFoodNonNearest)} L0/G={res.Spec.InitialMaxLen}/{res.Spec.FoodLenGain} " +
                    $"steps={res.Steps} sz={res.Spec.Width}x{res.Spec.Height} walk={m.WalkableCells} topo={topo} cuts={m.Cuts}(max={m.MaxCutLen}) " +
                    $"shT={m.ShieldCellTurns} shH={B(m.ShieldHardRequired)} noCut={B(m.NoCutBlocked)} " +
                    $"scBlk={B(m.ShortCutBlocked)} actM={m.ActiveMechs} tightM={m.TightMechs} " +
                    $"dbg={m.DoorBlockedGrowthCount} wba={m.WiltingBlockedA1Count} necT={m.NecessaryMechanicTypes} cegis={m.CegisSqueezedCount} " +
                    $"exp={Math.Max(m.FinalExpanded, m.ScreenExpanded)}{mSuffix} fit={m.Fitness:F1} {elapsedMs:F0}ms");

                if (verified && (bestForTier == null || m.Fitness > (bestForTier.Result.Metrics?.Fitness ?? double.MinValue)))
                {
                    bestForTier = new SampleRecord { Tier = tier, Seed = seed, Result = res };
                }
            }

            if (bestForTier != null)
            {
                allSamples.Add(bestForTier);
            }

            timings.Sort();
            expandedList.Sort();
            double denom = Math.Max(1, ok);
            double uniquePct = ok > 0 ? 100.0 * hashes.Count / ok : 0.0;
            double p50 = Percentile(timings, 0.50);
            double p95 = Percentile(timings, 0.95);
            double exp50 = Percentile(expandedList, 0.50);
            string scoreRange = ok > 0 ? $"{sumScore / denom:F1} ({minScore}-{maxScore})" : "-";

            tableLines.Add(
                $"| {tier} | {ok}/{seeds} | {uniquePct:F0}% | {scoreRange} | " +
                $"{100.0 * score100Count / denom:F0}% | " +
                $"{100.0 * score150Count / denom:F0}% | " +
                $"{100.0 * greedy0Count / denom:F0}% | " +
                $"{100.0 * lowTurn0Count / denom:F0}% | " +
                $"{sumDens / denom:F2} | " +
                $"{sumFat / denom:F0} | " +
                $"{100.0 * shortCutBlkCount / denom:F0}% | " +
                $"{100.0 * shieldHardCount / denom:F0}% | " +
                $"{100.0 * noCutBlkCount / denom:F0}% | " +
                $"{sumSteps / denom:F1} | " +
                $"{sumCuts / denom:F1}({sumMaxCut / denom:F1}) | " +
                $"{sumShieldTurns / denom:F1} | " +
                $"{coupCount} | " +
                $"{totalCegis} | " +
                $"{exp50:F0} | " +
                $"{p50:F0} | {p95:F0} |");

            string topoStr = string.Join(", ",
                topoCounts.OrderByDescending(kv => kv.Value).Select(kv => $"{kv.Key}={kv.Value}"));
            string stStr = string.Join(", ",
                new[] { "Easy", "Normal", "Hard", "Expert", "Master", "Abyss" }
                    .Where(k => scoreTierCounts.ContainsKey(k))
                    .Select(k => $"{k}={scoreTierCounts[k]}"));
            string mSummary = "";
            if (actId == 0 || actId >= 2)
            {
                string combos = string.Join(",", comboCounts.OrderByDescending(kv => kv.Value).Select(kv => $"{kv.Key}:{kv.Value}"));
                mSummary = $" | combos=[{combos}]" +
                    (hasB > 0 ? $" B={hasB}/{ok}(nec={bNecCount},hard={bHardCount},pP={bPresProvenCount})" : "") +
                    (hasA1 > 0 ? $" A1={hasA1}/{ok}(nec={a1NecCount},hP={a1HoleP},pP={a1PreP})" : "") +
                    (hasC > 0 ? $" C={hasC}/{ok}(nec={cNecCount},blkP={cBlkP},dP={cDelP})" : "");
            }
            topoLines.Add($"- **{tier}** topologies: {topoStr} | score_tiers: {stStr} | avg_walk={sumWalk / denom:F1} | deadF={sumDeadFoods / denom:F2}{mSummary}");
        }

        GD.Print("");
        GD.Print("### EvolutionBench Summary");
        foreach (string line in tableLines)
        {
            GD.Print(line);
        }
        GD.Print("");
        GD.Print("### Topology & Score Tier Distribution");
        foreach (string line in topoLines)
        {
            GD.Print(line);
        }

        if (sampleCount > 0 && allSamples.Count > 0)
        {
            GD.Print("");
            GD.Print("### ASCII Map Samples");
            int shown = 0;
            foreach (SampleRecord rec in allSamples.Take(sampleCount))
            {
                shown++;
                PrintAsciiSample(rec, shown);
            }
        }

        GD.Print($"=== EvolutionBench Done: ok={totalOk}/{totalRuns}, replay_ok={totalReplayOk}/{totalOk} ===");
        GetTree().Quit(totalOk == totalRuns && totalReplayOk == totalOk ? 0 : 1);
    }

    public static List<RatedRecord> LoadHumanRatedRecords()
    {
        string[] files =
        {
            "res://data/ratings/session_2026-12-12T22-19-31.jsonl",
            "res://data/ratings/session_2026-12-12T22-44-33.jsonl",
        };

        var attemptsByRatingId = new Dictionary<string, RatedRecord>(StringComparer.Ordinal);
        var ratingsByRatingId = new Dictionary<string, int>(StringComparer.Ordinal);

        foreach (string resPath in files)
        {
            string fullPath = ProjectSettings.GlobalizePath(resPath);
            if (!File.Exists(fullPath)) continue;
            string raw = File.ReadAllText(fullPath);
            foreach (string jsonObj in SplitJsonObjects(raw))
            {
                using JsonDocument doc = JsonDocument.Parse(jsonObj);
                JsonElement root = doc.RootElement;
                string recType = root.TryGetProperty("record_type", out JsonElement rtEl)
                    ? (rtEl.GetString() ?? "") : "";
                string ratingId = root.TryGetProperty("rating_id", out JsonElement idEl)
                    ? (idEl.GetString() ?? "") : "";
                if (string.IsNullOrEmpty(ratingId)) continue;

                if (recType == "human_rating")
                {
                    bool skipped = root.TryGetProperty("human_skipped", out JsonElement skEl)
                        && skEl.ValueKind == JsonValueKind.True;
                    if (!skipped && root.TryGetProperty("human_score", out JsonElement hsEl)
                        && hsEl.ValueKind == JsonValueKind.Number)
                    {
                        ratingsByRatingId[ratingId] = (int)Math.Round(hsEl.GetDouble());
                    }
                }
                else if (recType == "attempt" && root.TryGetProperty("spec", out JsonElement specEl)
                    && specEl.ValueKind == JsonValueKind.Object)
                {
                    attemptsByRatingId[ratingId] = new RatedRecord
                    {
                        RatingId = ratingId,
                        Seed = (long)Math.Round(root.GetProperty("seed").GetDouble()),
                        Tier = root.TryGetProperty("tier", out JsonElement tEl) ? (tEl.GetString() ?? "hard") : "hard",
                        TemplateId = root.TryGetProperty("template_id", out JsonElement tpEl) ? (tpEl.GetString() ?? "") : "",
                        Attempts = root.TryGetProperty("attempts", out JsonElement aEl) && aEl.ValueKind == JsonValueKind.Number
                            ? (int)Math.Round(aEl.GetDouble()) : 1,
                        OldAlgoScore = root.TryGetProperty("algorithm_score", out JsonElement oEl) && oEl.ValueKind == JsonValueKind.Number
                            ? (int)Math.Round(oEl.GetDouble()) : 0,
                        Route = root.TryGetProperty("route", out JsonElement rEl) ? (rEl.GetString() ?? "") : "",
                        Spec = ParseSpecFromJsonElement(specEl),
                    };
                }
            }
        }

        var result = new List<RatedRecord>();
        var seenSeeds = new HashSet<long>();
        foreach (KeyValuePair<string, int> kv in ratingsByRatingId)
        {
            if (attemptsByRatingId.TryGetValue(kv.Key, out RatedRecord rec) && seenSeeds.Add(rec.Seed))
            {
                rec.HumanScore = kv.Value;
                result.Add(rec);
            }
        }
        return result;
    }

    private void RunHumanCalibration()
    {
        List<RatedRecord> records = LoadHumanRatedRecords();

        GD.Print($"=== 14-Level Real Human Playtest Calibration ({records.Count} levels) ===");
        GD.Print("| Seed | Tier | Topo | Tries | Human | Old | New_v30 | Err | Greedy | LowTurn | NonNearF | MaxCut | ShT | ShHard | NoCutH | NoCutCheese | ScBlk | L0/G | MinLv |");
        GD.Print("|------|------|------|-------|-------|-----|---------|-----|--------|---------|----------|--------|-----|--------|--------|-------------|-------|------|-------|");

        var humanVals = new List<double>();
        var oldVals = new List<double>();
        var newVals = new List<double>();

        foreach (RatedRecord rec in records.OrderBy(r => r.HumanScore).ThenBy(r => r.Seed))
        {
            FlowerEvolutionMetrics m = FlowerEvolutionGenerator.AuditSpec(rec.Spec, rec.Route, rec.Tier);
            int newScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(m);
            int err = newScore - rec.HumanScore;

            humanVals.Add(rec.HumanScore);
            oldVals.Add(rec.OldAlgoScore);
            newVals.Add(newScore);

            string noCutCheese = m.NoCutBlocked && !m.NoCutHardRequired && m.NoCutCounterexampleSteps >= 0
                ? m.NoCutCounterexampleSteps.ToString()
                : (m.NoCutStatus == "UNKNOWN" ? "?" : "-");
            GD.Print($"| {rec.Seed} | {rec.Tier} | {rec.TemplateId} | {rec.Attempts} | {rec.HumanScore} | {rec.OldAlgoScore} | " +
                $"{newScore} | {(err >= 0 ? "+" : "")}{err} | {m.GreedyPassedCount}/4 | {m.LowTurnProbePassed}/2 | {B(m.FirstFoodNonNearest)} | " +
                $"{m.MaxCutLen} | {m.ShieldCellTurns} | {B(m.ShieldHardRequired)} | {B(m.NoCutHardRequired)} | {noCutCheese} | {B(m.ShortCutBlocked)} | " +
                $"{rec.Spec.InitialMaxLen}/{rec.Spec.FoodLenGain} | {m.MinInitialMechLevel} |");
        }

        double oldMae = MeanAbsError(humanVals, oldVals);
        double newMae = MeanAbsError(humanVals, newVals);
        double oldSpearman = Spearman(humanVals, oldVals);
        double newSpearman = Spearman(humanVals, newVals);
        double newPearson = Pearson(humanVals, newVals);

        GD.Print("");
        GD.Print($"Summary (n={records.Count}):");
        GD.Print($"  Old Score:     MAE={oldMae:F2}, Spearman={oldSpearman:F3}");
        GD.Print($"  New v30 Score: MAE={newMae:F2}, Spearman={newSpearman:F3}, Pearson={newPearson:F3}");
        GetTree().Quit(records.Count >= 14 ? 0 : 1);
    }

    public static List<string> SplitJsonObjects(string raw)
    {
        var objects = new List<string>();
        int depth = 0;
        bool inString = false;
        bool escaped = false;
        int start = -1;
        for (int i = 0; i < raw.Length; i++)
        {
            char ch = raw[i];
            if (inString)
            {
                if (escaped) escaped = false;
                else if (ch == '\\') escaped = true;
                else if (ch == '"') inString = false;
                continue;
            }
            if (ch == '"')
            {
                inString = true;
            }
            else if (ch == '{')
            {
                if (depth == 0) start = i;
                depth++;
            }
            else if (ch == '}')
            {
                depth--;
                if (depth == 0 && start >= 0)
                {
                    objects.Add(raw.Substring(start, i - start + 1));
                    start = -1;
                }
            }
        }
        return objects;
    }

    public static LevelSpec ParseSpecFromJsonElement(JsonElement el)
    {
        int IntProp(string name, int fallback = 0) =>
            el.TryGetProperty(name, out JsonElement p) && p.ValueKind == JsonValueKind.Number
                ? (int)Math.Round(p.GetDouble()) : fallback;
        long LongProp(string name, long fallback = 0) =>
            el.TryGetProperty(name, out JsonElement p) && p.ValueKind == JsonValueKind.Number
                ? (long)Math.Round(p.GetDouble()) : fallback;
        string StrProp(string name, string fallback = "") =>
            el.TryGetProperty(name, out JsonElement p) && p.ValueKind == JsonValueKind.String
                ? (p.GetString() ?? fallback) : fallback;
        Cell ReadCell(JsonElement c) =>
            new((int)Math.Round(c[0].GetDouble()), (int)Math.Round(c[1].GetDouble()));
        List<Cell> ReadCellList(string name)
        {
            var list = new List<Cell>();
            if (el.TryGetProperty(name, out JsonElement arr) && arr.ValueKind == JsonValueKind.Array)
            {
                foreach (JsonElement item in arr.EnumerateArray())
                {
                    list.Add(ReadCell(item));
                }
            }
            return list;
        }

        var spec = new LevelSpec
        {
            SchemaVersion = IntProp("schema_version", 2),
            GeneratorVersion = IntProp("generator_version", 1),
            Seed = LongProp("seed", 0),
            LevelId = IntProp("level_id", 0),
            Name = StrProp("name"),
            Tier = StrProp("tier", "hard"),
            Origin = el.TryGetProperty("origin", out JsonElement orig) ? ReadCell(orig) : Cell.Zero,
            Width = IntProp("width", 10),
            Height = IntProp("height", 10),
            Floor = ReadCellList("floor"),
            Obstacles = ReadCellList("obstacles"),
            Spawn = ReadCell(el.GetProperty("spawn")),
            Goal = ReadCell(el.GetProperty("goal")),
            Foods = ReadCellList("foods"),
            MechCenters = ReadCellList("mech_centers"),
            InitialMaxLen = IntProp("initial_max_len", 5),
            FoodLenGain = IntProp("food_len_gain", 3),
            GrowthInterval = IntProp("growth_interval", 5),
            MechanismCap = IntProp("mechanism_cap", 4),
            TargetSteps = IntProp("target_steps", 0),
            GenerationSource = StrProp("generation_source"),
            ParamSignature = StrProp("param_signature"),
        };
        if (el.TryGetProperty("mech_initial_levels", out JsonElement mlArr) && mlArr.ValueKind == JsonValueKind.Array)
        {
            foreach (JsonElement item in mlArr.EnumerateArray())
            {
                spec.MechInitialLevels.Add((int)Math.Round(item.GetDouble()));
            }
        }
        return spec;
    }

    public static double MeanAbsError(IReadOnlyList<double> a, IReadOnlyList<double> b)
    {
        if (a.Count == 0) return 0;
        double sum = 0;
        for (int i = 0; i < a.Count; i++) sum += Math.Abs(a[i] - b[i]);
        return sum / a.Count;
    }

    public static double Pearson(IReadOnlyList<double> x, IReadOnlyList<double> y)
    {
        int n = x.Count;
        if (n < 2) return 0;
        double mx = x.Average();
        double my = y.Average();
        double num = 0, dx2 = 0, dy2 = 0;
        for (int i = 0; i < n; i++)
        {
            double dx = x[i] - mx;
            double dy = y[i] - my;
            num += dx * dy;
            dx2 += dx * dx;
            dy2 += dy * dy;
        }
        double denom = Math.Sqrt(dx2 * dy2);
        return denom > 1e-12 ? num / denom : 0;
    }

    public static double Spearman(IReadOnlyList<double> x, IReadOnlyList<double> y)
    {
        return Pearson(AverageRanks(x), AverageRanks(y));
    }

    private static double[] AverageRanks(IReadOnlyList<double> values)
    {
        int n = values.Count;
        int[] order = Enumerable.Range(0, n).OrderBy(i => values[i]).ToArray();
        var ranks = new double[n];
        int i = 0;
        while (i < n)
        {
            int j = i;
            while (j + 1 < n && Math.Abs(values[order[j + 1]] - values[order[i]]) < 1e-12)
            {
                j++;
            }
            double avgRank = (i + j) / 2.0 + 1.0;
            for (int k = i; k <= j; k++)
            {
                ranks[order[k]] = avgRank;
            }
            i = j + 1;
        }
        return ranks;
    }

    private static string ScoreTierLabel(int score) =>
        score < 35 ? "Easy"
        : score < 48 ? "Normal"
        : score < 60 ? "Hard"
        : score < 100 ? "Expert"
        : score < 150 ? "Master"
        : "Abyss";

    private static void PrintAsciiSample(SampleRecord rec, int idx)
    {
        LevelSpec spec = rec.Result.Spec;
        FlowerEvolutionMetrics m = rec.Result.Metrics ?? new FlowerEvolutionMetrics();
        int absScore = FlowerEvolutionGenerator.ComputeAbsoluteScore(m);
        var floorSet = new HashSet<Cell>(spec.Floor);
        var obsSet = new HashSet<Cell>(spec.Obstacles);
        var foodSet = new HashSet<Cell>(spec.Foods);
        var wiltSet = new HashSet<Cell>(spec.WiltingCells);
        var trigSet = new HashSet<Cell>();
        foreach (TriggeredBloomSpec tb in spec.TriggeredBlooms) { if (tb != null) trigSet.Add(tb.Trigger); }
        var keySet = new HashSet<Cell>();
        foreach (KeySpec k in spec.Keys) { if (k != null) keySet.Add(k.Cell); }
        var doorSet = new HashSet<Cell>();
        foreach (DoorSpec d in spec.Doors) { if (d != null) doorSet.Add(d.Cell); }
        var mechMap = new Dictionary<Cell, int>();
        for (int i = 0; i < spec.MechCenters.Count; i++)
        {
            int lv = i < spec.MechInitialLevels.Count ? spec.MechInitialLevels[i] : 0;
            mechMap[spec.MechCenters[i]] = lv;
        }

        int minX = int.MaxValue, maxX = int.MinValue;
        int minY = int.MaxValue, maxY = int.MinValue;
        foreach (Cell c in spec.Floor)
        {
            if (c.X < minX) minX = c.X;
            if (c.X > maxX) maxX = c.X;
            if (c.Y < minY) minY = c.Y;
            if (c.Y > maxY) maxY = c.Y;
        }

        string mechLevelsStr = string.Join(",", spec.MechInitialLevels);
        GD.Print($"Sample #{idx}: tier={rec.Tier} seed={rec.Seed} score={absScore}({ScoreTierLabel(absScore)}) " +
            $"topo={m.Topology} size={maxX - minX + 1}x{maxY - minY + 1} walk={m.WalkableCells} " +
            $"L0={spec.InitialMaxLen} Gain={spec.FoodLenGain} Int={spec.GrowthInterval} Cap={spec.MechanismCap} " +
            $"Mechs=[{mechLevelsStr}]");
        string noCutCheeseStr = m.NoCutBlocked && !m.NoCutHardRequired && m.NoCutCounterexampleSteps >= 0
            ? $" noCutCheeseSteps={m.NoCutCounterexampleSteps}"
            : "";
        GD.Print($"  Stats: steps={rec.Result.Steps} staticDist={m.StaticDist} greedy={m.GreedyPassedCount}/4 lowTurn={m.LowTurnProbePassed}/2 " +
            $"nonNearF={m.FirstFoodNonNearest} cuts={m.Cuts}(max={m.MaxCutLen}) " +
            $"shTurns={m.ShieldCellTurns} shPulses={m.ShieldPulses} nearMiss={m.NearMissPulses} " +
            $"shNec={m.ShieldNecessary} shHard={m.ShieldHardRequired} " +
            $"noCut={m.NoCutBlocked} noCutHard={m.NoCutHardRequired}{noCutCheeseStr} scBlk={m.ShortCutBlocked} " +
            $"actM={m.ActiveMechs} tightM={m.TightMechs} urgM={m.UrgentMechs} deadF={m.DeadFoods} fit={m.Fitness:F1}");
        GD.Print($"  Route ({rec.Result.Steps}): {rec.Result.Route}");
        GD.Print("```");
        for (int y = minY; y <= maxY; y++)
        {
            var sb = new StringBuilder();
            for (int x = minX; x <= maxX; x++)
            {
                var cell = new Cell(x, y);
                if (!floorSet.Contains(cell))
                {
                    sb.Append(' ');
                }
                else if (cell.Equals(spec.Spawn))
                {
                    sb.Append('S');
                }
                else if (cell.Equals(spec.Goal))
                {
                    sb.Append('E');
                }
                else if (mechMap.ContainsKey(cell))
                {
                    sb.Append(obsSet.Contains(cell) ? 'm' : 'M');
                }
                else if (obsSet.Contains(cell))
                {
                    sb.Append('#');
                }
                else if (foodSet.Contains(cell))
                {
                    sb.Append('f');
                }
                else if (doorSet.Contains(cell))
                {
                    sb.Append('D');
                }
                else if (keySet.Contains(cell))
                {
                    sb.Append('K');
                }
                else if (trigSet.Contains(cell))
                {
                    sb.Append('T');
                }
                else if (wiltSet.Contains(cell))
                {
                    sb.Append('b');
                }
                else
                {
                    sb.Append('.');
                }
            }
            GD.Print(sb.ToString());
        }
        GD.Print("```");
    }

    private static string B(bool v) => v ? "Y" : ".";

    private static double Percentile(List<double> sorted, double p)
    {
        if (sorted.Count == 0) return 0;
        double idx = p * (sorted.Count - 1);
        int lo = (int)Math.Floor(idx);
        int hi = Math.Min(sorted.Count - 1, lo + 1);
        double frac = idx - lo;
        return sorted[lo] * (1.0 - frac) + sorted[hi] * frac;
    }

    private static Dictionary<string, string> ParseArgs(string[] raw)
    {
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (raw == null) return map;
        foreach (string token in raw)
        {
            if (string.IsNullOrWhiteSpace(token) || !token.StartsWith("--", StringComparison.Ordinal))
            {
                continue;
            }
            string body = token[2..];
            int eq = body.IndexOf('=');
            if (eq > 0)
            {
                map[body[..eq]] = body[(eq + 1)..];
            }
            else
            {
                map[body] = "1";
            }
        }
        return map;
    }

    private static string GetString(Dictionary<string, string> args, string key, string fallback)
    {
        return args.TryGetValue(key, out string val) && !string.IsNullOrEmpty(val) ? val : fallback;
    }

    private static int GetInt(Dictionary<string, string> args, string key, int fallback)
    {
        return args.TryGetValue(key, out string val) && int.TryParse(val, out int parsed) ? parsed : fallback;
    }

    private static double GetDouble(Dictionary<string, string> args, string key, double fallback)
    {
        return args.TryGetValue(key, out string val) && double.TryParse(val, out double parsed) ? parsed : fallback;
    }
}
