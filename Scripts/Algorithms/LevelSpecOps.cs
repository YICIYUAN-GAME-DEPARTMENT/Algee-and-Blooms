using System;
using System.Collections.Generic;

namespace Growth.Algorithms;

/// <summary>
/// LevelSpec 的唯一通用操作：完整深拷贝、默认值归一、结构校验。
/// 字段清单只来自 LevelSpec 本身；不包含生成 / 评分 / 规则语义，也不在其中改玩法数值。
/// 调用方：生成器 / 评分器的 CloneSpec 薄包装、LevelSpecOpsDocument 的 GDScript 边界。
/// </summary>
public static class LevelSpecOps
{
    /// <summary>全字段深拷贝（列表、字典均为新容器；Cell / int / string 值类型或不可变类型逐项复制）。</summary>
    public static LevelSpec Clone(LevelSpec source)
    {
        if (source == null)
        {
            return null;
        }
        return new LevelSpec
        {
            SchemaVersion = source.SchemaVersion,
            GeneratorVersion = source.GeneratorVersion,
            Seed = source.Seed,
            LevelId = source.LevelId,
            Name = source.Name ?? "",
            Tier = source.Tier ?? "",
            Origin = source.Origin,
            Width = source.Width,
            Height = source.Height,
            Floor = CopyList(source.Floor),
            Obstacles = CopyList(source.Obstacles),
            Spawn = source.Spawn,
            Goal = source.Goal,
            Foods = CopyList(source.Foods),
            MechCenters = CopyList(source.MechCenters),
            MechInitialLevels = source.MechInitialLevels == null ? new List<int>() : new List<int>(source.MechInitialLevels),
            WiltingCells = CopyList(source.WiltingCells),
            TriggeredBlooms = CopyTriggeredBlooms(source.TriggeredBlooms),
            Keys = CopyKeys(source.Keys),
            Doors = CopyDoors(source.Doors),
            InitialMaxLen = source.InitialMaxLen,
            FoodLenGain = source.FoodLenGain,
            GrowthInterval = source.GrowthInterval,
            MechanismCap = source.MechanismCap,
            Tags = source.Tags == null ? new List<string>() : new List<string>(source.Tags),
            TagEvidence = source.TagEvidence == null
                ? new Dictionary<string, string>()
                : new Dictionary<string, string>(source.TagEvidence),
            TargetSteps = source.TargetSteps,
            GenerationSource = source.GenerationSource ?? "",
            BudgetUnits = source.BudgetUnits,
            ParamSignature = source.ParamSignature ?? "",
        };
    }

    /// <summary>默认值归一：只补 null 的引用字段（默认字符串为空串、列表/字典为空容器）；不改任何数值或已有字段值。</summary>
    public static LevelSpec Normalize(LevelSpec spec)
    {
        if (spec == null)
        {
            return null;
        }
        spec.Name ??= "";
        spec.Tier ??= "";
        spec.GenerationSource ??= "";
        spec.ParamSignature ??= "";
        spec.Floor ??= new List<Cell>();
        spec.Obstacles ??= new List<Cell>();
        spec.Foods ??= new List<Cell>();
        spec.MechCenters ??= new List<Cell>();
        spec.MechInitialLevels ??= new List<int>();
        spec.WiltingCells ??= new List<Cell>();
        spec.TriggeredBlooms ??= new List<TriggeredBloomSpec>();
        spec.Keys ??= new List<KeySpec>();
        spec.Doors ??= new List<DoorSpec>();
        spec.Tags ??= new List<string>();
        spec.TagEvidence ??= new Dictionary<string, string>();
        return spec;
    }

    /// <summary>结构校验；返回空数组表示合法。只检查契约完整性，不裁剪/不重写规则数值。</summary>
    public static string[] Validate(LevelSpec spec)
    {
        var errors = new List<string>();
        if (spec == null)
        {
            errors.Add("LevelSpec 为空");
            return errors.ToArray();
        }
        if (spec.SchemaVersion < 1)
        {
            errors.Add("schema_version 必须 >= 1");
        }
        if (spec.Width <= 0)
        {
            errors.Add("width 必须 > 0");
        }
        if (spec.Height <= 0)
        {
            errors.Add("height 必须 > 0");
        }
        RequireText(errors, spec.Name, "name");
        RequireText(errors, spec.Tier, "tier");
        RequireText(errors, spec.GenerationSource, "generation_source");
        RequireText(errors, spec.ParamSignature, "param_signature");
        RequireNonNull(errors, spec.Floor, "floor");
        RequireNonNull(errors, spec.Obstacles, "obstacles");
        RequireNonNull(errors, spec.Foods, "foods");
        RequireNonNull(errors, spec.MechCenters, "mech_centers");
        RequireNonNull(errors, spec.MechInitialLevels, "mech_initial_levels");
        RequireNonNull(errors, spec.WiltingCells, "wilting_cells");
        RequireNonNull(errors, spec.TriggeredBlooms, "triggered_blooms");
        RequireNonNull(errors, spec.Keys, "keys");
        RequireNonNull(errors, spec.Doors, "doors");
        RequireNonNull(errors, spec.Tags, "tags");
        RequireNonNull(errors, spec.TagEvidence, "tag_evidence");
        return errors.ToArray();
    }

    private static List<Cell> CopyList(List<Cell> source)
    {
        return source == null ? new List<Cell>() : new List<Cell>(source);
    }

    private static List<TriggeredBloomSpec> CopyTriggeredBlooms(List<TriggeredBloomSpec> source)
    {
        var copy = new List<TriggeredBloomSpec>();
        if (source == null)
        {
            return copy;
        }
        foreach (TriggeredBloomSpec item in source)
        {
            if (item == null)
            {
                continue;
            }
            copy.Add(new TriggeredBloomSpec
            {
                Trigger = item.Trigger,
                Center = item.Center,
                Level = item.Level,
            });
        }
        return copy;
    }

    private static List<KeySpec> CopyKeys(List<KeySpec> source)
    {
        var copy = new List<KeySpec>();
        if (source == null)
        {
            return copy;
        }
        foreach (KeySpec item in source)
        {
            if (item == null)
            {
                continue;
            }
            copy.Add(new KeySpec
            {
                Cell = item.Cell,
                KeyId = item.KeyId,
            });
        }
        return copy;
    }

    private static List<DoorSpec> CopyDoors(List<DoorSpec> source)
    {
        var copy = new List<DoorSpec>();
        if (source == null)
        {
            return copy;
        }
        foreach (DoorSpec item in source)
        {
            if (item == null)
            {
                continue;
            }
            copy.Add(new DoorSpec
            {
                Cell = item.Cell,
                KeyId = item.KeyId,
                RequiredCount = item.RequiredCount,
            });
        }
        return copy;
    }

    private static void RequireText(List<string> errors, string value, string name)
    {
        if (value == null)
        {
            errors.Add(name + " 不能为空");
        }
    }

    private static void RequireNonNull<T>(List<string> errors, T value, string name) where T : class
    {
        if (value == null)
        {
            errors.Add(name + " 不能为空");
        }
    }
}
