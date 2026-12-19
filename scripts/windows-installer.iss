#ifndef AppVersion
#define AppVersion "1.0.0"
#endif
[Setup]
AppId=SuffahHighSchool.Desktop
AppName=Suffah High School
AppVersion={#AppVersion}
AppPublisher=Suffah High School
DefaultDirName={localappdata}\Programs\Suffah High School
DefaultGroupName=Suffah High School
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build\installer
OutputBaseFilename=SuffahHighSchool-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\suffah_high_school.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
[Icons]
Name: "{group}\Suffah High School"; Filename: "{app}\suffah_high_school.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\Suffah High School"; Filename: "{app}\suffah_high_school.exe"; WorkingDir: "{app}"; Tasks: desktopicon
[Run]
Filename: "{app}\suffah_high_school.exe"; Description: "Launch Suffah High School"; Flags: nowait postinstall skipifsilent
