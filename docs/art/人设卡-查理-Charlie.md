# 人设卡 · 查理（Charlie）

> **权威参考图（生成必传）**：`Art/Portraits/Charlie_illusitration.png`、`Art/UI/MainMenu_Bg.png`
> **对白语境参考**：`Resources/Dialogue/Story_Level01_Start.json`、`Story_Level02_Start.json`、`Story_Level04_Start.json`

---

## 1. 角色定位与性格气质

- **身份**：**旧文明最后的 AI**，方正憨厚、略带复古工业磨损感的履带式维生/采集探测车；在零动物植物废墟中负责锚定并开启维生装置，通过脐带管道为阿吉供氧，与阿吉共同寻找「人类存在证明」与生命火种。
- **核心设定**：开启维生装置后自身必须固定在起点（`S` 出生点），无法移动，只能由阿吉拖着管道向前探索；收集散落青蓝花瓣后可为阿吉延长管道上限。
- **性格与神态**：冷静、笃定、一板一眼、带点冷面笑匠式的机械幽默（如“看到了。”、“是的，蓝色的花。”、“这是必要的。”、“数据库已更新。”）。全部情绪主要通过头顶 CRT 小方屏上的像素颜文字表达。

---

## 2. 视觉硬锚点（Must-Have Anchors）

> 生成任何角度、Q 版俯视或插画时，**以下 7 组硬件特征缺一不可**：

| 部位 | 权威视觉描述（以 `Charlie_illusitration.png` 为准） |
| --- | --- |
| **1. 方正装甲车身** | **方正厚重、略带划痕与铆钉的做旧板岩灰金属箱体**（`#6E7674`），顶部围绕一圈银灰色金属防撞护栏管、散热百叶窗格栅与斜插天线；**装甲面板一角刻有几道细微的金属计数划痕（`||||/`）**，默默记录走过的迷宫次数 |
| **2. 顶部 CRT 表情屏** | 车顶偏中央斜架着一台**厚边框复古小方屏显示器（CRT Monitor）**，黑色屏幕内显示发光的**荧光青蓝像素笑脸 `:)`**（由 2 条竖眼与弧形像素点嘴组成） |
| **3. 正面双镜头与遥测屏** | 车体正面左上为**硕大的内凹圆形黑框主摄影镜头**，其左下方配有一枚带橙红微光的辅助小镜头；主镜头右侧嵌有**方形网格面板 + 蓝色条状数据遥测小屏** |
| **4. 橙色 AED 急救包** | 主镜头正下方有一条**银色金属保护横杆**，横杆后固定着一个**醒目的亮橙色方扣急救工具包（`#D95536` / `#F29E5F`）**，包盖上印有 **`AED` 字样与白色爱心+闪电图标**（正式立绘与特写统一以 `Charlie_illusitration.png` 为准） |
| **5. 青蓝装甲角块与双气瓶** | 车体正/侧面右下转角处有一块**亮青蓝色涂装装甲折板**（`#45D8E8`）；车身右侧（或外侧凹槽）**并排竖装两枚半透明亮青蓝色圆柱形液体/氧气罐**，上下有深灰金属箍带锁紧 |
| **6. 三角履带底盘** | 车身左右两侧为**厚实稳重的三角形橡胶坦克履带**（内部包覆大中下三组圆形滚轮），底盘扎实、贴地感强 |
| **7. 黑青条纹供氧软管** | 从车体后部及左侧接口绕出一条**粗壮的黑色波纹管，上面带有均匀间距的荧光青蓝环纹**（`#28302E` + `#45D8E8`），作为阿吉的脐带管道与移动轨迹 |

---

## 3. CRT 屏幕状态与俯视精灵规范

### 3.1 CRT 屏幕状态立绘（`Art/Portraits/`，Wave 3 已定稿入库 3 态）

- `normal`（常态）：蓝色像素弧形笑脸 `:)`（`Charlie_illusitration.png` 基准）。
- `alert`（身长触顶 / 机关即将生长预警）：蓝色像素惊讶圆嘴 `:o`（`Charlie_alert.png`）。
- `deadlock`（本关判负 / 死局）：蓝色像素 `x_x` 晕眩眼 + 横线嘴（`Charlie_deadlock.png`）。

### 3.2 俯视棋盘起点贴图（`Art/Sprites/Charlie-Default.png` 规范）

- 处于出生点 `S` 格上，作为管道的绝对锚点；**游戏内固定朝向不旋转（`rotation = 0`）**，配合 `CharlieGlow.gdshader` 呈现 CRT 微光呼吸与轻震回弹。
- **俯视防丢失要点**：在单格大俯角 3/4 顶视下，**方正板岩灰顶盖 + 银色顶部护栏 + 倾斜蓝笑脸 CRT 屏 + 侧边双青蓝气瓶 + 橙色 AED 凸起小包 + 三角履带边缘**必须清晰可辨（不可漂移成圆形扫地机器人或人形机甲）；**车身贴图禁画外露假软管**，供氧管道统一由 `PlayerCells` 从接口中心自然衔接。

---

## 4. 直接可复制的 Prompt 锚点块

### 英文锚点块（推荐给图像生成模型）

```text
Charlie (must stay 100% faithful to reference Art/Portraits/Charlie_illusitration.png): a boxy, weathered slate-grey armored tracked rover (#6E7674) with silver tubular top guard rails, visible rivets, cooling vents, and subtle carved metallic tally scratches (||||) on one corner of the armor plating. Mounted on top is a tilted boxy retro CRT monitor displaying a glowing cyan-blue pixel smiley face ":)". The front face features a large recessed circular main camera lens with a smaller glowing-orange auxiliary lens on its left, a small square grid & blue telemetry readout to its right, a bright vermilion-orange AED pouch (#D95536) featuring "AED" text and a white heart-with-lightning emblem secured behind a silver front bar below the lens, and a turquoise-cyan corner armor plate on the lower right. Mounted along the side are twin vertical translucent glowing cyan-blue pressurized canisters held by dark metal straps. It rides on heavy triangular black rubber caterpillar treads on both sides, with a thick black ribbed umbilical hose patterned with glowing cyan stripes coiled out from its side/rear to tether Algee.
```

### 中文锚点块

```text
查理（严格对齐原稿 Art/Portraits/Charlie_illusitration.png）：方正笨重、表面带有铆钉与做旧磨损的板岩灰履带维生车（#6E7674），装甲面板一角带有几道细微的金属计数划痕（||||）；车顶装有一圈银色金属护栏管与斜置的复古方形 CRT 显示器，屏幕亮着荧光青蓝色像素笑脸 ":)"。车身正面左上是一个硕大的圆形黑框内凹主镜头（左旁配小辅助镜），右侧嵌有方格网与蓝色遥测小屏，主镜头下方银色横杆内挂着亮橙色 AED 急救包（印有 AED 与白心闪电图标），右下转角带有一块亮青蓝色涂装装甲板。车身右侧并排竖装两枚半透明荧光青蓝气瓶并用黑箍固定；两侧使用厚实的三角形橡胶履带；从车侧接出一条黑底带均匀发光青蓝环纹的粗壮脐带软管。
```

---

## 5. 常见漂移陷阱（出现以下任一情况立即打回）

- ❌ **形态变成人形/双足/圆球**：出现机械臂、双腿、圆球机身或可爱小动物造型。
- ❌ **CRT 屏幕消失或表情变写实**：屏幕变成玻璃反光黑屏、文字屏或写实眼睛（必须是**低像素青蓝点阵表情**）。
- ❌ **漏掉橙色 AED 包**：正面的橙色包和白心闪电不见了（这是查理最抢眼的暖色视觉重心）。
- ❌ **漏掉侧面双青蓝气瓶或三角履带**：把三角履带改成 4 个小轮胎，或漏掉两侧发光青蓝罐。
- ❌ **管道材质错误**：把黑底荧光青蓝环纹波纹管画成普通黑色细电线或纯银色金属管。
