@echo off
rem The installer for someone else's machine: dist\OwlhTuck-Setup-<version>.exe,
rem and the same file as dist\OwlhTuck-Setup.exe, the name a GitHub release
rem carries it under (as the Mac's OwlhTuck-mac.dmg), so
rem releases/latest/download/OwlhTuck-Setup.exe always finds the newest.
rem Usage: package.cmd
rem The version is the one in CMakeLists.txt (set(TUCK_VERSION "...")),
rem the same the exe, its file properties and About in the settings carry.
rem Builds Release and runs the tests (build.cmd) in dist\build, apart from
rem windows\build so a tuck-win running from there doesn't stop it, stages a
rem self-contained copy in dist\stage (tuck-win.exe, Qt and its QML for
rem tuck-win and Pocket, the C++ runtime next to it, so nothing needs
rem installing as admin), then compiles installer\owlhtuck.iss with Inno Setup 6.
setlocal
if not "%~1"=="" (echo The version comes from CMakeLists.txt; package.cmd takes no arguments. & exit /b 1)
set VERSION=
for /f "tokens=3 delims=() " %%v in ('findstr /b /c:"set(TUCK_VERSION " "%~dp0CMakeLists.txt"') do set VERSION=%%~v
if "%VERSION%"=="" (echo No version found in CMakeLists.txt & exit /b 1)
if "%QT_DIR%"=="" set QT_DIR=C:\Qt\6.10.3\msvc2022_64
set VSDIR=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools
set ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe
if not exist "%ISCC%" set ISCC=%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe
if not exist "%ISCC%" (echo Inno Setup 6 not found: winget install JRSoftware.InnoSetup & exit /b 1)

set TUCK_BUILD_DIR=%~dp0dist\build
rem From scratch: an incremental build missed the new icon in 0.1.4.
if exist "%TUCK_BUILD_DIR%" rmdir /s /q "%TUCK_BUILD_DIR%"
call "%~dp0build.cmd" Release test || exit /b 1
rem For VCToolsRedistDir: the runtime DLLs to put next to the exe.
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1

set STAGE=%~dp0dist\stage
if exist "%STAGE%" rmdir /s /q "%STAGE%"
mkdir "%STAGE%" || exit /b 1
copy /y "%TUCK_BUILD_DIR%\tuck-win.exe" "%STAGE%\" >nul || exit /b 1
"%QT_DIR%\bin\windeployqt.exe" --release --no-translations --no-compiler-runtime --qmldir "%~dp0qml" --qmldir "%~dp0pocket\qml" "%STAGE%\tuck-win.exe" >nul || exit /b 1
copy /y "%VCToolsRedistDir%x64\Microsoft.VC143.CRT\*.dll" "%STAGE%\" >nul || exit /b 1
rem windeployqt brings Windows' own ICU from System32; every Windows 11 has it.
if exist "%STAGE%\icuuc.dll" del "%STAGE%\icuuc.dll"
rem The notices for what the stage holds (installer\notices.py, from Qt's
rem SBOM). Without Python the committed file is used as it is.
where python >nul 2>&1 && (python -I "%~dp0installer\notices.py" "%STAGE%" "%QT_DIR%" || exit /b 1)

"%ISCC%" /Q /DAppVersion=%VERSION% "/DStageDir=%STAGE%" "%~dp0installer\owlhtuck.iss" || exit /b 1
copy /y "%~dp0dist\OwlhTuck-Setup-%VERSION%.exe" "%~dp0dist\OwlhTuck-Setup.exe" >nul || exit /b 1
echo %~dp0dist\OwlhTuck-Setup-%VERSION%.exe
