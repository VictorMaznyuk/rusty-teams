<#
.SYNOPSIS
  Розгортає на Windows обидва завдання оновлення Rusty Teams зі збірок форку VictorMaznyuk/rusty-teams:
    «Rusty Teams build»  — щодня о 05:30 збірка у WSL і реліз у форку (register-build-task.ps1);
    «Rusty Teams update» — щодня о 08:00 і при вході в Windows ставить останній реліз (update-rusty-teams.ps1).
  і обробник посилань msteams: (open-teams-link.vbs/.ps1, register-link-handler.ps1).
  Бере файли з теки, де лежить сам скрипт (.fork\windows у локальній копії репозиторію після git pull), або, якщо
  їх там немає, з гілки local на GitHub; кладе їх у %LOCALAPPDATA%\RustyTeamsLinks і реєструє завдання.
  Без прав адміністратора. Повторний запуск оновлює файли й завдання; config.json і журнали не чіпає.

  З локальної копії (WSL-шлях або клон на Windows):
    powershell -ExecutionPolicy Bypass -File \\wsl.localhost\Ubuntu\home\victorm\dev\rusty-teams-desk\.fork\windows\install-jobs.ps1

  Запуск (PowerShell на Windows):
    powershell -ExecutionPolicy Bypass -File install-jobs.ps1
  або одним рядком з GitHub:
    powershell -ExecutionPolicy Bypass -Command "iwr https://raw.githubusercontent.com/VictorMaznyuk/rusty-teams/local/.fork/windows/install-jobs.ps1 -OutFile $env:TEMP\install-jobs.ps1; & $env:TEMP\install-jobs.ps1"

  -NoBuild        лише завдання встановлення (без збірки у WSL, наприклад на іншому ПК)
  -NoLinks        не реєструвати обробник посилань msteams:
  -RunNow         одразу запустити встановлення останнього релізу
  -Distro/-LinuxUser  дистрибутив WSL і користувач, у якого лежить ~/.local/bin/rusty-teams-desktop-build
#>
param([switch]$NoBuild, [switch]$NoLinks, [switch]$RunNow, [string]$Distro = 'Ubuntu', [string]$LinuxUser = 'victorm',
      [string]$BuildAt = '05:30', [string]$UpdateAt = '08:00')

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root = Join-Path $env:LOCALAPPDATA 'RustyTeamsLinks'
$Raw  = 'https://raw.githubusercontent.com/VictorMaznyuk/rusty-teams/local/.fork/windows'
$Files = @('update-rusty-teams.ps1', 'register-update-task.ps1', 'register-build-task.ps1',
           'register-link-handler.ps1', 'open-teams-link.ps1', 'open-teams-link.vbs', 'config.example.json')
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Local = $Here -and (Test-Path (Join-Path $Here 'update-rusty-teams.ps1'))
Write-Host ("джерело: " + $(if ($Local) { $Here } else { $Raw }))

New-Item -ItemType Directory -Force $Root | Out-Null
$backup = Join-Path $Root 'backup'
New-Item -ItemType Directory -Force $backup | Out-Null
foreach ($f in $Files) {
    $dest = Join-Path $Root $f
    if ((Test-Path $dest) -and $f -ne 'config.example.json') {
        Copy-Item $dest (Join-Path $backup "$f.bak-$(Get-Date -Format 'yyyyMMddHHmmss')")
    }
    if ($Local) { Copy-Item -Force (Join-Path $Here $f) $dest }
    else { Invoke-WebRequest "$Raw/$f" -OutFile $dest -UseBasicParsing -Headers @{ 'User-Agent' = 'rusty-teams-install-jobs' } }
    Write-Host "файл: $dest"
}

$config = Join-Path $Root 'config.json'
if (-not (Test-Path $config)) {
    # Перше розгортання: ExePath заповнить перше встановлення релізу.
    Copy-Item (Join-Path $Root 'config.example.json') $config
    Write-Host "створено: $config"
}

& (Join-Path $Root 'register-update-task.ps1') -At $UpdateAt
if (-not $NoBuild) {
    $wrapper = "/home/$LinuxUser/.local/bin/rusty-teams-desktop-build"
    & wsl.exe -d $Distro -u $LinuxUser -- test -x $wrapper
    if ($LASTEXITCODE -ne 0) {
        Write-Warning "У WSL ($Distro, $LinuxUser) немає $wrapper; завдання збірки все одно зареєстровано. Див. .fork/README.md."
    }
    & (Join-Path $Root 'register-build-task.ps1') -At $BuildAt -Distro $Distro -LinuxUser $LinuxUser
}

if (-not $NoLinks) { & (Join-Path $Root 'register-link-handler.ps1') -Root $Root }

Get-ScheduledTask -TaskName 'Rusty Teams *' | ForEach-Object {
    $when = ($_.Triggers | ForEach-Object { if ($_.StartBoundary) { ([datetime]$_.StartBoundary).ToString('HH:mm') } else { 'вхід у Windows' } }) -join ', '
    Write-Host ("{0}: {1}, {2}" -f $_.TaskName, $_.State, $when)
}
if ($RunNow) { Start-ScheduledTask -TaskName 'Rusty Teams update'; Write-Host 'Встановлення запущено; журнал: ' (Join-Path $Root 'update.log') }
