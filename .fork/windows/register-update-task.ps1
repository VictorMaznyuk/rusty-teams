<#
.SYNOPSIS
  Реєструє в Планувальнику завдань Windows «Rusty Teams update»: update-rusty-teams.ps1 щодня о 08:00
  (збірка на ПК, desktop-build.sh, стартує о 05:30) і при вході в Windows. Без прав адміністратора, від поточного користувача.
  Пропущений запуск (ПК був вимкнений) виконується, щойно ПК увімкнено.

  Запуск (PowerShell на Windows):
    powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\RustyTeamsLinks\register-update-task.ps1"
  Прибрати:  Unregister-ScheduledTask -TaskName 'Rusty Teams update' -Confirm:$false
  Перевірити: Get-ScheduledTaskInfo -TaskName 'Rusty Teams update'   (LastTaskResult 0 — успіх)
#>
param([string]$At = '08:00')

$ErrorActionPreference = 'Stop'
$script = Join-Path $env:LOCALAPPDATA 'RustyTeamsLinks\update-rusty-teams.ps1'
if (-not (Test-Path $script)) { throw "Немає $script" }

$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`" -Quiet"
$triggers = @(
    (New-ScheduledTaskTrigger -Daily -At $At),
    (New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME")
)
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

Register-ScheduledTask -TaskName 'Rusty Teams update' -Action $action -Trigger $triggers -Settings $settings `
    -Principal $principal -Description 'Ставить останній реліз форку VictorMaznyuk/rusty-teams (update-rusty-teams.ps1)' -Force | Out-Null
Write-Host "Завдання «Rusty Teams update» зареєстровано: щодня о $At і при вході в Windows."
