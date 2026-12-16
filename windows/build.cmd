@echo off
rem Configure and build with MSVC + Ninja. Usage: build.cmd [Debug|Release|RelWithDebInfo] [test]
rem RelWithDebInfo is a release build with tuck-win.pdb beside it, which turns
rem the tuck-win.exe+0x... of a [slow] line (TUCK_DEBUG) into function names.
rem `test` also runs the pure JS tests in tests\ (qmltestrunner).
setlocal
rem Into windows\build, or the folder TUCK_BUILD_DIR names: a second build
rem beside a tuck-win.exe that is running from the first (the linker can't
rem replace a running program).
set OUT=%~dp0build
if not "%TUCK_BUILD_DIR%"=="" set OUT=%TUCK_BUILD_DIR%
set CONFIG=Release
set TEST=
for %%a in (%*) do (
    if /i "%%a"=="Debug" set CONFIG=Debug
    if /i "%%a"=="Release" set CONFIG=Release
    if /i "%%a"=="RelWithDebInfo" set CONFIG=RelWithDebInfo
    if /i "%%a"=="test" set TEST=1
)
if "%QT_DIR%"=="" set QT_DIR=C:\Qt\6.10.3\msvc2022_64
set VSDIR=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set PATH=%VSDIR%\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin;%VSDIR%\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja;%PATH%
cmake -S "%~dp0." -B "%OUT%" -G Ninja -DCMAKE_BUILD_TYPE=%CONFIG% -DCMAKE_PREFIX_PATH="%QT_DIR%" || exit /b 1
rem A tuck-win running from this folder (login starts build\tuck-win.exe) is
rem quit first, its stashes put back, and started again on the new exe after.
rem Otherwise the linker fails, or a build elsewhere leaves the old one as
rem the one that runs. 1: it was running and has quit; 2: it would not quit.
set RESTART=
powershell -NoProfile -Command "$exe=[IO.Path]::GetFullPath('%OUT%\tuck-win.exe'); $p=Get-Process tuck-win -ErrorAction SilentlyContinue | Where-Object { $_.Path -and [IO.Path]::GetFullPath($_.Path) -eq $exe }; if (-not $p) { exit 0 }; & $exe quit; $p | Wait-Process -Timeout 15 -ErrorAction SilentlyContinue; if (Get-Process -Id $p.Id -ErrorAction SilentlyContinue) { exit 2 }; exit 1"
if errorlevel 2 (echo tuck-win from %OUT% did not quit; not building over it. & exit /b 1)
if errorlevel 1 set RESTART=1
cmake --build "%OUT%"
set BUILT=%ERRORLEVEL%
rem Keyed on the newest Qt library tuck-win needs (Network, for Pocket), so an
rem older build folder is deployed again once.
if "%BUILT%"=="0" if not exist "%OUT%\Qt6Network.dll" "%QT_DIR%\bin\windeployqt.exe" --qmldir "%~dp0qml" --qmldir "%~dp0pocket\qml" --no-translations "%OUT%\tuck-win.exe" >nul
rem Through Explorer, so it runs detached and without this build's environment.
rem After a failed build that is the old exe, so tuck-win is never left off.
if "%RESTART%"=="1" explorer.exe "%OUT%\tuck-win.exe"
if not "%BUILT%"=="0" exit /b 1
if not "%TEST%"=="1" exit /b 0
rem The TuckWin module for the tests that load its QML (the settings page):
rem its files side by side under the build's qmldir, without `prefer :/`,
rem which points into the exe's resources.
set IMPORTS=%OUT%\qmltest
if exist "%IMPORTS%" rmdir /s /q "%IMPORTS%"
mkdir "%IMPORTS%\TuckWin"
copy /y "%~dp0qml\*" "%IMPORTS%\TuckWin\" >nul
powershell -NoProfile -Command "(Get-Content -LiteralPath '%OUT%\TuckWin\qmldir') -notmatch '^(prefer|typeinfo) ' -replace ' qml/', ' ' | Set-Content -LiteralPath '%IMPORTS%\TuckWin\qmldir'" || exit /b 1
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
for %%t in (swipe shake parked side badges updates i18n) do (
    "%OUT%\%%t-tests.exe" -o "%OUT%\%%ttests.txt,txt"
    if errorlevel 1 (type "%OUT%\%%ttests.txt" & exit /b 1)
    type "%OUT%\%%ttests.txt"
)
rem The language files against the texts in the code (i18n\check.py): a text
rem a file lacks, or one it no longer needs, fails here.
where python >nul 2>&1 && (python "%~dp0..\i18n\check.py" || exit /b 1) || echo i18n\check.py skipped: no python on the PATH
rem Through a file: qmltestrunner's own console output gets lost when the
rem build runs from another tool.
"%QT_DIR%\bin\qmltestrunner.exe" -import "%IMPORTS%" -input "%~dp0tests" -o "%OUT%\qmltests.txt,txt"
set RC=%ERRORLEVEL%
type "%OUT%\qmltests.txt"
exit /b %RC%
