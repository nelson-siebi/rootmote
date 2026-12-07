; RootMote Windows Professional Installer (Inno Setup 6)
; Compiles into RootMote-Setup.exe automatically in GitHub Actions!

#define MyAppName "RootMote"
#define MyAppVersion "0.2.0"
#define MyAppPublisher "Nelsius Studio Ltd."
#define MyAppURL "https://github.com/nelson-siebi/rootmote"
#define MyAppExeName "rootmote-server.exe"

[Setup]
AppId={{8F9C3A2E-7D4B-4B9E-B12A-4D2E8F9A0C1B}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
LicenseFile=..\LICENSE
SetupIconFile=rootmote.ico
WizardImageFile=wizard_large.bmp
WizardSmallImageFile=wizard_small.bmp
UninstallDisplayIcon={app}\rootmote.ico
OutputDir=output
OutputBaseFilename=RootMote-Setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
WizardResizable=yes
ShowTasksTreeLines=yes
PrivilegesRequired=admin
CloseApplications=no
RestartApplications=no
ChangesEnvironment=yes

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "vigembus"; Description: "Installer le pilote ViGEmBus (manettes Xbox J1-J4 pour Blur, FIFA, jeux PC)"; GroupDescription: "Démarrage & Réseau :"; Flags: checkedonce
Name: "autostart"; Description: "Démarrer RootMote silencieusement à l'ouverture de Windows (recommandé, 0% CPU au repos)"; GroupDescription: "Démarrage & Réseau :"; Flags: checkedonce
Name: "firewall"; Description: "Autoriser automatiquement RootMote dans le pare-feu Windows (Wi-Fi 1-clic)"; GroupDescription: "Démarrage & Réseau :"; Flags: checkedonce
Name: "desktopicon"; Description: "Créer un raccourci RootMote sur le Bureau"; GroupDescription: "Raccourcis :"; Flags: checkedonce

[Files]
Source: "..\server\target\release\rootmote-server.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "adb.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "AdbWinApi.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "AdbWinUsbApi.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "ViGEmBusSetup.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall; Tasks: vigembus
Source: "rootmote.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\scripts\install-windows.ps1"; DestDir: "{app}\scripts"; Flags: ignoreversion

[Icons]
Name: "{group}\RootMote"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\rootmote.ico"
Name: "{group}\Désinstaller RootMote"; Filename: "{uninstallexe}"; IconFilename: "{app}\rootmote.ico"
Name: "{autodesktop}\RootMote"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\rootmote.ico"; Tasks: desktopicon

[Registry]
; Silent background auto-start at Windows login (no console window, <10 MB RAM, 0% idle CPU)
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "RootMote"; ValueData: """{app}\{#MyAppExeName}"" --silent"; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -Command ""$p=[Environment]::GetEnvironmentVariable('Path','User'); if ($p -notlike '*{app}*') {{ [Environment]::SetEnvironmentVariable('Path', ($p.TrimEnd(';')+';{app}').TrimStart(';'), 'User') }"""; Flags: runhidden waituntilterminated
Filename: "{tmp}\ViGEmBusSetup.exe"; Parameters: "/passive /norestart"; Flags: waituntilterminated; Tasks: vigembus; Check: not ServiceExists('ViGEmBus')
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -Command ""New-NetFirewallRule -DisplayName 'RootMote' -Direction Inbound -Protocol TCP -LocalPort 9876,9880 -Action Allow -ErrorAction SilentlyContinue; New-NetFirewallRule -DisplayName 'RootMote UDP' -Direction Inbound -Protocol UDP -LocalPort 9877-9878 -Action Allow -ErrorAction SilentlyContinue"""; Flags: runhidden waituntilterminated; Tasks: firewall
Filename: "{app}\{#MyAppExeName}"; Flags: nowait postinstall skipifsilent; Description: "Démarrer RootMote et ouvrir l'interface PC"
Filename: "{app}\{#MyAppExeName}"; Parameters: "--silent"; Flags: nowait skipifnotsilent

[Code]
function ServiceExists(ServiceName: string): Boolean;
begin
  Result := RegKeyExists(HKEY_LOCAL_MACHINE, 'SYSTEM\CurrentControlSet\Services\' + ServiceName)
         or RegKeyExists(HKEY_LOCAL_MACHINE, 'SYSTEM\CurrentControlSet\Services\NefariusViGEmBus');
end;

procedure KillRunningServer();
var
  ResultCode: Integer;
begin
  Exec('taskkill.exe', '/F /T /IM rootmote-server.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('taskkill.exe', '/F /T /IM adb.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(500);
end;

function InitializeSetup(): Boolean;
begin
  KillRunningServer();
  Result := True;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  if CurPageID = wpReady then
    KillRunningServer();
  Result := True;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  KillRunningServer();
  Result := '';
end;

function InitializeUninstall(): Boolean;
begin
  KillRunningServer();
  Result := True;
end;
