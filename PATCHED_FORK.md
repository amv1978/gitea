# Gitea — неофициальный форк с патчами

Это форк [go-gitea/gitea](https://github.com/go-gitea/gitea) (`amv1978/gitea`),
содержащий локальные доработки. Форк **не связан с проектом Gitea** и не
является его официальной сборкой; товарный знак Gitea принадлежит
правообладателям проекта Gitea. Лицензия — MIT (см. `LICENSE`).

## Что добавлено

Патчи лежат отдельными коммитами поверх официального тега, чтобы их было
просто ребейзить на новый релиз.

| Ветка | База | Коммиты |
|---|---|---|
| `patches/v28.5.0` | тег `v28.5.0` | текущая: те же патчи, перенесены без конфликтов |
| `patches/v28.4.0` | тег `v28.4.0` | архив (первая ветка на 28.x) |

### 1. Telegram: сворачиваемое описание issue/PR

`services/webhook/telegram.go`

Описание issue/PR отправляется в Telegram внутри
`<blockquote expandable>...</blockquote>`: длинный текст свёрнут, заголовок
сообщения остаётся видимым. HTML добавляется **после** `markup.Sanitize`,
поэтому allowlist санитайзера не расширяется; тело рендерится из уже
санитизированного текста, HTML из issue не переиспользуется.

Требуется в `app.ini`:

```ini
[webhook]
DELIVER_TIMEOUT = 60
```

### 2. Канбан: скрытие колонки `Done` с сохранением drop-зоны

`modules/setting/project.go`, `routers/web/repo/projects.go`,
`templates/projects/view.tmpl` + `custom/public/assets/custom/project-done-drop.css`

Колонки, перечисленные в настройке, не отображаются на доске, но остаются в
базе. Пользователю с правом записи при перетаскивании карточки показывается
закреплённая внизу drop-зона «Done — Drop here», так что в `Done` по-прежнему
можно переносить задачи. Читателям доска отдаётся просто без скрытых колонок.

```ini
[project]
HIDDEN_COLUMNS = Done
```

Особенности:

- `project_board` и `project_issue` не меняются; скрытие — только представление.
- API продолжает возвращать скрытые колонки и их карточки.
- Скролл доски не дёргается: drop-зона `position: fixed` и не участвует в
  flex-потоке; центрирование видимых колонок — через
  `project-column-first-visible` / `project-column-last-visible`.
- CSS использует `:has()` (Chrome/Edge 105+, Firefox 121+, Safari 15.4+).
- Чтобы убрать колонку из `Done`, её нужно переназвать в настройках проекта,
  а не удалять: удаление issue не предусмотрено.

### 3. Custom-overlay (бейджи и CSS)

- `custom/templates/custom/header.tmpl` — подключает CSS доски.
- `custom/public/assets/custom/project-done-drop.css` — drop-зона `Done`.
- `custom/public/assets/badges/*.svg` — пользовательские бейджи (DEV/ART/LEAD).
- `custom/conf/app.example.ini` — образец конфигурации Gitea (из upstream).

Каталог `custom/` в upstream исключён через `.gitignore`, поэтому файлы
overlay добавлены принудительно (`git add -f`). Конфликтов с upstream это не
создаёт: upstream эти пути никогда не меняет.

## Сборка

Нужен **Go 1.27.4** (см. `go.mod`, toolchain) и C-компилятор для SQLite —
на Windows подойдёт портативный MinGW-w64 (WinLibs UCRT POSIX), на Linux —
штатный gcc.

Перед `go build` нужны фронтенд-ассеты: их проще всего взять из официального
релизного бинарника того же тега.

### Windows (PowerShell)

```powershell
# официальный бинарник можно скачать автоматически
.\scripts\build-patched.ps1 -Version 28.5.0

# или указать локальный файл (например, уже скачанный релиз)
.\scripts\build-patched.ps1 -Version 28.5.0 -AssetsFrom D:\Tools\gitea\gitea-28.5.0-unpatched.exe

# результат: dist\gitea-patched-28.5.0-windows-amd64.exe
```

Скрипт делает ровно то, что описано в `D:\Tools\GITEA_PATCH.md`:

1. `gitea-<ver>.exe embedded extract` → `public/` (ассеты, `.vite/manifest.json`);
2. `go generate -tags bindata ./modules/migration ./modules/options ./modules/public ./modules/templates`;
3. `go build -tags "bindata sqlite sqlite_unlock_notify"` с
   `-X main.Version=<ver> -X main.Tags=...`.

### Linux / CI

`.github/workflows/build-patched.yml` собирает `linux/amd64` и `linux/arm64`
на `workflow_dispatch` и при пуше в `patches/**`, артефакт —
`gitea-patched-<ver>-linux-<arch>`.

Для ручной сборки на Linux:

```bash
TAGS="bindata sqlite sqlite_unlock_notify" make backend
```

### Установка

Скрипт требует повышения прав (UAC): останавливает службу, сохраняет текущий
`gitea.exe` как `gitea-<версия>-patched.exe`, подменяет бинарник, запускает
службу и пишет лог в `dist\gitea-install.log`:

```powershell
.\scripts\install-patched.ps1 -Binary .\dist\gitea-patched-28.5.0-windows-amd64.exe
```

Вручную то же самое:

```powershell
Stop-Service gitea
Copy-Item D:\Tools\gitea\gitea.exe D:\Tools\gitea\gitea-<old>-unpatched.exe -Force
Copy-Item dist\gitea-patched-<ver>-windows-amd64.exe D:\Tools\gitea\gitea.exe -Force
Start-Service gitea
```

Проверки: `gitea --version` → `<ver>` и теги; главная страница `200`;
`/assets/custom/project-done-drop.css` → `200`; issue → Telegram приходит со
свёрнутым описанием; drag карточки в `Done` работает.

Автоматически: `.\scripts\verify-install.ps1 -ExpectedVersion <ver>`.

## Обновление на новый релиз upstream

```powershell
.\scripts\sync-upstream.ps1 -FromTag v28.5.0 -ToTag v28.6.0
```

Скрипт: `git fetch upstream --tags`, создаёт `patches/v28.6.0` от тега,
cherry-pick'ает наши коммиты, затем компилирует затронутые патчами пакеты.
Конфликты возможны только в `routers/web/repo/projects.go` — единственном
месте, где upstream активно меняет код рядом с нашими хунками.

Проверка результата после переноса: `git diff --stat v28.6.0..HEAD` должен
показывать только наши файлы (telegram.go, project.go, projects.go,
view.tmpl, `custom/`, `scripts/`, `patches/`), а CI на ветке — быть зелёным.

## Проверка патчей

Исходные `.patch`-файлы (созданы под v28.3.0) сохранены в `patches/28.3.0/`
для истории. Актуальные патчи живут коммитами в ветках `patches/v<версия>`;
на v28.4.0 и v28.5.0 они перенесены без конфликтов (в 28.5.0 ни один из
затронутых файлов upstream не менялся).
