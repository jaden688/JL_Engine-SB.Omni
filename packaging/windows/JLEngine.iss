#define AppName "JL Engine"
#define AppVersion "0.1.0"
#define AppPublisher "JL Engine"
[Setup]
AppId={{7F2E6D90-35A1-4E19-8F2D-0D7BEEB84A2D}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={localappdata}\Programs\JL Engine
DefaultGroupName=JL Engine
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\..\dist\windows
OutputBaseFilename=JL-Engine-Setup-{#AppVersion}-x64
ArchitecturesInstallIn64BitMode=x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked
[Files]
Source: "..\..\payload\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
[Icons]
Name: "{group}\JL Engine"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\packaging\windows\Launch-JLEngine.ps1"""; WorkingDir: "{app}"
Name: "{group}\JL Engine Setup / Repair"; Filename: "powershell.exe"; Parameters: "-NoExit -NoProfile -ExecutionPolicy Bypass -File ""{app}\packaging\windows\install-windows.ps1"""; WorkingDir: "{app}"
Name: "{autodesktop}\JL Engine"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\packaging\windows\Launch-JLEngine.ps1"""; WorkingDir: "{app}"; Tasks: desktopicon
[Run]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\packaging\windows\install-windows.ps1"""; WorkingDir: "{app}"; Description: "Install JL Engine runtimes and dependencies now"; Flags: postinstall skipifsilent
