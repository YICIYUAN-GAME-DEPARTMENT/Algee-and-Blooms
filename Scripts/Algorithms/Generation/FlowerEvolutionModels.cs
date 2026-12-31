using System;

namespace Growth.Algorithms.Generation;

public enum EvolutionBudgetMode
{
    Fast,      // Loading foreground: low-latency per-tier budget
    Deep,      // Plan B background prefetch: generous per-tier budget (up to 50s for expert)
    Bench,     // Offline / headless bench: deterministic iteration cap, generous wall cap
}

public sealed class FlowerEvolutionOptions
{
    public int ActId = 1;
    public EvolutionBudgetMode Mode = EvolutionBudgetMode.Fast;
    public int Restarts = 0;            // 0 = use Mode default
    public int MutationsPerRestart = 0; // 0 = use Mode default
    public double MaxWallMs = 0;        // 0 = use Mode default
    public int ScreenSolveBudget = 80_000;
    public int CounterfactualBudget = 55_000;
    public int FinalSolveBudget = 800_000;
    /// <summary>软收口谓词：停止发起新 restart / 新变异，保留当前最优进入优雅收尾。</summary>
    public Func<bool> SoftStop;
}

public sealed class FlowerEvolutionMetrics
{
    public string Topology = "";
    public int Steps;
    public int StaticDist;
    public int WalkableCells;
    public int Cuts;
    public int MaxCutLen;
    public int ShieldCellTurns;
    public int ShieldPulses;
    public int NearMissPulses;
    public bool ShieldNecessary;       // EnableShield=false -> UNSOLVABLE or steps >= full+2
    public bool ShieldHardRequired;    // EnableShield=false -> UNSOLVABLE
    public bool NoCutBlocked;          // MaxCutCells=0 -> UNSOLVABLE or steps >= full+2
    public bool ShortCutBlocked;       // MaxCutCells=1 -> UNSOLVABLE or steps >= full+2
    public int ActiveMechs;            // flowers that shield/bite/alter optimal route
    public int TightMechs;             // flowers where initial_level+1 flips to UNSOLVABLE
    public int DeadFoods;
    public int GreedyPassedCount;      // 0..4: how many naive human-proxy policies won
    public bool GreedyEvaluated = true;
    public int LowTurnProbePassed;     // 0..2: read-only low-turn/no-cut diagnostic probes
    public bool NoCutHardRequired;     // MaxCutCells=0 -> UNSOLVABLE
    public bool ShortCutHardRequired;  // MaxCutCells=1 -> UNSOLVABLE
    public string NoCutStatus = "";
    public int NoCutCounterexampleSteps = -1;
    public string NoCutCounterexampleRoute = "";
    public string NoShieldStatus = "";
    public int NoShieldCounterexampleSteps = -1;
    public string NoShieldCounterexampleRoute = "";
    public string GreedyCounterexampleRoute = "";
    public string LowTurnCounterexampleRoute = "";
    public string IntentCounterexampleRoute = "";
    public bool FirstFoodNonNearest;   // optimal route eats a strictly farther food from Spawn first
    public int MinInitialMechLevel;    // minimum initial_level across mechanisms (0 if none)
    public int UrgentMechs;            // count of mechanisms with initial_level >= -2
    public int InitialBodyBudget;      // InitialMaxLen + FoodLenGain (0 if unspecified)
    public int WiltingCount;
    public int WiltingBlocks;
    public int WiltingStepped;
    public int WiltingPreservedThenStepped;
    public bool WiltingNecessary;
    public bool WiltingHardRequired;
    public bool WiltingPreserveProven;
    public int TriggeredCount;
    public int ActiveTriggeredCount;
    public int TriggeredActivated;
    public int TriggeredBloomCells;
    public int TriggeredBodyHole;
    public int TriggeredChainCount;
    public bool TriggeredNecessary;
    public bool A1BodyHoleProven;
    public bool A1PrecollectProven;
    public int EffectiveTrapFoods;
    public int DoorCount;
    public int KeyCount;
    public int DoorsUnlocked;
    public int DoorsCrossed;
    public int KeysCollected;
    public bool DoorNecessary;
    public bool LockedDoorBlockProven;
    public bool DelayedUnlockProven;
    public int ScreenExpanded;
    public int FinalExpanded;
    public int DoorBlockedGrowthCount;
    public int WiltingBlockedA1Count;
    public int A1ThreatenedResourceCount;
    public int LocalOverlapPairs;
    public int NecessaryMechanicTypes;
    public double PuzzleDensity;
    public double Fatigue;
    public double FatigueSoftCap;
    public int CegisSqueezedCount;
    public double Fitness;
    public int Evaluations;
    public int AcceptedMutations;
    public long ElapsedMs;
    public string CoreHash = "";
}

public sealed class FlowerEvolutionResult
{
    public bool Success;
    public LevelSpec Spec;
    public string Route = "";
    public int Steps;
    public FlowerEvolutionMetrics Metrics = new();
    public string Reason = "";
}
