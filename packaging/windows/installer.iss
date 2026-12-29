; Inno Setup Script for Research Reader by Utsav (Windows x64)
#ifndef AppVersion
  #define AppVersion "0.1.0-beta.1"
#endif
#ifndef BuildDir
  #define BuildDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{8D6B9E5C-4B27-4E39-9E55-4E6D3B1D8E1A}
AppName=Research Reader by Utsav
AppVersion={#AppVersion}
AppPublisher=Utsav
AppPublisherURL=https://github.com/siwakotiutsav/research-reader-by-utsav
AppSupportURL=https://github.com/siwakotiutsav/research-reader-by-utsav/issues
DefaultDirName={autopf}\Research Reader by Utsav
DefaultGroupName=Research Reader by Utsav
AllowNoIcons=yes
LicenseFile=..\..\LICENSE
OutputDir=..\..\dist
OutputBaseFilename=ResearchReader-{#AppVersion}-Windows-x64-Setup
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\research_reader.exe
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Research Reader by Utsav"; Filename: "{app}\research_reader.exe"
Name: "{group}\Uninstall Research Reader by Utsav"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Research Reader by Utsav"; Filename: "{app}\research_reader.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\research_reader.exe"; Description: "{cm:LaunchProgram,Research Reader by Utsav}"; Flags: nowait postinstall skipifsilent
