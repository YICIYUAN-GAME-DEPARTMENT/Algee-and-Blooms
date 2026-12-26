# 路线 B 美术大更新执行方案（Route B Art Overhaul Plan）

> **定位**：《阿吉与花海》（Algee & Blooms）正式美术（路线 B：手绘墨线 + 柔和水彩/厚涂）大更新的执行规划文档（**非权威规则与资产文档**）。
> 视觉契约与锚点以 [风格圣经与锚点索引](风格圣经与锚点索引.md)、[人设卡 · 阿吉](人设卡-阿吉-Algee.md)、[人设卡 · 查理](人设卡-查理-Charlie.md)、[元素锚点卡 · 花海与都市废墟](元素锚点卡-花海与都市废墟.md) 及 [开发文档](../开发文档.md) §3 为准；生图实操流以 [art-generation.md](../agents/skills/art-generation.md) 为准。

---

## 1. 定位与已锁定决策

1. **新设定全面替代旧稿**：
   - 因世界观与角色设定已更新，仓库内现存 `Art/Portraits/Algee_illusitration.png`、`Art/Portraits/Charlie_illusitration.png` 与 `Art/UI/MainMenu_Bg.png` **均纳入重绘替换范围**，不再作为终版保留。
   - 全部重绘必须严格对齐：
     - **阿吉做旧与随身装备锚点**：[人设卡 · 阿吉](人设卡-阿吉-Algee.md)、[SHEET_05_Algee_Worn.jpg](concepts/SHEET_05_Algee_Worn.jpg)、[SHEET_05b_Algee_Worn_ReportRef.jpg](concepts/SHEET_05b_Algee_Worn_ReportRef.jpg)（单侧膝盖与对侧手肘补丁、工业修补胶带、斜挎腰带标本瓶与露出一角方格研究报告）。
     - **查理锚点**：[人设卡 · 查理](人设卡-查理-Charlie.md)（方正板岩灰履带车、顶部斜置青蓝像素 CRT 屏、正面 `AED` + 白心闪电、装甲计数划痕 `||||`、双半透明青蓝气瓶、黑青条纹供氧管）。
     - **「零动物生态」红线**：[世界观与剧情大纲](../design/世界观与剧情大纲.md)（除阿吉与查理外，场景、背景、瓦片中**严禁出现任何飞鸟、蝴蝶、昆虫、鱼类等其他动物**，仅允许植物与静默孢子）。
2. **单格分辨率升级为 `96×96 px`**：
   - 从旧版 `GridMetrics.CELL_PX = 32` 升级至 **`96×96 px`**，以充分承载手绘墨线的轻重顿挫、水彩纸纹和植物细节。
3. **第一阶段先全量落地「第 1 幕 · 静默密林」**：
   - 优先将当前**全部已实现手工关（`Level_01`–`Level_07`）与运行时随机关（`GeneratedLevel.tscn`）**统一接入第 1 幕「静默密林」正式美术，先完成单生态全流程实机闭环，再往第 2–4 幕扩展。
4. **47-Blob 岛屿骨架母图管线**：
   - **禁止直接让 AI 绘制 47 列独立散瓦**（必错位、必撕裂水彩纹理）。
   - 统一采用 **「程序化岛屿骨架图（SVG / Blender 正交图）→ 单次图生图生成完整母图 → 脚本校准切出 47-Blob + 高频变体列」**。
5. **Google Flow 主力生图通道（内置浏览器直接接管，无限额度 / 0 积分）**：
   - 主力生图由 AGENT 直接通过内置浏览器打开并接管 **Google Flow**（`https://flow.google.com/`，项目 `Algee&Blooms`，`Nano Banana 3`、`2K 原始大小`）。Google Flow 生图额度无限且**不消耗积分（0 积分）**，无需做省额度妥协，可对所有 47-Blob 母图、立绘、道具与插画做充分的防漂移迭代直至完全达标。
   - **协作边界**：纯文生图、复用 Flow 项目素材库已有参考图、Flow 内置 **`修改`**（实测对未改动区像素锁定率达 `98%`、均值差仅 `1.26/255`，极适合 AVG 多表情差分）、挑片与下载全部由 AGENT 直接接管内置浏览器闭环完成；仅当需要上传全新本地参考图 / 47-Blob 骨架图且网页限制自动上传时，请用户一次性拖入项目素材库后再由 AGENT 接管。

---

## 2. 47-Blob 架构与岛屿骨架母图管线

### 2.1 是否需要增加 Blob 集？

- **拓扑上不需要超过 47 种掩码**：在 8 邻接（corners+sides，角位需相邻两侧同时存在）规则下，全部合法局部连接关系在数学上已由 **47 种规范掩码（ascending canonical blob）** 完备穷举，增加掩码数量没有拓扑意义。
- **手绘质感的关键是「为高频掩码增加额外变体列（`col >= 47`）」**：
  - 棋盘内部面积约 50%–70% 都是 `mask = 255`（全实心内部格），若只有 1 块瓦片反复平铺会产生明显的瓷砖感。
  - **扩展方式**：**保持 `row` 专用于阶段/状态帧**（如 `TerrainMech.tres` 的 `row 0=最终范围常显 / 1=下次生长预警 / 2=已生长封锁`），将高频掩码的额外视觉变体**横向追加在 `col 47+`**：
    - `mask = 255`（全实心内部格）：追加 **3–4 个变体**（苔藓碎裂、落叶小草、风化石块、微露树根）。
    - 4 条纯直边掩码（仅上 / 下 / 左 / 右缺一侧）：各追加 **2 个变体**。
  - **引擎兼容方案**：[Level.gd](../../Scripts/Systems/Level.gd) 中的 `_paint_blob_auto()` 当前为 `table[mask] = anchor`，只需改为 `table[mask]` 存放同掩码的多列坐标数组，并按格子世界坐标做确定性哈希（例如 `(c.x * 73856093 ^ c.y * 19349663)`）稳定挑选变体列即可；仍走确定性直写，绝不外扩。

### 2.2 「岛屿骨架图 → 生图 → 自动切瓦」四步法

1. **骨架设计（单张紧凑小岛拼盘）**：
   - 用脚本生成一张紧凑网格布局（如 `10×10` 或 `12×10` 格），由 3–5 座微型小岛组成，**岛与岛之间至少保留 1 格空白边距**（防止外缘约 `1/4` 格厚度的碎石/土石断面或溢出花叶串格）。
   - 几何形态上刻意涵盖：`1×1` 孤岛、水平/垂直直走廊、L/T/十字岔路、`2×2` 块、各类单侧/双侧内凹角与 `3×3` 实心内部块，使**单张画布同时包含全部 47 种规范掩码 + 多个 `mask=255` 内部变体**。
2. **SVG 与 Blender 正交骨架分工**：
   - **SVG / Python 2D 矢量骨架**（优先用于 **地板** 与 **疯长粉花**）：零透视畸变、像素格子 100% 对齐；可用高对比度色区分「可走顶面 / 外缘 1/4 格悬崖断面 / 砖缝 / 岛外留白」，并在画布四角绘制定位注册靶标。
   - **Blender 正交俯视脚本**（适合 **立体障碍物** 与 **带厚度悬崖地板**）：用 Blender 正交相机自上而下按相同岛屿布局摆放白模（树根缠绕、倒木、半埋石阶、断墙），固定统一斜射日光角度输出 AO + 阴影线稿灰图，再喂给图生图保证全图光影方向严格统一。
3. **一次生图出完整母图**：
   - 将骨架图 + 对应生态的色彩/风格参考图一并传入生成模型，1 次生成即可拿到整套 47 种连接关系墨线粗细、水彩混色和明暗过渡完全一致的母图。
4. **脚本自动校准、切瓦与预览验收**：
   - 切片脚本读取四角注册靶标（支持手动微调 `offset_x/y`、`scale_x/y` 补偿 AI 轻微形变），按骨架真值矩阵计算每个有效格的 8 邻接规范掩码，自动去底抠图并按 `ascending canonical blob` 列序（及 `col >= 47` 变体列）拼装输出标准 `PNG` 图集。
   - 脚本同时生成一张**随机大岛屿实机拼接预览图**，在导入 Godot 之前即可肉眼排查接缝错位或水彩断面突变。

### 2.3 实机复盘升级：4 层 2D 沙盘渲染架构与零额度光影技法（Wave 1 验收后定稿）

> **复盘结论**：Wave 1 初版实机验收暴露了 4 类根因——① 精灵插画细线过多且缺 Mipmap 导致缩放到 `55–75px` 锯齿明显；② 阿吉精灵表多画了外露尾巴软管与 `PlayerCells` 重叠；③ 跨格大倒木/斜向台阶混入基础 47-Blob 造成碎拼断缝，且障碍与地板明度撞车；④ 缺少第 1 幕独立概念图导致画风偏第 2 幕灰砖。以下架构作为后续所有正式资产与引擎表现的统一标准：

#### A. 精灵分层画风与抗锯齿铁律
- **局内小精灵 ≠ 立绘硬缩**：局内 `96px` 级别精灵必须采用 **「低碎细节 + 大纯色块 + 两阶明暗 + 粗实均匀炭墨描边（96px 下保留 2.5–3.5px 实线轮廓）」**，去掉在 `60px` 下会碎成噪点的微铆钉、细格栅与碎折皱。
- **阿吉精灵表禁画假尾巴**：12 帧均不画外露飘动软管，仅背面（Row 3）后腰画小圆形金属接口，所有管道统一由 `PlayerCells` 绘制。
- **工程抗锯齿管线**：全部正式精灵/瓦片 `.import` 开启 **`mipmaps/generate=true`**；切片工具 `tools/art/png_lib.mjs` 升级为 **Box-Area 抗锯齿下采样 + 柔和外缘羽化**，彻底消除相机缩放时的锯齿与白毛边。

#### B. 4 层数据驱动地图架构（手工关与随机关通吃，0 规则改动）
由独立纯表现模块 `LevelDecorator.gd` 驱动（确定性坐标哈希，同关/同 seed 结果恒定，未配素材时自动静默跳过）：

```text
World（从底到顶）
├─ 1. GroundBase（纯净基础地板 47-Blob）
│     只画极简纯净的单一底面材质（如密林苔藓土坪）+ 柔和淡缝与外缘悬崖厚度，
│     严禁塞入孤立显眼落叶/大裂纹；mask=255 内部格利用 Godot flip_h/flip_v/transpose 免费获 8 向变化
├─ 2. GroundPathBlend（双材质过渡层 · Dual-Grid）
│     半格错位 15 种过渡形态，利用 90° 旋转对称去重仅需画 5 块母瓦（全满/单角/直边/对角/三缺一角），
│     在实心内部地板格上用低频确定性噪声划出「完整小径/石板（B）」与「土坪（A）」的自然圆润过渡
├─ 3. GroundDecals（离散贴花散播层 + 语义感知分布）
│     1 张贴花图集切出 8–12 种独立透明装饰（裂纹/小草簇/碎枝/落叶/浅水渍），随机旋转 + 跨砖缝微偏移（±12px）；
│     语义感知规则：苔藓/碎石优先聚在障碍墙根与棋盘外缘，主通路保持清爽；
│     出生点旁留淡淡履带压痕（第 4 幕为褪色 START），终点蓝花格周围泛极淡青蓝反光
├─ 4. ObstaclesBase + ObstacleProps（纯净高反差障碍 47-Blob + A/B/C/D 有序规则多格覆盖栈）
│     底层：统一深暗高反差基础阻挡体（明度比地板至少暗 35%，单格孤立块也能一眼辨识）；
│     覆层（Ordered Rule Stack）：按优先级匹配 2×2（古树桩/大培养箱）→ 2×1（完整倒木/档案柜组）→
│     1×1（锈路牌/独立树墩/旧终端）整体覆盖并标记已占用，彻底消灭跨格断木/碎台阶；
│     支持 16–24px 轻微上沿溢出 + Y-Sort（严控高度不遮挡上方花瓣/蓝花）与棋盘外缘垂藤/垂落电缆破边
└─ 5. 玩法表现层：MechRange(row0) → MechNext(row1) → PlayerCells → MechanismCells(row2) → Charlie(z1) → Algee(z2)
```

#### C. 4 项零额度 Shader 与氛围统一技法
1. **世界空间宏观水彩晕染 + 统一纸纹 Shader**：按世界坐标叠加每 4–8 格缓变的低频冷暖色移（±5%–8%）与不随瓦片重复的细腻水彩纸纹，让整张棋盘如同一张完整手绘水彩画。
2. **墙根 2D 伪 AO + 偏色接触阴影**：紧贴障碍物/悬崖边的地板叠柔和墙根暗边；障碍、阿吉、查理、蓝花脚下统一加本幕环境暗色（绝不用纯黑，如密林 `#2A3328`、地铁 `#1F2D3A`）接触投影。
3. **动态斑驳光影叠层**：在棋盘上叠加缓慢飘移的柔和斑驳树影/斜射光柱（密林）、玻璃格栅光影（温室）或冷清顶灯微光（档案库），统一响应 `SettingsManager`「减少动态效果」开关。
4. **幕次轻量调色与柔暗角（Color Grading + Soft Vignette）**：全屏极轻的幕次色温倾向与柔暗角，把多批次素材统一进同一视觉空间。
- **不做红线（避免过度工程）**：不引入实时 2D 法线贴图（Normal Map）与实时多点动态阴影（与路线 B 轻盈绘本水彩风格冲突、制作成本过高）。

#### D. 美术资产本身六大制作与质检标准
1. **线宽阶梯规范（Canonical Stroke Hierarchy）**：全游戏按视觉优先级锁死墨线粗细——主角 / 蓝花 / 花瓣（`3.0–3.5px`）> 静态障碍 / 盛开粉花（`2.5–3.0px`）> 地板砖缝 / 内部裂纹（`1.0–1.5px` 半透明暗墨）> 远景背景（极淡细线或无描边）。
2. **黑白灰度分层（Value Hierarchy）**：验收时转纯黑白检查——远景背景 `20%–35%`、静态障碍 `30%–45%`、可走地板 `65%–75%`（内部对比度 `< 12%`）、主角与花朵 `20%–95%` 最高对比；在 `tools/art/` 切图脚本中加入灰度均值/对比度自动质检与微调（0 额度）。
3. **发光遮罩自动分离（Emissive Mask，0 额度）**：由脚本按 `#45D8E8` 青蓝色相自动提取查理 CRT 屏/气瓶、蓝花花冠、散落花瓣与供氧环的独立发光遮罩图，让 Shader 只提亮发光件，不把板岩灰外壳整体照发白。
4. **UI 模块化资产（九宫格 + 四角压花件）**：将手账 UI 拆为「1 张可拉伸手绘九宫格纸框（`NinePatchRect`）+ 3–4 个独立四角藤蔓/压花/铆钉小贴片」，替代纯几何 `StyleBoxFlat` 并提升复用性与风格统一性。
5. **统一主光源与阴影色温契约**：全资产固定统一 45° 斜射主光（对齐 `CONCEPT_05 / 06`），受光顶缘带干净微亮高光边，暗部统一偏向冷灰/暗青褐，禁用纯黑阴影。
6. **绘本沸腾线（Line Boil）与抠图去色污染**：
   - 蓝花、花苞、UI 框与待机元素可用轻量 UV 阶梯噪声 Shader 模拟 4–6 FPS 的 `1–2px` 手绘沸腾线微动（0 额度，响应 `reduced_motion`）。
   - 切图脚本在白底抠图羽化时执行**色相去污染（Color Decontamination）**，把边缘半透明像素的 RGB 回拉至邻近炭墨色，彻底消除暗背景下的“白毛边”。

### 2.4 47-Blob 2.0 升级规范（双框防裁切 + 去印章感 + 3/4 俯视凹坑透视）

> **复盘结论**：Wave 1 / Step C 与初版粉花试跑揭示了 1.0 单框骨架的三类系统性缺陷——① 单格填满 `96×96` 导致溢出叶尖被切片一刀切平或对角粘连串格；② 内部格子分割线诱导 AI 按格居中“盖印章”，破坏大面积自然连续感；③ 地板把厚崖壁画在南边缘，把“四周环抱密林的林间空地”画成了“浮空切糕”。自 **Step D** 起，全部重绘与新幕 47-Blob 统一升级为 **2.0 规范**。

1. **每格双框有机骨架（Double-Frame Organic Skeleton）**：
   - **外框（红线切片硬边界，不可越界）**：在骨架图上用极细浅红虚线标出每个有效格的 `96×96` 极限边界，Prompt 严格要求 **任何花叶/草坡不得碰触或越过浅红虚线**，且成图必须完全抹去框线、回归纯白 `#FFFFFF` 底（仅保留画布最外四角 4 枚实心红 `+` 校准靶标）。
   - **内框（有机实心主体区 + 连通融合）**：
     - **相连边彻底打通，不画内部格线**：两格相邻处内框直接无缝融合且完全去掉内部分割线，彻底消除按格居中重复的“印章感”。
     - **空边 / 外凸角 / 内凹空角圆角内缩**：留出自然缓冲带让边缘叶片、花瓣、藤须与草边在「内框 ↔ 外红线」之间自由收尖，既圆润有机又绝不撞上切片线：
       - **疯长粉花 `row 2`（封锁）**：空边内缩 **`10px`**；
       - **疯长粉花 `row 1`（预警）**：空边内缩 **`14px`**；
       - **疯长粉花 `row 0`（范围）**：空边内缩 **`16px`**；
       - **可走地板（凹坑 / 高架）**：空边微缩 **`4–6px`**（留出圆润崖缘/草根收边空间），相连边完全打通。
   - **孤立格（`mask=0`）防对角粘连**：依靠外角圆角退让拉大对角净距（`>25px`），必要时在 `ISLAND_GRID` 中将 `mask=0` 孤立格与邻居错开 1 格空白，杜绝斜角叶尖黏连。
2. **花丛零割裂合成与跨缝主次契约（Wave 2 全 4 幕通用）**：
   - **「四方连续底毯 + 纯白底手绘散件 → 2.0 双框 SDF 程序化合成」**（彻底消灭跨缝切半朵花、切平叶尖与印章感）：
     - 先用 Flow 生成 **1 张四方连续（tileable）深墨绿藤叶海基底**（`row 2` 连通底毯，任何相连边 100% 数学无缝）与 **1–2 张纯 `#FFFFFF` 白底手绘散件包**（错落珊瑚粉 5 瓣花 `20–28px`、半开/闭合花苞、蔓延藤枝、外缘收尖叶簇、炭墨细裂纹与嫩绿幼芽）；
     - 本地脚本用 **2.0 双框圆角 SDF** 按 54 列掩码裁剪四方连续叶毯作底，沿空边/外角缓冲带自然生长外缘叶尖（严格卡死在外红线内侧），再按确定性哈希在格内安全区（避开相连边切线）散布小花、花苞与裂纹嫩芽。
   - **主次契约与三阶可读性梯度**：单朵珊瑚粉花控制在 `20–28px`、底叶压暗（~35% 明度），让 **`108×108` 的机关核心 [core.png](../../Art/Sprites/core.png)** 保持绝对视觉主角；`row 0`（15–25% 极克制暗裂纹+细芽，无抢眼大粉块）< `row 1`（35–50% 深墨绿藤叶+待放花苞，禁画满开大花）< `row 2`（85–100% 厚实深绿叶毯+珊瑚粉花墙）。纯白去底保证跨 1–4 幕中立叠加。
3. **3/4 俯视空间透视规范（「往坑里看」 vs 「往高架看」）**：
   - **下沉空地 / 凹坑透视（`recessed`，往坑里看）**——适用于 **第 1 幕静默密林（林间空地）、第 3 幕沉没地铁与温室、第 4 幕地下档案库**：
     - **北边缘（上方无地板）**：向内露出约 **`1/4` 格高度的倾斜土坡 / 垂落树根 / 站台壁 / 墙裙立面**，并向南投下柔和环境暗影；
     - **南边缘（下方无地板）**：**彻底取消向下垂落的“蛋糕悬崖立面”**，改为被周围前景暗绿灌木 / 林冠投影或低矮苔藓边框自然收口；
     - **东西两侧**：向内柔和过渡的矮土坎与阴影包边，与四周环抱的 [BG.png](../../Art/Backdrops/BG.png) 浑然一体；同步在 [LevelDecorator.gd](../../Scripts/Systems/LevelDecorator.gd) 中调强北缘伪 AO、柔化南缘 AO。
   - **高架凸台透视（`elevated`，往岛/高架上看）**——专用于 **第 2 幕外围高架与街区**：保留南边缘厚实的混凝土桥侧与护栏断面，与其它三幕构成鲜明的高低空间对比。
   - **规则人工砖缝对齐**：第 2 幕水泥板、第 4 幕洁净室地砖的砖缝必须按 `48px / 96px` 整数周期对齐，避免切片拼接错线。

---

## 3. 工程先行：`32×32 → 96×96` 迁移检查清单（0 额度，✅ Wave 0 已完成）

在生成第一张正式棋盘图前，先完成以下工程迁移（确保旧逻辑与新像素尺度对齐）：

| 模块 / 文件 | 当前状态（`32×32`） | `96×96` 目标改动与注意事项 |
| --- | --- | --- |
| [GridMetrics.gd](../../Scripts/Data/GridMetrics.gd) | `CELL_PX = 32` | 改为 `96`；纯网格规则与求解器完全按 `Vector2i` 格坐标运行，不受影响；[CellEntity.gd](../../Scripts/Entities/CellEntity.gd) 运行时自动按 `cell_center(cell)` 对齐 |
| [project.godot](../../project.godot) | `default_texture_filter=0`（Nearest） | 改为 `1`（Linear），消除路线 B 手绘墨线与水彩边在相机缩放时的锯齿与闪烁 |
| [Level.gd](../../Scripts/Systems/Level.gd)（`_fit_camera_to_board`） | `World.scale = Vector2(1.5, 1.5)`，`fit = clampf(raw_fit, 0.65, 1.85)` | 单格放大 3 倍后，需将各关卡根节点下 `World.scale` 归一为 `Vector2(1.0, 1.0)`，并下调 `cam.zoom` 下限（如 `clampf(raw_fit, 0.25, 1.5)`），避免中大棋盘（如随机关）被夹紧裁切出屏 |
| [Level.gd](../../Scripts/Systems/Level.gd)（`_paint_blob_auto`） | `table[mask] = anchor`（每掩码单列） | 升级为支持同掩码多列变体（`col >= 47`）的坐标确定性哈希选瓦，保持 `_set_mech_frame` 帧行动画逻辑不变 |
| [Level.gd](../../Scripts/Systems/Level.gd)（`_set_head_anchor`） | 按 `frame_h * -0.25` 自动偏置 | 保持 `hframes=3, vframes=4` 且阿吉脚底重心落在垂直 3/4 处即可自动适配 `96×96`（或 `96×144`）新图，无需改公式 |
| `Art/Tiles/*.tres` & [GenBlob47MechWall.gd](../../tools/GenBlob47MechWall.gd) | `CELL = Vector2i(32, 32)` | `TerrainGrassBlob47.tres`、`TerrainWall.tres`、`TerrainMech.tres`、`PlayerSnek.tres` 统一升为 `Vector2i(96, 96)`。**铁律**：必须就地重写并**保留首行原 `uid="uid://..."`**，否则全部关卡引用失联 |
| 实体场景与提示线 | `Goal.tscn` 偏置 `(0, -8)`；实体默认编辑位置 `(16, 16)`；`HintOverlay.tscn` 线宽按 32px 设计 | 同步将默认编辑态 `position` 调至 `(48, 48)`，`Goal.tscn` `Sprite2D.position` 按新图比例重调（约 `(0, -24)`），`HintOverlay` `Line2D` 线宽按 3 倍同步加粗；并复核 `Level_01`–`Level_07` 与 `LevelTemplate.tscn` 中所有已摆实体的编辑器坐标 |

---

## 4. 分波次生产路线与执行总表

> 生产通道：**Google Flow（内置浏览器直接接管，`Nano Banana 3`、`2K 原始大小`，无限额度 / 0 积分）+ 本地切图/Shader 管线**。参考图与 2.0 骨架放进 Flow 项目素材库后即可持续复用，支持充分防漂移迭代直至完全达标。

| 波次 | 通道与成本 | 规模与策略 | 状态 | 本波核心交付物 | 验收出口 |
| --- | --- | --- | --- | --- | --- |
| **Wave 0** | 无消耗 | **0 张** | ✅ 已完成 | `96×96` 迁移 + 骨架/切片工具 + 手绘管道 `path.png` + UI 手账主题 | 空跑工具链路无报错，旧关在 `96px` 框架下可正常启动 |
| **Wave 0.5** | 无消耗 | **0 张** | ✅ 已完成 | 动态表现（平滑移动/撞墙/铺管/截断消散/吃花/孢子）+ 花丛 3 阶段持续语义 + 查理不转身与管道收口 | 局内表现丝滑清晰，花丛最终范围/下次预警/封锁 3 态语义准确，查理无穿帮 |
| **Wave 1** | 内置生图 | **4 张** | ✅ 初版验收（已复盘） | 初版实体 4 合 1 + 阿吉序列帧 + 地板/障碍 47-Blob | 跑通 96px 全链路并暴露锯齿、断木拼缝与串章问题，转入 Step A/B/C 架构升级 |
| **Step A** | 内置生图 | **2 张** | ✅ 已完成 | 补齐第 1 幕（`CONCEPT_05`）与第 4 幕（`CONCEPT_06`）关卡概念图 | 4 幕完整视觉锚点全部齐备，彻底解决画风串章 |
| **Step B** | 冷却窗口 | **0 张** | ✅ 已完成 | `LevelDecorator.gd`（4 层沙盘架构 + 4 项零额度 Shader）+ Mipmap/Box-Area 管线 + 管道染黄与图标修复 | 零额度搭好完整沙盘表现底座与抗锯齿工具链 |
| **Step C** | 内置生图 + 精修 | **5 张** + 精修 | ✅ 已完成 | `CONCEPT_05b`、粗描边精灵 + 去尾阿吉（`360×704`）、整株蓝花（`136×172`）、细软管（`12.5px`）、Splatmap 世界坐标草土混合与 7 件自然道具 | 实机画面零锯齿、零象限撕裂、障碍强区分 |
| **Step D** | Flow `0 点数` | **2 张** + 融合算法 | ✅ 已完成 | `CONCEPT_05c` / `06b` 下沉概念图 + **47-Blob 2.0 双框骨架** + **第 1 幕凹坑空地地板 47-Blob** + 大俯角查理 + 北/南 AO 适配 | 彻底去掉浮空蛋糕南崖壁，相连土坪与北坡水平接缝零撕裂，`Charlie-Default.png` 大俯角贴合棋盘 |
| **Wave 2** | Flow `0 点数` | `BG.png` ✅ + 叶毯/散件 2 张 ✅ | ✅ 已完成 | 锚定 `CONCEPT_05c` 的密林背景 `BG.png`（`1920×1080`）+ **四方连续深绿叶毯与白底散件 → 2.0 双框 SDF 合成粉花 3 阶段（`5184×288`，54×3）** + `TerrainMech.tres` | **阶段大里程碑达成**：`L1–L7` 与随机关完成第 1 幕 `96×96` 路线 B 成品级全套换皮（`8/8 PASS`） |
| **Wave 3** | Flow `0 点数`（含 `修改`） | **2 主图 + 6 `修改` 差分** | ✅ 已完成 | 新版做旧阿吉正式立绘 + `修改` 锁躯干 4 表情（`worried/panic/happy/wonder`）+ 新版查理正式立绘 + 2 CRT 表情（`alert/deadlock`） | 8 张 `1086×1448` 透明 PNG（`alphaDiff=0`）全数接入 [Characters.json](../../Resources/Dialogue/Characters.json) 与 12 份 `Story_*.json`（`VERIFY_WAVE3_PORTRAITS PASS=156 FAIL=0`） |
| **Wave 4** | Flow `0 点数` | **主视觉终稿 + 2 张 UI 图集** + 4 Shader | ✅ 已完成 | 按用户草图生成 `2720×1530` 四幕青绿白昼 `MainMenu_Bg.png` + 两段式开幕运镜 + 方案 A 模块化 `2×2` 九宫格底座与 `3×3` 贴纸包（13 件）+ 4 动态 TA Shader | 主菜单、选关、HUD、对话、设置与场景转场全面升级为方案 A 拼贴手账（`VERIFY_WAVE4_UI PASS=57 FAIL=0`） |
| **Wave 5** | Flow（无限额度 / 0 积分） | 第 2 幕地表 `A-28` + 概念图 `SHEET_06/07/08` | ✅ V2 阶段收官（后续转入 V3） | 第 2 幕 2D 道路/地表底座（`DecorRoad.gd` + `A-28`）+ B / A1 / C 全部概念设定图定稿归档（`SHEET_06/07/08`） | 停止复杂 2D 边缘缝合试错，第 2–4 幕完整环境与新机关实装转入 §7 第三代美术（V3）专项 |

### Wave 0 · 工具链与 0 额度升级先行（0 张额度，✅ 已完成）

- [x] **完成 §3 `96×96` 工程迁移**，确认 `--import` 与 headless 冒烟通过。
- [x] **编写 `tools/` 47-Blob 岛屿骨架生成器 + 切片拼装脚本**：
  - 生成第 1 幕通用的岛屿骨架图（`tools/art/gen_blob47_skeleton.mjs`，包含 47 种规范掩码 + `mask=255` 变体位置清单 + 四角定位靶标）。
  - 完成支持四角校准、抠图、拼装成 `TileSet` 贴图并输出拼接预览的自动化脚本（`tools/art/slice_blob47_atlas.mjs`）。
- [x] **程序化生成手绘风供氧管道 `Art/Tiles/path.png`（`960×96`，10 列，0 额度）**：
  - 由 `tools/art/gen_umbilical_path.mjs` 精确绘制「深炭黑（`#28302E`）波纹软管 + 荧光青蓝（`#45D8E8`）间隔发光环带 + 银灰卡箍 + 微弱手绘墨线抖动」，覆盖 `col 0..5`（横/竖/四弯角）与 `col 6..9`（E/W/S/N 端点半截瓦），保证 100% 居中严丝合缝。
- [x] **手账×终端风 UI 翻新（0 额度）**：
  - 对照 [SHEET_04_UIStyleGuide.jpg](concepts/SHEET_04_UIStyleGuide.jpg) 调整 [GardenTheme.tres](../../UI/Theme/GardenTheme.tres) 样式盒（风化暖米白 `#F5E6D0` 纸底、炭墨描边 `#28302E`、杏橙 `#F29E5F` 主按钮）及 `Art/UI/Icons/*.svg` 图标色彩。

### Wave 0.5 · 动态表现、花丛 3 阶段持续语义与查理不转身（0 张额度，✅ 已完成）

1. **花丛 3 阶段持续语义（`TerrainMech.tres` 3 行与 `MechanismCells` 持久显隐重构）**：
   - [x] `row 0` = **最终范围（始终微弱常显）**：在机关最终最大可达范围格上常驻极淡裂纹与地下浅根须（`MechRangeLayer`），低存在感不遮挡地板可读性，帮助玩家全局推演封锁边界。
   - [x] `row 1` = **下次生长预警（含 `shielded` 腾空补占）**：提前标出下次生长周期将要长出的格（`MechNextLayer`，包括此前被玩家身体挡住、处于 `shielded` 待腾空补占的格），随生长倒计时产生呼吸脉动提示。
   - [x] `row 2` = **已生长封锁**：当前已生效阻挡通行的占格（`MechanismCells`），新增占格落地时触发盛放粒子弹出表现。
2. **查理不转身与管道收口修正**：
   - [x] **查理固定朝向不旋转**：移除 `Tail`（查理）随管道延伸方向的整车旋转（`rotation = 0.0`），改为静止锚定姿态下的仪表盘 / CRT 屏幕呼吸微光（`CharlieGlow.gdshader`）与受击/拉扯轻震回弹。
   - [x] **尾格管道方向与端点居中收口**：修正起点尾格半截管道方向映射（`_endpoint_col(trail[0] - trail[1])`），并将 `Art/Tiles/path.png` `col 6..9` 端点瓦片在接口中心 `(48, 48)` 自然收口，避免与查理底盘/阿吉脚底产生穿帮。
3. **局内动态表现与氛围细节**：
   - [x] **平滑行走与撞墙回弹**：阿吉跨格采用轻量补间平滑位移动画；撞向不可走格或超长受限时触发短促撞墙轻震回弹。
   - [x] **铺管伸展与截断干脆消散**：前进时伴随供氧管平滑伸展；折返截断管道时保持「干脆利落」手感——被截去段就地脱扣化光消散，不拖泥带水。
   - [x] **吃花瓣 / 触达蓝花 / 静默孢子氛围**：收集散落花瓣与触达终点蓝花给出清晰闪光/粒子反馈；棋盘上空叠加轻量飘浮静默植物孢子氛围（`AmbientSpores`，严守零动物红线，遵循 `reduced_motion`）。

### Wave 1 · 第 1 幕实机棋盘核心主体（第 1 个 5h 窗口：主力 4 张 + 缓冲 2–3 张，✅ 已完成）

- [x] 1. **核心玩法实体 4 合 1 打包图（1 张）**：
  - 在**同一张纯白底 `2×2` 网格图**内严格用正俯视/极微 3/4 透视一次生成 4 个单格核心物，确保墨线粗细与水彩光影天然统一，已裁切输出：
    - **终点蓝花**（`Art/Sprites/Goal-Flower.png`，`108×135`）：荧光青蓝兜状花瓣 + **3 根高耸橙蕊朱红顶珠** + 深青绿阔叶。
    - **散落花瓣**（`Art/Sprites/pental.png`，`96×96`）：3 片青蓝泪滴花瓣（无绿叶与红蕊）。
    - **机关核心**（`Art/Sprites/core.png`，`96×96`）：高对比珊瑚粉花朵 + 电光品红花蕊 + 深墨绿尖叶。
    - **查理俯视起点**（`Art/Sprites/Charlie-Default.png`，`96×96`）：方正板岩灰顶盖 + 银色顶部护栏 + 倾斜蓝笑脸 CRT + 橙色 `AED` 凸起小包 + 侧面双青蓝气瓶 + 三角履带边缘。
- [x] 2. **阿吉俯视 4 向序列帧 `Art/Sprites/Algee-all.png`（1 张主力）**：
  - 生成 `4行×3列`（E/W/S/N × 迈步 A / 迈步 B / 站定，单帧 `96×144`，整表 `288×576`）。
  - 严守新设定俯视简化规范：透明气泡头盔、圆润鼠耳、5 处朱红密封环、单侧错位卡其补丁色块、斜挎腰带与一点青蓝标本瓶高光、朝上/朝侧时清楚露出后腰黑青供氧接口。
- [x] 3. **第 1 幕·静默密林地板 47-Blob 岛屿母图（1 张）**：
  - 喂入 Wave 0 骨架图，生成低饱和苔藓泥土碎石方砖（保留清晰炭墨砖缝、`1/4` 格外缘土石树根断面及多格 `mask=255` 自然变化）→ 切出 `54` 列（`47` 规范 + `7` 变体，`5184×96`）替换 `TILE_Grass_Blob47_01.png` 并重建 `TerrainGrassBlob47.tres`（保留 `uid://7oycm5hew1qb`）。
- [x] 4. **第 1 幕·静默密林障碍 47-Blob 岛屿母图（1 张）**：
  - 喂入同一套骨架图，生成盘踞深棕树根、覆苔倒木、半埋旧石阶与碎石矮墙（低饱和冷灰暗褐为主，**零粉红花朵**）→ 切出 `54` 列（`5184×96`）替换 `TILE_Wall_Blob47__01.png` 并重建 `TerrainWall.tres`（保留 `uid://dbo1r0lej0lvf`）。

### Step A · 四幕实机关卡概念图定稿（2 张额度，✅ 已完成）

- [x] **第 1 幕 · 静默密林**：已归档 [CONCEPT_05_LevelSilentForest.jpg](concepts/CONCEPT_05_LevelSilentForest.jpg)（暖米绿苔藓石板底、深暗树桩/倒木/锈路牌强反差障碍、三阶段粉花与林间静默孢子）。
- [x] **第 4 幕 · 旧文明核心 / 遗迹档案库**：已归档 [CONCEPT_06_LevelArchiveCore.jpg](concepts/CONCEPT_06_LevelArchiveCore.jpg)（冷白洁净室地砖、褪色 `START` 标线、暗灰铁皮档案柜/玻璃培养箱/维生舱/旧终端与地下档案厅）。
- [x] 与既有 [CONCEPT_03_LevelRoundabout.jpg](concepts/CONCEPT_03_LevelRoundabout.jpg)（第 2 幕）和 [CONCEPT_04_LevelGreenhouse.jpg](concepts/CONCEPT_04_LevelGreenhouse.jpg)（第 3 幕）共同构成四幕完整视觉锚点，并已登记至 [风格圣经与锚点索引.md](风格圣经与锚点索引.md)。

### Step B · 0 额度 4 层沙盘底座与抗锯齿修复（0 张额度，✅ 已完成）

- [x] **新增纯表现装饰模块 `Scripts/Systems/LevelDecorator.gd`**（接入 `Level.gd`，0 规则改动，未配素材时自动静默跳过）：
  - 地板 `mask=255` 实心内格自动启用 Godot 8 向旋转/翻转（`flip_h / flip_v / transpose`）。
  - **Dual-Grid 双材质过渡层（`GroundPathBlend`）**：支持由 5 块母瓦程序化旋出的 15 种过渡瓦，在实心内部格用确定性低频噪声绘制小径/石板斑块。
  - **有序规则多格障碍覆盖层（`ObstacleProps`）**：按 `2×2 → 2×1 → 1×1` 优先级栈覆盖完整古树桩/倒木/锈路牌等独立道具，支持 16–24px 上沿微溢出与 Y-Sort。
  - **语义感知离散贴花层（`GroundDecals`）**：裂纹/苔藓/碎枝优先聚在障碍墙根与棋盘外缘，出生点旁留淡淡履带印，终点蓝花格留淡青光晕。
- [x] **4 项零额度 Shader 与氛围层**：世界空间低频水彩晕染 + 统一纸纹 Shader、墙根 2D 伪 AO + 偏色接触阴影、动态斑驳光影叠层（响应 `reduced_motion`）、幕次轻量调色与柔暗角。
- [x] **抗锯齿、资产质检脚本与细节修复**：全量精灵/瓦片 `.import` 开启 `mipmaps/generate=true`；升级 `tools/art/png_lib.mjs` 为 **Box-Area 抗锯齿下采样 + 边缘去色污染 + 黑白灰度区间质检 + `#45D8E8` 发光遮罩自动提取**；添加轻量绘本沸腾线（Line Boil）Shader；优化 `HosePulse.gdshader`（剩 ≤2 步保留黑青底色，仅边缘轻微杏橙光晕，不再整管染黄）；为左上角花瓣图标补炭墨描边。

### Step C · 按新规范重做第 1 幕正式资产（5 张主力图，✅ 已完成）

- [x] **更新第 1 幕概念锚点**：生成并定稿 [CONCEPT_05b_LevelSilentForest_SoilGrass.jpg](concepts/CONCEPT_05b_LevelSilentForest_SoilGrass.jpg)（暖沙褐土坪 × 柔和鼠尾草绿 Dual-Grid 草径过渡、高反差多格障碍、粗描边大色块）。
- [x] **粗描边大纯色精灵 4 合 1（1 张）**：按 `CONCEPT_05b` 的粗炭墨大色块简化画风重做终点蓝花（`Goal-Flower.png`）、散落花瓣（`pental.png`）、机关核心（`core.png`）、查理正俯视（`Charlie-Default.png`）。
- [x] **粗描边阿吉 4 向序列帧（1 张）**：同画风重做 `Algee-all.png`（`288×576`），**彻底去掉外露假尾巴软管**（仅背面后腰留圆形小接口）。
- [x] **第 1 幕纯净基础土坪地板 + 纯净高反差暗障碍 47-Blob（2 张）**：对照 `CONCEPT_05b`，地板纯净暖沙褐土坪（`TILE_Grass_Blob47_01.png`，连接边无缝均衡 + 灰度 70% / std 11.2% 达标）、障碍深暗高反差密根/苔岩（`TILE_Wall_Blob47__01.png`，灰度 36% 达标、零跨格断木、零粉花）。
- [x] **第 1 幕「Splatmap 无缝草坪 + 纯自然障碍道具池 + 离散贴花」（1 张，0 额度工程升级）**：生成 `TILE_Act1_GrassSeamless.png`（`256×256` 四方连续草坪，接入 `BoardWatercolor.gdshader` 世界坐标 Splatmap 水彩草土混色，彻底消除象限接缝）、7 件自然障碍道具（`2×2` 古树桩、`2×1` 完整倒木、`1×1` 小树墩/苔石 A/苔石根簇 B/苔藓石堆/稀有锈路牌 ≤2，启用纯道具覆盖并隐藏方形障碍底瓦）及 8 格 `DECALS_Act1.png`；随后完成 Step C 精修（`extract_goal_from_anchor.mjs` 补齐整株终点蓝花 `136×172`、`path.png` 改细至 `12.5px`、`Algee-all.png` 放大至 `360×704`、草土对比度拉大）。

### Step D · 47-Blob 2.0 骨架升级与第 1 幕凹坑空地地板重绘（✅ 已完成）

1. **升级骨架生成器 [gen_blob47_skeleton.mjs](../../tools/art/gen_blob47_skeleton.mjs) 至 2.0 规范（✅ 已完成）**：
   - [x] **双框防越界**：外框浅红虚线标明 `96×96` 切片极限，内框连通融合且**移除内部网格分割线**，空边/外角/内凹空角圆角内缩；已生成 [blob47_v2_floor_recessed.png](../../tools/art/out/blob47_v2_floor_recessed.png)、粉花三阶段双框骨架与 [blob47_v2_preview.png](../../tools/art/out/blob47_v2_preview.png)。
   - [x] **下沉概念图定稿**：归档第 1 幕 [CONCEPT_05c_LevelSilentForest_Recessed.jpg](concepts/CONCEPT_05c_LevelSilentForest_Recessed.jpg) 与第 4 幕 [CONCEPT_06b_LevelArchiveCore_Recessed.jpg](concepts/CONCEPT_06b_LevelArchiveCore_Recessed.jpg)。
2. **Flow 重绘第 1 幕「往坑里看」地板 47-Blob 母图 + 大俯角查理（✅ 已完成）**：
   - [x] 通过 [slice_stepd_assets.mjs](../../tools/art/slice_stepd_assets.mjs) 切片重建 `TILE_Grass_Blob47_01.png`（`5184×96`，54 列，保持 `TerrainGrassBlob47.tres` `uid://7oycm5hew1qb`）并跑通双通道平滑接缝融合（`mean=68.5%, std=11.2%`）；同步调整 [LevelDecorator.gd](../../Scripts/Systems/LevelDecorator.gd) 强化北缘落影（`0.64`）、柔化南缘 AO（`0.24`）。
   - [x] 重绘并切出大俯角 3/4 顶视 `Art/Sprites/Charlie-Default.png`（`116×116`，`mean=40.0%`）。

### Wave 2 · 疯长粉花 3 阶段（2.1 透底三态 `120×120` 溢出）+ 纯黑底幕与做法 A 外围封边（✅ 已完成）

1. **疯长粉花 3 阶段 47-Blob 图集（全 4 幕终生通用 · ✅ 已完成升级至 2.1）**：
   - [x] 初版（2.0）已验证实心叶毯质地过死；升级版（2.1）通过 Flow 生成纯 `#FFFFFF` 白底 3×3 **透底枝叶藤簇与迷你花束**（`raw_flower_foliage_clusters.png`），配合 `raw_flower_components.png` 经 [slice_wave2_flower.mjs](../../tools/art/slice_wave2_flower.mjs) 彻底移除实心底毯，输出 `Art/Tiles/TILE_Flower_Blob47_Animated_01.png`（`6480×360`，`54` 列 × `3` 行，逻辑 `96×96` / 视觉 `120×120` 四周各 `12px` 自然溢出）。
   - [x] 不透明覆盖率（`alpha>=128`，统计 `96×96` 逻辑格内）：`row0=7.7%`（芽点裂纹）/ `row1=35.9%`（疏松藤蔓花苞）/ `row2=84.8%`（透底茂密丛 + 自然探出叶尖，零半朵截断）；[GenBlob47MechWall.gd](../../tools/GenBlob47MechWall.gd) 支持动态 `texture_region_size` 并就地重建 `54×3` `120×120` `TerrainMech.tres`（保留 `uid://dt67is7gr5ute`）。
2. **纯黑底幕 + 做法 A（RPG Maker 式双圈密林外围封边 · ✅ 已完成）**：
   - [x] 放弃随棋盘尺寸难以贴合的整张风景插画局内背景（保留 `Art/Backdrops/BG.png` 文件兼容，运行时默认由 `LevelDecorator._build_void_backdrop()` 以 `VoidBackdropLayer` `layer=-10` 纯黑 `#000000` 取代并隐藏 `World/Bg`）。
   - [x] 新增 `Resources/Shaders/RimVoidFade.gdshader`（世界空间棋盘距离场渐暗羽化），同步更新 `DappledLight.gdshader`（按距离场裁剪光影防矩形边界）与 `ActColorGrade.gdshader`（`min(graded, vignette_color.rgb)` 防止暗角提亮纯黑四角）。
   - [x] 通过 Flow 生成第 1 幕 3×3 密林封边套件并经 [slice_act1_rim.mjs](../../tools/art/slice_act1_rim.mjs) 输出 9 张透明贴图至 `Art/Props/Rim/`（`A-22`，已开启 `mipmaps/generate=true`），由 `LevelDecorator._build_outskirt_rim()` 自动按 Ring 1 柔和径向暗影垫 + 外推 Ring 2 暗冠（`OutskirtRimBack`，`z=-2`，零树叶被 `Ground` 切边）与北侧连拼双树冠 / 两侧灌木 / 中间岛状空位中低矮灌木 / 南侧低矮收边防遮挡（`OutskirtRimFront`，`z=0`, `y_sort_enabled`）包裹任意尺寸手工关与随机关。
3. **统一 2.5D 接地 Y-Sort + 实线岩石与草土平滑（✅ 已完成）**：
   - [x] 在 `Level.gd` / `LevelDecorator.gd` 启用 `World.y_sort_enabled = true`：平铺底层（`Ground` / `GroundDecals` / `WallAoLayer` / `MechRangeLayer` / `MechNextLayer`）锁 `z_index=-1`，立体与主体层统一 `z_index=0` 按接地点 Y 排序（`MechanismCells` `-18` < `PlayerCells` `-6` < `EntityRoot` `0` < `Tail` `+1` < `Head` `+3` < 障碍底座）；彻底解决北缘树、中间岛状空位灌木、管道、花丛与角色间的前后遮挡冲突。
   - [x] 通过 Flow 重绘 2×2 实线炭墨苔藓岩石并经 [slice_act1_boulders.mjs](../../tools/art/slice_act1_boulders.mjs) 替换发虚的 `PROP_Act1_BoulderA_1x1.png`（`mean=38.0%`）与 `PROP_Act1_BoulderB_1x1.png`（`mean=37.5%`）；`BoardWatercolor.gdshader` 改为 45° 旋转双八度柔化噪声并调 `grass_edge_softness=0.115` 消除草土交界方块锯齿。
4. **扩展障碍包 + 踩踏不清预览修复 + 60/80/90 透明度 + 清晨混沌光雾（✅ 已完成）**：
   - [x] [slice_act1_rim.mjs](../../tools/art/slice_act1_rim.mjs) 新增纯白谷底检测 + `--only-clipped`，仅最小量重切被旧 `width/3` 误切的 7 张边缘树图（零残留断片），未动已切好的 `Shrub_A` / `South_LowA`。
   - [x] 修复 [RuleState.cs](../../Scripts/Algorithms/RuleState.cs) `GetNextGrowthCells()` 移除 `!_trail.Contains(c)`（踩踏/遮挡仅阻挡生成最终障碍，不清掉预告贴图）；[Level.gd](../../Scripts/Systems/Level.gd) 将花丛三态透明度改为 `0.60 / 0.80 / 0.90`，非生长步仅调 `_sync_mech_urgency()`，机关核心恢复 `z_index = 1`。
   - [x] 新增域扭曲混沌 Shader [GodRays.gdshader](../../Resources/Shaders/GodRays.gdshader)（`z=4`，非公约倍频光束 + 浮尘闪烁）与 [MorningMist.gdshader](../../Resources/Shaders/MorningMist.gdshader)（`z=2`，中心淡/林缘微浓晨雾）。
   - [x] 通过 Flow 生成并经 [slice_act1_obstacles_v2.mjs](../../tools/art/slice_act1_obstacles_v2.mjs) 切出 8 件新障碍（满底 `2×2` 巨石阵、`L` 型拐角 A/B、`3×1` 长倒木、`1×2` 纵向倒木、`1×1` 高树 A/B、`2×1` 双树冠）；大树桩改绑 `2×1` 根基并接入 `update_occlusion_reveal()` 遮挡平滑虚化（`alpha=0.36`）。
5. **障碍多样性：4 级稀有度灵活令牌桶冷却 + 2D 空间排斥 + 确定性乱序调度（✅ 已完成）**：
   - [x] 在 [LevelDecorator.gd](../../Scripts/Systems/LevelDecorator.gd) 定义 `RARITY_TIERS`（`T1 普通` `cd=2 / dist=2` → `T2 常规` `cd=4 / dist=3` → `T3 特色` `cd=6 / dist=4` → `T4 稀有地标` `cd=10 / dist=6`），每落下一个障碍按占地格数累加全局积分（`1×1=+1 / 2×1=+2 / L,3×1=+3 / 2×2=+4`），单道具可单独覆写参数并跨 1–4 幕复用。
   - [x] 引入确定性 Fisher-Yates 乱序扫描（消除左上角稀有偏置）、`±12%` 弹性冷却微抖动与 3 档选取（完全就绪 → 柔化半就绪 → 多格让位或单格最远最久兜底）；10 粒 seed 实测分布均衡（`T1: 86 / T2: 48 / T3: 47 / T4: 19`，`T4` 最小间距 `3.16` 格，`VerifyDiversity PASS=81 FAIL=0`）。
- **Wave 2 出口（✅ 已验证）**：`dotnet build`（0 警告 0 错误）、`VerifyPhaseAll`（`PASS=73 FAIL=0`）、`VerifyDiversity`（`PASS=81 FAIL=0`）、Godot `--import`、全量 mipmaps、`inspect_art_assets.mjs --scan-art`（`8 passed, 0 warned`）与 `LevelSolver.tscn`（`SOLVABLE=6 UNSOLVABLE=0 UNKNOWN=1 MODEL_ERROR=0`）全部通过。

### Wave 3 · 新设定主角正式立绘 & AVG 全表情（Google Flow `0 点数`，✅ 已完成）

1. **新版阿吉正式立绘 `normal`（✅ 已完成）**：
   - 经 Flow（`Nano Banana 3`, `3:4`, `2K`, `0 点数`）基于 `SHEET_05_Algee_Worn.jpg` + `SHEET_01_Characters_Anchor.jpg` 生成并验收：全 8 项硬锚点、**5 枚银瓶全部竖置无遮挡**、对侧不对称补丁（左肘/右膝）、银灰胶带、腰带青蓝花瓣标本瓶与方格研究报告纸角齐全；覆写替换 `Art/Portraits/Algee_illusitration.png`（保留 `.import` UID）。
2. **新版阿吉 4 表情差分（Flow `修改` 独立分支 · ✅ 已完成）**：
   - 从定稿原版 `normal` 独立分支调用 Flow `修改` 生成 `worried`（倒八字担忧眉 + 汗滴）、`panic`（惊呼大张嘴 + 4 滴漫画汗滴）、`happy`（笑眼灿烂大笑）、`wonder`（星眸小圆 `o` 嘴）；经 [process_wave3_portraits.mjs](../../tools/art/process_wave3_portraits.mjs) 以羽化面部/头盔内蒙版回贴至 `normal` 身体，实现 `alphaDiff=0`（95.5% 像素完全锁定），输出 `Algee_worried/panic/happy/wonder.png`（均 `1086×1448`）。
3. **新版查理正式立绘 `normal`（✅ 已完成）**：
   - 基于 `SHEET_01_Characters_Anchor.jpg` + 阿吉新立绘笔触锚点生成，补齐全部 7 项硬锚点（`||||/` 计数划痕、斜置 `:)` CRT 屏、`AED` + 白心闪电、双镜头与遥测小屏、L 型青蓝折板、双半透明气瓶、三角履带与黑青供氧管）；覆写替换 `Art/Portraits/Charlie_illusitration.png`（保留 `.import` UID）。
4. **查理 2 态 CRT 表情 `alert` (`:o`) 与 `deadlock` (`x_x`)（Flow `修改` + 屏区锁定 · ✅ 已完成）**：
   - 从查理 `normal` 独立分支生成保留自然透视与像素辉光的 `:o` 与 `x_x`，由脚本仅合成 CRT 玻璃屏内区域（`alphaDiff=0`，98.0% 车身像素锁定），输出 `Charlie_alert.png` / `Charlie_deadlock.png`（均 `1086×1448`），8 张全数开启 `mipmaps/generate=true` 并接入 [Characters.json](../../Resources/Dialogue/Characters.json) 与全部 12 份 `Story_*.json`（只改 `pose` 字段）。

### Wave 4 · 草图版四幕主视觉 & 方案 A 模块化拼贴 UI（Google Flow `0 点数`，✅ 已完成）

1. **草图版四幕纵深主视觉 `MainMenu_Bg.png`（`2720×1530`，✅ 已完成）**：
   - 严格基于用户手绘构图草图 + Wave 3 定稿阿吉/查理生成，经 Flow `修改` 抹除阿吉右侧多余小段软管尾尖，通透青瓷薄雾白昼、零飞鸟/零动物、无黄橙夕阳；归档 [CONCEPT_07_MainMenu_CliffVista.jpg](concepts/CONCEPT_07_MainMenu_CliffVista.jpg) 与 [SHEET_04b_UIStyleGuide_OptionA.jpg](concepts/SHEET_04b_UIStyleGuide_OptionA.jpg)，覆写 `Art/UI/MainMenu_Bg.png`（保留 `uid://bq7jowfomnnco`）。
   - `MainMenu.tscn` / `MainMenu.gd` 落地两段式开幕演出（居中大 Logo + 「点击/按任意键开始」 → 背景 `0.78× → 0.90×` 右移推近零模糊 + Logo 滑至左上 + 4 按钮顺次弹入 + 温和鼠标视差与孢子粒子）。
2. **方案 A 模块化 UI 四层工作流（13 件 `Art/UI/Parts/*.png` + 4 动态 TA Shader · ✅ 已完成）**：
   - Flow 生成 `2×2` 纯净九宫格底座包（`UI_Panel_Paper9Slice` / `UI_Button_Cream9Slice` / `UI_Button_Apricot9Slice` / `UI_Badge_Slate9Slice`）与 `3×3` 科考拼贴贴纸包（和纸胶带、银灰胶带、杏橙名牌、查理迷你 CRT `:)`、无字青蓝蓝花印章、胜利蓝花徽章、藤蔓角饰、毛边标题纸条、波浪分割线），由 [slice_wave4_ui.mjs](../../tools/art/slice_wave4_ui.mjs) 自动切片去白底与去色污染并开启 mipmaps。
   - 新增 `Resources/Shaders/UI/` 下 4 个轻量 Shader：`UIPaperHalftone`（纸纹+斜向网点+微沸腾线）、`UIButtonPopWave`（悬停青蓝×杏橙波浪扫过+动态网点）、`UICrtAccent`（CRT 扫描线+微流光）、`UITransitionHalftone`（`0.28s` 圆形网点波浪切场景转场，headless/automation 同步直切）；全面接入 `GardenTheme.tres`（9-Slice）、`MainMenu`、`LevelSelect`/`LevelCard`（蓝花通关印章）、`LevelHUD`（CRT 身长条+胜利徽章盖章动画）、`DialogueOverlay`（阿吉杏橙胶带/查理 CRT 双名牌）与 `SettingsOverlay`。

### Wave 5 · 第 2 幕 2D 底座与三大新机关概念定稿（V2 收官阶段）

- **V2 收官结论（2026-12-27）**：已完成第 2 幕可玩 2D 底座（`DecorRoad.gd` 中心线引导道路 + 分区道具/贴花 + `elevated` AO 与高架外围封边 + `A-28` 基础纹理包），以及第 2–4 幕三大新机关的完整世界观与概念锚点图归档（[SHEET_06_MechB_FluffBloom.jpg](concepts/SHEET_06_MechB_FluffBloom.jpg)、[SHEET_07_MechA1_MyceliumSpore.jpg](concepts/SHEET_07_MechA1_MyceliumSpore.jpg)、[SHEET_08_MechC_SymbioticFig.jpg](concepts/SHEET_08_MechC_SymbioticFig.jpg)）。
- **不再继续堆叠 2D 边缘/凹坑/悬空拼接算法**：第 2–4 幕完整环境瓦片与三大新机关正式美术（**不制作临时 2D 占位精灵**）统一移交至下述 **§7 第三代美术（V3）专项**，在全 4 幕玩法与手工关卡稳定定型后一次性落地。

---

## 5. 每波验收与入库纪律

每波生图与切图完成后，必须按 [art-generation.md](../agents/skills/art-generation.md) §4–§5 走完闭环后再进下一波：

1. **实图防漂移检查**：用 `read_file` 打开生成图与拼接预览图，逐条核对阿吉 8 锚点、查理 7 锚点、零动物红线、静态障碍禁画粉花、47-Blob 接缝连续性。
2. **标准后处理**：白底去杂边抠透明 Alpha；TileSet 资源通过工具脚本就地重存并恢复首行原 `uid="uid://..."` 头。
3. **引擎导入校验**：执行 `godot --headless --path . --import`（路径与参数见 [godot-tooling.md](../agents/skills/godot-tooling.md)），确认零 `ERROR` / `Parse Error`。
4. **资产登记与 LFS**：更新 [开发文档](../开发文档.md) §3.9（`A-xx`）资产清单；所有大尺寸 `.png` 按 `.gitattributes` 走 Git LFS，提交使用 `asset:` / `art:` 前缀并注明编号。

---

## 6. 当前推进状态与接续点（Handoff · 2026-12-27）

### 6.1 已完成（第 1 幕「静默密林」实机闭环 + 全 4 幕通用底层）
- **前期管线与基础资产（`Wave 0` / `Wave 0.5` / `Wave 1` / `Step A–D`）**：`96×96` 升级、4 层沙盘 `LevelDecorator.gd`、Splatmap 无缝草土混色、粗描边阿吉 `360×704`（无外露假尾巴）、大俯角 3/4 查理 `116×116`、整株终点蓝花 `136×172`、纤细 `12.5px` 脐带管道、凹坑透视 47-Blob 2.0 地板（`mean=68.5%`）、北强南柔伪 AO。
- **纯黑底幕 + 做法 A（RPG Maker 式双圈密林封边，`A-08 / A-22`）**：`VoidBackdropLayer`（`#000000`，隐藏 `World/Bg` 兼容旧场景）；9 张 `Art/Props/Rim/RIM_Act1_*.png`（纯白谷底检测仅重切被误切的 7 张，零碎叶断片）；`RimVoidFade.gdshader` 距离场羽化 + `ActColorGrade.gdshader` 防提亮纯黑四角 + `DappledLight.gdshader` 距离场裁剪；`OutskirtRimBack`（`z=-2`）用程序化柔和径向暗影垫防切边。
- **透底三态 `120×120` 溢出粉花与踩踏修复（`A-05` 2.1）**：移除实心底毯，改用透底枝叶藤簇与迷你花束按逻辑 `96×96` / 视觉 `120×120`（四周 `12px` 自然溢出）合成 `6480×360`（54×3）；不透明覆盖率 `row0=7.7% / row1=35.9% / row2=84.8%`；透明度阶梯调整为 **`0.60 / 0.80 / 0.90`**；修复 `RuleState.cs` `GetNextGrowthCells()` 与 `Level.gd` 非生长步 `_sync_mech_urgency()`，踩踏/遮挡仅阻挡最终成障碍、不再清空预告贴图。
- **统一 2.5D 接地 Y-Sort + 机关核心 `z=1`**：`World`、`OutskirtRimFront`、`ObstacleProps`、`MechanismCells`（`-18`）、`PlayerCells`（`-6`）、`EntityRoot`（`0`）、`PlayerFx`（`Tail +1 / Head +3` 反向补偿）全部按接地点排序；北缘高树恒在北行管道/花/阿吉后方，中间岛状空位禁刷高树冠仅刷中低矮灌木；`Mechanism` 机关核心恢复 `z_index = 1` 清晰浮于障碍之上。
- **扩展障碍包 + 体感校准 + 树冠遮挡平滑虚化（`A-21`）**：Flow 重绘实线炭墨 `BoulderA/B` 替换发虚旧石；新增 8 件障碍（满底 `2×2` 巨石阵、`L` 型拐角 A/B、`3×1` 长倒木、`1×2` 纵向倒木、`1×1` 高树 A/B、`2×1` 双树冠）；原 `2×2` 大树桩改绑 `2×1` 逻辑根基（上溢 `96px`）；大树桩与高树接入 `update_occlusion_reveal()`（角色/管道/花瓣/蓝花进入北侧树冠区时 `0.14s` 平滑淡出至 `alpha=0.36`）。
- **清晨密林动态混沌光雾与平滑草土**：`GodRays.gdshader`（`z=4`，40° 左上斜射 + 双层域扭曲 + 非公约倍频混沌光束 + 微浮尘）、`MorningMist.gdshader`（`z=2`，三层域扭曲流场薄雾，中心 `0.036` / 林缘 `0.128`）、`BoardWatercolor.gdshader` 45° 旋转双八度柔化噪声（`grass_edge_softness=0.115`）。
- **障碍多样性调度器**：`LevelDecorator.gd` 落地 4 级稀有度灵活令牌桶冷却（`RARITY_TIERS`）+ 2D 最小排斥间距 + 确定性乱序扫描（10 seed `VerifyDiversity PASS=81 FAIL=0`）。

- **Wave 3（主角正式立绘 & AVG 全表情，`A-09` · ✅ 已完成）**：全部经 Google Flow `Nano Banana 3`（`2K`, `0` 点数）产出，共 8 张 `1086×1448` 透明 PNG（阿吉 `normal/worried/panic/happy/wonder` + 查理 `normal/alert/deadlock`），经 [process_wave3_portraits.mjs](../../tools/art/process_wave3_portraits.mjs) 锁定 `alphaDiff=0`（零白毛边、零切换跳动），全数开启 mipmaps、注册 [Characters.json](../../Resources/Dialogue/Characters.json) 并接入 12 份 `Story_*.json`（`VERIFY_WAVE3_PORTRAITS PASS=156 FAIL=0`）。

- **Wave 4（草图版四幕主视觉 + 方案 A 模块化拼贴 UI，`A-08 / A-23` · ✅ 已完成）**：按用户手绘草图生成 `2720×1530` 青瓷白昼主视觉 `MainMenu_Bg.png`（抹除右侧多余软管尾尖、零飞鸟/零动物），落地两段式开幕运镜与孢子/鼠标视差；拆分为 `2×2` 九宫格底座 + `3×3` 贴纸印章共 13 件透明部件（[slice_wave4_ui.mjs](../../tools/art/slice_wave4_ui.mjs)）并配套 4 个动态 UI TA Shader，全量接入 `GardenTheme.tres`、`MainMenu`、`LevelSelect`/`LevelCard`、`LevelHUD`、`DialogueOverlay`、`SettingsOverlay`、`SceneTransition`（`VERIFY_WAVE4_UI PASS=57 FAIL=0`）。

### 6.2 待办路线（按优先级推进）
1. **待办 · 游戏双语艺术大 Logo 重制（Google Flow 生图定制）**：将主菜单「阿吉与花海」中文主标 + `Algee & Blooms` 英文副标改为专门生图定制的透明底艺术 Logo（替代现成字体叠层），与路线 B 拼贴手账质感进一步统一。
2. **Wave 5（V2 收官 · 2026-12-27 对齐）**：
   - **第 2 幕当前 2D 可玩底座已收尾（`A-28`）**：完成 `DecorRoad.gd` 中心线引导道路（按种子随机 2/4 车道 + 直道/缓弯/自动倒圆角 S 弯）、地表分区联动障碍/贴花（`asphalt / sidewalk` 分区、`curb` 禁大贴花）、高架 `elevated` 透视 AO 与完整做法 A 高架外围封边骨架，以及 `TerrainAct2Overpass.tres` + `TILE_Act2_Overpass_Blob47.png` / `TILE_Act2_AsphaltSeamless.png` / 修长版 `TILE_Act2_CurbStrip.png` / `DECALS_Act2.png`。**不再继续投入复杂的 2D 边缘缝合/退化算法试错**。
   - **三大新机关世界观与概念图全部定稿归档**：机关 B **绒冠惊羞花**（[SHEET_06_MechB_FluffBloom.jpg](concepts/SHEET_06_MechB_FluffBloom.jpg)）、机关 A1 **菌丝孢子花 / 真菌子实体**（[SHEET_07_MechA1_MyceliumSpore.jpg](concepts/SHEET_07_MechA1_MyceliumSpore.jpg)）、机关 C **共生无花果（巨型隐头母囊 × 发光花粉小果）**（[SHEET_08_MechC_SymbioticFig.jpg](concepts/SHEET_08_MechC_SymbioticFig.jpg)）。**当前阶段暂不制作临时 2D 占位精灵**，待全 4 幕玩法与关卡定型后统一进入 **§7 第三代美术（V3）专项**落地。
3. **Wave 4 实机复验项（已完成两轮精修）**：
   - 首轮：修复标题中心对齐、开始游戏悬停对比、程序化 `36px` 锐利方格纸、选关 `Badge`/`BadgeMuted` 统一几何、L1–L3 旧 HUD 覆盖清理、演化标签中文化 + 胶囊底条、思源黑体（`A-24`）/ 站酷快乐体（`A-10`）字体分层。
   - 二轮（交互焦点 + 9-Slice 去糊 + 8px 栅格规范）：
     - **鼠标跟随焦点**：`JuicyButton.gd` 在 `mouse_entered` 时（仅 `focus_mode != FOCUS_NONE` 且未禁用）自动 `grab_focus()`，使青色 `StyleFocus` 框跟随鼠标并与键盘无缝同步，同时不干扰局内 `focus_mode = 0` 的 HUD 图标按钮；修复 `MainMenu` `MenuFrame`（`450 → 440px`）误触发全宽保护禁用了悬停缩放微倾的隐藏 Bug。
     - **9-Slice 中间模糊块根治**：`slice_wave4_ui.mjs` 新增 `buildClean9Slice` / `sanitize9SliceCenter`，按高度等比缩放并将 `Cream`/`Apricot`（`128×128`，边距 `18/18/20/20`）、`Slate`（`128×128`，边距 `22/22/24/24`，铆钉与内倒角全收进切线内）与 `Paper`（`256×256`，边距 `20/20/22/22`）拉伸中心区平滑纯化为 100% 均匀底色（`maxDelta=0`）；仅对 4 张 `*9Slice.png.import` 关闭 `mipmaps/generate=false` 杜绝 GPU 缩比跨切线渗色；同步 `GardenTheme.tres` 切线与 `StyleBadge`/`StyleBadgeMuted` `content_margin=0`、`StyleFocus` `expand_margin=0`。
     - **8px 栅格对齐规范**：`LevelHUD` 顶栏统一 `y=24..96`（中线 `y=60`，`StatsPanel`/`TitlePill`/`ActionsPanel` 共轴，三项核心数值同基线 `PetalHeader`+`PetalSub`），随机关第二排左右统一 `y=112`（左 `TagList` `x=32`、右 `RandomMetaRow` 锁死右缘 `-32` 且 `SeedBtn` 宽 `140px` 对齐两枚图标）；`LevelSelect`（`1440×840`）消除 `CardMargin` 左右缩进实现标题/返回键与双列卡片 `0px` 通栏齐平，补全宽细线波浪分割线与固定 `96×96` 居中 `StatusSlot`；`MainMenu` 左列锁 `x=112..552` 与 `TitleCluster` 共轴 `x=332`。
   - **三轮（《UI 设计规范》建档 + 局内 HUD 单行极简重构）**：
     - 先行编写权威视觉工程规范 [UI设计规范.md](UI设计规范.md) 并同步 `功能需求文档.md` §5.4、`开发文档.md` §3.9（`A-23`）、`风格圣经与锚点索引.md`、`AGENTS.md` 与 `scene-dev.md`。
     - 局内 `StatsPanel` 重构为纯单行图标优先（去「身长」「花瓣效益」「每片增幅」「距生长」与倒计时数字）：`LengthGauge`（`136×34` 深炭底槽+内缩 `2px` 青蓝条+`24px` 暖白/亮珊瑚叠字配 `5px` 深墨屏蔽描边）、`PetalBlock`（花瓣图标+`26px` `+N`）、`GrowBlock`（矢量 `ICON_BloomCore.svg` + `22×22` 纯花苞槽位）；恢复 `SoftPanel` 安全内边距 `22/16/24/18`（实测 `StatsPanel=582×73`，进度条距上下内框线均留足 `8px` 呼吸空白，`VERIFY_HUD_MINIMAL PASS=38 FAIL=0`）。
   - **四轮（HUD 反馈升级 + 矢量图标统一 + 存档死锁与调试态隔离）**：
     - 新增统一粗墨线矢量图标 `ICON_BloomCore.svg`（替换位图 `core.png`）与 `ICON_Check.svg`（花瓣全吃完保留该栏并切换为弹入对勾，不再突兀删栏）。
     - `LevelHUD.pulse_length_gain()`：摘到花瓣时触发管道进度条、图标与叠字弹跳 + 青蓝高光闪烁（响应 `reduced_motion`）。
     - 修复 `SaveManager.gd` `0` 步死锁 Bug；编辑器 `dev` 态升级为临时会话文件 `user://dev_session_save.cfg`（启动清残留、运行真实 `.tmp → rename` 原子写入、关闭/退出自删），QA/Release 同步启用原子写入。
   - **五轮（统一 Y-Sort + 源头避让 + 像素包围盒虚化 + 花丛三段式反馈 + 装饰种子路由器）**：
     - `Mechanism` 回归 `z_index=0` + `y_sort_origin=-10`，后续于六轮升级为严格单轴全序。
     - `LevelDecorator` 新增源头避让（高树/大树桩北侧溢出避开出生点/蓝花/花核，零常驻虚树）+ 真实像素 `Rect2` 包围盒虚化兜底（含外围灌木）。
     - `LevelHUD` 落地花丛生长三段式反馈（步进单苞微弹、剩 1 步强化呼吸、生长瞬间 `pulse_growth_trigger()` 强弹旋闪 + 波浪盛放）。
     - 新增跨平台 `FNV-1a` 装饰种子路由器 `LevelDecorator.resolve_decor_seed()`（支持纯数字 / 英文辨认码 / `SPECIAL_SEED_PRESETS` 特殊预设），7 个手工关统一配置 `decor_seed_code = "LEVEL_01"`..`"LEVEL_07"`。
   - **六轮（单轴 Y-Sort 全序根治同格花核压底 + 不可走地板圆润水彩压暗）**：
     - 全部主体统一 `z_index=0` 并经子 Sprite/偏移反向补偿保持视觉零位移，建立严格单轴全序：`MechanismCells(-18)` < `PlayerCells(-6)` < `ObstacleProps(+34.56)` < `Mechanism(+36)` < `Tail(+37)` < `Head(+38)`（跨行间隙 `40px`，零跨行倒挂）；同步补偿 `_play_rejected_move_fx`、`_play_tail_recoil` 与三者 `ContactShadow` 局部偏移（`Head -19 / Tail -14 / Mechanism -30`）。
     - `LevelDecorator.match_obstacle_props()` 接入 `mech_center_set`：多格障碍（`2×2 / L / 3×1 / 2×1 / 1×2`）跳过花核格，花核同格 `1×1` 仅允许低矮岩/树墩（禁高树与路牌）且锁定 `jitter.y=0.0`，确保同格花核稳压 `ObstacleProps`。
     - `BoardWatercolor.gdshader` + `_build_grass_splat_texture()` 升级为 `FORMAT_RG8`（`SUB=8` 子像素/格）：`.r` 维持双线性平滑草土混合，`.g` 对二值 `obstacle_set` 执行 2 轮可分离 5-tap 高斯 `[1,4,6,4,1]/16` 模糊并叠加旋转 `fbm2` 水彩边扰动（`obs_shade_strength=0.36`），连块障碍自动融合成圆润过渡的暗色底斑，零额外节点与 DrawCall。
   - **七轮（机关花核纯花无茎多角度纹理包 `A-03` · 左右镜像 · 全幕次解耦）**：
     - 经 Google Flow（`Nano Banana 3`, `2K`, `16:9`, `0` 点数，引用 `core.png`）产出**完全去茎干、仅留花萼及以上**的 `3×2` 纯花精灵表，由 `tools/art/slice_mech_cores.mjs`（自动定位最宽纯白间隙中线切分）输出 6 张透明 PNG 至 `Art/Sprites/MechCore/`（`CORE_Dormant_Upright/Left/Right.png` `108×108`、`CORE_Active_Upright/Left/Right.png` `116×116`，全部 `edgeTouch=false`、`pass=true`、均值对齐 `59.5–60.0%`、已开 `mipmaps`）。
     - `Mechanism.gd` + `LevelDecorator.pick_mech_variant()`（`0..3`）/ `pick_mech_flip_h()` + `Level.gd` 按做法 A 拉开未长与单格盛放区分度：**所有未长格**统一使用紧凑无茎花苞（`Dormant_*`，裸地 `0.86×` / 障碍 `0.92×` 上偏 `-6px` 露底）且负阶段蓝染从 `lv=-1` `45%` 起跳单调加深至 `-10` `100%`；**已占格（含仅长 1 格 `lv=0`）**立刻切至全开 5 瓣盛放花（`Active_*` + `core.png` 第 4 变体，`1.04×`，原色，障碍格上偏 `-8px`），配合生长弹跳保留基础缩放与确定性 `flip_h` 左右镜像。
   - **八轮（方案 B · 休眠花核底部弧形露珠轮数指示与 `lv=-1` 临醒光晕脉冲）**：
     - 新增 4 枚炭墨手绘矢量 SVG（`Art/Sprites/MechCore/PIP_DewBlue.svg` / `PIP_DewStar5.svg` / `PIP_DewWake.svg` / `HALO_WakeRing.svg`），并在 `Mechanism.tscn` 中以 `Core` 同级节点预置 `WakeHalo` 与 `DormantPips/Pip0..Pip4`（避免继承蓝染/镜像/缩放，脚本零建节点）。
     - 按 5 进位制直观呈递剩余苏醒轮数（`-10`=2 星、`-6`=1 星+1 露、`-2`=2 露、`-1`=单颗暖珊瑚临醒露+`WakeHalo` 呼吸外晕+`FloraSway` 轻柔摇曳），并联动 `Level._sync_mech_urgency()` 与 `reduced_motion`。

---

## 7. 第三代美术（V3）专项演进方案：3D 模块化单元 + 绘本化 MToon 管线

> **状态**：**规划稿（非权威）**。V2 阶段已完成收官归档；本节用于确保后续任意开发者或 AGENT 启动 V3 专项迭代时，无需重翻历史讨论即可直接按架构与锚点图推进。

### 7.1 V2 收官基线与切入 V3 的工程动因

- **V2 已锁定遗产（100% 复用或作直引锚点）**：
  - 第 1 幕「静默密林」完整成品级 2D 棋盘（下沉地板 47-Blob 2.0、Splatmap 草土混合、15 件自然障碍与 4 级令牌桶调度、9 件做法 A 外围封边、混沌光雾）；
  - 全 4 幕通用资产：阿吉/查理精灵（`A-02`）、无茎纯花多角度花核与露珠指示（`A-03`）、蓝花/花瓣（`A-04`）、`2.1` 透底 `120×120` 三态疯长粉花（`A-05`）、10 列脐带管道（`A-06`）、8 张 AVG 全表情立绘（`A-09`）、Wave 4 方案 A 模块化 UI（`A-23`）与四幕大地图（`A-25`/`A-26`/`A-27`）；
  - 第 2 幕「外围高架」2D 可玩底座（`DecorRoad.gd` 中心线引导 2/4 车道 + 分区障碍/贴花 + `elevated` AO + 高架外围封边骨架 + `A-28` 基础纹理包）；
  - **全部三大新机关世界观与概念定稿图**（零动物红线）：
    - 机关 B **绒冠惊羞花**：[SHEET_06_MechB_FluffBloom.jpg](concepts/SHEET_06_MechB_FluffBloom.jpg)（[元素锚点卡 §6](元素锚点卡-花海与都市废墟.md#6-绒冠惊羞花机关-b--第-2-幕)）
    - 机关 A1 **菌丝孢子花 / 真菌子实体**：[SHEET_07_MechA1_MyceliumSpore.jpg](concepts/SHEET_07_MechA1_MyceliumSpore.jpg)（[元素锚点卡 §7](元素锚点卡-花海与都市废墟.md#7-菌丝孢子花--真菌子实体机关-a1--第-3-幕)）
    - 机关 C **共生无花果（巨型隐头母囊 × 发光花粉小果）**：[SHEET_08_MechC_SymbioticFig.jpg](concepts/SHEET_08_MechC_SymbioticFig.jpg)（[元素锚点卡 §8](元素锚点卡-花海与都市废墟.md#8-共生无花果机关-c--第-4-幕巨型隐头母囊--发光花粉小果)）
- **为何停止在 2D 边缘缝合上继续试错**：
  - 本作是**随机生成地图**，无法像《空洞骑士》那样逐张手绘整幅场景；在 2D 瓦片管线内强行模拟高架南缘悬崖、破洞下悬空与下沉坑壁透视，需叠加大量脆弱的 Dual-Grid 退化、半透明遮罩与边界特例脚本，不仅自然感易露破绽，还会随幕次线性爆炸。
  - **本质破局**：地图数据本来就是多张二维矩阵的叠加（`floor_set` / `obstacle_set` / `DecorRoad` / 实体坐标），天然适合**程序化拼装 3D 模块化单元块**。用真实 3D 几何 + 定向光影 + 大气雾接管地表、边坡、洞口悬空与远景，对独立开发而言比继续发明十几套 2D 缝合算法更省力且上限更高。

### 7.2 启动前置条件（准入门槛）

> 在满足以下门槛前**不启动 V3 引擎改造**，避免美术与规则双线返工：

1. 全 4 幕玩法与新机关（B / A1 / C）规则、C# 精确求解器与回归用例全部稳定定型；
2. 章节选关与解锁框架（`Step 1.4`）及第 2–4 幕核心手工关卡布局定稿；
3. 确认为目标桌面平台（Godot 4.7 Forward+ / Windows d3d12，已放弃 Web 导出）保留足够 GPU 预算。

### 7.3 核心架构：2D 逻辑矩阵直驱 3D 模块化组装

- **零规则改动**：100% 复用 `Scripts/Algorithms/` 的 C# `RuleState`、`LevelSpec`、`DecorRoad` 道路中心线与 `LevelState.gd` 适配层。
- **数据流**：
  ```text
  2D 矩阵真值（floor_set / obstacle_set / DecorRoad zone / hole_set / 实体坐标）
      ↓ 程序化网格拼装器（纯表现层，确定性 seed）
  3D 模块单元场景（地板块 / 边坡崖壁 / 桥墩悬空 / 道路路肩 / 建筑与自然障碍）
      + 统一 3D 远景背景与高度/深度大气雾
      ↓
  定向 Camera3D（正交或低畸变微俯视，精确标定每格 96×96 px 投影）
  ```
- **优势**：洞口悬空、高架桥侧厚度、下沉土坡与东西侧边坎全部由真实 3D 侧面/厚度几何自然产生，彻底根除“缺两侧裱花”“底部方砖压扁成矩形”“路肩巨石感与挖孔突变”等 2D 顽疾。

### 7.4 绘本化 3D 渲染管线（MToon × 路线 B）

- **基础环境**：Godot 4.7 Forward+（Windows `d3d12`），`DirectionalLight3D` 固定 45° 斜射主光（对齐 `CONCEPT_05/06`），启用柔和投影与轻微环境光遮蔽。
- **绘本化 MToon Spatial Shader**（参考 MToon 开源思路 / MIT 或独立自写，避免引入未审核第三方重插件）：
  1. **2–3 阶冷暖偏色阴影**（绝不用纯黑阴影；延续 [风格圣经](风格圣经与锚点索引.md) 色板：密林偏 `#2A3328`、高架/地铁偏 `#1F2D3A`）；
  2. **水彩笔触过渡噪点**：在阶梯明暗交界带叠加低频世界空间噪点扰动，杜绝塑料感硬切卡通影；
  3. **克制边缘光（Rim Light）**：为远景废墟、障碍倒角与高光叶面补极轻轮廓亮度以拉开前后景层次；
  4. **炭墨轮廓描边（`#28302E`）**：Inverted-Hull 或深度/法线边缘检测实现轻重自然的手绘墨线阶梯（前景实、远景淡/无）；
  5. **全屏统一纸纹与幕次色温调色**：复用 V2 的纸纹颗粒、冷暖分级与柔暗角，保证 3D 画面严丝合缝贴合路线 B 绘本气质。

### 7.5 两阶段平滑落地路线

| 阶段 | 技术形态 | 性能与工程风险 | 与现有 2D 系统衔接 |
| --- | --- | --- | --- |
| **V3-Phase 1（优先 MVP）**：进关单帧静态烘焙 | 进关时在隐藏 `SubViewport` 内组装 3D 棋盘单元与远景，用标定好的定向 `Camera3D` **单帧渲染烘焙成高清 2D 底图**，烘焙完成即释放临时 3D 节点 | **运行期零持续 3D 开销**（低配机完全友好）；只需关注单关进场烘焙耗时与显存释放 | **100% 无缝复用**现有 2D `PlayerCells`、`MechanismCells`、实体精灵、Y-Sort、特效与方案 A HUD |
| **V3-Phase 2（进阶演进）**：带法线贴图 Billboard 融入实时 3D | 将阿吉、查理、蓝花、粉花、B/A1/C 及部分立体障碍升级为**带 Normal Map 的面向相机 `Sprite3D` 纸片**，放入真实 3D 场景实时渲染 | 中等 GPU 开销与工程量；需做低配画质档位与性能回归 | 纸片角色统一接收真实 3D 斜射光影与投影，并支持第 4 幕核心附近高活力植物的实时呼吸/摆动形变 |

### 7.6 四幕 3D 模块件清单（约 8–15 件 / 幕）与新机关 V3 落地规格

**四幕场景 3D 单元规划**（低面数手工白模/程序化块 + 绘本贴图 + 共享 MToon 材质）：
- **第 1 幕 · 静默密林（`recessed`）**：土坪/草径地表块、北/侧内斜土坡与树根坎壁、古树桩（2×1）、倒木（2×1/3×1/1×2）、苔藓巨石阵、林缘双树冠与灌木、锈路牌。
- **第 2 幕 · 外围高架与街区（唯一 `elevated`）**：水泥方砖板、柏油路面直/弯/S 弯段（直读 `DecorRoad.gd` 中心线）、修长现浇路肩条、破损混凝土桥侧与钢筋断面、下方桥墩与悬空洞口内壁、公路隔离墩、护栏、歪斜路灯与远景废墟楼宇剪影。
- **第 3 幕 · 沉没地铁与玻璃温室（`recessed`）**：陶瓷站台砖、浅水洼反光片、黄黑警示带与排水栅格、站台侧墙、H 型工字钢柱、锈蚀旋转闸机、石凳、碎裂温室铁艺玻璃框。
- **第 4 幕 · 旧文明核心 / 遗迹档案库（`recessed`）**：破损洁净室白砖、褪色 `START` 标线、观察窗墙裙与上层栏杆、倾倒铁皮档案柜、玻璃培养箱、停摆维生舱与旧终端设备。

**三大新机关 V3 专属表现规格（直引定稿概念图）**：
- **机关 B · 绒冠惊羞花**（[SHEET_06](concepts/SHEET_06_MechB_FluffBloom.jpg)）：暖乳白绒冠（`#F5E6D0`）+ 淡鹅黄护瓣（`#F7E8B5`）；完整态带极克制的**暖白花粉排斥气场 Shader**，在邻接疯长粉花或 A1 时显现柔和波纹抗衡；踩踏瞬间播护瓣内卷与绒絮炸散粒子；失效态切换为低对比灰绿扁平空花萼。
- **机关 A1 · 菌丝孢子花 / 真菌子实体**（[SHEET_07](concepts/SHEET_07_MechA1_MyceliumSpore.jpg)）：中性暗色菌体 + **可染色生物荧光遮罩（Tint-Mask）**，支持单关无上限配对并按程序顺次递进分配柔和荧光色（`#F29E5F` 暖琥珀橙 → `#A78BFA` 淡紫丁香 → `#B5E05A` 嫩黄绿……，自动跳过青蓝与珊瑚粉）；砖缝发光菌丝脉随触发传递高速亮脉冲并引爆目标孢子花簇。
- **机关 C · 共生无花果**（[SHEET_08](concepts/SHEET_08_MechC_SymbioticFig.jpg)）：浑圆深翠隐头母囊（随核心生态活力呈现沉稳**呼吸鼓胀形变**），顶冠清晰嵌有 **N 个空心凹槽果眼**实时显示授粉进度；离体半透明花粉小果采用「颜色 + 棱瓣几何」双编码（避开青蓝/珊瑚粉/暖白），与对应母囊同频呼吸并飘出**定向微光花粉丝**；采摘时小果破壳弹出**弧形花粉流光彗尾飞入空凹槽**；集满后母囊如熟果般 **5 瓣裂开摊平**露出发光内花盘通行区。

### 7.7 V3 验收与性能门禁

1. **投影对齐误差 ≤ 1px**：`Camera3D` 烘焙后的 3D 棋盘格中心与 2D 逻辑格 `GridMetrics.cell_center(c)` 严丝合缝对齐；
2. **烘焙性能与内存**：Phase 1 记录进关烘焙耗时（目标不拖慢正常切关体感），烘焙完成立即释放 `SubViewport` 与临时 3D 节点防显存泄漏；
3. **世界观与可读性红线**：严守「零动物生态」（无鸟/蝶/蜂/虫/鱼）；保留黑白灰度分层（远景 `20%–35%`、障碍 `30%–45%`、地板 `65%–75%`、主角与花朵最高对比）；
4. **无障碍兼容**：所有纸片摆动、光尘、气场与菌丝脉冲统一响应 `SettingsManager`「减少动态效果」开关（`reduced_motion`）。
