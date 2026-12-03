; RootMote Windows Professional Installer (Inno Setup)
; Compiles into RootMote-Setup.exe automatically in GitHub Actions!

#define MyAppName "RootMote"
#define MyAppVersion "0.2.0"
#define MyAppPublisher "RootMote Open Source"
#define MyAppURL "https://github.com/nelson-siebi/rootmote"
#define MyAppExeName "rootmote-server.exe"

[Setup]
AppId={{8F9C3A2E-7D4B-4B9E-B12A-4D2E8F9A0C1B}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
LicenseFile=..\LICENSE
OutputDir=output
OutputBaseFilename=RootMote-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "autostart"; Description: "Demarrer RootMote silencieusement au lancement de Windows (recommande, 0% CPU au repos)"; GroupDescription: "Demarrage & Reseau:"; Flags: checkedonce
Name: "firewall"; Description: "Autoriser automatiquement RootMote dans le pare-feu Windows (Wi-Fi 1-clic)"; GroupDescription: "Demarrage & Reseau:"; Flags: checkedonce
Name: "desktopicon"; Description: "Creer un raccourci sur le Bureau"; GroupDescription: "Raccourcis:"; Flags: checkedonce

[Files]
Source: "..\server\target\release\rootmote-server.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\scripts\install-windows.ps1"; DestDir: "{app}\scripts"; Flags: ignoreversion

[Icons]
Name: "{group}\Ouvrir l'interface RootMote"; Filename: "http://127.0.0.1:9879"
Name: "{group}\Demarrer RootMote Server"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\RootMote"; Filename: "http://127.0.0.1:9879"; Tasks: desktopicon

[Registry]
; Silent background auto-start at Windows login (no console window, <12 MB RAM, 0% idle CPU)
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "RootMote"; ValueData: """{app}\{#MyAppExeName}"" --silent"; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -Command ""New-NetFirewallRule -DisplayName 'RootMote' -Direction Inbound -Protocol TCP -LocalPort 9876 -Action Allow -ErrorAction SilentlyContinue; New-NetFirewallRule -DisplayName 'RootMote UDP' -Direction Inbound -Protocol UDP -LocalPort 9877-9878 -Action Allow -ErrorAction SilentlyContinue"""; Flags: runhidden waituntilterminated; Tasks: firewall
Filename: "{app}\{#MyAppExeName}"; Parameters: "--silent"; Flags: nowait postinstall runhidden skipifsilent; Description: "Demarrer RootMote silencieusement maintenant"
Filename: "http://127.0.0.1:9879"; Flags: shellexec nowait postinstall skipifsilent; Description: "Ouvrir l'interface RootMote PC"
