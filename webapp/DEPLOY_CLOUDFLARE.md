# 《阿吉与花海》Web 版部署指南（Cloudflare Pages + D1 零服务器方案）

本方案把游戏前端、`.NET WASM` 随机关卡生成/评分，以及玩家游玩/主观评分遥测全部托管在 **Cloudflare 免费层**，无需自租服务器。

---

## 1. 本地全量构建

因为 Cloudflare Pages 默认构建镜像未预装 `.NET 10 SDK` 与 `wasm-tools`，建议在本地或 GitHub Actions 构建产物后直接发布 `webapp/dist/`：

```powershell
# 1) 在仓库根目录构建 .NET WASM 包（首次需安装 workload: dotnet workload install wasm-tools）
npm --prefix webapp run build:wasm

# 2) 组装静态部署目录 webapp/dist/
npm --prefix webapp run build

# 3)（可选）运行校验与测试
npm --prefix webapp run check
npm --prefix webapp run test
npm --prefix webapp run test:telemetry
```

构建完成后，`webapp/dist/` 即为完整静态站点（包含 `_framework/`、`_headers`、资源与前端代码），同时 `webapp/functions/api/telemetry.js` 会由 Cloudflare Pages 自动识别为 `/api/telemetry` Serverless 接口。

---

## 2. 创建 Cloudflare D1 数据库（免费层）

在 `webapp/` 目录执行：

```powershell
# 登录 Cloudflare（首次）
npx wrangler login

# 创建免费 D1 数据库
npx wrangler d1 create algee-blooms-telemetry
```

命令会输出一个 `database_id`，把它填入 [wrangler.toml](wrangler.toml) 的 `database_id` 字段，然后初始化表结构：

```powershell
npx wrangler d1 execute algee-blooms-telemetry --remote --file=db/schema.sql
```

---

## 3. 部署到 Cloudflare Pages

### 方式 A：Dashboard 关联 GitHub 自动部署（推荐）
在 Cloudflare Dashboard → **Workers & Pages → Create → Pages → Connect to Git** 中按如下配置填写（已内置 `webapp/prebuilt/_framework/`，构建机无需安装 .NET SDK，约 5 秒完成）：

| 配置项 | 值 |
| :--- | :--- |
| **Production branch** | `feat/web-deploy` |
| **Framework preset** | `None` |
| **Build command** | `node tools/build_site.mjs` |
| **Build output directory** | `dist` |
| **Root directory (advanced)** | `webapp` |

> 改过 `Scripts/Algorithms/` 后，本地在 `webapp/` 跑一次 `npm.cmd run build:wasm` 并推送 `feat/web-deploy` 即可自动触发更新。

### 方式 B：命令行 Direct Upload（手动推送）

```powershell
cd webapp
npx.cmd wrangler pages project create algee-blooms-web --production-branch=main
npx.cmd wrangler pages deploy dist --project-name=algee-blooms-web
```

> 在 Cloudflare Dashboard → **Workers & Pages → algee-blooms-web → Settings → Bindings** 中确认已绑定 D1：`TELEMETRY_DB` → `algee-blooms-telemetry`（若通过 `wrangler.toml` 已自动识别则无需重复添加）。

### 面向国内玩家的域名建议
- `*.pages.dev` 在国内部分网络常无法直连，**强烈建议绑一个自己的域名**（首年约 ¥10 的 `.xyz` / `.top` / `.site` 即可）。
- 在 Pages 项目 **Custom domains** 添加自定义域名（DNS 托管在 Cloudflare 免费解析），即自动启用 HTTPS 与同域 `/api/telemetry`，无需额外配置 CORS。

---

## 4. 回收玩家数据与 `ratings`（导出 Schema v3 JSONL）

随时把线上收集到的随机关游玩数据与主观评分导出为与桌面 QA 同构的 `.jsonl`：

```powershell
cd webapp
npx wrangler d1 execute algee-blooms-telemetry --remote --command "SELECT payload_json FROM telemetry_events ORDER BY id ASC" --json > d1_export.json
node tools/export_d1_jsonl.mjs d1_export.json ratings_web.jsonl
```

也可以直接查看预设汇总视图：

```powershell
npx wrangler d1 execute algee-blooms-telemetry --remote --command "SELECT * FROM v_ratings_summary ORDER BY rating_count DESC LIMIT 30"
```
