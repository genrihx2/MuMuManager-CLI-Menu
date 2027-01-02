# Security Policy / Политика безопасности

> Языки: [Русский](#русский) · [English](#english)

---

## Русский

> Политика относится к текущему релизу (см. таблицу ниже); текст сверен 2026-12-25.

### Поддерживаемые версии

Обновления безопасности выпускаются только для актуального релиза.

| Версия | Поддержка |
| --- | --- |
| актуальный релиз ([Releases/latest](https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/latest)) | ✅ |
| предыдущие версии | ❌ |


### Состояние тулинга на main (2026-12-25)

- npm-дерево репозитория служит только тулингу: `disk` 1.21.1 тянет `@archildata/api-types`, `@archildata/core`, `@archildata/git`, `@bufbuild/protobuf` и `undici` — шесть пакетов всего. `fast-xml-parser` в дереве отсутствует, поэтому его override удалён; из `overrides` остался один пол — `undici` → 8.12.3. Гейт `tests/test-dependency-overrides.ps1` по-прежнему сверяет этот override с `package-lock.json` и прогоняет `npm audit` по резолвнутому дереву, так что возврат уязвимой версии покраснеет и без явного override.
- Тесты: Pester — **654** теста (CI на 2026-12-25); второй набор — npm-скрипт `tests/archil-storage.test.mjs` (**6** тестов) в отдельном job `node-test (archil-storage)`. Он поднимает локальный HTTP-стаб и работает без сети и без ключей, поэтому гоняется на каждый push и PR.

### v10.4.274 (2027-01-02)

- Чтение журнала приложения при загрузке списка приложений теперь открывает файл через `FileStream` с `FileShare.ReadWrite` и повторяет попытку при блокировке, вместо `ReadAllText`. Это локальное чтение того же файла журнала; новых сетевых путей, привилегий и записей нет.

### v10.4.273 (2027-01-02)

- Конвейер релизов: при падении run удаляется черновик релиза, созданный этим run (шаг `Delete draft release on failure`, условие `if: failure()`). Публикованные релизы не трогаются. Новых сетевых эндпоинтов и прав у установленной копии нет — изменение только в CI.

### v10.4.272 (2027-01-02)

- Окно настроек устройства: выпадающий список пресетов теперь показывает текущие значения кастомного бренда/модели/кода вместо пустого поля. Только отображение сохранённых настроек; новых прав и сетевых путей нет.

### v10.4.271 (2027-01-02)

- Конвейер релизов: выгрузка ассетов идёт на хост `uploads.github.com` по id релиза. Изменение только в CI; границы доверия установленной копии не меняются.

### v10.4.270 (2027-01-02)

- Конвейер релизов: релиз адресуется по id через REST (создание черновика, выгрузка/удаление ассетов, публикация); эндпоинт `releases/tags` возвращает 404 для черновиков. Изменение только в CI.

### v10.4.269 (2027-01-02)

- Конвейер релизов: вывод `gh api` доверяется только при коде выхода 0, чтобы JSON-ответ 404 не принимался за id существующего релиза. Изменение только в CI.

### v10.4.183 (2026-12-25)

- Окно настроек устройства при изменении производительности (пресет, ядра CPU, ОЗУ) запущенного инстанса показывает жёлтую подсказку о перезапуске и кнопку «Перезапустить устройство». Кнопка выполняет только `MuMuManager.exe control -v <индекс> restart` в фоне (скрытый процесс, без shell-строки), пишет результат в журнал приложения и теперь надёжно читает код возврата MuMuManager. Новых прав, привилегий и сетевых путей нет. Это же исправление кода возврата относится к фоновым командам перезапуска и удаления инстанса в главном окне.
- «Диагностика проблем» быстрее: проверка Hyper-V и вызовы `MuMuManager.exe` (version, info, `setting -a` по каждому инстансу) идут в параллельных runspace, состояние брандмауэра читается из реестра (`EnableFirewall` трёх профилей), DNS — из `netsh interface ipv4 show dnsservers`, `Win32_Processor` запрашивается один раз. Всё это локальные чтения; список сетевых эндпоинтов не менялся.
- «Экспорт журнала» сохраняет отчёт диагностики и журнал приложения (`mumu-ui.log`); токены и ключи в журнал не пишутся.

### v10.4.119 (2026-12-17)

- Новый источник обновлений — GitLab (self-hosted или gitlab.com): `bootstrap-update.ps1 -Source gitlab` качает набор файлов через GitLab API, токен хранится в DPAPI-хранилище (окно `mumu-token-manager.ps1`), поддержка прокси из GitLab-путей удалена. Цепочка отказов для GitLab: gitlab -> cdn -> github.
- Перед изменением настроек инстанса `customer_config.json` резервируется в `.bak` и может быть восстановлен из окна настроек; автооткат после обновления не запускается, если резервная копия уже совпадает с текущей версией.
- Окно `mumu-ui.ps1` получило поддержку dry-run для всех путей записи.

### v10.4.104 (2026-12-13)

- После установки обновления выполняется проверка целостности файлов; при расхождении обновление откатывается из резервной копии.

### v10.4.94 (2026-12-12)

- Цепочка обновлений при отказе источника переходит к следующему (gitflic -> cdn -> github; unpkg -> cdn -> github -> layero).
- Источник unpkg: `bootstrap-update.ps1 -Source unpkg` скачивает файлы npm-пакета с https://unpkg.com (https-only, редирект @latest на точную версию) и пропускает их через тот же гейт: полный набор файлов, `.version` против `$scriptVer`, сверка по `update-bundle.sha256` при наличии манифеста, сверка свежести с последним релизом GitHub; при сбое — откат на GitHub.

### v10.4.87 (2026-12-12)

- Новый источник обновлений — gitflic.ru: `bootstrap-update.ps1 -Source gitflic` клонирует репозиторий (ветка master) и пропускает клон через гейт перед установкой: полный набор файлов, `.version` против `$scriptVer`, сверка по `update-bundle.sha256` при наличии манифеста. Неполный репозиторий откатывается на GitHub. Анонимный клон — основной путь; сохранённый deploy-токен — только спасательная попытка.

### v10.4.22 (2026-11-19)

- `[L]` читает `<vms>/<инстанс>/configs/customer_config.json` активной установки, чтобы взять сохранённый размер окна. Это локальное чтение файла того же пользователя, без записи и без сети; если файл недоступен, скрипт ведёт себя как раньше — берёт живой прямоугольник окна. Границы доверия и привилегии не меняются.

### v10.4.21 (2026-11-19)

- Состав поставки: `mmor-run.ps1` не попадал в ZIP 10.4.20, потому что архив собирается по явному списку `release-files.txt`. Файл внесён в этот список и в автообновляемый набор `[U]`, в whitelist `Repair-Installation` и в `Build-RollbackPlan`. Новых сетевых путей, привилегий и границ доверия это не добавляет: меняется только перечень поставляемых файлов, подпись SHA-256 и вердикты VirusTotal по-прежнему покрывают архив целиком.

### v10.4.20 (2026-11-19)

- Новый `mmor-run.ps1` умеет отправлять синтетический ввод (клики мыши) в окна MuMu. Это происходит только по явному `-Apply`; `-Probe` и `-Record` ничего не нажимают, а на неверной точке скрипт завершается ошибкой. Скрипт не ходит в сеть и не трогает чужие окна: цель — окно инстанса указанного индекса и окно, появившееся после клика по рекордеру.
- Границы доверия не изменились: новые сетевые пути не появлялись, а сам файл теперь входит и в ZIP релиза (подпись SHA-256 и вердикты VirusTotal — как у остальных файлов), и в автообновляемый набор `[U]` — см. v10.4.21: в архиве 10.4.20 его не было.

### v10.4.19 (2026-11-19)

- `[G]` live-логи: поток открывается без `-d`/`-t` и перезапускается до трёх раз, если мост закрылся без вывода. Поверхность не менялась — те же локальные вызовы `MuMuManager.exe adb|sh --vmindex ... --cmd`, новых сетевых путей нет.
- `Get-InstanceIndex` проверяет ввод: нецифровой ответ повторяет запрос с диапазоном, а не уходит в ветку «инстанс не найден». Отказоустойчивость, не изменение привилегий.
- `[L]` работает с окнами того же пользователя через `EnumWindows`/`SetWindowPos` и ничего не запускает в обход менеджера; `[D]` по-прежнему закрывает только собственные инстансы MuMu одним вызовом `control -v all shutdown`.

### v10.4.18 (2026-11-12)

- Журнал `[U]` больше не теряет причину сбоя: список неудач (файл + сообщение движка) теперь попадает в `update-journal.log` и печатается на экран. Это диагностика, а не изменение поверхности: набор сетевых эндпоинтов и способ аутентификации не менялись, новых хостов нет.
- Тулинг репозитория: Dependabot отслеживает и npm-дерево (weekly, одна группа `npm`); `SECURITY.md` больше не фиксирует число движков VirusTotal — оно меняется от скана к скану, вместо цифры стоит ссылка на блок вердиктов в теле последнего релиза.

### v10.4.17 (2026-11-11)

- Зависимости репозитория: закрыты Dependabot-алерты #1-#4 — транзитивные `undici` 8.10.2 (одна high, две medium) и `fast-xml-parser` 5.11.2 (low) поднимаются override-ами в `package.json` (`undici` → 8.12.3, `fast-xml-parser` → 5.12.0). Это дерево npm только для тулинга репозитория: релизный ZIP везёт `.ps1`/`.md`, ни `node_modules`, ни манифестов в нём нет, так что установленные копии правка не затрагивает. `npm audit` — 0 уязвимостей.
- CI: новый гейт `tests/test-dependency-overrides.ps1`. Структурный слой сверяет каждый `overrides`-пол с `package-lock.json` (включая вложенные копии: вложенная = override не применился), advisory-слой спрашивает `npm audit` о резолвнутом дереве. Хардкод-таблицы пакетов нет: **новый advisory валит CI сам**, без правки теста. Нечитаемый отчёт трактуется как fail-closed, а не как «чисто»; `-SelfTest` — 8 офлайновых сценариев. Гейт входит в тот же job `changelog-sync`, что и релизный `REQUIRED_LEGS`-гейт.

### v10.3.4 (2026-10-22)

- Конвейер релизов: публикация через `GITHUB_TOKEN` (fallback, когда `RELEASE_PAT` отсутствует или просрочен) теперь явно запускает VirusTotal-скан — GitHub не рассылает событие `release: published` для релизов, созданных `GITHUB_TOKEN`, из-за чего v10.3.3 вышел без секции вердиктов в теле релиза. Шаг диспатча не-fatal и выполняется только на fallback-пути; путь с `RELEASE_PAT` не изменился. Политика выполнения: документация подтверждена по about_execution_policies (PowerShell 7.6) — `Restricted` остаётся default для клиентов Windows при всех областях `Undefined`, рекомендация `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` (без админки) сохранена.
- Docs: заголовок «Актуально для» подтянут с v1.22.64 до v10.3.4; счётчик CI-гейтов обновлён (Pester 173 → 281).

### v1.22.64 (2026-10-11)

- Фикс: в `Show-Logs` две строки опций меню «Логи» ([2] snapshot / [3] live) были склеены на одну строку исходника; PowerShell видела один вызов `Write-Host` с двумя литералами, а `-ForegroundColor` биндился дважды → рантайм-ошибка `ParameterAlreadyBound` на PS 5.1, live-режим не показывался. Разделено на два `Write-Host`; данные не раскрываются, правка только возвращает видимость пункта меню.
- PSA: локальный прогон на исправленном дереве — 0 findings; Pester 261/0/0.

### v1.22.63 (2026-10-11)

- Добавлено: хелпер `Stop-Logcat` — live-стрим `adb logcat` теперь закрывается при выходе (`logcat -c`), поэтому выход из live-текста останавливает logcat, а не обрывает поток; prompt в `[G]` изменён с `Ctrl+C to stop` на `Ctrl+C/Exit to stop`. По контрукции read-only: функция выполняет только документированный no-op `logcat -c` и пишет диагностику через `Write-Debug`.
- Фикс: все вызовы adb через MuMuManager переведены на официальный контракт `--vmindex`/`--cmd`; прежняя форма принималась молча, но stdout не возвращался.
- PSA: исключение `PSAvoidUsingPositionalParameters` в настройках под стиль репо (0 findings локально); релиз подписан/собран CI из тега. Правка вошла в тег `v1.22.63`.

### Как сообщить об уязвимости

**Пожалуйста, не создавайте публичный Issue для уязвимостей.**

Используйте приватный канал:

1. **GitHub Private Vulnerability Reporting**: вкладка репозитория **Security → Report a vulnerability** — предпочтительный канал; либо
2. Обходной путь: создайте Issue с пометкой «contact requested», чтобы автор назначил приватный канал.

В отчёте укажите:

- Описание проблемы и потенциальное влияние
- Шаги воспроизведения (PoC-скрипт приветствуется)
- Затронутый файл: `mumu-menu.ps1` или `bootstrap-update.ps1`
- Версию скрипта: пункт меню `[V] Version info` либо `bootstrap-update.ps1 -Diagnose`
- ОС, версию PowerShell и MuMu Emulator
- Файлы конфигурации/логов, если относятся (**без секретов** — токены и ключи предварительно вымарать)

**Что происходит дальше:**

- Фикс разрабатывается в приватной ветке и выходит через штатный tag-driven конвейер с CI-верификацией (ZIP + SHA256 + VT-вердикты)
- Публичное раскрытие — только после выхода исправленного релиза
- Вы указаны в благодарностях и примечаниях к релизу (по вашему согласию)

**Safe harbor:** добросовестное исследование в рамках этой политики (без DoS, спама, спуфинга пользователей и доступа к чужим данным) не повлечёт юридических или административных действий со стороны автора. Bounty-программы нет.

**Не относится к уязвимостям:** задокументированные возможности проекта — см. раздел «Что НЕ считается уязвимостью» ниже.

### Сроки ответа

| Приоритет | Срок |
|-----------|------|
| Первичный ответ | **до 72 часов** |
| Оценка и план исправления | до 7 дней |
| Критичные уязвимости | патч вне очереди, emergency-релиз |
| Подтверждение получения | **до 24 часов** |

**Постоянный автоматизированный контроль:** еженедельный PSScriptAnalyzer с загрузкой SARIF в Security-таб (пн 06:00 UTC), CI VirusTotal-скан каждого релиза, еженедельный Release guard по комплектности релизов **и побайтовой сверке ZIP последнего релиза с содержимым тега**, групповые Dependabot-обновления экшенов, actionlint + shellcheck на все workflows, гейт зависимостей репозитория: `tests/test-dependency-overrides.ps1` — структурная сверка override-ов с `package-lock.json` плюс `npm audit` по резолвнутому дереву, с падением на любой новый advisory без правки самого теста и fail-closed при недоступном отчёте, плюс npm-набор `tests/archil-storage.test.mjs` (6 тестов) отдельным job `node-test (archil-storage)`.

### Архитектура безопасности

```
┌────────────────────────────────────────────────────────────────┐
│                        mumu-menu.ps1                          │
│                                                                │
│  ┌──────────┐  ┌────────────┐  ┌───────────────────────────┐  │
│  │  Token   │  │ Certificate│  │     ADB Management        │  │
│  │  DPAPI   │  │ Self-signed│  │ [AF] push/pull/list       │  │
│  │  Encrypt │  │ CodeSign   │  │ [AS] screencap/record     │  │
│  └──────────┘  └────────────┘  │ [AH] interactive shell    │  │
│                                 └───────────────────────────┘  │
│  ┌──────────┐  ┌──────────────────────────────────────────┐    │
│  │ VT API   │  │           MuMuManager.exe                │    │
│  │ Key      │  │      (Official Netease CLI tool)         │    │
│  │ DPAPI    │  │  clone · launch · quit · modify · adb   │    │
│  └──────────┘  └──────────────────────────────────────────┘    │
│                                                                │
│  ┌────────────────────────────────────────────────────────┐    │
│  │              GitHub API + VirusTotal API                │    │
│  │  api.github.com (contents API)                        │    │
│  │  www.virustotal.com (file upload, scan results)        │    │
│  └────────────────────────────────────────────────────────┘    │
└────────────────────────────────────────────────────────────────┘
```

### Модель угроз

| Угроза | Митигация | Уровень |
|--------|-----------|---------|
| Токен GitHub в открытом виде | DPAPI-шифрование (CurrentUser), `.gitignore` для `.github-token` | 🔴 Критический |
| Токен VT API в открытом виде | DPAPI-шифрование (CurrentUser) в `.vt-apikey.dpapi`, `.gitignore` для `.vt-apikey*` | 🔴 Критический |
| Подмена скрипта | Authenticode-подпись через `[CRT]`, проверка SHA256 при обновлении | 🔴 Критический |
| MITM при обновлении | HTTPS через `api.github.com` (contents API; при отказе — зеркало `cdn.jsdelivr.net` того же pinned-коммита), проверка SHA-256 каждого файла | 🟠 Высокий |
| Инъекция команд | Параметризованные вызовы `MuMuManager.exe`, escaping аргументов | 🔴 Критический |
| ADB-инъекция | Параметризованные вызовы `adb push/pull/shell`, escaping аргументов | 🟠 Высокий |
| Вредоносный ZIP | Валидация структуры ZIP, проверка наличия всех файлов | 🟠 Высокий |
| Подмена через stale-CDN (тег отдаёт старый коммит) | Пин тега на commit SHA (bootstrap, [F]) + SHA-256 каждого файла против контента тега; несовпадение = update-fail | 🟠 Высокий |
| Компрометация зеркала CDN (cdn.jsdelivr.net) | Зеркало — только транспорт: тот же immutable pinned-коммит, токен никогда не прикладывается, каждый байт проходит SHA-256-гейт — вредоносное зеркало может только сорвать обновление, но не подменить код | 🟠 Высокий |
| Параллельные обновлятели (гонка файлов) | Single-flight lock с атомарным созданием, stale-брейк после 10 мин (issue #24) | 🟡 Средний |
| Пустой/битый релиз в репозитории | Release guard: еженедельный CI-аудит (ZIP + SHA256 + VT + сверка `.version`) | 🟠 Высокий |
| Replay-атака на токен | Токен одноразовый для API, не передаётся в URL-параметрах | 🟡 Средний |
| LSASS injection | Нет — DPAPI через .NET `ProtectedData`, без DLL/EXE в LSASS | ✅ Нет риска |

### Сетевые эндпоинты

Скрипт обращается к следующим доменам (сверено с полным списком URL-литералов кода, v10.4.183, 2026-12-25):

| Домен | Протокол | Использование | Аутентификация |
|-------|----------|---------------|----------------|
| `api.github.com` | HTTPS (TLS 1.2+) | Проверка версий, загрузка обновлений (contents API), валидация токена (`/user`), проверка связности (`/zen`), лимиты запросов (`/rate_limit`) | Bearer token (опционально; на `/zen` и `/rate_limit` — анонимно) |
| `cdn.jsdelivr.net` | HTTPS (TLS 1.2+) | Транспортное зеркало обновлений: одна повторная попытка того же pinned-коммита, когда `api.github.com` недоступен; тело всё равно проходит SHA-256-гейт (issue #20) | нет — токен в зеркало не передаётся никогда |
| GitLab (URL из настроек, по умолчанию `gitlab.com`) | HTTPS (TLS 1.2+) | Источник обновлений (выбор пользователя): `bootstrap-update.ps1 -Source gitlab` скачивает набор файлов через GitLab API; токен — только в заголовке запроса, не в URL | GitLab token (опционально) |
| `gitflic.ru` | HTTPS (TLS 1.2+) / SSH | Источник обновлений (выбор пользователя): `git clone` репозитория kinfe331/mumumanager-cli-menu (ветка master); анонимный клон — основной путь, сохранённый deploy-токен ([GF]-стор тип `deploy-token` / `GITFLIC_DEPLOY_TOKEN`) — только спасательная попытка (персональный API-токен GitFlic для git не принимает). Клон проходит гейт перед установкой: полнота набора файлов, `.version` против `$scriptVer`, сверка по `update-bundle.sha256` при наличии манифеста; неполный репозиторий откатывается на GitHub. Синк main→master в CI — по project deploy-токену `GITFLIC_DEPLOY_TOKEN` (+ `GITFLIC_TOKEN_USER`) с правом `REPOSITORY_WRITE` (рабочий путь, проверен вживую 2026-12-12); SSH-секрет `GITFLIC_SSH_KEY` больше не используется и удалён из секретов репозитория, см. RELEASE-RUNBOOK.md «GitFlic mirror sync» | токен/ключ — только спасательная попытка клона и CI-синк; никогда не в URL, попадающем в логи/историю |
| `www.virustotal.com` | HTTPS (TLS 1.2+) | `[VF]` загрузка файлов, проверка результатов сканирования | `x-apikey` (VT API key) |
| `github.com` | HTTPS | `[DL]` git clone репозитория, ссылки на страницы релизов, цель [TN] HTTP-теста | нет |
| `www.mumuplayer.com` | HTTPS | `[MU]` Offline installers — чтение официальной страницы release notes (только текст, без загрузки файлов); также URL, который открывает `[MU]` | нет |
| `api.mumuplayer.com` | HTTPS | `[MU]` резолвер установщиков: `HEAD` на `/api/dl/win` и `/api/dl/mac`, отдаёт конечный URL в `Location` | нет |
| `a11.gdl.easebar.com` | HTTPS | `[MU]` APK-архив (телеграфия-бесплатный алиас NetEase CDN): `HEAD`-проверка доступности и отпечатка файла, без скачивания | нет |
| `down.mumuplayer.com` | HTTPS | `[MU]` база ссылок на архивные сборки эмулятора (вывод в экран, без загрузки) | нет |
| `timestamp.digicert.com` | HTTP (только метка времени) | `[CRT]` timestamp-сервер при подписании | нет |

**Диагностические пробы [TN]** (явное действие пользователя, только проверка связности, без передачи данных): ICMP-ping до `8.8.8.8`, `1.1.1.1`, `223.5.5.5`, `google.com`, `github.com`; DNS-резолв `google.com`, `github.com`, `baidu.com`; HTTP GET до `http://connectivitycheck.gstatic.com/generate_204` (captive-portal-зонд), `http://www.baidu.com`, `https://github.com`; host-side проверка свежести CDN-зеркала — чтение `.version` с `cdn.jsdelivr.net` и тега релиза с `api.github.com/releases/latest`.

**Механизмы запросов:** обновления и GitHub API — только `curl.exe` (аргументные массивы, без shell-строк); VT-интеграция — `Invoke-RestMethod` (только к `www.virustotal.com`); проверка версии в `[V]` — одиночный `Invoke-WebRequest` к `api.github.com/releases/latest`; проверка сетевой доступности перед обновлением — анонимный `curl` GET `api.github.com/zen`; просмотр лимитов — `api.github.com/rate_limit`.

**Диагностическая троица (v1.22.46+, `Watch-MumuConnections.ps1`, `Test-MumuTunnelAB.ps1`, `Diag-MumuNx.ps1`):** сетевых запросов к удалённым сервисам **нет** — только чтение локальных TCP/UDP-таблиц, маршрутов, адаптеров и firewall-правил; `Diag-MumuNx.ps1` дополнительно выполняет локальные DNS PTR-резолвы адресов, уже присутствующих в наблюдаемых соединениях (`Resolve-DnsName`), без обращений к каким-либо серверам проекта.

**Не используются:** `raw.githubusercontent.com` (обновления идут только через contents API `api.github.com` и его зеркало `cdn.jsdelivr.net` — сырой домен не содержит механизма версионирования; исключение — опциональный замер скорости `[TS]`, который читает один ~10-байтный файл `.version` с `main` для сравнения задержек, только по явному действию пользователя), `raw.githack.com` (проверено 2026-09-18: отдаёт `.ps1` только 301-редиректом на `raw.githubusercontent.com`, т.е. фактический источник — тот самый raw-домен), WebSocket, SMTP, FTP, DNS-over-HTTPS; `Invoke-WebRequest`/`Invoke-RestMethod` не участвуют в скачивании обновлений (только `curl.exe`).

### Токены безопасности

#### GitHub Token

**Хранение:**
- Windows DPAPI (scope: CurrentUser) в `.github-token.dpapi`
- Плейнтекстовый `.github-token` автоматически мигрируется при первом запуске
- `.gitignore` исключает оба файла из репозитория
- Миграция включает **затирание нулями** плейнтекста перед удалением (secure wipe)

> Практическое замечание: `.github-token.dpapi` — это не простой файл, а DPAPI-блоб, привязанный к текущему пользователю Windows и машине. Его нельзя спланировать/перемещать как обычный текстовый файл, и ручная попытка расшифровки в неподходящей PowerShell-среде может просто не найти тип `System.Security.Cryptography.ProtectedData`. Если после переноса папки или если блоб стал нечитаемым, восстановление делается не через редактирование файла, а через меню `[K] Update GitHub token` — скрипт пересоздаёт `.github-token.dpapi` нормальным путём (валидация `/user`, затем сохранение через `ConvertFrom-SecureString`).

**Использование:**
- Только для GitHub API (проверка версий, метаданные релиза); файлы и ZIP скачиваются анонимно, без токена
- Никогда не логируется и не передаётся третьим лицам
- Можно удалить через `[K] Update GitHub token → [2] Remove`

**Валидация:**
- Тест токена перед сохранением (запрос к `/user`)
- Маскированный вывод: `ghp_***3L0a9i`
- Проверка scope и типа при отображении
- Автоматическое обнаружение и миграция legacy-токенов

#### VirusTotal API Key

**Хранение:**
- Windows DPAPI (scope: CurrentUser) в `.vt-apikey.dpapi`
- `.gitignore` исключает `.vt-apikey*` из репозитория
- Маскированный вывод: `abcd****`

**Использование:**
- `[VF]` загрузка файлов на VirusTotal
- `[VT]` сканирование файлов через VT API
- Проверка результатов ранее загруженных файлов
- Никогда не логируется и не передаётся третьим лицам
- Можно удалить через `[VK] Set VirusTotal API key → [3] Delete`

**Ограничения:**
- VT Free API: 4 запроса/мин, лимит 32 MB на файл
- Ключ хранится локально, не синхронизируется между машинами

### Код-подпись

**Создание:** `[CRT] Create certificate`
- Self-signed сертификат (RSA 2048, SHA256)
- Code Signing EKU (1.3.6.1.5.5.7.3.3) для Authenticode
- Добавление в Trusted Root — **явное действие пользователя**
- Lifetime: 1 год (проверка через `[V] Version info`)

**Подписание:** автоматическое при обновлении через `[U]`
- `Set-AuthenticodeSignature` на `mumu-menu.ps1`
- PowerShell ExecutionPolicy: `RemoteSigned` или `Bypass`
- Подпись через копию в temp (нельзя подписать запущенный файл)

### Безопасность обновлений

```
1. Проверка версии — только против тегированных GitHub Releases (никогда main)
2. Подтверждение пользователя (y/N) + single-flight lock: параллельные обновлятели
   исключены (issue #24), lock старше 10 минут считается зависшим и ломается
3. Скачивание через contents API api.github.com (curl.exe, retry 3, connect-timeout 30с); при отказе API — одна повторная попытка того же pinned-коммита через зеркало cdn.jsdelivr.net (без токена, без следования редиректам)
4. SHA-256 каждого скачанного файла сверяется с контентом тега ДО записи .version (issue #20) — независимо от того, с какого транспорта пришли байты
5. Бэкап заменяемых файлов в backup\<timestamp> (хранятся последние 5)
6. Повторная подпись Authenticode (если настроена через [CRT])
```

**Гарантии:**
- Загрузка только текстовых файлов (`.ps1`, `.md`, `.cjs`, `.version`) — никаких исполняемых
- Зеркало cdn.jsdelivr.net — только транспорт: тот же immutable pinned-коммит, без токена, без следования редиректам (301 невозможен), каждый байт проходит SHA-256-гейт
- Никаких скрытых загрузок; каждое действие подтверждается пользователем или журналируется
- Несовпадение хеша = update-fail: `.version` не двигается, установка остаётся консистентной (issue #20)
- `.version` — семантический маркер с защитой от клина: heal выполняется только при совпадении контента с тегом через fetch, запиненный на commit SHA, и при совпадении scriptVer (issue #22)
- Все события пишутся в `update-journal.log` (update-ok / update-fail / self-apply / updater-refresh)
- Dry-run везде: `[UP]` в меню и `-WhatIf` в bootstrap показывают план обновления без единой мутации
- Bootstrap-обновлятор дополнительно пинит тег на commit SHA и умеет верифицировать релизный ZIP целиком (`-VerifyZip`)

### Безопасность конвейера релизов

- **Tag-driven Release workflow**: релиз собирается только из тега; ZIP + `.sha256`-сайдкар публикуются автоматически
- **VirusTotal**: каждый релиз сканируется в CI (3 файла), вердикты публикуются в теле релиза
- **Release guard**: еженедельный CI-аудит — каждый релиз новее baseline v10.0.0 обязан иметь ZIP + SHA256 + VT-вердикты, latest release сверяется с `.version`; расхождения открывают идемпотентный issue
- **Зависимости экшенов**: еженедельные групповые Dependabot-обновления
- **CI-гейты**: PSScriptAnalyzer, Pester (654 теста), npm-набор archil-storage (6 тестов), bootstrap-регрессия, changelog-sync, dependency gate (полы override-ов в lockfile + `npm audit` по дереву, без хардкода списка пакетов)

### Управление ADB

Функции управления ADB (`[AF]`, `[AS]`, `[AH]`) работают через локальный ADB-клиент с подключённым эмулятором:

| Функция | Команды ADB | Описание |
|---------|-------------|----------|
| File Transfer `[AF]` | `adb push`, `adb pull`, `adb shell ls` | Копирование файлов между PC и эмулятором |
| Screen Capture `[AS]` | `adb shell screencap`, `adb shell screenrecord` | Скриншоты и запись экрана (до 180с) |
| Interactive Shell `[AH]` | `adb shell` | Прямой доступ к shell эмулятора |

**Безопасность ADB:**
- Все операции требуют согласия пользователя (`Confirm-AdbConsent`)
- ADB-команды передаются параметризованно — аргументы экранируются
- Команды выполняются **только внутри ВМ эмулятора**, хост-машина недоступна
- Session-consent перед первым произвольным ADB-шеллом

### Политика выполнения (Execution Policy)

Рекомендуемые политики PowerShell:

| Политика | Описание | Рекомендация |
|----------|----------|--------------|
| `RemoteSigned` | Скрипты с подписью запускаются без запроса | ✅ Рекомендуется |
| `AllSigned` | Все скрипты должны быть подписаны | ⚠️ Требует подписи через `[CRT]` |
| `Bypass` | Без ограничений | 🔴 Только для тестирования |

**Установка:**
```powershell
# Текущий пользователь
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned

# Все пользователи (требует администратора)
Set-ExecutionPolicy -Scope LocalMachine -ExecutionPolicy RemoteSigned
```

### Безопасная установка

1. **Скачайте** скрипт только из [Releases](https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/latest)
2. **Проверьте** цифровую подпись: `[V] Version info` → статус подписи
3. **Настройте** ExecutionPolicy: `RemoteSigned` (см. выше)
4. **Создайте** сертификат: `[CRT] Create certificate` → подпишите скрипт
5. **Настройте** GitHub токен: `[K] Update GitHub token` (DPAPI-шифрование)
6. **Настройте** VT API ключ (опционально): `[VK] Set VirusTotal API key` для `[VF]`/`[VT]`
7. **Проверьте** зависимости: `[TD] Dependencies test`

### Тестирование безопасности

Для проверки безопасности скрипта:

1. **PSScriptAnalyzer:**
   ```powershell
   Install-Module -Name PSScriptAnalyzer -Force -Scope CurrentUser
   # с настройками репозитория (как в CI) - без -Settings будут сотни
   # ложных PSAvoidUsingWriteHost: проект сознательно использует Write-Host
   Invoke-ScriptAnalyzer -Path mumu-menu.ps1 -Settings PSScriptAnalyzerSettings.psd1 -Severity Warning,Error
   Invoke-ScriptAnalyzer -Path bootstrap-update.ps1 -Settings PSScriptAnalyzerSettings.psd1 -Severity Warning,Error
   ```
   Ожидаемый результат для релизных файлов: **0 замечаний** (эталон — CI-джоба `psscriptanalyzer` на последнем коммите `main`).

2. **VirusTotal:** проверьте файлы на [virustotal.com](https://www.virustotal.com) — актуальные вердикты CI-скана (0 malicious / 0 suspicious) лежат в теле последнего релиза, в блоке «VirusTotal verdicts», вместе с SHA-256 и ссылкой на отчёт. Общее число движков VT меняется от скана к скану, поэтому «N/75» здесь больше не фиксируется — смотреть надо на релизный блок

3. **Подпись:** `[V] Version info` → статус подписи должен быть `Valid`
   Условие: сертификат `[CRT]` создан. С v1.22.21 подпись выживает обновления автоматически: и bootstrap, и `[U]` после успешного применения ищут сертификат `MuMuManager-CLI-Menu-Token` (не истёкший) и переподписывают `mumu-menu.ps1` (SHA-256, timestamp digicert, гейт по `Valid`). Best-effort: без сертификата скрипт остаётся неподписанным — это не деградация безопасности, целостность обновлений гарантирована SHA-256-пином и VT-вердиктами

4. **Сетевой трафик:** мониторьте с помощью Wireshark — трафик обновлений идёт к `api.github.com` (и, только при отказе API, к зеркалу `cdn.jsdelivr.net` того же коммита); остальные эндпоинты задокументированы в таблице выше (VT-интеграция, [DL] clone, [CRT] timestamp, [TN]-пробы)

### Обращение по ложному срабатыванию (False Positive)

Если антивирус или Microsoft Defender классифицирует `mumu-menu.ps1` или `bootstrap-update.ps1` как PUA/вредоносный — это ложное срабатывание. Скрипт не содержит вредоносного кода, а все задокументированные возможности (спуфинг, ADB, токены) are legitimate tools для управления собственными эмуляторами.

**Как подать appeal:**

1. **Microsoft Defender:** Windows Security → Protection history → кликните на детект → «See details» → «Submit a false positive»
2. **VirusTotal:** открите страницу скана файла → нажмите «False positive» (требуется аккаунт)
3. **Автоматически:** сканер [VT] в меню загружает файл на VirusTotal — если VT ещё не сканировал, результат появится через несколько минут

**Шаблон текста для appeal (English):**

```
Open-source PowerShell CLI menu for managing MuMu Emulator (Android emulator by NetEase). The script is signed with a self-signed certificate (CN=MuMu Manager CLI Menu).

Repository: https://github.com/genrihx2/MuMuManager-CLI-Menu
License: MIT

Key features:
- Start/stop Android emulator instances via MuMuManager.exe
- Device spoofing for privacy/testing (IMEI, Android ID, manufacturer)
- SIM operator change for carrier testing
- Root permission toggle per instance
- Virtual environment (Android user) management
- Auto-update with SHA-256 pin verification and VirusTotal scan
- Authenticode digital signature with timestamping

The script uses Invoke-WebRequest/curl only to access GitHub API for auto-updates and VirusTotal for self-scanning. No data exfiltration. All network endpoints are documented in SECURITY.md.
```

**Важно:**
- Подпись скрипта (Authenticode) выживает обновления с v1.22.21 — и bootstrap, и [U] переподписывают после применения
- Целостность обновлений гарантирована SHA-256-пином и VT-вердиктами релизов
- Все сетевые эндпоинты задокументированы в таблице выше — никаких скрытых соединений

**Известные ложные срабатывания (проверено):**

- **Microsoft Defender** — FP appeal подтверждён (Submission ID `e7863737-b31e-4a0b-a4ae-6b8316ea00c8`): «Our scanners show no positive detection — submission closed with no further action pending». Definitions v1.459.282.0: файл чистый
- **Malwarebytes Browser Guard v3.3.6** — блокировал страницу репозитория `github.com/genrihx2/MuMuManager-CLI-Menu` как «Heuristics: suspicious pattern | ID: 32228130» (зафиксировано 2026-10-01). Это текстовая эвристика по содержимому страницы, а не детект файлов: VT-вердикты релиза — 0 malicious / 0 suspicious. **Статус: решено** — Malwarebytes Support подтвердил ложное срабатывание (ответ от 2026-10-01) и исправил детект в обновлении базы; раскатка ~1–2 ч, при сохранении блокировки — значок **M** → три точки → «Поддержка и диагностика» → «Проверить обновления базы данных». Аварийный обход (если обновление не помогло): в диалоге блокировки поставить галочку «Не блокировать этот веб-сайт в дальнейшем» и нажать «Перейти на этот веб-сайт» — сайт попадёт в локальный allowlist Browser Guard
- **VirusTotal: crowdsourced YARA/Sigma-подписи (v1.22.55, зафиксировано 2026-10-04)** — на отчёте `mumu-menu.ps1` (хэш `cdabc5965c70…134f`) срабатывают generic YARA/Sigma-подписи: InQuest `Windows_API_Function`, ditekSHen `INDICATOR_SUSPICIOUS_PWSH_B64Encoded_Concatenated_FileEXEC`, Sigma `Suspicious Process Discovery With Get-Process`, `Malicious Nishang PowerShell Commandlets`, `Malicious PowerShell Commandlets - ScriptBlock` (плюс одна Sigma-правила VT не смог загрузить — «Sigma rule cannot be loaded», артефакт витрины VT, не детект). Это **не вердикты антивирусов**: все движки — 0 malicious / 0 suspicious (Status: CLEAN, [scan run](https://github.com/genrihx2/MuMuManager-CLI-Menu/actions/runs/37091306623)). Разбор — в разделах «YARA/Sigma False Positives» ниже и в блоке «SIGMA RULE EXCLUSIONS» шапки mumu-menu.ps1. **Статус: задокументировано**

### Что НЕ считается уязвимостью

Это задокументированные возможности проекта (полный разбор ложных срабатываний — в разделах «YARA/Sigma False Positives» ниже и в блоке «SIGMA RULE EXCLUSIONS» шапки mumu-menu.ps1):

**Функции приватности (явное действие пользователя):**
- Спуфинг модели устройства и генерация IMEI / Android ID / MAC — для **собственных** инстансов
- `[DM]` Spoof device model — изменение brand/model/code
- `[DI]` Random device IDs — генерация случайных идентификаторов
- `[SIM]` Change SIM operator — смена MCC/MNC для TikTok и др.
- `[FPS]` Set frame rate — изменение FPS инстанса через `customer_config.json` (только local config, без network)

**Хранение токенов:**
- Windows DPAPI (CurrentUser) — расшифровка возможна только от имени того же пользователя Windows
- GitHub token: `.github-token.dpapi` — проверка версий и метаданные релиза (файлы скачиваются анонимно)
- VT API key: `.vt-apikey.dpapi` — загрузка файлов и сканирование через `[VF]`/`[VT]`
- Legacy `.github-token` автоматически мигрируется с secure wipe

> То же, что и в README/relnotes: если токен перестал читаться после переноса между машинами/пользователями, не пытайтесь расшифровать `.github-token.dpapi` вручную. Восстановление — через `[K]`; ручная DPAPI-команда может просто не работать из-за отсутствия типа `ProtectedData` в той оболочке, которую вы использовали.

**VirusTotal интеграция:**
- `[VF]` Upload file: загрузка файла на VirusTotal для анализа (лимит 32 MB, free API)
- `[VT]` Scan: проверка файлов проекта через VT API, загрузка если ещё не сканировались
- `[VK]` Управление API ключом: DPAPI-шифрование, маскированный вывод, явное действие пользователя

**Обновления:**
- Read-only проверка при старте (HTTPS к `api.github.com`) — загрузка только через `[U]`
- Самообновление из тегов GitHub Releases с проверкой содержимого

**ADB:**
- ADB shell / push / pull — управление эмулятором, только по явному запросу пользователя

**YARA False Positives:**
- **Y1** (`Windows_API_Function`): сигнатура детектирует использование Windows API (CreateFile, ReadFile и т.д.) — PowerShell скрипты **легитимно** используют .NET-обёртки над WinAPI. Правило само указывает: «not an indication of malicious behavior on executables». Скрипт НЕ содержит embedded executables
- **Y2** (`INDICATOR_SUSPICIOUS_PWSH_B64Encoded_Concatenated_FileEXEC`): матчит паттерны base64 + execution. В нашем случае это DPAPI-операции (`.NET [System.Security.Cryptography.ProtectedData]`) и VT-загрузка через `curl.exe --data-binary @file` — **legitimate operations**, не obfuscated payload

**Sigma False Positives:**
- **#1** (`DMP/HDMP File Creation`): скрипт **НЕ создаёт** .dmp/.hdmp файлы. DPAPI хранит зашифрованный текст — это не memory dump
- **#2** (`Unsigned Image Loaded Into LSASS`): DPAPI через .NET ProtectedData CurrentUser, **без** загрузки DLL/EXE в LSASS и **без** инъекции; скрипт подписан через `[CRT]`
- **#3** (`Web Request Commands`): GitHub API — через `curl.exe` (аргументные массивы); при отказе API — одна транспортная попытка через зеркало `cdn.jsdelivr.net` того же pinned-коммита (без токена); `Invoke-WebRequest`/`Invoke-RestMethod` — только к `api.github.com` (проверка версии в `[V]`) и `www.virustotal.com` (VT-интеграция) — **без** exfiltration
- **#4** (`New Root/CA Certificate`): `[CRT]` добавляет self-signed CodeSigning сертификат в Trusted Root — **явное действие пользователя**, **не** тихая установка
- **#5** (`ADB Shell Commands`): `adb shell` / `adb push` / `adb pull` для управления эмулятором — **явное действие пользователя**, **без** выполнения кода на хост-машине
- **#6** (`Device Model Modification`): `MuMuManager.exe modify` изменяет модель устройства для **собственных** инстансов — функция приватности, **не** подмена чужих устройств
- **#7** (`File Upload to External Service`): `[VF] VirusTotal Upload` — загрузка файла на VirusTotal для анализа, **явное действие пользователя**, файл уходит только на `www.virustotal.com`, лимит 32 MB
- **#8** (`NTFS Alternate Data Stream`): до v1.18.8 MIME-литерал в коде загрузки VT давал подстроку «-stream», которая вместе с `Set-Content` в том же скриптблоке попадала под правило; **скрипт никогда не читает и не пишет ADS**. С v1.18.9 загрузка идёт через `curl.exe` multipart, литерал удалён
- **#9** (`Malicious Nishang PowerShell Commandlets`): Nishang — фреймворк для пентеста. Матчит `Invoke-WebRequest`, `DownloadString`, `EncodedCommand` — generic cmdlets. В нашем случае: `Invoke-WebRequest` только для проверки версии `[V]`, `curl.exe` для обновлений. Нет Nishang-специфичных функций (`Get-PSUTCM`, `Invoke-PowerShellTcp` и т.д.)
- **#10** (`Malicious PowerShell Commandlets - ScriptBlock`): аналогично #9 — generic detection exploitation frameworks. Скрипт **не содержит** ни одной эксплойт-функции
- **#11** (`Suspicious Curl.EXE Download`): `curl.exe` используется для скачивания обновлений (contents API) и загрузки на VT. Все запросы — HTTPS к задокументированным эндпоинтам (`api.github.com`, `www.virustotal.com`, `cdn.jsdelivr.net`). Нет загрузки исполняемых файлов
- **#12** (`Automated Collection Command PowerShell`): скрипт собирает информацию об инстансах MuMu (`MuMuManager.exe list`) и системной информации (`[V] Version info`) — **legitimate management operations**, не data exfiltration
- **#13** (`Potential PowerShell Obfuscation Using Alias Cmdlets`): Sigma матчит строковые литералы `curl`/`wget` в коде (проверка наличия HTTP-клиента внутри эмулятора). Скрипт **не использует** `Set-Alias`/`New-Alias`; `curl.exe` вызывается напрямую как executable (`& $curlPath`), не через PowerShell alias
- **#14** (`Suspicious Config File Modification`): `[FPS]` записывает `desired_framerate` в `customer_config.json` — **локальный файл конфигурации эмулятора**, без network, без execution. Аналогично параметрам `[7] Show settings` и `[RT] root_permission`
- **#15** (`Suspicious Process Discovery With Get-Process`): `Get-Process -Name 'MuMu*'` — name-фильтрованная read-only проверка, запущены ли процессы эмулятора MuMu (ядро назначения инструмента — менеджер эмулятора). Нет перечисления произвольных системных процессов, нет инъекций; замечено на отчёте VT v1.22.55

### Благодарности

Имена репортёров (с их согласия) указываются в примечаниях к релизу.

---

## English

> This policy applies to the current release (see the table below); text reviewed 2026-12-25.

### Supported Versions

Security fixes are released only for the latest release.

| Version | Supported |
| --- | --- |
| latest release ([Releases/latest](https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/latest)) | ✅ |
| older | ❌ |

### Repo tooling on main (2026-12-25)

- The npm tree exists for repo tooling only: `disk` 1.21.1 pulls `@archildata/api-types`, `@archildata/core`, `@archildata/git`, `@bufbuild/protobuf` and `undici` - six packages in total. `fast-xml-parser` is not in the tree, so its override was removed; the only remaining floor is `undici` -> 8.12.3. `tests/test-dependency-overrides.ps1` still checks that override against `package-lock.json` and runs `npm audit` over the resolved tree, so a vulnerable version coming back fails CI even without an explicit override.
- Tests: Pester - **654** tests (CI on 2026-12-25); the second suite is the npm script `tests/archil-storage.test.mjs` (**6** tests) in its own `node-test (archil-storage)` job. It runs against a loopback HTTP stub, needing neither network nor credentials, so it runs on every push and PR.

### v10.4.274 (2027-01-02)

- The application journal is now read with a `FileStream` opened using `FileShare.ReadWrite`, with retries on lock contention, instead of `ReadAllText`, when loading the app list. This is a local read of the same journal file; no new network paths, privileges or writes.

### v10.4.273 (2027-01-02)

- Release pipeline: when a run fails, the draft release created by that run is deleted (step `Delete draft release on failure`, condition `if: failure()`). Published releases are left untouched. No new endpoints or rights for installed copies - CI-only change.

### v10.4.272 (2027-01-02)

- Device settings window: the preset dropdown now shows the current custom brand/model/code values instead of an empty box. Display of stored settings only; no new rights or network paths.

### v10.4.271 (2027-01-02)

- Release pipeline: assets are uploaded to the `uploads.github.com` host by release id. CI-only change; trust boundaries of installed copies are unchanged.

### v10.4.270 (2027-01-02)

- Release pipeline: the release is addressed by id via REST (create draft, upload/delete assets, publish); the `releases/tags` endpoint returns 404 for drafts. CI-only change.

### v10.4.269 (2027-01-02)

- Release pipeline: `gh api` output is trusted only on exit code 0, so a 404 JSON body is not mistaken for an existing release id. CI-only change.

### v10.4.183 (2026-12-25)

- When performance settings (preset, CPU cores, RAM) change on a running instance, the device settings window shows a yellow restart hint and a "Restart device" button. The button runs only `MuMuManager.exe control -v <index> restart` in the background (hidden process, no shell string), logs the result to the application journal, and now reads the MuMuManager exit code reliably. No new rights, privileges or network paths. The same exit-code fix applies to the background restart and delete commands of the main window.
- The diagnostics window is faster: the Hyper-V probe and the `MuMuManager.exe` calls (version, info, `setting -a` per instance) run in parallel runspaces, the firewall state is read from the registry (`EnableFirewall` of the three profiles), DNS from `netsh interface ipv4 show dnsservers`, and `Win32_Processor` is queried once. All of these are local reads; the endpoint list did not change.
- "Export journal" saves the diagnostics report and the application journal (`mumu-ui.log`); tokens and keys are never written to the journal.

### v10.4.119 (2026-12-17)

- New update source - GitLab (self-hosted or gitlab.com): `bootstrap-update.ps1 -Source gitlab` downloads the file set through the GitLab API, the token is kept in the DPAPI store (`mumu-token-manager.ps1` window), and proxy support was removed from the GitLab paths. The GitLab fallback chain is gitlab -> cdn -> github.
- Before an instance settings change, `customer_config.json` is backed up to `.bak` and can be restored from the settings window; auto-rollback after an update is skipped when the backup already matches the current version.
- `mumu-ui.ps1` gained dry-run support for every write path.

### v10.4.104 (2026-12-13)

- After an update is installed, the files are checked for integrity; on a mismatch the update rolls back from the backup.

### v10.4.94 (2026-12-12)

- The update chain falls through to the next source on failure (gitflic -> cdn -> github).

### v10.4.87 (2026-12-12)

- New update source - gitflic.ru: `bootstrap-update.ps1 -Source gitflic` clones the repository (branch master) and gates the clone before installing: full file set, `.version` against `$scriptVer`, and `update-bundle.sha256` when the manifest is present. An incomplete repository falls back to GitHub. Anonymous clone is the primary path; a saved deploy token is a rescue attempt only.

### v10.4.22 (2026-11-19)

- `[L]` reads `<vms>/<instance>/configs/customer_config.json` of the active install to get the saved window size. That is a local read of the user's own file - no write, no network; when it is unreadable the script behaves as before and uses the live window rectangle. No trust-boundary or privilege change.

### v10.4.21 (2026-11-19)

- Release contents: `mmor-run.ps1` never reached the 10.4.20 ZIP because the archive is built from the explicit `release-files.txt` list. The file is now in that list and in the `[U]` update set, in the `Repair-Installation` whitelist and in `Build-RollbackPlan`. No new network paths, privileges or trust boundaries: only the shipped file set changes, and the SHA-256 sidecar and VirusTotal verdicts still cover the whole archive.

### v10.4.20 (2026-11-19)

- The new `mmor-run.ps1` can send synthetic mouse input to MuMu windows. It does so only with an explicit `-Apply`; `-Probe` and `-Record` press nothing, and a wrong calibration point ends the run with an error. The script never touches the network or foreign windows: its targets are the player window of the requested instance and the window that appears after the recorder click.
- The trust boundary is unchanged: no new network paths, and the file now ships inside the release ZIP (SHA-256 sidecar and VirusTotal verdicts cover it like any other file) and through the `[U]` update set - see v10.4.21: the 10.4.20 archive did not contain it.

### v10.4.19 (2026-11-19)

- `[G]` live logcat: the stream is opened without `-d`/`-t` and restarted up to three times when the bridge closes with no output. No surface change - the same local `MuMuManager.exe adb|sh --vmindex ... --cmd` calls, no new network paths.
- `Get-InstanceIndex` validates its input: a non-numeric answer re-asks with the valid range instead of falling into the "instance not found" branch. Robustness, not a privilege change.
- `[L]` touches windows of the same user through `EnumWindows`/`SetWindowPos` and starts nothing outside the manager; `[D]` still closes only the user's own MuMu instances, with one `control -v all shutdown` call.

### v10.4.18 (2026-11-12)

- The `[U]` journal no longer loses the failure cause: the failure list (file + engine message) now lands in `update-journal.log` and on screen. This is diagnostics, not a surface change: the endpoint set and the authentication path are unchanged, and no new host is contacted.
- Repo tooling: Dependabot also watches the npm tree (weekly, one `npm` group); `SECURITY.md` no longer states a VirusTotal engine count - it changes per scan, so the text points at the verdict block in the latest release body instead.

### v10.4.17 (2026-11-11)

- Repo dependencies: Dependabot alerts #1-#4 are closed - transitive `undici` 8.10.2 (one high, two medium) and `fast-xml-parser` 5.11.2 (low) are lifted by `package.json` overrides (`undici` -> 8.12.3, `fast-xml-parser` -> 5.12.0). This npm tree is repo tooling only: the release ZIP ships `.ps1`/`.md`, no `node_modules` and no manifests, so installed copies are unaffected. `npm audit` reports 0 vulnerabilities.
- CI: new `tests/test-dependency-overrides.ps1` gate. Its structural layer compares every `overrides` floor against `package-lock.json` (nested copies included - a nested copy means the override did not apply); its advisory layer asks `npm audit` about the resolved tree. There is no hard-coded package table: **a new advisory fails CI on its own**, with no test change. An unreadable report is treated as fail-closed, never as clean; `-SelfTest` covers 8 offline scenarios. The gate runs in the same `changelog-sync` job that the release-time REQUIRED_LEGS gate audits.

### v10.3.4 (2026-10-22)

- Release pipeline: publishing with `GITHUB_TOKEN` (the fallback when `RELEASE_PAT` is absent or expired) now explicitly dispatches the VirusTotal scan - GitHub does not emit `release: published` for releases created with `GITHUB_TOKEN`, which is why v10.3.3 shipped with no verdict section in its release body. The dispatch step is non-fatal and runs only on the fallback path; the `RELEASE_PAT` path is unchanged. Execution policy: documentation re-checked against about_execution_policies (PowerShell 7.6) - `Restricted` remains the Windows client default when every scope is `Undefined`; the `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` recommendation (no admin required) stands.
- Docs: the "Current for" header was pulled from v1.22.64 to v10.3.4; the CI gates counter was refreshed (Pester 173 -> 281).

### v1.22.64 (2026-10-11)

- Fixed: in `Show-Logs` the two Logs-menu option lines ([2] snapshot / [3] live) were glued onto a single source line; PowerShell parsed them as one `Write-Host` call with two string literals and `-ForegroundColor` bound twice → runtime `ParameterAlreadyBound` on PS 5.1, hiding live mode. Split into two `Write-Host` statements; no data exposure, menu-visibility fix only.

### v1.22.63 (2026-10-11)

- Added: `Stop-Logcat` helper — live `adb logcat` stream is captured and closed on exit (`logcat -c`), so leaving the live view stops logcat instead of abandoning it; the `[G]` live prompt was updated from `Ctrl+C to stop` to `Ctrl+C/Exit to stop`. Read-only by construction: the function only runs the documented adb logcat `-c` no-op and writes diagnostics via `Write-Debug`.
- Fixed: every adb invocation through MuMuManager now uses the official `--vmindex`/`--cmd` contract; the old form was accepted silently but returned no stdout.
- PSA: `PSAvoidUsingPositionalParameters` excluded in the settings to match repo style (0 findings locally); the release is built/signed by CI from the tag. Shipped in the `v1.22.63` tag.

### Reporting a Vulnerability

**Do not open a public issue for security reports.**

Use a private channel:

1. **GitHub Private Vulnerability Reporting**: repository tab **Security → Report a vulnerability** — preferred; or
2. Fallback: open an issue labeled `contact-requested` so the maintainer can set up a private channel.

Please include: description and impact, reproduction steps (PoC welcome), affected file (`mumu-menu.ps1` or `bootstrap-update.ps1`), script version (`[V] Version info` or `bootstrap-update.ps1 -Diagnose`), OS / PowerShell / MuMu versions, and any relevant config/log files (**with secrets redacted** — tokens and API keys must be removed first).

**What happens next:**

- The fix is developed on a private branch and ships through the standard tag-driven pipeline with CI verification (ZIP + SHA256 + VT verdicts)
- Public disclosure happens only after the fixed release is published
- You are credited in the acknowledgements and release notes (with your consent)

**Safe harbor:** good-faith research within this policy (no DoS, spam, user spoofing, or access to other people's data) will not result in legal or administrative action from the maintainer. There is no bounty program.

**Not a vulnerability:** documented project features — see "Out of Scope" below.

| Priority | SLA |
|----------|-----|
| Initial response | **within 72 hours** |
| Assessment and fix plan | within 7 days |
| Critical vulnerabilities | emergency patch, out-of-band release |
| Receipt confirmation | **within 24 hours** |

**Continuous automated monitoring:** weekly PSScriptAnalyzer with SARIF upload to the Security tab (Mon 06:00 UTC), CI VirusTotal scan of every release, weekly Release guard audit (release completeness **plus a byte-for-byte comparison of the latest release ZIP against its tag content**), grouped Dependabot action updates, actionlint + shellcheck on all workflows, and a repo-dependency gate (`tests/test-dependency-overrides.ps1`): every `overrides` floor is checked against `package-lock.json`, and `npm audit` reports on the resolved tree, so a new advisory fails CI without editing the test itself; an unavailable report fails closed instead of passing silently, and the npm suite `tests/archil-storage.test.mjs` (6 tests) runs as its own `node-test (archil-storage)` job.

### Security Architecture

**Token:** DPAPI-encrypted (CurrentUser scope), `.gitignore`-excluded, masked in output, validated before save. Legacy plaintext tokens are migrated with secure wipe (zero-fill before delete).

**Code signing:** Self-signed certificate via `[CRT]`, Code Signing EKU (1.3.6.1.5.5.7.3.3), added to Trusted Root (explicit user action), Authenticode signature on `mumu-menu.ps1`.

**Update integrity:** HTTPS only (TLS 1.2+), `api.github.com` contents API primary (never `raw.githubusercontent.com`, never `main`), `cdn.jsdelivr.net` transport fallback of the same pinned commit (no token, no redirect-following), tag pinned to its commit SHA in bootstrap and `[F]`, SHA-256 of every downloaded file verified against the tag content before `.version` is advanced (issue #20), single-flight lock (issue #24), retry with backoff (3 attempts), backup before overwrite (last 5 kept), dry-run plan modes (`[UP]`, bootstrap `-WhatIf`). Only text files are downloaded (`.ps1`, `.md`, `.cjs`, `.version`) - no binaries.

**ADB management:** File transfer (`push/pull`), screen capture, interactive shell — all require explicit user consent. Commands are parameterized with argument escaping. Executes only inside the emulator VM.

**Release pipeline security:** tag-driven Release workflow (ZIP + `.sha256` sidecar), CI VirusTotal scan with verdicts in the release body, weekly **Release guard** audit (every release newer than the v10.0.0 baseline must ship ZIP + SHA256 + VT verdicts; latest release must match `.version`; the latest release ZIP is compared byte-for-byte against its tag content; discrepancies open an idempotent issue), grouped weekly Dependabot action updates, CI gates: PSScriptAnalyzer + Pester (654 tests) + the archil-storage npm suite (6 tests) + bootstrap regression + changelog-sync + the dependency gate (override floors against the lockfile plus `npm audit` on the tree, with no hard-coded package list).

### Network Endpoints

The script connects **only** to:

| Domain | Protocol | Purpose | Auth |
|--------|----------|---------|------|
| `api.github.com` | HTTPS (TLS 1.2+) | Version check, updates (contents API), token validation (`/user`), connectivity probe (`/zen`), rate-limit lookup (`/rate_limit`) | Bearer token (optional; `/zen` and `/rate_limit` are anonymous) |
| `cdn.jsdelivr.net` | HTTPS (TLS 1.2+) | Transport fallback for updates: one retry of the same pinned commit when `api.github.com` is unreachable; the body still passes the SHA-256 gate (issue #20) | none — ever; the token is never sent to the mirror |
| `www.virustotal.com` | HTTPS (TLS 1.2+) | `[VF]` file upload, scan result lookup | `x-apikey` (VT API key) |
| `gitflic.ru` | HTTPS (TLS 1.2+) / SSH | Update source (user choice): `git clone` of kinfe331/mumumanager-cli-menu (branch master); anonymous clone is primary, a saved deploy token (`[GF]` store / `GITFLIC_DEPLOY_TOKEN`) is a rescue attempt only. The clone is gated before install: full file set, `.version` against `$scriptVer`, `update-bundle.sha256` when present; an incomplete repository falls back to GitHub | token/key only for the rescue clone and CI sync; never in a URL that lands in logs or history |
| GitLab (URL from settings, `gitlab.com` by default) | HTTPS (TLS 1.2+) | Update source (user choice): `bootstrap-update.ps1 -Source gitlab` downloads the file set through the GitLab API; the token travels only in a request header, not in the URL | GitLab token (optional) |
| `github.com` | HTTPS | `[DL]` git clone of the repo, release-page links, `[TN]` HTTP test target | none |
| `www.mumuplayer.com` | HTTPS | `[MU]` Offline installers: reads the official release-notes page (text only, no file downloads); also the URL `[MU]` opens | none |
| `api.mumuplayer.com` | HTTPS | `[MU]` installer resolver: `HEAD` to `/api/dl/win` and `/api/dl/mac`, returns the final URL in `Location` | none |
| `a11.gdl.easebar.com` | HTTPS | `[MU]` APK archive (telemetry-free NetEase CDN alias): `HEAD` reachability and file-thumbprint check, no download | none |
| `down.mumuplayer.com` | HTTPS | `[MU]` archive base for older emulator builds (printed links only, no download) | none |
| `timestamp.digicert.com` | HTTP (timestamps only) | `[CRT]` timestamp server during signing | none |

**[TN] diagnostic probes** (explicit user action, connectivity checks only, no data transfer): ICMP ping to `8.8.8.8`, `1.1.1.1`, `223.5.5.5`, `google.com`, `github.com`; DNS resolution of `google.com`, `github.com`, `baidu.com`; HTTP GET to `http://connectivitycheck.gstatic.com/generate_204` (captive-portal probe), `http://www.baidu.com`, `https://github.com`; host-side CDN mirror freshness check — reads `.version` from `cdn.jsdelivr.net` and the release tag from `api.github.com/releases/latest`.

**Request mechanisms:** updates and GitHub API — `curl.exe` only (argument arrays, no shell strings); VT integration — `Invoke-RestMethod` (to `www.virustotal.com` only); version check in `[V]` — a single `Invoke-WebRequest` to `api.github.com/releases/latest`; pre-update reachability probe — anonymous `curl` GET of `api.github.com/zen`; rate-limit view — `api.github.com/rate_limit`.

**Diagnostics trio (v1.22.46+, `Watch-MumuConnections.ps1`, `Test-MumuTunnelAB.ps1`, `Diag-MumuNx.ps1`):** **no** requests to remote services — they only read the local TCP/UDP tables, routes, adapters and firewall rules; `Diag-MumuNx.ps1` additionally performs local DNS PTR resolutions of addresses already present in observed connections (`Resolve-DnsName`), without contacting any project servers.

**Not used:** `raw.githubusercontent.com` (updates come from the versioned contents API and its `cdn.jsdelivr.net` transport mirror only; the one exception is the optional `[TS]` speed test, which reads a single ~10-byte `.version` file from `main` to compare latencies, explicit user action only), `raw.githack.com` (verified 2026-09-18: serves `.ps1` only as a 301 redirect to `raw.githubusercontent.com`, i.e. the actual source is that raw domain), WebSocket, SMTP, FTP, DNS-over-HTTPS; `Invoke-WebRequest`/`Invoke-RestMethod` never download updates (that is `curl.exe` only).

### Threat Model

| Threat | Mitigation | Severity |
|--------|------------|----------|
| GitHub token leakage | DPAPI encryption, `.gitignore`, masked output, secure wipe | 🔴 Critical |
| VT API key leakage | DPAPI encryption (CurrentUser), `.gitignore`, masked output | 🔴 Critical |
| Script tampering | Authenticode signing, SHA256 verification | 🔴 Critical |
| Compromised CDN mirror (cdn.jsdelivr.net) | Mirror is transport only: same immutable pinned commit, no token ever attached, every byte passes the SHA-256 gate - a malicious mirror can only fail the update, not substitute code | 🟠 High |
| Command injection | Parameterized MuMuManager calls with escaping | 🔴 Critical |
| ADB injection | Parameterized adb calls with argument escaping | 🟠 High |
| Malicious ZIP | Structure validation, file presence check, whole-ZIP verification (`-VerifyZip`) | 🟠 High |
| Stale-CDN tag mapping (tag serves an old commit) | Tag pinned to commit SHA (bootstrap, `[F]`); per-file SHA-256 vs tag content; mismatch = update-fail | 🟠 High |
| Concurrent updaters (file race) | Single-flight lock with atomic create, stale-break after 10 min (issue #24) | 🟡 Medium |
| Empty/broken release in the repo | Release guard: weekly CI audit (ZIP + SHA256 + VT + `.version` sync) | 🟠 High |
| Token replay | Token used for API only, never in URL parameters | 🟡 Medium |
| LSASS injection | No — DPAPI via .NET ProtectedData only | ✅ No risk |

### Execution Policy

Recommended PowerShell policies:

| Policy | Description | Recommendation |
|--------|-------------|----------------|
| `RemoteSigned` | Signed scripts run without prompt | ✅ Recommended |
| `AllSigned` | All scripts must be signed | ⚠️ Requires `[CRT]` signing |
| `Bypass` | No restrictions | 🔴 Testing only |

```powershell
# Current user
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned

# All users (requires admin)
Set-ExecutionPolicy -Scope LocalMachine -ExecutionPolicy RemoteSigned
```

### Secure Installation

1. **Download** script only from [Releases](https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/latest)
2. **Verify** digital signature: `[V] Version info` → signature status
3. **Set** ExecutionPolicy: `RemoteSigned` (see above)
4. **Create** certificate: `[CRT] Create certificate` → sign the script
5. **Configure** GitHub token: `[K] Update GitHub token` (DPAPI-encrypted)
6. **Configure** VT API key (optional): `[VK] Set VirusTotal API key` for `[VF]`/`[VT]`
7. **Test** dependencies: `[TD] Dependencies test`

### Security Testing

To verify script security:

1. **PSScriptAnalyzer:**
   ```powershell
   Install-Module -Name PSScriptAnalyzer -Force -Scope CurrentUser
   # repo settings (same as CI) - without -Settings you get hundreds of
   # PSAvoidUsingWriteHost noise: the project uses Write-Host by design
   Invoke-ScriptAnalyzer -Path mumu-menu.ps1 -Settings PSScriptAnalyzerSettings.psd1 -Severity Warning,Error
   Invoke-ScriptAnalyzer -Path bootstrap-update.ps1 -Settings PSScriptAnalyzerSettings.psd1 -Severity Warning,Error
   ```
   Expected result for release files: **0 findings** (reference: the `psscriptanalyzer` CI job on the latest `main` commit).

2. **VirusTotal:** check files at [virustotal.com](https://www.virustotal.com) - the current CI-scan verdicts (0 malicious / 0 suspicious) live in the latest release body, in the "VirusTotal verdicts" block, together with the SHA-256 and a report link. The number of VT engines changes from scan to scan, so a fixed "N/75" is no longer stated here

3. **Signature:** `[V] Version info` → signature status should be `Valid`
   Prerequisite: a `[CRT]` certificate exists. Since v1.22.21 the signature survives updates automatically: both bootstrap and `[U]` look for the unexpired `MuMuManager-CLI-Menu-Token` certificate after a successful apply and re-sign `mumu-menu.ps1` (SHA-256, digicert timestamp, Valid-status gate). Best-effort: without a certificate the script stays unsigned - that is not a security regression, update integrity is guaranteed by the SHA-256 pin and the release VT verdicts

4. **Network traffic:** monitor with Wireshark — update traffic goes to `api.github.com` (and, only when the API is down, to the `cdn.jsdelivr.net` mirror of the same commit); other endpoints are documented in the table above (VT integration, `[DL]` clone, `[CRT]` timestamp, `[TN]` probes)

### False Positive Appeal

If an antivirus or Microsoft Defender flags `mumu-menu.ps1` or `bootstrap-update.ps1` as PUA/malicious, this is a false positive. The script contains no malicious code, and all documented capabilities (spoofing, ADB, tokens) are legitimate tools for managing your own emulator instances.

**How to submit an appeal:**

1. **Microsoft Defender:** Windows Security → Protection history → click the detection → "See details" → "Submit a false positive"
2. **VirusTotal:** open the file scan page → click "False positive" (account required)
3. **Automatic:** the [VT] scanner in the menu uploads files to VirusTotal — if VT hasn't scanned yet, results appear within minutes

**Text template for appeal:**

```
Open-source PowerShell CLI menu for managing MuMu Emulator (Android emulator by NetEase). The script is signed with a self-signed certificate (CN=MuMu Manager CLI Menu).

Repository: https://github.com/genrihx2/MuMuManager-CLI-Menu
License: MIT

Key features:
- Start/stop Android emulator instances via MuMuManager.exe
- Device spoofing for privacy/testing (IMEI, Android ID, manufacturer)
- SIM operator change for carrier testing
- Root permission toggle per instance
- Virtual environment (Android user) management
- Auto-update with SHA-256 pin verification and VirusTotal scan
- Authenticode digital signature with timestamping

The script uses Invoke-WebRequest/curl only to access GitHub API for auto-updates and VirusTotal for self-scanning. No data exfiltration. All network endpoints are documented in SECURITY.md.
```

**Key facts:**
- Script signature (Authenticode) survives updates since v1.22.21 — both bootstrap and [U] re-sign after applying
- Update integrity is guaranteed by SHA-256 pin and release VT verdicts
- All network endpoints are documented in the table above — no hidden connections

**Known false positives (verified):**

- **Microsoft Defender** — FP appeal confirmed (Submission ID `e7863737-b31e-4a0b-a4ae-6b8316ea00c8`): "Our scanners show no positive detection — submission closed with no further action pending". Definitions v1.459.282.0: file is clean
- **Malwarebytes Browser Guard v3.3.6** — blocked the repository page `github.com/genrihx2/MuMuManager-CLI-Menu` as "Heuristics: suspicious pattern | ID: 32228130" (seen 2026-10-01). This was a page-text heuristic, not a file detection: release VT verdicts are 0 malicious / 0 suspicious. **Status: resolved** — Malwarebytes Support confirmed the false positive (reply dated 2026-10-01) and fixed the detection in a database update; rollout takes ~1–2 h, and if the block is still shown force a database update via the **M** icon → three-dot menu → "Support and diagnostics" → "Check for database updates". Fallback workaround (if the update does not help): in the block dialog tick "Do not block this website in the future" and click "Continue to this website" — the site goes to the Browser Guard local allowlist
- **VirusTotal: crowdsourced YARA/Sigma signatures (v1.22.55, seen 2026-10-04)** — the `mumu-menu.ps1` report (hash `cdabc5965c70…134f`) shows generic YARA/Sigma matches: InQuest `Windows_API_Function`, ditekSHen `INDICATOR_SUSPICIOUS_PWSH_B64Encoded_Concatenated_FileEXEC`, Sigma `Suspicious Process Discovery With Get-Process`, `Malicious Nishang PowerShell Commandlets`, `Malicious PowerShell Commandlets - ScriptBlock` (plus one Sigma rule VT failed to load — "Sigma rule cannot be loaded" is a VT display artifact, not a detection). These are **not antivirus verdicts**: all engines report 0 malicious / 0 suspicious (Status: CLEAN, [scan run](https://github.com/genrihx2/MuMuManager-CLI-Menu/actions/runs/37091306623)). Breakdown in the "YARA/Sigma False Positives" sections below and the "SIGMA RULE EXCLUSIONS" block in the mumu-menu.ps1 header. **Status: documented**

### Out of Scope

Documented features are not vulnerabilities (full false-positive breakdown in the YARA/Sigma False Positives sections below and the SIGMA RULE EXCLUSIONS block in the mumu-menu.ps1 header):

**Privacy features (explicit user action):**
- Device-model spoofing and random identifier generation (IMEI/Android ID/MAC) for user-owned instances
- `[DM]` Spoof device model, `[DI]` Random device IDs, `[SIM]` Change SIM operator
- `[FPS]` Set frame rate — changes FPS via `customer_config.json` (local config only, no network)

**Token storage:**
- DPAPI-protected GitHub token (CurrentUser scope) — decryption only by the same Windows user
- DPAPI-protected VT API key (CurrentUser scope) — used for `[VF]` upload and `[VT]` scan
- Legacy `.github-token` automatically migrated with secure wipe

> Practical note: `.github-token.dpapi` is a DPAPI blob bound to the current Windows user and machine, not a portable text file. If it becomes unreadable after moving the folder between machines/users, do not try to decrypt it manually; recover by re-saving the token with `[K]`. A hand-run DPAPI command can also fail by leaving `System.Security.Cryptography.ProtectedData` unloaded in the shell you used.

**VirusTotal integration:**
- `[VF]` Upload file: user-initiated file upload to VirusTotal for analysis (32 MB limit, free API)
- `[VT]` Scan: check project files against VT database, upload if not yet scanned
- `[VK]` API key management: DPAPI-encrypted storage, masked display, explicit user action

**Updates:**
- Read-only update check at startup over HTTPS
- Self-update from tagged GitHub Releases with content verification

**ADB:**
- ADB shell / push / pull for emulator management (explicit user action)

**YARA False Positives:**
- **Y1** (`Windows_API_Function`): detects Windows API usage (CreateFile, ReadFile, etc.) — PowerShell scripts **legitimately** use .NET wrappers over WinAPI. The rule itself states: "not an indication of malicious behavior on executables". The script does NOT contain embedded executables
- **Y2** (`INDICATOR_SUSPICIOUS_PWSH_B64Encoded_Concatenated_FileEXEC`): matches base64 + execution patterns. In our case these are DPAPI operations (`.NET [System.Security.Cryptography.ProtectedData]`) and VT upload via `curl.exe --data-binary @file` — **legitimate operations**, not obfuscated payload

**Sigma False Positives:**
- **#1** (`DMP/HDMP File Creation`): script does NOT create .dmp/.hdmp files — DPAPI stores encrypted text, not memory dumps
- **#2** (`Unsigned Image Loaded Into LSASS`): DPAPI via .NET ProtectedData — no DLL/EXE in LSASS, no injection; script is Authenticode-signed
- **#3** (`Web Request Commands`): GitHub API via `curl.exe` (argument arrays); on API failure one transport retry through the `cdn.jsdelivr.net` mirror of the same pinned commit (no token); `Invoke-WebRequest`/`Invoke-RestMethod` go to `api.github.com` (`[V]` version check) and `www.virustotal.com` (VT integration) only — no exfiltration
- **#4** (`New Root/CA Certificate`): `[CRT]` adds self-signed CodeSigning cert to Trusted Root — explicit user action, not silent install
- **#5** (`ADB Shell Commands`): `adb shell` / `adb push` / `adb pull` for MuMu emulator — explicit user action, no host code execution
- **#6** (`Device Model Modification`): `MuMuManager.exe modify` for user's own instances — privacy feature, not impersonation
- **#7** (`File Upload to External Service`): `[VF] VirusTotal Upload` — user-initiated file upload to VirusTotal for analysis, upload only to `www.virustotal.com`, 32 MB limit
- **#8** (`NTFS Alternate Data Stream`): before v1.18.8 a MIME literal in the VT upload code provided the "-stream" substring that, combined with `Set-Content` in the same script block, matched the rule; **the script never reads or writes ADS**. Since v1.18.9 uploads go through `curl.exe` multipart and the literal is removed
- **#9** (`Malicious Nishang PowerShell Commandlets`): Nishang is a pentesting framework. Matches `Invoke-WebRequest`, `DownloadString`, `EncodedCommand` — generic cmdlets. In our case: `Invoke-WebRequest` only for version check `[V]`, `curl.exe` for updates. No Nishang-specific functions (`Get-PSUTCM`, `Invoke-PowerShellTcp`, etc.)
- **#10** (`Malicious PowerShell Commandlets - ScriptBlock`): same as #9 — generic detection of exploitation frameworks. Script contains **zero** exploit functions
- **#11** (`Suspicious Curl.EXE Download`): `curl.exe` used for downloading updates (contents API) and uploading to VT. All requests — HTTPS to documented endpoints (`api.github.com`, `www.virustotal.com`, `cdn.jsdelivr.net`). No executable downloads
- **#12** (`Automated Collection Command PowerShell`): script collects MuMu instance info (`MuMuManager.exe list`) and system information (`[V] Version info`) — **legitimate management operations**, not data exfiltration
- **#13** (`Potential PowerShell Obfuscation Using Alias Cmdlets`): Sigma matches string literals `curl`/`wget` in code (checking for HTTP client inside the emulator). Script does **NOT** use `Set-Alias`/`New-Alias`; `curl.exe` is called directly as executable (`& $curlPath`), not via PowerShell alias
- **#14** (`Suspicious Config File Modification`): `[FPS]` writes `desired_framerate` to `customer_config.json` — **local emulator config file**, no network, no execution. Same category as `[7] Show settings` and `[RT] root_permission`
- **#15** (`Suspicious Process Discovery With Get-Process`): `Get-Process -Name 'MuMu*'` — a name-filtered, read-only check whether MuMu emulator processes are running (the tool's core purpose: an emulator manager). No enumeration of arbitrary system processes, no injection; seen on the v1.22.55 VT report

### AI/LLM Scanner Response

Automated code analysis tools may flag this script due to its capabilities. Here is a point-by-point response:

| Concern | Reality |
|---------|--------|
| "Spoofing device identifiers" | Privacy feature for user's OWN emulator instances. Requires explicit OK confirmation. Cannot affect real devices. |
| "Handling sensitive information" | GitHub token encrypted via Windows DPAPI (CurrentUser scope). Only the same Windows user can decrypt. No plaintext storage. |
| "Extensive access to emulator internals" | All operations use official Netease `MuMuManager.exe` CLI and standard `adb.exe`. No reverse engineering or undocumented APIs. |
| "Risk of misuse" | Every sensitive operation requires typing "OK" to confirm. Script documents intent in comments and security policy. |
| "Self-update mechanism" | Updates ONLY from tagged GitHub Releases with SHA256 verification. No code execution from untrusted sources. |
| "Certificate management" | Self-signed CodeSigning certificate for script signing only. Explicit user action via `[CRT]` menu. |
