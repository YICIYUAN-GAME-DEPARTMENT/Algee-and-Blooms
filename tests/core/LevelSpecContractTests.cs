using System;
using System.Collections.Generic;
using System.Reflection;
using System.Text.Json;
using System.Threading.Tasks;
using Godot;
using Growth.Algorithms;

namespace Growth.Tests;

/// <summary>
/// LevelSpec 数据契约专项：全字段深拷贝、默认值归一、结构校验、JSON 往返、
/// Godot 边界文档的具名读取/快照、RuleState 从同一 LevelSpec 初始化与旧入口行为对拍，
/// 以及手工关卡 Level.build_spec_snapshot 的 schema 合法性。
/// 运行：godot --headless --path . tests/core/LevelSpecContractTests.tscn
/// </summary>
public partial class LevelSpecContractTests : Node
{
    private int _passed;
    private int _failed;

    public override async void _Ready()
    {
        TestCloneFullDeepCopy();
        TestNormalizeAndValidate();
        TestJsonRoundTripAndDocument();
        TestDocumentFromScene();
        TestRuleStateFromSpec();
        await TestHandmadeLevelSnapshot();

        GD.Print($"=== LevelSpecContractTests: {_passed} checks passed, {_failed} failed ===");
        GetTree().Quit(_failed == 0 ? 0 : 1);
    }

    private void Check(bool condition, string name)
    {
        if (condition)
        {
            _passed++;
        }
        else
        {
            _failed++;
            GD.PushError("FAIL " + name);
        }
    }

    private static LevelSpec MakeRichSpec()
    {
        return new LevelSpec
        {
            SchemaVersion = 2,
            GeneratorVersion = 9,
            Seed = 1234567890123L,
            LevelId = 42,
            Name = "契约测试",
            Tier = "hard",
            Origin = new Cell(-2, 3),
            Width = 9,
            Height = 8,
            Floor = new List<Cell> { new(0, 0), new(1, 0), new(2, 1) },
            Obstacles = new List<Cell> { new(3, 1), new(4, 2) },
            Spawn = new Cell(0, 0),
            Goal = new Cell(8, 7),
            Foods = new List<Cell> { new(1, 0), new(2, 1) },
            MechCenters = new List<Cell> { new(4, 4) },
            MechInitialLevels = new List<int> { 2 },
            WiltingCells = new List<Cell> { new(1, 2), new(2, 2) },
            TriggeredBlooms = new List<TriggeredBloomSpec>
            {
                new() { Trigger = new Cell(0, 1), Center = new Cell(5, 5), Level = 2 },
            },
            Keys = new List<KeySpec>
            {
                new() { Cell = new Cell(2, 0), KeyId = 1 },
                new() { Cell = new Cell(3, 0), KeyId = 2 },
            },
            Doors = new List<DoorSpec>
            {
                new() { Cell = new Cell(6, 6), KeyId = 1, RequiredCount = 1 },
                new() { Cell = new Cell(7, 6), KeyId = 2, RequiredCount = 0 },
            },
            InitialMaxLen = 5,
            FoodLenGain = 3,
            GrowthInterval = 4,
            MechanismCap = 2,
            Tags = new List<string> { "tight_budget", "gate_sequence" },
            TagEvidence = new Dictionary<string, string> { ["gate_sequence"] = "g=2", ["tight_budget"] = "steps=14" },
            TargetSteps = 17,
            GenerationSource = "noise",
            BudgetUnits = 12,
            ParamSignature = "5|3|4|2|0,1",
        };
    }

    private static LevelSpec MakePlaySpec()
    {
        var spec = new LevelSpec
        {
            Origin = Cell.Zero,
            Width = 6,
            Height = 6,
            Spawn = new Cell(0, 0),
            Goal = new Cell(5, 5),
            Foods = new List<Cell> { new(2, 0), new(1, 3) },
            MechCenters = new List<Cell> { new(2, 2) },
            MechInitialLevels = new List<int> { 1 },
            InitialMaxLen = 5,
            FoodLenGain = 2,
            GrowthInterval = 2,
            MechanismCap = 2,
            Obstacles = new List<Cell> { new(4, 0), new(4, 1) },
        };
        for (int y = 0; y < 6; y++)
        {
            for (int x = 0; x < 6; x++)
            {
                spec.Floor.Add(new Cell(x, y));
            }
        }
        return spec;
    }

    private static Godot.Collections.Array VecArray(IEnumerable<Cell> cells)
    {
        var arr = new Godot.Collections.Array();
        foreach (Cell c in cells)
        {
            arr.Add(new Vector2I(c.X, c.Y));
        }
        return arr;
    }

    private static Godot.Collections.Array IntArray(IEnumerable<int> values)
    {
        var arr = new Godot.Collections.Array();
        foreach (int v in values)
        {
            arr.Add(v);
        }
        return arr;
    }

    private static Godot.Collections.Array TriggeredArray(IEnumerable<TriggeredBloomSpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (TriggeredBloomSpec tb in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "trigger", new Vector2I(tb.Trigger.X, tb.Trigger.Y) },
                { "center", new Vector2I(tb.Center.X, tb.Center.Y) },
                { "level", tb.Level },
            });
        }
        return arr;
    }

    private static Godot.Collections.Array KeyArray(IEnumerable<KeySpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (KeySpec k in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "cell", new Vector2I(k.Cell.X, k.Cell.Y) },
                { "key_id", k.KeyId },
            });
        }
        return arr;
    }

    private static Godot.Collections.Array DoorArray(IEnumerable<DoorSpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (DoorSpec d in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "cell", new Vector2I(d.Cell.X, d.Cell.Y) },
                { "key_id", d.KeyId },
                { "required_count", d.RequiredCount },
            });
        }
        return arr;
    }

    private LevelSpecOpsDocument LoadSceneDocument(LevelSpec spec)
    {
        var doc = new LevelSpecOpsDocument();
        string error = doc.LoadFromScene(spec.LevelId, spec.Name, new Vector2I(spec.Origin.X, spec.Origin.Y),
            new Vector2I(spec.Width, spec.Height), VecArray(spec.Floor), VecArray(spec.Obstacles),
            new Vector2I(spec.Spawn.X, spec.Spawn.Y), new Vector2I(spec.Goal.X, spec.Goal.Y),
            VecArray(spec.Foods), VecArray(spec.MechCenters), IntArray(spec.MechInitialLevels),
            spec.InitialMaxLen, spec.GrowthInterval, spec.FoodLenGain, spec.MechanismCap,
            VecArray(spec.WiltingCells), TriggeredArray(spec.TriggeredBlooms),
            KeyArray(spec.Keys), DoorArray(spec.Doors));
        Check(error == "", "LoadFromScene 应成功：" + error);
        Check(doc.Loaded, "LoadFromScene 后 Loaded=true");
        return doc;
    }

    private void TestCloneFullDeepCopy()
    {
        LevelSpec src = MakeRichSpec();
        string before = src.ToJson();
        LevelSpec clone = LevelSpecOps.Clone(src);
        Check(clone != null && !ReferenceEquals(src, clone), "Clone 返回新实例");
        Check(clone.ToJson() == before, "Clone 后所有字段 JSON 逐字一致");
        Check(!ReferenceEquals(src.Floor, clone.Floor), "Floor 新列表");
        Check(!ReferenceEquals(src.Obstacles, clone.Obstacles), "Obstacles 新列表");
        Check(!ReferenceEquals(src.Foods, clone.Foods), "Foods 新列表");
        Check(!ReferenceEquals(src.MechCenters, clone.MechCenters), "MechCenters 新列表");
        Check(!ReferenceEquals(src.MechInitialLevels, clone.MechInitialLevels), "MechInitialLevels 新列表");
        Check(!ReferenceEquals(src.WiltingCells, clone.WiltingCells), "WiltingCells 新列表");
        Check(!ReferenceEquals(src.TriggeredBlooms, clone.TriggeredBlooms), "TriggeredBlooms 新列表");
        Check(!ReferenceEquals(src.Keys, clone.Keys), "Keys 新列表");
        Check(!ReferenceEquals(src.Doors, clone.Doors), "Doors 新列表");
        Check(!ReferenceEquals(src.Tags, clone.Tags), "Tags 新列表");
        Check(!ReferenceEquals(src.TagEvidence, clone.TagEvidence), "TagEvidence 新字典");
        Check(src.Floor.Count == 3 && src.Tags.Count == 2 && src.TagEvidence.Count == 2, "源集合有数据可证伪");

        src.Floor.Clear();
        src.Obstacles.Add(new Cell(100, 100));
        src.Foods[0] = new Cell(7, 7);
        src.MechCenters.Clear();
        src.MechInitialLevels[0] = 9;
        src.WiltingCells.Add(new Cell(9, 9));
        src.TriggeredBlooms[0].Level = 4;
        src.Keys[0].KeyId = 99;
        src.Doors[0].RequiredCount = 7;
        src.Tags.Add("mutated");
        src.TagEvidence["gate_sequence"] = "mutated";
        src.Name = "changed";
        src.Seed = 7;
        Check(clone.ToJson() == before, "修改源的全部集合/字段后 Clone 不受影响");
        Check(clone.Floor.Count == 3 && clone.Tags.Count == 2 && clone.TagEvidence["gate_sequence"] == "g=2", "Clone 深副本内容保持原值");
        Check(clone.WiltingCells.Count == 2 && clone.TriggeredBlooms[0].Level == 2
              && clone.Keys[0].KeyId == 1 && clone.Doors[0].RequiredCount == 1 && clone.Doors[1].RequiredCount == 0,
            "Clone 新机关列表与元素深拷贝保持原值");
        Check(LevelSpecOps.Clone(null) == null, "Clone(null) 返回 null");

        int propCount = typeof(LevelSpec).GetProperties(BindingFlags.Public | BindingFlags.Instance).Length;
        Check(propCount >= 30, $"LevelSpec 属性数量 {propCount} >= 30");
    }

    private void TestNormalizeAndValidate()
    {
        var empty = new LevelSpec
        {
            Name = null, Tier = null, GenerationSource = null, ParamSignature = null,
            Floor = null, Obstacles = null, Foods = null, MechCenters = null,
            MechInitialLevels = null, WiltingCells = null, TriggeredBlooms = null,
            Keys = null, Doors = null, Tags = null, TagEvidence = null,
            Width = 11, Height = 12, InitialMaxLen = 5,
        };
        LevelSpec normalized = LevelSpecOps.Normalize(empty);
        Check(ReferenceEquals(empty, normalized), "Normalize 原地返回同一实例");
        Check(empty.Name == "" && empty.Tier == "" && empty.GenerationSource == "" && empty.ParamSignature == "", "空字符串默认值归一");
        Check(empty.Floor != null && empty.Obstacles != null && empty.Foods != null && empty.MechCenters != null, "空单元格列表归一");
        Check(empty.MechInitialLevels != null && empty.WiltingCells != null && empty.TriggeredBlooms != null
              && empty.Keys != null && empty.Doors != null && empty.Tags != null && empty.TagEvidence != null,
            "空等级/新机关/标签/证据容器归一");
        Check(empty.Width == 11 && empty.Height == 12 && empty.InitialMaxLen == 5, "Normalize 不改数值");
        Check(LevelSpecOps.Validate(empty).Length == 0, "归一后的空关卡结构合法");

        var valid = MakeRichSpec();
        Check(LevelSpecOps.Validate(valid).Length == 0, "完整 LevelSpec Validate 通过");
        var bad = MakeRichSpec();
        bad.Width = 0;
        bad.Height = -1;
        bad.Name = null;
        bad.Floor = null;
        string[] errors = LevelSpecOps.Validate(bad);
        Check(errors.Length == 4, "Validate 报告 width/height/name/floor 四项错误，实际 " + errors.Length);
        Check(LevelSpecOps.Validate(null).Length == 1, "Validate(null) 报错");
        Check(LevelSpecOps.Normalize(null) == null, "Normalize(null) 返回 null");

        string v1Json = FileAccess.GetFileAsString("res://tests/fixtures/anchors/level_01.json");
        LevelSpec v1 = LevelSpec.FromJson(v1Json);
        Check(v1.SchemaVersion == 1, "v1 fixture 保持 schema_version=1");
        LevelSpecOps.Normalize(v1);
        Check(LevelSpecOps.Validate(v1).Length == 0, "v1 fixture 归一后 schema 结构合法");
    }

    private void TestJsonRoundTripAndDocument()
    {
        LevelSpec spec = MakeRichSpec();
        string json = spec.ToJson();
        Check(json.Contains("\"schema_version\": 2"), "JSON 使用 snake_case schema_version");
        Check(!json.Contains("\"SchemaVersion\""), "JSON 不泄露 PascalCase 属性名");
        LevelSpec back = LevelSpec.FromJson(json);
        Check(back.ToJson() == json, "LevelSpec JSON round-trip 逐字一致");
        Check(LevelSpecOps.Validate(back).Length == 0, "JSON round-trip 后结构校验通过");

        var doc = new LevelSpecOpsDocument();
        Check(doc.LoadFromJson(json) == "", "Document LoadFromJson 成功");
        Check(doc.Loaded, "Document LoadFromJson 后 Loaded=true");
        Check(doc.ToJson() == json, "Document ToJson 与 LevelSpec JSON 一致");

        PropertyInfo[] props = typeof(LevelSpec).GetProperties(BindingFlags.Public | BindingFlags.Instance);
        Godot.Collections.Dictionary snapshot = doc.ToDictionary();
        Check(snapshot.Count == props.Length, $"快照字段数 {snapshot.Count} == LevelSpec 属性数 {props.Length}");
        foreach (PropertyInfo p in props)
        {
            string key = JsonNamingPolicy.SnakeCaseLower.ConvertName(p.Name);
            Check(snapshot.ContainsKey(key), "快照含字段 " + key);
        }
        Check(snapshot["schema_version"].AsInt32() == 2, "快照 schema_version");
        Check(snapshot["tier"].AsString() == "hard", "快照 tier");
        Check(snapshot["seed"].AsInt64() == 1234567890123L, "快照 long seed 不丢精度");
        Check(snapshot["floor"].AsGodotArray().Count == 3, "快照 floor 数量");
        Check(snapshot["mech_initial_levels"].AsGodotArray().Count == 1, "快照 mech_initial_levels 数量");
        Check(snapshot["wilting_cells"].AsGodotArray().Count == 2, "快照 wilting_cells 数量");
        Check(snapshot["triggered_blooms"].AsGodotArray().Count == 1, "快照 triggered_blooms 数量");
        Check(snapshot["keys"].AsGodotArray().Count == 2, "快照 keys 数量");
        Check(snapshot["doors"].AsGodotArray().Count == 2, "快照 doors 数量");
        Check(snapshot["tags"].AsGodotArray().Count == 2, "快照 tags 数量");
        Check(snapshot["tag_evidence"].AsGodotDictionary()["gate_sequence"].AsString() == "g=2", "快照 tag_evidence 内容");
        LevelSpec fromSnapshot = LevelSpec.FromJson(Godot.Json.Stringify(snapshot));
        Check(fromSnapshot.ToJson() == json, "快照字典 -> LevelSpec JSON 与源一致");

        var bad = new LevelSpecOpsDocument();
        string error = bad.LoadFromJson("{ broken");
        Check(!bad.Loaded && error.Length > 0, "无效 JSON 返回错误且 Loaded=false");
        Check(bad.ToDictionary().Count == 0, "无效文档的快照为空");
        var invalid = new LevelSpecOpsDocument();
        string invalidError = invalid.LoadFromJson("{\"schema_version\":0,\"width\":0,\"height\":0}");
        Check(!invalid.Loaded && invalidError.Length > 0, "结构非法 JSON 被 Document 拒绝");
    }

    private void TestDocumentFromScene()
    {
        LevelSpec spec = MakeRichSpec();
        spec.GenerationSource = "";
        spec.ParamSignature = "";
        spec.TargetSteps = 0;
        spec.BudgetUnits = 0;
        spec.Tags.Clear();
        spec.TagEvidence.Clear();
        spec.GeneratorVersion = 0;
        spec.Tier = "handmade";
        spec.Seed = 0;
        spec.LevelId = 7;
        spec.Name = "手工测试关";
        LevelSpecOpsDocument doc = LoadSceneDocument(spec);
        Check(doc.Spec.ToJson() == spec.ToJson(), "LoadFromScene 生成的 LevelSpec 与旧快照字段值一致");
        Check(doc.Spec.Tier == "handmade" && doc.Spec.GeneratorVersion == 0, "手工关 tier/generator_version 口径");
        Check(doc.GetLevelId() == 7 && doc.GetLevelName() == "手工测试关", "具名 getter: level_id/name");
        Check(doc.GetWidth() == 9 && doc.GetHeight() == 8, "具名 getter: width/height");
        Check(doc.GetSpawn() == new Vector2I(0, 0) && doc.GetGoal() == new Vector2I(8, 7), "具名 getter: spawn/goal");
        Check(doc.GetFloorCells().Count == 3 && doc.GetObstacleCells().Count == 2, "具名 getter: floor/obstacles");
        Check(doc.GetMechInitialLevels().Count == 1 && doc.GetTier() == "handmade", "具名 getter: levels/tier");
        Check(doc.GetWiltingCells().Count == 2 && doc.GetTriggeredBlooms().Count == 1
              && doc.GetKeys().Count == 2 && doc.GetDoors().Count == 2, "具名 getter: B/A1/C 列表");
        Check(doc.GetInitialMaxLen() == 5 && doc.GetFoodLenGain() == 3 && doc.GetGrowthInterval() == 4 && doc.GetMechanismCap() == 2, "具名 getter: 规则数值");

        var snapshot = doc.ToDictionary();
        Check(snapshot.Count == typeof(LevelSpec).GetProperties(BindingFlags.Public | BindingFlags.Instance).Length, "手工关快照字段齐全");
        Check(snapshot["schema_version"].AsInt32() == 2 && snapshot["generator_version"].AsInt32() == 0, "手工关快照 schema/generator 版本");
        Check(snapshot["tier"].AsString() == "handmade" && snapshot["name"].AsString() == "手工测试关", "手工关快照 tier/name");
        Check(snapshot["origin"].AsGodotArray()[0].AsInt32() == -2 && snapshot["origin"].AsGodotArray()[1].AsInt32() == 3, "手工关快照 origin");
        LevelSpec parsed = LevelSpec.FromJson(Godot.Json.Stringify(snapshot));
        LevelSpecOps.Normalize(parsed);
        Check(LevelSpecOps.Validate(parsed).Length == 0, "手工关快照 JSON 合法");
        Check(parsed.ToJson() == doc.ToJson(), "手工关快照与文档 JSON 往返一致");
    }

    private void TestRuleStateFromSpec()
    {
        LevelSpec spec = MakePlaySpec();
        var viaSpec = new RuleState();
        viaSpec.Setup(spec);
        Godot.Collections.Array startViaSpec = viaSpec.Start();

        var viaDocument = new RuleState();
        LevelSpecOpsDocument doc = LoadSceneDocument(spec);
        Check(viaDocument.SetupFromSpec(doc), "RuleState.SetupFromSpec 接受同一文档");
        Godot.Collections.Array startViaDocument = viaDocument.Start();

        var viaLegacy = new RuleState();
        viaLegacy.Setup(new Vector2I(spec.Origin.X, spec.Origin.Y), new Vector2I(spec.Width, spec.Height),
            VecArray(spec.Floor), VecArray(spec.Obstacles), new Vector2I(spec.Spawn.X, spec.Spawn.Y),
            new Vector2I(spec.Goal.X, spec.Goal.Y), VecArray(spec.Foods), VecArray(spec.MechCenters),
            IntArray(spec.MechInitialLevels), spec.InitialMaxLen, spec.GrowthInterval, spec.FoodLenGain, spec.MechanismCap);
        Godot.Collections.Array startViaLegacy = viaLegacy.Start();

        Check(Godot.Json.Stringify(startViaSpec) == Godot.Json.Stringify(startViaDocument), "Start() 初始占格：LevelSpec 与文档路径一致");
        Check(Godot.Json.Stringify(startViaSpec) == Godot.Json.Stringify(startViaLegacy), "Start() 初始占格：LevelSpec 与旧 13 参入口一致");
        Check(viaDocument.Head.Equals(viaSpec.Head) && viaDocument.GetFoodLenGain() == spec.FoodLenGain, "文档路径初始化 spawn/food_len_gain");

        var empty = new RuleState();
        Check(!empty.SetupFromSpec(null), "SetupFromSpec(null) 返回 false");
        Check(!empty.SetupFromSpec(new LevelSpecOpsDocument()), "未加载的文档被拒绝");

        Vector2I[] dirs =
        {
            new(1, 0), new(1, 0), new(1, 0), new(0, 1), new(0, 1), new(1, 0), new(1, 0), new(0, 1),
            new(0, 1), new(-1, 0), new(-1, 0), new(0, -1), new(-1, 0), new(-1, 0), new(0, 1), new(0, 1),
            new(1, 0), new(1, 0), new(1, 0), new(0, 1), new(0, 1), new(0, 1),
        };
        bool anyAccepted = false;
        bool anyGrew = false;
        for (int i = 0; i < dirs.Length; i++)
        {
            Godot.Collections.Dictionary a = viaSpec.Step(dirs[i]);
            Godot.Collections.Dictionary b = viaDocument.Step(dirs[i]);
            Godot.Collections.Dictionary c = viaLegacy.Step(dirs[i]);
            string sa = Godot.Json.Stringify(a);
            Check(sa == Godot.Json.Stringify(b), $"Step[{i}] LevelSpec 与文档路径结果字典一致");
            Check(sa == Godot.Json.Stringify(c), $"Step[{i}] LevelSpec 与旧 13 参入口结果字典一致");
            anyAccepted |= a["accepted"].AsBool();
            anyGrew |= a["grew"].AsBool();
        }
        Check(anyAccepted, "固定走法序列至少一步被接受");
        Check(anyGrew, "固定走法序列触发机关生长（覆盖动态规则）");
        Check(viaDocument.Head.Equals(viaSpec.Head) && viaDocument.Trail.Count == viaSpec.Trail.Count,
            "走法结束后头部与轨迹长度一致");
    }

    private async Task TestHandmadeLevelSnapshot()
    {
        PackedScene packed = GD.Load<PackedScene>("res://Scenes/Levels/Level_01_move.tscn");
        Check(packed != null, "手编关卡场景可加载");
        if (packed == null)
        {
            return;
        }
        Node level = packed.Instantiate();
        level.Set("story_start", "");
        level.Set("story_win", "");
        level.Set("story_fail", "");
        AddChild(level);
        await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);

        Variant snapshotVar = level.Call("build_spec_snapshot");
        Check(snapshotVar.VariantType == Variant.Type.Dictionary, "Level.build_spec_snapshot 返回 Dictionary");
        Godot.Collections.Dictionary snapshot = snapshotVar.AsGodotDictionary();
        int propCount = typeof(LevelSpec).GetProperties(BindingFlags.Public | BindingFlags.Instance).Length;
        Check(snapshot.Count == propCount, $"手工关快照字段数 {snapshot.Count} == LevelSpec 字段数 {propCount}");
        Check(snapshot["schema_version"].AsInt32() == 2 && snapshot["tier"].AsString() == "handmade", "手工关快照 schema_version/tier");
        Check(snapshot["level_id"].AsInt32() == 1 && snapshot["name"].AsString() == "走过去", "手工关快照 level_id/name");
        Check(snapshot["floor"].AsGodotArray().Count > 0 && snapshot["spawn"].AsGodotArray().Count == 2, "手工关快照含 floor/spawn");
        string json = Godot.Json.Stringify(snapshot);
        LevelSpec parsed = LevelSpec.FromJson(json);
        LevelSpecOps.Normalize(parsed);
        Check(LevelSpecOps.Validate(parsed).Length == 0, "手工关快照通过 LevelSpec 校验");
        Check(parsed.ToJson() == LevelSpec.FromJson(parsed.ToJson()).ToJson(), "手工关快照 JSON round-trip");
        Check(parsed.InitialMaxLen > 0 && parsed.GrowthInterval > 0 && parsed.FoodLenGain > 0, "手工关快照含已解析规则数值");

        GodotObject state = level.Get("state").AsGodotObject();
        Check(state != null, "Level.state 已由 LevelSpec 初始化");
        if (state != null)
        {
            Godot.Collections.Array trail = state.Get("trail").AsGodotArray();
            Check(trail.Count >= 1, "Level.state.trail 初始非空（SetupFromSpec 生效）");
            Vector2I spawnCell = state.Get("spawn_cell").AsVector2I();
            Check(spawnCell == new Vector2I(parsed.Spawn.X, parsed.Spawn.Y), "LevelState.spawn_cell 来自同一 LevelSpec");
        }

        level.QueueFree();
        await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
    }
}
