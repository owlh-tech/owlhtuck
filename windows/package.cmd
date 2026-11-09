@echo off
rem The installer for someone else's machine: dist\OwlhTuck-Setup-<version>.exe.
rem Usage: package.cmd [version]   (default 0.1.0)
rem Builds Release and runs the tests (build.cmd), stages a self-contained
rem copy in dist\stage (tuck-win.exe, Qt and its QML for tuck-win and Pocket,
rem the C++ runtime next to it, so nothing needs installing as admin), then
rem compiles installer\owlhtuck.iss with Inno Setup 6.
setlocal
set VERSION=%~1
if "%VERSION%"=="" set VERSION=0.1.0
if "%QT_DIR%"=="" set QT_DIR=C:\Qt\6.10.3\msvc2022_64
set VSDIR=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools
set ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe
if not exist "%ISCC%" set ISCC=%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe
if not exist "%ISCC%" (echo Inno Setup 6 not found: winget install JRSoftware.InnoSetup & exit /b 1)

call "%~dp0build.cmd" Release test || exit /b 1
rem For VCToolsRedistDir: the runtime DLLs to put next to the exe.
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1

set STAGE=%~dp0dist\stage
if exist "%STAGE%" rmdir /s /q "%STAGE%"
mkdir "%STAGE%" || exit /b 1
copy /y "%~dp0build\tuck-win.exe" "%STAGE%\" >nul || exit /b 1
"%QT_DIR%\bin\windeployqt.exe" --release --no-translations --no-compiler-runtime --qmldir "%~dp0qml" --qmldir "%~dp0pocket\qml" "%STAGE%\tuck-win.exe" >nul || exit /b 1
copy /y "%VCToolsRedistDir%x64\Microsoft.VC143.CRT\*.dll" "%STAGE%\" >nul || exit /b 1

"%ISCC%" /Q /DAppVersion=%VERSION% "/DStageDir=%STAGE%" "%~dp0installer\owlhtuck.iss" || exit /b 1
echo %~dp0dist\OwlhTuck-Setup-%VERSION%.exe
