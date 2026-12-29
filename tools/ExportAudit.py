#!/usr/bin/env python3
"""ExportAudit — 发布包体检（不依赖 Godot 编辑器）。

检查：
- exe 内嵌 PCK 的目录项（源码 / tools / tests / docs / 调试符号）；
- 包根目录（data 运行时、console wrapper、PDB、许可/隐私文件）；
- Growth.dll 是否含本机绝对路径；
- 以 release 方式启动 exe，读取 --build-info-file 的 JSON；
- 可选检查 zip 内容。

用法：
  python tools/ExportAudit.py --package build/AlgeeAndBlooms-0.12.0-win64 --zip build/AlgeeAndBlooms-0.12.0-win64.zip
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

PCK_MAGIC = b"GDPC"
EXPECTED_VERSION = "0.12.0"
REQUIRED_DOCS = [
    "README.txt",
    "PRIVACY.txt",
    "LICENSES.txt",
    "LICENSE",
    "LICENSE-CODE",
    "LICENSE-ASSETS",
    "GODOT_LICENSE.txt",
    "ZCOOLKuaiLe-OFL.txt",
]
FORBIDDEN_PREFIXES = ("tools/", "tests/", "data/ratings/", "data/telemetry/", "webapp/", "docs/")
FORBIDDEN_NAMES = {
    "export_presets.cfg",
    "export.cfg",
    "project.godot",
    "Growth.csproj",
    "Growth.sln",
}


def _u32(data: bytes, pos: int) -> int:
    return struct.unpack_from("<I", data, pos)[0]


def _u64(data: bytes, pos: int) -> int:
    return struct.unpack_from("<Q", data, pos)[0]


def _try_parse_pck(data: bytes, start: int):
    if start + 104 > len(data):
        return None
    magic = data[start:start + 4]
    if magic != PCK_MAGIC:
        return None
    version = _u32(data, start + 4)
    file_base = _u64(data, start + 24)
    dir_base = _u64(data, start + 32)
    if version > 4 or file_base <= 0 or dir_base <= 0:
        return None
    dir_pos = start + dir_base
    if dir_pos + 4 > len(data):
        return None
    file_count = _u32(data, dir_pos)
    if file_count == 0 or file_count > 200000:
        return None
    pos = dir_pos + 4
    entries = []
    try:
        for _ in range(file_count):
            plen = _u32(data, pos)
            pos += 4
            if plen == 0 or plen > 4096 or pos + plen > len(data):
                return None
            raw = data[pos:pos + plen]
            pos += plen
            path = raw.rstrip(b"\x00").decode("utf-8", "replace")
            if not path:
                return None
            offset = _u64(data, pos)
            size = _u64(data, pos + 8)
            pos += 16
            pos += 16  # md5
            flags = _u32(data, pos)
            pos += 4
            entries.append({"path": path, "size": size, "offset": offset, "flags": flags})
    except (struct.error, ValueError):
        return None
    if not entries:
        return None
    plausible = sum(1 for e in entries if "/" in e["path"] or "." in e["path"])
    if plausible < max(1, len(entries) // 2):
        return None
    return {
        "start": start,
        "version": version,
        "file_base": file_base,
        "dir_base": dir_base,
        "file_count": file_count,
        "entries": entries,
        "header_end": pos,
    }


def parse_embedded_pck(exe: Path):
    data = exe.read_bytes()
    starts = []
    search = 0
    while True:
        idx = data.find(PCK_MAGIC, search)
        if idx < 0:
            break
        starts.append(idx)
        search = idx + 1
    # 从后往前找，真正 PCK 通常在 exe 尾部。
    for start in reversed(starts):
        parsed = _try_parse_pck(data, start)
        if parsed:
            return parsed
    return None


def classify(path: str) -> str:
    if path.startswith("Scripts/"):
        return "Scripts"
    if path.startswith("Scenes/"):
        return "Scenes"
    if path.startswith("Art/") or path.startswith("UI/"):
        return "Art/UI"
    if path.startswith("Resources/"):
        return "Resources"
    if path.startswith("Audio/"):
        return "Audio"
    if path.startswith(".godot/"):
        return ".godot"
    if path.startswith("docs/"):
        return "docs"
    return "other"


def find_main_exe(package: Path) -> Path | None:
    candidates = [p for p in package.glob("*.exe") if not p.name.lower().endswith(".console.exe")]
    if not candidates:
        return None
    # 优先名字里没有 console 的、体积最大的。
    return max(candidates, key=lambda p: p.stat().st_size)


def find_data_dir(package: Path) -> Path | None:
    dirs = [p for p in package.iterdir() if p.is_dir() and p.name.startswith("data_")]
    return dirs[0] if dirs else None


def scan_dll_paths(dll: Path):
    data = dll.read_bytes()
    text = data.decode("utf-8", "ignore")
    needles = ["D:\\Programs\\Algee", "Algee&Blooms", "C:\\Users\\"]
    found = [n for n in needles if n in text]
    return found


def run_build_info(exe: Path, package: Path, timeout: int = 45):
    fd, raw_path = tempfile.mkstemp(prefix="algee-build-info-", suffix=".json")
    os.close(fd)
    out_path = Path(raw_path)
    try:
        cmd = [str(exe), "--headless", "--quit-after", "180", "--", f"--build-info-file={out_path}"]
        proc = subprocess.run(
            cmd,
            cwd=str(package),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            text=True,
            errors="replace",
        )
        if not out_path.exists() or out_path.stat().st_size == 0:
            return None, proc
        return json.loads(out_path.read_text(encoding="utf-8")), proc
    finally:
        try:
            out_path.unlink(missing_ok=True)
        except OSError:
            pass


def audit(package: Path, zip_path: Path | None = None, skip_run: bool = False):
    errors: list[str] = []
    warnings: list[str] = []
    info: dict = {"package": str(package), "zip": str(zip_path) if zip_path else None}

    if not package.is_dir():
        return {"ok": False, "errors": [f"package not found: {package}"], "warnings": [], "info": info}

    exe = find_main_exe(package)
    if exe is None:
        errors.append("未找到主 exe")
        return {"ok": False, "errors": errors, "warnings": warnings, "info": info}
    info["exe"] = {"name": exe.name, "size": exe.stat().st_size}

    data_dir = find_data_dir(package)
    info["data_dir"] = data_dir.name if data_dir else None
    if data_dir is None:
        errors.append("缺少 data_* 运行时目录")
    else:
        dll = data_dir / "Growth.dll"
        if not dll.exists():
            errors.append("data 目录缺少 Growth.dll")
        else:
            info["growth_dll_size"] = dll.stat().st_size
            found = scan_dll_paths(dll)
            if found:
                errors.append(f"Growth.dll 含本机路径: {found}")
        pdbs = list(data_dir.rglob("*.pdb"))
        if pdbs:
            errors.append(f"release data 目录包含 PDB: {[p.name for p in pdbs[:5]]}")
        if not (data_dir / "GodotSharp.dll").exists():
            warnings.append("data 目录缺少 GodotSharp.dll")

    console_wrappers = [p.name for p in package.glob("*.console.exe")]
    if console_wrappers:
        errors.append(f"release 包含 console wrapper: {console_wrappers}")

    docs_present = {name: (package / name).exists() for name in REQUIRED_DOCS}
    info["docs"] = docs_present
    for name, present in docs_present.items():
        if not present:
            errors.append(f"包根缺少 {name}")
    privacy_path = package / "PRIVACY.txt"
    if privacy_path.exists() and "[发布前填写]" in privacy_path.read_text(encoding="utf-8", errors="replace"):
        warnings.append("PRIVACY.txt 仍有 [发布前填写] 占位（发布前必须补齐）")

    pck = parse_embedded_pck(exe)
    if pck is None:
        errors.append("无法解析 exe 内嵌 PCK")
    else:
        entries = pck["entries"]
        info["pck"] = {
            "offset": pck["start"],
            "version": pck["version"],
            "file_count": len(entries),
            "total_bytes": sum(e["size"] for e in entries),
            "categories": {},
        }
        cats: dict[str, int] = {}
        for e in entries:
            cats[classify(e["path"])] = cats.get(classify(e["path"]), 0) + 1
        info["pck"]["categories"] = cats
        cs_placeholders = 0
        for e in entries:
            path = e["path"]
            if path.startswith(FORBIDDEN_PREFIXES):
                errors.append(f"PCK 含禁止目录: {path}")
            if path in FORBIDDEN_NAMES:
                errors.append(f"PCK 含工程文件: {path}")
            if path.endswith(".gd"):
                errors.append(f"PCK 含 GDScript 源码: {path}")
            if path.endswith(".cs"):
                if e["size"] > 4:
                    errors.append(f"PCK 含 C# 源码: {path} ({e['size']} B)")
                else:
                    cs_placeholders += 1
            if path.endswith(".pdb"):
                errors.append(f"PCK 含 PDB: {path}")
        required_fragments = [
            "project.binary",
            "Scripts/Autoload/BuildInfo",
            "Scripts/Autoload/Telemetry",
            "Scripts/Autoload/UserData",
            "Scenes/UI/MainMenu",
        ]
        for frag in required_fragments:
            if not any(frag in e["path"] for e in entries):
                errors.append(f"PCK 缺少必需项: {frag}")
        if cs_placeholders:
            warnings.append(f"C# 源占位 {cs_placeholders} 个（1 B，代码由 Growth.dll 提供）")
        if any(e["path"].startswith("docs/") for e in entries):
            errors.append("PCK 仍包含 docs/")

    if not skip_run:
        try:
            build_info, proc = run_build_info(exe, package)
            info["run"] = {"returncode": proc.returncode}
            if build_info is None:
                errors.append(f"exe --build-info-file 未产出 JSON (rc={proc.returncode})")
                if proc.stderr:
                    info["run"]["stderr_tail"] = proc.stderr[-1000:]
            else:
                info["build_info"] = build_info
                if build_info.get("version") != EXPECTED_VERSION:
                    errors.append(f"版本不是 {EXPECTED_VERSION}: {build_info.get('version')}")
                if build_info.get("channel") != "release":
                    errors.append(f"channel 不是 release: {build_info.get('channel')}")
                if int(build_info.get("generator_version", 0)) <= 0:
                    errors.append("generator_version 未写入")
                if int(build_info.get("telemetry_schema", 0)) != 3:
                    errors.append("telemetry_schema 不是 3")
        except subprocess.TimeoutExpired:
            errors.append("exe --build-info-file 超时")
        except Exception as exc:  # noqa: BLE001
            errors.append(f"exe 运行失败: {exc}")

    if zip_path is not None:
        if not zip_path.exists():
            errors.append(f"zip 不存在: {zip_path}")
        else:
            with zipfile.ZipFile(zip_path) as zf:
                names = zf.namelist()
                info["zip"] = {"name": zip_path.name, "entries": len(names)}
                for name in names:
                    norm = name.replace("\\", "/")
                    if (norm.startswith(FORBIDDEN_PREFIXES)
                            or "/tools/" in norm or "/tests/" in norm
                            or "/docs/" in norm or "/data/ratings/" in norm
                            or "/data/telemetry/" in norm
                            or "/webapp/" in norm):
                        errors.append(f"zip 含禁止内容: {name}")
                    if norm.endswith(".pdb") or norm.endswith(".console.exe"):
                        errors.append(f"zip 含调试/控制台文件: {name}")
                if not any(n.endswith("/AlgeeAndBlooms.exe") or n == "AlgeeAndBlooms.exe" for n in names):
                    errors.append("zip 缺少 AlgeeAndBlooms.exe")

    return {"ok": not errors, "errors": errors, "warnings": warnings, "info": info}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--package", required=True, type=Path)
    ap.add_argument("--zip", type=Path)
    ap.add_argument("--json", type=Path)
    ap.add_argument("--skip-run", action="store_true")
    ap.add_argument("--probe", action="store_true", help="只打印 PCK 目录项")
    args = ap.parse_args()

    if args.probe:
        exe = find_main_exe(args.package)
        if exe is None:
            print("no exe", file=sys.stderr)
            return 2
        pck = parse_embedded_pck(exe)
        if pck is None:
            print("no pck", file=sys.stderr)
            return 2
        print(json.dumps({"offset": pck["start"], "version": pck["version"], "count": len(pck["entries"])}, ensure_ascii=False))
        for e in pck["entries"][:20]:
            print(f'{e["size"]:>10}  {e["path"]}')
        return 0

    result = audit(args.package, args.zip, args.skip_run)
    text = json.dumps(result, ensure_ascii=False, indent=2)
    print(text)
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(text + "\n", encoding="utf-8")
    if not result["ok"]:
        print("\nAUDIT FAILED", file=sys.stderr)
        return 1
    print("\nAUDIT OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
