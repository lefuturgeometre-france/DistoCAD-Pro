; Script Inno Setup pour DistoCAD Pro (Windows x64)
; Compiler avec Inno Setup 6 (iscc packaging/windows/distocad_setup.iss)

#define MyAppName "DistoCAD Pro"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "DistoCAD Pro"
#define MyAppExeName "app.exe"
#define ReleaseDir "..\..\app\build\windows\x64\runner\Release"

[Setup]
AppId={{8D6B4F29-2E47-4B83-A1C9-7E6B12F0B8A1}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
OutputDir=output
OutputBaseFilename=DistoCAD_Pro_Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Exécutable Flutter + flutter_windows.dll + data/ + rust_core.dll + libredwg/
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
