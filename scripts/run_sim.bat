@echo off
setlocal

echo ====================================================================
echo   Running BiLSTM-CNN RTL Simulation (V2)
echo ====================================================================

REM Set QuestaSim Path
set QUESTA_DIR=D:\Programs\digital_ic\questasim64_2024.1\win64
set PATH=%QUESTA_DIR%;%PATH%

REM Clean previous simulation
if exist work rmdir /s /q work
if exist transcript del transcript
if exist vsim.wlf del vsim.wlf

REM Create work library
echo [1/3] Compiling RTL...
vlib work
if errorlevel 1 goto :error

REM Compile updated design and testbench
vlog rtl_bilstm/*.sv tb/tb_bilstm_cnn_top.sv
if errorlevel 1 goto :error

REM Run simulation
echo [2/3] Simulating...
vsim -c -do "run -all; quit" tb_bilstm_cnn_top
if errorlevel 1 goto :error

REM Verify output
echo [3/3] Verifying output...
"D:\Programs\anaconda\python.exe" scripts\verify_bilstm.py
if errorlevel 1 goto :error

echo ====================================================================
echo   Simulation and Verification Completed Successfully!
echo ====================================================================
goto :eof

:error
echo ====================================================================
echo   ERROR occurred during execution.
echo ====================================================================
exit /b 1
