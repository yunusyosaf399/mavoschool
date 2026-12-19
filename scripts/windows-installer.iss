#ifndef AppVersion
#define AppVersion "1.0.0"
#endif
[Setup]
AppId=MavoSchool.Desktop
AppName=MavoSchool
AppVersion={#AppVersion}
AppPublisher=MavoSchool
DefaultDirName={localappdata}\Programs\MavoSchool
DefaultGroupName=MavoSchool
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build\installer
OutputBaseFilename=MavoSchool-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\mavoschool.exe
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
Name: "{group}\MavoSchool"; Filename: "{app}\mavoschool.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\MavoSchool"; Filename: "{app}\mavoschool.exe"; WorkingDir: "{app}"; Tasks: desktopicon
[Run]
Filename: "{app}\mavoschool.exe"; Description: "Launch MavoSchool"; Flags: nowait postinstall skipifsilent
