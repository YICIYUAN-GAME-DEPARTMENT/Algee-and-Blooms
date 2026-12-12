using System;
using System.Collections.Generic;
using System.Text.Json;
using Godot;
using Growth.Algorithms;
using Growth.Algorithms.Analysis;
using Growth.Algorithms.Generation;
using Growth.Algorithms.Generation.Motifs;
using Growth.Algorithms.Scoring;
using Growth.Algorithms.Search;

namespace Growth.Tests;

/// <summary>v6.2 P0–P5 断言：目的节点、拓扑层、抽象多重解、MotifRoute。</summary>
public partial class CoreTests
{
    private void TestV62All()
    {
        TestV62Analysis();
        TestV62TopoLayers();
        TestV62Band();
        TestMotifRoute();
        TestMotifComposition();
        TestMotifMetrics();
    }

    private void TestV62Analysis()
    {
        Dictionary<int, string> routes = LoadV62AnchorRoutes();
        var options = new AnalysisOptions
        {
            EnableMultiplicity = true,
            MultiplicityNodeBudget = 200_000,
            MultiplicityMaxRoutes = 64,
            NearGap = 2,
            TimeoutMs = 2_500,
            IgnoreTrace = true,
        };

        int usable = 0;
        SolutionAnalysis l6 = null;
        for (int id = 1; id <= 7; id++)
        {
            string specJson = Godot.FileAccess.GetFileAsString(
                $"res://tests/fixtures/anchors/level_{id:00}.json");
            Check(!string.IsNullOrEmpty(specJson), $"V62: L{id} spec 可读");
            if (string.IsNullOrEmpty(specJson) || !routes.TryGetValue(id, out string route))
            {
                continue;
            }
            LevelSpec spec = LevelSpec.FromJson(specJson);
            SolutionAnalysis analysis = SolutionAnalyzer.Analyze(spec, route, options);
            Check(analysis != null && analysis.IsUsable,
                $"V62: L{id} 分析可用（{analysis?.Reason}）");
            if (analysis == null || !analysis.IsUsable)
            {
                continue;
            }
            usable++;
            Check(analysis.ReplayOk, $"V62: L{id} 重放合法");
            Check(analysis.NodeCount >= 0, $"V62: L{id} 节点数非负");
            Check(analysis.MAbstract >= 1, $"V62: L{id} m_abstract >= 1");
            Check(!HasNodeCycle(analysis), $"V62: L{id} 节点 DAG 无环");
            if (!analysis.MEstimated && analysis.MRoute > 0)
            {
                Check(analysis.MAbstract <= analysis.MRoute,
                    $"V62: L{id} m_abstract {analysis.MAbstract} <= m_route {analysis.MRoute}");
            }
            if (id == 6)
            {
                l6 = analysis;
            }
            GD.Print($"[V62] L{id} nodes={analysis.NodeCount} types={string.Join("/", analysis.NodeTypes)} " +
                $"depth={analysis.DagDepth} m_route={analysis.MRoute} m_abstract={analysis.MAbstract} " +
                $"est={analysis.MEstimated} entropy={analysis.NodeEntropy:F2} " +
                $"hash={analysis.NodeGraphHash}");
        }
        Check(usable == 7, $"V62: L1–L7 全部可分析（{usable}/7）");
        Check(l6 != null && l6.MAbstract <= Math.Max(1, l6.MRoute),
            "V62: L6 m_abstract 不超过 m_route");
        Check(l6 != null && (l6.MEstimated || l6.MAbstract < l6.MRoute),
            "V62: L6 精确枚举时抽象多重解收敛");

        // 同 spec / route 的确定性。
        string l1Json = Godot.FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_01.json");
        if (!string.IsNullOrEmpty(l1Json) && routes.TryGetValue(1, out string l1Route))
        {
            LevelSpec spec = LevelSpec.FromJson(l1Json);
            SolutionAnalysis a = SolutionAnalyzer.Analyze(spec, l1Route, options);
            SolutionAnalysis b = SolutionAnalyzer.Analyze(spec, l1Route, options);
            Check(a != null && b != null && a.NodeGraphHash == b.NodeGraphHash,
                "V62: 同 spec / route 节点 hash 一致");
            Check(a != null && b != null && a.MAbstract == b.MAbstract,
                "V62: 同 spec / route m_abstract 一致");
        }

        SolutionAnalysis degraded = SolutionAnalyzer.Analyze(
            LevelSpec.FromJson(l1Json ?? "{}"), "XXXX", options);
        Check(degraded != null && !degraded.IsUsable, "V62: 非法路线降级");

        // 必要性检验：吃了但后续未用扩容 -> 不生成 Collect；战术 cut(1) 未满身长 -> 不生成 Retract。
        LevelSpec foodSkip = AsciiStageBuilder.Build(
            new[] { "Sf..E" }, 0, 0, "V62FoodSkip", "normal", 20, 2, 6, 4, Array.Empty<int>());
        SolutionAnalysis foodSkipAnalysis = SolutionAnalyzer.Analyze(
            foodSkip, SolveV62Route(foodSkip), options);
        Check(foodSkipAnalysis != null && foodSkipAnalysis.IsUsable,
            "V62 必要性: 食物跳过关可分析");
        Check(foodSkipAnalysis != null && !foodSkipAnalysis.NodeTypes.Contains("Collect"),
            "V62 必要性: 未使用扩容的食物不生成 Collect");

        LevelSpec tactical = AsciiStageBuilder.Build(
            new[] { "S..E" }, 0, 0, "V62TacticalCut", "normal", 5, 2, 6, 4, Array.Empty<int>());
        SolutionAnalysis tacticalAnalysis = SolutionAnalyzer.Analyze(
            tactical, "DDADD", options);
        Check(tacticalAnalysis != null && tacticalAnalysis.IsUsable,
            "V62 必要性: 战术截断关可分析");
        Check(tacticalAnalysis != null && !tacticalAnalysis.NodeTypes.Contains("Retract"),
            "V62 必要性: 未满身长 cut(1) 不生成 Retract");
    }

    private void TestV62TopoLayers()
    {
        LevelSpec corridor = AsciiStageBuilder.Build(
            new[] { "S....E" }, 0, 0, "V62Corridor", "normal", 8, 2, 6, 4, Array.Empty<int>());
        string route = SolveV62Route(corridor);
        Check(!string.IsNullOrEmpty(route), "V62 Topo: 走廊可解");

        var options = new TopoOptions
        {
            Parity = true,
            Phase = true,
            Cut = true,
            Contraction = true,
            Homotopy = false,
            Width = true,
        };
        TopoContext topo = TopoContext.Build(corridor, options);
        TopoValidationReport validation = topo.Validate(route);
        Check(validation.Ok, "V62 Topo: 走廊审计通过");
        Check(topo.Cut.IsArticulation(new Cell(2, 0)), "V62 Cut: 走廊中段是割点");
        Check(topo.Cut.RegionOf(corridor.Spawn) != topo.Cut.RegionOf(corridor.Goal),
            "V62 Cut: 起终点分属不同区域");
        ContractionReport contraction = topo.Contraction.ValidateRoute(route);
        Check(contraction.Ok, "V62 Contraction: 走廊路线可展开");
        Check(topo.Width.Treewidth <= 2, $"V62 Width: 走廊树宽 {topo.Width.Treewidth} <= 2");

        var offOptions = new TopoOptions
        {
            Parity = true,
            Phase = true,
            Cut = false,
            Contraction = false,
        };
        TopoContext off = TopoContext.Build(corridor, offOptions);
        Check(off.Validate(route).Ok, "V62 Topo: 关闭 Cut/Contraction 不影响基本校验");
        Check(off.Contraction == null && off.Homotopy == null && off.Width == null,
            "V62 Topo: 关闭层不构建");

        LevelSpec gateSpec = AsciiStageBuilder.Build(
            new[] { "S.M.E" }, 0, 0, "V62Gate", "normal", 8, 2, 6, 4, new[] { -2 });
        TopoContext gateTopo = TopoContext.Build(gateSpec, options);
        TopoValidationReport gateValidation = gateTopo.Validate(SolveV62Route(gateSpec));
        Check(gateValidation.Ok, "V62 Cut: 门关路线审计通过");
        Check(gateTopo.Cut.IsGateOnCut(new Cell(2, 0)), "V62 Cut: 门落在割点上");

        LevelSpec ring = BuildRingSpec();
        string topRoute = "WWDDDDSS";
        string bottomRoute = "SSDDDDWW";
        var homotopyOptions = new TopoOptions
        {
            Parity = true,
            Phase = true,
            Cut = true,
            Contraction = true,
            Homotopy = true,
        };
        TopoContext ringTopo = TopoContext.Build(ring, homotopyOptions);
        Check(ringTopo.Validate(topRoute).Ok, "V62 Homotopy: 上环路线合法");
        Check(ringTopo.Validate(bottomRoute).Ok, "V62 Homotopy: 下环路线合法");
        Check(ringTopo.Homotopy.RawSignature(topRoute)
            != ringTopo.Homotopy.RawSignature(bottomRoute),
            "V62 Homotopy: 上下环原始穿越向量不同");

        LevelSpec mirrored = TopoTransforms.TransformSpec(ring, 1);
        string mirroredRoute = TopoTransforms.TransformRoute(topRoute, 1);
        var mirroredLayer = new HomotopyLayer(TopoGraph.Build(mirrored), mirrored);
        Check(ringTopo.Homotopy.CanonicalSignature(topRoute)
            == mirroredLayer.CanonicalSignature(mirroredRoute),
            "V62 Homotopy: 镜像变换下签名不变");
        Check(ringTopo.Contraction.ValidateRoute(topRoute).Ok,
            "V62 Contraction: 环岛路线可展开");
        Check(ringTopo.Width == null, "V62 Width: 默认不构建研究层");
    }

    private void TestV62Band()
    {
        string specJson = Godot.FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_06.json");
        Dictionary<int, string> routes = LoadV62AnchorRoutes();
        if (string.IsNullOrEmpty(specJson) || !routes.TryGetValue(6, out string route))
        {
            Check(false, "V62 Band: L6 spec / route 可读");
            return;
        }
        LevelSpec spec = LevelSpec.FromJson(specJson);
        var analysisOptions = new AnalysisOptions
        {
            EnableMultiplicity = true,
            MultiplicityNodeBudget = 200_000,
            MultiplicityMaxRoutes = 32,
            NearGap = 2,
            TimeoutMs = 1_500,
            IgnoreTrace = true,
        };
        V6Certificate cert = V6Scorer.Build(spec, route, new V6ScoringOptions
        {
            EnableMultiplicity = true,
            MultiplicityNodeBudget = 400_000,
            EnableAnalysis = true,
            AnalysisOptions = analysisOptions,
        });
        Check(cert.AnalysisVersion == 1, "V62 Band: L6 分析字段已写入证书");
        Check(cert.NodeCount > 0, "V62 Band: L6 节点数 > 0");
        Check(cert.MultiplicityAbstract >= 1, "V62 Band: L6 m_abstract >= 1");
        Check(cert.MultiplicityOptimal == 0 || cert.MultiplicityAbstract <= cert.MultiplicityOptimal,
            $"V62 Band: L6 m_abstract {cert.MultiplicityAbstract} <= m_route {cert.MultiplicityOptimal}");
        Check(cert.DV62 > 0, "V62 Band: L6 D_v62 > 0");
        GD.Print($"[V62Band] L6 band={cert.Band} m_abstract={cert.MultiplicityAbstract} " +
            $"m_route={cert.MultiplicityOptimal} nodes={cert.NodeCount} dv62={cert.DV62:F1}");
    }

    private void TestMotifRoute()
    {
        foreach (string tier in new[] { "normal", "hard", "expert" })
        {
            GenerationResult result = MotifRouteGenerator.Generate(
                101, tier, new MotifRouteGenerator.Options { Attempts = 4 });
            Check(result != null && result.Success, $"MotifRoute {tier}: 生成成功");
            if (result == null || !result.Success)
            {
                continue;
            }
            Check(ReplaySpec(result.Spec, result.Solution.Route),
                $"MotifRoute {tier}: 路线可重放通关");
            Check(result.Analysis != null && result.Analysis.IsUsable,
                $"MotifRoute {tier}: 分析可用");
            Check(result.Analysis != null && result.Analysis.NodeTypes.Contains("Collect"),
                $"MotifRoute {tier}: 含 Collect 节点");
            Check(result.Analysis != null && result.Analysis.NodeTypes.Contains("Traverse"),
                $"MotifRoute {tier}: 含 Traverse 节点");
            Check(result.Metrics.TryGetValue("motif_signature_match", out double matched)
                && matched > 0, $"MotifRoute {tier}: 目的签名匹配");

            GenerationResult repeat = MotifRouteGenerator.Generate(
                101, tier, new MotifRouteGenerator.Options { Attempts = 4 });
            Check(repeat != null && repeat.Spec.ToJson() == result.Spec.ToJson(),
                $"MotifRoute {tier}: 同 seed 同 spec");
            Check(repeat != null && repeat.Solution.Route == result.Solution.Route,
                $"MotifRoute {tier}: 同 seed 同路线");
        }
    }

    private void TestMotifComposition()
    {
        var library = new List<MotifGadget>
        {
            new MotifGadgets.StraightCorridor(4, 1),
            new MotifGadgets.ElbowCorridor(3, 2, false),
            new MotifGadgets.Loop(5, 2, true),
            new MotifGadgets.Spur(3, 1, 2, true, true),
            new MotifGadgets.Room(6, 5, 0x1234UL, true),
            new MotifGadgets.GateChoke(5, 2, -2, 2, true),
            new MotifGadgets.BypassLoop(5, 2, false),
            new MotifGadgets.PillarField(5, 3, 0x5678UL),
        };
        foreach (MotifGadget gadget in library)
        {
            Check(gadget.Cells.Count > 0, $"Motif 2.0: {gadget.Kind} 有 floor");
            Check(gadget.Cells.Contains(gadget.Entry), $"Motif 2.0: {gadget.Kind} 入口落格");
            Check(gadget.Cells.Contains(gadget.Exit), $"Motif 2.0: {gadget.Kind} 出口落格");
            Check(gadget.Protected.Contains(gadget.Exit), $"Motif 2.0: {gadget.Kind} 出口受保护");
        }

        PlacedGadget placed = PlacedGadget.Place(
            new MotifGadgets.StraightCorridor(4), new Cell(2, 3), GadgetDir.South);
        Check(placed.Entry.Equals(new Cell(2, 3)), "Motif 2.0: 端口平移");
        Check(placed.Exit.Equals(new Cell(2, 6)), "Motif 2.0: 端口旋转 90°");
        Check(placed.ExitDir == GadgetDir.South, "Motif 2.0: 出口方向旋转");

        foreach (string tier in new[] { "normal", "hard", "expert" })
        {
            for (long seed = 1; seed <= 4; seed++)
            {
                MotifDraft draft = MotifComposer.Compose(seed, tier, 0);
                Check(draft != null, $"Motif 2.0 {tier} seed={seed}: 组合成功");
                if (draft == null)
                {
                    continue;
                }
                Check(MotifComposer.ValidateFill(draft),
                    $"Motif 2.0 {tier} seed={seed}: 填充校验通过");
                Check(draft.WalkableRatio >= 0.35 && draft.WalkableRatio <= 0.70,
                    $"Motif 2.0 {tier} seed={seed}: 可走比例 {draft.WalkableRatio:F2}");
                Check(draft.Spec.Obstacles.Count > 0,
                    $"Motif 2.0 {tier} seed={seed}: 地板上有花簇");
                bool obstaclesOnFloor = true;
                foreach (Cell cell in draft.Spec.Obstacles)
                {
                    if (!draft.Spec.Floor.Contains(cell))
                    {
                        obstaclesOnFloor = false;
                        break;
                    }
                }
                Check(obstaclesOnFloor,
                    $"Motif 2.0 {tier} seed={seed}: 障碍物是地板叠加");
                Check(!draft.Spec.Obstacles.Contains(draft.Spec.Spawn)
                    && !draft.Spec.Obstacles.Contains(draft.Spec.Goal),
                    $"Motif 2.0 {tier} seed={seed}: 花簇不压起终点");
                Check(draft.BranchCount >= 1 && draft.BranchCount <= 3,
                    $"Motif 2.0 {tier} seed={seed}: 分路 {draft.BranchCount}");
                Check(draft.IsolatedFloor == 0,
                    $"Motif 2.0 {tier} seed={seed}: 无孤立地板格");
                MotifDraft repeat = MotifComposer.Compose(seed, tier, 0);
                Check(repeat != null && repeat.Spec.ToJson() == draft.Spec.ToJson(),
                    $"Motif 2.0 {tier} seed={seed}: 同 seed 同 spec");
                Check(repeat != null && repeat.GadgetSequence == draft.GadgetSequence,
                    $"Motif 2.0 {tier} seed={seed}: 同 seed 同 gadget 序列");
            }
        }
    }

    /// <summary>验收指标：结构 hash 不含元数据；核心结构 hash 能识别“同一结构换皮”。</summary>
    private void TestMotifMetrics()
    {
        string l1Json = Godot.FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_01.json");
        Check(!string.IsNullOrEmpty(l1Json), "V62 指标: L1 spec 可读");
        if (string.IsNullOrEmpty(l1Json))
        {
            return;
        }
        LevelSpec spec = LevelSpec.FromJson(l1Json);
        string layout = MotifRouteGenerator.HashStructure(spec);
        LevelSpec meta = LevelSpec.FromJson(spec.ToJson());
        meta.Seed = 999;
        meta.LevelId = 42;
        meta.Name = "renamed";
        meta.Tier = "expert";
        meta.ParamSignature = "changed";
        meta.GenerationSource = "noise";
        Check(MotifRouteGenerator.HashStructure(meta) == layout,
            "V62 指标: 结构 hash 不含 seed / 名称 / 档位 / 参数签名");
        meta.Floor.Add(new Cell(999, 999));
        Check(MotifRouteGenerator.HashStructure(meta) != layout,
            "V62 指标: 地板变化会改变结构 hash");

        MotifDraft first = MotifComposer.Compose(3, "normal", 0);
        MotifDraft repeat = MotifComposer.Compose(3, "normal", 0);
        Check(first != null && !string.IsNullOrEmpty(first.CoreSignature),
            "V62 指标: 核心结构签名非空");
        Check(first != null && repeat != null && first.CoreSignature == repeat.CoreSignature,
            "V62 指标: 同 seed 同核心结构签名");
        Check(first != null && !first.ParamKey.Contains("S="),
            "V62 指标: 参数签名不含随机盐");

        CommitmentStageTemplate l6a = CommitmentStageLibrary.GetVariant("L6", 1);
        CommitmentStageTemplate l6b = CommitmentStageLibrary.GetVariant("L6", 7);
        Check(l6a.Id == l6b.Id, "V62 指标: seed 1 / 7 选到同一 L6 朝向");
        Check(MotifRouteGenerator.HashStructure(l6a.Spec)
            == MotifRouteGenerator.HashStructure(l6b.Spec),
            "V62 指标: 同一锚点朝向核心结构 hash 一致");
    }

    private static bool HasNodeCycle(SolutionAnalysis analysis)
    {
        int n = analysis.NodeCount;
        var indegree = new int[n];
        var adjacency = new List<int>[n];
        for (int i = 0; i < n; i++)
        {
            adjacency[i] = new List<int>();
        }
        foreach (CausalEdgeDto edge in analysis.Edges)
        {
            if (edge.From >= 0 && edge.From < n && edge.To >= 0 && edge.To < n)
            {
                adjacency[edge.From].Add(edge.To);
                indegree[edge.To]++;
            }
        }
        var queue = new Queue<int>();
        for (int i = 0; i < n; i++)
        {
            if (indegree[i] == 0)
            {
                queue.Enqueue(i);
            }
        }
        int processed = 0;
        while (queue.Count > 0)
        {
            int current = queue.Dequeue();
            processed++;
            foreach (int next in adjacency[current])
            {
                if (--indegree[next] == 0)
                {
                    queue.Enqueue(next);
                }
            }
        }
        return processed != n;
    }

    private static string SolveV62Route(LevelSpec spec)
    {
        var state = new RuleState();
        state.Setup(spec);
        SearchReport report = new ExactBfsSolver().SolveAStarReport(
            state, 300_000, new SearchOptions { IgnoreTrace = true });
        return report.Status == "SOLVABLE" ? report.Route : "";
    }

    private static LevelSpec BuildRingSpec()
    {
        var spec = new LevelSpec
        {
            SchemaVersion = 2,
            Name = "V62Ring",
            Tier = "normal",
            Origin = Cell.Zero,
            Width = 5,
            Height = 5,
            Spawn = new Cell(0, 2),
            Goal = new Cell(4, 2),
            InitialMaxLen = 20,
            FoodLenGain = 2,
            GrowthInterval = 6,
            MechanismCap = 4,
        };
        for (int x = 0; x < 5; x++)
        {
            spec.Floor.Add(new Cell(x, 0));
            spec.Floor.Add(new Cell(x, 4));
        }
        for (int y = 0; y < 5; y++)
        {
            spec.Floor.Add(new Cell(0, y));
            spec.Floor.Add(new Cell(4, y));
        }
        for (int y = 1; y <= 3; y++)
        {
            for (int x = 1; x <= 3; x++)
            {
                spec.Obstacles.Add(new Cell(x, y));
            }
        }
        return spec;
    }

    private static Dictionary<int, string> LoadV62AnchorRoutes()
    {
        var routes = new Dictionary<int, string>();
        string golden = Godot.FileAccess.GetFileAsString("res://tests/fixtures/levels_expected.json");
        if (!string.IsNullOrEmpty(golden))
        {
            using JsonDocument doc = JsonDocument.Parse(golden);
            foreach (JsonElement level in doc.RootElement.GetProperty("levels").EnumerateArray())
            {
                routes[level.GetProperty("level_id").GetInt32()] =
                    level.GetProperty("route").GetString() ?? "";
            }
        }
        foreach (int id in new[] { 6, 7 })
        {
            string witness = Godot.FileAccess.GetFileAsString(
                $"res://tests/fixtures/witnesses/level_{id:00}.json");
            if (string.IsNullOrEmpty(witness))
            {
                continue;
            }
            using JsonDocument doc = JsonDocument.Parse(witness);
            routes[id] = doc.RootElement.GetProperty("route").GetString() ?? "";
        }
        return routes;
    }
}
