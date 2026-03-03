@echo off
REM ============================================================================
REM run_all_tests.bat - Compile and run all NN Equalizer RTL unit tests
REM ============================================================================
REM Usage: Run from the project root (NN_Equalizer_RTL\)
REM        scripts\shell\run_all_tests.bat
REM ============================================================================

setlocal enabledelayedexpansion

REM Navigate to project root (two levels up from scripts\shell)
pushd "%~dp0\..\.."

set IVERILOG=C:\iverilog\bin\iverilog.exe
set VVP=C:\iverilog\bin\vvp.exe
set RTL=tb\utils\iverilog_rtl.v
set TB_DIR=tb\unit_tests
set BUILD=build

echo.
echo ================================================================
echo    NN EQUALIZER RTL - UNIT TEST SUITE
echo ================================================================
echo.

if not exist %BUILD% mkdir %BUILD%

REM -- Test 1: Saturate Unit --
echo [1/4] Saturate Unit (64b to 16b clamp)
echo      Compiling...
%IVERILOG% -g2005-sv -o %BUILD%\tb_saturate.vvp %RTL% %TB_DIR%\tb_saturate_unit.sv 2>&1
if errorlevel 1 ( echo      COMPILE ERROR! & goto :test2 )
echo      Running...
%VVP% %BUILD%\tb_saturate.vvp > %BUILD%\result_saturate.txt 2>&1
type %BUILD%\result_saturate.txt
echo.

:test2
REM -- Test 2: ReLU Activation --
echo [2/4] ReLU Activation (ReLU/Linear)
echo      Compiling...
%IVERILOG% -g2005-sv -o %BUILD%\tb_relu.vvp %RTL% %TB_DIR%\tb_relu_activation.sv 2>&1
if errorlevel 1 ( echo      COMPILE ERROR! & goto :test3 )
echo      Running...
%VVP% %BUILD%\tb_relu.vvp > %BUILD%\result_relu.txt 2>&1
type %BUILD%\result_relu.txt
echo.

:test3
REM -- Test 3: MAC Unit --
echo [3/4] MAC Unit (multiply-accumulate)
echo      Compiling...
%IVERILOG% -g2005-sv -o %BUILD%\tb_mac.vvp %RTL% %TB_DIR%\tb_mac_unit.sv 2>&1
if errorlevel 1 ( echo      COMPILE ERROR! & goto :test4 )
echo      Running...
%VVP% %BUILD%\tb_mac.vvp > %BUILD%\result_mac.txt 2>&1
type %BUILD%\result_mac.txt
echo.

:test4
REM -- Test 4: Neuron Compute --
echo [4/4] Neuron Compute (full neuron)
echo      Compiling...
%IVERILOG% -g2005-sv -o %BUILD%\tb_neuron.vvp %RTL% %TB_DIR%\tb_neuron_compute.sv 2>&1
if errorlevel 1 ( echo      COMPILE ERROR! & goto :summary )
echo      Running...
%VVP% %BUILD%\tb_neuron.vvp > %BUILD%\result_neuron.txt 2>&1
type %BUILD%\result_neuron.txt
echo.

:summary
echo ================================================================
echo    SUMMARY
echo ================================================================
echo.
for %%f in (%BUILD%\result_*.txt) do (
    findstr /C:"PASSED" "%%f"
)
echo.
findstr /C:"SOME TESTS FAILED" %BUILD%\result_*.txt >nul 2>&1
if errorlevel 1 (
    echo    ALL TEST SUITES PASSED
) else (
    echo    SOME TEST SUITES HAVE FAILURES
)
echo.
echo ================================================================
popd
