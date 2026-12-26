<#
构建 Windows x64 Release 便携包，并跑 ExportAudit。
用法：powershell -ExecutionPolicy Bypass -File tools/build_release.ps1 [-Godot <godot.exe>] [-Version 0.12.0]
#>
[CmdletBinding()]
param(
    [string]$Godot = $env:GODOT_BIN,
    [string]$Version = '0.12.0',
    [ValidateSet('forward_plus', 'mobile')]
    [string]$Renderer = 'forward_plus',
    [switch]$SkipAudit
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
if ([string]::IsNullOrWhiteSpace($Godot)) { $Godot = 'godot' }
$python = ''
$pyCandidates = Get-Command python -All -ErrorAction SilentlyContinue | Where-Object { $_.Source -notmatch 'WindowsApps' }
if ($pyCandidates) {
    $python = $pyCandidates[0].Source
} elseif (Get-Command py -ErrorAction SilentlyContinue) {
    $python = (Get-Command py).Source
}

Write-Host '[1/7] build info'
& (Join-Path $PSScriptRoot 'gen_build_info.ps1')
if ($LASTEXITCODE -ne 0) { throw 'gen_build_info failed' }

Write-Host '[2/7] import resources'
& $Godot --headless --path $root --import
if ($LASTEXITCODE -ne 0) { throw 'godot --import failed' }

Write-Host '[3/7] dotnet build Release'
& dotnet build (Join-Path $root 'Growth.csproj') -c Release --nologo
if ($LASTEXITCODE -ne 0) { throw 'dotnet build failed' }

Write-Host '[4/7] export release'
$releaseDir = Join-Path $root 'build/release'
if (Test-Path $releaseDir) { Remove-Item -LiteralPath $releaseDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $releaseDir | Out-Null
& $Godot --headless --path $root --export-release 'Windows Desktop (Release)' (Join-Path $releaseDir 'AlgeeAndBlooms.exe')
if ($LASTEXITCODE -ne 0) { throw 'godot export failed' }

Write-Host '[5/7] assemble portable package'
$pkgSuffix = if ($Renderer -eq 'mobile') { '-win64-mobile' } else { '-win64' }
$pkg = Join-Path $root "build/AlgeeAndBlooms-$Version$pkgSuffix"
if (Test-Path $pkg) { Remove-Item -LiteralPath $pkg -Recurse -Force }
Copy-Item -LiteralPath $releaseDir -Destination $pkg -Recurse
if ($Renderer -eq 'mobile') {
    $overrideContent = "[rendering]`nrenderer/rendering_method=`"mobile`"`n"
    [System.IO.File]::WriteAllText((Join-Path $pkg 'override.cfg'), $overrideContent, (New-Object System.Text.UTF8Encoding($false)))
}
$files = @(
    @('README.txt', 'packaging/README.txt'),
    @('PRIVACY.txt', 'packaging/PRIVACY.txt'),
    @('LICENSES.txt', 'packaging/LICENSES.txt'),
    @('GODOT_LICENSE.txt', 'packaging/GODOT_LICENSE.txt'),
    @('LICENSE', 'LICENSE'),
    @('LICENSE-CODE', 'LICENSE-CODE'),
    @('LICENSE-ASSETS', 'LICENSE-ASSETS'),
    @('ZCOOLKuaiLe-OFL.txt', 'UI/Fonts/ZCOOLKuaiLe-OFL.txt')
)
foreach ($pair in $files) {
    Copy-Item -LiteralPath (Join-Path $root $pair[1]) -Destination (Join-Path $pkg $pair[0]) -Force
}
$shaLines = Get-ChildItem -LiteralPath $pkg -Recurse -File | Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | ForEach-Object {
    $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $rel = $_.FullName.Substring($pkg.Length + 1).Replace('\', '/')
    "$hash  $rel"
}
$shaFile = Join-Path $pkg 'SHA256SUMS.txt'
[System.IO.File]::WriteAllLines($shaFile, $shaLines, (New-Object System.Text.UTF8Encoding($false)))

Write-Host '[6/7] zip + outer checksum'
$zip = Join-Path $root "build/AlgeeAndBlooms-$Version$pkgSuffix.zip"
if (Test-Path $zip) { Remove-Item -LiteralPath $zip -Force }
Compress-Archive -LiteralPath $pkg -DestinationPath $zip
$zipHash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
$outerLine = "$zipHash  $([System.IO.Path]::GetFileName($zip))" + [Environment]::NewLine
[System.IO.File]::WriteAllText("$zip.sha256", $outerLine, (New-Object System.Text.UTF8Encoding($false)))

if (-not $SkipAudit) {
    Write-Host '[7/7] export audit'
    if ([string]::IsNullOrWhiteSpace($python)) { throw 'python not found; install Python 3 or pass -SkipAudit' }
    & $python (Join-Path $PSScriptRoot 'ExportAudit.py') --package $pkg --zip $zip --json (Join-Path $root 'build/export_audit.json')
    if ($LASTEXITCODE -ne 0) { throw 'ExportAudit failed' }
} else {
    Write-Host '[7/7] export audit skipped'
}
Write-Host "OK package=$pkg zip=$zip"
