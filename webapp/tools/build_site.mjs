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
const prebuiltFrameworkDir = path.join(root, 'prebuilt', '_framework');

const noWasm = process.argv.includes('--no-wasm');
const syncPrebuilt = process.argv.includes('--sync-prebuilt');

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

function copyFramework(srcDir, dstDir) {
  fs.rmSync(dstDir, { recursive: true, force: true });
  fs.mkdirSync(dstDir, { recursive: true });
  let count = 0;
  for (const entry of fs.readdirSync(srcDir)) {
    // Cloudflare Pages 自动处理 Brotli/Gzip；跳过冗余预压缩文件避免触及 Pages 单文件数上限
    if (entry.endsWith('.br') || entry.endsWith('.gz')) continue;
    copyRecursive(path.join(srcDir, entry), path.join(dstDir, entry));
    count += 1;
  }
  return count;
}

if (syncPrebuilt) {
  if (!fs.existsSync(wasmFrameworkDir)) {
    throw new Error(
      `未找到 WASM 发布目录: ${wasmFrameworkDir}\n请先运行 dotnet publish wasm/GrowthWasm.csproj -c Release`,
    );
  }
  const count = copyFramework(wasmFrameworkDir, prebuiltFrameworkDir);
  console.log(`已更新预编译目录 prebuilt/_framework/ (${count} 个文件)`);
  process.exit(0);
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
  let sourceDir = null;
  let sourceLabel = '';
  if (fs.existsSync(wasmFrameworkDir)) {
    sourceDir = wasmFrameworkDir;
    sourceLabel = 'wasm/bin/Release';
  } else if (fs.existsSync(prebuiltFrameworkDir)) {
    sourceDir = prebuiltFrameworkDir;
    sourceLabel = 'prebuilt/_framework';
  } else {
    throw new Error(
      `未找到 WASM 产物（${wasmFrameworkDir} 与 ${prebuiltFrameworkDir} 均不存在）\n请先运行 npm run build:wasm`,
    );
  }
  const count = copyFramework(sourceDir, path.join(distDir, '_framework'));
  console.log(`已同步 _framework/ (${count} 个文件，来源: ${sourceLabel})`);
}

console.log(`构建完成: ${distDir}`);
