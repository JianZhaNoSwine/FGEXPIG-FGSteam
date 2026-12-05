; FGSteam Windows installer (NSIS).
; Values are injected by build_installer.ps1 via /D defines.
!define APP_NAME "FGSteam"
!ifndef APP_VERSION
  !define APP_VERSION "FGSteam V4.261.205"
!endif
!ifndef APP_INTERNAL
  !define APP_INTERNAL "20261205121541"
!endif
!ifndef SOURCE_DIR
  !define SOURCE_DIR "C:\Users\Hachi\Documents\fgexpig\app\dev\build\windows\x64\runner\Release"
!endif
!ifndef OUTPUT_FILE
  !define OUTPUT_FILE "C:\Users\Hachi\Documents\fgexpig\app\dev\installer\latest.exe"
!endif
!define APP_ICON "C:\Users\Hachi\Documents\fgexpig\app\windows\runner\resources\app_icon.ico"

Name "${APP_VERSION}"
OutFile "${OUTPUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\FGSteam"
InstallDirRegKey HKCU "Software\FGEXPIG\FGSteam" "InstallDir"
RequestExecutionLevel user
Icon "${APP_ICON}"
UninstallIcon "${APP_ICON}"
SetCompressor /SOLID lzma
ShowInstDetails nevershow
ShowUninstDetails nevershow
SilentInstall normal
SilentUninstall normal

VIProductVersion "4.261.205.0"
VIAddVersionKey "ProductName" "FGSteam"
VIAddVersionKey "ProductVersion" "${APP_VERSION}"
VIAddVersionKey "FileVersion" "${APP_INTERNAL}"
VIAddVersionKey "InternalVersion" "${APP_INTERNAL}"
VIAddVersionKey "FileDescription" "FGSteam Windows installer"
VIAddVersionKey "CompanyName" "FGEXPIG"
VIAddVersionKey "LegalCopyright" "FGEXPIG"

Section "Install"
  SetOutPath "$INSTDIR"
  ; Close the running app before overwriting files during auto-update.
  nsExec::ExecToStack 'taskkill /IM fgsteam.exe /F'
  File /r "${SOURCE_DIR}\*.*"
  ; Embed the internal version for local verification.
  FileOpen $0 "$INSTDIR\internal-version.txt" w
  FileWrite $0 "${APP_INTERNAL}"
  FileClose $0
  WriteRegStr HKCU "Software\FGEXPIG\FGSteam" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\FGEXPIG\FGSteam" "InternalVersion" "${APP_INTERNAL}"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateDirectory "$SMPROGRAMS\FGSteam"
  CreateShortcut "$SMPROGRAMS\FGSteam\FGSteam.lnk" "$INSTDIR\fgsteam.exe" "" "$INSTDIR\fgsteam.exe" 0
  CreateShortcut "$DESKTOP\FGSteam.lnk" "$INSTDIR\fgsteam.exe" "" "$INSTDIR\fgsteam.exe" 0
  ; Both manual and silent installs relaunch the client automatically.
  Exec '"$INSTDIR\fgsteam.exe"'
SectionEnd

Section "Uninstall"
  Delete "$INSTDIR\uninstall.exe"
  Delete "$INSTDIR\internal-version.txt"
  RMDir /r "$INSTDIR"
  Delete "$DESKTOP\FGSteam.lnk"
  RMDir /r "$SMPROGRAMS\FGSteam"
  DeleteRegKey HKCU "Software\FGEXPIG\FGSteam"
SectionEnd
