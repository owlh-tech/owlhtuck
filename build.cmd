@echo off
rem Configure and build with MSVC + Ninja. Usage: build.cmd [Debug|Release] [test]
setlocal
set CONFIG=Release
set TEST=
for %%a in (%*) do (
    if /i "%%a"=="Debug" set CONFIG=Debug
    if /i "%%a"=="Release" set CONFIG=Release
    if /i "%%a"=="test" set TEST=1
)
if "%QT_DIR%"=="" set QT_DIR=C:\Qt\6.10.3\msvc2022_64
set VSDIR=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set PATH=%VSDIR%\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin;%VSDIR%\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja;%PATH%
cmake -S "%~dp0." -B "%~dp0build" -G Ninja -DCMAKE_BUILD_TYPE=%CONFIG% -DCMAKE_PREFIX_PATH="%QT_DIR%" || exit /b 1
cmake --build "%~dp0build" || exit /b 1
if not exist "%~dp0build\Qt6Core.dll" "%QT_DIR%\bin\windeployqt.exe" --qmldir "%~dp0qml" --no-translations "%~dp0build\pocket.exe" >nul
if not exist "%~dp0build\Qt6Test.dll" copy /y "%QT_DIR%\bin\Qt6Test.dll" "%~dp0build\" >nul
if "%TEST%"=="1" ctest --test-dir "%~dp0build" --output-on-failure || exit /b 1
