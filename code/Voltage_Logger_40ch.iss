; Inno Setup script for Voltage Logger 40ch (Processing export, Windows 64-bit)
; Open in Inno Setup Compiler and press Ctrl+F9.
; Before building: in Processing do File > Export Application > Windows (64-bit).

#define MyAppName      "Voltage Logger 40ch"
#define MyAppVersion   "1.2"
#define MyAppPublisher "Chehano"
; The project folder is the parent of the folder that holds this script (code\), so no personal path is needed.
#define ProjectDir     RemoveBackslash(ExtractFilePath(RemoveBackslash(SourcePath)))
#define ExportDir      ProjectDir + "\windows-amd64"
; Processing names the exported .exe after the sketch FOLDER (ADC_USB_MULTI.exe here, Voltage_Logger_40ch.exe if the
; folder is renamed as the README describes). Use whichever the export produced, so the shortcuts always work.
#if FileExists(ExportDir + "\Voltage_Logger_40ch.exe")
  #define MyAppExeName "Voltage_Logger_40ch.exe"
#elif FileExists(ExportDir + "\ADC_USB_MULTI.exe")
  #define MyAppExeName "ADC_USB_MULTI.exe"
#else
  #error No exported .exe found in windows-amd64: in Processing do File > Export Application > Windows (64-bit) first.
#endif

[Setup]
; Keep this AppId unchanged: it is what lets a new installer upgrade an existing installation.
AppId={{5A1C9E7B-3D42-4F86-A0B5-7E2D91C4F6A8}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Per-user install by default (no admin prompt, and the app can create its
; own folders next to itself). The user can still choose "all users" in the dialog.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir={#ProjectDir}\installer
OutputBaseFilename=ADC_40ch_USB_Logger_Setup_{#MyAppVersion}
SetupIconFile={#ProjectDir}\code\Analog_Logger.ico
UninstallDisplayIcon={app}\Analog_Logger.ico
LicenseFile={#ProjectDir}\LICENSE
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

; --- Code signing (optional) ---------------------------------------------
; Tools > Configure Sign Tools > Add, name it "mysigntool", command e.g.:
; "C:\Program Files (x86)\Windows Kits\10\bin\10.0.22621.0\x64\signtool.exe" sign /fd sha256 /tr http://timestamp.digicert.com /td sha256 /a $f
; Then remove the semicolons below.
;SignTool=mysigntool
;SignedUninstaller=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; The exported app. Not needed at runtime and left out: the JDK extras (jmods, headers, src.zip, ct.sym)
; and Processing's "source" folder (copy of the sketch source). Remove the Excludes line to install everything.
Source: "{#ExportDir}\*"; DestDir: "{app}"; Excludes: "\java\jmods\*,\java\include\*,\java\lib\src.zip,\java\lib\ct.sym,\source\*"; Flags: ignoreversion recursesubdirs createallsubdirs
; Icon, documents
Source: "{#ProjectDir}\code\Analog_Logger.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ProjectDir}\docs\Voltage_Logger_40ch_User_Manual.docx"; DestDir: "{app}\docs"; Flags: ignoreversion
Source: "{#ProjectDir}\LICENSE"; DestDir: "{app}\docs"; Flags: ignoreversion
Source: "{#ProjectDir}\THIRD_PARTY_NOTICES.md"; DestDir: "{app}\docs"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\Analog_Logger.ico"
Name: "{group}\User Manual"; Filename: "{app}\docs\Voltage_Logger_40ch_User_Manual.docx"
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\Analog_Logger.ico"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
