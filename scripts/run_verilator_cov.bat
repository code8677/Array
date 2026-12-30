@echo off
setlocal
call C:\oss-cad-suite\environment.bat
set "VERILATOR_ROOT=C:\oss-cad-suite\share\verilator"
set "WINLIBS=%LOCALAPPDATA%\Microsoft\WinGet\Packages\BrechtSanders.WinLibs.POSIX.UCRT_Microsoft.Winget.Source_8wekyb3d8bbwe\mingw64\bin"
for %%I in ("%WINLIBS%") do set "WINLIBS=%%~sI"
set "PATH=%WINLIBS%;%PATH%"

if not exist reports\coverage mkdir reports\coverage
if not exist reports\simulation mkdir reports\simulation

echo === Verilator SVA Check (USE_SVA) ===
verilator_bin --lint-only -Wall -Wno-DECLFILENAME -Wno-BLKSEQ -Wno-UNUSEDPARAM -Wno-PROCASSINIT -DUSE_SVA --assert -GN=4 --top-module accel_assertions verification/assertions.sv
if errorlevel 1 exit /b 1

echo === Verilator Codegen (N=4, --coverage-line --coverage-toggle --assert) ===
verilator_bin --cc -Wall --coverage-line --coverage-toggle --assert -GN=4 --top-module top --Mdir obj_dir_n4 ^
  rtl/pe.sv rtl/systolic_array.sv rtl/input_skew.sv rtl/controller_fsm.sv ^
  rtl/matrix_buffers.sv rtl/axi4lite_slave.sv rtl/top.sv
if errorlevel 1 exit /b 1

echo === Compile C++ Harness with GCC 16.2.0 ===
g++ -O2 -std=c++17 -DVL_COVERAGE -specs=scripts/no_manifest.specs ^
  -Iobj_dir_n4 ^
  -I"C:\oss-cad-suite\share\verilator\include" ^
  -I"C:\oss-cad-suite\share\verilator\include\vltstd" ^
  obj_dir_n4\*.cpp ^
  "C:\oss-cad-suite\share\verilator\include\verilated.cpp" ^
  "C:\oss-cad-suite\share\verilator\include\verilated_cov.cpp" ^
  "C:\oss-cad-suite\share\verilator\include\verilated_threads.cpp" ^
  tb\verilator_main.cpp ^
  -o reports\simulation\vtop_n4.exe
if errorlevel 1 exit /b 1

echo === Run Verilator C++ Regression + Coverage Capture ===
reports\simulation\vtop_n4.exe
if errorlevel 1 exit /b 1

echo === Annotate RTL Code Coverage ===
if exist reports\coverage\annotated_n4 rmdir /s /q reports\coverage\annotated_n4
mkdir reports\coverage\annotated_n4
verilator_coverage_bin --annotate reports\coverage\annotated_n4 --annotate-min 1 reports\coverage\verilator_cov_n4.dat
if errorlevel 1 exit /b 1
echo VERILATOR_COV_DONE
