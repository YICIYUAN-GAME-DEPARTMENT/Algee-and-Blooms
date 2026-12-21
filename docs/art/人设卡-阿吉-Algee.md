# 人设卡 · 阿吉（Algee）

> **权威参考图（生成必传）**：`Art/Portraits/Algee_illusitration.png`、`Art/UI/MainMenu_Bg.png`
> **对白语境参考**：`Resources/Dialogue/Story_Level01_Start.json`、`Story_Level02_Start.json`、`Story_Level04_Start.json`

---

## 1. 角色定位与性格气质

- **身份**：零动物植物废墟世界中**最后的动物/人类生命体**，身穿全封闭做旧防花粉维生宇航服的小型探测员，与最后的 AI 查理搭档寻找旧文明留下的「人类存在证明」与带回生命的关键道具。
- **核心设定**：对花海花粉剧毒过敏，必须依赖查理开启维生装置并通过后腰脐带管供氧；查理静止时由她沿网格向外探索并受管道长度约束。
- **性格与神态**：活泼、直率、略带小抱怨与吐槽感（如“花……明明花粉对我来说是剧毒，你还叫我来采花……” / “连花瓣都不能放过啊……” / “等等！啊啊啊！这些花怎么在变多啊！”）；日常眼神灵动好奇，遇险时慌张出汗、表情夸张可爱。

---

## 2. 视觉硬锚点（Must-Have Anchors）

> 生成任何角度、表情、Q 版或插画时，**以下 8 组特征缺一不可**（第 8 组在极小像素/俯视小人中做简化处理）：

| 部位 | 权威视觉描述（以 `Algee_illusitration.png` 为准） |
| --- | --- |
| **1. 头盔与头部** | **全透明大圆形玻璃气泡头盔**（高光反射感），顶部有微小气阀卡扣；头盔下方通过**带金属铆钉的朱红橙色领口密封环**（`#D95536`）与宇航服相连 |
| **2. 兽耳与五官** | 头顶一对**圆润毛茸茸的小鼠耳**（外侧奶米白、内侧柔粉色耳蜗）；蓬松微卷的**浅奶金色短发**（发尾微翘至下颌）；一对**极短小的深棕色椭圆形豆豆眉**；明亮清澈的**天蓝/青蓝色大眼睛**；脸颊微带淡红晕 |
| **3. 宇航服版型** | **宽松蓬松的暖米白色连体防化/宇航服**（`#F5E6D0`），灯笼袖与宽松灯笼裤脚，布料有柔软褶皱感；**胸前正中一条竖直贯通的黑色交叉系带拉链缝**（领下至胯部） |
| **4. 五枚银色气瓶** | 全身共 **5 个带锥形喷嘴的银灰色金属圆筒气瓶**：**正胸口领环下方 1 个**（最大、居于系带顶端）、**双侧大臂外侧各 1 个**（底部垂着两根细黑线绳）、**双侧大腿外侧各 1 个** |
| **5. 朱红密封环** | 除领口外，**双手腕处各 1 个、双脚踝裤脚处各 1 个**带金属铆钉的**朱红橙色密封环**（全套共 5 处朱红环：1 领 + 2 腕 + 2 踝） |
| **6. 手套与靴子** | **深棕色皮质手套**；**厚实复古棕色绑带工作靴**，带有黑色交叉鞋带、**深炭黑色防撞橡胶鞋头**与厚锯齿鞋底 |
| **7. 后腰供氧接口** | 后腰正中有一个**圆形金属供氧插孔**，连接一条**黑底带均匀发光青蓝环纹的粗壮脐带软管**（`#28302E` + `#45D8E8`），另一端连向查理 |
| **8. 做旧补丁与随身采花装备** | **上轻下重、左右不对称**的实地探险磨损：① **单侧膝盖与对侧手肘**（定稿为右膝 / 左肘）各缝有一块做旧深卡其/军绿帆布补丁，边缘带粗犷朱红/炭黑 `X` 字手工针脚；气瓶/裤管接缝处贴有小段**做旧银灰工业修补胶带**，裤脚靠近踝环处带轻微水泥灰尘；② 腰间斜挎一条**深棕帆布工具腰带与小侧袋**，袋上挂着一枚封有发光青蓝花瓣的**软木塞小玻璃标本瓶**，袋口露出一角**折皱的方格研究报告纸** |

---

## 3. 表情与游戏内序列帧规范

### 3.1 AVG 对话表情（`Art/Portraits/`，Wave 3 已定稿入库 5 态）

- `normal`：灵动微笑、眼神清澈好奇（`Algee_illusitration.png` 基准）。
- `worried` / `panic`：豆豆眉倒八字皱起、眼眶略睁大、额角汗滴、微张嘴吐槽或惊呼（`Algee_worried.png` / `Algee_panic.png`）。
- `happy` / `wonder`：双眸闪亮、开心微笑或捧花雀跃神态（`Algee_happy.png` / `Algee_wonder.png`）。

### 3.2 俯视格子小人（`Art/Sprites/Algee-all.png` 规范）

- 维持 `hframes = 3 × vframes = 4`（4 行方向：右 E / 左 W / 下 S / 上 N × 3 列动画帧：`0/1` 迈步、`2` 站定；现行尺寸 `360×704`）。
- **俯视防丢失要点**：即便缩成 Q 版小人，**透明气泡头盔轮廓、奶白圆鼠耳、领口朱红环、奶白蓬松连体服、棕色鞋**必须一眼可辨。
- **禁画假尾巴铁律**：**全部 12 帧均严禁绘制外露飘动的供氧软管/假尾巴**，仅背面（Row 3）后腰画小圆形金属供氧接口；所有脐带管道统一由 `PlayerCells` 图层绘制，避免与精灵图重叠穿帮。
- **俯视小人简化规则（`96×96`）**：立绘/三视图完整绘制针脚、胶带、标本瓶与研究报告；在局内 `96×96` 俯视棋盘小人上，**只简化保留粗炭墨大色块、斜挎腰带（带一抹微小青蓝标本瓶光点）与单侧膝盖/手肘补丁色块**，绝不把细碎纹理画糊。

---

## 4. 直接可复制的 Prompt 锚点块

### 英文锚点块（推荐给图像生成模型）

```text
Algee (must stay 100% faithful to reference Art/Portraits/Algee_illusitration.png): a cute chibi-proportioned explorer girl with round fluffy cream-and-blush mouse ears, fluffy pale cream-blonde short bob hair, short dark-brown oval dot eyebrows, bright cyan-blue eyes, wearing a clear round glass bubble helmet locked onto a riveted vermilion-orange neck ring (#D95536). She wears an oversized puffy cream-beige one-piece padded spacesuit (#F5E6D0) featuring a central vertical black criss-cross laced front seam, 5 silver cylindrical pressure canisters (1 centered right below the collar, 2 on outer upper arms with dangling thin black cords, 2 on outer thighs), riveted vermilion-orange seal rings at collar, both wrists, and both ankles, brown leather gloves, and sturdy brown laced boots with dark charcoal rubber toe-caps. Worn field-explorer upgrades: asymmetric weathered olive-khaki cloth patches stitched with coarse vermilion/charcoal X-stitches on one knee and the opposite elbow, a small strip of weathered silver duct tape near a thigh canister/seam, light dust at the trouser cuffs, and a slightly tilted dark-brown canvas waist belt with a small side pouch holding a tiny corked glass vial with a glowing cyan petal and a folded corner of a gridded research report peeking out. From a circular port on her lower back trails a thick black ribbed umbilical hose with glowing cyan striped bands.
```

### 中文锚点块

```text
阿吉（严格对齐原稿 Art/Portraits/Algee_illusitration.png）：娇小可爱的废墟探测员少女，头戴透明大圆形玻璃气泡头盔，领口为带铆钉的朱红橙色密封环（#D95536）；头盔内是一对圆润毛茸茸的奶白外耳/浅粉内耳鼠耳、蓬松浅奶金色短发、短小深棕豆豆眉与清澈青蓝色大眼。身穿宽松蓬松的暖米白色连体宇航服（#F5E6D0），胸前正中有一条竖直黑色交叉系带缝；全身共有5枚银色金属圆筒气瓶（领口下方正中1枚、双大臂外侧各1枚并垂有细黑绳、双大腿外侧各1枚）；双腕与双脚踝同样配有带铆钉的朱红橙色密封环；戴深棕色手套，穿黑色鞋带、深炭黑橡胶鞋头的棕色厚底工装靴。做旧与随身装备：单侧膝盖与对侧手肘贴有带朱红/炭黑粗 X 字针脚的做旧卡其布补丁，裤管接缝处带一小段银灰修补胶带与轻微裤脚微尘；腰间斜挎一条深棕帆布腰带与小侧袋，挂着装有发光青蓝花瓣的小玻璃标本瓶，袋口露出一角折皱的方格研究报告纸。后腰圆形接口连出一条黑底带发光青蓝环纹的粗脐带软管。
```

---

## 5. 常见漂移陷阱（出现以下任一情况立即打回）

- ❌ **耳朵变种**：画成尖猫耳、长兔耳，或干脆漏掉耳朵变成普通人类。
- ❌ **头盔消失 / 开口**：漏掉透明玻璃气泡头盔，或把全封闭球形头盔画成半遮面护目镜/头巾。
- ❌ **宇航服变紧身/现代科幻风**：把宽松复古棉服感画成紧身机甲或光滑白塑料太空服。
- ❌ **丢掉 5 枚银色气瓶或系带**：胸口正中、手臂、大腿的气瓶缺失，或黑交叉系带消失。
- ❌ **漏掉朱红密封环**：领/腕/踝的朱红橙环变成普通白布或消失（这 5 处红环是 Q 版俯视识别的关键色点）。
- ❌ **漏掉供氧管或改色**：画成普通独立小人没有后腰接口，或把黑青发光条纹管画成纯白/纯黑电线。
- ❌ **做旧过载/对称泛滥**：全身对称贴满补丁变成丐帮风，或腰间挂满杂物遮住 5 枚银色气瓶与胸前黑系带（必须保持**单侧错位补丁 + 精简腰带标本瓶与报告纸角**）。
