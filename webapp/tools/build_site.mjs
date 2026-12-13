import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '..');
const distDir = path.join(root, 'dist');
const wasmFrameworkDir = path.join(
  root,
  'wasm',
  'bin',
  'Release',
  'net10.0',
  'publish',
  'wwwroot',
  '_framework',
);

const noWasm = process.argv.includes('--no-wasm');

function copyRecursive(src, dst) {
  const stat = fs.statSync(src);
  if (stat.isDirectory()) {
    fs.mkdirSync(dst, { recursive: true });
    for (const entry of fs.readdirSync(src)) {
      copyRecursive(path.join(src, entry), path.join(dst, entry));
    }
    return;
  }
  fs.mkdirSync(path.dirname(dst), { recursive: true });
  fs.copyFileSync(src, dst);
}

fs.rmSync(distDir, { recursive: true, force: true });
fs.mkdirSync(distDir, { recursive: true });

for (const item of ['index.html', 'styles.css', '_headers', 'src', 'data', 'assets']) {
  const srcPath = path.join(root, item);
  if (!fs.existsSync(srcPath)) {
    throw new Error(`缺少必需静态资源: ${srcPath}`);
  }
  copyRecursive(srcPath, path.join(distDir, item));
}

if (!noWasm) {
  if (!fs.existsSync(wasmFrameworkDir)) {
    throw new Error(
      `未找到 WASM 发布目录: ${wasmFrameworkDir}\n请先运行 npm run build:wasm 或 dotnet publish wasm/GrowthWasm.csproj -c Release`,
    );
  }
  const dstFramework = path.join(distDir, '_framework');
  fs.mkdirSync(dstFramework, { recursive: true });
  let count = 0;
  for (const entry of fs.readdirSync(wasmFrameworkDir)) {
    // Cloudflare Pages 自动处理 Brotli/Gzip；跳过冗余预压缩文件避免触及 Pages 单文件数上限
    if (entry.endsWith('.br') || entry.endsWith('.gz')) continue;
    copyRecursive(path.join(wasmFrameworkDir, entry), path.join(dstFramework, entry));
    count += 1;
  }
  console.log(`已同步 _framework/ (${count} 个文件)`);
}

console.log(`构建完成: ${distDir}`);
