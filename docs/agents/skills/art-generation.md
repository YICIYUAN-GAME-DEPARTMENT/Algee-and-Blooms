# Skill: 游戏美术素材生成与锚点防漂移（art-generation）

**描述：** 在生成或重绘游戏角色立绘、俯视小人、玩法元素、47-blob 地形瓦片、背景插画与手绘 UI 皮肤时使用。通过「风格圣经 + 锚点卡 + 参考图锁死 + 生成后验收/入库流水线」，防止 AI 生成过程中的角色漂移、透视错乱与格子失配。

> 本技能遵循 [research-first](research-first.md) 方式 C（学习开源社区 `SKILL.md` 美术生成工作流后按本仓库规范独立复现）；资产命名、目录、LFS 与登记仍以 [开发文档（权威）](../../开发文档.md) §3 与 [godot-tooling](godot-tooling.md) 为准。

---

## 使用场景

- 扩充 AVG 对话多表情立绘（`Art/Portraits/`）或重绘俯视 4 方向序列帧（`Art/Sprites/`）
- 绘制路线 B（手绘墨线 + 柔和水彩/厚涂）正式替换瓦片集（地板 / 障碍 / 机关花 3 帧 / 供氧管）
- 生成新章节废墟生态背景图（`Art/Backdrops/`）、概念插图或手绘 UI 边框/贴图（`Art/UI/`）
- 检查生成图是否发生特征丢失（如丢掉球形头盔、银色气瓶、AED 工具箱、粉花黑绿对比等）

---

## 1. 硬性前置：锚点锁死（Anchor Lock First）

在通过内置浏览器打开 Google Flow 生图或动手重绘任何正式美术前，**必须先读**：

1. [风格圣经与锚点索引](../../art/风格圣经与锚点索引.md) —— 锁定整体路线、色板与章节生态。
2. 对应的锚点卡：
   - 阿吉 → [人设卡 · 阿吉（Algee）](../../art/人设卡-阿吉-Algee.md)
   - 查理 → [人设卡 · 查理（Charlie）](../../art/人设卡-查理-Charlie.md)
   - 蓝花 / 花瓣 / 粉花 / 管道 / 废墟瓦片与障碍 → [元素锚点卡 · 花海与都市废墟](../../art/元素锚点卡-花海与都市废墟.md)
3. **强制绑定参考图**：每次生图都必须附带对应权威原稿（而非仅靠文字描述）。在 Google Flow 中优先直接选用项目素材库中已有的权威原稿参考图；若使用本地工具调用则显式传入绝对路径：
   - 阿吉：`Art/Portraits/Algee_illusitration.png`
   - 查理：`Art/Portraits/Charlie_illusitration.png`
   - 整体氛围/主视觉：`Art/UI/MainMenu_Bg.png`

---

## 1.5 主力生图通道：内置浏览器接管 Google Flow（无限额度 / 0 积分）

1. **默认执行方式**：生图时默认通过内置浏览器（`browser` 子代理）直接打开并接管 **Google Flow**（`https://flow.google.com/`，项目 `Algee&Blooms`，模型 `Nano Banana 3`、`2K`），在网页上直接完成填词、勾选参考图、生图、挑片与下载。
2. **无限额度原则**：Google Flow 生图额度无限且**不消耗积分（0 积分）**，无需做“省额度”妥协，也不应优先走限额的 `image-generator`；遇到角色漂移、构图偏差或细节瑕疵，直接继续重生成或使用 Flow 内置「修改」分支打磨至完全达标。
3. **协作边界（参考图上传强制由用户手动完成）**：纯文生图、复用 Flow 项目素材库已有参考图、Flow 内置「修改」局部差分、挑片与下载全部由 AGENT 直接接管内置浏览器闭环完成；**浏览器子代理不得尝试自动向 Google Flow 上传本地参考图 / 47-Blob 骨架图**——每次需要新参考图时，先检查 Flow 项目「上传的内容」库中是否已存在，若缺失则**直接列出本地文件路径请用户手动拖入上传**，用户确认完成后再继续接管同一标签页完成后续生图与下载。

---

## 2. 风格契约（Route B Style Contract）

所有新产出正式美术必须满足以下四项风格约束：

| 维度 | 契约标准 |
| --- | --- |
| **艺术方向** | 末世后植物疯长 × 废弃都市（Cozy Post-Apocalyptic Botanical）—— 阳光斜照、安静又微带异样美感的废墟植物园，**不走压抑脏黑废土** |
| **笔触技法** | 路线 B：松弛但有主次的**手绘黑墨线**（线宽随轮廓与内部细节有轻重变化）+ 柔和**水彩/厚涂色块**（轻微纸纹与自然混色边缘） |
| **三层色彩分工** | ① **底景/地板层**（低饱和冷灰水泥、暖灰碎砖、风化柏油）→ ② **入侵危机层**（珊瑚粉花瓣 + 荧光品红花蕊 + 深墨绿藤蔓）→ ③ **主角与目标层**（奶白宇航服、警示橙圆环/AED箱、发光青蓝管道/花瓣/蓝花） |
| **镜头与透视** | 玩法棋盘元素（地板/障碍/实体/管道）严格使用**正俯视或极轻微 3/4 正交俯视（Top-Down Orthographic）**，保证四向拼接对齐；立绘与插画可使用透视构图 |

---

## 3. 可复用 Prompt 模板

> 使用时复制对应模板，**完整保留锚点卡中的 Must-Have 英文锚点词**，只替换 `[可变字段]`。在 **Google Flow** 中执行时，直接从项目素材库勾选对应权威参考图并粘贴英文 Prompt，把模板里的 `<ABSOLUTE_PATH_...>` 替换为对所选参考图的指代即可。

### 3.1 AVG 角色立绘 / 表情变体（`Art/Portraits/`）

```text
Generate a character portrait illustration for "Algee & Blooms" in Route B style (expressive hand-drawn black ink lineart with soft painterly watercolor/gouache washes, subtle paper grain), strictly faithful to the reference image: <ABSOLUTE_PATH_TO_CANONICAL_PORTRAIT>.
Subject: [Algee / Charlie] in [EXPRESSION / POSE, e.g., worried sweatdrop, surprised alert, cheerful smile], [FRAMING, e.g., bust-up / full-body standing].
Keep ALL canonical visual anchors intact: [PASTE MUST-HAVE ANCHORS FROM CHARACTER CARD].
Background: flat pure solid white (#FFFFFF) with clean outer silhouette and zero drop shadows, text, or watermarks, ready for clean background removal.
```

### 3.2 俯视 4 方向序列帧小人（`Art/Sprites/`）

```text
Generate a clean top-down / slight 3/4 orthographic 2D game sprite sheet on a flat solid white background for "Algee & Blooms" in Route B hand-drawn ink & soft watercolor wash style, strictly matching <ABSOLUTE_PATH_TO_CANONICAL_PORTRAIT>.
Grid layout: 4 rows x 3 columns (12 equally spaced square cells, zero overlapping):
- Row 1: Walking Right (frame 0 step A, frame 1 step B, frame 2 neutral idle)
- Row 2: Walking Left (frame 0 step A, frame 1 step B, frame 2 neutral idle)
- Row 3: Walking Down / Front (frame 0 step A, frame 1 step B, frame 2 neutral idle)
- Row 4: Walking Up / Back (frame 0 step A, frame 1 step B, frame 2 neutral idle, showing lower-back umbilical port)
Keep ALL canonical anchors: clear round bubble helmet, round cream mouse ears, vermilion collar/cuffs/ankle rings, 5 silver suit canisters, brown boots, plus simplified asymmetric worn patch color block & tiny cyan vial accent on waist belt. NO trailing umbilical hose drawn on ANY sprite frame (Row 3 back view shows only a small circular lower-back metal port; the hose is rendered separately by PlayerCells). No text, no grid border lines drawn inside sprite cells.
```

### 3.3 玩法元素与疯长花 3 阶段（`Art/Sprites/` / `Art/Tiles/`）

```text
Generate a clean top-down orthographic 2D puzzle tile element sheet for "Algee & Blooms" in Route B hand-drawn ink & soft watercolor wash style, strictly matching <ABSOLUTE_PATH_TO_ELEMENT_REF>.
Target item: [Goal Flower / Collectible Petals / Spreading Mechanism 3-Stage Sequence / Umbilical Hose Modular Segments].
[PASTE ELEMENT ANCHORS & STAGE CONTRACT FROM 元素锚点卡-花海与都市废墟.md].
Perspective: strict top-down orthographic aligned to square tile footprints, crisp readable silhouette against muted grey concrete, isolated on flat solid white background with no text or shadows bleeding outside cells.
```

### 3.4 47-Blob 废墟地板 / 无机障碍瓦片（`Art/Tiles/`）

```text
Generate a modular top-down orthographic 47-Blob 2.0 island master sheet (using our Double-Frame Organic Skeleton with NO loose standalone tiles) for a 2D grid puzzle game in Route B hand-drawn black ink lineart + soft watercolor/gouache wash style, strictly matching the color & texture of <STYLE_REF>.
Biome: [Act 1 Silent Forest recessed clearing / Act 2 Ruined Overpass elevated deck / Act 3 Sunken Subway & Conservatory recessed platform / Act 4 Archive Core recessed cleanroom].
Category: [Playable Floor (low-saturation, low-contrast <12%, uniform grid seams aligned to 48px/96px; recessed north inner slope with soft south closing for Acts 1/3/4 OR elevated concrete deck edge with rebar for Act 2 only) / Static High-Contrast Obstacles (dark muted grey/rust/brown hard-edged props or natural barriers so coral-pink flowers pop; ZERO pink flowers)].
Strict constraints: uniform square grid scale, seamless internal edges, crisp figure-ground contrast, NO animals/birds/insects, no text.
```

### 3.5 主视觉插画 / 概念背景与手绘 UI 皮肤（`Art/Backdrops/` / `Art/UI/`）

> 现行局内棋盘外围优先采用「纯暗底幕 + 做法 A 外围封边套件」以兼容任意尺寸手工关与随机关；下列模板主要用于主视觉、概念锚点、剧情过场或 UI 皮肤。

```text
Generate a 16:9 widescreen [key visual / concept illustration / UI nine-patch frame asset] for "Algee & Blooms" in Route B cozy post-apocalyptic botanical hand-inked watercolor style, matching <Art/UI/MainMenu_Bg.png>.
Mood & Lighting: [Silent morning forest mist / Golden afternoon sunbeams & floating pollen over elevated ruined highway / Blue-hour twilight reflections over flooded subway conservatory / Cool faint ceiling pools in underground archive core].
ZERO animals rule: strictly NO birds, butterflies, insects, or fish — only silent floating plant spores. No text, no UI mock elements, no watermarks.
```

---

## 4. 防漂移验收清单（Anti-Drift QA）

生成图片后，**必须用 `read_file` 打开实图**按下列检查表逐项核对；任一项不通过即打回重生成或修图：

1. **阿吉防漂移**：
   - [ ] 透明球形头盔 + 领口带铆钉朱红环是否完整？
   - [ ] 是圆润**鼠耳**（奶白外耳 + 浅粉内耳），没有漂移成猫耳/兔耳？
   - [ ] 胸前黑色交叉系带、5 个银色圆筒气瓶（领下 1、双大臂外侧 2、双大腿外侧 2）、袖口/裤脚朱红环、深棕胶头绑带靴是否齐全？
   - [ ] 若见背面/侧面，后腰圆形供氧接口与黑底青蓝条纹管是否在正确位置？
   - [ ] 立绘/三视图是否保留不对称卡其粗针脚补丁（单侧膝盖+对侧手肘）、少量修补胶带与斜挎腰带（青蓝花瓣标本瓶 + 露出一角方格研究报告），且不遮挡 5 枚银色气瓶？
2. **查理防漂移**：
   - [ ] 仍是方正板岩灰履带车，没有漂移成双足人形或圆球机器人？
   - [ ] 顶部斜装 CRT 屏幕显示蓝色像素表情（常态 `:)` / 紧张 `:o` / 死局 `x_x`）？
   - [ ] 正面大主镜头 + 右下青蓝角块 + 醒目的**橙色 AED 急救箱（白心闪电）** + 右侧双半透明蓝青气瓶 + 三角橡胶履带 + 面板边角微弱计数划痕是否齐全？
   - [ ] 输出脐带为**黑底荧光青蓝环纹管**？
3. **花海与废墟防漂移**：
   - [ ] **零动物生态红线**：场景、背景与瓦片中**没有任何飞鸟、蝴蝶、昆虫或鱼类**（只允许植物与漂浮孢子）？
   - [ ] 终点蓝花（青蓝花瓣 + 深青绿叶 + 朱红顶橙黄花蕊）与散落青蓝花瓣颜色清晰、不与粉花混色？
   - [ ] 疯长粉花保持珊瑚粉花瓣 + 电光品红花蕊 + 深墨绿藤蔓，3 阶段密度区分明显？
   - [ ] 静态障碍为硬朗冷灰/锈色人造无机物，绝不长得像活体植物？
   - [ ] 玩法贴图角度是否为正俯视/统一微 3/4，格子边缘是否清晰可读？

---

## 5. 后处理与 Godot 4.7 接入管线

图片通过第 4 步验收后，禁止直接把原图丢进仓库，必须走完以下工程管线：

1. **抠图与去白边**：将白底/纯色底转为透明 Alpha 通道并清理半透明毛边（消除贴图黑/白光晕）。
2. **格子对齐与尺寸规格**：
   - 路线 B 单格标准：已定稿 **`96×96 px`**（立绘/背景保持高清原图比例）。
   - **地形瓦片集（47-blob 铁律，见 [godot-tooling](godot-tooling.md) §3）**：地板 / 墙 / 机关三套图集必须严格保持 **ascending canonical blob 47 列序**（高频内部/直边变体横向追加在 `col 47+`）。机关花现行为 **54 列 × 3 行持续语义**（`2.1` 透底，逻辑 `96×96` / 视觉 `120×120` 四周各 `12px` 自然溢出）：`row 0`=最终最大范围常显 / `row 1`=下次生长预警 / `row 2`=已生长封锁。重铺与导入禁止使用 `set_cells_terrain_connect`。
   - **玩家身体管道图集**：`Art/Tiles/path.png` 保持 **10 列单行**（`col 0..5` 连接直/弯段 + `col 6..9` E/W/S/N 端点半截瓦）。
   - **玩家头部精灵表**：`Art/Sprites/Algee-all.png` 保持 `hframes=3 × vframes=4`（4 行方向 E/W/S/N × 3 列帧：0/1 移动两帧 + 2 停留帧），同步核查 `Level._set_head_anchor` 接口点偏移。
   - 若替换既有 `.tres` 图集尺寸（如 32px → 64/96px），须同步更新对应 `TileSet.tile_size` 与 `GridMetrics.CELL_PX`，且**保留 `.tres` 首行原 `uid="uid://..."` 头**，否则场景引用会全部失联。
3. **命名与目录落位**：按 [开发文档](../../开发文档.md) §3.3–§3.4 命名（`CHR_` / `TILE_` / `UI_` / `BG_`）并放入 `Art/Portraits/`、`Art/Sprites/`、`Art/Tiles/`、`Art/Backdrops/` 或 `Art/UI/`。
4. **引擎导入校验**：执行 `godot --headless --path . --import`（路径见 [godot-tooling](godot-tooling.md) §1），确认零 `ERROR / Parse Error`。
5. **LFS 与资产登记**：大尺寸二进制贴图（`.png` / `.webp`）由 `.gitattributes` 自动追踪走 Git LFS；将新增或替换正式资产的编号、路径与规格登记到 [开发文档](../../开发文档.md) §3.9（`A-xx`）。

---

## 资料依据与许可证

- **方式**：方式 C（学习开源社区 `SKILL.md` 美术生成工作流后，按本项目 Godot 4.7 工程规范独立编写，不复制外部代码或提示词原文）。
- **参考资料**（访问日期：`2026-12-13`）：
  - `gamedev-skills/awesome-gamedev-agent-skills`（`skills/disciplines/create-game-assets/SKILL.md`：风格契约、资产清单规划与许可证追踪思路）
  - `0x0funky/agent-sprite-forge`（母帧锁死 → 切分 → 对齐引擎精灵帧表的流水线思路）
  - `MingfengHong/pixel-art-studio` & `aldegad/sprite-gen`（色板约束、底色抠除与模块化瓦片导出规范）
- **项目自有资产版权**：全部参考原稿（`Algee_illusitration.png`、`Charlie_illusitration.png`、`MainMenu_Bg.png` 等）均为项目自有原创美术资产，仅用于本项目内部生成锚定与资源制作。
