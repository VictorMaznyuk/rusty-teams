# Форк VictorMaznyuk/rusty-teams — як він підтримується

Лише у форку, в апстрім не йде (гілка `local`). Задача: MD-539 (Linear, проєкт rusty-teams).

## Гілки

| Гілка | Що | Хто пише |
|---|---|---|
| `main` | дзеркало `danieldaeschle/rusty-teams@main`, лише перемотування | лише `rebuild-local.sh` |
| `feat/<тема>` | одна правка, від неї PR в апстрім | розробник |
| `local` (за замовчуванням у форку) | `upstream/main` + цей каталог і `local-sync.yml` + усі гілки з `patches` | лише `rebuild-local.sh` |

## Як оновлюється

Щоденна збірка йде на ПК власника (WSL), не в GitHub Actions. Завдання Windows «Rusty Teams build»
(`windows/register-build-task.ps1`) о 05:30 запускає `~/.local/bin/rusty-teams-desktop-build` (копія
`desktop-build-run.sh`), а той — `desktop-build.sh` з чекауту `~/dev/rusty-teams-desk`:
1. перескладає `local` на свіжому апстрімі (`rebuild-local.sh`, пушить `main` і `local`); гілку, чий PR злито в апстрім,
   викидає з `patches`;
2. `cargo test`, потім `scripts/build-windows.sh crates/app teams`;
3. реліз форку `local-<дата>-<sha>` з `.exe` і SHA-256; лишаються 7 найновіших;
4. збій будь-якого кроку → issue «local sync: …» у форку, останній реліз лишається; вдала збірка закриває ці issue.

Журнал: `~/.local/state/rusty-teams-desktop-build/latest.log`. Вручну: `rusty-teams-desktop-build`
(`FORCE=1` — зібрати, навіть якщо `local` не змінився). `Local sync` (`.github/workflows/local-sync.yml`) вимкнено;
його можна ввімкнути як запасний шлях (`gh workflow enable local-sync.yml`).

На ПК: `%LOCALAPPDATA%\RustyTeamsLinks\update-rusty-teams.ps1` ставить останній реліз; завдання «Rusty Teams update»
(`register-update-task.ps1`) запускає його щодня о 08:00 і при вході в Windows. Сповіщення Windows кажуть, що збірку
оновлено, що оновлення не вдалося, що щоденна збірка не вдалася (відкрите issue «local sync: …») або що останній реліз
старший за 3 дні. Джерело скриптів — `.fork/windows/`; після зміни скопіюйте їх у `%LOCALAPPDATA%\RustyTeamsLinks`.

## Файли для Windows (`.fork/windows`)

| Файл | Що робить |
|---|---|
| `install-jobs.ps1` | розгортає все нижче одним запуском: копіює файли в `%LOCALAPPDATA%\RustyTeamsLinks`, реєструє обидва завдання й обробник `msteams:` |
| `update-rusty-teams.ps1` | тихо запускає інсталятор останнього релізу (SHA-256), переводить `config.json`, ярлики й значок `msteams` на постійний файл, сповіщення |
| `installer.nsi` | інсталятор `rusty-teams-local-<sha>-setup.exe` (NSIS, збирає `desktop-build.sh`): щоразу той самий файл `%LOCALAPPDATA%\Programs\Rusty Teams\rusty-teams.exe`, тож посилання, ярлики й закріплення не губляться |
| `register-update-task.ps1` | завдання «Rusty Teams update»: щодня о 08:00 і при вході в Windows |
| `register-build-task.ps1` | завдання «Rusty Teams build»: щодня о 05:30 збірка у WSL |
| `open-teams-link.vbs`, `open-teams-link.ps1` | обробник посилань Teams: відкриває чат, повідомлення чи зустріч у Rusty Teams |
| `register-link-handler.ps1` | реєструє цей обробник для `msteams:` (HKCU) |
| `config.example.json` | шаблон `config.json`: `ExePath` (заповнює встановлення), `WhenRunning`, `OpenLink` |

Після `git pull` у локальній копії (наприклад `~/dev/rusty-teams-desk`):
`powershell -ExecutionPolicy Bypass -File \\wsl.localhost\Ubuntu\home\victorm\dev\rusty-teams-desk\.fork\windows\install-jobs.ps1`
(`-NoBuild` — лише встановлення, `-NoLinks` — без обробника посилань, `-RunNow` — одразу поставити останній реліз).
Без локальної копії скрипт бере файли з гілки `local` на GitHub. `config.json` і журнали повторний запуск не чіпає.

Settings > About збірки показує її латки: `rebuild-local.sh` пише `packaging/build-notes.txt` з `.fork/patches` і назв
та посилань у `.fork/notes`.

Тег без `v` свідомо: тег `v…` вмикає вбудований автооновлювач, а той бере релізи апстріму й замінив би збірку з латками офіційною.

## Правила для латок (щоб вони накладались самі)

- Одна тема — одна гілка `feat/<тема>` і один рядок у `patches`; порядок у файлі = порядок накладання.
- Логіка — у нових функціях і файлах; у файлах апстріму лише короткі гачки (виклик, варіант enum, рядок у match).
- Нічого не форматувати поза своїми рядками (`cargo fmt -p <крейт>`, потім відкотити чужі файли).
- Кожна гілка має PR в апстрім: після злиття латка зникає з `patches` сама.
- Гілку з відкритим PR не перебазовувати без потреби — `local` перескладається сам, гілка лишається як у PR.

## Конфлікт

```bash
git fetch upstream && git switch feat/<тема> && git rebase upstream/main   # розвʼязати, тести
git push --force-with-lease origin feat/<тема>
rusty-teams-desktop-build
```

## Токен

`local-sync` пушить коміти, що змінюють `.github/workflows/`, тож потрібен секрет `FORK_SYNC_TOKEN`:
fine-grained PAT лише на цей репозиторій, права Contents, Workflows, Issues, Actions — Read and write.
