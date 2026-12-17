#ifndef StageDir
  #error StageDir must name a prepared KAIRO installer tree
#endif
#define VersionHandle FileOpen(StageDir + "\VERSION")
#define KairoVersion Trim(FileRead(VersionHandle))
#expr FileClose(VersionHandle)

#ifndef Variant
  #define Variant "full"
#endif
#if Variant == "ui"
  #define OutName "KAIRO-Setup-UI-Only"
  #define PathDesc ""
  #define UpdateDesc "Setup will update KAIRO UI, shaders, icons, and studio fonts in place while preserving your library, history, favorites, bookmarks, and preferences."
#else
  #define OutName "KAIRO-Setup"
  #define PathDesc "Add mpv, FFmpeg, yt-dlp, and Deno to your User PATH"
  #define UpdateDesc "Setup will update KAIRO, mpv, FFmpeg, yt-dlp, Deno, and studio fonts in place while preserving your library, history, favorites, bookmarks, and preferences."
#endif

#if Variant != "ui"
  #if !FileExists(StageDir + "\bin\vulkan-1.dll")
    #error Run tools/stage_windows_vulkan.py for this stage before building Full
  #endif
  #if !FileExists(StageDir + "\bin\VulkanRT-License.txt")
    #error The Vulkan loader redistribution license must accompany vulkan-1.dll
  #endif
  #if !FileExists(StageDir + "\bin\VulkanRT-Source.txt")
    #error Include the Vulkan loader source URL and verified archive checksum
  #endif
#endif

[Setup]
AppId={{8A048F03-1EB1-404F-82F2-DBD9A94A4395}
AppName=KAIRO Media Player
AppVersion={#KairoVersion}
#if Variant == "ui"
DisableDirPage=yes
AppVerName=KAIRO UI Only {#KairoVersion}
#else
AppVerName=KAIRO Full {#KairoVersion}
#endif
DisableWelcomePage=no
AppPublisher=KAIRO
VersionInfoVersion={#KairoVersion}.0
VersionInfoDescription=KAIRO Media Player Setup and Updater
VersionInfoProductName=KAIRO Media Player
VersionInfoProductVersion={#KairoVersion}
DefaultDirName={localappdata}\Programs\KAIRO
DefaultGroupName=KAIRO Media Player
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
UsePreviousAppDir=yes
UsePreviousTasks=yes
CloseApplications=yes
CloseApplicationsFilter=mpv.exe,kairo-tray.exe,kairo-sound.exe,kairo-drag.exe
ChangesEnvironment=yes
ChangesAssociations=yes
WizardStyle=modern
SetupIconFile={#StageDir}\config\kairo.ico
UninstallDisplayName=KAIRO Media Player
UninstallDisplayIcon={userappdata}\mpv\kairo.ico
Compression=lzma2/fast
SolidCompression=yes
OutputDir=..\dist
OutputBaseFilename={#OutName}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
#if Variant != "ui"
Name: "addpath"; Description: "{#PathDesc}"
#endif
Name: "installfonts"; Description: "Install KAIRO fonts for other Windows applications"
Name: "keepconf"; Description: "Keep existing mpv.conf and input.conf (recommended when updating)"
Name: "desktopicon"; Description: "Create a Desktop shortcut"
Name: "startmenuicon"; Description: "Create a Start Menu shortcut"
#if Variant != "ui"
Name: "defaultvideo"; Description: "Open Windows Default Apps after install to set KAIRO as default video/music player"; Flags: unchecked
#endif

[Dirs]
Name: "{userappdata}\mpv\screenshots"; Flags: uninsneveruninstall
Name: "{userappdata}\mpv\kairo-cache"; Flags: uninsneveruninstall

[Files]
Source: "{#StageDir}\config\kairo-modules\system\assets\apply-update.ps1"; DestDir: "{tmp}"; DestName: "kairo-optimize.ps1"; Flags: deleteafterinstall
#if Variant != "ui"
Source: "{#StageDir}\bin\*"; DestDir: "{app}\bin"; Flags: ignoreversion recursesubdirs createallsubdirs
#endif
Source: "{#StageDir}\config\scripts\*"; DestDir: "{userappdata}\mpv\scripts"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "{#StageDir}\config\kairo-modules\*"; DestDir: "{userappdata}\mpv\kairo-modules"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "{#StageDir}\config\kairo-shaders\*"; DestDir: "{userappdata}\mpv\kairo-shaders"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "{#StageDir}\config\fonts\*"; DestDir: "{userappdata}\mpv\fonts"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "{#StageDir}\config\kairo.ico"; DestDir: "{userappdata}\mpv"; Flags: ignoreversion uninsneveruninstall
Source: "{#StageDir}\config\kairo.png"; DestDir: "{userappdata}\mpv"; Flags: ignoreversion uninsneveruninstall
Source: "{#StageDir}\config\kairo.svg"; DestDir: "{userappdata}\mpv"; Flags: ignoreversion uninsneveruninstall
Source: "{#StageDir}\config\mpv.conf"; DestDir: "{userappdata}\mpv"; Flags: ignoreversion uninsneveruninstall; Check: ShouldOverwriteFile('mpv.conf')
Source: "{#StageDir}\config\input.conf"; DestDir: "{userappdata}\mpv"; Flags: ignoreversion uninsneveruninstall; Check: ShouldOverwriteFile('input.conf')
Source: "{#StageDir}\config\mpv.conf"; DestDir: "{userappdata}\mpv"; DestName: "mpv.conf.kairo-default"; Flags: ignoreversion uninsneveruninstall
Source: "{#StageDir}\config\input.conf"; DestDir: "{userappdata}\mpv"; DestName: "input.conf.kairo-default"; Flags: ignoreversion uninsneveruninstall
Source: "{#StageDir}\config\fonts\MPLUS1p-Light.ttf"; DestDir: "{userfonts}"; FontInstall: "M PLUS 1p Light"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\MPLUS1p-Regular.ttf"; DestDir: "{userfonts}"; FontInstall: "M PLUS 1p Regular"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\MPLUS1p-Thin.ttf"; DestDir: "{userfonts}"; FontInstall: "M PLUS 1p Thin"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\MPLUS1p-Medium.ttf"; DestDir: "{userfonts}"; FontInstall: "M PLUS 1p Medium"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\ZenKakuGothicNew-Black.ttf"; DestDir: "{userfonts}"; FontInstall: "Zen Kaku Gothic New Black"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\ZenKakuGothicNew-Bold.ttf"; DestDir: "{userfonts}"; FontInstall: "Zen Kaku Gothic New Bold"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\ZenKakuGothicNew-Light.ttf"; DestDir: "{userfonts}"; FontInstall: "Zen Kaku Gothic New Light"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\ZenKakuGothicNew-Medium.ttf"; DestDir: "{userfonts}"; FontInstall: "Zen Kaku Gothic New Medium"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\ZenKakuGothicNew-Regular.ttf"; DestDir: "{userfonts}"; FontInstall: "Zen Kaku Gothic New Regular"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DIN.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DIN-Bold.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN Bold"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DIN-Italic.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DINCondensed.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN Condensed"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DINCondensed-Bold.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN Condensed Bold"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DINExp.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN Exp"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DINExp-Bold.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN Exp Bold"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\D-DINExp-Italic.ttf"; DestDir: "{userfonts}"; FontInstall: "D-DIN Exp Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-Regular.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-Bold.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Bold"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-BoldItalic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Bold Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-Italic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-Light.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Light"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-LightItalic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Light Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-ExtraLight.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans ExtLt"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-ExtraLightItalic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans ExtLt Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-Medium.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Medm"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-MediumItalic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Medm Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-SemiBold.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans SmBld"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-SemiBoldItalic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans SmBld Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-Text.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Text"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-TextItalic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Text Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-Thin.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Thin"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts
Source: "{#StageDir}\config\fonts\IBMPlexSans-ThinItalic.ttf"; DestDir: "{userfonts}"; FontInstall: "IBM Plex Sans Thin Italic"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: installfonts

#if Variant == "ui"
[Icons]
Name: "{userprograms}\KAIRO Media Player"; Filename: "{code:PlayerPath}"; Parameters: "--config-dir=""{userappdata}\mpv"""; WorkingDir: "{code:PlayerFolder}"; IconFilename: "{userappdata}\mpv\kairo.ico"; Tasks: startmenuicon; Check: HasPlayer
Name: "{userdesktop}\KAIRO Media Player"; Filename: "{code:PlayerPath}"; Parameters: "--config-dir=""{userappdata}\mpv"""; WorkingDir: "{code:PlayerFolder}"; IconFilename: "{userappdata}\mpv\kairo.ico"; Tasks: desktopicon; Check: HasPlayer
[Run]
Filename: "{code:PlayerPath}"; Parameters: "--config-dir=""{userappdata}\mpv"""; WorkingDir: "{code:PlayerFolder}"; Description: "Launch KAIRO with the selected mpv"; Flags: nowait postinstall skipifsilent; Check: HasPlayer
#else
[Icons]
Name: "{userprograms}\KAIRO Media Player"; Filename: "{app}\bin\mpv.exe"; WorkingDir: "{app}\bin"; IconFilename: "{userappdata}\mpv\kairo.ico"; Tasks: startmenuicon
Name: "{userdesktop}\KAIRO Media Player"; Filename: "{app}\bin\mpv.exe"; WorkingDir: "{app}\bin"; IconFilename: "{userappdata}\mpv\kairo.ico"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Classes\KAIRO.Video"; ValueType: string; ValueName: ""; ValueData: "KAIRO Media File"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Video"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "KAIRO Media File"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Video\Application"; ValueType: string; ValueName: "ApplicationName"; ValueData: "KAIRO Media Player"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Video\Application"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Lightweight studio media player for mpv"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Video\Application"; ValueType: string; ValueName: "ApplicationIcon"; ValueData: "{userappdata}\mpv\kairo.ico,0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Video\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{userappdata}\mpv\kairo.ico,0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Video\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\mpv.exe"" -- ""%1"""; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Audio"; ValueType: string; ValueName: ""; ValueData: "KAIRO Audio File"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Audio"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "KAIRO Audio File"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Audio\Application"; ValueType: string; ValueName: "ApplicationName"; ValueData: "KAIRO Media Player"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Audio\Application"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Lightweight studio media player for mpv"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Audio\Application"; ValueType: string; ValueName: "ApplicationIcon"; ValueData: "{userappdata}\mpv\kairo.ico,0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Audio\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{userappdata}\mpv\kairo.ico,0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\KAIRO.Audio\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\mpv.exe"" -- ""%1"""; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Applications\mpv.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "KAIRO Media Player"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Applications\mpv.exe\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{userappdata}\mpv\kairo.ico,0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Applications\mpv.exe\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\bin\mpv.exe"" -- ""%1"""; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\.3g2\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.3gp2\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.3gpp\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.asf\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m1v\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m2t\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m2v\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mk3d\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mp2v\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mp4v\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mpe\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mpv2\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mts\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.ogm\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.vob\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.wm\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.aac\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.ac3\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.aif\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.aifc\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.aiff\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.alac\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.ape\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m4a\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.m4b\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mka\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mp2\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mpa\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.oga\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.ogg\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.opus\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.wav\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.weba\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.wma\OpenWithProgids"; ValueType: string; ValueName: "KAIRO.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "KAIRO Media Player"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Lightweight studio media player for mpv"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities"; ValueType: string; ValueName: "ApplicationIcon"; ValueData: "{userappdata}\mpv\kairo.ico,0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3g2"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3gp"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3gp2"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3gpp"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".asf"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".avi"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flv"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m1v"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2t"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2ts"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2v"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4v"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mk3d"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkv"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mov"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp2v"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp4"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp4v"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpe"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpeg"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpg"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpv2"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mts"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogm"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogv"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ts"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".vob"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".webm"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wm"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wmv"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aac"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ac3"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aif"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aifc"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aiff"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".alac"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ape"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flac"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4a"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4b"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mka"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp2"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp3"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpa"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".oga"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogg"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".opus"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wav"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".weba"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wma"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/3gpp"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/3gpp2"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/avi"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/mp4"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/mpeg"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/mpg"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/msvideo"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/quicktime"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/webm"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/x-matroska"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/x-mpeg"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/x-ms-asf"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/x-ms-wm"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/x-ms-wmv"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "video/x-msvideo"; ValueData: "KAIRO.Video"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/aac"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/aiff"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/flac"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/mp3"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/mp4"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/mpeg"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/ogg"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/opus"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/wav"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/webm"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/x-aiff"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/x-flac"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/x-matroska"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/x-ms-wma"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Clients\Media\KAIRO Media Player\Capabilities\MIMEAssociations"; ValueType: string; ValueName: "audio/x-wav"; ValueData: "KAIRO.Audio"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "KAIRO Media Player"; ValueData: "Software\Clients\Media\KAIRO Media Player\Capabilities"; Flags: uninsdeletevalue

[Run]
Filename: "ms-settings:defaultapps"; Flags: shellexec nowait skipifsilent; Tasks: defaultvideo
Filename: "{app}\bin\mpv.exe"; WorkingDir: "{app}\bin"; Description: "Launch KAIRO Media Player"; Flags: nowait postinstall skipifsilent
#endif

[UninstallDelete]
Type: files; Name: "{userstartup}\KAIRO - Tray.lnk"

[Code]
#if Variant == "ui"
var
  ToolsPage: TInputFileWizardPage;

function FindTool(Name: String): String;
var
  Previous: String;
begin
  Previous := GetPreviousData(Name, '');
  if FileExists(Previous) then
    Result := Previous
  else
    Result := FileSearch(Name, ExpandConstant('{localappdata}\Programs\KAIRO\bin;{commonpf64}\mpv;{localappdata}\Programs\mpv;{userappdata}\mpv;') + GetEnv('PATH'));
end;

function PlayerPath(Param: String): String;
begin
  Result := Trim(ToolsPage.Values[0]);
end;

function PlayerFolder(Param: String): String;
begin
  Result := ExtractFileDir(PlayerPath(''));
end;

function HasPlayer(): Boolean;
begin
  Result := FileExists(PlayerPath(''));
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  I: Integer;
  FileName, Expected: String;
begin
  Result := True;
  if CurPageID <> ToolsPage.ID then Exit;
  for I := 0 to 1 do
  begin
    FileName := Trim(ToolsPage.Values[I]);
    if I = 0 then Expected := 'mpv.exe' else Expected := 'ffmpeg.exe';
    if (FileName = '') and ((I = 1) or WizardSilent()) then Continue;
    if (not FileExists(FileName)) or (CompareText(ExtractFileName(FileName), Expected) <> 0) then
    begin
      SuppressibleMsgBox('Choose an existing ' + Expected + ' file.', mbError, MB_OK, IDOK);
      Result := False;
      Exit;
    end;
    ToolsPage.Values[I] := FileName;
  end;
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  SetPreviousData(PreviousDataKey, 'mpv.exe', PlayerPath(''));
  SetPreviousData(PreviousDataKey, 'ffmpeg.exe', ToolsPage.Values[1]);
end;
#endif
function IsExistingInstall(): Boolean;
var
  MpvDir: String;
begin
  MpvDir := ExpandConstant('{userappdata}\mpv');
  Result := FileExists(MpvDir + '\scripts\kairo.lua') or FileExists(MpvDir + '\kairo-runtime.json');
end;

procedure InitializeWizard();
begin
#if Variant == "ui"
  WizardForm.WelcomeLabel1.Caption := 'KAIRO UI Only';
  WizardForm.WelcomeLabel2.Caption := 'Use your own mpv installation. Setup adds the KAIRO interface, fonts and shaders to your Windows mpv profile.' + #13#10 + #13#10 +
    'Choose Full if you need mpv and the online tools. For a self-contained folder, download Portable.';
  ToolsPage := CreateInputFilePage(wpWelcome, 'Connect your player', 'Choose the programs KAIRO should use.',
    'KAIRO shortcuts use %APPDATA%\mpv even when your player has a portable profile. FFmpeg enables timeline previews and clip recording. For web videos, install yt-dlp and Deno separately.');
  ToolsPage.Add('Existing mpv.exe', 'mpv.exe|mpv.exe', '.exe');
  ToolsPage.Add('FFmpeg (optional)', 'ffmpeg.exe|ffmpeg.exe', '.exe');
  ToolsPage.Values[0] := ExpandConstant('{param:MPV|' + FindTool('mpv.exe') + '}');
  ToolsPage.Values[1] := ExpandConstant('{param:FFMPEG|' + FindTool('ffmpeg.exe') + '}');
  if HasPlayer() and (ToolsPage.Values[1]='') and FileExists(PlayerFolder('')+'\ffmpeg.exe') then
    ToolsPage.Values[1] := PlayerFolder('')+'\ffmpeg.exe';
#else
  WizardForm.WelcomeLabel1.Caption := 'KAIRO Full';
  WizardForm.WelcomeLabel2.Caption := 'Install the player, fonts and shaders together with FFmpeg for previews and recording, plus yt-dlp and Deno for online media.';
#endif
  if IsExistingInstall() then
    WizardForm.WelcomeLabel2.Caption := WizardForm.WelcomeLabel2.Caption + #13#10 + #13#10 + '{#UpdateDesc}';
end;

procedure CurPageChanged(CurPageID: Integer);
var
  I: Integer;
begin
  if (CurPageID = wpSelectTasks) and IsExistingInstall() then
  begin
    for I := 0 to WizardForm.TasksList.Items.Count - 1 do
    begin
      if Pos('Keep existing mpv.conf', WizardForm.TasksList.ItemCaption[I]) > 0 then
        WizardForm.TasksList.Checked[I] := True;
    end;
  end;
end;

function ShouldOverwriteFile(FileName: String): Boolean;
var
  TargetPath: String;
begin
  TargetPath := ExpandConstant('{userappdata}\mpv\') + FileName;
  if (WizardSilent() or WizardIsTaskSelected('keepconf')) and FileExists(TargetPath) then
    Result := False
  else
    Result := True;
end;

function EscapeJsonPath(S: String): String;
begin
  Result := S;
  StringChangeEx(Result, '\', '\\', True);
  StringChangeEx(Result, '"', '\"', True);
end;

procedure UpdateUserPath(AddEntry: Boolean);
var
  BinDir, NormTarget, OrigPath, NewPath, Part, NormPart: String;
  P: Integer;
  Found: Boolean;
begin
  BinDir := RemoveBackslashUnlessRoot(ExpandConstant('{app}\bin'));
  NormTarget := Lowercase(BinDir);
  if not RegQueryStringValue(HKEY_CURRENT_USER, 'Environment', 'Path', OrigPath) then
    OrigPath := '';
  NewPath := '';
  Found := False;
  while OrigPath <> '' do
  begin
    P := Pos(';', OrigPath);
    if P > 0 then
    begin
      Part := Trim(Copy(OrigPath, 1, P - 1));
      Delete(OrigPath, 1, P);
    end
    else
    begin
      Part := Trim(OrigPath);
      OrigPath := '';
    end;
    if Part <> '' then
    begin
      NormPart := Lowercase(RemoveBackslashUnlessRoot(Part));
      if NormPart = NormTarget then
      begin
        Found := True;
        if AddEntry then
        begin
          if NewPath <> '' then NewPath := NewPath + ';';
          NewPath := NewPath + BinDir;
        end;
      end
      else
      begin
        if NewPath <> '' then NewPath := NewPath + ';';
        NewPath := NewPath + Part;
      end;
    end;
  end;
  if AddEntry and (not Found) then
  begin
    if NewPath <> '' then NewPath := BinDir + ';' + NewPath
    else NewPath := BinDir;
  end;
  RegWriteExpandStringValue(HKEY_CURRENT_USER, 'Environment', 'Path', NewPath);
end;

procedure RetireAtlas(Name, Digest: String);
var
  FileName: String;
begin
  FileName := ExpandConstant('{userappdata}\mpv\kairo-modules\system\assets\') + Name;
  try
    if FileExists(FileName) and (CompareText(GetSHA256OfFile(FileName), Digest) = 0) then
      DeleteFile(FileName);
  except
    Log('Skipped obsolete atlas cleanup: ' + Name);
  end;
end;

procedure RetireLegacyEntry;
var
  Key, Title, Version, Location: String;
begin
  Key := 'Software\Microsoft\Windows\CurrentVersion\Uninstall\KAIROMediaPlayer';
  if RegQueryStringValue(HKCU, Key, 'DisplayName', Title) and
     RegQueryStringValue(HKCU, Key, 'DisplayVersion', Version) and
     RegQueryStringValue(HKCU, Key, 'InstallLocation', Location) and
     (Title = 'KAIRO Media Player') and (Version = '0.6.5 (R6.5 Studio)') and
     (CompareText(AddBackslash(Location), AddBackslash(ExpandConstant('{app}'))) = 0) then
    RegDeleteKeyIncludingSubkeys(HKCU, Key);
end;

procedure OptimizeInstall;
var
  Args: String;
  Code: Integer;
begin
  Args := ExpandConstant('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{tmp}\kairo-optimize.ps1" -Optimize -ConfigDir "{userappdata}\mpv"');
#if Variant != "ui"
  Args := Args + ExpandConstant(' -BundledBin "{app}\bin"');
#endif
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Args, '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
    Log('Optional KAIRO disk optimization was skipped.');
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  RuntimePath, MpvExe, FfmpegExe, Json: String;
begin
  if CurStep = ssDone then
  begin
#if Variant != "ui"
    RetireLegacyEntry;
#endif
    RetireAtlas('control-gold-v1.bgra', '462c443cefa0e73863b5eeb493f039161225074ae4651c7b8e04921d62b4011f');
    RetireAtlas('navigation-gold-v1.bgra', 'eb98362f1855a422b14b258226b7f0d77a78125da0d0a86d28a5017b6b27fb31');
    RetireAtlas('sharing-gold-v1.bgra', '093ae8eef6868e96b5df5b90b5d50ec3ed782e819595b06eedeae5262652271b');
  end;
  if CurStep = ssPostInstall then
  begin
    OptimizeInstall;
    RuntimePath := ExpandConstant('{userappdata}\mpv\kairo-runtime.json');
#if Variant == "ui"
    Json := '{"version":"{#KairoVersion}","variant":"ui"';
    if HasPlayer() then Json := Json + ',"mpv":"' + EscapeJsonPath(PlayerPath('')) + '"';
    if FileExists(ToolsPage.Values[1]) then Json := Json + ',"ffmpeg":"' + EscapeJsonPath(ToolsPage.Values[1]) + '"';
    SaveStringToFile(RuntimePath, UTF8Encode(Json + '}'), False);
#else
    MpvExe := ExpandConstant('{app}\bin\mpv.exe');
    FfmpegExe := ExpandConstant('{app}\bin\ffmpeg.exe');
    Json := '{"version":"{#KairoVersion}","variant":"full","mpv":"' + EscapeJsonPath(MpvExe) + '","ffmpeg":"' + EscapeJsonPath(FfmpegExe) + '"}';
    SaveStringToFile(RuntimePath, UTF8Encode(Json), False);
    if WizardIsTaskSelected('addpath') then
      UpdateUserPath(True);
#endif
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
#if Variant != "ui"
  if CurUninstallStep = usPostUninstall then
    UpdateUserPath(False);
#endif
end;
