; OwlhTuck for Windows: the installer. Built by package.cmd, which stages a
; self-contained tuck-win (Qt, its QML, the C++ runtime) in dist\stage and
; passes the version. Per user, no admin rights: it installs under
; %LOCALAPPDATA%\Programs\OwlhTuck, adds a Start menu entry, starts it at
; sign-in (a task, on by default, the same Run value the settings window's
; "Start at sign-in" switches) and starts it when done.
;
; A running tuck-win is asked to quit before files are replaced or removed
; (`tuck-win.exe quit`), so it puts the taskbar, Snap and the work area back
; itself. Its settings (%LOCALAPPDATA%\tuck-win) and Pocket's (%APPDATA%\pocket)
; are kept on uninstall. THIRD-PARTY-NOTICES.txt goes next to tuck-win.exe:
; Qt's licence (LGPL-3.0) and those of the code inside it.

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef StageDir
  #define StageDir "..\dist\stage"
#endif

[Setup]
AppId={{6A0F3C1E-4B57-4F7B-9E1D-7C2B8A5D0F42}
AppName=OwlhTuck
AppVersion={#AppVersion}
AppPublisher=OwlhTuck
AppPublisherURL=https://github.com/owlh-tech/owlhtuck
DefaultDirName={localappdata}\Programs\OwlhTuck
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.22000
OutputDir=..\dist
OutputBaseFilename=OwlhTuck-Setup-{#AppVersion}
SetupIconFile=..\assets\owlhtuck.ico
UninstallDisplayIcon={app}\tuck-win.exe
UninstallDisplayName=OwlhTuck
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Our own quit below, not Restart Manager's: tuck-win has things to put
; back before it goes.
CloseApplications=no
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "autostart"; Description: "Start OwlhTuck when I sign in"

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; Qt and the rest that others wrote, with their licences (notices.py).
; OwlhTuck's own licence (MIT).
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion
Source: "licenses\THIRD-PARTY-NOTICES.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\OwlhTuck"; Filename: "{app}\tuck-win.exe"

[Registry]
; As Autostart.cpp writes it, so the settings window shows it switched on.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "OwlhTuck"; \
    ValueData: """{app}\tuck-win.exe"""; Tasks: autostart; Flags: uninsdeletevalue

[Run]
Filename: "{app}\tuck-win.exe"; Description: "Start OwlhTuck"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}"

[Code]
const
  HostClass = 'TuckWinHost';   // AppBar.h: kHostClass, the running instance's window

function Running(): Boolean;
begin
  Result := FindWindowByClassName(HostClass) <> 0;
end;

// Ask the running tuck-win (whichever copy) to quit, and wait for it.
procedure QuitRunning(Exe: String);
var
  Code, I: Integer;
begin
  if not Running() then Exit;
  if FileExists(Exe) then
    Exec(Exe, 'quit', '', SW_HIDE, ewWaitUntilTerminated, Code);
  for I := 1 to 50 do begin
    if not Running() then Exit;
    Sleep(100);
  end;
  // Older copies have no `quit`: as a last resort, end it.
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/im tuck-win.exe /f', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(500);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  QuitRunning(ExpandConstant('{app}\tuck-win.exe'));
  Result := '';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    QuitRunning(ExpandConstant('{app}\tuck-win.exe'));
end;
