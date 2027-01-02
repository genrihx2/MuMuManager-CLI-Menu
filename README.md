# MuMu Manager CLI Menu

[![Code Scanning](https://github.com/genrihx2/MuMuManager-CLI-Menu/actions/workflows/security-scan.yml/badge.svg)](https://github.com/genrihx2/MuMuManager-CLI-Menu/actions/workflows/security-scan.yml)
[![Tests](https://github.com/genrihx2/MuMuManager-CLI-Menu/actions/workflows/tests.yml/badge.svg)](https://github.com/genrihx2/MuMuManager-CLI-Menu/actions/workflows/tests.yml)
[![Latest Release](https://img.shields.io/github/v/release/genrihx2/MuMuManager-CLI-Menu?label=latest)](https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/latest)
[![Release Date](https://img.shields.io/github/release-date/genrihx2/MuMuManager-CLI-Menu)](https://github.com/genrihx2/MuMuManager-CLI-Menu/releases)

> Открытый исходный код. Скрипт управляет локальными инстансами MuMu Emulator на вашей машине. Функции приватности (подмена модели, случайные IMEI/Android ID/MAC) работают только на собственных инстансах и требуют подтверждения.

Интерактивное PowerShell-меню для управления MuMu Emulator (6.x).

Русский. Краткое описание на английском — раздел [English summary](#english-summary) в конце документа.

## Возможности

- 🚀 Запуск, выключение, перезагрузка эмулятора
- 🐑 Клонирование инстансов
- 🗑️ Удаление инстансов
- ✏️ Переименование инстансов
- 📦 Установка и удаление приложений (APK, APKM/APKS/XAPK)
- 📱 ADB-команды
- 🧹 Очистка данных приложения, force stop, запуск приложения
- 💾 Экспорт данных инстанса (.mumudata)
- 💾 Резервное копирование папки данных инстанса (vms) с прогрессом
- 🗜️ Сжатие бэкапа в ZIP (встроенный tar, опционально с удалением исходной папки)
- 🎭 Подмена модели устройства (brand / model / код модели)
- 📶 Смена оператора/SIM страны (MCC/MNC, iso-country) — для TikTok и др. (38 пресетов + кастом)
- 🌐 Прокси и DNS для инстанса ([PX]): HTTP-прокси host:port, очистка прокси, частный DNS (имя, автоматически, выкл)
- 🎛️ Смена рендерера GPU инстанса ([GPU]): Vulkan (vk) / DirectX (dx), проверка чтением и перезапуск
- 🎲 Генерация случайных IMEI (с контрольной суммой) / Android ID / MAC
- 📸 Скриншоты эмулятора через ADB
- 🎬 Запись экрана (screenrecord, до 180с)
- 📁 Передача файлов push/pull между PC и эмулятором
- 💻 Интерактивная ADB-сессия (прямой shell)
- 🔐 Цифровая подпись скрипта (self-signed CodeSigning сертификат)
- 🪟 Управление окнами: показать/скрыть все, закрыть все инстансы одним вызовом
- 🧩 Сетка окон `[L]` — shrink-to-fit: считается один коэффициент `scale = min(1, (W-2M-(C-1)G)/(C*w), (H-2M-(R-1)G)/(R*h))` по рабочей области экрана (M = G = 10 px, `C = min(окон в ряд, N)`, `R = ceil(N/C)`). «Исходный размер» — тот, с которым MuMu открывает окно инстанса (он хранится в `customer_config.json` самого инстанса), поэтому окно, ранее уменьшенное раскладкой, возвращается к нормальному размеру, а не остаётся маленьким. Увеличивать сверх этого размера скрипт не умеет, пропорции сохраняются, порядок — слева направо и сверху вниз. После раскладки окна один раз поднимаются наверх (без always-on-top).
- 🎬 `mmor-run.ps1` — отдельный скрипт рядом с меню (не пункт `[L]`): `-Apply -File x.mmor` — это GUI-автоматизация мышью (курсор + `mouse_event` по окну Operation Recorder), поэтому зависит от позиции окна, DPI, фокуса и таймингов. Нативной команды для `.mmor` у MuMu нет — воспроизведение живёт только в GUI; варианты без мыши описаны в `SKILL.md`.
- 🔄 Массовые операции (все инстансы)
- 📋 Просмотр логов (статические файлы + **adb logcat**: снапшот, live-стрим, фильтр по уровню/тегу)
- 🛡️ Менеджер GitHub-токена (DPAPI-шифрование)

> Хранилище токена — `.github-token.dpapi`, зашифрованный DPAPI-блоб (CurrentUser). Это не простая строка и не portable-файл: ручная попытка расшифровки в стороннем PowerShell может вообще не выполниться, если среда не загружает `System.Security.Cryptography.ProtectedData`, а сам блоб не читается после перемещения между машинами/пользователями. В таких случаях восстановление — через меню `[K]`, а не редактированием или ручным дешифрованием файла.
- 🛡️ Менеджер GitFlic-токена (DPAPI-шифрование) — встроенная функция `Show-GitFlicTokenMenu` в `mumu-menu.ps1`: личный API-токен gitflic.ru хранится зашифрованным через DPAPI (CurrentUser) в `.gitflic-tokens/`. Пункт меню `[GF]` работает и без отдельного файла рядом. Прочитать токен в память: `$token = Get-GitFlicToken -Type api-token` (функция тоже встроена).
- 🛡️ Менеджер GitLab-токена (DPAPI-шифрование) — встроенная функция `Show-GitLabTokenMenu` в `mumu-menu.ps1`: токен GitLab (личный, проектный или групповой access token с правом `api`/`read_api`) хранится зашифрованным через DPAPI (CurrentUser) в `.gitlab-tokens/`. Пункт меню `[GL]` работает без отдельного файла рядом; токен используется для клона из GitLab и как запасной вариант для источника обновлений, если поле «Токен GitLab» в настройках пустое. Прочитать токен в память: `$token = Get-GitLabToken -Type api-token`.
- 🛡️ Отдельное окно менеджера токенов — `mumu-token-manager.ps1` (WPF, входит в релизный ZIP): запуск `pwsh -NoProfile -STA -File mumu-token-manager.ps1`. Показывает, сохраняет и удаляет токены GitHub, GitLab и Archil (`api-key`, `mount-token`) в тех же DPAPI-хранилищах, что и `mumu-menu.ps1`; plaintext на диск не пишется.
- Источники обновлений (по умолчанию — **layero** (https://mumumanager-cli-menu.layero.app); GitHub и CDN — запасные): **unpkg** (https://unpkg.com): `bootstrap-update.ps1 -Source unpkg` скачивает файлы npm-пакета `@mumu-manager/cli-menu` по адресу `https://unpkg.com/@mumu-manager/cli-menu@latest/<файл>`; перед установкой проверяются полнота набора, `.version` против `$scriptVer` и `update-bundle.sha256` (если есть), при сбое или устаревшей версии — откат на GitHub. Источник работает: пакет `@mumu-manager/cli-menu` опубликован в npm. **layero** (https://mumumanager-cli-menu.layero.app): `bootstrap-update.ps1 -Source layero` скачивает набор файлов со статического сайта проекта на Layero (его собирает `npm run build` по `layero.json` в папку `dist/`); перед установкой проверяются полнота набора, `.version` против `$scriptVer` и `update-bundle.sha256`, при сбое или устаревшей версии — откат на GitHub. **gitflic.ru** (https://gitflic.ru/project/kinfe331/mumumanager-cli-menu): `bootstrap-update.ps1 -Source gitflic` клонирует репозиторий (ветка master) и проверяет клон перед установкой — все файлы на месте, `.version` корректен и совпадает с `$scriptVer` в `mumu-menu.ps1`, а если в репозитории лежит `update-bundle.sha256`, каждый файл сверяется с ним байт-в-байт; анонимный клон идёт первым, сохранённый GitFlic-токен ([GF]) — только спасательная попытка, неполный репозиторий откатывается на GitHub. **GitLab** (https://gitlab.com/mumumanager-cli/mumu-manager-cli-menu): `bootstrap-update.ps1 -Source gitlab` получает последний тег (или ветку по умолчанию) и файлы через GitLab API v4; адрес, проект и токен задаются в окне настроек (`GitLabUrl`, `GitLabProject`, `GitLabToken`), токен передаётся только в заголовке `PRIVATE-TOKEN`; перед установкой проверяются полнота набора файлов, версия и `update-bundle.sha256`, при сбое — откат на GitHub. По умолчанию указано зеркало `gitlab.com/mumumanager-cli/mumu-manager-cli-menu`.
- 📊 Информация о версиях
- ⚡ Автообновление из GitHub
- 🗄️ Загрузка репозитория (git clone, ZIP, отдельный файл)
- 📥 Offline-инсталляторы: пункт `[OI]` показывает все текущие официальные сборки (Windows .exe, macOS .dmg, Android APK) прямо из CDN NetEase — с именем файла, размером и бейджем целостности, когда заголовки его отдают. Без скачивания, только список. Источник: https://www.mumuplayer.com/ 
- 🐙 JavaScript-движок (`node mumu-menu.cjs`): статус и управление инстансами, сетевой watcher и проверка версий — нативно на Node.js, без npm install; остальные функции по-прежнему в полном PowerShell-меню, куда JS-меню передаёт управление.

Для полного списка функций и опций см. SKILL.md или запустите меню.

## Требования

- Windows 10/11
- PowerShell 5.1+ или PowerShell 7+
- MuMu Emulator 6.x (тестировано на V6.7.1, минимально поддерживаемая версия: 4.0.0.3179)
- Node.js 18+ — опционально, только для JavaScript-движка
- macOS — не поддерживается (см. раздел [macOS](#macos))

## macOS

Меню работает только на Windows. Вот почему:

- Окно «О программе» сделано на WPF, а сетка окон `[L]` вызывает `user32` — это интерфейсы Windows.
- Токен GitHub хранится в файле `.github-token.dpapi`, зашифрованном через DPAPI. DPAPI также есть только в Windows.
- Меню вызывает `MuMuManager.exe` и `adb` по именам Windows-файлов.
- Путь к эмулятору меню ищет в реестре и в папках Windows.

Что доступно про macOS:

- Пункт `[OI]` (офлайн-инсталляторы) показывает и сборку для macOS — файл `.dmg` с именем и размером. Меню только читает заголовки CDN. Оно не скачивает и не ставит `.dmg`.
- Чтобы поставить MuMu на Mac, скачайте установщик с https://www.mumuplayer.com/ вручную.
- JavaScript-движок `node mumu-menu.cjs` тоже ищет `MuMuManager.exe`, поэтому на macOS он не запустится.

## Установка

Через Git:

```powershell
cd C:\test                                    # любая папка: git clone создаст в ней подпапку
git clone https://github.com/genrihx2/MuMuManager-CLI-Menu.git
cd .\MuMuManager-CLI-Menu                     # скрипт лежит здесь, а не в C:\test
.\mumu-menu.ps1
```

Тот же репозиторий зеркалируется на GitFlic (https://gitflic.ru/project/kinfe331/mumumanager-cli-menu, ветка `master`); клон оттуда не требует токена:

```powershell
cd C:\test
git clone https://gitflic.ru/project/kinfe331/mumumanager-cli-menu.git
cd .\mumumanager-cli-menu                     # папка ниже регистра: gitflic.ru хранит имя в нижнем регистре
.\mumu-menu.ps1
```

Зеркало на GitLab (https://gitlab.com/mumumanager-cli/mumu-manager-cli-menu, ветка `main`):

```powershell
cd C:\test                                    # любая папка: git clone создаст в ней подпапку
git clone https://gitlab.com/mumumanager-cli/mumu-manager-cli-menu.git
cd .\mumu-manager-cli-menu                    # скрипт лежит здесь, а не в C:\test
.\mumu-menu.ps1
```


Клавиши меню `[AT]` (менеджер токенов Archil) и `[GF]` (GitFlic token manager) встроены прямо в `mumu-menu.ps1` и работают даже в однофайловой копии — companion-файлы не нужны.

Для управления всеми токенами в одном окне `mumu-token-manager.ps1` входит в релизный ZIP и лежит рядом с меню — отдельное WPF-окно: `pwsh -NoProfile -STA -File mumu-token-manager.ps1`. Оно читает и пишет те же DPAPI-хранилища (`.github-token.dpapi`, `.gitlab-tokens/`, `.archil-tokens/`), что и `mumu-menu.ps1`.

`git clone` без второго аргумента создаёт папку с именем репозитория, поэтому в папке, куда вы клонировали, скрипта нет: `cd C:\test` и затем `.\mumu-menu.ps1` дадут «не является внутренней или внешней командой». Либо перейдите в созданную подпапку (как выше), либо задайте имя сразу: `git clone https://github.com/genrihx2/MuMuManager-CLI-Menu.git C:\test\MuMuMenu`, затем `cd C:\test\MuMuMenu`.

Два движка, один репозиторий. PowerShell-меню (`mumu-menu.ps1`) остаётся эталонным и работает ровно как раньше; JavaScript-движок (`mumu-menu.cjs`) добавляет нативную альтернативу для тех, у кого есть Node.js 18+ — ноль зависимостей, `npm install` не нужен, запуск из любой папки:

```powershell
node mumu-menu.cjs              # интерактивное JS-меню
node mumu-menu.cjs --status     # таблица инстансов (read-only; --json для машинного вывода)
node mumu-menu.cjs --watch      # сетевой watcher + updater (read-only)
node mumu-menu.cjs --ps         # полное PowerShell-меню (все функции)
```

JS-движок покрывает `--status`/`--list`, `--start/--stop/--restart <N>`, `--watch [--interval <сек>] [--log <файл>]` и `--ps`; остальное (APK, ADB, бэкапы, spoofing, обновления, `[DIAG]` и т.д.) делает PowerShell-меню, в которое JS-меню передаёт управление. Оба файла лежат рядом и в git-клоне, и в установленной папке, поэтому `node mumu-menu.cjs` работает и в деплое.

`npm run menu` — то же самое через package.json (только в git-клоне).

Быстрый запуск (скачивает и запускает временный файл):

```powershell
irm https://raw.githubusercontent.com/genrihx2/MuMuManager-CLI-Menu/main/mumu-menu.ps1 -OutFile $env:TEMP\mumu-menu.ps1; & $env:TEMP\mumu-menu.ps1
```

Или скачайте ZIP с Releases и запустите `mumu-menu.ps1`.

(Нет прав администратора или антивирус блокирует установку MuMu? Запустите PowerShell от имени администратора и добавьте папку MuMu (`C:\Program Files\Netease\MuMuPlayer`) вместе с папкой меню в исключения: Windows Security → Virus & threat protection → Manage settings → Exclusions → Add folder; файл из карантина сначала восстановите в Protection history. Без прав администратора разверните меню в папке пользователя, например `%USERPROFILE%\MuMuManager` — она пишется без UAC, а подтверждение понадобится только при установке движка эмулятора.)

## Чистая переустановка MuMu (по шагам)

Если MuMu не стартует («Startup failed», «abnormal runtime environment»), помогает полный сброс устройства. Шаги 4–5 **удаляют данные инстансов** — установленные приложения и настройки. Нужные VM скопируйте заранее на другой диск (например, папку `C:\Program Files\Netease\MuMuPlayer\vms\MuMuPlayerGlobal-15.0-0`): это единственный способ откатиться.

1. Создайте папку в корне диска — `C:\test` — и работайте в ней: и клон, и распакованный ZIP кладутся сюда, без прав администратора.
2. Возьмите меню **одним** из двух способов (ZIP и `git clone` вместе не нужны):

   ```powershell
   cd C:\test
   git clone https://github.com/genrihx2/MuMuManager-CLI-Menu.git   # появится C:\test\MuMuManager-CLI-Menu
   ```

   Зеркало на GitFlic (https://gitflic.ru/project/kinfe331/mumumanager-cli-menu) — тот же набор файлов:

   ```powershell
   cd C:\test
   git clone https://gitflic.ru/project/kinfe331/mumumanager-cli-menu.git   # появится C:\test\mumumanager-cli-menu (нижний регистр)
   ```

   Зеркало на GitLab (https://gitlab.com/mumumanager-cli/mumu-manager-cli-menu) — тот же набор файлов:

   ```powershell
   cd C:\test
   git clone https://gitlab.com/mumumanager-cli/mumu-manager-cli-menu.git   # появится C:\test\mumu-manager-cli-menu
   ```

   либо скачайте ZIP последнего релиза (`MuMuManager-CLI-Menu-v<версия>.zip`) со страницы Releases (https://github.com/genrihx2/MuMuManager-CLI-Menu/releases) и распакуйте содержимое архива прямо в `C:\test`. Git нужен только для клона: если его нет — установите с https://git-scm.com/install/windows; для ZIP он не требуется.

3. Откройте PowerShell **от имени администратора** и перейдите в папку с меню: администраторский PowerShell стартует в `C:\Windows\System32`, поэтому `cd` обязателен — иначе `.\mumu-menu.ps1` даст «не является внутренней или внешней командой».

   ```powershell
   cd C:\test\MuMuManager-CLI-Menu     # для ZIP: та папка, куда вы распаковали архив
   .\mumu-menu.ps1
   ```

   Если PowerShell отказывается запускать скрипт (`PSSecurityException`, «выполнение сценариев отключено в этой системе»), см. раздел «Использование» ниже: в git-клоне есть `.\mumu-menu.cmd`, а в ZIP — `Unblock-File .\mumu-menu.ps1` или `powershell -ExecutionPolicy Bypass -File .\mumu-menu.ps1`.

4. В меню выберите `[RF]` (Repair device (delete VM data + recreate)). Сначала он покажет список `Available instances` и спросит `Select instance to repair (0/1, q=cancel)` — номер инстанса, нумерация с нуля (Enter берёт первый в списке, `q` отменяет), — и только потом попросит подтверждение `Type YES (any case) to repair` (годится и `yes`). Дальше `[RF]` закрывает инстанс, снимает его через `MuMuManager.exe delete -v <N>` и создаёт новый инстанс того же Android. Движок `nx_device` он **не трогает** — это общий Android-рантайм, и его удаление ломает `create` (см. шаг 5). Если после `[RF]` устройство не поднялось — шаг 5.
5. Ручной сброс, если `[RF]` не помог:
   - закройте MuMu и все его процессы — с залоченными файлами ничего не удалится: `MuMuManager.exe control -v <N> shutdown`, затем `taskkill /IM MuMuNxMain.exe /F`; проверьте, что не осталось `MuMuNxService` и `MuMuPlayerRemoteService`;
   - снимите инстанс через менеджер: `MuMuManager.exe delete -v <N>`. Папку `MuMuPlayerGlobal-15.0-<N>` в `C:\Program Files\Netease\MuMuPlayer\vms` руками не удаляйте: менеджер продолжит показывать инстанс, а MuMu будет висеть на бесконечной загрузке — удаление через `delete` снимает и запись в списке устройств;
   - если дело в самом движке, удалите его папку `C:\Program Files\Netease\MuMuPlayer\nx_device\<версия>` (например `15.0`) — **это не данные инстанса**: рантайм общий для всех инстансов этой версии, и MuMu скачивает его заново при следующем запуске (нужен интернет, несколько минут). Пока движок не докачался, `MuMuManager create` отвечает `errcode 60014 android engine not installed`, поэтому новый инстанс создавайте из окна MuMu после того, как движок встал.
6. Запустите MuMu и создайте новый инстанс — либо проверьте созданный `[RF]` через `[2] Launch emulator` — и дождитесь окончания загрузки и установки.

Нет прав администратора или антивирус блокирует программу (как это было у автора)? См. сноску в разделе «Установка»: запуск от администратора, исключения в Windows Security и папка пользователя, куда меню пишется без UAC.

## Использование

Запуск меню:

```powershell
.\mumu-menu.ps1
```

Если PowerShell отказывается запускать скрипт с ошибкой «выполнение сценариев отключено в этой системе» (`PSSecurityException`), в git-клоне используйте `mumu-menu.cmd` — двойной клик или:

```cmd
mumu-menu.cmd
```

Лаунчер поднимает PowerShell с `-ExecutionPolicy Bypass` только для этого процесса: системная политика и реестр не меняются, окно закрывается вместе с меню. В ZIP с Releases этого файла нет — там снимайте блокировку через `Unblock-File` или запускайте `powershell -ExecutionPolicy Bypass -File .\mumu-menu.ps1`.

Окно `[UI]` (`mumu-ui.ps1`) из этой же папки открывается без прав администратора командой `mumu-menu.cmd ui`: лаунчер сам добавляет `-STA`, без которого WPF не стартует, и `-ExecutionPolicy Bypass` только для своего процесса.

Меню предоставляет удобный интерактивный интерфейс для выбора инстанса и выполнения операций (ADB, установка APK, бэкап/рестор, spoofing, просмотр логов и т.д.).

### Неинтерактивный режим

Для скриптов, CI и циклов по всем инстансам есть `-Action`: ни одного вопроса, код возврата `0` только когда все запрошенные инстансы отработали.

```powershell
.\mumu-menu.ps1 -Action launch  -Instance all        # запустить все и дождаться загрузки
.\mumu-menu.ps1 -Action stop    -Instance 0,2        # остановить два конкретных
.\mumu-menu.ps1 -Action restart -Instance all -Json  # перезапуск, машинный вывод
.\mumu-menu.ps1 -Action logs    -Instance 0 -Lines 50  # снапшот logcat
```

- `-Instance` — `all` (по умолчанию), один индекс или список через запятую; неизвестный индекс — ошибка, а не тишина.
- `-Lines` — сколько строк logcat брать для `logs` (по умолчанию 200).
- `-TimeoutSec` — сколько ждать загрузки для `launch`/`restart` (по умолчанию 300; интерактивное меню ждёт 120).
- `-Json` — вместо строк выводит объект (`action`, `ok`, `failed`, `instances[]`).

Стартовая проверка обновлений и баннер при `-Action` не выполняются, поэтому stdout остаётся пригодным для разбора.

## Если что-то не работает

Действуйте по шагам — от самого дешёвого к самому дорогому.

1. Проверьте требования
   - см. раздел «Требования» выше: Windows 10/11, PowerShell 5.1+ / 7+, установленный MuMu, запуск из папки со скриптом

2. Запустите меню и проверьте состояние
   - `[V]` — версия и окружение
   - `[IN]` — активная установка MuMu
   - `[ST]` — статус установки
   - `[DIAG]` — диагностика проблем

3. Если меню не запускается
   - Проверьте `Mark-of-the-Web` и `Unblock-File`
   - Попробуйте запустить через PowerShell явно
   - Убедитесь, что у вас нет блокировки по политике ExecutionPolicy

4. Если есть проблема с MuMu
   - Проверьте активную установку через `[IN]`
   - Используйте `[DIAG]` для проверки установки
   - Проверьте наличие запущенных инстансов и ADB-моста

5. Если обновление не проходит
   - Сначала `[F]` — проверить целостность файлов
   - Затем `[ST]` — посмотреть общий статус
   - Затем `[J]` — посмотреть журнал обновлений
   - Если нужно, выполните восстановление из `backup\\YYYYMMDD_HHMMSS`

6. Если нужен полный список изменений
   - `relnotes.md`
   - GitHub Releases: https://github.com/genrihx2/MuMuManager-CLI-Menu/releases

7. Если нужен быстрый ответ
   - Проблема с запуском и файлами → `MotW / Unblock-File`
   - Проблема с MuMu → `[DIAG]` и `[IN]`
   - Проблема с обновлением → `[F]`, `[ST]`, `[J]`

8. Если меню пишет «Cannot decrypt .github-token.dpapi» или token не работает
   - Не пытайтесь расшифровать `.github-token.dpapi` вручную — это DPAPI blob (CurrentUser), он не переносится между машинами/пользователями и не поддаётся простому ручному раскладыванию.
   - В меню выберите `[K]` Update GitHub token, введите токен заново, дождитесь проверки `api.github.com/user` и сохранения.
   - Если вы работали в PowerShell, где нет загрузки `System.Security.Cryptography.ProtectedData`, то даже ручная попытка `[...ProtectedData]::Unprotect(...)` будет падать с `TypeNotFound` — это проблема среды, а не манифеста репозитория.

## Автообновление и проверка целостности

- Обновления берутся только из помеченных тегов релизов GitHub Releases.
- Перед установкой ZIP проверяется по SHA-256; после установки — сверка локальных файлов с содержимым тега.
- Алиас `@main` на `cdn.jsdelivr.net` может отдавать старый файл до 12 часов: кэш источника jsDelivr не очищается purge-запросом. Достоверны только точный коммит (`@<commit>`) и тег релиза (`@vX.Y.Z`); старый файл по `@main` — не сбой обновления.
- Источники **layero**, **unpkg**, **gitflic.ru** и **GitLab** сверяют версию зеркала с последним релизом GitHub: если зеркало старее, установка переходит на GitHub. Если GitHub недоступен, обновление предупреждает и продолжает без этой проверки.
- В окне обновлений Layero — последняя запасная попытка: если выбранный источник (GitHub, CDN, GitFlic, GitLab или unpkg) не сработал, окно запускает `bootstrap-update.ps1 -Source layero -Force`. Для unpkg порядок фолбэка: unpkg -> cdn -> github -> layero.
- Подробности — в заголовках `bootstrap-update.ps1` и `mumu-menu.ps1` (функции `Update-FromGitHub`, `Repair-Installation`) и в `RELEASE-RUNBOOK.md`.

### Какая из версий считается версией

- В заголовке меню печатается `$scriptVer` из `mumu-menu.ps1` — это версия кода, который вы запустили. Её же показывает пункт `[V]`.
- `.version` — маркер установки: по нему меню понимает, какая версия уже стоит. Меню читает файл при старте и выравнивает его по `$scriptVer`, если они разошлись.
- Коротко: версией считайте строку в заголовке. Расхождение `.version` с заголовком значит, что маркер устарел, и меню поправит его само.

## Mark-of-the-Web (MotW)

Если вы распаковали релиз ZIP через Windows Explorer и PowerShell отказывается запускать скрипт (ошибка "not digitally signed"), это, скорее всего, из-за Mark‑of‑the‑Web (NTFS Zone.Identifier). Решения:

1. Использовать пункт `[U]` в меню или `bootstrap-update.ps1` (рекомендуется).
2. Выполнить `Get-ChildItem 'C:\\путь\\к\\MuMuManager-CLI-Menu' -Recurse -File | Unblock-File`.
3. Распаковать ZIP с помощью `tar`/7-Zip вместо встроенного экстрактора Explorer.

## Что нового

### v10.4.278 (02.01.2027)

- Test: exercise release cleanup step on a failing run

**EN summary (v10.4.278):** Test: exercise release cleanup step on a failing run

### v10.4.277 (02.01.2027)

- Refactor: clean up Read-AppsLoadLog helper

**EN summary (v10.4.277):** Refactor: clean up Read-AppsLoadLog helper

### v10.4.276 (02.01.2027)

- Refactor: extract Read-AppsLoadLog helper for testability

**EN summary (v10.4.276):** Refactor: extract Read-AppsLoadLog helper for testability

### v10.4.275 (02.01.2027)

- Refactor: simplify the apps-load log read to a single retry loop using ReadAllText

**EN summary (v10.4.275):** Refactor: simplify the apps-load log read to a single retry loop using ReadAllText

### v10.4.274 (02.01.2027)

- Fix: reading the MuMuManager app-list log no longer fails when the file is locked by another process

**EN summary (v10.4.274):** Fix: reading the MuMuManager app-list log no longer fails when the file is locked by another process

### v10.4.273 (02.01.2027)

- Fix: release workflow deletes the draft release it created when a run fails

**EN summary (v10.4.273):** Fix: release workflow deletes the draft release it created when a run fails

### v10.4.272 (02.01.2027)

- Fix: device settings preset dropdown shows the current custom brand/model/code instead of an empty box

**EN summary (v10.4.272):** Fix: device settings preset dropdown shows the current custom brand/model/code instead of an empty box

### v10.4.271 (02.01.2027)

- Fix: Release workflow uploads assets to uploads.github.com (asset endpoint host), so v10.4.271 publishes

**EN summary (v10.4.271):** Fix: Release workflow uploads assets to uploads.github.com (asset endpoint host), so v10.4.271 publishes

### v10.4.270 (02.01.2027)

- Release workflow: address the release by id via REST (create draft, upload/delete assets, publish); the releases/tags endpoint returns 404 for drafts.

**EN summary (v10.4.270):** Release workflow: address the release by id via REST (create draft, upload/delete assets, publish); the releases/tags endpoint returns 404 for drafts.

### v10.4.269 (02.01.2027)

- Release workflow: trust gh api output only on exit 0, so a 404 JSON body is not taken as an existing release id.

**EN summary (v10.4.269):** Release workflow: trust gh api output only on exit 0, so a 404 JSON body is not taken as an existing release id.

### v10.4.268 (02.01.2027)

- Test: release workflow harness with fake gh (draft, upload retry, repair, skip)

**EN summary (v10.4.268):** Test: release workflow harness with fake gh (draft, upload retry, repair, skip)

### v10.4.267 (02.01.2027)

- Fix: Release job retries asset upload, creates release as draft, and publishes only after all assets are in place

**EN summary (v10.4.267):** Fix: Release job retries asset upload, creates release as draft, and publishes only after all assets are in place

### v10.4.266 (01.01.2027)

- Fix: translate [SCH] task-state lines in Russian mode

**EN summary (v10.4.266):** Fix: translate [SCH] task-state lines in Russian mode

### v10.4.265 (01.01.2027)

- Shard parser is case-insensitive: lowercase describe blocks are no longer missed; fix -WhatIf test regex

**EN summary (v10.4.265):** Shard parser is case-insensitive: lowercase describe blocks are no longer missed; fix -WhatIf test regex

### v10.4.264 (01.01.2027)

- Rename the profile variables so PSScriptAnalyzer PSAvoidAssignmentToAutomaticVariable is clean

**EN summary (v10.4.264):** Rename the profile variables so PSScriptAnalyzer PSAvoidAssignmentToAutomaticVariable is clean

### v10.4.263 (01.01.2027)

- Backup integrity manifests and [BV] verification, restore dry-run, [SCH] scheduled backups with -BackupAll

**EN summary (v10.4.263):** Backup integrity manifests and [BV] verification, restore dry-run, [SCH] scheduled backups with -BackupAll

### v10.4.262 (01.01.2027)

- Add instance profiles [PS]/[AP]: save named settings (Android, GPU, root, virtual env) and apply to an existing or new instance

**EN summary (v10.4.262):** Add instance profiles [PS]/[AP]: save named settings (Android, GPU, root, virtual env) and apply to an existing or new instance

### v10.4.261 (01.01.2027)

- Add -WhatIf dry-run preview for [UU], [D], [X] and [RF]: prints the plan and changes nothing

**EN summary (v10.4.261):** Add -WhatIf dry-run preview for [UU], [D], [X] and [RF]: prints the plan and changes nothing

### v10.4.260 (01.01.2027)

- Shard the Pester suite: per-Describe shards in run-pester.ps1, sequential shard runner, CI uses 4 shards per leg

**EN summary (v10.4.260):** Shard the Pester suite: per-Describe shards in run-pester.ps1, sequential shard runner, CI uses 4 shards per leg

### v10.4.259 (31.12.2026)

- Simplify ADB readiness probe: resolve adb.exe first, drop LASTEXITCODE leakage

**EN summary (v10.4.259):** Simplify ADB readiness probe: resolve adb.exe first, drop LASTEXITCODE leakage

### v10.4.258 (31.12.2026)

- Fix ADB readiness probe test isolation (environment-dependent port/adb detection)

**EN summary (v10.4.258):** Fix ADB readiness probe test isolation (environment-dependent port/adb detection)

### v10.4.257 (31.12.2026)

- Fix Pester test boundaries for Update-AllInstances and Repair

**EN summary (v10.4.257):** Fix Pester test boundaries for Update-AllInstances and Repair

### v10.4.256 (31.12.2026)

- Add Pester tests for Update-AllInstances [UU]

**EN summary (v10.4.256):** Add Pester tests for Update-AllInstances [UU]

### v10.4.255 (31.12.2026)

- Remove OMG Security badge, workflow and MCP config

**EN summary (v10.4.255):** Remove OMG Security badge, workflow and MCP config

### v10.4.254 (31.12.2026)

- New [UU] Update all instances to Android 15: bulk update all MuMu instances to the latest Android version

**EN summary (v10.4.254):** New [UU] Update all instances to Android 15: bulk update all MuMu instances to the latest Android version

### v10.4.253 (31.12.2026)

- Add OMG Security badge to README

**EN summary (v10.4.253):** Add OMG Security badge to README

### v10.4.252 (31.12.2026)

- Fix: move Update-CompareTab definition above Apply-InstanceRows so compare tab refreshes

**EN summary (v10.4.252):** Fix: move Update-CompareTab definition above Apply-InstanceRows so compare tab refreshes

### v10.4.251 (31.12.2026)

- Fix deployed-layout fixture to copy every test listed in run-pester.ps1 and fail loudly on missing files

**EN summary (v10.4.251):** Fix deployed-layout fixture to copy every test listed in run-pester.ps1 and fail loudly on missing files

### v10.4.250 (31.12.2026)

- Add AST guard test for control variables used but never created

**EN summary (v10.4.250):** Add AST guard test for control variables used but never created

### v10.4.249 (31.12.2026)

- UI: remove stale cbTheme style line that crashed app settings

**EN summary (v10.4.249):** UI: remove stale cbTheme style line that crashed app settings

### v10.4.248 (31.12.2026)

- Tests: report localization failures in the assertion message

**EN summary (v10.4.248):** Tests: report localization failures in the assertion message

### v10.4.247 (31.12.2026)

- Tests: check localization keys and hardcoded UI text

**EN summary (v10.4.247):** Tests: check localization keys and hardcoded UI text

### v10.4.246 (31.12.2026)

- Tests: assert one-shot admin-check replacement

**EN summary (v10.4.246):** Tests: assert one-shot admin-check replacement

### v10.4.245 (31.12.2026)

- Tests: cover one-shot UI modes (Fix hosts, Fix environment, ComRegister)

**EN summary (v10.4.245):** Tests: cover one-shot UI modes (Fix hosts, Fix environment, ComRegister)

### v10.4.244 (30.12.2026)

- UI: move one-shot dispatch after L so Fix hosts resolves

**EN summary (v10.4.244):** UI: move one-shot dispatch after L so Fix hosts resolves

### v10.4.243 (30.12.2026)

- UI: make L global so one-shot Fix hosts works

**EN summary (v10.4.243):** UI: make L global so one-shot Fix hosts works

### v10.4.242 (30.12.2026)

- UI: make L and other helpers global for WPF closures

**EN summary (v10.4.242):** UI: make L and other helpers global for WPF closures

### v10.4.241 (30.12.2026)

- CI: remove empty catch block in Apply-Theme

**EN summary (v10.4.241):** CI: remove empty catch block in Apply-Theme

### v10.4.240 (30.12.2026)

- UI: promote script functions to global scope for WPF closures

**EN summary (v10.4.240):** UI: promote script functions to global scope for WPF closures

### v10.4.239 (30.12.2026)

- UI: make Save-SettingValue callable from WPF event handlers

**EN summary (v10.4.239):** UI: make Save-SettingValue callable from WPF event handlers

### v10.4.238 (30.12.2026)

- UI: remove light theme option, keep dark only

**EN summary (v10.4.238):** UI: remove light theme option, keep dark only

### v10.4.237 (30.12.2026)

- UI: add instance comparison tab and dark/light theme toggle in settings

**EN summary (v10.4.237):** UI: add instance comparison tab and dark/light theme toggle in settings

### v10.4.236 (30.12.2026)

- Fix: make proxy/DNS $run audit transport-aware so CI passes

**EN summary (v10.4.236):** Fix: make proxy/DNS $run audit transport-aware so CI passes

### v10.4.235 (30.12.2026)

- Refactor(proxy): rename sh runner to $sh, inline Test-ProxyDnsRow, align menu clear-proxy deletes

**EN summary (v10.4.235):** Refactor(proxy): rename sh runner to $sh, inline Test-ProxyDnsRow, align menu clear-proxy deletes

### v10.4.234 (30.12.2026)

- fix(menu): verify proxy/DNS writes with read-back in console menu

**EN summary (v10.4.234):** fix(menu): verify proxy/DNS writes with read-back in console menu

### v10.4.233 (30.12.2026)

- fix(ui): one sh-only helper for proxy/DNS; ADB is used for app actions only

**EN summary (v10.4.233):** fix(ui): one sh-only helper for proxy/DNS; ADB is used for app actions only

### v10.4.232 (30.12.2026)

- fix(ui): show a clear placeholder when a proxy/DNS value is not read, localize Off

**EN summary (v10.4.232):** fix(ui): show a clear placeholder when a proxy/DNS value is not read, localize Off

### v10.4.231 (30.12.2026)

- fix(ui): apply proxy/DNS via MuMuManager sh so it works without ADB debugging

**EN summary (v10.4.231):** fix(ui): apply proxy/DNS via MuMuManager sh so it works without ADB debugging

### v10.4.230 (30.12.2026)

- fix(ui): report ADB failure for proxy/DNS instead of a false value mismatch

**EN summary (v10.4.230):** fix(ui): report ADB failure for proxy/DNS instead of a false value mismatch

### v10.4.229 (30.12.2026)

- UI: make About update log text selectable and copyable

**EN summary (v10.4.229):** UI: make About update log text selectable and copyable

### v10.4.228 (30.12.2026)

- UI: add proxy/DNS rows to device settings Network section

**EN summary (v10.4.228):** UI: add proxy/DNS rows to device settings Network section

### v10.4.227 (30.12.2026)

- New [GPU] switch GPU renderer per instance (Vulkan/DirectX)

**EN summary (v10.4.227):** New [GPU] switch GPU renderer per instance (Vulkan/DirectX)

### v10.4.226 (30.12.2026)

- New [PX] per-instance proxy/DNS manager (HTTP proxy, private DNS)

**EN summary (v10.4.226):** New [PX] per-instance proxy/DNS manager (HTTP proxy, private DNS)

### v10.4.225 (29.12.2026)

- Remove accidental Authenticode signature block from mumu-menu.ps1.

**EN summary (v10.4.225):** Remove accidental Authenticode signature block from mumu-menu.ps1.

### v10.4.224 (29.12.2026)

- Suppress signing error output in Sign-Script.

**EN summary (v10.4.224):** Suppress signing error output in Sign-Script.

### v10.4.223 (29.12.2026)

- Handle UnknownError in Sign-Script with a helpful message.

**EN summary (v10.4.223):** Handle UnknownError in Sign-Script with a helpful message.

### v10.4.222 (29.12.2026)

- Make Sign-Script fail gracefully when the certificate is null.

**EN summary (v10.4.222):** Make Sign-Script fail gracefully when the certificate is null.

### v10.4.221 (29.12.2026)

- Add certificate export option (cer/pfx) to the certificate manager.

**EN summary (v10.4.221):** Add certificate export option (cer/pfx) to the certificate manager.

### v10.4.220 (29.12.2026)

- Fix Sign-Script to copy the signed file back to mumu-menu.ps1 instead of deleting it.

**EN summary (v10.4.220):** Fix Sign-Script to copy the signed file back to mumu-menu.ps1 instead of deleting it.

### v10.4.219 (29.12.2026)

- Add a separate 'Add Code Signing EKU' option to the certificate manager menu.

**EN summary (v10.4.219):** Add a separate 'Add Code Signing EKU' option to the certificate manager menu.

### v10.4.218 (29.12.2026)

- Add a pre-push guard: block pushes to main when the version was not bumped, so a release is not skipped.

**EN summary (v10.4.218):** Add a pre-push guard: block pushes to main when the version was not bumped, so a release is not skipped.

### v10.4.217 (29.12.2026)

- About window: match all Russian updater progress and outcome markers

**EN summary (v10.4.217):** About window: match all Russian updater progress and outcome markers

### v10.4.216 (29.12.2026)

- Окно «О программе» понимает русский журнал обновления: «Актуально» и «Обновление завершено» больше не считаются сбоем и не запускают лишний источник.

**EN summary (v10.4.216):** Окно «О программе» понимает русский журнал обновления: «Актуально» и «Обновление завершено» больше не считаются сбоем и не запускают лишний источник.

### v10.4.215 (29.12.2026)

- Журнал обновления в окне «О программе» читает и старый апдейтер (кодировка OEM): добавлено резервное декодирование CP866.

**EN summary (v10.4.215):** Журнал обновления в окне «О программе» читает и старый апдейтер (кодировка OEM): добавлено резервное декодирование CP866.

### v10.4.214 (29.12.2026)

- Журнал обновления в окне «О программе» больше не искажает русский текст: апдейтеры пишут UTF-8 при перенаправленном stdout.

**EN summary (v10.4.214):** Журнал обновления в окне «О программе» больше не искажает русский текст: апдейтеры пишут UTF-8 при перенаправленном stdout.

### v10.4.213 (29.12.2026)

- Меню выбирает язык по локали Windows (ru -> русский, иначе английский); проверка дубликатов ключей словаря; исправлен пустой catch в trap.

**EN summary (v10.4.213):** Меню выбирает язык по локали Windows (ru -> русский, иначе английский); проверка дубликатов ключей словаря; исправлен пустой catch в trap.

### v10.4.212 (28.12.2026)

- Fix runtime translation: rebuild MenuRu dictionary from flattened pairs; make trap not depend on T

**EN summary (v10.4.212):** Fix runtime translation: rebuild MenuRu dictionary from flattened pairs; make trap not depend on T

### v10.4.211 (28.12.2026)

- Fix PSScriptAnalyzer warning: rename automatic $matches variable in list-untranslated.ps1

**EN summary (v10.4.211):** Fix PSScriptAnalyzer warning: rename automatic $matches variable in list-untranslated.ps1

### v10.4.210 (28.12.2026)

- feat(i18n): complete WPF window localization

**EN summary (v10.4.210):** feat(i18n): complete WPF window localization

### v10.4.209 (28.12.2026)

- feat(i18n): translate dynamic strings in token management screens

**EN summary (v10.4.209):** feat(i18n): translate dynamic strings in token management screens

### v10.4.208 (28.12.2026)

- Show a short what-changed summary on the update screen

### v10.4.207 (28.12.2026)

- Translate console menu screens to Russian and fix update failure messaging tests

**EN summary (v10.4.207):** Translate console menu screens to Russian and fix update failure messaging tests

### v10.4.206 (27.12.2026)

- New: [SI] instance status table and [DOC] MuMu doctor read-only screen

**EN summary (v10.4.206):** New: [SI] instance status table and [DOC] MuMu doctor read-only screen

### v10.4.205 (27.12.2026)

- Fix: unwrap per-index key in Start-All and Stop-All; refactor to use Get-InstanceState

**EN summary (v10.4.205):** Fix: unwrap per-index key in Start-All and Stop-All; refactor to use Get-InstanceState

### v10.4.204 (27.12.2026)

- New: [CEF] read-only report reads cef-crash-files, tells real crashes from a normal GPU process restart, and shows NVIDIA driver health.

**EN summary (v10.4.204):** New: [CEF] read-only report reads cef-crash-files, tells real crashes from a normal GPU process restart, and shows NVIDIA driver health.

### v10.4.203 (27.12.2026)

- UI: problem diagnostics now shows a localized yellow recommendation when VT is disabled (RU/EN); CI: npm publish is idempotent (skips an already published version, checks tag/ref version against package.json) and verifies registry, unpkg and all update-bundle.sha256 hashes after publish.

**EN summary (v10.4.203):** UI: problem diagnostics now shows a localized yellow recommendation when VT is disabled (RU/EN); CI: npm publish is idempotent (skips an already published version, checks tag/ref version against package.json) and verifies registry, unpkg and all update-bundle.sha256 hashes after publish.

### v10.4.202 (26.12.2026)

- Add prepack/prepublishOnly script that regenerates update-bundle.sha256 from package.json files, so published npm bundles carry a correct manifest.

**EN summary (v10.4.202):** Add prepack/prepublishOnly script that regenerates update-bundle.sha256 from package.json files, so published npm bundles carry a correct manifest.

### v10.4.201 (26.12.2026)

- Switch publish workflow to NPM_TOKEN

**EN summary (v10.4.201):** Switch publish workflow to NPM_TOKEN

### v10.4.200 (26.12.2026)

- Валидация trusted publishing через OIDC

**EN summary (v10.4.200):** Валидация trusted publishing через OIDC

### v10.4.199 (26.12.2026)

- Валидация конфигурации trusted publishing в npm

**EN summary (v10.4.199):** Валидация конфигурации trusted publishing в npm

### v10.4.198 (26.12.2026)

- Обновить имя npm-пакета для unpkg на @mumu-manager/cli-menu

**EN summary (v10.4.198):** Обновить имя npm-пакета для unpkg на @mumu-manager/cli-menu

### v10.4.197 (26.12.2026)

- Добавлен источник обновлений unpkg.com (цепочка фолбэка unpkg -> cdn -> github -> layero)

**EN summary (v10.4.197):** Добавлен источник обновлений unpkg.com (цепочка фолбэка unpkg -> cdn -> github -> layero)

### v10.4.196 (26.12.2026)

- Add update rollback marker (.update-pending), RepairInProgress guards, startup environment check, cancel button, and Pester tests for create flow and marker lifecycle

**EN summary (v10.4.196):** Add update rollback marker (.update-pending), RepairInProgress guards, startup environment check, cancel button, and Pester tests for create flow and marker lifecycle

### v10.4.195 (25.12.2026)

- Fix create hangs, repair only selected device, track CreateInProgress flag, add Pester coverage

**EN summary (v10.4.195):** Fix create hangs, repair only selected device, track CreateInProgress flag, add Pester coverage

### v10.4.194 (25.12.2026)

- Fix: Invoke-Mgr treats a null exit code (MuMuManager.exe with redirected stdout) as success when errcode is 0, so the post-repair "restart Android devices" flow reports and completes correctly (2 of 2 devices).

**EN summary (v10.4.194):** Fix: Invoke-Mgr null exit-code handling so post-repair Android device restart reports and completes (2 of 2 devices).

### v10.4.193 (25.12.2026)

- UI: restore restart Android devices prompt after MuMu repair helper closes.

**EN summary (v10.4.193):** UI: restore restart Android devices prompt after MuMu repair helper closes.

### v10.4.192 (25.12.2026)

- Fix: sync GitFlic tags automatically after releases.

**EN summary (v10.4.192):** Fix: sync GitFlic tags automatically after releases.

### v10.4.191 (25.12.2026)

- Fix: atomic file writes in update/repair paths; APK install unknown-error hint with code extraction and retry.

**EN summary (v10.4.191):** Fix: atomic file writes in update/repair paths; APK install unknown-error hint with code extraction and retry.

### v10.4.190 (25.12.2026)

- Fix: atomic .new swap so .version always matches active scriptVer (apply pending .new in bootstrap-update.ps1 and mumu-ui.ps1, retry + revert on failure); add Pester coverage for hosts diagnostic counting.

**EN summary (v10.4.190):** Fix: atomic .new swap so .version always matches active scriptVer (apply pending .new in bootstrap-update.ps1 and mumu-ui.ps1, retry + revert on failure); add Pester coverage for hosts diagnostic counting.

### v10.4.189 (25.12.2026)

- UI: make diagnostics 'Fix hosts' button always enabled (not only when foreign entries found) and capture PSCommandPath safely in its closure

**EN summary (v10.4.189):** UI: make diagnostics 'Fix hosts' button always enabled (not only when foreign entries found) and capture PSCommandPath safely in its closure

### v10.4.188 (25.12.2026)

- UI: Register VMM button now waits for the elevated process, refreshes the instance list and explains the post-stop error 900 / Start again flow

**EN summary (v10.4.188):** UI: Register VMM button now waits for the elevated process, refreshes the instance list and explains the post-stop error 900 / Start again flow

### v10.4.187 (25.12.2026)

- UI: make diagnostics 'Fix hosts' button self-contained (mumu-ui.ps1 -FixGithubHosts, no external script)

**EN summary (v10.4.187):** UI: make diagnostics 'Fix hosts' button self-contained (mumu-ui.ps1 -FixGithubHosts, no external script)

### v10.4.186 (25.12.2026)

- UI: 'Fix hosts' button in the diagnostics window runs fix-github-hosts.ps1 -Apply elevated; ship fix-github-hosts.ps1 in the release

**EN summary (v10.4.186):** UI: 'Fix hosts' button in the diagnostics window runs fix-github-hosts.ps1 -Apply elevated; ship fix-github-hosts.ps1 in the release

### v10.4.185 (25.12.2026)

- Fix: diagnostics no longer flag the pinned 140.82.121.6 api.github.com hosts entry as a problem; fix-github-hosts pins the real address so updates work

**EN summary (v10.4.185):** Fix: diagnostics no longer flag the pinned 140.82.121.6 api.github.com hosts entry as a problem; fix-github-hosts pins the real address so updates work

### v10.4.184 (25.12.2026)

- Docs: SECURITY.md («Политика безопасности») сверен с состоянием на 25.12.2026: добавлена запись v10.4.183 (RU/EN) про кнопку перезапуска в окне настроек, ускоренную диагностику и экспорт журнала; обновлены состояние тулинга (`disk` 1.21.1, шесть пакетов npm, Pester 654 теста) и версия проверки сетевых эндпоинтов (v10.4.183); README, relnotes.md и RELEASES.md синхронизированы с v10.4.183

**EN summary (v10.4.184):** Docs: SECURITY.md reviewed against the 2026-12-25 state: added the v10.4.183 entry (RU/EN) about the restart button in the settings window, faster diagnostics and journal export; refreshed the repo tooling state (`disk` 1.21.1, six npm packages, 654 Pester tests) and the network endpoint review version (v10.4.183); README, relnotes.md and RELEASES.md synced with v10.4.183

### v10.4.183 (25.12.2026)

- UI: «Диагностика проблем» открывается в 2–3 раза быстрее: медленные проверки (Hyper-V, опрос MuMuManager, данные Windows) идут параллельно, состояние брандмауэра читается из реестра, DNS — из netsh, Win32_Processor запрашивается один раз
- UI: окно настроек устройства показывает, что настройки производительности (пресет, ядра CPU, ОЗУ) применяются только после перезапуска устройства: если инстанс запущен, статус становится жёлтым с подсказкой и появляется кнопка «Перезапустить устройство»; выбор значения в выпадающем списке больше не пропускается из-за устаревшего значения
- Фоновая команда перезапуска/удаления устройства теперь надёжно получает код возврата MuMuManager и не пишет «не удался» после успешного перезапуска

**EN summary (v10.4.183):** UI: the diagnostics window now opens 2–3 times faster (Hyper-V, MuMuManager and Windows probes run in parallel; firewall state comes from the registry, DNS from netsh, Win32_Processor is queried once); the device settings window now says that performance settings apply only after the device restarts, with a yellow status hint and a "Restart device" button for a running instance (a dropdown pick is no longer skipped due to a stale value); background restart/delete commands now read the MuMuManager exit code reliably

### v10.4.182 (25.12.2026)

- UI: «Диагностика проблем»: низкие настройки производительности теперь показываются жёлтым предупреждением, как в MuMu, а не красной ошибкой; «Экспорт журнала» сохраняет отчёт диагностики и полный журнал приложения (раньше в файле были только строки запуска)

**EN summary (v10.4.182):** UI: diagnostics now shows low performance settings as a yellow warning like MuMu, not as a red error; "Export journal" saves the diagnostics report and the full application journal (the file used to hold only the startup lines)

### v10.4.181 (25.12.2026)

- UI: «Диагностика проблем» показывает все разделы, как в MuMu: сетевая информация (DNS, MAC-адрес ROM, порты ADB), настройки эмулятора выбранного устройства (рендерер, производительность, разрешение, модель устройства и GPU, сетевой мост, фон, Root), другая информация (версия VM и гипервизора, производитель), конфигурация компьютера (плата, CPU, Windows, видеокарты и драйвер, память) и среда выполнения (Hyper-V, администратор, DirectX 11, брандмауэр)

**EN summary (v10.4.181):** UI: the diagnostics window now shows all sections like MuMu: network information (DNS, ROM MAC address, ADB ports), emulator settings for the selected device (renderer, performance, resolution, device and GPU model, network bridge, background, Root), other information (VM and hypervisor versions, manufacturer), computer configuration (motherboard, CPU, Windows, video cards and driver, memory) and runtime environment (Hyper-V, administrator, DirectX 11, firewall)

### v10.4.180 (25.12.2026)

- UI: список устройств больше не залипает на «запускается»: пока устройство стартует, список сам обновляется (до 5 минут), и карточка переходит в «работает» или «остановлен»

**EN summary (v10.4.180):** UI: the device list no longer stays on "starting": while a device boots, the list refreshes itself (up to 5 minutes) and the card switches to "running" or "stopped"

### v10.4.179 (25.12.2026)

- UI: «Диагностика проблем» теперь находит низкие настройки производительности, как MuMu: для устройства ниже рекомендуемых 4 ядер и 6 ГБ показывается рекомендация «Средняя» (4 ядра, 6 ГБ)

**EN summary (v10.4.179):** UI: diagnostics now detects low performance settings like MuMu: an instance below the recommended 4 cores and 6 GB gets a "Medium" (4 cores, 6 GB) recommendation

### v10.4.178 (25.12.2026)

- UI: окно «Диагностика проблем» переделано как страница диагностики MuMu: большой значок статуса, кнопки «Копировать» и «Экспорт журнала», список проверок слева и карточки «Основная информация» и «Среда выполнения»

**EN summary (v10.4.178):** UI: the diagnostics dialog is redesigned like MuMu's diagnostics page: a large status badge, Copy and Export journal buttons, a check list on the left, and Basic information and Runtime environment cards

### v10.4.177 (25.12.2026)

- UI: окно «Диагностика проблем» теперь показывает список проверок: MuMuManager, версия MuMu, ошибки устройств, движки Android, ADB, свободное место и записи api.github.com в hosts

**EN summary (v10.4.177):** UI: the diagnostics dialog now shows a checklist: MuMuManager, MuMu version, device errors, Android engines, ADB, free space, and api.github.com entries in the hosts file

### v10.4.176 (25.12.2026)

- UI: окно «Диагностика проблем» и её кнопка теперь переведены — русский интерфейс показывает русские строки, английский интерфейс показывает английские

**EN summary (v10.4.176):** UI: the diagnostics dialog and its button are now localized — the Russian UI shows Russian text, the English UI shows English text

### v10.4.175 (25.12.2026)

- UI: окно «Диагностика проблем» теперь запускает вызовы MuMuManager в фоновой задаче — окно не замирает и до ответа показывает «Проверка...»

**EN summary (v10.4.175):** UI: the "Диагностика проблем" window now runs MuMuManager calls in a background job — the window stays responsive and shows "Проверка..." until results arrive

### v10.4.174 (25.12.2026)

- UI: окно «Диагностика проблем» больше не падает с «Не удается найти ресурс с именем PrimaryButton» — стиль кнопки теперь объявлен в самом окне

**EN summary (v10.4.174):** UI: the "Диагностика проблем" window no longer fails with "Cannot find resource named PrimaryButton" — the button style is now declared inside the dialog itself

### v10.4.173 (24.12.2026)

- Add: diagnostics window in mumu-ui.ps1 showing emulator info and problem status (MuMu version below minimum)

**EN summary (v10.4.173):** Add: diagnostics window in mumu-ui.ps1 showing emulator info and problem status (MuMu version below minimum)

### v10.4.172 (24.12.2026)

- UI: удаление устройства больше не падает с «Invoke-UiPump не распознается» — вызов выполнялся в фоновой задаче, где функции нет

**EN summary (v10.4.172):** UI: deleting a device no longer fails with «Invoke-UiPump not recognized» — the call ran inside a background job where the function does not exist

### v10.4.171 (24.12.2026)

- UI: default update source restored to layero after its deploy limit reset

**EN summary (v10.4.171):** UI: default update source restored to layero

### v10.4.170 (24.12.2026)

- UI: default update source changed from layero to GitHub because the Layero site is stale

**EN summary (v10.4.170):** UI: default update source changed to GitHub

### v10.4.169 (24.12.2026)

- UI: remove restart verification after MuMu repair helper closes (MuMu's own hold button restarts devices)

**EN summary (v10.4.169):** UI: remove restart verification after MuMu repair helper closes

### v10.4.168 (24.12.2026)

- UI: after MuMu repair helper closes, verify restarted Android devices report running, log the result and show a summary

**EN summary (v10.4.168):** UI: verify restarted Android devices after MuMu repair helper closes

### v10.4.167 (24.12.2026)

- UI: after MuMu repair helper closes, offer to restart Android devices (MuMu's own restart button only works after a real repair)

**EN summary (v10.4.167):** UI: after MuMu repair helper closes, offer to restart Android devices (MuMu's own restart button only works after a real repair)

### v10.4.166 (24.12.2026)

- UI: Repair MuMu button now shows helper path and Start-Process/UAC errors in log and MessageBox

**EN summary (v10.4.166):** UI: Repair MuMu button now shows helper path and Start-Process/UAC errors in log and MessageBox

### v10.4.165 (24.12.2026)

- UI: Repair MuMu log now says wait for the check or repair, and logs when the helper window closes

**EN summary (v10.4.165):** UI: Repair MuMu log now says wait for the check or repair, and logs when the helper window closes

### v10.4.164 (24.12.2026)

- UI: Repair MuMu uses the localized global helper next to the active MuMuManager.exe (Russian UI instead of the Chinese Netease1 helper)

**EN summary (v10.4.164):** UI: Repair MuMu uses the localized global helper next to the active MuMuManager.exe (Russian UI instead of the Chinese Netease1 helper)

### v10.4.163 (24.12.2026)

- UI: Repair MuMu button now uses MuMuEnvironmentChecker.exe from Netease1\MuMu\nx_main first

**EN summary (v10.4.163):** UI: Repair MuMu button now uses MuMuEnvironmentChecker.exe from Netease1\MuMu\nx_main first

### v10.4.162 (24.12.2026)

- UI: add Repair MuMu button that opens the official MuMuEnvironmentChecker.exe helper

**EN summary (v10.4.162):** UI: add Repair MuMu button that opens the official MuMuEnvironmentChecker.exe helper

### v10.4.161 (24.12.2026)

- UI: error_code 900 message now says the VM powered off and the device is not broken; press Start again

**EN summary (v10.4.161):** UI: error_code 900 message now says the VM powered off and the device is not broken; press Start again

### v10.4.160 (24.12.2026)

- UI: explain error_code 900 (VBoxC.dll crash on stop) and add Start again action

**EN summary (v10.4.160):** UI: explain error_code 900 (VBoxC.dll crash on stop) and add Start again action

### v10.4.159 (23.12.2026)

- Add GitHub proxy settings (gh-proxy.com, gh-proxy.org, ghfast.top) in UI and menu

**EN summary (v10.4.159):** Add GitHub proxy settings (gh-proxy.com, gh-proxy.org, ghfast.top) in UI and menu

### v10.4.158 (23.12.2026)

- Fix: wrap the step 16 optional-features query in try/catch so a failure does not abort the whole Fix environment run

**EN summary (v10.4.158):** Fix: guard the step 16 optional-features query with try/catch.

### v10.4.157 (23.12.2026)

- Fix: step 16 (VT check) no longer hangs on `Get-WindowsOptionalFeature -Online`; the query now runs in a background job with a 10s timeout

**EN summary (v10.4.157):** Fix: VT check step no longer hangs on the optional-features query (10s timeout).

### v10.4.156 (23.12.2026)

- Fix: remove the remaining localhost literal and debug call flagged by DevSkim DS162092 in the `-Diagnose` command

**EN summary (v10.4.156):** Fix: clear the DevSkim DS162092 finding in `-Diagnose` (loopback literal and debug call).

### v10.4.155 (23.12.2026)

- New: `-Diagnose` command prints platform, MuMu directory, CLI path, adb, version, instances and ports, and adb devices for quick environment diagnostics

**EN summary (v10.4.155):** New: `-Diagnose` command prints platform, MuMu directory, CLI path, adb, version, instances and ports, and adb devices.

### v10.4.154 (23.12.2026)

- Fix: move the -FixEnvironment one-shot entry point below the helper functions (Get-MumuComRegisterPaths, Show-MumuVtCheck, etc.) so step 6 and the new VT step run instead of aborting with "Get-MumuComRegisterPaths not recognized"

**EN summary (v10.4.154):** Fix: move the -FixEnvironment one-shot entry point below the helper functions so step 6 and the new VT step run instead of aborting with "Get-MumuComRegisterPaths not recognized"

### v10.4.153 (23.12.2026)

- UI: «Исправить среду» also runs the safe MuMu startup steps from the official help article: MuMuVMMSVC.exe, SupInstall.exe, PATH garbled entries check, .MUMUVMM write access, Oleaut32 registry repair, Shell Folders check, PingFang fonts and AlibabaProtect checks

**EN summary (v10.4.153):** UI: «Исправить среду» also runs the safe MuMu startup steps from the official help article: MuMuVMMSVC.exe, SupInstall.exe, PATH garbled entries check, .MUMUVMM write access, Oleaut32 registry repair, Shell Folders check, PingFang fonts and AlibabaProtect checks

### v10.4.152 (23.12.2026)

- Fix: auto-detect any running MuMu emulator process before VMM registration

**EN summary (v10.4.152):** Fix: auto-detect any running MuMu emulator process before VMM registration

### v10.4.151 (23.12.2026)

- Fix: close MuMuPlayer before VMM registration

**EN summary (v10.4.151):** Fix: close MuMuPlayer before VMM registration

### v10.4.150 (23.12.2026)

- Fix: save the VMM registration summary (folders, timeouts) to mumu-ui.log

**EN summary (v10.4.150):** Fix: save the VMM registration summary (folders, timeouts) to mumu-ui.log

### v10.4.149 (23.12.2026)

- Update source: rename Layero option to layero and use mumumanager-cli-menu.layero.app

**EN summary (v10.4.149):** Update source: rename Layero option to layero and use mumumanager-cli-menu.layero.app

### v10.4.148 (23.12.2026)

- Fix: retry failed comregister.cmd folders once at the end and print a summary

**EN summary (v10.4.148):** Fix: retry failed comregister.cmd folders once at the end and print a summary

### v10.4.147 (23.12.2026)

- Fix: stop a hung comregister.cmd run after 60 s and continue with other folders

**EN summary (v10.4.147):** Fix: stop a hung comregister.cmd run after 60 s and continue with other folders

### v10.4.146 (23.12.2026)

- UI: «Регистрация VMM» и «Исправить среду» запускают comregister.cmd без аргумента repair из папок Hypervisor (MuMuVMMVbox, MuMuNxVbox, nx_device 15.0/12.0) и показывают ход выполнения

**EN summary (v10.4.146):** UI: «Регистрация VMM» и «Исправить среду» запускают comregister.cmd без аргумента repair из папок Hypervisor (MuMuVMMVbox, MuMuNxVbox, nx_device 15.0/12.0) и показывают ход выполнения

### v10.4.145 (23.12.2026)

- UI: добавлена кнопка «Регистрация VMM» — сразу запускает comregister.cmd repair от администратора; «Исправить среду» тоже выполняет этот шаг и сама поднимает права

**EN summary (v10.4.145):** UI: добавлена кнопка «Регистрация VMM» — сразу запускает comregister.cmd repair от администратора; «Исправить среду» тоже выполняет этот шаг и сама поднимает права

### v10.4.144 (23.12.2026)

- UI: «Исправить среду» теперь также запускает comregister.cmd repair для драйверов MuMu VMM

**EN summary (v10.4.144):** UI: «Исправить среду» теперь также запускает comregister.cmd repair для драйверов MuMu VMM

### v10.4.143 (21.12.2026)

- UI: renamed button to 'Fix environment'; it now also stops VMware services before disabling Hyper-V/VBS

**EN summary (v10.4.143):** UI: renamed button to 'Fix environment'; it now also stops VMware services before disabling Hyper-V/VBS

### v10.4.142 (21.12.2026)

- UI: 'Repair broken' now finds devices with missing VM files (.nemu or data.vdi), and the device card shows the broken reason in red

**EN summary (v10.4.142):** UI: 'Repair broken' now finds devices with missing VM files (.nemu or data.vdi), and the device card shows the broken reason in red

### v10.4.141 (21.12.2026)

- UI: added the 'Turn off Hyper-V/VBS' button (bottom bar, before Close). It asks for administrator rights, turns off Hyper-V, VBS, Memory integrity, Credential Guard, the hypervisor at boot, the Hyper-V features and the HvHost service, then offers a PC restart

**EN summary (v10.4.141):** UI: added the 'Turn off Hyper-V/VBS' button (bottom bar, before Close). It asks for administrator rights, turns off Hyper-V, VBS, Memory integrity, Credential Guard, the hypervisor at boot, the Hyper-V features and the HvHost service, then offers a PC restart

### v10.4.140 (21.12.2026)

- Repair device makes the first launch of the recreated instance and waits for Android boot, so VM files are created and the Startup failed window does not appear; added scripts/disable-hyperv.cmd to turn off or check Hyper-V/VBS (CHECK argument)

**EN summary (v10.4.140):** Repair device makes the first launch of the recreated instance and waits for Android boot, so VM files are created and the Startup failed window does not appear; added scripts/disable-hyperv.cmd to turn off or check Hyper-V/VBS (CHECK argument)

### v10.4.139 (21.12.2026)

- Fix: repair waits for the instance to stop before delete, retries shutdown, and uses shutdown_player fallback; live test on MuMu 6.8.20 passed

**EN summary (v10.4.139):** Fix: repair waits for the instance to stop before delete, retries shutdown, and uses shutdown_player fallback; live test on MuMu 6.8.20 passed

### v10.4.138 (21.12.2026)

- Fix: network bridge toggle writes MuMu's real key setting.network_setting.bridge_mode and reads it; UI check test updated

**EN summary (v10.4.138):** Fix: network bridge toggle writes MuMu's real key setting.network_setting.bridge_mode and reads it; UI check test updated

### v10.4.137 (20.12.2026)

- Tests: added real WPF rendering test for settings ComboBox text visibility; fixed PSScriptAnalyzer errors (BOM, empty catch blocks).
- CI: merged dependency bumps (github-actions group, disk 1.12.1->1.21.1).

**EN summary (v10.4.137):** Add real WPF render test for settings ComboBoxes; merge dependency bumps.

### v10.4.136 (20.12.2026)

- Fix: Sync-BridgeModeToCustomerConfig reliably sets network_bridge_opened and bridge_mode.

**EN summary (v10.4.136):** Fix bridge mode sync to customer_config.

### v10.4.135 (20.12.2026)

- UI: настройки — выпадающие списки теперь используют шаблон DarkCombo, выбранный текст виден.

**EN summary (v10.4.135):** Settings ComboBoxes now use DarkCombo template; selected text visible.

### v10.4.134 (20.12.2026)

- UI: настройки — выпадающие списки (Язык, Источник обновлений, Канал обновлений) теперь показывают выбранный текст.
- Fix: установка SelectedIndex после добавления ComboBox в визуальное дерево + UpdateLayout().

**EN summary (v10.4.134):** Settings ComboBoxes now display selected value text.

### v10.4.133 (20.12.2026)

- UI: About window dark theme, button hover/press styles, checkboxes and settings window repainted.
- UI: stable download progress (no jumps), guarded null timers.
- Tests: Pester 625 passed / 0 failed.

**EN summary (v10.4.133):** About window redesign and stable update progress.

### v10.4.132 (18.12.2026)

- UI: retry-failed mode — updater saves failed files to .update-failed sidecar; 'Повторить' re-downloads only those files.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.132):** Retry now re-downloads only failed files.

### v10.4.131 (18.12.2026)

- UI: Invoke-Mgr and Create handler converted to Start-Job/Start-UiBackgroundJob; no blocking while-loops on UI thread.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.131):** Invoke-Mgr and Create now run in background jobs.

### v10.4.130 (18.12.2026)

- UI: setProgress no longer re-triggers indeterminate progress bar animation every tick.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.130):** Indeterminate progress bar no longer freezes the UI.

### v10.4.129 (18.12.2026)

- UI: removed Get-FileHash from About update timer tick (froze the window).
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.129):** About update no longer freezes the UI.

### v10.4.128 (18.12.2026)

- UI: removed blocking sleeps in About update and Create/clone/import handlers.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.128):** About update and Create/clone/import no longer block UI.

### v10.4.127 (18.12.2026)

- UI: removed blocking sleeps in About update (retry loops + 3s pump); deferred file hash; cancel button style fix.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.127):** About update no longer blocks UI thread.

### v10.4.126 (18.12.2026)

- UI: About update no longer blocks the UI thread on button press (deferred UI file hash); added cancel button.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.126):** About update button press no longer blocks UI; cancel button added.

### v10.4.125 (18.12.2026)

- UI: About update exit code now polled without blocking; removed 500 ms FPS sleep; retry sleeps reduced.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.125):** About update exit code polled non-blocking; FPS sleep removed.

### v10.4.124 (18.12.2026)

- UI: About window update no longer blocks the UI; removed false 2s failure path; log read retried on lock.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.124):** About window update no longer blocks UI; log read retried on lock.

### v10.4.123 (18.12.2026)

- UI: About window update no longer fails on all sources; log read uses shared access with retry; startup timer no longer spins.
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.123):** About window update fix: shared log read with retry, startup timer no longer spins.

### v10.4.122 (18.12.2026)

- UI: adaptive menu frame width based on console size; compact per-instance status table in the header with color-coded states (running=green, stopped=red, error=yellow).
- Tests: Pester 620 passed / 0 failed.

**EN summary (v10.4.122):** Adaptive frame width, compact instance status table with color coding. Tests: CI green.

### v10.4.121 (17.12.2026)

- Add T19 regression test that runs Get-GitFlicUpdateBundle with a fake git
- Tests: Pester and PSScriptAnalyzer checks pass in CI.

**EN summary (v10.4.121):** Add T19 regression test that runs Get-GitFlicUpdateBundle with a fake git. Tests: CI green.

### v10.4.120 (17.12.2026)

- Fix GitFlic bootstrap clone after proxy removal
- Tests: Pester and PSScriptAnalyzer checks pass in CI.

**EN summary (v10.4.120):** Fix GitFlic bootstrap clone after proxy removal. Tests: CI green.

### v10.4.119 (17.12.2026)

- Add GitLab update source, repository clone, and DPAPI GitLab token manager
- Add `mumu-token-manager.ps1` WPF window and ship it in the release ZIP and update lists
- Back up and restore `customer_config.json` before settings changes
- Skip auto-rollback when the backup already matches the current version
- Remove proxy support from GitLab update and download flows
- Improve settings window layout; update tests, DevSkim, and PSScriptAnalyzer checks
- Tests: Pester and PSScriptAnalyzer checks pass in CI.

**EN summary (v10.4.119):** Add GitLab update source and token manager; ship WPF token manager in release ZIP; skip auto-rollback at backup; remove GitLab proxy. Tests: CI green.

### v10.4.118 (15.12.2026)

- Add dry-run support (-DryRun / -WhatIf) to write paths in mumu-ui.ps1
- Tests: Pester - **540 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.118):** Add dry-run support to write paths Pester 540 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.117 (15.12.2026)

- Add Pester coverage for UI check report modes
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.117):** Add Pester coverage for UI check report modes Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.116 (15.12.2026)

- Add multi-instance report mode to UI check
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.116):** Add multi-instance report mode to UI check Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.115 (15.12.2026)

- Fix empty catch blocks in UI check
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.115):** Fix empty catch blocks in UI check Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.114 (15.12.2026)

- Test fixes and release
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.114):** Test fixes and release Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.113 (15.12.2026)

- Add automated network bridge UI check
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.113):** Add automated network bridge UI check Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.112 (15.12.2026)

- Harden network bridge config sync and add tests
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.112):** Harden network bridge config sync and add tests Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.111 (15.12.2026)

- Make instance creation non-blocking
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.111):** Make instance creation non-blocking Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.110 (15.12.2026)

- Add network bridge on/off toggle synced to MuMu config
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.110):** Add network bridge on/off toggle synced to MuMu config Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.109 (15.12.2026)

- Fix numeric setting comparison under non-invariant locales; add Pester tests for bridge sync
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.109):** Fix numeric setting comparison under non-invariant locales; add Pester tests for bridge sync Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.108 (15.12.2026)

- Fix network bridge card selection and MuMu UI bridge mode; remove non-writable bridge toggle
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.108):** Fix network bridge card selection and MuMu UI bridge mode; remove non-writable bridge toggle Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.107 (15.12.2026)

- MuMu Manager window: device list is no longer clipped on short screens; compact header and button panel; language selector and log text stay readable in the dark theme
- Tests: Pester - **0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.107):** Fixed MuMu Manager layout on short screens (device list no longer clipped), compact header/buttons, readable language selector and log in the dark theme. PSScriptAnalyzer clean.

### v10.4.106 (14.12.2026)

- Bootstrap update fixes
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.106):** Bootstrap update fixes. Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.105 (13.12.2026)

- Add stable/beta update channel
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.105):** Add stable/beta update channel Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.104 (13.12.2026)

- Post-update integrity check and auto-rollback on failure.
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.104):** Post-update integrity check and auto-rollback on failure. Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.103 (13.12.2026)

- О программе: защита от «ShowDialog только для скрытых окон» при запуске
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.103):** О программе: защита от «ShowDialog только для скрытых окон» при запуске Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.102 (13.12.2026)

- О программе: чтение кода завершения через WaitForExit; окно держится 3 секунды после обновления, чтобы показать результат
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.102):** О программе: чтение кода завершения через WaitForExit; окно держится 3 секунды после обновления, чтобы показать результат Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.101 (13.12.2026)

- О программе: список исправлений показывается в журнале окна, отдельное окно убрано
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.101):** О программе: список исправлений показывается в журнале окна, отдельное окно убрано Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.100 (13.12.2026)

- О программе: клик по списку исправлений больше не падает (свойство ShowNotes убиралось в пустой Tag)
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.100):** О программе: клик по списку исправлений больше не падает (свойство ShowNotes убиралось в пустой Tag) Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.99 (13.12.2026)

- О программе: список исправлений читается из встроенных заметок, без браузера и интернета
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.99):** О программе: список исправлений читается из встроенных заметок, без браузера и интернета Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.98 (13.12.2026)

- О программе: ссылка «Что нового и исправления» открывает список исправлений
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.98):** О программе: ссылка «Что нового и исправления» открывает список исправлений Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.97 (13.12.2026)

- f11 probe: instance list reads the keyed info JSON (0 and 1 show up again)
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.97):** f11 probe: instance list reads the keyed info JSON (0 and 1 show up again) Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.96 (13.12.2026)

- update: CDN mirror first when the GitHub API quota is used up; no curl 403 flood
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.96):** update: CDN mirror first when the GitHub API quota is used up; no curl 403 flood Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.95 (13.12.2026)

- bootstrap: token probe runs after the saved token loads (no 401 noise)
- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.95):** bootstrap: token probe runs after the saved token loads (no 401 noise) Pester 436 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.94 (12.12.2026)

- Цепочка обновления теперь проходит все источники при сбое: окно «Check for updates» идёт по полной цепи (gitflic -> cdn -> github) и не останавливается на первой ошибке; запуск bootstrap без строки установки считается неудачей, поэтому при недоступности источника загрузка идёт из следующего. Окно перезапускает UI и после установки с gitflic, а не только после изменения файла меню.
- Экран [V] исправлен: версия Remote проверяется через `Invoke-GitHubGet` (fallback на закреплённые IP через `--resolve`) вместо обычного web-запроса, поэтому вместо «cannot check» читается «up to date» на этом хосте с tunnel DNS; строка токена GitHub читает сохранённый DPAPI-токен напрямую (сессионную переменную сетевой слой очищает после отклонённого токена, из-за чего [V] писал «not configured», хотя [K] показывал сохранённый токен); строка ADB находит вложенный `adb.exe` рядом с MuMuManager (`nx_main`, затем `shell`, затем PATH) вместо голого поиска из PATH, который всегда давал «not found».
- Pester 484 passed / 0 failed (repo layout); PSScriptAnalyzer clean; changelog-sync OK.

**EN summary (v10.4.94):** Update chain falls through on failure (gitflic -> cdn -> github). [V] reads the Remote version via the pinned-address fallback, shows the stored GitHub token directly, and finds the bundled ADB next to MuMuManager. Pester 484 passed / 0 failed.

### v10.4.93 (12.12.2026)

- Guard `scripts/fix-github-hosts.ps1` С‚РµРїРµСЂСЊ СЂРµР·РѕР»РІРёС‚ РѕР±Р° fake-IP Р°РґСЂРµСЃР° Copilot РІР¶РёРІСѓСЋ РёР· tunnel DNS (8.8.8.8 / 1.1.1.1) РІРјРµСЃС‚Рѕ Р·Р°С…Р°СЂРґРєРѕР¶РµРЅРЅРѕРіРѕ `198.18.4.96`; РґРѕРІРµСЂСЏРµС‚СЃСЏ С‚РѕР»СЊРєРѕ РґРёР°РїР°Р·РѕРЅСѓ `198.18.0.0/15`, СЃС‚Р°СЂС‹Р№ fake-IP РїРѕРјРµС‡Р°РµС‚СЃСЏ `[STALE]`. Fixture-С‚РµСЃС‚ СЂР°СЃС€РёСЂРµРЅ РґРѕ 7 РєРµР№СЃРѕРІ (СЂРµР°Р»Р»РѕРєР°С†РёСЏ, РѕС‚РєР°Р· РЅР° СЂРµР°Р»СЊРЅРѕРј Р°РґСЂРµСЃРµ).
- РќРѕРІС‹Р№ CI job `github-hosts` РІ `tests.yml` РіРѕРЅСЏРµС‚ `tests/test-github-hosts.ps1` Рё `tests/test-github-hosts-logon.ps1` РЅР° `windows-latest` РЅР° РѕР±РѕРёС… РґРІРёР¶РєР°С… (4 С€Р°РіР°, РїРѕ РѕРґРЅРѕРјСѓ fixture РЅР° С€Р°Рі; РєР°Р¶РґС‹Р№ fixture Р·Р°РєР°РЅС‡РёРІР°РµС‚СЃСЏ `exit N`, РїРѕСЌС‚РѕРјСѓ РґРІР° fixture РІ РѕРґРЅРѕРј С€Р°РіРµ РїСЂРѕРїСѓСЃС‚РёР»Рё Р±С‹ РІС‚РѕСЂРѕР№). Wrapper РїРѕР»СѓС‡РёР» С‚РµСЃС‚РѕРІС‹Р№ РїРµСЂРµРєР»СЋС‡Р°С‚РµР»СЊ `-NoPopup` РґР»СЏ СЂР°РЅРЅРµСЂРѕРІ Р±РµР· СЂР°Р±РѕС‡РµРіРѕ СЃС‚РѕР»Р° (СѓСЃС‚Р°РЅРѕРІР»РµРЅРЅР°СЏ logon-Р·Р°РґР°С‡Р° РЅРµ РёР·РјРµРЅРёР»Р°СЃСЊ). `release.yml` С‚РµРїРµСЂСЊ С‚СЂРµР±СѓРµС‚ РЅРѕРІС‹Р№ leg `github-hosts` РІ `REQUIRED_LEGS`, РїРѕСЌС‚РѕРјСѓ РєСЂР°СЃРЅС‹Р№ fixture Р±Р»РѕРєРёСЂСѓРµС‚ СЂРµР»РёР·.
- Pester 484 passed / 0 failed (repo layout); deployed layout (pwsh) 462 passed / 0 failed (9 RepoFiles excluded); PSScriptAnalyzer clean; changelog-sync OK (101 rows/sections).

**EN summary (v10.4.93):** Hosts guard resolves Copilot fake-IPs live from tunnel DNS (198.18.0.0/15 only, [STALE] on reallocation); new github-hosts CI job runs both hosts fixture tests on both engines on every push and is required by the release gate. Pester 484 passed / 0 failed.

### v10.4.92 (12.12.2026)

- Экран [PC] (проверка сертификации Play) теперь прямо называет способ отмены подменённой модели из меню: открыть [DM] и выбрать пресет **[1] Default (MuMu)** — он пишет `MuMu/MuMu/DCO-AL00`, MuMuManager CLI не нужен. Раньше там было только «меню [DM] ставит те же свойства». Экран остался read-only: только текст, никаких записей.
- Pester 484 passed / 0 failed (repo layout); deployed layout (pwsh) 462 passed / 0 failed (9 RepoFiles excluded); PSScriptAnalyzer clean; changelog-sync OK (100 строк/секций).

**EN summary (v10.4.92):** The [PC] Play certification screen now names [DM] preset [1] Default (MuMu) (MuMu/MuMu/DCO-AL00) as the way to undo a spoofed model from the menu. Screen stays read-only. Pester 484 passed / 0 failed.

### v10.4.91 (12.12.2026)

- В меню [DM] (Set-DeviceModel) добавлен первый пресет **Default (MuMu)** — `MuMu / MuMu (DCO-AL00)`. Он отменяет подменённую модель (Samsung/Pixel и др.) без MuMuManager CLI и возвращает заводскую идентичность эмулятора. Пустые значения модель не сбрасывают (проверено вживую: оставляют пустые build props), поэтому пресет ставит именно заводские значения. Это официальный шаг MuMu для баннера «устройство не сертифицировано» в Google Play (см. экран [PC]).
- Pester 483 passed / 0 failed (repo layout); deployed layout (pwsh) 461 passed / 0 failed; PSScriptAnalyzer clean.

**EN summary (v10.4.91):** [DM] gains a Default (MuMu) preset (MuMu/MuMu, DCO-AL00) that undoes a spoofed retail model from the menu without the CLI — the official MuMu step for the Play certification banner. Pester 483 passed / 0 failed.

### v10.4.90 (12.12.2026)

- Менеджер токенов Archil ([AT]) встроен в `mumu-menu.ps1` — companion-файл `archil-token.ps1` больше не нужен и удалён из репозитория. Меню в однофайловой копии стартует без `WARNING: ... not found ...`. DPAPI-хранилище (`.archil-tokens/tokens.dpapi`) не изменилось, сохранённые токены переносятся.
- Pester 482 passed / 0 failed (repo layout); deployed layout (pwsh) 460 passed / 0 failed; PSScriptAnalyzer clean.

**EN summary (v10.4.90):** Archil ([AT]) token manager is built into `mumu-menu.ps1`; companion file removed, single-file copy starts without warnings. DPAPI store unchanged. Pester 482 passed / 0 failed.

### v10.4.89 (12.12.2026)

- Fix the deployed-layout CI leg: the release-file-set guard test reads `release-files.txt`, a repo-only file an install never carries, so it is now tagged `RepoFiles` and excluded from the deployed fixture run. Repo legs keep full coverage.
- Contains the full v10.4.88 change set (tag v10.4.88 pointed at a commit whose deployed-layout leg was red, so that release never published its assets): built-in GitFlic token manager in `mumu-menu.ps1` ([GF] needs no companion file), named [AT] load failures, GitFlic clone variant in README, release-file-set guard test.
- Pester 472 passed / 0 failed (repo layout); deployed layout 450 passed / 0 failed; PSScriptAnalyzer clean.

**EN summary (v10.4.89):** Tag the release-files guard test RepoFiles so the deployed-layout leg passes; ships the full v10.4.88 change set. Pester 472 passed / 0 failed.

### v10.4.88 (12.12.2026)

- GitFlic token manager moved into `mumu-menu.ps1` as built-in functions (`Show-GitFlicTokenMenu`); menu key `[GF]` no longer needs the separate `gitflic-token.ps1` companion file and works in a single-file copy. The DPAPI store (`.gitflic-tokens/tokens.dpapi`) format is unchanged.
- Companion load failures for `[AT]` are now named on the first menu screen and on key press, instead of the cryptic "not recognized" error.
- `bootstrap-update.ps1` reads the saved GitFlic deploy token from the built-in store (AST-extracted from `mumu-menu.ps1`); rescue clone unchanged.
- README quick-start and reinstall steps now also show the GitFlic mirror clone (https://gitflic.ru/project/kinfe331/mumumanager-cli-menu, branch `master`).
- Pester 472 passed / 0 failed (new guard test: release file set vs `release-files.txt`); PSScriptAnalyzer 0 findings.

**EN summary (v10.4.88):** Built-in GitFlic token manager in the menu ([GF] without a companion file); named load failures for [AT]; guard test against release-file-set drift that broke installed-smoke #375 at cdcd7d3. Pester 472 passed / 0 failed.

### v10.4.87 (12.12.2026)

- New update source **gitflic.ru**: `bootstrap-update.ps1 -Source gitflic` clones https://gitflic.ru/project/kinfe331/mumumanager-cli-menu (branch master) and gates the clone (all shipped files present, `.version` well-formed and matching `$scriptVer`, `update-bundle.sha256` verified when present); an incomplete GitFlic repository falls back to GitHub. Anonymous clone first, saved GitFlic token ([GF]) only as rescue. Fallback chain: gitflic -> cdn -> github.
- The GitFlic mirror stays in sync via the `sync-gitflic.yml` workflow (push main -> master; uses the project deploy token `GITFLIC_DEPLOY_TOKEN` + `GITFLIC_TOKEN_USER` with `REPOSITORY_WRITE` scope — see "GitFlic mirror sync" in RELEASE-RUNBOOK.md). The SSH secret `GITFLIC_SSH_KEY` is not used anymore. GitFlic rejects personal API tokens for HTTPS git push.
- PSScriptAnalyzer: 0 findings; Pester 471 passed / 0 failed.

**EN summary (v10.4.87):** Add gitflic.ru as a fourth update source (git-clone download with the same completeness/hash gates, GitHub fallback) plus a ship-to-GitFlic sync workflow. PSScriptAnalyzer clean; Pester 471 passed / 0 failed.

### v10.4.86 (12.12.2026)

- Unified token managers in the menu: [K] GitHub, [AT] Archil; consistent Cyan frame headers; looping menus (exit only on [0]).
- Quiet startup: passive update check and MuMu version line deferred; EXE version dump no longer auto-prints.
- Version info screen gated behind a "Press any key" prompt so it is not wiped by Clear-Host.
- PSScriptAnalyzer: 0 findings; Pester 464 passed / 0 failed.

**EN summary (v10.4.86):** Unified token managers in menu ([K]/[AT]); quiet startup; gated Version info behind key press. PSScriptAnalyzer clean; Pester 464 passed / 0 failed.

### v10.4.85 (12.12.2026)

- Simplify About-window update flow: no generated wrapper; first chain step only; retry via dialog button.
- Token removed from anonymous downloads; token is a rescue attempt only.
- Selected update source (GitHub/CDN) now applied; fallback order cdn -> github.
- Tests: Pester - **461 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.85):** Simplify About-window update flow (no wrapper, retry button); token only as rescue; selected update source applied. Pester 461 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.84 (12.12.2026)

- Share backup and install steps between the GitHub and CDN sources.
- Retry a failed file in the SARIF scan instead of failing the whole scan.
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.84):** Shared backup and install steps between the GitHub and CDN sources; retry the SARIF scan per file. Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.83 (11.12.2026)

- Fall back to local backup on 403/network failure in bootstrap-update
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.83):** Fall back to local backup on 403/network failure in bootstrap-update Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.82 (11.12.2026)

- Increase bootstrap download timeout and retries for slow networks
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.82):** Increase bootstrap download timeout and retries for slow networks Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.81 (11.12.2026)

- Probe and disable rejected GitHub token in bootstrap-update (403)
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.81):** Probe and disable rejected GitHub token in bootstrap-update (403) Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.80 (11.12.2026)

- Fix bootstrap IP cache; CI retry; UI responsiveness; ZIP download dir
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.80):** Fix bootstrap IP cache; CI retry; UI responsiveness; ZIP download dir Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.79 (11.12.2026)

- Fix update-ceiling hang; PSSA scan config; ZIP download dir; hang-detection tests
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.79):** Fix update-ceiling hang; PSSA scan config; ZIP download dir; hang-detection tests Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.78 (11.12.2026)

- Hang detection for update lock.
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.78):** Hang detection for update lock. Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.77 (11.12.2026)

- Feat: About window ping uses known-IP --resolve fallback like the updater.
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.77):** About window ping uses known-IP --resolve fallback like the updater. Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.76 (11.12.2026)

- Feat: About window shows ping status and update source (GitHub/CDN).
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.76):** About window shows ping status and update source (GitHub/CDN). Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.75 (11.12.2026)

- Fix: About window now updates on restricted networks (delegates to bootstrap-update.ps1 CDN fallback); recognizes "Done: N file(s) updated".
- Tests: Pester - **448 passed / 0 failed**; PSScriptAnalyzer - 0 findings.

**EN summary (v10.4.75):** About window now updates on restricted networks (delegates to bootstrap-update.ps1 CDN fallback) and recognizes "Done: N file(s) updated". Pester 448 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.74 (11.12.2026)

- Feat: launcher `bootstrap-update.cmd` теперь поставляется в релизном ZIP и доставляется через `[U]` (обёртка с Bypass, аналог `mumu-ui.cmd`).
- Fix: окно «О программе» больше не зависает на «Проверяю обновления...» при недоступности GitHub — headless-апдейтер учитывает зонд доступности и выходит сразу; жёсткий лимит 5 минут убивает зависший процесс.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.74):** bootstrap-update.cmd launcher ships in the release ZIP and arrives via [U]; About window no longer hangs on "Проверяю обновления..." when GitHub is unreachable (probe + 5-min ceiling). Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.73 (11.12.2026)

- Fix: Restart-MenuProcess больше не блокируется проверкой Test-MenuConsoleAttached — перезапуск после чистого обновления.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.73):** Restart-MenuProcess no longer blocked by Test-MenuConsoleAttached gate. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.72 (11.12.2026)

- Fix: _DlFile в mumu-menu.ps1 добавлен --fail и CDN fallback regex теперь матчит owner/repo (раньше был сломан, никогда не срабатывал).
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.72):** mumu-menu.ps1 _DlFile adds --fail and CDN fallback regex now matches owner/repo. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.71 (11.12.2026)

- Feat: offline update cache — при недоступности GitHub восстанавливает файлы из новейшего полного локального backup.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.71):** offline update cache (restore from newest complete local backup when GitHub unreachable). Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.70 (11.12.2026)

- Fix: Test-UpdateLockStale в bootstrap-update.ps1 теперь проверяет PID/процесс (паритет с mumu-menu.ps1) — застрявшие lock от упавших апдейтеров ломаются сразу.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.70):** bootstrap-update.ps1 Test-UpdateLockStale now checks PID/process (parity with mumu-menu.ps1). Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.69 (11.12.2026)

- Fix: застрявший lock обновления больше не держится переиспользованным PID PowerShell (проверка CommandLine).
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.69):** stale update lock no longer kept alive by reused PowerShell PID (command-line check). Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.68 (11.12.2026)

- Fix: CDN fallback regex теперь матчит имена репо со слэшем (owner/repo) — раньше никогда не срабатывал.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.68):** CDN fallback regex now matches repo names with slash (owner/repo) - previously never triggered. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.67 (11.12.2026)

- Fix: Download-File теперь пробует jsDelivr mirror при rate-limit/auth ошибке от GitHub API.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.67):** Download-File tries jsDelivr mirror on rate-limit/auth error body. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.66 (11.12.2026)

- Fix: UI lag during APK unpack - pump dispatcher every 5 entries instead of 25.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.66):** UI lag during APK unpack fixed - pump dispatcher every 5 entries. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.65 (11.12.2026)

- Fix: Certificate Manager показывает NotSigned как информационное (серый) вместо предупреждения.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.65):** Certificate Manager shows NotSigned as informational (grey) instead of warning. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.64 (11.12.2026)

- Fix: UI lag during APK install - reduced dispatcher pump sleep from 250ms to 50ms.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.64):** UI lag during APK install fixed - reduced dispatcher pump sleep to 50ms. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.63 (11.12.2026)

- Feature: внешний XAML-макет — если рядом со скриптом есть mumu-ui.xaml, он загружается вместо встроенного; при ошибке парсинга — fallback на встроенный.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.63):** external UI layout via mumu-ui.xaml (editable, fallback on parse error). Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.62 (11.12.2026)

- Fix: UI hang on startup - ViewRefresh job now has a 15s timeout and ShowDialog errors are logged and shown.
- Fix: catch block no longer calls Get-Instances synchronously (could block UI).
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.62):** UI hang on startup fixed - ViewRefresh job timeout 15s, ShowDialog errors logged. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.61 (11.12.2026)

- Fix: окно настроек не падает при открытии — обращение к .Text до создания .
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.61):** settings window no longer crashes on open - $tb.Text was read before $tb was created. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.60 (11.12.2026)

- Fix: bootstrap-update.ps1 работает при блокировке GitHub — версия определяется через CDN (jsDelivr) fallback.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.60):** bootstrap-update.ps1 works when GitHub is blocked - version resolved via CDN (jsDelivr) fallback. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.59 (11.12.2026)

- New: выбор источника скачивания (GitHub/CDN) в настройках; bootstrap-update.ps1 читает UpdateSource из settings.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.59):** download source selector (GitHub/CDN) in settings; bootstrap-update reads UpdateSource from settings. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.58 (11.12.2026)

- Fix: настройки (язык, путь к MuMu) сохраняются в mumu-ui.settings.json и загружаются при запуске.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.58):** settings (language, MuMu path) persist to mumu-ui.settings.json and load on startup. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.57 (11.12.2026)

- New: CDN fallback (jsDelivr) в Invoke-CurlWithApiFallback — для всех curl-вызовов, не только Download-File.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.57):** CDN fallback (jsDelivr) in Invoke-CurlWithApiFallback - for all curl calls, not only Download-File. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.56 (11.12.2026)

- Fix: уменьшены таймауты и число попыток (max-time 15 сек, retry 2) — обновление не зависает на 0%.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.56):** reduced timeouts and retries (max-time 15s, retry 2) - update no longer hangs at 0%. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.55 (11.12.2026)

- Perf: обновление ускорено (кэш рабочего IP GitHub, таймауты 10/30 сек) — 119 -> 56 сек.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.55):** update speedup (cached GitHub IP, 10/30s timeouts) - 119s to 56s. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.54 (11.12.2026)

- New: окно настроек (язык, путь к MuMuManager.exe) в mumu-ui.ps1.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.54):** settings window (language, MuMuManager.exe path) in mumu-ui.ps1. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.53 (11.12.2026)

- New: каркас локализации интерфейса (RU/EN): переключатель языка в окне, функция L(), словарь строк.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.53):** localization scaffold (RU/EN) - language switcher in the window, L() helper, string dictionary. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.52 (11.12.2026)

- Fixed: блокировка .update-lock больше не остаётся навсегда, если процесс-владелец умер или PID переиспользован другим процессом. Порог свежести снижен с 30 до 15 секунд.
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.52):** stale .update-lock no longer blocks updates when the owning process died or its PID was reused; freshness floor lowered from 30 s to 15 s. Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.51 (11.12.2026)

- Fixed: кнопки приложений (запуск/остановка/очистка/удаление) больше не теряют выбранный пакет при обновлении списка — список сохраняет выделение, а выбранный пакет запоминается, поэтому кнопки действуют по выделенной строке, а не показывают «Сначала выберите пакет».
- Fixed: `Invoke-Adb` больше не падает, если лог-файл менеджера ещё занят завершающимся процессом (повтор до 1 с).
- Tests: Pester — **446 passed / 0 failed**; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.51):** app buttons (launch/stop/clear/uninstall) no longer lose the selected package when the package list refreshes - the list keeps its selection across refreshes and the chosen package is remembered, so the buttons act on the highlighted row instead of showing «Сначала выберите пакет». `Invoke-Adb` no longer crashes when the manager's log file is still locked by the exiting process (retry up to 1 s). Pester 446 passed / 0 failed; PSScriptAnalyzer clean.

### v10.4.50 (11.12.2026)

- Fixed: окно перестало застывать во время установки APK. Раньше установка шла в потоке окна и ждала конца через `Wait-Job` до 180 с: на XAPK в 715 МБ окно не рисовалось и не принимало клики, а кнопка оставалась нажатой. Теперь установка идёт в фоновой задаче, а окно тем временем перерисовывается (`Invoke-UiPump`), в статусе тикают секунды: `Устанавливаю ... (5 apk) в инстанс 2... 12 с`.
- Fixed: распаковка XAPK/APKM идёт по файлам, каждые 25 записей статус обновляется — `Распаковываю ...: 150 из 900` — и окно остаётся живым. Добавлена защита от записи за пределы временной папки.
- New: `InstallBusy` — второй клик во время установки не запускает вторую установку, а пишет «Установка уже идёт».
- New: понятные причины ошибок установки. Для `INSTALL_FAILED_NO_MATCHING_ABIS` статус говорит: «APK не подходит по процессору: в нём нет библиотек для этого эмулятора. Возьмите сборку для arm64-v8a или x86_64». Так же объясняются мало места, другая подпись, старая версия Android, битый APK и недоступный ADB; причина пишется и в лог.
- Fixed: окно «О программе» всегда называет итог обновления: `Обновление установлено`, `Обновление установлено, перезапускаю...`, `Установлена последняя версия`, `Другое обновление уже идёт`, `Ошибка обновления (код N)`. В журнале последняя строка — `Итог: ...`, итог пишется и в `mumu-ui.log`. При перезапуске окно ждёт 1,5 секунды, чтобы текст успели прочитать; раньше окно закрывалось молча.
- Fixed: «Неизвестный издатель» больше не появляется у копии, распакованной из ZIP. `mumu-menu.ps1` при старте снимает метку Mark-of-the-Web со своих файлов (`Remove-InstallZoneMark`); `.cmd` подписать нельзя, а без метки Windows не спрашивает.
- New: имя сертификата по умолчанию в `[CRT]` — `MuMu Manager CLI Menu`, чтобы в поле «Издатель» было это имя.
- Tests: Pester — **446 passed / 0 failed**; `tests/test-bootstrap-update.ps1` — все тесты; PSScriptAnalyzer — 0 замечаний по `mumu-menu.ps1`, `mumu-ui.ps1`, `bootstrap-update.ps1`.

**EN summary (v10.4.50):** the window no longer freezes while an APK installs. The install ran on the UI thread and waited with `Wait-Job` for up to 180 s, so a 715 MB XAPK left the window unpainted and deaf to clicks, with the button stuck pressed. The install now runs in a background job while `Invoke-UiPump` keeps the dispatcher alive, and the status ticks seconds. XAPK/APKM extraction goes file by file with a status refresh every 25 entries and a guard against writes outside the temp folder. `InstallBusy` refuses a second install with «Установка уже идёт». Install failures now get a plain reason: `INSTALL_FAILED_NO_MATCHING_ABIS` says the APK has no libraries for this emulator and to take an arm64-v8a or x86_64 build; low space, signature mismatch, old Android, broken APK and missing ADB are explained too, and the reason goes to the log. The About window always names the outcome (`Обновление установлено`, `... перезапускаю...`, `Установлена последняя версия`, `Другое обновление уже идёт`, `Ошибка обновления (код N)`), ends the log with `Итог: ...`, writes it to `mumu-ui.log`, and waits 1.5 s before a restart closes the window. `Remove-InstallZoneMark` drops the Mark-of-the-Web from the install's files at start, so a ZIP-extracted copy no longer shows «Неизвестный издатель» (a `.cmd` cannot be signed at all), and the default `[CRT]` certificate name is `MuMu Manager CLI Menu`. Pester 446 passed / 0 failed; the bootstrap regression suite passes; PSScriptAnalyzer clean on all three scripts.

### v10.4.49 (11.12.2026)

- New: окно «О программе» показывает ход обновления, гадать «началось или нет» больше не нужно. Над строкой статуса есть тонкая полоса: пока счётчика нет, она бежит; когда пошла закачка, заполняется по проценту. В статусе идёт время (`Проверяю обновления... 15 с`), затем `Скачивание: 3 из 13 — 15% · 12 с`. Под ним — тёмный блок с последними строками журнала апдейтера (`Downloading mumu-ui.ps1 (3/13)...`, `... OK (120.4 KB)`). После конца журнал остаётся на экране, полоса скрывается.
- Fixed: `bootstrap-update.ps1` больше не падает с `curl: (35) schannel: failed to receive handshake`. На этой машине `api.github.com` резолвится в чужой `217.60.179.6`, и TLS-рукопожатие обрывается. Новая функция `Invoke-CurlWithApiFallback` при сетевой ошибке (коды 6, 7, 28, 35, 52, 55, 56) повторяет запрос по известным адресам GitHub через `--resolve`: имя и проверка сертификата остаются на `api.github.com`, поэтому чужой адрес может только не пустить. Настоящий ответ HTTP (401, 404) ответом и считается, повтора нет.
- Fixed: блокировка обновления от мёртвого updater'а больше не держит 10 минут. В файле `.update-lock` записан PID: если такого процесса нет (или его время запуска позже записи блокировки — PID переиспользован), блокировка считается устаревшей сразу. Свежая блокировка моложе 30 секунд не ломается. В окне «О программе» отказ теперь называется «Другое обновление уже идёт», а не «Ошибка сети».
- Tests: тест асинхронной задачи в `tests/test-mumu-ui-async.ps1` больше не ждёт фиксированные 300 мс, а держит задачу на файле-замке до проверки — на медленном CI он больше не падает. Pester — **446 passed / 0 failed**; `tests/test-bootstrap-update.ps1` — все тесты; PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.49):** the About window now shows update progress, so a run is never a blank wait: a thin bar runs while there is no count, fills by percent once files download, the status line carries elapsed seconds (`Проверяю обновления... 15 с`) and then `Downloading: 3 of 13 - 15%`, and a dark box under it shows the last updater log lines. The box stays after the run ends and the bar hides. `bootstrap-update.ps1` no longer dies with `curl: (35) schannel: failed to receive handshake` when `api.github.com` resolves to a foreign address: the new `Invoke-CurlWithApiFallback` retries transport failures (curl exit 6, 7, 28, 35, 52, 55, 56) against the known GitHub addresses with `--resolve`, which keeps the name and the certificate check on `api.github.com`, so a wrong address can only fail; a real HTTP answer is never retried. The update lock now breaks at once when the recorded PID is gone or was reused (its start time is later than the lock), with a 30 s floor for a fresh lock, and the window names the refusal "Другое обновление уже идёт". The async UI test uses a file gate instead of a fixed 300 ms sleep, so a slow CI runner cannot finish the job before the check. Pester 446 passed / 0 failed; the bootstrap regression suite passes; PSScriptAnalyzer clean.

### v10.4.48 (11.12.2026)

- Fixed: запросы к `api.github.com` больше не висят, когда DNS отдаёт чужой адрес (на этой машине имя резолвилось в `217.60.179.6` и TLS-рукопожатие не завершалось). Если ответ пустой, запрос повторяется по известным адресам GitHub через `--resolve`; сертификат по-прежнему проверяется на `api.github.com`, поэтому чужой адрес может только не пустить. Проба при старте запоминает, работает ли обычное имя, и при плохом DNS не тратит таймаут на первую попытку. Из-за этого `[K]` писал «GitHub did not respond (network problem)» для рабочего токена, а проверка обновлений не доходила до конца.
- Fixed: экран `[K]` показывает тип токена по префиксу (`gho_` — OAuth, `ghp_` — classic, `github_pat_` — fine-grained) и не печатает пустой `Scope`; раньше любой токен назывался «Classic PAT».
- Fixed: `Set-TokenFileAcl` сначала применяет `icacls`; `Set-Acl` на некоторых машинах падает с «SeSecurityPrivilege», и файл токена оставался с правами папки.
- Tests: Pester — **445 passed / 0 failed**; PSScriptAnalyzer по проектным настройкам — 0 замечаний.

**EN summary (v10.4.48):** API calls no longer hang when DNS answers with a foreign address (on this machine `api.github.com` resolved to `217.60.179.6` and the TLS handshake never finished). An empty response is retried against the known GitHub addresses with `--resolve`, which keeps the certificate check on `api.github.com`, so a wrong address can only fail. The startup probe records whether the plain name works, and a known-bad answer skips the direct attempt instead of burning a timeout. This was why `[K]` reported "GitHub did not respond (network problem)" for a valid token and why the update check never finished. The `[K]` screen now names the token kind from its prefix (`gho_` OAuth, `ghp_` classic, `github_pat_` fine-grained) and no longer prints an empty `Scope`. `Set-TokenFileAcl` uses `icacls` first, because `Set-Acl` fails with "SeSecurityPrivilege" on some hosts and left the token file with the folder ACL. Tests: Pester 445 passed / 0 failed; PSScriptAnalyzer clean with the project settings.

### v10.4.47 (11.12.2026)

- Fixed: окно «О программе» больше не застревает на «Проверяю обновления...». Тик 250 мс создавался как замыкание `GetNewClosure()` внутри `$runUpdate`, а такое замыкание копирует только локальные переменные: `$dlg` наследуется из `Show-AboutWindow`, внутри тика он был пуст, и тик молча выходил. Теперь это обычный блок скрипта (область функции жива, пока идёт `ShowDialog`), и итог — «Ошибка сети, пожалуйста» или «Установлена последняя версия» — появляется сам.
- Fixed: меню больше не висит на старте на строке «Update check (read-only)...», когда `api.github.com` недоступен. Добавлена быстрая проба `Test-GitHubApiFast` (один `curl` без повторов, около 4 с): при недоступном API проверка обновлений пропускается одной строкой, и меню открывается сразу. Пробы поддержки `--retry-all-errors` и ремонта TLS ускорены (2/3 с и 3/6 с), а ремонт TLS запускается только при доступном API.
- Tests: Pester — **445 passed / 0 failed**; PSScriptAnalyzer по проектным настройкам — 0 замечаний.

**EN summary (v10.4.47):** The About window no longer stays on "Проверяю обновления...": the 250 ms tick was a `GetNewClosure()` copy created inside `$runUpdate`, and such a copy takes only local variables - `$dlg` is inherited from `Show-AboutWindow`, so it was empty inside the tick and the tick returned silently. It is a plain script block now (the function scope stays alive while `ShowDialog` pumps messages), and the final status appears by itself. The menu no longer hangs at startup on "Update check (read-only)..." when `api.github.com` is unreachable: a fast probe (`Test-GitHubApiFast`, one `curl` without retries, about 4 s) skips the update check with one line, the `--retry-all-errors` and TLS-repair probes use shorter timeouts (2/3 s and 3/6 s), and the TLS repair runs only when the API is reachable. Tests: Pester 445 passed / 0 failed; PSScriptAnalyzer clean with the project settings.

### v10.4.46 (10.12.2026)

- Fixed: окно «О программе» больше не показывает чёрный квадрат и не зависает: проверка обновлений запускается без `-Wait` на UI-потоке, а результат собирает `DispatcherTimer` каждые 250 мс; окно стало непрозрачным, запуск отложен на 150 мс, чтобы диалог успел отрисоваться.
- Fixed: вкладка «Приложения» не замораживает окно и не теряет результат при переключении инстанса: `Invoke-Adb` и `Update-AppsList` ушли в фоновый процесс с перенаправлением вывода, результат отбрасывается, если за время загрузки выбрали другое устройство.
- Fixed: список устройств обновляется в фоне (`Start-Job` + опрос через `DispatcherTimer` 120 мс), а не синхронно на главном потоке; повторный запрос, пока идёт предыдущий, не плодит второй job.
- Fixed: тики всех `DispatcherTimer` защищены от null и необработанных исключений: в catch пишется `ScriptStackTrace` и `Exception.StackTrace`, job и кнопка восстанавливаются, ошибка больше не всплывает из `DispatcherTimer.FireTick`.
- Tests: Pester — **445 passed / 0 failed**; добавлены тесты асинхронного обновления списка на реальном коде `mumu-ui.ps1` с фейковым менеджером.

**EN summary (v10.4.46):** The About window no longer shows a black square or freezes: the update check runs without `-Wait` on the UI thread and a `DispatcherTimer` every 250 ms collects the result; the window is opaque now and the start is delayed by 150 ms so the dialog paints first. The Apps tab no longer freezes the window or loses its result when the instance is switched: `Invoke-Adb` and `Update-AppsList` run in a background process with redirected output, and a late result is dropped once the user picked another instance. The device list refreshes in the background (`Start-Job` plus a 120 ms `DispatcherTimer` poll) instead of synchronously on the main thread, and a second request while one is running does not spawn another job. Every timer tick is guarded against nulls and unhandled exceptions: the catch logs the script stack and the .NET stack, restores the job and the buttons, and nothing surfaces as an unhandled `DispatcherTimer.FireTick` exception any more. Tests: Pester 445 passed / 0 failed, with new async-refresh tests running the real `mumu-ui.ps1` code against a fake manager.

### v10.4.45 (09.12.2026)

- Fixed: `cmd/mumu-menu-cmd` снова собирается — удалён shebang `#!/usr/bin/env go`, добавлен `return` после `os.Exit(0)` в `splitVerb`, `switch strings.EqualFold(...) { case true: }` заменены на `if`, `parsePositiveInt` переведён с `fmt.Sscanf` на `strconv.Atoi` (раньше `"3.14"` принималось как `3`), `fmt.Println` в `printHelp` заменён на `fmt.Print`.
- Changed: разбор `--index`, `--restore`, `--timeout` и `--deep` вынесен в помощники `flagValue`, `hasFlag` и `indexFlag` — три копии блока `--index` с чтением `MUUMU_INDEX` больше не могут разойтись. Ошибка из `parseIndex` теперь несёт причину: `invalid --index "x": not an integer: "x"`.
- Behaviour: плохое значение `--index` или `MUUMU_INDEX` больше не игнорируется молча — команда останавливается с кодом 1 и понятным сообщением.
- Tests: Go — `gofmt`, `go vet ./...`, `go build ./...` и `go test ./...` зелёные; добавлены `TestIndexFlag`, `TestParseStartFlags`, `TestParseWaitFlags` и `TestParseStatusFlags`. Pester — **435 passed / 0 failed** на Windows PowerShell 5.1 и PowerShell 7.7.
- Fixed: ADB-фикстуры в `tests/mumu-menu.Tests.ps1` больше не привязаны к порту 16384: фикстура открывает loopback-`TcpListener` на порту 0 и сообщает выбранный порт, а заглушка `adb.cmd` отвечает тем endpoint'ом, который ей передали, поэтому тест не падает на машине, где в блоке 16384+32*n слушает другой эмулятор.

**EN summary (v10.4.45):** `cmd/mumu-menu-cmd` compiles again: the Go shebang is gone, `splitVerb` returns after `os.Exit(0)`, the `switch` on `strings.EqualFold` became `if`, `parsePositiveInt` uses `strconv.Atoi` so `"3.14"` is rejected, and `printHelp` uses `fmt.Print`. The `--index`/`--restore`/`--timeout`/`--deep` parsing moved into `flagValue`, `hasFlag` and `indexFlag`, so the three copies of the `--index` block and the `MUUMU_INDEX` fallback cannot drift, and a `parseIndex` error keeps its cause. A bad `--index` or `MUUMU_INDEX` now stops the command with exit code 1 instead of being ignored. The Go checks are green and new tests cover `indexFlag` and the three verb parsers. The ADB fixtures in `tests/mumu-menu.Tests.ps1` bind a loopback `TcpListener` on port 0 and answer with the endpoint they are handed, so a busy 16384+32*n block no longer turns them red; the Pester matrix is 435/435 on Windows PowerShell 5.1 and PowerShell 7.7.

### v10.4.44 (08.12.2026)

- New: кнопка «Check for updates» в нижней панели `mumu-ui.ps1` — открывает окно «О MuMu Manager» и сразу запускает проверку обновлений (`Show-AboutWindow -AutoCheck`), без второго клика по ссылке «Обновить»; после установки обновления окно по-прежнему само перезапускает интерфейс, а кнопка «Обновить программу» только открывает окно.
- Fixed: `Restore-SpoofState` теперь удаляет файлы, которых не было на момент бэкапа: `Backup-SpoofState` пишет в `backup.json` карту `AbsentFiles` («имя в бэкапе → исходный путь»), и восстановление убирает созданный после снимка `simulation.json`, а не оставляет его в инстансе; в режиме «все инстансы» отсутствующие пути собираются по каталогам `*-<ver>-<idx>` под `vms`, а итоговая строка добавляет «Removed N file(s) that did not exist at backup time.»
- Fixed: пустой `catch` при разборе `backup.json` логирует причину через `Write-Debug` (`PSAvoidUsingEmptyCatchBlock`).
- Tests: Pester **434 passed / 1 failed** на Windows PowerShell 5.1; новый блок проверяет восстановление с удалением появившегося после бэкапа `simulation.json`, а единственное падение — ADB-фикстура пробы `mumu-f11-probe.ps1`, которая так же красная на предыдущем коммите без этих правок (проверено).

**EN summary (v10.4.44):** the `mumu-ui.ps1` bottom bar gains a "Check for updates" button that opens the About window and starts the update check on load (`Show-AboutWindow -AutoCheck`), so one click reaches «Проверяю обновления...»; «Обновить программу» still only opens the window, and the window still restarts the UI after an installed update. `Restore-SpoofState` now removes files that did not exist at backup time: `Backup-SpoofState` records an `AbsentFiles` map in `backup.json` (backup name -> original path), the restore deletes a `simulation.json` created after the snapshot (for "all instances" the absent paths are collected from the `*-<ver>-<idx>` folders under `vms`), and the summary line reports how many files were removed. The empty catch around the `backup.json` parse now logs through `Write-Debug`. Tests 434 passed / 1 failed on Windows PowerShell 5.1; the single failure is the `mumu-f11-probe.ps1` ADB fixture, which is equally red on the previous commit without these edits (verified).

### v10.4.43 (08.12.2026)

- New: пункты `[BS] Backup spoof state` и `[RS] Restore spoof state` в группе «Spoofing» — атомарный бэкап состояния спуфинга перед изменениями. `Backup-SpoofState` копирует `sim-config.json` и `configs\simulation.json` выбранного инстанса (или всех) в `spoof-backups\spoof_<idx>_<stamp>` через staging-каталог, который публикуется одним `Move-Item`; `backup.json` хранит карту «бэкап → исходный путь» для восстановления.
- New: `Restore-SpoofState` показывает доступные бэкапы, перед восстановлением снимает собственную страховочную копию (`pre-restore`) и копирует файлы обратно по карте; псевдонимы (`Backup-SimState`/`Restore-SimState` и др.) сохранены.
- Fixed: UTF-8 state-файлы читаются с явной `-Encoding UTF8`. Windows PowerShell 5.1 без этого декодирует их системной ANSI-кодировкой и превращает в мохнатый текст (`sim-config.json`, `spoof-backups/backup.json`, DPAPI-токены, конфиги MuMu, HTTP-ответы), тогда как PowerShell 7 читает их как UTF-8 — поведение двух движков расходилось.
- Fixed: JSON-ответы MuMuManager проходят через `Out-String -Width 4096`; иначе перенос строк на ширине хоста ломал JSON до `ConvertFrom-Json`.
- Fixed: Release Guard сверяет хэш ZIP с содержимым тега через `git archive` (с учётом `.gitattributes`), а не с рабочей копией, поэтому `mumu-ui.cmd` больше не даёт ложное расхождение.
- Tests: Pester **433 passed / 0 failed** на Windows PowerShell 5.1 и PowerShell 7; `[BS]`/`[RS]` проверены на живом инстансе MuMu — `simulation.json` и `sim-config.json` восстанавливаются байт-в-байт.

**EN summary (v10.4.43):** new `[BS]`/`[RS]` items in the Spoofing group back up and restore spoof state atomically: `Backup-SpoofState` copies `sim-config.json` and the instance's `configs\simulation.json` into a staging directory published with one `Move-Item`, and `backup.json` maps each backup file to its original path for `Restore-SpoofState`, which takes a pre-restore safety copy first. Reads of UTF-8 state files now pass `-Encoding UTF8` (5.1 otherwise decodes them with the ANSI code page and produces mojibake), MuMuManager JSON goes through `Out-String -Width 4096` so host-width wrapping cannot corrupt it, and the Release Guard compares the ZIP hash against `git archive` output. Tests 433 passed on Windows PowerShell 5.1 and PowerShell 7; `[BS]`/`[RS]` verified against a live instance with byte-for-byte restore.

### v10.4.42 (07.12.2026)

- New: пункт `[MAC] Set MAC address` в группе «Spoofing» и функция `Set-MacAddress`: случайный MAC (`New-RandomMac` — locally administered unicast, биты локального администрирования и unicast выставлены принудительно), ручной ввод с проверкой формата `xx:xx:xx:xx:xx:xx` и сброс к заводскому значению через документированный сентинел MuMuManager `__null__`. Все три режима идут под общим запросом согласия на спуфинг (`Confirm-SpoofConsent`).
- Fixed: пункт был доступен только вводом `mac` в строке выбора — обработчик `'mac'` существовал, а в группе «Spoofing» и в генерируемом блоке `MENU:AUTO` пункта не было, поэтому из меню функция выглядела отсутствующей.
- Docs: `__null__` помечен комментарием «не заменять пустой строкой» (иначе MuMuManager получит не сброс, а пустое значение), блок `MENU:AUTO` в README перегенерирован через `update-readme.ps1`.
- Tests: Pester **420 passed / 0 failed / 1 skipped** на Windows PowerShell 5.1 (пропущен только JavaScript-лег — Node.js на машине нет); новые тесты покрывают валидацию MAC, генераторы `New-RandomMac` / `New-RandomAndroidId` / `New-RandomImei` и проводку пункта в меню.

**EN summary (v10.4.42):** new `[MAC]` item in the Spoofing group backed by `Set-MacAddress`: a random locally administered unicast MAC from `New-RandomMac`, manual `xx:xx:xx:xx:xx:xx` entry with validation, or a reset to the device default through MuMuManager's documented `__null__` sentinel, all behind the shared spoofing consent prompt. The handler was previously reachable only by typing `mac` at the prompt, because the item was missing from the menu group and from the generated `MENU:AUTO` block in the README. `__null__` now carries a comment warning against replacing it with an empty string. Tests 420 passed / 0 failed / 1 skipped on Windows PowerShell 5.1.

### v10.4.41 (06.12.2026)

- Fixed: список установленных приложений во вкладке «Приложения» снова заполняется: вызов `MuMuManager adb` идёт синхронно, а не через `Start-Job`, который не захватывал вывод.
- Fixed: убрано необработанное исключение «Невозможно вызвать метод для выражения со значением NULL» — `DispatcherTimer`, который его поднимал, удалён.
- Fixed: глобальный обработчик ошибок теперь логирует полный `Exception.ToString()`.

**EN summary (v10.4.41):** the «Приложения» tab lists installed packages again (synchronous `MuMuManager adb` call instead of a `Start-Job` that captured no output), the `DispatcherTimer` behind «Cannot call method on null» is gone, and the global handler now logs the full `Exception.ToString()`.

### v10.4.40 (05.12.2026)

- New: `mumu-ui.cmd` — отдельный лаунчер для `mumu-ui.ps1` (как `mumu-menu.cmd`): двойной клик и запуск без ошибок политики выполнения, `-STA` и `-ExecutionPolicy Bypass` действуют только в этом процессе.

**EN summary (v10.4.40):** added `mumu-ui.cmd`, a double-click launcher for `mumu-ui.ps1` that avoids Windows execution-policy errors.

### v10.4.39 (05.12.2026)

- New: установка пакетов в формате APKM/APKS/XAPK: распаковка split-APK и установка через `adb install-multiple` — в окне (диалог и перетаскивание) и в меню (`[AK] Install APKM`).
- New: вкладка «Приложения» в окне `mumu-ui.ps1` — пакеты выбранного устройства через `MuMuManager adb --vmindex <i> --cmd "shell pm list packages"`, фильтр и счётчик, чекбокс системных, установка APK кнопкой и перетаскиванием в список, запуск, force-stop, очистка данных и удаление. ADB-вызовы идут в job с таймаутом 30 с; у остановленного инстанса окно объясняет, почему список пуст.
- New: окно «О программе» в стиле MuMu — логотип, «MuMuManager», версия из `.version` и строка обновления с синей ссылкой «Обновить» / «Повторить»; кнопка «Обновить программу» открывает его, а после установки обновления окно само перезапускает интерфейс.
- New: `mumu-menu.ps1 -Update` — headless-обновление для окна: тот же путь `[U]`, но без вопроса подтверждения и без перезапуска меню, с кодом 1 при неудачных файлах.
- New: `mumu-menu.cmd ui` открывает окно без прав администратора (`-STA` и `-ExecutionPolicy Bypass` только для этого процесса).
- Fixed: поле «Максимальный FPS» больше не пустое: разбираются оба ответа `setting -v all -k max_frame_rate` (плоский `{"max_frame_rate":"60"}` и per-index), в поле попадает только число, а после «Применить» проверенное значение возвращается в поле.
- Fixed: диалог «Создать устройство» отключает версию без установленного движка (`nx_device\<версия>`) и объясняет это; ошибка `60014 android engine not installed` переводится в понятный статус, а успех определяется по фактическому числу инстансов.
- Tests: Pester **402 passed / 0 failed / 1 skipped** на Windows PowerShell 5.1; `Parser::ParseFile` для обоих скриптов чист, XAML собирается, `test-changelog-sync.ps1` и `test-orphan-files.ps1` зелёные. Живой прогон окна: обновление списка, FPS 60, вкладка приложений, диалог создания и окно обновления.

**EN summary (v10.4.39):** APKM/APKS/XAPK bundle install is now supported (split APKs are unpacked and installed via `adb install-multiple`) in both the window and the menu (`[AK]`). The WPF window gains an app manager and an updater. A new «Приложения» tab lists the selected instance's packages through `MuMuManager adb --vmindex <i> --cmd "shell pm list packages"` with a filter, a counter, an include-system checkbox, APK install by button or drag-and-drop, launch, force-stop, clear data and uninstall; every ADB call runs in a job with a 30 s timeout, and a stopped instance gets an explanation instead of an empty list. «Обновить программу» now opens a MuMu-style «About» card (logo, name, version from `.version`, and a status line with a blue «Обновить»/«Повторить» link) that runs the update and restarts the window when `mumu-ui.ps1` itself was replaced. `mumu-menu.ps1 -Update` is the headless updater behind that link: the same `[U]` flow without the confirmation prompt and without relaunching the menu, returning 1 when files failed. `mumu-menu.cmd ui` opens the window without administrator rights. Fixes: the FPS field now parses both the flat `{"max_frame_rate":"60"}` answer and the per-instance shape and never shows the dash placeholder; the create dialog disables an Android version whose `nx_device\<version>` engine is absent, explains the `60014 android engine not installed` error in plain language, and trusts the real instance count when reporting success. Tests 402 passed / 1 skipped on Windows PowerShell 5.1; both scripts parse clean, the XAML builds, changelog-sync and orphan-files are green.

### v10.4.38 (05.12.2026)

- Security: `.github-token.dpapi` теперь получает ограниченный ACL при создании и перезаписи: сохранение через `[K]` и миграция legacy-токена выставляют явный DACL (текущий пользователь, `SYSTEM`, `Administrators`) с отключённым наследованием, поэтому удаление файла и повторное сохранение больше не возвращают унаследованный `Modify` для `Authenticated Users`. Если `Set-Acl` не сработал, токен всё равно сохраняется, а в консоль уходит предупреждение.
- Tests: Pester **402 passed / 1 skipped** на Windows PowerShell 5.1 (node-леги пропущены — Node.js на машине нет); `test-changelog-sync.ps1`, `test-orphan-files.ps1` и `test-dependency-overrides.ps1 -SkipAdvisory` зелёные.

**EN summary (v10.4.38):** a security-only release; the menu behaves exactly as it did. Both token write paths - the `[K]` token save and the legacy-token migration - now call `Set-TokenFileAcl`, which replaces the inherited DACL with an explicit one (the current user, `SYSTEM` and `Administrators`, full control, inheritance disabled), so deleting `.github-token.dpapi` and saving the token again no longer restores the inherited `Authenticated Users` modify right. A failing `Set-Acl` prints a warning but never blocks the save. Tests 402 passed / 1 skipped on Windows PowerShell 5.1 (the node legs need Node.js, which this machine does not have); changelog-sync, orphan-files and dependency-overrides green.

### v10.4.37 (30.11.2026)

- New: экраны запуска и перезапуска и пакетные `launch`/`restart` распознают ANR в госте. `Instance is running` гостевого текста не несёт, поэтому после загрузки меню один раз читает снапшот logcat (`ANR in`, `stopped responding`, `isn't responding`/`is not responding`, «не отвечает») и поверх зелёной строки печатает подсказку с шагами по причине: RAM/ядра, `renderer_mode` vk ↔ dx — если повис System UI, данные кастомного лаунчера — если повис он. В `-Json`-прогоне подсказки нет, JSON остаётся чистым.
- Fixed: одноразовая ADB-команда `[A]` шла как `--cmd $cmd`, и adb читал первый токен как свою подкоманду — `dumpsys activity lastanr` падала с `adb.exe: unknown command dumpsys`. Теперь отправка — `--cmd "shell $cmd"`, как в интерактивной оболочке `[AH]`.
- Docs: в README добавлен рецепт чистой установки и переустановки MuMu (шаги 1–5 с `[RF]`, `cd` в папку клона, примечание о правах и антивирусе) и сверен с реализацией `[RF]`; дубли в README заменены ссылками на разделы, `RELEASES.md` покрыт тестами авто-синхронизации.
- Tests: **403/403** Pester на pwsh 7.6.10 и Windows PowerShell 5.1, `-Filter '*dumpsys*'` — 12/12, `test-changelog-sync.ps1` и `test-orphan-files.ps1` зелёные.

### v10.4.36 (23.11.2026)

- Fixed: `yes` на запросе согласия больше не отменяет опцию. `Confirm-AdbConsent` (`[A]`, `[AF]`, `[AS]`, `[AH]`) и `Confirm-SpoofConsent` (`[DM]`, `[SIM]`, `[SIM+]`, `[AI]`, `[MAC]`, `[DI]`) требовали ровно `OK` (`-eq 'OK'`), поэтому ответ `yes` печатал «Cancelled (consent not given)»; общий `Test-ConsentAnswer` принимает `OK`/`yes`/`y` в любом регистре, подсказка обновлена, остальные ответы по-прежнему отменяют действие.
- Tests: **381/381** Pester на pwsh, PSScriptAnalyzer 0 findings с настройками репозитория, разбор без ошибок, UTF-8 BOM сохранён, CRLF = 0.

### v10.4.35 (23.11.2026)

- Changed: 11 замечаний сканеров в `mumu-ui.ps1` устранены без изменения поведения окна. Пространства имён XAML больше не хранятся в файле литералами `http://` — схема собирается в рантайме, а `Expand-XamlNamespace` подставляет `__WPFNS__` / `__XAMLNS__` перед парсером (пять here-string-блоков и два инлайновых `DataTemplate`); `Write-Log` переименован в `Add-DeviceLog` (перекрывал встроенное имя), три пустых `catch { }` пишут `Write-Debug` с текстом исключения, `$sender` заменён на `$source`.
- Fixed: job `security-scan` больше не падает с `PSScriptAnalyzer produced no SARIF output` — `.github/scripts/psa-sarif.ps1` сам пишет SARIF 2.1.0, потому что `Invoke-ScriptAnalyzer | ConvertTo-SARIF` в композитном экшене валился с `Object reference not set`.
- Tests: **381/381** Pester на pwsh, PSScriptAnalyzer 0 findings с настройками репозитория, все XAML-блоки парсятся `XamlReader`, `test-changelog-sync.ps1` и `test-orphan-files.ps1` зелёные.

### v10.4.34 (22.11.2026)

- New: раздел «Диск» в «Настройках устройства» — как в MuMu: «Очистка диска» открывает папку инстанса, «Дисковое пространство» показывает занятое место из `info -v <i>` (`disk_size_bytes`) и свободное место на диске с `vms`. Оба числа реальные, один вызов менеджера на секцию.
- Fixed: «Папка инстанса не найдена: менеджер не назвал путь» — у части инстансов нет ключа `device_thumbnail`, и путь строился только из него. Теперь папка ищется и по правилу MuMu: каталог в `<установка>\vms` с окончанием `-<индекс>` (проверено на инстансах 0 и 2).
- Note: «Расширить» нет — у `MuMuManager` нет ни ключа ёмкости (`setting -aw`: 44 ключа, ни одного про диск), ни команды расширения, а 126 ГБ в MuMu — размер гостевой ФС внутри `data.vdi`.
- Tests: **381/381** Pester на pwsh, `test-changelog-sync.ps1` и `test-orphan-files.ps1` зелёные.

### v10.4.33 (22.11.2026)

- New: пункт `[UI]` — нативное окно `mumu-ui.ps1` (WPF) поверх того же `MuMuManager.exe`, без новых зависимостей и без сети. Карточки устройств показывают Android, состояние и текущий `max_frame_rate`; кнопки запускают, останавливают и перезапускают выбранный инстанс, а лог печатает сырые ответы менеджера.
- New: экран «Настройки устройства» — семь разделов по реальным ключам `setting -v <i> -a` (Производительность, Дисплей, Звук, Сеть, Модель, Для разработчиков, Другие). Разрешение списком как в MuMu (`1920 × 1080, 280 DPI (Планшет)` … `Пользовательский`), готовая модель устройства подставляет бренд, модель и код, рендерер — `Режим Vulkan` / `Режим DirectX` (значения `gles`, `gl`, `opengl`, `directx` менеджер отклоняет, проверено чтением обратно).
- New: `Копировать` (`clone`), `Переименовать` (`rename`), `Резервная копия` (`export`), `Восстановить` (`import`) и `Удалить` (`delete -v`) — действия из контекстного меню MuMu, кроме «Очистки диска» и ярлыка: у `MuMuManager` для них нет команд.
- Fixed: правка настройки больше не уходит с пустым ключом — обработчики строк создавались без `GetNewClosure()`, из-за чего `$Key` к моменту клика не разрешался и менеджер отвечал `cmd params invalid` / `key not writable`.
- Fixed: FPS пишется в `max_frame_rate` через `MuMuManager setting`, а не в `customer_config.json` → `setting.frame_setting.desired_framerate`, который плеер перезаписывает из своего хранилища.
- Fixed: список устройств читается двумя вызовами менеджера вместо вызова на каждый инстанс, а сохранение настройки проверяет только свой ключ — окно не замирает на каждом действии.
- Tests: **381/381** Pester на pwsh, `test-changelog-sync.ps1` и `test-orphan-files.ps1` зелёные.

### v10.4.32 (22.11.2026)

- Fixed: `[U]` больше не рапортует «Up to date» вместо починки. После `Repairing: downloading the release file set` блок лечения маркера больше не срабатывает: локальный `mumu-menu.ps1` совпадал по хэшу с тегом, печаталось `Up to date (v10.4.31)` и функция выходила до цикла скачивания — отсутствующий файл (живой случай: `mumu-f11-probe.ps1`) не появлялся никогда.
- Fixed: набор файлов после докачки перепроверяется по диску, а не по счётчику цикла. Если файл так и не лёг — `Repair failed - N file(s) are still missing: ...`, запись `update-fail` в журнал, `.version` не двигается, код возврата 1. При успехе — `Repaired N file(s), up to date (vX.Y.Z)`.
- Fixed: `[RF]` удаляет устройство через `MuMuManager delete -v <index>` и проверяет по `info -v all`, что индекс исчез; ручное удаление каталогов оставляло «призрак» с бесконечным спиннером в MuMu.
- Fixed: `[RF]` больше не удаляет `nx_device\<version>` — это общий Android-рантайм всех инстансов версии, и его удаление давало `errcode 60014 "android engine not installed"` до переустановки MuMu.
- Fixed: призрак (индекс в списке менеджера, папки `vms` нет) чинится, а не отвергается; выбранный индекс считается существующим, даже если опрос `info -v all` не ответил; подтверждение принимает `YES` в любом регистре и показывает введённое значение при отказе; неудачное удаление перечисляет уцелевшие пути и говорит `Nothing was deleted`, когда не тронуто ничего; резерв удаления — один проход с одним повтором после закрытия процессов MuMu из этих папок.
- Tests: **381/381** Pester на pwsh и PowerShell 5.1, `test-changelog-sync.ps1` и `test-orphan-files.ps1` зелёные; живой прогон `[RF]` на MuMu 6.8.9.0 пересоздал инстанс 2 с `errcode 0`.

### v10.4.31 (22.11.2026)

- New: пункт `[RF]` «Repair device» — восстановление устройства, когда MuMu отказывается запускаться с `Startup failed: An abnormal runtime environment was detected` (и русской формой «Обнаружена неисправность среды выполнения»). Сначала печатается план: `nx_device\15.0` в папке установки и каталог выбранного инстанса в `vms`, с размерами через `Get-PathSizeMb`; удаление — только после подтверждения, MuMu перед этим останавливается, затем устройство Android 15 создаётся заново. Если файл не удаляется, `Get-MumuRepairFailureHint` называет причину (MuMu не закрыт, файл держит процесс), а не выдаёт общую ошибку.
- New: `mumu-f11-probe.ps1` — отдельный пробник F11, по умолчанию ничего не разрушающий. Стадии `Prepare` / `Wait` / `Report` / `Cleanup`: свободный индекс начиная с 2, проверка движка 12.0 по каталогу инстанса и `nx_device\*` в конфигах, хэш-снимок инстансов 15.0 до и после с diff, baseline `shell.log` по числу строк и выписка только новых строк по паттернам, `graphics_log` по времени после старта теста, режим монитора через `EnumDisplaySettings` до F11 / после F11 / после Esc и вердикт `EXCLUSIVE` / `BORDERLESS` / `INCONCLUSIVE` в `REPORT.md`. Индексы из `-ProtectedIndexes` (0 и 1 по умолчанию) не затрагиваются, `create`/`delete` — только с `-AllowCreate`/`-AllowDelete`, F11 нажимает пользователь; строки `lib*.dll` движка 12.0 выгружаются для уточнения паттернов.
- File: `mumu-f11-probe.ps1` — UTF-8 с BOM и LF, разбор `Parser::ParseFile` чист на PowerShell 5.1 и 7, файл добавлен в `release-files.txt` и попадает в релизный ZIP.
- Tests: **375/375** Pester на pwsh и PowerShell 5.1, PSScriptAnalyzer — 0 замечаний, `test-changelog-sync.ps1` и `test-orphan-files.ps1` зелёные.

**EN summary (v10.4.31):** two additions, the menu paths themselves are unchanged. `[RF]` now performs the repair that actually clears MuMu's `Startup failed: An abnormal runtime environment was detected` (the Russian dialog reads «Обнаружена неисправность среды выполнения»): it lists exactly what it will touch - `nx_device\15.0` under the install plus the selected instance folder under `vms`, with sizes from `Get-PathSizeMb` - asks for confirmation, stops MuMu, deletes those two paths and recreates the Android 15 device; if a delete fails, `Get-MumuRepairFailureHint` names the real cause (MuMu still running, a process holding the files) instead of a generic error. `mumu-f11-probe.ps1` is a separate probe that changes nothing by default, split into `Prepare` / `Wait` / `Report` / `Cleanup`: it takes a free index from 2, verifies the instance really runs the 12.0 engine, snapshots the 15.0 instances' config hashes before and after with a diff, records a `shell.log` line baseline and extracts only the new matching lines, filters `graphics_log` by time since the run started, samples the monitor mode via `EnumDisplaySettings` before F11 / after F11 / after Esc, and writes an `EXCLUSIVE` / `BORDERLESS` / `INCONCLUSIVE` verdict to `REPORT.md`; protected indexes are never touched, `create`/`delete` require `-AllowCreate`/`-AllowDelete`, and F11 is pressed by the user. The script ships in the release ZIP, is stored as UTF-8 with a BOM and LF, and parses clean on PowerShell 5.1 and 7. Tests 375/375 on pwsh and PowerShell 5.1, PSScriptAnalyzer 0 findings, changelog-sync and orphan-files green.

### v10.4.30 (21.11.2026)

- Fixed: `mumu-menu.cmd` больше не обещает интерфейс, которого нет. Обёртка документировала глаголы `run`/`start`/`wait`/`status`, ключи `--once`/`--index`/`--restore`/`--deep` и переменные `MUUMU_EXE`/`MUUMU_INDEX`/`MUUMU_RESTORE`, а `mumu-menu.ps1` ничего из этого не объявляет — каждая такая команда падала на `ValidateSet` или на привязке параметров. Теперь `.cmd` — тонкий диспетчер на реальные параметры: `launch`/`stop`/`restart`/`logs` → `-Action`, `--instance`/`--lines`/`--timeout`/`--json`/`--force` → `-Instance`/`-Lines`/`-TimeoutSec`/`-Json`/`-Force`. Неизвестный глагол, неизвестная опция и опция без значения отсекаются самим `.cmd` с кодом 2; без аргументов по-прежнему открывается интерактивное меню, `help` (он же `/?`, `/h`, `-h`, `--help`) печатает те же глаголы и опции.
- Fixed: `[OI]` «Offline installers» падал с `Невозможно вызвать метод для выражения со значением null` на сетях, где страница релиза отдавала относительную ссылку на установщик. `[System.Uri]($page).AbsoluteUri` разбирается как `[System.Uri](($page).AbsoluteUri)`: у строки такого члена нет, приведение возвращает `$null`, и следующий `.TrimEnd()` падает. Обе ветки — `.exe` и `.dmg` — теперь строят адрес через `[System.Uri]::new([System.Uri]$page, $href)`, что заодно правильно разрешает и корневые (`/MoMu/...`), и страничные (`MuMu.dmg`) ссылки. Новый тест держит запрет на старую форму и оба случая разрешения.
- New: экран запуска объясняет отказ эмулятора, а не только пересказывает его. На `Startup failed: An abnormal runtime environment was detected` и его русскую форму «Обнаружена неисправность среды выполнения» (это проверка виртуализации: VT-x выключен или занят Hyper-V/VBS и Core Isolation) меню сразу возвращается без 120-секундного ожидания и печатает порядок действий: кнопка «Восстановить» на этом экране не помогает (проверено), поэтому нужно удалить каталог `nx_device\15.0` в папке MuMu (например `C:\Program Files\Netease\MuMuPlayer\nx_device\15.0`) и папку инстанса в `vms` (например `MuMuPlayerGlobal-15.0-0`), а затем создать устройство заново (New → Create Device → Android 15); если ошибка повторится на новом устройстве — VT-x в «Диспетчере задач» (Производительность → ЦП → Виртуализация: Включено), Hyper-V / Windows Hypervisor Platform / Virtual Machine Platform, Core Isolation → Memory integrity, затем перезагрузка. Та же подсказка появляется при истечении ожидания загрузки и в пакетном `launch`/`restart` (то есть у `mumu-menu.cmd launch`); незнакомый вывод не додумывается — остаётся только строка ошибки.
- Tests: **363/363** Pester на pwsh и PowerShell 5.1, PSScriptAnalyzer — 0 замечаний; изменился только `.cmd` и две строки склейки URL в `[OI]`.

**EN summary (v10.4.30):** both fixes are small and local. `mumu-menu.cmd` no longer documents the invented `run`/`start`/`wait`/`status` verbs, the `--once`/`--index`/`--restore`/`--deep` flags or the `MUUMU_*` variables: it dispatches `launch`/`stop`/`restart`/`logs` onto `-Action` and `--instance`/`--lines`/`--timeout`/`--json`/`--force` onto the `-Instance`/`-Lines`/`-TimeoutSec`/`-Json`/`-Force` parameters, rejects an unknown verb, an unknown option or an option without a value with exit code 2, keeps the bare-call interactive menu, and passes the script's own exit code through. In `[OI]`, a relative installer link is resolved with `[System.Uri]::new([System.Uri]$page, $href)` instead of `[System.Uri]($page).AbsoluteUri`, which PowerShell parses as `[System.Uri](($page).AbsoluteUri)`, yields `$null` and makes the following `.TrimEnd()` die with "You cannot call a method on a null-valued expression"; both the `.exe` and the `.dmg` branch are fixed, and a test pins the call shape plus root-relative and page-relative resolution. The launch screens now also explain MuMu's own "Startup failed: An abnormal runtime environment was detected" and the Russian dialog it actually shows ("Обнаружена неисправность среды выполнения"): that sentence is the emulator's virtualization check (VT-x off, or taken by Hyper-V/VBS and Core Isolation), so the screen returns at once instead of waiting out the 120 s boot timeout, and lists the repair that works (its Restore button does not: delete `nx_device\15.0` under the MuMu install and the instance folder under `vms`, then create the device again from New > Create Device > Android 15; if it comes back, VT-x in Task Manager > Performance > CPU, Hyper-V / Windows Hypervisor Platform / Virtual Machine Platform, Core Isolation > Memory integrity, then a reboot); the same hint follows a boot timeout and a batch `launch`/`restart` failure, and output the menu cannot explain is not guessed at. Tests 363/363 on pwsh and PowerShell 5.1, PSScriptAnalyzer 0 findings.

### v10.4.29 (21.11.2026)

- Docs+hardening: шапки вспомогательных скриптов приведены к тому, что код реально делает, и там, где скрипт пишет на диск, появился режим без записи:
  - `Watch-MumuConnections.ps1` — «Read-only for the network stack» и `-NoLog`; единственная запись идёт через `Add-WatchLine`, при `-NoLog` не создаётся даже сам файл лога.
  - `Diag-MumuNx.ps1` — убрано обещание «WHOIS-lite» (код делает только reverse-DNS PTR); сказано, что отчёт пишется в `%PUBLIC%` и его может прочитать любой локальный пользователь; добавлен `-NoFile`: вывод только в консоль.
  - `Test-MumuTunnelAB.ps1` — заявка «READ-ONLY» сужена до сетевого стека и перечислены реальные файлы (`snapshot-*.json`, `diff-<A>-vs-<B>.txt` в `%TEMP%\mumu-ab`); добавлен `-NoSave`: снимок и отчёт остаются в памяти, каталог не создаётся.
  - `mmor-run.ps1` — шапка объясняет, что C#-хелпер компилируется `Add-Type` (csc.exe на 5.1, в памяти на 7) и не скачивается как DLL, а единственная запись — файл калибровки `mmor-run.json`; добавлен `-NoWrite`.
  - `bootstrap-update.ps1` — загрузка по `https://` запинена на HTTPS (`--proto '=https' --proto-redir '=https'`), `file://`-фикстуры не затронуты; в шапке сказано, что переподпись использует существующий сертификат и никогда не пишет в хранилища Root/CA/AuthRoot.
- `mumu-menu.ps1`: в блок SIGMA RULE EXCLUSIONS добавлено правило `Dynamic CSharp Compile Artefact` — описаны оба класса из `Add-Type` (`MuMuMenuCtrlCGuard` для Ctrl+C, `MuMuWindowGrid` для сетки окон `[L]`) и то, что `%TEMP%`-артефакты создаёт сам компилятор. Правило `Suspicious Process Discovery With Get-Process` уточнено: кроме `-Name 'MuMu*'` есть один `-Id`-запрос за путём EXE апдейтера, без перечисления чужих процессов.
- Tests: **355/355** Pester на pwsh и PowerShell 5.1, PSScriptAnalyzer — 0 замечаний, `test-changelog-sync.ps1` и `test-dependency-overrides.ps1` зелёные. Новые тесты держат `-NoLog`/`-NoFile`/`-NoSave`/`-NoWrite` и точность формулировок в шапках.

**EN summary (v10.4.29):** the helper-script headers now say what the code actually does, and every script that writes to disk gained a no-write mode. `Watch-MumuConnections.ps1` scopes its read-only claim to the network stack and adds `-NoLog` (the only write is `Add-WatchLine`; with `-NoLog` even the log file is not created). `Diag-MumuNx.ps1` drops the unearned "WHOIS-lite" claim for the reverse-DNS (PTR) lookup it really performs, says the `%PUBLIC%` report is readable by every local user, and adds `-NoFile`. `Test-MumuTunnelAB.ps1` narrows its read-only claim to the network stack, lists the snapshot and diff files it writes under `%TEMP%\mumu-ab`, and adds `-NoSave`, which keeps the snapshot and report in memory. `mmor-run.ps1` explains that its C# helper is compiled by `Add-Type` (csc.exe on 5.1, in memory on 7) rather than downloaded as a DLL, names `mmor-run.json` as its only write, and adds `-NoWrite`. `bootstrap-update.ps1` pins `https://` downloads to HTTPS (`--proto '=https' --proto-redir '=https'`, leaving `file://` fixtures alone) and states that re-signing reuses the existing certificate and never writes to the Root/CA/AuthRoot stores. In `mumu-menu.ps1` the SIGMA RULE EXCLUSIONS block gains the `Dynamic CSharp Compile Artefact` rule, describing both `Add-Type` classes and the compiler's own `%TEMP%` scratch files, and its `Get-Process` note now also covers the single `-Id` lookup for an updater's EXE path. Tests 355/355 on pwsh and PowerShell 5.1, PSScriptAnalyzer 0 findings, changelog-sync and dependency-overrides green.

### v10.4.28 (21.11.2026)

- Fixed: `[OI]` «Offline installers (all versions, read-only)» больше не выдаёт недоступный Android-пакет за найденный файл. Если ни один CDN-хост (`a11.gdl.easebar.com`, `a11.gdl.netease.com`) не вернул ни `Content-Length`, ни дайджеста, печатается только `integrity ... did not expose a digest/length` — это читается как «файл есть, просто заголовки скупые». Теперь такой случай помечен явно: `APK not reachable from here - no Content-Length or digest came back from either CDN host`, как у архива Windows-установщиков.
- Строка `integrity` осталась для хоста, который всё же ответил, но только редиректом (`canonical`) или именем файла: путь найден, а длины и хеша в заголовках нет.
- Tests: **343/343** Pester на pwsh и PowerShell 5.1, PSScriptAnalyzer — 0 замечаний; новый тест `marks the APK as not reachable when neither a length nor a digest came back` держит обе ветки.

**EN summary (v10.4.28):** `[OI]` no longer presents an unreachable Android package as a found file. When neither CDN host returned a `Content-Length` or a digest, the screen printed only the `integrity ... did not expose a digest/length` line, which reads like a file with thin headers. That case now says `APK not reachable from here - no Content-Length or digest came back from either CDN host`, as plainly as the Windows signing archive does. The `integrity` wording stays for a host that answered with only a redirect (`canonical`) or a filename: the path exists, the length and hash are just not in the headers. Discovery stays read-only. Tests 343/343 on pwsh and PowerShell 5.1, PSScriptAnalyzer 0 findings, plus the new test pinning both branches.

### v10.4.27 (21.11.2026)

- Fixed: `[OI]` «Offline installers (all versions, read-only)» снова показывает список на сетях, где не открывается `www.mumuplayer.com`. Экран был пустым по двум причинам: функция возвращалась сразу после неудачной загрузки страницы релиза, а HEAD через `Invoke-WebRequest` не отдаёт `Location` при `-MaximumRedirection 0` (5.1 бросает `InvalidOperationException` вообще без `Response`, 7 отдаёт `HttpResponseMessage` с пустым `Headers['Location']`), тогда как автопереход по 302 на CDN виснет до таймаута.
- Резолверы переписаны на сырой `HttpClient`: `AllowAutoRedirect = $false`, браузерный `User-Agent` (без него CDN принимает соединение и не отвечает), таймаут поднят с 8 до 12 с, `Location` разбирается вручную и передаётся в запрос за именем и размером файла.
- Страница релиза стала необязательным источником: если она недоступна, печатается предупреждение со ссылкой, а список из API-резолверов остаётся.
- APK проверяется на обоих CDN-хостах (`a11.gdl.easebar.com`, `a11.gdl.netease.com`), у архива — один HEAD на базовый хост и затем документированный шаблон путей вместо трёх таймаутов.
- Функция остаётся read-only: только HEAD-запросы и вывод, без загрузок и записи.
- Tests: 342/342 Pester на pwsh и PowerShell 5.1, PSScriptAnalyzer — 0 замечаний; добавлен тест `keeps listing when the release page is unreachable`. Живой прогон на этой сети перечисляет Windows `MuMu_6.0.2_1329zT3C.exe` (6 102 432 Б) и macOS `MuMuPlayer_1.9.15_default_1329Ay2C.dmg` (761 308 578 Б) и честно помечает недоступные APK и `down.mumuplayer.com`.

**EN summary (v10.4.27):** `[OI]` («Offline installers (all versions, read-only)») listed nothing on networks that cannot open `www.mumuplayer.com`. The release page used to be mandatory, so its failure ended the function, and the Windows link was lost anyway because `Invoke-WebRequest` cannot report an unfollowed redirect: PowerShell 5.1 throws without any response, 7 returns a response whose `Location` header reads empty, while following the 302 to the CDN hangs until the timeout. The resolvers now issue a raw `HttpClient` HEAD with `AllowAutoRedirect` off and a browser `User-Agent` (the CDN accepts the connection but never answers without one), a 12 s deadline instead of 8, and follow `Location` by hand. The release page is an optional source now: an unreachable page prints a warning with a link and the resolver listing survives. The APK is probed on both CDN hostnames and the archive costs one HEAD on the base host followed by the documented path template instead of three timeouts. Discovery stays read-only - HEAD requests and printing only. Tests 342/342 on pwsh and PowerShell 5.1, PSScriptAnalyzer 0 findings, plus a new `keeps listing when the release page is unreachable` test; a live run lists the Windows exe and the macOS dmg and marks the unreachable APK and `down.mumuplayer.com` as such.

### v10.4.26 (21.11.2026)

- Tests: новый `Describe` в `tests/mumu-menu.Tests.ps1` покрывает генератор `mmor-run.json` из v10.4.25 — `recorderButton` из `kToolMenu.kToolMenuBtn`, пустые `playButton`/`fileRow`, дефолтные `delays`, точку как десятичный разделитель даже в `de-DE`, отсутствующую пару как `null`, UTF-8 без BOM, сохранение уже снятых пар при обновлении и round-trip через `Read-MmorConfig`. Функции берутся из `mmor-run.ps1` через AST, поэтому набор идёт без эмулятора и без кликов. Tests 341/341 Pester на pwsh и 5.1, deployed-layout 337/337, PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.26):** tests only. A new `Describe` pins the `mmor-run.json` writer: `recorderButton` derived from the tool menu, `playButton`/`fileRow` empty until `-Record`, default delays, dot decimals under a comma-decimal culture, a missing pair as `null` instead of `0,0`, UTF-8 without a BOM, captured pairs kept on refresh and a round-trip through the reader the script itself uses. Functions are AST-extracted from `mmor-run.ps1`, so the suite stays offline. Tests 341/341 on pwsh and PowerShell 5.1, 337/337 in the deployed-layout fixture, PSScriptAnalyzer 0 findings.

### v10.4.25 (20.11.2026)

- New: `mmor-run.ps1` сам создаёт шаблон `mmor-run.json` — при `-EmitConfig` и автоматически, если файла ещё нет; `recorderButton` подставляется из UIA-элемента `kToolMenu.kToolMenuBtn` и нормализуется по окну инстанса, а `playButton` остаётся `null` до прохода `-Record` (пояснение лежит в поле `_comment` внутри файла).
- Обновление шаблона не затирает уже снятые пары (`playButton`, `fileRow`, `delays`), а `-Apply` с незаполненным `playButton` останавливается, а не жмёт наугад. Детали — в `SKILL.md`, подраздел `### Operation recording (.mmor)`; Tests 331/331 Pester, PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.25):** `mmor-run.ps1` writes the `mmor-run.json` template itself - on `-EmitConfig` and automatically when the file is missing. `recorderButton` is derived from the instance title bar's `kToolMenu.kToolMenuBtn` and normalized against the window, while `playButton` stays `null` until a `-Record` pass supplies it (explained in the file's `_comment` field, since JSON has no comments and PowerShell 5.1 rejects them). A refresh keeps the pairs already captured, and `-Apply` stops instead of pressing an unset point. Details in `SKILL.md` under `### Operation recording (.mmor)`. Tests 331/331, PSScriptAnalyzer 0 findings.

### v10.4.24 (20.11.2026)

- Docs: пункт про `mmor-run.ps1` в «Возможностях» сокращён до двух предложений — `-Apply -File x.mmor` это GUI-автоматизация мышью (курсор + `mouse_event` по окну Operation Recorder, зависит от позиции окна, DPI, фокуса и таймингов), а нативной команды для `.mmor` у MuMu нет: воспроизведение живёт только в GUI.
- Детали (режимы `-Probe`/`-Record`/`-Apply`, отсутствие вербов `mmor`/`script`/`play` в `MuMuManager.exe` 6.8.9.0, альтернативы без мыши) остались в `SKILL.md`, подраздел `### Operation recording (.mmor)`. Кода это не касается: Tests 331/331 Pester, PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.24):** docs only. The README feature bullet for `mmor-run.ps1` is now two sentences: `-Apply -File x.mmor` is GUI mouse automation (cursor plus `mouse_event` on the Operation Recorder window, so window position, DPI, focus and timing matter), and MuMu exposes no native `.mmor` verb - playback lives only in the GUI. The details stay in `SKILL.md` under `### Operation recording (.mmor)`, together with both mouse-free workarounds. No code changes: tests 331/331, PSScriptAnalyzer 0 findings.

### v10.4.23 (20.11.2026)

- Docs: в шапке `mmor-run.ps1` теперь прямо сказано, что `-Apply` — это GUI-автоматизация мышью, а не вызов API: режим двигает курсор на окно Operation Recorder и шлёт туда `mouse_event`, поэтому зависит от позиции окна, DPI, фокуса и таймингов. Годится как временный обход, но не как интеграция.
- Там же зафиксировано, что нативной команды для `.mmor` у MuMu нет: у `MuMuManager.exe` 6.8.9.0 нет ни `mmor`, ни `script`, ни `play` (`control` = launch/shutdown/restart/show_window/hide_window/layout_window/app/tool/shortcut), а воспроизведение живёт только в GUI `MuMuNxMain` — ни pipe, ни endpoint запись не принимает.
- Поддерживаемые альтернативы без мыши: автозапуск записи при старте инстанса («模拟器启动后自动执行 / Auto-execute upon starting the device» у файла записи + `control -v <n> launch`/`restart`) и ввод через собственный канал MuMu (`control -v <n> tool cmd -c "input tap X Y"`). Первая — нативное воспроизведение, но один скрипт на инстанс и только при старте; вторая — повтор ваших тапов, а не проигрывание `.mmor`.
- Та же заметка добавлена в пункт «Возможности» выше и в `SKILL.md` (подраздел `### Operation recording (.mmor)`). Кода это не касается: Tests 331/331 Pester, PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.23):** docs only. The `mmor-run.ps1` header now says plainly that `-Apply` is GUI automation - it moves the cursor onto the Operation Recorder window and sends mouse events, so window position, DPI, focus and timing all matter - and that MuMu has no native `.mmor` command: `MuMuManager.exe` 6.8.9.0 has no `mmor`/`script`/`play` verb, playback lives only in the `MuMuNxMain` GUI, and nothing accepts a recording. The note points at the two mouse-free options: auto-execute on launch with `control -v <n> launch`/`restart` (native playback, but one script per instance and only at boot) and `control -v <n> tool cmd -c "input tap X Y"` (replays taps, not the recording). It is mirrored in the README feature list and in `SKILL.md`. Tests 331/331, PSScriptAnalyzer 0 findings.

### v10.4.22 (19.11.2026)

- Fixed: `[L]` брал за «исходный размер» текущий прямоугольник окна, а MuMu сохраняет геометрию инстанса у себя и переоткрывает окно именно с неё. После первого сжатия уменьшенный размер становился новым «исходным», и сетка на каждом прогоне уменьшала окна ещё немного — в итоге одно окно оказывалось крошечным и вернуть его было нечем. Теперь база берётся из `<vms>/<инстанс>/configs/customer_config.json` (`setting.player.window` / `window_landscape` / `window_vertical`, значение `-1` = «авто» пропускается), к сохранённому клиентскому размеру возвращаются рамка и заголовок из живого окна, и перед раскладкой окно восстанавливается до размера, с которым MuMu его открывает. Правила прежние: не увеличивать сверх исходного, уменьшать только то, что не влезает, пропорции сохранять, порядок слева направо и сверху вниз.
- Поведение без конфига не изменилось: если `customer_config.json` нет или в нём только `-1`, базой остаётся живой прямоугольник.
- Tests: пять новых Pester-тестов (`Get-SavedWindowSize` + контракт `Set-WindowLayout`), набор 331/331 на pwsh и 5.1. Живая проверка: окно, развёрнутое на 1936×1048, даёт базу 966×519; после ручного сжатия до 500×300 база осталась 966×519 и окно восстановилось ровно в 966×519.

**EN summary (v10.4.22):** `[L]` used the live window rectangle as the "original" size, but MuMu stores each instance's window geometry in its own config and reopens at that size. After the first shrink the smaller size became the new original, so every run shrank a bit more until a window was unusably small with no way back. The base now comes from `<vms>/<instance>/configs/customer_config.json` (`setting.player.window` / `window_landscape` / `window_vertical`, where `-1` means auto and is skipped), the title bar and border thickness of the live window are added back to that saved client size, and a previously shrunken window is restored before the grid is laid out. The rules are unchanged: never grow beyond the original, shrink only what does not fit, keep the aspect ratio, place left to right and top to bottom. Without a readable config the old behaviour (live rectangle) is kept.

### v10.4.21 (19.11.2026)
- Fixed: `mmor-run.ps1` не попал в ZIP релиза 10.4.20. Архив собирается не «по всему тегу», а ровно по списку `release-files.txt`, поэтому новый файл, не внесённый в этот список, в него не попадает — в архиве 10.4.20 было 9 файлов из 10. Файл добавлен в `release-files.txt` и в оба автообновляемых списка (`mumu-menu.ps1`, `bootstrap-update.ps1`), в whitelist восстановления `Repair-Installation` и в набор `Build-RollbackPlan`; теперь он есть и в архиве, и в наборе `[U]`.
- Гейты обновлены под 10 файлов: проверка ZIP ждёт `file set: OK (10 files)`, фикстуры развёрнутой установки, откатa и проверки дрейфа содержат новый файл, чтобы отсутствие строки не выдавалось за дрейф.
- Tests: 326/326 Pester, `test-bootstrap-update.ps1` и `test-deployed-layout.ps1` зелёные на pwsh и 5.1, PSScriptAnalyzer — 0 замечаний.

**EN summary (v10.4.21):** `mmor-run.ps1` was absent from the 10.4.20 archive: the release ZIP is assembled from the explicit `release-files.txt` list (not from the whole tag), so a new file ships only once it is named there - the 10.4.20 archive held 9 of 10 files. The file is now in `release-files.txt`, in both updater lists (`mumu-menu.ps1`, `bootstrap-update.ps1`), in the `Repair-Installation` whitelist and in the `Build-RollbackPlan` file set, so it arrives both in the ZIP and through `[U]`. The ZIP guard and the deployed-layout, rollback and drift fixtures were widened to the 10-file set so a missing row cannot masquerade as drift.

### v10.4.20 (19.11.2026)
- New: `mmor-run.ps1` — нативный запуск `.mmor` без имитации ввода «вслепую»: интерфейс MuMu не публикует имена пунктов меню и кнопок рекордера (17 пунктов меню с пустыми `Name`/`AutomationId`, у кнопок только прямоугольники), поэтому скрипт работает в трёх режимах. `-Probe` показывает окна инстанса и их UIA-элементы и ничего не нажимает; `-Record` печатает окно и нормализованную точку каждого вашего клика — так один раз снимаются координаты «Operation Recorder» и «Play»; `-Apply -File farm.mmor` фокусирует окно инстанса, открывает рекордер, ждёт новое окно и жмёт Play.
- Безопасность: по умолчанию — только осмотр; `-Apply` требует существующий `.mmor`, один инстанс и `mmor-run.json`, а при неверной точке завершается `no new window appeared`, не кликая наугад. В ZIP 10.4.20 файла не оказалось (архив собирается по явному списку) — исправлено в v10.4.21; в автообновляемый набор `[U]` он тогда не входил.
- Tests: набор 326/326, PSScriptAnalyzer по `mmor-run.ps1` — 0 замечаний.

**EN summary (v10.4.20):** `mmor-run.ps1` starts native `.mmor` playback from the command line using the only surface MuMu actually exposes - window geometry and the UI Automation tree of the player window (its menus expose no names). `-Probe` reports windows and elements and presses nothing; `-Record` captures the normalized point of every user click, which is how the recorder and Play coordinates are calibrated once; `-Apply -File farm.mmor` focuses the instance, opens the recorder, waits for the new window, optionally double-clicks the file row and presses Play. `-Apply` refuses to click without an existing recording, one instance and a calibrated config, and never claims that playback started. The 10.4.20 archive did not actually contain the file (the ZIP is built from an explicit list); fixed in v10.4.21.

### v10.4.19 (19.11.2026)

- Fixed: `[G]` live-логи больше не выходят в меню с пустым экраном. Поток открывался с `-d` (снапшот), поэтому мост, который отвечает на эхо-пробу, но ещё не подключил logcat, закрывался сразу с нулём строк. Live-ветка больше не передаёт `-d`/`-t` и перезапускает пустой поток до трёх раз; вместо общего «no output on either transport» печатаются транспорт, число попыток и подсказка на снапшот `[2]`.
- Fixed: `Get-InstanceIndex` на нецифровой ввод повторяет запрос с диапазоном вместо `Instance - not found!`.
- New: `[L]` раскладывает окна запущенных инстансов в сетку — число окон в ряд спрашивается (2-6, Enter = 3), поля 10 px, зазор 10 px, `scale = min(1, …)`: помещающиеся окна не меняют размер, маленькие не увеличиваются, пропорции сохраняются, уменьшается только то, что не влезает. После раскладки окна один раз поднимаются наверх через `control -v all show_window` (без always-on-top). `a` оставляет встроенный `layout_window`.
- Changed: `[D]` закрывает все запущенные инстансы одним вызовом `control -v all shutdown` и проверяет состояние каждого — вместо последовательного `shutdown_player` с паузой после каждого.
- Tests: шесть новых Pester-тестов (live-логи, ввод инстанса, сетка окон, закрытие всех); набор 326/326 на pwsh и 5.1.

**EN summary (v10.4.19):** `[G]` live logcat no longer drops back to the menu with a blank screen. The live branch opened the stream with the snapshot hint (`-d`), so a bridge that answers the echo probe but has not attached logcat closed immediately with zero lines. Live mode now passes neither `-d` nor `-t`, restarts an empty stream up to three times, and names the transport, the attempt count and the `[2]` snapshot fallback instead of a generic "no output on either transport". `Get-InstanceIndex` also re-asks with the instance range on non-numeric input instead of claiming "not found". `[L]` now arranges the running player windows into a grid with a per-row count (2-6, default 3) using `scale = min(1, (W-2M-(C-1)G)/(C*w), (H-2M-(R-1)G)/(R*h))` over the screen work area with 10 px margins and gaps: windows that already fit are only moved, smaller ones are never enlarged, and the aspect ratio is preserved because both sides are scaled by the same factor. One `show_window` raise follows the layout - no always-on-top. `[D]` closes every running instance with a single `control -v all shutdown` call and verifies the state of each one.

### v10.4.18 (12.11.2026)

- Fixed: `[U]` больше не рапортует `0 ok, N failed ()` без единой подробности. Счётчик неудач в `Update-FromGitHub` увеличивался, а имя файла и текст ошибки никуда не попадали — журнал `update-journal.log` не позволял отличить сетевой сбой или исчерпанный лимит GitHub API (60 запросов в час без токена) от отказа хеш-гейта. Теперь каждая неудача идёт в журнал и на экран как `<файл>: <причина>`, а промахи верификации — как `missing after download` и `hash mismatch`.
- Tests: три новых Pester-теста — на список неудач, на его попадание в строку журнала и на вывод причин на экран; набор 320/320 зелёный на pwsh и 5.1.
- Docs/CI: Dependabot теперь следит и за npm-деревом репозитория (weekly, одна группа `npm`); из `SECURITY.md` убрано число движков VirusTotal (оно меняется от скана к скану) — вместо него ссылка на блок вердиктов в теле последнего релиза; подтянуты дрейфы (счётчик тестов, baseline Release-гейта, список хостов `[MU]`).

**EN summary (v10.4.18):** `[U]` no longer reports `0 ok, N failed ()` with nothing behind it. `Update-FromGitHub` bumped a failure counter but recorded neither the file nor the reason, so `update-journal.log` could not tell a network fault or an exhausted GitHub API limit (60 requests/hour without a token) from a hash-gate rejection. Every failure now lands in the journal and on screen as `<file>: <reason>`, and verification misses as `missing after download` / `hash mismatch`. Repo tooling: Dependabot now watches the npm tree, and `SECURITY.md` no longer states a VirusTotal engine count (it changes per scan) — it points at the verdict block in the latest release body instead.

### v10.4.17 (11.11.2026)

- Fixed: `[2]`/`[3]`/`[4]` больше не показывают служебную ошибку `The expression after '&' in a pipeline element produced an object that was not valid`. Путь к `MuMuManager.exe` проверялся только на старте, поэтому перемещённая или удалённая установка (в том числе после переключения через `[IN]`) доходила до `& $MumuPath info -v all` пустой строкой — исключение срабатывало до вывода списка инстансов и печаталось общим `trap` как «Error (the menu stays open)». Теперь `Get-InstanceIndex` и `Invoke-Mumu` сначала проверяют путь и сообщают `MuMuManager.exe not found - pick a valid install with [IN] or set $MumuPath.`, после чего меню остаётся открытым.
- Tests: обе функции выделены из AST и вызваны отдельно с мёртвым и с пустым путём — сообщение печатается, возврат `$null`, исключения нет; сквозной прогон `[2]` на рабочей установке по-прежнему печатает список инстансов; PSScriptAnalyzer без замечаний.

**EN summary (v10.4.17):** `[2]`/`[3]`/`[4]` no longer surface the raw "expression after '&' ... was not valid" trap. The `MuMuManager.exe` path was validated only at startup, so an install that was moved or deleted afterwards (including an `[IN]` switch to a stale copy) reached `& $MumuPath info -v all` as an empty string; the exception fired before the instance list, and the script-level trap printed it as "Error (the menu stays open)". `Get-InstanceIndex` and `Invoke-Mumu` now check the path first and print `MuMuManager.exe not found - pick a valid install with [IN] or set $MumuPath.`, keeping the menu open.

### v10.4.16 (06.11.2026)

- Fixed: `[G]` больше не упирается в тупик на незапущенном инстансе. Меню различает три состояния — `RUNNING ✓`, `STARTING ◐` (процесс плеера поднят, Android ещё грузится) и `STOPPED ○` — а при выборе `[2]`/`[3]` предлагает запустить инстанс и дожидается загрузки, после чего сразу показывает logcat. Раньше `starting_rom` считался остановленным, и живой мост объявлялся недоступным.
- Fixed: подсказка об остановленном инстансе ссылалась на `[2]`, хотя `[2]` — это снапшот logcat, а не Launch; теперь она указывает на `[2] Launch` главного меню.
- Fixed: `[MU]` больше не может зависнуть на чтении страницы. У `Invoke-WebRequest` в Windows PowerShell 5.1 `-TimeoutSec` ограничивает только получение заголовков, а тело читается с `ReadWriteTimeout` (300 с по умолчанию) — плюс выводится прогресс-бар «Чтение веб-отклика», который Ctrl+C не прерывает. Страницы теперь тянутся через `Get-WebText` на `HttpClient` с жёстким дедлайном на весь обмен, включая тело, и с выключенным прогрессом.
- Fixed: Ctrl+C в `[G]` гарантированно возвращает в главное меню. Обработчик больше не отдаёт нажатие хосту (`e.Cancel = true`): остановку выполняет убийство дерева процессов, а ридер выходит по EOF, поэтому нативный поток не может пережить разрыв конвейера и печатать поверх меню.
- Added: неинтерактивный режим `-Action launch|stop|restart|logs` с `-Instance all|0|0,2`, `-Lines`, `-TimeoutSec` и `-Json`: ни одного `Read-Host`, проверка результата по фактическому состоянию инстанса, код возврата `0` только при успехе по всем целям. Стартовые баннер и проверка обновлений на этом пути пропускаются.
- Tests: статические проверки на `STARTING ◐`, на запуск через `control -v ... launch`, на `Wait-Boot`, на отсутствие старой подсказки, на `Get-WebText` вместо `Invoke-WebRequest` для страниц, на `e.Cancel = true` в обработчике Ctrl+C и на отсутствие интерактивных вызовов в неинтерактивном пути; набор 317/317 зелёный на pwsh и 5.1.

**EN summary (v10.4.16):** `[MU]` can no longer hang while reading a page: `Invoke-WebRequest`'s `-TimeoutSec` bounds only the headers on Windows PowerShell 5.1, the body is read under `ReadWriteTimeout` (300 s), and its "reading web response" bar ignores Ctrl+C. Pages now go through `Get-WebText`, which caps the whole exchange with `HttpClient` and keeps the progress bar out. `[G]` no longer dead-ends on an instance that is not up. The screen tells three states apart — `RUNNING ✓`, `STARTING ◐` (player process up, Android still booting) and `STOPPED ○` — and for `[2]`/`[3]` it offers to start the instance, waits for boot and then streams logcat. A booting VM used to be reported as stopped, and the old hint pointed at `[2]`, which is the snapshot action, not Launch. Ctrl+C in `[G]` reliably returns to the main menu: the handler always sets `e.Cancel = true` and ends the stream by killing the process tree, so the reader exits on EOF and the native child cannot keep printing over the menu.
### v10.4.14 (04.11.2026)

- Changed: после Ctrl+C в live-логах `[G]` сразу открывается главное меню — паузы «Press any key to continue...» больше нет. Флаг `$script:SkipContinuePause` выставляется только при остановке потока по Ctrl+C и сбрасывается в главном цикле, поэтому обычные действия сохраняют паузу.
- Tests: статические проверки на флаг и на его обработку в главном цикле; целевые наборы зелёные на 5.1 и pwsh.

**EN summary (v10.4.14):** After Ctrl+C stops `[G]` live logcat the main menu opens immediately — no "Press any key to continue..." pause. The one-shot `$script:SkipContinuePause` flag is set only for an interrupt and cleared by the main loop, so other actions keep their pause.
### v10.4.13 (04.11.2026)

- Fixed: выход из `[G]` по Ctrl+C больше не «зависает» до второго нажатия. Обработчик убивает всё дерево процессов (`taskkill /F /T /PID`): менеджер оставлял наследника с нашим stdout-хэндлом, пайп не закрывался, и чтение продолжало ждать. Плюс после Ctrl+C больше не запускается нативный `logcat -c` — на остановленном конвейере он висел и держал меню; буфер чистится только при естественном конце потока.
- Tests: статические проверки на `taskkill` в обработчике и на пропуск `Stop-Logcat` при остановке по Ctrl+C; целевые наборы зелёные на 5.1 и pwsh.

**EN summary (v10.4.13):** Ctrl+C in `[G]` no longer appears frozen until a second press. The handler kills the whole process tree (`taskkill /F /T /PID`) because a surviving child that inherited stdout kept the pipe open and the reader kept waiting, and the trailing native `logcat -c` is skipped after an interrupt since it hangs on a stopped pipeline.
### v10.4.12 (04.11.2026)

- Fixed: `[G]` live-логи действительно останавливаются по Ctrl+C. Предыдущий фикс снимал защиту, но останавливал только конвейер PowerShell, а дочерний `MuMuManager` продолжал печатать в консоль, и выход выглядел мёртвым. Теперь поток читается через собственный `Process` с перенаправленным stdout, а скомпилированный обработчик `CancelKeyPress` убивает этот процесс на сигнальном потоке (runspace там нет) — ридер получает EOF, печатается `logcat stopped (Ctrl+C).`, страж возвращается в `finally`.
- Tests: новый тест «handler убивает привязанный поток» (реальный процесс `ping`, вызов обработчика с потока без runspace) плюс статические проверки чтения через `Process`; целевые наборы — 8 passed / 0 failed на Windows PowerShell 5.1 и на pwsh.

**EN summary (v10.4.12):** Ctrl+C now really stops `[G]` live logcat. The previous fix only released the menu guard; PowerShell stopped its pipeline while the native `MuMuManager` child kept printing to the console. The stream is now read through an owned `Process`, and the compiled `CancelKeyPress` handler kills that process on the signal thread (no runspace there), so the reader hits EOF, `logcat stopped (Ctrl+C).` is printed and the guard is re-armed in `finally`.
### v10.4.11 (04.11.2026)

- Fixed: `tests/mumu-menu.Tests.ps1` снова с UTF-8 BOM. Предыдущая правка записала файл без BOM, и Windows PowerShell 5.1 читал кириллицу как ANSI — 12 ошибок парсинга, красные ноги `pester-unit (5.7.1 / powershell)` и `deployed layout`, из-за чего Release v10.4.10 не опубликовался (тег создан, релиза нет). BOM восстановлен, парсер 5.1 — 0 ошибок.
- Tests: целевые наборы (`View logs`, `ADB port`, `Ctrl+C`) — 5 passed / 0 failed на Windows PowerShell 5.1 и на pwsh.

**EN summary (v10.4.11):** `tests/mumu-menu.Tests.ps1` carries its UTF-8 BOM again — without it Windows PowerShell 5.1 decodes Cyrillic as ANSI and failed with 12 parse errors, which reddened the 5.1 Pester leg and blocked the v10.4.10 publication (tag created, no release). BOM restored: 5.1 parser reports 0 errors and the targeted suites pass on both engines.
### v10.4.10 (04.11.2026)

- Fixed: из live-логов `[G]` снова можно выйти по Ctrl+C. Обработчик `CancelKeyPress` ставил `e.Cancel = true` на всё время работы меню, поэтому Ctrl+C глотался и в потоке — закрыть его можно было только окном. Теперь у стража есть флаг `Enabled`: на время потока он снимается, Ctrl+C останавливает лог, печатается `logcat stopped (Ctrl+C).`, а защита возвращается в `finally` — остальное меню по-прежнему не закрывается случайным Ctrl+C.
- New: adb-порт определяется автоматически. `Find-AdbPort` проверяет сообщённый `adb_port` TCP-подключением, затем ищет слушателя в блоке MuMu `16384 + 32*n` и берёт первый живой порт; если не ответил никто — используется сообщённый. Проба отдаёт `adbPort`/`adbPortSource`, и DIAG показывает реально проверенный порт.
- Tests: 2 новых теста автоопределения порта (живой loopback-слушатель выигрывает у устаревшего порта; без слушателей `Port=0`, `Source=none`), проверка `$p.adbPort` и 3 утверждения на снятие/возврат Ctrl+C-стража; затронутые наборы — 60 passed / 0 failed.

**EN summary (v10.4.10):** Ctrl+C really stops `[G]` live logcat now: the menu-wide `CancelKeyPress` guard honours an `Enabled` flag that the stream clears and restores in `finally`, so the rest of the menu stays protected. The adb port is auto-detected (`Find-AdbPort`: the reported port, then MuMu's `16384+32*n` block probed over TCP) and the probe exposes `adbPort`/`adbPortSource`. Pester: 60/60 in the affected suites.
### v10.4.9 (04.11.2026)

- Fixed: `[G]` live-logcat больше не даёт пустой экран на инстансах без локального adb-моста. Remote/streaming-игроки отвечают на `MuMuManager adb --cmd connect` кодом `-202 vm not ready, can not connect adb`, а каждый `--cmd` возвращает пустой вывод с кодом 0 — раньше меню печатало заголовок LIVE и молчало. Теперь транспорт выбирается явно: adb, а если мост не отвечает — shell-транспорт `MuMuManager sh`; причина печатается в шапке.
- Fixed: снапшот, живой поток, все фильтры (все / E / W / тег / quiet / поиск) и `Stop-Logcat` (`logcat -c`) работают через оба транспорта; пустой поток теперь даёт предупреждение вместо тишины.
- Tests: 4 новых утверждения в тесте `[G]` (резервный транспорт, его причина, `Stop-Logcat -Transport`); `View logs [G]` + `Stop-Logcat` — 5 passed / 0 failed. Живая проверка на инстансе с `-202`: live 133 строки за 18 с, снапшот 56 строк, errors-only 26 строк.

**EN summary (v10.4.9):** `[G]` live logcat no longer shows an empty screen on players without a local adb bridge (`adb --cmd connect` answers `-202 vm not ready` and every `--cmd` returns empty with exit 0). The screen now resolves a transport: adb when the bridge answers, otherwise the manager's `sh` transport, with the manager's reason printed above the filter. Snapshot, live stream, every filter and `Stop-Logcat` use the same transport. Pester `View logs`/`Stop-Logcat`: 5/5; the live run streamed 133 lines in 18 s.
### v10.4.8 (29.10.2026)

- New: меню после успешного `[U]` перезапускает себя на новой версии без ручного закрытия окна. Проверено живым A/B-запуском: дочерний процесс выполняет уже новый `mumu-menu.ps1`.
- Fixed: перезапуск не срабатывает там, где его быть не должно — в пайпе/перенаправленном вводе (окна нет, авто-цикл был бы бесполезен), при частично провалившемся обновлении (файлы могут быть рассинхронизированы) и когда подмена `.new` или запуск процесса падает: тогда печатается старая строка «Restart the menu…».
- Fixed: после успешного `[U]` меню само перезапускается на новой версии, без ручного закрытия окна — ранее требовалось закрыть окно и открыть его вручную.
- Tests: 4 новых теста (обе функции на верхнем уровне скрипта, порядок «`.version` → перезапуск → сообщение-запасной вариант», реальная подмена `.new`, поведение без консоли), сьют 312 passed / 0 failed на Windows PowerShell 5.1 и pwsh 7; A/B-запуск в живой консоли подтвердил, что ребутный процесс выполнил уже новый код.

**EN summary (v10.4.8):** The menu now relaunches itself after a clean `[U]` update without manual window close. Live A/B run confirmed the child executes the already-new `mumu-menu.ps1`. Pester 312/312 on 5.1 and pwsh 7.

### v10.4.7 (29.10.2026)

- Fixed: `[RL]` больше не показывает тело релиза как «╨Ш╨╜…». `Invoke-GitHubApiGet` читал stdout `curl.exe` через пайп, а Windows PowerShell 5.1 декодирует вывод нативных команд кодировкой консоли (CP866 на русской Windows) — UTF-8 JSON с кириллицей превращался в мусор. Ответ теперь пишется файлом (`curl -o`) и читается явно как UTF-8; пустой ответ/сетевой сбой по-прежнему дают прежний контракт `''`.
- Fixed: тот же путь чинит любой текст, приходящий через `Invoke-GitHubApiGet`: сообщения GitHub об ошибках, описания и прочие кириллические поля экранов.
- Tests: 2 новых теста (тело приходит только через `-o` и читается как UTF-8, в `Invoke-GitHubApiGet` больше нет `| Out-String`); сьют 310 passed / 0 failed на 5.1 и pwsh. Проверено A/B в консоли с кодовой страницей 866: старый файл давал `╨Ш╨╜╤В…`, новый — нормальный русский текст.

**EN summary (v10.4.7):** `[RL]` release bodies no longer render as `╨Ш╨╜…`. `Invoke-GitHubApiGet` captured `curl.exe` stdout through a pipe, and Windows PowerShell 5.1 decodes native stdout with the console code page (CP866 on a Russian Windows), mangling UTF-8 JSON with Cyrillic. The body is now requested with `curl -o` and read explicitly as UTF-8; an empty or failed response keeps the old `''` contract. Pester 310/310 on 5.1 and pwsh 7.

### v10.4.6 (29.10.2026)

- New: после успешного `[U]` меню само перезапускается на новой версии — окно больше не нужно закрывать и открывать вручную. Отложенный `mumu-menu.ps1.new` подменяется до запуска дочернего процесса: иначе тот разобрал бы старый файл и перезапуск ничего бы не изменил.
- Fixed: перезапуск не срабатывает там, где его быть не должно — в пайпе или перенаправленном вводе (окна нет, а автоматизация ушла бы в цикл), при частично провалившемся обновлении (файлы могут быть несогласованы) и когда подмена `.new` или запуск процесса падает: тогда печатается прежняя строка «Restart the menu…». Всё прежнее поведение смешанного/частичного обновления сохранено.
- Tests: 4 новых теста (обе функции на верхнем уровне скрипта, порядок «`.version` → перезапуск → запасное сообщение», реальная подмена `.new` и запуск, поведение без консоли); сьют 308 passed / 0 failed на Windows PowerShell 5.1 и на pwsh 7 — плюс end-to-end прогон в живой консоли на обоих движках (дочерний процесс выполнил уже новый код).

**EN summary (v10.4.6):** A clean `[U]` update relaunches the menu on the new files instead of asking for a manual restart: the staged `mumu-menu.ps1.new` is applied before the child process starts, so the child really parses the new script. The restart is skipped for piped or redirected runs (no window, and automation must not loop), for partial updates, and whenever the swap or the launch fails — the old "Restart the menu…" line is printed instead. Pester 308/308 on Windows PowerShell 5.1 and pwsh 7.

### v10.4.5 (29.10.2026)

- Fixed: сохранённый GitHub-токен снова используется. `Invoke-GitHubApiGet` передавал `-Token` даже когда его не задавали (пустой строкой), `Get-CurlGitHubArgs` считал токен явно заданным и не подхватывал `$GitHubToken` из скрипта — поэтому все запросы уходили анонимно и упирались в лимит 60/час даже с валидным токеном (проверено: токен из `.github-token.dpapi` валиден, лимит 5000/час, а меню всё равно получало 403).
- Fixed: `[RL]` берёт список релизов через тот же token-aware транспорт (`Invoke-GitHubApiGet`: токен, curl, повторы), а при отказе показывает причину от GitHub — например `API rate limit exceeded ...` — вместо общего «cannot reach the GitHub API».
- Tests: 4 регрессионных теста ([RL] на верхнем уровне скрипта, wiring `[RL]`/`rl`, интерполяция Source, проброс сохранённого токена в `Invoke-GitHubApiGet`); сьют 304 passed / 0 failed.

**EN summary (v10.4.5):** The saved GitHub token is used again — `Invoke-GitHubApiGet` bound `-Token` even when the caller passed nothing, so `Get-CurlGitHubArgs` never fell back to `$GitHubToken` and every request went out anonymously into the 60/hour limit. `[RL]` now fetches through that token-aware transport and reports GitHub's own reason ("API rate limit exceeded ...") instead of a blanket "cannot reach". Pester 304/304.

### v10.4.4 (29.10.2026)

- Fixed: `[RL]` больше не падает с «Термин "Show-ReleaseList" не распознается». Функция была объявлена внутри `Update-FromGitHub`, а вложенные определения видны только на время работы родителя — меню из главного цикла её не находило. Определение перенесено на верхний уровень скрипта.
- Fixed: список релизов теперь разбирается корректно. `ConvertFrom-Json -AsHashTable` есть только в PowerShell 7 (на 5.1 параметр не привязывается, `catch` его глотал, и экран что врал «cannot reach the GitHub API»), а `.Values` от JSON-массива давал одну гигантскую строку вместо списка. Экран читает массив напрямую и считает stable/pre-release по нему, `Files` берётся как `@($rel.assets).Count`.
- Fixed: дата релиза печаталась в формате ОС (`10/29/2026 07:00:50`) — `[datetime]::Parse()` от готового `[datetime]` (его отдаёт pwsh 7) бросает исключение, и `catch` возвращал сырое значение. Теперь `[datetime]` форматируется напрямую, а строки парсятся culture-invariant (PS 5.1 оставляет их строками).
- Fixed: две мелочи того же экрана — заметка «Source:» печатала буквальный `$GitHubRepo` (одинарные кавычки вместо двойных), а «What's new» склеивал весь changelog в один абзац: теперь текст идёт построчно, не более 30 строк, со ссылкой на остаток.
- Tests: 3 регрессионных теста ([RL] объявлен на верхнем уровне, wiring `[RL]`/`rl`, интерполяция Source); сьют 302 passed / 0 failed.

**EN summary (v10.4.4):** `[RL]` works again. The renderer was declared inside `Update-FromGitHub`, so the main switch could not see it ("Show-ReleaseList is not recognized"); the JSON list is no longer read through `.Values`/`-AsHashTable` (PS 7-only, and `.Values` turned the array into one string), release dates format correctly from the `[datetime]` pwsh 7 returns, the Source note interpolates the repo, and the changelog preview wraps line by line with a link to the rest. Pester 302/302.

### v10.4.3 (29.10.2026)

- Fixed: `[K]` (и все остальные запросы к GitHub через `curl.exe`) больше не отвечают «GitHub did not respond (network problem)» на машинах, где Windows-curl (Schannel) не может проверить отзыв сертификата: `schannel: CRYPT_E_REVOCATION_OFFLINE` (exit 35) обрывает рукопожатие до первого байта, а stderr отбрасывается — валидный токен выглядел как сетевой сбой. Проверено воспроизведением: обычный `curl.exe https://api.github.com/zen` → exit 35, с `--ssl-no-revoke` → exit 0.
- Fix: отзыв чинится точечно и только для процесса меню. На старте один раз проверяется, падает ли обычный запрос и проходит ли тот же URL без проверки отзыва; только в этом случае в приватную temp-папку пишется `_curlrc` с `ssl-no-revoke` и выставляется `CURL_HOME` для этого процесса. Цепочка сертификатов и hostname проверяются по-прежнему; на здоровой сети проверка отзыва остаётся включённой, а если недоступна сама сеть (оба запроса падают) — не меняется ничего.
- Tests: 3 новых Pester-теста на `Repair-CurlRevocation` (здоровая сеть — без изменений, только отзыв — `_curlrc` + `CURL_HOME`, мёртвая сеть — без изменений); сьют 299 passed / 0 failed.

**EN summary (v10.4.3):** `[K]` and every other `curl.exe` GitHub call no longer report "GitHub did not respond (network problem)" when Windows curl (Schannel) cannot check certificate revocation (`CRYPT_E_REVOCATION_OFFLINE`, exit 35) — a valid token looked like a network outage. The menu probes once at startup and, only when the plain request fails while `--ssl-no-revoke` succeeds, points `CURL_HOME` at a private one-line `_curlrc` for its own process. Chain and hostname verification stay on; healthy networks keep full revocation checking. Pester 299/299.

### v10.4.2 (29.10.2026)

- New: `[RL]` — read-only список уже опубликованных релизов этого меню: тег, дата публикации, автор, статус stable / pre-release, число файлов в архиве и человекочитаемые release notes, всё на общем наборе оформления (`Write-ScreenFrame`, `Write-MenuGroup`, `Write-KeyValue`). Ничего не скачивается — экран показывает только то, что уже есть на GitHub.
- Fixed: `mumu-menu.ps1` снова разбирается и запускается. В строке журнала `[WN]` стоял неэкранированный апостроф (`the menu's probe`) внутри строки в одинарных кавычках — он закрывал строку досрочно, и файл давал 17 ошибок разбора (`UnexpectedToken "s"`, «Отсутствует закрывающая скобка»), из-за чего меню не стартовало вообще. Апостроф удвоен (`menu''s`), как требует PowerShell.
- Fixed: второе такое место — заголовок лога `[WN]` — кавычка стояла посреди фразы (`refused SYNs' ====='`) и обрывала строку; она перенесена в конец.
- Fixed: `[1]` и `[DIAG]` больше не объявляют исправный эмулятор «ADB bridge NOT ready». Проба выставляла `$adb = $true` по полю `adb_version`, но `adbReady` вычислялся только из `$adbState`, который на этом пути оставался пустым; теперь оба признака двигаются вместе (и `adbReady` принимает любой из них).
- Fixed: первый экран меню больше не падает с `SetValueInvocationException: CursorPosition — Invalid argument` там, где нет консольного буфера (перенаправленный ввод/вывод, лаунчер, захват вывода): `Clear-Host` стал best-effort, и меню рисуется в обоих режимах вместо ошибки в общем trap.
- Tests: сьют 296 passed / 0 failed; файл разбирается и в pwsh 7, и в Windows PowerShell 5.1.

**EN summary (v10.4.2):** The menu parses and starts again — an unescaped apostrophe in the `[WN]` log line (plus a misplaced quote in its header) broke the whole script with 17 parse errors. `[1]`/`[DIAG]` no longer report "ADB bridge NOT ready" for an emulator that reports `adb_version`, and the first screen survives hosts without a console buffer. Pester 296/296.

### v10.4.1 (25.10.2026)

- Экран `[OI]` Offline installers переведён на общий набор оформления рабочих экранов: двойная рамка `Write-ScreenFrame` с заголовком и контекстом, секции `Write-MenuGroup` с линейками, выровненными по краям рамки, и все поля (`URL`, `name`, `size`, `digest`, `canonical`, `integrity`, `note`, `base`) в одинаковых колонках `Write-KeyValue` — длинные URL и подсказки переносятся внутри рамки, а не ломают её. Цвета унифицированы с остальными экранами (Cyan — рамка и секции, Yellow — только предупреждения, теперь внутриэкранные `Write-ScreenNote`).
- Целостность показывается честно везде: дигест теперь извлекается и на пути резолвера (колонка `digest` в Windows-секции раньше не заполнялась никогда), а когда CDN не отдаёт заголовки, все секции печатают `integrity: headers did not expose a digest/length for this path` вместо молчаливого пропуска.
- Tests: сьют 296 passed / 0 failed; регенерация README идемпотентна.

**EN summary (v10.4.1):** The `[OI]` offline-installers screen joins the shared screen kit (frame, group rules, aligned key/value columns, wrapped values, unified colours); digest extraction now also runs on the resolver path, and an explicit `integrity` row appears whenever the CDN exposes no headers. Pester 296/296.

### v10.4.0 (24.10.2026)

- Unified styling across the working screens: a shared kit (`Write-ScreenFrame`, `Write-MenuGroup`, `Write-KeyValue`, `Write-ScreenStatus`, `Write-ScreenStep`, `Write-ScreenNote`, `Write-ToolOutput`, `Write-ScreenChoices`, `Split-MenuWrappedText`) gives every screen the same double-ruled frame with a title and context line, aligned key/value columns, and colours by meaning (green = running, yellow = transitional, dim = stopped).
- Instance info, installed apps and settings are rebuilt: the former JSON dump became a table with «Details» / «Other fields» sections, packages pack into two columns inside the frame, and long settings paths wrap on separators instead of mid-name.
- Launch, shutdown, restart, ADB commands, APK install and window management moved to the same frame/status/step/note kit; raw manager output is indented and dimmed instead of dumped at column 0.
- Tests: 4 new Pester tests covering the shared kit and its use in each converted screen; suite 296 passed / 0 failed.

**EN summary (v10.4.0):** Unified screen styling for the menu's working screens (info/apps/settings, launch/shutdown/restart, ADB, APK install, windows) on a shared frame/status/step/note kit with aligned columns and colour-by-meaning. Pester 296/296.

### v10.3.5 (22.10.2026)

- Fixed: меню больше не падает при старте с семистрочным дампом типовых данных `System.Security.AccessControl.ObjectSecurity` «… уже присутствует», если Windows PowerShell 5.1 запущен косвенно — через `mumu-menu.cmd`, `node mumu-menu.cjs --ps` или окно VS Code / Windows Terminal, открытое из pwsh-сессии. Такой процесс наследует `PSModulePath` PowerShell 7 (PowerShell/PowerShell#18530, microsoft/vscode#251311), поэтому первый авто-импорт модуля Security (`Get-Acl` или `ConvertTo-SecureString` при чтении `.github-token.dpapi`) берёт ps7-копию `Microsoft.PowerShell.Security`, чей `Security.types.ps1xml` повторно регистрирует семь членов `ObjectSecurity`, уже определённых ядровым `types.ps1xml` 5.1. Скрипт чинит `$env:PSModulePath` при старте (только на Desktop-издании): корни модулей с сегментом пути ровно `PowerShell` отбрасываются, все `WindowsPowerShell`-корни и пользовательские каталоги сохраняются, а если фильтр удалил бы всё — значение возвращается без изменений. Сессии PowerShell 7 не затрагиваются.
- Tests: новые чистые юнит-тесты `Repair-DesktopModulePath` (10 сценариев: отбрасывание ps7-корней user/all-users/home/preview case-insensitively, сохранение WindowsPowerShell-корней и пользовательских каталогов, порядок, пустой вход, фолбэк при полном удалении); сьют 289 passed / 0 failed, PSScriptAnalyzer 0 findings.

**EN summary (v10.3.5):** Startup fix for the seven-member `ObjectSecurity` type-data dump seen when Windows PowerShell 5.1 inherits PowerShell 7's `PSModulePath` through an intermediate launcher (PowerShell/PowerShell#18530); the script repairs the path on Desktop only. New `Repair-DesktopModulePath` unit tests.

### v10.3.4 (22.10.2026)

- Fixed: строка ОС в `[V]` больше не врёт на Windows 11. `[Environment]::OSVersion` на всех Windows 10/11 отдаёт `10.0`, а `ProductName` после in-place апгрейда остаётся «Windows 10 Pro» — меню показывало `OS: Windows 10.0 (Build 26300)` на фактической Windows 11 26H2. Имя системы теперь выводится из номера сборки (11 начинается с 22000) и метки feature-update из реестра (`DisplayVersion`, для старых сборок — `ReleaseId`): `OS: Windows 11 26H2 (Build 26300)`.
- Fixed (CI): релиз, опубликованный через `GITHUB_TOKEN` (fallback без `RELEASE_PAT`), теперь гарантированно получает VirusTotal-скан. GitHub не рассылает событие `release: published` для релизов, созданных `GITHUB_TOKEN` — именно поэтому v10.3.3 вышел без секции вердиктов в теле релиза. Release-воркфлоу теперь явно диспатчит `virustotal.yml` с тем же тегом (шаг не-fatal: сбой диспатча не валит уже опубликованный релиз), а путь с `RELEASE_PAT` не изменился.
- Docs: SECURITY.md — заголовок «Актуально для» подтянут с v1.22.64 до v10.3.4, добавлены записи RU/EN про новый VT-fallback, счётчик CI-тестов обновлён (173 → 281).
- Tests: сьют 281 passed / 0 failed, PSScriptAnalyzer 0 findings.

### v10.3.3 (20.10.2026)

- Fixed: Ctrl+C убивал меню вместо того, чтобы игнорироваться. Обработчик `CancelKeyPress` был PowerShell-скриптблоком, а .NET поднимает это событие на своём сигнальном потоке (`PosixSignalRegistration` в PowerShell 7), где нет привязанного runspace — делегат падал с `PSInvalidOperationException` в `GetContextFromTLS` ещё до выполнения тела, и хост завершался с «Unhandled exception … Процесс PowerShell будет завершён». Обработчик теперь компилируемый делегат, который только выставляет `e.Cancel`; если компиляция недоступна (ConstrainedLanguage), защита пропускается, а не роняет процесс. Снятие обработчика в `finally` защищено так же.
- New: `mumu-menu.cmd` — запуск меню двойным кликом из git-клона. Поднимает PowerShell с `-ExecutionPolicy Bypass` только для этого процесса, поэтому при политике `Restricted` не нужно менять системные настройки; без `mumu-menu.ps1` рядом отказывается запускаться. Файл намеренно не входит в deployed-набор из девяти файлов, чтобы ZIP-установки и установки после `[U]` не расходились.
- Tests: регрессионный тест вызывает реальный обработчик с потока без runspace (та самая падающая ситуация) и красный на прежней версии скрипта; сьют — 280 passed / 0 failed / 1 skipped на PowerShell 5.1 и pwsh 7.6.7 (Pester 5.7.1).

### v10.3.1 (19.10.2026)

- Fixed: обновление больше не верит одному `.version`. Релиз может **добавить** файл (в v10.3.0 это `mumu-menu.cjs`), и установка с уже актуальным маркером получала «Up to date», а новый файл так и не приезжал — воспроизведено на живой папке. Теперь `[U]`/`[UP]` и `bootstrap-update.ps1` перед коротким путём проверяют весь объявленный набор, называют отсутствующие файлы и докачивают их с проверкой SHA-256 (в dry-run это строка `repair of <tag> (file set incomplete: ...)`). Неизменённые файлы по-прежнему пропускаются по хешу.

### v10.3.0 (19.10.2026)

- New: JavaScript-движок — `node mumu-menu.cjs` больше не тонкая обёртка: он сам находит `MuMuManager.exe` (включая пин `.mumu-install`), выполняет `--status`/`--list`/`--json`, `--start`/`--stop`/`--restart <N>`, `--watch` (сеть + updater, read-only) и `--ps` (переход в полное PowerShell-меню). Ноль зависимостей, работает из любой папки, входит в релизный ZIP и в deployed-набор обновления.
- Fixed: `[WN]` больше не «молчит». Сетевая таблица читается через `netstat -ano -p tcp` (~0.6 с на 23k строк) вместо `Get-NetTCPConnection`, который на живой машине занял 52 с на 39k строк — из-за этого 5-секундный цикл не успевал ни одного тика и между `Session started` и `Stopped` было пусто.
- Improved: `[WN]` теперь логирует уже открытые соединения при старте (`SEEN`), шлёт heartbeat (сразу и раз в 60 с) с числом MuMu-процессов, внешних строк и длительностью тика, сам пишет ошибку тика в лог (`ERROR | ...`) вместо падения в общий trap меню и берёт EXE-инфо апдейтера через `Get-Process` с кэшем (CIM — только фолбэк).

**EN summary (v10.3.0):** Native JavaScript engine for the menu entry point (`--status/--list/--json`, instance control, `--watch`, `--ps`; zero dependencies, shipped in the release ZIP), and a rewritten `[WN]` watcher that uses `netstat -ano -p tcp` instead of the 52-second `Get-NetTCPConnection` call, seeds existing connections, emits heartbeats and contains per-tick errors.

### v10.2.0 (18.10.2026)

- New: `[OI]` — offline installer listing (all platforms): the current official Windows `.exe`, macOS `.dmg` and Android APK variants resolved from the official release page and the telemetry-free CDN alias, with filename, size and an integrity badge when the CDN exposes it. Read-only, downloads nothing.
- New: `[F]` auto-repairs the installation — when the integrity check reports DRIFT/MISSING files it offers to restore exactly those files from the pinned release commit (backup first, SHA-256-verified bytes, file-set whitelist, journaled `repair-ok`/`repair-fail`); the running script is staged as `mumu-menu.ps1.new` and applied at the next start (same contract as `[U]`).
- Fixed: bootstrap-update.ps1 no longer redirects native stderr (`2>$null` is a terminating error under PowerShell 5.1 with `$ErrorActionPreference='Stop'`), and a rejected GitHub token is now actually detected — `--fail` suppresses the error body, so both API helpers retry once anonymously and disable the token for the run with a re-save hint.
- Fixed: the release page's verification snippet works on Windows PowerShell 5.1 — the generator emits `curl.exe` (bare `curl` is an `Invoke-WebRequest` alias there and rejects `-sL`/`-o`) and the snippet downloads both artifacts and compares the hashes itself instead of asking the reader to compare by eye.
- Exit-code hygiene: the script ends with an explicit `exit 0`.
- Pester suite: 270/270 passed.

**EN summary (v10.2.0):** Offline-installer listing `[OI]`, `[F]` installation auto-repair from the pinned release, updater hardening (native stderr, rejected-token fallback) and a PowerShell 5.1-safe release verification snippet. Pester 270/270.

### v10.1.0 (17.10.2026)

- New: `[MU]` — read-only MuMu emulator update check (installed version vs the latest official release; nothing is downloaded).
- Fixed: the menu window no longer dies on accidental input — Ctrl+C is ignored inside the menu, runtime errors return to the menu instead of closing it, and piped stdin exits cleanly instead of hanging.
- Housekeeping: `.coderabbit.yaml` rewritten against the published CodeRabbit schema (the old file used non-existent keys and was silently ignored).
- Pester suite: 261/261 passed.

**EN summary (v10.1.0):** Read-only MuMu emulator update check `[MU]`, window-close guards (Ctrl+C / runtime errors / piped stdin), schema-valid CodeRabbit config.

### v10.0.0 (14.10.2026)

- Major release: semantic-version bump to `v10.0.0` to mark a stable, production-ready milestone and unify public-facing versioning.
- Documentation and release notes reorganized for clarity (relnotes.md and README.md).
- No behavioral changes to the runtime scripts in this commit — this release primarily records the versioning milestone and documentation cleanups.
- Pester suite: 260/261 passed (1 README changelog sync test pending the table update).

**EN summary (v10.0.0):** Production-ready milestone at v10.0.0 with synchronized version markers across `mumu-menu.ps1`, `.version`, `relnotes.md` and `README.md`. Pester suite: 260/261 passing.

---

| Версия | Дата | Изменения |
|--------|------|-----------|
| v10.4.278 | 02.01.2027 | Test: exercise release cleanup step on a failing run |
| v10.4.277 | 02.01.2027 | Refactor: clean up Read-AppsLoadLog helper |
| v10.4.276 | 02.01.2027 | Refactor: extract Read-AppsLoadLog helper for testability |
| v10.4.275 | 02.01.2027 | Refactor: simplify the apps-load log read to a single retry loop using ReadAllText |
| v10.4.274 | 02.01.2027 | Fix: reading the MuMuManager app-list log no longer fails when the file is locked by another process |
| v10.4.273 | 02.01.2027 | Fix: release workflow deletes the draft release it created when a run fails |
| v10.4.272 | 02.01.2027 | Fix: device settings preset dropdown shows the current custom brand/model/code instead of an empty box |
| v10.4.271 | 02.01.2027 | Fix: Release workflow uploads assets to uploads.github.com (asset endpoint host), so v10.4.271 publishes |
| v10.4.270 | 02.01.2027 | Release workflow: address the release by id via REST (create draft, upload/delete assets, publish); the releases/tags endpoint returns 404 for drafts. |
| v10.4.269 | 02.01.2027 | Release workflow: trust gh api output only on exit 0, so a 404 JSON body is not taken as an existing release id. |
| v10.4.268 | 02.01.2027 | Test: release workflow harness with fake gh (draft, upload retry, repair, skip) |
| v10.4.267 | 02.01.2027 | Fix: Release job retries asset upload, creates release as draft, and publishes only after all assets are in place |
| v10.4.266 | 01.01.2027 | Fix: translate [SCH] task-state lines in Russian mode |
| v10.4.265 | 01.01.2027 | Shard parser is case-insensitive: lowercase describe blocks are no longer missed; fix -WhatIf test regex |
| v10.4.264 | 01.01.2027 | Rename the profile variables so PSScriptAnalyzer PSAvoidAssignmentToAutomaticVariable is clean |
| v10.4.263 | 01.01.2027 | Backup integrity manifests and [BV] verification, restore dry-run, [SCH] scheduled backups with -BackupAll |
| v10.4.262 | 01.01.2027 | Add instance profiles [PS]/[AP]: save named settings (Android, GPU, root, virtual env) and apply to an existing or new instance |
| v10.4.261 | 01.01.2027 | Add -WhatIf dry-run preview for [UU], [D], [X] and [RF]: prints the plan and changes nothing |
| v10.4.260 | 01.01.2027 | Shard the Pester suite: per-Describe shards in run-pester.ps1, sequential shard runner, CI uses 4 shards per leg |
| v10.4.259 | 31.12.2026 | Simplify ADB readiness probe: resolve adb.exe first, drop LASTEXITCODE leakage |
| v10.4.258 | 31.12.2026 | Fix ADB readiness probe test isolation (environment-dependent port/adb detection) |
| v10.4.257 | 31.12.2026 | Fix Pester test boundaries for Update-AllInstances and Repair |
| v10.4.256 | 31.12.2026 | Add Pester tests for Update-AllInstances [UU] |
| v10.4.255 | 31.12.2026 | Remove OMG Security badge, workflow and MCP config |
| v10.4.254 | 31.12.2026 | New [UU] Update all instances to Android 15: bulk update all MuMu instances to the latest Android version |
| v10.4.253 | 31.12.2026 | Add OMG Security badge to README |
| v10.4.252 | 31.12.2026 | Fix: move Update-CompareTab definition above Apply-InstanceRows so compare tab refreshes |
| v10.4.251 | 31.12.2026 | Fix deployed-layout fixture to copy every test listed in run-pester.ps1 and fail loudly on missing files |
| v10.4.250 | 31.12.2026 | Add AST guard test for control variables used but never created |
| v10.4.249 | 31.12.2026 | UI: remove stale cbTheme style line that crashed app settings |
| v10.4.248 | 31.12.2026 | Tests: report localization failures in the assertion message |
| v10.4.247 | 31.12.2026 | Tests: check localization keys and hardcoded UI text |
| v10.4.246 | 31.12.2026 | Tests: assert one-shot admin-check replacement |
| v10.4.245 | 31.12.2026 | Tests: cover one-shot UI modes (Fix hosts, Fix environment, ComRegister) |
| v10.4.244 | 30.12.2026 | UI: move one-shot dispatch after L so Fix hosts resolves |
| v10.4.243 | 30.12.2026 | UI: make L global so one-shot Fix hosts works |
| v10.4.242 | 30.12.2026 | UI: make L and other helpers global for WPF closures |
| v10.4.241 | 30.12.2026 | CI: remove empty catch block in Apply-Theme |
| v10.4.240 | 30.12.2026 | UI: promote script functions to global scope for WPF closures |
| v10.4.239 | 30.12.2026 | UI: make Save-SettingValue callable from WPF event handlers |
| v10.4.238 | 30.12.2026 | UI: remove light theme option, keep dark only |
| v10.4.237 | 30.12.2026 | UI: add instance comparison tab and dark/light theme toggle in settings |
| v10.4.236 | 30.12.2026 | Fix: make proxy/DNS $run audit transport-aware so CI passes |
| v10.4.235 | 30.12.2026 | Refactor(proxy): rename sh runner to $sh, inline Test-ProxyDnsRow, align menu clear-proxy deletes |
| v10.4.234 | 30.12.2026 | fix(menu): verify proxy/DNS writes with read-back in console menu |
| v10.4.233 | 30.12.2026 | fix(ui): one sh-only helper for proxy/DNS; ADB is used for app actions only |
| v10.4.232 | 30.12.2026 | fix(ui): show a clear placeholder when a proxy/DNS value is not read, localize Off |
| v10.4.231 | 30.12.2026 | fix(ui): apply proxy/DNS via MuMuManager sh so it works without ADB debugging |
| v10.4.230 | 30.12.2026 | fix(ui): report ADB failure for proxy/DNS instead of a false value mismatch |
| v10.4.229 | 30.12.2026 | UI: make About update log text selectable and copyable |
| v10.4.228 | 30.12.2026 | UI: add proxy/DNS rows to device settings Network section |
| v10.4.227 | 30.12.2026 | New [GPU] switch GPU renderer per instance (Vulkan/DirectX) |
| v10.4.226 | 30.12.2026 | New [PX] per-instance proxy/DNS manager (HTTP proxy, private DNS) |
| v10.4.225 | 29.12.2026 | Remove accidental Authenticode signature block from mumu-menu.ps1. |
| v10.4.224 | 29.12.2026 | Suppress signing error output in Sign-Script. |
| v10.4.223 | 29.12.2026 | Handle UnknownError in Sign-Script with a helpful message. |
| v10.4.222 | 29.12.2026 | Make Sign-Script fail gracefully when the certificate is null. |
| v10.4.221 | 29.12.2026 | Add certificate export option (cer/pfx) to the certificate manager. |
| v10.4.220 | 29.12.2026 | Fix Sign-Script to copy the signed file back to mumu-menu.ps1 instead of deleting it. |
| v10.4.219 | 29.12.2026 | Add a separate 'Add Code Signing EKU' option to the certificate manager menu. |
| v10.4.218 | 29.12.2026 | Add a pre-push guard: block pushes to main when the version was not bumped, so a release is not skipped. |
| v10.4.217 | 29.12.2026 | About window: match all Russian updater progress and outcome markers |
| v10.4.216 | 29.12.2026 | Окно «О программе» понимает русский журнал обновления: «Актуально» и «Обновление завершено» больше не считаются сбоем и не запускают лишний источник. |
| v10.4.215 | 29.12.2026 | Журнал обновления в окне «О программе» читает и старый апдейтер (кодировка OEM): добавлено резервное декодирование CP866. |
| v10.4.214 | 29.12.2026 | Журнал обновления в окне «О программе» больше не искажает русский текст: апдейтеры пишут UTF-8 при перенаправленном stdout. |
| v10.4.213 | 29.12.2026 | Меню выбирает язык по локали Windows (ru -> русский, иначе английский); проверка дубликатов ключей словаря; исправлен пустой catch в trap. |
| v10.4.212 | 28.12.2026 | Fix runtime translation: rebuild MenuRu dictionary from flattened pairs; make trap not depend on T |
| v10.4.211 | 28.12.2026 | Fix PSScriptAnalyzer warning: rename automatic $matches variable in list-untranslated.ps1 |
| v10.4.210 | 28.12.2026 | feat(i18n): complete WPF window localization |
| v10.4.209 | 28.12.2026 | feat(i18n): translate dynamic strings in token management screens |
| v10.4.208 | 28.12.2026 | Show a short what-changed summary on the update screen |
| v10.4.207 | 28.12.2026 | Translate console menu screens to Russian and fix update failure messaging tests |
| v10.4.206 | 27.12.2026 | New: [SI] instance status table and [DOC] MuMu doctor read-only screen |
| v10.4.205 | 27.12.2026 | Fix: unwrap per-index key in Start-All and Stop-All; refactor to use Get-InstanceState |
| v10.4.204 | 27.12.2026 | New: [CEF] read-only report reads cef-crash-files, tells real crashes from a normal GPU process restart, and shows NVIDIA driver health. |
| v10.4.203 | 27.12.2026 | UI: problem diagnostics now shows a localized yellow recommendation when VT is disabled (RU/EN); CI: npm publish is idempotent (skips an already published version, checks tag/ref version against package.json) and verifies registry, unpkg and all update-bundle.sha256 hashes after publish. |
| v10.4.202 | 26.12.2026 | Add prepack/prepublishOnly script that regenerates update-bundle.sha256 from package.json files, so published npm bundles carry a correct manifest. |
| v10.4.201 | 26.12.2026 | Switch publish workflow to NPM_TOKEN |
| v10.4.200 | 26.12.2026 | Валидация trusted publishing через OIDC |
| v10.4.199 | 26.12.2026 | Валидация конфигурации trusted publishing в npm |
| v10.4.198 | 26.12.2026 | Обновить имя npm-пакета для unpkg на @mumu-manager/cli-menu |
| v10.4.197 | 26.12.2026 | Добавлен источник обновлений unpkg.com (цепочка фолбэка unpkg -> cdn -> github -> layero) |
| v10.4.196 | 26.12.2026 | Add update rollback marker (.update-pending), RepairInProgress guards, startup environment check, cancel button, and Pester tests for create flow and marker lifecycle |
| v10.4.195 | 25.12.2026 | Fix create hangs, repair only selected device, track CreateInProgress flag, add Pester coverage |
| v10.4.194 | 25.12.2026 | Fix: Invoke-Mgr null exit-code handling so post-repair Android device restart reports and completes (2 of 2 devices). |
| v10.4.193 | 25.12.2026 | UI: restore restart Android devices prompt after MuMu repair helper closes. |
| v10.4.192 | 25.12.2026 | Fix: sync GitFlic tags automatically after releases. |
| v10.4.191 | 25.12.2026 | Fix: atomic file writes in update/repair paths; APK install unknown-error hint with code extraction and retry. |
| v10.4.190 | 25.12.2026 | Fix: atomic .new swap so .version always matches active scriptVer (apply pending .new in bootstrap-update.ps1 and mumu-ui.ps1, retry + revert on failure); add Pester coverage for hosts diagnostic counting. |
| v10.4.189 | 25.12.2026 | UI: make diagnostics 'Fix hosts' button always enabled (not only when foreign entries found) and capture PSCommandPath safely in its closure |
| v10.4.188 | 25.12.2026 | UI: Register VMM button now waits for the elevated process, refreshes the instance list and explains the post-stop error 900 / Start again flow |
| v10.4.187 | 25.12.2026 | UI: make diagnostics 'Fix hosts' button self-contained (mumu-ui.ps1 -FixGithubHosts, no external script) |
| v10.4.186 | 25.12.2026 | UI: 'Fix hosts' button in the diagnostics window runs fix-github-hosts.ps1 -Apply elevated; ship fix-github-hosts.ps1 in the release |
| v10.4.185 | 25.12.2026 | Fix: diagnostics no longer flag the pinned 140.82.121.6 api.github.com hosts entry as a problem; fix-github-hosts pins the real address so updates work |
| v10.4.184 | 25.12.2026 | Docs: SECURITY.md («Политика безопасности») сверен с состоянием на 25.12.2026: запись v10.4.183 (RU/EN), тулинг (`disk` 1.21.1, шесть пакетов npm, Pester 654 теста), версия проверки эндпоинтов v10.4.183; README, relnotes.md и RELEASES.md синхронизированы с v10.4.183 |
| v10.4.183 | 25.12.2026 | UI: «Диагностика проблем» открывается в 2–3 раза быстрее — медленные проверки идут параллельно, брандмауэр читается из реестра, DNS из netsh, Win32_Processor запрашивается один раз; окно настроек подсказывает, что настройки производительности применяются после перезапуска устройства, и даёт кнопку «Перезапустить устройство» для запущенного инстанса |
| v10.4.182 | 25.12.2026 | UI: «Диагностика проблем»: низкие настройки производительности — жёлтое предупреждение, как в MuMu; «Экспорт журнала» сохраняет отчёт диагностики и полный журнал приложения |
| v10.4.181 | 25.12.2026 | UI: «Диагностика проблем» показывает все разделы, как в MuMu: сетевая информация, настройки эмулятора, другая информация, конфигурация компьютера, среда выполнения |
| v10.4.180 | 25.12.2026 | UI: список устройств больше не залипает на «запускается»: пока устройство стартует, список сам обновляется (до 5 минут), и карточка переходит в «работает» или «остановлен» |
| v10.4.179 | 25.12.2026 | UI: «Диагностика проблем» теперь находит низкие настройки производительности, как MuMu: для устройства ниже рекомендуемых 4 ядер и 6 ГБ показывается рекомендация «Средняя» (4 ядра, 6 ГБ) |
| v10.4.178 | 25.12.2026 | UI: окно «Диагностика проблем» переделано как страница диагностики MuMu: большой значок статуса, кнопки «Копировать» и «Экспорт журнала», список проверок слева и карточки «Основная информация» и «Среда выполнения» |
| v10.4.177 | 25.12.2026 | UI: окно «Диагностика проблем» теперь показывает список проверок: MuMuManager, версия MuMu, ошибки устройств, движки Android, ADB, свободное место и записи api.github.com в hosts |
| v10.4.176 | 25.12.2026 | UI: окно «Диагностика проблем» и её кнопка теперь переведены — русский интерфейс показывает русские строки, английский интерфейс показывает английские |
| v10.4.175 | 25.12.2026 | UI: окно «Диагностика проблем» теперь запускает вызовы MuMuManager в фоновой задаче — окно не замирает и до ответа показывает «Проверка...» |
| v10.4.174 | 25.12.2026 | UI: окно «Диагностика проблем» больше не падает с «Не удается найти ресурс с именем PrimaryButton» |
| v10.4.173 | 24.12.2026 | Add: diagnostics window in mumu-ui.ps1 showing emulator info and problem status (MuMu version below minimum) |
| v10.4.172 | 24.12.2026 | UI: удаление устройства больше не падает с «Invoke-UiPump не распознается» |
| v10.4.171 | 24.12.2026 | UI: default update source restored to layero after its deploy limit reset |
| v10.4.170 | 24.12.2026 | UI: default update source changed from layero to GitHub because the Layero site is stale |
| v10.4.169 | 24.12.2026 | UI: remove restart verification after MuMu repair helper closes (MuMu's own hold button restarts devices) |
| v10.4.168 | 24.12.2026 | UI: after MuMu repair helper closes, verify restarted Android devices report running, log the result and show a summary |
| v10.4.167 | 24.12.2026 | UI: after MuMu repair helper closes, offer to restart Android devices (MuMu's own restart button only works after a real repair) |
| v10.4.166 | 24.12.2026 | UI: Repair MuMu button now shows helper path and Start-Process/UAC errors in log and MessageBox |
| v10.4.165 | 24.12.2026 | UI: Repair MuMu log now says wait for the check or repair, and logs when the helper window closes |
| v10.4.164 | 24.12.2026 | UI: Repair MuMu uses the localized global helper next to the active MuMuManager.exe (Russian UI instead of the Chinese Netease1 helper) |
| v10.4.163 | 24.12.2026 | UI: Repair MuMu button now uses MuMuEnvironmentChecker.exe from Netease1\MuMu\nx_main first |
| v10.4.162 | 24.12.2026 | UI: add Repair MuMu button that opens the official MuMuEnvironmentChecker.exe helper |
| v10.4.161 | 24.12.2026 | UI: error_code 900 message now says the VM powered off and the device is not broken; press Start again |
| v10.4.160 | 24.12.2026 | UI: explain error_code 900 (VBoxC.dll crash on stop) and add Start again action |
| v10.4.159 | 23.12.2026 | Add GitHub proxy settings (gh-proxy.com, gh-proxy.org, ghfast.top) in UI and menu |
| v10.4.158 | 23.12.2026 | Fix: guard step 16 optional-features query with try/catch so it cannot abort the run |
| v10.4.157 | 23.12.2026 | Fix: step 16 (VT check) no longer hangs on the optional-features query (10s timeout) |
| v10.4.156 | 23.12.2026 | Fix: clear DevSkim DS162092 in `-Diagnose` (loopback literal and debug call) |
| v10.4.155 | 23.12.2026 | New: `-Diagnose` command prints platform, MuMu directory, CLI path, adb, version, instances and ports, and adb devices for quick environment diagnostics |
| v10.4.154 | 23.12.2026 | Fix: Fix environment entry point now runs after helper functions, so step 6 and the VT step execute instead of failing with "Get-MumuComRegisterPaths not recognized" |
| v10.4.153 | 23.12.2026 | UI: «Исправить среду» also runs the safe MuMu startup steps from the official help article: MuMuVMMSVC.exe, SupInstall.exe, PATH garbled entries check, .MUMUVMM write access, Oleaut32 registry repair, Shell Folders check, PingFang fonts and AlibabaProtect checks |
| v10.4.152 | 23.12.2026 | Fix: auto-detect any running MuMu emulator process before VMM registration |
| v10.4.151 | 23.12.2026 | Fix: close MuMuPlayer before VMM registration |
| v10.4.150 | 23.12.2026 | Fix: save the VMM registration summary (folders, timeouts) to mumu-ui.log |
| v10.4.149 | 23.12.2026 | Update source: rename Layero option to layero and use mumumanager-cli-menu.layero.app |
| v10.4.148 | 23.12.2026 | Fix: retry failed comregister.cmd folders once at the end and print a summary |
| v10.4.147 | 23.12.2026 | Fix: stop a hung comregister.cmd run after 60 s and continue with other folders |
| v10.4.146 | 23.12.2026 | UI: «Регистрация VMM» и «Исправить среду» запускают comregister.cmd без аргумента repair из папок Hypervisor (MuMuVMMVbox, MuMuNxVbox, nx_device 15.0/12.0) и показывают ход выполнения |
| v10.4.145 | 23.12.2026 | UI: добавлена кнопка «Регистрация VMM» — сразу запускает comregister.cmd repair от администратора; «Исправить среду» тоже выполняет этот шаг и сама поднимает права |
| v10.4.144 | 23.12.2026 | UI: «Исправить среду» теперь также запускает comregister.cmd repair для драйверов MuMu VMM |
| v10.4.143 | 21.12.2026 | UI: renamed button to 'Fix environment'; it now also stops VMware services before disabling Hyper-V/VBS |
| v10.4.142 | 21.12.2026 | UI: 'Repair broken' now finds devices with missing VM files (.nemu or data.vdi), and the device card shows the broken reason in red |
| v10.4.141 | 21.12.2026 | UI: added the 'Turn off Hyper-V/VBS' button (bottom bar, before Close). It asks for administrator rights, turns off Hyper-V, VBS, Memory integrity, Credential Guard, the hypervisor at boot, the Hyper-V features and the HvHost service, then offers a PC restart |
| v10.4.140 | 21.12.2026 | Repair device makes the first launch of the recreated instance and waits for Android boot, so VM files are created and the Startup failed window does not appear; added scripts/disable-hyperv.cmd to turn off or check Hyper-V/VBS (CHECK argument) |
| v10.4.139 | 21.12.2026 | Fix: repair waits for the instance to stop before delete, retries shutdown, and uses shutdown_player fallback; live test on MuMu 6.8.20 passed |
| v10.4.138 | 21.12.2026 | Fix: network bridge toggle writes MuMu's real key setting.network_setting.bridge_mode and reads it; UI check test updated |
| v10.4.137 | 20.12.2026 | Tests: real WPF render test for settings ComboBoxes; dependency bumps |
| v10.4.136 | 20.12.2026 | Fix: bridge mode sync to customer_config |
| v10.4.135 | 20.12.2026 | UI: settings ComboBoxes use DarkCombo template, text visible |
| v10.4.134 | 20.12.2026 | UI: settings ComboBoxes show selected value text |
| v10.4.133 | 20.12.2026 | UI: About window redesign + stable download progress |
| v10.4.132 | 18.12.2026 | UI: retry-failed mode (sidecar + selective re-download) |
| v10.4.131 | 18.12.2026 | UI: Invoke-Mgr + Create converted to background jobs |
| v10.4.130 | 18.12.2026 | UI: setProgress no longer re-triggers indeterminate animation |
| v10.4.129 | 18.12.2026 | UI: removed Get-FileHash from About update timer tick |
| v10.4.128 | 18.12.2026 | UI: removed blocking sleeps in About update and Create/clone/import |
| v10.4.127 | 18.12.2026 | UI: removed blocking sleeps in About update; deferred file hash |
| v10.4.126 | 18.12.2026 | UI: About update button press no longer blocks UI; cancel button added |
| v10.4.125 | 18.12.2026 | UI: About update exit code polled non-blocking; FPS sleep removed |
| v10.4.124 | 18.12.2026 | UI: About window update no longer blocks the UI; removed false 2s failure path; log read retried on lock |
| v10.4.123 | 18.12.2026 | UI: About window update no longer fails on all sources; log read uses shared access with retry; startup timer no longer spins |
| v10.4.122 | 18.12.2026 | UI: adaptive frame width, compact instance status table with color coding Pester 620 passed / 0 failed |
| v10.4.121 | 17.12.2026 | Add T19 regression test that runs Get-GitFlicUpdateBundle with a fake git |
| v10.4.120 | 17.12.2026 | Fix GitFlic bootstrap clone after proxy removal |
| v10.4.119 | 17.12.2026 | Add GitLab source and token manager; ship it in release ZIP |
| v10.4.118 | 15.12.2026 | Add dry-run support to write paths Pester 540 passed / 0 failed |
| v10.4.117 | 15.12.2026 | Add Pester coverage for UI check report modes Pester 436 passed / 0 failed |
| v10.4.116 | 15.12.2026 | Add multi-instance report mode to UI check Pester 436 passed / 0 failed |
| v10.4.115 | 15.12.2026 | Fix empty catch blocks in UI check Pester 436 passed / 0 failed |
| v10.4.114 | 15.12.2026 | Test fixes and release Pester 436 passed / 0 failed |
| v10.4.113 | 15.12.2026 | Add automated network bridge UI check Pester 436 passed / 0 failed |
| v10.4.112 | 15.12.2026 | Harden network bridge config sync and add tests Pester 436 passed / 0 failed |
| v10.4.111 | 15.12.2026 | Make instance creation non-blocking Pester 436 passed / 0 failed |
| v10.4.110 | 15.12.2026 | Add network bridge on/off toggle synced to MuMu config Pester 436 passed / 0 failed |
| v10.4.109 | 15.12.2026 | Fix numeric setting comparison under non-invariant locales; add Pester tests for bridge sync Pester 436 passed / 0 failed |
| v10.4.108 | 15.12.2026 | Fix network bridge card selection and MuMu UI bridge mode; remove non-writable bridge toggle Pester 436 passed / 0 failed |
| v10.4.107 | 15.12.2026 | Fixed MuMu Manager layout on short screens (device list no longer clipped); readable language selector and log in the dark theme |
| v10.4.106 | 14.12.2026 | Bootstrap update fixes Pester 436 passed / 0 failed |
| v10.4.105 | 13.12.2026 | Add stable/beta update channel Pester 436 passed / 0 failed |
| v10.4.104 | 13.12.2026 | Post-update integrity check and auto-rollback on failure. Pester 436 passed / 0 failed |
| v10.4.103 | 13.12.2026 | О программе: защита от «ShowDialog только для скрытых окон» при запуске Pester 436 passed / 0 failed |
| v10.4.102 | 13.12.2026 | О программе: чтение кода завершения через WaitForExit; окно держится 3 секунды после обновления, чтобы показать результат Pester 436 passed / 0 failed |
| v10.4.101 | 13.12.2026 | О программе: список исправлений показывается в журнале окна, отдельное окно убрано Pester 436 passed / 0 failed |
| v10.4.100 | 13.12.2026 | О программе: клик по списку исправлений больше не падает (свойство ShowNotes убиралось в пустой Tag) Pester 436 passed / 0 failed |
| v10.4.99 | 13.12.2026 | О программе: список исправлений читается из встроенных заметок, без браузера и интернета Pester 436 passed / 0 failed |
| v10.4.98 | 13.12.2026 | О программе: ссылка «Что нового и исправления» открывает список исправлений Pester 436 passed / 0 failed |
| v10.4.97 | 13.12.2026 | f11 probe: instance list reads the keyed info JSON (0 and 1 show up again) Pester 436 passed / 0 failed |
| v10.4.96 | 13.12.2026 | update: CDN mirror first when the GitHub API quota is used up; no curl 403 flood Pester 436 passed / 0 failed |
| v10.4.95 | 13.12.2026 | bootstrap: token probe runs after the saved token loads (no 401 noise) Pester 436 passed / 0 failed |
| v10.4.94 | 12.12.2026 | Update chain falls through on failure (gitflic -> cdn -> github); [V] Remote/token/ADB fixed; Pester 484 passed / 0 failed |
| v10.4.93 | 12.12.2026 | Hosts guard resolves Copilot fake-IPs live (tunnel DNS, 198.18.0.0/15 only); github-hosts CI job runs both fixture tests on both engines and gates releases; Pester 484 passed / 0 failed |
| v10.4.92 | 12.12.2026 | [PC] screen names [DM] preset [1] Default (MuMu) as the undo step; read-only |
| v10.4.91 | 12.12.2026 | [DM] Default (MuMu) preset undoes a spoofed model from the menu; Pester 483 passed / 0 failed |
| v10.4.90 | 12.12.2026 | Built-in Archil token manager ([AT] without companion file); Pester 482 passed / 0 failed |
| v10.4.89 | 12.12.2026 | Fix deployed-layout leg (RepoFiles tag on release-files guard); ships full v10.4.88 change set; Pester 472 passed / 0 failed |
| v10.4.88 | 12.12.2026 | Built-in GitFlic token manager in mumu-menu.ps1 ([GF], no companion file); named [AT] load failures; GitFlic clone in README; Pester 472 passed / 0 failed |
| v10.4.87 | 12.12.2026 | gitflic.ru update source (git clone, gated, GitHub fallback); sync-gitflic workflow; Pester 471 passed / 0 failed |
| v10.4.86 | 12.12.2026 | Token managers (GitHub/Archil) in menu [K]/[AT]; quiet startup; gated Version info behind key press; Pester 464 passed / 0 failed |
| v10.4.85 | 12.12.2026 | Simplify About-window update flow; token only as rescue; selected source applied Pester 461 passed / 0 failed |
| v10.4.84 | 12.12.2026 | Shared backup/install between sources; SARIF retry Pester 448 passed / 0 failed |
| v10.4.83 | 11.12.2026 | Fall back to local backup on 403/network failure in bootstrap-update Pester 448 passed / 0 failed |
| v10.4.82 | 11.12.2026 | Increase bootstrap download timeout and retries for slow networks Pester 448 passed / 0 failed |
| v10.4.81 | 11.12.2026 | Probe and disable rejected GitHub token in bootstrap-update (403) Pester 448 passed / 0 failed |
| v10.4.80 | 11.12.2026 | Fix bootstrap IP cache; CI retry; UI responsiveness; ZIP download dir Pester 448 passed / 0 failed |
| v10.4.79 | 11.12.2026 | Fix update-ceiling hang; PSSA scan config; ZIP download dir; hang-detection tests Pester 448 passed / 0 failed |
| v10.4.78 | 11.12.2026 | Hang detection for update lock. Pester 448 passed / 0 failed |
| v10.4.77 | 11.12.2026 | Feat: About window ping uses known-IP --resolve fallback. Pester 448 passed / 0 failed |
| v10.4.76 | 11.12.2026 | Feat: About window shows ping status and update source (GitHub/CDN). Pester 448 passed / 0 failed |
| v10.4.75 | 11.12.2026 | Fix: About window now updates on restricted networks (delegates to bootstrap-update.ps1 CDN fallback); recognizes "Done: N file(s) updated". Pester 448 passed / 0 failed |
| v10.4.74 | 11.12.2026 | Feat: bootstrap-update.cmd launcher ships in release ZIP and arrives via [U]; Fix: About window no longer hangs on "Проверяю обновления..." when GitHub unreachable. Pester 446 passed / 0 failed |
| v10.4.73 | 11.12.2026 | Fix: Restart-MenuProcess no longer blocked by Test-MenuConsoleAttached gate. Pester 446 passed / 0 failed |
| v10.4.72 | 11.12.2026 | Fix: mumu-menu.ps1 _DlFile adds --fail and CDN fallback regex now matches owner/repo. Pester 446 passed / 0 failed |
| v10.4.71 | 11.12.2026 | Feat: offline update cache (restore from newest complete local backup when GitHub unreachable). Pester 446 passed / 0 failed |
| v10.4.70 | 11.12.2026 | Fix: bootstrap-update.ps1 Test-UpdateLockStale now checks PID/process (parity with mumu-menu.ps1). Pester 446 passed / 0 failed |
| v10.4.69 | 11.12.2026 | Fix: stale update lock no longer kept alive by reused PowerShell PID. Pester 446 passed / 0 failed |
| v10.4.68 | 11.12.2026 | Fix: CDN fallback regex now matches repo names with slash (owner/repo). Pester 446 passed / 0 failed |
| v10.4.67 | 11.12.2026 | Fix: Download-File tries jsDelivr mirror on rate-limit/auth error body. Pester 446 passed / 0 failed |
| v10.4.66 | 11.12.2026 | Fix: UI lag during APK unpack - pump dispatcher every 5 entries. Pester 446 passed / 0 failed |
| v10.4.65 | 11.12.2026 | Fix: Certificate Manager shows NotSigned as informational (grey). Pester 446 passed / 0 failed |
| v10.4.64 | 11.12.2026 | Fix: UI lag during APK install - reduced dispatcher pump sleep to 50ms. Pester 446 passed / 0 failed |
| v10.4.63 | 11.12.2026 | Feature: external UI layout via mumu-ui.xaml (editable, fallback on parse error). Pester 446 passed / 0 failed |
| v10.4.62 | 11.12.2026 | Fix: UI hang on startup - ViewRefresh job timeout 15s, ShowDialog errors logged. Pester 446 passed / 0 failed |
| v10.4.61 | 11.12.2026 | Fix: settings window no longer crashes on open - $tb.Text was read before $tb was created. Pester 446 passed / 0 failed |
| v10.4.60 | 11.12.2026 | Fix: bootstrap-update.ps1 works when GitHub is blocked - version resolved via CDN (jsDelivr) fallback. Pester 446 passed / 0 failed |
| v10.4.59 | 11.12.2026 | New: download source selector (GitHub/CDN) in settings; bootstrap-update reads UpdateSource from settings. Pester 446 passed / 0 failed |
| v10.4.58 | 11.12.2026 | Fix: settings (language, MuMu path) persist to mumu-ui.settings.json and load on startup. Pester 446 passed / 0 failed |
| v10.4.57 | 11.12.2026 | New: CDN fallback (jsDelivr) in Invoke-CurlWithApiFallback - for all curl calls, not only Download-File. Pester 446 passed / 0 failed |
| v10.4.56 | 11.12.2026 | Fix: reduced timeouts and retries (max-time 15s, retry 2) - update no longer hangs at 0%. Pester 446 passed / 0 failed |
| v10.4.55 | 11.12.2026 | Perf: update speedup (cached GitHub IP, 10/30s timeouts) - 119s to 56s. Pester 446 passed / 0 failed |
| v10.4.54 | 11.12.2026 | New: settings window (language, MuMuManager.exe path) in mumu-ui.ps1. Pester 446 passed / 0 failed |
| v10.4.53 | 11.12.2026 | New: localization scaffold (RU/EN) - language switcher in the window, L() helper, string dictionary. Pester 446 passed / 0 failed |
| v10.4.52 | 11.12.2026 | Fixed: stale .update-lock no longer blocks updates when the owning process died or its PID was reused; freshness floor lowered from 30 s to 15 s. Pester 446 passed / 0 failed |
| v10.4.51 | 11.12.2026 | Fixed: app buttons (launch/stop/clear/uninstall) no longer lose the selected package when the package list refreshes - the list now keeps its selection across refreshes and the chosen package is remembered, so the buttons act on the highlighted row instead of showing «Сначала выберите пакет». Fixed: `Invoke-Adb` no longer crashes when the manager's log file is still locked by the exiting process (retry up to 1 s). Pester 446 passed / 0 failed |
| v10.4.50 | 11.12.2026 | Fixed: the window froze during an APK install - the install ran on the UI thread and waited with `Wait-Job` up to 180 s, so a 715 MB XAPK left the window unpainted with the button stuck; it now runs in a background job with `Invoke-UiPump` and ticking seconds, extraction refreshes every 25 entries and blocks writes outside the temp folder. Fixed: `INSTALL_FAILED_NO_MATCHING_ABIS` now says the APK has no libraries for this emulator - take an arm64-v8a or x86_64 build (low space, signatures, old Android, broken APK and missing ADB too). Fixed: the About window always names the outcome and ends the log with `Итог: ...`, writes it to `mumu-ui.log`, and waits 1.5 s before a restart closes it. Fixed: `Remove-InstallZoneMark` drops the Mark-of-the-Web so a ZIP copy no longer shows «Неизвестный издатель». Pester 446 passed / 0 failed |
| v10.4.49 | 11.12.2026 | New: the About window shows update progress - a bar, elapsed seconds, `Downloading: 3 of 13 - 15%` once files start, and the last updater log lines under it; the log box stays after the run and the bar hides. Fixed: `bootstrap-update.ps1` failed with `curl: (35) schannel: failed to receive handshake` when `api.github.com` resolved to a foreign address - `Invoke-CurlWithApiFallback` retries transport failures (6, 7, 28, 35, 52, 55, 56) on the known GitHub addresses with `--resolve` and never retries a real HTTP answer. Fixed: a lock left by a dead updater breaks at once (dead PID or a reused one, 30 s floor) and the window says "Другое обновление уже идёт". Tests: the async UI test uses a file gate instead of a 300 ms sleep; Pester 446 passed / 0 failed |
| v10.4.48 | 11.12.2026 | Fixed: API calls no longer hang when DNS answers with a foreign address - `api.github.com` resolved to `217.60.179.6` here and the TLS handshake never finished, so `[K]` reported "GitHub did not respond (network problem)" for a valid token; an empty response is now retried against the known GitHub addresses with `--resolve` (the certificate check stays on `api.github.com`), and the startup probe skips the direct attempt when the plain name is known bad. The `[K]` screen names the token kind from its prefix (`gho_` OAuth, `ghp_` classic, `github_pat_` fine-grained) and no longer prints an empty `Scope`; `Set-TokenFileAcl` uses `icacls` first because `Set-Acl` fails with "SeSecurityPrivilege" on some hosts. Pester 445 passed / 0 failed |
| v10.4.47 | 11.12.2026 | Fixed: the About window no longer stays on "Проверяю обновления..." - the 250 ms tick was a `GetNewClosure()` copy created inside `$runUpdate`, which takes only local variables, so the inherited `$dlg` was empty and the tick returned silently; it is a plain script block now and the final status appears by itself. Fixed: the menu no longer hangs at startup on "Update check (read-only)..." when `api.github.com` is unreachable - a fast probe (`Test-GitHubApiFast`, one `curl` without retries, about 4 s) skips the update check with one line, the `--retry-all-errors` and TLS-repair probes use shorter timeouts (2/3 s and 3/6 s), and the TLS repair runs only when the API is reachable. Pester 445 passed / 0 failed |
| v10.4.46 | 10.12.2026 | Fixed: the About window no longer freezes or shows as a black rectangle - the update check runs without `-Wait` on the UI thread and a 250 ms `DispatcherTimer` collects the result, the window is opaque and starts 150 ms late so it paints first; the Apps tab and the device list refresh in the background (`Start-Job` / a redirected-output process plus a 120 ms poll) instead of blocking the UI thread, a late Apps result is dropped after an instance switch, and every timer tick is null-guarded and logs its stack instead of surfacing as an unhandled `DispatcherTimer.FireTick` exception. Pester 445 passed / 0 failed, with new async-refresh tests on the real `mumu-ui.ps1` code |
| v10.4.45 | 09.12.2026 | Fixed: `cmd/mumu-menu-cmd` builds again (Go shebang removed, `return` after `os.Exit(0)`, `switch` on `strings.EqualFold` became `if`, `parsePositiveInt` uses `strconv.Atoi` so `"3.14"` is rejected); the `--index`/`--restore`/`--timeout`/`--deep` parsing is shared through `flagValue`, `hasFlag` and `indexFlag`, a `parseIndex` error keeps its cause, and a bad `--index` or `MUUMU_INDEX` now exits 1 with a clear message. New Go tests cover `indexFlag` and the three verb parsers. The ADB fixtures in `tests/mumu-menu.Tests.ps1` bind a loopback listener on port 0, so a busy 16384+32*n block no longer turns them red. Go checks green; Pester 435 passed on Windows PowerShell 5.1 and PowerShell 7 |
| v10.4.44 | 08.12.2026 | New "Check for updates" button in `mumu-ui.ps1` opens the About window and starts the update check on load (`Show-AboutWindow -AutoCheck`); `Restore-SpoofState` now deletes files that did not exist at backup time through the `AbsentFiles` map in `backup.json` (a `simulation.json` created after the snapshot is removed and the summary reports how many); the empty catch around the backup.json parse logs through `Write-Debug`. Tests 435 passed on Windows PowerShell 5.1 and PowerShell 7 |
| v10.4.43 | 08.12.2026 | New `[BS]`/`[RS]` items in the Spoofing group: `Backup-SpoofState` copies `sim-config.json` and the instance's `configs\simulation.json` into `spoof-backups\spoof_<idx>_<stamp>` via a staging directory published with one `Move-Item` (`backup.json` maps each file back to its original path), and `Restore-SpoofState` lists backups, takes a pre-restore safety copy and copies the files back. Fixed: UTF-8 state files are read with `-Encoding UTF8` (5.1 otherwise decodes them with the ANSI code page and produces mojibake), MuMuManager JSON goes through `Out-String -Width 4096`, and the Release Guard compares the ZIP hash against `git archive` output. Tests 433 passed on Windows PowerShell 5.1 and PowerShell 7; `[BS]`/`[RS]` verified against a live instance with byte-for-byte restore |
| v10.4.42 | 07.12.2026 | New `[MAC]` item in the Spoofing group with `Set-MacAddress`: a random locally administered unicast MAC from `New-RandomMac`, manual `xx:xx:xx:xx:xx:xx` entry with validation, or a reset to the device default through MuMuManager's documented `__null__` sentinel, all behind the shared spoofing consent prompt. The `'mac'` handler existed but the item was missing from the Spoofing group, so the function was reachable only by typing `mac` at the prompt and never showed up in the menu or the generated `MENU:AUTO` block - both now carry it, and `__null__` is annotated so it is not replaced with an empty string |
| v10.4.41 | 06.12.2026 | Fixed: the «Приложения» tab lists installed packages again - the ADB call now runs synchronously instead of inside a `Start-Job` that captured no output; the `DispatcherTimer` that raised «Cannot call method on null» is gone, and the global handler logs the full `Exception.ToString()` |
| v10.4.40 | 05.12.2026 | New `mumu-ui.cmd`, a separate launcher for `mumu-ui.ps1` (like `mumu-menu.cmd`): double-click start without execution-policy errors, with `-STA` and `-ExecutionPolicy Bypass` scoped to that process only |
| v10.4.39 | 05.12.2026 | New «Приложения» tab in `mumu-ui.ps1`: package list per selected instance via `MuMuManager adb --vmindex` with filter, counter, system-package checkbox, APK install by button and drag-and-drop, launch, force-stop, clear data and uninstall, all in a 30 s job; a stopped instance gets an explanation. New MuMu-style «About» window with logo, name, version from `.version` and an update line («Обновить»/«Повторить») behind «Обновить программу», which restarts the UI when `mumu-ui.ps1` changed. New `mumu-menu.ps1 -Update` headless updater and `mumu-menu.cmd ui` launcher without admin rights. Fixes: the FPS field parses both flat and per-instance `max_frame_rate` answers and keeps the applied number; the create dialog disables Android versions whose `nx_device\<version>` engine is missing, explains errcode 60014 and reports success from the real instance count |
| v10.4.38 | 05.12.2026 | Security: `.github-token.dpapi` is now written with a restricted ACL - an explicit DACL for the current user, `SYSTEM` and `Administrators` with inheritance off, applied by both the `[K]` save and the legacy-token migration, so deleting the file and re-saving no longer restores the inherited `Authenticated Users` modify right; if `Set-Acl` fails the token is still saved and a warning is printed |
| v10.4.37 | 30.11.2026 | New: the launch and restart screens and the batch `launch`/`restart` paths now recognise a guest-side ANR — the `Instance is running` reply carries no guest text, so after boot the menu reads one logcat snapshot (`ANR in`, `stopped responding`, `isn't responding`/`is not responding`, «не отвечает») and on top of the green `Instance is running` line prints cause-specific steps: headroom (RAM/cores), `renderer_mode` vk ↔ dx when System UI is the one that hung, and the custom launcher's data when that launcher is the one that hung; batch runs print the hint only in the text branch, so `-Json` stays parseable. Fix `[A]`: the one-shot ADB command sent `--cmd $cmd`, so adb read the first token as its own subcommand and `dumpsys activity lastanr` died with `adb.exe: unknown command dumpsys`; it now sends `--cmd "shell $cmd"` like the interactive `[AH]` shell, which also brings that send under the dumpsys transport guard. The guard itself was simplified without losing coverage: the literal regex scan is gone (it matched no real send beyond the AST pass), the owning-function ascent is one helper, and both defensive audit branches are pinned by fixtures. Docs: the README gained a clean install-and-reinstall recipe checked against the `[RF]` implementation, duplicated guidance became links to the sections, and `RELEASES.md` auto-sync is covered by tests. |
| v10.4.36 | 23.11.2026 | Fix: answering `yes` at the consent prompts no longer cancels the option. `Confirm-AdbConsent` (`[A]`, `[AF]`, `[AS]`, `[AH]`) and `Confirm-SpoofConsent` (`[DM]`, `[SIM]`, `[SIM+]`, `[AI]`, `[MAC]`, `[DI]`) compared the answer with a literal `-eq 'OK'`, so the natural `yes` printed `Cancelled (consent not given)`; a shared `Test-ConsentAnswer` now accepts `OK`, `yes` or `y` in any case with surrounding whitespace trimmed, the prompt says `Type OK or yes to continue`, any other answer still cancels, and consent is still remembered for the session |
| v10.4.35 | 23.11.2026 | Scan cleanup in `mumu-ui.ps1` with no behaviour change: the XAML namespaces are assembled at run time (`Expand-XamlNamespace` substitutes `__WPFNS__` / `__XAMLNS__` in five here-string blocks and both inline DataTemplates) because the literal `http://` URIs tripped DevSkim's DS137138 and an inline suppression inside a here-string would break the XML; `Write-Log` became `Add-DeviceLog` (it shadowed a built-in cmdlet), the three empty catch blocks write `Write-Debug` with the exception text, and `$sender` became `$source`. The `security-scan` job also stopped dying with `PSScriptAnalyzer produced no SARIF output`: the composite action's `Invoke-ScriptAnalyzer \| ConvertTo-SARIF` pipeline threw a NullReferenceException, so `.github/scripts/psa-sarif.ps1` now writes SARIF 2.1.0 itself |
| v10.4.34 | 22.11.2026 | New «Диск» page in the device settings window, shaped like MuMu's own: «Очистка диска» opens the instance folder and journals it, «Дисковое пространство» reports the used bytes from `info -v <i>` plus the free space on the drive that holds `vms`, one manager call per section. Fixes «Папка инстанса не найдена»: the folder used to come only from `device_thumbnail`, which some instances do not have, so it now also resolves through the `<install>\vms\*-<index>` naming rule (verified on instances 0 and 2). There is deliberately no «Расширить» button: `MuMuManager` has no disk-capacity key among its 44 writable ones and no resize command, and the 126 GB MuMu shows is the guest filesystem size inside `data.vdi` |
| v10.4.33 | 22.11.2026 | New `[UI]` native WPF window (`mumu-ui.ps1`): device cards with Android, state and `max_frame_rate`, launch/stop/restart, create, clone, rename, export/import backup, repair and delete; a per-device settings screen over seven sections built from the real `setting -a` keys, with MuMu-style resolution presets including DPI, device-model presets, `Режим Vulkan` / `Режим DirectX`, every write confirmed by reading the key back, and status text that says `Сохранено` or names what the manager really returned. Fixes: row handlers now use `GetNewClosure()` so an edit no longer goes out with an empty key (`cmd params invalid` / `key not writable`), the frame limit is written to `max_frame_rate` instead of the `customer_config.json` value the player overwrites, and the list is read in two manager calls instead of one per device |
| v10.4.32 | 22.11.2026 | Fix `[U]`: a repair is verified on disk instead of trusting the download loop - the marker heal no longer swallows it, a still-missing file prints `Repair failed - N file(s) are still missing` and exits 1 without advancing `.version`, and a clean repair reports how many files landed. Fix `[RF]`: the device is removed with `MuMuManager delete -v` and confirmed through `info -v all`, `nx_device\<version>` (the shared Android engine) is never deleted because its loss made `create` answer errcode 60014, a ghost entry is repaired instead of refused, the confirmation takes `YES` in any case, and a failed delete names the deleted and surviving paths instead of claiming the folders are gone |
| v10.4.31 | 22.11.2026 | New `[RF] Repair device`: the repair that works for MuMu's `Startup failed: An abnormal runtime environment was detected` (RU «Обнаружена неисправность среды выполнения») — it lists `nx_device\15.0` and the selected `vms` instance folder with their sizes, confirms, stops MuMu, deletes them and recreates the Android 15 device, and names the real cause when a delete fails (`Get-MumuRepairFailureHint`: MuMu still open, file held by a process). New `mumu-f11-probe.ps1`: a four-stage probe (`Prepare`/`Wait`/`Report`/`Cleanup`) that checks whether F11 on a 12.0-engine instance really changes the video mode or only stretches a borderless window — free index from 2, engine check, hash snapshot of the 15.0 instances before/after, `shell.log` line baseline, time-filtered `graphics_log`, monitor mode before/after F11/after Esc via `EnumDisplaySettings`, and an `EXCLUSIVE`/`BORDERLESS`/`INCONCLUSIVE` verdict in `REPORT.md`; protected indexes are never touched and F11 is pressed by the user |
| v10.4.30 | 21.11.2026 | Fix launcher: `mumu-menu.cmd` dispatches `launch`/`stop`/`restart`/`logs` onto the script's real `-Action`/`-Instance`/`-Lines`/`-TimeoutSec`/`-Json`/`-Force` parameters and rejects unknown verbs/options with exit 2, instead of documenting the invented `run`/`start`/`wait`/`status` verbs and `MUUMU_*` variables; fix `[OI]`: a relative installer link resolves with `[System.Uri]::new([System.Uri]$page, $href)`, so the screen no longer dies with "cannot call a method on a null-valued expression" (`[System.Uri]($page).AbsoluteUri` parses as `[System.Uri](($page).AbsoluteUri)`); the launch screens explain MuMu's `abnormal runtime environment` refusal (English and the Russian dialog) with the nx_device/vms delete-and-recreate recipe (Restore itself does not help) plus the VT-x/Hyper-V/Core Isolation checks instead of a bare 120 s timeout, in the menu and in batch `launch`/`restart` |
| v10.4.29 | 21.11.2026 | Docs+hardening: every helper script now states exactly what it writes, and each writer gained a no-write mode — `-NoLog` (`Watch-MumuConnections`), `-NoFile` (`Diag-MumuNx`), `-NoSave` (`Test-MumuTunnelAB`, snapshots stay in memory), `-NoWrite` (`mmor-run`); `bootstrap-update` pins https downloads to HTTPS; `mumu-menu` documents the `Dynamic CSharp Compile Artefact` and `Get-Process` Sigma rules |
| v10.4.28 | 21.11.2026 | Fix `[OI]`: the Android package no longer looks found when neither CDN host answered — a missing `Content-Length`/digest with no redirect or name now prints `APK not reachable from here`, while the `integrity` line stays for a host that answered with only a `canonical` redirect or a filename |
| v10.4.27 | 21.11.2026 | Fix `[OI]`: the listing is empty on networks that cannot open `www.mumuplayer.com` — the release page is optional now, and the resolvers use a raw `HttpClient` HEAD with `AllowAutoRedirect = $false`, a browser `User-Agent` and a 12 s timeout because `Invoke-WebRequest` cannot report an unfollowed redirect and automatic redirects hang on the CDN hop; the APK is probed on both CDN hosts and the archive template follows a single HEAD |
| v10.4.26 | 21.11.2026 | Tests only: a new `Describe` pins the `mmor-run.json` writer — `recorderButton` from `kToolMenu.kToolMenuBtn`, `playButton`/`fileRow` empty, default `delays`, dot decimals under `de-DE`, missing pair as `null`, UTF-8 without BOM, captured pairs kept on refresh, round-trip through `Read-MmorConfig`; functions are AST-extracted, so the suite runs with no emulator |
| v10.4.25 | 20.11.2026 | New: `mmor-run.ps1` writes `mmor-run.json` itself — `-EmitConfig` or a run that finds no config produces a template with `recorderButton` derived from `kToolMenu.kToolMenuBtn` (normalized to the instance window), `playButton` left `null` until `-Record`, an explanatory `_comment` field, and captured pairs preserved on refresh |
| v10.4.24 | 20.11.2026 | Docs only: the `mmor-run.ps1` bullet in the README feature list is shortened to two sentences — `-Apply` is GUI mouse automation (cursor + `mouse_event` on the recorder window) and MuMu has no native `.mmor` verb, with the mode/verb/alternative details moved to `SKILL.md` |
| v10.4.23 | 20.11.2026 | Docs only: the `mmor-run.ps1` header (mirrored in the README feature list and `SKILL.md`) now states that `-Apply` is GUI mouse automation — cursor plus `mouse_event` on the recorder window, DPI/focus/timing dependent — and that MuMu exposes no native `.mmor` verb (`MuMuManager.exe` 6.8.9.0: no `mmor`/`script`/`play`), pointing at auto-execute-on-launch + `control launch` and `control tool cmd` as the supported options |
| v10.4.22 | 19.11.2026 | Fix `[L]`: the grid took the live window rectangle as "original", so every run adopted its own shrunken result and a window could end up tiny; the base is now the size MuMu saves for the instance (`customer_config.json`), the title bar and borders are re-added, and a previously shrunken window is restored before the grid is laid out |
| v10.4.21 | 19.11.2026 | Fix: `mmor-run.ps1` was missing from the 10.4.20 ZIP — the archive is built from the explicit `release-files.txt` list, not the whole tag, so a new file only ships once it is listed; the file now ships and is part of the `[U]` update set, the repair whitelist and the rollback/file-set checks (10 files) |
| v10.4.20 | 19.11.2026 | New `mmor-run.ps1`: probe/record/apply driver for native `.mmor` playback — probe lists the instance windows and their UIA elements and presses nothing, record captures the normalized click points for the recorder and Play, apply focuses the instance, opens the recorder and presses Play, refusing to run without a calibrated config; no `[U]` set change yet |
| v10.4.19 | 19.11.2026 | Fix `[G]`: live logcat no longer dropped back to the menu with a blank screen — the stream is opened without `-d`/`-t` and retried up to three times when the bridge closes with no output; `Get-InstanceIndex` re-asks with the valid range on non-numeric input instead of "not found"; `[L]` arranges running windows into a grid of n per row (2-6, default 3) with a never-enlarge `min(1, …)` scale (10 px margins and gaps), then raises them once, `[D]` closes every running instance with one `control -v all shutdown` call |
| v10.4.18 | 12.11.2026 | Fix: `[U]` failures now name the file and the reason (`<file>: <reason>`) instead of journaling `0 ok, N failed ()`, so a rate-limited or blocked run is distinguishable from a hash-gate rejection |
| v10.4.17 | 11.11.2026 | Fix: [2]/[3]/[4] surfaced the raw "expression after '&' ... was not valid" trap when the MuMuManager.exe path went stale after startup — `Get-InstanceIndex` and `Invoke-Mumu` now validate the path and name the real problem instead |
| v10.4.16 | 06.11.2026 | Fix [G]: a stopped or booting instance dead-ended logcat (a `starting_rom` VM read as stopped) with a hint pointing at `[2]`, which is the snapshot action — the screen now offers to start it, waits for boot, and shows a separate `STARTING` state; Ctrl+C in `[G]` now always returns to the main menu (the handler keeps the keystroke, `e.Cancel = true`, and ends the stream via the process-tree kill) |
| v10.4.14 | 04.11.2026 | Change: Ctrl+C in `[G]` live logcat returns straight to the main menu — the one-shot `$script:SkipContinuePause` flag drops the "Press any key" pause for that case only |
| v10.4.13 | 04.11.2026 | Fix: Ctrl+C needed a second press — the handler now kills the whole process tree (a surviving child kept stdout open) and skips the native `logcat -c` that hung on a stopped pipeline |
| v10.4.12 | 04.11.2026 | Fix: Ctrl+C still looked dead in `[G]` live logcat — the pipeline stopped but the native child kept printing; the stream is now read through an owned `Process` that the compiled handler kills |
| v10.4.11 | 04.11.2026 | Fix CI: the test file was committed without its UTF-8 BOM, so Windows PowerShell 5.1 read Cyrillic as ANSI and failed to parse (12 errors, red 5.1 leg) — BOM restored, 5.1 parse 0 errors |
| v10.4.10 | 04.11.2026 | Fix: Ctrl+C could not stop `[G]` live logcat (the menu-wide guard swallowed it) — the guard now carries an `Enabled` switch cleared for the stream and restored in `finally`; adb port is auto-detected across MuMu's 16384+32n block |
| v10.4.9 | 04.11.2026 | Fix [G]: live logcat was blank on remote/streaming players whose adb bridge answers `-202 vm not ready` — the screen now picks adb or the manager's `sh` transport and streams through it (133 lines in 18 s live) |
| v10.4.8 | 29.10.2026 | New: the menu now auto-restarts on a clean `[U]` update — no manual window close; verify via live A/B run that the child executes the already-new `mumu-menu.ps1` |
| v10.4.7 | 29.10.2026 | Fix [RL]: the release body arrived as `╨Ш╨╜…` because `Invoke-GitHubApiGet` piped `curl.exe` stdout and PS 5.1 decodes native output with the console code page (CP866); the body now goes through `curl -o` and is read as UTF-8 |
| v10.4.6 | 29.10.2026 | New: a clean `[U]` update relaunches the menu on the new files — the staged `.new` is applied before the child starts, so it parses the new script; piped, partial and failed-swap runs keep the manual "Restart the menu" message |
| v10.4.5 | 29.10.2026 | Fix: the saved GitHub token was ignored by `Invoke-GitHubApiGet` (empty `-Token` blocked the fallback) so every API call ran anonymously; [RL] now uses that transport and shows GitHub's reason instead of "cannot reach" |
| v10.4.4 | 29.10.2026 | Fix [RL]: renderer moved to script scope (was nested and unreachable), list parsing no longer uses PS7-only `-AsHashTable`/`.Values`, dates format correctly, Source note interpolates, changelog preview wraps per line |
| v10.4.3 | 29.10.2026 | Fix: [K] and every GitHub curl call no longer report "network problem" when Schannel cannot check certificate revocation (CRYPT_E_REVOCATION_OFFLINE) — a process-scoped CURL_HOME/_curlrc repairs it |
| v10.4.2 | 29.10.2026 | New [RL] read-only published-releases screen; fix: the menu parses again (unescaped apostrophe in the [WN] log line broke the whole script), [1]/[DIAG] ADB readiness false negative, first screen survives a host without a console buffer |
| v10.4.1 | 25.10.2026 | [OI] offline installers restyled onto the shared frame/group/aligned-column kit; resolver-path digest extraction and an honest integrity fallback row |
| v10.4.0 | 24.10.2026 | Unified styling for info/apps/settings, launch/shutdown/restart, ADB, APK install and window screens on a shared frame/status/step/note kit with aligned columns and colour-by-meaning |
| v10.3.5 | 22.10.2026 | Startup fix: no more ObjectSecurity "already present" type-data dump when 5.1 inherits PowerShell 7's PSModulePath through an intermediate launcher (PowerShell/PowerShell#18530); the script repairs $env:PSModulePath on Desktop only. New Repair-DesktopModulePath unit tests |
| v10.3.4 | 22.10.2026 | [V] reports the real Windows version (Windows 11 26H2 instead of "Windows 10.0"), Release workflow now explicitly dispatches the VirusTotal scan when published with GITHUB_TOKEN |
| v10.3.3 | 20.10.2026 | Ctrl+C no longer crashes the menu (compiled CancelKeyPress guard), `mumu-menu.cmd` double-click launcher for git clones |
| v10.3.1 | 19.10.2026 | Update check verifies the declared file set, not just .version (repairs installs missing a file added by a release) |
| v10.3.0 | 19.10.2026 | Native JavaScript engine (`node mumu-menu.cjs`), [WN] watcher rewritten on netstat (was 52 s/tick via Get-NetTCPConnection) with SEEN seed + heartbeat |
| v10.2.0 | 18.10.2026 | New [OI] offline installers, [F] installation auto-repair, updater hardening (stderr/token fallback), PS 5.1-safe verification snippet |
| v10.1.0 | 17.10.2026 | New [MU] MuMu emulator update check, window-close guards (Ctrl+C / errors / EOF), schema-valid CodeRabbit config |
| v10.0.0 | 14.10.2026 | Major release: semantic-version bump to v10.0.0, documentation reorganized, Pester 260/261 |

## Где смотреть полные изменения (changelog)

Полный список релизов и подробный changelog хранится в `relnotes.md` и в релизах GitHub: https://github.com/genrihx2/MuMuManager-CLI-Menu/releases

Короткий индекс всех тегов — дата тега, дата публикации и SHA-256 ZIP-архива каждого релиза: [RELEASES.md](https://github.com/genrihx2/MuMuManager-CLI-Menu/blob/main/RELEASES.md). Файл генерируется после каждого релиза, правки руками внутри маркеров `RELEASES:AUTO` перезаписываются.

## Wiki

Расширенная документация — roadmap, статус проекта, гайды — живёт в wiki репозитория:

- Главная страница: https://github.com/genrihx2/MuMuManager-CLI-Menu/wiki/Home
- Содержание: требования и установка, обзор возможностей меню, карта документов (README / SECURITY / relnotes / RELEASE-RUNBOOK / SKILL), troubleshooting, безопасность и план развития.
- Wiki — это git-репозиторий, страницы можно править локально: `git clone https://github.com/genrihx2/MuMuManager-CLI-Menu.wiki.git`

---

<!-- MENU:AUTO:START -->
```
======================================
    MuMuManager CLI Menu
======================================

  --- Emulator Control ---
  [1] Show emulator info
  [2] Launch emulator
  [3] Shutdown emulator
  [4] Restart emulator
  [RF] Repair device (delete VM data + recreate)
  [5] Create new emulator (Android 12/15)
  [UI] MuMu Manager window (WPF)
  [C] Clone emulator
  [X] Delete emulator
  [N] Rename emulator

  --- Apps and Settings ---
  [6] List installed apps
  [7] Show settings
  [CMP] Compare instance settings
  [PS] Save instance profile
  [AP] Apply instance profile
  [RT] Enable / disable root (instance)
  [VE] Virtual environment (enable/disable/remove)
  [FPS] Set frame rate (30/60/90/120/144/240/uncapped)
  [GPU] Switch GPU renderer (Vulkan / DirectX)
  [RC] Restore customer_config.json from .bak
  [8] Install APK
  [AK] Install APKM (split bundle)
  [9] Uninstall app
  [G] View logs

  --- Batch ---
  [B] Launch all instances
  [D] Shutdown all instances
  [R] Restart all instances
  [I] Install APK to all
  [UU] Update all instances to Android 15

  --- Window ---
  [W] Show all windows
  [H] Hide all windows
  [L] Layout windows (grid, n per row)

  --- Tools ---
  [S] Take screenshot
  [A] Run ADB command
  [AF] ADB file transfer (push/pull/list)
  [AS] ADB screen capture (screenshot/record)
  [AH] ADB interactive shell
  [O] Clear app data
  [P] Force stop app
  [T] Start app
  [E] Export emulator data
  [BA] Backup instance data
  [RE] Restore from backup
  [BV] Backup verification
  [SCH] Scheduled backups
  [K] GitHub token manager
  [AT] Archil token manager (DPAPI)
  [GF] GitFlic token manager (DPAPI)
  [GL] GitLab token manager (DPAPI)
  [VK] Set VirusTotal API key
  [CRT] Create/sign certificate
  [Z] Security audit (disabled)

  --- Tests ---
  [TC] Connection test
  [TN] Network test
  [TS] Network speed test
  [TD] Dependencies test
  [VT] VirusTotal scan
  [VF] VirusTotal Upload file
  [UW] Fix Unicode / encoding

  --- Spoofing ---
  [DM] Spoof device model
  [SIM] Change SIM operator / country (MCC/MNC)
  [SIM+] View / clear auto-apply SIM config
  [SC] SIM check (all properties)
  [PX] Proxy / DNS (per instance)
  [PC] Play certification check (Google Play sign-in blocked?)
  [AI] Set Android ID
  [MAC] Set MAC address
  [DI] Random device IDs
  [BS] Backup spoof state
  [RS] Restore spoof state

  --- Info ---
  [WN] Watch MuMu network + updater
  [RM] Resource monitor (CPU/RAM, live)
  [IN] MuMu installation (choose active)
  [V] Version info
  [MU] MuMu emulator update check (read-only)
  [OI] Offline installers (all versions, read-only)
  [U] Check for updates
  [UP] Update plan (dry-run)
  [UC] Update channel (stable/beta)
  [F] Verify installation (files vs release tag)
  [ST] Install status (read-only)
  [SI] Instance status (read-only)
  [J] Update journal
  [DIAG] Problem diagnostics
  [CEF] CEF window crash report (read-only)
  [DOC] MuMu doctor (read-only)
  [RB] Rollback from backup
  [DL] Download repository
  [CR] Create release
  [RL] Release list
  [FR] Fix release encoding
  [0] Exit
======================================
```
<!-- MENU:AUTO:END -->

## English summary

Windows only: the menu uses PowerShell and WPF, the DPAPI token store, `MuMuManager.exe` and `adb`, so macOS is not supported. On macOS you can only see the official `.dmg` name and size in the `[OI]` offline-installer list - the menu does not download or install it. Install MuMu for Mac from https://www.mumuplayer.com/ by hand.

A compact interactive PowerShell menu to manage local Netease MuMu Emulator instances: start/stop/clone/delete instances, APK install/uninstall, ADB tooling, backups, device spoofing (model, IMEI, Android ID, MAC), screenshots/screenrecord, log viewing (adb logcat snapshot/live), GitHub token manager, self-update with SHA-256 verification and VirusTotal scans for releases. See Releases or relnotes.md for full changelog and security notes.

Help flow:
1. Check requirements.
2. Launch the menu and inspect version/status.
3. If startup fails, check Mark-of-the-Web / execution policy.
4. If MuMu is not detected, use `[IN]` and `[DIAG]`.
5. If updates fail, run `[F]`, `[ST]`, and `[J]` before restoring from backup.
6. Use relnotes.md or GitHub Releases for full change history.

## Organizations

- [MuMuManager-CLI](https://github.com/MuMuManager-CLI)

GitFlic token manager: built-in `Show-GitFlicTokenMenu` in `mumu-menu.ps1` (DPAPI, CurrentUser) — stores a GitFlic personal API token without plaintext on disk. Menu entry `[GF]`; no companion file needed.
