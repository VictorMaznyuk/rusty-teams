<#
.SYNOPSIS
  Обробник Teams-посилань для Rusty Teams.

.DESCRIPTION
  Приймає будь-яке з посилань:
    • msteams:/l/message/<conversationId>/<messageId>?...      (так браузер викликає застосунок)
    • https://teams.microsoft.com/dl/launcher/launcher.html?url=%2F_%23%2Fl%2F...
    • https://teams.microsoft.com/l/message|chat|channel|team/...
    • https://teams.microsoft.com/l/meetup-join/...  та  https://teams.microsoft.com/meet/<код>
  і відкриває відповідну сесію в Rusty Teams:
    • чат/канал  -> rusty-teams.exe --open-conversation <conversationId>
    • зустріч    -> rusty-teams.exe --join <https-посилання>

  Обмеження Rusty Teams v0.5–0.6: прапорець --open-conversation спрацьовує лише під час
  холодного старту. Якщо застосунок уже запущено, друга копія лише виводить вікно на передній
  план. Тому для чату при запущеному застосунку скрипт (за налаштуванням WhenRunning):
    Ask       — питає: перезапустити й відкрити чат / просто показати вікно (типово);
    Restart   — одразу перезапускає (нова копія чекає завершення старої через RUSTY_TEAMS_RELAUNCH);
    FocusOnly — лише показує вікно.
  Посилання на зустрічі (--join) передаються в уже запущений застосунок без перезапуску.
#>
param([Parameter(Position = 0)][string]$Link = '')

$ErrorActionPreference = 'Stop'
$Root   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Log    = Join-Path $Root 'handler.log'
$Config = Join-Path $Root 'config.json'

$cfg = @{
    ExePath     = 'C:\Users\Public\rusty-teams-v0.5.0-windows-amd64.exe'
    WhenRunning = 'Ask'          # Ask | Restart | FocusOnly
    OpenLink    = $false         # true — збірка підтримує --open-link (перехід саме до повідомлення)
    TeamsHost   = 'https://teams.microsoft.com'
}
if (Test-Path $Config) {
    (Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json).psobject.Properties |
        ForEach-Object { $cfg[$_.Name] = $_.Value }
}

function Write-Log([string]$Message) {
    try {
        if ((Test-Path $Log) -and (Get-Item $Log).Length -gt 1MB) { Remove-Item $Log -Force }
        "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Message" | Add-Content -Path $Log -Encoding UTF8
    } catch { }
}

# --- Розбір посилання ---------------------------------------------------------------

# Повертає шлях Teams виду "/l/message/19%3A...%40unq.gbl.spaces/123?context=..." (одноразово закодований)
function Get-TeamsPath([string]$Raw) {
    $s = $Raw.Trim().Trim('"')

    # Launcher: справжнє посилання лежить у параметрі url (закодоване ще раз)
    if ($s -match '[?&]url=([^&]+)') {
        $s = [uri]::UnescapeDataString($Matches[1])
    }

    # Відрізаємо схему/хост/"/_#": msteams:/l/..., msteams:///l/..., https://host/_#/l/...
    foreach ($marker in '/l/', '/meet/') {
        $i = $s.IndexOf($marker, [StringComparison]::OrdinalIgnoreCase)
        if ($i -ge 0) { return $s.Substring($i) }
    }
    return $null
}

function Get-Target([string]$Raw) {
    $path = Get-TeamsPath $Raw
    if (-not $path) { return @{ Kind = 'Unknown' } }

    if ($path -match '^/l/meetup-join/' -or $path -match '^/meet/') {
        return @{ Kind = 'Meeting'; Url = $cfg.TeamsHost + $path }
    }

    # /l/<kind>/<conversationId>/...
    if ($path -match '^/l/(message|chat|channel|team)/([^/?#]+)') {
        $id = [uri]::UnescapeDataString($Matches[2])
        # Ідентифікатори розмов Teams: 19:...@thread.v2, 19:..._...@unq.gbl.spaces, 48:notes тощо
        if ($id -match '^\d+:\S+$') {
            return @{ Kind = 'Conversation'; Id = $id }
        }
    }
    return @{ Kind = 'Unknown'; Path = $path }
}

# --- Запуск Rusty Teams -------------------------------------------------------------

$Exe = [string]$cfg.ExePath

function Get-RustyProcess {
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        ($_.Path -and $_.Path -ieq $Exe) -or $_.ProcessName -like 'rusty-teams*'
    }
}

function Start-Rusty([string[]]$Arguments, [int]$RelaunchAfterPid = 0) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.WorkingDirectory = Split-Path -Parent $Exe
    $psi.UseShellExecute = $false
    # Правила CommandLineToArgvW: лапки всередині аргументу екрануються як \"
    $psi.Arguments = ($Arguments | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' '
    if ($RelaunchAfterPid -gt 0) {
        # Той самий механізм, що й у самооновлення: нова копія чекає, доки стара завершиться
        $psi.EnvironmentVariables['RUSTY_TEAMS_RELAUNCH'] = "$RelaunchAfterPid"
    }
    [void][System.Diagnostics.Process]::Start($psi)
    Write-Log "start: $($psi.Arguments) relaunchAfter=$RelaunchAfterPid"
}

function Confirm-Restart {
    Add-Type -AssemblyName System.Windows.Forms
    $text = "Rusty Teams уже запущено.`n`n" +
            "Так — перезапустити застосунок і одразу відкрити потрібний чат.`n" +
            "Ні — лише показати вікно (чат доведеться знайти вручну).`n`n" +
            "Увага: перезапуск перерве активний дзвінок."
    $answer = [System.Windows.Forms.MessageBox]::Show(
        $text, 'Відкрити чат у Rusty Teams',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question,
        [System.Windows.Forms.MessageBoxDefaultButton]::Button1,
        [System.Windows.Forms.MessageBoxOptions]::DefaultDesktopOnly)
    return $answer -eq [System.Windows.Forms.DialogResult]::Yes
}

# --- Головна логіка -----------------------------------------------------------------

try {
    Write-Log "link: $Link"
    if (-not (Test-Path $Exe)) { throw "Не знайдено $Exe — перевірте ExePath у config.json" }

    $target  = Get-Target $Link
    $running = @(Get-RustyProcess)
    Write-Log "target: $($target.Kind) $($target.Id)$($target.Url)  running=$($running.Count)"

    switch ($target.Kind) {
        'Meeting' {
            # --join пересилається в запущену копію через named pipe — перезапуск не потрібен
            Start-Rusty @('--join', $target.Url)
        }
        'Conversation' {
            # Збірка з --open-link (форк, MD-534): посилання на повідомлення відкриває саме повідомлення,
            # а запущена копія приймає його через named pipe — без перезапуску й без діалогу.
            if ($cfg.OpenLink -and ((Get-TeamsPath $Link) -match '^/l/message/')) {
                Start-Rusty @('--open-link', $Link.Trim().Trim('"'))
                break
            }
            if ($running.Count -eq 0) {
                Start-Rusty @('--open-conversation', $target.Id)
                break
            }
            $mode = [string]$cfg.WhenRunning
            $restart = ($mode -eq 'Restart') -or ($mode -eq 'Ask' -and (Confirm-Restart))
            if ($restart) {
                $primary = $running | Sort-Object StartTime | Select-Object -First 1
                Start-Rusty @('--open-conversation', $target.Id) -RelaunchAfterPid $primary.Id
                Start-Sleep -Milliseconds 400
                $running | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
            } else {
                Start-Rusty @()   # друга копія лише виводить вікно наперед
            }
        }
        default {
            Start-Rusty @()
        }
    }
} catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Rusty Teams — обробник посилань')
    } catch { }
    exit 1
}
