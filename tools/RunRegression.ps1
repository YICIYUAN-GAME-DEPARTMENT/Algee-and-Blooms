<#
统一 headless 回归入口（Windows / PowerShell）。
用法：
  powershell -ExecutionPolicy Bypass -File tools/RunRegression.ps1 -Suite fast
  powershell -ExecutionPolicy Bypass -File tools/RunRegression.ps1 -Suite full
  powershell -ExecutionPolicy Bypass -File tools/RunRegression.ps1 -Suite fast -UpdateSnapshots
可选参数：
  -Godot <godot_console.exe>   覆盖环境变量 GODOT_BIN；未提供时尝试本机固定路径，再退回 PATH 的 godot
  -TimeoutSec <秒>             单个进程超时（默认 900）；超时会终止并判失败
  -SkipPrepare                 跳过 dotnet build 与 --import（仅确定编译/类缓存已就绪时使用）

套件：
  fast = LevelSpecContractTests + RuleKernelParityTests + StepEventContractTests + PresentationSnapshotTests + LevelFlowTests
  full = CoreTests + EvolutionTests + 上述 fast 全部
退出码 0 = 全部通过；1 = 构建/导入/测试失败、超时或日志中有未豁免的脚本错误。
测试日志保存在系统临时目录的独立 run 目录中并打印路径（不自动删除，便于排查）。
#>
[CmdletBinding()]
param(
    [ValidateSet('fast', 'full')]
    [string]$Suite = 'full',
    [string]$Godot = $env:GODOT_BIN,
    [int]$TimeoutSec = 900,
    [switch]$UpdateSnapshots,
    [switch]$SkipPrepare
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root

if ([string]::IsNullOrWhiteSpace($Godot)) {
    $fixed = 'C:\Godot Engine\Godot_v4.7.1-stable_mono_win64\Godot_v4.7.1-stable_mono_win64_console.exe'
    if (Test-Path -LiteralPath $fixed) { $Godot = $fixed } else { $Godot = 'godot' }
}
if (-not (Test-Path -LiteralPath $Godot) -and -not (Get-Command $Godot -ErrorAction SilentlyContinue)) {
    throw "找不到 Godot：$Godot（可用 -Godot 或 GODOT_BIN 指定）"
}
$dotnet = (Get-Command dotnet -ErrorAction SilentlyContinue | Select-Object -First 1)
if (-not $dotnet) { throw '找不到 dotnet；请安装 .NET 8 SDK' }

$logDir = Join-Path ([System.IO.Path]::GetTempPath()) ("algee_regression_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

# 测试清单：id = 测试类名，scene = 引擎内场景，marker = 正常完成必须出现的汇总，suites = 所属套件。
$allTests = @(
    [pscustomobject]@{ Id = 'LevelSpecContractTests'; Scene = 'res://tests/core/LevelSpecContractTests.tscn'; Marker = '=== LevelSpecContractTests: \d+ checks passed, 0 failed ==='; Suites = @('fast', 'full') },
    [pscustomobject]@{ Id = 'RuleKernelParityTests'; Scene = 'res://tests/core/RuleKernelParityTests.tscn'; Marker = '=== RuleKernelParityTests: \d+ checks passed, 0 failed ==='; Suites = @('fast', 'full') },
    [pscustomobject]@{ Id = 'StepEventContractTests'; Scene = 'res://tests/core/StepEventContractTests.tscn'; Marker = '=== StepEventContractTests: \d+ checks passed, 0 failed ==='; Suites = @('fast', 'full') },
    [pscustomobject]@{ Id = 'NewMechanicsTests'; Scene = 'res://tests/core/NewMechanicsTests.tscn'; Marker = '=== NewMechanicsTests: \d+ checks passed, 0 failed ==='; Suites = @('fast', 'full') },
    [pscustomobject]@{ Id = 'PresentationSnapshotTests'; Scene = 'res://tests/core/PresentationSnapshotTests.tscn'; Marker = '=== PresentationSnapshotTests: \d+ checks passed, 0 failed ==='; Suites = @('fast', 'full') },
    [pscustomobject]@{ Id = 'LevelFlowTests'; Scene = 'res://tests/core/LevelFlowTests.tscn'; Marker = '=== LevelFlowTests: \d+ checks passed, 0 failed ==='; Suites = @('fast', 'full') },
    [pscustomobject]@{ Id = 'ChapterFrameworkTests'; Scene = 'res://tests/core/ChapterFrameworkTests.tscn'; Marker = '=== ChapterFrameworkTests: \d+ checks passed, 0 failed ==='; Suites = @('fast', 'full') },
    [pscustomobject]@{ Id = 'CoreTests'; Scene = 'res://tests/core/CoreTests.tscn'; Marker = '=== CoreTests: \d+ passed, 0 failed ==='; Suites = @('full') },
    [pscustomobject]@{ Id = 'EvolutionTests'; Scene = 'res://tests/core/EvolutionTests.tscn'; Marker = '=== EvolutionTests: \d+ passed, 0 failed ==='; Suites = @('full') }
)

# 已知引擎退出期噪声（不属于被脚本触发的逻辑错误）。只在完整日志中逐行豁免。
$allowedErrorPatterns = @(
    '^ERROR: Lambda capture at index 0 was freed\. Passed "null" instead\.$'
)

function Invoke-TimedProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [Parameter(Mandatory = $true)][string]$Name,
        [int]$Seconds = $TimeoutSec
    )
    $outLog = Join-Path $logDir ("$Name.log")
    $errLog = Join-Path $logDir ("$Name.err.log")
    $proc = Start-Process -FilePath $FilePath -ArgumentList $Arguments -PassThru -NoNewWindow -RedirectStandardOutput $outLog -RedirectStandardError $errLog
    # PowerShell 5.1 / .NET Framework：必须提前访问一次 Handle，退出后 ExitCode 才不会变成 $null
    $null = $proc.Handle
    $timedOut = -not $proc.WaitForExit($Seconds * 1000)
    if ($timedOut) {
        try { $proc.Kill($true) } catch { }
        try { $proc.WaitForExit(5000) | Out-Null } catch { }
    } else {
        # 带超时 WaitForExit 返回后需再调无参 WaitForExit 确保退出码与重定向流刷新
        $proc.WaitForExit()
    }
    $proc.Refresh()
    $code = if ($timedOut) { $null } else { $proc.ExitCode }
    if (-not $timedOut -and $null -eq $code) { $code = -1 }
    $stdout = if (Test-Path -LiteralPath $outLog) { Get-Content -LiteralPath $outLog -Raw -Encoding UTF8 } else { '' }
    $stderr = if (Test-Path -LiteralPath $errLog) { Get-Content -LiteralPath $errLog -Raw -Encoding UTF8 } else { '' }
    $text = (([string]$stdout) + [Environment]::NewLine + ([string]$stderr)).TrimEnd()
    Set-Content -LiteralPath $outLog -Value $text -Encoding UTF8
    if (Test-Path -LiteralPath $errLog) { Remove-Item -LiteralPath $errLog -Force }
    return [pscustomobject]@{ Text = $text; ExitCode = $code; TimedOut = $timedOut; Log = $outLog }
}

function Get-FatalLines {
    param([string]$Text)
    $result = @()
    foreach ($m in [regex]::Matches($Text, '(?m)^(?:SCRIPT ERROR|USER ERROR|ERROR).*$')) {
        $line = $m.Value.TrimEnd()
        $allowed = $false
        foreach ($pattern in $allowedErrorPatterns) {
            if ($line -match $pattern) { $allowed = $true; break }
        }
        if (-not $allowed) { $result += $line }
    }
    return $result
}

function Get-BuildFatalLines {
    param([string]$Text)
    $result = @(Get-FatalLines -Text $Text)
    foreach ($m in [regex]::Matches($Text, '(?m)^.*(?::\s*(?:error|fatal error)\s+[A-Z]+\d+:|^Build FAILED\.|^生成失败。).*$')) {
        $result += $m.Value.TrimEnd()
    }
    return $result
}

function Show-Tail {
    param([string]$Path, [int]$Lines = 25)
    if (Test-Path -LiteralPath $Path) {
        Get-Content -LiteralPath $Path -Tail $Lines | ForEach-Object { Write-Host "    $_" }
    }
}

$failed = 0
$passed = 0
$knownNoise = 0
$runStarted = Get-Date

if (-not $SkipPrepare) {
    Write-Host '[prepare] dotnet build Growth.csproj'
    $build = Invoke-TimedProcess -FilePath $dotnet.Source -Arguments @('build', (Join-Path $root 'Growth.csproj'), '--nologo', '-v:minimal') -Name 'build'
    $buildFatal = @(Get-BuildFatalLines -Text $build.Text)
    if ($build.TimedOut -or $build.ExitCode -ne 0 -or $buildFatal.Count -gt 0) {
        Write-Host "[FAIL] dotnet build exit=$($build.ExitCode) timedOut=$($build.TimedOut) fatal=$($buildFatal.Count) log=$($build.Log)"
        Show-Tail -Path $build.Log -Lines 40
        exit 1
    }
    Write-Host '[prepare] godot --headless --import'
    $import = Invoke-TimedProcess -FilePath $Godot -Arguments @('--headless', '--path', $root, '--import') -Name 'import'
    $importFatal = Get-FatalLines -Text $import.Text
    if ($import.TimedOut -or $import.ExitCode -ne 0 -or $importFatal.Count -gt 0) {
        Write-Host "[FAIL] godot --import exit=$($import.ExitCode) timedOut=$($import.TimedOut) log=$($import.Log)"
        Show-Tail -Path $import.Log -Lines 40
        exit 1
    }
    Write-Host '[prepare] 构建与导入完成'
}

# 测试进程使用临时 APPDATA：user:// 里的存档 / 设置 / 遥测不会读写真机环境，
# LevelFlowTests 通关调用 SaveManager.record_result 也只落到本次日志目录。
$env:APPDATA = Join-Path $logDir 'appdata'
New-Item -ItemType Directory -Path $env:APPDATA -Force | Out-Null

foreach ($test in $allTests) {
    if ($test.Suites -notcontains $Suite) { continue }
    $sceneFile = Join-Path $root ($test.Scene -replace '^res://', '')
    if (-not (Test-Path -LiteralPath $sceneFile)) {
        Write-Host "[FAIL] $($test.Id): 缺少测试场景 $($test.Scene)"
        $failed++
        continue
    }
    Write-Host "[test] $($test.Id)"
    $argsList = @('--headless', '--path', $root, $test.Scene)
    if ($test.Id -in @('PresentationSnapshotTests', 'LevelFlowTests')) {
        # 表现快照 / 整流程测试锁定 60fps 步进；C# 算法测试沿用各自验证过的无固定帧率命令。
        $argsList = @('--headless', '--fixed-fps', '60', '--path', $root, $test.Scene)
    }
    if ($UpdateSnapshots -and $test.Id -eq 'PresentationSnapshotTests') {
        $argsList += @('--', '--update-snapshots')
    }
    $res = Invoke-TimedProcess -FilePath $Godot -Arguments $argsList -Name $test.Id
    $fatal = Get-FatalLines -Text $res.Text
    $hasMarker = ($res.Text -match $test.Marker)
    $summary = ''
    # 逐行 TrimEnd，避免 Godot 在某些运行里输出 CRLF 时行尾正则匹配不到汇总。
    foreach ($line in ($res.Text -split '\r?\n')) {
        $trimmed = $line.TrimEnd()
        if ($trimmed -match '^=== .+ ===$') { $summary = $trimmed }
    }
    if ($res.TimedOut -or $res.ExitCode -ne 0 -or -not $hasMarker -or $fatal.Count -gt 0) {
        $failed++
        Write-Host "[FAIL] $($test.Id) exit=$($res.ExitCode) timedOut=$($res.TimedOut) marker=$hasMarker log=$($res.Log)"
        if ($summary) { Write-Host "    $summary" }
        if ($fatal.Count -gt 0) {
            Write-Host "    错误行（未豁免的前 $([Math]::Min(8, $fatal.Count)) 条）："
            $fatal | Select-Object -First 8 | ForEach-Object { Write-Host "      $_" }
        }
        Show-Tail -Path $res.Log -Lines 30
    } else {
        $passed++
        if ($summary) { Write-Host "  $summary" } else { Write-Host "  $($test.Id) passed" }
        foreach ($line in ($res.Text -split '\r?\n')) {
            $trimmed = $line.TrimEnd()
            foreach ($pattern in $allowedErrorPatterns) {
                if ($trimmed -match $pattern) { $knownNoise++ }
            }
        }
    }
}

$elapsed = (Get-Date) - $runStarted
Write-Host ("[result] suite={0} passed={1} failed={2} knownExitNoise={3} elapsed={4:n1}s logs={5}" -f $Suite, $passed, $failed, $knownNoise, $elapsed.TotalSeconds, $logDir)
if ($failed -gt 0) {
    Write-Host "[FAIL] 日志目录：$logDir"
    exit 1
}
Write-Host "日志目录：$logDir"
exit 0
