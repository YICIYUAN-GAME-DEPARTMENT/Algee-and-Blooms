using System.Collections.Generic;
using Godot;

namespace Growth.Algorithms.Search;

/// <summary>
/// 无副作用重放路线并生成逐帧时间线（供 3D 局内动态提示与 2D 编辑器步进回放共用）。
/// 不修改传入的 RuleState，不访问节点 / 场景 / 信号。
/// </summary>
public partial class RouteTimeline : RefCounted
{
    public Godot.Collections.Dictionary Build(RuleState startState, string route)
    {
        var result = new Godot.Collections.Dictionary
        {
            ["valid"] = false,
            ["route"] = route ?? "",
            ["total_steps"] = 0,
            ["frames"] = new Godot.Collections.Array(),
            ["cut_steps"] = new Godot.Collections.Array(),
        };
        if (startState == null)
        {
            return result;
        }

        RuleState sim = startState.CloneRuntime();
        sim.SetEndOnDeadlock(false);

        var frames = new Godot.Collections.Array();
        var cutSteps = new Godot.Collections.Array();
        string safeRoute = route ?? "";

        frames.Add(MakeFrame(0, "", sim, false, Cell.Zero, 0, false, false, false, false, false, false, sim.Head.Equals(sim.Goal)));

        bool allValid = true;
        int stepNum = 0;
        for (int i = 0; i < safeRoute.Length; i++)
        {
            char ch = safeRoute[i];
            Cell d = ch switch
            {
                'A' => new Cell(-1, 0),
                'D' => new Cell(1, 0),
                'W' => new Cell(0, -1),
                'S' => new Cell(0, 1),
                _ => Cell.Zero,
            };
            if (d.Equals(Cell.Zero))
            {
                continue;
            }
            int prevLen = sim.Trail.Count;
            RuleState.StepOutcome outcome = sim.StepCore(d);
            if (outcome.Events.Count == 0)
            {
                allValid = false;
                break;
            }
            stepNum++;

            bool isCut = false;
            Cell cutTarget = Cell.Zero;
            int cutLen = 0;
            bool ateFood = false;
            bool pickedKey = false;
            bool unlockedDoor = false;
            bool triggeredA1 = false;
            bool wiltedB = false;
            bool grew = false;
            bool won = false;

            foreach (RuleEvent ev in outcome.Events)
            {
                switch (ev.Kind)
                {
                    case RuleEventKind.Truncated:
                        isCut = true;
                        cutTarget = ev.Cell;
                        cutLen = prevLen - sim.Trail.Count;
                        break;
                    case RuleEventKind.FoodEaten:
                        ateFood = true;
                        break;
                    case RuleEventKind.KeyCollected:
                        pickedKey = true;
                        if (ev.AddedMechCells != null && ev.AddedMechCells.Count > 0)
                        {
                            unlockedDoor = true;
                        }
                        break;
                    case RuleEventKind.TriggeredBloom:
                        triggeredA1 = true;
                        break;
                    case RuleEventKind.Wilted:
                        wiltedB = true;
                        break;
                    case RuleEventKind.Grew:
                        grew = true;
                        break;
                    case RuleEventKind.Won:
                        won = true;
                        break;
                }
            }

            if (isCut)
            {
                cutSteps.Add(stepNum);
            }
            frames.Add(MakeFrame(stepNum, ch.ToString(), sim, isCut, cutTarget, cutLen,
                ateFood, pickedKey, unlockedDoor, triggeredA1, wiltedB, grew, won));
        }

        result["valid"] = allValid;
        result["total_steps"] = stepNum;
        result["frames"] = frames;
        result["cut_steps"] = cutSteps;
        return result;
    }

    private static Godot.Collections.Dictionary MakeFrame(
        int step,
        string dir,
        RuleState sim,
        bool isCut,
        Cell cutTarget,
        int cutLen,
        bool ateFood,
        bool pickedKey,
        bool unlockedDoor,
        bool triggeredA1,
        bool wiltedB,
        bool grew,
        bool won)
    {
        var trail = new Godot.Collections.Array<Vector2I>();
        foreach (Cell c in sim.Trail)
        {
            trail.Add(new Vector2I(c.X, c.Y));
        }

        var mechCells = sim.GetClaimedCells();
        var lockedDoors = sim.GetLockedDoorCells();

        string tag = "";
        if (won) tag = "goal";
        else if (isCut) tag = "cut";
        else if (unlockedDoor) tag = "door";
        else if (pickedKey) tag = "key";
        else if (triggeredA1) tag = "a1";
        else if (ateFood) tag = "food";
        else if (wiltedB) tag = "b_wilt";
        else if (grew) tag = "grow";

        return new Godot.Collections.Dictionary
        {
            ["step"] = step,
            ["dir"] = dir,
            ["head"] = new Vector2I(sim.Head.X, sim.Head.Y),
            ["trail"] = trail,
            ["is_cut"] = isCut,
            ["cut_target"] = isCut ? new Vector2I(cutTarget.X, cutTarget.Y) : new Vector2I(-1, -1),
            ["cut_len"] = cutLen,
            ["ate_food"] = ateFood,
            ["picked_key"] = pickedKey,
            ["unlocked_door"] = unlockedDoor,
            ["triggered_a1"] = triggeredA1,
            ["wilted_b"] = wiltedB,
            ["grew"] = grew,
            ["won"] = won,
            ["mech_cells"] = mechCells,
            ["locked_doors"] = lockedDoors,
            ["event_tag"] = tag,
        };
    }
}
