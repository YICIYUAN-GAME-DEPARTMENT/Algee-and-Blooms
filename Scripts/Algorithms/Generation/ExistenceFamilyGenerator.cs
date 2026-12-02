using System;
using System.Collections.Generic;
using Growth.Algorithms.Search;

namespace Growth.Algorithms.Generation;

/// <summary>v6.1 §3.3 七个生成族（P1 先落地 L1–L4，P2 再补 L5–L7）。</summary>
public enum ExistenceFamily
{
    /// <summary>L1：开放路径，无食物 / 机关，s-g 距离带。</summary>
    OpenPath,
    /// <summary>L2：食物链，食物在路径带上，长度收紧。</summary>
    FoodChain,
    /// <summary>L3：少量障碍制造绕行。</summary>
    ObstacleDetour,
    /// <summary>L4：开阔地 + 单机关脉冲。</summary>
    MechPulse,
    /// <summary>L5：食物顺序 + 门时序（P2）。</summary>
    FoodGate,
    /// <summary>L6：长身体 + 多机关 + 多解（P2）。</summary>
    LongBodyGate,
    /// <summary>L7：环闭合 + 身长预算 + 长截断（P2）。</summary>
    RingForcedCut,
}

public sealed class FamilyGenerationOptions
{
    /// <summary>结构候选重试次数（每次重采样尺寸 / 端点 / 实体）。</summary>
    public int MaxAttempts = 16;
    public int NodeBudget = 2_000_000;
    public bool EnableShield = true;
}

public sealed class FamilyGenerationResult
{
    public bool Success;
    public ExistenceFamily Family;
    public LevelSpec Spec;
    public int Tmax;
    public ExistenceResult Existence;
    public int Attempts;
    public string Reason = "";
    /// <summary>最后一次结构候选（失败诊断用；成功时与 Spec 相同）。</summary>
    public LevelSpec LastSpec;
}

/// <summary>
/// v6.1 存在性优先生成族（P1：OpenPath / FoodChain / ObstacleDetour / MechPulse）。
/// 流程：族结构 + 参数采样 → 只做 Exists(L, Tmax) 判定 → 通过即返回 spec，不输出路线。
/// 结构不变量由各族构建规则保证；证书 / 多重解 / band 留给生成后后台分析。
/// </summary>
public static class ExistenceFamilyGenerator
{
    public static readonly ExistenceFamily[] P1Families =
    {
        ExistenceFamily.OpenPath,
        ExistenceFamily.FoodChain,
        ExistenceFamily.ObstacleDetour,
        ExistenceFamily.MechPulse,
    };

    private sealed class Profile
    {
        public int MinArea;
        public int MaxArea;
        public int MinFoods;
        public int MaxFoods;
        public int MinObstacles;
        public int MaxObstacles;
        public int MinMechs;
        public int MaxMechs;
        public int InitialMaxLen;
        /// <summary>0 = 与 InitialMaxLen 相同。</summary>
        public int InitialMaxLenMax;
        public int FoodLenGain;
        /// <summary>0 = 与 FoodLenGain 相同。</summary>
        public int FoodLenGainMax;
        public int MinInterval;
        public int MaxInterval;
        public int MinTmax;
        public int MaxTmax;
        /// <summary>障碍百分比（>0 时优先于 Min/MaxObstacles）。</summary>
        public double MinObstacleRatio;
        public double MaxObstacleRatio;
        public int MinMechLevel;
        public int MaxMechLevel;
        /// <summary>身长 / 食物参数的采样上限百分比（100 = 全范围；50 = 只取低半段）。</summary>
        public int BodySamplePercent = 100;
        /// <summary>是否允许机关中心压到规范路径上（负阶段延迟脉冲，制造门与截断）。</summary>
        public bool AllowOnPathMechs;
        /// <summary>是否预置带缺口的隔墙，强制长绕行（L6 门结构）。</summary>
        public bool ForceGateWalls;
        /// <summary>s-g 最短距离相对 Tmax 的留白（终点侧）。</summary>
        public int DistanceSlack;
        public string Tier = "normal";

        public static Profile For(ExistenceFamily family)
        {
            return family switch
            {
                ExistenceFamily.OpenPath => new Profile
                {
                    MinArea = 40, MaxArea = 60,
                    MinFoods = 0, MaxFoods = 0,
                    MinObstacles = 0, MaxObstacles = 0,
                    MinMechs = 0, MaxMechs = 0,
                    InitialMaxLen = 12, FoodLenGain = 99,
                    MinInterval = 99, MaxInterval = 99,
                    MinTmax = 7, MaxTmax = 11,
                    DistanceSlack = 0,
                },
                ExistenceFamily.FoodChain => new Profile
                {
                    MinArea = 55, MaxArea = 75,
                    MinFoods = 1, MaxFoods = 2,
                    MinObstacles = 0, MaxObstacles = 0,
                    MinMechs = 0, MaxMechs = 0,
                    InitialMaxLen = 3, FoodLenGain = 4,
                    MinInterval = 99, MaxInterval = 99,
                    MinTmax = 10, MaxTmax = 15,
                    DistanceSlack = 3,
                },
                ExistenceFamily.ObstacleDetour => new Profile
                {
                    MinArea = 65, MaxArea = 85,
                    MinFoods = 1, MaxFoods = 2,
                    MinObstacles = 1, MaxObstacles = 4,
                    MinMechs = 0, MaxMechs = 0,
                    InitialMaxLen = 6, FoodLenGain = 3,
                    MinInterval = 99, MaxInterval = 99,
                    MinTmax = 16, MaxTmax = 22,
                    DistanceSlack = 4,
                },
                ExistenceFamily.MechPulse => new Profile
                {
                    MinArea = 75, MaxArea = 95,
                    MinFoods = 1, MaxFoods = 3,
                    MinObstacles = 0, MaxObstacles = 0,
                    MinMechs = 1, MaxMechs = 1,
                    InitialMaxLen = 9, FoodLenGain = 9,
                    MinInterval = 3, MaxInterval = 4,
                    MinTmax = 15, MaxTmax = 20,
                    DistanceSlack = 4,
                },
                ExistenceFamily.FoodGate => new Profile
                {
                    MinArea = 130, MaxArea = 160,
                    MinFoods = 3, MaxFoods = 5,
                    MinObstacleRatio = 0.15, MaxObstacleRatio = 0.20,
                    MinMechs = 2, MaxMechs = 4,
                    InitialMaxLen = 7, FoodLenGain = 4,
                    MinInterval = 6, MaxInterval = 6,
                    MinTmax = 18, MaxTmax = 24,
                    DistanceSlack = 4,
                },
                ExistenceFamily.LongBodyGate => new Profile
                {
                    MinArea = 90, MaxArea = 110,
                    MinFoods = 2, MaxFoods = 4,
                    MinObstacleRatio = 0.20, MaxObstacleRatio = 0.25,
                    MinMechs = 3, MaxMechs = 5,
                    InitialMaxLen = 2, InitialMaxLenMax = 4,
                    FoodLenGain = 7, FoodLenGainMax = 9,
                    MinInterval = 6, MaxInterval = 6,
                    MinTmax = 30, MaxTmax = 36,
                    MinMechLevel = -6, MaxMechLevel = -2,
                    BodySamplePercent = 50,
                    AllowOnPathMechs = true,
                    ForceGateWalls = true,
                    DistanceSlack = 4,
                    Tier = "hard",
                },
                ExistenceFamily.RingForcedCut => new Profile
                {
                    MinArea = 100, MaxArea = 120,
                    MinFoods = 4, MaxFoods = 6,
                    MinObstacleRatio = 0.30, MaxObstacleRatio = 0.40,
                    MinMechs = 2, MaxMechs = 2,
                    InitialMaxLen = 6, InitialMaxLenMax = 8,
                    FoodLenGain = 4, FoodLenGainMax = 6,
                    MinInterval = 6, MaxInterval = 6,
                    MinTmax = 45, MaxTmax = 55,
                    MinMechLevel = -6, MaxMechLevel = -3,
                    DistanceSlack = 6,
                    Tier = "expert",
                },
                _ => null,
            };
        }
    }

    public static bool IsImplemented(ExistenceFamily family)
    {
        return Profile.For(family) != null;
    }

    /// <summary>GenerationJob 入口：按档位选族并只做存在性门；路线留给后台补齐。</summary>
    internal static RouteFirstGenerator.AttemptResult RunAttempt(
        GeneratorConfig cfg, int targetSteps, int cand, int attempt)
    {
        // 质量分支：hard/expert 需要 FC1/TE2 承诺结构，随机存在性族无法自然产出，
        // 复用已验证的 Commitment 环岛 / 长身合成；normal 继续走存在性优先。
        if (cfg.Difficulty is "hard" or "expert")
        {
            return CommitmentSynthesizer.RunAttempt(cfg, targetSteps, cand, attempt);
        }
        _ = targetSteps;
        ExistenceFamily family = ChooseFamily(cfg, cand, attempt);
        long seed = cfg.Seed + (long)cand * 1_000_003L + attempt;
        FamilyGenerationResult generated = Generate(family, seed, new FamilyGenerationOptions
        {
            MaxAttempts = Math.Max(cfg.MaxAttempts, 8),
        });
        if (!generated.Success || generated.Spec == null)
        {
            return new RouteFirstGenerator.AttemptResult(false, null,
                $"existence {family}: {generated.Reason}", 0.5);
        }

        var metrics = new Dictionary<string, double>
        {
            ["existence_steps"] = generated.Existence?.Steps ?? -1,
            ["existence_tmax"] = generated.Tmax,
            ["existence_family_code"] = (int)family,
        };
        var result = new GenerationResult
        {
            Success = true,
            Spec = generated.Spec,
            Solution = new LevelSolution
            {
                Status = "PENDING",
                Steps = 0,
                Route = "",
            },
            Score = new LevelScore
            {
                Total = 0,
                Difficulty = 0,
                Quality = 0,
                ScoringVersion = 6,
                Metrics = new Dictionary<string, double>(metrics),
                TargetSteps = 0,
            },
            Metrics = metrics,
            Reason = "存在性通过",
            GenerationMode = "existence",
            TemplateId = family.ToString(),
            Attempts = generated.Attempts,
            TargetSteps = 0,
            TargetDelta = 0,
            TargetMiss = false,
            ExistenceStatus = "solvable",
            RouteStatus = "pending",
            Tmax = generated.Tmax,
            ExistenceSteps = generated.Existence?.Steps ?? -1,
        };
        return new RouteFirstGenerator.AttemptResult(true, result, "", 1.0);
    }

    /// <summary>按请求档位在族池内确定性选族；expert 只出 L6/L7，避免名不副实。</summary>
    private static ExistenceFamily ChooseFamily(GeneratorConfig cfg, int cand, int attempt)
    {
        ExistenceFamily[] pool = cfg.Difficulty switch
        {
            "expert" => new[]
            {
                ExistenceFamily.LongBodyGate,
                ExistenceFamily.RingForcedCut,
                ExistenceFamily.RingForcedCut,
            },
            "hard" => new[]
            {
                ExistenceFamily.FoodGate,
                ExistenceFamily.LongBodyGate,
                ExistenceFamily.MechPulse,
                ExistenceFamily.RingForcedCut,
            },
            _ => new[]
            {
                ExistenceFamily.OpenPath,
                ExistenceFamily.FoodChain,
                ExistenceFamily.ObstacleDetour,
                ExistenceFamily.MechPulse,
                ExistenceFamily.FoodGate,
            },
        };
        var rng = new DeterministicRng(
            (ulong)cfg.Seed * 0xD6E8FEB86659FD93UL
            + (ulong)Math.Max(0, cfg.LevelIndex) * 0x9E3779B97F4A7C15UL
            + (ulong)cand * 0x94D049BB133111EBUL
            + (ulong)attempt * 0xBF58476D1CE4E5B9UL);
        return pool[rng.NextInt(pool.Length)];
    }

    public static bool TryParseFamily(string name, out ExistenceFamily family)
    {
        switch ((name ?? "").Trim().ToLowerInvariant())
        {
            case "openpath":
            case "open_path":
            case "l1":
                family = ExistenceFamily.OpenPath;
                return true;
            case "foodchain":
            case "food_chain":
            case "l2":
                family = ExistenceFamily.FoodChain;
                return true;
            case "obstacledetour":
            case "obstacle_detour":
            case "l3":
                family = ExistenceFamily.ObstacleDetour;
                return true;
            case "mechpulse":
            case "mech_pulse":
            case "l4":
                family = ExistenceFamily.MechPulse;
                return true;
            case "foodgate":
            case "food_gate":
            case "l5":
                family = ExistenceFamily.FoodGate;
                return true;
            case "longbodygate":
            case "long_body_gate":
            case "l6":
                family = ExistenceFamily.LongBodyGate;
                return true;
            case "ringforcedcut":
            case "ring_forced_cut":
            case "l7":
                family = ExistenceFamily.RingForcedCut;
                return true;
            default:
                family = ExistenceFamily.OpenPath;
                return false;
        }
    }

    /// <summary>
    /// 按族生成一个仅通过存在性门的关卡；失败时携带最后一次判定原因。
    /// 同 seed / 族 / 选项的结果确定。
    /// </summary>
    public static FamilyGenerationResult Generate(
        ExistenceFamily family, long seed, FamilyGenerationOptions options = null)
    {
        options ??= new FamilyGenerationOptions();
        var result = new FamilyGenerationResult { Family = family };
        Profile profile = Profile.For(family);
        if (profile == null)
        {
            result.Reason = $"{family} 尚未实现（P2）";
            return result;
        }

        int attempts = Math.Max(1, options.MaxAttempts);
        ulong familySalt = FamilySalt(family);
        for (int attempt = 0; attempt < attempts; attempt++)
        {
            var rng = new DeterministicRng(
                (ulong)seed * 0x9E3779B97F4A7C15UL
                + familySalt
                + (ulong)attempt * 0xBF58476D1CE4E5B9UL);
            int tmax = profile.MinTmax + rng.NextInt(profile.MaxTmax - profile.MinTmax + 1);
            LevelSpec spec = BuildCandidate(family, profile, seed, attempt, tmax, rng);
            if (spec == null)
            {
                result.Reason = "结构采样失败";
                continue;
            }
            result.LastSpec = spec;

            ExistenceResult existence =
                ExistenceVerifier.ThreadProbe.Verify(spec, tmax, options.NodeBudget);
            result.Attempts = attempt + 1;
            result.Tmax = tmax;
            result.Existence = existence;
            if (existence == null || existence.Status != ExistenceResult.Solvable)
            {
                result.Reason = existence == null
                    ? "存在性判定缺失"
                    : $"{existence.Status}: {existence.Reason}";
                continue;
            }

            result.Success = true;
            result.Spec = spec;
            result.Reason = "存在性通过";
            return result;
        }

        result.Attempts = attempts;
        if (string.IsNullOrEmpty(result.Reason))
        {
            result.Reason = "多次结构采样均未通过存在性";
        }
        return result;
    }

    private static ulong FamilySalt(ExistenceFamily family)
    {
        return family switch
        {
            ExistenceFamily.OpenPath => 0x11UL,
            ExistenceFamily.FoodChain => 0x22UL,
            ExistenceFamily.ObstacleDetour => 0x33UL,
            ExistenceFamily.MechPulse => 0x44UL,
            ExistenceFamily.FoodGate => 0x55UL,
            ExistenceFamily.LongBodyGate => 0x66UL,
            _ => 0x77UL,
        };
    }

    private static LevelSpec BuildCandidate(
        ExistenceFamily family, Profile profile, long seed, int attempt,
        int tmax, DeterministicRng rng)
    {
        (int width, int height) = PickSize(profile, rng);
        var allCells = new List<Cell>(width * height);
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; x++)
            {
                allCells.Add(new Cell(x, y));
            }
        }

        int maxDistance = width + height - 2;
        int distanceMax = Math.Clamp(tmax - profile.DistanceSlack, 3, maxDistance);
        int distanceMin = Math.Clamp(
            family == ExistenceFamily.OpenPath ? tmax - 2 : distanceMax - 6, 3, distanceMax);

        var obstacles = new HashSet<Cell>();
        int area = width * height;
        int obstacleTarget = profile.MaxObstacleRatio > 0
            ? (int)Math.Round(area * (profile.MinObstacleRatio
                + rng.NextDouble() * (profile.MaxObstacleRatio - profile.MinObstacleRatio)))
            : profile.MinObstacles
                + rng.NextInt(profile.MaxObstacles - profile.MinObstacles + 1);

        Cell spawn;
        Cell goal;
        if (family == ExistenceFamily.RingForcedCut)
        {
            // 环族先生成中心岛骨架，再在可走区里选 s/g；随机障碍计入总密度。
            BuildRingObstacles(width, height, obstacleTarget, rng, obstacles);
            if (!PickEndpoints(width, height, distanceMin, distanceMax, obstacles, rng,
                out spawn, out goal))
            {
                return null;
            }
        }
        else if (profile.ForceGateWalls)
        {
            // L6：预置两面带缺口隔墙，强制蛇形绕行，再选异侧 s/g。
            BuildGateWalls(width, height, obstacleTarget, rng, obstacles);
            if (!PickEndpoints(width, height, distanceMin, distanceMax, obstacles, rng,
                out spawn, out goal))
            {
                return null;
            }
        }
        else
        {
            if (!PickEndpoints(width, height, distanceMin, distanceMax, null, rng,
                out spawn, out goal))
            {
                return null;
            }
            if (obstacleTarget > 0)
            {
                var pool = new List<Cell>(allCells);
                pool.RemoveAll(c => c.Equals(spawn) || c.Equals(goal));
                rng.Shuffle(pool);
                int placed = 0;
                foreach (Cell c in pool)
                {
                    if (placed >= obstacleTarget)
                    {
                        break;
                    }
                    obstacles.Add(c);
                    placed++;
                }
                if (!Connected(width, height, spawn, goal, obstacles))
                {
                    return null;
                }
            }
        }

        List<Cell> path = FindPath(width, height, spawn, goal, obstacles);
        if (path == null || path.Count < 3)
        {
            return null;
        }
        int samplePercent = Math.Clamp(profile.BodySamplePercent, 1, 100);
        int l0Min = profile.InitialMaxLen;
        int l0Max = profile.InitialMaxLenMax > 0 ? profile.InitialMaxLenMax : l0Min;
        l0Max = l0Min + (l0Max - l0Min) * samplePercent / 100;
        int gainMin = profile.FoodLenGain;
        int gainMax = profile.FoodLenGainMax > 0 ? profile.FoodLenGainMax : gainMin;
        gainMax = gainMin + (gainMax - gainMin) * samplePercent / 100;
        int initialMaxLen = l0Min + rng.NextInt(l0Max - l0Min + 1);
        int foodLenGain = gainMin + rng.NextInt(gainMax - gainMin + 1);

        var foods = PlaceFoods(profile, path, initialMaxLen, foodLenGain, rng);
        var mechCenters = new List<Cell>();
        var mechLevels = new List<int>();
        if (profile.MaxMechs > 0)
        {
            int mechCount = profile.MinMechs
                + rng.NextInt(profile.MaxMechs - profile.MinMechs + 1);
            PlaceMechs(width, height, path, foods, obstacles, mechCount, profile, rng,
                mechCenters, mechLevels);
        }

        var spec = new LevelSpec
        {
            SchemaVersion = 2,
            GeneratorVersion = 0,
            Seed = seed,
            LevelId = (int)((ulong)seed & 0x3FFFFFFFUL),
            Name = $"Family_{family}_{seed}_{attempt}",
            Tier = profile.Tier,
            Origin = Cell.Zero,
            Width = width,
            Height = height,
            Spawn = spawn,
            Goal = goal,
            InitialMaxLen = initialMaxLen,
            FoodLenGain = foodLenGain,
            GrowthInterval = profile.MinInterval +
                rng.NextInt(profile.MaxInterval - profile.MinInterval + 1),
            MechanismCap = 4,
            GenerationSource = "existence",
        };
        spec.Floor.AddRange(allCells);
        spec.Foods.AddRange(foods);
        var obstacleList = new List<Cell>(obstacles);
        obstacleList.Sort((a, b) => a.Y != b.Y ? a.Y.CompareTo(b.Y) : a.X.CompareTo(b.X));
        spec.Obstacles.AddRange(obstacleList);
        spec.MechCenters.AddRange(mechCenters);
        spec.MechInitialLevels.AddRange(mechLevels);
        spec.ParamSignature =
            $"{family}|V={width * height}|F={foods.Count}|O={obstacles.Count}" +
            $"|K={mechCenters.Count}|L0={spec.InitialMaxLen}|G={spec.FoodLenGain}" +
            $"|I={spec.GrowthInterval}|Tmax={tmax}";
        return spec;
    }

    /// <summary>在族面积带内随机选宽高（避免超线性尺寸）。</summary>
    private static (int Width, int Height) PickSize(Profile profile, DeterministicRng rng)
    {
        var options = new List<(int W, int H)>();
        for (int w = 6; w <= 12; w++)
        {
            for (int h = 5; h <= 14; h++)
            {
                int area = w * h;
                if (area >= profile.MinArea && area <= profile.MaxArea)
                {
                    options.Add((w, h));
                }
            }
        }
        if (options.Count == 0)
        {
            return (8, 8);
        }
        return options[rng.NextInt(options.Count)];
    }

    /// <summary>中心岛 + 外圈随机障碍：形成“绕岛环道”，岛与随机障碍共同计入密度。</summary>
    private static void BuildRingObstacles(
        int width, int height, int target, DeterministicRng rng, HashSet<Cell> obstacles)
    {
        int islandW = Math.Max(3, width / 3);
        int islandH = Math.Max(2, height / 3);
        int x0 = Math.Max(1, (width - islandW) / 2);
        int y0 = Math.Max(1, (height - islandH) / 2);
        for (int y = y0; y < y0 + islandH; y++)
        {
            for (int x = x0; x < x0 + islandW; x++)
            {
                obstacles.Add(new Cell(x, y));
            }
        }
        if (obstacles.Count >= target)
        {
            return;
        }

        var pool = new List<Cell>();
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; x++)
            {
                Cell c = new(x, y);
                if (!obstacles.Contains(c))
                {
                    pool.Add(c);
                }
            }
        }
        rng.Shuffle(pool);
        foreach (Cell c in pool)
        {
            if (obstacles.Count >= target)
            {
                break;
            }
            obstacles.Add(c);
        }
    }

    /// <summary>L6 门骨架：两面竖墙各留一个异侧缺口，强制蛇形长绕行。</summary>
    private static void BuildGateWalls(
        int width, int height, int target, DeterministicRng rng, HashSet<Cell> obstacles)
    {
        int wallCount = width >= 9 ? 2 : 1;
        var gaps = new HashSet<Cell>();
        for (int i = 0; i < wallCount; i++)
        {
            int x = Math.Clamp((i + 1) * width / (wallCount + 1), 1, width - 2);
            int gapY = i % 2 == 0 ? 0 : height - 1;
            for (int y = 0; y < height; y++)
            {
                if (y == gapY)
                {
                    gaps.Add(new Cell(x, y));
                    continue;
                }
                obstacles.Add(new Cell(x, y));
            }
        }
        if (obstacles.Count >= target)
        {
            return;
        }

        var pool = new List<Cell>();
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; x++)
            {
                Cell c = new(x, y);
                if (!obstacles.Contains(c) && !gaps.Contains(c))
                {
                    pool.Add(c);
                }
            }
        }
        rng.Shuffle(pool);
        foreach (Cell c in pool)
        {
            if (obstacles.Count >= target)
            {
                break;
            }
            obstacles.Add(c);
        }
    }

    private static bool PickEndpoints(
        int width, int height, int minDistance, int maxDistance,
        HashSet<Cell> blocked, DeterministicRng rng, out Cell spawn, out Cell goal)
    {
        var cells = new List<Cell>(width * height);
        for (int y = 0; y < height; y++)
        {
            for (int x = 0; x < width; x++)
            {
                cells.Add(new Cell(x, y));
            }
        }

        for (int attempt = 0; attempt < 96; attempt++)
        {
            spawn = cells[rng.NextInt(cells.Count)];
            if (blocked != null && blocked.Contains(spawn))
            {
                continue;
            }
            var candidates = new List<Cell>();
            foreach (Cell c in cells)
            {
                if (blocked != null && blocked.Contains(c))
                {
                    continue;
                }
                int distance = Math.Abs(c.X - spawn.X) + Math.Abs(c.Y - spawn.Y);
                if (distance >= minDistance && distance <= maxDistance)
                {
                    candidates.Add(c);
                }
            }
            if (candidates.Count == 0)
            {
                continue;
            }
            goal = candidates[rng.NextInt(candidates.Count)];
            if (blocked == null || Connected(width, height, spawn, goal, blocked))
            {
                return true;
            }
        }

        spawn = new Cell(0, 0);
        goal = new Cell(width - 1, height - 1);
        if (blocked != null
            && (blocked.Contains(spawn) || blocked.Contains(goal)
                || !Connected(width, height, spawn, goal, blocked)))
        {
            return false;
        }
        return spawn.X != goal.X;
    }

    private static bool Connected(
        int width, int height, Cell spawn, Cell goal, HashSet<Cell> obstacles)
    {
        if (obstacles.Contains(spawn) || obstacles.Contains(goal))
        {
            return false;
        }
        var seen = new HashSet<Cell> { spawn };
        var queue = new Queue<Cell>();
        queue.Enqueue(spawn);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            if (cur.Equals(goal))
            {
                return true;
            }
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height)
                {
                    continue;
                }
                if (seen.Contains(n) || obstacles.Contains(n))
                {
                    continue;
                }
                seen.Add(n);
                queue.Enqueue(n);
            }
        }
        return false;
    }

    /// <summary>BFS 最短路（忽略机关；机关在食物之后放置）。</summary>
    private static List<Cell> FindPath(
        int width, int height, Cell spawn, Cell goal, HashSet<Cell> obstacles)
    {
        var parent = new Dictionary<Cell, Cell>();
        var seen = new HashSet<Cell> { spawn };
        var queue = new Queue<Cell>();
        queue.Enqueue(spawn);
        while (queue.Count > 0)
        {
            Cell cur = queue.Dequeue();
            if (cur.Equals(goal))
            {
                var path = new List<Cell> { goal };
                Cell node = goal;
                while (!node.Equals(spawn))
                {
                    node = parent[node];
                    path.Add(node);
                }
                path.Reverse();
                return path;
            }
            foreach (Cell n in GridModel.Neighbors(cur))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height)
                {
                    continue;
                }
                if (seen.Contains(n) || obstacles.Contains(n))
                {
                    continue;
                }
                seen.Add(n);
                parent[n] = cur;
                queue.Enqueue(n);
            }
        }
        return null;
    }

    /// <summary>
    /// 沿规范路径按“当前身长射程”顺序排花：第一片固定放在 spawn 邻格，
    /// 之后每片都必须落在已吃前 k 片后的最大可达下标内，保证 L0 很小时也能启动。
    /// </summary>
    private static List<Cell> PlaceFoods(
        Profile profile, List<Cell> path,
        int initialMaxLen, int foodLenGain, DeterministicRng rng)
    {
        var foods = new List<Cell>();
        int foodMax = profile.MinFoods
            + (profile.MaxFoods - profile.MinFoods) * Math.Clamp(profile.BodySamplePercent, 1, 100) / 100;
        int target = profile.MinFoods + rng.NextInt(foodMax - profile.MinFoods + 1);
        if (target <= 0)
        {
            return foods;
        }

        int previous = 0;
        int placed = 0;
        while (placed < target)
        {
            int low = previous + 1;
            // 已吃 placed 片后的身长上限 L0 + placed*gain，最远可走到下标 maxLen-1。
            int reach = initialMaxLen + placed * foodLenGain - 1;
            int high = Math.Min(path.Count - 2, reach);
            if (low > high)
            {
                break;
            }
            // 非首片限制步长，避免把“当前射程”一次吃满导致后续食物没位置。
            int span = Math.Min(high - low, 2);
            int index = placed == 0 ? low : low + rng.NextInt(span + 1);
            Cell cell = path[index];
            if (!foods.Contains(cell))
            {
                foods.Add(cell);
                placed++;
            }
            previous = index;
        }
        return foods;
    }

    private static void PlaceMechs(
        int width, int height, List<Cell> path, List<Cell> foods, HashSet<Cell> obstacles,
        int count, Profile profile, DeterministicRng rng,
        List<Cell> centers, List<int> levels)
    {
        var reserved = new HashSet<Cell>(path);
        foreach (Cell f in foods)
        {
            reserved.Add(f);
        }
        var pool = new List<Cell>();
        int midIndex = path.Count / 2;
        // 负阶段机关允许直接压在路径中段：开局不占地，后续生长形成门 / 截断压力。
        if (profile.AllowOnPathMechs)
        {
            for (int i = 0; i < path.Count && pool.Count < 12; i++)
            {
                Cell p = path[(midIndex + i) % path.Count];
                if (p.Equals(path[0]) || p.Equals(path[path.Count - 1])
                    || foods.Contains(p) || pool.Contains(p))
                {
                    continue;
                }
                pool.Add(p);
            }
        }
        // 再补贴着路径中点的邻格，形成“脉冲堵路”而不是装饰。
        for (int i = 0; i < path.Count && pool.Count < 24; i++)
        {
            Cell p = path[(midIndex + i) % path.Count];
            foreach (Cell n in GridModel.Neighbors(p))
            {
                if (n.X < 0 || n.Y < 0 || n.X >= width || n.Y >= height)
                {
                    continue;
                }
                if (reserved.Contains(n) || obstacles.Contains(n) || pool.Contains(n))
                {
                    continue;
                }
                pool.Add(n);
            }
        }
        for (int y = 0; y < height && pool.Count < 48; y++)
        {
            for (int x = 0; x < width && pool.Count < 48; x++)
            {
                Cell c = new(x, y);
                if (!reserved.Contains(c) && !obstacles.Contains(c) && !pool.Contains(c))
                {
                    pool.Add(c);
                }
            }
        }
        rng.Shuffle(pool);
        int levelRange = profile.MaxMechLevel - profile.MinMechLevel + 1;
        for (int i = 0; i < count && i < pool.Count; i++)
        {
            centers.Add(pool[i]);
            // L4 初始阶段 0（核心格开局占用）；L6/L7 用负阶段做延迟脉冲。
            levels.Add(profile.MinMechLevel + rng.NextInt(Math.Max(1, levelRange)));
        }
    }
}
