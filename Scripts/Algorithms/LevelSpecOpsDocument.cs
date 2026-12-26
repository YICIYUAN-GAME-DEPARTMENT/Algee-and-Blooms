using System;
using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms;

/// <summary>
/// LevelSpec 的 Godot 边界文档：持有唯一一份 LevelSpec，供 GDScript 的 LevelSpecAdapter 使用。
/// 负责从手工场景数据或生成 JSON 装入、归一/校验，并提供具名 getter、规范 JSON 与快照字典。
/// 不承载玩法规则、数值默认或生成/评分逻辑；字段与 JSON 契约只由 LevelSpec / LevelSpecOps 定义。
/// </summary>
public partial class LevelSpecOpsDocument : RefCounted
{
    /// <summary>唯一持有的 LevelSpec；仅 LoadFromScene / LoadFromJson 成功后替换。</summary>
    public LevelSpec Spec { get; private set; } = new();

    /// <summary>是否已成功装入并通过 LevelSpecOps.Validate；失败时不得用于 RuleState 初始化。</summary>
    public bool Loaded { get; private set; }

    /// <summary>从生成 / 持久化的 LevelSpec JSON 装入；空串表示成功，否则为可上报的错误文本。</summary>
    public string LoadFromJson(string json)
    {
        Loaded = false;
        if (string.IsNullOrWhiteSpace(json))
        {
            return "LevelSpec JSON 为空";
        }
        try
        {
            LevelSpec spec = LevelSpec.FromJson(json);
            LevelSpecOps.Normalize(spec);
            string[] errors = LevelSpecOps.Validate(spec);
            if (errors.Length > 0)
            {
                return "LevelSpec 校验失败：" + string.Join("；", errors);
            }
            Spec = spec;
            Loaded = true;
            return "";
        }
        catch (Exception ex)
        {
            return "LevelSpec JSON 解析失败：" + ex.Message;
        }
    }

    /// <summary>
    /// 从手工关卡场景数据构造一次 LevelSpec（schema_version=2，generator_version=0，tier=handmade）；
    /// 返回空串表示成功。字段与旧 Level.build_spec_snapshot 的 schema 口径一致。
    /// </summary>
    public string LoadFromScene(
        int levelId,
        string levelName,
        Vector2I origin,
        Vector2I size,
        Godot.Collections.Array floorCells,
        Godot.Collections.Array obstacleCells,
        Vector2I spawn,
        Vector2I goal,
        Godot.Collections.Array foods,
        Godot.Collections.Array mechCenters,
        Godot.Collections.Array mechInitialLevels,
        int initialMaxLen,
        int growthInterval,
        int foodLenGain,
        int mechanismCap,
        Godot.Collections.Array wiltingCells = null,
        Godot.Collections.Array triggeredBlooms = null,
        Godot.Collections.Array keys = null,
        Godot.Collections.Array doors = null)
    {
        Loaded = false;
        try
        {
            var spec = new LevelSpec
            {
                SchemaVersion = 2,
                GeneratorVersion = 0,
                Seed = 0,
                LevelId = levelId,
                Name = levelName ?? "",
                Tier = "handmade",
                Origin = new Cell(origin.X, origin.Y),
                Width = size.X,
                Height = size.Y,
                Spawn = new Cell(spawn.X, spawn.Y),
                Goal = new Cell(goal.X, goal.Y),
                InitialMaxLen = initialMaxLen,
                FoodLenGain = foodLenGain,
                GrowthInterval = growthInterval,
                MechanismCap = mechanismCap,
                TargetSteps = 0,
                GenerationSource = "",
                BudgetUnits = 0,
                ParamSignature = "",
            };
            CopyCells(floorCells, spec.Floor);
            CopyCells(obstacleCells, spec.Obstacles);
            CopyCells(foods, spec.Foods);
            CopyCells(mechCenters, spec.MechCenters);
            CopyInts(mechInitialLevels, spec.MechInitialLevels);
            CopyCells(wiltingCells, spec.WiltingCells);
            CopyTriggeredBlooms(triggeredBlooms, spec.TriggeredBlooms);
            CopyKeys(keys, spec.Keys);
            CopyDoors(doors, spec.Doors);
            LevelSpecOps.Normalize(spec);
            string[] errors = LevelSpecOps.Validate(spec);
            if (errors.Length > 0)
            {
                return "LevelSpec 校验失败：" + string.Join("；", errors);
            }
            Spec = spec;
            Loaded = true;
            return "";
        }
        catch (Exception ex)
        {
            return "LevelSpec 场景数据无效：" + ex.Message;
        }
    }

    public int GetSchemaVersion() => Spec.SchemaVersion;
    public int GetLevelId() => Spec.LevelId;
    public string GetLevelName() => Spec.Name;
    public string GetTier() => Spec.Tier;
    public int GetWidth() => Spec.Width;
    public int GetHeight() => Spec.Height;
    public Vector2I GetOrigin() => new(Spec.Origin.X, Spec.Origin.Y);
    public Vector2I GetSize() => new(Spec.Width, Spec.Height);
    public Vector2I GetSpawn() => new(Spec.Spawn.X, Spec.Spawn.Y);
    public Vector2I GetGoal() => new(Spec.Goal.X, Spec.Goal.Y);
    public int GetInitialMaxLen() => Spec.InitialMaxLen;
    public int GetFoodLenGain() => Spec.FoodLenGain;
    public int GetGrowthInterval() => Spec.GrowthInterval;
    public int GetMechanismCap() => Spec.MechanismCap;
    public int GetTargetSteps() => Spec.TargetSteps;
    public Godot.Collections.Array GetFloorCells() => ToVectorArray(Spec.Floor);
    public Godot.Collections.Array GetObstacleCells() => ToVectorArray(Spec.Obstacles);
    public Godot.Collections.Array GetFoodCells() => ToVectorArray(Spec.Foods);
    public Godot.Collections.Array GetMechCenters() => ToVectorArray(Spec.MechCenters);
    public Godot.Collections.Array GetMechInitialLevels() => ToIntArray(Spec.MechInitialLevels);
    public Godot.Collections.Array GetWiltingCells() => ToVectorArray(Spec.WiltingCells);
    public Godot.Collections.Array GetTriggeredBlooms() => ToTriggeredBloomGodotArray(Spec.TriggeredBlooms);
    public Godot.Collections.Array GetKeys() => ToKeyGodotArray(Spec.Keys);
    public Godot.Collections.Array GetDoors() => ToDoorGodotArray(Spec.Doors);

    /// <summary>规范 LevelSpec JSON（字段名 = snake_case，与 LevelSpec.ToJson 完全一致）。</summary>
    public string ToJson() => Spec.ToJson();

    /// <summary>完整 LevelSpec 快照字典（与 JSON 字段同名、同值、同顺序；数组/字典均为新副本）。</summary>
    public Godot.Collections.Dictionary ToDictionary()
    {
        if (!Loaded)
        {
            return new Godot.Collections.Dictionary();
        }
        var spec = Spec;
        return new Godot.Collections.Dictionary
        {
            { "schema_version", spec.SchemaVersion },
            { "generator_version", spec.GeneratorVersion },
            { "seed", spec.Seed },
            { "level_id", spec.LevelId },
            { "name", spec.Name },
            { "tier", spec.Tier },
            { "origin", ToPoint(spec.Origin) },
            { "width", spec.Width },
            { "height", spec.Height },
            { "floor", ToCellPairs(spec.Floor) },
            { "obstacles", ToCellPairs(spec.Obstacles) },
            { "spawn", ToPoint(spec.Spawn) },
            { "goal", ToPoint(spec.Goal) },
            { "foods", ToCellPairs(spec.Foods) },
            { "mech_centers", ToCellPairs(spec.MechCenters) },
            { "mech_initial_levels", ToIntArray(spec.MechInitialLevels) },
            { "wilting_cells", ToCellPairs(spec.WiltingCells) },
            { "triggered_blooms", ToTriggeredBloomDictArray(spec.TriggeredBlooms) },
            { "keys", ToKeyDictArray(spec.Keys) },
            { "doors", ToDoorDictArray(spec.Doors) },
            { "initial_max_len", spec.InitialMaxLen },
            { "food_len_gain", spec.FoodLenGain },
            { "growth_interval", spec.GrowthInterval },
            { "mechanism_cap", spec.MechanismCap },
            { "tags", ToStringArray(spec.Tags) },
            { "tag_evidence", ToStringDictionary(spec.TagEvidence) },
            { "target_steps", spec.TargetSteps },
            { "generation_source", spec.GenerationSource },
            { "budget_units", spec.BudgetUnits },
            { "param_signature", spec.ParamSignature },
        };
    }

    private static void CopyTriggeredBlooms(Godot.Collections.Array raw, List<TriggeredBloomSpec> target)
    {
        if (raw == null)
        {
            return;
        }
        foreach (Variant v in raw)
        {
            Godot.Collections.Dictionary d = v.AsGodotDictionary();
            Vector2I trig = d.ContainsKey("trigger") ? d["trigger"].AsVector2I() : Vector2I.Zero;
            Vector2I ctr = d.ContainsKey("center") ? d["center"].AsVector2I() : Vector2I.Zero;
            int lv = d.ContainsKey("level") ? d["level"].AsInt32() : 1;
            target.Add(new TriggeredBloomSpec
            {
                Trigger = new Cell(trig.X, trig.Y),
                Center = new Cell(ctr.X, ctr.Y),
                Level = lv,
            });
        }
    }

    private static Godot.Collections.Array ToTriggeredBloomGodotArray(IEnumerable<TriggeredBloomSpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (TriggeredBloomSpec item in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "trigger", new Vector2I(item.Trigger.X, item.Trigger.Y) },
                { "center", new Vector2I(item.Center.X, item.Center.Y) },
                { "level", item.Level },
            });
        }
        return arr;
    }

    private static Godot.Collections.Array ToTriggeredBloomDictArray(IEnumerable<TriggeredBloomSpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (TriggeredBloomSpec item in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "trigger", ToPoint(item.Trigger) },
                { "center", ToPoint(item.Center) },
                { "level", item.Level },
            });
        }
        return arr;
    }

    private static void CopyKeys(Godot.Collections.Array raw, List<KeySpec> target)
    {
        if (raw == null)
        {
            return;
        }
        foreach (Variant v in raw)
        {
            Godot.Collections.Dictionary d = v.AsGodotDictionary();
            Vector2I cell = d.ContainsKey("cell") ? d["cell"].AsVector2I() : Vector2I.Zero;
            int keyId = d.ContainsKey("key_id") ? d["key_id"].AsInt32() : 0;
            target.Add(new KeySpec
            {
                Cell = new Cell(cell.X, cell.Y),
                KeyId = Math.Max(0, keyId),
            });
        }
    }

    private static void CopyDoors(Godot.Collections.Array raw, List<DoorSpec> target)
    {
        if (raw == null)
        {
            return;
        }
        foreach (Variant v in raw)
        {
            Godot.Collections.Dictionary d = v.AsGodotDictionary();
            Vector2I cell = d.ContainsKey("cell") ? d["cell"].AsVector2I() : Vector2I.Zero;
            int keyId = d.ContainsKey("key_id") ? d["key_id"].AsInt32() : 0;
            int req = d.ContainsKey("required_count") ? d["required_count"].AsInt32() : 1;
            target.Add(new DoorSpec
            {
                Cell = new Cell(cell.X, cell.Y),
                KeyId = Math.Max(0, keyId),
                RequiredCount = Math.Max(0, req),
            });
        }
    }

    private static Godot.Collections.Array ToKeyGodotArray(IEnumerable<KeySpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (KeySpec item in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "cell", new Vector2I(item.Cell.X, item.Cell.Y) },
                { "key_id", item.KeyId },
            });
        }
        return arr;
    }

    private static Godot.Collections.Array ToDoorGodotArray(IEnumerable<DoorSpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (DoorSpec item in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "cell", new Vector2I(item.Cell.X, item.Cell.Y) },
                { "key_id", item.KeyId },
                { "required_count", item.RequiredCount },
            });
        }
        return arr;
    }

    private static Godot.Collections.Array ToKeyDictArray(IEnumerable<KeySpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (KeySpec item in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "cell", ToPoint(item.Cell) },
                { "key_id", item.KeyId },
            });
        }
        return arr;
    }

    private static Godot.Collections.Array ToDoorDictArray(IEnumerable<DoorSpec> items)
    {
        var arr = new Godot.Collections.Array();
        foreach (DoorSpec item in items)
        {
            arr.Add(new Godot.Collections.Dictionary
            {
                { "cell", ToPoint(item.Cell) },
                { "key_id", item.KeyId },
                { "required_count", item.RequiredCount },
            });
        }
        return arr;
    }

    private static void CopyCells(Godot.Collections.Array raw, List<Cell> target)
    {
        if (raw == null)
        {
            return;
        }
        foreach (Variant v in raw)
        {
            Vector2I c = v.AsVector2I();
            target.Add(new Cell(c.X, c.Y));
        }
    }

    private static void CopyInts(Godot.Collections.Array raw, List<int> target)
    {
        if (raw == null)
        {
            return;
        }
        foreach (Variant v in raw)
        {
            target.Add(v.AsInt32());
        }
    }

    private static Godot.Collections.Array ToVectorArray(IEnumerable<Cell> cells)
    {
        var arr = new Godot.Collections.Array();
        foreach (Cell c in cells)
        {
            arr.Add(new Vector2I(c.X, c.Y));
        }
        return arr;
    }

    private static Godot.Collections.Array ToCellPairs(IEnumerable<Cell> cells)
    {
        var arr = new Godot.Collections.Array();
        foreach (Cell c in cells)
        {
            arr.Add(ToPoint(c));
        }
        return arr;
    }

    private static Godot.Collections.Array ToPoint(Cell c)
    {
        var arr = new Godot.Collections.Array();
        arr.Add(c.X);
        arr.Add(c.Y);
        return arr;
    }

    private static Godot.Collections.Array ToIntArray(IEnumerable<int> values)
    {
        var arr = new Godot.Collections.Array();
        foreach (int v in values)
        {
            arr.Add(v);
        }
        return arr;
    }

    private static Godot.Collections.Array ToStringArray(IEnumerable<string> values)
    {
        var arr = new Godot.Collections.Array();
        foreach (string v in values)
        {
            arr.Add(v ?? "");
        }
        return arr;
    }

    private static Godot.Collections.Dictionary ToStringDictionary(Dictionary<string, string> values)
    {
        var dict = new Godot.Collections.Dictionary();
        foreach (KeyValuePair<string, string> kv in values)
        {
            dict[kv.Key] = kv.Value ?? "";
        }
        return dict;
    }
}
