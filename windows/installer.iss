; Makes the installer from the folder CodeRain-test, which .github/workflows/windows-test.yml packs. It installs for
; one person, so it needs no administrator.
#define Pack SourcePath + "..\CodeRain-test"
#define Version GetStringFileInfo(Pack + "\coderain.scr", "FileVersion")

[Setup]
AppId={{6B0E5C0B-6E0C-4B7C-9E57-1D3C5F0A7C21}
AppName=CodeRain
AppVersion={#Version}
AppPublisher=Imthiaz Rafiq
AppPublisherURL=https://github.com/hmimthiaz/osx-matrix-saver
PrivilegesRequired=lowest
DefaultDirName={userpf}\CodeRain
DisableProgramGroupPage=yes
LicenseFile=..\LICENSE
SetupIconFile=coderain.ico
UninstallDisplayIcon={app}\coderain.scr
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
Compression=lzma2/max
SolidCompression=yes
OutputDir=..\build
OutputBaseFilename=CodeRain-{#Version}-Setup

[Tasks]
Name: use; Description: "Use CodeRain as my screensaver"

[Files]
Source: "{#Pack}\*"; Excludes: "coderain.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\CodeRain"; Filename: "{sys}\control.exe"; Parameters: "desk.cpl,,@screensaver"; IconFilename: "{app}\coderain.scr"; Comment: "Opens the screensaver settings of Windows"

[Run]
Filename: "{sys}\control.exe"; Parameters: "desk.cpl,,@screensaver"; Description: "Open the screensaver settings"; Flags: postinstall nowait skipifsilent

[Code]
const
  Desktop = 'Control Panel\Desktop';
  Chosen = 'SCRNSAVE.EXE';

function SystemParametersInfo(Action, Number: UINT; Value: Longint; Save: UINT): BOOL;
  external 'SystemParametersInfoW@user32.dll stdcall';

// Windows starts screensavers without quotes around the path, so one without spaces is safer.
function Saver: String;
begin
  Result := ExpandConstant('{app}\coderain.scr');
  if Pos(' ', Result) > 0 then Result := GetShortName(Result);
end;

// Turns screensavers on or off. How long to wait, and whether to ask for a password, stay as they are.
procedure TurnOn(IsOn: Boolean);
begin
  SystemParametersInfo(17, Ord(IsOn), 0, 3);   // SPI_SETSCREENSAVEACTIVE, saved and announced
end;

procedure CurStepChanged(Step: TSetupStep);
begin
  if (Step = ssPostInstall) and WizardIsTaskSelected('use') then begin
    if not RegWriteStringValue(HKCU, Desktop, Chosen, Saver) then
      SuppressibleMsgBox('CodeRain is installed, but could not be chosen as your screensaver. You can choose it in the screensaver settings of Windows.', mbError, MB_OK, IDOK);
    TurnOn(True);
  end;
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Current, Options: String;
begin
  // While the program is still there, as its short name goes with it.
  if (Step = usUninstall) and RegQueryStringValue(HKCU, Desktop, Chosen, Current) then
    if (CompareText(Current, Saver) = 0) or (CompareText(Current, ExpandConstant('{app}\coderain.scr')) = 0) then begin
      RegDeleteValue(HKCU, Desktop, Chosen);
      TurnOn(False);
    end;
  Options := ExpandConstant('{userappdata}\coderain');
  if (Step = usPostUninstall) and FileExists(Options + '\settings.json') then
    if SuppressibleMsgBox('Remove your CodeRain options too?', mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES then begin
      DeleteFile(Options + '\settings.json');
      DeleteFile(Options + '\updates.json');
      RemoveDir(Options);
    end;
end;
