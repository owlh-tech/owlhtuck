@echo off
rem Configure and build with MSVC + Ninja. Usage: build.cmd [Debug|Release] [test]
rem `test` also runs the pure JS tests in tests\ (qmltestrunner).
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
rem Keyed on the newest Qt library tuck-win needs (Network, for Pocket), so an
rem older build folder is deployed again once.
if not exist "%~dp0build\Qt6Network.dll" "%QT_DIR%\bin\windeployqt.exe" --qmldir "%~dp0qml" --qmldir "%~dp0pocket\qml" --no-translations "%~dp0build\tuck-win.exe" >nul
if not "%TEST%"=="1" exit /b 0
rem Through a file: qmltestrunner's own console output gets lost when the
rem build runs from another tool.
"%QT_DIR%\bin\qmltestrunner.exe" -input "%~dp0tests" -o "%~dp0build\qmltests.txt,txt"
set RC=%ERRORLEVEL%
type "%~dp0build\qmltests.txt"
exit /b %RC%
