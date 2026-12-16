<#
.SYNOPSIS
  Реєструє в Планувальнику завдань Windows «Rusty Teams build»: щоденна збірка Rusty Teams у WSL
  (~/.local/bin/rusty-teams-desktop-build → .fork/desktop-build.sh) о 05:30, щоб реліз був готовий до
  встановлення о 08:00 (завдання «Rusty Teams update»). Без прав адміністратора, від поточного користувача.
  Пропущений запуск (ПК був вимкнений) виконується, щойно ПК увімкнено.

  Запуск (PowerShell на Windows):
    powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\RustyTeamsLinks\register-build-task.ps1"
  Прибрати:   Unregister-ScheduledTask -TaskName 'Rusty Teams build' -Confirm:$false
  Перевірити: Get-ScheduledTaskInfo -TaskName 'Rusty Teams build'   (LastTaskResult 0 — успіх)
  Журнал збірки: \\wsl.localhost\Ubuntu\home\<user>\.local\state\rusty-teams-desktop-build\latest.log
#>
param([string]$At = '05:30', [string]$Distro = 'Ubuntu', [string]$LinuxUser = 'victorm')

$ErrorActionPreference = 'Stop'
$action = New-ScheduledTaskAction -Execute 'wsl.exe' `
    -Argument "-d $Distro -u $LinuxUser -- /home/$LinuxUser/.local/bin/rusty-teams-desktop-build"
$trigger = New-ScheduledTaskTrigger -Daily -At $At
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

Register-ScheduledTask -TaskName 'Rusty Teams build' -Action $action -Trigger $trigger -Settings $settings `
    -Principal $principal -Description 'Щоденна збірка Rusty Teams у WSL і реліз у форку VictorMaznyuk/rusty-teams' -Force | Out-Null
Write-Host "Завдання «Rusty Teams build» зареєстровано: щодня о $At."
