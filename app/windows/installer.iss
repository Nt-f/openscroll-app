; The Windows setup from the site, and each update of it (lib/state/app_update.dart
; runs the next one silently). For the one user, so it asks for no administrator.
;
;   ISCC /DVersion=1.2.3 /DBuild=45 windows\installer.iss
#ifndef Version
  #define Version "0.0.0"
#endif
#ifndef Build
  #define Build "0"
#endif

[Setup]
; Never changed: it is how an update finds the copy it replaces.
AppId={{6E0B6B0C-6C3C-4C0B-9C0E-0A5C2F1D7B31}
AppName=OpenScroll
AppVersion={#Version}
AppPublisher=OpenScroll
AppPublisherURL=https://openscroll.ink
AppSupportURL=https://openscroll.ink/support
VersionInfoVersion={#Version}.{#Build}
DefaultDirName={autopf}\OpenScroll
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
DisableDirPage=auto
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\build\windows
OutputBaseFilename=OpenScroll-Setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\openscroll.exe
UninstallDisplayName=OpenScroll
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; The copy updating itself is still closing as this starts.
CloseApplications=force
RestartApplications=no

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[InstallDelete]
; What an earlier version had and this one does not.
Type: filesandordirs; Name: "{app}\data"
Type: files; Name: "{app}\*.dll"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\OpenScroll"; Filename: "{app}\openscroll.exe"
Name: "{autodesktop}\OpenScroll"; Filename: "{app}\openscroll.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\openscroll.exe"; Description: "{cm:LaunchProgram,OpenScroll}"; Flags: nowait postinstall skipifsilent
; An update: open the new version where the old one was.
Filename: "{app}\openscroll.exe"; Flags: nowait; Check: WizardSilent
