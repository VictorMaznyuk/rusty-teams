# Форк VictorMaznyuk/rusty-teams — як він підтримується

Лише у форку, в апстрім не йде (гілка `local`). Задача: MD-539 (Linear, проєкт rusty-teams).

## Гілки

| Гілка | Що | Хто пише |
|---|---|---|
| `main` | дзеркало `danieldaeschle/rusty-teams@main`, лише перемотування | лише `rebuild-local.sh` |
| `feat/<тема>` | одна правка, від неї PR в апстрім | розробник |
| `local` (за замовчуванням у форку) | `upstream/main` + цей каталог і `local-sync.yml` + усі гілки з `patches` | лише `rebuild-local.sh` |

## Як оновлюється

`Local sync` (`.github/workflows/local-sync.yml`) щодня о 05:41 UTC і вручну:
1. перескладає `local` на свіжому апстрімі; гілку, чий PR злито в апстрім, викидає з `patches`;
2. конфлікт → issue у форку, `local` і останній реліз лишаються як були;
3. інакше — їхні `Test` і `Build` на `local`, потім реліз форку `local-<дата>-<sha>` з `.exe` і SHA-256.

На ПК: `%LOCALAPPDATA%\RustyTeamsLinks\update-rusty-teams.ps1` ставить останній реліз; завдання «Rusty Teams update»
(`register-update-task.ps1`) запускає його щодня о 09:00 і при вході в Windows. Сповіщення Windows кажуть, що збірку
оновлено, що оновлення не вдалося або що останній реліз старший за 3 дні (застряг `Local sync`). Джерело обох скриптів —
`.fork/windows/`; після зміни скопіюйте їх у `%LOCALAPPDATA%\RustyTeamsLinks`.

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
gh workflow run local-sync.yml -R VictorMaznyuk/rusty-teams
```

## Токен

`local-sync` пушить коміти, що змінюють `.github/workflows/`, тож потрібен секрет `FORK_SYNC_TOKEN`:
fine-grained PAT лише на цей репозиторій, права Contents, Workflows, Issues, Actions — Read and write.
