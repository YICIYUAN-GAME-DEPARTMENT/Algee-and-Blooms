/**
 * 将 `npx wrangler d1 execute ... --remote --command "SELECT payload_json FROM telemetry_events ORDER BY id ASC" --json`
 * 的输出转换为与桌面端 Telemetry 同构的 Schema v3 JSONL 文件，供本地算法校准分析使用。
 *
 * 用法:
 *   node tools/export_d1_jsonl.mjs d1_export.json out.jsonl
 */
import fs from 'node:fs';

const [, , inputPath, outputPath] = process.argv;
if (!inputPath) {
  console.error('用法: node tools/export_d1_jsonl.mjs <wrangler-output.json> [out.jsonl]');
  process.exit(1);
}

const raw = JSON.parse(fs.readFileSync(inputPath, 'utf8'));
const batches = Array.isArray(raw) ? raw : [raw];
const lines = [];

for (const batch of batches) {
  const results = Array.isArray(batch?.results) ? batch.results : [];
  for (const row of results) {
    if (!row?.payload_json) continue;
    const evt = typeof row.payload_json === 'string'
      ? JSON.parse(row.payload_json)
      : row.payload_json;
    lines.push(JSON.stringify(evt));
  }
}

const content = lines.join('\n') + (lines.length ? '\n' : '');
if (outputPath) {
  fs.writeFileSync(outputPath, content, 'utf8');
  console.log(`已导出 ${lines.length} 条 Schema v3 事件 -> ${outputPath}`);
} else {
  process.stdout.write(content);
}
