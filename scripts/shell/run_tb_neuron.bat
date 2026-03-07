@echo off
setlocal

:: Define project root (assuming this script is in the root directory)
set PROJECT_ROOT=%~dp0
set BUILD_DIR=%PROJECT_ROOT%build

:: Create build directory if it doesn't exist
if not exist "%BUILD_DIR%" (
    mkdir "%BUILD_DIR%"
)

:: Set the name of the output executable
set OUTPUT_EXEC=%BUILD_DIR%\tb_neuron.vvp

echo ========================================================
echo Compiling RTL and Testbench using Icarus Verilog...
echo ========================================================

:: Compile using iverilog
iverilog -g2012 -o "%OUTPUT_EXEC%" ^
  "%PROJECT_ROOT%rtl\common\fixed_point_pkg.sv" ^
  "%PROJECT_ROOT%rtl\layers\mac_unit.sv" ^
  "%PROJECT_ROOT%rtl\layers\relu_activation.sv" ^
  "%PROJECT_ROOT%rtl\common\saturate_unit.sv" ^
  "%PROJECT_ROOT%rtl\layers\neuron_compute.sv" ^
  "%PROJECT_ROOT%tb\unit_tests\tb_neuron_compute.sv"

:: Check if compilation was successful
if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Compilation failed!
    exit /b %errorlevel%
)

echo.
echo [SUCCESS] Compilation finished.
echo.
echo ========================================================
echo Running Simulation...
echo ========================================================

:: Run the compiled simulation using vvp
vvp "%OUTPUT_EXEC%"

:: Check if simulation was successful
if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Simulation failed!
    exit /b %errorlevel%
)

echo.
echo [SUCCESS] Simulation finished.
echo.

endlocal
