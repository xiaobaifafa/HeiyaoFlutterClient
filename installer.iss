[Setup]
AppId={{8E4C7A1F-3B2D-4F9A-9C1E-7D6B5A4C3E2F}
AppName=黑曜加速器
AppVersion=1.0.0
AppPublisher=黑曜网络
DefaultDirName={autopf}\HeiyaoNetwork
DefaultGroupName=黑曜加速器
OutputDir=installer_output
OutputBaseFilename=HeiyaoNetwork-Setup-1.0.0
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\HeiyaoNetwork.exe

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务:"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\黑曜加速器"; Filename: "{app}\HeiyaoNetwork.exe"
Name: "{autodesktop}\黑曜加速器"; Filename: "{app}\HeiyaoNetwork.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\HeiyaoNetwork.exe"; Description: "启动黑曜加速器"; Flags: nowait postinstall skipifsilent