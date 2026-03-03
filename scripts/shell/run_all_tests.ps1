# ============================================================================
# run_all_tests.ps1 - Compile and run all NN Equalizer RTL unit tests
# ============================================================================
# Usage: From project root:  .\scripts\shell\run_all_tests.ps1
#        With filter:         .\scripts\shell\run_all_tests.ps1 -Filter mac
# ============================================================================

param(
    [string]$Filter = ""
)

# Navigate to project root
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectRoot = Resolve-Path (Join-Path $ScriptDir "..\..")
Set-Location $ProjectRoot

$IVERILOG = "C:\iverilog\bin\iverilog.exe"
$VVP      = "C:\iverilog\bin\vvp.exe"
$RTL      = "tb\utils\iverilog_rtl.v"
$TB_DIR   = "tb\unit_tests"
$BUILD    = "build"

$Tests = @(
    @{ Name = "saturate"; TB = "tb_saturate_unit.sv";   Desc = "Saturate Unit (64b to 16b clamp)" },
    @{ Name = "relu";     TB = "tb_relu_activation.sv"; Desc = "ReLU Activation (ReLU/Linear)" },
    @{ Name = "mac";      TB = "tb_mac_unit.sv";        Desc = "MAC Unit (multiply-accumulate)" },
    @{ Name = "neuron";   TB = "tb_neuron_compute.sv";  Desc = "Neuron Compute (full neuron)" }
)

if (-not (Test-Path $BUILD)) { New-Item -ItemType Directory -Path $BUILD | Out-Null }

Write-Host ""
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "   NN EQUALIZER RTL - UNIT TEST SUITE" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""

$suiteResults = @()
$testIdx = 0

foreach ($test in $Tests) {
    if ($Filter -and ($test.Name -notlike "*$Filter*")) { continue }

    $testIdx++
    $tbPath  = Join-Path $TB_DIR $test.TB
    $vvpPath = Join-Path $BUILD "tb_$($test.Name).vvp"
    $resPath = Join-Path $BUILD "result_$($test.Name).txt"

    Write-Host "[$testIdx] $($test.Desc)" -ForegroundColor Yellow
    Write-Host "    Compiling..." -ForegroundColor DarkGray

    $compOut = & $IVERILOG -g2005-sv -o $vvpPath $RTL $tbPath 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "    COMPILE ERROR:" -ForegroundColor Red
        $compOut | ForEach-Object { Write-Host "      $_" -ForegroundColor Red }
        $suiteResults += @{ Desc = $test.Desc; Status = "COMPILE ERROR"; Pass = 0; Fail = 0 }
        Write-Host ""
        continue
    }

    Write-Host "    Running..." -ForegroundColor DarkGray
    $simOut = & $VVP $vvpPath 2>&1
    $simOut | Out-File -FilePath $resPath -Encoding UTF8

    $pass = @($simOut | Select-String -Pattern "\[PASS\]").Count
    $fail = @($simOut | Select-String -Pattern "\[FAIL\]").Count

    foreach ($line in $simOut) {
        $s = "$line"
        if     ($s -match "\[PASS\]")           { Write-Host "    $s" -ForegroundColor Green }
        elseif ($s -match "\[FAIL\]")           { Write-Host "    $s" -ForegroundColor Red }
        elseif ($s -match "ALL TESTS PASSED")   { Write-Host "    $s" -ForegroundColor Green }
        elseif ($s -match "SOME TESTS FAILED")  { Write-Host "    $s" -ForegroundColor Red }
        elseif ($s -match "PASSED.*FAILED")     { Write-Host "    $s" -ForegroundColor White }
    }

    $status = if ($fail -eq 0) { "PASS" } else { "FAIL" }
    $suiteResults += @{ Desc = $test.Desc; Status = $status; Pass = $pass; Fail = $fail }
    Write-Host ""
}

$totalPass = ($suiteResults | ForEach-Object { $_.Pass } | Measure-Object -Sum).Sum
$totalFail = ($suiteResults | ForEach-Object { $_.Fail } | Measure-Object -Sum).Sum
$totalAll  = $totalPass + $totalFail

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "   FINAL SUMMARY" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""

foreach ($r in $suiteResults) {
    $color = if ($r.Status -eq "PASS") { "Green" } else { "Red" }
    $icon  = if ($r.Status -eq "PASS") { "PASS" } else { "FAIL" }
    Write-Host "  [$icon] $($r.Desc): $($r.Pass) passed, $($r.Fail) failed" -ForegroundColor $color
}

Write-Host ""
Write-Host "  Total: $totalPass passed, $totalFail failed out of $totalAll tests" -ForegroundColor White
Write-Host ""

if ($totalFail -eq 0) {
    Write-Host "  >>> ALL $totalAll TESTS PASSED <<<" -ForegroundColor Green
} else {
    Write-Host "  >>> $totalFail TESTS FAILED <<<" -ForegroundColor Red
}

Write-Host ""
Write-Host "  Results saved in build\result_*.txt" -ForegroundColor DarkGray
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""

exit $totalFail
