<#
.SYNOPSIS
  Ставить останню збірку форку VictorMaznyuk/rusty-teams (гілка local = апстрім + латки), MD-539.

.DESCRIPTION
  Бере останній реліз форку (тег local-<дата>-<sha>), звіряє SHA-256 інсталятора з даними релізу і тихо
  запускає його (/S). Інсталятор (.fork/windows/installer.nsi) щоразу кладе застосунок в один і той самий
  файл, %LOCALAPPDATA%\Programs\Rusty Teams\rusty-teams.exe, тож обробник посилань, ярлики, закріплення
  на панелі задач і налаштування Windows для програми не губляться між збірками. Скрипт один раз переводить
  на цей файл ExePath у config.json, ярлики й значок msteams і прибирає старі збірки з C:\Users\Public.
  Запущений Rusty Teams не зупиняє: нова збірка стартує з наступного запуску.
  Кожен результат іде в update.log і, крім «уже стоїть остання», у сповіщення Windows:
    - встановлено нову збірку (і чи треба перезапустити Rusty Teams);
    - щоденна збірка не вдалася: у форку відкрите issue «local sync: …» (одразу, з посиланням);
    - останній реліз старший за $StaleDays днів — щоденна збірка форку застрягла (найчастіше латка
      конфліктує з апстрімом; issue «local sync: …» у форку);
    - помилка.
  Запуск вручну:  powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\RustyTeamsLinks\update-rusty-teams.ps1"
  За розкладом: register-update-task.ps1 (щодня о 08:00 і при вході в Windows).
  Джерело: .fork/windows/update-rusty-teams.ps1 у гілці local форку.
#>
param([switch]$Force, [switch]$Quiet, [int]$StaleDays = 3)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Config  = Join-Path $Root 'config.json'
$Log     = Join-Path $Root 'update.log'
$Repo    = 'VictorMaznyuk/rusty-teams'
$Dir     = Join-Path $env:LOCALAPPDATA 'Programs\Rusty Teams'
$Exe     = Join-Path $Dir 'rusty-teams.exe'
$OldDir  = 'C:\Users\Public'   # збірки до інсталятора: по файлу на версію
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
    # Щоденна збірка (на ПК, desktop-build.sh) не вдалася: відкрите issue «local sync: …» у форку з причиною.
    $issue = @(Invoke-RestMethod "https://api.github.com/repos/$Repo/issues?state=open&per_page=20" -Headers $Headers |
        Where-Object { $_.title -like 'local sync:*' }) | Select-Object -First 1
    if ($issue) {
        Write-Log "УВАГА: щоденна збірка не вдалася. $($issue.title) — $($issue.html_url)"
        Show-Toast 'Rusty Teams: щоденна збірка не вдалася' "$($issue.title). Лишається попередня збірка. $($issue.html_url)"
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

    $asset = $release.assets | Where-Object { $_.name -like 'rusty-teams-local-*-setup.exe' } | Select-Object -First 1
    if (-not $asset) { throw "У релізі $($release.tag_name) немає інсталятора Windows" }
    $cfg = Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json
    $versionFile = Join-Path $Dir 'version.txt'
    $installed = if (Test-Path $versionFile) { (Get-Content $versionFile -Raw).Trim() } else { '' }

    if (-not $Force -and $installed -eq $release.tag_name -and $cfg.ExePath -ieq $Exe -and (Test-Path $Exe)) {
        Write-Log "Уже стоїть остання збірка: $($release.tag_name)"
        exit 0
    }

    if ($installed -ne $release.tag_name -or $Force -or -not (Test-Path $Exe)) {
        $want = ([string]$asset.digest) -replace '^sha256:', ''
        if (-not $want) {
            $sumAsset = $release.assets | Where-Object { $_.name -eq "$($asset.name).sha256" } | Select-Object -First 1
            if (-not $sumAsset) { throw "Немає SHA-256 для $($asset.name)" }
            $want = ((Invoke-WebRequest $sumAsset.browser_download_url -Headers $Headers -UseBasicParsing).Content -split '\s+')[0]
        }
        $setup = Join-Path $env:TEMP $asset.name
        Invoke-WebRequest $asset.browser_download_url -Headers $Headers -OutFile $setup -UseBasicParsing
        $got = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
        if ($got -ne $want.ToLower()) {
            Remove-Item $setup -Force
            throw "SHA-256 не збігається: очікувано $want, отримано $got"
        }
        $p = Start-Process $setup -ArgumentList '/S' -Wait -PassThru
        Remove-Item $setup -Force -ErrorAction SilentlyContinue
        $installed = if (Test-Path $versionFile) { (Get-Content $versionFile -Raw).Trim() } else { '' }
        if ($p.ExitCode -ne 0 -or $installed -ne $release.tag_name) {
            throw "Інсталятор $($asset.name) завершився з кодом $($p.ExitCode), встановлено: '$installed'"
        }
    }

    # Один раз (і щоразу, як щось збилося): config.json, ярлики й значок msteams — на постійний файл.
    if ($cfg.ExePath -ine $Exe) {
        New-Item -ItemType Directory -Force (Join-Path $Root 'backup') | Out-Null
        Copy-Item $Config (Join-Path $Root "backup\config.json.bak-$(Get-Date -Format 'yyyyMMddHHmmss')")
        $cfg.ExePath = $Exe
        if (-not ($cfg.PSObject.Properties.Name -contains 'OpenLink')) { $cfg | Add-Member OpenLink $true } else { $cfg.OpenLink = $true }
        [IO.File]::WriteAllText($Config, ($cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding $true))
        Write-Log "ExePath у config.json: $Exe"
    }
    $icon = 'HKCU:\Software\Classes\msteams\DefaultIcon'
    if (Test-Path $icon) { Set-Item $icon -Value "`"$Exe`",0" }

    $shell = New-Object -ComObject WScript.Shell
    $desktop = [Environment]::GetFolderPath('Desktop')
    foreach ($lnk in @("$desktop\rusty-teams.lnk", "$env:USERPROFILE\Desktop\rusty-teams.lnk",
                       "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\rusty-teams.lnk") | Select-Object -Unique) {
        if (Test-Path $lnk) {
            $l = $shell.CreateShortcut($lnk)
            if ($l.TargetPath -ine $Exe) { $l.TargetPath = $Exe; $l.WorkingDirectory = $Dir; $l.IconLocation = "$Exe,0"; $l.Save() }
        }
    }

    $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'rusty-teams*' } | ForEach-Object { $_.Path })
    Get-ChildItem $OldDir -Filter 'rusty-teams-local-*-windows-amd64.exe' -ErrorAction SilentlyContinue |
        Where-Object { $running -notcontains $_.FullName } |
        ForEach-Object { Remove-Item $_.FullName -Force; Write-Log "прибрано стару збірку $($_.Name)" }

    if ($running.Count) {
        Write-Log "Встановлено $($release.tag_name): $Exe (SHA-256 збігся). Rusty Teams зараз запущено — нова збірка стартує після перезапуску."
        Show-Toast "Rusty Teams оновлено: $($release.tag_name)" 'Закрийте Rusty Teams (і в треї) та відкрийте знову, щоб увімкнути нову збірку.'
    } else {
        Write-Log "Встановлено $($release.tag_name): $Exe (SHA-256 збігся)."
        Show-Toast "Rusty Teams оновлено: $($release.tag_name)" 'Нова збірка запуститься з ярлика.'
    }
} catch {
    Write-Log "ПОМИЛКА: $($_.Exception.Message)"
    Show-Toast 'Rusty Teams: оновлення не вдалося' $_.Exception.Message
    exit 1
}
