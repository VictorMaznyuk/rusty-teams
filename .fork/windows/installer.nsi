; Rusty Teams installer for the fork's builds (local-<date>-<sha>): per user, no admin rights.
; Always installs to the same file, %LOCALAPPDATA%\Programs\Rusty Teams\rusty-teams.exe, so the
; Teams link handler, shortcuts, the taskbar pin and Windows settings kept per program keep working
; across updates. A running Rusty Teams keeps running: its file is renamed aside (Windows allows that)
; and the new one starts with the next launch; the renamed file goes at the next install.
; Built by .fork/desktop-build.sh:  makensis -DVERSION=<tag> -DEXE=<teams.exe> -DICON=<ico> -DOUTFILE=<setup.exe>
; Silent install (update-rusty-teams.ps1):  rusty-teams-setup.exe /S

Unicode true
!include "LogicLib.nsh"

!ifndef VERSION
  !error "makensis -DVERSION=<release tag>"
!endif
!define APP "Rusty Teams"
!define EXENAME "rusty-teams.exe"
!define UNINSTKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\RustyTeamsLocal"

Name "${APP} ${VERSION}"
OutFile "${OUTFILE}"
Icon "${ICON}"
UninstallIcon "${ICON}"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Rusty Teams"
ShowInstDetails show
SetCompressor /SOLID lzma

Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

Section "Install"
  SetOutPath "$INSTDIR"
  ; Files renamed aside by earlier installs: gone unless that Rusty Teams still runs.
  Delete "$INSTDIR\rusty-teams.old-*.exe"
  ${If} ${FileExists} "$INSTDIR\${EXENAME}"
    System::Call "kernel32::GetTickCount() i .r0"
    Rename "$INSTDIR\${EXENAME}" "$INSTDIR\rusty-teams.old-$0.exe"
    ${If} ${FileExists} "$INSTDIR\${EXENAME}"
      DetailPrint "Cannot replace $INSTDIR\${EXENAME}"
      SetErrorLevel 2
      Abort
    ${EndIf}
  ${EndIf}
  File "/oname=${EXENAME}" "${EXE}"
  FileOpen $1 "$INSTDIR\version.txt" w
  FileWrite $1 "${VERSION}"
  FileClose $1
  WriteUninstaller "$INSTDIR\uninstall.exe"

  CreateShortcut "$SMPROGRAMS\${APP}.lnk" "$INSTDIR\${EXENAME}" "" "$INSTDIR\${EXENAME}" 0

  WriteRegStr HKCU "${UNINSTKEY}" "DisplayName" "${APP}"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTKEY}" "Publisher" "VictorMaznyuk/rusty-teams (local build)"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayIcon" "$INSTDIR\${EXENAME},0"
  WriteRegStr HKCU "${UNINSTKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTKEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${UNINSTKEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINSTKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTKEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  Delete "$INSTDIR\${EXENAME}"
  Delete "$INSTDIR\rusty-teams.old-*.exe"
  Delete "$INSTDIR\version.txt"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${APP}.lnk"
  DeleteRegKey HKCU "${UNINSTKEY}"
SectionEnd
