#ifndef Cpu
#define Cpu "x64"
#endif
[Setup]
AppName=Research Reader
AppVersion=0.1.0
AppPublisher=Utsav
DefaultDirName={autopf}\Research Reader
DefaultGroupName=Research Reader
OutputDir=..\dist
OutputBaseFilename=ResearchReader-Windows-{#Cpu}-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
PrivilegesRequired=lowest
UninstallDisplayIcon={app}\research_reader.exe
ArchitecturesAllowed={#Cpu}
ArchitecturesInstallIn64BitMode={#Cpu}
[Files]
Source: "..\build\windows\{#Cpu}\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"
[Tasks]
Name: "desktopicon"; Description: "Create desktop shortcut"; Flags: unchecked
[Icons]
Name: "{group}\Research Reader"; Filename: "{app}\research_reader.exe"
Name: "{autodesktop}\Research Reader"; Filename: "{app}\research_reader.exe"; Tasks: desktopicon
