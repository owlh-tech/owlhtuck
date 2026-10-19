@echo off
rem Configure and build with MSVC + Ninja. Usage: build.cmd [Debug|Release]
setlocal
set CONFIG=%1
if "%CONFIG%"=="" set CONFIG=Release
if "%QT_DIR%"=="" set QT_DIR=C:\Qt\6.10.3\msvc2022_64
set VSDIR=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set PATH=%VSDIR%\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin;%VSDIR%\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja;%PATH%
cmake -S "%~dp0." -B "%~dp0build" -G Ninja -DCMAKE_BUILD_TYPE=%CONFIG% -DCMAKE_PREFIX_PATH="%QT_DIR%" || exit /b 1
cmake --build "%~dp0build" || exit /b 1
rem Keyed on the newest Qt library tuck-win needs (Network, for Pocket), so an
rem older build folder is deployed again once.
if not exist "%~dp0build\Qt6Network.dll" "%QT_DIR%\bin\windeployqt.exe" --qmldir "%~dp0qml" --qmldir "%~dp0pocket\qml" --no-translations "%~dp0build\tuck-win.exe" >nul
