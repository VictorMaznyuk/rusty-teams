<#
.SYNOPSIS
  Реєструє Rusty Teams обробником посилань msteams: для поточного користувача (HKCU, без прав адміністратора):
  браузер, що відкриває посилання Teams, передає його в open-teams-link.vbs → open-teams-link.ps1 → Rusty Teams.
  Попереднє значення ключа зберігається в backup\msteams-<час>.reg.

  Запуск:  powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\RustyTeamsLinks\register-link-handler.ps1"
  Прибрати: Remove-Item HKCU:\Software\Classes\msteams -Recurse   (або імпортувати збережений .reg)
#>
param([string]$Root = (Join-Path $env:LOCALAPPDATA 'RustyTeamsLinks'))

$ErrorActionPreference = 'Stop'
$vbs = Join-Path $Root 'open-teams-link.vbs'
if (-not (Test-Path $vbs)) { throw "Немає $vbs" }
$key = 'HKCU:\Software\Classes\msteams'

if (Test-Path $key) {
    New-Item -ItemType Directory -Force (Join-Path $Root 'backup') | Out-Null
    $saved = Join-Path $Root "backup\msteams-$(Get-Date -Format 'yyyyMMddHHmmss').reg"
    & reg.exe export 'HKCU\Software\Classes\msteams' $saved /y | Out-Null
}

$cfg = Get-Content (Join-Path $Root 'config.json') -Raw -Encoding UTF8 -ErrorAction SilentlyContinue | ConvertFrom-Json
New-Item -Force $key | Out-Null
Set-ItemProperty $key '(default)' 'URL:msteams (Rusty Teams)'
Set-ItemProperty $key 'URL Protocol' ''
if ($cfg -and $cfg.ExePath) {
    New-Item -Force "$key\DefaultIcon" | Out-Null
    Set-ItemProperty "$key\DefaultIcon" '(default)' "`"$($cfg.ExePath)`",0"
}
New-Item -Force "$key\shell\open\command" | Out-Null
Set-ItemProperty "$key\shell\open\command" '(default)' "`"$env:WINDIR\System32\wscript.exe`" //B //NoLogo `"$vbs`" `"%1`""
Write-Host "msteams: → $vbs"
