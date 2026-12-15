<#
.SYNOPSIS
  Ставить останню збірку форку VictorMaznyuk/rusty-teams (гілка local = апстрім + латки), MD-539.

.DESCRIPTION
  Бере останній реліз форку (тег local-<дата>-<sha>), звіряє SHA-256 з даними релізу, кладе .exe у
  C:\Users\Public поряд зі старими, перемикає ExePath у config.json обробника посилань і обидва ярлики.
  Запущений Rusty Teams не зупиняє: нова збірка стартує з наступного запуску. Стара лишається для відкату
  (ExePath у config.json), зберігаються три останні.
  Кожен результат іде в update.log і, крім «уже стоїть остання», у сповіщення Windows:
    - встановлено нову збірку (і чи треба перезапустити Rusty Teams);
    - останній запуск Local sync у форку впав (одразу, з посиланням на запуск або issue);
    - останній реліз старший за $StaleDays днів — щоденна збірка форку застрягла (найчастіше латка
      конфліктує з апстрімом; issue «local sync: …» у форку);
    - помилка.
  Запуск вручну:  powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\RustyTeamsLinks\update-rusty-teams.ps1"
  За розкладом: register-update-task.ps1 (щодня о 09:00 і при вході в Windows).
  Джерело: .fork/windows/update-rusty-teams.ps1 у гілці local форку.
#>
param([switch]$Force, [switch]$Quiet, [int]$StaleDays = 3)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Config  = Join-Path $Root 'config.json'
$Log     = Join-Path $Root 'update.log'
$Repo    = 'VictorMaznyuk/rusty-teams'
$Dir     = 'C:\Users\Public'
$Headers = @{ 'User-Agent' = 'rusty-teams-local-updater'; 'Accept' = 'application/vnd.github+json' }

function Write-Log([string]$Message) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Message" | Add-Content -Path $Log -Encoding UTF8
    if (-not $Quiet) { Write-Host $Message }
}

# Сповіщення Windows через WinRT (Windows PowerShell 5.1, без модулів). Не вдалося — лише запис у журнал.
function Show-Toast([string]$Title, [string]$Text) {
    try {
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $esc = { param($s) [Security.SecurityElement]::Escape($s) }
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$(& $esc $Title)</text><text>$(& $esc $Text)</text></binding></visual></toast>")
        $app = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($app).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
    } catch {
        Write-Log "сповіщення не показано: $($_.Exception.Message)"
    }
}

try {
    # Щоденна збірка впала: сказати одразу, з посиланням на запуск і, якщо є, на issue з причиною.
    $runs = Invoke-RestMethod "https://api.github.com/repos/$Repo/actions/workflows/local-sync.yml/runs?per_page=1&status=completed" -Headers $Headers
    $run = @($runs.workflow_runs)[0]
    if ($run -and $run.conclusion -eq 'failure') {
        $issue = @(Invoke-RestMethod "https://api.github.com/repos/$Repo/issues?state=open&per_page=20" -Headers $Headers |
            Where-Object { $_.title -like 'local sync:*' }) | Select-Object -First 1
        $where = if ($issue) { "$($issue.title) — $($issue.html_url)" } else { $run.html_url }
        $when = ([datetime]$run.created_at).ToLocalTime().ToString('dd.MM HH:mm')
        Write-Log "УВАГА: щоденна збірка форку впала $when. $where"
        Show-Toast 'Rusty Teams: щоденна збірка впала' "Запуск $when не дав нового релізу; лишається попередня збірка. $where"
    }

    $release = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers $Headers
    $age = [int]((Get-Date).ToUniversalTime() - ([datetime]$release.published_at).ToUniversalTime()).TotalDays
    if ($age -gt $StaleDays) {
        $issues = @(Invoke-RestMethod "https://api.github.com/repos/$Repo/issues?state=open&per_page=20" -Headers $Headers |
            Where-Object { $_.title -like 'local sync:*' })
        $why = if ($issues.Count) { "Причина: $($issues[0].title) — $($issues[0].html_url)" } else { "Перевірте Actions → Local sync у форку $Repo." }
        Write-Log "УВАГА: останній реліз $($release.tag_name) старший за $StaleDays дн. ($age). $why"
        Show-Toast 'Rusty Teams: збірка не оновлюється' "Останній реліз $($release.tag_name) — $age дн. тому. $why"
    }

    $asset = $release.assets | Where-Object { $_.name -like 'rusty-teams-local-*-windows-amd64.exe' } | Select-Object -First 1
    if (-not $asset) { throw "У релізі $($release.tag_name) немає Windows-збірки" }
    $dest = Join-Path $Dir $asset.name
    $cfg = Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json

    if (-not $Force -and $cfg.ExePath -ieq $dest -and (Test-Path $dest)) {
        Write-Log "Уже стоїть остання збірка: $($release.tag_name)"
        exit 0
    }

    $want = ([string]$asset.digest) -replace '^sha256:', ''
    if (-not $want) {
        $sumAsset = $release.assets | Where-Object { $_.name -eq "$($asset.name).sha256" } | Select-Object -First 1
        if (-not $sumAsset) { throw "Немає SHA-256 для $($asset.name)" }
        $want = ((Invoke-WebRequest $sumAsset.browser_download_url -Headers $Headers -UseBasicParsing).Content -split '\s+')[0]
    }
    $tmp = "$dest.download"
    Invoke-WebRequest $asset.browser_download_url -Headers $Headers -OutFile $tmp -UseBasicParsing
    $got = (Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower()
    if ($got -ne $want.ToLower()) {
        Remove-Item $tmp -Force
        throw "SHA-256 не збігається: очікувано $want, отримано $got"
    }
    Move-Item -Force $tmp $dest

    New-Item -ItemType Directory -Force (Join-Path $Root 'backup') | Out-Null
    Copy-Item $Config (Join-Path $Root "backup\config.json.bak-$(Get-Date -Format 'yyyyMMddHHmmss')")
    $cfg.ExePath = $dest
    if (-not ($cfg.PSObject.Properties.Name -contains 'OpenLink')) { $cfg | Add-Member OpenLink $true } else { $cfg.OpenLink = $true }
    [IO.File]::WriteAllText($Config, ($cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding $true))

    $shell = New-Object -ComObject WScript.Shell
    $desktop = [Environment]::GetFolderPath('Desktop')
    foreach ($p in @("$desktop\rusty-teams.lnk", "$env:USERPROFILE\Desktop\rusty-teams.lnk",
                     "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\rusty-teams.lnk") | Select-Object -Unique) {
        if (Test-Path $p) {
            $l = $shell.CreateShortcut($p); $l.TargetPath = $dest; $l.WorkingDirectory = $Dir; $l.IconLocation = "$dest,0"; $l.Save()
        }
    }

    $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'rusty-teams*' } | ForEach-Object { $_.Path })
    Get-ChildItem $Dir -Filter 'rusty-teams-local-*-windows-amd64.exe' | Sort-Object LastWriteTime -Descending |
        Select-Object -Skip 3 | Where-Object { $running -notcontains $_.FullName -and $_.FullName -ine $dest } |
        ForEach-Object { Remove-Item $_.FullName -Force; Write-Log "прибрано стару збірку $($_.Name)" }

    if ($running.Count) {
        Write-Log "Встановлено $($release.tag_name): $dest (SHA-256 збігся). Rusty Teams зараз запущено — нова збірка стартує після перезапуску."
        Show-Toast "Rusty Teams оновлено: $($release.tag_name)" 'Закрийте Rusty Teams (і в треї) та відкрийте знову, щоб увімкнути нову збірку.'
    } else {
        Write-Log "Встановлено $($release.tag_name): $dest (SHA-256 збігся)."
        Show-Toast "Rusty Teams оновлено: $($release.tag_name)" 'Нова збірка запуститься з ярлика.'
    }
} catch {
    Write-Log "ПОМИЛКА: $($_.Exception.Message)"
    Show-Toast 'Rusty Teams: оновлення не вдалося' $_.Exception.Message
    exit 1
}
