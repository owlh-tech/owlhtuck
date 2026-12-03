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
rem The TuckWin module for the tests that load its QML (the settings page):
rem its files side by side under the build's qmldir, without `prefer :/`,
rem which points into the exe's resources.
set IMPORTS=%~dp0build\qmltest
if exist "%IMPORTS%" rmdir /s /q "%IMPORTS%"
mkdir "%IMPORTS%\TuckWin"
copy /y "%~dp0qml\*" "%IMPORTS%\TuckWin\" >nul
powershell -NoProfile -Command "(Get-Content -LiteralPath '%~dp0build\TuckWin\qmldir') -notmatch '^(prefer|typeinfo) ' -replace ' qml/', ' ' | Set-Content -LiteralPath '%IMPORTS%\TuckWin\qmldir'" || exit /b 1
rem And a stand-in for the C++ side under the name StashService knows it by
rem (`Backend`, a context property in the app), so tst_service.qml can run the
rem real service over a made-up desktop.
copy /y "%~dp0tests\FakeBackend.qml" "%IMPORTS%\TuckWin\" >nul
echo singleton Backend 1.0 FakeBackend.qml>> "%IMPORTS%\TuckWin\qmldir"
rem Offscreen: the tests never open a window on the desktop. Offscreen Qt
rem looks for fonts in its own folder; Windows' are the ones the page uses.
set QT_QPA_PLATFORM=offscreen
set QT_QUICK_BACKEND=software
set QT_QPA_FONTDIR=%WINDIR%\Fonts
rem The input rules first: plain Qt Test, Qt's DLLs from its own folder.
set PATH=%QT_DIR%\bin;%PATH%
for %%t in (swipe shake) do (
    "%~dp0build\%%t-tests.exe" -o "%~dp0build\%%ttests.txt,txt"
    if errorlevel 1 (type "%~dp0build\%%ttests.txt" & exit /b 1)
    type "%~dp0build\%%ttests.txt"
)
rem Through a file: qmltestrunner's own console output gets lost when the
rem build runs from another tool.
"%QT_DIR%\bin\qmltestrunner.exe" -import "%IMPORTS%" -input "%~dp0tests" -o "%~dp0build\qmltests.txt,txt"
set RC=%ERRORLEVEL%
type "%~dp0build\qmltests.txt"
exit /b %RC%
