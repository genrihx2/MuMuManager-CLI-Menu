# PSScriptAnalyzer -Disable PSUseApprovedVerbs, PSUseDeclaredVarsMoreThanAssignments
# -Force: repair mode - the persistent ETag cache (issue #28) is suppressed
# so a repair run always fetches fresh content over the wire.
param(
    [switch]$Force,
    # Non-interactive mode. With -Action the menu runs one batch operation and
    # exits with a status code instead of drawing a screen and waiting for a
    # keystroke: -Instance accepts all (default), one index or a comma list.
    [ValidateSet('launch', 'stop', 'restart', 'logs')]
    [string]$Action,
    [string]$Instance = 'all',
    [int]$Lines = 200,
    # Boot wait for launch/restart. A single VM took ~190 s on the reference
    # machine, so the interactive 120 s budget is too tight for a batch run.
    [int]$TimeoutSec = 300,
    [switch]$Json,
    # One-shot updater for mumu-ui.ps1: runs the same [U] flow without the
    # confirmation prompt and without relaunching the menu, so the window can
    # call it and read the exit code.
    [switch]$Update,
    # Non-interactive rollback to the newest backup snapshot, without prompts.
    # Restores the file set from backup\<latest> and re-aligns the marker.
    [switch]$Rollback,
    # Non-interactive post-update integrity check: verifies the deployed file
    # set and that .version matches the script's own $scriptVer. Exits 0/1.
    [switch]$CheckIntegrity,
    # Non-interactive diagnostic dump: prints platform, MuMu directory, CLI path,
    # adb, version, instances and ports, and adb devices, then exits.
    [switch]$Diagnose,
    # Retry only the files that failed in the previous update run. Reads the
    # .update-failed sidecar written by the last failed update and re-downloads
    # just those files instead of the whole set.
    [switch]$RetryFailed,
    # Update source override passed by mumu-ui.ps1 (-Update -Source cdn|github).
    # Empty = read UpdateSource from mumu-ui.settings.json.
    [string]$Source = ''
)
$script:UpdateSourceParam = $Source
# Every line the menu prints goes through this wrapper, which puts the text
# through T. Screens that still hold English literals in code show Russian
# when the menu runs in Russian; English mode passes the text unchanged.
function Write-Host {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Translates console output through T; the real cmdlet is called by its module-qualified name.')]
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
        [object]$Object,
        [object]$ForegroundColor,
        [object]$BackgroundColor,
        [switch]$NoNewline,
        [object]$Separator
    )
    if ($Object -is [string]) { $Object = T $Object }
    $p = @{ Object = $Object; NoNewline = [bool]$NoNewline }
    foreach ($k in @('ForegroundColor', 'BackgroundColor', 'Separator')) {
        if ($PSBoundParameters.ContainsKey($k)) { $p[$k] = $PSBoundParameters[$k] }
    }
    Microsoft.PowerShell.Utility\Write-Host @p
}
# Same idea for prompts: the literal stays English in the code, T swaps it
# before the real cmdlet shows the question in Russian mode.
function Read-Host {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Translates the prompt through T; the real cmdlet is called by its module-qualified name.')]
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
        [object]$Prompt,
        [switch]$AsSecureString,
        [switch]$MaskInput
    )
    if ($Prompt -is [string]) { $Prompt = T $Prompt }
    $p = @{}
    if ($PSBoundParameters.ContainsKey('Prompt')) { $p['Prompt'] = $Prompt }
    foreach ($k in @('AsSecureString', 'MaskInput')) {
        if ($PSBoundParameters.ContainsKey($k)) { $p[$k] = $PSBoundParameters[$k] }
    }
    Microsoft.PowerShell.Utility\Read-Host @p
}
# MuMuManager CLI - Interactive Menu for Netease MuMu Emulator (Windows)
# Project:  https://github.com/genrihx2/MuMuManager-CLI-Menu
# License:  Open Source - MIT (see LICENSE)
# Purpose:  launch/stop/restart emulator instances, install/uninstall APKs,
#           tune performance, spoof device model/SIM operator, back up instance data.
# AV Analyst Note: This is NOT malware. All actions are LOCAL and USER-INITIATED
#           via explicit menu selections. No silent execution, no persistence,
#           no network exfiltration, no process injection. Emulator management
#           via MuMuManager.exe (local), backup via robocopy/tar, remote update
#           ONLY on user [U] confirmation over HTTPS from the repo above.
#           Device-ID spoofing (IMEI/AndroidID/MAC/device model) is DUAL-USE
#           privacy/testing feature for the USER'S OWN emulator instances only;
#           requires explicit consent ([O]/[9] YES, [A] session consent). Not for
#           unlawful use. See README "Примечание для AV-аналитиков" and SECURITY.md.
# Security: the startup update check is READ-ONLY (a single version query).
#           Self-update downloads TEXT files only (.ps1/.md) from tagged
#           GitHub Releases of the repository above over HTTPS, and ONLY when
#           the user explicitly selects [U] in the menu and confirms each
#           action. Integrity checks: content-hash diff before update,
#           structural validation after download, automatic backup of
#           previous versions. The GitHub token is stored DPAPI-encrypted
#           per Windows user (.github-token.dpapi); no plaintext tokens on
#           disk. No executables are downloaded, no obfuscation, no
#           persistence, no registry or scheduler changes.
# Note:     Device-model spoofing and identifier randomization (IMEI/AndroidID/
#           MAC) are provided solely for privacy protection and application
#           testing on the USER'S OWN emulator instances. Do not use for any
#           unlawful purpose.
# Launch:   .\mumu-menu.ps1
#
# ========================================================================
# Version header. Kept up here on purpose: tests/test-changelog-sync.ps1
# scans the first 320 lines of this file for $scriptVer, so moving it below
# that window makes the release gate report "scriptVer = NOT FOUND".
$scriptVer = '10.4.208'

# ── Interface language ───────────────────────────────────────────────
# The console menu shares the language chosen in the WPF window settings
# (mumu-ui.settings.json, Language 'ru'|'en'). Captions stay English in the
# code; T maps them through the dictionary below when the menu runs in Russian.
# Switch language in the window (or edit the file), then restart the menu.
$script:MenuRu = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::Ordinal)
$script:MenuRuPairs = @(
    @('Emulator Control', 'Управление эмулятором')
    @('Show emulator info', 'Информация об эмуляторе')
    @('Launch emulator', 'Запустить эмулятор')
    @('Shutdown emulator', 'Остановить эмулятор')
    @('Restart emulator', 'Перезапустить эмулятор')
    @('Repair device (delete VM data + recreate)', 'Починить устройство (удалить данные ВМ и создать заново)')
    @('Create new emulator (Android 12/15)', 'Создать эмулятор (Android 12/15)')
    @('MuMu Manager window (WPF)', 'Окно MuMu Manager (WPF)')
    @('Clone emulator', 'Клонировать эмулятор')
    @('Delete emulator', 'Удалить эмулятор')
    @('Rename emulator', 'Переименовать эмулятор')
    @('Apps and Settings', 'Приложения и настройки')
    @('List installed apps', 'Список установленных приложений')
    @('Show settings', 'Показать настройки')
    @('Compare instance settings', 'Сравнить настройки инстансов')
    @('Enable / disable root (instance)', 'Вкл/выкл root (инстанс)')
    @('Virtual environment (enable/disable/remove)', 'Виртуальное окружение (вкл/выкл/удалить)')
    @('Set frame rate (30/60/90/120/144/240/uncapped)', 'Частота кадров (30/60/90/120/144/240/без лимита)')
    @('Restore customer_config.json from .bak', 'Восстановить customer_config.json из .bak')
    @('Install APK', 'Установить APK')
    @('Install APKM (split bundle)', 'Установить APKM (split-пакет)')
    @('Uninstall app', 'Удалить приложение')
    @('View logs', 'Просмотр логов')
    @('Batch', 'Групповые действия')
    @('Launch all instances', 'Запустить все инстансы')
    @('Shutdown all instances', 'Остановить все инстансы')
    @('Restart all instances', 'Перезапустить все инстансы')
    @('Install APK to all', 'Установить APK во все')
    @('Window', 'Окна')
    @('Show all windows', 'Показать все окна')
    @('Hide all windows', 'Скрыть все окна')
    @('Layout windows (grid, n per row)', 'Расположить окна (сетка, n в ряд)')
    @('Tools', 'Инструменты')
    @('Take screenshot', 'Сделать скриншот')
    @('Run ADB command', 'Выполнить команду ADB')
    @('ADB file transfer (push/pull/list)', 'Передача файлов через ADB (push/pull/list)')
    @('ADB screen capture (screenshot/record)', 'Захват экрана через ADB (скриншот/запись)')
    @('ADB interactive shell', 'Интерактивная оболочка ADB')
    @('Clear app data', 'Очистить данные приложения')
    @('Force stop app', 'Принудительно остановить приложение')
    @('Start app', 'Запустить приложение')
    @('Export emulator data', 'Экспорт данных эмулятора')
    @('Backup instance data', 'Резервная копия данных инстанса')
    @('Restore from backup', 'Восстановить из копии')
    @('GitHub token manager', 'Менеджер токена GitHub')
    @('Archil token manager (DPAPI)', 'Менеджер токена Archil (DPAPI)')
    @('GitFlic token manager (DPAPI)', 'Менеджер токена GitFlic (DPAPI)')
    @('GitLab token manager (DPAPI)', 'Менеджер токена GitLab (DPAPI)')
    @('Set VirusTotal API key', 'Задать API-ключ VirusTotal')
    @('Create/sign certificate', 'Создать/подписать сертификат')
    @('Security audit (disabled)', 'Аудит безопасности (отключён)')
    @('Tests', 'Проверки')
    @('Connection test', 'Проверка соединения')
    @('Network test', 'Проверка сети')
    @('Network speed test', 'Тест скорости сети')
    @('Dependencies test', 'Проверка зависимостей')
    @('VirusTotal scan', 'Проверка VirusTotal')
    @('VirusTotal Upload file', 'Загрузить файл в VirusTotal')
    @('Fix Unicode / encoding', 'Исправить Unicode / кодировку')
    @('Spoofing', 'Подмена данных устройства')
    @('Spoof device model', 'Подмена модели устройства')
    @('Change SIM operator / country (MCC/MNC)', 'Сменить оператора/страну SIM (MCC/MNC)')
    @('View / clear auto-apply SIM config', 'Показать/очистить авто-конфиг SIM')
    @('SIM check (all properties)', 'Проверка SIM (все свойства)')
    @('Play certification check (Google Play sign-in blocked?)', 'Проверка Play (блокируется ли вход в Google Play?)')
    @('Set Android ID', 'Задать Android ID')
    @('Set MAC address', 'Задать MAC-адрес')
    @('Random device IDs', 'Случайные ID устройства')
    @('Backup spoof state', 'Сохранить состояние подмены')
    @('Restore spoof state', 'Восстановить состояние подмены')
    @('Info', 'Сведения')
    @('Watch MuMu network + updater', 'Наблюдение за сетью MuMu и обновлениями')
    @('Resource monitor (CPU/RAM, live)', 'Монитор ресурсов (CPU/RAM, онлайн)')
    @('MuMu installation (choose active)', 'Установка MuMu (выбрать активную)')
    @('Version info', 'Информация о версии')
    @('MuMu emulator update check (read-only)', 'Проверка обновлений MuMu (только чтение)')
    @('Offline installers (all versions, read-only)', 'Офлайн-установщики (все версии, только чтение)')
    @('Check for updates', 'Проверить обновления')
    @('Update plan (dry-run)', 'План обновления (пробный запуск)')
    @('Update channel (stable/beta)', 'Канал обновлений (stable/beta)')
    @('Verify installation (files vs release tag)', 'Проверить установку (файлы против тега релиза)')
    @('Install status (read-only)', 'Статус установки (только чтение)')
    @('Instance status (read-only)', 'Статус инстанса (только чтение)')
    @('Update journal', 'Журнал обновлений')
    @('Problem diagnostics', 'Диагностика проблем')
    @('CEF window crash report (read-only)', 'Отчёт о падении окна CEF (только чтение)')
    @('MuMu doctor (read-only)', 'MuMu doctor (только чтение)')
    @('Rollback from backup', 'Откат из резервной копии')
    @('Download repository', 'Скачать репозиторий')
    @('Create release', 'Создать релиз')
    @('Release list', 'Список релизов')
    @('Fix release encoding', 'Исправить кодировку релиза')
    @('Exit', 'Выход')
    @('(Ctrl+C will not close this window - use 0 or q to exit)', '(Ctrl+C не закроет окно - для выхода нажмите 0 или q)')
    @('Select option (0/q = Exit)', 'Выберите пункт (0/q = выход)')
    @('Goodbye!', 'До встречи!')
    @('Invalid option!', 'Неверный пункт!')
    @('Press any key to continue...', 'Нажмите любую клавишу...')
    @('No interactive input available - leaving the menu.', 'Нет интерактивного ввода - выходим из меню.')
    @('running', 'запущено')
    @('stopped', 'остановлен')
    @('starting', 'запускается')
    @('stopping', 'останавливается')
    @('error', 'ошибка')
    @('instance', 'инстанс')
    @('{0}/{1} running', '{0}/{1} запущено')
    @('Available instances:', 'Доступные инстансы:')
    @('MuMuManager.exe not found - pick a valid install with [IN] or set $MumuPath.', 'MuMuManager.exe не найден - выберите установку в [IN] или задайте $MumuPath.')
    @('Enter an instance number ({0}) or q to cancel.', 'Введите номер инстанса ({0}) или q для отмены.')
    @('Instance {0} not found! Try again.', 'Инстанс {0} не найден! Попробуйте снова.')
    @('Enter instance index', 'Введите номер инстанса')
    @('Select instance', 'Выберите инстанс')
    @('Select instance to launch', 'Выберите инстанс для запуска')
    @('Select instance to shutdown', 'Выберите инстанс для остановки')
    @('Select instance to restart', 'Выберите инстанс для перезапуска')
    @('Select instance to clone', 'Выберите инстанс для клонирования')
    @('Select instance to DELETE', 'Выберите инстанс для УДАЛЕНИЯ')
    @('Select instance to rename', 'Выберите инстанс для переименования')
    @('Select instance to restore customer_config.json', 'Выберите инстанс для восстановления customer_config.json')
    @('Instance {0}', 'Инстанс {0}')
    @('Instance info', 'Информация об инстансе')
    @('Fetching info for instance {0}...', 'Читаю данные инстанса {0}...')
    @('No readable fields - the manager returned nothing.', 'Нет читаемых полей - менеджер ничего не вернул.')
    @('Details', 'Основное')
    @('Other fields', 'Остальные поля')
    @('Index', 'Индекс')
    @('Name', 'Имя')
    @('State', 'Состояние')
    @('Process', 'Процесс')
    @('Android', 'Android')
    @('Android version', 'Версия Android')
    @('Resolution', 'Разрешение')
    @('ADB version', 'Версия ADB')
    @('ADB host', 'Хост ADB')
    @('ADB port', 'Порт ADB')
    @('Path', 'Путь')
    @('Config', 'Конфиг')
    @('Disk size', 'Размер диска')
    @('Memory', 'Память')
    @('CPU', 'CPU')
    @('Root', 'Root')
    @('booted', 'загружен')
    @('not booted', 'не загружен')
    @('yes', 'да')
    @('no', 'нет')
    @('Emulator is running! (booted in ~{0}s)', 'Эмулятор запущен! (загрузка ~{0} с)')
    @('  [{0}] {1}% [{2} s] state: {3}', '  [{0}] {1}% [{2} с] состояние: {3}')
    @('Checking...', 'Проверка...')
    @('Timed out after {0} s', 'Превышено время ожидания: {0} с')
    @('Launch emulator:', 'Запуск эмулятора:')
    @('ALREADY RUNNING ✓', 'УЖЕ ЗАПУЩЕН ✓')
    @('nothing to do', 'делать нечего')
    @('The instance is up - no launch needed.', 'Инстанс уже работает - запуск не нужен.')
    @('Reconnect helpers: [A] adb connect, [F] verify.', 'Переподключение: [A] adb connect, [F] проверка.')
    @('STOPPED ○', 'ОСТАНОВЛЕН ○')
    @('launching...', 'запускаю...')
    @('The VM did not start - MuMu rejected its runtime environment.', 'ВМ не запустилась - MuMu отклонил среду выполнения.')
    @('Waiting for Android boot (up to 120 s)...', 'Ожидание загрузки Android (до 120 с)...')
    @('Boot did not complete - check [1] instance info.', 'Загрузка не завершилась - проверьте [1] информацию об инстансе.')
    @('Instance is running', 'Инстанс работает')
    @('The guest reported an unresponsive app right after boot.', 'После загрузки приложение в гостевой системе не отвечает.')
    @('Next: [6] apps, [7] settings, [S] screenshot, [RT] root.', 'Далее: [6] приложения, [7] настройки, [S] скриншот, [RT] root.')
    @('Shutdown emulator:', 'Остановка эмулятора:')
    @('ALREADY STOPPED ○', 'УЖЕ ОСТАНОВЛЕН ○')
    @('The instance is down - no shutdown needed.', 'Инстанс уже остановлен - остановка не нужна.')
    @('RUNNING ✓', 'РАБОТАЕТ ✓')
    @('shutting down...', 'останавливаю...')
    @('control shutdown failed - trying the api fallback...', 'control shutdown не сработал - пробую через api...')
    @('Instance is shut down', 'Инстанс остановлен')
    @('Instance still reports running - check [1] info.', 'Инстанс всё ещё числится запущенным - проверьте [1].')
    @('Restart emulator:', 'Перезапуск эмулятора:')
    @('restarting...', 'перезапускаю...')
    @('starting...', 'запускаю...')
    @('Shutting down...', 'Останавливаю...')
    @('Waiting for the main service...', 'Ожидание основной службы...')
    @('Launching...', 'Запускаю...')
    @('Android version:', 'Версия Android:')
    @('[1] Auto (recommended)', '[1] Авто (рекомендуется)')
    @('Select version [1-3, Enter = 1]', 'Выберите версию [1-3, Enter = 1]')
    @('Auto (recommended)', 'Авто (рекомендуется)')
    @('Create emulator: {0}', 'Создание эмулятора: {0}')
    @('● Creating instance...', '● Создаю инстанс...')
    @('✓ Instance {0} created', '✓ Инстанс {0} создан')
    @('✗ No new instance appeared - check the output above.', '✗ Новый инстанс не появился - смотрите вывод выше.')
    @('Current instances:', 'Текущие инстансы:')
    @('<-- new', '<-- новый')
    @('Next: [2] launch it, or [R] delete if unwanted.', 'Далее: [2] запустить или [R] удалить, если не нужен.')
    @('Cloning instance {0}...', 'Клонирую инстанс {0}...')
    @('Source: [{0}] {1}', 'Источник: [{0}] {1}')
    @('Clone completed!', 'Клонирование завершено!')
    @('<-- source', '<-- источник')
    @('Clone failed: {0}', 'Ошибка клонирования: {0}')
    @('WARNING: This will permanently delete instance {0}!', 'ВНИМАНИЕ: инстанс {0} будет удалён навсегда!')
    @('Type YES to confirm', 'Введите YES для подтверждения')
    @('Cancelled.', 'Отменено.')
    @('Deleting instance {0}...', 'Удаляю инстанс {0}...')
    @('Instance deleted!', 'Инстанс удалён!')
    @('Delete failed: {0}', 'Ошибка удаления: {0}')
    @('Current name: {0}', 'Текущее имя: {0}')
    @('Enter new name', 'Введите новое имя')
    @('Renaming to ''''{0}''''...', 'Переименование в ''''{0}''''...')
    @('Renamed to ''''{0}''''!', 'Переименовано в ''''{0}''''!')
    @('Rename failed: {0}', 'Ошибка переименования: {0}')
    @('Renamed.', 'Переименовано.')
    @('Rename timed out (emulator service did not respond).', 'Переименование не ответило вовремя (служба эмулятора не отвечает).')
    @('Rename error: {0}', 'Ошибка переименования: {0}')
    @('Emulator is not running. Start it now? (Y/n)', 'Эмулятор не запущен. Запустить сейчас? (Y/n)')
    @('Starting emulator...', 'Запускаю эмулятор...')
    @('Emulator did not boot in time. Try again later.', 'Эмулятор не загрузился вовремя. Попробуйте позже.')
    @('Fetching installed apps...', 'Читаю установленные приложения...')
    @('Timed out (30s) — ADB is slow or emulator is not responding.', 'Таймаут (30 с) — ADB медленный или эмулятор не отвечает.')
    @('Try restarting the emulator.', 'Попробуйте перезапустить эмулятор.')
    @('ADB could not read the package list.', 'ADB не смог прочитать список пакетов.')
    @('Details: {0}', 'Подробности: {0}')
    @('Try restarting the emulator and waiting for full boot.', 'Перезапустите эмулятор и дождитесь полной загрузки.')
    @('Timed out (30s) — could not list system packages.', 'Таймаут (30 с) — не удалось получить список системных пакетов.')
    @('Third-party apps: none. Only system packages found ({0}).', 'Сторонних приложений нет. Найдены только системные пакеты ({0}).')
    @('Show all system packages? (y/N)', 'Показать все системные пакеты? (y/N)')
    @('System packages', 'Системные пакеты')
    @('All system packages', 'Все системные пакеты')
    @('ADB returned no package list.', 'ADB не вернул список пакетов.')
    @('Wait for full boot or restart the emulator.', 'Дождитесь полной загрузки или перезапустите эмулятор.')
    @('Installed apps', 'Установленные приложения')
    @('Third-party apps', 'Сторонние приложения')
    @('instance {0} | {1} third-party package(s)', 'инстанс {0} | сторонних пакетов: {1}')
    @('instance {0} | {1} package(s)', 'инстанс {0} | пакетов: {1}')
    @('instance {0}', 'инстанс {0}')
    @('Emulator is not running! Start it first with [2].', 'Эмулятор не запущен! Сначала запустите его через [2].')
    @('Fetching settings for instance {0}...', 'Читаю настройки инстанса {0}...')
    @('Settings', 'Настройки')
    @('Could not read settings: {0}', 'Не удалось прочитать настройки: {0}')
    @('Try the MuMu settings UI instead.', 'Попробуйте окно настроек MuMu.')
    @('instance {0} | {1} writable key(s)', 'инстанс {0} | ключей для записи: {1}')
    @('Writable settings', 'Настройки для записи')
    @('Instance #{0} directory not found.', 'Папка инстанса #{0} не найдена.')
    @('No backup found: {0}', 'Резервная копия не найдена: {0}')
    @('Restored customer_config.json from backup.', 'customer_config.json восстановлен из резервной копии.')
    @('  [{0}] 100% Emulator is running! (booted in ~{1}s)', '  [{0}] 100% Эмулятор запущен! (загрузка ~{1} с)')
    @('  Checking... [{0} s]', '  Проверка... [{0} с]')
    @('Verifying installation against the current release tag...', 'Проверка установки против текущего тега релиза...')
    @('  Cannot determine current release: {0}', '  Не удалось определить текущий релиз: {0}')
    @('  Drifted or missing: {0}', '  Отличаются или отсутствуют: {0}')
    @('  Repair from release {0} now? (y/N)', '  Исправить из релиза {0} сейчас? (y/N)')
    @('  Verify a downloaded release ZIP? (y/N)', '  Проверить скачанный ZIP релиза? (y/N)')
    @('  ZIP path (Enter = .{0})', '  Путь к ZIP (Enter = .{0})')
    @('  No ZIP found at {0} - nothing to verify. (Download MuMuManager-CLI-Menu-{1}.zip from the release page first, or correct the path.)', '  ZIP не найден по пути {0} - проверять нечего. (Сначала скачайте MuMuManager-CLI-Menu-{1}.zip со страницы релиза или исправьте путь.)')
    @('ZIP: OK ({0} files, sha256 match) - safe to install', 'ZIP: OK ({0} файл(ов), sha256 совпадает) - можно устанавливать')
    @('ZIP: FAILED - do not install from this archive', 'ZIP: ОШИБКА - не устанавливайте из этого архива')
    @('  Repair: nothing to repair (no recognized files requested).', '  Исправление: исправлять нечего (подходящие файлы не запрошены).')
    @('  Repair pinned to commit {0}', '  Исправление привязано к коммиту {0}')
    @('  Backup saved: backup\{0}', '  Резервная копия сохранена: backup\{0}')
    @('  Repairing {0}...', '  Исправляю {0}...')
    @('    api.github.com failed - retrying via cdn.jsdelivr.net mirror...', '    api.github.com не ответил - повтор через зеркало cdn.jsdelivr.net...')
    @('    hash OK ({0}...)', '    хеш OK ({0}...)')
    @('    hash unverified (expected fingerprint unavailable)', '    хеш не проверен (ожидаемый отпечаток недоступен)')
    @('    saved as mumu-menu.ps1.new (applied on next menu start)', '    сохранён как mumu-menu.ps1.new (применится при следующем запуске меню)')
    @('    {0} restored', '    {0} восстановлен')
    @('    Failed: {0}', '    Ошибка: {0}')
    @('  Repair finished with {0} failed file(s).', '  Исправление завершено с ошибкой в {0} файл(ах).')
    @('  Repair complete ({0} file(s) restored from {1}).', '  Исправление завершено ({0} файл(ов) восстановлено из {1}).')
    @('    UPDATE PLAN (dry-run - nothing was replaced)', '    ПЛАН ОБНОВЛЕНИЯ (пробный запуск - ничего не заменено)')
    @('  Action:    update {0} -> {1}', '  Действие:  обновить {0} -> {1}')
    @('  Target:    {0}', '  Папка:     {0}')
    @('  Files:     {0}', '  Файлы:     {0}')
    @('  Scope:     {0}', '  Объём:     {0}')
    @('  Disk:      {0}', '  Диск:      {0}')
    @('  Sources:   GitHub contents API (fallback: cdn.jsdelivr.net mirror, same pinned SHA); SHA-256 of every downloaded file is verified against that commit content', '  Источники: GitHub contents API (резерв: зеркало cdn.jsdelivr.net, тот же закреплённый SHA); SHA-256 каждого скачанного файла сверяется с содержимым того коммита')
    @('  Backup:    existing files would be copied to backup\<timestamp> (last 5 kept)', '  Копия:     существующие файлы будут скопированы в backup\<timestamp> (хранятся последние 5)')
    @('  .version:  would be set to {0} (only if every file is replaced and verified)', '  .version:  будет установлен в {0} (только если все файлы заменены и проверены)')
    @('  Lock:      a single-flight lock guards the run - parallel updaters wait or refuse', '  Блокировка: одна блокировка на запуск - параллельные обновления ждут или отказываются')
    @('  Journal:   one update-ok / update-fail event is appended to update-journal.log', '  Журнал:    событие update-ok / update-fail добавляется в update-journal.log')
    @('  API:       {0}', '  API:       {0}')
    @('  Preview only - select [U] Check for updates and confirm (y) to apply.', '  Только предпросмотр - выберите [U] Проверить обновления и подтвердите (y), чтобы применить.')
    @('no existing files (fresh install)', 'нет существующих файлов (чистая установка)')
    @('replaces {0} existing file(s), ~{1} KB touched', 'заменит {0} существующих файл(ов), ~{1} КБ затронуто')
    @('{0} MB free on {1}:', 'свободно {0} МБ на {1}:')
    @('authenticated (5000 req/hr)', 'с токеном (5000 запросов/ч)')
    @('unauthenticated - the check uses a few requests of the 60 req/hr budget', 'без токена - проверка тратит несколько запросов из 60 в час')
    @('Releases', 'Релизы')
    @('published GitHub releases for this menu | read-only', 'опубликованные релизы GitHub для этого меню | только чтение')
    @('Source: https://github.com/{0}/releases', 'Источник: https://github.com/{0}/releases')
    @('cannot list releases - {0}', 'не удалось получить список релизов - {0}')
    @('  (total: {0} release(s) - {1} stable, {2} pre-release)', '  (всего: {0} релиз(ов) - {1} стабильных, {2} предрелизов)')
    @('Stable', 'Стабильные')
    @('Pre-release', 'Предрелизы')
    @('Tag', 'Тег')
    @('Date', 'Дата')
    @('Author', 'Автор')
    @('Status', 'Статус')
    @('Files', 'Файлы')
    @('pre-release', 'предрелиз')
    @('stable', 'стабильный')
    @('What''s new', 'Что нового')
    @('  [0] Back', '  [0] Назад')
    @('Select', 'Выберите')
    @('Select backup to restore', 'Выберите копию для восстановления')
    @('{0} more line(s) - full notes: https://github.com/{1}/releases/tag/{2}', '{0} строк(и) ещё - полные заметки: https://github.com/{1}/releases/tag/{2}')
    @('=== Rollback from backup ===', '=== Откат из резервной копии ===')
    @('  No backup folders found - nothing to roll back to.', '  Резервные копии не найдены - откатываться не к чему.')
    @('  Backups are created automatically before every update (backup\YYYYMMDD_HHMMSS).', '  Копии создаются автоматически перед каждым обновлением (backup\YYYYMMDD_HHMMSS).')
    @('  Available backups (newest first):', '  Доступные копии (сначала новые):')
    @('  (incomplete - no mumu-menu.ps1)', '  (неполная - нет mumu-menu.ps1)')
    @('  [0] Cancel', '  [0] Отмена')
    @('  Cancelled.', '  Отменено.')
    @('  Invalid selection.', '  Неверный выбор.')
    @('  Cannot roll back: {0}', '  Нельзя откатить: {0}')
    @('  Will restore {0} file(s) from {1}:', '  Будет восстановлено файлов: {0} из {1}:')
    @('  Marker will be re-aligned to {0} (the restored content''s own scriptVer).', '  Маркер будет выровнен по {0} (собственный scriptVer восстановленного содержимого).')
    @('  The restored content claims no version - the marker will be left unchanged.', '  Восстановленное содержимое не указывает версию - маркер останется прежним.')
    @('  Note: the current (newer) files are not backed up by this operation.', '  Примечание: текущие (более новые) файлы эта операция не копирует.')
    @('Type ROLLBACK to confirm', 'Введите ROLLBACK для подтверждения')
    @('  Rollback complete. Restart the menu to run the restored version.', '  Откат завершён. Перезапустите меню для запуска восстановленной версии.')
    @('Rollback complete. Restart the menu to run the restored version.', 'Откат завершён. Перезапустите меню для запуска восстановленной версии.')
    @('Rollback failed - no usable backup found or restore error.', 'Откат не удался - нет подходящей копии или ошибка восстановления.')
    @('  Run [F] verify installation now? (y/N)', '  Запустить [F] проверку установки сейчас? (y/N)')
    @('  Rollback FAILED - see the journal for details.', '  ОТКАТ НЕ УДАЛСЯ - подробности в журнале.')
    @('Integrity OK: {0}', 'Целостность OK: {0}')
    @('Integrity FAILED: {0}', 'ЦЕЛОСТНОСТЬ НАРУШЕНА: {0}')
    @('  === Problem diagnostics ===', '  === Диагностика проблем ===')
    @('  [ERROR] {0}', '  [ОШИБКА] {0}')
    @('  [WARN ] {0}', '  [ПРЕДУПР] {0}')
    @('  [info ] {0}', '  [инфо  ] {0}')
    @('  No problems detected - install, lock, journal and MuMu environment are healthy.', '  Проблем не найдено - установка, блокировка, журнал и среда MuMu в порядке.')
    @('  Problems found: 0', '  Найдено проблем: 0')
    @('Status: healthy', 'Статус: всё в порядке')
    @('Problems found: {0} error(s), {1} warning(s)', 'Найдено проблем: {0} ошибок, {1} предупреждений')
    @(', {0} info', ', инфо: {0}')
    @('Problems found: {0} error(s), {1} warning(s) - details: [DIAG]', 'Найдено проблем: {0} ошибок, {1} предупреждений - подробности: [DIAG]')
    @('  {0} ({1} info note(s) - nothing to fix)', '  {0} ({1} инфо-заметок - исправлять нечего)')
    @('Problems found: {0} ({1} error(s), {2} warning(s), {3} info)', 'Найдено проблем: {0} ({1} ошибок, {2} предупреждений, {3} инфо)')
    @('  install: {0}', '  установка: {0}')
    @('  MuMu installations:', '  Установки MuMu:')
    @('state unknown', 'состояние неизвестно')
    @('unknown', 'неизвестно')
    @('  {0} {1} - {2}{3}, updater build {4}', '  {0} {1} - {2}{3}, сборка апдейтера {4}')
    @('      signer: {0}', '      подпись: {0}')
    @('  (* = the install this menu drives; switch with [IN])', '  (* = установка, которой управляет меню; переключение через [IN])')
    @('  Switch to {0} now? (y/N)', '  Переключиться на {0} сейчас? (y/N)')
    @('  Instance folders in vms not used by the active install:', '  Папки инстансов в vms, не используемые активной установкой:')
    @('old android {0} folder of live index {1}', 'старая папка android {0} для активного индекса {1}')
    @('index {0} is not listed by the manager', 'индекс {0} не указан менеджером')
    @('unrecognized folder name', 'нераспознанное имя папки')
    @('idx {0}', 'инд {0}')
    @('    {0}  {1}  {2}  {3:yyyy-MM-dd}  {4} MB  ({5})', '    {0}  {1}  {2}  {3:yyyy-MM-dd}  {4} МБ  ({5})')
    @('  Read-only scan - nothing was deleted; removing a folder is a manual decision.', '  Скан только для чтения - ничего не удалено; удаление папки - ручное решение.')
    @('  Every vms instance folder is in use by the active install. ({0})', '  Все папки инстансов в vms используются активной установкой. ({0})')
    @('  Orphan folder scan skipped: {0}', '  Скан забытых папок пропущен: {0}')
    @('  [auto-diag] {0}', '  [авто-диаг] {0}')
    @('  === MuMu doctor (read-only) ===', '  === MuMu doctor (только чтение) ===')
    @('  MuMuManager.exe : OK ({0})', '  MuMuManager.exe : OK ({0})')
    @('  MuMuManager.exe : MISSING ({0})', '  MuMuManager.exe : ОТСУТСТВУЕТ ({0})')
    @('    -> run [IN] to choose the active MuMu installation.', '    -> выберите [IN] активную установку MuMu.')
    @('  Active install   : {0}', '  Активная среда  : {0}')
    @('  Active install   : none', '  Активная среда  : нет')
    @('  Active install   : error ({0})', '  Активная среда  : ошибка ({0})')
    @('  GPU driver       : error ({0})', '  Драйвер GPU     : ошибка ({0})')
    @('  GPU adapter      : {0} (driver {1}, status {2})', '  Видеоадаптер    : {0} (драйвер {1}, статус {2})')
    @('  TDR events       : read error', '  События TDR     : ошибка чтения')
    @('  TDR events       : none in last {0} days', '  События TDR     : нет за последние {0} дн.')
    @('  TDR events       : {0} in last {1} days (GPU restarts)', '  События TDR     : {0} за последние {1} дн. (перезапуски GPU)')
    @('    -> update the GPU driver; repeated TDRs cause CEF crashes.', '    -> обновите драйвер GPU; повторные TDR вызывают падения CEF.')
    @('  adb              : {0}', '  adb             : {0}')
    @('  adb              : not on PATH (optional)', '  adb             : нет в PATH (необязательно)')
    @('  Overall: OK', '  Итог: OK')
    @('  Overall: issues found (see above)', '  Итог: найдены проблемы (см. выше)')
    @('  === CEF window crash report ===', '  === Отчёт о падении окна CEF ===')
    @('  Read-only: logs and the event log are only read.', '  Только чтение: логи и журнал событий не изменяются.')
    @('  cef-crash-files folder not found under any MuMu install.', '  Папка cef-crash-files не найдена ни в одной установке MuMu.')
    @('  MuMu writes these logs only after the main window has started.', '  MuMu пишет эти логи только после запуска главного окна.')
    @('  Folder: {0} ({1} log(s))', '  Папка: {0} ({1} лог(ов))')
    @('    no log files', '    файлов логов нет')
    @('    {0}: cannot read ({1})', '    {0}: не читается ({1})')
    @('    [CRASH] {0}  (written {1})', '    [ПАДЕНИЕ] {0}  (записан {1})')
    @(', last launch {0}', ', последний запуск {0}')
    @('    [ok]    {0}  (written {1}) - normal GPU restart x{2}{3}, no crash markers', '    [ok]    {0}  (записан {1}) - обычный перезапуск GPU x{2}{3}, признаков падения нет')
    @('    ... {0} older log(s) not shown', '    ... ещё {0} старых лог(ов) не показано')
    @('  Verdict: {0} log(s) with a real GPU/CEF crash, {1} log(s) with only the normal restart.', '  Итог: {0} лог(ов) с реальным падением GPU/CEF, {1} лог(ов) только с обычным перезапуском.')
    @('  A crash has "GPU process exited unexpectedly"; a normal restart does not.', '  При падении есть "GPU process exited unexpectedly"; при обычном перезапуске его нет.')
    @('  Verdict: no real CEF GPU crash in {0} log(s); normal restart only.', '  Итог: реальных падений CEF GPU нет в {0} лог(ах); только обычный перезапуск.')
    @('  Normal restart: "GPU process launched" about 2 min after start, no error lines.', '  Обычный перезапуск: "GPU process launched" примерно через 2 мин после старта, без строк ошибок.')
    @('  === GPU driver health ===', '  === Состояние драйвера GPU ===')
    @('  No video adapter data{0}.', '  Нет данных о видеоадаптере{0}.')
    @('  {0}: driver {1}{2}, status {3}, problem code {4}', '  {0}: драйвер {1}{2}, статус {3}, код проблемы {4}')
    @('  TDR events (Display 4101/4102, last {0} day(s)): none in the System log', '  События TDR (Display 4101/4102, за {0} дн.): в журнале System нет')
    @('  TDR events (Display 4101/4102, last {0} day(s)): {1}', '  События TDR (Display 4101/4102, за {0} дн.): {1}')
    @('  A TDR event means the driver reset the GPU. Check the NVIDIA driver.', '  Событие TDR значит, что драйвер сбросил GPU. Проверьте драйвер NVIDIA.')
    @('  TDR events: could not read the System log{0}', '  События TDR: не удалось прочитать журнал System{0}')
    @('=== MuMu Diagnose ===', '=== Диагностика MuMu ===')
    @('Platform: {0} ({1})', 'Платформа: {0} ({1})')
    @('Platform: {0}', 'Платформа: {0}')
    @('MuMu directory: {0}', 'Папка MuMu: {0}')
    @('CLI path: {0}', 'Путь к CLI: {0}')
    @('adb: {0}', 'adb: {0}')
    @('not found', 'не найден')
    @('Version: {0}', 'Версия: {0}')
    @('Instances and ports:', 'Инстансы и порты:')
    @('  (no instances reported)', '  (инстансов не обнаружено)')
    @('  [{0}] {1} - {2}, adb port {3}', '  [{0}] {1} - {2}, порт adb {3}')
    @('ADB devices:', 'Устройства ADB:')
    @('  adb not found', '  adb не найден')
    @('  failed: {0}', '  ошибка: {0}')
    @('  === Install status ===', '  === Статус установки ===')
    @('  ETag cache:                {0}', '  Кэш ETag:                  {0}')
    @('from session cache, age {0} min (re-check on next menu restart or marker change)', 'из кэша сессии, возраст {0} мин (перепроверка при следующем запуске меню или смене маркера)')
    @('unknown (no network in fast mode; press d for full check)', 'неизвестно (в быстром режиме нет сети; нажмите d для полной проверки)')
    @('  Script version:            {0}', '  Версия скрипта:            {0}')
    @('  Local marker:              {0}', '  Локальный маркер:          {0}')
    @('none yet', 'ещё нет')
    @('  Latest release:            {0}', '  Последний релиз:           {0}')
    @('marker matches the latest release', 'маркер совпадает с последним релизом')
    @('not compared (fast mode - no network)', 'не сравнивалось (быстрый режим - нет сети)')
    @('  Version state:             {0}', '  Состояние версии:          {0}')
    @('  Drift check:               {0}{1}', '  Проверка дрейфа:           {0}{1}')
    @('  Last ZIP verification:     {0}', '  Последняя проверка ZIP:    {0}')
    @('  Journal:                   {0} event(s), {1} error(s), last at {2}', '  Журнал:                    событий: {0}, ошибок: {1}, последнее в {2}')
    @('n/a', 'н/д')
    @('  Journal:                   none yet - no updates performed', '  Журнал:                    пусто - обновлений ещё не было')
    @('  Press d in the menu for a full drift check (network).', '  Нажмите d в меню для полной проверки дрейфа (нужна сеть).')
    @('  {0}: {1} (build {2})', '  {0}: {1} (сборка {2})')
    @('  Choice pinned in {0}', '  Выбор закреплён в {0}')
    @('  Could not pin the choice (.mumu-install) - it lasts for this session only.', '  Не удалось закрепить выбор (.mumu-install) - он действует только в этой сессии.')
    @('  Active install: {0}', '  Активная установка: {0}')
    @('  MuMu {0}, {1} instance(s) visible to this menu.', '  MuMu {0}, инстансов видно меню: {1}.')
    @('  WARNING: MuMu {0} is older than the required {1} - some commands will fail.', '  ВНИМАНИЕ: MuMu {0} старше требуемой {1} - часть команд не сработает.')
    @('  This MuMuManager.exe did not answer - switching anyway, but most commands will fail.', '  Этот MuMuManager.exe не ответил - переключаю всё равно, но большинство команд не сработает.')
    @('  No restart needed: every menu command uses this install from now on.', '  Перезапуск не нужен: все команды меню теперь используют эту установку.')
    @('=== MuMu installations ===', '=== Установки MuMu ===')
    @('  No MuMu installation found (no MuMuManager.exe in any known location).', '  Установка MuMu не найдена (MuMuManager.exe нет ни в одном известном месте).')
    @('  [{0}] {1} MuMu {2} - {3} instance(s), build {4}', '  [{0}] {1} MuMu {2} - инстансов: {3}, сборка {4}')
    @('       device shell: {0}', '       оболочка устройства: {0}')
    @('  Active install number (1-{0}, Enter=back)', '  Номер активной установки (1-{0}, Enter=назад)')
    @('  ''{0}'' is not an install number (1-{1}).', '  ''{0}'' - не номер установки (1-{1}).')
    @('  That install is already active.', '  Эта установка уже активна.')
    @('WARNING: MuMu version {0} is too old!', 'ВНИМАНИЕ: версия MuMu {0} слишком старая!')
    @('Minimum required: {0}', 'Минимально требуется: {0}')
    @('Some commands may not work. Please update MuMu.', 'Некоторые команды могут не работать. Обновите MuMu.')
    @('Press any key to continue to the menu...', 'Нажмите любую клавишу для перехода в меню...')
    @('Could not check MuMu version', 'Не удалось проверить версию MuMu')
    @('Press any key to run the startup update check and Version info (or skip) ...', 'Нажмите любую клавишу для стартовой проверки обновлений и сведений о версии (или пропустите) ...')
    @('Update check skipped: api.github.com is unreachable.', 'Проверка обновлений пропущена: api.github.com недоступен.')
    @('  Applied pending update from .new file', '  Применено отложенное обновление из файла .new')
    @('  Applied pending updater update from .new file', '  Применено отложенное обновление апдейтера из файла .new')
    @('  Update journal is empty - no updates have been performed yet.', '  Журнал обновлений пуст - обновлений ещё не было.')
    @('  Expected file: {0}', '  Ожидаемый файл: {0}')
    @('  Update journal is empty.', '  Журнал обновлений пуст.')
    @('  [1] Last 20 events (default)', '  [1] Последние 20 событий (по умолчанию)')
    @('  [2] Full journal', '  [2] Весь журнал')
    @('  [3] Errors and partial failures only', '  [3] Только ошибки и частичные сбои')
    @('  [4] Open journal file in notepad', '  [4] Открыть файл журнала в блокноте')
    @('  [5] Export journal (MD / CSV / JSON)', '  [5] Экспортировать журнал (MD / CSV / JSON)')
    @('  Cannot open notepad: {0}', '  Не удалось открыть блокнот: {0}')
    @('  No errors recorded - all {0} journal events are successes or skips (update-ok / version-fix / updater-refresh / self-apply / update-skipped).', '  Ошибок нет - все события журнала ({0}) успешны или пропущены (update-ok / version-fix / updater-refresh / self-apply / update-skipped).')
    @('  No matching entries.', '  Подходящих записей нет.')
    @('  === Update journal ({0} of {1} events) ===', '  === Журнал обновлений ({0} из {1} событий) ===')
    @('  file: {0}', '  файл: {0}')
    @('journal file not found', 'файл журнала не найден')
    @('journal is empty', 'журнал пуст')
    @('nothing to export for this range', 'нечего экспортировать для этого диапазона')
    @('unknown format: {0}', 'неизвестный формат: {0}')
    @('export failed: {0}', 'ошибка экспорта: {0}')
    @('  Range:', '  Диапазон:')
    @('  Format:', '  Формат:')
    @('  [1] Markdown (ready for issues)', '  [1] Markdown (готов для issue)')
    @('  [2] CSV', '  [2] CSV')
    @('  [3] JSON', '  [3] JSON')
    @('  Output path (Enter = {0})', '  Путь файла (Enter = {0})')
    @('  Exported {0} event(s) -> {1}', '  Экспортировано событий: {0} -> {1}')
    @('MuMu emulator update check (read-only)', 'Проверка обновлений эмулятора MuMu (только чтение)')
    @('Source', 'Источник')
    @('Installed', 'Установлена')
    @('Min', 'Минимум')
    @('Latest', 'Последняя')
    @('Manual', 'Вручную')
    @('Compare', 'Сравнение')
    @('Hint', 'Подсказка')
    @('{0} (not parseable as a version)', '{0} (не удалось разобрать как версию)')
    @('unknown (MuMuManager.exe not reachable)', 'неизвестно (MuMuManager.exe недоступен)')
    @('cannot check (offline or page layout changed)', 'проверить нельзя (нет сети или страница изменилась)')
    @('installed version unknown', 'установленная версия неизвестна')
    @('upgrade through the built-in MuMu updater (Settings -> About -> Check for updates)', 'обновите через встроенный апдейтер MuMu (Настройки -> О программе -> Проверить обновления)')
    @('installed ahead of the public release', 'установленная версия новее публичного релиза')
    @('local/beta build, or a different release channel than the global page', 'локальная/beta-сборка или другой канал релизов, чем на глобальной странице')
    @('up to date', 'актуально')
    @('Version info', 'Сведения о версии')
    @('menu version | MuMu version | token status | OS', 'версия меню | версия MuMu | токен | ОС')
    @('Type', 'Тип')
    @('Script', 'Скрипт')
    @('Remote', 'Удалённо')
    @('RemoteUrl', 'URL релиза')
    @('rate limit exceeded - cannot check now', 'превышен лимит - проверить сейчас нельзя')
    @('token quota exhausted; add one via [K]', 'квота токена исчерпана; добавьте через [K]')
    @('cannot check', 'проверить нельзя')
    @('menu', 'меню')
    @('EXE versions', 'Версии EXE')
    @('Update page', 'Страница обновлений')
    @('OS', 'ОС')
    @('Arch', 'Арх.')
    @('Repo', 'Репозиторий')
    @('GitHub token', 'Токен GitHub')
    @('{0} (stored)', '{0} (сохранён)')
    @('not configured (add one with [K])', 'не задан (добавьте через [K])')
    @('Instances', 'Инстансы')
    @('{0} ({1} running)', '{0} ({1} запущено)')
    @('ADB devices: {0}', 'Устройства ADB: {0}')
    @('ADB: not found', 'ADB: не найден')
    @('Disk C: {0}GB free / {1}GB ({2}%)', 'Диск C: свободно {0} ГБ / {1} ГБ ({2}%)')
    @('Certificate: valid ({0}, expires in {1} days)', 'Сертификат: действителен ({0}, истекает через {1} дн.)')
    @('Certificate: not created ([CRT] to create)', 'Сертификат: не создан ([CRT] для создания)')
    @('Update plan (dry-run)...', 'План обновления (тестовый прогон)...')
    @('Checking for updates...', 'Проверка обновлений...')
    @('Update check (read-only)...', 'Проверка обновлений (только чтение)...')
    @('  No releases found on remote', '  Релизы на удалённом сервере не найдены')
    @('  GitHub API rate limit exceeded.', '  Превышен лимит GitHub API.')
    @('  Without a token the limit is 60 requests/hour per IP.', '  Без токена лимит 60 запросов/час с IP.')
    @('  Add a token: menu [K] Update GitHub token (stored DPAPI-encrypted).', '  Добавьте токен: меню [K] Обновить токен GitHub (хранится зашифрованным DPAPI).')
    @('  Token quota (5000/hour) exhausted or invalid - re-save via [K].', '  Квота токена (5000/час) исчерпана или токен невалиден - сохраните заново через [K].')
    @('  Repairing: downloading the release file set (hash-verified).', '  Восстановление: скачиваю набор файлов релиза (проверка по хешу).')
    @('  Plan: nothing to do. [F] re-verifies the local files against the tag.', '  План: делать нечего. [F] повторно проверяет локальные файлы по тегу.')
    @('  (.version marker healed to match the already-present content; see [J])', '  (маркер .version восстановлен по уже имеющемуся содержимому; см. [J])')
    @('  Nothing was downloaded. Select [U] Check for updates', '  Ничего не скачано. Выберите [U] Проверить обновления')
    @('  in the menu to review and install it manually.', '  в меню для просмотра и ручной установки.')
    @('  Expected SHA-256 (pinned release commit):', '  Ожидаемый SHA-256 (закреплённый коммит релиза):')
    @('  Status:     Pre-release', '  Статус:     Пре-релиз')
    @('    RELEASES', '    РЕЛИЗЫ')
    @('    ... (more in GitHub releases)', '    ... (ещё в релизах GitHub)')
    @('    TAGS', '    ТЕГИ')
    @('  --- Release notes ---', '  --- Примечания к релизу ---')
    @('  ... (more in GitHub releases)', '  ... (ещё в релизах GitHub)')
    @('  Not enough disk space for update!', '  Недостаточно места на диске для обновления!')
    @('  Skipped.', '  Пропущено.')
    @('    mirror refused this file - retrying via raw.githubusercontent.com...', '    зеркало отклонило файл - повтор через raw.githubusercontent.com...')
    @('    anonymous download failed - retrying with the saved token...', '    анонимное скачивание не удалось - повтор с сохранённым токеном...')
    @('    GitHub API rate limit (60/hr anonymous) - the next file goes to the CDN mirror.', '    лимит GitHub API (60/час анонимно) - следующий файл пойдёт через CDN-зеркало.')
    @('  Verifying downloaded files:', '  Проверка скачанных файлов:')
    @('  The version marker was NOT advanced. Check the network and the [K] token, or reinstall from the release ZIP.', '  Маркер версии НЕ сдвинут. Проверьте сеть и токен [K] или переустановите из ZIP релиза.')
    @('Update complete!', 'Обновление завершено!')
    @('Update finished with errors - see the journal above.', 'Обновление завершено с ошибками - см. журнал выше.')
    @('Update complete. Recent journal entries:', 'Обновление завершено. Последние записи журнала:')
    @('Restart the menu to use the new version.', 'Перезапустите меню, чтобы использовать новую версию.')
    @('Continuing without restart. Restart later to use the new version.', 'Продолжаю без перезапуска. Перезапустите позже для использования новой версии.')
    @('  Private repo detected. Run the menu and select', '  Обнаружен приватный репозиторий. Запустите меню и выберите')
    @('  [K] Update GitHub token (stored DPAPI-encrypted).', '  [K] Обновить токен GitHub (хранится зашифрованным DPAPI).')
    @('  Repository or file not found.', '  Репозиторий или файл не найден.')
    @('  Without a token the limit is 60 requests/hour per IP - shared networks exhaust it fast.', '  Без токена лимит 60 запросов/час с IP - общие сети быстро его исчерпывают.')
    @('  Fix: [K] Update GitHub token (stored DPAPI-encrypted), or wait for the hourly reset.', '  Исправление: [K] Обновить токен GitHub (хранится зашифрованным DPAPI) или дождаться сброса лимита.')
    @('  The token quota (5000/hour) is exhausted or the token is invalid - re-save via [K].', '  Квота токена (5000/час) исчерпана или токен невалиден - сохраните заново через [K].')
    @('  Update available!', '  Доступно обновление!')
    @('  Local version is newer than remote', '  Локальная версия новее удалённой')
    @('    RELEASE  $tag', '    РЕЛИЗ  $tag')
    @('  Up to date ($tag).', '  Актуально ($tag).')
    @('  Up to date ($tag)', '  Актуально ($tag)')
    @('  Cleaned old backup: {0}', '  Удалена старая резервная копия: {0}')
    @('  GitHub API: {0}', '  GitHub API: {0}')
    @('  Update check failed: {0}', '  Проверка обновлений не удалась: {0}')
    @('  Version marker says {0}, but {1} file(s) are missing: {2}', '  Маркер версии: {0}, но отсутствуют файлы ({1}): {2}')
    @('  Up to date ({0}).', '  Актуально ({0}).')
    @('  Up to date ({0})', '  Актуально ({0})')
    @('  Version gap: {0} release(s) behind ({1} -> {2})', '  Отставание на {0} релиз(ов): {1} -> {2}')
    @('  Tag pinned to commit {0} - stale-CDN reads impossible', '  Тег закреплён на коммит {0} - чтение устаревшего CDN невозможно')
    @('  Tag:        {0}', '  Тег:        {0}')
    @('  Branch:     {0}', '  Ветка:     {0}')
    @('  Author:     {0}', '  Автор:     {0}')
    @('  Published:  {0}', '  Опубликовано:  {0}')
    @('  URL:        {0}', '  URL:        {0}')
    @('  Assets:     {0} file(s)', '  Файлы:     {0} шт.')
    @('  Current:    {0}', '  Текущая:    {0}')
    @('  New:        {0}', '  Новая:        {0}')
    @('    Attempt {0} failed, retrying in {1}s...', '    Попытка {0} не удалась, повтор через {1} с...')
    @('  Downloading {0} ({1}/{2})...', '  Скачивание {0} ({1}/{2})...')
    @('    {0} saved as .new ({1}) (will apply on restart)', '    {0} сохранён как .new ({1}) (применится при перезапуске)')
    @('    {0} OK ({1})', '    {0} OK ({1})')
    @('    {0,-22} MISSING after download', '    {0,-22} ОТСУТСТВУЕТ после скачивания')
    @('    {0,-22} hash OK', '    {0,-22} хеш OK')
    @('    {0,-22} HASH MISMATCH (expected {1}..., got {2}...)', '    {0,-22} НЕСОВПАДЕНИЕ ХЕША (ожидался {1}..., получен {2}...)')
    @('Update finished with {0} failed file(s). Restore from backup if needed.', 'Обновление завершено: не удалось {0} файл(ов). Восстановите из резервной копии при необходимости.')
    @('Repair failed - {0} file(s) are still missing: {1}', 'Восстановление не удалось - всё ещё отсутствуют файлы: {0} шт.: {1}')
    @('  Integrity check OK: {0}', '  Проверка целостности OK: {0}')
    @('  Integrity check FAILED: {0}', '  Проверка целостности ПРОВАЛЕНА: {0}')
    @('  Auto-rollback succeeded: restored from {0}.', '  Автооткат выполнен: восстановлено из {0}.')
    @('  Auto-rollback skipped: {0}.', '  Автооткат пропущен: {0}.')
    @('Repaired {0} missing file(s), {1} downloaded, up to date ({2})', 'Восстановлено отсутствующих файлов: {0}, скачано: {1}, актуально ({2})')
    @('Spoof state backed up to {0}', 'Состояние подмены сохранено в {0}')
    @('Backup not found: {0}', 'Резервная копия не найдена: {0}')
    @('No spoof-state backups found.', 'Резервные копии состояния подмены не найдены.')
    @('Spoof-state backups:', 'Резервные копии состояния подмены:')
    @('Invalid selection.', 'Неверный выбор.')
    @('Previous state saved to {0}', 'Предыдущее состояние сохранено в {0}')
    @('  [{0}] ADB offline - skipping SIM auto-apply', '  [{0}] ADB офлайн - автоприменение SIM пропущено')
    @('  [{0}] SIM auto-applied: {1} ({2})', '  [{0}] SIM применён автоматически: {1} ({2})')
    @('  [{0}] SIM auto-apply failed: {1}', '  [{0}] автоприменение SIM не удалось: {1}')
    @('Instance data folder:', 'Папка данных инстанса:')
    @('  Not found under {0}', '  Не найдено в {0}')
    @('Folder not found: {0}', 'Папка не найдена: {0}')
    @('WARNING: instance is running. Backup may be inconsistent.', 'ВНИМАНИЕ: инстанс запущен. Резервная копия может быть неконсистентной.')
    @('Instance did not stop in time. Backup cancelled.', 'Инстанс не остановился вовремя. Резервная копия отменена.')
    @('Backing up to {0} ...', 'Резервное копирование в {0} ...')
    @('Backup FAILED (robocopy exit code {0})', 'Резервная копия НЕ УДАЛАСЬ (код robocopy {0})')
    @('Location: {0}', 'Расположение: {0}')
    @('Archiving (this may take a while)...', 'Архивирование (может занять время)...')
    @('Archiving FAILED: {0}', 'Архивирование НЕ УДАЛОСЬ: {0}')
    @('Archiving failed. Uncompressed folder copy kept.', 'Архивирование не удалось. Сохранена несжатая копия папки.')
    @('Archive: {0}', 'Архив: {0}')
    @('Folder removed, archive kept.', 'Папка удалена, архив сохранён.')
    @('  Instance FPS overview:', '  Обзор FPS инстансов:')
    @('  Instance #{0} directory not found under {1}', '  Каталог инстанса #{0} не найден в {1}')
    @('  customer_config.json not found at {0}', '  customer_config.json не найден по пути {0}')
    @('  Failed to read config: {0}', '  Не удалось прочитать конфиг: {0}')
    @('  Current FPS: {0}', '  Текущий FPS: {0}')
    @('  FPS is already {0} - nothing to change.', '  FPS уже равен {0} - менять нечего.')
    @('  Set desired_framerate = {0} in customer_config.json', '  Установлено desired_framerate = {0} в customer_config.json')
    @('  Failed to write config: {0}', '  Не удалось записать конфиг: {0}')
    @('  WARNING: player reverted FPS to {0} (instance may be running).', '  ВНИМАНИЕ: плеер откатил FPS до {0} (инстанс может быть запущен).')
    @('  Stop the instance, change FPS, then launch again.', '  Остановите инстанс, измените FPS, затем запустите снова.')
    @('  FPS changed: {0} -> {1}', '  FPS изменён: {0} -> {1}')
    @('  Change takes effect on next emulator start.', '  Изменение вступит в силу при следующем запуске эмулятора.')
    @('  Instance restarted. FPS = {0} will be active after boot.', '  Инстанс перезапущен. FPS = {0} будет активен после загрузки.')
    @('  Restart manually for FPS to take effect.', '  Перезапустите вручную, чтобы FPS вступил в силу.')
    @('  Android is not running - start the instance first ([2]).', '  Android не запущен - сначала запустите инстанс ([2]).')
    @('  Instance {0}: virtual environment = user {1}, {2}', '  Инстанс {0}: виртуальное окружение = пользователь {1}, {2}')
    @('  Already running.', '  Уже запущено.')
    @('  Starting user {0}...', '  Запуск пользователя {0}...')
    @('  Virtual environment ENABLED (user {0} running).', '  Виртуальное окружение ВКЛЮЧЕНО (пользователь {0} запущен).')
    @('  Failed to start user {0} (state did not change).', '  Не удалось запустить пользователя {0} (состояние не изменилось).')
    @('  Already stopped.', '  Уже остановлено.')
    @('  Stopping user {0}...', '  Остановка пользователя {0}...')
    @('  Failed to stop user {0} (still running).', '  Не удалось остановить пользователя {0} (всё ещё запущен).')
    @('  Virtual environment DISABLED (user {0} stopped, data kept).', '  Виртуальное окружение ВЫКЛЮЧЕНО (пользователь {0} остановлен, данные сохранены).')
    @('  This deletes Android user {0} and ALL apps/data inside it.', '  Это удалит пользователя Android {0} и ВСЕ приложения/данные внутри него.')
    @('  Virtual environment removed.', '  Виртуальное окружение удалено.')
    @('  Failed: {0}', '  Не удалось: {0}')
    @('  Instance {0}: no virtual environment (only the owner user).', '  Инстанс {0}: нет виртуального окружения (только владелец).')
    @('  Virtual environment created (user {0}, stopped).', '  Виртуальное окружение создано (пользователь {0}, остановлен).')
    @('  Created but not started: {0}', '  Создано, но не запущено: {0}')
    @('  Creation failed: {0}', '  Создание не удалось: {0}')
    @('    ✗ Setting failed: {0}', '    ✗ Не удалось применить: {0}')
    @('    ✓ Verified: root is now {0} {1}', '    ✓ Проверено: root теперь {0} {1}')
    @('      CLI wrote ''{0}'', but player kept ''{1}''', '      CLI записал ''{0}'', но плеер оставил ''{1}''')
    @('Checking Play certification state on instance {0}...', 'Проверка сертификации Play на инстансе {0}...')
    @('    Brand / model : {0} / {1}', '    Бренд / модель : {0} / {1}')
    @('    Android       : {0}', '    Android       : {0}')
    @('    Build ID      : {0}', '    ID сборки      : {0}')
    @('    Fingerprint   : {0}', '    Отпечаток     : {0}')
    @('    Build type    : {0} / tags {1}', '    Тип сборки    : {0} / теги {1}')
    @('    Security patch: {0}', '    Патч безопасности: {0}')
    @('    Google packages (GSF+GMS+Store): {0}', '    Пакеты Google (GSF+GMS+Store): {0}')
    @('    Guest date    : {0}', '    Дата гостя    : {0}')
    @('Checking SIM properties on instance {0}...', 'Проверка свойств SIM на инстансе {0}...')
    @('  Error: {0}', '  Ошибка: {0}')
    @('  {0}', '  {0}')
    @('    {0} = {1}', '    {0} = {1}')
    @('    {0} = (not set)', '    {0} = (не задано)')
    @('  │  Operator:  {0}', '  │  Оператор:  {0}')
    @('  │  MCC/MNC:   {0}', '  │  MCC/MNC:   {0}')
    @('  │  Persist:   {0}', '  │  Persist:   {0}')
    @('  │  Tracing:   {0}', '  │  Tracing:   {0}')
    @('  │  Consistent: {0}', '  │  Согласованность: {0}')
    @('SIM config for instance {0} cleared.', 'Конфиг SIM для инстанса {0} очищен.')
    @('  Instance {0} is not running ({1}). Start it first.', '  Инстанс {0} не запущен ({1}). Сначала запустите его.')
    @('  Applying {0} ({1}{2}) to instance {3}...', '  Применение {0} ({1}{2}) к инстансу {3}...')
    @('  Current: {0} (MCC={1} MNC={2} CC={3})', '  Текущее: {0} (MCC={1} MNC={2} CC={3})')
    @('  Config for instance {0} updated.', '  Конфиг для инстанса {0} обновлён.')
    @('  Checking instance {0} (expected: {1})...', '  Проверка инстанса {0} (ожидается: {1})...')
    @('  MATCH: {0} = {1}', '  СОВПАДЕНИЕ: {0} = {1}')
    @('  MISMATCH: gsm.sim={0}, persist.mumu={1}, expected={2}', '  НЕСОВПАДЕНИЕ: gsm.sim={0}, persist.mumu={1}, ожидается={2}')
    @('  Verify failed: {0}', '  Ошибка проверки: {0}')
    @('  No presets matching ''{0}''', '  Нет пресетов, совпадающих с ''{0}''')
    @('  Found {0} preset(s):', '  Найдено пресетов: {0}')
    @('Setting SIM to {0} ({1}, {2})...', 'Установка SIM в {0} ({1}, {2})...')
    @('  Set debug.tracing.mcc={0} mnc={1}', '  Установлено debug.tracing.mcc={0} mnc={1}')
    @('SIM set to {0} ({1}, {2}).', 'SIM установлен в {0} ({1}, {2}).')
    @('  Saved for auto-apply on next boot (instance {0}).', '  Сохранено для автоприменения при следующей загрузке (инстанс {0}).')
    @('Failed: {0}', 'Не удалось: {0}')
    @('  │  Operator:  {0}', '  │  Оператор:  {0}')
    @('  │  MCC/MNC:   {0}/{1} ({2})', '  │  MCC/MNC:   {0}/{1} ({2})')
    @('  │  Country:   {0}', '  │  Страна:   {0}')
    @('  │  Instance:  {0}', '  │  Инстанс:  {0}')
    @('  gsm.sim.operator.numeric = {0}', '  gsm.sim.operator.numeric = {0}')
    @('  persist.mumu.mccmnc      = {0}', '  persist.mumu.mccmnc      = {0}')
    @('  [{0}] {1} -> {2},{3} {4}x{5}', '  [{0}] {1} -> {2},{3} {4}x{5}')
    @('[{0}] {1} - the window refused the new geometry', '[{0}] {1} - окно отклонило новые размеры')
    @('Arranged {0} window(s) in a {1} x {2} grid, {3}.', 'Размещено окон: {0} в сетке {1} x {2}, {3}.')
    @('No player window for instance(s) {0} - use [W] to show every window.', 'Нет окна плеера для инстанса(ов) {0} - используйте [W] для показа всех окон.')
    @('Win32 window helpers are unavailable: {0}', 'Помощники окон Win32 недоступны: {0}')
    @('ADB shell:', 'Оболочка ADB:')
    @('Cancelled - no command given.', 'Отменено - команда не введена.')
    @('ADB file transfer:', 'Передача файлов ADB:')
    @('Mode', 'Режим')
    @('File not found.', 'Файл не найден.')
    @('File pushed.', 'Файл отправлен.')
    @('Push failed: {0}', 'Отправка не удалась: {0}')
    @('Pulling {0}...', 'Получение {0}...')
    @('Saved to: {0}', 'Сохранено в: {0}')
    @('Pull failed: {0}', 'Получение не удалось: {0}')
    @('Listing {0}...', 'Список {0}...')
    @('ADB screen capture:', 'Снимок экрана ADB:')
    @('Taking screenshot...', 'Создание снимка...')
    @('Saved: {0} ({1})', 'Сохранено: {0} ({1})')
    @('Recording screen for {0}s... (Ctrl+C to stop early)', 'Запись экрана {0} с... (Ctrl+C для ранней остановки)')
    @('ADB interactive shell:', 'Интерактивная оболочка ADB:')
    @('Type commands directly - "exit" returns to the menu.', 'Введите команды напрямую - "exit" возвращает в меню.')
    @('Shell closed.', 'Оболочка закрыта.')
    @('  === Arbitrary ADB shell - confirmation required ===', '  === Произвольная оболочка ADB - требуется подтверждение ===')
    @('  Commands are executed inside YOUR OWN local emulator VM', '  Команды выполняются внутри ВАШЕЙ локальной ВМ эмулятора')
    @('  (isolated Android device). They cannot affect the host OS.', '  (изолированное Android-устройство). Они не могут повлиять на хост-ОС.')
    @('  Destructive shell commands may erase data inside that VM.', '  Разрушительные команды оболочки могут удалить данные внутри этой ВМ.')
    @('  Type OK or yes to continue (anything else cancels)', '  Введите OK или yes для продолжения (иначе отмена)')
    @('  Cancelled (consent not given).', '  Отменено (согласие не дано).')
    @('     ? Instance: ', '     ? Инстанс: ')
    @('STARTING ?', 'ЗАПУСК ?')
    @('       Player is up, Android is still booting - logcat begins once it finishes.', '       Плеер запущен, Android ещё загружается - logcat начнётся после завершения.')
    @('       logcat needs a booted Android; static files still work and it can be started from here.', '       logcat требует загруженного Android; статические файлы работают, запуск возможен отсюда.')
    @('     ? Instance is starting - waiting for Android to finish booting.', '     ? Инстанс запускается - ожидание завершения загрузки Android.')
    @('       Static log files [1] still work; launch it from the main menu with [2] Launch.', '       Статические лог-файлы [1] работают; запустите из главного меню через [2] Запуск.')
    @('     Starting emulator...', '     Запуск эмулятора...')
    @('     ? Android did not finish booting - logcat needs a booted Android.', '     ? Android не завершил загрузку - logcat требует загруженного Android.')
    @('       Static log files [1] still work; run [G] again once it shows RUNNING.', '       Статические лог-файлы [1] работают; запустите [G] снова, когда покажет RUNNING.')
    @('No log files found.', 'Лог-файлы не найдены.')
    @('     Opened in notepad.', '     Открыто в блокноте.')
    @('     ? adb bridge is not ready - logcat would stream nothing.', '     ? ADB-мост не готов - logcat ничего не передаст.')
    @('       The player is started but its Android adb service does not answer, so', '       Плеер запущен, но служба adb Android не отвечает, поэтому')
    @('       both snapshot and live logcat return empty output with exit code 0.', '       и снимок, и live logcat возвращают пустой вывод с кодом 0.')
    @('       Fix: let the instance finish booting, or restart it ([3] shutdown, then', '       Исправление: дайте инстансу завершить загрузку или перезапустите его ([3] выключение, затем')
    @('       [2] launch) and re-open [G]. Verify with:', '       [2] запуск) и снова откройте [G]. Проверьте с помощью:')
    @('       A working bridge answers errcode 0; -202 means the VM is not ready.', '       Рабочий мост отвечает errcode 0; -202 значит ВМ не готова.')
    @('       The manager sh transport failed too, so the guest shell is unreachable.', '       Транспорт sh менеджера тоже не сработал, гостевая оболочка недоступна.')
    @('Actions:', 'Действия:')
    @('Logcat filter:', 'Фильтр logcat:')
    @('   [1] All (no filter)', '   [1] Все (без фильтра)')
    @('   [2] Errors only (E)', '   [2] Только ошибки (E)')
    @('   [3] Warnings + Errors (W)', '   [3] Предупреждения + ошибки (W)')
    @('   [4] Custom tag (e.g. ActivityManager)', '   [4] Пользовательский тег (напр. ActivityManager)')
    @('   [5] Quiet - hide known noise (Play Store, vsync, GC)', '   [5] Тихий - скрыть известный шум (Play Store, vsync, GC)')
    @('   [6] Search - substring in messages, matches highlighted', '   [6] Поиск - подстрока в сообщениях, совпадения подсвечиваются')
    @('Empty search - using no filter.', 'Пустой поиск - фильтр не применяется.')
    @('Empty output - the adb bridge is not answering (verify: MuMuManager.exe adb --vmindex N --cmd connect) or nothing matches the filter.', 'Пустой вывод - ADB-мост не отвечает (проверьте: MuMuManager.exe adb --vmindex N --cmd connect) или ничего не совпадает с фильтром.')
    @('logcat timed out (30s). Emulator may still be booting or adb not authorized. Try live mode [3] or wait and retry.', 'logcat превысил время (30 с). Эмулятор может ещё загружаться или adb не авторизован. Попробуйте live-режим [3] или подождите и повторите.')
    @('logcat stopped (Ctrl+C).', 'logcat остановлен (Ctrl+C).')
    @('   The bridge answers echo but logcat streams nothing - re-run [G] once Android has settled, or use the snapshot [2].', '   Мост отвечает на echo, но logcat ничего не передаёт - запустите [G] снова после загрузки Android или используйте снимок [2].')
    @('Invalid choice.', 'Неверный выбор.')
    @('  === Identifier spoofing - confirmation required ===', '  === Подмена идентификаторов - требуется подтверждение ===')
    @('  These options change device identity values (model, IMEI,', '  Эти параметры меняют значения идентичности устройства (модель, IMEI,')
    @('  Android ID, MAC) of YOUR OWN local emulator instances for', '  Android ID, MAC) ВАШИХ локальных инстансов эмулятора для')
    @('  privacy protection and application testing only.', '  защиты приватности и тестирования приложений.')
    @('  Do not use them to impersonate devices you do not own or', '  Не используйте их для выдачи себя за устройства, которыми не владеете, или')
    @('  for any unlawful purpose.', '  для любых незаконных целей.')
    @('  Type OK or yes to continue (anything else cancels)', '  Введите OK или yes для продолжения (иначе отмена)')
    @('Current device model:', 'Текущая модель устройства:')
    @('Device presets:', 'Пресеты устройств:')
    @('   [ C] Custom brand / model', '   [ C] Своя марка / модель')
    @('   [ 0] Cancel', '   [ 0] Отмена')
    @('Setting device to {0} ({1})...', 'Установка устройства в {0} ({1})...')
    @('Device model set to {0}!', 'Модель устройства установлена в {0}!')
    @('Device name updated live.', 'Имя устройства обновлено на лету.')
    @('Restart the emulator to fully apply build properties.', 'Перезапустите эмулятор для полного применения свойств сборки.')
    @('Default (MuMu) restored. For the Play certification banner:', 'Восстановлено значение по умолчанию (MuMu). Для баннера сертификации Play:')
    @('   restart fully, reinstall the Google suite with the Google', '   перезапустите полностью, переустановите набор Google с помощью Google')
    @('   Installer, sign in again. See menu [PC].', '   Installer, войдите снова. См. меню [PC].')
    @('Current values:', 'Текущие значения:')
    @('Could not read simulation properties.', 'Не удалось прочитать свойства симуляции.')
    @('Set Android ID:', 'Установка Android ID:')
    @('   [1] Random (16 hex chars)', '   [1] Случайный (16 hex-символов)')
    @('   [2] Custom value', '   [2] Своё значение')
    @('   [3] Clear (reset to default)', '   [3] Очистить (сбросить по умолчанию)')
    @('   Generated: {0}', '   Сгенерировано: {0}')
    @('   Invalid format. Must be 16 hex characters.', '   Неверный формат. Нужно 16 hex-символов.')
    @('   Will reset to default.', '   Будет сброшено по умолчанию.')
    @('   Android ID set to: {0}', '   Android ID установлен в: {0}')
    @('   Android ID cleared.', '   Android ID очищен.')
    @('   Verified: Android ID is now {0}', '   Проверено: Android ID теперь {0}')
    @('   Verified: Android ID = {0}', '   Проверено: Android ID = {0}')
    @('   Warning: expected {0}, got {1}', '   Предупреждение: ожидали {0}, получили {1}')
    @('NOTE: Changes only take effect after emulator restart.', 'ПРИМЕЧАНИЕ: изменения вступают в силу только после перезапуска эмулятора.')
    @('Restarting emulator...', 'Перезапуск эмулятора...')
    @('Emulator restarting. Android ID will be active after boot.', 'Эмулятор перезапускается. Android ID будет активен после загрузки.')
    @('Restart failed: {0}. Please restart manually.', 'Перезапуск не удался: {0}. Перезапустите вручную.')
    @('Set MAC address:', 'Установка MAC-адреса:')
    @('   [1] Random (locally administered unicast)', '   [1] Случайный (локально администрируемый unicast)')
    @('   [2] Custom value (17 hex chars with colons, e.g. 02:1A:2B:3C:4D:5E)', '   [2] Своё значение (17 hex-символов с двоеточиями, напр. 02:1A:2B:3C:4D:5E)')
    @('   [3] Clear (reset to default/factory)', '   [3] Очистить (сбросить по умолчанию/заводским)')
    @('   Generated: {0}', '   Сгенерировано: {0}')
    @('   Invalid format. Must be 17 hex characters with colons (e.g. 02:1A:2B:3C:4D:5E).', '   Неверный формат. Нужно 17 hex-символов с двоеточиями (напр. 02:1A:2B:3C:4D:5E).')
    @('   Will reset to default.', '   Будет сброшено по умолчанию.')
    @('   MAC set to: {0}', '   MAC установлен в: {0}')
    @('   MAC cleared.', '   MAC очищен.')
    @('   Verified: MAC is now {0}', '   Проверено: MAC теперь {0}')
    @('   Verified: MAC = {0}', '   Проверено: MAC = {0}')
    @('   Warning: expected {0}, got {1}', '   Предупреждение: ожидали {0}, получили {1}')
    @('Emulator restarting. MAC will be active after boot.', 'Эмулятор перезапускается. MAC будет активен после загрузки.')
    @('Current simulation values:', 'Текущие значения симуляции:')
    @('Randomize:', 'Рандомизация:')
    @('   [1] IMEI', '   [1] IMEI')
    @('   [2] Android ID', '   [2] Android ID')
    @('   [3] MAC address', '   [3] MAC-адрес')
    @('   [4] All of the above', '   [4] Всё вышеперечисленное')
    @('   {0} -> {1}  (simulation)', '   {0} -> {1}  (симуляция)')
    @('   Failed to set {0} via simulation: {1}', '   Не удалось установить {0} через симуляцию: {1}')
    @('imei', 'imei')
    @('   Failed to set phone_imei via setting: {0}', '   Не удалось установить phone_imei через настройку: {0}')
    @('Verifying simulation.json...', 'Проверка simulation.json...')
    @('   Content: {0}', '   Содержимое: {0}')
    @('IMPORTANT: Changes only take effect after emulator restart!', 'ВАЖНО: изменения вступают в силу только после перезапуска эмулятора!')
    @('   [R] Restart emulator now', '   [R] Перезапустить эмулятор сейчас')
    @('   [S] Skip restart (apply later via [R] or MuMu GUI)', '   [S] Пропустить перезапуск (применить позже через [R] или MuMu GUI)')
    @('Emulator restarting. Values will be active after boot completes.', 'Эмулятор перезапускается. Значения будут активны после завершения загрузки.')
    @('Skipped. Restart manually via [R] or MuMu GUI to apply.', 'Пропущено. Перезапустите вручную через [R] или MuMu GUI для применения.')
    @('   ADB not ready - start the instance and try again.', '   ADB не готов - запустите инстанс и попробуйте снова.')
    @('   PLAY CERTIFICATION CHECK', '   ПРОВЕРКА СЕРТИФИКАЦИИ PLAY')
    @('MISSING', 'ОТСУТСТВУЕТ')
    @('   What Google Play checks: the build fingerprint must match a', '   Что проверяет Google Play: отпечаток сборки должен совпадать с')
    @('   CERTIFIED retail build in Google database. An emulator image', '   сертифицированной розничной сборкой в базе Google. Образ эмулятора')
    @('   (MuMu build V...) never matches, and a spoofed phone model on', '   (MuMu build V...) никогда не совпадает, а подменённая модель телефона поверх')
    @('   top of it (Samsung SM-..., Pixel, Redmi...) mismatches even more.', '   него (Samsung SM-..., Pixel, Redmi...) не совпадает ещё сильнее.')
    @('   [1] Google apps are NOT fully installed.', '   [1] Приложения Google НЕ установлены полностью.')
    @('       Open the in-emulator Google Installer, install the three', '       Откройте Google Installer в эмуляторе, установите три')
    @('       packages in order (framework, services, store), restart', '       пакета по порядку (framework, services, store), перезапустите')
    @('       the instance fully, then sign in again.', '       инстанс полностью, затем войдите снова.')
    @('   [2] The device model is spoofed on the MuMu build image.', '   [2] Модель устройства подменена поверх образа MuMu.')
    @('       MuMu official fix for this banner: in the emulator', '       Официальное исправление MuMu для этого баннера: в эмуляторе')
    @('       Settings Center > Properties set the device model to', '       Центр настроек > Свойства установите модель устройства в')
    @('       DEFAULT (avoid Redmi/Huawei/Honor spoofs), save, restart', '       DEFAULT (избегайте подмен Redmi/Huawei/Honor), сохраните, перезапустите')
    @('       the instance, then reinstall the Google suite with the', '       инстанс, затем переустановите набор Google с помощью')
    @('       Google Installer and sign in again. To undo the spoof', '       Google Installer и войдите снова. Чтобы отменить подмену')
    @('       from this menu, open [DM] and pick preset [1] Default', '       из этого меню, откройте [DM] и выберите пресет [1] Default')
    @('       (MuMu) - it writes MuMu/MuMu/DCO-AL00, no CLI needed.', '       (MuMu) - он записывает MuMu/MuMu/DCO-AL00, CLI не нужен.')
    @('   [3] The build is signed with test keys - Google never', '   [3] Сборка подписана тестовыми ключами - Google никогда')
    @('       certifies test-key builds. A system update inside the', '       не сертифицирует сборки с тестовыми ключами. Обновление системы внутри')
    @('       emulator cannot change that.', '       эмулятора этого не изменит.')
    @('   [4] The guest date is off by more than 2 days. Fix the date', '   [4] Дата гостя отличается более чем на 2 дня. Исправьте дату')
    @('       and time in the emulator, then reopen Google Play.', '       и время в эмуляторе, затем снова откройте Google Play.')
    @('   The build image is the MuMu image, which Google never certifies.', '   Образ сборки - образ MuMu, который Google никогда не сертифицирует.')
    @('   If Play still shows the banner after the model is Default, use', '   Если Play всё ещё показывает баннер после установки модели Default, используйте')
    @('   the Google Installer (uninstall + reinstall the Google suite),', '   Google Installer (удалите + переустановите набор Google),')
    @('   restart the instance fully, and sign in again. If the banner', '   полностью перезапустите инстанс и войдите снова. Если баннер')
    @('   persists, register this instance GSF id once at', '   остаётся, зарегистрируйте GSF id этого инстанса один раз на')
    @('   https://www.google.com/android/uncertified/ (needs the Device', '   https://www.google.com/android/uncertified/ (нужно приложение Device')
    @('   ID app inside the emulator) and wait 1-2 hours.', '   ID внутри эмулятора) и подождите 1-2 часа.')
    @('   No structural problem found. Force-stop Google Play, clear', '   Структурных проблем не найдено. Принудительно остановите Google Play, очистите')
    @('   its cache, reopen it, and tap "Fix device issue" if shown.', '   кэш, снова откройте его и нажмите "Fix device issue", если показано.')
    @('   Still red? Clear data of Play Services too (Settings > Apps),', '   Всё ещё красный? Очистите данные Play Services тоже (Настройки > Приложения),')
    @('   reopen Play, and wait a few minutes.', '   снова откройте Play и подождите несколько минут.')
    @('   Note: "check for system updates" inside an emulator cannot certify', '   Примечание: "проверка обновлений системы" внутри эмулятора не может сертифицировать')
    @('   this build - Google certification is per build image, not per update.', '   эту сборку - сертификация Google привязана к образу сборки, а не к обновлению.')
    @('   ADB not ready - cannot check properties.', '   ADB не готов - невозможно проверить свойства.')
    @('   No properties returned.', '   Свойства не возвращены.')
    @('   ADB not ready - cannot verify.', '   ADB не готов - невозможно проверить.')
    @('   Re-apply with [A] or restart the emulator.', '   Повторно примените через [A] или перезапустите эмулятор.')
    @('   ADB not ready - skipping current SIM display (will set anyway)', '   ADB не готов - пропускаю отображение текущего SIM (всё равно установлю)')
    @('Current SIM operator:', 'Текущий оператор SIM:')
    @('Could not read current SIM props (instance may be stopped).', 'Не удалось прочитать свойства SIM (инстанс может быть остановлен).')
    @('   Type to filter (name/CC/MCC), or enter number:', '   Введите для фильтра (имя/CC/MCC) или номер:')
    @('   [ F] Filter presets', '   [ F] Фильтровать пресеты')
    @('   [ C] Custom MCC / MNC / ISO', '   [ C] Свой MCC / MNC / ISO')
    @('   [ 0] Cancel', '   [ 0] Отмена')
    @('All saved SIM configs cleared.', 'Все сохранённые конфиги SIM очищены.')
    @('No config found for that instance.', 'Конфиг для этого инстанса не найден.')
    @('No saved config for that instance.', 'Нет сохранённого конфига для этого инстанса.')
    @('   ADB offline - cannot set SIM properties.', '   ADB офлайн - невозможно установить свойства SIM.')
    @('   Config saved. Re-run [SIM] or restart to apply.', '   Конфиг сохранён. Повторно запустите [SIM] или перезапустите для применения.')
    @('Verification:', 'Проверка:')
    @('WARNING: gsm.sim.operator.numeric did not update via setprop.', 'ВНИМАНИЕ: gsm.sim.operator.numeric не обновился через setprop.')
    @('   MuMu may override shell props from its virtual modem config.', '   MuMu может переопределять свойства оболочки из конфига виртуального модема.')
    @('   This is normal - MuMu reads SIM from its own config file.', '   Это нормально - MuMu читает SIM из собственного файла конфига.')
    @('   If feed does not change, a full emulator restart may be needed.', '   Если лента не меняется, может потребоваться полный перезапуск эмулятора.')
    @('   �  WHAT THIS SPOOF COVERS:', '   �  ЧТО ПОКРЫВАЕТ ЭТА ПОДМЕНА:')
    @('   �  ? gsm.sim.operator.* (getprop)', '   �  ? gsm.sim.operator.* (getprop)')
    @('   �  ? persist.mumu.mccmnc', '   �  ? persist.mumu.mccmnc')
    @('   �  ? settings global operator_*', '   �  ? settings global operator_*')
    @('   �  ? debug.tracing.mcc/mnc (emulator internal)', '   �  ? debug.tracing.mcc/mnc (внутренний эмулятор)')
    @('   �  Apps that read these props (TikTok, etc.) see spoofed values', '   �  Приложения, читающие эти свойства (TikTok и т.д.), видят подменённые значения')
    @('   �  WHAT THIS SPOOF DOES NOT COVER:', '   �  ЧТО ЭТА ПОДМЕНА НЕ ПОКРЫВАЕТ:')
    @('   �  ?  Android Settings \u001a SIM cards (reads telephony registry)', '   �  ?  Настройки Android \u001a SIM-карты (читает реестр телефонии)')
    @('   �  ?  networkCountryIso (built from virtual modem)', '   �  ?  networkCountryIso (строится из виртуального модема)')
    @('   �  ?  SubscriptionInfo (telephony framework)', '   �  ?  SubscriptionInfo (фреймворк телефонии)')
    @('   �  ?  dumpsys telephony.registry (rRplmn, mMnc)', '   �  ?  dumpsys telephony.registry (rRplmn, mMnc)')
    @('   �  The modem layer constructs its own state - not editable via setprop.', '   �  Слой модема строит собственное состояние - не редактируется через setprop.')
    @('To apply in TikTok:', 'Для применения в TikTok:')
    @('   1. Clear TikTok cache:  [ADB] -> shell pm clear com.zhiliaoapp.musically', '   1. Очистите кэш TikTok:  [ADB] -> shell pm clear com.zhiliaoapp.musically')
    @('   2. Force-stop TikTok:    [ADB] -> shell am force-stop com.zhiliaoapp.musically', '   2. Принудительно остановите TikTok:    [ADB] -> shell am force-stop com.zhiliaoapp.musically')
    @('   3. Restart TikTok', '   3. Перезапустите TikTok')
    @('If feed still shows old region after clearing cache:', 'Если лента всё ещё показывает старый регион после очистки кэша:')
    @('   Full restart: [R] -> restart emulator, then re-apply [SIM]', '   Полный перезапуск: [R] -> перезапустить эмулятор, затем повторно применить [SIM]')
    @('   ADB not ready - cannot check properties.', '   ADB не готов - невозможно проверить свойства.')
    @('   (not set)', '(не задано)')
    @('   (not set, default 310260 US)', '(не задано, по умолчанию 310260 US)')
    @('YES', 'ДА')
    @('NO - some values differ', 'НЕТ - некоторые значения отличаются')
    @('   AUTO-APPLY SIM CONFIG', '   АВТОПРИМЕНЕНИЕ КОНФИГА SIM')
    @('   (none - use [SIM] to set a SIM operator first)', '   (нет - сначала используйте [SIM] для установки оператора SIM)')
    @('   IDX  State          Operator              MCC/MNC   CC', '   IDX  Состояние     Оператор              MCC/MNC   CC')
    @('   [A]  Apply saved config to a running instance', '   [A]  Применить сохранённый конфиг к запущенному инстансу')
    @('   [E]  Edit config (change operator for an instance)', '   [E]  Редактировать конфиг (изменить оператора для инстанса)')
    @('   [V]  Verify current props match saved config', '   [V]  Проверить соответствие текущих свойств сохранённому конфигу')
    @('   [D]  Delete all saved SIM configs', '   [D]  Удалить все сохранённые конфиги SIM')
    @('   [DX] Delete SIM config for a specific instance', '   [DX] Удалить конфиг SIM для конкретного инстанса')
    @('   [0]  Back', '   [0]  Назад')
    @('   SIM STATUS SUMMARY                    �', '   СВОДКА СТАТУСА SIM                    �')
    @('   SIM CHANGE SUMMARY                     �', '   СВОДКА ИЗМЕНЕНИЯ SIM                   �')
    @('   Sets: gsm.sim.operator.*, gsm.operator.*', '   Устанавливает: gsm.sim.operator.*, gsm.operator.*')
    @('   Saves: sim-config.json (auto-apply)', '   Сохраняет: sim-config.json (автоприменение)')
    @('(empty)', '(пусто)')
    @('(default)', '(по умолчанию)')
    @('   [ C] Custom brand / model', '   [ C] Своя марка / модель')
    @('  Instance status (read-only)', '  Статус инстансов (только чтение)')
    @('  No instances configured.', '  Инстансы не настроены.')
    @('No running emulators found.', 'Запущенные эмуляторы не найдены.')
    @('Show all windows:', 'Показать все окна:')
    @('Showing every emulator window...', 'Показываю все окна эмулятора...')
    @('Windows shown.', 'Окна показаны.')
    @('every running instance', 'все запущенные инстансы')
    @('not running', 'не запущен')
    @('  MuMu Manager window opened.', '  Окно MuMu Manager открыто.')
    @('  Create one now? (y/N)', '  Создать сейчас? (y/N)')
    @('  Enable it now? (Y/n)', '  Включить сейчас? (Y/n)')
    @('  Environment name (Enter = VirtualEnv)', '  Имя среды (Enter = VirtualEnv)')
    @('  Type YES to confirm removal', '  Введите YES для подтверждения удаления')
    @('  [1] Enable (start user)   [2] Disable (stop user)', '  [1] Включить (запустить user)   [2] Выключить (остановить user)')
    @('  [3] Remove (delete user and ALL its data)', '  [3] Удалить (удалить user и ВСЕ его данные)')
    @('ENABLED (running)', 'ВКЛЮЧЕНО (запущено)')
    @('Select (0/1/2/3)', 'Выберите (0/1/2/3)')
    @('disabled (stopped, data kept)', 'отключено (остановлено, данные сохранены)')
    @('  ADB not ready — cannot check properties.', '  ADB не готов — не удалось проверить свойства.')
    @('  No properties returned.', '  Свойства не возвращены.')
    @('  │  SIM STATUS SUMMARY                    │', '  │  СВОДКА СТАТУСА SIM                    │')
    @('(not set)', '(не задано)')
    @('Device Identity', 'Идентификатор устройства')
    @('Emulator Internal', 'Внутренние эмулятора')
    @('Network Operator (gsm.operator.*)', 'Оператор сети (gsm.operator.*)')
    @('SIM Operator (gsm.sim.*)', 'Оператор SIM (gsm.sim.*)')
    @('Select instance to check', 'Выберите инстанс для проверки')
    @('Settings Global', 'Глобальные настройки')
    @('  (none — use [SIM] to set a SIM operator first)', '  (нет — сначала задайте оператора SIM через [SIM])')
    @('  ADB not ready — cannot verify.', '  ADB не готов — не удалось проверить.')
    @('  AUTO-APPLY SIM CONFIG', '  АВТО-ПРИМЕНЕНИЕ КОНФИГА SIM')
    @('  IDX  State          Operator              MCC/MNC   CC', '  IDX  Состояние     Оператор              MCC/MNC   CC')
    @('  Re-apply with [A] or restart the emulator.', '  Повторно примените через [A] или перезапустите эмулятор.')
    @('  [0]  Back', '  [0]  Назад')
    @('  [A]  Apply saved config to a running instance', '  [A]  Применить сохранённый конфиг к запущенному инстансу')
    @('  [DX] Delete SIM config for a specific instance', '  [DX] Удалить конфиг SIM для конкретного инстанса')
    @('  [D]  Delete all saved SIM configs', '  [D]  Удалить все сохранённые конфиги SIM')
    @('  [E]  Edit config (change operator for an instance)', '  [E]  Редактировать конфиг (сменить оператора инстанса)')
    @('  [V]  Verify current props match saved config', '  [V]  Проверить совпадение текущих свойств с конфигом')
    @('Instance index to apply to', 'Индекс инстанса для применения')
    @('Instance index to clear', 'Индекс инстанса для очистки')
    @('Instance index to edit', 'Индекс инстанса для редактирования')
    @('Instance index to verify', 'Индекс инстанса для проверки')
    @('not configured', 'не настроено')
    @('rate limit', 'лимит запросов')
    @('  Stdin is redirected - rendering a single frame.', '  Ввод перенаправлен — вывод одного кадра.')
    @('  No MuMu processes are running right now.', '  Процессы MuMu сейчас не запущены.')
    @('  Launch the emulator via [2] or [B], then reopen [RM].', '  Запустите эмулятор через [2] или [B], затем снова откройте [RM].')
    @('  Press any key to redraw...', '  Нажмите любую клавишу для перерисовки...')
    @('  Export format [1] md [2] csv [3] json (Enter = 1)', '  Формат экспорта [1] md [2] csv [3] json (Enter = 1)')
    @('  Keys: [S]ort  [+]/[-] interval  [P]ause  [R]eset stats  [E]xport  [Q]uit', '  Клавиши: [S] сортировка  [+]/[-] интервал  [P] пауза  [R] сброс статистики  [E] экспорт  [Q] выход')
    @('   PAUSED [P] to resume', '   ПАУЗА [P] для продолжения')
    @('measuring... (next frame)', 'измерение... (следующий кадр)')
    @('  MuMu resource monitor   sort: {0}   refresh: {1}s{2}', '  Монитор ресурсов MuMu   сортировка: {0}   обновление: {1} с{2}')
    @('  CPU total {0}   peak {1}   history: {2}', '  CPU всего {0}   пик {1}   история: {2}')
    @('  Processes: {0}   RAM: {1} MB (private {2} MB)', '  Процессы: {0}   RAM: {1} МБ (приватная {2} МБ)')
    @('Resource monitor stopped ({0} frame(s) rendered).', 'Монитор ресурсов остановлен (отрисовано кадров: {0}).')
    @('    [0] Cancel', '    [0] Отмена')
    @('    [A] API key     (key- from console.archil.com/api-keys)', '    [A] API-ключ     (key- с console.archil.com/api-keys)')
    @('    [M] Mount token (adt_..., one-time, one disk)', '    [M] Токен монтирования (adt_..., одноразовый, один диск)')
    @('  Which token to update:', '  Какой токен обновить:')
    @('GitFlic API token', 'Токен API GitFlic')
    @('GitFlic deploy token', 'Деплой-токен GitFlic')
    @('Personal, project or group access token with api/read_api scope from GitLab User Settings -> Access tokens. Also used for git clone and updates.', 'Персональный, проектный или групповой токен с правами api/read_api из GitLab User Settings -> Access tokens. Также используется для git clone и обновлений.')
    @('Project deploy token (project settings -> Deploy Tokens) with REPOSITORY_WRITE scope. Username for git = alias of the token creator.', 'Деплой-токен проекта (настройки проекта -> Deploy Tokens) с правами REPOSITORY_WRITE. Имя пользователя для git = псевдоним создателя токена.')
    @('Select token type', 'Выберите тип токена')
    @('Token format is invalid for this type!', 'Неверный формат токена для этого типа!')
    @('Token is invalid or expired!', 'Токен недействителен или истёк!')
    @('Token removed! Public repo access works without a token.', 'Токен удалён! Публичный доступ к репозиторию работает без токена.')
    @('    [A] API token        (REST API)', '    [A] API-токен        (REST API)')
    @('    [P] Deploy token     (project token, REPOSITORY_WRITE)', '    [P] Деплой-токен     (токен проекта, REPOSITORY_WRITE)')
    @('GitLab access token', 'Токен доступа GitLab')
    @('Personal access token from your GitFlic profile settings on gitflic.ru. REST API only - HTTPS git push needs a deploy-token or an SSH key.', 'Персональный токен доступа из настроек профиля GitFlic на gitflic.ru. Только REST API - для HTTPS git push нужен deploy-токен или SSH-ключ.')
    @('no release found', 'релиз не найден')
    @('empty response', 'пустой ответ')
    @('  ADB not ready - start the instance and try again.', '  ADB не готов - запустите инстанс и попробуйте снова.')
    @('  PLAY CERTIFICATION CHECK', '  ПРОВЕРКА СЕРТИФИКАЦИИ PLAY')
    @('  What Google Play checks: the build fingerprint must match a', '  Что проверяет Google Play: отпечаток сборки должен совпадать с')
    @('  CERTIFIED retail build in Google database. An emulator image', '  СЕРТИФИЦИРОВАННАЯ розничная сборка в базе Google. Образ эмулятора')
    @('  The build image is the MuMu image, which Google never certifies.', '  Образ сборки - это образ MuMu, который Google никогда не сертифицирует.')
    @('  this build - Google certification is per build image, not per update.', '  эту сборку - сертификация Google привязана к образу сборки, а не к обновлению.')
    @('  (MuMu build V...) never matches, and a spoofed phone model on', '  (сборка MuMu V...) никогда не совпадает, а подменённая модель телефона на')
    @('  top of it (Samsung SM-..., Pixel, Redmi...) mismatches even more.', '  поверх него (Samsung SM-..., Pixel, Redmi...) не совпадает ещё больше.')
    @('  [1] Google apps are NOT fully installed.', '  [1] Google-приложения НЕ установлены полностью.')
    @('  [2] The device model is spoofed on the MuMu build image.', '  [2] Модель устройства подменена поверх образа MuMu.')
    @('  [3] The build is signed with test keys - Google never', '  [3] Сборка подписана test-keys - Google никогда')
    @('  certifies test-key builds. A system update inside the', '  сертифицирует сборки с test-keys. Системное обновление внутри')
    @('  emulator cannot change that.', '  эмулятора это не изменит.')
    @('  [4] The guest date is off by more than 2 days. Fix the date', '  [4] Дата гостевой системы отличается более чем на 2 дня. Исправьте дату')
    @('  and time in the emulator, then reopen Google Play.', '  и время в эмуляторе, затем снова откройте Google Play.')
    @('  No structural problem found. Force-stop Google Play, clear', '  Структурных проблем не найдено. Принудительно остановите Google Play, очистите')
    @('  its cache, reopen it, and tap "Fix device issue" if shown.', '  его кэш, откройте снова и нажмите "Fix device issue", если показано.')
    @('  If Play still shows the banner after the model is Default, use', '  Если Play всё ещё показывает баннер после установки Default, используйте')
    @('  the Google Installer (uninstall + reinstall the Google suite),', '  Google Installer (удалите + переустановите Google-пакет),')
    @('  restart the instance fully, and sign in again. If the banner', '  полностью перезапустите инстанс и войдите снова. Если баннер')
    @('  persists, register this instance GSF id once at', '  сохраняется, зарегистрируйте GSF id этого инстанса один раз на')
    @('  https://www.google.com/android/uncertified/ (needs the Device', '  https://www.google.com/android/uncertified/ (нужен Device')
    @('  ID app inside the emulator) and wait 1-2 hours.', '  приложение ID внутри эмулятора) и подождать 1-2 часа.')
    @('  reopen Play, and wait a few minutes.', '  снова откройте Play и подождите несколько минут.')
    @('  MuMu official fix for this banner: in the emulator', '  Официальное решение MuMu для этого баннера: в эмуляторе')
    @('  Settings Center > Properties set the device model to', '  Настройки > Центр > Свойства: задайте модель устройства')
    @('  DEFAULT (avoid Redmi/Huawei/Honor spoofs), save, restart', '  DEFAULT (избегайте подмен Redmi/Huawei/Honor), сохранить, перезапустить')
    @('  from this menu, open [DM] and pick preset [1] Default', '  из этого меню откройте [DM] и выберите пресет [1] Default')
    @('  Open the in-emulator Google Installer, install the three', '  Откройте встроенный Google Installer, установите три')
    @('  packages in order (framework, services, store), restart', '  пакеты по порядку (framework, services, store), перезапустить')
    @('  the instance, then reinstall the Google suite with the', '  инстанс, затем переустановить Google-пакет с помощью')
    @('      Google Installer and sign in again. To undo the spoof', '      Google Installer и войти снова. Чтобы отменить подмену')
    @('      (MuMu) - it writes MuMu/MuMu/DCO-AL00, no CLI needed.', '      (MuMu) - пишет MuMu/MuMu/DCO-AL00, CLI не нужен.')
    @('  Still red? Clear data of Play Services too (Settings > Apps),', '  Всё ещё красный? Очистите данные Play Services тоже (Настройки > Приложения),')
    @('  Note: "check for system updates" inside an emulator cannot certify', '  Примечание: "проверка системных обновлений" внутри эмулятора не может сертифицировать')
    @('  restart the instance fully, and sign in again. If the banner', '  полностью перезапустите инстанс и войдите снова. Если баннер')
    @('APK not reachable from here - no Content-Length or digest came back from either CDN host', 'APK недоступен отсюда - ни один CDN-хост не вернул Content-Length или digest')
    @('Android offline package (ARM64, root-level)', 'Офлайн-пакет Android (ARM64, root-уровень)')
    @('End of offline-installer listing.', 'Конец списка офлайн-установщиков.')
    @('Windows offline installer (global/overseas)', 'Офлайн-установщик Windows (global/overseas)')
    @('Windows signing archive (offline / historical)', 'Архив подписи Windows (офлайн / исторический)')
    @('archive host not reachable from here - paths below are the documented pattern', 'хост архива недоступен отсюда - пути ниже - документированный шаблон')
    @('archive path not reachable from here - follow the release page link', 'путь к архиву недоступен отсюда - следуйте ссылке страницы релиза')
    @('headers did not expose a digest/length for this path', 'заголовки не содержат digest/длину для этого пути')
    @('long-term archive of offline installers; individual builds are version-named (mainland China)', 'долгосрочный архив офлайн-установщиков; отдельные сборки именуются по версии (материковый Китай)')
    @('macOS disk image', 'Образ диска macOS')
    @('no Windows offline installer link found on the release page', 'ссылка на офлайн-установщик Windows не найдена на странице релиза')
    @('no macOS .dmg link found on the release page', 'ссылка на macOS .dmg не найдена на странице релиза')
    @('this is the standalone APK, installable on a normal Android device or inside an emulator. To install it across all running emulator instances from the menu, use [APK] (requires a pinned MuMu instance). To just download it, use the URL above.', 'это отдельный APK, устанавливаемый на обычное Android-устройство или в эмулятор. Чтобы установить его во все запущенные инстансы эмулятора из меню, используйте [APK] (нужен закреплённый инстанс MuMu). Чтобы просто скачать, используйте ссылку выше.')
    @('      A working bridge answers errcode 0; -202 means the VM is not ready.', '      Рабочий мост отвечает errcode 0; -202 означает, что ВМ не готова.')
    @('      Fix: let the instance finish booting, or restart it ([3] shutdown, then', '      Исправление: дайте инстансу завершить загрузку или перезапустите его ([3] выключение, затем')
    @('      Player is up, Android is still booting - logcat begins once it finishes.', '      Player запущен, Android ещё загружается - logcat начнётся после завершения.')
    @('      Static log files [1] still work; launch it from the main menu with [2] Launch.', '      Статические лог-файлы [1] всё ещё работают; запустите из главного меню через [2] Запуск.')
    @('      Static log files [1] still work; run [G] again once it shows RUNNING.', '      Статические лог-файлы [1] всё ещё работают; запустите [G] снова, когда покажет RUNNING.')
    @('      The manager sh transport failed too, so the guest shell is unreachable.', '      Транспорт sh менеджера тоже не сработал, гостевая оболочка недоступна.')
    @('      The player is started but its Android adb service does not answer, so', '      Player запущен, но служба adb Android не отвечает, поэтому')
    @('      [0] Cancel', '      [0] Отмена')
    @('      [1] Static log files (api.log, etc.)', '      [1] Статические лог-файлы (api.log и др.)')
    @('      [2] adb logcat — snapshot (last 200 lines)', '      [2] adb logcat — снимок (последние 200 строк)')
    @('      [2] launch) and re-open [G]. Verify with:', '      [2] запуск) и снова откройте [G]. Проверьте командой:')
    @('      [3] adb logcat — live (Ctrl+C/Exit to stop)', '      [3] adb logcat — в реальном времени (Ctrl+C/Exit для остановки)')
    @('      both snapshot and live logcat return empty output with exit code 0.', '      и снимок, и live logcat возвращают пустой вывод с кодом 0.')
    @('      logcat needs a booted Android; static files still work and it can be started from here.', '      logcat нужен загруженный Android; статические файлы всё ещё работают, можно запустить отсюда.')
    @('    Actions:', '    Действия:')
    @('    Open full log in notepad? (y/N)', '    Открыть полный лог в блокноте? (y/N)')
    @('    Opened in notepad.', '    Открыто в блокноте.')
    @('    Select', '    Выбор')
    @('    Starting emulator...', '    Запуск эмулятора...')
    @('    ● Instance is starting - waiting for Android to finish booting.', '    ● Инстанс запускается - ожидание завершения загрузки Android.')
    @('    ● Instance: ', '    ● Инстанс: ')
    @('    ✗ Android did not finish booting - logcat needs a booted Android.', '    ✗ Android не завершил загрузку - logcat нужен загруженный Android.')
    @('    ✗ Instance is stopped - logcat needs a booted Android. Start it now? (Y/n)', '    ✗ Инстанс остановлен - logcat нужен загруженный Android. Запустить сейчас? (Y/n)')
    @('    ✗ adb bridge is not ready — logcat would stream nothing.', '    ✗ adb-мост не готов — logcat ничего не передаст.')
    @('STARTING ◐', 'ЗАПУСК ◐')
    @('MuMuManager returned no output', 'MuMuManager не вернул вывод')
    @('Empty output — the adb bridge is not answering (verify: MuMuManager.exe adb --vmindex N --cmd connect) or nothing matches the filter.', 'Пустой вывод — adb-мост не отвечает (проверьте: MuMuManager.exe adb --vmindex N --cmd connect) или фильтру ничего не соответствует.')
    @('Search substring (case-insensitive)', 'Подстрока для поиска (без учёта регистра)')
    @('Enter tag or package name (regex supported)', 'Введите тег или имя пакета (поддерживается regex)')
    @('Min level? (V/D/I/W/E, Enter=V)', 'Мин. уровень? (V/D/I/W/E, Enter=V)')
    @('  y/N', '  д/Н')
    @('Hide all windows:', 'Скрыть все окна:')
    @('Hiding every emulator window...', 'Скрытие всех окон эмулятора...')
    @('Windows hidden.', 'Окна скрыты.')
    @('Offline installers', 'Офлайн-установщики')
    @('current official builds | read-only | no downloads', 'текущие официальные сборки | только чтение | без загрузок')
    @('Source: https://www.mumuplayer.com/update/', 'Источник: https://www.mumuplayer.com/update/')
    @('mirror: a11.gdl.easebar.com (telemetry-free, used for the APK)', 'зеркало: a11.gdl.easebar.com (без телеметрии, используется для APK)')
    @('URL', 'URL')
    @('name', 'имя')
    @('size', 'размер')
    @('digest', 'контрольная сумма')
    @('integrity', 'целостность')
    @('note', 'примечание')
    @('base', 'база')
    @('canonical', 'канонический')
    @('CPU %', 'CPU %')
    @('Instance', 'Инстанс')
    @('PID', 'PID')
    @('Priv MB', 'Прив. МБ')
    @('RAM', 'ОЗУ')
    @('RAM MB', 'ОЗУ МБ')
    @('RAM d', 'ОЗУ д')
    @('Uptime', 'Время работы')
    @('  ============================================', '  ============================================')
    @(' - {0}', ' - {0}')
    @('MuMu', 'MuMu')
    @('PowerShell', 'PowerShell')
    @('.NET', '.NET')
    @('  ', '  ')
    @('      DEFAULT (avoid Redmi/Huawei/Honor spoofs), save, restart', '      DEFAULT (избегайте подмен Redmi/Huawei/Honor), сохраните, перезапустите')
    @('      MuMu official fix for this banner: in the emulator', '      Официальное исправление MuMu для этого баннера: в эмуляторе')
    @('      Open the in-emulator Google Installer, install the three', '      Откройте встроенный установщик Google в эмуляторе, установите три')
    @('      Settings Center > Properties set the device model to', '      Центр настроек > Свойства: задайте модель устройства')
    @('      and time in the emulator, then reopen Google Play.', '      и время в эмуляторе, затем снова откройте Google Play.')
    @('      certifies test-key builds. A system update inside the', '      сертифицирует сборки тестовым ключом. Обновление системы внутри')
    @('      emulator cannot change that.', '      эмулятора этого не изменит.')
    @('      from this menu, open [DM] and pick preset [1] Default', '      из этого меню откройте [DM] и выберите пресет [1] Default')
    @('      packages in order (framework, services, store), restart', '      пакеты по порядку (framework, services, store), перезапустите')
    @('      the instance fully, then sign in again.', '      инстанс полностью, затем снова войдите.')
    @('      the instance, then reinstall the Google suite with the', '      инстанс, затем переустановите Google-пакеты с помощью')
    @('  ---  -------------- --------------------- --------- --', '  ---  -------------- --------------------- --------- --')
    @('  The bridge answers echo but logcat streams nothing - re-run [G] once Android has settled, or use the snapshot [2].', '  Мост отвечает на echo, но logcat ничего не потокует - повторите [G], когда Android стабилизируется, или используйте снимок [2].')
    @('  [1] All (no filter)', '  [1] Все (без фильтра)')
    @('  [2] Errors only (E)', '  [2] Только ошибки (E)')
    @('  [3] Warnings + Errors (W)', '  [3] Предупреждения + ошибки (W)')
    @('  [4] Custom tag (e.g. ActivityManager)', '  [4] Свой тег (например ActivityManager)')
    @('  [5] Quiet — hide known noise (Play Store, vsync, GC)', '  [5] Тихий — скрыть известный шум (Play Store, vsync, GC)')
    @('  [6] Search — substring in messages, matches highlighted', '  [6] Поиск — подстрока в сообщениях, совпадения подсвечены')
    @('  {0} - {1}', '  {0} - {1}')
    @('  ┌─────────────────────────────────────────────┐', '  ┌─────────────────────────────────────────────┐')
    @('  ┌────────────────────────────────────────┐', '  ┌────────────────────────────────────────┐')
    @('  └─────────────────────────────────────────────┘', '  └─────────────────────────────────────────────┘')
    @('  └────────────────────────────────────────┘', '  └────────────────────────────────────────┘')
    @('  ├────────────────────────────────────────┤', '  ├────────────────────────────────────────┤')
    @(', MuMu {0}', ', MuMu {0}')
    @('Action', 'Действие')
    @('What', 'Что')
    @('android {0}', 'android {0}')
    @('═══════════════════════════════════════════', '═══════════════════════════════════════════')
    @('    [A] API token        (REST API, /user/me)', '    [A] API-токен        (REST API, /user/me)')
    @('  Format looks right. Live proof: npm run check:archil', '  Формат выглядит верно. Проверка: npm run check:archil')
    @('  Token type for this session:', '  Тип токена для этой сессии:')
    @('  Token will be lost when the menu exits (not saved to disk).', '  Токен пропадёт при выходе из меню (не сохраняется на диск).')
    @('Cancelled (empty input).', 'Отменено (пустой ввод).')
    @('Enter GitLab token (session only, not saved):', 'Введите токен GitLab (только для сессии, не сохраняется):')
    @('Enter token (session only, not saved):', 'Введите токен (только для сессии, не сохраняется):')
    @('Testing...', 'Проверка...')
    @('Token rejected (bad format for this type).', 'Токен отклонён (неверный формат для этого типа).')
    @('Token rejected by GitFlic.', 'Токен отклонён GitFlic.')
    @('Token rejected by GitLab.', 'Токен отклонён GitLab.')
    @('    Archil Token Manager (DPAPI)', '    Менеджер токенов Archil (DPAPI)')
    @('    GitFlic Token Manager (DPAPI)', '    Менеджер токенов GitFlic (DPAPI)')
    @('    GitLab Token Manager (DPAPI)', '    Менеджер токенов GitLab (DPAPI)')
    @('  Format:  (does not look like this token type)', '  Формат:  (не похоже на этот тип токена)')
    @('  Token:   ', '  Токен:   ')
    @('  Token:   (INVALID or no answer from gitflic.ru)', '  Токен:   (НЕВЕРНЫЙ или нет ответа от gitflic.ru)')
    @('  [1] Update token', '  [1] Обновить токен')
    @('======================================', '======================================')
    @('No Archil tokens stored.', 'Токены Archil не сохранены.')
    @('No GitFlic tokens stored.', 'Токены GitFlic не сохранены.')
    @('No GitLab tokens stored.', 'Токены GitLab не сохранены.')
    @('No tokens stored.', 'Токены не сохранены.')
    @('  [{0}] {1}  {2} MB  {3}{4}', '  [{0}] {1}  {2} МБ  {3}{4}')
    @('Select backup to restore (number)', 'Выберите резервную копию для восстановления (номер)')
    @('https://www.mumuplayer.com/update', 'https://www.mumuplayer.com/update')
    @('  Full value is not printed.', '  Полное значение не выводится.')
    @('  Token:   (INVALID or no answer from GitLab)', '  Токен:   (НЕВЕРНЫЙ или нет ответа от GitLab)')
    @('  [2] Test token', '  [2] Проверить токен')
    @('  [3] Remove token (public repo)', '  [3] Удалить токен (публичный репозиторий)')
    @('  [E] Use token for this session only (not saved)', '  [E] Использовать токен только для этой сессии (не сохраняется)')
    @('  [S] Show stored token', '  [S] Показать сохранённый токен')
    @('No token stored.', 'Токен не сохранён.')
    @('Select option', 'Выберите пункт')
    @('Token format is valid. Live proof: npm run check:archil', 'Формат токена верен. Проверка: npm run check:archil')
    @('Token is valid.', 'Токен действителен.')
    @('  ---------------------', '  ---------------------')
    @('  ----------------------------------------', '  ----------------------------------------')
    @('  Download and verify these files? (y/N)', '  Скачать и проверить эти файлы? (y/N)')
    @('  Restart now to use the new version? (y/N)', '  Перезапустить сейчас для использования новой версии? (y/N)')
    @('  (Server returned JSON; Accept header may be missing)', '  (Сервер вернул JSON; возможно отсутствует заголовок Accept)')
    @('  Already up to date!', '  Уже актуально!')
    @('  Available branches:', '  Доступные ветки:')
    @('  Changes available:', '  Доступны изменения:')
    @('  Download and update? (Y/n)', '  Скачать и обновить? (Y/n)')
    @('  Download failed!', '  Скачивание не удалось!')
    @('  Extracting and updating files...', '  Распаковка и обновление файлов...')
    @('  FAILED', '  НЕУДАЧА')
    @('  FAILED (JSON metadata)', '  НЕУДАЧА (метаданные JSON)')
    @('  Falling back to individual file download...', '  Переход к скачиванию отдельных файлов...')
    @('  Fetching from remote...', '  Получение с удалённого репозитория...')
    @('  Folder browser unavailable, enter path manually', '  Обозреватель папок недоступен, введите путь вручную')
    @('  GitLab URL is missing or not https (http is allowed only for localhost) - fill it in the settings window.', '  URL GitLab отсутствует или не https (http разрешён только для localhost) - укажите его в окне настроек.') # DevSkim: ignore DS162092
    @('  GitLab project is not set - fill it in the settings window.', '  Проект GitLab не задан - укажите его в окне настроек.')
    @('  No ZIP asset attached to this release.', '  К этому релизу не приложен ZIP-архив.')
    @('  No ZIP asset found - downloading files individually...', '  ZIP-архив не найден - скачивание файлов по отдельности...')
    @('  No ZIP asset found. Downloading files individually...', '  ZIP-архив не найден. Скачивание файлов по отдельности...')
    @('  Pull changes? (Y/n)', '  Подтянуть изменения? (Y/n)')
    @('  Pull failed!', '  Подтягивание не удалось!')
    @('  Pulling changes...', '  Подтягивание изменений...')
    @('  Restart the script to use the updated version.', '  Перезапустите скрипт для использования обновлённой версии.')
    @('  Update complete!', '  Обновление завершено!')
    @('  Using: main (no releases found)', '  Используется: main (релизы не найдены)')
    @('  [1] From latest release', '  [1] Из последнего релиза')
    @('  [1] Git clone (full repo with history; GitHub, GitFlic mirror or GitLab)', '  [1] Git clone (полный репозиторий с историей; GitHub, зеркало GitFlic или GitLab)')
    @('  [2] Download release ZIP (specific version)', '  [2] Скачать ZIP релиза (конкретная версия)')
    @('  [2] From specific tag/branch', '  [2] Из конкретного тега/ветки')
    @('  [3] Download latest release ZIP', '  [3] Скачать ZIP последнего релиза')
    @('  [4] Update from GitHub (pull latest changes)', '  [4] Обновить с GitHub (подтянуть последние изменения)')
    @('  [5] Download single file from repo', '  [5] Скачать один файл из репозитория')
    @('=== Download Repository ===', '=== Скачивание репозитория ===')
    @('=== Update from GitHub ===', '=== Обновление с GitHub ===')
    @('Available releases:', 'Доступные релизы:')
    @('Clone failed!', 'Клонирование не удалось!')
    @('Detected git repository. Using git pull...', 'Обнаружен git-репозиторий. Используется git pull...')
    @('Download failed!', 'Скачивание не удалось!')
    @('Download method:', 'Метод скачивания:')
    @('Download single file from repository', 'Скачать один файл из репозитория')
    @('Enter full path', 'Введите полный путь')
    @('Extract now? (Y/n)', 'Распаковать сейчас? (Y/n)')
    @('Extracting...', 'Распаковка...')
    @('Fetching branches...', 'Получение веток...')
    @('Fetching latest release...', 'Получение последнего релиза...')
    @('Fetching releases...', 'Получение релизов...')
    @('File path (e.g. mumu-menu.ps1)', 'Путь к файлу (например mumu-menu.ps1)')
    @('No files found.', 'Файлы не найдены.')
    @('No files in repository root.', 'Файлы в корне репозитория не найдены.')
    @('No releases found.', 'Релизы не найдены.')
    @('Not a git repository. Checking for updates...', 'Не git-репозиторий. Проверка обновлений...')
    @('Overwrite? (y/N)', 'Перезаписать? (y/N)')
    @('Quick paths:', 'Быстрые пути:')
    @('Select (1/2)', 'Выберите (1/2)')
    @('Select method (1/2/3/4/5)', 'Выберите метод (1/2/3/4/5)')
    @('Select release (number)', 'Выберите релиз (номер)')
    @('Source (G=GitHub, F=GitFlic mirror, L=GitLab self-hosted, Enter=G)', 'Источник (G=GitHub, F=зеркало GitFlic, L=свой GitLab, Enter=G)')
    @('Source:', 'Источник:')
    @('Tag or branch name (Enter=main)', 'Имя тега или ветки (Enter=main)')
    @('  1. Clear TikTok cache:  [ADB] -> shell pm clear com.zhiliaoapp.musically', '  1. Очистить кэш TikTok:  [ADB] -> shell pm clear com.zhiliaoapp.musically')
    @('  2. Force-stop TikTok:    [ADB] -> shell am force-stop com.zhiliaoapp.musically', '  2. Принудительно остановить TikTok:    [ADB] -> shell am force-stop com.zhiliaoapp.musically')
    @('  3. Restart TikTok', '  3. Перезапустить TikTok')
    @('  ADB not ready — skipping current SIM display (will set anyway)', '  ADB не готов — пропуск отображения текущей SIM (всё равно будет установлено)')
    @('  ADB offline — cannot set SIM properties.', '  ADB офлайн — нельзя задать свойства SIM.')
    @('  Apply? (Y/n)', '  Применить? (Y/n)')
    @('  Config saved. Re-run [SIM] or restart to apply.', '  Конфиг сохранён. Повторите [SIM] или перезапустите для применения.')
    @('  Full restart: [R] -> restart emulator, then re-apply [SIM]', '  Полный перезапуск: [R] -> перезапустить эмулятор, затем повторно применить [SIM]')
    @('  If feed does not change, a full emulator restart may be needed.', '  Если лента не изменится, может потребоваться полный перезапуск эмулятора.')
    @('  MuMu may override shell props from its virtual modem config.', '  MuMu может переопределять shell-свойства из конфига виртуального модема.')
    @('  This is normal — MuMu reads SIM from its own config file.', '  Это нормально — MuMu читает SIM из собственного файла конфига.')
    @('  Type to filter (name/CC/MCC), or enter number:', '  Введите для фильтра (имя/CC/MCC) или номер:')
    @('  [ 0] Cancel', '  [ 0] Отмена')
    @('  [ C] Custom MCC / MNC / ISO', '  [ C] Свой MCC / MNC / ISO')
    @('  [ F] Filter presets', '  [ F] Фильтр пресетов')
    @('  │', '  │')
    @('  │        persist.mumu.mccmnc, settings global', '  │        persist.mumu.mccmnc, settings global')
    @('  │  Apps that read these props (TikTok, etc.) see spoofed values', '  │  Приложения, читающие эти свойства (TikTok и др.), видят подменённые значения')
    @('  │  SIM CHANGE SUMMARY                     │', '  │  СВОДКА ИЗМЕНЕНИЙ SIM                     │')
    @('  │  Saves: sim-config.json (auto-apply)', '  │  Сохраняет: sim-config.json (автоприменение)')
    @('  │  Sets: gsm.sim.operator.*, gsm.operator.*', '  │  Задаёт: gsm.sim.operator.*, gsm.operator.*')
    @('  │  The modem layer constructs its own state — not editable via setprop.', '  │  Слой модема строит своё состояние — не редактируется через setprop.')
    @('  │  WHAT THIS SPOOF COVERS:', '  │  ЧТО ПОКРЫВАЕТ ЭТА ПОДМЕНА:')
    @('  │  WHAT THIS SPOOF DOES NOT COVER:', '  │  ЧТО ЭТА ПОДМЕНА НЕ ПОКРЫВАЕТ:')
    @('  │  ✔ debug.tracing.mcc/mnc (emulator internal)', '  │  ✔ debug.tracing.mcc/mnc (внутреннее эмулятора)')
    @('  │  ✔ gsm.sim.operator.* (getprop)', '  │  ✔ gsm.sim.operator.* (getprop)')
    @('  │  ✔ persist.mumu.mccmnc', '  │  ✔ persist.mumu.mccmnc')
    @('  │  ✔ settings global operator_*', '  │  ✔ settings global operator_*')
    @('  │  ✘  Android Settings → SIM cards (reads telephony registry)', '  │  ✘  Настройки Android → SIM-карты (читает реестр телефонии)')
    @('  │  ✘  SubscriptionInfo (telephony framework)', '  │  ✘  SubscriptionInfo (фреймворк телефонии)')
    @('  │  ✘  dumpsys telephony.registry (rRplmn, mMnc)', '  │  ✘  dumpsys telephony.registry (rRplmn, mMnc)')
    @('  │  ✘  networkCountryIso (built from virtual modem)', '  │  ✘  networkCountryIso (строится из виртуального модема)')
    @('  ┌─────────────────────────────────────────┐', '  ┌─────────────────────────────────────────┐')
    @('  └─────────────────────────────────────────┘', '  └─────────────────────────────────────────┘')
    @('  ├─────────────────────────────────────────┤', '  ├─────────────────────────────────────────┤')
    @('Filter (name, CC, MCC, or region)', 'Фильтр (имя, CC, MCC или регион)')
    @('ISO country (2 letters, e.g. ru)', 'Код страны ISO (2 буквы, напр. ru)')
    @('MCC (3 digits, e.g. 250)', 'MCC (3 цифры, напр. 250)')
    @('MNC (2-3 digits, e.g. 01)', 'MNC (2-3 цифры, напр. 01)')
    @('Operator name (e.g. MTS RU)', 'Имя оператора (напр. MTS RU)')
    @('Select SIM country', 'Выберите страну SIM')
    @('Select SIM number', 'Выберите номер SIM')
    @('  No tags found', '  Теги не найдены')
    @('  [1] Create / Re-create and Sign (uses current Name/Email)', '  [1] Создать / пересоздать и подписать (использует текущие Name/Email)')
    @('  [2] Create Email', '  [2] Создать Email')
    @('  [3] Create Name', '  [3] Создать Name')
    @('  [4] Change Name', '  [4] Изменить Name')
    @('  [5] Change Email', '  [5] Изменить Email')
    @('  [6] Create with custom Name & Email and Sign', '  [6] Создать с произвольными Name & Email и подписать')
    @('  [7] Remove certificate', '  [7] Удалить сертификат')
    @('  [8] Back to main menu', '  [8] Назад в главное меню')
    @('  git log unavailable, using GitHub API...', '  git log недоступен, используется GitHub API...')
    @('---', '---')
    @('--- Generated release notes ---', '--- Сгенерированные примечания к релизу ---')
    @('--- Notes ---', '--- Примечания ---')
    @('=== Create GitHub Release ===', '=== Создание релиза GitHub ===')
    @('=== Release Summary ===', '=== Сводка релиза ===')
    @('> ', '> ')
    @('Add a token: menu option [K] Update GitHub token.', 'Добавьте токен: пункт меню [K] Обновить токен GitHub.')
    @('Attach a ZIP file? (y/N)', 'Прикрепить ZIP-файл? (y/N)')
    @('Auto-generate notes from GitHub? (y/N)', 'Сгенерировать примечания с GitHub автоматически? (y/N)')
    @('Certificate Manager', 'Менеджер сертификатов')
    @('Certificate removed.', 'Сертификат удалён.')
    @('Create self-signed code signing certificate and sign mumu-menu.ps1', 'Создать самоподписанный сертификат подписи кода и подписать mumu-menu.ps1')
    @('Create this release? (y/N)', 'Создать этот релиз? (y/N)')
    @('Creating release...', 'Создание релиза...')
    @('Edit notes before publishing? (y/N)', 'Редактировать примечания перед публикацией? (y/N)')
    @('Email cannot be empty.', 'Email не может быть пустым.')
    @('Enter Email for new certificate', 'Введите Email для нового сертификата')
    @('Enter Name for new certificate', 'Введите Name для нового сертификата')
    @('Enter path to ZIP file:', 'Введите путь к ZIP-файлу:')
    @('Enter release notes (empty line to finish):', 'Введите примечания к релизу (пустая строка для завершения):')
    @('Fetching tags...', 'Получение тегов...')
    @('GitHub token is required to create releases.', 'Для создания релизов требуется токен GitHub.')
    @('Invalid choice', 'Неверный выбор')
    @('Mark as pre-release? (y/N)', 'Пометить как предварительный релиз? (y/N)')
    @('Name cannot be empty.', 'Name не может быть пустым.')
    @('No certificate found.', 'Сертификат не найден.')
    @('No certificate to remove.', 'Нет сертификата для удаления.')
    @('Old certificate removed.', 'Старый сертификат удалён.')
    @('Press Enter to continue', 'Нажмите Enter для продолжения')
    @('Release created successfully!', 'Релиз успешно создан!')
    @('Save as draft? (y/N)', 'Сохранить как черновик? (y/N)')
    @('Script already signed Valid with this certificate — no re-sign needed.', 'Скрипт уже подписан этим сертификатом (Valid) — повторная подпись не нужна.')
    @('Select base tag (number)', 'Выберите базовый тег (номер)')
    @('Select previous tag for release notes:', 'Выберите предыдущий тег для примечаний к релизу:')
    @('  What changed in this release:', '  Что изменилось в этом релизе:')
    @('mumu-ui.ps1 not found next to this script ({0}).', 'mumu-ui.ps1 не найден рядом со скриптом ({0}).')
    @('Could not open the window: {0}', 'Не удалось открыть окно: {0}')
)
foreach ($pair in $script:MenuRuPairs) { $script:MenuRu[$pair[0]] = $pair[1] }

$script:MenuLang = 'ru'
function Get-MenuLanguage {
    # 'en' only when the window settings say so; Russian is the default.
    param([string]$SettingsPath)
    if (-not $SettingsPath) { $SettingsPath = Join-Path $PSScriptRoot 'mumu-ui.settings.json' }
    $lang = 'ru'
    if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
        try {
            $uiSettings = Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([string]$uiSettings.Language -eq 'en') { $lang = 'en' }
        } catch { Write-Debug "menu language read failed: $($_.Exception.Message)" }
    }
    return $lang
}
function T {
    # Translates one English caption to Russian when the menu runs in Russian;
    # returns the original text for English and for strings with no entry.
    # Leading and trailing spaces are kept, so indented Write-Host lines match
    # the dictionary entry written without indentation.
    param([string]$Text)
    if ($script:MenuLang -ne 'ru') { return $Text }
    if ($script:MenuRu.ContainsKey($Text)) { return $script:MenuRu[$Text] }
    $m = [regex]::Match($Text, '^(\s*)(.*?)(\s*)$')
    $core = $m.Groups[2].Value
    if ($core -and $script:MenuRu.ContainsKey($core)) {
        return ($m.Groups[1].Value + $script:MenuRu[$core] + $m.Groups[3].Value)
    }
    return $Text
}
$script:MenuLang = Get-MenuLanguage

function Repair-DesktopModulePath {
    # Fixes PowerShell/PowerShell#18530: when Windows PowerShell 5.1 (Desktop)
    # is launched through an intermediate process (cmd from mumu-menu.cmd,
    # node from `node mumu-menu.cjs --ps`, VS Code / Windows Terminal opened
    # from a pwsh session, etc.), the child inherits PowerShell 7's PSModulePath
    # with pw7 module roots FIRST, so the first Security-module auto-import
    # (Get-Acl, ConvertTo-SecureString while reading .github-token.dpapi)
    # resolves the PS7 copy of Microsoft.PowerShell.Security, whose
    # Security.types.ps1xml re-registers the seven System.Security.AccessControl
    # .ObjectSecurity members that 5.1's core types.ps1xml already defines - the
    # session dies on the very first such call with the aggregated "already
    # present" type-data dump. pwsh (Core) is immune: on 7+ those members live
    # only in the module, and the PS7 roots are exactly what pw7 needs, so the
    # repair runs on the Desktop edition only. A root is dropped if any path
    # segment is exactly 'PowerShell' (the WinPS roots all end in
    # 'WindowsPowerShell\Modules' and are never matched); if the filter would
    # remove everything the original value is returned unchanged.
    param([string]$Path)
    if (-not $Path) { return $Path }
    $kept = @()
    foreach ($entry in ($Path -split ';')) {
        $e = $entry.Trim()
        if (-not $e) { continue }
        $isSevenRoot = $false
        foreach ($seg in ($e -split '[\\/]')) {
            if ($seg -ieq 'PowerShell') { $isSevenRoot = $true; break }
        }
        if (-not $isSevenRoot) { $kept += $e }
    }
    if ($kept.Count -eq 0) { return $Path }
    return ($kept -join ';')
}

if ($PSVersionTable.PSEdition -eq 'Desktop') {
    $env:PSModulePath = Repair-DesktopModulePath -Path $env:PSModulePath
}

# SIGMA RULE EXCLUSIONS (Documentation for SOC/AV Analysts)
# ========================================================================
# The following Sigma and YARA rules trigger on legitimate admin functionality.
# All actions are LOCAL, USER-INITIATED, and REQUIRE EXPLICIT CONSENT.
#
# Rule: Suspicious Curl.EXE Download (Florian Roth / Nextron)
# Trigger: curl.exe -# downloads update from api.github.com
# Context: ONLY from tagged GitHub Releases (genrihx2/MuMuManager-CLI-Menu)
#          User must select [U] menu + confirm. SHA-256 verified.
#          No raw.githubusercontent.com. Text files only (.ps1/.md).
#
# Rule: Unsigned Image Loaded Into LSASS (Teymur Kheirkhabarov)
# Trigger: False positive / noise from PowerShell host monitoring
# Context: Script does NOT interact with LSASS or load images.
#
# Rule: Usage Of Web Request Commands (James Pemberton)
# Trigger: Invoke-WebRequest / curl.exe for GitHub API
# Context: Read-only version check on startup. Downloads ONLY on
#          explicit user action [U] + confirmation over HTTPS.
#
# Rule: New Root or CA or AuthRoot Certificate to Store (frack113)
# Trigger: [CRT] Create/sign certificate menu option
# Context: USER-INITIATED ONLY. Creates self-signed CodeSigning cert
#          to sign THIS script. Not automatic. Requires explicit menu selection.
#
# Rule: Automated Collection Command PowerShell (frack113)
# Trigger: Queries emulator status via MuMuManager.exe
# Context: Uses OFFICIAL Netease CLI to manage LOCAL emulators.
#          No system enumeration, no exfiltration, no credential access.
#
# Rule: NTFS Alternate Data Stream (Sami Ruohonen)
# Trigger: MIME Content-Type literal inside the VT upload code on versions
#          up to 1.18.8 - the rule requires 'set-content/add-content' plus
#          the stream keyword in one script block, and the hand-built
#          multipart header contained that MIME token. The script NEVER
#          reads or writes NTFS alternate data streams. Fixed in 1.18.9:
#          uploads use curl.exe multipart, the MIME literal is gone.
#
# Rule: Suspicious Process Discovery With Get-Process (frack113)
# Trigger: Get-Process -Name 'MuMu*' status check, plus Get-Process -Id
#          when [WN] reads one updater's EXE path
# Context: Name-filtered, read-only check whether MuMu emulator
#          processes are running - the core purpose of the tool - and a
#          single -Id lookup for a PID that table already produced. No
#          enumeration of arbitrary system processes, no -IncludeUserName,
#          no command lines, no injection.
#
# Rule: Dynamic CSharp Compile Artefact (frack113)
# Trigger: Add-Type -TypeDefinition emits a .cmdline/scratch pair in
#          %TEMP% (5.1 shells out to the .NET Framework csc.exe)
# Context: Two small in-memory helper classes, declared as C# source in
#          this file and compiled once per session:
#            MuMuMenuCtrlCGuard - a CancelKeyPress delegate that swallows
#              Ctrl+C so it never kills the menu / live logcat stream;
#            MuMuWindowGrid  - user32 EnumWindows/GetWindowRect/SetWindowPos
#              P/Invokes for the [L] window layout.
#          Nothing is downloaded, nothing is loaded from a path, and no
#          assembly is dropped next to the script: the compiler's scratch
#          files live in %TEMP% and the type exists only in this process.
#          That is also the source of the %TEMP% .dll/.cmdline a scanner
#          reports as "dropped" - it is csc's own artefact, not a payload.
#
# Rule: Windows_API_Function (InQuest YARA)
# Trigger: Generic string match on Windows API function names in any
#          script; VT's own description says it "is not an indication
#          of malicious behavior".
# Context: Text-level noise. No embedded executables, shellcode or
#          injection APIs are present in the source.
#
# Rule: INDICATOR_SUSPICIOUS_PWSH_B64Encoded_Concatenated_FILEEXEC (ditekSHen)
# Trigger: Generic PowerShell pattern combining concatenation (-join)
#          with execution; the rule also matches base64-encoded content.
# Context: No base64 payload and no FromBase64String/ToBase64String
#          usage exist in the script (grep-verified). Overly generic
#          for text-heavy admin scripts.
#
# Rule: Malicious Nishang PowerShell Commandlets / Malicious PowerShell
#       Commandlets - ScriptBlock (Sigma)
# Trigger: Name-based matching of known offensive-framework cmdlet names.
# Context: No Nishang or other offensive cmdlet names exist in the
#          source (grep-verified). The -ScriptBlock variant evaluates
#          scriptblock-log content; nothing malicious is present there.
# ========================================================================

if ($PSScriptRoot) { $ScriptDir = $PSScriptRoot } else { $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptDir) { $ScriptDir = $PWD.Path }
# Fix file:/// URL paths (PS5.1 edge case)
if ($ScriptDir -match '^file:///') {
    $ScriptDir = [System.Uri]::new($ScriptDir).LocalPath
}
$ScriptDir = $ScriptDir.TrimEnd('\', '/')
# Token managers are built into this script: [AT] Archil,
# [GF] GitFlic, [GL] GitLab (see their sections below). No companion files
# are needed, so a single-file copy of mumu-menu.ps1 keeps working menu keys.
$script:TokenLoadFailures = @()
# GitFlic token manager: built-in function below (menu entry [GF]).
# No companion file is needed, so [GF] works in a single-file copy too.
$script:MenuLogFile = Join-Path $ScriptDir 'mumu-menu.log'
function Write-MenuLog {
    param([string]$Level = 'INFO', [string]$Message)
    try {
        $line = ("[{0}] [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message)
        [System.IO.File]::AppendAllText($script:MenuLogFile, ($line + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Debug ("MenuLog write failed: " + $_.Exception.Message) }
}
Write-MenuLog -Level 'INFO' -Message 'MuMu Manager menu started'
$GitHubRepo = 'genrihx2/MuMuManager-CLI-Menu'
$SkillPath = '.'
$VersionFile = Join-Path $ScriptDir '.version'

# Atomic file writers: write to a temp file on the same volume, then rename.
# A crash or power loss during the write leaves the previous file intact
# instead of a half-written one. Used by the update/repair paths.
function Write-AtomicBytes {
    param([Parameter(Mandatory = $true)] [string]$Path, [Parameter(Mandatory = $true)] [byte[]]$Bytes)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = Join-Path $dir ('.' + [System.IO.Path]::GetFileName($Path) + '.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    [System.IO.File]::WriteAllBytes($tmp, $Bytes)
    if (Test-Path -LiteralPath $Path -PathType Leaf) { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop }
    Move-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
}
function Write-AtomicText {
    param([Parameter(Mandatory = $true)] [string]$Path, [Parameter(Mandatory = $true)] [string]$Text, [System.Text.Encoding]$Encoding = (New-Object System.Text.UTF8Encoding($false)))
    $bytes = $Encoding.GetBytes($Text)
    Write-AtomicBytes -Path $Path -Bytes $bytes
}
# Persistent ETag cache (issue #28) - lives next to .version; suppressed
# for -Force scenarios so a repair run always fetches over the wire.
$script:EtagCacheFile = $null
if (-not ($MyInvocation.BoundParameters.Keys -contains 'Force')) {
    $script:EtagCacheFile = Join-Path $ScriptDir '.etag-cache.json'
}
# Session tables are DECLARED here, not lazily: reading an unset script-
# scoped variable is a terminating error under Set-StrictMode -Version
# Latest, which pwsh 7 hosts inherit from $PROFILE - the menu does not set
# its own strict mode, so it must not rely on lazy initialization.
$script:EtagCache   = @{}
$script:EtagTags    = @{}
$script:RefShaCache = @{}
$TokenFile = Join-Path $ScriptDir '.github-token'
$DpapiTokenFile = Join-Path $ScriptDir '.github-token.dpapi'
$SimConfigFile = Join-Path $ScriptDir 'sim-config.json'

# --- SIM auto-apply config -----------------------------------------------
# Per-instance SIM settings stored in sim-config.json.
# Format: { "0": { "mcc":"310", "mnc":"260", "cc":"us", "name":"T-Mobile US" }, ... }
# Auto-applied after every emulator boot so SIM survives restarts.

function Get-SimConfig {
    if (-not (Test-Path -LiteralPath $SimConfigFile -PathType Leaf)) { return @{} }
    try {
        $raw = Get-Content -LiteralPath $SimConfigFile -Raw -Encoding UTF8 -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) { return @{} }
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
        # Convert PSCustomObject to hashtable so numeric keys (e.g. "3") work
        $ht = @{}
        if ($obj -is [PSCustomObject]) {
            foreach ($prop in $obj.PSObject.Properties) {
                $ht[$prop.Name] = $prop.Value
            }
        }
        return $ht
    } catch { return @{} }
}

function Save-SimConfig {
    param([object]$Config)
    $Config | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $SimConfigFile -Encoding UTF8 -Force
}

# --- Spoof-state backup / restore ---------------------------------------
# Atomic (stage-then-publish) snapshots of the MuMu simulation.json files and
# sim-config.json taken before any spoofing change, so a bad value can be
# reverted without restoring a whole emulator data backup.

function Get-SpoofStateBackupRoot {
    $root = $ScriptDir
    if (-not $root) { $root = $PSScriptRoot }
    if (-not $root) { $root = (Get-Location).Path }
    return (Join-Path $root 'spoof-backups')
}

function Backup-SpoofState {
    param(
        [string]$Index = '',
        [string]$Reason = 'spoof',
        [switch]$Quiet
    )

    $backupRoot = Get-SpoofStateBackupRoot
    try { New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null } catch {
        if (-not $Quiet) { Write-Warning "Spoof-state backup root could not be created: $($_.Exception.Message)" }
        return $null
    }

    $manager = Get-MuMuActiveManagerPath
    $vmsRoot = ''
    try { $vmsRoot = Get-MuMuVmsRoot -ManagerPath $manager } catch { $vmsRoot = '' }

    $stageDir = Join-Path $backupRoot (".stage-" + [Guid]::NewGuid().ToString('N'))
    try { New-Item -ItemType Directory -Path $stageDir -Force | Out-Null } catch {
        if (-not $Quiet) { Write-Warning "Spoof-state backup stage could not be created: $($_.Exception.Message)" }
        return $null
    }

    $fileMap = @{}
    # Paths known at backup time that did NOT exist. Restore deletes them so
    # the instance returns to its exact prior state instead of keeping a file
    # (e.g. simulation.json) that spoofing created afterwards.
    $absentMap = @{}

    # sim-config.json
    try {
        if (Test-Path -LiteralPath $SimConfigFile -PathType Leaf) {
            $dest = Join-Path $stageDir 'sim-config.json'
            Copy-Item -LiteralPath $SimConfigFile -Destination $dest -Force -ErrorAction Stop
            $fileMap['sim-config.json'] = $SimConfigFile
        } else {
            $absentMap['sim-config.json'] = $SimConfigFile
        }
    } catch {
        if (-not $Quiet) { Write-Warning "sim-config.json backup failed: $($_.Exception.Message)" }
    }

    # simulation.json files for the chosen instance (or every instance).
    # Expected paths are collected even when the file is missing, so the
    # restore knows what to remove.
    $simFiles = @()
    try {
        if ($Index) {
            $dirs = @(Get-MuMuInstanceDir -Index $Index -VmsRoot $vmsRoot -ManagerPath $manager)
            foreach ($d in $dirs) {
                $simFiles += (Join-Path $d 'configs\simulation.json')
            }
        } elseif ($vmsRoot -and (Test-Path -LiteralPath $vmsRoot -PathType Container)) {
            $simFiles = @(Get-ChildItem -LiteralPath $vmsRoot -Recurse -Filter 'simulation.json' -File -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
            foreach ($d in @(Get-ChildItem -LiteralPath $vmsRoot -Directory -ErrorAction SilentlyContinue)) {
                if ($d.Name -notmatch '-\d+(\.\d+)?-\d+$') { continue }
                $p = Join-Path $d.FullName 'configs\simulation.json'
                if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $simFiles += $p }
            }
        }
    } catch {
        if (-not $Quiet) { Write-Warning "simulation.json discovery failed: $($_.Exception.Message)" }
    }

    foreach ($p in $simFiles) {
        $parentLeaf = Split-Path -Leaf (Split-Path -Parent $p)
        $instLeaf = Split-Path -Leaf (Split-Path -Parent (Split-Path -Parent $p))
        $rel = "${instLeaf}_${parentLeaf}_simulation.json"
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
            $absentMap[$rel] = $p
            continue
        }
        try {
            $dest = Join-Path $stageDir $rel
            Copy-Item -LiteralPath $p -Destination $dest -Force -ErrorAction Stop
            $fileMap[$rel] = $p
        } catch {
            if (-not $Quiet) { Write-Warning "simulation.json backup failed for ${p}: $($_.Exception.Message)" }
        }
    }

    # Metadata (includes the source->backup file mapping for restore)
    try {
        $meta = [pscustomobject]@{
            Index = $Index
            Reason = $Reason
            Created = (Get-Date).ToString('o')
            ManagerPath = $manager
            VmsRoot = $vmsRoot
            FileMap = $fileMap
            AbsentFiles = $absentMap
        }
        $meta | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $stageDir 'backup.json') -Encoding UTF8 -Force -ErrorAction Stop
    } catch {
        if (-not $Quiet) { Write-Warning "Spoof-state backup metadata failed: $($_.Exception.Message)" }
    }

    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $safeIndex = if ($Index) { $Index } else { 'all' }
    $finalDir = Join-Path $backupRoot "spoof_${safeIndex}_${stamp}"
    if (Test-Path -LiteralPath $finalDir) {
        $finalDir = Join-Path $backupRoot ("spoof_${safeIndex}_${stamp}_" + [Guid]::NewGuid().ToString('N').Substring(0, 6))
    }

    try {
        Move-Item -LiteralPath $stageDir -Destination $finalDir -Force -ErrorAction Stop
    } catch {
        Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        if (-not $Quiet) { Write-Warning "Spoof-state backup publish failed: $($_.Exception.Message)" }
        return $null
    }

    if (-not $Quiet) { Write-Host ((T 'Spoof state backed up to {0}') -f $finalDir) -ForegroundColor DarkGray }
    return $finalDir
}

function Restore-SpoofState {
    param(
        [string]$BackupPath = '',
        [switch]$Quiet,
        [switch]$Force
    )

    $backupRoot = Get-SpoofStateBackupRoot
    $chosen = $null
    if ($BackupPath) {
        if (Test-Path -LiteralPath $BackupPath -PathType Container) { $chosen = Get-Item -LiteralPath $BackupPath }
        else {
            if (-not $Quiet) { Write-Host ((T 'Backup not found: {0}') -f $BackupPath) -ForegroundColor Red }
            return $null
        }
    } else {
        if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) {
            if (-not $Quiet) { Write-Host (T 'No spoof-state backups found.') -ForegroundColor Yellow }
            return $null
        }
        $entries = @(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^spoof_' } | Sort-Object LastWriteTime -Descending)
        if ($entries.Count -eq 0) {
            if (-not $Quiet) { Write-Host (T 'No spoof-state backups found.') -ForegroundColor Yellow }
            return $null
        }
        if ($Quiet -or $Force) {
            $chosen = $entries[0]
        } else {
            Write-Host ''
            Write-Host (T 'Spoof-state backups:') -ForegroundColor Cyan
            for ($i = 0; $i -lt $entries.Count; $i++) {
                $e = $entries[$i]
                Write-Host ("  [{0}] {1}  ({2})" -f ($i + 1), $e.Name, $e.LastWriteTime) -ForegroundColor White
            }
            $sel = Read-Host (T 'Select backup to restore (number)')
            if (-not ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $entries.Count)) {
                if (-not $Quiet) { Write-Host (T 'Invalid selection.') -ForegroundColor Red }
                return $null
            }
            $chosen = $entries[[int]$sel - 1]
        }
    }

    if (-not $chosen) { return $null }

    if (-not $Quiet -and -not $Force) {
        $ans = Read-Host "Restore spoof state from $($chosen.Name)? (y/N)"
        if ($ans -ne 'y' -and $ans -ne 'Y') {
            if (-not $Quiet) { Write-Host (T 'Cancelled.') -ForegroundColor Yellow }
            return $null
        }
    }

    # Pre-restore safety snapshot of the current state.
    $preBackup = $null
    try {
        $idx = ''
        $metaPath = Join-Path $chosen.FullName 'backup.json'
        if (Test-Path -LiteralPath $metaPath -PathType Leaf) {
            $m = Get-Content -LiteralPath $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($m.Index) { $idx = [string]$m.Index }
        }
        $preBackup = Backup-SpoofState -Index $idx -Reason 'pre-restore' -Quiet
    } catch { $preBackup = $null }

    $fileMap = @{}
    $metaPath = Join-Path $chosen.FullName 'backup.json'
    if (Test-Path -LiteralPath $metaPath -PathType Leaf) {
        try {
            $m = Get-Content -LiteralPath $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($m.FileMap) {
                foreach ($prop in $m.FileMap.PSObject.Properties) {
                    $fileMap[$prop.Name] = [string]$prop.Value
                }
            }
        } catch { Write-Debug "backup.json FileMap parse failed: $($_.Exception.Message)" }
    }

    $absentMap = @{}
    if ($m -and $m.PSObject.Properties.Name -contains 'AbsentFiles' -and $m.AbsentFiles) {
        foreach ($prop in $m.AbsentFiles.PSObject.Properties) {
            if ($prop.Value) { $absentMap[$prop.Name] = [string]$prop.Value }
        }
    }

    $restored = 0
    foreach ($file in @(Get-ChildItem -LiteralPath $chosen.FullName -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'backup.json' })) {
        $target = $fileMap[$file.Name]
        if (-not $target) { continue }
        try {
            $dir = Split-Path -Parent $target
            if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
            }
            Copy-Item -LiteralPath $file.FullName -Destination $target -Force -ErrorAction Stop
            $restored++
        } catch {
            if (-not $Quiet) { Write-Warning "Restore failed for ${target}: $($_.Exception.Message)" }
        }
    }

    # Files that did not exist in the backup are removed, so a restore
    # really returns the instance to its state at backup time.
    $removed = 0
    foreach ($rel in $absentMap.Keys) {
        $target = $absentMap[$rel]
        try {
            if (Test-Path -LiteralPath $target -PathType Leaf) {
                Remove-Item -LiteralPath $target -Force -ErrorAction Stop
                $removed++
            }
        } catch {
            if (-not $Quiet) { Write-Warning "Cleanup failed for ${target}: $($_.Exception.Message)" }
        }
    }

    if (-not $Quiet) {
        $summary = "Restored $restored file(s) from $($chosen.Name)."
        if ($removed -gt 0) { $summary += " Removed $removed file(s) that did not exist at backup time." }
        Write-Host $summary -ForegroundColor Green
        if ($preBackup) { Write-Host ((T 'Previous state saved to {0}') -f $preBackup) -ForegroundColor DarkGray }
    }
    return $chosen.FullName
}

# Aliases for the various names callers/tests may use.
function Backup-SimulationState { param([string]$Index = '', [string]$Reason = 'spoof', [switch]$Quiet) Backup-SpoofState -Index $Index -Reason $Reason -Quiet:$Quiet }
function Restore-SimulationState { param([string]$BackupPath = '', [switch]$Quiet, [switch]$Force) Restore-SpoofState -BackupPath $BackupPath -Quiet:$Quiet -Force:$Force }
function Backup-SimState { param([string]$Index = '', [string]$Reason = 'spoof', [switch]$Quiet) Backup-SpoofState -Index $Index -Reason $Reason -Quiet:$Quiet }
function Restore-SimState { param([string]$BackupPath = '', [switch]$Quiet, [switch]$Force) Restore-SpoofState -BackupPath $BackupPath -Quiet:$Quiet -Force:$Force }
function Backup-SpoofConfig { param([string]$Index = '', [string]$Reason = 'spoof', [switch]$Quiet) Backup-SpoofState -Index $Index -Reason $Reason -Quiet:$Quiet }
function Restore-SpoofConfig { param([string]$BackupPath = '', [switch]$Quiet, [switch]$Force) Restore-SpoofState -BackupPath $BackupPath -Quiet:$Quiet -Force:$Force }

function Wait-ADBOnline {
    param([string]$Index, [int]$MaxWait = 30)
    $elapsed = 0
    while ($elapsed -lt $MaxWait) {
        try {
            $test = & $MumuPath adb --vmindex $Index --cmd 'shell echo ok' 2>&1 | Out-String
            if ($test.Trim() -eq 'ok') { return $true }
        } catch { Write-Debug "Wait-ForAdb: $_" }
        Start-Sleep -Seconds 2
        $elapsed += 2
    }
    return $false
}

function Apply-SavedSim {
    param([string]$Index)
    $cfg = Get-SimConfig
    $entry = $cfg.$Index
    if (-not $entry) { return }
    $mcc    = $entry.mcc;  $mnc = $entry.mnc
    $cc     = $entry.cc;   $alpha = $entry.name
    if (-not $mcc -or -not $mnc -or -not $cc) { return }
    $numeric = "$mcc$mnc"
    $alphaShell = ConvertTo-ShellSafe $alpha
    # Wait for ADB to be online
    if (-not (Wait-ADBOnline -Index $Index -MaxWait 30)) {
        Write-Host ((T '  [{0}] ADB offline - skipping SIM auto-apply') -f $Index) -ForegroundColor DarkGray
        return
    }
    try {
        & $MumuPath adb --vmindex $Index --cmd "shell setprop persist.mumu.mccmnc $numeric" 2>&1 | Out-Null
        @(
            "setprop gsm.sim.operator.numeric $numeric"
            "setprop gsm.sim.operator.iso-country $cc"
            "setprop gsm.sim.operator.alpha `"$alphaShell`""
            "setprop gsm.operator.numeric $numeric"
            "setprop gsm.operator.iso-country $cc"
            "setprop gsm.operator.alpha `"$alphaShell`""
            "setprop gsm.sim.operator.isroaming false"
            "setprop gsm.operator.isroaming false"
        ) | ForEach-Object {
            & $MumuPath adb --vmindex $Index --cmd "shell $_" 2>&1 | Out-Null
        }
        & $MumuPath adb --vmindex $Index --cmd "shell settings put global mobile_operator $numeric" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $Index --cmd "shell settings put global operator_numeric $numeric" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $Index --cmd "shell settings put global operator_alpha `"$alphaShell`"" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $Index --cmd "shell settings put global sim_operator `"$alphaShell`"" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $Index --cmd "shell settings put global gsm_operator_alpha `"$alphaShell`"" 2>&1 | Out-Null
        # debug.tracing.mcc/mnc — emulator internal MCC/MNC
        & $MumuPath adb --vmindex $Index --cmd "shell setprop debug.tracing.mcc $($entry.mcc)" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $Index --cmd "shell setprop debug.tracing.mnc $($entry.mnc)" 2>&1 | Out-Null
        Write-Host ((T '  [{0}] SIM auto-applied: {1} ({2})') -f $Index, $alpha, $numeric) -ForegroundColor DarkGreen
    } catch {
        Write-Host ((T '  [{0}] SIM auto-apply failed: {1}') -f $Index, $_.Exception.Message) -ForegroundColor DarkYellow
    }
}

# --- GitHub token storage -------------------------------------------------
# Canonical store: .github-token.dpapi - a DPAPI-encrypted (CurrentUser scope)
# SecureString produced by ConvertFrom-SecureString. Only the same Windows
# user on the same machine can decrypt it; the plaintext token never touches
# disk. A legacy plaintext .github-token is migrated automatically and then
# deleted.

function ConvertFrom-SecureToken {
    param([Security.SecureString]$Secure)
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# Restrict .github-token.dpapi to this user + SYSTEM + Administrators.
# Without it a re-created file inherits the folder ACL (Authenticated Users:
# Modify), which is what a delete + [K] re-save would silently bring back.
function Set-TokenFileAcl {
    param([string]$Path)
    # icacls first: Set-Acl with an explicit, inheritance-free DACL needs
    # SeSecurityPrivilege on some hosts and failed with "The process does not
    # possess the 'SeSecurityPrivilege' privilege", so the token file kept the
    # folder ACL (Authenticated Users: Modify). icacls grants the same three
    # SIDs without that privilege; Set-Acl stays as the fallback.
    try {
        $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $icOut = & icacls.exe $Path /inheritance:r /grant:r "*$sid`:(F)" '*S-1-5-18:(F)' '*S-1-5-32-544:(F)' 2>&1
        if ($LASTEXITCODE -eq 0) { return }
        Write-Debug "icacls failed on $Path : $($icOut -join ' ')"
    } catch {
        Write-Debug "icacls threw on $Path : $($_.Exception.Message)"
    }
    try {
        $acl = New-Object System.Security.AccessControl.FileSecurity
        $acl.SetAccessRuleProtection($true, $false)   # explicit only, no inheritance
        $rights = [System.Security.AccessControl.FileSystemRights]::FullControl
        $allow  = [System.Security.AccessControl.AccessControlType]::Allow
        $sids = @(
            [System.Security.Principal.WindowsIdentity]::GetCurrent().User,
            (New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-18'),
            (New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544')
        )
        foreach ($sid in $sids) {
            $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sid, $rights, $allow)))
        }
        Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
    } catch {
        Write-Warning "Could not restrict permissions on $Path : $($_.Exception.Message)"
    }
}


# =========================================================================
# Archil token manager - built-in (menu entry [AT], DPAPI CurrentUser)
# Tokens live encrypted in .archil-tokens\tokens.dpapi next to this script
# (same store path/format as the former archil-token.ps1 companion).
# Plaintext is never written to disk and never printed.
# =========================================================================
$TokenDirX = [System.IO.Path]::Combine($ScriptDir, '.archil-tokens')
function Get-ArchilTokenStorePath {
    $baseDir = $ScriptDir
    if ([string]::IsNullOrEmpty($baseDir)) { $baseDir = $PSScriptRoot }
    if ([string]::IsNullOrEmpty($baseDir)) { $baseDir = (Get-Location).Path }
    return [System.IO.Path]::Combine($baseDir, '.archil-tokens', 'tokens.dpapi')
}
$script:ArchilTokenMetadata = @{
    'api-key' = @{ Label = 'Archil API key'; Hint = 'Starts with "key-". From https://console.archil.com/api-keys.' }
    'mount-token' = @{ Label = 'Archil mount token'; Hint = 'Often starts with "adt_". One-time mount token from SDK. Not the API key.' }
}

function ConvertTo-ArchilBytes {
    param([string]$Text, [System.Text.Encoding]$Encoding = [System.Text.Encoding]::UTF8)
    return $Encoding.GetBytes($Text)
}

function ConvertFrom-ArchilBytes {
    param([byte[]]$Data, [System.Text.Encoding]$Encoding = [System.Text.Encoding]::UTF8)
    return $Encoding.GetString($Data)
}

function Protect-ArchilBytes {
    param([byte[]]$Data, [string]$Description = '')
    $null = [Reflection.Assembly]::LoadWithPartialName('System.Security')
    # Signature is Protect(Byte[] userData, Byte[] optionalEntropy,
    # DataProtectionScope scope). There is no string-description overload on this
    # CLR, so pass $null entropy; description is stored as store metadata only.
    return [System.Security.Cryptography.ProtectedData]::Protect(
        $Data,
        $null,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
}

function Unprotect-ArchilBytes {
    param([byte[]]$Data)
    $null = [Reflection.Assembly]::LoadWithPartialName('System.Security')
    try {
        return [System.Security.Cryptography.ProtectedData]::Unprotect(
            $Data,
            $null,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    } catch {
        throw "Cannot decrypt the Archil token store. This is a CurrentUser DPAPI blob "
            + "and is not portable between machines/users. Re-create the token with "
            + "[S]tore from the menu instead of trying to read this file by hand."
    }
}

# ---- token store (one DPAPI blob per token, one per type) ----

# Metadata token map (type -> { label, hint }). Stored as JSON inside the
# plaintext bytes before DPAPI protects them, so the store stays human-friendly
# enough to inspect structure without ever leaking plaintext.

function Save-ArchilTokenStore {
    param([hashtable]$TokensByKey, [string]$Path = (Get-ArchilTokenStorePath))
    # rebuild a stable, sortable JSON blob from the metadata + encrypted payloads
    $out = @{}
    foreach ($k in $TokensByKey.Keys | Sort-Object) {
        $out[$k] = @{
            Label  = $script:ArchilTokenMetadata[$k].Label
            Cipher = [System.Convert]::ToBase64String($TokensByKey[$k].Cipher)
        }
    }
    $json = ConvertTo-Json -InputObject $out -Depth 6 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $protected = Protect-ArchilBytes -Data $bytes
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir) {
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    } else {
        # Fallback: derive directory by removing the final path component.
        $idx = $Path.LastIndexOf('\')
        if ($idx -gt 0) { $dir = $Path.Substring(0, $idx) }
        if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    }
    [System.IO.File]::WriteAllBytes($Path, $protected)
}

function Load-ArchilTokenStore {
    param([string]$Path = (Get-ArchilTokenStorePath))
    if (-not (Test-Path $Path)) {
        return @{}
    }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $plain = Unprotect-ArchilBytes -Data $bytes
    $json = [System.Text.Encoding]::UTF8.GetString($plain)
    $decoded = ConvertFrom-Json -InputObject $json
    $out = @{}
    foreach ($k in $decoded.PSObject.Properties.Name) {
        $meta = $script:ArchilTokenMetadata[$k]
        if ($null -eq $meta) { continue }
        $out[$k] = @{
            Label  = $meta.Label
            Cipher = [System.Convert]::FromBase64String($decoded.($k).Cipher)
        }
    }
    return $out
}

# ---- public commands ----

function Store-ArchilToken {
    <#
    .SYNOPSIS
        Store an Archil token (api-key or mount-token) encrypted under DPAPI.
    .DESCRIPTION
        Prompts for the token value once (console masking disabled for copy-paste;
        you can paste directly). The plaintext is encrypted immediately and only
        the DPAPI blob is written to disk.
    .EXAMPLE
        Store-ArchilToken -Type api-key
        Store-ArchilToken -Type mount-token -Force
    #>
    param(
        [ValidateSet('api-key', 'mount-token')]
        [Parameter(Position = 0, Mandatory = $true)]
        [string]$Type,

        [switch]$Force
    )

    $existing = (Load-ArchilTokenStore)[$Type]
    if ($null -ne $existing -and -not $Force) {
        Write-Host "A $($script:ArchilTokenMetadata[$Type].Label) is already stored."
        Write-Host "Run with -Force to overwrite it."
        return
    }

    Write-Host "Storing $($script:ArchilTokenMetadata[$Type].Label)."
    Write-Host "  Hint: $($script:ArchilTokenMetadata[$Type].Hint)"
    $label = $script:ArchilTokenMetadata[$Type].Label

    # Read value once; plain text exists only in memory for this duration.
    $value = Read-Host "Paste the $label (it will be encrypted immediately)"

    if ([string]::IsNullOrWhiteSpace($value)) {
        Write-Host "Empty input. Nothing stored."
        return
    }

    $bytes = ConvertTo-ArchilBytes -Text $value
    $cipher = Protect-ArchilBytes -Data $bytes -Description "Archil $Type token (CurrentUser)"

    $store = Load-ArchilTokenStore
    $store[$Type] = @{
        Label  = $script:ArchilTokenMetadata[$Type].Label
        Cipher = $cipher
    }
    Save-ArchilTokenStore -TokensByKey $store

    # Never print the value or the ciphertext.
    Write-Host "Stored $($script:ArchilTokenMetadata[$Type].Label) encrypted under DPAPI (CurrentUser)."
}

function Get-ArchilToken {
    <#
    .SYNOPSIS
        Decrypt and return the stored Archil token (plaintext in memory only).
    .DESCRIPTION
        Returns the plaintext token to the caller. This is the ONLY place it leaves
        the DPAPI blob, and it lives only in memory while the caller holds it.
        Never write the plaintext back to disk, never print it by default.
    .EXAMPLE
        $apiKey = Get-ArchilToken -Type api-key
        if ($apiKey) { ... } else { "No API key stored." }
    #>
    param(
        [ValidateSet('api-key', 'mount-token')]
        [Parameter(Mandatory = $true)]
        [string]$Type
    )

    $store = Load-ArchilTokenStore
    $entry = $store[$Type]
    if ($null -eq $entry) {
        Write-Warning "No stored $($script:ArchilTokenMetadata[$Type].Label)."
        return $null
    }
    try {
        $bytes = Unprotect-ArchilBytes -Data $entry.Cipher
        return ConvertFrom-ArchilBytes -Data $bytes
    } catch {
        Write-Error "Decryption failed for the stored $($script:ArchilTokenMetadata[$Type].Label): $_"
        return $null
    }
}

function Test-ArchilToken {
    <#
    .SYNOPSIS
        Return $true if a given token type is stored (encrypted) on disk.
    .EXAMPLE
        if (Test-ArchilToken -Type api-key) { ... }
    #>
    param(
        [ValidateSet('api-key', 'mount-token')]
        [Parameter(Mandatory = $true)]
        [string]$Type
    )
    $null -ne (Load-ArchilTokenStore)[$Type]
}

function Remove-ArchilToken {
    <#
    .SYNOPSIS
        Remove a stored Archil token (the DPAPI blob is deleted).
    .EXAMPLE
        Remove-ArchilToken -Type api-key
    #>
    param(
        [ValidateSet('api-key', 'mount-token')]
        [Parameter(Position = 0, Mandatory = $true)]
        [string]$Type
    )
    $store = Load-ArchilTokenStore
    if ($null -eq $store -or $null -eq $store[$Type]) {
        Write-Host "No stored $($script:ArchilTokenMetadata[$Type].Label) to remove."
        return
    }
    $store.Remove($Type)
    $remaining = if ($null -ne $store) { $store.Count } else { 0 }
    if ($remaining -gt 0) {
        Save-ArchilTokenStore -TokensByKey $store
    } else {
        # clean store file when nothing remains
        if (Test-Path (Get-ArchilTokenStorePath)) { Remove-Item -LiteralPath (Get-ArchilTokenStorePath) -Force }
        $children = if (Test-Path $TokenDirX) { Get-ChildItem $TokenDirX -ErrorAction SilentlyContinue } else { $null }
        if ($null -ne $children -and $children.Count -eq 0) {
            Remove-Item -LiteralPath $TokenDirX -Force
        }
    }
    Write-Host "Removed $($script:ArchilTokenMetadata[$Type].Label) from the encrypted store."
}

function Show-ArchilTokens {
    <#
    .SYNOPSIS
        List which token types are stored, without revealing any value.
    #>
    $store = Load-ArchilTokenStore
    if ($store.Count -eq 0) {
        Write-Host (T "No Archil tokens stored.")
        return
    }
    foreach ($k in $store.Keys | Sort-Object) {
        Write-Host "  [$( $k )] $($store[$k].Label) (encrypted)"
    }
}

# ---- public API ----
# Export-ModuleMember is only meaningful inside a real module. When the file is
# dot-sourced as a script (the common interactive/test usage here), functions are
# already in scope and this call would throw — so run it as a no-op best effort.

$script:ArchilSessionToken = ''
$script:ArchilSessionTokenType = ''

function Mask-ArchilToken {
    param([string]$Plain)
    if ([string]::IsNullOrEmpty($Plain)) { return '' }
    if ($Plain.Length -gt 8) { return $Plain.Substring(0, 4) + '****' + $Plain.Substring($Plain.Length - 4) }
    return '****'
}

function Test-ArchilTokenValue {
    param([string]$Plain, [string]$Type)
    if ([string]::IsNullOrWhiteSpace($Plain)) { return $null }
    $v = $Plain.Trim()
    if ($Type -eq 'api-key') {
        if ($v -match '^key-[A-Za-z0-9_\-]+$') { return @{ Format = 'key-' } }
        return $null
    }
    if ($Type -eq 'mount-token') {
        if ($v -match '^adt_[A-Za-z0-9_\-]+$') { return @{ Format = 'adt_' } }
        return $null
    }
    return $null
}

function Set-ArchilEphemeralToken {
    $type = ''
    while ($type -eq '') {
        Write-Host ''
        Write-Host (T '  Token type for this session:') -ForegroundColor DarkCyan
        Write-Host (T '    [A] API key     (key- from console.archil.com/api-keys)') -ForegroundColor DarkCyan
        Write-Host (T '    [M] Mount token (adt_..., one-time, one disk)') -ForegroundColor DarkCyan
        Write-Host (T '    [0] Cancel') -ForegroundColor DarkCyan
        $pick = (Read-Host (T 'Select token type')).Trim().ToLowerInvariant()
        if ($pick -eq 'a' -or $pick -eq 'api' -or $pick -eq 'api-key') { $type = 'api-key' }
        elseif ($pick -eq 'm' -or $pick -eq 'mount' -or $pick -eq 'mount-token' -or $pick -eq 'adt') { $type = 'mount-token' }
        elseif ($pick -eq '0') { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }
        else { Write-Host "Unknown choice '$pick'." -ForegroundColor Yellow }
    }
    Write-Host ''
    Write-Host (T 'Enter token (session only, not saved):') -ForegroundColor DarkCyan
    $sec = Read-Host -AsSecureString
    $plain = ConvertFrom-SecureToken $sec
    if ([string]::IsNullOrWhiteSpace($plain)) { Write-Host (T 'Cancelled (empty input).') -ForegroundColor Yellow; return }
    Write-Host (T 'Testing...') -ForegroundColor Yellow
    $u = Test-ArchilTokenValue -Plain $plain -Type $type
    if ($null -ne $u) {
        $script:ArchilSessionToken = $plain
        $script:ArchilSessionTokenType = $type
        Write-Host ("  Ephemeral token active: " + (Mask-ArchilToken $plain)) -ForegroundColor DarkCyan
        Write-Host ("  Type: " + $type) -ForegroundColor DarkCyan
        Write-Host (T '  Format looks right. Live proof: npm run check:archil') -ForegroundColor DarkCyan
        Write-Host (T '  Token will be lost when the menu exits (not saved to disk).') -ForegroundColor DarkCyan
    } else {
        Write-Host (T 'Token rejected (bad format for this type).') -ForegroundColor Red
    }
}

# ---- interactive menu (opt-in; run as:  & { Show-ArchilTokenMenu } ) ----
function Show-ArchilTokenMenu {
    <#
    .SYNOPSIS
        Interactive menu for storing / testing / removing / showing Archil tokens (DPAPI).
    .DESCRIPTION
        Same layout as the GitHub and GitFlic token managers: [1] Update,
        [2] Test, [3] Remove, [S] Show, [E] Session only, [0] Cancel.
        Never prints a full token value; only a mask. Test is a local format
        check (key- / adt_); the live proof is `npm run check:archil`.
        Run via:  & { Show-ArchilTokenMenu }
    .EXAMPLE
        & { Show-ArchilTokenMenu }
    #>
    while ($true) {
        Write-Host ""
        Write-Host (T "======================================") -ForegroundColor Cyan
        Write-Host (T "    Archil Token Manager (DPAPI)") -ForegroundColor Cyan
        Write-Host (T "======================================") -ForegroundColor Cyan
        Write-Host ""
        $store = Load-ArchilTokenStore
        $plain = $null
        $activeType = ''
        if ($script:ArchilSessionToken) {
            $plain = $script:ArchilSessionToken
            $activeType = $script:ArchilSessionTokenType
            Write-Host ("  Ephemeral token: " + (Mask-ArchilToken $plain) + " ($activeType, session only, not saved)") -ForegroundColor DarkCyan
        } else {
            foreach ($k in @('api-key', 'mount-token')) {
                if ($store.ContainsKey($k)) {
                    $cand = $null
                    try { $cand = Get-ArchilToken -Type $k -ErrorAction SilentlyContinue } catch { $cand = $null }
                    if ($cand) { $plain = $cand; $activeType = $k; break }
                }
            }
        }
        if ($plain) {
            Write-Host (T "  Token:   ") -NoNewline
            Write-Host (Mask-ArchilToken $plain) -ForegroundColor Green
            Write-Host "  Type:    $activeType" -ForegroundColor DarkGray
            $fmt = Test-ArchilTokenValue -Plain $plain -Type $activeType
            if ($null -ne $fmt) {
                Write-Host "  Format:  plausible ($($fmt.Format)...)" -ForegroundColor Green
            } else {
                Write-Host (T "  Format:  (does not look like this token type)") -ForegroundColor Yellow
            }
        } else {
            Write-Host (T "No tokens stored.") -ForegroundColor Yellow
        }
        if ($store.Count -gt 0) {
            Write-Host ""
            foreach ($k in $store.Keys | Sort-Object) { Write-Host "  [$($k.ToUpper())] $($store[$k].Label) (encrypted)" }
        }
        Write-Host ""
        Write-Host (T "  [1] Update token") -ForegroundColor Yellow
        Write-Host (T "  [2] Test token") -ForegroundColor Yellow
        Write-Host (T "  [3] Remove token (public repo)") -ForegroundColor Yellow
        Write-Host (T "  [S] Show stored token") -ForegroundColor Yellow
        Write-Host (T "  [E] Use token for this session only (not saved)") -ForegroundColor DarkCyan
        Write-Host (T "  [0] Cancel") -ForegroundColor Yellow
        Write-Host ""
        $choice = (Read-Host (T "Select option")).Trim().ToLowerInvariant()
        switch ($choice) {
            '1' {
                $kind = ''
                while ($kind -eq '') {
                    Write-Host ''
                    Write-Host (T '  Which token to update:') -ForegroundColor Yellow
                    Write-Host (T '    [A] API key     (key- from console.archil.com/api-keys)') -ForegroundColor Yellow
                    Write-Host (T '    [M] Mount token (adt_..., one-time, one disk)') -ForegroundColor Yellow
                    Write-Host (T '    [0] Cancel') -ForegroundColor Yellow
                    $pick = (Read-Host (T 'Select token type')).Trim().ToLowerInvariant()
                    if ($pick -eq 'a' -or $pick -eq 'api' -or $pick -eq 'api-key') { $kind = 'api-key' }
                    elseif ($pick -eq 'm' -or $pick -eq 'mount' -or $pick -eq 'mount-token' -or $pick -eq 'adt') { $kind = 'mount-token' }
                    elseif ($pick -eq '0') { break }
                    else { Write-Host "Unknown choice '$pick'." -ForegroundColor Yellow }
                }
                if ($kind) { Store-ArchilToken -Type $kind -Force }
            }
            '2' {
                if ($plain) {
                    $u2 = Test-ArchilTokenValue -Plain $plain -Type $activeType
                    if ($null -ne $u2) { Write-Host (T "Token format is valid. Live proof: npm run check:archil") -ForegroundColor Green }
                    else { Write-Host (T 'Token format is invalid for this type!') -ForegroundColor Red }
                } else { Write-Host (T "No token stored.") -ForegroundColor Yellow }
            }
            '3' {
                if ($store.Count -eq 0 -and -not $script:ArchilSessionToken) { Write-Host (T "No token stored.") -ForegroundColor Yellow }
                else {
                    foreach ($k in @('api-key', 'mount-token')) { if ($store.ContainsKey($k)) { Remove-ArchilToken -Type $k } }
                    $script:ArchilSessionToken = ''
                    $script:ArchilSessionTokenType = ''
                    Write-Host (T 'Token removed! Public repo access works without a token.') -ForegroundColor Green
                }
            }
            's' {
                if ($plain) {
                    Write-Host ("  Stored token (" + $activeType + "): " + (Mask-ArchilToken $plain)) -ForegroundColor Yellow
                    Write-Host (T "  Full value is not printed.") -ForegroundColor DarkGray
                } else { Write-Host (T "No token stored.") -ForegroundColor Yellow }
                Show-ArchilTokens
            }
            'e' { Set-ArchilEphemeralToken }
            '0' { return }
            default { Write-Host "Unknown choice '$choice'." -ForegroundColor Yellow }
        }
    }
}


# =========================================================================
# GitFlic token manager - built-in (menu entry [GF], DPAPI CurrentUser)
# Tokens live encrypted in .gitflic-tokens\tokens.dpapi next to this script.
# Plaintext is never written to disk and never printed. No companion file
# is needed for [GF] to work.
# =========================================================================
$script:GitFlicTokenMetadata = @{
    'api-token' = @{
        Label = 'GitFlic API token'
        Hint  = 'Personal access token from your GitFlic profile settings on gitflic.ru. REST API only - HTTPS git push needs a deploy-token or an SSH key.'
    }
    'deploy-token' = @{
        Label = 'GitFlic deploy token'
        Hint  = 'Project deploy token (project settings -> Deploy Tokens) with REPOSITORY_WRITE scope. Username for git = alias of the token creator.'
    }
}

function Get-GitFlicTokenStorePath {
    $baseDir = $ScriptDir
    if ([string]::IsNullOrEmpty($baseDir)) { $baseDir = $PSScriptRoot }
    if ([string]::IsNullOrEmpty($baseDir)) { $baseDir = (Get-Location).Path }
    return [System.IO.Path]::Combine($baseDir, '.gitflic-tokens', 'tokens.dpapi')
}

function Protect-GitFlicBytes {
    param([byte[]]$Data)
    $null = [Reflection.Assembly]::LoadWithPartialName('System.Security')
    return [System.Security.Cryptography.ProtectedData]::Protect($Data, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
}

function Unprotect-GitFlicBytes {
    param([byte[]]$Data)
    try {
        return [System.Security.Cryptography.ProtectedData]::Unprotect($Data, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    } catch {
        throw "Cannot decrypt the GitFlic token store. This is a CurrentUser DPAPI blob and is not portable between machines/users. Re-create the token with [S] from the [GF] menu instead of trying to read this file by hand."
    }
}

function Save-GitFlicTokenStore {
    param([hashtable]$TokensByKey, [string]$Path = (Get-GitFlicTokenStorePath))
    $out = @{}
    foreach ($k in $TokensByKey.Keys | Sort-Object) {
        $out[$k] = @{ Label = $script:GitFlicTokenMetadata[$k].Label; Cipher = [System.Convert]::ToBase64String($TokensByKey[$k].Cipher) }
    }
    $json = ConvertTo-Json -InputObject $out -Depth 6 -Compress
    $protected = Protect-GitFlicBytes -Data ([System.Text.Encoding]::UTF8.GetBytes($json))
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllBytes($Path, $protected)
}

function Load-GitFlicTokenStore {
    param([string]$Path = (Get-GitFlicTokenStorePath))
    if (-not (Test-Path $Path)) { return @{} }
    $plain = Unprotect-GitFlicBytes -Data ([System.IO.File]::ReadAllBytes($Path))
    $decoded = ([System.Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json)
    $out = @{}
    foreach ($k in $decoded.PSObject.Properties.Name) {
        $meta = $script:GitFlicTokenMetadata[$k]
        if ($null -eq $meta) { continue }
        $out[$k] = @{ Label = $meta.Label; Cipher = [System.Convert]::FromBase64String($decoded.($k).Cipher) }
    }
    return $out
}

function Store-GitFlicToken {
    param(
        [ValidateSet('api-token', 'deploy-token')]
        [Parameter(Position = 0, Mandatory = $true)][string]$Type,
        [switch]$Force
    )
    $existing = (Load-GitFlicTokenStore)[$Type]
    if ($null -ne $existing -and -not $Force) {
        Write-Host "A $($script:GitFlicTokenMetadata[$Type].Label) is already stored."
        Write-Host "Remove it first with [D], then store again."
        return
    }
    Write-Host "Storing $($script:GitFlicTokenMetadata[$Type].Label)."
    Write-Host "  Hint: $($script:GitFlicTokenMetadata[$Type].Hint)"
    $label = $script:GitFlicTokenMetadata[$Type].Label
    $value = Read-Host "Paste the $label (it will be encrypted immediately)"
    if ([string]::IsNullOrWhiteSpace($value)) { Write-Host "Empty input. Nothing stored."; return }
    $cipher = Protect-GitFlicBytes -Data ([System.Text.Encoding]::UTF8.GetBytes($value))
    $store = Load-GitFlicTokenStore
    $store[$Type] = @{ Label = $label; Cipher = $cipher }
    Save-GitFlicTokenStore -TokensByKey $store
    Write-Host "Stored $label encrypted under DPAPI (CurrentUser)."
}

function Get-GitFlicToken {
    param(
        [ValidateSet('api-token', 'deploy-token')]
        [Parameter(Mandatory = $true)][string]$Type
    )
    $entry = (Load-GitFlicTokenStore)[$Type]
    if ($null -eq $entry) { Write-Warning "No stored $($script:GitFlicTokenMetadata[$Type].Label)."; return $null }
    try { return [System.Text.Encoding]::UTF8.GetString((Unprotect-GitFlicBytes -Data $entry.Cipher)) }
    catch { Write-Error "Decryption failed for the stored $($script:GitFlicTokenMetadata[$Type].Label): $_"; return $null }
}

function Test-GitFlicToken {
    param(
        [ValidateSet('api-token', 'deploy-token')]
        [Parameter(Mandatory = $true)][string]$Type
    )
    $null -ne (Load-GitFlicTokenStore)[$Type]
}

function Remove-GitFlicToken {
    param(
        [ValidateSet('api-token', 'deploy-token')]
        [Parameter(Position = 0, Mandatory = $true)][string]$Type
    )
    $storePath = Get-GitFlicTokenStorePath
    $store = Load-GitFlicTokenStore
    if ($null -eq $store -or $null -eq $store[$Type]) { Write-Host "No stored $($script:GitFlicTokenMetadata[$Type].Label) to remove."; return }
    $store.Remove($Type)
    if ($store.Count -gt 0) { Save-GitFlicTokenStore -TokensByKey $store }
    else {
        if (Test-Path $storePath) { Remove-Item -LiteralPath $storePath -Force }
        $dir = [System.IO.Path]::GetDirectoryName($storePath)
        if ($dir -and (Test-Path $dir) -and -not (Get-ChildItem $dir -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $dir -Force }
    }
    Write-Host "Removed $($script:GitFlicTokenMetadata[$Type].Label) from the encrypted store."
}

function Show-GitFlicTokens {
    $store = Load-GitFlicTokenStore
    if ($store.Count -eq 0) { Write-Host (T "No GitFlic tokens stored."); return }
    foreach ($k in $store.Keys | Sort-Object) { Write-Host "  [$($k.ToUpper())] $($store[$k].Label) (encrypted)" }
}

$script:GitFlicSessionToken = ''
$script:GitFlicSessionTokenType = ''

function Mask-GitFlicToken {
    param([string]$Plain)
    if ([string]::IsNullOrEmpty($Plain)) { return '' }
    if ($Plain.Length -gt 8) { return $Plain.Substring(0, 4) + '****' + $Plain.Substring($Plain.Length - 4) }
    return '****'
}

function Test-GitFlicTokenValue {
    # True when GitFlic accepts the token. The REST API call is GET /user/me
    # with the token header; it never writes the token to disk or logs.
    param([string]$Plain)
    if ([string]::IsNullOrWhiteSpace($Plain)) { return $null }
    try {
        $resp = Invoke-RestMethod -Uri 'https://api.gitflic.ru/user/me' -Method Get -Headers @{ Authorization = ('token ' + $Plain) } -TimeoutSec 20 -ErrorAction Stop
        if ($resp -and ($resp.username -or $resp.login)) { return $resp }
        return $null
    } catch { return $null }
}

function Set-GitFlicEphemeralToken {
    # Session-only token, like Set-EphemeralToken for GitHub: validate, keep
    # in memory only, never write to disk. Ask which type to use.
    $type = ''
    while ($type -eq '') {
        Write-Host ''
        Write-Host (T '  Token type for this session:') -ForegroundColor DarkCyan
        Write-Host (T '    [A] API token        (REST API, /user/me)') -ForegroundColor DarkCyan
        Write-Host (T '    [P] Deploy token     (project token, REPOSITORY_WRITE)') -ForegroundColor DarkCyan
        Write-Host (T '    [0] Cancel') -ForegroundColor DarkCyan
        $pick = (Read-Host (T 'Select token type')).Trim().ToLowerInvariant()
        if ($pick -eq 'a' -or $pick -eq 'api' -or $pick -eq 'api-token') { $type = 'api-token' }
        elseif ($pick -eq 'p' -or $pick -eq 'deploy' -or $pick -eq 'deploy-token') { $type = 'deploy-token' }
        elseif ($pick -eq '0') { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }
        else { Write-Host "Unknown choice '$pick'." -ForegroundColor Yellow }
    }
    Write-Host ''
    Write-Host (T 'Enter token (session only, not saved):') -ForegroundColor DarkCyan
    $sec = Read-Host -AsSecureString
    $plain = ConvertFrom-SecureToken $sec
    if ([string]::IsNullOrWhiteSpace($plain)) { Write-Host (T 'Cancelled (empty input).') -ForegroundColor Yellow; return }
    Write-Host (T 'Testing...') -ForegroundColor Yellow
    $user = Test-GitFlicTokenValue -Plain $plain
    if ($user) {
        $script:GitFlicSessionToken = $plain
        $script:GitFlicSessionTokenType = $type
        $name = $user.username; if (-not $name) { $name = $user.login }
        Write-Host ("  Ephemeral token active: " + (Mask-GitFlicToken $plain)) -ForegroundColor DarkCyan
        Write-Host ("  Type: " + $type) -ForegroundColor DarkCyan
        if ($name) { Write-Host "  User: $name" -ForegroundColor DarkCyan }
        Write-Host (T '  Token will be lost when the menu exits (not saved to disk).') -ForegroundColor DarkCyan
    } else {
        Write-Host (T 'Token rejected by GitFlic.') -ForegroundColor Red
    }
}

function Show-GitFlicTokenMenu {
    while ($true) {
        Write-Host ""
        Write-Host (T "======================================") -ForegroundColor Cyan
        Write-Host (T "    GitFlic Token Manager (DPAPI)") -ForegroundColor Cyan
        Write-Host (T "======================================") -ForegroundColor Cyan
        Write-Host ""
        $store = Load-GitFlicTokenStore
        $user = $null
        $plain = $null
        $activeType = ''
        if ($script:GitFlicSessionToken) {
            $plain = $script:GitFlicSessionToken
            $activeType = $script:GitFlicSessionTokenType
            Write-Host ("  Ephemeral token: " + (Mask-GitFlicToken $plain) + " ($activeType, session only, not saved)") -ForegroundColor DarkCyan
        } else {
            # A deploy token is scoped to its project: /user/me rejects it
            # (403) while the api-token answers 200. Probe both types and
            # show the one GitFlic accepts; if none answers, fall back to
            # the first stored type so the menu still shows a mask.
            $fallbackPlain = $null; $fallbackType = ''
            foreach ($k in @('api-token', 'deploy-token')) {
                if ($store.ContainsKey($k)) {
                    $cand = $null
                    try { $cand = Get-GitFlicToken -Type $k -ErrorAction SilentlyContinue } catch { $cand = $null }
                    if (-not $cand) { continue }
                    if (-not $fallbackPlain) { $fallbackPlain = $cand; $fallbackType = $k }
                    $cu = Test-GitFlicTokenValue -Plain $cand
                    if ($cu) { $plain = $cand; $activeType = $k; $user = $cu; break }
                }
            }
            if (-not $plain -and $fallbackPlain) { $plain = $fallbackPlain; $activeType = $fallbackType }
        }
        if ($plain) {
            Write-Host (T "  Token:   ") -NoNewline
            Write-Host (Mask-GitFlicToken $plain) -ForegroundColor Green
            Write-Host "  Type:    $activeType" -ForegroundColor DarkGray
            if (-not $user) { try { $user = Test-GitFlicTokenValue -Plain $plain } catch { $user = $null } }
            if ($user) {
                $name = $user.username; if (-not $name) { $name = $user.login }
                if ($name) { Write-Host "  User:    $name" -ForegroundColor Green }
            } else {
                Write-Host (T "  Token:   (INVALID or no answer from gitflic.ru)") -ForegroundColor Red
            }
        } else {
            Write-Host (T "No tokens stored.") -ForegroundColor Yellow
        }
        if ($store.Count -gt 0) {
            Write-Host ""
            foreach ($k in $store.Keys | Sort-Object) { Write-Host "  [$($k.ToUpper())] $($store[$k].Label) (encrypted)" }
        }
        Write-Host ""
        Write-Host (T "  [1] Update token") -ForegroundColor Yellow
        Write-Host (T "  [2] Test token") -ForegroundColor Yellow
        Write-Host (T "  [3] Remove token (public repo)") -ForegroundColor Yellow
        Write-Host (T "  [S] Show stored token") -ForegroundColor Yellow
        Write-Host (T "  [E] Use token for this session only (not saved)") -ForegroundColor DarkCyan
        Write-Host (T "  [0] Cancel") -ForegroundColor Yellow
        Write-Host ""
        $choice = (Read-Host (T "Select option")).Trim().ToLowerInvariant()
        switch ($choice) {
            '1' {
                $kind = ''
                while ($kind -eq '') {
                    Write-Host ''
                    Write-Host (T '  Which token to update:') -ForegroundColor Yellow
                    Write-Host (T '    [A] API token        (REST API)') -ForegroundColor Yellow
                    Write-Host (T '    [P] Deploy token     (project token, REPOSITORY_WRITE)') -ForegroundColor Yellow
                    Write-Host (T '    [0] Cancel') -ForegroundColor Yellow
                    $pick = (Read-Host (T 'Select token type')).Trim().ToLowerInvariant()
                    if ($pick -eq 'a' -or $pick -eq 'api' -or $pick -eq 'api-token') { $kind = 'api-token' }
                    elseif ($pick -eq 'p' -or $pick -eq 'deploy' -or $pick -eq 'deploy-token') { $kind = 'deploy-token' }
                    elseif ($pick -eq '0') { break }
                    else { Write-Host "Unknown choice '$pick'." -ForegroundColor Yellow }
                }
                if ($kind) { Store-GitFlicToken -Type $kind -Force }
            }
            '2' {
                if ($plain) {
                    $u2 = Test-GitFlicTokenValue -Plain $plain
                    if ($u2) {
                        $n2 = $u2.username; if (-not $n2) { $n2 = $u2.login }
                        if ($n2) { Write-Host "Token is valid for user: $n2" -ForegroundColor Green } else { Write-Host (T "Token is valid.") -ForegroundColor Green }
                    } else { Write-Host (T 'Token is invalid or expired!') -ForegroundColor Red }
                } else { Write-Host (T "No token stored.") -ForegroundColor Yellow }
            }
            '3' {
                if ($store.Count -eq 0 -and -not $script:GitFlicSessionToken) { Write-Host (T "No token stored.") -ForegroundColor Yellow }
                else {
                    foreach ($k in @('api-token', 'deploy-token')) { if ($store.ContainsKey($k)) { Remove-GitFlicToken -Type $k } }
                    $script:GitFlicSessionToken = ''
                    $script:GitFlicSessionTokenType = ''
                    Write-Host (T 'Token removed! Public repo access works without a token.') -ForegroundColor Green
                }
            }
            's' {
                if ($plain) {
                    Write-Host ("  Stored token (" + $activeType + "): " + (Mask-GitFlicToken $plain)) -ForegroundColor Yellow
                    Write-Host (T "  Full value is not printed.") -ForegroundColor DarkGray
                } else { Write-Host (T "No token stored.") -ForegroundColor Yellow }
                Show-GitFlicTokens
            }
            'e' { Set-GitFlicEphemeralToken }
            '0' { return }
            default { Write-Host "Unknown choice '$choice'." -ForegroundColor Yellow }
        }
    }
}

# =========================================================================
# GitLab token manager - built-in (menu entry [GL], DPAPI CurrentUser)
# Tokens live encrypted in .gitlab-tokens\tokens.dpapi next to this script.
# Plaintext is never written to disk and never printed. No companion file
# is needed for [GL] to work.
# =========================================================================
$script:GitLabTokenMetadata = @{
    'api-token' = @{
        Label = 'GitLab access token'
        Hint  = 'Personal, project or group access token with api/read_api scope from GitLab User Settings -> Access tokens. Also used for git clone and updates.'
    }
}

function Get-GitLabTokenStorePath {
    $baseDir = $ScriptDir
    if ([string]::IsNullOrEmpty($baseDir)) { $baseDir = $PSScriptRoot }
    if ([string]::IsNullOrEmpty($baseDir)) { $baseDir = (Get-Location).Path }
    return [System.IO.Path]::Combine($baseDir, '.gitlab-tokens', 'tokens.dpapi')
}

function Protect-GitLabBytes {
    param([byte[]]$Data)
    $null = [Reflection.Assembly]::LoadWithPartialName('System.Security')
    return [System.Security.Cryptography.ProtectedData]::Protect($Data, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
}

function Unprotect-GitLabBytes {
    param([byte[]]$Data)
    try {
        return [System.Security.Cryptography.ProtectedData]::Unprotect($Data, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    } catch {
        throw "Cannot decrypt the GitLab token store. This is a CurrentUser DPAPI blob and is not portable between machines/users. Re-create the token with [S] from the [GL] menu instead of trying to read this file by hand."
    }
}

function Save-GitLabTokenStore {
    param([hashtable]$TokensByKey, [string]$Path = (Get-GitLabTokenStorePath))
    $out = @{}
    foreach ($k in $TokensByKey.Keys | Sort-Object) {
        $out[$k] = @{ Label = $script:GitLabTokenMetadata[$k].Label; Cipher = [System.Convert]::ToBase64String($TokensByKey[$k].Cipher) }
    }
    $json = ConvertTo-Json -InputObject $out -Depth 6 -Compress
    $protected = Protect-GitLabBytes -Data ([System.Text.Encoding]::UTF8.GetBytes($json))
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllBytes($Path, $protected)
}

function Load-GitLabTokenStore {
    param([string]$Path = (Get-GitLabTokenStorePath))
    if (-not (Test-Path $Path)) { return @{} }
    $plain = Unprotect-GitLabBytes -Data ([System.IO.File]::ReadAllBytes($Path))
    $decoded = ([System.Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json)
    $out = @{}
    foreach ($k in $decoded.PSObject.Properties.Name) {
        $meta = $script:GitLabTokenMetadata[$k]
        if ($null -eq $meta) { continue }
        $out[$k] = @{ Label = $meta.Label; Cipher = [System.Convert]::FromBase64String($decoded.($k).Cipher) }
    }
    return $out
}

function Store-GitLabToken {
    param(
        [ValidateSet('api-token')]
        [Parameter(Position = 0, Mandatory = $true)][string]$Type,
        [switch]$Force
    )
    $existing = (Load-GitLabTokenStore)[$Type]
    if ($null -ne $existing -and -not $Force) {
        Write-Host "A $($script:GitLabTokenMetadata[$Type].Label) is already stored."
        Write-Host "Remove it first with [3], then store again."
        return
    }
    Write-Host "Storing $($script:GitLabTokenMetadata[$Type].Label)."
    Write-Host "  Hint: $($script:GitLabTokenMetadata[$Type].Hint)"
    $label = $script:GitLabTokenMetadata[$Type].Label
    $value = Read-Host "Paste the $label (it will be encrypted immediately)"
    if ([string]::IsNullOrWhiteSpace($value)) { Write-Host "Empty input. Nothing stored."; return }
    $cipher = Protect-GitLabBytes -Data ([System.Text.Encoding]::UTF8.GetBytes($value))
    $store = Load-GitLabTokenStore
    $store[$Type] = @{ Label = $label; Cipher = $cipher }
    Save-GitLabTokenStore -TokensByKey $store
    Write-Host "Stored $label encrypted under DPAPI (CurrentUser)."
}

function Get-GitLabToken {
    param(
        [ValidateSet('api-token')]
        [Parameter(Mandatory = $true)][string]$Type
    )
    $entry = (Load-GitLabTokenStore)[$Type]
    if ($null -eq $entry) { Write-Warning "No stored $($script:GitLabTokenMetadata[$Type].Label)."; return $null }
    try { return [System.Text.Encoding]::UTF8.GetString((Unprotect-GitLabBytes -Data $entry.Cipher)) }
    catch { Write-Error "Decryption failed for the stored $($script:GitLabTokenMetadata[$Type].Label): $_"; return $null }
}

function Test-GitLabToken {
    param(
        [ValidateSet('api-token')]
        [Parameter(Mandatory = $true)][string]$Type
    )
    $null -ne (Load-GitLabTokenStore)[$Type]
}

function Remove-GitLabToken {
    param(
        [ValidateSet('api-token')]
        [Parameter(Position = 0, Mandatory = $true)][string]$Type
    )
    $storePath = Get-GitLabTokenStorePath
    $store = Load-GitLabTokenStore
    if ($null -eq $store -or $null -eq $store[$Type]) { Write-Host "No stored $($script:GitLabTokenMetadata[$Type].Label) to remove."; return }
    $store.Remove($Type)
    if ($store.Count -gt 0) { Save-GitLabTokenStore -TokensByKey $store }
    else {
        if (Test-Path $storePath) { Remove-Item -LiteralPath $storePath -Force }
        $dir = [System.IO.Path]::GetDirectoryName($storePath)
        if ($dir -and (Test-Path $dir) -and -not (Get-ChildItem $dir -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $dir -Force }
    }
    Write-Host "Removed $($script:GitLabTokenMetadata[$Type].Label) from the encrypted store."
}

function Show-GitLabTokens {
    $store = Load-GitLabTokenStore
    if ($store.Count -eq 0) { Write-Host (T "No GitLab tokens stored."); return }
    foreach ($k in $store.Keys | Sort-Object) { Write-Host "  [$($k.ToUpper())] $($store[$k].Label) (encrypted)" }
}

$script:GitLabSessionToken = ''

function Mask-GitLabToken {
    param([string]$Plain)
    if ([string]::IsNullOrEmpty($Plain)) { return '' }
    if ($Plain.Length -gt 8) { return $Plain.Substring(0, 4) + '****' + $Plain.Substring($Plain.Length - 4) }
    return '****'
}

function Get-GitLabTokenApiBase {
    # Server used for token validation: GitLabUrl from mumu-ui.settings.json
    # (https only, http only for loopback), gitlab.com otherwise.
    $base = 'https://gitlab.com'
    try {
        $dir = $ScriptDir
        if ([string]::IsNullOrEmpty($dir)) { $dir = $PSScriptRoot }
        if ([string]::IsNullOrEmpty($dir)) { $dir = (Get-Location).Path }
        $settingsPath = Join-Path $dir 'mumu-ui.settings.json'
        if (Test-Path -LiteralPath $settingsPath -PathType Leaf) {
            $sj = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
            $b = ([string]$sj.GitLabUrl).Trim().TrimEnd('/')
            if ($b -match '^https://[^\s''"<>]+$' -or $b -match '^http://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$') { $base = $b } # DevSkim: ignore DS137138,DS162092
        }
    } catch { Write-Debug "GitLab token API base read failed: $($_.Exception.Message)" }
    return $base
}

function Test-GitLabTokenValue {
    # True when GitLab accepts the token. GET /api/v4/user with the token in
    # the PRIVATE-TOKEN header; the token is never put in the URL or logged.
    param([string]$Plain, [string]$BaseUrl = '')
    if ([string]::IsNullOrWhiteSpace($Plain)) { return $null }
    $base = $BaseUrl
    if (-not $base) { $base = Get-GitLabTokenApiBase }
    try {
        $resp = Invoke-RestMethod -Uri "$base/api/v4/user" -Method Get -Headers @{ 'PRIVATE-TOKEN' = $Plain } -TimeoutSec 20 -ErrorAction Stop
        if ($resp -and ($resp.username -or $resp.name -or $resp.id)) { return $resp }
        return $null
    } catch { return $null }
}

function Set-GitLabEphemeralToken {
    # Session-only token: validate, keep in memory only, never write to disk.
    Write-Host ''
    Write-Host (T 'Enter GitLab token (session only, not saved):') -ForegroundColor DarkCyan
    $sec = Read-Host -AsSecureString
    $plain = ConvertFrom-SecureToken $sec
    if ([string]::IsNullOrWhiteSpace($plain)) { Write-Host (T 'Cancelled (empty input).') -ForegroundColor Yellow; return }
    Write-Host (T 'Testing...') -ForegroundColor Yellow
    $user = Test-GitLabTokenValue -Plain $plain
    if ($user) {
        $script:GitLabSessionToken = $plain
        Write-Host ("  Ephemeral token active: " + (Mask-GitLabToken $plain)) -ForegroundColor DarkCyan
        if ($user.username) { Write-Host "  User: $($user.username)" -ForegroundColor DarkCyan }
        Write-Host (T '  Token will be lost when the menu exits (not saved to disk).') -ForegroundColor DarkCyan
    } else {
        Write-Host (T 'Token rejected by GitLab.') -ForegroundColor Red
    }
}

function Show-GitLabTokenMenu {
    while ($true) {
        Write-Host ""
        Write-Host (T "======================================") -ForegroundColor Cyan
        Write-Host (T "    GitLab Token Manager (DPAPI)") -ForegroundColor Cyan
        Write-Host (T "======================================") -ForegroundColor Cyan
        Write-Host ""
        $store = Load-GitLabTokenStore
        $user = $null
        $plain = $null
        if ($script:GitLabSessionToken) {
            $plain = $script:GitLabSessionToken
            Write-Host ("  Ephemeral token: " + (Mask-GitLabToken $plain) + " (session only, not saved)") -ForegroundColor DarkCyan
        } else {
            $stored = $null
            try { $stored = Get-GitLabToken -Type 'api-token' -ErrorAction SilentlyContinue } catch { $stored = $null }
            if ($stored) { $plain = $stored }
        }
        if ($plain) {
            Write-Host (T "  Token:   ") -NoNewline
            Write-Host (Mask-GitLabToken $plain) -ForegroundColor Green
            if (-not $user) { try { $user = Test-GitLabTokenValue -Plain $plain } catch { $user = $null } }
            if ($user) {
                if ($user.username) { Write-Host "  User:    $($user.username)" -ForegroundColor Green }
            } else {
                Write-Host (T "  Token:   (INVALID or no answer from GitLab)") -ForegroundColor Red
            }
        } else {
            Write-Host (T "No tokens stored.") -ForegroundColor Yellow
        }
        if ($store.Count -gt 0) {
            Write-Host ""
            foreach ($k in $store.Keys | Sort-Object) { Write-Host "  [$($k.ToUpper())] $($store[$k].Label) (encrypted)" }
        }
        Write-Host ""
        Write-Host (T "  [1] Update token") -ForegroundColor Yellow
        Write-Host (T "  [2] Test token") -ForegroundColor Yellow
        Write-Host (T "  [3] Remove token (public repo)") -ForegroundColor Yellow
        Write-Host (T "  [S] Show stored token") -ForegroundColor Yellow
        Write-Host (T "  [E] Use token for this session only (not saved)") -ForegroundColor DarkCyan
        Write-Host (T "  [0] Cancel") -ForegroundColor Yellow
        Write-Host ""
        $choice = (Read-Host (T "Select option")).Trim().ToLowerInvariant()
        switch ($choice) {
            '1' { Store-GitLabToken -Type 'api-token' -Force }
            '2' {
                if ($plain) {
                    $u2 = Test-GitLabTokenValue -Plain $plain
                    if ($u2) {
                        if ($u2.username) { Write-Host "Token is valid for user: $($u2.username)" -ForegroundColor Green } else { Write-Host (T "Token is valid.") -ForegroundColor Green }
                    } else { Write-Host (T 'Token is invalid or expired!') -ForegroundColor Red }
                } else { Write-Host (T "No token stored.") -ForegroundColor Yellow }
            }
            '3' {
                if ($store.Count -eq 0 -and -not $script:GitLabSessionToken) { Write-Host (T "No token stored.") -ForegroundColor Yellow }
                else {
                    if ($store.ContainsKey('api-token')) { Remove-GitLabToken -Type 'api-token' }
                    $script:GitLabSessionToken = ''
                    Write-Host (T 'Token removed! Public repo access works without a token.') -ForegroundColor Green
                }
            }
            's' {
                if ($plain) {
                    Write-Host ("  Stored token (api-token): " + (Mask-GitLabToken $plain)) -ForegroundColor Yellow
                    Write-Host (T "  Full value is not printed.") -ForegroundColor DarkGray
                } else { Write-Host (T "No token stored.") -ForegroundColor Yellow }
                Show-GitLabTokens
            }
            'e' { Set-GitLabEphemeralToken }
            '0' { return }
            default { Write-Host "Unknown choice '$choice'." -ForegroundColor Yellow }
        }
    }
}

# =========================================================================
# Менеджер GitHub-токена — чтение (DPAPI-шифрование)
# =========================================================================
function Get-GitHubToken {
    if (Test-Path -LiteralPath $DpapiTokenFile -PathType Leaf) {
        try {
            $raw = (Get-Content -LiteralPath $DpapiTokenFile -Raw -Encoding UTF8).Trim()
            $sec = $raw | ConvertTo-SecureString -ErrorAction Stop
            return (ConvertFrom-SecureToken $sec)
        } catch {
            Write-Warning "Cannot decrypt $DpapiTokenFile (moved between machines/users?). Re-save the token via menu option [K]."
            # NOTE: the DPAPI blob is user/machine-scoped and not portable by hand. If the
            # stored .github-token.dpapi becomes unreadable (e.g. moved between machines/users
            # or corrupted), do not hand-edit or try to decrypt it outside the script; re-save
            # the token via menu [K] so it is recreated through this code path.
            return ''
        }
    }
    if (Test-Path -LiteralPath $TokenFile -PathType Leaf) {
        $plain = ([System.IO.File]::ReadAllText($TokenFile)).Trim()
        if ($plain) { Initialize-TokenStorage -Plain $plain }
        return $plain
    }
    return ''
}

function Remove-InstallZoneMark {
    # Mark-of-the-Web: a folder unpacked from a downloaded ZIP carries a
    # Zone.Identifier stream on every file, and Windows then asks
    # "Не удается проверить издателя" for each .cmd and .ps1. A .cmd cannot be
    # code-signed at all, so dropping the zone mark is the only fix (it is what
    # Unblock-File does). Returns the number of files unblocked.
    param([string]$Dir)
    $count = 0
    try {
        foreach ($f in @(Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue)) {
            $zone = Get-Item -LiteralPath $f.FullName -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue
            if (-not $zone) { continue }
            Unblock-File -LiteralPath $f.FullName -ErrorAction SilentlyContinue
            $count++
        }
    } catch {
        Write-Debug "Zone mark cleanup failed: $($_.Exception.Message)"
    }
    return $count
}

function Initialize-TokenStorage {
    # One-time migration: encrypt an existing legacy plaintext token with DPAPI,
    # then wipe its contents and delete the file. The script NEVER writes
    # plaintext tokens itself; this path only consumes pre-existing ones.
    param([string]$Plain)
    try {
        $sec = ConvertTo-SecureString $Plain -AsPlainText -Force
        ConvertFrom-SecureString -SecureString $sec |
            Set-Content -LiteralPath $DpapiTokenFile -Force -ErrorAction Stop
        Set-TokenFileAcl -Path $DpapiTokenFile
        if (Test-Path -LiteralPath $TokenFile -PathType Leaf) {
            try {
                # Best-effort secure wipe before unlink
                $len = [Math]::Max((Get-Item -LiteralPath $TokenFile).Length, 16)
                [System.IO.File]::WriteAllText($TokenFile, ('0' * $len))
            } catch {
                Write-Warning "Token file wipe failed: $($_.Exception.Message)"
            }
            Remove-Item -LiteralPath $TokenFile -Force -ErrorAction SilentlyContinue
        }
        Write-Host '  Token migrated to encrypted storage (.github-token.dpapi); plaintext file wiped and removed.' -ForegroundColor DarkGray
    } catch {
        Write-Warning "Could not migrate token to encrypted storage: $($_.Exception.Message)"
        Write-Warning 'The plaintext .github-token file was left untouched. Re-save via menu option [K].'
    }
    # NOTE: the DPAPI blob is user/machine-scoped and not portable by hand. If the
    # stored .github-token.dpapi becomes unreadable (e.g. moved between machines/users
    # or corrupted), do not hand-edit or try to decrypt it outside the script; re-save
    # the token via menu [K] so it is recreated through this code path.
}

$InstalledVersion = $null

# --- [WN] MuMu network + updater watcher (read-only, opt-in) -----------------
# All watcher state is script-scoped; nothing here touches firewall, proxy,
# DNS or routes - the watcher only reads process/network tables and writes
# its own log file.
$script:WatcherStopRequested = $false
$script:WatcherConsoleMode   = $false
$script:WatcherLogFile       = 'C:\test\mumu-network-update.txt'   # falls back to %TEMP% if the folder cannot be created
# Declared here (not lazily) for the same Set-StrictMode reason as the ETag
# session tables below: an unset script-scoped read is a terminating error.
$script:WatcherExeCache      = @{}

$GitHubToken = Get-GitHubToken

# Force TLS 1.2+ (PowerShell 5.1 defaults fail against GitHub with
# "The underlying connection was closed: An unexpected error occurred on a send.")
try {
    [Net.ServicePointManager]::SecurityProtocol = ([Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12) # DevSkim: ignore DS440020,DS440001 - PS 5.1 requires an explicit TLS 1.2 opt-in; PS 7 negotiates it by OS default
} catch {
    Write-Warning "TLS 1.2 enable failed: $($_.Exception.Message)" # DevSkim: ignore DS440001 - prose mention, not a protocol setting (the setting line above carries the rule suppression)
}

# Resolve a tag (or any ref) to the commit SHA it names (issue #22).
# Annotated tags need one extra dereference through /git/tags/<sha>.
# Calls Invoke-GitHubGet, which never routes /git/ URLs through the
# contents rewrite - no recursion. Returns the 40-hex SHA or $null.
function Resolve-GitRefSha {
    param([string]$RepoPart, [string]$Ref, [int]$TimeoutSec = 15)
    try {
        $j = Invoke-GitHubGet "https://api.github.com/repos/$RepoPart/git/ref/tags/$Ref" $TimeoutSec
        if (-not $j) { return $null }
        $o = $j | ConvertFrom-Json
        if (-not $o.object -or -not $o.object.sha) { return $null }
        if ($o.object.type -eq 'tag') {
            $j2 = Invoke-GitHubGet "https://api.github.com/repos/$RepoPart/git/tags/$($o.object.sha)" $TimeoutSec
            if (-not $j2) { return $null }
            $o2 = $j2 | ConvertFrom-Json
            if ($o2.object -and $o2.object.sha) { return $o2.object.sha }
            return $null
        }
        return $o.object.sha
    } catch {
        Write-Debug "Resolve-GitRefSha failed for ${Ref}: $($_.Exception.Message)"
        return $null
    }
}

# Retry flags for curl calls. curl's own --retry ignores TLS handshake
# failures (exit 35) - the flaky-network class behind "Update check failed
# (exit 35)" (v1.21.9). --retry-all-errors makes it retry transport-level
# errors too, but the option exists only since curl 7.71 and older builds
# abort on unknown options - probe once, degrade to plain --retry.
# Returns $true when the given curl accepts --retry-all-errors (curl >= 7.71).
# Probing with a real call: an unknown option makes curl exit 2 before any
# network activity; any other outcome (success or a network error like exit
# 35) means the option was accepted. Missing curl -> catch -> $false, which
# degrades every caller to plain --retry. ProbeUrl is injectable for tests.
# Known GitHub API addresses, used when the local DNS answer for
# api.github.com is wrong. Field case: the name resolved to 217.60.179.6 (a
# foreign address) and every TLS handshake hung, so [K] reported "GitHub did
# not respond" for a valid token and the update check never finished. The
# fallback keeps the URL and the certificate check on api.github.com, so a
# wrong address can only fail the handshake - it can never impersonate GitHub.
$script:GitHubApiIps = @('140.82.121.6', '140.82.114.6', '140.82.112.6', '140.82.113.6')
# Set by Test-GitHubApiFast: $false means the plain name is unusable, so every
# API call skips the direct attempt (it would cost a full timeout) and goes
# straight to the pinned addresses.
$script:GitHubApiDirectOk = $null

# Fast reachability probe for api.github.com. On a host that cannot open a TLS
# connection to the API, the retry loops and the revocation probes below spend
# minutes before they give up: the console sat on "Update check (read-only)..."
# and the menu never appeared (field report). One short curl without retries
# answers "can we talk to the API at all" in a few seconds, once per start.
function Test-GitHubApiFast {
    param([int]$TimeoutSec = 4)
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    # No curl: let the normal path make and report the attempt itself.
    if (-not $curl) { return $true }
    $tmpOut = Join-Path ([IO.Path]::GetTempPath()) ('gh_probe_' + [Guid]::NewGuid().ToString('N'))
    try {
        foreach ($ip in (@('') + $script:GitHubApiIps)) {
            $resolveArgs = if ($ip) { @('--resolve', "api.github.com:443:$ip") } else { @() }
            $code = & $curl.Source -s -o $tmpOut @resolveArgs --connect-timeout $TimeoutSec --max-time $TimeoutSec -w '%{http_code}' 'https://api.github.com/rate_limit' 2>$null
            $code = ([string]($code -join '')).Trim()
            # 000 = curl never got an HTTP answer (DNS, connect, TLS). Any real
            # status means the API is reachable, even a 403 rate limit.
            if (($code -match '^\d{3}$') -and ($code -ne '000')) {
                $script:GitHubApiDirectOk = (-not $ip)
                return $true
            }
        }
        $script:GitHubApiDirectOk = $false
        return $false
    } catch {
        Write-Debug "GitHub reachability probe failed: $($_.Exception.Message)"
        return $false
    } finally {
        Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue
    }
}
$script:GitHubApiQuick = Test-GitHubApiFast -TimeoutSec 3

function Test-CurlCapability {
    param([string]$CurlExe = 'curl.exe', [string]$ProbeUrl = 'https://api.github.com/')
    try {
        $null = & $CurlExe -s --retry-all-errors --connect-timeout 10 --max-time 15 -o NUL $ProbeUrl 2>$null
        return ($LASTEXITCODE -ne 2)
    } catch {
        return $false
    }
}
$script:CurlRetryArgs = @('--retry', '2', '--retry-delay', '1')
$script:CurlRetryStr  = ' --retry 3 --retry-delay 2'

# Detects whether this curl build accepts --retry-all-errors (curl >= 7.71).
# Signal: exit 2 = option-level failure (unknown option, curl aborts before
# connecting). Any network-layer code (6, 7, 28, 35, ...) means the option
# was parsed and the transfer attempted - capability = supported.
# NOTE: the probe uses a stable URL (api.github.com/zen) so the exit code is
# not confounded by DNS/rate-limit variance.
function Test-CurlRetrySupport {
    param([string]$CurlExe = 'curl.exe')
    try {
        $null = & $CurlExe -s --retry-all-errors --connect-timeout 2 --max-time 3 'https://api.github.com/zen' 2>$null
        return ($LASTEXITCODE -ne 2)
    } catch {
        return $false
    }
}
if (Test-CurlRetrySupport) {
    $script:CurlRetryArgs += '--retry-all-errors'
    $script:CurlRetryStr += ' --retry-all-errors'
}

# Schannel - the TLS backend of the Windows curl build - checks CRL/OCSP
# revocation on every handshake. On a network where the CA's revocation
# endpoint is unreachable, EVERY HTTPS request dies with
# `schannel: CRYPT_E_REVOCATION_OFFLINE` (exit 35) before a single byte is
# read. Seen live on this repo's dev machine, where git needed
# http.sslBackend=openssl for exactly the same reason; the menu turned it
# into "Token check failed: GitHub did not respond (network problem)" and
# refused a perfectly valid token, because curl's stderr is discarded.
#
# curl still verifies the certificate chain and the hostname with only the
# revocation lookup off, and it reads options from `_curlrc` in $CURL_HOME,
# so the repair is process-scoped: probe once, and only when the plain
# request fails while --ssl-no-revoke succeeds, point CURL_HOME at a private
# one-line config. A healthy network keeps full revocation checking, a curl
# built without Schannel (OpenSSL) ignores the whole path, and an offline
# host (both probes fail) is left untouched so real outages stay visible.
function Repair-CurlRevocation {
    param(
        [string]$CurlExe = 'curl.exe',
        [string]$ProbeUrl = 'https://api.github.com/zen',
        [string]$ConfigDir = ''
    )
    try {
        $null = & $CurlExe -s -o NUL --connect-timeout 3 --max-time 6 $ProbeUrl 2>$null
        if ($LASTEXITCODE -eq 0) { return $false }
        # Only a revocation-only failure can be repaired this way: the same
        # URL must succeed once the lookup is skipped.
        $null = & $CurlExe -s -o NUL --ssl-no-revoke --connect-timeout 3 --max-time 6 $ProbeUrl 2>$null
        if ($LASTEXITCODE -ne 0) { return $false }
        if (-not $ConfigDir) { $ConfigDir = Join-Path ([System.IO.Path]::GetTempPath()) 'mumu-curl-home' }
        if (-not (Test-Path -LiteralPath $ConfigDir)) { New-Item -ItemType Directory -Path $ConfigDir -Force | Out-Null }
        $cfg = Join-Path $ConfigDir '_curlrc'
        [System.IO.File]::WriteAllText($cfg, "ssl-no-revoke`n", (New-Object System.Text.UTF8Encoding($false)))
        $env:CURL_HOME = $ConfigDir
        return $true
    } catch {
        Write-Debug "curl revocation probe failed: $($_.Exception.Message)"
        return $false
    }
}
$script:CurlRevocationRepaired = $false
# Probe only on a reachable host: two dead probes on an offline network just
# delay the menu, and an offline host has nothing to repair.
if ($script:GitHubApiQuick) { $script:CurlRevocationRepaired = Repair-CurlRevocation }

# Builds a curl ARGUMENT ARRAY for a GitHub API GET. Always use this instead of
# string interpolation like "-s$script:CurlRetryStr" - under PS 5.1 that
# interpolation fuses '-s --retry 3 ...' into ONE argument, which curl rejects
# with exit 2 (invalid usage) and the caller then misreads as an empty/invalid
# response. This is exactly the bug behind the false "Token invalid!" in [K].
function Get-CurlGitHubArgs {
    param([string[]]$ExtraArgs = @(), [string]$Token)
    $curlArgs = @('-s') + $script:CurlRetryArgs + @('--connect-timeout', '30', '--max-time', '30')
    $tk = $Token
    if (-not $PSBoundParameters.ContainsKey('Token')) {
        try { $tk = (Get-Variable -Scope Script -Name GitHubToken -ErrorAction Stop).Value } catch { $tk = $null }
    }
    if ($tk) { $curlArgs += @('-H', "Authorization: token $tk") }
    if ($ExtraArgs.Count -gt 0) { $curlArgs += $ExtraArgs }
    return ,$curlArgs
}

# UTF-8-safe body capture for native curl. `$resp = & curl.exe ...` decodes the
# child's stdout with [Console]::OutputEncoding - CP866 on a Russian Windows
# console - so UTF-8 JSON carrying Cyrillic (release bodies, repository
# descriptions) reached the screens as "╨Ш╨╜..." glyph salad instead of text.
# Let curl write the body to a file and decode that file as UTF-8 explicitly.
function Invoke-CurlUtf8 {
    param([string[]]$CurlArgs = @(), [string]$Url)
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        # Splat, never a bare array argument: a native command would receive
        # the array as one argv entry and curl would reject the fused options.
        # -o before the URL makes curl write the body instead of printing it.
        $fileArgs = @($CurlArgs) + @('-o', $tmp)
        $isApi = $Url -match '^https://api\.github\.com/'
        # Skip the direct attempt when the startup probe already proved that the
        # local DNS answer for api.github.com is unusable (wrong address, hung
        # handshake): that attempt costs a full timeout before the fallback.
        if (-not $isApi -or $script:GitHubApiDirectOk -ne $false) {
            & curl.exe @fileArgs $Url 2>$null | Out-Null
            # File.ReadAllText with an explicit encoding also strips a BOM;
            # empty (transport failure) comes back as '' and keeps the contract.
            $body = if (Test-Path -LiteralPath $tmp -PathType Leaf) { [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::UTF8) } else { '' }
            if ($body -or -not $isApi) { return $body }
        }
        if (-not $isApi) { return '' }
        # Empty body from the API = the request never completed. A wrong DNS
        # answer for api.github.com is a real field case, so retry the same URL
        # against the known addresses; --resolve keeps the certificate check on
        # api.github.com, so a wrong address can only fail, never impersonate.
        foreach ($ip in $script:GitHubApiIps) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            $retryArgs = @($CurlArgs) + @('--resolve', "api.github.com:443:$ip", '--connect-timeout', '5', '--max-time', '12', '-o', $tmp)
            & curl.exe @retryArgs $Url 2>$null | Out-Null
            if (Test-Path -LiteralPath $tmp -PathType Leaf) {
                $retryBody = [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::UTF8)
                if ($retryBody) { return $retryBody }
            }
        }
        return ''
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

# Shared GitHub API GET via argument array. Returns the raw body as a single
# string; on a non-2xx/transport failure returns the JSON error body (callers
# already treat parse failures / missing fields as failure).
function Invoke-GitHubApiGet {
    param([string]$Url, [string[]]$ExtraArgs = @(), [string]$Token)
    # Forward -Token ONLY when the caller bound it. Passing it unconditionally
    # (even as '') made Get-CurlGitHubArgs treat the token as explicitly given,
    # skip its script-scope fallback and send no Authorization header at all -
    # so every call went out anonymously and a valid saved [K] token did
    # nothing: [RL] and the update check kept hitting the 60/hour IP limit.
    $curlArgs = if ($PSBoundParameters.ContainsKey('Token')) {
        Get-CurlGitHubArgs -ExtraArgs $ExtraArgs -Token $Token
    } else {
        Get-CurlGitHubArgs -ExtraArgs $ExtraArgs
    }
    $resp = Invoke-CurlUtf8 -CurlArgs $curlArgs -Url $Url
    # Saved-token rejection: disable once at script scope and retry
    # anonymously (public repo) instead of handing 401 JSON to callers.
    # Explicit -Token callers ([K] validation) are exempt - their rejection
    # IS the answer, and the session token must stay untouched.
    if (-not $PSBoundParameters.ContainsKey('Token') -and $script:GitHubToken -and
        $resp -match '"message"\s*:\s*"Bad credentials"') {
        Write-Host '  Token rejected — retrying without auth...' -ForegroundColor Yellow
        $script:GitHubToken = ''
        Write-Host '  Saved token disabled for this session - re-save via menu [K].' -ForegroundColor DarkGray
        $curlArgs = Get-CurlGitHubArgs -ExtraArgs $ExtraArgs
        $resp = Invoke-CurlUtf8 -CurlArgs $curlArgs -Url $Url
    }
    return $resp
}

function Invoke-GitHubGet {
    param([string]$Url, [int]$TimeoutSec = 30)
    # Issue #22 hardening, two layers:
    #
    # 1. Tag->SHA pinning: every contents URL that asks for ?ref=<tag> is
    #    rewritten to ?ref=<commit-sha>. The contents API resolves a ref at
    #    fetch time, so a CDN edge can serve the blob of the commit the ref
    #    pointed to BEFORE the push (the stale-blob class behind the
    #    v1.20.3-v1.20.6 incident fixes). A commit SHA is immutable - a
    #    stale read becomes impossible by construction. The resolution is
    #    cached per process and must never cache a failure: a JSON body
    #    from the ref endpoints would pin nothing and is skipped.
    #
    # 2. ETag cache with 304 replay: repeat fetches of the same URL inside
    #    one menu session send If-None-Match and, on 304 Not Modified,
    #    replay the cached body without transferring it. Only successful,
    #    non-API-error bodies are cached - error responses must stay
    #    retryable.
    if (-not $script:EtagCache)    { $script:EtagCache    = @{} }
    if (-not $script:EtagTags)     { $script:EtagTags     = @{} }
    if (-not $script:RefShaCache)  { $script:RefShaCache  = @{} }

    $pinnedUrl = $Url
    if ($Url -match '^https://api\.github\.com/repos/(.+)/contents/(.+)$') {
        $repoPart = $Matches[1]; $rest = $Matches[2]
        $qIdx = $rest.IndexOf('?')
        if ($qIdx -ge 0) {
            $pathPart  = $rest.Substring(0, $qIdx)
            $queryPart = $rest.Substring($qIdx + 1)
            if ($queryPart -match '(^|&)ref=([^&]+)') {
                $ref = $Matches[2]
                if ($ref -notmatch '^[0-9a-fA-F]{40}$') {
                    if (-not $script:RefShaCache.ContainsKey($ref)) {
                        $sha = Resolve-GitRefSha -RepoPart $repoPart -Ref $ref -TimeoutSec $TimeoutSec
                        if ($sha -and $sha -match '^[0-9a-fA-F]{40}$') { $script:RefShaCache[$ref] = $sha }
                    }
                    if ($script:RefShaCache.ContainsKey($ref)) {
                        $newQuery = $queryPart -replace 'ref=[^&]+', "ref=$($script:RefShaCache[$ref])"
                        $pinnedUrl = "https://api.github.com/repos/$repoPart/contents/$pathPart`?$newQuery"
                        Write-Debug "Pinned ref '$ref' -> $($script:RefShaCache[$ref])"
                    }
                }
            }
        }
    }

    # Cache key note: the key is the URL only - different Accept semantics
    # for the same URL would collide. Today every cached URL is fetched with
    # one fixed Accept per URL shape, so this is safe; keep it that way.
    # (Verified live in v1.21.0: the vnd.github.sha media type is NOT
    # supported by the contents endpoint - the cheap-hash idea is dead.)
    # --retry-all-errors: curl's built-in --retry does NOT retry TLS
    # handshake failures (exit 35) - a single flaky-network reset killed the
    # whole request ("Update check failed (exit 35)", v1.21.9). The PS-level
    # loop retries them in-process; the header dump (-D) covers every
    # internal attempt, so the ETag/status parsing is unaffected.
    $curlBase = @('-s') + $script:CurlRetryArgs + @('--connect-timeout', '30', '--max-time', "$TimeoutSec")
    if ($Url -match '^https://api\.github\.com/repos/.+/contents/') {
        $curlBase += @('-H', 'Accept: application/vnd.github.raw')
    } elseif ($Url -match '^https://api\.github\.com/') {
        $curlBase += @('-H', 'Accept: application/vnd.github.v3+json')
    }
    # Captures the final HTTP status and ETag via a header dump (-D).
    # No --fail: a 304 must come back as a result, not a curl error.
    function _Fetch([bool]$UseToken, [string]$UrlToUse, [string]$Etag) {
        $cmdArgs = @($curlBase)
        if ($UseToken -and $GitHubToken -and $GitHubToken.Length -gt 0) { $cmdArgs += @('-H', "Authorization: token $GitHubToken") }
        $hdrFile = Join-Path $env:TEMP ('gh_hdr_' + [Guid]::NewGuid().ToString('N') + '.txt')
        $tmpFile = Join-Path $env:TEMP ('gh_resp_' + [Guid]::NewGuid().ToString('N') + '.json')
        $cmdArgs += @('-D', $hdrFile, '-o', $tmpFile)
        if ($Etag) { $cmdArgs += @('-H', "If-None-Match: $Etag") }
        # A wrong DNS answer for api.github.com is a real field case: the name
        # resolved to a foreign address and every handshake hung, so the token
        # check and the update check reported a network failure. When an
        # attempt produces no HTTP status, retry the same URL against the known
        # API addresses; --resolve keeps SNI and the certificate check on
        # api.github.com, so a wrong address can only fail, never impersonate.
        $resolveIps = @()
        if ($UrlToUse -match '^https://api\.github\.com/') { $resolveIps = @($script:GitHubApiIps) }
        # A known-bad DNS answer skips the direct attempt: it would burn a full
        # timeout on every call before the pinned address is tried.
        $directArgs = if ($script:GitHubApiDirectOk -eq $false -and $resolveIps.Count -gt 0) { @() } else { @('') }
        $status = ''; $newEtag = ''
        $attempt = 0
        foreach ($ip in (@($directArgs) + $resolveIps)) {
            if ($attempt -gt 0) {
                Remove-Item $hdrFile -Force -ErrorAction SilentlyContinue
                Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
            }
            $attempt++
            $tryArgs = @($cmdArgs)
            if ($ip) { $tryArgs += @('--resolve', "api.github.com:443:$ip", '--connect-timeout', '5', '--max-time', '12') }
            # try/catch: under ErrorActionPreference=Stop a curl stderr write
            # (TLS warning, retry notice) would surface as terminating - treat
            # it as an empty attempt instead of crashing the fetch.
            try { $null = & curl.exe @tryArgs $UrlToUse 2>$null }
            catch { Write-Debug "curl threw: $($_.Exception.Message)" }
            $status = ''; $newEtag = ''
            if (Test-Path $hdrFile) {
                try {
                    $hdrText = [System.IO.File]::ReadAllText($hdrFile)
                    foreach ($m in [regex]::Matches($hdrText, '(?m)^HTTP/\S+\s+(\d+)')) { $status = $m.Groups[1].Value }
                    # --retry can produce several responses in one dump - the
                    # last one is the final answer. (?i): GitHub emits 'ETag:'
                    # with a capital E - a lowercase-only pattern never matched,
                    # which silently killed the whole ETag cache (session AND
                    # file store) until the E2E drill caught it (v1.22.1).
                    foreach ($em in [regex]::Matches($hdrText, '(?im)^etag:\s*(\S+)')) { $newEtag = $em.Groups[1].Value }
                } catch { Write-Debug "Header parse failed: $($_.Exception.Message)" }
                Remove-Item $hdrFile -Force -ErrorAction SilentlyContinue
            }
            if ($status) { break }
        }
        $body = $null
        if ((Test-Path $tmpFile) -and (Get-Item $tmpFile -ErrorAction SilentlyContinue).Length -gt 0) {
            $bytes = [System.IO.File]::ReadAllBytes($tmpFile)
            if ($bytes -and $bytes.Length -gt 0) { $body = ([System.Text.Encoding]::UTF8.GetString($bytes)).TrimEnd() }
        }
        Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
        if ($status -eq '304') {
            return [pscustomobject]@{ NotModified = $true; Body = $null; ETag = $Etag }
        }
        return [pscustomobject]@{ NotModified = $false; Body = $body; ETag = $newEtag }
    }

    $etag = ''
    if ($script:EtagTags.ContainsKey($pinnedUrl)) { $etag = $script:EtagTags[$pinnedUrl] }
    $r1 = _Fetch -UseToken $true -UrlToUse $pinnedUrl -Etag $etag
    if ($r1.NotModified) {
        Write-Debug "ETag 304 - replaying cached body ($($script:EtagCache[$pinnedUrl].Length) chars): $Url"
        return $script:EtagCache[$pinnedUrl]
    }
    $resp = $r1.Body
    if ($null -ne $resp) {
        if ($GitHubToken -and $resp -match '"message"\s*:\s*"Bad credentials"') {
            Write-Host '  Token rejected — retrying without auth...' -ForegroundColor Yellow
            # One-time session-wide disable: without it EVERY later request
            # repeats the attach-reject-fallback round-trip (v1.22.43 field
            # report: a line of "Token rejected" per fetched file). A plain
            # assignment here would only shadow the script variable - write
            # the script scope explicitly. Public repo: anonymous access is
            # always enough; re-save via [K] to restore.
            $script:GitHubToken = ''
            Write-Host '  Saved token disabled for this session - re-save via menu [K].' -ForegroundColor DarkGray
            $r2 = _Fetch -UseToken $false -UrlToUse $pinnedUrl -Etag $etag
            if ($r2.NotModified) { return $script:EtagCache[$pinnedUrl] }
            $resp = $r2.Body
            if ($null -eq $resp) { throw "Request failed: $Url" }
        }
        # Cache only real content: an API error body (rate limit, auth) must
        # stay retryable and never anchors an ETag for this URL. A fresh
        # body is also persisted to the file store (issue #28) - best-effort.
        $isErrBody = $resp.TrimStart().StartsWith('{') -and $resp -match '"message"\s*:\s*'
        if (-not $isErrBody -and $r1.ETag) {
            $script:EtagCache[$pinnedUrl] = $resp
            $script:EtagTags[$pinnedUrl]  = $r1.ETag
            if ($script:EtagCacheFile) {
                Save-EtagCacheFile -CacheFile $script:EtagCacheFile -Entries @{ $pinnedUrl = @{ etag = $r1.ETag; body = $resp } }
            }
        }
        return $resp
    }
    throw "Request failed after 4 attempt(s) (curl exit $LASTEXITCODE - 35/56/28 = flaky network/TLS, 403 = rate limit): $Url"
}

# ── Multi-install support ───────────────────────────────────────────────
# One machine can carry several MuMu installs side by side: the classic
# 6.x layout (Netease\MuMuPlayer\nx_main) and the 15.x layout
# (Netease\MuMu\nx_main plus the device engine under nx_device\<ver>\shell,
# which is where adb/MuMuNxDevice live), often in a leftover sibling
# directory (Netease1\MuMu) next to the real one. Every command in this
# script talks to exactly ONE MuMuManager.exe - $MumuPath - so "which
# install do we drive" is resolved ONCE here and can be changed later from
# the menu ([IN]) without a restart. All consumers read $MumuPath at call
# time, so re-pointing it switches the whole menu.
$script:MumuInstallChoiceFile = Join-Path $ScriptDir '.mumu-install'
$script:ActiveManagerOverride = ''

function Get-MuMuInstallCandidateDirs {
    # Ordered candidate directories that really hold MuMuManager.exe.
    # Cheap BY DESIGN - this runs on every start before the menu appears:
    # fixed layouts first (so the default choice stays what it always was),
    # then a one-level generic probe (any *Netease* / *MuMu* folder under
    # Program Files / Program Files (x86) / LOCALAPPDATA, its children,
    # then nx_main | shell | nx_device\<ver>\shell), then the registry.
    # No recursive walk and no drive sweep here - that lives in
    # Get-MumuInstallRoots and is used by the [IN] screen on demand.
    # -Bases overrides the search roots (tests point it at a fixture).
    param([string[]]$Bases = @())
    $dirs = New-Object 'System.Collections.Generic.List[string]'
    $add = {
        param([string]$Dir)
        if (-not $Dir) { return }
        $Dir = $Dir.Trim('"').TrimEnd('\', '/')
        # Only directories that carry the manager are worth reporting.
        if (-not (Test-Path -LiteralPath (Join-Path $Dir 'MuMuManager.exe') -PathType Leaf)) { return }
        if (-not $dirs.Contains($Dir)) { $dirs.Add($Dir) }
    }
    if ($PSBoundParameters.ContainsKey('Bases')) { $bases = $Bases } else {
        $bases = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA) |
            Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }
    }
    # 1. Fixed layouts, most common first.
    foreach ($base in $bases) {
        foreach ($rel in @(
                'Netease\MuMuPlayer\nx_main', 'Netease\MuMuPlayer\shell',
                'Netease\MuMu\nx_main', 'Netease\MuMu\shell',
                'Netease1\MuMu\nx_main', 'Netease1\MuMu\shell')) {
            & $add (Join-Path $base $rel)
        }
    }
    # 2. Generic probe - catches Netease2\MuMu, MuMuPlayer-12.2, the
    #    nx_device\<ver>\shell device engine and any future folder name.
    foreach ($base in $bases) {
        foreach ($hint in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -match 'Netease|MuMu' })) {
            & $add $hint.FullName
            foreach ($lvl2 in @(Get-ChildItem -LiteralPath $hint.FullName -Directory -ErrorAction SilentlyContinue)) {
                & $add $lvl2.FullName
                & $add (Join-Path $lvl2.FullName 'nx_main')
                & $add (Join-Path $lvl2.FullName 'shell')
                foreach ($dev in @(Get-ChildItem -LiteralPath (Join-Path $lvl2.FullName 'nx_device') -Directory -ErrorAction SilentlyContinue)) {
                    & $add (Join-Path $dev.FullName 'shell')
                }
            }
        }
    }
    # 3. Registry (native + WOW6432Node + the 15.x product key).
    foreach ($key in @('HKLM:\SOFTWARE\Netease\MuMuPlayer', 'HKLM:\SOFTWARE\Netease\MuMu',
            'HKLM:\SOFTWARE\WOW6432Node\Netease\MuMuPlayer')) {
        try {
            $reg = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
            # StrictMode-safe: not every product key carries InstallPath.
            if ($reg -and ($reg.PSObject.Properties.Name -contains 'InstallPath') -and $reg.InstallPath) {
                $regRoot = ([string]$reg.InstallPath).Trim('"').TrimEnd('\')
                & $add $regRoot
                & $add (Join-Path $regRoot 'nx_main')
                & $add (Join-Path $regRoot 'shell')
                foreach ($dev in @(Get-ChildItem -LiteralPath (Join-Path $regRoot 'nx_device') -Directory -ErrorAction SilentlyContinue)) {
                    & $add (Join-Path $dev.FullName 'shell')
                }
            }
        } catch {
            Write-Warning "Registry lookup failed: $($_.Exception.Message)"
        }
    }
    return @($dirs)
}

function Get-MuMuActiveManagerPath {
    # The MuMuManager.exe this session drives. StrictMode-safe lookup:
    # the helpers are extracted and exercised standalone by the tests,
    # where the script-scope $MumuPath does not exist.
    if ($script:ActiveManagerOverride) { return [string]$script:ActiveManagerOverride }
    $v = Get-Variable -Name 'MumuPath' -Scope Script -ErrorAction SilentlyContinue
    if ($v -and $v.Value) { return [string]$v.Value }
    return ''
}

function Get-MuMuInstalls {
    # Every MuMu install we can see, best candidate first. One object per
    # install:
    #   Root        directory holding MuMuManager.exe
    #   Manager     full path to that MuMuManager.exe
    #   DeviceShell nx_device\<ver>\shell of the 15.x layout ('' for 6.x)
    #   Layout      short human-readable layout label
    #   Product     version the manager reports (only with -QueryVersion)
    #   Instances   instance count it lists (only with -QueryVersion)
    #   BuildDate   MuMuManager.exe build stamp (metadata, no process)
    #   IsActive    true for the install this session drives
    # -ExtraRoots  extra directories to probe (Get-MumuInstallRoots output)
    # -ManagerPath counts as active (tests); defaults to the live one
    # -QueryVersion starts each manager once (version + info -v all)
    param(
        [string[]]$ExtraRoots = @(),
        [string]$ManagerPath = '',
        [switch]$QueryVersion,
        [string[]]$Bases = @()
    )
    if (-not $ManagerPath) { $ManagerPath = Get-MuMuActiveManagerPath }
    # Only forward -Bases when the caller bound it, so an explicit empty
    # array really means 'discover nothing' instead of falling back to the
    # real Program Files probe.
    $candArgs = @{}
    if ($PSBoundParameters.ContainsKey('Bases')) { $candArgs['Bases'] = $Bases }
    $dirs = New-Object 'System.Collections.Generic.List[string]'
    foreach ($d in @(Get-MuMuInstallCandidateDirs @candArgs) + @($ExtraRoots)) {
        if (-not $d) { continue }
        $d = ([string]$d).Trim('"').TrimEnd('\', '/')
        # Extra roots may name the install root (holds nx_main) or the
        # manager directory itself - normalise both to the manager dir.
        if (Test-Path -LiteralPath (Join-Path $d 'MuMuManager.exe') -PathType Leaf) {
            # already normalised
        } elseif (Test-Path -LiteralPath (Join-Path $d 'nx_main\MuMuManager.exe') -PathType Leaf) {
            $d = Join-Path $d 'nx_main'
        } else {
            continue
        }
        if (-not $dirs.Contains($d)) { $dirs.Add($d) }
    }
    $result = @()
    foreach ($d in $dirs) {
        $mgr = Join-Path $d 'MuMuManager.exe'
        $installRoot = $d
        if ((Split-Path -Leaf $d) -in @('nx_main', 'shell')) { $installRoot = Split-Path -Parent $d }
        $shell = ''
        $deviceVer = ''
        $devRoot = Join-Path $installRoot 'nx_device'
        if (Test-Path -LiteralPath $devRoot -PathType Container) {
            $dev = @(Get-ChildItem -LiteralPath $devRoot -Directory -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending)[0]
            if ($dev) {
                $devShell = Join-Path $dev.FullName 'shell'
                if (Test-Path -LiteralPath $devShell -PathType Container) {
                    $shell = $devShell
                    $deviceVer = $dev.Name
                }
            }
        }
        $layout = if ($shell) { "MuMu 15 device engine (nx_device\$deviceVer\shell)" }
                  elseif ((Split-Path -Leaf $d) -eq 'nx_main') { 'MuMu 6 (nx_main)' }
                  else { 'legacy (shell)' }
        $product = ''
        $instances = 0
        $buildDate = ''
        try { $buildDate = (Get-Item -LiteralPath $mgr).LastWriteTime.ToString('yyyy-MM-dd') } catch { $buildDate = 'unknown' }
        if ($QueryVersion) {
            try {
                $verJson = & $mgr version 2>$null | ConvertFrom-Json
                if ($verJson.version) { $product = [string]$verJson.version }
                $info = & $mgr info -v all 2>$null | ConvertFrom-Json
                foreach ($k in $info.PSObject.Properties.Name) { $instances++ }
            } catch {
                Write-Debug "Install query failed for ${d}: $($_.Exception.Message)"
            }
        }
        $result += [PSCustomObject]@{
            Root        = $d
            Manager     = $mgr
            DeviceShell = $shell
            Layout      = $layout
            Product     = $product
            Instances   = $instances
            BuildDate   = $buildDate
            IsActive    = ($mgr -eq $ManagerPath)
        }
    }
    return @($result)
}

function Get-MuMuInstallLabel {
    # Short 'Netease1\MuMu' label for the status line: the last two path
    # segments above the manager. Falls back to whatever depth the path
    # has, so nothing ever prints an empty or half-built tag.
    param([string]$ManagerPath = '')
    if (-not $ManagerPath) { $ManagerPath = Get-MuMuActiveManagerPath }
    if (-not $ManagerPath) { return '' }
    $dir = Split-Path -Parent $ManagerPath
    if (-not $dir) { return $ManagerPath }
    # Drop the manager's own folder (nx_main / shell): what identifies an
    # install to the user is the folder ABOVE it (Netease1\MuMu).
    $root = if ((Split-Path -Leaf $dir) -in @('nx_main', 'shell')) { Split-Path -Parent $dir } else { $dir }
    if (-not $root) { return $dir }
    $leaf = Split-Path -Leaf $root
    if (-not $leaf) { return $root }
    $upLeaf = if (Split-Path -Parent $root) { Split-Path -Leaf (Split-Path -Parent $root) } else { '' }
    if ($upLeaf) { return "$upLeaf\$leaf" }
    return $leaf
}

function Get-MuMuVmsRoot {
    # <install root>\vms for the install this menu drives. Both known
    # layouts keep it one level above nx_main (MuMuPlayer\vms,
    # Netease1\MuMu\vms), so one hop up from the manager directory is
    # enough and no path is hard-coded.
    param([string]$ManagerPath = '')
    if (-not $ManagerPath) { $ManagerPath = Get-MuMuActiveManagerPath }
    if (-not $ManagerPath) { return '' }
    $nxDir = Split-Path -Parent $ManagerPath
    if (-not $nxDir) { return '' }
    $installRoot = Split-Path -Parent $nxDir
    if (-not $installRoot) { return '' }
    return (Join-Path $installRoot 'vms')
}

function Get-MuMuInstanceAndroidVersion {
    # The android version the manager runs for an index ('15.0', '12.0').
    # Read from its own `info` output, never guessed: the instance folder
    # name carries the same version, and an upgraded instance leaves the
    # old one behind under the SAME index. '' when it cannot be asked.
    # -InfoJson is the offline test hook (a real `info` payload).
    param([string]$Index, [string]$ManagerPath = '', [string]$InfoJson = '')
    if (-not $Index) { return '' }
    try {
        $exe = if ($ManagerPath) { $ManagerPath } else { Get-MuMuActiveManagerPath }
        $text = if ($PSBoundParameters.ContainsKey('InfoJson')) { $InfoJson }
                else { (& $exe info -v $Index 2>$null | Out-String -Width 4096) }
        $json = $text | ConvertFrom-Json
        if (-not $json) { return '' }
        # `info -v N` answers keyed by index; fall back to the bare shape.
        $node = $json.$Index
        if (-not $node) { $node = $json }
        if (($node.PSObject.Properties.Name -contains 'android_version') -and $node.android_version) {
            return [string]$node.android_version
        }
        return ''
    } catch {
        Write-Debug "android_version lookup failed for index ${Index}: $($_.Exception.Message)"
        return ''
    }
}

function Get-MuMuInstanceDir {
    # Instance data folder(s) for an index, best candidate FIRST.
    # Folder names are <prefix>-<android version>-<index>
    # (MuMuPlayerGlobal-15.0-0, MuMuPlayer-12.0-0) - so the index ALONE is
    # ambiguous: after an upgrade the stale 12.0-0 sits right next to the
    # current 15.0-0 under the same index. When the manager reports which
    # android version it runs for that index, that folder wins; everything
    # else follows newest-first so callers can still offer the choice.
    # -NoVersionQuery skips the manager call (offline / already known).
    # Returns string[] of full paths, empty when nothing matches.
    param(
        [string]$Index,
        [string]$VmsRoot = '',
        [string]$AndroidVersion = '',
        [string]$ManagerPath = '',
        [switch]$NoVersionQuery
    )
    if (-not $Index) { return @() }
    if (-not $VmsRoot) { $VmsRoot = Get-MuMuVmsRoot -ManagerPath $ManagerPath }
    if (-not $VmsRoot) { return @() }
    if (-not (Test-Path -LiteralPath $VmsRoot -PathType Container)) { return @() }
    if (-not $AndroidVersion -and -not $NoVersionQuery) {
        $AndroidVersion = Get-MuMuInstanceAndroidVersion -Index $Index -ManagerPath $ManagerPath
    }
    $exact = @()
    $others = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $VmsRoot -Directory -ErrorAction SilentlyContinue)) {
        $ver = ''
        $m = [regex]::Match($d.Name, '-(?<ver>\d+\.\d+)-(?<idx>\d+)$')
        if ($m.Success) {
            $ver = $m.Groups['ver'].Value
            if ($m.Groups['idx'].Value -ne $Index) { continue }
        } else {
            # Pre-15 layout: the name may carry no version at all
            # (MuMuPlayer-0). Keep supporting it, just ranked last.
            $m2 = [regex]::Match($d.Name, '-(\d+)$')
            if (-not $m2.Success -or $m2.Groups[1].Value -ne $Index) { continue }
        }
        $entry = [PSCustomObject]@{ Path = $d.FullName; Ver = $ver; Time = $d.LastWriteTime }
        if ($AndroidVersion -and $ver -eq $AndroidVersion) { $exact += $entry } else { $others += $entry }
    }
    # Rank the exact match(es) first, each group newest-first. Sorting the
    # combined list would interleave the orphan back in, which is exactly
    # the bug this function exists to prevent.
    $ranked = @(@($exact | Sort-Object Time -Descending)) + @(@($others | Sort-Object Time -Descending))
    return @($ranked | ForEach-Object { $_.Path })
}

function Get-MuMuOrphanInstanceDirs {
    # Read-only orphan scan of the active install's vms root ([DIAG]).
    # Folder names are <prefix>-<android version>-<index>; the manager
    # knows an instance by index and runs exactly ONE folder for it - the
    # exact-android-version match resolved by Get-MuMuInstanceDir. Every
    # OTHER folder under vms is dead weight this report surfaces:
    #   'stale'   - a live index's folder from an OLDER android version
    #               (the leftover an upgrade leaves behind, e.g. 12.0-0
    #               sitting next to the 15.0-0 the manager now runs);
    #   'orphan'  - an index the manager does not list at all (a deleted
    #               instance, or a folder of a removed/foreign install);
    #   'unknown' - a name that does not look like an instance folder.
    # Each entry carries the last-write time and the recursive size so
    # the user can judge what reclaiming it would free. NOTHING is ever
    # deleted or written: Get-ChildItem/Measure-Object only.
    # Seams for tests: -VmsRoot (fixture dir), -UsedDirs (folders to treat
    # as the manager's own; an explicit empty array means 'uses nothing'),
    # -InstanceListJson (a real `info -v all` payload so no manager
    # process is started).
    # Returns [pscustomobject]@{ Scanned; Note; Entries }. Scanned=$false
    # means the scan could not run honestly (no vms folder, or the
    # manager's instance list was unavailable) - the caller then says so
    # instead of pretending there are no orphans.
    param(
        [string]$VmsRoot = '',
        [string]$ManagerPath = '',
        [string[]]$UsedDirs = @(),
        [string]$InstanceListJson = ''
    )
    if (-not $VmsRoot) { $VmsRoot = Get-MuMuVmsRoot -ManagerPath $ManagerPath }
    if (-not ($VmsRoot -and (Test-Path -LiteralPath $VmsRoot -PathType Container))) {
        return [pscustomobject]@{ Scanned = $false; Note = 'vms folder not found'; Entries = @() }
    }
    $used = New-Object 'System.Collections.Generic.List[string]'
    $boundUsed = $PSBoundParameters.ContainsKey('UsedDirs')
    foreach ($u in $UsedDirs) { if ($u) { $used.Add((([string]$u).TrimEnd('\', '/'))) } }
    if (-not $boundUsed) {
        # Which indices does the manager list, and which folder does each
        # actually run? `info -v all` answers keyed by index; the FIRST
        # resolved folder per index is the one in use - the same ranking
        # every folder-walking menu action uses, so this report never
        # disagrees with the menu's own view of an instance.
        $nodes = $null
        try {
            $text = ''
            if ($PSBoundParameters.ContainsKey('InstanceListJson')) { $text = $InstanceListJson }
            else {
                $exe = if ($ManagerPath) { $ManagerPath } else { Get-MuMuActiveManagerPath }
                if ($exe) { $text = (& $exe info -v all 2>$null | Out-String -Width 4096) }
            }
            if ($text) { $nodes = $text | ConvertFrom-Json }
        } catch {
            Write-Debug "instance list query failed: $($_.Exception.Message)"
            $nodes = $null
        }
        if (-not $nodes) {
            return [pscustomobject]@{ Scanned = $false; Note = 'the manager did not answer "info -v all"'; Entries = @() }
        }
        foreach ($k in @($nodes.PSObject.Properties.Name)) {
            $node = $nodes.$k
            $ver = ''
            if ($node -and ($node.PSObject.Properties.Name -contains 'android_version') -and $node.android_version) {
                $ver = [string]$node.android_version
            }
            $dirs = @(Get-MuMuInstanceDir -Index $k -VmsRoot $VmsRoot -AndroidVersion $ver -NoVersionQuery)
            if ($dirs.Count) { $used.Add((([string]$dirs[0]).TrimEnd('\', '/'))) }
        }
    }
    # Indices with a folder in use: a same-index folder of any other
    # version is 'stale'; every other parsed index is a true 'orphan'.
    $liveIndices = @{}
    foreach ($u in $used) {
        $m = [regex]::Match((Split-Path -Leaf $u), '-(\d+)$')
        if ($m.Success) { $liveIndices[$m.Groups[1].Value] = $true }
    }
    $entries = New-Object 'System.Collections.Generic.List[object]'
    foreach ($d in @(Get-ChildItem -LiteralPath $VmsRoot -Directory -ErrorAction SilentlyContinue)) {
        $full = ([string]$d.FullName).TrimEnd('\', '/')
        $inUse = $false
        foreach ($u in $used) { if ($u -ieq $full) { $inUse = $true; break } }
        if ($inUse) { continue }
        $index = ''
        $ver = ''
        $status = 'unknown'
        $m = [regex]::Match($d.Name, '-(?<ver>\d+\.\d+)-(?<idx>\d+)$')
        if ($m.Success) {
            $ver = $m.Groups['ver'].Value
            $index = $m.Groups['idx'].Value
            $status = if ($liveIndices.ContainsKey($index)) { 'stale' } else { 'orphan' }
        } else {
            # Pre-15 layout: the name may carry no version at all.
            $m2 = [regex]::Match($d.Name, '-(\d+)$')
            if ($m2.Success) {
                $index = $m2.Groups[1].Value
                $status = if ($liveIndices.ContainsKey($index)) { 'stale' } else { 'orphan' }
            }
        }
        $files = @(Get-ChildItem -LiteralPath $d.FullName -Recurse -File -ErrorAction SilentlyContinue)
        $sizeBytes = ($files | Measure-Object Length -Sum).Sum
        if (-not $sizeBytes) { $sizeBytes = 0 }
        $entries.Add([pscustomobject]@{
            Name      = $d.Name
            Path      = $d.FullName
            Index     = $index
            Android   = $ver
            Status    = $status
            LastWrite = $d.LastWriteTime
            SizeMB    = [Math]::Round($sizeBytes / 1MB, 1)
            Files     = $files.Count
        })
    }
    # Biggest reclaimable first WITHIN a kind; kinds rank orphan (index
    # unknown to the manager) ahead of same-index stale leftovers ahead
    # of unrecognized names.
    $rank = @{ orphan = 0; stale = 1; unknown = 2 }
    $ordered = @($entries.ToArray() | Sort-Object @{ expression = { $rank[[string]$_.Status] } }, @{ expression = { $_.SizeMB }; Descending = $true })
    return [pscustomobject]@{ Scanned = $true; Note = ''; Entries = $ordered }
}

function Get-MuMuInstallChoicePath {
    $v = Get-Variable -Name 'MumuInstallChoiceFile' -Scope Script -ErrorAction SilentlyContinue
    if ($v -and $v.Value) { return [string]$v.Value }
    return (Join-Path $PWD.Path '.mumu-install')
}

function Read-MuMuInstallChoice {
    # MuMuManager.exe the user pinned with [IN]; '' when nothing was
    # pinned, the file is empty, or the pinned install is gone.
    $file = Get-MuMuInstallChoicePath
    try {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return '' }
        $raw = ([System.IO.File]::ReadAllText($file)).Trim()
        if (-not $raw) { return '' }
        if (Test-Path -LiteralPath $raw -PathType Leaf) { return $raw }
        return ''
    } catch {
        Write-Debug "Install choice read failed: $($_.Exception.Message)"
        return ''
    }
}

function Save-MuMuInstallChoice {
    # Pin the active install for the next start. UTF-8 WITHOUT BOM: the
    # file is read back as a bare path (a BOM would break the Test-Path).
    param([string]$ManagerPath)
    if (-not $ManagerPath) { return $false }
    try {
        $enc = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Get-MuMuInstallChoicePath), $ManagerPath, $enc)
        return $true
    } catch {
        Write-Debug "Install choice write failed: $($_.Exception.Message)"
        return $false
    }
}

function Resolve-MuMuInstall {
    # Which MuMuManager.exe to drive at start-up:
    #   1. the install the user pinned with [IN] (still present),
    #   2. otherwise the first discovered install.
    # '' means nothing was found - the caller reports it and exits.
    # -ExtraRoots is the offline test seam for case 2.
    param([string[]]$ExtraRoots = @(), [string[]]$Bases = @())
    $saved = Read-MuMuInstallChoice
    if ($saved) { return $saved }
    $installArgs = @{ ExtraRoots = $ExtraRoots }
    if ($PSBoundParameters.ContainsKey('Bases')) { $installArgs['Bases'] = $Bases }
    $installs = @(Get-MuMuInstalls @installArgs)
    if ($installs.Count) { return $installs[0].Manager }
    return ''
}

# Auto-detect MuMuManager.exe path (multi-install aware)
$MumuPath = Resolve-MuMuInstall

# Check if MuMuManager.exe exists
if (-not (Test-Path -LiteralPath $MumuPath -PathType Leaf)) {
    Write-Error 'MuMuManager.exe not found. Searched Program Files, Program Files (x86), LOCALAPPDATA and the registry for the MuMu 6 layout (nx_main / shell) and the MuMu 15 layout (MuMu\nx_main, nx_device\<version>\shell). Install MuMu, or set $MumuPath near the top of this script.'
    exit 1
}
# Shown in the status line so it is always obvious which copy is active.
$script:MumuInstallLabel = Get-MuMuInstallLabel -ManagerPath $MumuPath

# ---------------------------------------------------------------------------
# Keep the menu window alive: accidental-close guards
# ---------------------------------------------------------------------------
# Launched standalone, the console window closes the moment the script ends,
# so a stray Ctrl+C - the reflex right after a mouse click/selection in the
# console - used to kill the whole menu instantly, and any unhandled runtime
# error did the same. Ctrl+C is now ignored (exit with 0/q; closing the
# window still works), and a script-level trap prints the error and returns
# to the menu instead of ending the script. Placed after the MuMu-probe
# 'exit 1' above so every remaining exit path runs inside the main loop's
# try/finally, which always releases this guard again (the menu can run
# inside an existing shell, where a leftover handler would disable Ctrl+C
# for that whole session).
# The handler must be a COMPILED delegate, never a ScriptBlock. .NET raises
# CancelKeyPress on its own signal thread, where no runspace is attached, so a
# ScriptBlock delegate throws PSInvalidOperationException ("Нет доступного
# пространства выполнения для запуска скрипта в этом потоке") *before* its body
# runs and the process dies with an unhandled exception - the Ctrl+C guard
# crashed the menu instead of ignoring Ctrl+C (reproduced on v10.3.1: unhandled
# System.Management.Automation.PSInvalidOperationException at
# ScriptBlock.GetContextFromTLS, raised from the PosixSignalRegistration
# handler). The compiled delegate below touches only e.Cancel, so it needs no
# runspace. If compilation is unavailable (ConstrainedLanguage, no csc) the
# guard is skipped on purpose: a menu without a Ctrl+C guard is degraded, a
# menu that dies on Ctrl+C is broken.
$script:NoCtrlCHandler = $null
try {
    if (-not ('MuMuMenuCtrlCGuard' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
public static class MuMuMenuCtrlCGuard {
    // Armed by default: a stray Ctrl+C must never close the menu. Streams the
    // user is expected to interrupt - live logcat - clear it for their run and
    // restore it afterwards, so "Ctrl+C to stop" is honest.
    public static volatile bool Enabled = true;
    // A native child writes straight to the console, so stopping the PowerShell
    // pipeline leaves logcat printing and Ctrl+C looks dead. The process the
    // stream reads is attached here and the handler kills it; this runs on the
    // signal thread, where no runspace exists, so the kill is compiled too.
    public static System.Diagnostics.Process Stream;
    public static volatile bool StreamStopped;
    public static readonly ConsoleCancelEventHandler Handler =
        delegate (object sender, ConsoleCancelEventArgs e) {
            if (!Enabled) {
                System.Diagnostics.Process p = Stream;
                if (p != null) {
                    StreamStopped = true;
                    try {
                        // Kill the whole tree: the manager may leave a child
                        // that inherited our stdout handle, and that child
                        // keeps the pipe open, so the reader would keep
                        // waiting and Ctrl+C would look frozen.
                        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(
                            "taskkill", "/F /T /PID " + p.Id.ToString()) {
                            UseShellExecute = false,
                            CreateNoWindow = true
                        });
                    } catch { }
                    try { if (!p.HasExited) p.Kill(); } catch { }
                }
            }
            // Always swallow the keystroke: letting the host tear the pipeline
            // down could leave the native child printing over the menu, so the
            // stream is ended by the kill above and the reader exits on EOF.
            e.Cancel = true;
        };
}
'@ -ErrorAction Stop
    }
    $script:NoCtrlCHandler = [MuMuMenuCtrlCGuard]::Handler
} catch {
    Write-Debug "Ctrl+C guard not compiled: $($_.Exception.Message)"
}
if ($script:NoCtrlCHandler) {
    try {
        [System.Console]::add_CancelKeyPress($script:NoCtrlCHandler)
    } catch {
        Write-Debug "Ctrl+C guard unavailable: $($_.Exception.Message)"
    }
}

trap {
    Write-Host ''
    Write-Host ("Error (the menu stays open): {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host '  Pick a menu option to continue, or 0/q to exit.' -ForegroundColor DarkGray
    continue
}

# Auto-update from GitHub
function Get-ContentHash {
    param([string]$Text)
    $norm = $Text -replace "`r", ''
    # Strip a trailing Authenticode signature block: [CRT]/bootstrap re-sign
    # appends '# SIG # Begin signature block ...' to the local file, while the
    # tag blob and every remote fetch are unsigned. Without this the re-signed
    # install false-DRIFTs in [F] forever (regression caught live in v1.22.24).
    # No-op for unsigned text - the marker line plus a newline only occurs
    # in a real block, so a comment that merely mentions the phrase survives.
    $norm = $norm -replace '(?ms)^# SIG # Begin signature block\r?\n.*\z', ''
    # Strip UTF-8 BOM (U+FEFF) so local ReadAllText (which strips BOM)
    # and raw remote bytes (which include BOM) produce the same hash.
    $norm = $norm.TrimStart([char]0xFEFF)
    # Trailing whitespace trimmed here (not at call sites) so every consumer
    # is symmetric with Invoke-GitHubGet, which TrimEnds response bodies:
    # a trailing newline at EOF - present in tag blobs, stripped by the
    # fetch - cannot false-positive as drift or a hash mismatch.
    $norm = $norm.TrimEnd()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))) -replace '-', '')
    } finally {
        $sha.Dispose()
    }
}

# ── Pure helpers (unit-tested via tests/mumu-menu.Tests.ps1) ──────────

# ── Persistent ETag cache (issue #28) ────────────────────────────────
# The in-session ETag cache of #22 dies with the menu process, so every
# start re-downloads reference bodies. This file store (.etag-cache.json
# next to .version) persists them: url -> { etag, sha256, timestamp }.
# Read rules: the entry must exist, hash-match the stored body digest,
# and carry both an etag and a body - anything else degrades to a normal
# fetch, never an error. Write rules: only real content (the #22 rule -
# API error bodies are never cached) and best-effort, never fatal.
function Read-EtagCacheFile {
    # Returns the deserialized hashtable (url -> entry) or an empty one.
    # A missing, corrupt, or schema-invalid file is silently ignored.
    param([string]$CacheFile)
    $empty = @{}
    if (-not ($CacheFile -and (Test-Path -LiteralPath $CacheFile -PathType Leaf))) { return $empty }
    try {
        $j = [System.IO.File]::ReadAllText($CacheFile) | ConvertFrom-Json
        if (-not $j) { return $empty }
        $out = @{}
        foreach ($p in $j.PSObject.Properties) {
            $e = $p.Value
            if ($e -and $e.etag -and $e.body -and $e.sha256) { $out[$p.Name] = $e }
        }
        return $out
    } catch {
        Write-Debug "etag cache unreadable - degrading to plain fetch: $($_.Exception.Message)"
        return $empty
    }
}

function Get-EtagCacheFileState {
    # Human-readable cache state for [ST]: 'N URL(s), last entry HH:MM'
    # or 'empty'. Never throws.
    param([string]$CacheFile)
    try {
        $c = Read-EtagCacheFile -CacheFile $CacheFile
        if ($c.Count -eq 0) { return 'empty' }
        $newest = [datetime]::MinValue
        foreach ($e in $c.Values) {
            try { $t = [datetime]::Parse("$($e.timestamp)"); if ($t -gt $newest) { $newest = $t } } catch { Write-Debug "cache timestamp unparseable: $($e.timestamp)" }
        }
        $last = if ($newest -gt [datetime]::MinValue) { $newest.ToString('HH:mm') } else { 'n/a' }
        return ("{0} URL(s), last entry {1}" -f $c.Count, $last)
    } catch { return 'unknown' }
}

function Save-EtagCacheFile {
    # Best-effort persist: merges the given url->(etag, body) pairs into
    # the file store. Hashes are computed here so callers stay simple.
    # Any I/O or serialization failure is swallowed (cache is an
    # optimization, never a correctness dependency).
    param([string]$CacheFile, [hashtable]$Entries)
    if (-not ($CacheFile -and $Entries -and $Entries.Count -gt 0)) { return }
    try {
        $store = Read-EtagCacheFile -CacheFile $CacheFile
        foreach ($k in $Entries.Keys) {
            $store[$k] = [pscustomobject]@{
                etag      = "$($Entries[$k].etag)"
                body      = "$($Entries[$k].body)"
                sha256    = Get-ContentHash -Text "$($Entries[$k].body)"
                timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            }
        }
        $json = $store | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText($CacheFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch {
        Write-Debug "etag cache save failed (non-fatal): $($_.Exception.Message)"
    }
}

function Invoke-EtagCacheMaintenance {
    # Startup bridge: loads the file store into the session tables the
    # fetch path already uses, validating each body against its stored
    # hash (a tampered or truncated body is dropped, not trusted). Called
    # once at startup; failures degrade to an empty session cache.
    param([string]$CacheFile)
    try {
        $store = Read-EtagCacheFile -CacheFile $CacheFile
        foreach ($k in $store.Keys) {
            $e = $store[$k]
            if ((Get-ContentHash -Text "$($e.body)") -eq "$($e.sha256)") {
                $script:EtagCache[$k] = "$($e.body)"
                $script:EtagTags[$k]  = "$($e.etag)"
            } else {
                Write-Debug "etag cache entry failed hash validation - dropped: $k"
            }
        }
    } catch {
        Write-Debug "etag cache load failed (non-fatal): $($_.Exception.Message)"
    }
}

# Android sh-safe value: the metacharacters that would break a double-
# quoted `adb shell` command are replaced with '_' (the same policy the
# SIM settings applied inline since v1.18.x, now one testable unit).
function ConvertTo-ShellSafe {
    param([string]$Value)
    return $Value.Replace('&', '_').Replace(';', '_').Replace('|', '_').Replace('$', '_')
}

# Version comparison for 'vX.Y.Z' / 'X.Y.Z' tags: numeric component-wise.
# Returns -1 (A older), 0 (equal), 1 (A newer), -2 (unparseable input).
# Unparseable input must compare as 'unknown', never as older/newer.
function Compare-ScriptVersion {
    param([string]$A, [string]$B)
    $pa = @($A.TrimStart('v', 'V') -split '\.' | ForEach-Object { try { [int]$_ } catch { -1 } })
    $pb = @($B.TrimStart('v', 'V') -split '\.' | ForEach-Object { try { [int]$_ } catch { -1 } })
    if (@($pa | Where-Object { $_ -lt 0 }).Count -gt 0) { return -2 }
    if (@($pb | Where-Object { $_ -lt 0 }).Count -gt 0) { return -2 }
    for ($i = 0; $i -lt [Math]::Max($pa.Count, $pb.Count); $i++) {
        $xa = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
        $xb = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
        if ($xa -lt $xb) { return -1 }
        if ($xa -gt $xb) { return 1 }
    }
    return 0
}

# One journal line: timestamp<TAB>actor<TAB>event<TAB>from<TAB>to<TAB>detail.
# The detail column is sanitized (tabs/newlines flattened) so every event
# stays exactly one line in update-journal.log.
function Format-JournalEvent {
    param([string]$Actor, [string]$EventType, [string]$From = '', [string]$To = '', [string]$Detail = '')
    return "{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f @(
        (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Actor, $EventType, $From, $To,
        ($Detail -replace "`t", ' ' -replace "`r?`n", ' | ')
    )
}

# Expected SHA-256 per file, computed from the tag content via the contents
# API (issue #20 semantics; issue #22 makes it trustworthy and cheap to
# repeat: the ref is pinned to the tag's commit SHA and repeat fetches in
# one session are ETag-replayed). Files whose fetch fails or that return an
# API error body (rate limit) are simply absent from the result - the
# caller treats that as 'unknown', never as a hash to compare against.
function Get-ExpectedFileHashes {
    param([string]$Tag, [string[]]$Names, [string]$FetchRef = '')
    # $FetchRef: commit SHA the tag resolved to (stale-CDN hardening). The
    # fingerprints MUST come from the same immutable snapshot the downloads
    # will use. Falls back to the tag itself when pinning was unavailable.
    $ref = if ($FetchRef) { $FetchRef } else { $Tag }
    $result = @{}
    foreach ($n in $Names) {
        try {
            $remote = Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/contents/$SkillPath/$n`?ref=$ref" 30
            $t = $remote.TrimEnd()
            if ($t.StartsWith('{') -and $t -match '"message"\s*:\s*"') { continue }
            $result[$n] = Get-ContentHash $t
        } catch {
            Write-Debug "Expected hash fetch failed for ${n}: $($_.Exception.Message)"
        }
    }
    return $result
}

function Get-ReleaseChecksums {
    # Fetches the release-published checksums.sha256 asset (if present) and
    # returns a hashtable of file name -> lowercase hex SHA-256. Authoritative
    # source for update verification; callers fall back to per-file API hashes
    # when the asset is missing.
    param($ReleaseInfo)
    $result = @{}
    if (-not $ReleaseInfo) { return $result }
    $assets = @()
    if ($ReleaseInfo.assets) { $assets = @($ReleaseInfo.assets) }
    $asset = $assets | Where-Object { $_.Name -eq 'checksums.sha256' } | Select-Object -First 1
    if (-not $asset -or -not $asset.DownloadUrl) { return $result }
    $tmp = Join-Path $env:TEMP ('checksums_' + [Guid]::NewGuid().ToString('N') + '.tmp')
    try {
        & curl.exe -sL -o $tmp $asset.DownloadUrl 2>$null
        if (Test-Path -LiteralPath $tmp -PathType Leaf) {
            foreach ($line in (Get-Content -LiteralPath $tmp)) {
                $line = $line.Trim()
                if (-not $line -or $line.StartsWith('#')) { continue }
                if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') {
                    $result[$Matches[2].Trim()] = $Matches[1].ToLower()
                }
            }
        }
    } catch { Write-Debug "Get-ReleaseChecksums failed: $($_.Exception.Message)" }
    finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
    return $result
}

function Swap-PendingFile {
    # Atomically replaces $Dest with $New (same volume) via rename, keeping
    # $Old as a safety copy until the swap succeeds. Returns $true on success.
    # On failure the original $Dest is restored and $false is NOT returned -
    # the exception propagates so callers can log it.
    param(
        [Parameter(Mandatory = $true)] [string]$Dest,
        [Parameter(Mandatory = $true)] [string]$New,
        [Parameter(Mandatory = $true)] [string]$Old
    )
    if (-not (Test-Path -LiteralPath $New -PathType Leaf)) { return $false }
    if (Test-Path -LiteralPath $Old) { Remove-Item -LiteralPath $Old -Force -ErrorAction SilentlyContinue }
    $hadDest = Test-Path -LiteralPath $Dest -PathType Leaf
    if ($hadDest) { Move-Item -LiteralPath $Dest -Destination $Old -Force -ErrorAction Stop }
    try {
        Move-Item -LiteralPath $New -Destination $Dest -Force -ErrorAction Stop
    } catch {
        if ($hadDest -and (Test-Path -LiteralPath $Old -PathType Leaf) -and -not (Test-Path -LiteralPath $Dest -PathType Leaf)) {
            Move-Item -LiteralPath $Old -Destination $Dest -Force -ErrorAction SilentlyContinue
        }
        throw
    }
    if (Test-Path -LiteralPath $Old -PathType Leaf) { Remove-Item -LiteralPath $Old -Force -ErrorAction SilentlyContinue }
    return $true
}

# True when the $scriptVer embedded in the fetched text matches the tag
# (v-prefix agnostic). Guards the version-fix heal against stale CDN blobs:
# fetched content claiming an older scriptVer must never heal the marker
# to the tag - the tag's content has not actually arrived.
# ── Release / asset helpers ───────────────────────────────
# Returns structured data for the *latest* GitHub Release of $GitHubRepo.
# Failure contract: $null plus Write-Debug detail, and - when the caller
# passes -Failure - a { Kind; Message } record saying why:
#   no-release  the API answered with no usable release
#   rate-limit  API error body reporting a rate limit
#   api         any other API error body
#   transport   the fetch itself threw (network/TLS/retries exhausted)
# Auth, Accept and retries live in Invoke-GitHubGet (the only transport),
# so this helper builds no headers of its own.
function Get-ReleaseInfo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string]$Repo = $GitHubRepo,
        # 'stable' (default) or 'beta'. Beta fetches the release list and
        # takes the newest release overall, including prereleases.
        [Parameter(Mandatory = $false)]
        [string]$Channel = 'stable',
        # Out: the failure detail, for callers that render their own message.
        # Update-FromGitHub keeps the pre-refactor rate-limit hints and the
        # raw API text this way. Callers that only need $null omit it.
        [Parameter(Mandatory = $false)]
        [ref]$Failure
    )
    $url = if ($Channel -eq 'beta') {
        "https://api.github.com/repos/$Repo/releases?per_page=1"
    } else {
        "https://api.github.com/repos/$Repo/releases/latest"
    }

    try {
        $rel = Invoke-GitHubGet $url 15 | ConvertFrom-Json
        if ($rel -is [array]) { $rel = $rel[0] }
        if (-not $rel -or -not $rel.tag_name) {
            if ($Failure) {
                $apiMsg = if ($rel -and $rel.message) { [string]$rel.message } else { '' }
                $Failure.Value = [pscustomobject]@{
                    Kind    = if (-not $apiMsg) { 'no-release' } elseif ($apiMsg -match 'rate limit') { 'rate-limit' } else { 'api' }
                    Message = $apiMsg
                }
            }
            return $null
        }

        $assets = @()
        if ($rel.assets) {
            foreach ($a in $rel.assets) {
                $assets += [pscustomobject]@{
                    Name       = $a.name
                    Size       = $a.size
                    DownloadUrl = $a.browser_download_url
                    ContentType = $a.content_type
                }
            }
        }

        # Pull the $scriptVer out of the menu script inside the release blob;
        # used by the confirmation panel so the user sees "real" version.
        $scriptVer = ''
        try {
            $menuText = Get-RemoteFile -Name 'mumu-menu.ps1' -Ref $rel.tag_name
            if ($menuText) {
                $m = [regex]::Match($menuText, "(?m)^`$scriptVer\s*=\s*'([^']+)'")
                if ($m.Success) { $scriptVer = $m.Groups[1].Value }
            }
        } catch { Write-Debug "Get-ReleaseInfo: scriptVer probe failed: $($_.Exception.Message)" }

        return [pscustomobject]@{
            Tag            = $rel.tag_name
            Prerelease     = [bool]$rel.prerelease
            # Explicit [datetime]: PS 5.1 ConvertFrom-Json keeps ISO dates as
            # strings, pwsh 7 auto-converts - the cast pins the shape so both
            # engines (and the CI matrix) see the same [datetime] property.
            PublishedAt    = if ($rel.published_at) { [datetime]$rel.published_at } else { $null }
            TargetCommit   = $rel.target_commitish
            Author         = if ($rel.author) { $rel.author.login } else { '' }
            Body           = $rel.body
            ScriptVer      = $scriptVer
            AssetCount     = $assets.Count
            Assets         = $assets
            DownloadUrl    = if ($rel.assets -and $rel.assets.Count -gt 0) { $rel.assets[0].browser_download_url } else { '' }
            AssetFilenames = if ($assets.Count -gt 0) { ($assets.Name -join ', ') } else { '' }
        }
    } catch {
        Write-Debug "Get-ReleaseInfo failed: $($_.Exception.Message)"
        if ($Failure) { $Failure.Value = [pscustomobject]@{ Kind = 'transport'; Message = $_.Exception.Message } }
        return $null
    }
}

function Test-ScriptVerMatchesTag {
    param([string]$Text, [string]$Tag)
    $m = [regex]::Match($Text, "(?m)^\s*\`$scriptVer\s*=\s*'(\d+(?:\.\d+){1,3})'")
    if (-not $m.Success) { return $false }
    try { return ((Compare-ScriptVersion -A $m.Groups[1].Value -B $Tag) -eq 0) } catch { return $false }
}

# The from->to arrow for journal lines: an empty 'from' with a non-empty
# 'to' means the field did not exist yet (fresh install, marker file
# absent) and renders as (new) instead of a bare leading arrow.
function Get-JournalArrow {
    param([string]$From, [string]$To)
    if ($From -and $To) { return "$From -> $To" }
    if ($To) { return "(new) -> $To" }
    return $From
}

# ── Update journal (shared with bootstrap-update.ps1) ────────────────
# Tab-separated UTF-8 at $ScriptDir\update-journal.log, one event per line:
#   timestamp<TAB>actor<TAB>event<TAB>from<TAB>to<TAB>detail
# Actors: menu ([U] updater), bootstrap (bootstrap-update.ps1).
# Rotates at 256 KB keeping a single .old generation. Best-effort: a
# logging failure must never break the update itself.
$script:JournalFile = Join-Path $ScriptDir 'update-journal.log'

function Write-UpdateJournal {
    param([string]$EventType, [string]$From = '', [string]$To = '', [string]$Detail = '')
    try {
        $oldPath = "$script:JournalFile.old"
        if ((Test-Path -LiteralPath $script:JournalFile -PathType Leaf) -and (Get-Item -LiteralPath $script:JournalFile).Length -gt 256KB) {
            Move-Item -LiteralPath $script:JournalFile -Destination $oldPath -Force
        }
        $line = Format-JournalEvent -Actor 'menu' -EventType $EventType -From $From -To $To -Detail $Detail
        [System.IO.File]::AppendAllText($script:JournalFile, $line + [Environment]::NewLine, [System.Text.Encoding]::UTF8)
    } catch {
        Write-Debug "Update journal write failed: $($_.Exception.Message)"
    }
}

# ── Single-flight update lock (issue #24) ─────────────────────────────
# [U] and bootstrap-update.ps1 write the same files (.version, scripts,
# journal). Two concurrent updaters could corrupt state or double-apply.
# The lock is a .update-lock file created with CreateNew - the create call
# itself is the atomic test-and-set, so two processes can never both win.
# Content: PID + timestamp (which process holds it, and since when).
# A lock older than 10 minutes is treated as the leftover of a crashed
# process and is broken. Always released in finally, including Ctrl+C.
$script:UpdateLockStaleMinutes = 10
# Hang detection: a live process that stops making CPU progress for this many
# minutes is treated as stuck (broken) even before the 10-minute stale limit.
$script:UpdateLockHangMinutes = 2

function Test-UpdateLockStale {
    # Pure-ish decision helper: is this lock file older than the stale limit?
    param([string]$LockPath)
    # Local fallback so the helper stays correct even when extracted from
    # the script without the script-scope default (tests, dot-sourcing).
    $limit = if ($script:UpdateLockStaleMinutes) { [int]$script:UpdateLockStaleMinutes } else { 10 }
    try {
        if (-not (Test-Path -LiteralPath $LockPath -PathType Leaf)) { return $false }
        $itemLwt = [System.IO.File]::GetLastWriteTime($LockPath)
        $age = ((Get-Date) - $itemLwt).TotalMinutes
        if ($age -gt $limit) { return $true }
        # The lock names its holder (PID + start time). When a killed or crashed
        # updater leaves the file behind, the PID is gone: waiting the full 10
        # minutes then is pointless. A 30 s floor keeps a lock that was just
        # created from being broken before its owner is visible. A reused PID
        # is caught by the start time - the new owner started after the lock
        # was written.
        if ($age -lt 0.25) { return $false }
        $line = ''
        try { $line = Get-Content -LiteralPath $LockPath -TotalCount 1 -ErrorAction Stop } catch { Write-Debug "Lock owner read failed: $($_.Exception.Message)" }
        if (-not ($line -match '^PID (\d+) started ')) { return $false }
        $ownerPid = [int]$Matches[1]
        if ($ownerPid -eq $PID) { return $false }
        $owner = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
        if (-not $owner) { return $true }
        # A reused PID usually belongs to an unrelated process (browser, editor).
        # Only a PowerShell host can legitimately hold this lock.
        if ($owner.ProcessName -notmatch 'powershell|pwsh') { return $true }
        try {
            if ($owner.StartTime -gt $itemLwt.AddSeconds(5)) { return $true }
        } catch { Write-Debug "Lock owner start time failed: $($_.Exception.Message)" }
        # Hang detection: a live updater that has made no CPU progress for the
        # configured hang window is treated as stuck and broken, even before
        # the 10-minute stale limit. Sampling is short (300 ms) and only runs
        # for a live foreign process, so healthy updates are not delayed.
        $hangLimit = if ($script:UpdateLockHangMinutes) { [int]$script:UpdateLockHangMinutes } else { 2 }
        if ($age -gt $hangLimit) {
            try {
                $cpu1 = $owner.TotalProcessorTime
                Start-Sleep -Milliseconds 300
                $owner2 = Get-Process -Id $ownerPid -ErrorAction Stop
                $cpu2 = $owner2.TotalProcessorTime
                if ($cpu1 -eq $cpu2) { return $true }
            } catch { Write-Debug "Lock owner hang check failed: $($_.Exception.Message)" }
        }
        # PID reuse guard: the live process must actually be running an updater.
        # A reused PID belonging to an unrelated PowerShell session (UI, menu)
        # would otherwise keep a stale lock alive forever.
        try {
            $cmdLine = (Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $ownerPid" -ErrorAction Stop).CommandLine
            if ($cmdLine -and ($cmdLine -notmatch 'bootstrap-update|mumu-menu')) { return $true }
        } catch { Write-Debug "Lock owner command line check failed: $($_.Exception.Message)" }
        return $false
    } catch {
        # Unreadable lock - treat as fresh rather than break someone's live update.
        Write-Debug "Lock staleness check failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-UpdateLockMessage {
    # Human-readable reason for a lock refusal (owner PID + age).
    param([string]$LockPath)
    $owner = ''
    try {
        if (Test-Path -LiteralPath $LockPath -PathType Leaf) {
            $owner = (Get-Content -LiteralPath $LockPath -TotalCount 1 -ErrorAction SilentlyContinue)
        }
    } catch { Write-Debug "Lock owner read failed: $($_.Exception.Message)" }
    $limit = if ($script:UpdateLockStaleMinutes) { [int]$script:UpdateLockStaleMinutes } else { 10 }
    $age = ''
    try {
        if (Test-Path -LiteralPath $LockPath -PathType Leaf) {
            $mins = [math]::Round(((Get-Date) - (Get-Item -LiteralPath $LockPath).LastWriteTime).TotalMinutes, 1)
            $age = ", age ${mins} min"
        }
    } catch { Write-Debug "Lock age read failed: $($_.Exception.Message)" }
    return ("held by {0}{1}. Close that updater or wait; if it crashed, the lock expires after {2} minutes." -f $owner, $age, $limit)
}

function New-UpdateLock {
    # Atomically claim the update lock. Returns $true if WE hold it now.
    # Handles the stale case (break + retry once, create-then-break to close
    # the classic break/recreate race window) and rethrows anything else.
    param([string]$Dir)
    $lockPath = Join-Path $Dir '.update-lock'
    $now = Get-Date
    $payload = "PID $PID started $($now.ToString('yyyy-MM-dd HH:mm:ss'))"
    try {
        $s = [System.IO.File]::Open($lockPath, 'CreateNew', 'Write', 'None')
        $w = [System.IO.StreamWriter]::new($s)
        $w.Write($payload)
        $w.Flush(); $w.Dispose(); $s.Dispose()
        return $true
    } catch [System.IO.IOException] {
        if (-not (Test-UpdateLockStale -LockPath $lockPath)) {
            Write-Host ''
            Write-Host '  Another update is already running:' -ForegroundColor Yellow
            Write-Host ("  " + (Get-UpdateLockMessage -LockPath $lockPath)) -ForegroundColor Yellow
            if ($script:JournalFile) { Write-UpdateJournal -EventType 'update-skipped' -Detail '.update-lock held by another process' }
            return $false
        }
        # Stale lock: create-then-break. Only the process that successfully
        # creates .update-lock.new may delete and re-create the lock, so two
        # racers cannot both end up holding it.
        $claimPath = "$lockPath.new"
        try {
            $c = [System.IO.File]::Open($claimPath, 'CreateNew', 'Write', 'None')
            $cw = [System.IO.StreamWriter]::new($c)
            $cw.Write("stale-break by PID $PID")
            $cw.Flush(); $cw.Dispose(); $c.Dispose()
        } catch {
            Write-Host '  Another update is already breaking a stale lock.' -ForegroundColor Yellow
            if ($script:JournalFile) { Write-UpdateJournal -EventType 'update-skipped' -Detail '.update-lock stale-break race lost' }
            return $false
        }
        try {
            Remove-Item -LiteralPath $lockPath -Force
            Remove-Item -LiteralPath $claimPath -Force -ErrorAction SilentlyContinue
            Write-Host '  Removed a stale update lock (leftover of a crashed updater).' -ForegroundColor DarkGray
            $s2 = [System.IO.File]::Open($lockPath, 'CreateNew', 'Write', 'None')
            $w2 = [System.IO.StreamWriter]::new($s2)
            $w2.Write($payload)
            $w2.Flush(); $w2.Dispose(); $s2.Dispose()
            return $true
        } catch {
            Remove-Item -LiteralPath $claimPath -Force -ErrorAction SilentlyContinue
            Write-Host '  Another update started while the stale lock was being broken.' -ForegroundColor Yellow
            if ($script:JournalFile) { Write-UpdateJournal -EventType 'update-skipped' -Detail '.update-lock lost stale-break race' }
            return $false
        }
    }
}

function Remove-UpdateLock {
    param([string]$Dir)
    try { Remove-Item -LiteralPath (Join-Path $Dir '.update-lock') -Force -ErrorAction SilentlyContinue } catch { Write-Debug "Lock removal failed: $($_.Exception.Message)" }
    try { Remove-Item -LiteralPath (Join-Path $Dir '.update-lock.new') -Force -ErrorAction SilentlyContinue } catch { Write-Debug "Lock claim cleanup failed: $($_.Exception.Message)" }
}

# ── Verify installation: local files vs current release tag (#18) ────
# Compares SHA-256 of the install's files against the tag blobs and
# prints an OK / differs / missing report. Returns report entries
# (status|name|detail) so tests can assert on the logic without IO.
function Test-InstallationIntegrity {
    param([string]$Tag = '')
    $report = @()
    try {
        if (-not $Tag) {
            try { $rel = Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/releases/latest" 15 | ConvertFrom-Json } catch { $rel = $null }
            if ($rel -and $rel.tag_name) { $Tag = $rel.tag_name }
            else {
                $msg = if ($rel -and $rel.message) { $rel.message } else { 'could not resolve the latest release (network or rate limit)' }
                Write-Host "  Cannot determine current release: $msg" -ForegroundColor Yellow
                return , @()
            }
        }
        $report += "verify-start|$Tag"

        # Issue #22: resolve the tag once to its commit SHA and fetch all
        # content through that pinned ref. The contents API resolves
        # ?ref=<tag> at fetch time, so an edge can serve the previous
        # commit's blob minutes after the push (seen live after v1.20.3 and
        # again after v1.20.4). A commit SHA is immutable, so a fetch
        # through the pinned URL cannot see a stale tag mapping. If
        # resolution fails, the check proceeds exactly as before.
        # NOTE: $Tag stays the human-readable tag - the semantic .version
        # comparison below needs a parseable version, not a SHA (regression
        # caught live in v1.21.0: overwriting $Tag disabled the semantic
        # branch and false-DRIFTed a healthy .version marker).
        $FetchRef = $Tag
        $pinnedRefNote = ''
        if ($Tag -notmatch '^[0-9a-fA-F]{40}$' -and $GitHubRepo) {
            try {
                $sha = Resolve-GitRefSha -RepoPart $GitHubRepo -Ref $Tag 15
                if ($sha -and $sha -match '^[0-9a-fA-F]{40}$') {
                    $FetchRef = $sha
                    $pinnedRefNote = " (pinned to commit $($sha.Substring(0, 8)))"
                    $report += "ref-pin|$sha"
                    Write-Host "  Tag pinned to commit $($sha.Substring(0, 8)) - stale-CDN reads impossible" -ForegroundColor DarkGray
                } else {
                    $report += 'ref-pin-failed|tag-url kept'
                }
            } catch {
                # Pinning is an optimization on top of the check, never a
                # precondition: proceed with the plain tag URL.
                $report += 'ref-pin-failed|tag-url kept'
                Write-Debug "Ref pin failed: $($_.Exception.Message)"
            }
        }

        $files = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')
        $verFile = Join-Path $ScriptDir '.version'
        $localTag = ''
        if (Test-Path -LiteralPath $verFile) {
            try { $localTag = (Get-Content -LiteralPath $verFile -Raw -Encoding UTF8).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
        }
        if ($localTag) { $files += '.version' }

        Write-Host ''
        Write-Host "  === Verify installation vs $Tag ===" -ForegroundColor Cyan
        $okFiles = @(); $driftFiles = @(); $missingFiles = @()
        foreach ($f in $files) {
            $local = Join-Path $ScriptDir $f
            if (-not (Test-Path -LiteralPath $local -PathType Leaf)) {
                $missingFiles += $f
                $report += "MISSING|$f|"
                Write-Host ("  {0,-8} {1}" -f 'MISSING', $f) -ForegroundColor Red
                continue
            }
            # The .version marker is compared semantically, not by content:
            # a tag can legitimately lag the installed marker by one release
            # (the sync-version bot lands after the tag), so a local marker
            # that is EQUAL OR NEWER than the tag's marker is not drift -
            # even when the bytes differ. An unparseable/older marker still
            # falls through to the content comparison (conservative).
            if ($f -eq '.version' -and $localTag) {
                $sem = $null
                try { $sem = Compare-ScriptVersion -A $localTag -B $Tag } catch { $sem = $null }
                if ($null -ne $sem -and $sem -ge 0) {
                    $okFiles += $f
                    $report += "OK-SEMANTIC|.version|local=$localTag"
                    Write-Host ("  {0,-8} .version  (marker {1} - current or newer than the tag's lagged marker)" -f 'OK', $localTag) -ForegroundColor Green
                    continue
                }
            }
            # Same normalization as the update path: CRLF stripped, BOM ignored.
            # Get-ContentHash trims trailing whitespace symmetrically
            # (mirrors Invoke-GitHubGet's TrimEnd) - see its header comment.
            $localHash = Get-ContentHash ([System.IO.File]::ReadAllText($local))
            try {
                $remote = Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/contents/$f`?ref=$FetchRef" 30
            } catch {
                $report += "DOWNLOAD-FAIL|$f|$($_.Exception.Message)"
                Write-Host ("  {0,-8} {1}  ({2})" -f 'N/A', $f, $_.Exception.Message) -ForegroundColor Yellow
                continue
            }
            # An API error (rate limit, auth) can arrive with HTTP 200-ish
            # semantics and curl exit 0 - hashing it would report bogus drift.
            # Same philosophy as the updater's JSON guards.
            $trimmedRemote = $remote.TrimEnd()
            if ($trimmedRemote.StartsWith('{') -and $trimmedRemote -match '"message"\s*:\s*"') {
                $report += "DOWNLOAD-FAIL|$f|API error response instead of file content"
                Write-Host ("  {0,-8} {1}  (API error instead of content - retry later)" -f 'N/A', $f) -ForegroundColor Yellow
                continue
            }
            $remoteHash = Get-ContentHash $trimmedRemote
            if ($localHash -eq $remoteHash) {
                $okFiles += $f
                $report += "OK|$f|$localHash"
                Write-Host ("  {0,-8} {1}" -f 'OK', $f) -ForegroundColor Green
                if ($f -eq '.version') {
                    Write-Host "           marker is current ($localTag)" -ForegroundColor DarkGray
                }
            } else {
                # The tag->SHA pin above already makes a stale tag mapping
                # impossible; this second fetch now only guards against a
                # rare bad edge read. With ETag caching the recheck costs
                # one conditional request (usually a 304 replay).
                $remoteHash2 = ''
                try {
                    $remote2 = Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/contents/$f`?ref=$FetchRef" 30
                    if ($remote2) {
                        $t2 = $remote2.TrimEnd()
                        if (-not ($t2.StartsWith('{') -and $t2 -match '"message"\s*:\s*"')) { $remoteHash2 = Get-ContentHash $t2 }
                    }
                } catch { Write-Debug "Drift recheck failed for ${f}: $($_.Exception.Message)" }
                if ($remoteHash2 -eq $localHash) {
                    $okFiles += $f
                    $report += "OK|$f|$localHash"
                    Write-Host ("  {0,-8} {1}  (rechecked - first read was stale)" -f 'OK', $f) -ForegroundColor Green
                } else {
                    $shown = if ($remoteHash2) { $remoteHash2 } else { $remoteHash }
                    $driftFiles += $f
                    $report += "DRIFT|$f|expected=$shown local=$localHash"
                    Write-Host ("  {0,-8} {1}" -f 'DRIFT', $f) -ForegroundColor Red
                    Write-Host ("           expected {0}..." -f $shown.Substring(0, 16)) -ForegroundColor DarkGray
                    Write-Host ("           local    {0}..." -f $localHash.Substring(0, 16)) -ForegroundColor DarkGray
                }
            }
        }

        # Stale .version marker: content matches the tag but the marker file
        # still names an older release - the updater heals this via version-fix.
        # Semantically equal markers (v-prefix differences, 1.2.3 == v1.2.3)
        # are NOT drift: the sync-version bot lands after the release tag, so
        # a freshly tagged release can legitimately ship the previous
        # .version spelling.
        $verDrift = @($report | Where-Object { $_ -match '^(DRIFT|MISSING)\|\.version\|' }).Count -gt 0
        $markerStale = $false
        if ($localTag -and (-not $verDrift)) {
            try { $markerStale = ((Compare-ScriptVersion -A $localTag -B $Tag) -lt 0) } catch { $markerStale = ($localTag -ne $Tag) }
        }
        if ($markerStale) {
            Write-Host "  Note: content matches $Tag but .version says $localTag (stale marker, run [U] to heal it)" -ForegroundColor Yellow
        }

        Write-Host ''
        if (($driftFiles.Count + $missingFiles.Count) -gt 0) {
            $bad = @($driftFiles) + @($missingFiles)
            Write-Host ("  Drift detected (files: {0})" -f ($bad -join ', ')) -ForegroundColor Red
            $report += "summary|drift|$($bad -join ',')"
        } elseif (@($report | Where-Object { $_ -like 'DOWNLOAD-FAIL|*' }).Count -gt 0) {
            Write-Host "  Installation matches $Tag (reachable files OK; some could not be downloaded)" -ForegroundColor Yellow
            $report += 'summary|partial|download failures'
        } else {
            Write-Host "  Installation matches $Tag" -ForegroundColor Green
            $report += 'summary|ok|'
        }
    } catch {
        Write-Host "  Verification failed: $($_.Exception.Message)" -ForegroundColor Yellow
        $report += "error|$($_.Exception.Message)|"
    }
    return , $report
}

# ── Release ZIP self-test (issue #19) ────────────────────────────────
# Client-side mirror of the CI checks before a manual ZIP install:
# sidecar sha256, exact release file set, scriptVer vs tag. Pure (no IO
# side effects beyond reading the archive) so tests can assert on it.
function Test-ReleaseZip {
    param(
        [Parameter(Mandatory = $true)] [string]$ZipPath,
        [Parameter(Mandatory = $true)] [string]$ExpectedTag,
        [string]$SidecarPath = "$ZipPath.sha256"
    )
    $expectedFiles = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', '.version', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')
    $checks = @()
    $ok = $true
    $zipVer = ''
    $names = @()

    if (-not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) {
        return [pscustomobject]@{ Ok = $false; ZipHash = ''; SidecarHash = ''; Checks = @("zip: MISSING ($ZipPath)"); EntryNames = @(); ZipVersion = '' }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue

    # Check 1: ZIP hash vs sidecar
    $zipHash = ''
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($ZipPath)
        try { $zipHash = ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLower() } finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
    $sidecarHash = ''
    if (Test-Path -LiteralPath $SidecarPath -PathType Leaf) {
        $first = (Get-Content -LiteralPath $SidecarPath -TotalCount 1) -as [string]
        if ($first -match '^([0-9a-fA-F]{64})\b') { $sidecarHash = $Matches[1].ToLower() }
    }
    $sidecarOk = ($sidecarHash -ne '') -and ($sidecarHash -eq $zipHash)
    if ($sidecarOk) {
        $checks += "sha256: OK (match with sidecar)"
    } else {
        $sidecarShown = if ($sidecarHash) { $sidecarHash.Substring(0, [Math]::Min(16, $sidecarHash.Length)) + '...' } else { 'MISSING' }
        $checks += "sha256: MISMATCH (zip=$($zipHash.Substring(0, 16))... sidecar=$sidecarShown)"
        $ok = $false
    }

    # Checks 2 + 3: archive contents
    $zip = $null
    try { $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath) } catch {
        $checks += "archive: unreadable ($($_.Exception.Message))"
        $ok = $false
    }
    if ($zip) {
        try {
            # Contract: Test-ReleaseZip never throws - a corrupt central
            # directory / local file header must surface as Ok=$false with a
            # check line, not as a terminating error in [F]/-VerifyZip.
            try {
            $names = @($zip.Entries | ForEach-Object { $_.FullName } | Where-Object { $_ -and ($_ -notmatch '/$') } | ForEach-Object { $_ -replace '^\./', '' -replace '^.*[/\\]', '' } | Sort-Object -Unique)
            $missing = @($expectedFiles | Where-Object { $names -notcontains $_ })
            $extras = @($names | Where-Object { $expectedFiles -notcontains $_ })
            if (($missing.Count -eq 0) -and ($extras.Count -eq 0)) {
                $checks += "file set: OK ($($expectedFiles.Count) files)"
            } else {
                $parts = @()
                if ($missing.Count -gt 0) { $parts += "missing: $($missing -join ', ')" }
                if ($extras.Count -gt 0) { $parts += "unexpected: $($extras -join ', ')" }
                $checks += "file set: MISMATCH ($($parts -join '; '))"
                $ok = $false
            }

            $menuEntry = $zip.Entries | Where-Object { (($_.FullName -replace '^\./', '') -replace '^.*[/\\]', '') -eq 'mumu-menu.ps1' } | Select-Object -First 1
            if ($menuEntry) {
                $reader = New-Object System.IO.StreamReader($menuEntry.Open(), [System.Text.Encoding]::UTF8)
                try {
                    for ($i = 0; ($i -lt 320) -and (-not $reader.EndOfStream); $i++) {
                        $line = $reader.ReadLine()
                        if ($line -match "^\s*\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $zipVer = $Matches[1]; break }
                    }
                } finally { $reader.Dispose() }
            }
            $expectedVer = $ExpectedTag -replace '^v', ''
            if ($zipVer -and ($zipVer -eq $expectedVer)) {
                $checks += "scriptVer: OK ($zipVer matches $ExpectedTag)"
            } else {
                $checks += "scriptVer: MISMATCH (zip=$(if ($zipVer) { $zipVer } else { 'NOT FOUND' }) expected=$expectedVer)"
                $ok = $false
            }
            } catch {
                # Corrupt local file header / central directory threw mid-scan.
                $checks += "archive: corrupt ($($_.Exception.Message))"
                $ok = $false
            }
        } finally { $zip.Dispose() }
    }

    [pscustomobject]@{ Ok = $ok; ZipHash = $zipHash; SidecarHash = $sidecarHash; Checks = $checks; EntryNames = $names; ZipVersion = $zipVer }
}

function Show-InstallVerify {
    Write-Host ''
    Write-Host (T 'Verifying installation against the current release tag...') -ForegroundColor Cyan
    $resolvedTag = ''
    $integrityReport = @()
    try {
        $rel = Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/releases/latest" 15 | ConvertFrom-Json
        if ($rel -and $rel.tag_name) {
            $resolvedTag = $rel.tag_name
            # Plain assignment (no @()): the function returns ', $report'
            # and @() would keep the array nested - the pipeline below must
            # see the individual report STRINGS, or -match runs on the array
            # itself and never populates $Matches (live smoke, v10.2.0).
            $integrityReport = Test-InstallationIntegrity -Tag $resolvedTag
            if ($null -eq $integrityReport) { $integrityReport = @() }
        } else {
            $msg = if ($rel -and $rel.message) { $rel.message } else { 'no release found' }
            Write-Host ((T '  Cannot determine current release: {0}') -f $msg) -ForegroundColor Yellow
        }
    } catch {
        Write-Host ((T '  Cannot determine current release: {0}') -f $_.Exception.Message) -ForegroundColor Yellow
    }

    # Auto-repair: [F] is the flow that DETECTS DRIFT/MISSING, so it is also
    # the flow that offers to fix them - the bad files are re-downloaded
    # from the pinned release with backup, SHA-256 verification and journal
    # (Repair-Installation). Declining changes nothing.
    $badFiles = @()
    foreach ($entry in $integrityReport) {
        if ($entry -match '^(DRIFT|MISSING)\|([^|]+)\|') { $badFiles += $Matches[2] }
    }
    if ($resolvedTag -and $badFiles.Count -gt 0) {
        Write-Host ''
        Write-Host ((T '  Drifted or missing: {0}') -f ($badFiles -join ', ')) -ForegroundColor Yellow
        $repairAsk = Read-Host ((T '  Repair from release {0} now? (y/N)') -f $resolvedTag)
        if ($repairAsk -eq 'y' -or $repairAsk -eq 'Y') {
            $null = Repair-Installation -Tag $resolvedTag -BadFiles $badFiles
        }
    }

    # Optional: verify a downloaded release ZIP before a manual install (#19).
    # Release ZIPs are unpacked by hand - this is the 'before unpacking' gate.
    try {
        Write-Host ''
        $zipAsk = Read-Host (T '  Verify a downloaded release ZIP? (y/N)')
        if ($zipAsk -eq 'y' -or $zipAsk -eq 'Y') {
            $defaultZip = "MuMuManager-CLI-Menu-$resolvedTag.zip"
            $zipInput = Read-Host ((T '  ZIP path (Enter = .{0})') -f $defaultZip)
            if (-not $zipInput) { $zipInput = $defaultZip }
            $zipPath = if ([System.IO.Path]::IsPathRooted($zipInput)) { $zipInput } else { Join-Path (Get-Location) $zipInput }
            $zipTag = if ([IO.Path]::GetFileName($zipPath) -match '(v[0-9]+\.[0-9]+\.[0-9]+)') { $Matches[1] } else { $resolvedTag }
            if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
                # Nothing sinister: the user just has no archive at that path.
                # Say so plainly and skip - a missing file is not tampering.
                Write-Host ((T '  No ZIP found at {0} - nothing to verify. (Download MuMuManager-CLI-Menu-{1}.zip from the release page first, or correct the path.)') -f $zipPath, $zipTag) -ForegroundColor Yellow
                Write-Host ''
                return
            }
            $r = Test-ReleaseZip -ZipPath $zipPath -ExpectedTag $zipTag
            Write-Host ''
            foreach ($c in $r.Checks) {
                Write-Host "  $c" -ForegroundColor $(if ($c -match ': OK') { 'Green' } else { 'Red' })
            }
            if ($r.Ok) {
                Write-Host ((T 'ZIP: OK ({0} files, sha256 match) - safe to install') -f $r.EntryNames.Count) -ForegroundColor Green
                Write-UpdateJournal -EventType 'zip-verify-ok' -From '' -To $zipTag -Detail "sha256 match; $($r.EntryNames.Count) files"
            } else {
                Write-Host (T 'ZIP: FAILED - do not install from this archive') -ForegroundColor Red
                Write-UpdateJournal -EventType 'zip-verify-fail' -From '' -To $zipTag -Detail ($r.Checks -join '; ')
            }
        }
    } catch {
        Write-Debug "ZIP verify failed: $($_.Exception.Message)"
    }
}

# ── [F] auto-repair: restore drifted/missing files from the release ──
# Offered by Show-InstallVerify when the integrity check reports
# DRIFT/MISSING. Reuses the [U] updater's invariants: single-flight lock,
# tag->commit pinning, backup before overwrite, SHA-256 verification of
# every byte written, .new staging for the running script (applied at the
# next menu start), and repair-ok/repair-fail journal events. Downloads
# are byte-faithful (raw bytes to disk; the UTF-8 decode is only for the
# JSON-metadata guard and the hash) - the same contract as [U].
function Repair-Installation {
    param([string]$Tag, [string[]]$BadFiles)
    # Whitelist: repair never writes a file the release itself ships.
    $bad = @($BadFiles | Where-Object { $_ -match '^(mumu-menu\.ps1|SKILL\.md|README\.md|bootstrap-update\.ps1|Watch-MumuConnections\.ps1|Test-MumuTunnelAB\.ps1|Diag-MumuNx\.ps1|mmor-run\.ps1|mumu-token-manager\.ps1|\.version)$' })
    if (-not $Tag -or $bad.Count -eq 0) {
        Write-Host '  Repair: nothing to repair (no recognized files requested).' -ForegroundColor DarkGray
        return $false
    }
    # Pin the tag to its commit SHA - repairs must read the same immutable
    # snapshot [F] verified against (stale-CDN hardening, issue #22).
    $fetchRef = $Tag
    if ($Tag -notmatch '^[0-9a-fA-F]{40}$' -and $GitHubRepo) {
        try {
            $sha = Resolve-GitRefSha -RepoPart $GitHubRepo -Ref $Tag 15
            if ($sha -and $sha -match '^[0-9a-fA-F]{40}$') {
                $fetchRef = $sha
                Write-Host ((T '  Repair pinned to commit {0}') -f $sha.Substring(0, 8)) -ForegroundColor DarkGray
            }
        } catch { Write-Debug "Repair ref pin failed: $($_.Exception.Message)" }
    }
    # Expected fingerprints from the pinned snapshot. Absent when the API
    # is unreachable - each file then reports 'unverified' honestly instead
    # of being written blind (the hash gate of issue #20 stays authoritative).
    $expected = @{}
    try { $expected = Get-ExpectedFileHashes -Tag $Tag -Names $bad -FetchRef $fetchRef } catch { Write-Debug "Repair expected-hash fetch failed: $($_.Exception.Message)" }

    # Single-flight lock (issue #24) - same mutation gate as [U].
    if (-not (New-UpdateLock -Dir $ScriptDir)) { return $false }
    try {
        # Backup the files being repaired before they are replaced.
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $backupDir = Join-Path $ScriptDir "backup\$stamp"
        foreach ($f in $bad) {
            $p = Join-Path $ScriptDir $f
            if (Test-Path -LiteralPath $p -PathType Leaf) {
                New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                Copy-Item -LiteralPath $p -Destination (Join-Path $backupDir $f) -Force
            }
        }
        if (Test-Path -LiteralPath $backupDir) { Write-Host ((T '  Backup saved: backup\{0}') -f $stamp) -ForegroundColor DarkGray }

        $ok = 0
        $failed = 0
        $details = @()
        foreach ($f in $bad) {
            $dest = Join-Path $ScriptDir $f
            Write-Host ((T '  Repairing {0}...') -f $f) -ForegroundColor Yellow
            $tmp = Join-Path $env:TEMP ('mumu_repair_' + [Guid]::NewGuid().ToString('N') + '.tmp')
            try {
                $url = "https://api.github.com/repos/$GitHubRepo/contents/$SkillPath/$f`?ref=$fetchRef"
                # No stderr redirection on the native call: under Windows
                # PowerShell 5.1 a redirected native stderr turns the first
                # curl error line into a terminating error (bootstrap field
                # report, v10.2.0) - plain text on both engines instead.
                $dlBase = @('-sS', '--fail', '--retry', '2', '--retry-delay', '1', '--connect-timeout', '15', '--max-time', '30', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $tmp)
                # Public content: a download never carries the token.
                & curl.exe @($dlBase + @($url))
                if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tmp) -or (Get-Item -LiteralPath $tmp -ErrorAction SilentlyContinue).Length -eq 0) {
                    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                }
                # Known-IP fallback for a poisoned DNS answer: retry against the
                # known GitHub IPs via --resolve (SNI and cert check stay on
                # api.github.com, so a wrong address can only fail).
                if (-not (Test-Path -LiteralPath $tmp) -or (Get-Item -LiteralPath $tmp -ErrorAction SilentlyContinue).Length -eq 0) {
                    $ipArgs = @('-sS', '--fail', '--retry', '1', '--retry-delay', '1', '--connect-timeout', '5', '--max-time', '12', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $tmp)
                    foreach ($ip in $script:GitHubApiIps) {
                        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                        & curl.exe @($ipArgs + @('--resolve', "api.github.com:443:$ip", $url))
                        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmp) -and (Get-Item -LiteralPath $tmp -ErrorAction SilentlyContinue).Length -gt 0) { break }
                        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                    }
                }
                # CDN transport fallback: one attempt through cdn.jsdelivr.net
                # (same pinned commit, byte-identical bodies). Transport only -
                # the SHA-256 gate still validates every byte. Mirror serves
                # public repos anonymously, so no auth header is sent.
                if ((-not (Test-Path -LiteralPath $tmp) -or (Get-Item -LiteralPath $tmp -ErrorAction SilentlyContinue).Length -eq 0) -and $url -match '^https://api\.github\.com/repos/([^/]+/[^/]+)/contents/(.+)$') {
                    $cdnRepo = $Matches[1]
                    $cdnPath = $Matches[2]
                    $cdnRef = ''
                    if ($cdnPath -match '^(.+)\?ref=([^&]+)$') {
                        $cdnPath = $Matches[1]
                        $cdnRef = $Matches[2]
                    }
                    if ($cdnRef) {
                        $cdnPath = $cdnPath -replace '(^|/)\./', '$1'
                        $cdnUrl = "https://cdn.jsdelivr.net/gh/$cdnRepo@$cdnRef/$cdnPath"
                        Write-Host '    api.github.com failed - retrying via cdn.jsdelivr.net mirror...' -ForegroundColor DarkGray
                        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                        $cdnArgs = @('-sS', '--fail', '--retry', '1', '--retry-delay', '1', '--connect-timeout', '10', '--max-time', '30', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $tmp, $cdnUrl)
                        & curl.exe @cdnArgs
                    }
                }
                $haveBody = ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmp) -and (Get-Item -LiteralPath $tmp -ErrorAction SilentlyContinue).Length -gt 0)
                if (-not $haveBody) { throw 'download failed (file not created)' }
                $bytes = [System.IO.File]::ReadAllBytes($tmp)
                $text = [System.Text.Encoding]::UTF8.GetString($bytes)
                # JSON-metadata guard (same contract as [U] and bootstrap):
                # applies only when the body actually starts with '{'.
                if ($text.TrimStart().StartsWith('{')) {
                    if ($text -match '"message"\s*:\s*"') {
                        $errMsg = if ($text -match '"message"\s*:\s*"([^"]+)"') { $Matches[1] } else { 'API error' }
                        throw $errMsg
                    }
                    if ($text -match '"encoding"\s*:\s*"base64"') { throw 'received JSON metadata instead of raw content' }
                    if ($text -match '"name"\s*:\s*"' -and $text -match '"_links"') { throw 'received JSON metadata instead of raw content' }
                }
                # Byte verification against the pinned snapshot fingerprint.
                # Get-ContentHash normalizes BOM and trailing whitespace, so
                # this compares exactly like the [U] post-download gate.
                $actual = Get-ContentHash $text
                if ($expected.ContainsKey($f)) {
                    if ($actual -ne $expected[$f]) { throw "hash mismatch (expected $($expected[$f].Substring(0, 16))..., got $($actual.Substring(0, 16))...)" }
                    Write-Host ((T '    hash OK ({0}...)') -f $actual.Substring(0, 16)) -ForegroundColor Green
                } else {
                    Write-Host '    hash unverified (expected fingerprint unavailable)' -ForegroundColor Yellow
                }
                # The running script cannot overwrite itself - stage .new,
                # applied at the next menu start (same as [U]).
                if ($f -eq 'mumu-menu.ps1') {
                    Write-AtomicBytes -Path ($dest + '.new') -Bytes $bytes
                    Write-Host '    saved as mumu-menu.ps1.new (applied on next menu start)' -ForegroundColor Green
                } else {
                    Write-AtomicBytes -Path $dest -Bytes $bytes
                    Write-Host ((T '    {0} restored') -f $f) -ForegroundColor Green
                }
                $ok++
                $details += "$f=ok"
            } catch {
                Write-Host ((T '    Failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
                $failed++
                $details += "$f=fail"
            } finally {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
        }
        if ($failed -gt 0) {
            Write-UpdateJournal -EventType 'repair-fail' -From $Tag -To $Tag -Detail "$ok ok, $failed failed ($($details -join ', '))"
            Write-Host ((T '  Repair finished with {0} failed file(s).') -f $failed) -ForegroundColor Red
            return $false
        }
        Write-UpdateJournal -EventType 'repair-ok' -From $Tag -To $Tag -Detail ($details -join ', ')
        Write-Host ((T '  Repair complete ({0} file(s) restored from {1}).') -f $ok, $Tag) -ForegroundColor Green
        return $true
    } finally {
        # Release in finally: covers success, failure and Ctrl+C (same as [U]).
        Remove-UpdateLock -Dir $ScriptDir
    }
}

# ── [UP] Update plan (dry-run): what [U] would do, nothing replaced ───
# Pure report renderer so tests can assert the facts without side effects.
# Facts come from the caller's fetched release + local install state; the
# only extra lookups are read-only (existing-file sizes, free disk space).
function Show-UpdatePlan {
    param(
        [Parameter(Mandatory = $true)] [string]$Tag,
        [AllowEmptyString()] [string]$LocalTag
    )

    $files = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')
    $present = 0
    $updateSize = 0
    foreach ($f in $files) {
        $p = Join-Path $ScriptDir $f
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $present++
            try { $updateSize += (Get-Item -LiteralPath $p).Length } catch { Write-Debug "plan size read failed: $f" }
        }
    }
    $scopeNote = if ($present -eq 0) { T 'no existing files (fresh install)' } else { (T 'replaces {0} existing file(s), ~{1} KB touched') -f $present, [Math]::Round($updateSize / 1KB) }

    $diskNote = ''
    try {
        $drive = (Get-Item $ScriptDir).PSDrive
        if ($drive -and $drive.Free) { $diskNote = (T '{0} MB free on {1}:') -f [Math]::Round($drive.Free / 1MB), $drive.Name }
    } catch { Write-Debug 'plan disk check failed' }

    $authNote = if ($GitHubToken) { T 'authenticated (5000 req/hr)' } else { T 'unauthenticated - the check uses a few requests of the 60 req/hr budget' }

    Write-Host ''
    Write-Host (T '  ============================================') -ForegroundColor Cyan
    Write-Host (T '    UPDATE PLAN (dry-run - nothing was replaced)') -ForegroundColor White
    Write-Host (T '  ============================================') -ForegroundColor Cyan
    Write-Host ((T '  Action:    update {0} -> {1}') -f $LocalTag, $Tag) -ForegroundColor Green
    Write-Host ((T '  Target:    {0}') -f $ScriptDir)
    Write-Host ((T '  Files:     {0}') -f ($files -join ', '))
    Write-Host ((T '  Scope:     {0}') -f $scopeNote)
    if ($diskNote) { Write-Host ((T '  Disk:      {0}') -f $diskNote) -ForegroundColor DarkGray }
    Write-Host (T '  Sources:   GitHub contents API (fallback: cdn.jsdelivr.net mirror, same pinned SHA); SHA-256 of every downloaded file is verified against that commit content') -ForegroundColor DarkGray
    Write-Host (T '  Backup:    existing files would be copied to backup\<timestamp> (last 5 kept)')
    Write-Host ((T '  .version:  would be set to {0} (only if every file is replaced and verified)') -f $Tag)
    Write-Host (T '  Lock:      a single-flight lock guards the run - parallel updaters wait or refuse')
    Write-Host (T '  Journal:   one update-ok / update-fail event is appended to update-journal.log')
    Write-Host ((T '  API:       {0}') -f $authNote) -ForegroundColor DarkGray
    Write-Host (T '  ============================================') -ForegroundColor Cyan
    Write-Host (T '  Preview only - select [U] Check for updates and confirm (y) to apply.') -ForegroundColor Green
}

function Show-ReleaseList {
    <#
    .SYNOPSIS
        Read-only list of the releases already published for this menu.
    .DESCRIPTION
        Fetches the release list from the GitHub API and renders every
        entry with the shared screen kit: a framed title and context
        line, menu-group rules and aligned key/value columns. Nothing is
        downloaded; this screen only shows what already exists on the
        remote.

        Keys per release:
          Tag        - the version tag (v10.4.0)
          Date       - published date, HH:MM
          Author     - who published it
          Status     - normal / pre-release (pre-release in Yellow)
          Files      - how many assets the archive contains
          Note       - the human-written release body, wrapped inside
                      the frame, one line per value row
    .EXAMPLE
        [RL] from the menu
    #>
    $page = "https://api.github.com/repos/$GitHubRepo/releases?per_page=30"

    $width = Write-ScreenFrame -Title (T 'Releases') -Context 'published GitHub releases for this menu | read-only'
    Write-ScreenNote -Text ((T 'Source: https://github.com/{0}/releases') -f $GitHubRepo) -Tone DarkGray

    # 2 attempts mirrors every other read-only screen: a single TLS flake
    # must not read as 'cannot list'.
    $releases = $null
    $apiMessage = ''
    for ($attempt = 1; $attempt -le 2 -and -not $releases; $attempt++) {
        try {
            # Token-aware transport: a token saved via [K] lifts the anonymous
            # 60-requests/hour ceiling. The old raw Invoke-WebRequest sent no
            # Authorization header at all, so a busy machine hit HTTP 403
            # 'API rate limit exceeded' and the screen blamed the network.
            $raw = Invoke-GitHubApiGet -Url $page
            if ($raw -and $raw.Trim()) {
                # The list endpoint returns a JSON ARRAY. ConvertFrom-Json hands
                # back Object[] and property access still works on every
                # element; -AsHashTable is PowerShell 7-only, so on 5.1 it threw
                # at the parameter binding and the catch swallowed it.
                $parsed = $raw | ConvertFrom-Json
                $items = @($parsed | Where-Object { $_ -and $_.PSObject.Properties['tag_name'] })
                if ($items.Count -gt 0) {
                    $releases = $items
                } elseif ($parsed -and $parsed.PSObject.Properties['message']) {
                    $apiMessage = [string]$parsed.message
                }
            }
        } catch {
            $apiMessage = $_.Exception.Message
        }
        if (-not $releases -and $attempt -lt 2) { Start-Sleep -Seconds 2 }
    }

    if (-not $releases) {
        $why = if ($apiMessage) { $apiMessage } else { 'empty response' }
        Write-ScreenNote -Text ((T 'cannot list releases - {0}') -f $why) -Tone Yellow
        Write-Host ''
        return
    }

    $normal = @($releases | Where-Object { -not $_.prerelease })
    $pre    = @($releases | Where-Object { $_.prerelease })

    $count = $normal.Count + $pre.Count
    Write-Host ((T '  (total: {0} release(s) - {1} stable, {2} pre-release)') -f $count, $normal.Count, $pre.Count) -ForegroundColor DarkGray
    Write-Host ''

    Write-MenuGroup -Title (T 'Stable') -Width $width
    foreach ($rel in @($normal)) {
        $tag     = if ($rel.tag_name)     { $rel.tag_name }     else { '?' }
        $author  = if ($rel.author -and $rel.author.login) { $rel.author.login } else { '?' }
        # pwsh 7 hands published_at back as a [datetime] already, and parsing
        # THAT throws (PowerShell stringifies it in the current culture first) -
        # the old try/catch then fell back to the raw value and the screen showed
        # the OS date format. Format a real DateTime directly, parse strings
        # culture-invariantly (PS 5.1 keeps them strings).
        $date    = if ($rel.published_at -is [datetime]) {
            $rel.published_at.ToString('yyyy-MM-dd HH:mm')
        } elseif ($rel.published_at) {
            $rawDate = [string]$rel.published_at
            try { ([datetime]::Parse($rawDate, [Globalization.CultureInfo]::InvariantCulture)).ToString('yyyy-MM-dd HH:mm') } catch { $rawDate }
        } else { '?' }
        $status  = if ($rel.prerelease) { 'pre-release' } else { 'stable' }
        $size    = @($rel.assets).Count

        Write-KeyValue -Key (T 'Tag')   -Value $tag -KeyWidth 12 -Width $width
        Write-KeyValue -Key (T 'Date')  -Value $date   -KeyWidth 12 -Width $width -ValueColor DarkGray
        Write-KeyValue -Key (T 'Author')-Value $author -KeyWidth 12 -Width $width -ValueColor DarkGray
        Write-KeyValue -Key (T 'Status')-Value $status -KeyWidth 12 -Width $width -ValueColor $(if ($rel.prerelease) { 'DarkYellow' } else { 'DarkGray' })
        Write-KeyValue -Key (T 'Files') -Value $size   -KeyWidth 12 -Width $width -ValueColor DarkGray
        Write-Host ''
    }

    if ($pre.Count -gt 0) {
        Write-MenuGroup -Title (T 'Pre-release') -Width $width
        foreach ($rel in $pre) {
            $tag  = if ($rel.tag_name)     { $rel.tag_name }     else { '?' }
            $date = if ($rel.published_at -is [datetime]) {
                $rel.published_at.ToString('yyyy-MM-dd HH:mm')
            } elseif ($rel.published_at) {
                $rawDate = [string]$rel.published_at
                try { ([datetime]::Parse($rawDate, [Globalization.CultureInfo]::InvariantCulture)).ToString('yyyy-MM-dd HH:mm') } catch { $rawDate }
            } else { '?' }

            Write-KeyValue -Key (T 'Tag') -Value $tag -KeyWidth 12 -Width $width -ValueColor Yellow
            Write-KeyValue -Key (T 'Date')-Value $date  -KeyWidth 12 -Width $width -ValueColor DarkGray
            Write-KeyValue -Key (T 'Status')-Value (T 'pre-release') -KeyWidth 12 -Width $width -ValueColor DarkYellow
            Write-KeyValue -Key (T 'URL') -Value "https://github.com/$GitHubRepo/releases/tag/$($rel.tag_name)" -KeyWidth 12 -Width $width -ValueColor DarkGray
            Write-Host ''
        }
    }

    Write-Host ''

    # ---------- the manual release body (only for the top stable tag) ----------
    $top = @($normal | Sort-Object { $_.published_at } -Descending | Select-Object -First 1)
    if ($top.Count -gt 0 -and $top[0].body) {
        Write-MenuGroup -Title (T 'What')'s new' -Width $width
        # A release body is many lines of markdown. Split on newlines first -
        # Split-MenuWrappedText wraps ONE line and used to glue the whole body
        # (newlines included) into a single paragraph - and stop at 30 rendered
        # lines so one long changelog cannot scroll the frame off the screen.
        $bodyLines = @(([string]$top[0].body) -split "`r?`n" | Where-Object { $_.Trim() })
        $limit = 30
        $shown = 0
        foreach ($bl in $bodyLines) {
            if ($shown -ge $limit) { break }
            foreach ($chunk in @(Split-MenuWrappedText -Text $bl.Trim() -Width ($width - 8))) {
                if ($shown -ge $limit) { break }
                Write-Host "  $chunk" -ForegroundColor White
                $shown++
            }
        }
        if ($bodyLines.Count -gt $shown) {
            Write-ScreenNote -Text ((T '{0} more line(s) - full notes: https://github.com/{1}/releases/tag/{2}') -f ($bodyLines.Count - $shown), $GitHubRepo, $top[0].tag_name) -Tone DarkGray
        }
        Write-Host ''
    }

    Write-Host (T '  [0] Back') -ForegroundColor Yellow
    $choice = Read-Host (T 'Select')
    if ($choice -eq '0') { return }
    Show-ReleaseList
}

# ── Self-restart after a successful [U] update ─────────────────────────
# The running script cannot execute code that arrived after it was parsed,
# so a fresh process is the only honest way to land on the new version.
# Both helpers are TOP LEVEL on purpose: the menu loop calls them indirectly
# through Update-FromGitHub, and a nested definition is invisible to its
# caller (the [RL] "command not recognized" regression).
function Test-MenuConsoleAttached {
    # A piped or redirected run has no window to re-launch into: spawning a
    # process there would leave an orphan console behind (and, in automation,
    # loop forever). Same test the main loop uses to leave a piped run.
    try { return (-not [Console]::IsInputRedirected) } catch { return $false }
}

# Single launch point for the relaunch. Kept as its own function so tests can
# observe the exact arguments without redefining a built-in cmdlet - both an
# analyzer warning and a crash source for Invoke-ScriptAnalyzer in CI.
function Start-MenuHostProcess {
    param([string]$FilePath, [string]$WorkingDirectory, [string[]]$ArgumentList)
    Start-Process -FilePath $FilePath -WorkingDirectory $WorkingDirectory -ArgumentList $ArgumentList | Out-Null
}

function Restart-MenuProcess {
    <#
    .SYNOPSIS
        Relaunch this menu in a fresh process, on the files just written.
    .DESCRIPTION
        Used at the end of a clean [U] update. A staged mumu-menu.ps1.new is
        applied first: the child parses whatever sits on disk, so without the
        swap the restart would re-parse the old script and change nothing.

        Returns $true only when a replacement process was actually started.
        Every other outcome (no console, no script path, the staged copy
        cannot be swapped in, the launch throws) returns $false, and the
        caller keeps its manual 'restart the menu' message.
    .PARAMETER ScriptPath
        Script to launch. Defaults to the running script; tests pass a copy.
    .PARAMETER Quiet
        Suppress the warnings when the swap or the launch fails.
    #>
    param([string]$ScriptPath, [switch]$Quiet)

    # Always attempt a relaunch after a clean update. The previous
    # Test-MenuConsoleAttached gate blocked restarts in common launchers
    # (cmd wrapper, Start-Process) and left the user with a manual step.
    # If the launch throws, the caller prints the manual instruction.

    if (-not $ScriptPath) {
        $ScriptPath = $PSCommandPath
        if (-not $ScriptPath) {
            try { $ScriptPath = $MyInvocation.MyCommand.Path } catch { $ScriptPath = $null }
        }
    }
    if (-not $ScriptPath -or -not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) { return $false }

    # Staged self-update: verified bytes waiting for a process that can read
    # them. Copy over the running file now (PowerShell closes the script file
    # before executing it), then drop the staging copy so the child does not
    # report it again at startup.
    $pending = $ScriptPath + '.new'
    if (Test-Path -LiteralPath $pending -PathType Leaf) {
        try {
            Copy-Item -LiteralPath $pending -Destination $ScriptPath -Force
        } catch {
            # The next start applies it (the startup block does), but this
            # restart would run the old code - do not pretend otherwise.
            if (-not $Quiet) {
                Write-Host ('  New script could not be swapped in ({0}).' -f $_.Exception.Message) -ForegroundColor Yellow
            }
            return $false
        }
        Remove-Item -LiteralPath $pending -Force -ErrorAction SilentlyContinue
    }

    $exe = $null
    try { $exe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName } catch { $exe = $null }
    if (-not $exe -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) { return $false }

    $dir = Split-Path -Parent $ScriptPath
    try {
        # New window on purpose: the parent console is about to close, and a
        # child sharing it would be killed with it.
        Start-MenuHostProcess -FilePath $exe -WorkingDirectory $dir -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $ScriptPath)
        )
        return $true
    } catch {
        if (-not $Quiet) {
            Write-Host ('  Could not start the new menu ({0}).' -f $_.Exception.Message) -ForegroundColor Yellow
        }
        return $false
    }
}

function Get-UpdateSourceSetting {
    # Reads the update source chosen in the settings window (mumu-ui.ps1).
    # Returns 'github', 'cdn', 'gitflic', 'gitlab', 'layero' or 'unpkg';
    # defaults to 'layero' when settings file is missing, unreadable or carries
    # an unknown value (Layero is the primary source).
    param([string]$SettingsPath)
    $result = 'layero'
    if (-not $SettingsPath) {
        $SettingsPath = Join-Path $PSScriptRoot 'mumu-ui.settings.json'
    }
    if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
        try {
            $uiSettings = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json
            $src = [string]$uiSettings.UpdateSource
            if ($src -eq 'cdn' -or $src -eq 'gitflic' -or $src -eq 'gitlab' -or $src -eq 'layero' -or $src -eq 'unpkg' -or $src -eq 'github') { $result = $src }
        } catch { Write-Debug "Update source setting read failed: $($_.Exception.Message)" }
    }
    return $result
}

function Test-MirrorFirst {
    # Whether a file download should start at the cdn.jsdelivr.net mirror.
    # 'cdn' forces the mirror; a failed api.github.com probe falls back to it.
    param([string]$UpdateSourceSetting, [string]$MirrorUrl, [object]$GitHubApiDirectOk)
    return [bool]($MirrorUrl -and (($UpdateSourceSetting -eq 'cdn') -or ($GitHubApiDirectOk -eq $false)))
}

function Get-GitHubProxySetting {
    # Reads the GitHub proxy mirror chosen in the settings window
    # (mumu-ui.ps1), stored in mumu-ui.settings.json as 'GitHubProxy'.
    # Returns the domain (e.g. 'gh-proxy.com') or '' when none is chosen.
    param([string]$SettingsPath)
    $result = ''
    if (-not $SettingsPath) {
        $base = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
        $SettingsPath = Join-Path $base 'mumu-ui.settings.json'
    }
    if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
        try {
            $uiSettings = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json
            $p = [string]$uiSettings.GitHubProxy
            if (-not $p) { $p = [string]$uiSettings.GhProxy }
            if (-not $p) { $p = [string]$uiSettings.Proxy }
            if ($p -in @('gh-proxy.com','gh-proxy.org','ghfast.top')) { $result = $p }
        } catch { Write-Debug "GitHub proxy setting read failed: $($_.Exception.Message)" }
    }
    return $result
}

function Get-GitHubProxyUrl {
    # Wraps a GitHub URL with the chosen proxy mirror when one is set.
    param([string]$Url, [string]$Proxy)
    if (-not $Url) { return $Url }
    if (-not $Proxy) { $Proxy = Get-GitHubProxySetting }
    if (-not $Proxy) { return $Url }
    if ($Url -notmatch 'github\.com') { return $Url }
    return ("https://{0}/{1}" -f $Proxy, $Url)
}

function Get-UpdateChannelSetting {
    # Reads the update channel chosen by the user (stable/beta). Stored in
    # mumu-ui.settings.json as 'UpdateChannel'. Defaults to 'stable' when
    # the file is missing, unreadable or carries an unknown value, so a
    # corrupt settings file can never silently switch to beta builds.
    param([string]$SettingsPath)
    $result = 'stable'
    if (-not $SettingsPath) {
        $base = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
        $SettingsPath = Join-Path $base 'mumu-ui.settings.json'
    }
    if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
        try {
            $uiSettings = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json
            $ch = [string]$uiSettings.UpdateChannel
            if ($ch -in @('stable', 'beta')) { $result = $ch }
        } catch { Write-Debug "Update channel setting read failed: $($_.Exception.Message)" }
    }
    return $result
}

function Set-UpdateChannelSetting {
    # Persists the update channel (stable/beta) into mumu-ui.settings.json,
    # preserving every other key. Best-effort: a write failure is reported
    # but never throws, so a read-only install dir cannot crash the menu.
    param([string]$Channel, [string]$SettingsPath)
    if ($Channel -notin @('stable', 'beta')) { return $false }
    if (-not $SettingsPath) {
        $base = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
        $SettingsPath = Join-Path $base 'mumu-ui.settings.json'
    }
    try {
        $obj = [ordered]@{}
        if (Test-Path -LiteralPath $SettingsPath -PathType Leaf) {
            try {
                $existing = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json
                foreach ($p in $existing.PSObject.Properties) { $obj[$p.Name] = $p.Value }
            } catch { Write-Debug "Update channel settings read failed: $($_.Exception.Message)" }
        }
        $obj['UpdateChannel'] = $Channel
        $json = $obj | ConvertTo-Json -Compress
        [System.IO.File]::WriteAllText($SettingsPath, $json, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    } catch {
        Write-Debug "Update channel setting write failed: $($_.Exception.Message)"
        return $false
    }
}

function Update-FromGitHub {
    # Passive mode = read-only version check (used at startup).
    # Downloads happen only in interactive mode via menu option [U].
    # Plan mode (-Plan, menu [UP]) = full dry-run: the whole [U] flow runs
    # read-only up to the confirmation gate, then the plan is rendered and
    # the function returns before any mutation.
    # NoAuth mode = anonymous run: the stored GitHub token is never read,
    # and downloads that api.github.com refuses without auth (rate limit)
    # still succeed through the cdn.jsdelivr.net mirror of the same pinned
    # release commit - the token never touches a third-party CDN because
    # the mirror needs no auth at all.
    param([switch]$Passive, [switch]$Plan, [switch]$NoAuth)

    # Update source from the settings window (mumu-ui.ps1 writes it). 'cdn'
    # starts every file download at the cdn.jsdelivr.net mirror, which works
    # on networks where api.github.com is blocked or truncated. The menu own
    # sync-version workflow keeps the setting in mumu-ui.settings.json.
    $srcOverride = ''
    if (Test-Path variable:script:UpdateSourceParam) { $srcOverride = [string]$script:UpdateSourceParam }
    $script:UpdateSourceSetting = if ($srcOverride) { $srcOverride } else { Get-UpdateSourceSetting }
    $script:UpdateChannelSetting = Get-UpdateChannelSetting
    if (-not $Passive) {
        Write-Host ''
        if ($Plan) {
            Write-Host (T 'Update plan (dry-run)...') -ForegroundColor Cyan
        } else {
            Write-Host (T 'Checking for updates...') -ForegroundColor Cyan
        }
    } else {
        Write-Host (T 'Update check (read-only)...') -ForegroundColor DarkGray
    }

    # Build headers with token if available
    $headers = @{'Accept' = 'application/vnd.github.v3+json'; 'User-Agent' = 'MuMuManager-CLI-Menu'}
    if ($GitHubToken) {
        $headers['Authorization'] = "token $GitHubToken"
    }

    # v1.22.48: the self-update downloads the full deployed file set (the same
    # 9-file contract as the release ZIP and bootstrap-update.ps1; mumu-menu.cjs
    # joined in v10.3.0), so [U] can
    # deliver files introduced after v1.22.45 (diagnostics trio) to existing
    # installs. .version is written by the updater itself after a verified run.
    $files = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')

    # Retry-failed sidecar path. A fresh (non-retry) run must never reuse a
    # stale sidecar left by an older release: drop it up front so only the
    # current run's failures can be recorded later.
    $retryFailedSidecar = Join-Path $ScriptDir '.update-failed'
    if (-not $RetryFailed) {
        Remove-Item -LiteralPath $retryFailedSidecar -Force -ErrorAction SilentlyContinue
    }

    # Retry-failed mode: only re-download the files that failed in the previous
    # run. The sidecar .update-failed stores the pinned release tag on its
    # first line followed by one failed filename per line; it is written by
    # the updater when an update ends with failures and removed on success.
    # Tag comparison is deferred until the remote tag is resolved below.

    # Updates are sourced ONLY from tagged GitHub Releases, never from the
    # mutable main branch. Get-RemoteFile closes over the resolved tag.
    # Downloads always go through the official api.github.com REST endpoint
    # (raw media type is requested via Accept header; unauthenticated calls
    # are allowed). The raw.githubusercontent.com domain is avoided on
    # purpose: URL-reputation engines generically flag raw script links.
    function Get-RemoteFile {
        param([string]$Name, [string]$Ref)
        return Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/contents/$SkillPath/$Name`?ref=$Ref" 30
    }

    # Clean up old backups (keep last 5)
    function Remove-OldBackups {
        $backupRoot = Join-Path $ScriptDir 'backup'
        if (-not (Test-Path $backupRoot)) { return }
        $dirs = Get-ChildItem $backupRoot -Directory | Sort-Object Name -Descending
        if ($dirs.Count -gt 5) {
            $dirs | Select-Object -Skip 5 | ForEach-Object {
                Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                Write-Host ((T '  Cleaned old backup: {0}') -f $_.Name) -ForegroundColor DarkGray
            }
        }
    }

    # Renders why the release fetch came back empty. The pre-refactor flow
    # told a rate limit (with token/no-token guidance) apart from any other
    # API error body and from a plain failed fetch - keep that detail
    # instead of collapsing every case into one line.
    function Show-ReleaseFetchFailure {
        param($Reason)
        if ($Reason.Kind -eq 'no-release') {
            Write-Host (T '  No releases found on remote') -ForegroundColor Yellow
        } elseif ($Reason.Kind -eq 'rate-limit' -or $Reason.Message -match '403|rate limit') {
            Write-Host (T '  GitHub API rate limit exceeded.') -ForegroundColor Yellow
            if (-not $GitHubToken) {
                Write-Host (T '  Without a token the limit is 60 requests/hour per IP.') -ForegroundColor Yellow
                Write-Host (T '  Add a token: menu [K] Update GitHub token (stored DPAPI-encrypted).') -ForegroundColor Yellow
            } else {
                Write-Host (T '  Token quota (5000/hour) exhausted or invalid - re-save via [K].') -ForegroundColor Yellow
            }
        } elseif ($Reason.Kind -eq 'api') {
            Write-Host "  GitHub API: $($Reason.Message)" -ForegroundColor Yellow
        } else {
            Write-Host "  Update check failed: $($Reason.Message)" -ForegroundColor Yellow
        }
    }

    try {
        # Fetch structured release info via the Get-ReleaseInfo helper (the
        # single transport - token, Accept, ETag cache and retries all live
        # inside Invoke-GitHubGet). -Failure reports why an empty result came
        # back, so the messaging below keeps the pre-refactor detail: the old
        # inline code read the API body itself, and the refactor lost it.
        # Globals: $GitHubRepo, $GitHubToken, $Passive, $Plan, $NoAuth
        $failReason = $null
        $relInfo = Get-ReleaseInfo -Channel $script:UpdateChannelSetting -Failure ([ref]$failReason)
        if (-not $relInfo) {
            if ($failReason) { Write-Debug "Release fetch failed ($($failReason.Kind)): $($failReason.Message)" }
            if (-not $Passive) { Show-ReleaseFetchFailure -Reason $failReason }
            return
        }

        $tag = $relInfo.Tag
        $remoteDate = $relInfo.PublishedAt
        $remoteBody = $relInfo.Body

        # Retry-failed mode (deferred until the remote tag is known): the
        # sidecar pins the release tag it was written for. Abort the retry if
        # the current release tag differs, so a stale sidecar cannot drive a
        # partial download for a newer release.
        $retryFailedSidecar = Join-Path $ScriptDir '.update-failed'
        if ($RetryFailed -and (Test-Path -LiteralPath $retryFailedSidecar)) {
            $pinnedTag = ''
            $storedTag = ''
            $sidecarTag = ''
            try { $pinnedTag = (Get-Content -LiteralPath $retryFailedSidecar -TotalCount 1 -ErrorAction SilentlyContinue | Select-Object -First 1).Trim() } catch { $pinnedTag = '' }
            $storedTag = $pinnedTag
            $sidecarTag = $pinnedTag
            $retryList = @(Get-Content -LiteralPath $retryFailedSidecar -ErrorAction SilentlyContinue | Select-Object -Skip 1 | Where-Object { $_ -and $_.Trim() } | ForEach-Object { $_.Trim() })
            if ($pinnedTag -and $pinnedTag -ne $tag) {
                Write-Host ("Retry aborted: sidecar pinned to {0}, current release is {1}." -f $pinnedTag, $tag) -ForegroundColor Yellow
                Remove-Item -LiteralPath $retryFailedSidecar -Force -ErrorAction SilentlyContinue
                return
            }
            if ($retryList.Count -gt 0) {
                $files = @($files | Where-Object { $retryList -contains $_ })
                Write-Host ("Retry mode: {0} failed file(s) from previous run." -f $files.Count) -ForegroundColor Cyan
            }
        }

        # Fast check: compare local version tag against release tag (no download)
        $localTag = ''
        if (Test-Path -LiteralPath $VersionFile) {
            try { $localTag = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
        }

        # The marker alone is not proof the install is complete: a release can
        # ADD a file (v10.3.0 added mumu-menu.cjs). An install whose .version
        # already names the tag used to stop at 'Up to date' forever while the
        # new file never arrived (seen live right after the 10.3.0 rollout), so a
        # missing declared file is treated as drift and repaired by this run.
        # Unchanged files are still skipped by the per-file hash gate.
        $missingReleaseFiles = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $ScriptDir $_) -PathType Leaf) })
        # Remembered for the end of the run: a repair has to prove the files are
        # on disk, because both the marker and the download loop lied once.
        $repairing = ($localTag -eq $tag -and $missingReleaseFiles.Count -gt 0)
        if ($repairing) {
            if (-not $Passive) {
                Write-Host ((T '  Version marker says {0}, but {1} file(s) are missing: {2}') -f $tag, $missingReleaseFiles.Count, ($missingReleaseFiles -join ', ')) -ForegroundColor Yellow
                Write-Host (T '  Repairing: downloading the release file set (hash-verified).') -ForegroundColor Yellow
            }
        } elseif ($localTag -eq $tag -and -not $RetryFailed) {
            if (-not $Passive) {
                if ($Plan) {
                    Write-Host ((T '  Up to date ({0}).') -f $tag) -ForegroundColor Green
                    Write-Host (T '  Plan: nothing to do. [F] re-verifies the local files against the tag.') -ForegroundColor DarkGray
                } else {
                    Write-Host ((T '  Up to date ({0})') -f $tag) -ForegroundColor DarkGray
                }
            }
            return
        }

        # Content matches the tag but .version is stale/absent - heal it.
        # Guard: the fetched content must claim the tag's own scriptVer.
        # A stale CDN blob of the PREVIOUS release hashes equal to a local
        # install of that previous release, and healing on it wedges the
        # install: the marker jumps to a tag whose content never arrived
        # and every later check says 'up to date' (seen live on v1.20.4).
        # Issue #22: heal the marker only after fetching the menu script
        # through the tag URL pinned to the tag's commit SHA. The contents
        # API resolves ?ref=<tag> at fetch time, so an edge can serve the
        # PREVIOUS release's blob minutes after the push - and a stale blob
        # of release N-1 hashes equal to a local install of N-1, wedging
        # the marker at N without N's content ever arriving (seen live on
        # v1.20.4). A commit SHA is immutable, so the fetched text is the
        # tag's real content by construction; the scriptVer guard below
        # stays as a defence in depth.
        # The pre-fix build referenced $localText here without ever
        # assigning it - the heal could never fire. Local menu text is read
        # exactly as the drift check reads it.
        $localText = ''
        try { $localText = [System.IO.File]::ReadAllText((Join-Path $ScriptDir 'mumu-menu.ps1')) } catch { Write-Debug "Local menu read failed: $($_.Exception.Message)" }
        $healed = $false
        # Never heal (or return 'Up to date') while repairing: on an install
        # that is missing a file, the local menu hashes equal to the tag's, so
        # this block used to write the marker and return right after
        # 'Repairing: downloading the release file set' - seen live as
        # 'Repairing...' followed by 'Up to date (v10.4.31)' with
        # mumu-f11-probe.ps1 still absent and nothing downloaded.
        if (-not $repairing) { try {
            $healSha = Resolve-GitRefSha -RepoPart $GitHubRepo -Ref $tag 15
            $healRef = if ($healSha -and $healSha -match '^[0-9a-fA-F]{40}$') { $healSha } else { $tag }
            $healText = Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/contents/$SkillPath/mumu-menu.ps1`?ref=$healRef" 30
            if ($healText -and -not ($healText.TrimStart().StartsWith('{') -and $healText -match '"message"\s*:\s*')) {
                if ((Get-ContentHash $localText) -eq (Get-ContentHash $healText)) {
                    if (Test-ScriptVerMatchesTag -Text $healText -Tag $tag) {
                        Write-UpdateJournal -EventType 'version-fix' -From $localTag -To $tag -Detail 'content matches tag; .version healed (commit-pinned fetch)'
                        [System.IO.File]::WriteAllText($VersionFile, $tag, (New-Object System.Text.UTF8Encoding($false)))
                        if (-not $Passive -and -not $RetryFailed) {
                            Write-Host ((T '  Up to date ({0})') -f $tag) -ForegroundColor DarkGray
                            if ($Plan) {
                                Write-Host (T '  (.version marker healed to match the already-present content; see [J])') -ForegroundColor DarkGray
                            }
                        }
                        $healed = $true
                    } else {
                        Write-Debug 'version-fix skipped: fetched content scriptVer does not match the tag'
                        if ($script:JournalFile) { Write-UpdateJournal -EventType 'version-fix-skipped' -From $localTag -To $tag -Detail 'fetched content scriptVer does not match the tag' }
                    }
                }
            }
        } catch {
            Write-Debug "version-fix heal fetch failed: $($_.Exception.Message)"
            if ($script:JournalFile) { Write-UpdateJournal -EventType 'version-fix-fail' -From $localTag -To $tag -Detail $_.Exception.Message }
        } }
        if ($healed -and -not $RetryFailed) { return }

        Write-Host "  Update available!" -ForegroundColor $(if ($Passive) { 'DarkGray' } else { 'Yellow' })

        # Show version gap information
        if ($localTag -and $tag) {
            try {
                $localVer = [version]($localTag -replace '^v', '')
                $remoteVer = [version]($tag -replace '^v', '')
                $gap = $remoteVer.Minor - $localVer.Minor
                if ($gap -gt 0) {
                    Write-Host ((T '  Version gap: {0} release(s) behind ({1} -> {2})') -f $gap, $localTag, $tag) -ForegroundColor Yellow
                } elseif ($gap -lt 0) {
                    Write-Host "  Local version is newer than remote" -ForegroundColor Yellow
                }
            } catch { Write-Debug "Version comparison failed: $($_.Exception.Message)" }
        }

        # Small 'what changed' summary so the value of updating is visible
        # without reading the full release notes.
        if ($remoteBody) {
            $summaryLines = @($remoteBody -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 5)
            if ($summaryLines.Count -gt 0) {
                Write-Host (T '  What changed in this release:') -ForegroundColor Cyan
                foreach ($sl in $summaryLines) {
                    $st = $sl.Trim()
                    if ($st.Length -gt 90) { $st = $st.Substring(0, 87) + '...' }
                    Write-Host ("    {0}" -f $st) -ForegroundColor White
                }
            }
        }

        if ($Passive) {
            Write-Host (T '  Nothing was downloaded. Select [U] Check for updates') -ForegroundColor DarkGray
            Write-Host (T '  in the menu to review and install it manually.') -ForegroundColor DarkGray
            return
        }
        if ($Plan) {
            Show-UpdatePlan -Tag $tag -LocalTag $localTag
            return
        }

        # Stale-CDN hardening (same policy as [F] and the heal path): resolve
        # the tag to its commit SHA and fetch BOTH the expected fingerprints
        # and the downloads through the pinned ref. A commit SHA is immutable,
        # so a lagging CDN edge cannot serve the previous release's blob under
        # the new tag name (seen live on v1.20.3/v1.20.4). If resolution
        # fails, $pinnedRef stays the tag - the update proceeds exactly as
        # before; pinning is an optimization, never a precondition. NOTE:
        # $tag keeps the human-readable name for the semantic .version and
        # journal entries (v1.21.0 lesson from [F]).
        $pinnedRef = $tag
        if ($tag -notmatch '^[0-9a-fA-F]{40}$' -and $GitHubRepo) {
            try {
                $pinSha = Resolve-GitRefSha -RepoPart $GitHubRepo -Ref $tag 15
                if ($pinSha -and $pinSha -match '^[0-9a-fA-F]{40}$') {
                    $pinnedRef = $pinSha
                    Write-Host ((T '  Tag pinned to commit {0} - stale-CDN reads impossible') -f $pinSha.Substring(0, 8)) -ForegroundColor DarkGray
                } else {
                    Write-Debug "Ref pin returned no SHA for ${tag}: proceeding with the tag URL"
                }
            } catch {
                Write-Debug "Ref pin failed for ${tag}: $($_.Exception.Message)"
            }
        }

        # Expected SHA-256 per file (issue #20): shown in the confirmation so
        # the user approves specific fingerprints, and re-checked after the
        # download. Fetched only once an actual update was found - the fast
        # up-to-date path never pays for this.
        $expectedHashes = @{}
        try { $expectedHashes = Get-ExpectedFileHashes -Tag $tag -Names $files -FetchRef $pinnedRef } catch { Write-Debug "Expected hash fetch failed: $($_.Exception.Message)" }
        # Prefer the release-published checksums.sha256 asset when it is
        # present: authoritative, and avoids per-file API calls.
        try {
            $releaseChecksums = Get-ReleaseChecksums -ReleaseInfo $relInfo
            if ($releaseChecksums.Count -gt 0) {
                foreach ($f in $files) {
                    if ($releaseChecksums.ContainsKey($f)) { $expectedHashes[$f] = $releaseChecksums[$f] }
                }
            }
        } catch { Write-Debug "Release checksums fetch failed: $($_.Exception.Message)" }
        if ($expectedHashes.Count -gt 0) {
            Write-Host ''
            Write-Host (T '  Expected SHA-256 (pinned release commit):') -ForegroundColor Cyan
            foreach ($f in $files) {
                if ($expectedHashes.ContainsKey($f)) {
                    Write-Host ("    {0,-22} {1}" -f $f, $expectedHashes[$f]) -ForegroundColor DarkGray
                } else {
                    Write-Host ("    {0,-22} (unavailable - verified after download instead)" -f $f) -ForegroundColor DarkGray
                }
            }
        }

        # --- Release info panel ---
        Write-Host ''
        Write-Host (T '  ============================================') -ForegroundColor Cyan
        Write-Host (T '    RELEASE  $tag') -ForegroundColor White
        Write-Host (T '  ============================================') -ForegroundColor Cyan
        # Tag info
        Write-Host ((T '  Tag:        {0}') -f $tag) -ForegroundColor White
        if ($release.target_commitish) {
            Write-Host ((T '  Branch:     {0}') -f $release.target_commitish) -ForegroundColor DarkGray
        }
        if ($release.author -and $release.author.login) {
            Write-Host ((T '  Author:     {0}') -f $release.author.login) -ForegroundColor DarkGray
        }
        if ($release.prerelease) {
            Write-Host (T '  Status:     Pre-release') -ForegroundColor Yellow
        }
        if ($remoteDate) {
            $published = try { [datetime]::Parse($remoteDate).ToString('yyyy-MM-dd HH:mm') } catch { $remoteDate }
            Write-Host ((T '  Published:  {0}') -f $published) -ForegroundColor DarkGray
        }
        $releaseUrl = "https://github.com/$GitHubRepo/releases/tag/$tag"
        Write-Host ((T '  URL:        {0}') -f $releaseUrl) -ForegroundColor DarkGray
        # Show asset list if available
        if ($release.assets -and $release.assets.Count -gt 0) {
            Write-Host ((T '  Assets:     {0} file(s)') -f $release.assets.Count) -ForegroundColor DarkGray
            foreach ($asset in $release.assets) {
                $assetSize = if ($asset.size -gt 1MB) { "$([math]::Round($asset.size/1MB, 1)) MB" } elseif ($asset.size -gt 1KB) { "$([math]::Round($asset.size/1KB, 1)) KB" } else { "$($asset.size) B" }
                Write-Host "               - $($asset.name) ($assetSize)" -ForegroundColor DarkGray
            }
        }
        # Local version info
        $localTag = ''
        if (Test-Path -LiteralPath $VersionFile) {
            try {
                $localTag = (Get-Content -LiteralPath $VersionFile -Raw).Trim()
            } catch {
                Write-Debug "Version file read failed: $($_.Exception.Message)"
            }
        }
        if ($localTag) {
            Write-Host ((T '  Current:    {0}') -f $localTag) -ForegroundColor DarkGray
            Write-Host ((T '  New:        {0}') -f $tag) -ForegroundColor Green
        }
        Write-Host (T '  ============================================') -ForegroundColor Cyan

        # --- Releases list (all available releases) ---
        try {
            $releasesUrl = "https://api.github.com/repos/$GitHubRepo/releases"
            $releasesJson = Invoke-GitHubGet $releasesUrl 15
            $releasesList = $releasesJson | ConvertFrom-Json
            if ($releasesList -and $releasesList.Count -gt 0) {
                Write-Host ''
                Write-Host (T '  ============================================') -ForegroundColor Cyan
                Write-Host (T '    RELEASES') -ForegroundColor White
                Write-Host (T '  ============================================') -ForegroundColor Cyan
                foreach ($rel in $releasesList) {
                    $rTag = $rel.tag_name
                    $rTitle = if ($rel.name) { $rel.name } else { $rTag }
                    $rAuthor = if ($rel.author -and $rel.author.login) { $rel.author.login } else { '' }
                    $rDate = ''
                    if ($rel.published_at) {
                        try { $rDate = [datetime]::Parse($rel.published_at).ToString('yyyy-MM-dd HH:mm') } catch { $rDate = $rel.published_at }
                    }
                    $rBody = if ($rel.body) { $rel.body } else { '' }
                    $rCommit = ''
                    if ($rel.target_commitish) { $rCommit = $rel.target_commitish.Substring(0, [Math]::Min(7, $rel.target_commitish.Length)) }
                    $rUrl = "https://github.com/$GitHubRepo/releases/tag/$rTag"
                    # Badge
                    $badge = ''
                    $badgeColor = 'DarkGray'
                    if ($rel.prerelease) { $badge = ' [Pre-release]'; $badgeColor = 'Yellow' }
                    elseif ($rel.tag_name -eq $tag) { $badge = ' [Latest]'; $badgeColor = 'Green' }
                    # Version marker
                    $marker = ''
                    if ($rTag -eq $localTag -and $rTag -eq $tag) { $marker = ' <-- current (latest)' }
                    elseif ($rTag -eq $localTag) { $marker = ' <-- current' }
                    elseif ($rTag -eq $tag) { $marker = ' <-- latest' }
                    # Header
                    Write-Host ''
                    Write-Host (T '  ----------------------------------------') -ForegroundColor DarkGray
                    Write-Host "  $rTitle" -ForegroundColor White -NoNewline
                    if ($badge) { Write-Host $badge -ForegroundColor $badgeColor -NoNewline }
                    if ($marker) { Write-Host $marker -ForegroundColor Yellow -NoNewline }
                    Write-Host ''
                    # Meta: author | date | tag | commit
                    $meta = @()
                    if ($rAuthor) { $meta += "by $rAuthor" }
                    if ($rDate) { $meta += $rDate }
                    if ($rTag) { $meta += "tag: $rTag" }
                    if ($rCommit -and $rCommit -ne $rTag) { $meta += "commit: $rCommit" }
                    if ($meta.Count -gt 0) {
                        Write-Host "  $($meta -join ' | ')" -ForegroundColor DarkGray
                    }
                    # Assets with sizes
                    if ($rel.assets -and $rel.assets.Count -gt 0) {
                        foreach ($asset in $rel.assets) {
                            $aSize = if ($asset.size -gt 1MB) { "$([math]::Round($asset.size/1MB, 1)) MB" } elseif ($asset.size -gt 1KB) { "$([math]::Round($asset.size/1KB, 1)) KB" } else { "$($asset.size) B" }
                            Write-Host "    $($asset.name) ($aSize)" -ForegroundColor DarkGray
                        }
                    }
                    # Release notes (first 6 lines)
                    if ($rBody) {
                        $rLines = $rBody -split "`n"
                        $rShown = 0
                        foreach ($rLine in $rLines) {
                            if ($rShown -ge 6) {
                                Write-Host (T '    ... (more in GitHub releases)') -ForegroundColor DarkGray
                                break
                            }
                            if ($rLine.Trim()) {
                                if ($rLine -match '^#{1,3}\s') {
                                    Write-Host "    $rLine" -ForegroundColor Yellow
                                } elseif ($rLine -match '^-\s|^-\s\[') {
                                    Write-Host "    $rLine" -ForegroundColor Green
                                } else {
                                    Write-Host "    $rLine" -ForegroundColor White
                                }
                                $rShown++
                            }
                        }
                    }
                    # Links
                    Write-Host "    $rUrl" -ForegroundColor DarkGray
                }
                Write-Host ''
                Write-Host (T '  ============================================') -ForegroundColor Cyan
            }
        } catch {
            Write-Debug "Releases list fetch failed: $($_.Exception.Message)"
        }

        # --- Tags panel ---
        try {
            $tagsUrl = "https://api.github.com/repos/$GitHubRepo/tags"
            $tagsJson = Invoke-GitHubGet $tagsUrl 15
            $tagsList = $tagsJson | ConvertFrom-Json
            if ($tagsList -and $tagsList.Count -gt 0) {
                Write-Host ''
                Write-Host (T '  ============================================') -ForegroundColor Cyan
                Write-Host (T '    TAGS') -ForegroundColor White
                Write-Host (T '  ============================================') -ForegroundColor Cyan
                foreach ($t in $tagsList) {
                    $tName = $t.name
                    $tCommit = ''
                    if ($t.commit -and $t.commit.sha) {
                        $tCommit = $t.commit.sha.Substring(0, [Math]::Min(7, $t.commit.sha.Length))
                    }
                    $tMarker = ''
                    if ($tName -eq $localTag -and $tName -eq $tag) { $tMarker = ' <-- current (latest)' }
                    elseif ($tName -eq $localTag) { $tMarker = ' <-- current' }
                    elseif ($tName -eq $tag) { $tMarker = ' <-- latest' }
                    $tColor = if ($tMarker -match 'current') { 'Green' } elseif ($tMarker -match 'latest') { 'Green' } else { 'White' }
                    Write-Host "  $tName" -ForegroundColor $tColor -NoNewline
                    if ($tCommit) { Write-Host "  ($tCommit)" -ForegroundColor DarkGray -NoNewline }
                    if ($tMarker) { Write-Host $tMarker -ForegroundColor Yellow -NoNewline }
                    Write-Host ''
                }
                Write-Host (T '  ----------------------------------------') -ForegroundColor DarkGray
                Write-Host ''
                Write-Host (T '  ============================================') -ForegroundColor Cyan
            }
        } catch {
            Write-Debug "Tags fetch failed: $($_.Exception.Message)"
        }

        # Show changelog
        if ($remoteBody) {
            Write-Host ''
            Write-Host (T '  --- Release notes ---') -ForegroundColor Cyan
            $lines = $remoteBody -split "`n"
            $shown = 0
            foreach ($line in $lines) {
                if ($shown -ge 30) {
                    Write-Host (T '  ... (more in GitHub releases)') -ForegroundColor DarkGray
                    break
                }
                if ($line.Trim()) {
                    # Highlight markdown headings
                    if ($line -match '^#{1,3}\s') {
                        Write-Host "  $line" -ForegroundColor Yellow
                    } elseif ($line -match '^-\s|^-\s\[') {
                        Write-Host "  $line" -ForegroundColor Green
                    } else {
                        Write-Host "  $line" -ForegroundColor White
                    }
                    $shown++
                }
            }
            Write-Host (T '  ---------------------') -ForegroundColor Cyan
        }

        # Check available disk space (need ~50KB for ZIP)
        $drive = (Get-Item $ScriptDir).PSDrive
        if ($drive -and $drive.Free -and $drive.Free -lt 100KB) {
            Write-Host (T '  Not enough disk space for update!') -ForegroundColor Red
            return
        }

        $confirm = if ($Update) { 'y' } else { Read-Host (T '  Download and verify these files? (y/N)') }
        if ($confirm -ne 'y' -and $confirm -ne 'Y') {
            Write-Host (T '  Skipped.') -ForegroundColor DarkGray
            return
        }

        # Single-flight lock (issue #24): from here on the updater mutates
        # install files. Held until the update finishes (finally below).
        # Refusal exits like a declined update - nothing was changed.
        if (-not (New-UpdateLock -Dir $ScriptDir)) { return }
        try {

        # Backup existing files before overwriting
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $backupDir = Join-Path $ScriptDir "backup\$stamp"
        foreach ($f in $files) {
            $p = Join-Path $ScriptDir $f
            if (Test-Path $p) {
                New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                Copy-Item -LiteralPath $p -Destination (Join-Path $backupDir $f) -Force
            }
        }
        if (Test-Path $backupDir) {
            Write-Host ((T '  Backup saved: backup\{0}') -f $stamp) -ForegroundColor DarkGray
        }

        # Clean up old backups
        Remove-OldBackups

        $failed = 0
        $okFiles = 0
        $fileResults = @()
        # Per-file failure reasons, kept apart from the success sizes so the
        # journal and the summary can name what broke and why.
        $failedFiles = @()
        $downloadedOk = New-Object 'System.Collections.Generic.HashSet[string]'
        # Helper: download a file via curl with rate-limit retry and a
        # cdn.jsdelivr.net transport fallback. Content downloads are public,
        # so they always run ANONYMOUS: the saved token is never attached, and
        # an expired or rejected token cannot break an update. The token stays
        # on the API calls that need it (release JSON, version checks).
        function _DlFile([string]$Url, [string]$Out) {
            # Exponential backoff retry, then the CDN fallback
            $maxRetries = 3
            $baseDelay = 2
            # Mirror URL and order. The source setting 'cdn', or an
            # api.github.com that already failed on this run, starts the file
            # at cdn.jsdelivr.net. On such a network every api attempt burns a
            # full timeout, and a 13-file update looks hung.
            $mirrorUrl = ''
            if ($Url -match '^https://api\.github\.com/repos/([^/]+/[^/]+)/contents/(.+)$') {
                $mRepo = $Matches[1]
                $mPath = $Matches[2]
                $mRef = ''
                if ($mPath -match '^(.+)\?ref=([^&]+)$') { $mPath = $Matches[1]; $mRef = $Matches[2] }
                if ($mRef) {
                    $mPath = $mPath -replace '(^|/)\./', '$1'
                    $mirrorUrl = "https://cdn.jsdelivr.net/gh/$mRepo@$mRef/$mPath"
                }
            }
            $mirrorFirst = Test-MirrorFirst -UpdateSourceSetting $script:UpdateSourceSetting -MirrorUrl $mirrorUrl -GitHubApiDirectOk $script:GitHubApiDirectOk
            for ($attempt = 1; $attempt -le $maxRetries; $attempt++) {
                $baseArgs = @('-s', '--fail', '--retry', '2', '--retry-delay', '1', '--connect-timeout', '15', '--max-time', '30',
                              '-H', 'Accept: application/vnd.github.v3.raw', '-o', $Out)
                if (-not $NoAuth) { $baseArgs += '-L' }

                $tryUrl = if ($mirrorFirst) { $mirrorUrl } else { $Url }
                & curl.exe @($baseArgs + @($tryUrl)) 2>$null

                # Check if download succeeded
                if ($LASTEXITCODE -eq 0 -and (Test-Path $Out) -and (Get-Item $Out -ErrorAction SilentlyContinue).Length -gt 0) {
                    break
                }

                # Clean up failed download
                Remove-Item $Out -Force -ErrorAction SilentlyContinue

                # HTTP error (curl exit 22) on the API means the anonymous
                # 60/hour quota is used up: a retry can only answer 403 again.
                # Go to the mirror at once and start the next file there too.
                if (-not $mirrorFirst -and $LASTEXITCODE -eq 22 -and $Url -match '^https://api\.github\.com/') {
                    $script:GitHubApiDirectOk = $false
                    $mirrorFirst = $true
                    break
                }

                # Exponential backoff before next attempt
                if ($attempt -lt $maxRetries) {
                    $delay = $baseDelay * [math]::Pow(2, $attempt - 1)
                    Write-Host ((T '    Attempt {0} failed, retrying in {1}s...') -f $attempt, $delay) -ForegroundColor DarkGray
                    Start-Sleep -Seconds $delay
                }
            }
            # Known-IP fallback: when DNS resolves api.github.com to a wrong
            # address, retry the same download against the known GitHub IPs via
            # --resolve (keeps SNI and the certificate check on api.github.com,
            # so a wrong address can only fail, never impersonate).
            if (-not $mirrorFirst -and (-not (Test-Path $Out) -or (Get-Item $Out -ErrorAction SilentlyContinue).Length -eq 0) -and $Url -match '^https://api\.github\.com/') {
                foreach ($ip in $script:GitHubApiIps) {
                    Remove-Item $Out -Force -ErrorAction SilentlyContinue
                    $ipArgs = @('-s', '--fail', '--retry', '1', '--retry-delay', '1', '--connect-timeout', '5', '--max-time', '12',
                                '-H', 'Accept: application/vnd.github.v3.raw', '-o', $Out,
                                '--resolve', "api.github.com:443:$ip", $Url)
                    & curl.exe @ipArgs 2>$null
                    if ($LASTEXITCODE -eq 0 -and (Test-Path $Out) -and (Get-Item $Out -ErrorAction SilentlyContinue).Length -gt 0) { break }
                    Remove-Item $Out -Force -ErrorAction SilentlyContinue
                }
            }
            # CDN fallback: one attempt through cdn.jsdelivr.net (same pinned commit
            # SHA, byte-identical bodies verified live at v1.22.15). Transport only -
            # the post-download SHA-256 gate (issue #20) still validates every byte.
            # The mirror is public; no auth header is ever attached. -L is not set
            # here: jsDelivr serves directly and we must not follow redirects to
            # raw.githubusercontent.com (project-invariant, v1.13.3).
            if (-not $mirrorFirst -and (-not (Test-Path $Out) -or (Get-Item $Out -ErrorAction SilentlyContinue).Length -eq 0) -and $Url -match '^https://api\.github\.com/repos/([^/]+/[^/]+)/contents/(.+)$') {
                $ghRepo = $Matches[1]
                $pathPart = $Matches[2]
                $refPart = ''
                if ($pathPart -match '^(.+)\?ref=([^&]+)$') {
                    $pathPart = $Matches[1]
                    $refPart = $Matches[2]
                } else { return }
                # $SkillPath is '.' so the API URL contains a /./ segment;
                # strip it so the CDN path is canonical.
                $pathPart = $pathPart -replace '(^|/)\./', '$1'
                $cdnUrl = "https://cdn.jsdelivr.net/gh/$ghRepo@$refPart/$pathPart"
                Write-Host (T '    api.github.com failed - retrying via cdn.jsdelivr.net mirror...') -ForegroundColor DarkGray
                $cdnArgs = $baseArgs + @($cdnUrl)
                & curl.exe @cdnArgs 2>$null
            }
            # jsDelivr answers 403 for some extensions (.cmd among them): one
            # raw.githubusercontent.com attempt with the same pinned ref.
            # Transport only - the SHA-256 gate below still checks every byte.
            if ((-not (Test-Path $Out) -or (Get-Item $Out -ErrorAction SilentlyContinue).Length -eq 0) -and $mirrorUrl) {
                $rawMirrorUrl = "https://raw.githubusercontent.com/$mRepo/$mRef/$mPath"
                Write-Host (T '    mirror refused this file - retrying via raw.githubusercontent.com...') -ForegroundColor DarkGray
                & curl.exe @($baseArgs + @($rawMirrorUrl)) 2>$null
            }
            # Last resort: the saved token. Anonymous stays the default, so a
            # rejected token can no longer break an update; a valid one still
            # rescues an IP whose 60/hour anon quota is exhausted.
            if ((-not (Test-Path $Out) -or (Get-Item $Out -ErrorAction SilentlyContinue).Length -eq 0) -and $GitHubToken -and -not $NoAuth) {
                Write-Host (T '    anonymous download failed - retrying with the saved token...') -ForegroundColor DarkGray
                & curl.exe @($baseArgs + @('-H', "Authorization: token $GitHubToken", $Url)) 2>$null
            }
        }

        # (i/total) on the Downloading line: the About window of mumu-ui.ps1
        # reads it from this log to show a percent while the download runs.
        $fileNo = 0
        $fileTotal = @($files).Count
        foreach ($f in $files) {
            # Heartbeat: keep the lock fresh while a healthy update runs, so a
            # long download is not mistaken for a hung updater.
            try { $lp = Join-Path $ScriptDir '.update-lock'; if (Test-Path -LiteralPath $lp) { (Get-Item -LiteralPath $lp).LastWriteTime = Get-Date } } catch { Write-Debug "Lock heartbeat failed: $($_.Exception.Message)" }
            $fileNo++
            $dest = Join-Path $ScriptDir $f
            $rawUrl = "https://api.github.com/repos/$GitHubRepo/contents/$SkillPath/$f`?ref=$pinnedRef"
            Write-Host ((T '  Downloading {0} ({1}/{2})...') -f $f, $fileNo, $fileTotal) -ForegroundColor Yellow
            try {
                $tmpDl = Join-Path $env:TEMP ('mumu_dl_' + [Guid]::NewGuid().ToString('N') + '.tmp')
                _DlFile $rawUrl $tmpDl
                if (-not (Test-Path $tmpDl)) {
                    throw 'download failed — file not created'
                }
                $bytes = [System.IO.File]::ReadAllBytes($tmpDl)
                Remove-Item $tmpDl -Force -ErrorAction SilentlyContinue
                if (-not $bytes -or $bytes.Length -eq 0) { throw 'empty download' }
                $text = [System.Text.Encoding]::UTF8.GetString($bytes)
                # Rate limit detection — the CDN mirror covers the next file.
                # A raw script can contain the words 'rate limit exceeded' in
                # its own code: only a JSON body is a real API answer.
                if ($text.TrimStart().StartsWith('{') -and $text -match 'rate limit exceeded') {
                    Write-Host (T '    GitHub API rate limit (60/hr anonymous) - the next file goes to the CDN mirror.') -ForegroundColor Yellow
                }
                # Validate response is raw content, not JSON metadata.
                # Checks apply only when the body starts with '{': raw files may
                # legitimately contain JSON-like strings (self-match false positive).
                if ($text -and $text.TrimStart().StartsWith('{')) {
                    if ($text -match '"message"\s*:\s*"') {
                        $errMsg = if ($text -match '"message"\s*:\s*"([^"]+)"') { $Matches[1] } else { 'API error' }
                        throw $errMsg
                    }
                    if ($text -match '"encoding"\s*:\s*"base64"') {
                        throw 'Received base64 JSON instead of raw content - Accept header may be missing'
                    }
                    if ($text -match '"name"\s*:\s*"' -and $text -match '"_links"') {
                        throw 'Received GitHub API JSON metadata instead of raw file content'
                    }
                }

                $dlSize = if ($bytes.Length -gt 1MB) { "$([math]::Round($bytes.Length / 1MB, 1)) MB" }
                          elseif ($bytes.Length -gt 1KB) { "$([math]::Round($bytes.Length / 1KB, 1)) KB" }
                          else { "$($bytes.Length) B" }

                # Self-update: can't overwrite the running script.
                # Write .new file, apply on next startup.
                if ($f -eq 'mumu-menu.ps1') {
                    $newPath = $dest + '.new'
                    Write-AtomicBytes -Path $newPath -Bytes $bytes
                    Write-Host ((T '    {0} saved as .new ({1}) (will apply on restart)') -f $f, $dlSize) -ForegroundColor Green
                } else {
                    Write-AtomicBytes -Path $dest -Bytes $bytes
                    Write-Host ((T '    {0} OK ({1})') -f $f, $dlSize) -ForegroundColor Green
                }
                $okFiles++
                $null = $downloadedOk.Add($f)
                $fileResults += "$f=$dlSize"
            } catch {
                $errMsg = $_.Exception.Message
                if (-not $errMsg) { $errMsg = 'Unknown error - check network connection and try again' }
                Write-Host ((T '    Failed: {0}') -f $errMsg) -ForegroundColor Red
                if ($tmpDl -and (Test-Path $tmpDl)) { Remove-Item $tmpDl -Force -ErrorAction SilentlyContinue }
                $failed++
                # Keep the cause: a run that failed on all 8 files (anonymous
                # API rate limit) journaled "0 ok, 8 failed ()" and named
                # neither the files nor the reason, so the journal could not
                # say whether it was the network, the token or the hash gate.
                $failedFiles += ("{0}: {1}" -f $f, (($errMsg -replace '\s+', ' ').Trim()))
            }
        }

        # Post-download verification (issue #20): hash what was actually
        # written and compare with the expected fingerprints shown above.
        # The pending .new copy is hashed in place of the running script.
        # A mismatch fails the update like a failed download - .version is
        # not advanced and the failure is journaled.
        if ($expectedHashes.Count -gt 0) {
            Write-Host ''
            Write-Host (T '  Verifying downloaded files:') -ForegroundColor Cyan
            foreach ($f in $files) {
                if (-not ($downloadedOk.Contains($f)) -or -not $expectedHashes.ContainsKey($f)) { continue }
                $checkPath = if ($f -eq 'mumu-menu.ps1') { Join-Path $ScriptDir 'mumu-menu.ps1.new' } else { Join-Path $ScriptDir $f }
                if (-not (Test-Path -LiteralPath $checkPath -PathType Leaf)) {
                    Write-Host ((T '    {0,-22} MISSING after download') -f $f) -ForegroundColor Red
                    $failed++
                    $fileResults += "$f=verify:missing"
                    $failedFiles += "$f`: missing after download"
                    continue
                }
                $actual = Get-ContentHash ([System.IO.File]::ReadAllText($checkPath))
                # Release-published checksums are raw byte SHA-256 (sha256sum),
                # while per-file API fingerprints are normalized (Get-ContentHash).
                # Accept either so a release-checksum run does not false-fail.
                $actualRaw = ''
                try { $actualRaw = (Get-FileHash -LiteralPath $checkPath -Algorithm SHA256).Hash.ToLower() } catch { $actualRaw = '' }
                if ($actual -eq $expectedHashes[$f] -or $actualRaw -eq $expectedHashes[$f]) {
                    Write-Host ((T '    {0,-22} hash OK') -f $f) -ForegroundColor Green
                } else {
                    Write-Host ((T '    {0,-22} HASH MISMATCH (expected {1}..., got {2}...)') -f $f, $expectedHashes[$f].Substring(0, 16), $actual.Substring(0, 16)) -ForegroundColor Red
                    $failed++
                    $fileResults += "$f=verify:mismatch"
                    $failedFiles += "$f`: hash mismatch"
                }
            }
        }

        if ($failed -gt 0) {
            # Write the failed file names to the sidecar so a later
            # -RetryFailed run can re-download just those files.
            try {
                $failedNames = @($failedFiles | ForEach-Object { ($_ -split ':', 2)[0].Trim() })
                # Pin the release tag on the first line so a later -RetryFailed
                # run can refuse to reuse this sidecar for a different release.
                $sidecarLines = @($tag) + $failedNames
                [System.IO.File]::WriteAllText($retryFailedSidecar, ($sidecarLines -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
            } catch { Write-Debug "sidecar write failed: $($_.Exception.Message)" }
            $failSummary = @($failedFiles) -join '; '
            Write-UpdateJournal -EventType 'update-fail' -From $localTag -To $tag -Detail "$okFiles ok, $failed failed ($failSummary)"
            Write-Host ((T 'Update finished with {0} failed file(s). Restore from backup if needed.') -f $failed) -ForegroundColor Red
            foreach ($line in $failedFiles) { Write-Host "  $line" -ForegroundColor DarkGray }
        } else {
            # A repair is judged by the disk, not by the loop: a file can be
            # skipped silently (no expected hash, an API answer that parsed as
            # content) while $failed stays at 0, and the run then said
            # 'Up to date' over an install that was still incomplete.
            $stillMissing = @()
            if ($repairing) {
                $stillMissing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $ScriptDir $_) -PathType Leaf) })
            }
            if ($stillMissing.Count -gt 0) {
                Write-UpdateJournal -EventType 'update-fail' -From $localTag -To $tag -Detail ("repair incomplete: {0} still missing ({1})" -f $stillMissing.Count, ($stillMissing -join ', '))
                Write-Host ''
                Write-Host ((T 'Repair failed - {0} file(s) are still missing: {1}') -f $stillMissing.Count, ($stillMissing -join ', ')) -ForegroundColor Red
                Write-Host (T '  The version marker was NOT advanced. Check the network and the [K] token, or reinstall from the release ZIP.') -ForegroundColor Yellow
                exit 1
            }
            # Successful run: remove the retry sidecar.
            Remove-Item -LiteralPath $retryFailedSidecar -Force -ErrorAction SilentlyContinue
            Write-UpdateJournal -EventType 'update-ok' -From $localTag -To $tag -Detail ($fileResults -join ', ')
            [System.IO.File]::WriteAllText($VersionFile, $tag, (New-Object System.Text.UTF8Encoding($false)))
            # Pending-launch marker: cleared by mumu-ui.ps1 only after the new
            # version renders its window; mumu-ui.cmd rolls back if it never does.
            try { [System.IO.File]::WriteAllText((Join-Path $ScriptDir '.update-pending'), $tag, (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "pending marker write failed: $($_.Exception.Message)" }
            # Post-update integrity check (issue #27 follow-up): verify the
            # deployed set and that the marker now agrees with the content.
            try {
                $ic = Test-PostUpdateIntegrity -InstallDir $ScriptDir -VersionFile $VersionFile
                $et = if ($ic.Ok) { 'integrity-ok' } else { 'integrity-fail' }
                Write-UpdateJournal -EventType $et -From $ic.MarkerActual -To $ic.MarkerExpected -Detail $ic.Detail
                if ($ic.Ok) { Write-Host ((T '  Integrity check OK: {0}') -f $ic.Detail) -ForegroundColor DarkGray }
                else {
                    Write-Host ((T '  Integrity check FAILED: {0}') -f $ic.Detail) -ForegroundColor Red
                    $ar = Invoke-AutoRollbackOnIntegrityFailure -InstallDir $ScriptDir -VersionFile $VersionFile -IntegrityResult $ic
                    if ($ar.RolledBack) { try { Remove-Item -LiteralPath (Join-Path $ScriptDir '.update-pending') -Force -ErrorAction SilentlyContinue } catch { Write-Debug "pending marker clear failed: $($_.Exception.Message)" }; Write-Host ((T '  Auto-rollback succeeded: restored from {0}.') -f $ar.Backup) -ForegroundColor Yellow }
                    else { Write-Host ((T '  Auto-rollback skipped: {0}.') -f $ar.Reason) -ForegroundColor Yellow }
                }
            } catch { Write-Debug "post-update integrity check failed: $($_.Exception.Message)" }
            Write-Host ''
            if ($repairing) {
                # Count what was actually restored, not what the loop fetched:
                # one gap still pulls the whole set, so 'Repaired 10 file(s)'
                # over a single missing file read like fiction (seen live: one
                # gap in mumu-f11-probe.ps1 reported ten repaired files).
                $restored = @($missingReleaseFiles | Where-Object { Test-Path -LiteralPath (Join-Path $ScriptDir $_) -PathType Leaf })
                Write-Host ((T 'Repaired {0} missing file(s), {1} downloaded, up to date ({2})') -f $restored.Count, $okFiles, $tag) -ForegroundColor Green
            } else {
                Write-Host (T 'Update complete!') -ForegroundColor Green
            }
        }
        Start-Sleep -Seconds 2
        if ($Update) {
            # One-shot mode for the window: never relaunch a menu, and a failed
            # file count must reach the caller as a non-zero exit code.
            exit $(if ($failed -gt 0) { 1 } else { 0 })
        }
        if ($failed -gt 0) {
            Write-Host (T 'Update finished with errors - see the journal above.') -ForegroundColor Red
            return
        }
        # Let the user decide whether to restart instead of closing the menu
        # automatically. Show the recent journal so they can review what
        # changed before restarting.
        Write-Host ''
        Write-Host (T 'Update complete. Recent journal entries:') -ForegroundColor Cyan
        try { Show-UpdateJournal } catch { Write-Debug "Journal show failed: $($_.Exception.Message)" }
        $restartAnswer = Read-Host (T '  Restart now to use the new version? (y/N)')
        if ($restartAnswer -eq 'y' -or $restartAnswer -eq 'Y') {
            if (-not (Restart-MenuProcess)) {
                Write-Host (T 'Restart the menu to use the new version.') -ForegroundColor Green
            }
            return
        }
        Write-Host (T 'Continuing without restart. Restart later to use the new version.') -ForegroundColor Yellow
        return
        } finally {
            # Release in finally: covers normal exit, update-fail paths and
            # Ctrl+C between acquire and exit.
            Remove-UpdateLock -Dir $ScriptDir
        }
    } catch {
        if ($Passive) { return }
        $msg = $_.Exception.Message
        if ($msg -match '404|Not Found') {
            if (-not $GitHubToken) {
                Write-Host (T '  Private repo detected. Run the menu and select') -ForegroundColor Yellow
                Write-Host (T '  [K] Update GitHub token (stored DPAPI-encrypted).') -ForegroundColor Yellow
            } else {
                Write-Host (T '  Repository or file not found.') -ForegroundColor Yellow
            }
        } elseif ($msg -match '403|rate limit') {
            Write-Host (T '  GitHub API rate limit exceeded.') -ForegroundColor Yellow
            if (-not $GitHubToken) {
                Write-Host (T '  Without a token the limit is 60 requests/hour per IP - shared networks exhaust it fast.') -ForegroundColor Yellow
                Write-Host (T '  Fix: [K] Update GitHub token (stored DPAPI-encrypted), or wait for the hourly reset.') -ForegroundColor Yellow
            } else {
                Write-Host (T '  The token quota (5000/hour) is exhausted or the token is invalid - re-save via [K].') -ForegroundColor Yellow
            }
        } else {
            Write-Host ((T '  Update check failed: {0}') -f $msg) -ForegroundColor Yellow
        }
    }
}

# Apply pending self-updates (.new files from previous [U] update):
# mumu-menu.ps1 (running, cannot overwrite itself) and bootstrap-update.ps1
# (left as .new when the file was busy during an update).
try {
    $selfNew = Join-Path $ScriptDir 'mumu-menu.ps1.new'
    if (Test-Path -LiteralPath $selfNew -PathType Leaf) {
        $selfDest = Join-Path $ScriptDir 'mumu-menu.ps1'
        $selfOld = $selfDest + '.old'
        $applied = $false
        $lastErr = ''
        # Retry a few times: a transient lock (antivirus/backup scanner) must
        # not leave .version advanced while the script stays old. The .new is
        # kept on failure and retried on the next launch.
        for ($sa = 0; $sa -lt 3 -and -not $applied; $sa++) {
            try {
                if (Swap-PendingFile -Dest $selfDest -New $selfNew -Old $selfOld) { $applied = $true }
            } catch {
                $lastErr = $_.Exception.Message
                Start-Sleep -Milliseconds 250
            }
        }
        if ($applied) {
            # Keep .version in sync with the now-active script (atomic
            # invariant: marker == active $scriptVer at all times).
            $newVer = ''
            try {
                $txt = [System.IO.File]::ReadAllText($selfDest)
                foreach ($ln in ($txt -split "`n" | Select-Object -First 320)) {
                    if ($ln -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $newVer = $Matches[1]; break }
                }
            } catch { Write-Debug "self-apply version read failed: $($_.Exception.Message)" }
            if ($newVer) {
                try { [System.IO.File]::WriteAllText($VersionFile, ("v" + $newVer), (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "self-apply marker write failed: $($_.Exception.Message)" }
            }
            if ($script:JournalFile) { Write-UpdateJournal -EventType 'self-apply' -To 'mumu-menu.ps1' -Detail 'applied pending .new file from previous update (atomic swap)' }
            Write-Host (T '  Applied pending update from .new file') -ForegroundColor Green
        } else {
            # Apply failed: revert .version to the active script's version so
            # the two sources agree until the .new can be applied.
            $oldVer = ''
            try {
                $txt = [System.IO.File]::ReadAllText($selfDest)
                foreach ($ln in ($txt -split "`n" | Select-Object -First 320)) {
                    if ($ln -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $oldVer = $Matches[1]; break }
                }
            } catch { Write-Debug "self-apply version read failed: $($_.Exception.Message)" }
            if ($oldVer) {
                try { [System.IO.File]::WriteAllText($VersionFile, ("v" + $oldVer), (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "self-apply marker revert failed: $($_.Exception.Message)" }
            }
            $failDetail = if ($lastErr) { $lastErr } else { 'swap did not complete' }
            if ($script:JournalFile) { Write-UpdateJournal -EventType 'self-apply-fail' -Detail $failDetail }
            Write-Debug "Update apply failed: $($_.Exception.Message)"
        }
    }
    $updNew = Join-Path $ScriptDir 'bootstrap-update.ps1.new'
    if (Test-Path -LiteralPath $updNew -PathType Leaf) {
        $updDest = Join-Path $ScriptDir 'bootstrap-update.ps1'
        $updOld = $updDest + '.old'
        $upApplied = $false
        for ($ua = 0; $ua -lt 3 -and -not $upApplied; $ua++) {
            try {
                if (Swap-PendingFile -Dest $updDest -New $updNew -Old $updOld -Label 'bootstrap-update.ps1') { $upApplied = $true }
            } catch {
                Start-Sleep -Milliseconds 250
            }
        }
        if ($upApplied) {
            if ($script:JournalFile) { Write-UpdateJournal -EventType 'updater-refresh' -To 'bootstrap-update.ps1' -Detail 'applied pending .new file from previous update (atomic swap)' }
            Write-Host (T '  Applied pending updater update from .new file') -ForegroundColor Green
        }
    }
} catch {
    Write-Debug "Update apply failed: $($_.Exception.Message)"
    if ($script:JournalFile) { Write-UpdateJournal -EventType 'self-apply-fail' -Detail $_.Exception.Message }
}

# Clean up .old backups left by self-apply (both files keep a safety copy
# until the new version is in place; normally apply removes it itself - this
# sweep catches copies left behind by a locked/aborted apply).
try {
    foreach ($oldName in @('mumu-menu.ps1.old', 'bootstrap-update.ps1.old')) {
        $oldPath = Join-Path $ScriptDir $oldName
        if (Test-Path -LiteralPath $oldPath -PathType Leaf) {
            Remove-Item -LiteralPath $oldPath -Force -ErrorAction SilentlyContinue
        }
    }
} catch {
    Write-Debug ".old cleanup failed: $($_.Exception.Message)"
}

if ($Update) {
    # Headless updater used by mumu-ui.ps1: run the same [U] flow with the
    # prompt answered and without the menu relaunch. It must run before the
    # startup banner and the passive update check, which are for -Action only.
    # Update-FromGitHub exits on the apply path (see the $Update branch there);
    # this covers the up-to-date, declined and fetch-failed early returns.
    if (-not $script:GitHubApiQuick) {
        # GitHub is unreachable: delegate to bootstrap-update.ps1, which has
        # a CDN (jsDelivr) fallback for both the version check and the file
        # downloads, so an update can still complete on a restricted network.
        $bs = Join-Path $ScriptDir 'bootstrap-update.ps1'
        if (Test-Path -LiteralPath $bs -PathType Leaf) {
            & $bs
            exit $LASTEXITCODE
        }
        Write-Host (T 'Update check skipped: api.github.com is unreachable.') -ForegroundColor DarkGray
        exit 1
    }
    Update-FromGitHub
    exit 0
}

# Read-only update check at startup; installs only via menu option [U].
# Skipped for -Action runs: a batch caller asked for one operation, not for a
# network round-trip and banner noise mixed into its output.
# Passive update check + Version info are gated behind a key press so the
# menu opens cleanly. Press any key to run them; on-demand checks remain
# available via [U] and [V].
if (-not $Action) {
    $stdinRedirected = $false
    try { $stdinRedirected = [Console]::IsInputRedirected } catch { $stdinRedirected = $true }
    if (-not $stdinRedirected) {
        Write-Host ''
        Write-Host (T 'Press any key to run the startup update check and Version info (or skip) ...') -ForegroundColor DarkGray
    }
    $script:RunStartupChecks = $false
    if (-not $stdinRedirected) {
        try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown'); $script:RunStartupChecks = $true } catch { $script:RunStartupChecks = $false }
    }
            if ($script:RunStartupChecks) {
            if ($script:GitHubApiQuick) {
            try { Update-FromGitHub -Passive } catch { Write-Debug "Startup update check failed: $($_.Exception.Message)" }
        } else {
            Write-Host (T 'Update check skipped: api.github.com is unreachable.') -ForegroundColor DarkGray
        }
    }
}

# Auto-detected versions of the player/updater EXEs (never manual input).
# The install location is DISCOVERED, not assumed: MuMuManager's own
# directory, live MuMu* process paths, registry uninstall entries, Start
# Menu shortcuts; a bounded sweep over ALL fixed drives (folders whose name
# hints Netease/MuMu, up to three levels, nx_main or target EXE inside)
# runs only when the fast sources come up empty - any drive letter works.
# MuMu 6.x does not stamp FileVersion/ProductVersion on MuMuNxMain.exe /
# MuMuNxUpdater.exe, so the resolution order per binary is:
#   EXE version resource (FileVersion, then ProductVersion) ->
#   product version reported by MuMuManager ('version') ->
#   'unknown'; the build stamp (LastWriteTime) is always appended.
function Get-MumuInstallRoots {
    $roots = @()
    if ($MumuPath) { $roots += (Split-Path -Parent $MumuPath) }
    foreach ($proc in (Get-Process -Name 'MuMu*' -ErrorAction SilentlyContinue)) {
        if ($proc.Path) { $roots += (Split-Path -Parent $proc.Path) }
    }
    foreach ($regPath in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        foreach ($key in (Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue)) {
            $loc = ''
            if ($key.PSObject.Properties.Name -contains 'InstallLocation' -and $key.InstallLocation) { $loc = [string]$key.InstallLocation }
            elseif ($key.PSObject.Properties.Name -contains 'DisplayIcon' -and $key.DisplayIcon) { $loc = ([string]$key.DisplayIcon -split ',')[0] }
            if (-not $loc) { continue }
            # StrictMode-safe: some uninstall keys carry no DisplayName at
            # all - reading it unguarded throws PropertyNotFoundException,
            # which escapes into the caller's catch (seen live: startup
            # printed "Could not check MuMu version" under pwsh with a
            # strict $PROFILE).
            $displayName = if ($key.PSObject.Properties.Name -contains 'DisplayName') { [string]$key.DisplayName } else { '' }
            if (($displayName -match 'MuMu') -or ($loc -match 'MuMu')) {
                $roots += $loc.Trim('"').TrimEnd('\')
            }
        }
    }
    foreach ($menuRoot in @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu'), (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu'))) {
        $links = @(Get-ChildItem -LiteralPath $menuRoot -Recurse -Filter '*MuMu*.lnk' -ErrorAction SilentlyContinue)
        if ($links.Count) {
            $sh = New-Object -ComObject WScript.Shell
            foreach ($link in $links) {
                try {
                    $target = $sh.CreateShortcut($link.FullName).TargetPath
                    if ($target -and (Test-Path -LiteralPath $target)) { $roots += (Split-Path -Parent $target) }
                } catch { Write-Debug "Shortcut resolve failed: $($_.Exception.Message)" }
            }
        }
    }
    $hasTargets = {
        foreach ($r in $roots) {
            if ((Test-Path -LiteralPath (Join-Path $r 'MuMuPlayer.exe')) -or
                (Test-Path -LiteralPath (Join-Path $r 'MuMuNxMain.exe')) -or
                (Test-Path -LiteralPath (Join-Path $r 'MuMuNxUpdater.exe'))) { return $true }
        }
        return $false
    }
    if (-not (& $hasTargets)) {
        # Bounded sweep: fixed drives only, only folders whose NAME hints
        # Netease/MuMu, up to three levels deep; a folder qualifies when it
        # holds nx_main (-> use that) or one of the target EXEs directly.
        foreach ($drive in ([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' })) {
            $driveRoot = $drive.RootDirectory.FullName
            foreach ($base in @($driveRoot, (Join-Path $driveRoot 'Program Files'), (Join-Path $driveRoot 'Program Files (x86)'))) {
                foreach ($hintDir in (Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Netease|MuMu' })) {
                    $candidates = @($hintDir.FullName)
                    foreach ($lvl2 in (Get-ChildItem -LiteralPath $hintDir.FullName -Directory -ErrorAction SilentlyContinue)) {
                        $candidates += $lvl2.FullName
                        foreach ($lvl3 in (Get-ChildItem -LiteralPath $lvl2.FullName -Directory -ErrorAction SilentlyContinue)) {
                            $candidates += $lvl3.FullName
                        }
                    }
                    foreach ($cand in $candidates) {
                        if (Test-Path -LiteralPath (Join-Path $cand 'nx_main')) {
                            $roots += (Join-Path $cand 'nx_main')
                        } elseif ((Test-Path -LiteralPath (Join-Path $cand 'MuMuPlayer.exe')) -or
                                  (Test-Path -LiteralPath (Join-Path $cand 'MuMuNxUpdater.exe')) -or
                                  (Test-Path -LiteralPath (Join-Path $cand 'MuMuNxMain.exe'))) {
                            $roots += $cand
                        }
                    }
                }
            }
        }
    }
    return @($roots | Where-Object { $_ } | Sort-Object -Unique)
}

function Show-MumuExeVersions {
    $product = if ($InstalledVersion) { "$InstalledVersion" } else { '' }
    # Active install only: the MuMuManager directory this menu actually
    # drives. Parallel second installs (e.g. a leftover Netease1 copy) are
    # deliberately not listed - their EXEs are the same build and only add
    # duplicate lines. Full discovery stays as the fallback for machines
    # where MuMuManager itself was not found.
    $roots = @()
    if ($MumuPath -and (Test-Path -LiteralPath (Split-Path -Parent $MumuPath))) {
        $roots += (Split-Path -Parent $MumuPath)
    } else {
        $roots = Get-MumuInstallRoots
    }
    foreach ($root in $roots) {
        $player = @("$root\MuMuPlayer.exe", "$root\MuMuNxMain.exe") |
            Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        $updater = "$root\MuMuNxUpdater.exe"
        if (-not $player -and -not (Test-Path -LiteralPath $updater)) { continue }
        foreach ($pair in @(@('player', $player), @('updater', $updater))) {
            $path = $pair[1]
            if (-not $path -or -not (Test-Path -LiteralPath $path)) { continue }
            $item = Get-Item -LiteralPath $path
            $fv = [string]$item.VersionInfo.FileVersion
            $pv = [string]$item.VersionInfo.ProductVersion
            $ver = if ($fv) { $fv }
                     elseif ($pv) { "$pv (ProductVersion)" }
                     elseif ($product) { "$product (product)" }
                     else { 'unknown' }
            Write-Host ((T '  {0}: {1} (build {2})') -f $path, $ver, $item.LastWriteTime.ToString('yyyy-MM-dd')) -ForegroundColor DarkGray
        }
    }
}

function Update-MumuInstallState {
    # Re-read version + instance state after [IN] re-pointed the menu at
    # another install, so the very next menu paint already shows the new
    # copy. Refreshes the script-scope values every other function reads
    # ($InstalledVersion and the quick-status cache). Returns
    # @{ ok; version; instances } - ok=false when the manager does not
    # answer (wrong architecture, missing runtime, corrupted install).
    # -ManagerPath / -VersionJson / -InfoJson are the offline test hooks.
    param(
        [string]$ManagerPath = '',
        [string]$VersionJson = '',
        [string]$InfoJson = ''
    )
    $exe = if ($ManagerPath) { $ManagerPath } else { Get-MuMuActiveManagerPath }
    $version = ''
    $instances = 0
    try {
        $verText = if ($PSBoundParameters.ContainsKey('VersionJson')) { $VersionJson }
                   else { (& $exe version 2>$null | Out-String) }
        $verJson = $verText | ConvertFrom-Json
        if ($verJson.version) { $version = [string]$verJson.version }
        $infoText = if ($PSBoundParameters.ContainsKey('InfoJson')) { $InfoJson }
                    else { (& $exe info -v all 2>$null | Out-String) }
        $info = $infoText | ConvertFrom-Json
        foreach ($k in $info.PSObject.Properties.Name) { $instances++ }
    } catch {
        Write-Debug "Install state refresh failed: $($_.Exception.Message)"
    }
    $script:InstalledVersion = if ($version) { [version]$version } else { $null }
    $script:QuickStatusCache = $null
    $script:QuickStatusTs = [datetime]::MinValue
    return @{ ok = [bool]$version; version = $version; instances = $instances }
}

function Switch-MuMuActiveInstall {
    # Re-points the whole menu at another MuMu install: $MumuPath (every
    # command reads it at call time), the status-line label, the
    # .mumu-install pin and the journal event, then refreshes the version
    # and instance state. The one switch implementation shared by [IN] and
    # by the [DIAG] quick-switch prompt. -Quiet skips the banner (used
    # where the caller prints its own context); -VersionJson/-InfoJson are
    # the offline test hooks of Update-MumuInstallState. Returns
    # @{ ok; version; instances }.
    param(
        [Parameter(Mandatory = $true)] [string]$ManagerPath,
        [string]$BuildDate = '',
        [string]$VersionJson = '',
        [string]$InfoJson = '',
        [switch]$Quiet
    )
    $previous = Get-MuMuActiveManagerPath
    $script:MumuPath = $ManagerPath
    $script:ActiveManagerOverride = $ManagerPath
    $script:MumuInstallLabel = Get-MuMuInstallLabel -ManagerPath $ManagerPath
    if (Save-MuMuInstallChoice -ManagerPath $ManagerPath) {
        if (-not $Quiet) { Write-Host ((T '  Choice pinned in {0}') -f (Get-MuMuInstallChoicePath)) -ForegroundColor DarkGray }
    } elseif (-not $Quiet) {
        Write-Host '  Could not pin the choice (.mumu-install) - it lasts for this session only.' -ForegroundColor Yellow
    }
    Write-UpdateJournal -EventType 'install-switch' -From $previous -To $ManagerPath -Detail $(if ($BuildDate) { "build {0}" -f $BuildDate } else { '' })
    $stateArgs = @{ ManagerPath = $ManagerPath }
    if ($PSBoundParameters.ContainsKey('VersionJson')) { $stateArgs['VersionJson'] = $VersionJson }
    if ($PSBoundParameters.ContainsKey('InfoJson')) { $stateArgs['InfoJson'] = $InfoJson }
    $state = Update-MumuInstallState @stateArgs
    if (-not $Quiet) {
        Write-Host ''
        Write-Host ((T '  Active install: {0}') -f $ManagerPath) -ForegroundColor Green
        if ($state.ok) {
            Write-Host ((T '  MuMu {0}, {1} instance(s) visible to this menu.') -f $state.version, $state.instances) -ForegroundColor Green
            if ($state.version -and ($state.version -as [version]) -and ([version]$state.version -lt $MinVersion)) {
                Write-Host ((T '  WARNING: MuMu {0} is older than the required {1} - some commands will fail.') -f $state.version, $MinVersion) -ForegroundColor Yellow
            }
        } else {
            Write-Host '  This MuMuManager.exe did not answer - switching anyway, but most commands will fail.' -ForegroundColor Yellow
        }
        Write-Host '  No restart needed: every menu command uses this install from now on.' -ForegroundColor DarkGray
    }
    return $state
}

function Show-MuMuInstalls {
    # [IN] Pick which MuMu install this menu drives. Local-only: reads
    # candidate directories and starts each manager ONCE (version + list)
    # to describe it. Switching re-points $MumuPath for the whole menu -
    # no restart, no file edit - and pins the choice for the next start.
    # -Choice makes the screen scriptable/testable.
    param([string]$Choice = '', [switch]$NoQuery)
    Write-Host ''
    Write-Host (T '=== MuMu installations ===') -ForegroundColor Cyan
    # Full discovery (incl. the drive sweep in Get-MumuInstallRoots) is
    # affordable here: this screen is opened by hand, not on every start.
    $installs = @(Get-MuMuInstalls -ExtraRoots @(Get-MumuInstallRoots) -QueryVersion:(-not $NoQuery))
    if (-not $installs.Count) {
        Write-Host (T '  No MuMu installation found (no MuMuManager.exe in any known location).') -ForegroundColor Yellow
        return
    }
    $n = 0
    foreach ($inst in $installs) {
        $n++
        $mark = if ($inst.IsActive) { '*' } else { ' ' }
        $color = if ($inst.IsActive) { 'Green' } else { 'White' }
        $ver = if ($inst.Product) { $inst.Product } else { 'unknown' }
        Write-Host ((T '  [{0}] {1} MuMu {2} - {3} instance(s), build {4}') -f $n, $mark, $ver, $inst.Instances, $inst.BuildDate) -ForegroundColor $color
        Write-Host ('       {0}' -f $inst.Root) -ForegroundColor DarkGray
        Write-Host ('       {0}' -f $inst.Layout) -ForegroundColor DarkGray
        if ($inst.DeviceShell) { Write-Host ((T '       device shell: {0}') -f $inst.DeviceShell) -ForegroundColor DarkGray }
    }
    if (-not $Choice) {
        $Choice = Read-Host ((T '  Active install number (1-{0}, Enter=back)') -f $installs.Count)
    }
    $Choice = ([string]$Choice).Trim()
    if (-not $Choice) { return }
    if ($Choice -match '^[qQ]$') { return }
    $idx = 0
    if (-not [int]::TryParse($Choice, [ref]$idx) -or $idx -lt 1 -or $idx -gt $installs.Count) {
        Write-Host ((T '  ''{0}'' is not an install number (1-{1}).') -f $Choice, $installs.Count) -ForegroundColor Red
        return
    }
    $target = $installs[$idx - 1]
    if ($target.IsActive) {
        Write-Host (T '  That install is already active.') -ForegroundColor DarkGray
        return
    }
    $null = Switch-MuMuActiveInstall -ManagerPath $target.Manager -BuildDate $target.BuildDate
}

# Check MuMu version
$MinVersion = [version]'4.0.0.3179'
try {
    $verJson = & $MumuPath version 2>$null | ConvertFrom-Json
    if ($verJson.version) { $InstalledVersion = [version]$verJson.version }
    # -Action runs are machine-facing: stdout carries the result only, and a
    # 3 s warning sleep would just delay a batch caller.
    if (-not $Action) {
        if ($InstalledVersion -lt $MinVersion) {
            Write-Host ''
            Write-Host ((T 'WARNING: MuMu version {0} is too old!') -f $InstalledVersion) -ForegroundColor Red
            Write-Host ((T 'Minimum required: {0}') -f $MinVersion) -ForegroundColor Yellow
            Write-Host (T 'Some commands may not work. Please update MuMu.') -ForegroundColor Yellow
            Write-Host ''
            Start-Sleep -Seconds 3
        } else {
            # Silent on the happy path: no version line at startup.
        }
        # EXE version details are shown only after the key press above; keep
        # the full dump available via [V].
        if ($script:RunStartupChecks) {
            Show-MumuExeVersions
            # Keep the output on screen until the user is ready; otherwise
            # the main menu's Clear-Host wipes it immediately.
            Write-Host ''
            Write-Host (T 'Press any key to continue to the menu...') -ForegroundColor DarkGray
            $stdinRedirected = $false
            try { $stdinRedirected = [Console]::IsInputRedirected } catch { $stdinRedirected = $true }
            if (-not $stdinRedirected) {
                try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { Write-Debug "ReadKey failed: $($_.Exception.Message)" }
            }
        }
        # 'Version info' screen appearing before any key press). They remain
        # available on demand via menu option [V] (Show-VersionInfo).
    }
} catch {
    if (-not $Action) { Write-Host (T 'Could not check MuMu version') -ForegroundColor Yellow }
}

$script:QuickStatusCache = $null
$script:QuickStatusTs = [datetime]::MinValue
$script:QuickStatusPipe = $null

function Get-PlayerStateLabel {
    # MuMu reports raw player_state values such as start_finished; the status
    # header and instance lists printed them verbatim. Map them to the words
    # the rest of the menu uses; unknown values pass through unchanged.
    param([string]$State)
    $s = ([string]$State).Trim()
    if (-not $s) { return 'stopped' }
    if ($s -match '^(?i:start_finished|running|started|booted)$') { return 'running' }
    if ($s -match '^(?i:starting|start|booting)') { return 'starting' }
    if ($s -match '^(?i:stop)') { return 'stopped' }
    if ($s -match '^(?i:shut|clos)') { return 'stopping' }
    if ($s -match '(?i:error|fail|crash|abnormal)') { return 'error' }
    return $s
}

function Get-QuickStatusCounts {
    # One MuMuManager `info -v all` round-trip -> @{ total; running }, or
    # $null when the manager is missing/answers garbage. Never throws -
    # the status line degrades to the version-only form.
    try {
        $info = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        $total = 0; $running = 0
        $instances = @()
        foreach ($key in $info.PSObject.Properties.Name) {
            $inst = $info.$key
            $total++
            $state = if ($inst.PSObject.Properties['player_state'] -and $inst.player_state) { [string]$inst.player_state } else { 'stopped' }
            if ($state -notmatch 'stopped|shutting') { $running++ }
            $instances += [PSCustomObject]@{ Index = [string]$key; Name = [string]$inst.name; State = $state }
        }
        return @{ total = $total; running = $running; instances = $instances }
    } catch { return $null }
}

function Start-QuickStatusRefresh {
    # Kick a BACKGROUND MuMuManager query in a light in-process runspace.
    # Start-Job would spawn a whole powershell.exe (slower than the query
    # itself); [powershell]::Create runs in this process. Only ever one
    # query is in flight ($script:QuickStatusPipe is the guard).
    if ($script:QuickStatusPipe) { return }
    try {
        $ps = [powershell]::Create()
        $null = $ps.AddScript({ param($exe) & $exe info -v all 2>$null | Out-String }).AddArgument("$MumuPath")
        $script:QuickStatusPipe = @{ PS = $ps; Handle = $ps.BeginInvoke() }
    } catch {
        # Background refresh is best-effort: the cache simply stays stale.
        Write-Debug "quick-status refresh kick failed: $($_.Exception.Message)"
        try { if ($ps) { $ps.Dispose() } } catch { Write-Debug "quick-status dispose failed: $($_.Exception.Message)" }
        $script:QuickStatusPipe = $null
    }
}

function Update-QuickStatusCache {
    # Adopt a COMPLETED background query into the cache. Returns $true
    # when new data landed. Safe to call every render: it only ever reads
    # the handle and no-ops while the query is still running.
    $p = $script:QuickStatusPipe
    if (-not $p) { return $false }
    if (-not $p.Handle.IsCompleted) { return $false }
    $script:QuickStatusPipe = $null
    try {
        $out = $p.PS.EndInvoke($p.Handle)
        $text = (@($out) -join "`n").Trim()
        if ($text) {
            $info = $text | ConvertFrom-Json
            $total = 0; $running = 0
            $instances = @()
            foreach ($key in $info.PSObject.Properties.Name) {
                $inst = $info.$key
                $total++
                $state = if ($inst.PSObject.Properties['player_state'] -and $inst.player_state) { [string]$inst.player_state } else { 'stopped' }
                if ($state -notmatch 'stopped|shutting') { $running++ }
                $instances += [PSCustomObject]@{ Index = [string]$key; Name = [string]$inst.name; State = $state }
            }
            $script:QuickStatusCache = @{ total = $total; running = $running; instances = $instances }
            $script:QuickStatusTs = [datetime]::Now
            return $true
        }
    } catch {
        Write-Debug "quick-status refresh failed: $($_.Exception.Message)"
    } finally {
        try { $p.PS.Dispose() } catch { Write-Debug "quick-status dispose failed: $($_.Exception.Message)" }
    }
    return $false
}

function Show-QuickStatus {
    # Compact status line at the top of the menu.
    # NEVER blocks the redraw on MuMuManager (the after-action lag fix):
    # - fresh cache        -> render instantly, no manager call at all;
    # - stale cache        -> render last known values IMMEDIATELY and
    #   refresh in the background (Start-QuickStatusRefresh), with a short
    #   bounded wait (400 ms) so a healthy manager still lands truthfully
    #   on this render; a slow manager costs at most 400 ms, not seconds;
    # - no cache (startup) -> one synchronous query so the first line is
    #   truthful (runs once per process, before any action has run).
    # The timestamp advances only when data is actually fetched (the old
    # code also bumped it on cache HITS, which slid the window and made
    # the cache expire right after any action - the exact lag seen after
    # [2]/[3]/[4]).
    $muVer = if ($InstalledVersion) { "$InstalledVersion" } else { 'unknown' }
    # Which install we drive (Netease\MuMuPlayer, Netease1\MuMu, ...) - the
    # whole menu talks to exactly one MuMuManager.exe, so it is always shown.
    $installTag = if ($script:MumuInstallLabel) { " | $($script:MumuInstallLabel)" } else { '' }
    $null = Update-QuickStatusCache
    if (-not $script:QuickStatusCache) {
        $first = Get-QuickStatusCounts
        if ($first) {
            $script:QuickStatusCache = $first
            $script:QuickStatusTs = [datetime]::Now
        }
    } elseif (([datetime]::Now - $script:QuickStatusTs).TotalSeconds -ge 12) {
        Start-QuickStatusRefresh
        $deadline = [datetime]::Now.AddMilliseconds(400)
        while ($script:QuickStatusPipe -and [datetime]::Now -lt $deadline) {
            Start-Sleep -Milliseconds 25
            if (Update-QuickStatusCache) { break }
        }
    }
    if ($script:QuickStatusCache) {
        Write-Host ("  v$scriptVer | MuMu $muVer$installTag | " + ((T '{0}/{1} running') -f $script:QuickStatusCache.running, $script:QuickStatusCache.total)) -ForegroundColor DarkGray
        $insts = @($script:QuickStatusCache.instances)
        if ($insts.Count -gt 0) {
            foreach ($inst in $insts) {
                $state = Get-PlayerStateLabel ([string]$inst.State)
                $color = 'DarkGray'
                if ($state -eq 'running') { $color = 'Green' }
                elseif ($state -eq 'stopped') { $color = 'Red' }
                elseif ($state -eq 'starting' -or $state -eq 'error') { $color = 'Yellow' }
                $name = if ($inst.Name) { [string]$inst.Name } else { (T 'instance') + " $($inst.Index)" }
                Write-Host ("    [{0}] {1} - {2}" -f $inst.Index, $name, (T $state)) -ForegroundColor $color
            }
        }
    } else {
        Write-Host "  v$scriptVer | MuMu $muVer$installTag" -ForegroundColor DarkGray
    }
}

function Show-UpdateJournal {
    # Viewer for update-journal.log (written by [U] and bootstrap-update.ps1).
    # -Mode (1/2/3/4) makes the selection scriptable and testable; without it
    # the mode is asked interactively.
    param([string]$Mode = '')
    $file = $script:JournalFile
    Write-Host ''
    if (-not ($file -and (Test-Path -LiteralPath $file -PathType Leaf))) {
        Write-Host (T '  Update journal is empty - no updates have been performed yet.') -ForegroundColor Yellow
        Write-Host ((T '  Expected file: {0}') -f $file) -ForegroundColor DarkGray
        return
    }
    $lines = @(Get-Content -LiteralPath $file -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
    if ($lines.Count -eq 0) {
        Write-Host (T '  Update journal is empty.') -ForegroundColor Yellow
        return
    }

    if (-not $Mode) {
        Write-Host (T '  [1] Last 20 events (default)') -ForegroundColor White
        Write-Host (T '  [2] Full journal') -ForegroundColor White
        Write-Host (T '  [3] Errors and partial failures only') -ForegroundColor White
        Write-Host (T '  [4] Open journal file in notepad') -ForegroundColor White
        Write-Host (T '  [5] Export journal (MD / CSV / JSON)') -ForegroundColor White
        Write-Host (T '  [0] Cancel') -ForegroundColor Yellow
        $Mode = Read-Host (T 'Select')
    }
    $mode = $Mode
    if ($mode -eq '0' -or $mode -eq '') { return }

    if ($mode -eq '4') {
        try { Start-Process notepad.exe $file } catch { Write-Host ((T '  Cannot open notepad: {0}') -f $_.Exception.Message) -ForegroundColor Red }
        return
    }

    if ($mode -eq '5') {
        $err = Export-UpdateJournal
        if ($err) { Write-Host (T $err) -ForegroundColor Red }
        return
    }

    $selected = switch ($mode) {
        '2' { $lines }
        '3' { @($lines | Where-Object { (($_ -split "`t")[2]) -match 'fail|error' }) }
        default { @($lines | Select-Object -Last 20) }
    }
    if ($selected.Count -eq 0) {
        if ($mode -eq '3') {
            Write-Host ((T '  No errors recorded - all {0} journal events are successes or skips (update-ok / version-fix / updater-refresh / self-apply / update-skipped).') -f $lines.Count) -ForegroundColor Green
        } else {
            Write-Host (T '  No matching entries.') -ForegroundColor Yellow
        }
        return
    }

    Write-Host ''
    Write-Host ((T '  === Update journal ({0} of {1} events) ===') -f $selected.Count, $lines.Count) -ForegroundColor Cyan
    # Consecutive events sharing timestamp+actor come from one run (e.g.
    # update-ok + updater-refresh written back to back): only the first
    # prints the timestamp/actor; the rest render as a tree continuation.
    $prevRunKey = ''
    foreach ($raw in $selected) {
        $p = $raw -split "`t", 6
        if ($p.Count -lt 6) { Write-Host "  $raw" -ForegroundColor White; continue }
        $color = switch -Regex ($p[2]) {
            'fail|error' { 'Red' }
            'skipped' { 'Yellow' }
            'ok|fix|apply' { 'Green' }
            'start' { 'Cyan' }
            default { 'White' }
        }
        $info = @()
        $arrow = Get-JournalArrow -From $p[3] -To $p[4]
        if ($arrow) { $info += $arrow }
        if ($p[5]) { $info += $p[5] }
        $runKey = "$($p[0])|$($p[1])"
        $sameRun = ($runKey -eq $prevRunKey)
        $prevRunKey = $runKey
        if ($sameRun) {
            # ASCII continuation marker: box-drawing glyphs are not in OEM
            # codepages (cp866 etc.) and would render as garbage in the menu.
            Write-Host ("  {0}  {1,-9} {2,-12} {3}" -f (' ' * 19), '', ('- ' + $p[2]), ($info -join ' | ')) -ForegroundColor $color
        } else {
            Write-Host ("  {0}  {1,-9} {2,-12} {3}" -f $p[0], $p[1], $p[2], ($info -join ' | ')) -ForegroundColor $color
        }
    }
    Write-Host ((T '  file: {0}') -f $file) -ForegroundColor DarkGray
}

# ── Journal export (issue #23) ────────────────────────────────────────
# Pure converters first - the file writing is deliberately separated so
# golden tests can assert the exact output without touching the disk.

function ConvertTo-JournalMarkdown {
    # Issue-ready Markdown table (same structure the [J] viewer prints).
    # Pipes inside cells are escaped; a missing field renders empty.
    param([string[]]$Lines)
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add('# Update journal')
    $out.Add('')
    $out.Add('| Timestamp | Actor | Event | From | To | Detail |')
    $out.Add('|---|---|---|---|---|---|')
    foreach ($raw in $Lines) {
        $p = $raw -split "`t", 6
        while ($p.Count -lt 6) { $p += '' }
        $cells = foreach ($c in $p[0..5]) { ($c -replace '\|', '\|').Trim() }
        $out.Add('| ' + ($cells -join ' | ') + ' |')
    }
    return $out
}

function ConvertTo-JournalCsv {
    # RFC-4180-style CSV with header. Cells containing quote, comma or a
    # newline are wrapped in quotes with inner quotes doubled (the source
    # format is tab-separated, so commas are common in the detail column).
    param([string[]]$Lines)
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add('timestamp,actor,event,from,to,detail')
    foreach ($raw in $Lines) {
        $p = $raw -split "`t", 6
        while ($p.Count -lt 6) { $p += '' }
        $cells = foreach ($c in $p[0..5]) {
            $c = $c.Trim()
            if ($c -match '[",\r\n]') { '"' + ($c -replace '"', '""') + '"' } else { $c }
        }
        $out.Add(($cells -join ','))
    }
    return $out
}

function ConvertTo-JournalJson {
    # Full-fidelity JSON export for automation: a top-level OBJECT wrapping
    # the events array (generator + count + events). Top-level arrays hit
    # inconsistent parse shapes in some PowerShell 5.1 consumers, while an
    # object property is uniform everywhere (PS 5.1/7, jq, Python). Every
    # event field verbatim (no trimming). Compact single line; the content
    # is derived purely from the input lines, so exports are idempotent.
    param([string[]]$Lines)
    $events = New-Object System.Collections.Generic.List[object]
    foreach ($raw in $Lines) {
        $p = $raw -split "`t", 6
        while ($p.Count -lt 6) { $p += '' }
        $events.Add([ordered]@{ timestamp = $p[0]; actor = $p[1]; event = $p[2]; from = $p[3]; to = $p[4]; detail = $p[5] })
    }
    $doc = [ordered]@{
        generator = 'MuMuManager-CLI-Menu update journal'
        count     = $events.Count
        events    = @($events.ToArray())
    }
    return ConvertTo-Json -InputObject $doc -Depth 3 -Compress
}

function Export-UpdateJournal {
    # [J] -> 5 export (issue #23): writes the selected journal events to a
    # UTF-8 BOM file (repo rule from alert #535). Returns '' on success or
    # an error message; prompts for format/range/path interactively unless
    # -Format/-Range/-Path are given (scriptable + testable). -Lines allows
    # exporting an in-memory selection without re-reading the journal.
    # The journal itself is never modified and repeated exports with the
    # same inputs are byte-identical (idempotent).
    param(
        [string]$Format = '',
        [string]$Range = '',
        [string]$Path = '',
        [string[]]$Lines
    )
    try {
        if ($Lines -and $Lines.Count -gt 0) {
            $sel = @($Lines)
        } else {
            $file = $script:JournalFile
            if (-not ($file -and (Test-Path -LiteralPath $file -PathType Leaf))) { return (T 'journal file not found') }
            $all = @(Get-Content -LiteralPath $file -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
            if ($all.Count -eq 0) { return (T 'journal is empty') }
            if (-not $Range) {
                Write-Host '  Range:' -ForegroundColor White
                Write-Host '  [1] Last 20 events (default)' -ForegroundColor White
                Write-Host '  [2] Full journal' -ForegroundColor White
                Write-Host '  [3] Errors and partial failures only' -ForegroundColor White
                $Range = Read-Host 'Select'
            }
            $sel = switch ($Range) {
                '2' { $all }
                '3' { @($all | Where-Object { (($_ -split "`t")[2]) -match 'fail|error' }) }
                default { @($all | Select-Object -Last 20) }
            }
            if ($sel.Count -eq 0) { return (T 'nothing to export for this range') }
        }
        if (-not $Format) {
            Write-Host '  Format:' -ForegroundColor White
            Write-Host '  [1] Markdown (ready for issues)' -ForegroundColor White
            Write-Host '  [2] CSV' -ForegroundColor White
            Write-Host '  [3] JSON' -ForegroundColor White
            $Format = Read-Host 'Select'
        }
        $fmtKey = switch -Regex ($Format) {
            '^(1|md|markdown)$' { 'md' }
            '^(2|csv)$' { 'csv' }
            '^(3|json)$' { 'json' }
            default { '' }
        }
        if (-not $fmtKey) { return ((T 'unknown format: {0}') -f $Format) }
        if (-not $Path) {
            $default = Join-Path (Split-Path -Parent $script:JournalFile) ("update-journal-{0}.{1}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $fmtKey)
            $Path = Read-Host ((T '  Output path (Enter = {0})') -f $default)
            if (-not $Path) { $Path = $default }
        }
        $out = switch ($fmtKey) {
            'csv' { ConvertTo-JournalCsv -Lines $sel }
            'json' { ConvertTo-JournalJson -Lines $sel }
            default { ConvertTo-JournalMarkdown -Lines $sel }
        }
        # Normalizer: the MD/CSV converters return lists, JSON returns a
        # single string - @() makes one [string[]] for either shape.
        $linesToWrite = [string[]]@($out | ForEach-Object { [string]$_ })
        # Explicit BOM: both PS 5.1 and pwsh 7 honor this encoding object.
        [System.IO.File]::WriteAllLines($Path, $linesToWrite, (New-Object System.Text.UTF8Encoding($true)))
        Write-Host ((T '  Exported {0} event(s) -> {1}') -f $sel.Count, $Path) -ForegroundColor Green
        return ''
    } catch {
        return ((T 'export failed: {0}') -f $_.Exception.Message)
    }
}

# ── Problem diagnostics (read-only, local-only) ──────────────────────
# One screen that answers "is anything wrong with this install?" without
# touching state and without network calls (the [F] integrity check owns
# the online comparison). Collects findings from the install layout, the
# version marker vs the script's own $scriptVer (the v1.20.5 wedge class),
# the update lock, pending .new/.old files and the journal's health.

function Find-AdbPort {
    # Resolve the live adb endpoint for one instance instead of trusting the
    # adb_port the manager reports: a crashed, cloned or imported VM can leave
    # that value stale, and the bridge may sit elsewhere in MuMu's
    # 16384+32*n block. Candidates are probed by TCP only (no child process,
    # no adb server start) - the caller still confirms the device with adb.
    # Returns @{ HostIp; Port; Source } where Source is reported|scanned|none.
    param(
        [string]$HostIp = '',
        [string]$ReportedPort = '',
        [int]$Index = -1,
        [int[]]$ProbePorts = @()
    )
    if (-not $HostIp) { $HostIp = [System.Net.IPAddress]::Loopback.ToString() }
    function Test-TcpOpen {
        param([string]$H, [int]$P)
        if ($P -le 0 -or $P -gt 65535) { return $false }
        $client = $null
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $ar = $client.BeginConnect($H, $P, $null, $null)
            if (-not $ar.AsyncWaitHandle.WaitOne(200)) { return $false }
            $client.EndConnect($ar)
            return $true
        } catch { return $false } finally { if ($client) { $client.Close() } }
    }
    $candidates = New-Object System.Collections.Generic.List[int]
    if ($ReportedPort -match '^\d+$') { $candidates.Add([int]$ReportedPort) }
    foreach ($p in $ProbePorts) { if ([int]$p -gt 0) { $candidates.Add([int]$p) } }
    $start = if ($Index -ge 0) { 16384 + 32 * $Index } else { 16384 }
    for ($i = 0; $i -lt 6; $i++) { $candidates.Add($start + 32 * $i) }
    $seen = @{}
    foreach ($cand in $candidates) {
        if ($seen.ContainsKey($cand)) { continue }
        $seen[$cand] = $true
        if (-not (Test-TcpOpen -H $HostIp -P $cand)) { continue }
        $isReported = ($ReportedPort -match '^\d+$' -and [int]$ReportedPort -eq $cand)
        return @{ HostIp = $HostIp; Port = $cand; Source = $(if ($isReported) { 'reported' } else { 'scanned' }) }
    }
    return @{ HostIp = $HostIp; Port = 0; Source = 'none' }
}
function Invoke-MumuManagerProbe {
    # One MuMuManager info query, parsed into testable data (issue #32).
    # $MumuPathOverride is for tests (stub binary); production passes the
    # auto-detected $MumuPath via -TargetPath. Returns a hashtable:
    # found, instances, running, adbReady, error, rawFirstLine.
    # v1.22.5: every external call (info, adb) runs with a kill-on-timeout
    # wrapper - a hung MuMu RPC or cold adb daemon must never freeze the menu.
    param(
        [string]$MumuPathOverride = '',
        [string]$TargetPath = '',
        [string]$AdbPathOverride = ''
    )
    function Invoke-Quick {
        # Non-blocking external call with a hard timeout; kill on overrun.
        # All production arguments are space-free, so a single argument string
        # is safe (PS 5.1 has no array Arguments overload without quoting pain).
        param([string]$Exe, [string]$ArgumentString, [int]$TimeoutMs = 10000)
        try {
            $psi = [System.Diagnostics.ProcessStartInfo]::new()
            # .cmd/.bat launch: CreateProcess needs cmd.exe in front of batch files
            if ($Exe -match '\.(cmd|bat)$') {
                $psi.FileName = $env:ComSpec
                $psi.Arguments = "/c `"$Exe`" $ArgumentString"
            } else {
                $psi.FileName = $Exe
                $psi.Arguments = $ArgumentString
            }
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit($TimeoutMs)) {
                try { $p.Kill() } catch { Write-Debug "quick-exec kill failed: $($_.Exception.Message)" }
                return $null
            }
            $o = ''; $e = ''
            try { $o = $outTask.Result } catch { Write-Debug "quick-exec stdout read failed: $($_.Exception.Message)" }
            try { $e = $errTask.Result } catch { Write-Debug "quick-exec stderr read failed: $($_.Exception.Message)" }
            return ($o + $e)
        } catch {
            Write-Debug "quick-exec failed: $($_.Exception.Message)"
            return $null
        }
    }
    $r = @{ found = $false; instances = -1; running = -1; adbReady = $false; adbState = ''; adbPort = 0; adbPortSource = ''; error = ''; rawFirstLine = ''; adbExeUsed = '' }
    $exe = if ($MumuPathOverride) { $MumuPathOverride } else { $TargetPath }
    if (-not ($exe -and (Test-Path -LiteralPath $exe -PathType Leaf))) { $r.error = 'not found'; return $r }
    $r.found = $true
    $raw = $null
    try { $raw = Invoke-Quick -Exe $exe -ArgumentString 'info -v all' -TimeoutMs 10000 } catch { $r.error = $_.Exception.Message; return $r }
    if ($null -eq $raw) { $r.error = 'info query timed out (10s)'; return $r }
    $outLines = @($raw | Where-Object { $_ -and $_.ToString().Trim() })
    if ($outLines.Count -gt 0) { $r.rawFirstLine = $outLines[0].ToString().Trim() }
    if ($outLines.Count -eq 0) { $r.error = 'no output'; return $r }
    $info = $null
    # Join before parsing: MuMuManager emits pretty-printed multi-line JSON.
    # PS 5.1's pipeline ConvertFrom-Json concatenates input lines, but pwsh 7
    # parses each pipeline item separately (every line alone is invalid JSON).
    try { $info = ($outLines -join "`n") | ConvertFrom-Json } catch { $r.error = 'output is not JSON'; return $r }
    $total = 0; $running = 0; $adb = $false; $adbState = ''
    foreach ($key in $info.PSObject.Properties.Name) {
        $inst = $info.$key
        if ($null -eq $inst -or -not $inst.PSObject.Properties['player_state']) { continue }
        $total++
        $st = "$($inst.player_state)"
        if ($st -notmatch 'stopped|shutting') {
            $running++
            $av = if ($inst.PSObject.Properties['adb_version']) { "$($inst.adb_version)" } else { '' }
            if ($av -and $av.Trim() -and $av -ne '0') {
                # The instance itself reports adb_version, so its bridge is up.
                # $adbState has to move with $adb: adbReady is derived from the
                # state, and leaving it '' here claimed "ADB bridge NOT ready"
                # for a healthy emulator in [1] and [DIAG].
                $adb = $true
                $adbState = 'ready'
            } else {
                # v1.21.8 fix: some MuMu builds never report adb_version, which
                # made the readiness flag a permanent false positive. Ask ADB
                # itself, per instance, via its adb_port (local socket only).
                $reportedPort = if ($inst.PSObject.Properties['adb_port']) { "$($inst.adb_port)" } else { '' }
                $instIndex = if ("$key" -match '^\d+$') { [int]$key } else { -1 }
                # Auto-detect the live port: after a crash or a clone/import the
                # reported adb_port can be stale. Find-AdbPort probes TCP, so a
                # detected port is one that is actually listening; when nothing
                # answers, keep the reported value for the adb attempt below.
                $adbEndpoint = Find-AdbPort -ReportedPort $reportedPort -Index $instIndex
                $port = if ($adbEndpoint.Port -gt 0) { "$($adbEndpoint.Port)" } elseif ($reportedPort -and $reportedPort -ne '0') { $reportedPort } else { '' }
                if ($port) {
                    $r.adbPort = [int]$port
                    $r.adbPortSource = $adbEndpoint.Source
                    # adb.exe candidates: next to MuMuManager itself (nx_main layout,
                    # caught live in v1.22.5), the classic shell\ subfolder above it,
                    # then PATH. Derive from -TargetPath or -MumuPathOverride (tests).
                    $exeForDir = if ($TargetPath) { $TargetPath } elseif ($MumuPathOverride) { $MumuPathOverride } else { '' }
                    $adbDir = if ($exeForDir) { Split-Path -Parent $exeForDir } else { '' }
                    $adbSide = if ($adbDir) { Join-Path $adbDir 'adb.exe' } else { '' }
                    $adbSideCmd = if ($adbDir) { Join-Path $adbDir 'adb.cmd' } else { '' }
                    $shellAdb = if ($adbDir) { Join-Path (Split-Path -Parent $adbDir) 'shell\adb.exe' } else { '' }
                    $shellAdbCmd = if ($adbDir) { Join-Path (Split-Path -Parent $adbDir) 'shell\adb.cmd' } else { '' }
                    $adbExe = $AdbPathOverride
                    if (-not $adbExe) {
                        foreach ($cand in @($adbSide, $adbSideCmd, $shellAdb, $shellAdbCmd, 'adb.exe')) {
                            $found = $false
                            if ($cand -and (Test-Path -LiteralPath $cand -PathType Leaf)) { $found = $true }
                            elseif ($cand -and (Get-Command $cand -ErrorAction SilentlyContinue)) { $found = $true }
                            if ($found) { $adbExe = $cand; break }
                        }
                    }
                    $r.adbExeUsed = "$adbExe"
                    $adbState = 'offline'
                    if ($adbExe) {
                        # v1.22.5: MuMu's bridge listens but adb does NOT attach to it
                        # automatically - plain `adb devices` stays empty (caught live:
                        # "ADB bridge not ready" forever on a healthy emulator).
                        # Explicit `adb connect` fixes that; it is idempotent.
                        # Second live finding: with a COLD adb server the in-band
                        # daemon start can block for a long time and freeze the menu
                        # - so every adb call runs through the kill-on-timeout wrapper.
                        $null = Invoke-Quick -Exe $adbExe -ArgumentString "connect 127.0.0.1:$port" -TimeoutMs 5000 # DevSkim: ignore DS162092 - emulator ADB bridge on loopback is the product's core transport
                        $connectResult = $LASTEXITCODE
                        foreach ($attempt in 1..2) {
                            $dev = Invoke-Quick -Exe $adbExe -ArgumentString "-s 127.0.0.1:$port devices" -TimeoutMs 5000 # DevSkim: ignore DS162092 - emulator ADB bridge on loopback
                            $dev = "$dev"
                            if ($dev -match "127\.0\.0\.1:$port\s+device") { $adb = $true; $adbState = 'ready'; break }
                            if ($dev -match "127\.0\.0\.1:$port\s+(offline|unauthorized)") { $adbState = 'offline'; break }
                            if ($attempt -eq 1) {
                                # still not attached: try connect once more (cold adb
                                # daemon sometimes drops the first attempt), then recheck
                                $null = Invoke-Quick -Exe $adbExe -ArgumentString "connect 127.0.0.1:$port" -TimeoutMs 5000 # DevSkim: ignore DS162092 - emulator ADB bridge on loopback is the product's core transport
                                $connectResult = $LASTEXITCODE
                                Start-Sleep -Milliseconds 800
                            }
                        }
                        if ($adbState -eq 'offline' -and $connectResult -eq 1) {
                            $adbState = 'refused'
                        }
                    }
                }
            }
        }
    }
    $r.instances = $total
    $r.running = $running
    $r.adbReady = ($adb -or $adbState -eq 'ready')
    $r.adbState = $adbState
    return $r
}

function Get-AuthenticodeSignerName {
    # Short signer identity of a signed binary: the CN= value without the
    # prefix and quotes ('CN="NetEase (Hangzhou) Network Co., Ltd"' ->
    # 'NetEase (Hangzhou) Network Co., Ltd'). Read-only and fully local -
    # Authenticode validation never touches the network. Returns '' for an
    # unsigned file and 'signature unavailable' when the check itself
    # failed, so callers can degrade honestly instead of guessing.
    param([string]$Path)
    if (-not ($Path -and (Test-Path -LiteralPath $Path -PathType Leaf))) { return '' }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $Path
        if (-not $sig -or $sig.Status -eq 'NotSigned') { return 'unsigned' }
        if ($sig.Status -ne 'Valid') { return "invalid signature ($($sig.Status))" }
        $cn = [regex]::Match($sig.SignerCertificate.Subject, '^CN=(?:"([^"]*)"|([^,]*))')
        if ($cn.Groups[1].Success) { return $cn.Groups[1].Value }
        return $cn.Groups[2].Value.Trim()
    } catch {
        Write-Debug "signature check failed for ${Path}: $($_.Exception.Message)"
        return 'signature unavailable'
    }
}

function Get-MuMuInstallDrift {
    # Cross-install drift report for [DIAG] (read-only, local-only).
    # With [IN] the menu can drive any of several side-by-side installs,
    # and they are NOT interchangeable: this machine carries a domestic
    # (NetEase Hangzhou) and a global (Netease Interactive Entertainment
    # Pte. Ltd., Singapore) build with different updater binaries. What
    # the report flags:
    #   - every NON-active install, with its running instance count,
    #     updater build date and (with -CheckSignatures) its signer -
    #     so a second copy is never invisible;
    #   - a WARNING when a running Android instance belongs to ANOTHER
    #     install while this menu drives an idle one - commands would
    #     hit the wrong copy (seen live: menu on Netease\MuMuPlayer with
    #     0 running, emulator alive under Netease1\MuMu);
    #   - an INFO when installs carry builds signed by different
    #     certificates - expected for domestic vs global distributions,
    #     worth seeing, not a problem;
    #   - a WARNING when an updater binary is not validly signed
    #     (only with -CheckSignatures - the startup path must stay fast).
    # Pure with respect to its inputs: -Installs and -StateProbe are the
    # test seams, -CheckSignatures/-QueryVersion gate the slow probes.
    # Returns [pscustomobject]@{ Installs; Findings } - the findings feed
    # Get-ProblemFindings via -DriftFindings, the details feed the render.
    param(
        [string]$ActiveManager = '',
        [object[]]$Installs = @(),
        [scriptblock]$StateProbe,
        [switch]$CheckSignatures,
        [switch]$QueryVersion
    )
    if ($Installs -and $Installs.Count) {
        $list = @($Installs)
    } else {
        # Session cache: the startup resolve already enumerated installs,
        # [DIAG] and the auto-diag reuse it instead of re-scanning disks.
        $cache = Get-Variable -Name 'MuMuInstallsCache' -Scope Script -ErrorAction SilentlyContinue
        if ($cache -and $cache.Value) { $list = @($cache.Value) }
        else {
            $list = @(Get-MuMuInstalls -QueryVersion:$QueryVersion)
            $script:MuMuInstallsCache = $list
        }
    }
    $defaultProbe = {
        param([string]$ManagerExe)
        try {
            $j = & $ManagerExe info -v all 2>$null | ConvertFrom-Json
            $total = 0; $running = 0
            foreach ($k in $j.PSObject.Properties.Name) {
                $total++
                if ($j.$k.is_android_started) { $running++ }
            }
            return @{ Total = $total; Running = $running }
        } catch { return @{ Total = -1; Running = -1 } }
    }
    $probe = if ($StateProbe) { $StateProbe } else { $defaultProbe }
    $details = New-Object 'System.Collections.Generic.List[object]'
    foreach ($inst in $list) {
        $label = Get-MuMuInstallLabel -ManagerPath $inst.Manager
        $state = @{ Total = -1; Running = -1 }
        if ($list.Count -ge 2) {
            try { $state = & $probe $inst.Manager } catch { $state = @{ Total = -1; Running = -1 } }
        }
        $verTxt = [string]$inst.Product
        # The session cache was built without version queries; fill the
        # requested ones in on demand instead of re-scanning the disks.
        if ($QueryVersion -and -not $verTxt) {
            try {
                $vj = & $inst.Manager version 2>$null | ConvertFrom-Json
                if ($vj.version) { $verTxt = [string]$vj.version }
            } catch { Write-Debug "version query failed for $($inst.Manager)" }
        }
        $signer = $inst.Signer
        if ($CheckSignatures -and -not $signer) {
            $updater = Join-Path $inst.Root 'MuMuNxUpdater.exe'
            $signer = Get-AuthenticodeSignerName -Path $updater
        }
        $details.Add([pscustomobject]@{
            Label = $label; Root = $inst.Root; Manager = $inst.Manager
            Product = $verTxt; BuildDate = [string]$inst.BuildDate
            Signer = [string]$signer
            Total = [int]$state.Total; Running = [int]$state.Running
            IsActive = ($inst.Manager -eq $ActiveManager)
        })
    }
    $findings = New-Object 'System.Collections.Generic.List[object]'
    $add = { param($sev, $msg) $findings.Add([pscustomobject]@{ severity = $sev; area = 'install'; message = $msg }) }
    if ($details.Count -ge 2) {
        $active = $details | Where-Object { $_.IsActive } | Select-Object -First 1
        foreach ($d in $details) {
            if ($d.IsActive) { continue }
            $stateTxt = if ($d.Total -lt 0) { 'state unknown' } else { "{0}/{1} instance(s) running" -f $d.Running, $d.Total }
            $verTxt2 = if ($d.Product) { " MuMu {0}," -f $d.Product } else { ',' }
            & $add 'info' ("MuMu installation {0} ({1}):{2} {3}, updater build {4}{5}" -f `
                $d.Label, $d.Root, $verTxt2.TrimEnd(','), $stateTxt, $(if ($d.BuildDate) { $d.BuildDate } else { 'unknown' }), $(if ($d.Signer) { ", signer: {0}" -f $d.Signer } else { '' }))
        }
        # The actionable catch: commands go to the ACTIVE install only.
        $activeRunning = if ($active -and $active.Running -ge 0) { $active.Running } else { 0 }
        $busyElsewhere = @($details | Where-Object { -not $_.IsActive -and $_.Running -gt 0 })
        if ($busyElsewhere.Count -and $activeRunning -eq 0) {
            $who = ($busyElsewhere | ForEach-Object { "{0} ({1} running)" -f $_.Label, $_.Running }) -join ', '
            & $add 'warn' ("a running Android instance belongs to another installation ({0}) while this menu drives {1} (0 running) - switch with [IN] to manage it" -f $who, $(if ($active) { $active.Label } else { Get-MuMuInstallLabel -ManagerPath $ActiveManager }))
        }
        # Signer drift: factual, not a defect - domestic vs global builds.
        $signers = @($details | Where-Object { $_.Signer } | Select-Object -ExpandProperty Signer -Unique)
        if ($signers.Count -ge 2) {
            & $add 'info' ("installations carry builds signed by different certificates: {0} vs {1} - expected for domestic vs global distributions" -f $signers[0], $signers[1])
        }
        foreach ($d in $details) {
            if ($d.Signer -and $d.Signer -match '^(unsigned|invalid signature)') {
                & $add 'warn' ("update binary of {0} is not validly signed ({1}) - verify the install" -f $d.Label, $d.Signer)
            }
        }
    }
    # .ToArray() before the hashtable literal: converting a List inside a
    # [pscustomobject]@{} literal throws 'Argument types do not match'.
    return [pscustomobject]@{ Installs = @($details.ToArray()); Findings = @($findings.ToArray()) }
}

function Get-ProblemFindings {
    # Returns an array of finding objects:
    #   severity: 'error' | 'warn' | 'info'   area: install|lock|journal|mumu
    # Pure with respect to its inputs - all paths are parameters, so tests
    # can drive it against fixture directories. Never mutates anything.
    param(
        [string]$ScriptDir,
        [string]$VersionFile,
        [string]$MenuPath,
        [string]$JournalFile,
        [string]$MumuPath,
        [string]$InstalledVersion = '',
        [string]$ScriptVer = '',
        [string]$MinVersion = '4.0.0.3179',
        [object[]]$DriftFindings = @(),
        [object[]]$OrphanDirs = @(),
        [scriptblock]$MumuProbe = { param($exe) Invoke-MumuManagerProbe -TargetPath $exe }
    )
    $findings = New-Object System.Collections.Generic.List[object]
    $add = { param($sev, $area, $msg) $findings.Add([pscustomobject]@{ severity = $sev; area = $area; message = $msg }) }

    # ── Install layout ────────────────────────────────────────────
    if (-not ($ScriptDir -and (Test-Path -LiteralPath $ScriptDir -PathType Container))) {
        & $add 'error' 'install' "install directory not found: $ScriptDir"
        return $findings.ToArray()
    }
    if (-not ($MenuPath -and (Test-Path -LiteralPath $MenuPath -PathType Leaf))) {
        & $add 'error' 'install' "mumu-menu.ps1 missing from the install directory"
    }

    # Version marker vs the script's own $scriptVer - the wedge detector:
    # a marker AHEAD of content means a heal raised .version without the
    # content ever arriving (v1.20.5 bug class); the updater will then say
    # "Up to date" forever.
    $marker = ''
    if (Test-Path -LiteralPath $VersionFile -PathType Leaf) {
        try { $marker = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } catch { Write-Debug "marker read failed: $($_.Exception.Message)" }
    }
    $fileVer = ''
    if ($MenuPath -and (Test-Path -LiteralPath $MenuPath -PathType Leaf)) {
        try {
            # Head bound 400: $scriptVer moved past line 260 (the old bound)
            # when the multi-install block landed, and every healthy install
            # then got a false 'could not read the script version' warning.
            # 400 covers the header plus all top-level state with margin.
            $head = (Get-Content -LiteralPath $MenuPath -TotalCount 400 -Encoding UTF8 -ErrorAction SilentlyContinue) -join "`n"
            if ($head -match "\`$scriptVer\s*=\s*'([\d\.]+)'") { $fileVer = $Matches[1] }
        } catch { Write-Debug "scriptVer read failed: $($_.Exception.Message)" }
    }
    if (-not $marker) {
        & $add 'info' 'install' "no .version marker yet - the install has never recorded an update"
    }
    if ($marker -and $fileVer) {
        $cmp = Compare-ScriptVersion -A $marker -B "v$fileVer"
        if ($cmp -eq 1) {
            & $add 'error' 'install' "marker ($marker) is AHEAD of the installed content ($fileVer) - wedged heal; run bootstrap-update.ps1 to repair"
        } elseif ($cmp -eq -1) {
            & $add 'warn' 'install' "installed content ($fileVer) is newer than the marker ($marker) - an update may have been interrupted"
        }
    } elseif ($marker -and -not $fileVer) {
        & $add 'warn' 'install' "could not read the script version from mumu-menu.ps1"
    }

    # Pending self-apply files and leftovers.
    foreach ($pending in @('mumu-menu.ps1.new', 'bootstrap-update.ps1.new')) {
        if (Test-Path -LiteralPath (Join-Path $ScriptDir $pending) -PathType Leaf) {
            & $add 'info' 'install' "pending $pending will be applied at the next menu start"
        }
    }
    foreach ($oldLeft in @('mumu-menu.ps1.old', 'bootstrap-update.ps1.old')) {
        if (Test-Path -LiteralPath (Join-Path $ScriptDir $oldLeft) -PathType Leaf) {
            & $add 'info' 'install' "$oldLeft leftover from the last self-apply (removed at next startup)"
        }
    }

    # ── Update lock ───────────────────────────────────────────────
    $lockPath = Join-Path $ScriptDir '.update-lock'
    if (Test-Path -LiteralPath $lockPath -PathType Leaf) {
        if (Test-UpdateLockStale -LockPath $lockPath) {
            & $add 'info' 'lock' "stale .update-lock (older than 10 minutes) - it will be broken automatically on the next update"
        } else {
            $owner = ''
            try { $owner = (Get-Content -LiteralPath $lockPath -TotalCount 1 -ErrorAction SilentlyContinue) } catch { $owner = '' }
            & $add 'warn' 'lock' "an update lock is held right now ($owner) - another updater may be running"
        }
    }
    if (Test-Path -LiteralPath "$lockPath.new" -PathType Leaf) {
        & $add 'info' 'lock' ".update-lock.new claim residue - a stale-break was interrupted; harmless, cleaned on the next update"
    }

    # ── Journal health ────────────────────────────────────────────
    if (-not ($JournalFile -and (Test-Path -LiteralPath $JournalFile -PathType Leaf))) {
        & $add 'info' 'journal' "no update journal yet - no updates have been performed"
    } else {
        $size = (Get-Item -LiteralPath $JournalFile).Length
        if ($size -gt 256KB) { & $add 'info' 'journal' "journal is $([math]::Round($size / 1KB, 0)) KB - it will rotate to .old on the next write" }
        if (Test-Path -LiteralPath "$JournalFile.old" -PathType Leaf) {
            & $add 'info' 'journal' "rotated journal present: update-journal.log.old"
        }
        $lines = @(Get-Content -LiteralPath $JournalFile -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
        # Fail classification: a fail event superseded by a later success
        # (update-ok / self-apply / zip-verify-ok) is history, not an open
        # problem - it gets an explanatory info instead of an actionable
        # warning. Only fails with no later success stay warnings.
        $bad = 0; $skips = 0
        $failAt = @(); $successAt = @()
        $idx = -1
        foreach ($raw in $lines) {
            $idx++
            $p = $raw -split "`t", 6
            if (($p.Count -lt 6) -or ($p[0] -notmatch '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$')) { $bad++; continue }
            if ($p[2] -match 'fail|error') { $failAt += $idx }
            elseif ($p[2] -eq 'update-skipped') { $skips++ }
            elseif ($p[2] -in @('update-ok', 'self-apply', 'zip-verify-ok')) { $successAt += $idx }
        }
        if ($bad -gt 0) { & $add 'warn' 'journal' "$bad malformed journal line(s) - written by an older version or corrupted" }
        $lastSuccessAt = if ($successAt.Count) { $successAt[-1] } else { -1 }
        $staleFails = @($failAt | Where-Object { $_ -lt $lastSuccessAt }).Count
        $freshFails = $failAt.Count - $staleFails
        if ($freshFails -gt 0) { & $add 'warn' 'journal' "$freshFails failed update event(s) recorded - review with [J] -> 3" }
        if ($staleFails -gt 0) {
            $sup = ($lines[$lastSuccessAt] -split "`t", 6)
            $supDesc = ("{0} {1} -> {2}" -f $sup[2], $sup[3], $sup[4]).Trim()
            & $add 'info' 'journal' "$staleFails failed update event(s) are stale - superseded by a later success ($supDesc) - historical only, see [J] -> 3"
        }
        if ($skips -gt 0) { & $add 'info' 'journal' "$skips update-skipped event(s) - concurrent update attempts that were correctly refused" }
    }

    # ── MuMu environment ──────────────────────────────────────────
    if (-not ($MumuPath -and (Test-Path -LiteralPath $MumuPath -PathType Leaf))) {
        & $add 'error' 'mumu' "MuMuManager.exe not found - emulator functions will not work"
    } else {
        if ($InstalledVersion) {
            try {
                if ([version]$InstalledVersion -lt [version]$MinVersion) {
                    & $add 'warn' 'mumu' "MuMu version $InstalledVersion is below the minimum $MinVersion - some commands may fail"
                }
            } catch { & $add 'warn' 'mumu' "could not parse MuMu version '$InstalledVersion'" }
        }
        # Emulator section (issue #32): one info query - instance count,
        # running state, ADB-bridge readiness. Quiet degradation: a failed
        # probe warns but never breaks the diagnostics.
        try {
            $probe = & $MumuProbe $MumuPath
            if (-not $probe.found) {
                & $add 'error' 'mumu' "MuMuManager.exe not found - emulator functions will not work"
            } elseif ($probe.error) {
                & $add 'warn' 'mumu' "MuMuManager did not answer cleanly ($($probe.error))$(if ($probe.rawFirstLine) { ": $($probe.rawFirstLine)" })"
            } else {
                if ($probe.instances -eq 0) {
                    & $add 'info' 'emulator' "no emulator instances - create one with menu [5]"
                } elseif ($probe.running -eq 0) {
                    & $add 'info' 'emulator' "$($probe.instances) instance(s) present, none running - launch with menu [2]"
                } else {
                    $adbNote = if ($probe.adbReady) { ', ADB bridge ready' } else { ', ADB bridge NOT ready (' + $probe.adbState + ')' }
                    & $add 'info' 'emulator' "$($probe.running) of $($probe.instances) instance(s) running$adbNote"
                    if ($probe.adbState -eq 'refused') {
                        & $add 'warn' 'emulator' "ADB bridge refused the connect on port $($probe.adbPort) - the guest loopback is refusing it; run [MN] and check the forwarded ports, or restart the emulator (in-emulator adb commands will fail until the bridge accepts)"
                    } elseif (-not $probe.adbReady) {
                        & $add 'warn' 'emulator' "ADB bridge not ready on the running instance - wait a moment or restart it; in-emulator commands (curl, adb shell) will fail until then"
                    }
                }
            }
        } catch {
            & $add 'warn' 'mumu' "emulator probe failed: $($_.Exception.Message)"
        }
    }

    # ── Disk space ────────────────────────────────────────────────
    try {
        $drive = (Get-Item $ScriptDir).PSDrive
        if ($drive -and $drive.Free -and $drive.Free -lt 100MB) {
            & $add 'warn' 'install' "low disk space on $($drive.Name): ($([math]::Round($drive.Free / 1MB, 0)) MB free) - updates and backups may fail"
        }
    } catch { Write-Debug "disk check failed: $($_.Exception.Message)" }

    # ── vms folders the manager does not use (precomputed) ────────
    # Get-MuMuOrphanInstanceDirs does the disk walk; here the entries only
    # become info findings: dead weight, not a malfunction. The startup
    # auto-diag never passes -OrphanDirs, so this costs nothing there.
    foreach ($od in $OrphanDirs) {
        if (-not ($od -and $od.Name)) { continue }
        $why = switch ([string]$od.Status) {
            'stale'  { "old-version leftover of live index $($od.Index)" }
            'orphan' { "index $($od.Index) is not known to the manager" }
            default  { 'unrecognized folder name' }
        }
        & $add 'info' 'mumu' ("vms folder {0} is not used by the active install ({1} MB, {2})" -f $od.Name, $od.SizeMB, $why)
    }

    # ── Multi-install drift (precomputed by Get-MuMuInstallDrift) ──
    foreach ($df in $DriftFindings) {
        if ($df -and $df.severity -and $df.message) { $findings.Add($df) }
    }

    return $findings.ToArray()
}

# The shipped file set: what update deploys, what a backup holds, what a
# rollback restores. One literal, so the three can never drift apart.
# $script: scope - the helpers read it after dot-sourcing.
$script:BackupFileSet = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')

function Get-BackupFolders {
    # Lists rollback candidates: backup\YYYYMMDD_HHMMSS directories, newest
    # first, with size and completeness (issue #27). Read-only.
    param([string]$InstallDir)
    $backupRoot = Join-Path $InstallDir 'backup'
    if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) { return @() }
    $result = @()
    $dirs = @(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{8}_\d{6}$' } | Sort-Object Name -Descending)
    foreach ($d in $dirs) {
        $sizeBytes = (Get-ChildItem -LiteralPath $d.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        if (-not $sizeBytes) { $sizeBytes = 0 }
        $result += [pscustomobject]@{
            Path      = $d.FullName
            Name      = $d.Name
            LastWrite = $d.LastWriteTime
            SizeMB    = [Math]::Round($sizeBytes / 1MB, 1)
            Files     = @(Get-ChildItem -LiteralPath $d.FullName -File -ErrorAction SilentlyContinue).Count
            HasMenu   = (Test-Path -LiteralPath (Join-Path $d.FullName 'mumu-menu.ps1') -PathType Leaf)
        }
    }
    return $result
}

function Build-RollbackPlan {
    # Pure decision logic for [RB]: validates a backup folder and returns the
    # restore plan. The marker is earned from the restored content's own
    # $scriptVer - backups contain no .version (bootstrap copies only files),
    # and the guard principle of v1.20.5 says: never write a version the
    # content does not claim.
    param(
        [Parameter(Mandatory = $true)] [string]$BackupDir,
        [Parameter(Mandatory = $true)] [string]$InstallDir
    )
    $FileSet = $script:BackupFileSet
    $r = @{ Ok = $false; Reason = ''; Files = @(); MarkerTo = ''; MarkerWrite = $false }
    if (-not ($BackupDir -and (Test-Path -LiteralPath $BackupDir -PathType Container))) { $r.Reason = "backup folder not found: $BackupDir"; return $r }
    $missing = @()
    foreach ($f in $FileSet) { if (-not (Test-Path -LiteralPath (Join-Path $BackupDir $f) -PathType Leaf)) { $missing += $f } }
    if ($missing.Count -gt 0) { $r.Reason = "backup is incomplete - missing: $($missing -join ', ')"; return $r }
    $r.Files = $FileSet
    $menuText = ''
    try { $menuText = [System.IO.File]::ReadAllText((Join-Path $BackupDir 'mumu-menu.ps1')) } catch { $r.Reason = "cannot read the backed-up mumu-menu.ps1: $($_.Exception.Message)"; return $r }
    $ver = ''
    foreach ($line in ($menuText -split "`n" | Select-Object -First 320)) {
        if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $ver = $Matches[1]; break }
    }
    if ($ver) { $r.MarkerTo = "v$ver"; $r.MarkerWrite = $true }
    $r.Ok = $true
    return $r
}

function Invoke-Rollback {
    # Restores the file set from a backup folder and re-aligns the marker
    # from the restored content's own $scriptVer. Journals 'rollback'
    # (from = marker before, to = marker after); 'rollback-fail' on errors.
    param(
        [Parameter(Mandatory = $true)] [string]$BackupDir,
        [Parameter(Mandatory = $true)] [string]$InstallDir,
        [string]$VersionFile = ''
    )
    $FileSet = $script:BackupFileSet
    if (-not $VersionFile) { $VersionFile = Join-Path $InstallDir '.version' }
    $markerBefore = ''
    try { if (Test-Path -LiteralPath $VersionFile -PathType Leaf) { $markerBefore = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } } catch { Write-Debug "marker read failed: $($_.Exception.Message)" }
    $restored = 0
    foreach ($f in $FileSet) {
        try {
            Copy-Item -LiteralPath (Join-Path $BackupDir $f) -Destination (Join-Path $InstallDir $f) -Force -ErrorAction Stop
            $restored++
        } catch {
            Write-Host "  Failed to restore ${f}: $($_.Exception.Message)" -ForegroundColor Red
        }
    }
    if ($restored -lt $FileSet.Count) {
        Write-UpdateJournal -EventType 'rollback-fail' -From $markerBefore -To '' -Detail "restored $restored of $($FileSet.Count) file(s) from $(Split-Path -Leaf $BackupDir)"
        return $false
    }
    # Re-align the marker from the restored content's own claim (never guess).
    $markerTo = $markerBefore
    $ver = ''
    try {
        $menuText = [System.IO.File]::ReadAllText((Join-Path $InstallDir 'mumu-menu.ps1'))
        foreach ($line in ($menuText -split "`n" | Select-Object -First 320)) {
            if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $ver = $Matches[1]; break }
        }
    } catch { Write-Debug "restored menu read failed: $($_.Exception.Message)" }
    if ($ver) {
        $markerTo = "v$ver"
        try { [System.IO.File]::WriteAllText($VersionFile, $markerTo, (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "marker write failed: $($_.Exception.Message)" }
    }
    Write-UpdateJournal -EventType 'rollback' -From $markerBefore -To $markerTo -Detail "restored $($FileSet.Count) file(s) from $(Split-Path -Leaf $BackupDir)"
    return $true
}

function Invoke-RollbackLatest {
    # Non-interactive rollback to the newest backup snapshot. Returns $true on
    # success. Used by the -Rollback switch and by automation.
    param([string]$InstallDir = $ScriptDir, [string]$VersionFile = '')
    $backups = @(Get-BackupFolders -InstallDir $InstallDir)
    if ($backups.Count -eq 0) { return $false }
    return (Invoke-Rollback -BackupDir $backups[0].Path -InstallDir $InstallDir -VersionFile $VersionFile)
}

function Test-PostUpdateIntegrity {
    # Post-update integrity check (issue #27 follow-up): verifies that the
    # deployed file set is present and that the .version marker agrees with
    # the $scriptVer the restored mumu-menu.ps1 actually claims. Returns a
    # result object; journals 'integrity-ok' / 'integrity-fail'.
    param(
        [Parameter(Mandatory = $true)] [string]$InstallDir,
        [string]$VersionFile = ''
    )
    if (-not $VersionFile) { $VersionFile = Join-Path $InstallDir '.version' }
    $fileSet = $script:BackupFileSet
    $missing = @()
    foreach ($f in $fileSet) { if (-not (Test-Path -LiteralPath (Join-Path $InstallDir $f) -PathType Leaf)) { $missing += $f } }
    $markerActual = ''
    if (Test-Path -LiteralPath $VersionFile -PathType Leaf) { try { $markerActual = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } catch { Write-Debug "marker read failed: $($_.Exception.Message)" } }
    $claimed = ''
    # After an update the new script is staged as mumu-menu.ps1.new (the
    # running file cannot be overwritten); prefer it for the version claim.
    $menuPath = Join-Path $InstallDir 'mumu-menu.ps1'
    $newPath = Join-Path $InstallDir 'mumu-menu.ps1.new'
    if (Test-Path -LiteralPath $newPath -PathType Leaf) { $menuPath = $newPath }
    if (Test-Path -LiteralPath $menuPath -PathType Leaf) {
        try {
            $txt = [System.IO.File]::ReadAllText($menuPath)
            foreach ($line in ($txt -split "`n" | Select-Object -First 320)) {
                if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $claimed = $Matches[1]; break }
            }
        } catch { Write-Debug "menu read failed: $($_.Exception.Message)" }
    }
    $markerExpected = if ($claimed) { "v$claimed" } else { '' }
    $markerOk = ($markerActual -ne '') -and ($markerExpected -ne '') -and ($markerActual -eq $markerExpected)
    $ok = ($missing.Count -eq 0) -and $markerOk
    $detail = if ($ok) { "all $($fileSet.Count) files present; marker $markerActual matches content" } else { $parts = @(); if ($missing.Count -gt 0) { $parts += "missing: $($missing -join ', ')" }; if (-not (Test-Path -LiteralPath $VersionFile -PathType Leaf)) { $parts += '.version missing' } elseif (-not $markerOk) { $parts += "marker mismatch (actual='$markerActual', expected='$markerExpected')" }; ($parts -join '; ') }
    return [pscustomobject]@{
        Ok             = $ok
        Missing        = $missing
        MarkerOk       = $markerOk
        MarkerExpected = $markerExpected
        MarkerActual   = $markerActual
        Detail         = $detail
    }
}

function Invoke-AutoRollbackOnIntegrityFailure {
    # Auto-rollback triggered by a failed post-update integrity check.
    # Safety gate: never touch a healthy install - the check must have
    # failed (and fail again on re-check) before any file is restored.
    param(
        [Parameter(Mandatory = $true)] [string]$InstallDir,
        [string]$VersionFile = '',
        $IntegrityResult
    )
    if (-not $VersionFile) { $VersionFile = Join-Path $InstallDir '.version' }
    $ic = if ($IntegrityResult) { $IntegrityResult } else { Test-PostUpdateIntegrity -InstallDir $InstallDir -VersionFile $VersionFile }
    if ($ic.Ok) {
        return [pscustomobject]@{ RolledBack = $false; Reason = 'healthy' }
    }
    $backups = @(Get-BackupFolders -InstallDir $InstallDir)
    if ($backups.Count -eq 0) {
        Write-UpdateJournal -EventType 'auto-rollback-skipped' -From $ic.MarkerActual -To '' -Detail "no backup available; integrity failed: $($ic.Detail)"
        return [pscustomobject]@{ RolledBack = $false; Reason = 'no-backup' }
    }
    $backup = $backups[0]
    # Guard against a no-op rollback: if the newest backup is the same version
    # as (or newer than) the current marker, restoring it cannot revert a bad
    # update - it would only rewrite identical files. This is what made a
    # second, identical update roll the install back to itself. Only roll back
    # when the backup is strictly older than the current marker.
    $backupVer = ''
    try {
        $bt = [System.IO.File]::ReadAllText((Join-Path $backup.Path 'mumu-menu.ps1'))
        foreach ($line in ($bt -split "`n" | Select-Object -First 320)) {
            if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $backupVer = $Matches[1]; break }
        }
    } catch { Write-Debug "backup version read failed: $($_.Exception.Message)" }
    $curVer = ($ic.MarkerActual -replace '^v', '')
    try {
        if ($backupVer -and $curVer) {
            $bv = [version]$backupVer
            $cv = [version]$curVer
            if ($bv -ge $cv) {
                Write-UpdateJournal -EventType 'auto-rollback-skipped' -From $ic.MarkerActual -To '' -Detail "newest backup is not older than current marker (backup=$backupVer, current=$curVer); integrity failed: $($ic.Detail)"
                return [pscustomobject]@{ RolledBack = $false; Reason = 'already-at-backup' }
            }
        }
    } catch { Write-Debug "version compare failed: $($_.Exception.Message)" }
    $plan = Build-RollbackPlan -BackupDir $backup.Path -InstallDir $InstallDir
    if (-not $plan.Ok) {
        Write-UpdateJournal -EventType 'auto-rollback-skipped' -From $ic.MarkerActual -To '' -Detail "newest backup invalid ($($plan.Reason)); integrity failed: $($ic.Detail)"
        return [pscustomobject]@{ RolledBack = $false; Reason = 'invalid-backup' }
    }
    $ok = Invoke-Rollback -BackupDir $backup.Path -InstallDir $InstallDir -VersionFile $VersionFile
    if ($ok) {
        Write-UpdateJournal -EventType 'auto-rollback-ok' -From $ic.MarkerActual -To '' -Detail "restored from $($backup.Name)"
        return [pscustomobject]@{ RolledBack = $true; Reason = 'rolled-back'; Backup = $backup.Name }
    }
    Write-UpdateJournal -EventType 'auto-rollback-fail' -From $ic.MarkerActual -To '' -Detail "restore failed from $($backup.Name)"
    return [pscustomobject]@{ RolledBack = $false; Reason = 'restore-failed'; Backup = $backup.Name }
}

if ($Rollback) {
    # Non-interactive rollback to the newest backup snapshot, no prompts.
    $ok = Invoke-RollbackLatest -InstallDir $ScriptDir
    if ($ok) { Write-Host (T 'Rollback complete. Restart the menu to run the restored version.') -ForegroundColor Green; exit 0 }
    Write-Host (T 'Rollback failed - no usable backup found or restore error.') -ForegroundColor Red
    exit 1
}

if ($CheckIntegrity) {
    # Non-interactive post-update integrity check.
    $r = Test-PostUpdateIntegrity -InstallDir $ScriptDir
    $et = if ($r.Ok) { 'integrity-ok' } else { 'integrity-fail' }
    Write-UpdateJournal -EventType $et -From $r.MarkerActual -To $r.MarkerExpected -Detail $r.Detail
    if ($r.Ok) { Write-Host ((T 'Integrity OK: {0}') -f $r.Detail) -ForegroundColor Green; exit 0 }
    Write-Host ((T 'Integrity FAILED: {0}') -f $r.Detail) -ForegroundColor Red
    exit 1
}

function Show-RollbackFromBackup {
    Write-Host ''
    Write-Host (T '=== Rollback from backup ===') -ForegroundColor Cyan
    $backups = @(Get-BackupFolders -InstallDir $ScriptDir)
    if ($backups.Count -eq 0) {
        Write-Host (T '  No backup folders found - nothing to roll back to.') -ForegroundColor Yellow
        Write-Host (T '  Backups are created automatically before every update (backup\YYYYMMDD_HHMMSS).') -ForegroundColor DarkGray
        return
    }
    Write-Host (T '  Available backups (newest first):') -ForegroundColor White
    $i = 1
    foreach ($b in $backups) {
        $note = if ($b.HasMenu) { '' } else { '  (incomplete - no mumu-menu.ps1)' }
        Write-Host ((T '  [{0}] {1}  {2} MB  {3}{4}') -f $i, $b.Name, $b.SizeMB, $b.LastWrite.ToString('yyyy-MM-dd HH:mm'), $note) -ForegroundColor $(if ($b.HasMenu) { 'Yellow' } else { 'DarkGray' })
        $i++
    }
    Write-Host (T '  [0] Cancel')
    $sel = Read-Host (T 'Select backup to restore')
    if ($sel -eq '' -or $sel -eq '0' -or $sel -eq 'q') { Write-Host (T '  Cancelled.') -ForegroundColor DarkGray; return }
    $idx = 0
    if (-not [int]::TryParse($sel, [ref]$idx) -or $idx -lt 1 -or $idx -gt $backups.Count) {
        Write-Host (T '  Invalid selection.') -ForegroundColor Red; return
    }
    $chosen = $backups[$idx - 1]
    $plan = Build-RollbackPlan -BackupDir $chosen.Path -InstallDir $ScriptDir
    if (-not $plan.Ok) { Write-Host ((T '  Cannot roll back: {0}') -f $plan.Reason) -ForegroundColor Red; return }
    Write-Host ''
    Write-Host ((T '  Will restore {0} file(s) from {1}:') -f $plan.Files.Count, $chosen.Name) -ForegroundColor White
    Write-Host "    $($plan.Files -join ', ')"
    if ($plan.MarkerWrite) {
        Write-Host ((T '  Marker will be re-aligned to {0} (the restored content''s own scriptVer).') -f $plan.MarkerTo) -ForegroundColor DarkGray
    } else {
        Write-Host (T '  The restored content claims no version - the marker will be left unchanged.') -ForegroundColor DarkGray
    }
    Write-Host (T '  Note: the current (newer) files are not backed up by this operation.') -ForegroundColor Yellow
    $confirm = Read-Host (T 'Type ROLLBACK to confirm')
    if ($confirm -cne 'ROLLBACK') { Write-Host (T '  Cancelled.') -ForegroundColor DarkGray; return }
    if (Invoke-Rollback -BackupDir $chosen.Path -InstallDir $ScriptDir) {
        Write-Host (T '  Rollback complete. Restart the menu to run the restored version.') -ForegroundColor Green
        $vf = Read-Host (T '  Run [F] verify installation now? (y/N)')
        if ($vf -eq 'y') { Show-InstallVerify }
    } else {
        Write-Host (T '  Rollback FAILED - see the journal for details.') -ForegroundColor Red
    }
}

function Show-ProblemDiagnostics {
    # Renders the findings collected by Get-ProblemFindings, grouped by
    # severity, with an honest summary line. Read-only: nothing here
    # mutates the install. The multi-install drift block (comparison table
    # + its findings) is computed here on demand - signatures and version
    # queries are too slow for the startup auto-diag, but fine for a
    # screen the user opened deliberately.
    $drift = $null
    try { $drift = Get-MuMuInstallDrift -ActiveManager $MumuPath -CheckSignatures -QueryVersion } catch { Write-Debug "install drift failed: $($_.Exception.Message)" }
    # Read-only orphan scan of the active install's vms root: instance
    # folders the manager does not use. Too slow for the startup auto-diag
    # (recursive size walk), right for a screen the user opened.
    $orphan = $null
    try { $orphan = Get-MuMuOrphanInstanceDirs -ManagerPath $MumuPath } catch { Write-Debug "orphan scan failed: $($_.Exception.Message)" }
    $findings = @(Get-ProblemFindings -ScriptDir $ScriptDir -VersionFile $VersionFile -MenuPath (Join-Path $ScriptDir 'mumu-menu.ps1') -JournalFile $script:JournalFile -MumuPath $MumuPath -InstalledVersion $InstalledVersion -ScriptVer $scriptVer -DriftFindings $(if ($drift) { $drift.Findings } else { @() }) -OrphanDirs $(if ($orphan -and $orphan.Scanned) { $orphan.Entries } else { @() }))
    Write-Host ''
    Write-Host (T '  === Problem diagnostics ===') -ForegroundColor Cyan
    $errors = @($findings | Where-Object { $_.severity -eq 'error' })
    $warns  = @($findings | Where-Object { $_.severity -eq 'warn' })
    $infos  = @($findings | Where-Object { $_.severity -eq 'info' })
    foreach ($f in $errors) { Write-Host ((T '  [ERROR] {0}') -f $f.message) -ForegroundColor Red }
    foreach ($f in $warns)  { Write-Host ((T '  [WARN ] {0}') -f $f.message) -ForegroundColor Yellow }
    foreach ($f in $infos)  { Write-Host ((T '  [info ] {0}') -f $f.message) -ForegroundColor DarkGray }
    # v1.22.6: the verdict line lives in one shared formatter. Info-only
    # findings are a healthy install - they no longer read as "Problems
    # found: 1"; the honest per-severity counts stay visible either way.
    $diag = Get-DiagSummary -Findings $findings
    if ($findings.Count -eq 0) {
        Write-Host (T '  No problems detected - install, lock, journal and MuMu environment are healthy.') -ForegroundColor Green
        Write-Host (T '  Problems found: 0') -ForegroundColor Green
    } elseif ($diag.errors -eq 0 -and $diag.warns -eq 0) {
        Write-Host ''
        Write-Host ((T '  {0} ({1} info note(s) - nothing to fix)') -f $diag.verdict, $diag.infos) -ForegroundColor Green
    } else {
        Write-Host ''
        $detail = (T 'Problems found: {0} ({1} error(s), {2} warning(s), {3} info)') -f $findings.Count, $diag.errors, $diag.warns, $diag.infos
        Write-Host ((T '  {0} - {1}') -f $diag.verdict, $detail) -ForegroundColor $diag.color
    }
    Write-Host ((T '  install: {0}') -f $MumuPath) -ForegroundColor DarkGray
    if ($drift -and @($drift.Installs).Count -ge 2) {
        Write-Host ''
        Write-Host (T '  MuMu installations:') -ForegroundColor Cyan
        foreach ($d in $drift.Installs) {
            $mark = if ($d.IsActive) { '*' } else { ' ' }
            $state = if ($d.Total -ge 0) { (T '{0}/{1} running') -f $d.Running, $d.Total } else { T 'state unknown' }
            $color = if ($d.IsActive) { 'Green' } else { 'White' }
            Write-Host ((T '  {0} {1} - {2}{3}, updater build {4}') -f $mark, $d.Label, $state, $(if ($d.Product) { (T ', MuMu {0}') -f $d.Product } else { '' }), $(if ($d.BuildDate) { $d.BuildDate } else { T 'unknown' })) -ForegroundColor $color
            if ($d.Signer) { Write-Host ((T '      signer: {0}') -f $d.Signer) -ForegroundColor DarkGray }
        }
        Write-Host (T '  (* = the install this menu drives; switch with [IN])') -ForegroundColor DarkGray
        # Quick fix for the wrong-install warning: the report already knows
        # which install owns the running emulator - offer to switch inline.
        $active = $drift.Installs | Where-Object { $_.IsActive } | Select-Object -First 1
        $busy = @($drift.Installs | Where-Object { (-not $_.IsActive) -and ($_.Running -gt 0) })
        if ($busy.Count -and $active -and ($active.Running -eq 0)) {
            $pick = $busy | Sort-Object Running -Descending | Select-Object -First 1
            Write-Host ''
            Write-Host ((T '  Switch to {0} now? (y/N)') -f $pick.Label) -ForegroundColor White
            $resp = Read-Host (T '  y/N')
            if ($resp -match '^[yY]') {
                $null = Switch-MuMuActiveInstall -ManagerPath $pick.Manager -BuildDate $pick.BuildDate
            }
        }
    }
    # The orphan table comes last: the folder list is the report, and the
    # reader should reach the "nothing was deleted" line with the facts
    # already on screen.
    if ($orphan) {
        if ($orphan.Scanned) {
            if (@($orphan.Entries).Count) {
                Write-Host ''
                Write-Host (T '  Instance folders in vms not used by the active install:') -ForegroundColor Cyan
                foreach ($e in @($orphan.Entries)) {
                    $why = switch ([string]$e.Status) {
                        'stale'   { (T 'old android {0} folder of live index {1}') -f $e.Android, $e.Index }
                        'orphan'  { (T 'index {0} is not listed by the manager') -f $e.Index }
                        default   { T 'unrecognized folder name' }
                    }
                    $idx = if ($e.Index -ne '') { (T 'idx {0}') -f $e.Index } else { '' }
                    $verTxt = if ($e.Android -ne '') { (T 'android {0}') -f $e.Android } else { '' }
                    $color = if ($e.Status -eq 'orphan') { 'Yellow' } else { 'White' }
                    Write-Host ((T '    {0}  {1}  {2}  {3:yyyy-MM-dd}  {4} MB  ({5})') -f $e.Name, $idx, $verTxt, $e.LastWrite, $e.SizeMB, $why) -ForegroundColor $color
                }
                Write-Host (T '  Read-only scan - nothing was deleted; removing a folder is a manual decision.') -ForegroundColor DarkGray
            } else {
                Write-Host ''
                Write-Host ((T '  Every vms instance folder is in use by the active install. ({0})') -f $ScriptDir) -ForegroundColor DarkGray
            }
        } else {
            Write-Host ''
            Write-Host ((T '  Orphan folder scan skipped: {0}') -f $orphan.Note) -ForegroundColor DarkGray
        }
    }
}

# ── CEF window crash report (read-only, local-only) ──────────────────
# MuMu's embedded browser (CEF) writes one log per main window into
# <install>\nx_main\cef-crash-files. CEF restarts its GPU child process
# about two minutes after every launch - that is normal. A real crash
# leaves "GPU process exited unexpectedly" / Sentry event lines. This
# report tells the two apart and adds the GPU driver health (adapter,
# problem code, TDR events 4101/4102 from the System log).

function ConvertTo-CefLogStamp {
    # '[1227/052654.560]' -> '12-27 05:26:54' (the log has no year).
    param([string]$Stamp = '')
    $m = [regex]::Match([string]$Stamp, '^(\d{2})(\d{2})/(\d{2})(\d{2})(\d{2})')
    if (-not $m.Success) { return [string]$Stamp }
    return ('{0}-{1} {2}:{3}:{4}' -f $m.Groups[1].Value, $m.Groups[2].Value, $m.Groups[3].Value, $m.Groups[4].Value, $m.Groups[5].Value)
}

function Get-CefLogSummary {
    # Classifies one cef-crash-files log text. Pure and read-only (tests).
    # Result:
    #   CrashCount    number of 'GPU process exited unexpectedly' events
    #   CrashLines    timestamped real-crash lines (incl. Sentry companions)
    #   HasCrash      $true when CrashCount > 0
    #   RestartCount  number of normal 'GPU process launched' starts
    #   LastLaunch    timestamp of the last GPU process launch
    #   LastGpuInit   last 'GPU child initialization succeeded ...' line
    param([string[]]$Lines = @())
    $crashes = New-Object System.Collections.Generic.List[string]
    $crashCount = 0
    $restartCount = 0
    $lastLaunch = ''
    $lastGpuInit = ''
    foreach ($raw in $Lines) {
        if ($null -eq $raw) { continue }
        $line = [string]$raw
        if (-not $line.Trim()) { continue }
        $tm = [regex]::Match($line, '^\[(\d{4}/\d{6}\.\d+)\]')
        $when = if ($tm.Success) { ConvertTo-CefLogStamp $tm.Groups[1].Value } else { '' }
        if ($line -match 'GPU process launched') {
            $restartCount++
            if ($when) { $lastLaunch = $when }
            continue
        }
        if ($line -match 'GPU child initialization succeeded') {
            # Compact form: the raw line carries long gpu_info/gpu_feature_info
            # dumps; keep only mode, angle, renderer and driver.
            $mode = ''; $angle = ''; $renderer = ''; $drv = ''
            $mm = [regex]::Match($line, 'mode=([^ ]+)'); if ($mm.Success) { $mode = $mm.Groups[1].Value }
            $mm = [regex]::Match($line, 'angle=([^ ]+)'); if ($mm.Success) { $angle = $mm.Groups[1].Value }
            $mm = [regex]::Match($line, 'gl_renderer=([^;]+)'); if ($mm.Success) { $renderer = $mm.Groups[1].Value }
            $mm = [regex]::Match($line, 'driver_version=([^;,\s]+)'); if ($mm.Success) { $drv = $mm.Groups[1].Value }
            $parts = @()
            if ($mode) { $parts += "mode=$mode" }
            if ($angle) { $parts += "angle=$angle" }
            if ($renderer) { $parts += $renderer }
            if ($drv) { $parts += "driver $drv" }
            $text = if ($parts.Count -gt 0) { 'GPU child init OK: ' + ($parts -join ', ') }
                    else { 'GPU child init OK' }
            $lastGpuInit = if ($when) { "$when $text" } else { $text }
            continue
        }
        $isCrash = $false
        $isCompanion = $false
        if ($line -match 'GPU process exited unexpectedly') {
            $isCrash = $true
            $crashCount++
        } elseif ($line -match 'The GPU process has crashed|Sentry event captured|Network service crashed') {
            $isCompanion = $true
        }
        if ($isCrash -or $isCompanion) {
            $text = ($line -replace '^\[[^\]]+\]\s*', '') -replace '^(ERROR|WARNING):\s*', ''
            $text = ($text -replace '\s+', ' ').Trim()
            # Append the hex form of the exit code (1073807364 = 0x40010004).
            $cm = [regex]::Match($text, 'exit_code=(\d+)')
            if ($cm.Success) {
                $hex = ''
                try { $hex = '0x{0:X8}' -f [uint32]$cm.Groups[1].Value } catch { $hex = '' }
                if ($hex) { $text = $text.Replace($cm.Value, ("{0} ({1})" -f $cm.Value, $hex)) }
            }
            $crashes.Add($(if ($when) { "$when $text" } else { $text }))
        }
    }
    return [PSCustomObject]@{
        CrashCount   = $crashCount
        CrashLines   = @($crashes)
        HasCrash     = ($crashCount -gt 0)
        RestartCount = $restartCount
        LastLaunch   = $lastLaunch
        LastGpuInit  = $lastGpuInit
    }
}

function Get-CefCrashFolders {
    # <install>\nx_main\cef-crash-files for every manager path given.
    param([string[]]$ManagerPaths = @())
    $dirs = @()
    foreach ($mgr in $ManagerPaths) {
        if (-not $mgr) { continue }
        $m = Split-Path -Parent ([string]$mgr)
        if (-not $m) { continue }
        $cef = Join-Path $m 'cef-crash-files'
        if (Test-Path -LiteralPath $cef -PathType Container) { $dirs += $cef }
    }
    return @($dirs | Sort-Object -Unique)
}

function Get-GpuDriverHealth {
    # Read-only: video adapters + TDR events (Display 4101/4102) from the
    # System event log. Never throws; a read failure goes into .Error.
    param([int]$TdrDays = 7)
    $r = [PSCustomObject]@{
        Adapters  = @()
        TdrCount  = -1
        TdrEvents = @()
        TdrDays   = $TdrDays
        Error     = ''
    }
    $raw = @()
    try {
        $raw = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)
    } catch {
        $r.Error = $_.Exception.Message
    }
    $adapters = @()
    foreach ($a in $raw) {
        $date = ''
        try {
            if ($a.DriverDate) {
                if ($a.DriverDate -is [datetime]) { $date = ([datetime]$a.DriverDate).ToString('yyyy-MM-dd') }
                else { $date = [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$a.DriverDate).ToString('yyyy-MM-dd') }
            }
        } catch { $date = '' }
        $code = 0
        try { if ($null -ne $a.ConfigManagerErrorCode) { $code = [int]$a.ConfigManagerErrorCode } } catch { $code = 0 }
        $adapters += [PSCustomObject]@{
            Name          = ([string]$a.Name).Trim()
            DriverVersion = [string]$a.DriverVersion
            DriverDate    = $date
            Status        = [string]$a.Status
            ProblemCode   = $code
        }
    }
    $r.Adapters = @($adapters)
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101, 4102; StartTime = (Get-Date).AddDays(-$TdrDays) } -MaxEvents 20 -ErrorAction Stop)
        $r.TdrCount = $ev.Count
        $r.TdrEvents = @($ev | ForEach-Object { '{0:yyyy-MM-dd HH:mm} {1}' -f $_.TimeCreated, ((($_.Message -split "`r?`n")[0]) -replace '\s+', ' ').Trim() })
    } catch {
        # 'No events were found' is the healthy case, not an error. The
        # error id is language-independent (the message is localized).
        if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound' -or $_.Exception.Message -match 'No events were found|No events found') { $r.TdrCount = 0 }
        else { $r.TdrCount = -1; $r.Error = ($r.Error + ' ' + $_.Exception.Message).Trim() }
    }
    return $r
}

function Show-MumuDoctor {
    # Read-only diagnostic: MuMu install, CLI path, GPU driver, TDR events,
    # adb. Prints a short recommendation per finding.
    Write-Host ''
    Write-Host (T '  === MuMu doctor (read-only) ===') -ForegroundColor Cyan
    Write-Host ''
    $ok = $true
    # MuMuManager.exe
    if (Test-Path -LiteralPath $MumuPath) {
        Write-Host ((T '  MuMuManager.exe : OK ({0})') -f $MumuPath) -ForegroundColor Green
    } else {
        Write-Host ((T '  MuMuManager.exe : MISSING ({0})') -f $MumuPath) -ForegroundColor Red
        Write-Host (T '    -> run [IN] to choose the active MuMu installation.') -ForegroundColor Yellow
        $ok = $false
    }
    # Active install
    try {
        $active = Get-MuMuActiveManagerPath
        if ($active) { Write-Host ((T '  Active install   : {0}') -f $active) -ForegroundColor Green }
        else { Write-Host (T '  Active install   : none') -ForegroundColor Yellow; $ok = $false }
    } catch { Write-Host ((T '  Active install   : error ({0})') -f $_.Exception.Message) -ForegroundColor Red; $ok = $false }
    # GPU + TDR
    $gh = Get-GpuDriverHealth
    if ($gh.Error) { Write-Host ((T '  GPU driver       : error ({0})') -f $gh.Error) -ForegroundColor Yellow }
    foreach ($a in $gh.Adapters) {
        $color = if ($a.ProblemCode -eq 0) { 'Green' } else { 'Red' }
        Write-Host ((T '  GPU adapter      : {0} (driver {1}, status {2})') -f $a.Name, $a.DriverVersion, $a.Status) -ForegroundColor $color
    }
    if ($gh.TdrCount -lt 0) {
        Write-Host (T '  TDR events       : read error') -ForegroundColor Yellow
    } elseif ($gh.TdrCount -eq 0) {
        Write-Host ((T '  TDR events       : none in last {0} days') -f $gh.TdrDays) -ForegroundColor Green
    } else {
        Write-Host ((T '  TDR events       : {0} in last {1} days (GPU restarts)') -f $gh.TdrCount, $gh.TdrDays) -ForegroundColor Red
        Write-Host (T '    -> update the GPU driver; repeated TDRs cause CEF crashes.') -ForegroundColor Yellow
        $ok = $false
    }
    # adb
    $adb = $null
    try { $adb = Get-Command adb -ErrorAction Stop } catch { $adb = $null }
    if ($adb) { Write-Host ((T '  adb              : {0}') -f $adb.Source) -ForegroundColor Green }
    else { Write-Host (T '  adb              : not on PATH (optional)') -ForegroundColor DarkGray }
    Write-Host ''
    if ($ok) { Write-Host (T '  Overall: OK') -ForegroundColor Green } else { Write-Host (T '  Overall: issues found (see above)') -ForegroundColor Yellow }
}

function Show-CefCrashReport {
    # [CEF] Read-only report: CEF window logs (real crashes vs the normal
    # GPU-process restart) and GPU driver health.
    Write-Host ''
    Write-Host (T '  === CEF window crash report ===') -ForegroundColor Cyan
    Write-Host (T '  Read-only: logs and the event log are only read.') -ForegroundColor DarkGray
    Write-Host ''
    $managers = @()
    $active = Get-MuMuActiveManagerPath
    if ($active) { $managers += $active }
    try {
        foreach ($i in @(Get-MuMuInstalls)) { if ($i -and $i.Manager) { $managers += $i.Manager } }
    } catch { Write-Debug "install scan failed: $($_.Exception.Message)" }
    $folders = @(Get-CefCrashFolders -ManagerPaths $managers)
    if ($folders.Count -eq 0) {
        Write-Host (T '  cef-crash-files folder not found under any MuMu install.') -ForegroundColor Yellow
        Write-Host (T '  MuMu writes these logs only after the main window has started.') -ForegroundColor DarkGray
    }
    $totalCrash = 0
    $totalOk = 0
    foreach ($folder in $folders) {
        $logs = @(Get-ChildItem -LiteralPath $folder -Filter '*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        Write-Host ((T '  Folder: {0} ({1} log(s))') -f $folder, $logs.Count) -ForegroundColor White
        if ($logs.Count -eq 0) {
            Write-Host (T '    no log files') -ForegroundColor DarkGray
            Write-Host ''
            continue
        }
        $shown = 0
        foreach ($log in $logs) {
            if ($shown -ge 10) { break }
            $shown++
            $lines = @()
            try { $lines = @(Get-Content -LiteralPath $log.FullName -ErrorAction Stop) }
            catch { Write-Host ((T '    {0}: cannot read ({1})') -f $log.Name, $_.Exception.Message) -ForegroundColor Red; continue }
            $s = Get-CefLogSummary -Lines $lines
            $stamp = $log.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
            if ($s.HasCrash) {
                $totalCrash++
                Write-Host ((T '    [CRASH] {0}  (written {1})') -f $log.Name, $stamp) -ForegroundColor Red
                foreach ($c in $s.CrashLines) { Write-Host ("        {0}" -f $c) -ForegroundColor Yellow }
            } else {
                $totalOk++
                $launch = if ($s.LastLaunch) { (T ', last launch {0}') -f $s.LastLaunch } else { '' }
                Write-Host ((T '    [ok]    {0}  (written {1}) - normal GPU restart x{2}{3}, no crash markers') -f $log.Name, $stamp, $s.RestartCount, $launch) -ForegroundColor Green
            }
            if ($s.LastGpuInit) { Write-Host ("        {0}" -f $s.LastGpuInit) -ForegroundColor DarkGray }
        }
        if ($logs.Count -gt 10) { Write-Host ((T '    ... {0} older log(s) not shown') -f ($logs.Count - 10)) -ForegroundColor DarkGray }
        Write-Host ''
    }
    if ($folders.Count -gt 0) {
        if ($totalCrash -gt 0) {
            Write-Host ((T '  Verdict: {0} log(s) with a real GPU/CEF crash, {1} log(s) with only the normal restart.') -f $totalCrash, $totalOk) -ForegroundColor Yellow
            Write-Host (T '  A crash has "GPU process exited unexpectedly"; a normal restart does not.') -ForegroundColor DarkGray
        } else {
            Write-Host ((T '  Verdict: no real CEF GPU crash in {0} log(s); normal restart only.') -f $totalOk) -ForegroundColor Green
        }
        Write-Host (T '  Normal restart: "GPU process launched" about 2 min after start, no error lines.') -ForegroundColor DarkGray
        Write-Host ''
    }
    Write-Host (T '  === GPU driver health ===') -ForegroundColor Cyan
    $gpu = Get-GpuDriverHealth
    if ($gpu.Adapters.Count -eq 0) {
        $why = if ($gpu.Error) { " ($($gpu.Error))" } else { '' }
        Write-Host ((T '  No video adapter data{0}.') -f $why) -ForegroundColor Yellow
    }
    foreach ($a in $gpu.Adapters) {
        $color = if ($a.ProblemCode -eq 0 -and $a.Status -eq 'OK') { 'Green' } else { 'Yellow' }
        $d = if ($a.DriverDate) { " ($($a.DriverDate))" } else { '' }
        Write-Host ((T '  {0}: driver {1}{2}, status {3}, problem code {4}') -f $a.Name, $a.DriverVersion, $d, $a.Status, $a.ProblemCode) -ForegroundColor $color
    }
    if ($gpu.TdrCount -eq 0) {
        Write-Host ((T '  TDR events (Display 4101/4102, last {0} day(s)): none in the System log') -f $gpu.TdrDays) -ForegroundColor Green
    } elseif ($gpu.TdrCount -gt 0) {
        Write-Host ((T '  TDR events (Display 4101/4102, last {0} day(s)): {1}') -f $gpu.TdrDays, $gpu.TdrCount) -ForegroundColor Yellow
        foreach ($e in @($gpu.TdrEvents)) { Write-Host ("    {0}" -f $e) -ForegroundColor Yellow }
        Write-Host (T '  A TDR event means the driver reset the GPU. Check the NVIDIA driver.') -ForegroundColor DarkGray
    } else {
        $why = if ($gpu.Error) { " ($($gpu.Error))" } else { '' }
        Write-Host ((T '  TDR events: could not read the System log{0}') -f $why) -ForegroundColor DarkGray
    }
    Write-Host ''
}

# ── Startup auto-diag (issue #30) ────────────────────────────────────
# Runs the [DIAG] findings collector once per process, silently, at menu
# startup and surfaces ONE line only when errors or warnings exist - info
# findings ("no .version marker yet") stay in [DIAG] and never nag. The
# collector is wrapped in try/catch: diagnostics must never block or
# break the startup. MUMU_MENU_NO_AUTODIAG=1 suppresses the whole thing.
function Show-MumuDiagnose {
    # Non-interactive diagnostic dump for the emulator environment.
    param(
        [string]$MumuPath = '',
        [string]$ScriptDir = '',
        [string]$ScriptVer = ''
    )
    Write-Host ''
    Write-Host (T '=== MuMu Diagnose ===') -ForegroundColor Cyan

    # Platform
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        Write-Host ((T 'Platform: {0} ({1})') -f $os.Caption, $os.Version) -ForegroundColor White
    } catch {
        Write-Host ((T 'Platform: {0}') -f [Environment]::OSVersion.VersionString) -ForegroundColor White
    }

    # MuMu directory + CLI path
    $mumuDir = ''
    if ($MumuPath) { $mumuDir = Split-Path -Parent $MumuPath }
    Write-Host ((T 'MuMu directory: {0}') -f $mumuDir) -ForegroundColor White
    Write-Host ((T 'CLI path: {0}') -f (Join-Path $ScriptDir 'mumu-menu.ps1')) -ForegroundColor White

    # adb
    $adbPath = ''
    if ($mumuDir) {
        foreach ($c in @((Join-Path $mumuDir 'adb.exe'), (Join-Path $mumuDir 'shell\adb.exe'))) {
            if (Test-Path -LiteralPath $c -PathType Leaf) { $adbPath = $c; break }
        }
    }
    if (-not $adbPath) {
        $g = Get-Command adb.exe -ErrorAction SilentlyContinue
        if ($g) { $adbPath = $g.Source }
    }
    Write-Host ((T 'adb: {0}') -f $(if ($adbPath) { $adbPath } else { T 'not found' })) -ForegroundColor White

    # version
    Write-Host ((T 'Version: {0}') -f $ScriptVer) -ForegroundColor White

    # instances and ports
    Write-Host ''
    Write-Host (T 'Instances and ports:') -ForegroundColor Cyan
    $instances = @{}
    if ($MumuPath -and (Test-Path -LiteralPath $MumuPath -PathType Leaf)) {
        try {
            $raw = & $MumuPath info -v all 2>$null | Out-String
            if ($raw) { $instances = $raw | ConvertFrom-Json }
        } catch { Write-Verbose $_.Exception.Message }
    }
    if ($instances -and $instances.PSObject.Properties.Count -gt 0) {
        foreach ($key in $instances.PSObject.Properties.Name) {
            $inst = $instances.$key
            $idx = if ($inst.index) { $inst.index } else { $key }
            $running = if ($inst.is_process_started) { T 'running' } else { T 'stopped' }
            $portStr = 'none'
            if ($inst.is_process_started) {
                $loopback = [System.Net.IPAddress]::Loopback.ToString()
                $port = Find-AdbPort -HostIp $loopback -ReportedPort '' -Index ([int]$idx) -ProbePorts @()
                if ($port.Port -gt 0) { $portStr = $port.Port }
            }
            Write-Host ((T '  [{0}] {1} - {2}, adb port {3}') -f $idx, $inst.name, $running, $portStr) -ForegroundColor White
        }
    } else {
        Write-Host (T '  (no instances reported)') -ForegroundColor DarkGray
    }

    # adb devices
    Write-Host ''
    Write-Host (T 'ADB devices:') -ForegroundColor Cyan
    if ($adbPath) {
        try {
            $devOut = & $adbPath devices 2>&1 | Out-String
            Write-Host $devOut.TrimEnd() -ForegroundColor White
        } catch {
            Write-Host ((T '  failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
        }
    } else {
        Write-Host (T '  adb not found') -ForegroundColor DarkGray
    }
}

function Get-DiagSummary {
    # Pure formatter for the [DIAG] verdict line (v1.22.6). A findings list
    # that contains only info entries ("1 of 1 instance(s) running", "no
    # journal yet") is a HEALTHY install - the old unconditional "Problems
    # found: 1 (0 error(s), 0 warning(s), 1 info)" read like an alarm while
    # nothing was wrong. Returns a hashtable { verdict, color, errors, warns,
    # infos } so callers share one classification: red verdict when errors
    # exist, yellow for warnings-only, green "Status: healthy" for clean or
    # info-only. Testable without any install fixture.
    param([object[]]$Findings)
    $errors = @($Findings | Where-Object { $_.severity -eq 'error' })
    $warns  = @($Findings | Where-Object { $_.severity -eq 'warn' })
    $infos  = @($Findings | Where-Object { $_.severity -eq 'info' })
    if ($errors.Count -eq 0 -and $warns.Count -eq 0) {
        return @{ verdict = (T 'Status: healthy'); color = 'Green'; errors = $errors.Count; warns = $warns.Count; infos = $infos.Count }
    }
    $color = if ($errors.Count -gt 0) { 'Red' } else { 'Yellow' }
    $verdict = (T 'Problems found: {0} error(s), {1} warning(s)') -f $errors.Count, $warns.Count
    if ($infos.Count -gt 0) { $verdict += (T ', {0} info') -f $infos.Count }
    return @{ verdict = $verdict; color = $color; errors = $errors.Count; warns = $warns.Count; infos = $infos.Count }
}

function Get-AutoDiagSummary {
    # Pure formatter: takes finding objects (severity/message), returns
    # the summary string or '' when nothing needs surfacing (clean or
    # info-only). Testable without any install fixture.
    param([object[]]$Findings)
    $errors = @($Findings | Where-Object { $_.severity -eq 'error' })
    $warns  = @($Findings | Where-Object { $_.severity -eq 'warn' })
    if ($errors.Count -eq 0 -and $warns.Count -eq 0) { return '' }
    return ((T 'Problems found: {0} error(s), {1} warning(s) - details: [DIAG]') -f $errors.Count, $warns.Count)
}

function Invoke-StartupAutoDiag {
    # Collects once per process (guarded by $script:AutoDiagSummary) and
    # returns the summary line ('' = nothing to show). Never throws.
    if ($null -ne $script:AutoDiagSummary) { return $script:AutoDiagSummary }
    $script:AutoDiagSummary = ''
    try {
        $drift = $null
        try { $drift = Get-MuMuInstallDrift -ActiveManager $MumuPath } catch { Write-Debug "install drift failed: $($_.Exception.Message)" }
        $f = @(Get-ProblemFindings -ScriptDir $ScriptDir -VersionFile $VersionFile -MenuPath (Join-Path $ScriptDir 'mumu-menu.ps1') -JournalFile $script:JournalFile -MumuPath $MumuPath -InstalledVersion $InstalledVersion -ScriptVer $scriptVer -DriftFindings $(if ($drift) { $drift.Findings } else { @() }))
        $script:AutoDiagSummary = Get-AutoDiagSummary -Findings $f
    } catch {
        Write-Debug "auto-diag failed (non-fatal): $($_.Exception.Message)"
    }
    return $script:AutoDiagSummary
}

function Show-AutoDiagLine {
    # Renders the one-line auto-diag verdict under the quick status bar.
    # Empty output = healthy or suppressed - the menu looks exactly as before.
    # Returns the rendered line ('' / $null = nothing shown) for testability.
    if ($env:MUMU_MENU_NO_AUTODIAG -eq '1') { return $null }
    $line = Invoke-StartupAutoDiag
    if ($line) { Write-Host ((T '  [auto-diag] {0}') -f $line) -ForegroundColor Yellow }
    return $line
}

# The verdict is collected once, right after the journal target is known.
$script:AutoDiagSummary = $null

# Persistent ETag cache load (issue #28): hydrate the session tables from
# .etag-cache.json once, after the cache path is known. Hash-validated,
# best-effort - a corrupt store simply yields an empty session cache.
if ($script:EtagCacheFile) {
    if (-not $script:EtagCache)    { $script:EtagCache = @{} }
    if (-not $script:EtagTags)     { $script:EtagTags  = @{} }
    Invoke-EtagCacheMaintenance -CacheFile $script:EtagCacheFile
}

# ── Status screen (issue #25) ────────────────────────────────────────
# One read-only screen answering "what am I on and am I OK?": local
# marker vs latest release, journal summary, last ZIP verification from
# the journal, and (on explicit request) the full drift check vs the tag.
# The fast path never touches the network; unknown states are honest.

function Get-IntegrityVerdict {
    # Classifies a Test-InstallationIntegrity report array into a verdict.
    # The report carries informational lines (verify-start|, ref-pin|,
    # per-file OK|...) plus the author's own verdict in summary|<kind>|.
    # Only the summary (or its absence / an error line) decides - metadata
    # lines must never look like drift (bug caught live in v1.21.5: [ST]
    # reported DRIFT on a healthy install from 'verify-start|...').
    param([string[]]$Report)
    $summary = @($Report | Where-Object { $_ -like 'summary|*' }) | Select-Object -First 1
    if ($summary) {
        $p = $summary -split '\|', 3
        $kind = if ($p.Count -gt 1) { $p[1] } else { '' }
        $payload = if ($p.Count -gt 2) { $p[2] } else { '' }
        switch ($kind) {
            'ok'      { return @{ ok = $true;  detail = 'all files match the tag' } }
            'partial' { return @{ ok = $true;  detail = "files OK, but some could not be downloaded: $payload" } }
            'drift'   { return @{ ok = $false; detail = "drift in: $payload" } }
            default   { return @{ ok = $false; detail = "unknown verdict: $summary" } }
        }
    }
    $errLine = @($Report | Where-Object { $_ -like 'error|*' }) | Select-Object -First 1
    if ($errLine) {
        $p = $errLine -split '\|', 3
        return @{ ok = $false; detail = "check failed: $(if ($p.Count -gt 1) { $p[1] } else { $errLine })" }
    }
    return @{ ok = $false; detail = 'check could not run (release not resolved or network failure)' }
}

function Get-InstallStatus {
    # Builds the status as data (rendering lives in Show-InstallStatus).
    # Network parameters default to off: Get-LatestReleaseTag/Invoke-DriftCheck
    # are scriptblocks so tests can mock them; production passes real ones.
    param(
        [string]$VersionFile,
        [string]$JournalFile,
        [string]$ScriptVer = '',
        [scriptblock]$GetLatestReleaseTag,
        [scriptblock]$InvokeDriftCheck
    )
    $status = [ordered]@{
        localMarker   = ''
        latestRelease = ''
        releaseState  = 'unknown'   # ok | behind | ahead | unknown
        markerNote    = ''
        journal       = @{ exists = $false; events = 0; errors = 0; lastAt = '' }
        lastZipVerify = 'not checked'
        drift         = 'not checked'
        driftNote     = ''
    }
    if ($VersionFile -and (Test-Path -LiteralPath $VersionFile -PathType Leaf)) {
        try { $status.localMarker = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } catch { Write-Debug "marker read failed: $($_.Exception.Message)" }
    }
    if ($GetLatestReleaseTag) {
        try { $status.latestRelease = & $GetLatestReleaseTag } catch { $status.latestRelease = '' }
    }
    if ($status.latestRelease -and $status.localMarker) {
        $cmp = Compare-ScriptVersion -A $status.localMarker -B $status.latestRelease
        if ($cmp -eq 0) { $status.releaseState = 'ok' }
        elseif ($cmp -eq -1) {
            $status.releaseState = 'behind'
            $status.markerNote = "update available: $($status.latestRelease)"
        } else {
            $status.releaseState = 'ahead'
            $status.markerNote = 'marker ahead of the latest release - run bootstrap-update.ps1 to repair'
        }
    }
    if ($JournalFile -and (Test-Path -LiteralPath $JournalFile -PathType Leaf)) {
        $status.journal.exists = $true
        $lines = @(Get-Content -LiteralPath $JournalFile -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
        $status.journal.events = $lines.Count
        $errs = 0
        foreach ($raw in $lines) {
            $p = $raw -split "`t", 6
            if ($p.Count -ge 3 -and $p[2] -match 'fail|error') { $errs++ }
        }
        $status.journal.errors = $errs
        if ($lines.Count -gt 0) {
            $status.journal.lastAt = ($lines[-1] -split "`t")[0]
            # Last ZIP verification verdict from the journal, if any.
            $zipLine = @($lines | Where-Object { (($_ -split "`t")[2]) -match '^zip-verify-(ok|fail)$' } | Select-Object -Last 1)
            if ($zipLine.Count -gt 0) {
                $zp = $zipLine[0] -split "`t", 6
                $status.lastZipVerify = "$(if ($zp[2] -eq 'zip-verify-ok') { 'OK' } else { 'FAILED' }) $($zp[4])".Trim()
            }
        }
    }
    if ($InvokeDriftCheck) {
        try {
            $dr = & $InvokeDriftCheck
            $status.drift = if ($dr.ok) { 'OK' } else { 'DRIFT' }
            $status.driftNote = $dr.detail
        } catch {
            $status.drift = 'unknown'
            $status.driftNote = $_.Exception.Message
        }
    }
    return $status
}

function Show-InstallStatus {
    # Read-only status screen. Enter/direct = fast local view (no network);
    # 'd' adds the full drift check vs the release tag (network).
    # Issue #28: a repeat 'd' in the same session replays the cached verdict
    # (with its age) unless the version marker changed, and the screen shows
    # the persistent ETag cache state.
    param([switch]$Deep)
    Write-Host ''
    Write-Host (T '  === Install status ===') -ForegroundColor Cyan
    Write-Host ((T '  ETag cache:                {0}') -f (Get-EtagCacheFileState -CacheFile $script:EtagCacheFile)) -ForegroundColor DarkGray
    $relTag = $null
    $driftCheck = $null
    if ($Deep) {
        $relTag = {
            try {
                $rel = Invoke-GitHubGet "https://api.github.com/repos/$GitHubRepo/releases/latest" 15 | ConvertFrom-Json
                if ($rel -and $rel.tag_name) { return $rel.tag_name } else { return '' }
            } catch { return '' }
        }
        # Session-level cache (issue #28): the deep drift check is the most
        # expensive operation in the menu (several full-body downloads).
        # A repeat 'd' replays the verdict with its age unless the version
        # marker changed since (invalidation on marker change).
        $markerNow = ''
        try { if (Test-Path -LiteralPath $VersionFile -PathType Leaf) { $markerNow = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } } catch { Write-Debug "marker read for drift-cache invalidation failed: $($_.Exception.Message)" }
        if ($script:StDriftCache -and $script:StDriftCache.marker -eq $markerNow) {
            $ageMin = [int]([datetime]::Now - $script:StDriftCache.at).TotalMinutes
            $script:StDriftFromCache = (T 'from session cache, age {0} min (re-check on next menu restart or marker change)') -f $ageMin
            $script:StDriftReplay = $script:StDriftCache.verdict
        } else {
            $script:StDriftFromCache = ''
            $script:StDriftReplay = $null
            $driftCheck = {
                try {
                    $report = Test-InstallationIntegrity
                    return Get-IntegrityVerdict -Report @($report)
                } catch {
                    return @{ ok = $false; detail = "check failed: $($_.Exception.Message)" }
                }
            }
        }
    }
    $st = Get-InstallStatus -VersionFile $VersionFile -JournalFile $script:JournalFile -GetLatestReleaseTag $relTag -InvokeDriftCheck $driftCheck
    if ($Deep -and $script:StDriftReplay) {
        $st.drift = if ($script:StDriftReplay.ok) { 'OK' } else { 'DRIFT' }
        $st.driftNote = "$($script:StDriftReplay.detail) [$($script:StDriftFromCache)]"
    }
    if ($Deep -and $driftCheck) {
        # Cache the fresh verdict for the rest of the session (issue #28).
        $script:StDriftCache = @{ marker = $markerNow; at = [datetime]::Now; verdict = @{ ok = ($st.drift -eq 'OK'); detail = $st.driftNote } }
    }
    $relShown = if ($st.latestRelease) { $st.latestRelease } else { T 'unknown (no network in fast mode; press d for full check)' }
    Write-Host ((T '  Script version:            {0}') -f "v$scriptVer") -ForegroundColor White
    Write-Host ((T '  Local marker:              {0}') -f $(if ($st.localMarker) { $st.localMarker } else { T 'none yet' })) -ForegroundColor White
    Write-Host ((T '  Latest release:            {0}') -f $relShown) -ForegroundColor White
    $relLine = switch ($st.releaseState) {
        'ok'     { T 'marker matches the latest release' }
        'behind' { $st.markerNote }
        'ahead'  { $st.markerNote }
        default  { T 'not compared (fast mode - no network)' }
    }
    Write-Host ((T '  Version state:             {0}') -f $relLine) -ForegroundColor $(if ($st.releaseState -eq 'ok') { 'Green' } elseif ($st.releaseState -eq 'ahead') { 'Red' } elseif ($st.releaseState -eq 'behind') { 'Yellow' } else { 'DarkGray' })
    Write-Host ((T '  Drift check:               {0}{1}') -f $st.drift, $(if ($st.driftNote) { (T ' - {0}') -f $st.driftNote })) -ForegroundColor $(if ($st.drift -eq 'OK') { 'Green' } elseif ($st.drift -eq 'DRIFT') { 'Red' } else { 'DarkGray' })
    Write-Host ((T '  Last ZIP verification:     {0}') -f $st.lastZipVerify) -ForegroundColor $(if ($st.lastZipVerify -match '^OK') { 'Green' } elseif ($st.lastZipVerify -match '^FAILED') { 'Red' } else { 'DarkGray' })
    if ($st.journal.exists) {
        Write-Host ((T '  Journal:                   {0} event(s), {1} error(s), last at {2}') -f $st.journal.events, $st.journal.errors, $(if ($st.journal.lastAt) { $st.journal.lastAt } else { T 'n/a' })) -ForegroundColor $(if ($st.journal.errors -gt 0) { 'Yellow' } else { 'White' })
    } else {
        Write-Host (T '  Journal:                   none yet - no updates performed') -ForegroundColor DarkGray
    }
    Write-Host ((T '  install: {0}') -f $MumuPath) -ForegroundColor DarkGray
    if (-not $Deep) {
        Write-Host (T '  Press d in the menu for a full drift check (network).') -ForegroundColor DarkGray
    }
}

function Write-MenuGroup {
    # Group header: a bright label followed by a dim rule. $Width is the total
    # rendered width, which is the header frame width ($inner + 4 columns:
    # two spaces of indent, two border characters), so the rules run exactly
    # under the frame edges.
    param(
        [string]$Title,
        [int]$Width
    )
    $Title = T $Title
    $label = "  ── $Title "
    $fill = $Width - $label.Length
    if ($fill -lt 2) { $fill = 2 }
    Write-Host $label -ForegroundColor Cyan -NoNewline
    Write-Host ('─' * $fill) -ForegroundColor DarkCyan
}

function Write-MenuItem {
    # Renders '  [KEY] description' with the key in Yellow and the text in
    # Gray, padded to a fixed key column so every description starts at the
    # same x. The caller keeps the literal '[KEY] description' string, which
    # is also what the source-level wiring tests match on.
    param(
        [string]$Entry,
        [int]$KeyColumn = 8
    )
    $Entry = T $Entry
    $m = [regex]::Match($Entry, '^(\[[^\]]+\])\s+(.*)$')
    if (-not $m.Success) {
        Write-Host "  $Entry" -ForegroundColor Gray
        return
    }
    $key = $m.Groups[1].Value
    $pad = $KeyColumn - $key.Length
    if ($pad -lt 1) { $pad = 1 }
    Write-Host ('  ' + $key + (' ' * $pad)) -ForegroundColor Yellow -NoNewline
    Write-Host $m.Groups[2].Value -ForegroundColor Gray
}

function Write-ScreenFrame {
    # The frame every screen shares with the main menu: a double-ruled box with
    # the screen name and an optional dim context line. Returns the total
    # rendered width so the caller's section rules line up with the box.
    param(
        [string]$Title,
        [string]$Context = '',
        [int]$Width = 56
    )
    $Title = T $Title
    $Context = T $Context
    $inner = $Width
    foreach ($line in @($Title, $Context)) {
        if ($line -and ($line.Length + 4) -gt $inner) { $inner = $line.Length + 4 }
    }
    if ($inner -gt 76) { $inner = 76 }
    if ($inner -lt 20) { $inner = 20 }

    Write-Host ''
    Write-Host ('  ╔' + ('═' * $inner) + '╗') -ForegroundColor Cyan
    Write-Host ('  ║  ' + $Title.PadRight($inner - 4) + '  ║') -ForegroundColor Cyan
    if ($Context) {
        $ctx = $Context
        if ($ctx.Length -gt $inner - 4) { $ctx = $ctx.Substring(0, [Math]::Max(1, $inner - 7)) + '...' }
        Write-Host ('  ║  ' + $ctx.PadRight($inner - 4) + '  ║') -ForegroundColor DarkGray
    }
    Write-Host ('  ╚' + ('═' * $inner) + '╝') -ForegroundColor Cyan
    Write-Host ''
    return ($inner + 4)
}

function Write-KeyValue {
    # One aligned 'key   value' row inside a screen: keys dim and fixed-width,
    # long values clipped to the frame so a settings path never breaks the box.
    param(
        [string]$Key,
        [string]$Value,
        [int]$KeyWidth = 18,
        [int]$Width = 60,
        [string]$ValueColor = 'White'
    )
    $Key = T $Key
    $Value = T $Value
    $k = $Key
    if ($k.Length -gt ($KeyWidth - 2)) { $k = $k.Substring(0, [Math]::Max(1, $KeyWidth - 5)) + '...' }
    $max = $Width - 4 - $KeyWidth
    if ($max -lt 8) { $max = 8 }

    # Long values wrap under the value column instead of being cut: a settings
    # path or an install directory stays readable inside the frame.
    $chunks = Split-MenuWrappedText -Text ([string]$Value) -Width $max
    $pad = ' ' * (2 + $KeyWidth)
    $first = $true
    foreach ($chunk in $chunks) {
        if ($first) {
            Write-Host ('  ' + $k.PadRight($KeyWidth)) -ForegroundColor DarkGray -NoNewline
            Write-Host $chunk -ForegroundColor $ValueColor
            $first = $false
        } else {
            Write-Host ($pad + $chunk) -ForegroundColor $ValueColor
        }
    }
}

function Split-MenuWrappedText {
    # Splits a value into frame-width chunks. A long path breaks after its
    # separator (or after a space) when one sits in the second half of the
    # chunk, so 'C:\Program Files\Netease\MuMuPlayer' never splits mid-name.
    param(
        [string]$Text,
        [int]$Width
    )
    if ($Width -lt 1) { $Width = 1 }
    $out = @()
    $rest = [string]$Text
    while ($rest.Length -gt $Width) {
        $cut = $Width
        $floor = [int][Math]::Ceiling($Width / 2)
        for ($i = $Width; $i -ge $floor; $i--) {
            $ch = $rest[$i - 1]
            if ($ch -eq '\' -or $ch -eq '/' -or $ch -eq ' ') { $cut = $i; break }
        }
        $out += $rest.Substring(0, $cut).TrimEnd()
        $rest = $rest.Substring($cut).TrimStart()
    }
    $out += $rest
    return $out
}

function Write-ScreenStatus {
    # The one status line every action screen prints: '  ● RUNNING ✓  detail'.
    # The caller passes the state together with its mark, so the wording stays
    # the same as the info table ('STOPPED ○', 'RUNNING ✓').
    param(
        [string]$State,
        [string]$Tone = 'White',
        [string]$Detail = ''
    )
    $State = T $State
    $Detail = T $Detail
    Write-Host '  ● ' -ForegroundColor $Tone -NoNewline
    Write-Host $State -ForegroundColor $Tone -NoNewline
    if ($Detail) { Write-Host "  $Detail" -ForegroundColor DarkGray -NoNewline }
    Write-Host ''
}

function Write-ScreenStep {
    # Progress line shared by the action screens: '  › Shutting down...'
    param([string]$Text)
    $Text = T $Text
    Write-Host '  › ' -ForegroundColor DarkCyan -NoNewline
    Write-Host $Text -ForegroundColor Cyan
}

function Write-ScreenNote {
    # Result or hint line: the marker follows the colour, so colour never lies -
    # '  ✓ done' green, '  ✗ failed' red, '  ! retrying' yellow, '  · hint' dim.
    param(
        [string]$Text,
        [string]$Tone = 'White'
    )
    $Text = T $Text
    $mark = switch ($Tone) {
        'Green' { '✓' }
        'Red' { '✗' }
        'Yellow' { '!' }
        default { '·' }
    }
    Write-Host "  $mark " -ForegroundColor $Tone -NoNewline
    Write-Host $Text -ForegroundColor $Tone
}

function Write-ToolOutput {
    # Raw manager output (control/adb replies) indented under the screen and
    # dimmed - it is evidence, not a headline.
    param($Lines)
    foreach ($line in @($Lines)) {
        $text = [string]$line
        if (-not $text.Trim()) { continue }
        Write-Host "    $text" -ForegroundColor DarkGray
    }
}

function Write-ScreenChoices {
    # Interactive option list ('[1] Push file TO emulator') inside a screen:
    # the same key column and colours the main menu uses for its items.
    param(
        [string[]]$Items,
        [int]$KeyColumn = 8
    )
    foreach ($item in @($Items)) { Write-MenuItem -Entry $item -KeyColumn $KeyColumn }
}

function Get-ValueTone {
    # Colour by meaning, not by field: up/running is green, down is dim, a
    # transition is yellow. Unknown strings stay neutral white.
    param([string]$Value)
    $v = ([string]$Value).Trim().ToLowerInvariant()
    if ($v -in @('true', 'yes', 'on', 'started', 'running', 'start_finished', 'booted')) { return 'Green' }
    if ($v -in @('false', 'no', 'off', 'stopped', 'not booted', 'not_started', 'unknown', '')) { return 'DarkGray' }
    if ($v -in @('starting', 'stopping', 'waiting', 'restarting')) { return 'Yellow' }
    return 'White'
}

function ConvertTo-InfoRows {
    # Turns one instance's info object into display rows: the fields a human
    # looks for first under 'Details', then every remaining field, sorted, under
    # 'Other fields' - a field added by a future MuMuManager still shows up.
    param($Info)

    $labels = @{
        'index'               = 'Index'
        'name'                = 'Name'
        'player_state'        = 'State'
        'is_process_started'  = 'Process'
        'is_android_started'  = 'Android'
        'android_version'     = 'Android version'
        'resolution'          = 'Resolution'
        'adb_version'         = 'ADB version'
        'adb_host_ip'         = 'ADB host'
        'adb_port'            = 'ADB port'
        'path'                = 'Path'
        'config_path'         = 'Config'
        'disk_size'           = 'Disk size'
        'memory'              = 'Memory'
        'cpu'                 = 'CPU'
        'is_root'             = 'Root'
    }
    $order = @('index', 'name', 'player_state', 'is_process_started', 'is_android_started',
               'android_version', 'resolution', 'adb_version', 'adb_host_ip', 'adb_port',
               'path', 'config_path', 'disk_size', 'memory', 'cpu', 'is_root')

    # Raw booleans read badly ('Process True'); spell out what they mean.
    $booleans = @{
        'is_process_started' = @('running', 'stopped')
        'is_android_started' = @('booted', 'not booted')
        'is_root'            = @('yes', 'no')
    }

    $rows = @()
    if (-not $Info) { return $rows }

    $seen = @{}
    foreach ($key in $order) {
        $prop = $Info.PSObject.Properties[$key]
        if (-not $prop) { continue }
        $seen[$key] = $true
        $value = [string]$prop.Value
        if ($prop.Value -is [bool] -and $booleans.ContainsKey($key)) {
            $value = if ($prop.Value) { T $booleans[$key][0] } else { T $booleans[$key][1] }
        } elseif ($prop.Value -is [bool]) {
            $value = if ($prop.Value) { T 'yes' } else { T 'no' }
        }
        $rows += [pscustomobject]@{
            Section = 'Details'
            Key     = (T $labels[$key])
            Value   = $value
            Tone    = Get-ValueTone -Value $value
        }
    }
    foreach ($prop in ($Info.PSObject.Properties | Sort-Object Name)) {
        if ($seen.ContainsKey($prop.Name)) { continue }
        $value = if ($prop.Value -is [bool]) { if ($prop.Value) { T 'yes' } else { T 'no' } } else { [string]$prop.Value }
        $rows += [pscustomobject]@{
            Section = 'Other fields'
            Key     = $prop.Name
            Value   = $value
            Tone    = Get-ValueTone -Value $value
        }
    }
    return $rows
}

function Format-Columns {
    # Two columns when the widest item still leaves room inside the frame,
    # one otherwise - package ids run long (com.google.android.apps.youtube).
    param(
        [string[]]$Items,
        [int]$Width = 60
    )
    $items = @($Items)
    if ($items.Count -lt 2) { return $items }

    $max = 0
    foreach ($item in $items) { if ($item.Length -gt $max) { $max = $item.Length } }
    $col = $max + 2
    if (($col * 2) -gt ($Width - 4)) { return $items }

    $out = @()
    for ($i = 0; $i -lt $items.Count; $i += 2) {
        $right = if ($i + 1 -lt $items.Count) { $items[$i + 1] } else { '' }
        $out += ($items[$i].PadRight($col) + $right).TrimEnd()
    }
    return $out
}

function Show-Menu {
    # Clear-Host throws on hosts without a console buffer (redirected stdin/
    # stdout, a launcher capturing output): the menu must still draw, so the
    # wipe is best-effort. Without this the very first screen tripped the
    # menu trap with "Invalid argument" before any option could be picked.
    try { Clear-Host } catch { Write-Debug "Clear-Host unavailable: $($_.Exception.Message)" }

    # The single screen the menu has always been: same keys, same order, same
    # wording. Only the presentation changed - a framed header carrying the
    # running version, the live status lines, then the command groups with an
    # aligned key column and rules that line up with the frame.
    $groups = @(
        @{
            Title = 'Emulator Control'
            Items = @(
                '[1] Show emulator info'
                '[2] Launch emulator'
                '[3] Shutdown emulator'
                '[4] Restart emulator'
                '[RF] Repair device (delete VM data + recreate)'
                '[5] Create new emulator (Android 12/15)'
                '[UI] MuMu Manager window (WPF)'
                '[C] Clone emulator'
                '[X] Delete emulator'
                '[N] Rename emulator'
            )
        }
        @{
            Title = 'Apps and Settings'
            Items = @(
                '[6] List installed apps'
                '[7] Show settings'
                '[CMP] Compare instance settings'
                '[RT] Enable / disable root (instance)'
                '[VE] Virtual environment (enable/disable/remove)'
                '[FPS] Set frame rate (30/60/90/120/144/240/uncapped)'
                '[RC] Restore customer_config.json from .bak'
                '[8] Install APK'
                '[AK] Install APKM (split bundle)'
                '[9] Uninstall app'
                '[G] View logs'
            )
        }
        @{
            Title = 'Batch'
            Items = @(
                '[B] Launch all instances'
                '[D] Shutdown all instances'
                '[R] Restart all instances'
                '[I] Install APK to all'
            )
        }
        @{
            Title = 'Window'
            Items = @(
                '[W] Show all windows'
                '[H] Hide all windows'
                '[L] Layout windows (grid, n per row)'
            )
        }
        @{
            Title = 'Tools'
            Items = @(
                '[S] Take screenshot'
                '[A] Run ADB command'
                '[AF] ADB file transfer (push/pull/list)'
                '[AS] ADB screen capture (screenshot/record)'
                '[AH] ADB interactive shell'
                '[O] Clear app data'
                '[P] Force stop app'
                '[T] Start app'
                '[E] Export emulator data'
                '[BA] Backup instance data'
                '[RE] Restore from backup'
                '[K] GitHub token manager'
                '[AT] Archil token manager (DPAPI)'
                '[GF] GitFlic token manager (DPAPI)'
                '[GL] GitLab token manager (DPAPI)'
                '[VK] Set VirusTotal API key'
                '[CRT] Create/sign certificate'
                '[Z] Security audit (disabled)'
            )
        }
        @{
            Title = 'Tests'
            Items = @(
                '[TC] Connection test'
                '[TN] Network test'
                '[TS] Network speed test'
                '[TD] Dependencies test'
                '[VT] VirusTotal scan'
                '[VF] VirusTotal Upload file'
                '[UW] Fix Unicode / encoding'
            )
        }
        @{
            Title = 'Spoofing'
            Items = @(
                '[DM] Spoof device model'
                '[SIM] Change SIM operator / country (MCC/MNC)'
                '[SIM+] View / clear auto-apply SIM config'
                '[SC] SIM check (all properties)'
                '[PC] Play certification check (Google Play sign-in blocked?)'
                '[AI] Set Android ID'
                '[MAC] Set MAC address'
                '[DI] Random device IDs'
                '[BS] Backup spoof state'
                '[RS] Restore spoof state'
            )
        }
        @{
            Title = 'Info'
            Items = @(
                '[WN] Watch MuMu network + updater'
                '[RM] Resource monitor (CPU/RAM, live)'
                '[IN] MuMu installation (choose active)'
                '[V] Version info'
                '[MU] MuMu emulator update check (read-only)'
                '[OI] Offline installers (all versions, read-only)'
                '[U] Check for updates'
                '[UP] Update plan (dry-run)'
                '[UC] Update channel (stable/beta)'
                '[F] Verify installation (files vs release tag)'
                '[ST] Install status (read-only)'
                '[SI] Instance status (read-only)'
                '[J] Update journal'
                '[DIAG] Problem diagnostics'
                '[CEF] CEF window crash report (read-only)'
                '[DOC] MuMu doctor (read-only)'
                '[RB] Rollback from backup'
                '[DL] Download repository'
                '[CR] Create release'
                '[RL] Release list'
                '[FR] Fix release encoding'
                '[0] Exit'
            )
        }
    )

    # Captions are written in English in the code; in Russian mode the
    # dictionary swaps them before sizing, so the frame fits the Russian text.
    if ($script:MenuLang -eq 'ru') {
        foreach ($g in $groups) {
            $g.Title = T ([string]$g.Title)
            $trItems = @()
            foreach ($item in $g.Items) {
                $mi = [regex]::Match($item, '^(\[[^\]]+\])\s+(.*)$')
                if ($mi.Success) { $trItems += ($mi.Groups[1].Value + ' ' + (T $mi.Groups[2].Value)) }
                else { $trItems += (T $item) }
            }
            $g.Items = $trItems
        }
    }

    # Size the frame and the rules from the longest rendered line, so a long
    # label never pokes out of the box.
    $keyColumn = 8
    $inner = 56
    foreach ($g in $groups) {
        foreach ($item in $g.Items) {
            $m = [regex]::Match($item, '^(\[[^\]]+\])\s+(.*)$')
            $len = 2 + $keyColumn + $(if ($m.Success) { $m.Groups[2].Value.Length } else { $item.Length })
            if ($len -gt $inner) { $inner = $len }
        }
    }
    # Adapt the frame to the console width so narrow windows do not clip
    # text and wide windows do not leave an empty gap on the right.
    $consoleWidth = 80
    try { $consoleWidth = [int]$Host.UI.RawUI.WindowSize.Width } catch { $consoleWidth = 80 }
    if ($consoleWidth -lt 40) { $consoleWidth = 40 }
    if ($consoleWidth -gt 120) { $consoleWidth = 120 }
    $maxInner = [Math]::Min(72, $consoleWidth - 4)
    if ($maxInner -lt 56) { $maxInner = 56 }
    if ($inner -gt $maxInner) { $inner = $maxInner }

    $title = 'MuMuManager CLI Menu'
    $version = "v$scriptVer"
    $pad = $inner - $title.Length - $version.Length - 4
    if ($pad -lt 1) { $pad = 1 }

    Write-Host ''
    Write-Host ('  ╔' + ('═' * $inner) + '╗') -ForegroundColor Cyan
    Write-Host ('  ║  ' + $title + (' ' * $pad) + $version + '  ║') -ForegroundColor Cyan
    Write-Host ('  ╚' + ('═' * $inner) + '╝') -ForegroundColor Cyan
    Show-QuickStatus
    Show-AutoDiagLine
    Write-Host ''

    foreach ($g in $groups) {
        Write-MenuGroup -Title $g.Title -Width ($inner + 4)
        foreach ($item in $g.Items) {
            Write-MenuItem -Entry $item -KeyColumn $keyColumn
        }
        Write-Host ''
    }

    Write-Host ('  ' + ('─' * ($inner + 2))) -ForegroundColor DarkCyan
    Write-Host ('  ' + (T '(Ctrl+C will not close this window - use 0 or q to exit)')) -ForegroundColor DarkGray
    Write-Host ''
}


function Get-InstanceIndex {
    param([string]$Prompt = 'Enter instance index')

    # Startup validates the path once, but [IN] can re-point the session at a
    # copy that was moved or deleted afterwards; $MumuPath then holds '' and
    # `& $MumuPath` throws the opaque "expression after '&' ... not valid"
    # from the script-level trap instead of naming the real problem.
    $manager = Get-MuMuActiveManagerPath
    if (-not ($manager -and (Test-Path -LiteralPath $manager -PathType Leaf))) {
        Write-Host ''
        Write-Host 'MuMuManager.exe not found - pick a valid install with [IN] or set $MumuPath.' -ForegroundColor Red
        Write-Host ''
        return $null
    }

    $info = & $MumuPath info -v all 2>$null | ConvertFrom-Json
    $instances = @()

    foreach ($key in $info.PSObject.Properties.Name) {
        $instances += [PSCustomObject]@{
            Index = $key
            Name = $info.$key.name
            State = $info.$key.player_state
        }
    }

    Write-Host ''
    Write-Host 'Available instances:' -ForegroundColor Green
    foreach ($inst in $instances) {
        $state = Get-PlayerStateLabel ([string]$inst.State)
        Write-Host "  [$($inst.Index)] $($inst.Name) - $state" -ForegroundColor White
    }
    Write-Host ''

    do {
        $validRange = ($instances | ForEach-Object { $_.Index }) -join '/'
        # Inline lookup (not T) so tests that dot-source this function alone keep
        # working: with no language loaded the English prompt is used.
        $promptLabel = $Prompt
        if ($script:MenuLang -eq 'ru' -and $script:MenuRu -and $script:MenuRu.ContainsKey($Prompt)) { $promptLabel = $script:MenuRu[$Prompt] }
        $index = (Read-Host "$promptLabel ($validRange, q=cancel)").Trim()
        if ($index -eq 'q' -or $index -eq 'Q') { return $null }

        if (-not $index -and $instances.Count -gt 0) { $index = $instances[0].Index }

        # Non-numeric input (a stray '-' or a typo) is not a missing instance:
        # re-ask with the valid range instead of "Instance - not found!".
        if ($index -notmatch '^\d+$') {
            # Inline lookup (not T): tests dot-source this function alone.
            $badNum = if ($script:MenuLang -eq 'ru' -and $script:MenuRu -and $script:MenuRu.ContainsKey('Enter an instance number ({0}) or q to cancel.')) { $script:MenuRu['Enter an instance number ({0}) or q to cancel.'] } else { 'Enter an instance number ({0}) or q to cancel.' }
            Write-Host ($badNum -f $validRange) -ForegroundColor Yellow
            continue
        }

        $exists = $instances | Where-Object { $_.Index -eq $index }
        if ($exists) {
            return $index
        } else {
            $notFound = if ($script:MenuLang -eq 'ru' -and $script:MenuRu -and $script:MenuRu.ContainsKey('Instance {0} not found! Try again.')) { $script:MenuRu['Instance {0} not found! Try again.'] } else { 'Instance {0} not found! Try again.' }
            Write-Host ($notFound -f $index) -ForegroundColor Red
        }
    } while ($true)
}

function Invoke-Mumu {
    param([string[]]$MumuArgs)
    # Same guard as Get-InstanceIndex: never let a stale/empty path reach '&'.
    $manager = Get-MuMuActiveManagerPath
    if (-not ($manager -and (Test-Path -LiteralPath $manager -PathType Leaf))) {
        Write-Host 'MuMuManager.exe not found - pick a valid install with [IN] or set $MumuPath.' -ForegroundColor Red
        return
    }
    & $MumuPath @MumuArgs
}

function Wait-Boot {
    param([string]$Index)
    $maxWait = 120
    $interval = 3
    $elapsed = 0
    $barWidth = 30
    Write-Host ''
    while ($elapsed -lt $maxWait) {
        Start-Sleep -Seconds $interval
        $elapsed += $interval
        try {
            $raw = & $MumuPath info -v $Index 2>$null
            $status = $raw | ConvertFrom-Json
            if ($status.is_android_started -eq $true) {
                $bar = '#' * $barWidth
                Write-Host ''
                Write-Host ((T '  [{0}] 100% Emulator is running! (booted in ~{1}s)') -f $bar, $elapsed) -ForegroundColor Green
                return $true
            }
            $state = $status.player_state
            if (-not $state) { $state = '...' }
            $pct = [Math]::Min(99, [int]($elapsed / $maxWait * 100))
            $filled = [int]($pct / 100 * $barWidth)
            $empty = $barWidth - $filled
            $bar = ('#' * $filled) + ('-' * $empty)
            $line = (T '  [{0}] {1}% [{2} s] state: {3}') -f $bar, $pct, $elapsed, $state
            Write-Host "
$line                                        " -NoNewline
        } catch {
            $chk = (T '  Checking... [{0} s]') -f $elapsed
            Write-Host "
$chk                                        " -NoNewline
        }
    }
    Write-Host ("`n  " + ((T 'Timed out after {0} s') -f $maxWait)) -ForegroundColor Red
    return $false
}

function Test-MumuRuntimeFailure {
    # The emulator's own refusal sentence, in the languages this build ships:
    # 'An abnormal runtime environment was detected' / 'Обнаружена неисправность
    # среды выполнения' / '运行环境异常'. Kept apart from the hints below: the
    # screens use it to stop waiting for a boot that cannot happen, while the
    # hint list is free to grow without changing that decision.
    param([string]$Text)
    if (-not $Text) { return $false }
    return [bool]($Text -match '(?i)(abnormal|invalid) runtime environment|неисправность среды выполнения|运行环境异常|\bHyper-V\b')
}

function Get-MumuLaunchFailureHint {
    # MuMu refuses a VM start with its own sentence and nothing else. That is
    # its virtualization check failing (VT-x off, or taken by Hyper-V/VBS and
    # Core Isolation), not a broken instance, and the emulator names none of
    # it - so the menu adds what it leaves out. Output it cannot explain
    # yields no hint: guessing a cause is worse than the bare failure.
    param([string]$Text)
    if (-not $Text) { return @() }
    if ($Text -match '(?i)(abnormal|invalid) runtime environment|неисправность среды выполнения|运行环境异常') {
        return @(
            'MuMu refused to start the VM: its runtime environment check failed.'
            'Restore on that screen does not fix this. What does: rebuild the instance - [RF] deletes only its folder under "vms" (e.g. MuMuPlayerGlobal-15.0-0) and recreates it; by hand that is New > Create Device > Android 15. Do NOT delete "nx_device\<version>" (e.g. nx_device\15.0): that is the Android engine shared by every instance, and removing it makes MuMu answer "android engine not installed" (errcode 60014) until it is reinstalled.'
            'If the error returns on the new device: check VT-x/AMD-V - Task Manager > Performance > CPU should show Virtualization: Enabled.'
            'Then turn off Hyper-V, Windows Hypervisor Platform and Virtual Machine Platform, plus Core Isolation > Memory integrity, and reboot.'
        )
    }
    if ($Text -match '(?i)\bHyper-V\b|virtuali[sz]ation (is )?(off|disabled|not enabled)') {
        return @('MuMu named a virtualization conflict - turn off Hyper-V/VBS and Core Isolation > Memory integrity, then reboot.')
    }
    return @()
}

function Write-MumuLaunchFailureHint {
    # Action-screen wrapper: hints take the yellow '!' marker, so they read as
    # advice rather than as another failure line.
    param([string]$Text)
    foreach ($line in @(Get-MumuLaunchFailureHint -Text $Text)) {
        Write-ScreenNote -Text $line -Tone Yellow
    }
}

function Test-MumuGuestAnrText {
    # Guest-side ANR wording, as Android and MuMu's own dialogs print it:
    # 'ANR in com.android.systemui', 'System UI isn't responding', 'Lawnchair
    # stopped responding', Russian 'Приложение не отвечает'. Kept narrow on
    # purpose: a chatty logcat line that merely mentions responsiveness must
    # not turn into launcher advice.
    param([string]$Text)
    if (-not $Text) { return $false }
    return [bool]($Text -match '(?i)\bANR in\b|stopped responding|isn''t responding|is not responding|не отвечает')
}

function Get-MumuGuestAnrHint {
    # What to do when the guest itself hung. The menu cannot fix the guest, so
    # this names the three causes that account for it in practice: too little
    # RAM or too few cores, the Vulkan path on a hybrid GPU, and a launcher
    # built for another Android version. The app name is quoted only when the
    # text says which one hung - otherwise the first line stays generic.
    param([string]$Text)
    if (-not (Test-MumuGuestAnrText -Text $Text)) { return @() }
    $app = ''
    if ($Text -match '(?i)\bANR in\s+([A-Za-z0-9_.]+)') { $app = $Matches[1] }
    elseif ($Text -match '(?i)\b([A-Za-z0-9_.]+) (?:isn''t|is not|stopped) responding') { $app = $Matches[1] }
    $lead = 'Android reported an app that stopped responding (ANR) - the guest is out of headroom or that app is the wrong build, not the emulator. Evidence: [G] logcat, or MuMuManager.exe adb --vmindex N --cmd "shell dumpsys activity lastanr".'
    if ($app) { $lead = "$app hung - " + $lead }
    return @(
        $lead
        'Give the instance headroom first: [7] settings > Performance - vm_mem 4 GB or more and vm_cpu 4+ cores (performance_mode middle/high); two 12 GB instances at once do not fit a 32 GB host.'
        'If System UI is the one that hung: switch renderer_mode vk <-> dx on the same settings page and restart - the Vulkan path hangs SurfaceFlinger/SystemUI on some hybrid GPUs.'
        'If a custom launcher (Lawnchair and the like) hung: clear its data and switch back to the stock launcher - a build made for another Android version ANRs after every boot until it is updated.'
    )
}

function Get-MumuGuestAnrFromLogcat {
    # The launch reply never carries guest ANR lines, so the verdict needs one
    # bounded logcat read after boot. An empty snapshot (the bridge has not
    # attached yet) is not evidence - it yields no hint rather than guessing.
    param([string]$Index, [int]$Lines = 200)
    if (-not $Index) { return @() }
    $text = ''
    try { $text = Get-LogcatSnapshotText -Index $Index -Lines $Lines } catch { Write-Debug "ANR logcat read failed: $($_.Exception.Message)" }
    return @(Get-MumuGuestAnrHint -Text $text)
}

function Show-InstanceInfo {
    # Was a raw JSON dump; now the same data as an aligned table, with every
    # field the manager reports - curated ones first, the rest sorted below.
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }

    Write-Host ''
    Write-Host ('  ' + ((T 'Fetching info for instance {0}...') -f $index)) -ForegroundColor Cyan

    $raw = & $MumuPath info -v $index 2>$null
    $info = $null
    try { $info = ($raw | Out-String -Width 4096) | ConvertFrom-Json } catch { $info = $null }
    # `info -v <n>` returns the instance object; `info -v all` wraps instances
    # in a map keyed by index - accept both shapes.
    if ($info -and -not $info.PSObject.Properties['player_state']) {
        $wrapped = $info.PSObject.Properties["$index"]
        if ($wrapped) { $info = $wrapped.Value }
    }

    $rows = @(ConvertTo-InfoRows -Info $info)
    $context = (T 'instance {0}') -f $index
    if ($info -and $info.name) { $context = "$($info.name) | " + ((T 'instance {0}') -f $index) }
    $width =     Write-ScreenFrame -Title (T 'Instance info') -Context $context

    if ($rows.Count -eq 0) {
        Write-Host (T '  No readable fields - the manager returned nothing.') -ForegroundColor Yellow
        Write-Host ''
        return
    }

    # Wide enough for the longest label, capped so the value column keeps room.
    $keyWidth = 18
    foreach ($row in $rows) {
        if (($row.Key.Length + 2) -gt $keyWidth) { $keyWidth = $row.Key.Length + 2 }
    }
    if ($keyWidth -gt 28) { $keyWidth = 28 }

    foreach ($section in @('Details', 'Other fields')) {
        $sectionRows = @($rows | Where-Object { $_.Section -eq $section })
        if ($sectionRows.Count -eq 0) { continue }
        Write-MenuGroup -Title (T $section) -Width $width
        foreach ($row in $sectionRows) {
            Write-KeyValue -Key $row.Key -Value $row.Value -Width $width -KeyWidth $keyWidth -ValueColor $row.Tone
        }
        Write-Host ''
    }
}

function Start-Emulator {
    $index = Get-InstanceIndex 'Select instance to launch'
    if (-not $index) { return }

    # --- header + current state ---
    $instName = "Instance $index"
    $running = $false
    try {
        $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($info.$index) { $info = $info.$index }
        if ($info.name) { $instName = $info.name }
        if ($info.is_android_started -eq $true -or $info.is_process_started -eq $true) { $running = $true }
    } catch { Write-Debug "pre-launch info read failed: $($_.Exception.Message)" }

    # 'Name | instance N' once the name is known, plain 'instance N' otherwise.
    $context = if ($instName -like 'Instance *') { (T 'instance {0}') -f $index } else { "$instName | " + ((T 'instance {0}') -f $index) }
    $null = Write-ScreenFrame -Title 'Launch emulator:' -Context $context

    if ($running) {
        Write-ScreenStatus -State 'ALREADY RUNNING ✓' -Tone Green -Detail 'nothing to do'
        Write-Host ''
        Write-ScreenNote -Text 'The instance is up - no launch needed.' -Tone DarkGray
        Write-ScreenNote -Text 'Reconnect helpers: [A] adb connect, [F] verify.' -Tone DarkGray
        Write-Host ''
        return
    }

    # --- launch ---
    Write-ScreenStatus -State 'STOPPED ○' -Tone DarkGray -Detail 'launching...'
    Write-Host ''
    # Keep the reply: MuMu states a refused start there, and that sentence is
    # the only clue for the hint below (the info query just says stopped).
    $launchOut = @(& $MumuPath api -v $index launch_player 2>&1)
    $launchText = $launchOut -join "`n"
    $launchOut | ForEach-Object { Write-Host "    $_" }

    if (Test-MumuRuntimeFailure -Text $launchText) {
        Write-ScreenNote -Text 'The VM did not start - MuMu rejected its runtime environment.' -Tone Red
        Write-MumuLaunchFailureHint -Text $launchText
        Write-Host ''
        return
    }

    Write-ScreenStep -Text 'Waiting for Android boot (up to 120 s)...'
    $ok = Wait-Boot -Index $index
    if (-not $ok) {
        Write-ScreenNote -Text 'Boot did not complete - check [1] instance info.' -Tone Red
        Write-MumuLaunchFailureHint -Text $launchText
        Write-Host ''
        return
    }
    Write-ScreenNote -Text 'Instance is running' -Tone Green
    # A booted Android can still be showing 'System UI isn't responding': the
    # manager's reply carries no guest lines, so the guest log is read once.
    # Only real ANR text produces the hint - silence is the normal outcome.
    $anrHints = @(Get-MumuGuestAnrHint -Text $launchText)
    if ($anrHints.Count -eq 0) { $anrHints = @(Get-MumuGuestAnrFromLogcat -Index $index) }
    if ($anrHints.Count -gt 0) {
        Write-ScreenNote -Text 'The guest reported an unresponsive app right after boot.' -Tone Red
        foreach ($line in $anrHints) { Write-ScreenNote -Text $line -Tone Yellow }
    }
    Apply-SavedSim -Index $index
    Write-Host ''
    Write-ScreenNote -Text 'Next: [6] apps, [7] settings, [S] screenshot, [RT] root.' -Tone DarkGray
}

function Stop-Emulator {
    $index = Get-InstanceIndex 'Select instance to shutdown'
    if (-not $index) { return }

    # --- header + current state ---
    $instName = "Instance $index"
    $running = $false
    try {
        $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($info.$index) { $info = $info.$index }
        if ($info.name) { $instName = $info.name }
        if ($info.is_android_started -eq $true -or $info.is_process_started -eq $true) { $running = $true }
    } catch { Write-Debug "pre-shutdown info read failed: $($_.Exception.Message)" }

    $context = if ($instName -like 'Instance *') { (T 'instance {0}') -f $index } else { "$instName | " + ((T 'instance {0}') -f $index) }
    $null = Write-ScreenFrame -Title 'Shutdown emulator:' -Context $context

    if (-not $running) {
        Write-ScreenStatus -State 'ALREADY STOPPED ○' -Tone DarkGray -Detail 'nothing to do'
        Write-Host ''
        Write-ScreenNote -Text 'The instance is down - no shutdown needed.' -Tone DarkGray
        Write-Host ''
        return
    }

    Write-ScreenStatus -State 'RUNNING ✓' -Tone Green -Detail 'shutting down...'
    Write-Host ''

    $output = & $MumuPath control -v $index shutdown 2>&1
    $outputStr = $output | Out-String
    if ($outputStr -match 'errcode') {
        Write-ScreenNote -Text 'control shutdown failed - trying the api fallback...' -Tone Yellow
        & $MumuPath api -v $index shutdown_player 2>&1 | ForEach-Object { Write-Host "    $_" }
    } else {
        $output | ForEach-Object { Write-Host "    $_" }
    }

    Start-Sleep -Seconds 3

    # --- verify honestly (info read, not blind success) ---
    $stopped = $true
    try {
        $after = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($after.$index) { $after = $after.$index }
        if ($after.is_android_started -eq $true -or $after.is_process_started -eq $true) { $stopped = $false }
    } catch { Write-Debug "post-shutdown info read failed: $($_.Exception.Message)" }

    if ($stopped) {
        Write-ScreenNote -Text 'Instance is shut down' -Tone Green
    } else {
        Write-ScreenNote -Text 'Instance still reports running - check [1] info.' -Tone Red
    }
    Write-Host ''
}

function Restart-Emulator {
    $index = Get-InstanceIndex 'Select instance to restart'
    if (-not $index) { return }

    # --- header + current state ---
    $instName = "Instance $index"
    $running = $false
    try {
        $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($info.$index) { $info = $info.$index }
        if ($info.name) { $instName = $info.name }
        if ($info.is_android_started -eq $true -or $info.is_process_started -eq $true) { $running = $true }
    } catch { Write-Debug "pre-restart info read failed: $($_.Exception.Message)" }

    $context = if ($instName -like 'Instance *') { (T 'instance {0}') -f $index } else { "$instName | " + ((T 'instance {0}') -f $index) }
    $null = Write-ScreenFrame -Title 'Restart emulator:' -Context $context

    if ($running) {
        Write-ScreenStatus -State 'RUNNING ✓' -Tone Green -Detail 'restarting...'
    } else {
        Write-ScreenStatus -State 'STOPPED ○' -Tone DarkGray -Detail 'starting...'
    }
    Write-Host ''

    Write-ScreenStep -Text 'Shutting down...'
    & $MumuPath api -v $index shutdown_player 2>&1 | Out-Null
    Write-ScreenStep -Text 'Waiting for the main service...'
    Start-Sleep -Seconds 5

    Write-ScreenStep -Text 'Launching...'
    $launchOut = @(& $MumuPath api -v $index launch_player 2>&1)
    $launchText = $launchOut -join "`n"
    $launchOut | ForEach-Object { Write-Host "    $_" }

    if (Test-MumuRuntimeFailure -Text $launchText) {
        Write-ScreenNote -Text 'The VM did not start - MuMu rejected its runtime environment.' -Tone Red
        Write-MumuLaunchFailureHint -Text $launchText
        Write-Host ''
        return
    }

    Write-ScreenStep -Text 'Waiting for Android boot (up to 120 s)...'
    $ok = Wait-Boot -Index $index
    if (-not $ok) {
        Write-ScreenNote -Text 'Boot did not complete - check [1] instance info.' -Tone Red
        Write-MumuLaunchFailureHint -Text $launchText
        Write-Host ''
        return
    }
    Write-ScreenNote -Text 'Instance is running' -Tone Green
    # A booted Android can still be showing 'System UI isn't responding': the
    # manager's reply carries no guest lines, so the guest log is read once.
    # Only real ANR text produces the hint - silence is the normal outcome.
    $anrHints = @(Get-MumuGuestAnrHint -Text $launchText)
    if ($anrHints.Count -eq 0) { $anrHints = @(Get-MumuGuestAnrFromLogcat -Index $index) }
    if ($anrHints.Count -gt 0) {
        Write-ScreenNote -Text 'The guest reported an unresponsive app right after boot.' -Tone Red
        foreach ($line in $anrHints) { Write-ScreenNote -Text $line -Tone Yellow }
    }
    Apply-SavedSim -Index $index
    Write-Host ''
    Write-ScreenNote -Text 'Next: [6] apps, [7] settings, [S] screenshot, [RT] root.' -Tone DarkGray
}

function Get-PathSizeMb {
    # Folder size in MB for the repair confirmation, so 'delete this' comes
    # with a number instead of a bare path. Best-effort: an unreadable or
    # missing folder reports 0 rather than failing the screen.
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return 0 }
    $sum = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum).Sum
    if (-not $sum) { return 0 }
    return [Math]::Round(($sum / 1MB), 1)
}

function Get-MumuDeviceRepairPlan {
    # Everything [RF] is about to touch, resolved and listed BEFORE anything
    # is deleted: the 15.x device engine folder (nx_device\<version>) and the
    # instance folder(s) under vms for one index. Read-only - no process is
    # started and nothing is written - so the tests can pin the recipe against
    # a fixture tree. -InstallRoot / -VmsRoot / -AndroidVersion are the seams
    # that skip the lookups.
    param(
        [string]$Index = '',
        [string]$InstallRoot = '',
        [string]$VmsRoot = '',
        [string]$AndroidVersion = '',
        [string]$ManagerPath = '',
        # Indexes the manager currently lists. A listed index with no vms folder
        # is a ghost entry, and it is repairable - see below.
        [string[]]$KnownIndexes = @()
    )
    $result = [pscustomobject]@{
        Ok             = $false
        Reason         = ''
        HasData        = $false
        Index          = $Index
        InstallRoot    = ''
        VmsRoot        = ''
        DeviceVersion  = ''
        DeviceDir      = ''
        InstanceDirs   = @()
        AndroidVersion = ''
        CreateVer      = 'auto'
    }

    if (-not $InstallRoot) {
        $manager = if ($ManagerPath) { $ManagerPath } else { Get-MuMuActiveManagerPath }
        if ($manager) {
            $mgrDir = Split-Path -Parent $manager
            # The manager lives in nx_main (6.x) or shell (legacy); both sit
            # directly under the install root, nx_device next to them.
            if ((Split-Path -Leaf $mgrDir) -in @('nx_main', 'shell')) {
                $InstallRoot = Split-Path -Parent $mgrDir
            } else {
                $InstallRoot = $mgrDir
            }
        }
    }
    if (-not $InstallRoot -or -not (Test-Path -LiteralPath $InstallRoot -PathType Container)) {
        $result.Reason = 'MuMu install folder not found - pick the install with [IN] first.'
        return $result
    }
    $result.InstallRoot = $InstallRoot

    if (-not $VmsRoot) { $VmsRoot = Join-Path $InstallRoot 'vms' }
    $result.VmsRoot = $VmsRoot

    $devRoot = Join-Path $InstallRoot 'nx_device'
    if (-not (Test-Path -LiteralPath $devRoot -PathType Container)) {
        $result.Reason = "No device engine folder at $devRoot - this repair is for the 15.x layout."
        return $result
    }

    # Which engine folder? The one matching the version the manager runs for
    # this index wins; otherwise the newest name (the manager's own pick).
    if (-not $AndroidVersion -and $Index) {
        $AndroidVersion = Get-MuMuInstanceAndroidVersion -Index $Index -ManagerPath $ManagerPath
    }
    $deviceDir = ''
    $deviceVer = ''
    if ($AndroidVersion) {
        $cand = Join-Path $devRoot $AndroidVersion
        if (Test-Path -LiteralPath $cand -PathType Container) { $deviceDir = $cand; $deviceVer = $AndroidVersion }
    }
    if (-not $deviceDir) {
        $newest = @(Get-ChildItem -LiteralPath $devRoot -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending)[0]
        if ($newest) { $deviceDir = $newest.FullName; $deviceVer = $newest.Name }
    }
    if (-not $deviceDir) {
        $result.Reason = "No version folder under $devRoot - nothing to rebuild."
        return $result
    }
    $result.DeviceDir = $deviceDir
    $result.DeviceVersion = $deviceVer
    $result.AndroidVersion = if ($AndroidVersion) { $AndroidVersion } else { $deviceVer }
    $verMatch = [regex]::Match($deviceVer, '^(\d+)')
    $result.CreateVer = if ($verMatch.Success) { $verMatch.Groups[1].Value } else { 'auto' }

    if (-not $Index) {
        $result.Reason = 'No instance selected.'
        return $result
    }
    if (-not ($VmsRoot -and (Test-Path -LiteralPath $VmsRoot -PathType Container))) {
        $result.Reason = "No vms folder at $VmsRoot - nothing to delete there."
        return $result
    }
    $instanceDirs = @(Get-MuMuInstanceDir -Index $Index -VmsRoot $VmsRoot -AndroidVersion $result.AndroidVersion -NoVersionQuery)
    $result.InstanceDirs = $instanceDirs
    $result.HasData = ($instanceDirs.Count -gt 0)
    if ($instanceDirs.Count -eq 0) {
        # A device the manager still lists while its vms folder is gone is a
        # ghost, not a healthy install: 'delete -v <index>' unregisters it and
        # create rebuilds it. Refusing here left such a device unrecoverable
        # from the menu (seen live: 'test' spun forever with no data folder).
        if ($KnownIndexes -notcontains [string]$Index) {
            $result.Reason = "No vms folder for instance $Index under $VmsRoot - the manager may not list it."
            return $result
        }
    }

    $result.Ok = $true
    return $result
}

function Get-MumuRepairFailureHint {
    # What the repair can still do after a failed step. -Step names the stage
    # that failed (stop/delete/create), so the advice matches the failure
    # instead of a generic 'try again'. Nothing is guessed: a delete failure
    # only blames a lock when the error says so, and create reuses the same
    # runtime-environment explanation the launch screens print.
    param(
        [string]$Step = '',
        [string]$Text = ''
    )
    $t = [string]$Text
    switch ($Step) {
        'stop' {
            return @(
                'The instance still reports running, so nothing was deleted.'
                'Quit MuMu completely (tray icon > Quit), then run [RF] again.'
            )
        }
        'delete' {
            # No 'the folders are gone' line here: this hint is built before the
            # caller knows what actually happened on disk, and it used to claim
            # the folders were deleted even when the very first one failed.
            # The caller reports which paths are gone; this only explains why.
            $hints = @()
            if ($t -match '(?i)being used by another process|access is denied|отказано в доступе|используется другим процессом') {
                $hints += 'A MuMu process still holds these files - quit MuMu (tray icon > Quit) and run [RF] again.'
            } else {
                $hints += 'Check the path above and that MuMu is closed, then try again.'
            }
            return $hints
        }
        'create' {
            # errcode 60014 'android engine not installed' means the runtime for
            # that Android version has no nx_device\<ver> folder at all - advice
            # about VT-x would send the user after the wrong cause.
            if ($t -match '(?i)60014|android engine not installed') {
                return @(
                    'MuMu reports that the Android engine is not installed - its nx_device\<version> folder is missing.'
                    'Reinstall MuMu (run its installer and let it repair the install) to get the engine back, then create the device again.'
                    '[5] Create new emulator can build a device now for any version whose engine is still installed under nx_device.'
                )
            }
            $launchHints = @(Get-MumuLaunchFailureHint -Text $t)
            if ($launchHints.Count -gt 0) { return $launchHints }
            return @(
                'MuMu create did not say why - read its output above.'
                'If the new device still refuses to start: check VT-x/AMD-V (Task Manager > Performance > CPU) and turn off Hyper-V/VBS plus Core Isolation > Memory integrity, then reboot.'
            )
        }
        default { return @() }
    }
}

# Stops MuMu's own processes so a repair can delete a folder they hold open.
# MuMu ships no process called 'MuMuPlayer': the device runtime is
# MuMuNxDevice.exe and adb.exe living INSIDE nx_device\15.0, plus the manager
# process (MuMuNxMain.exe) that writes the graphics logs. Matching on the
# executable's own path is the only reliable way to find them.
# $ScopePaths limits the sweep to processes running from those folders; an
# empty list means every process under $Root. Returns the 'Name (PID)' list.
function Close-MumuProcesses {
    param(
        [Parameter(Mandatory = $true)] [string]$Root,
        [string[]]$ScopePaths = @()
    )
    $stopped = @()
    if (-not $Root) { return $stopped }
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        if (-not $p -or $p.Id -eq $PID) { continue }
        $exe = ''
        try { $exe = [string]$p.Path } catch { $exe = '' }
        if (-not $exe) { continue }
        if (-not $exe.StartsWith($Root, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($ScopePaths.Count -gt 0) {
            $inScope = $false
            foreach ($sp in $ScopePaths) {
                if ($sp -and $exe.StartsWith($sp, [System.StringComparison]::OrdinalIgnoreCase)) { $inScope = $true; break }
            }
            if (-not $inScope) { continue }
        }
        $stopped += ("{0} ({1})" -f $p.ProcessName, $p.Id)
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
    return $stopped
}

# Opens the native window (mumu-ui.ps1) that ships next to this script. WPF
# needs an STA host, so it goes to its own process instead of being dot-sourced
# into this one; the menu keeps running in the console.
function Show-MumuUi {
    $uiPath = Join-Path $ScriptDir 'mumu-ui.ps1'
    if (-not (Test-Path -LiteralPath $uiPath -PathType Leaf)) {
        Write-Host ("  " + (T 'mumu-ui.ps1 not found next to this script ({0}).') -f $ScriptDir) -ForegroundColor Red
        return
    }
    $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
    try {
        Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $uiPath) | Out-Null
        Write-Host (T '  MuMu Manager window opened.') -ForegroundColor Green
    } catch {
        Write-Host (T '  Could not open the window: {0}' -f $_.Exception.Message) -ForegroundColor Red
    }
}

function Repair-MumuDevice {
    # [RF]: the repair that actually cleared MuMu's 'abnormal runtime
    # environment' refusal (its Restore button did not): close the emulator,
    # delete the device engine folder and the instance folder under vms, then
    # create the device again. Deletes only what Get-MumuDeviceRepairPlan
    # listed, only after an explicit YES, and reports which stage failed.
    $manager = Get-MuMuActiveManagerPath
    if (-not ($manager -and (Test-Path -LiteralPath $manager -PathType Leaf))) {
        Write-Host 'MuMuManager.exe not found - pick a valid install with [IN].' -ForegroundColor Red
        return
    }

    $index = Get-InstanceIndex 'Select instance to repair'
    if (-not $index) { return }

    $knownIndexes = @()
    try {
        $allPre = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        if ($allPre) { $knownIndexes = @($allPre.PSObject.Properties.Name) }
    } catch { Write-Debug "repair index scan failed: $($_.Exception.Message)" }
    # The index was just picked from the manager's own instance list, so it
    # exists even if the scan above timed out (seen live: a slow manager reply
    # made [RF] refuse a device that was right there in the list).
    if ($knownIndexes -notcontains [string]$index) { $knownIndexes += [string]$index }
    $plan = Get-MumuDeviceRepairPlan -Index $index -ManagerPath $manager -KnownIndexes $knownIndexes
    $body = Write-ScreenFrame -Title 'Repair device:' -Context "instance $index"
    if (-not $plan.Ok) {
        Write-ScreenNote -Text $plan.Reason -Tone Red
        Write-Host ''
        return
    }

    $name = "Instance $index"
    try {
        $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($info.$index) { $info = $info.$index }
        if ($info.name) { $name = [string]$info.name }
    } catch { Write-Debug "repair info read failed: $($_.Exception.Message)" }

    Write-ScreenNote -Text "Rebuilds the VM of '$name' the way that fixes MuMu's runtime-environment refusal." -Tone Yellow
    Write-MenuGroup -Title 'Will be deleted' -Width $body
    if (-not $plan.HasData) {
        Write-ScreenNote -Text 'Its vms folder is already gone - the stale entry is removed and the device rebuilt.' -Tone DarkGray
    }
    foreach ($dir in @($plan.InstanceDirs)) {
        if (-not $dir) { continue }
        Write-Host '  ✗ ' -ForegroundColor Red -NoNewline
        Write-Host ("{0}  ({1} MB)" -f $dir, (Get-PathSizeMb -Path $dir)) -ForegroundColor Gray
    }
    # The engine folder is NOT device data: nx_device\<ver> is the Android
    # runtime shared by every instance of that version. Deleting it made
    # 'MuMuManager create' answer errcode 60014 'android engine not installed'
    # and left the machine unable to create any device until MuMu was
    # reinstalled (seen live on 15.0, 3.0 GB).
    Write-Host ''
    Write-ScreenNote -Text ("Then a new Android {0} device is created with MuMuManager create." -f $plan.CreateVer) -Tone DarkGray
    Write-ScreenNote -Text 'Restore on the MuMu error screen does not fix this (checked), so the device data is deleted.' -Tone Yellow
    Write-Host ''

    # Case-insensitive on purpose: the gate exists to force a deliberate
    # confirmation, not to punish someone who typed 'yes' (observed live: a
    # lowercase 'yes' silently cancelled a repair the user had asked for).
    $confirm = (Read-Host 'Type YES (any case) to repair').Trim()
    if ($confirm -ne 'YES') {
        Write-ScreenNote -Text ("Cancelled (got '{0}', expected YES) - nothing was deleted." -f $confirm) -Tone Yellow
        Write-Host ''
        return
    }

    # --- stage 1: close the emulator, verify it is really down ---
    Write-ScreenStep -Text 'Closing the emulator...'
    & $MumuPath control -v $index shutdown 2>&1 | Out-Null
    Start-Sleep -Seconds 3
    $running = $false
    try {
        $after = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($after.$index) { $after = $after.$index }
        if ($after.is_android_started -eq $true -or $after.is_process_started -eq $true) { $running = $true }
    } catch { Write-Debug "post-shutdown info read failed: $($_.Exception.Message)" }
    if ($running) {
        Write-ScreenNote -Text 'The instance is still running - nothing was deleted.' -Tone Red
        foreach ($hint in @(Get-MumuRepairFailureHint -Step 'stop')) { Write-ScreenNote -Text $hint -Tone Yellow }
        Write-Host ''
        return
    }

    # --- stage 2: remove the device through the manager ---
    # 'MuMuManager delete' is the only removal that also unregisters the device.
    # Deleting folders by hand left a ghost the manager kept listing and MuMu
    # rendered as an endless spinner (seen live: 'test' stayed in the device
    # list while vms\MuMuPlayerGlobal-15.0-2 no longer existed).
    Write-ScreenStep -Text 'Deleting the device...'
    $deleteError = ''
    $deletedDirs = @()
    $deleteOut = @(& $MumuPath delete -v $index 2>&1)
    $deleteText = ($deleteOut -join ' ').Trim()
    if ($deleteText) { Write-Host "    $deleteText" -ForegroundColor DarkGray }
    Start-Sleep -Seconds 2
    $stillListed = $false
    try {
        $post = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        if ($post) { $stillListed = @($post.PSObject.Properties.Name) -contains [string]$index }
    } catch { Write-Debug "post-delete info read failed: $($_.Exception.Message)" }
    if (-not $stillListed) {
        Write-ScreenNote -Text "MuMu removed instance $index." -Tone Green
    }
    # Fallback, for a manager without 'delete': remove the vms folder by hand.
    # Deliberately small - one pass, one retry after closing what holds the
    # folder, then report. Only folders under vms go: nx_device\<ver> is the
    # Android runtime shared by every instance of that version.
    $targets = @()
    if ($stillListed) {
        Write-ScreenStep -Text 'Removing the device folders instead...'
        $targets = @($plan.InstanceDirs | Where-Object { $_ })
        if ($targets.Count -eq 0) {
            $deleteError = "MuMuManager delete did not remove instance $index and there is no vms folder left to delete."
        }
        foreach ($dir in $targets) {
            try {
                Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop
                Write-ScreenNote -Text "Deleted $dir" -Tone Green
                $deletedDirs += $dir
            } catch {
                # A running MuMu keeps log files open inside the tree, so close
                # what it launched from these folders and retry once. Nothing
                # is closed while another device runs.
                $otherRunning = $false
                try {
                    $allInst = & $MumuPath info -v all 2>$null | ConvertFrom-Json
                    foreach ($prop in $allInst.PSObject.Properties) {
                        if ($prop.Name -eq [string]$index) { continue }
                        if ($prop.Value.is_process_started -eq $true -or $prop.Value.is_android_started -eq $true) { $otherRunning = $true }
                    }
                } catch { Write-Debug "repair instance scan failed: $($_.Exception.Message)" }
                $closed = @()
                if (-not $otherRunning) { $closed = @(Close-MumuProcesses -Root $plan.InstallRoot -ScopePaths $targets) }
                if ($closed.Count -gt 0) {
                    Write-ScreenNote -Text ("MuMu held the folder open - closed: {0}" -f ($closed -join ', ')) -Tone Yellow
                    Start-Sleep -Seconds 3
                }
                try {
                    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop
                    Write-ScreenNote -Text "Deleted $dir" -Tone Green
                    $deletedDirs += $dir
                } catch {
                    $deleteError = $_.Exception.Message
                    Write-ScreenNote -Text ("Could not delete {0}: {1}" -f $dir, $deleteError) -Tone Red
                    break
                }
            }
        }
    }
    if ($deleteError) {
        # Report the disk as it is, not as the plan hoped: a failure on the
        # first folder used to claim the folders had been deleted, which scared
        # the user about data that was never touched.
        $remaining = @($targets | Where-Object { Test-Path -LiteralPath $_ })
        Write-Host ''
        foreach ($dir in $remaining) { Write-ScreenNote -Text "Still there: $dir" -Tone Yellow }
        if ($deletedDirs.Count -eq 0) {
            Write-ScreenNote -Text 'Nothing was deleted - the device is exactly as it was.' -Tone Yellow
        } else {
            Write-ScreenNote -Text ("{0} of {1} folder(s) are gone - the device is incomplete until create succeeds." -f $deletedDirs.Count, $targets.Count) -Tone Red
        }
        foreach ($hint in @(Get-MumuRepairFailureHint -Step 'delete' -Text $deleteError)) { Write-ScreenNote -Text $hint -Tone Yellow }
        Write-Host ''
        return
    }

    # --- stage 3: create the device again, verified by the instance diff ---
    $before = @()
    try {
        $pre = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        $before = @($pre.PSObject.Properties.Name)
    } catch { Write-Debug "pre-create info read failed: $($_.Exception.Message)" }

    Write-ScreenStep -Text ("Creating a new Android {0} device..." -f $plan.CreateVer)
    $createOut = @(& $MumuPath create -ver $plan.CreateVer 2>&1)
    $createText = $createOut -join "`n"
    $createOut | ForEach-Object { Write-Host "    $_" }

    $newIndexes = @()
    try {
        $post = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        $afterKeys = @($post.PSObject.Properties.Name)
        $newIndexes = @($afterKeys | Where-Object { $before -notcontains $_ })
    } catch { Write-Debug "post-create info read failed: $($_.Exception.Message)" }

    Write-Host ''
    if ($newIndexes.Count -gt 0) {
        Write-ScreenNote -Text ("Device recreated as instance {0}." -f ($newIndexes -join ', ')) -Tone Green
        Write-ScreenNote -Text 'Next: [2] Launch it and check that Android boots.' -Tone DarkGray
        Write-Host ''
        return
    }
    Write-ScreenNote -Text 'No new instance appeared - the device was not recreated.' -Tone Red
    foreach ($hint in @(Get-MumuRepairFailureHint -Step 'create' -Text $createText)) { Write-ScreenNote -Text $hint -Tone Yellow }
    Write-Host ''
}

function New-Emulator {
    Write-Host ''
    Write-Host 'Android version:' -ForegroundColor White
    Write-Host '  [1] Auto (recommended)' -ForegroundColor Yellow
    Write-Host '  [2] Android 12' -ForegroundColor Yellow
    Write-Host '  [3] Android 15' -ForegroundColor Yellow
    $choice = Read-Host (T 'Select version [1-3, Enter = 1]')
    $ver = switch ($choice) {
        '2' { '12' }
        '3' { '15' }
        default { 'auto' }
    }
    $verLabel = if ($ver -eq 'auto') { T 'Auto (recommended)' } else { "Android $ver" }

    # --- instance snapshot before create: the new index is detected by diff, not by blind success ---
    $before = @()
    try {
        $preInfo = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        $before = @($preInfo.PSObject.Properties.Name)
    } catch { Write-Debug "pre-create info read failed: $($_.Exception.Message)" }

    Write-Host ''
    Write-Host '  ┌─────────────────────────────────────────────┐' -ForegroundColor Cyan
    Write-Host ('  │  ' + (((T 'Create emulator: {0}') -f $verLabel).PadRight(25)) + '│') -ForegroundColor Cyan
    Write-Host '  └─────────────────────────────────────────────┘' -ForegroundColor Cyan
    Write-Host ''

    Write-Host '    ● Creating instance...' -ForegroundColor White
    & $MumuPath create -ver $ver 2>&1 | ForEach-Object { Write-Host "      $_" }

    # --- honest outcome: re-read and diff against the snapshot ---
    $newIndexes = @()
    try {
        $allInfo = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        $afterKeys = @($allInfo.PSObject.Properties.Name)
        $newIndexes = @($afterKeys | Where-Object { $before -notcontains $_ })
    } catch { Write-Debug "post-create info read failed: $($_.Exception.Message)" }

    Write-Host ''
    if ($newIndexes.Count -gt 0) {
        Write-Host ('    ' + ((T '✓ Instance {0} created') -f ($newIndexes -join ', '))) -ForegroundColor Green
    } else {
        Write-Host '    ✗ No new instance appeared - check the output above.' -ForegroundColor Red
        return
    }

    Write-Host ''
    Write-Host '    Current instances:' -ForegroundColor Yellow
    foreach ($key in $allInfo.PSObject.Properties.Name) {
        $inst = $allInfo.$key
        $state = Get-PlayerStateLabel ([string]$inst.player_state)
        $marker = if ($newIndexes -contains $key) { ' ' + (T '<-- new') } else { '' }
        Write-Host ("      [{0}] {1} - {2}{3}" -f $key, $inst.name, (T $state), $marker) -ForegroundColor White
    }
    Write-Host ''
    Write-Host '    Next: [2] launch it, or [R] delete if unwanted.' -ForegroundColor DarkGray
}

function Copy-Emulator {
    $index = Get-InstanceIndex 'Select instance to clone'
    if (-not $index) { return }
    Write-Host ''
    Write-Host ((T 'Cloning instance {0}...') -f $index) -ForegroundColor Cyan

    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    $name = $info.name
    Write-Host ((T 'Source: [{0}] {1}') -f $index, $name) -ForegroundColor DarkGray

    try {
        $output = & $MumuPath clone -v $index 2>&1
        Write-Host $output
        Write-Host ''
        Write-Host 'Clone completed!' -ForegroundColor Green
        Write-Host ''
        Write-Host 'Current instances:' -ForegroundColor Yellow
        $allInfo = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        foreach ($key in $allInfo.PSObject.Properties.Name) {
            $inst = $allInfo.$key
            $state = Get-PlayerStateLabel ([string]$inst.player_state)
            $marker = if ($key -eq $index) { ' ' + (T '<-- source') } else { '' }
            Write-Host ("  [{0}] {1} - {2}{3}" -f $key, $inst.name, (T $state), $marker) -ForegroundColor White
        }
    } catch {
        Write-Host ((T 'Clone failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
    }
}

function Remove-Emulator {
    $index = Get-InstanceIndex 'Select instance to DELETE'
    if (-not $index) { return }
    Write-Host ''
    Write-Host ((T 'WARNING: This will permanently delete instance {0}!') -f $index) -ForegroundColor Red
    $confirm = Read-Host (T 'Type YES to confirm')
    if ($confirm -ne 'YES') {
        Write-Host 'Cancelled.' -ForegroundColor Yellow
        return
    }
    Write-Host ((T 'Deleting instance {0}...') -f $index) -ForegroundColor Cyan
    try {
        # Shutdown first if running
        & $MumuPath control -v $index shutdown 2>&1 | Out-Null
        Start-Sleep -Seconds 2
        & $MumuPath delete -v $index 2>&1 | Out-Null
        Write-Host 'Instance deleted!' -ForegroundColor Green
    } catch {
        Write-Host ((T 'Delete failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
    }
}

function Rename-Emulator {
    $index = Get-InstanceIndex 'Select instance to rename'
    if (-not $index) { return }
    Write-Host ''
    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    $oldName = $info.name
    Write-Host ((T 'Current name: {0}') -f $oldName) -ForegroundColor DarkGray
    $newName = (Read-Host (T 'Enter new name')).Trim()
    if (-not $newName) {
        Write-Host 'Cancelled.' -ForegroundColor Yellow
        return
    }
    Write-Host ((T "Renaming to '{0}'...") -f $newName) -ForegroundColor Cyan

    $job = Start-Job -ScriptBlock {
        param($mp, $idx, $nm)
        $out = & $mp rename -v $idx -n $nm 2>&1 | Out-String
        "EXIT:$LASTEXITCODE`n$out"
    } -ArgumentList $MumuPath, $index, $newName

    try {
        if (Wait-Job $job -Timeout 15) {
            $result = [string](Receive-Job $job)
            if ($result -match '"errcode"\s*:\s*0') {
                Write-Host ((T "Renamed to '{0}'!") -f $newName) -ForegroundColor Green
            } elseif ($result.Trim()) {
                $msg = ($result -replace 'EXIT:-?\d+', '').Trim()
                try {
                    $parsed = $msg | ConvertFrom-Json
                    if ($parsed.errmsg) { $msg = $parsed.errmsg }
                } catch {
                    Write-Host ((T 'Rename failed: {0}') -f $msg) -ForegroundColor Red
                }
            } else {
                Write-Host 'Renamed.' -ForegroundColor Green
            }
        } else {
            Stop-Job $job
            & taskkill /IM MuMuManager.exe /F 2>&1 | Out-Null
            Write-Host 'Rename timed out (emulator service did not respond).' -ForegroundColor Red
        }
    } catch {
        Write-Host ((T 'Rename error: {0}') -f $_.Exception.Message) -ForegroundColor Red
    } finally {
        Remove-Job $job -Force -ErrorAction SilentlyContinue
    }
}

function Clear-AppData {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''
    $package = (Read-Host 'Enter package name').Trim()
    if (-not $package) { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
    Write-Host "This will erase ALL data of '$package' on instance $index (app resets to first launch)." -ForegroundColor Yellow
    $confirm = Read-Host 'Type YES to confirm'
    if ($confirm -cne 'YES') { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
    Write-Host "Clearing data for $package..." -ForegroundColor Cyan
    & $MumuPath adb --vmindex $index --cmd "shell pm clear $package" 2>&1 | Out-Null
    Write-Host 'Done!' -ForegroundColor Green
}

function Stop-App {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''
    $package = (Read-Host 'Enter package name').Trim()
    if (-not $package) { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
    Write-Host "Force stopping $package..." -ForegroundColor Cyan
    & $MumuPath adb --vmindex $index --cmd "shell am force-stop $package" 2>&1 | Out-Null
    Write-Host 'Done!' -ForegroundColor Green
}

function Start-App {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''
    $package = (Read-Host 'Enter package name').Trim()
    if (-not $package) { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
    Write-Host "Starting $package..." -ForegroundColor Cyan
    & $MumuPath adb --vmindex $index --cmd "shell monkey -p $package -c android.intent.category.LAUNCHER 1" 2>&1 | Out-Null
    Write-Host 'Done!' -ForegroundColor Green
}

function Backup-EmulatorData {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''

    $vmsRoot = Get-MuMuVmsRoot
    # The index alone is ambiguous (12.0-0 and 15.0-0 are both index 0);
    # the manager's own android_version decides which folder is live.
    $candidates = @(Get-MuMuInstanceDir -Index $index -VmsRoot $vmsRoot)

    Write-Host (T 'Instance data folder:') -ForegroundColor Cyan
    if ($candidates.Count -gt 0) {
        for ($i = 0; $i -lt $candidates.Count; $i++) {
            Write-Host "  [$($i + 1)] $($candidates[$i])" -ForegroundColor White
        }
        $src = $candidates[0]
        if ($candidates.Count -gt 1) {
            $sel = Read-Host 'Select folder (number)'
            if ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $candidates.Count) {
                $src = $candidates[[int]$sel - 1]
            }
        }
    } else {
        Write-Host ((T '  Not found under {0}') -f $vmsRoot) -ForegroundColor Yellow
        $src = (Read-Host 'Enter folder path manually').Trim()
    }

    $custom = (Read-Host 'Press Enter to use this folder, or type a different path').Trim()
    if ($custom) { $src = $custom }

    if (-not ($src -and (Test-Path -LiteralPath $src))) {
        Write-Host ((T 'Folder not found: {0}') -f $src) -ForegroundColor Red
        return
    }

    $size = (Get-ChildItem -LiteralPath $src -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    Write-Host ("  Size: {0:N2} GB" -f ($size / 1GB)) -ForegroundColor DarkGray

    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    if ($info.is_process_started) {
        Write-Host ''
        Write-Host (T 'WARNING: instance is running. Backup may be inconsistent.') -ForegroundColor Yellow
        $ans = Read-Host 'Shutdown instance before backup? (Y/n)'
        if ($ans -ne 'n' -and $ans -ne 'N') {
            Write-Host 'Shutting down...' -ForegroundColor Cyan
            & $MumuPath control -v $index shutdown 2>&1 | Out-Null
            $tries = 0
            do {
                Start-Sleep -Seconds 3
                $tries++
                $st = (& $MumuPath info -v $index 2>$null | ConvertFrom-Json).is_process_started
            } while ($st -eq $true -and $tries -lt 20)
            if ($st -eq $true) {
                Write-Host (T 'Instance did not stop in time. Backup cancelled.') -ForegroundColor Red
                return
            }
        }
    }

    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $dest = Join-Path $ScriptDir "backups\emu_${index}_$stamp"
    New-Item -ItemType Directory -Path $dest -Force | Out-Null

    Write-Host ''
    Write-Host ((T 'Backing up to {0} ...') -f $dest) -ForegroundColor Cyan
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    & robocopy $src $dest /E /NDL /NJH /NP /R:1 /W:1 | Out-Null
    $code = $LASTEXITCODE
    $sw.Stop()

    if ($code -ge 8) {
        Write-Host ((T 'Backup FAILED (robocopy exit code {0})') -f $code) -ForegroundColor Red
        return
    }

    $copied = (Get-ChildItem -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    Write-Host ''
    Write-Host ("Backup complete! {0:N2} GB copied in {1:mm\:ss}" -f ($copied / 1GB), $sw.Elapsed) -ForegroundColor Green
    Write-Host ((T 'Location: {0}') -f $dest) -ForegroundColor DarkGray

    $ans = Read-Host 'Create compressed archive? (y/N)'
    if ($ans -ne 'y' -and $ans -ne 'Y') { return }

    $archive = "$dest.zip"
    Write-Host (T 'Archiving (this may take a while)...') -ForegroundColor Cyan
    $sw2 = [System.Diagnostics.Stopwatch]::StartNew()
    $acode = 0
    $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (Test-Path $tarExe) {
        $parent = Split-Path $dest -Parent
        $leaf = Split-Path $dest -Leaf
        Push-Location $parent
        try {
            & $tarExe -a -cf $archive $leaf 2>&1 | Out-Null
            $acode = $LASTEXITCODE
        } finally {
            Pop-Location
        }
        Write-Host ''
    } else {
        try {
            Compress-Archive -Path (Join-Path $dest '*') -DestinationPath $archive -CompressionLevel Optimal -ErrorAction Stop
        } catch {
            Write-Host ((T 'Archiving FAILED: {0}') -f $_.Exception.Message) -ForegroundColor Red
            $acode = 1
        }
    }
    $sw2.Stop()

    if ($acode -ne 0 -or -not (Test-Path -LiteralPath $archive)) {
        Write-Host (T 'Archiving failed. Uncompressed folder copy kept.') -ForegroundColor Red
        return
    }

    $azip = (Get-Item -LiteralPath $archive).Length
    Write-Host ((T 'Archive: {0}') -f $archive) -ForegroundColor Green
    Write-Host ("  Size: {0:N2} GB ({1:N0}% of original), took {2:mm\:ss}" -f ($azip / 1GB), (($azip / $copied) * 100), $sw2.Elapsed)

    $del = Read-Host 'Delete uncompressed folder to free space? (Y/n)'
    if ($del -ne 'n' -and $del -ne 'N') {
        Remove-Item -LiteralPath $dest -Recurse -Force
        Write-Host (T 'Folder removed, archive kept.') -ForegroundColor DarkGray
    }
}

function Restore-EmulatorData {
    # Check both backup folders (backups/ for emulator data, backup/ for script updates)
    $backupDirs = @()
    $b1 = Join-Path $ScriptDir 'backups'
    $b2 = Join-Path $ScriptDir 'backup'
    if (Test-Path -LiteralPath $b1) { $backupDirs += $b1 }
    if (Test-Path -LiteralPath $b2) { $backupDirs += $b2 }

    if ($backupDirs.Count -eq 0) {
        Write-Host (T 'No backup folders found.') -ForegroundColor Yellow
        Write-Host "Expected: $b1 or $b2" -ForegroundColor DarkGray
        return
    }

    # Collect backup folders AND .zip archives from all backup dirs
    $entries = [System.Collections.ArrayList]::new()
    foreach ($backupRoot in $backupDirs) {
        $dirs = Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue
        foreach ($d in $dirs) {
            $null = $entries.Add([pscustomobject]@{
                Name = $d.Name
                Path = $d.FullName
                IsZip = $false
                Size = (Get-ChildItem -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                LastWriteTime = $d.LastWriteTime
            })
        }
        $zips = Get-ChildItem -LiteralPath $backupRoot -Filter '*.zip' -File -ErrorAction SilentlyContinue
        foreach ($z in $zips) {
            $null = $entries.Add([pscustomobject]@{
                Name = $z.Name
                Path = $z.FullName
                IsZip = $true
                Size = $z.Length
                LastWriteTime = $z.LastWriteTime
            })
        }
    } # end foreach backupRoot
    $entries = @($entries | Sort-Object LastWriteTime -Descending)

    if ($entries.Count -eq 0) {
        Write-Host (T 'No backups found.') -ForegroundColor Yellow
        return
    }

    Write-Host ''
    Write-Host (T 'Available backups:') -ForegroundColor Cyan
    Write-Host ''
    for ($i = 0; $i -lt $entries.Count; $i++) {
        $e = $entries[$i]
        $age = (Get-Date) - $e.LastWriteTime
        $ageStr = if ($age.TotalDays -ge 1) { "{0:N0}d ago" -f $age.TotalDays }
                  elseif ($age.TotalHours -ge 1) { "{0:N0}h ago" -f $age.TotalHours }
                  else { "{0:N0}m ago" -f $age.TotalMinutes }
        $instMatch = [regex]::Match($e.Name, 'emu_(\d+)_')
        $instLabel = if ($instMatch.Success) { "instance #$($instMatch.Groups[1].Value)" } else { 'unknown' }
        $typeTag = if ($e.IsZip) { 'ZIP' } else { 'DIR' }
        $sizeStr = if ($e.Size / 1GB -ge 1) { "{0:N2} GB" -f ($e.Size / 1GB) } else { "{0:N2} MB" -f ($e.Size / 1MB) }

        $tagColor = if ($e.IsZip) { 'Cyan' } else { 'DarkGray' }
        Write-Host "  [$($i + 1)] $($e.Name)" -NoNewline -ForegroundColor White
        Write-Host "  [$typeTag]" -ForegroundColor $tagColor
        Write-Host "       Instance: $instLabel  |  Size: $sizeStr  |  $ageStr" -ForegroundColor DarkGray
    }

    Write-Host ''
    $sel = Read-Host (T 'Select backup to restore (number)')
    if (-not ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $entries.Count)) {
        Write-Host (T 'Invalid selection.') -ForegroundColor Red
        return
    }
    $chosen = $entries[[int]$sel - 1]
    $isZipRestore = $chosen.IsZip

    # Show contents
    Write-Host ''
    Write-Host "Contents of $($chosen.Name):" -ForegroundColor Cyan

    if ($isZipRestore) {
        # Show zip contents
        $zipSize = '{0:N2} MB' -f ($chosen.Size / 1MB)
        Write-Host "  [ZIP] $($chosen.Name)  ($zipSize)" -ForegroundColor Cyan
        Write-Host ''
        Write-Host (T '  Extracting contents list...') -ForegroundColor DarkGray
        $tmpExtract = Join-Path $env:TEMP ("mumu_list_" + [Guid]::NewGuid().ToString('N'))
        try {
            $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
            if (Test-Path $tarExe) {
                New-Item -ItemType Directory -Path $tmpExtract -Force | Out-Null
                & $tarExe -xf $chosen.Path -C $tmpExtract 2>&1 | Out-Null
            } else {
                $zip = [System.IO.Compression.ZipFile]::OpenRead($chosen.Path)
                try {
                    foreach ($entry in $zip.Entries) {
                        $destPath = Join-Path $tmpExtract $entry.FullName
                        $dir = Split-Path $destPath -Parent
                        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                        if ($entry.Name) { [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destPath, $true) }
                    }
                } finally {
                    $zip.Dispose()
                }
            }
            $zipItems = Get-ChildItem -LiteralPath $tmpExtract -Recurse -ErrorAction SilentlyContinue | Select-Object -First 20
            $totalItems = (Get-ChildItem -LiteralPath $tmpExtract -Recurse -ErrorAction SilentlyContinue | Measure-Object).Count
            foreach ($item in $zipItems) {
                $rel = $item.FullName.Substring($tmpExtract.Length + 1)
                if ($item.PSIsContainer) {
                    Write-Host "  [DIR]  $rel" -ForegroundColor DarkGray
                } else {
                    $sz = '{0:N2} MB' -f ($item.Length / 1MB)
                    Write-Host "  [FILE] $rel  ($sz)" -ForegroundColor DarkGray
                }
            }
            if ($totalItems -gt 20) {
                Write-Host "  ... and $($totalItems - 20) more items" -ForegroundColor DarkGray
            }
        } catch {
            Write-Host "  Failed to list ZIP contents: $($_.Exception.Message)" -ForegroundColor Yellow
        } finally {
            if (Test-Path $tmpExtract) { Remove-Item -LiteralPath $tmpExtract -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } else {
        $items = Get-ChildItem -LiteralPath $chosen.Path -ErrorAction SilentlyContinue
        foreach ($item in $items) {
            if ($item.PSIsContainer) {
                $itemSize = (Get-ChildItem -LiteralPath $item.FullName -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                $sz = '{0:N2} GB' -f ($itemSize / 1GB)
                Write-Host "  [DIR]  $($item.Name)  ($sz)" -ForegroundColor DarkGray
            } else {
                $sz = '{0:N2} MB' -f ($item.Length / 1MB)
                Write-Host "  [FILE] $($item.Name)  ($sz)" -ForegroundColor DarkGray
            }
        }
    }

    # Extract instance index from name (folder or zip)
    $instMatch = [regex]::Match($chosen.Name, 'emu_(\d+)[_.]')
    $defaultIndex = if ($instMatch.Success) { $instMatch.Groups[1].Value } else { '' }

    Write-Host ''
    if ($defaultIndex) {
        Write-Host "Detected instance: #$defaultIndex" -ForegroundColor Cyan
        $indexInput = Read-Host "Press Enter for instance #$defaultIndex, or type a different index"
        $index = if ($indexInput.Trim()) { $indexInput.Trim() } else { $defaultIndex }
    } else {
        $index = Get-InstanceIndex 'Target instance index to restore into'
    }
    if (-not $index) { return }

    # Find target folder
    $vmsRoot = Get-MuMuVmsRoot
    $targets = @(Get-MuMuInstanceDir -Index $index -VmsRoot $vmsRoot)

    if ($targets.Count -gt 0) {
        $dest = $targets[0]
        if ($targets.Count -gt 1) {
            Write-Host ''
            Write-Host (T 'Multiple data folders found:') -ForegroundColor Yellow
            for ($i = 0; $i -lt $targets.Count; $i++) {
                Write-Host "  [$($i + 1)] $($targets[$i])" -ForegroundColor White
            }
            $tsel = Read-Host (T 'Select target folder (number)')
            if ($tsel -match '^\d+$' -and [int]$tsel -ge 1 -and [int]$tsel -le $targets.Count) {
                $dest = $targets[[int]$tsel - 1]
            }
        }
    } else {
        Write-Host "No data folder found for instance #$index under $vmsRoot" -ForegroundColor Yellow
        $dest = (Read-Host (T 'Enter target folder path')).Trim()
    }

    $customDest = (Read-Host "Press Enter to use: $dest`nOr type a different path").Trim()
    if ($customDest) { $dest = $customDest }

    if (-not ($dest -and (Test-Path -LiteralPath $dest))) {
        Write-Host "Target folder not found: $dest" -ForegroundColor Red
        return
    }

    # Check if instance is running
    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    if ($info.is_process_started) {
        Write-Host ''
        Write-Host (T 'WARNING: instance is running. Restore may be inconsistent or fail.') -ForegroundColor Yellow
        $ans = Read-Host (T 'Shutdown instance before restore? (Y/n)')
        if ($ans -ne 'n' -and $ans -ne 'N') {
            Write-Host (T 'Shutting down...') -ForegroundColor Cyan
            & $MumuPath control -v $index shutdown 2>&1 | Out-Null
            $tries = 0
            do {
                Start-Sleep -Seconds 3
                $tries++
                $st = (& $MumuPath info -v $index 2>$null | ConvertFrom-Json).is_process_started
            } while ($st -eq $true -and $tries -lt 20)
            if ($st -eq $true) {
                Write-Host (T 'Instance did not stop. Restore cancelled.') -ForegroundColor Red
                return
            }
            Write-Host (T 'Instance shut down.') -ForegroundColor Green
        }
    }

    # Confirm overwrite
    Write-Host ''
    Write-Host "Target: $dest" -ForegroundColor Cyan
    Write-Host (T 'All data in the target folder will be OVERWRITTEN.') -ForegroundColor Yellow
    $confirm = Read-Host (T 'Type YES to confirm restore')
    if ($confirm -ne 'YES') {
        Write-Host (T 'Restore cancelled.') -ForegroundColor Yellow
        return
    }

    # Optional: create safety backup of current data
    $safetyAns = Read-Host (T 'Create safety backup of current data first? (Y/n)')
    if ($safetyAns -ne 'n' -and $safetyAns -ne 'N') {
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $safetyDest = Join-Path $ScriptDir "backups\pre_restore_${index}_$stamp"
        New-Item -ItemType Directory -Path $safetyDest -Force | Out-Null
        Write-Host "  Safety backup -> $safetyDest" -ForegroundColor DarkGray
        & robocopy $dest $safetyDest /E /NDL /NJH /NP /R:1 /W:1 | Out-Null
        if ($LASTEXITCODE -lt 8) {
            Write-Host (T '  Safety backup complete.') -ForegroundColor Green
        } else {
            Write-Host "  Safety backup warning (robocopy code: $($LASTEXITCODE))" -ForegroundColor Yellow
        }
    }

    # Restore
    Write-Host ''
    Write-Host "Restoring from $($chosen.Name)..." -ForegroundColor Cyan
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    Get-ChildItem -LiteralPath $dest -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

    if ($isZipRestore) {
        # Extract ZIP to temp, then robocopy from there
        $tmpZip = Join-Path $env:TEMP ("mumu_restore_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpZip -Force | Out-Null
        try {
            $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
            if (Test-Path $tarExe) {
                & $tarExe -xf $chosen.Path -C $tmpZip 2>&1 | Out-Null
                $extractCode = $LASTEXITCODE
            } else {
                $zip = [System.IO.Compression.ZipFile]::OpenRead($chosen.Path)
                try {
                    foreach ($entry in $zip.Entries) {
                        $entryDest = Join-Path $tmpZip $entry.FullName
                        $entryDir = Split-Path $entryDest -Parent
                        if ($entryDir -and -not (Test-Path $entryDir)) {
                            New-Item -ItemType Directory -Path $entryDir -Force | Out-Null
                        }
                        if ($entry.Name) {
                            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $entryDest, $true)
                        }
                    }
                } finally {
                    $zip.Dispose()
                }
                $extractCode = 0
            }

            if ($extractCode -ge 8) {
                Write-Host "ZIP extraction FAILED (exit code $extractCode)" -ForegroundColor Red
                return
            }

            # The ZIP may contain a nested folder (e.g. emu_1_20260828_123456/)
            $zipContents = Get-ChildItem -LiteralPath $tmpZip -ErrorAction SilentlyContinue
            $srcPath = if ($zipContents.Count -eq 1 -and $zipContents[0].PSIsContainer) {
                $zipContents[0].FullName
            } else {
                $tmpZip
            }

            & robocopy $srcPath $dest /E /NDL /NJH /NP /R:2 /W:2 | Out-Null
            $code = $LASTEXITCODE
        } finally {
            Remove-Item -LiteralPath $tmpZip -Recurse -Force -ErrorAction SilentlyContinue
        }
    } else {
        & robocopy $chosen.Path $dest /E /NDL /NJH /NP /R:2 /W:2 | Out-Null
        $code = $LASTEXITCODE
    }
    $sw.Stop()

    if ($code -ge 8) {
        Write-Host "Restore FAILED (robocopy exit code $code)" -ForegroundColor Red
        return
    }

    $restored = (Get-ChildItem -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    Write-Host ''
    Write-Host ("Restore complete! {0:N2} GB in {1:mm\:ss}" -f ($restored / 1GB), $sw.Elapsed) -ForegroundColor Green
    $srcType = if ($isZipRestore) { 'ZIP archive' } else { 'backup folder' }
    Write-Host "  Instance #${index} data restored from ${srcType}: $($chosen.Name)" -ForegroundColor DarkGray

    $startAns = Read-Host (T 'Start instance now? (y/N)')
    if ($startAns -eq 'y' -or $startAns -eq 'Y') {
        Write-Host (T 'Starting instance...') -ForegroundColor Cyan
        & $MumuPath control -v $index launch 2>&1 | Out-Null
        Write-Host (T 'Instance started.') -ForegroundColor Green
    }
}

function Export-Emulator {
    $index = Get-InstanceIndex 'Select instance to export'
    if (-not $index) { return }
    Write-Host ''
    $exportDir = (Read-Host 'Enter export directory (or press Enter for current)').Trim()
    $exportDir = $exportDir.Trim('"').Trim()
    if (-not $exportDir) { $exportDir = $PWD.Path }

    if ($exportDir -match '\.(zip|mumudata|rar|7z)$') {
        Write-Host 'Export expects a DIRECTORY, not a file.' -ForegroundColor Yellow
        Write-Host 'Native export creates a single .mumudata archive inside the directory.' -ForegroundColor Yellow
        Write-Host 'For zipped folder backups use option [BA] instead.' -ForegroundColor Yellow
        return
    }

    if (-not (Test-Path -LiteralPath $exportDir)) {
        try {
            New-Item -ItemType Directory -Path $exportDir -Force | Out-Null
        } catch {
            Write-Host "Cannot create directory: $($_.Exception.Message)" -ForegroundColor Red
            return
        }
    }

    $comp = Read-Host 'Use compressed format? (y/N)'
    Write-Host "Exporting instance $index..." -ForegroundColor Cyan

    $result = if ($comp -eq 'y' -or $comp -eq 'Y') {
        & $MumuPath export -v $index -d $exportDir -zip 2>&1 | Out-String
    } else {
        & $MumuPath export -v $index -d $exportDir 2>&1 | Out-String
    }

    if ($result -match '"errcode"\s*:\s*0' -or ($result -notmatch '"errcode"' -and $result.Trim())) {
        Write-Host 'Export completed!' -ForegroundColor Green
        $files = Get-ChildItem -LiteralPath $exportDir -Filter '*.mumudata*' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 3
        foreach ($f in $files) {
            Write-Host ("  {0} ({1:N1} MB)" -f $f.Name, ($f.Length / 1MB)) -ForegroundColor DarkGray
        }
    } else {
        $msg = $result.Trim()
        try {
            $parsed = $result | ConvertFrom-Json
            if ($parsed.errmsg) { $msg = $parsed.errmsg }
        } catch {
            Write-Warning "Export parse error: $($_.Exception.Message)"
        }
        Write-Host "Export failed: $msg" -ForegroundColor Red
    }
}

function Test-Security {
    Write-Host ''
    Write-Host (T '=== Security Audit ===') -ForegroundColor Cyan
    Write-Host ''

    $safeCount = 0
    $warnCount = 0
    $dangerCount = 0

    # Local helper: validates the loaded token against api.github.com/user.
    function Test-TokenHttp {
        $tmpHead = Join-Path $env:TEMP ("gh_" + [Guid]::NewGuid().ToString('N') + '.hdr')
        try {
            $headArgs = @('-s', '--connect-timeout', '30', '--max-time', '30', '-D', $tmpHead, '-H', "Authorization: token $GitHubToken", 'https://api.github.com/user')
            $rawUser = & curl.exe @headArgs 2>$null
            $user = (@($rawUser) | Out-String -Width 4096 | ConvertFrom-Json)
            if (-not $user.login) { return $null }
            $scopes = ''
            if (Test-Path $tmpHead) {
                $line = (Get-Content $tmpHead | Where-Object { $_ -match '(?i)^x-oauth-scopes:' } | Select-Object -First 1)
                if ($line) { $scopes = ($line -split ':', 2)[1].Trim() }
            }
            [pscustomobject]@{ Login = $user.login; Scopes = $scopes }
        } finally {
            Remove-Item $tmpHead -Force -ErrorAction SilentlyContinue
        }
    }

    function Show-TokenValidity {
        if (-not $GitHubToken) {
            Write-Host (T '  Valid: UNKNOWN (token could not be loaded/decrypted)') -ForegroundColor Red
            return
        }
        $info = Test-TokenHttp
        if ($info) {
            Write-Host "  Valid: YES ($($info.Login))" -ForegroundColor Green
            $script:safeCount++
            if ($info.Scopes) { Write-Host "  Scopes: $($info.Scopes)" -ForegroundColor DarkGray }
            else { Write-Host (T '  Scopes: none (limited access)') -ForegroundColor DarkGray }
        } else {
            Write-Host (T '  Valid: NO (token expired or invalid)') -ForegroundColor Red
            $script:dangerCount++
        }
    }

    # 1. Token storage
    Write-Host (T '[1] Token storage') -ForegroundColor Yellow
    if (Test-Path -LiteralPath $DpapiTokenFile -PathType Leaf) {
        Write-Host (T '  Store: ENCRYPTED (.github-token.dpapi, DPAPI CurrentUser)') -ForegroundColor Green
        $safeCount++

        $acl = Get-Acl -LiteralPath $DpapiTokenFile
        Write-Host "  Owner: $($acl.Owner)" -ForegroundColor DarkGray

        $attr = (Get-Item -LiteralPath $DpapiTokenFile -Force).Attributes
        if ($attr -band [IO.FileAttributes]::Hidden) {
            Write-Host (T '  Hidden: YES') -ForegroundColor Green
            $safeCount++
        } else {
            Write-Host (T '  Hidden: NO (should be hidden)') -ForegroundColor Yellow
            $warnCount++
        }
        Show-TokenValidity
    }
    elseif (Test-Path -LiteralPath $TokenFile -PathType Leaf) {
        Write-Host (T '  Store: PLAINTEXT (legacy .github-token)') -ForegroundColor Yellow
        $warnCount++
        Write-Host (T '  Re-save via menu option [K] to encrypt it with DPAPI.') -ForegroundColor DarkGray

        $acl = Get-Acl -LiteralPath $TokenFile
        Write-Host "  Owner: $($acl.Owner)" -ForegroundColor DarkGray
        Show-TokenValidity
    }
    else {
        Write-Host (T '  NOT FOUND (public repo - OK)') -ForegroundColor Green
        $safeCount++
    }
    Write-Host ''

    # 2. Git ignore check
    Write-Host (T '[2] Git protection') -ForegroundColor Yellow
    $gitignorePath = Join-Path $ScriptDir '.gitignore'
    if (Test-Path $gitignorePath) {
        $gitignore = Get-Content $gitignorePath -Raw
        if ($gitignore -match 'github-token') {
            Write-Host (T '  .gitignore: Token excluded') -ForegroundColor Green
            $safeCount++
        } else {
            Write-Host (T '  .gitignore: Token NOT excluded') -ForegroundColor Red
            $dangerCount++
        }
    }

    $tracked = git -C $ScriptDir -c safe.directory='*' ls-files '.github-token*' 2>$null
    if ($tracked) {
        Write-Host (T '  Git tracking: TOKEN TRACKED (BAD!)') -ForegroundColor Red
        $dangerCount++
    } else {
        Write-Host (T '  Git tracking: Not tracked') -ForegroundColor Green
        $safeCount++
    }
    Write-Host ''

    # 3. Script security
    Write-Host (T '[3] Script security') -ForegroundColor Yellow
    $menuPath = Join-Path $ScriptDir 'mumu-menu.ps1'
    $menuContent = Get-Content $menuPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    if ($menuContent -match 'ghp_[A-Za-z0-9]{36}') {
        Write-Host (T '  Hardcoded token: FOUND (BAD!)') -ForegroundColor Red
        $dangerCount++
    } else {
        Write-Host (T '  Hardcoded token: None') -ForegroundColor Green
        $safeCount++
    }
    Write-Host ''

    # 4. Emulator status
    Write-Host (T '[4] Emulator security') -ForegroundColor Yellow
    try {
        $info = & $MumuPath info -v 0 2>$null | ConvertFrom-Json
        if ($info.hyperv_enabled) {
            Write-Host (T '  Hyper-V: Enabled') -ForegroundColor DarkGray
        } else {
            Write-Host (T '  Hyper-V: Disabled') -ForegroundColor DarkGray
        }
        if ($info.vt_enabled) {
            Write-Host (T '  VT: Enabled') -ForegroundColor DarkGray
        } else {
            Write-Host (T '  VT: Disabled') -ForegroundColor DarkGray
        }
    } catch {
        Write-Host (T '  Could not check emulator') -ForegroundColor Yellow
    }
    Write-Host ''

    # 5. Root certificate store audit - disabled (Sigma FP: New Root/CA Certificate to Store)
    # Intentional user-initiated [CRT] adds self-signed CodeSigning cert to Trusted Root.
    # Not silent, requires explicit menu selection. See Add-CertToTrustedRoot.
    Write-Host ''

    # Summary
    Write-Host (T '=== Summary ===') -ForegroundColor Cyan
    Write-Host "  Safe: $safeCount" -ForegroundColor Green
    Write-Host "  Warnings: $warnCount" -ForegroundColor Yellow
    Write-Host "  Dangers: $dangerCount" -ForegroundColor $(if ($dangerCount -gt 0) { 'Red' } else { 'Green' })
    Write-Host ''
    if ($dangerCount -eq 0) {
        Write-Host (T '  STATUS: SECURE') -ForegroundColor Green
    } else {
        Write-Host (T '  STATUS: ISSUES FOUND') -ForegroundColor Red
    }
    Write-Host ''
}

function Test-EmulatorConnection {
    $index = Get-InstanceIndex 'Select instance to test'
    if (-not $index) { return }
    Write-Host ''
    Write-Host '=== Emulator Connection Test ===' -ForegroundColor Cyan
    Write-Host ''

    # Helper: run ADB shell command through MuMuManager (targets specific instance).
    # Guest stderr (e.g. toybox "curl: inaccessible or not found") must never
    # render as PS 5.1 NativeCommandError blocks: capture with EAP
    # SilentlyContinue and flatten ErrorRecords to plain text.
    $run = {
        param($cmd)
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'SilentlyContinue'
        try { $raw = & $MumuPath adb --vmindex $index --cmd "shell $cmd" 2>&1 } finally { $ErrorActionPreference = $prevEap }
        (($raw | ForEach-Object { "$_" }) -join "`n").TrimEnd()
    }

    # 1. Instance status
    Write-Host '[1] Instance status' -ForegroundColor Yellow
    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    if ($info.is_process_started) {
        Write-Host '  Running: YES' -ForegroundColor Green
    } else {
        Write-Host '  Running: NO' -ForegroundColor Red
        Write-Host '  Cannot test ADB connection on stopped instance.' -ForegroundColor Yellow
        return
    }

    # 2. MuMuManager ADB shell test
    Write-Host ''
    Write-Host '[2] ADB shell' -ForegroundColor Yellow
    $shellResult = & $run 'echo ok'
    if ($shellResult.Trim() -eq 'ok') {
        Write-Host '  Shell: OK' -ForegroundColor Green
    } else {
        Write-Host "  Shell: FAILED ($($shellResult.Trim()))" -ForegroundColor Red
    }

    # 3. ADB properties
    Write-Host ''
    Write-Host '[3] Device properties' -ForegroundColor Yellow
    $props = @('ro.build.display.id', 'ro.product.model', 'ro.build.version.sdk', 'ro.product.cpu.abi', 'ro.build.version.release')
    foreach ($p in $props) {
        $val = (& $run "getprop $p").Trim()
        if ($val) {
            $short = $p -replace '^ro\.', ''
            Write-Host "  ${short}: $val" -ForegroundColor White
        }
    }

    # 4. Internet connectivity
    Write-Host ''
    Write-Host '[4] Internet test' -ForegroundColor Yellow
    $hasPing = (& $run 'command -v ping 2>/dev/null || which ping 2>/dev/null').Trim() -match '^/'
    if ($hasPing) {
        $netResult = & $run 'ping -c 2 -W 5 8.8.8.8'
        if ($netResult -match '(\d+) packets transmitted') {
            $sent = [int]($Matches[1])
            $recv = if ($netResult -match '(\d+)\s+(?:packets?\s+)?received') { [int]($Matches[1]) } else { 0 }
            if ($recv -gt 0) {
                $loss = (($sent - $recv) / $sent) * 100
                Write-Host "  Ping: OK (sent=$sent recv=$recv loss=$loss%)" -ForegroundColor Green
            } else {
                Write-Host '  Ping: FAILED (0 received)' -ForegroundColor Red
            }
        } else {
            Write-Host "  Ping: FAILED" -ForegroundColor Red
        }
    } else {
        Write-Host '  Ping: N/A (ping not available in guest)' -ForegroundColor DarkGray
    }

    # 5. Memory
    Write-Host ''
    Write-Host '[5] Memory' -ForegroundColor Yellow
    $memInfo = & $run 'cat /proc/meminfo'
    if ($memInfo -match 'MemTotal:\s+(\d+)') {
        $totalMB = [int]$Matches[1] / 1024
        $freeMB = 0
        if ($memInfo -match 'MemAvailable:\s+(\d+)') { $freeMB = [int]$Matches[1] / 1024 }
        elseif ($memInfo -match 'MemFree:\s+(\d+)') { $freeMB = [int]$Matches[1] / 1024 }
        $usedMB = $totalMB - $freeMB
        $pct = if ($totalMB -gt 0) { ($usedMB / $totalMB) * 100 } else { 0 }
        $color = if ($pct -gt 90) { 'Red' } elseif ($pct -gt 70) { 'Yellow' } else { 'Green' }
        Write-Host ("  RAM: {0:N0} MB / {1:N0} MB ({2:N1}% used)" -f $usedMB, $totalMB, $pct) -ForegroundColor $color
    }

    # 6. Storage
    Write-Host ''
    Write-Host '[6] Storage' -ForegroundColor Yellow
    $storage = & $run 'df -h /data'
    if (-not $storage -or $storage.Trim() -eq '') {
        $storage = & $run 'df /data'
    }
    $storLines = $storage -split "`n" | Where-Object { $_ -match '/data' }
    if ($storLines) {
        $parts = $storLines[0] -split '\s+'
        if ($parts.Count -ge 4) {
            $totalGB = [int]$parts[1] / 1048576
            $usedGB = [int]$parts[2] / 1048576
            $availGB = [int]$parts[3] / 1048576
            Write-Host ("  /data: {0:N1} GB / {1:N1} GB used ({2:N1} GB free)" -f $usedGB, $totalGB, $availGB) -ForegroundColor White
        } else {
            Write-Host '  Storage: unable to parse df output' -ForegroundColor Yellow
        }
    } else {
        Write-Host '  Storage: N/A (df not supported via MuMuManager ADB)' -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host 'Test complete.' -ForegroundColor Green
}

function Test-Network {
    $index = Get-InstanceIndex 'Select instance to test'
    if (-not $index) { return }
    Write-Host ''
    Write-Host '=== Network Test ===' -ForegroundColor Cyan
    Write-Host ''

    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    if (-not $info.is_process_started) {
        Write-Host 'Instance is not running.' -ForegroundColor Red
        return
    }

    # Helper: run ADB shell command through MuMuManager (targets specific instance).
    # Guest stderr (e.g. toybox "curl: inaccessible or not found") must never
    # render as PS 5.1 NativeCommandError blocks: capture with EAP
    # SilentlyContinue and flatten ErrorRecords to plain text.
    $run = {
        param($cmd)
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'SilentlyContinue'
        try { $raw = & $MumuPath adb --vmindex $index --cmd "shell $cmd" 2>&1 } finally { $ErrorActionPreference = $prevEap }
        (($raw | ForEach-Object { "$_" }) -join "`n").TrimEnd()
    }

    # Guest tool availability: toybox images ship without some commands
    # (observed in the field: no curl). A missing tool is N/A, not a network
    # failure - detect before testing so results stay honest.
    $hasPing = (& $run 'command -v ping 2>/dev/null || which ping 2>/dev/null').Trim() -match '^/'
    $dnsCmd = ''
    if ((& $run 'command -v nslookup 2>/dev/null').Trim() -match '^/') { $dnsCmd = 'nslookup' }
    elseif ((& $run 'command -v getent 2>/dev/null').Trim() -match '^/') { $dnsCmd = 'getent' }
    elseif ((& $run 'command -v busybox 2>/dev/null').Trim() -match '^/') { $dnsCmd = 'busybox-nslookup' }
    $hasCurl = (& $run 'command -v curl 2>/dev/null || which curl 2>/dev/null').Trim() -match '^/'
    $httpCmd = if ($hasCurl) { 'curl' }
    elseif ((& $run 'command -v wget 2>/dev/null').Trim() -match '^/') { 'wget' }
    elseif ((& $run 'command -v busybox 2>/dev/null').Trim() -match '^/') { 'busybox-wget' }
    else { '' }

    # Ping test
    Write-Host '[1] Ping test' -ForegroundColor Yellow
    $targets = @('8.8.8.8', '1.1.1.1', '223.5.5.5', 'google.com', 'github.com')
    if ($hasPing) {
        foreach ($t in $targets) {
            $result = & $run "ping -c 2 -W 5 $t"
            # busybox/iputils: "rtt min/avg/max/mdev = ..."; Android toybox:
            # "round-trip min/avg/max = ..." - accept both.
            if ($result -match '(?:rtt|round-trip) min[^=\n]*=\s*([\d.]+)/([\d.]+)/([\d.]+)') {
                Write-Host "  $t : OK (avg $($Matches[2])ms)" -ForegroundColor Green
            } elseif ($result -match '(\d+)\s+(?:packets?\s+)?received') {
                $recv = [int]$Matches[1]
                if ($recv -gt 0) { Write-Host "  $t : OK" -ForegroundColor Green }
                else { Write-Host "  $t : FAILED" -ForegroundColor Red }
            } else {
                Write-Host "  $t : FAILED" -ForegroundColor Red
            }
        }
    } else {
        Write-Host '  N/A: ping not available in guest - ping test skipped' -ForegroundColor DarkGray
    }

    # DNS resolution
    Write-Host ''
    Write-Host '[2] DNS resolution' -ForegroundColor Yellow
    $dnsTargets = @('google.com', 'github.com', 'baidu.com')
    if ($dnsCmd) {
        foreach ($d in $dnsTargets) {
            $dnsOk = $false
            if ($dnsCmd -eq 'nslookup') {
                $result = & $run "nslookup $d"
                $dnsOk = $result -match 'Address:\s+\d'
            } elseif ($dnsCmd -eq 'busybox-nslookup') {
                # MuMu 12 images ship /system/xbin/busybox without nslookup symlink
                $result = & $run "busybox nslookup $d"
                $dnsOk = $result -match 'Address\s+\d+:\s+\d+'
            } else {
                $result = & $run "getent hosts $d"
                $dnsOk = $result -match '\d+\.\d+\.\d+\.\d+'
            }
            if ($dnsOk) {
                Write-Host "  $d : OK" -ForegroundColor Green
            } else {
                Write-Host "  $d : FAILED" -ForegroundColor Red
            }
        }
    } else {
        Write-Host '  N/A: no nslookup/getent in guest - DNS test skipped' -ForegroundColor DarkGray
    }

    # HTTP test
    Write-Host ''
    Write-Host '[3] HTTP test' -ForegroundColor Yellow
    $httpTargets = @(
        @{ Url = 'http://connectivitycheck.gstatic.com/generate_204'; Name = 'Google' }, # DevSkim: ignore DS137138 - connectivity probe by design (captive-portal check endpoint)
        @{ Url = 'http://www.baidu.com'; Name = 'Baidu' }, # DevSkim: ignore DS137138 - plain-connectivity probe by design, documented in SECURITY.md
        @{ Url = 'https://github.com'; Name = 'GitHub' }
    )
    if ($httpCmd) {
        foreach ($h in $httpTargets) {
            $code = 'ERR'
            if ($httpCmd -eq 'curl') {
                $code = (& $run "curl -s -o /dev/null -w '%{http_code}' --max-time 10 $($h.Url)").Trim()
                $ok = $code -match '^(200|301|302|204)$'
            } else {
                # busybox 1.22 wget has no -S; old GNU wget: -S prints to stderr,
                # both captured through the flattened stderr helper. Exit code
                # decides - codes are parsed only when the tool prints them.
                $result = & $run "$httpCmd wget -q -O /dev/null --timeout=10 $($h.Url)"
                $ok = ($result -notmatch 'wget: (not an http|bad address|I/O error|server returned error)')
            }
            if ($ok) {
                Write-Host "  $($h.Name) : OK$(if ($code -ne 'ERR') { " ($code)" })" -ForegroundColor Green
            } else {
                Write-Host "  $($h.Name) : FAILED" -ForegroundColor Red
            }
        }
    } else {
        Write-Host '  N/A: no curl/wget/busybox in guest - HTTP test skipped' -ForegroundColor DarkGray
        Write-Host '  (missing tool in the Android image, not a network failure)' -ForegroundColor DarkGray
    }

    # WiFi info
    Write-Host ''
    Write-Host '[4] WiFi info' -ForegroundColor Yellow
    $wifi = & $run 'dumpsys wifi | grep "mWifiInfo"'
    if ($wifi) {
        if ($wifi -match 'SSID:\s*"([^"]+)"') {
            Write-Host "  SSID: $($Matches[1])" -ForegroundColor White
        }
        if ($wifi -match 'link speed:\s*(\d+)') {
            Write-Host "  Speed: $($Matches[1]) Mbps" -ForegroundColor White
        }
    } else {
        # Fallback: try ip addr
        $ipInfo = & $run 'ip addr show wlan0 2>/dev/null || ip addr show eth0'
        if ($ipInfo -match 'inet (\d+[\.\d]+)') {
            Write-Host "  IP: $($Matches[1])" -ForegroundColor White
        }
    }

    # CDN mirror freshness (host-side): the jsDelivr @main mirror caches
    # paths for up to 12h; the cdn-sync workflow purges it on every push.
    # Compare the .version the mirror serves against the latest release tag:
    #   equal            -> fresh;
    #   mirror < release -> stale mirror (manual purge hint);
    #   mirror > release -> main is ahead of the release (bump in flight),
    #                       the mirror itself is current.
    # Both endpoints unreachable -> honest N/A, not a failure.
    Write-Host ''
    Write-Host '[5] CDN mirror freshness (host-side)' -ForegroundColor Yellow
    $cdnVer = ''
    try { $cdnVer = ("$(Get-WebText -Uri 'https://cdn.jsdelivr.net/gh/genrihx2/MuMuManager-CLI-Menu@main/.version' -TimeoutSec 10)").Trim() } catch { Write-Debug "CDN .version fetch failed: $($_.Exception.Message)" }
    $apiVer = ''
    # .tag_name must sit INSIDE the $( ) subexpression - outside it the
    # object is stringified wholesale and $apiVer becomes the whole release
    # dump (caught live in v1.22.28's first [TN] run).
    try { $apiVer = "$((Invoke-RestMethod -Uri 'https://api.github.com/repos/genrihx2/MuMuManager-CLI-Menu/releases/latest' -TimeoutSec 10 -ErrorAction Stop).tag_name)".Trim() } catch { Write-Debug "latest release fetch failed: $($_.Exception.Message)" }
    $cdnN = $null; $apiN = $null
    try { if ($cdnVer) { $cdnN = [version]($cdnVer -replace '^v', '') } } catch { Write-Debug "CDN version unparseable: '$cdnVer'" }
    try { if ($apiVer) { $apiN = [version]($apiVer -replace '^v', '') } } catch { Write-Debug "release version unparseable: '$apiVer'" }
    if (-not $cdnVer -and -not $apiVer) {
        Write-Host '  N/A: mirror and API are unreachable - freshness unknown' -ForegroundColor DarkGray
    } elseif (-not $cdnN -and -not $apiN) {
        Write-Host "  Mirror: '$cdnVer' / release: '$apiVer' - could not parse as versions" -ForegroundColor Yellow
    } elseif ($cdnN -eq $apiN) {
        Write-Host "  Fresh: mirror .version ($cdnVer) matches latest release ($apiVer)" -ForegroundColor Green
    } elseif ($cdnN -and $apiN -and $cdnN -lt $apiN) {
        Write-Host "  STALE: mirror serves $cdnVer, latest release is $apiVer - wait for the cdn-sync purge or purge manually (https://www.jsdelivr.com/tools/purge)" -ForegroundColor Yellow
    } elseif ($cdnN -and $apiN -and $cdnN -gt $apiN) {
        Write-Host "  Main is ahead of the release: mirror $cdnVer > release $apiVer (version bump in flight) - mirror itself is current" -ForegroundColor Green
    } else {
        Write-Host "  Partial: mirror '$cdnVer' / release '$apiVer' - one endpoint unreachable or unparseable" -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host 'Test complete.' -ForegroundColor Green
}

function Test-NetworkSpeed {
    # Host-side network speed test: measures download throughput to GitHub API
    # and CDN endpoints. Helps diagnose slow updates and rate limit issues.
    Write-Host ''
    Write-Host '=== Network Speed Test ===' -ForegroundColor Cyan
    Write-Host ''

    # Test targets: API vs CDN
    $targets = @(
        @{ Name = 'GitHub API (api.github.com)'; Url = 'https://api.github.com/repos/genrihx2/MuMuManager-CLI-Menu/releases/latest'; Size = 'JSON ~2KB' },
        @{ Name = 'CDN (cdn.jsdelivr.net)'; Url = 'https://cdn.jsdelivr.net/gh/genrihx2/MuMuManager-CLI-Menu@main/.version'; Size = 'Text ~10B' },
        @{ Name = 'GitHub Raw (raw.githubusercontent.com)'; Url = 'https://raw.githubusercontent.com/genrihx2/MuMuManager-CLI-Menu/main/.version'; Size = 'Text ~10B' }
    )

    foreach ($t in $targets) {
        Write-Host "  Testing $($t.Name)..." -ForegroundColor Yellow -NoNewline
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $response = Invoke-WebRequest -Uri $t.Url -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
            $sw.Stop()
            $bytes = $response.Content.Length
            $ms = $sw.ElapsedMilliseconds
            $speed = if ($ms -gt 0) { [math]::Round($bytes * 1000 / $ms, 0) } else { 0 }
            $sizeStr = if ($bytes -gt 1MB) { "$([math]::Round($bytes/1MB, 1)) MB" } elseif ($bytes -gt 1KB) { "$([math]::Round($bytes/1KB, 1)) KB" } else { "$bytes B" }
            Write-Host " OK ($sizeStr in ${ms}ms, ${speed} B/s)" -ForegroundColor Green
        } catch {
            $sw.Stop()
            Write-Host " FAILED ($($_.Exception.Message))" -ForegroundColor Red
        }
    }

    # Rate limit check
    Write-Host ''
    Write-Host '  Checking GitHub API rate limit...' -ForegroundColor Yellow
    try {
        $rateUrl = 'https://api.github.com/rate_limit'
        $rateResponse = Invoke-WebRequest -Uri $rateUrl -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        $rateData = $rateResponse.Content | ConvertFrom-Json
        $remaining = $rateData.resources.core.remaining
        $limit = $rateData.resources.core.limit
        $reset = [datetime]::FromUnixTimeSeconds($rateData.resources.core.reset).ToString('HH:mm:ss')
        Write-Host "    Remaining: $remaining / $limit (resets at $reset)" -ForegroundColor $(if ($remaining -gt 10) { 'Green' } elseif ($remaining -gt 0) { 'Yellow' } else { 'Red' })
    } catch {
        Write-Host "    Could not check rate limit: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host 'Speed test complete.' -ForegroundColor Green
}

function Set-VTApiKeyMenu {
    Write-Host ''
    Write-Host '=== VirusTotal API Key ===' -ForegroundColor Cyan
    Write-Host ''

    $dpapiFile = Join-Path $ScriptDir '.vt-apikey.dpapi'
    $plainFile = Join-Path $ScriptDir '.vt-apikey'

    # Show current status
    $currentKey = Get-VTApiKey
    if ($currentKey) {
        $masked = $currentKey.Substring(0, [Math]::Min(4, $currentKey.Length)) + '****'
        $encrypted = Test-Path -LiteralPath $dpapiFile
        $store = if ($encrypted) { 'DPAPI-encrypted' } else { 'plaintext' }
        Write-Host "  Current: $masked ($store)" -ForegroundColor Green
    } else {
        Write-Host '  Current: not set' -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host '  Get free key at: https://www.virustotal.com/gui/my-apikey' -ForegroundColor DarkGray
    Write-Host ''

    Write-Host '  [1] Save new key' -ForegroundColor Yellow
    Write-Host '  [2] Delete key' -ForegroundColor Yellow
    Write-Host '  [3] Test key' -ForegroundColor Yellow
    Write-Host ''
    $action = Read-Host 'Select (1/2/3)'

    switch ($action) {
        '1' {
            $newKey = (Read-Host '  Enter VT API key').Trim()
            if (-not $newKey) { Write-Host '  Cancelled.' -ForegroundColor Yellow; return }
            if (Save-VTApiKey $newKey) {
                Write-Host '  Saved ENCRYPTED via DPAPI (.vt-apikey.dpapi)' -ForegroundColor Green
                # Verify
                $verify = Get-VTApiKey
                if ($verify -eq $newKey) {
                    Write-Host '  Verified: key decrypted successfully' -ForegroundColor Green
                } else {
                    Write-Host '  Warning: key verification failed' -ForegroundColor Yellow
                }
            }
        }
        '2' {
            if (Remove-VTApiKey) {
                Write-Host '  VT API key deleted.' -ForegroundColor Green
            } else {
                Write-Host '  No key to delete.' -ForegroundColor DarkGray
            }
        }
        '3' {
            $testKey = if ($currentKey) { $currentKey } else { $null }
            if (-not $testKey) {
                $testKey = (Read-Host '  Enter key to test').Trim()
            }
            if (-not $testKey) { Write-Host '  No key.' -ForegroundColor Yellow; return }
            try {
                $result = Invoke-RestMethod -Uri 'https://www.virustotal.com/api/v3/users/me' -Headers @{ 'x-apikey' = $testKey } -ErrorAction Stop
                $name = $result.data.attributes.username
                $quota = $result.data.attributes.reputation
                Write-Host "  Valid! User: $name" -ForegroundColor Green
            } catch {
                Write-Host '  Invalid key or API error.' -ForegroundColor Red
            }
        }
        default { Write-Host '  Invalid selection.' -ForegroundColor Red }
    }
}

function Get-VTApiKey {
    # Read VT API key from DPAPI-encrypted file, legacy plaintext, or env
    $key = $null
    $dpapiFile = Join-Path $ScriptDir '.vt-apikey.dpapi'
    $plainFile = Join-Path $ScriptDir '.vt-apikey'

    # 1. Try DPAPI-encrypted file
    if (Test-Path -LiteralPath $dpapiFile) {
        try {
            $raw = (Get-Content -LiteralPath $dpapiFile -Raw -Encoding UTF8).Trim()
            $sec = $raw | ConvertTo-SecureString -ErrorAction Stop
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
            try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim() }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        } catch {
            Write-Host "  Warning: Cannot decrypt VT key ($($_.Exception.Message))" -ForegroundColor Yellow
        }
    }

    # 2. Migrate legacy plaintext file
    if (-not $key -and (Test-Path -LiteralPath $plainFile)) {
        try {
            $key = (Get-Content -LiteralPath $plainFile -Raw -Encoding UTF8).Trim()
            if ($key) {
                $sec = ConvertTo-SecureString $key -AsPlainText -Force
                ConvertFrom-SecureString -SecureString $sec | Set-Content -Path $dpapiFile -NoNewline -Encoding UTF8
                Remove-Item -LiteralPath $plainFile -Force -ErrorAction SilentlyContinue
                Write-Host '  VT key migrated to encrypted storage (.vt-apikey.dpapi)' -ForegroundColor DarkGray
            }
        } catch { Write-Debug "VT key migration failed: $($_.Exception.Message)" }
    }

    # 3. Environment variable
    if (-not $key -and $env:VT_API_KEY) { $key = $env:VT_API_KEY }

    return $key
}

function Save-VTApiKey {
    param([string]$PlainKey)
    $dpapiFile = Join-Path $ScriptDir '.vt-apikey.dpapi'
    $plainFile = Join-Path $ScriptDir '.vt-apikey'
    try {
        $sec = ConvertTo-SecureString $PlainKey -AsPlainText -Force
        ConvertFrom-SecureString -SecureString $sec | Set-Content -Path $dpapiFile -NoNewline -Encoding UTF8
        if (Test-Path -LiteralPath $plainFile) {
            Remove-Item -LiteralPath $plainFile -Force -ErrorAction SilentlyContinue
        }
        return $true
    } catch {
        Write-Host "  Failed to encrypt key: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

function Remove-VTApiKey {
    $dpapiFile = Join-Path $ScriptDir '.vt-apikey.dpapi'
    $plainFile = Join-Path $ScriptDir '.vt-apikey'
    $removed = $false
    if (Test-Path -LiteralPath $dpapiFile) {
        Remove-Item -LiteralPath $dpapiFile -Force -ErrorAction SilentlyContinue; $removed = $true
    }
    if (Test-Path -LiteralPath $plainFile) {
        Remove-Item -LiteralPath $plainFile -Force -ErrorAction SilentlyContinue; $removed = $true
    }
    if ($env:VT_API_KEY) { $env:VT_API_KEY = $null }
    return $removed
}

function Scan-VirusTotal {
    Write-Host ''
    Write-Host '=== VirusTotal ===' -ForegroundColor Cyan
    Write-Host ''

    $apiKey = Get-VTApiKey

    # Sub-menu
    Write-Host '  [1] Scan files' -ForegroundColor Yellow
    Write-Host '  [2] Save API key' -ForegroundColor Yellow
    Write-Host '  [3] Delete API key' -ForegroundColor Yellow
    Write-Host '  [4] Open VT in browser' -ForegroundColor Yellow
    Write-Host ''
    $action = Read-Host 'Select (1/2/3/4)'

    switch ($action) {
        '2' {
            Write-Host ''
            if ($apiKey) {
                $masked = $apiKey.Substring(0, [Math]::Min(4, $apiKey.Length)) + '****'
                Write-Host "  Current key: $masked" -ForegroundColor DarkGray
            }
            $newKey = (Read-Host '  Enter VT API key').Trim()
            if (-not $newKey) { Write-Host '  Cancelled.' -ForegroundColor Yellow; return }
            if (Save-VTApiKey $newKey) {
                Write-Host '  Saved ENCRYPTED via DPAPI (.vt-apikey.dpapi)' -ForegroundColor Green
                $apiKey = $newKey
            }
            break
        }
        '3' {
            if (Remove-VTApiKey) {
                Write-Host '  VT API key deleted.' -ForegroundColor Green
            } else {
                Write-Host '  No key to delete.' -ForegroundColor DarkGray
            }
            return
        }
        '4' {
            Start-Process 'https://www.virustotal.com/gui/home/upload'
            return
        }
        { $_ -ne '1' } {
            Write-Host '  Invalid selection.' -ForegroundColor Red
            return
        }
    }

    if (-not $apiKey) {
        Write-Host ''
        Write-Host '  No API key configured.' -ForegroundColor Yellow
        Write-Host '  Select [2] to save your key, or [4] to open VT in browser.' -ForegroundColor DarkGray
        return
    }

    # Files to scan
    $files = @()
    $menuPath = Join-Path $ScriptDir 'mumu-menu.ps1'
    $bootPath = Join-Path $ScriptDir 'bootstrap-update.ps1'
    if (Test-Path -LiteralPath $menuPath) { $files += @{ Name = 'mumu-menu.ps1'; Path = $menuPath } }
    if (Test-Path -LiteralPath $bootPath) { $files += @{ Name = 'bootstrap-update.ps1'; Path = $bootPath } }

    if ($files.Count -eq 0) {
        Write-Host '  No script files found.' -ForegroundColor Yellow
        return
    }

    Write-Host ''
    Write-Host '  Scanning files...' -ForegroundColor Cyan
    Write-Host ''

    $clean = 0
    $dirty = 0

    foreach ($f in $files) {
        $hash = (Get-FileHash -Path $f.Path -Algorithm SHA256).Hash.ToLower()
        Write-Host "  $($f.Name)" -ForegroundColor White -NoNewline
        Write-Host "  SHA256: $($hash.Substring(0,16))..." -ForegroundColor DarkGray -NoNewline

        # Check if already scanned
        try {
            $url = "https://www.virustotal.com/api/v3/files/$hash"
            $result = Invoke-RestMethod -Uri $url -Headers @{ 'x-apikey' = $apiKey } -ErrorAction Stop
            $stats = $result.data.attributes.last_analysis_stats
            $m = $stats.malicious; $s = $stats.suspicious; $u = $stats.undetected; $h = $stats.harmless
            $t = $m + $s + $u + $h
            if ($m -gt 0 -or $s -gt 0) {
                Write-Host "  DETECTED: $m malicious, $s suspicious / $t" -ForegroundColor Red
                $dirty++
            } else {
                Write-Host "  0/$t clean" -ForegroundColor Green
                $clean++
            }
            Write-Host "    https://www.virustotal.com/gui/file/$hash" -ForegroundColor DarkGray
        } catch {
            # Not on VT yet - upload
            Write-Host '  uploading...' -ForegroundColor Yellow -NoNewline
            try {
                # Multipart upload via curl.exe (see SIGMA note in header: the
                # hand-built MIME header tripped the NTFS ADS scriptblock rule).
                $curlCfg = Join-Path $env:TEMP ("vt-" + [Guid]::NewGuid().ToString('N') + ".cfg")
                Set-Content -LiteralPath $curlCfg -Value "header = `"x-apikey: $apiKey`"" -Encoding ASCII -Force
                $null = & curl.exe -sS --fail --max-time 300 --config $curlCfg -F "file=@$($f.Path)" 'https://www.virustotal.com/api/v3/files' 2>$null
                $curlRc = $LASTEXITCODE
                Remove-Item -LiteralPath $curlCfg -Force -ErrorAction SilentlyContinue
                if ($curlRc -eq 0) {
                    Write-Host ' done (analyzing...)' -ForegroundColor Green
                    Write-Host "    https://www.virustotal.com/gui/file/$hash" -ForegroundColor DarkGray
                } else {
                    Write-Host " FAILED (curl exit $curlRc)" -ForegroundColor Red
                }
            } catch {
                Write-Host " FAILED" -ForegroundColor Red
                Write-Host "    Error: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
    }

    Write-Host ''
    if ($clean -gt 0 -and $dirty -eq 0) {
        Write-Host "  All $clean file(s) clean!" -ForegroundColor Green
    } elseif ($dirty -gt 0) {
        Write-Host "  WARNING: $dirty file(s) detected!" -ForegroundColor Red
    }
}

function Upload-VirusTotal {
    Write-Host ''
    Write-Host '=== VirusTotal Upload File ===' -ForegroundColor Cyan
    Write-Host ''

    $apiKey = Get-VTApiKey
    if (-not $apiKey) {
        Write-Host '  No API key configured.' -ForegroundColor Yellow
        Write-Host '  Select [VK] to save your key, or [VT][4] to open VT in browser.' -ForegroundColor DarkGray
        return
    }

    # Prompt for file path
    Write-Host '  Enter the file path to upload:' -ForegroundColor Yellow
    Write-Host '  (Tip: drag and drop a file into this window)' -ForegroundColor DarkGray
    $filePath = (Read-Host '  File path').Trim()
    if (-not $filePath) {
        Write-Host '  Cancelled.' -ForegroundColor DarkGray
        return
    }

    # Strip surrounding quotes if present
    $filePath = $filePath.Trim('"').Trim("'")

    # Resolve relative to ScriptDir
    if (-not [IO.Path]::IsPathRooted($filePath)) {
        $filePath = Join-Path $ScriptDir $filePath
    }

    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        Write-Host "  File not found: $filePath" -ForegroundColor Red
        return
    }

    # Check file size (VT free API limit: 32 MB)
    $fileInfo = Get-Item -LiteralPath $filePath
    $maxSize = 32MB
    if ($fileInfo.Length -gt $maxSize) {
        $sizeMB = [math]::Round($fileInfo.Length / 1MB, 1)
        Write-Host "  File too large: ${sizeMB} MB (VT free limit: 32 MB)" -ForegroundColor Red
        return
    }

    $fileName = $fileInfo.Name
    $hash = (Get-FileHash -LiteralPath $filePath -Algorithm SHA256).Hash.ToLower()
    $sizeStr = if ($fileInfo.Length -gt 1MB) { "$([math]::Round($fileInfo.Length / 1MB, 1)) MB" }
               elseif ($fileInfo.Length -gt 1KB) { "$([math]::Round($fileInfo.Length / 1KB, 1)) KB" }
               else { "$($fileInfo.Length) B" }

    Write-Host ''
    Write-Host "  File:      $fileName" -ForegroundColor White
    Write-Host "  Size:      $sizeStr" -ForegroundColor White
    Write-Host "  SHA256:    $($hash.Substring(0,16))..." -ForegroundColor White
    Write-Host ''

    # Check if already on VT
    $existing = $false
    try {
        $checkUrl = "https://www.virustotal.com/api/v3/files/$hash"
        $checkResult = Invoke-RestMethod -Uri $checkUrl -Headers @{ 'x-apikey' = $apiKey } -ErrorAction Stop
        $existing = $true
        $stats = $checkResult.data.attributes.last_analysis_stats
        $m = $stats.malicious; $s = $stats.suspicious; $u = $stats.undetected; $h = $stats.harmless
        $t = $m + $s + $u + $h
        if ($m -gt 0 -or $s -gt 0) {
            Write-Host "  DETECTED: $m malicious, $s suspicious / $t engines" -ForegroundColor Red
        } else {
            Write-Host "  0/$t clean" -ForegroundColor Green
        }
        Write-Host "  https://www.virustotal.com/gui/file/$hash" -ForegroundColor DarkGray
    } catch {
        Write-Debug "VT file lookup: $($_.Exception.Message)"
    }

    # Upload
    Write-Host ''
    Write-Host '  Uploading to VirusTotal...' -ForegroundColor Cyan -NoNewline
    try {
        # Multipart upload via curl.exe (see SIGMA note in header: the
        # hand-built MIME header tripped the NTFS ADS scriptblock rule).
        $curlCfg = Join-Path $env:TEMP ("vt-" + [Guid]::NewGuid().ToString('N') + ".cfg")
        Set-Content -LiteralPath $curlCfg -Value "header = `"x-apikey: $apiKey`"" -Encoding ASCII -Force
        $respText = & curl.exe -sS --fail --max-time 300 --config $curlCfg -F "file=@$filePath" 'https://www.virustotal.com/api/v3/files' 2>$null
        $curlRc = $LASTEXITCODE
        Remove-Item -LiteralPath $curlCfg -Force -ErrorAction SilentlyContinue
        if ($curlRc -ne 0 -or -not $respText) { throw "VT upload failed (curl exit $curlRc)" }
        $uploadResult = $respText | ConvertFrom-Json
        $analysisId = $uploadResult.data.id
        if (-not $analysisId) { throw 'VT upload failed: no analysis id in response' }
        Write-Host ' done!' -ForegroundColor Green
        Write-Host ''
        Write-Host "  Analysis ID: $analysisId" -ForegroundColor White
        Write-Host "  File URL:    https://www.virustotal.com/gui/file/$hash" -ForegroundColor DarkGray
        Write-Host ''

        # Ask to poll for results
        $poll = Read-Host '  Wait for analysis results? (y/N)'
        if ($poll -eq 'y' -or $poll -eq 'Y') {
            Write-Host ''
            Write-Host '  Waiting for analysis...' -ForegroundColor Cyan
            $maxWait = 120
            $elapsed = 0
            while ($elapsed -lt $maxWait) {
                Start-Sleep -Seconds 5
                $elapsed += 5
                try {
                    $pollUrl = "https://www.virustotal.com/api/v3/analyses/$analysisId"
                    $pollResult = Invoke-RestMethod -Uri $pollUrl -Headers @{ 'x-apikey' = $apiKey } -ErrorAction Stop
                    $status = $pollResult.data.attributes.status
                    if ($status -eq 'completed') {
                        $rStats = $pollResult.data.attributes.stats
                        $rm = $rStats.malicious; $rs = $rStats.suspicious; $ru = $rStats.undetected; $rh = $rStats.harmless
                        $rt = $rm + $rs + $ru + $rh
                        Write-Host ''
                        Write-Host "  Analysis complete!" -ForegroundColor Green
                        Write-Host ''
                        if ($rm -gt 0 -or $rs -gt 0) {
                            Write-Host "  DETECTED: $rm malicious, $rs suspicious / $rt engines" -ForegroundColor Red
                        } else {
                            Write-Host "  0/$rt clean" -ForegroundColor Green
                        }
                        Write-Host "  https://www.virustotal.com/gui/file/$hash" -ForegroundColor DarkGray
                        break
                    }
                    Write-Host "  [$elapsed s] status: $status" -ForegroundColor DarkGray
                } catch {
                    Write-Host "  [$elapsed s] polling..." -ForegroundColor DarkGray
                }
            }
            if ($elapsed -ge $maxWait) {
                Write-Host "  Timed out after ${maxWait}s. Check results later:" -ForegroundColor Yellow
                Write-Host "  https://www.virustotal.com/gui/file/$hash" -ForegroundColor DarkGray
            }
        }
    } catch {
        Write-Host ' FAILED' -ForegroundColor Red
        $errMsg = $_.Exception.Message
        if ($errMsg -match 'Forbidden') {
            Write-Host '  API key may be invalid or expired.' -ForegroundColor Yellow
        } elseif ($errMsg -match '429|rate') {
            Write-Host '  Rate limit exceeded. Wait and try again.' -ForegroundColor Yellow
        } else {
            Write-Host "  Error: $errMsg" -ForegroundColor Red
        }
    }
}

function Fix-Unicode {
    Write-Host ''
    Write-Host (T '=== Fix Unicode / Encoding ===') -ForegroundColor Cyan
    Write-Host ''

    Write-Host (T 'Options:') -ForegroundColor Yellow
    Write-Host (T '  [1] Scan files for encoding issues') -ForegroundColor White
    Write-Host (T '  [2] Fix file encoding (convert to UTF-8)') -ForegroundColor White
    Write-Host (T '  [3] Fix mojibake (garbled Cyrillic/Unicode)') -ForegroundColor White
    Write-Host (T '  [4] Show file encoding info') -ForegroundColor White
    Write-Host (T '  [5] Add missing BOM to .ps1 files (PowerShell 5.1 repair)') -ForegroundColor White
    Write-Host ''
    $mode = Read-Host (T 'Select option (1/2/3/4/5)')

    if ($mode -eq '1') {
        # Scan for encoding issues
        Write-Host ''
        Write-Host (T 'Scanning files...') -ForegroundColor Cyan
        # update-journal.log is runtime data with arbitrary text fragments -
        # it always scans as noise and belongs to [J], not to an encoding audit.
        $files = Get-ChildItem -LiteralPath $ScriptDir -File -Include '*.ps1','*.md','*.txt','*.yml','*.json' -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\.git\\' -and $_.FullName -notmatch '\\.freebuff\\' -and $_.Name -ne 'update-journal.log' }

        $ok = 0
        $warn = 0
        $bad = 0

        foreach ($f in $files) {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
            $hasBOM = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            $mojibake = $false

            # Check for double-encoded UTF-8 (common mojibake)
            $utf8Text = [System.Text.Encoding]::UTF8.GetString($bytes)
            if ($utf8Text -match '\u00C2[\x80-\xBF]|\u00C3[\x80-\xBF]') { $mojibake = $true }

            # Check for replacement characters
            $hasReplacement = $utf8Text -match '\uFFFD'

            $isScript = $f.Extension -eq '.ps1'
            $status = 'OK'
            $color = 'Green'
            if ($mojibake -or $hasReplacement) {
                $status = 'MOJIBAKE'
                $color = 'Red'
                $bad++
            } elseif ($hasBOM -and -not $isScript) {
                $status = 'UTF-8 BOM (OK - safe to strip)'
                $color = 'Yellow'
                $warn++
            } elseif ($hasBOM) {
                # The BOM on .ps1 files is intentional: PowerShell 5.1 reads
                # BOM-less files in the system ANSI codepage and garbles
                # non-ASCII literals (box-drawing chars, Cyrillic strings).
                $status = 'UTF-8 BOM (required for PowerShell 5.1)'
                $color = 'DarkGray'
                $ok++
            } else {
                $ok++
            }

            $rel = $f.FullName.Substring($ScriptDir.Length + 1)
            Write-Host "  [$status] $rel" -ForegroundColor $color
        }

        Write-Host ''
        Write-Host "  OK: $ok  |  Warnings: $warn  |  Mojibake: $bad" -ForegroundColor Cyan
        if ($bad -eq 0) {
            Write-Host (T '  BOM on .ps1 files is intentional (PowerShell 5.1 ANSI fallback) - do not strip.') -ForegroundColor DarkGray
        }

    } elseif ($mode -eq '2') {
        # Fix encoding - convert to UTF-8 without BOM
        Write-Host ''
        $path = (Read-Host (T 'Enter file path (or folder)')).Trim()
        $path = $path.Trim('"').Trim()

        Write-Host (T '  NOTE: .ps1 files are skipped - they need their BOM (PowerShell 5.1')
        Write-Host (T '  reads BOM-less scripts in the system ANSI codepage and garbles non-ASCII).')

        if (-not (Test-Path -LiteralPath $path)) {
            Write-Host (T 'Path not found.') -ForegroundColor Red
            return
        }

        $files = if ((Get-Item -LiteralPath $path).PSIsContainer) {
            Get-ChildItem -LiteralPath $path -File -Include '*.ps1','*.md','*.txt','*.yml','*.json' -Recurse -ErrorAction SilentlyContinue
        } else {
            Get-Item -LiteralPath $path
        }

        # Never strip the BOM from PowerShell scripts (PS 5.1 ANSI fallback).
        $files = @($files | Where-Object { $_.Extension -ne '.ps1' })

        if ($files.Count -gt 0) {
            Write-Host ''
            $resp = Read-Host "  Convert $($files.Count) file(s) to UTF-8 without BOM? (y/N)"
            if ($resp -ne 'y' -and $resp -ne 'Y') {
                Write-Host (T '  Cancelled.') -ForegroundColor DarkGray
                return
            }
        }

        foreach ($f in $files) {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)

            # Detect encoding
            $encoding = 'unknown'

            if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
                $encoding = 'UTF-8 BOM'
            } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
                $encoding = 'UTF-16 LE BOM'
            } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
                $encoding = 'UTF-16 BE BOM'
            } else {
                # Try to detect UTF-8 without BOM
                $isUtf8 = $true
                try {
                    $dec = [System.Text.UTF8Encoding]::new($false, $true)
                    $null = $dec.GetString($bytes)
                } catch {
                    $isUtf8 = $false
                }
                if ($isUtf8) { $encoding = 'UTF-8 no BOM' }
                else { $encoding = 'ANSI/other' }
            }

            if ($encoding -eq 'UTF-8 no BOM') {
                Write-Host "  $($f.Name): already UTF-8 no BOM - skipped" -ForegroundColor DarkGray
                continue
            }

            # Convert to UTF-8 without BOM. ANSI/other files must be decoded
            # in the system codepage - UTF-8 decode of ANSI bytes silently
            # replaces every non-ASCII character with U+FFFD.
            $content = if ($encoding -eq 'ANSI/other') {
                [System.Text.Encoding]::Default.GetString($bytes)
            } else {
                [System.IO.File]::ReadAllText($f.FullName)
            }
            $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
            [System.IO.File]::WriteAllText($f.FullName, $content, $utf8NoBom)

            $rel = $f.FullName.Substring($ScriptDir.Length + 1)
            Write-Host "  Fixed: $rel ($encoding -> UTF-8 no BOM)" -ForegroundColor Green
        }

    } elseif ($mode -eq '3') {
        # Fix mojibake
        Write-Host ''
        Write-Host (T 'Fix mojibake (garbled Cyrillic/Unicode)...') -ForegroundColor Cyan
        Write-Host ''
        $path = (Read-Host (T 'Enter file path')).Trim()
        $path = $path.Trim('"').Trim()

        if (-not (Test-Path -LiteralPath $path)) {
            Write-Host (T 'File not found.') -ForegroundColor Red
            return
        }

        $bytes = [System.IO.File]::ReadAllBytes($path)

        # Common mojibake: CP1251 bytes interpreted as Latin-1
        # Try CP1251 -> UTF-8
        $cp1251 = [System.Text.Encoding]::GetEncoding(1251)
        $utf8 = [System.Text.Encoding]::UTF8

        # Read raw bytes as CP1251
        $decoded = $cp1251.GetString($bytes)

        # Check if it looks like real Cyrillic (not random garbage)
        $cyrillicCount = 0
        foreach ($ch in $decoded.ToCharArray()) {
            $cp = [int]$ch
            if ($cp -ge 0x0400 -and $cp -le 0x04FF) { $cyrillicCount++ }
        }

        $totalChars = $decoded.Length
        $cyrillicPct = if ($totalChars -gt 0) { ($cyrillicCount / $totalChars) * 100 } else { 0 }

        if ($cyrillicPct -gt 5) {
            # Looks like valid Cyrillic encoded in CP1251
            $fixed = $utf8.GetBytes($decoded)
            [System.IO.File]::WriteAllBytes($path, $fixed)
            Write-Host "  Fixed: $path" -ForegroundColor Green
            Write-Host "  Detected: CP1251 ($([math]::Round($cyrillicPct, 1))% Cyrillic)" -ForegroundColor DarkGray
            Write-Host "  Converted to: UTF-8" -ForegroundColor DarkGray
        } else {
            # Try UTF-8
            $utf8Decoded = $utf8.GetString($bytes)
            $hasCyrillic = $false
            foreach ($ch in $utf8Decoded.ToCharArray()) {
                $cp = [int]$ch
                if ($cp -ge 0x0400 -and $cp -le 0x04FF) { $hasCyrillic = $true; break }
            }
            if ($hasCyrillic) {
                Write-Host "  File is already valid UTF-8 with Cyrillic" -ForegroundColor Green
            } else {
                Write-Host "  Cannot detect encoding - file may not contain Cyrillic" -ForegroundColor Yellow
            }
        }

    } elseif ($mode -eq '4') {
        # Show encoding info
        Write-Host ''
        $path = (Read-Host (T 'Enter file path')).Trim()
        $path = $path.Trim('"').Trim()

        if (-not (Test-Path -LiteralPath $path)) {
            Write-Host (T 'File not found.') -ForegroundColor Red
            return
        }

        $bytes = [System.IO.File]::ReadAllBytes($path)
        $size = (Get-Item -LiteralPath $path).Length

        Write-Host "  File: $path" -ForegroundColor White
        Write-Host "  Size: $size bytes" -ForegroundColor DarkGray

        # BOM detection
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            Write-Host (T '  BOM: UTF-8 BOM') -ForegroundColor Yellow
        } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
            Write-Host (T '  BOM: UTF-16 LE BOM') -ForegroundColor Yellow
        } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
            Write-Host (T '  BOM: UTF-16 BE BOM') -ForegroundColor Yellow
        } else {
            Write-Host (T '  BOM: None') -ForegroundColor DarkGray
        }

        # UTF-8 validation
        $isUtf8 = $true
        try {
            $dec = [System.Text.UTF8Encoding]::new($false, $true)
            $null = $dec.GetString($bytes)
        } catch {
            $isUtf8 = $false
        }
        Write-Host "  Valid UTF-8: $(if ($isUtf8) { 'YES' } else { 'NO' })" -ForegroundColor $(if ($isUtf8) { 'Green' } else { 'Red' })

        # High bytes analysis
        $highCount = 0
        foreach ($b in $bytes) { if ($b -gt 127) { $highCount++ } }
        Write-Host "  High bytes (>127): $highCount" -ForegroundColor DarkGray

        # Cyrillic detection
        if ($isUtf8) {
            $text = [System.Text.Encoding]::UTF8.GetString($bytes)
            $cyrillicCount = 0
            foreach ($ch in $text.ToCharArray()) {
                $cp = [int]$ch
                if ($cp -ge 0x0400 -and $cp -le 0x04FF) { $cyrillicCount++ }
            }
            if ($cyrillicCount -gt 0) {
                Write-Host "  Cyrillic chars: $cyrillicCount" -ForegroundColor Cyan
            }
        }

        # First 200 chars preview
        if ($isUtf8) {
            $text = [System.Text.Encoding]::UTF8.GetString($bytes)
            $preview = $text.Substring(0, [Math]::Min(200, $text.Length))
            Write-Host "  Preview: $preview" -ForegroundColor DarkGray
        }

    } elseif ($mode -eq '5') {
        # Add BOM to BOM-less .ps1 files - the reverse repair. The scanner
        # (option 1) treats .ps1 BOM as required; this heals foreign scripts
        # that non-ASCII-literal code and would garble under PowerShell 5.1's
        # ANSI fallback (comments/strings become mojibake on RU Windows).
        # Scan defaults to the install dir - the file may sit anywhere.
        Write-Host ''
        Write-Host (T '  Scans a folder for .ps1 files WITHOUT a BOM that contain non-ASCII') -ForegroundColor White
        Write-Host (T '  characters - those garble under PowerShell 5.1 (ANSI fallback).') -ForegroundColor White
        $path = (Read-Host (T 'Enter folder (Enter = install dir)')).Trim().Trim('"')
        if (-not $path) { $path = $ScriptDir }
        if (-not (Test-Path -LiteralPath $path -PathType Container)) {
            Write-Host "Folder not found: $path" -ForegroundColor Red
            return
        }
        $files = @((Get-ChildItem -LiteralPath $path -Filter '*.ps1' -Recurse -File -ErrorAction SilentlyContinue) |
            Where-Object { $_.FullName -notmatch '\\.git\\' -and $_.FullName -notmatch '\\.freebuff\\' })
        $candidates = @()
        foreach ($f in $files) {
            $b = [System.IO.File]::ReadAllBytes($f.FullName)
            if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { continue }
            if ($b.Length -ge 2 -and (($b[0] -eq 0xFF -and $b[1] -eq 0xFE) -or ($b[0] -eq 0xFE -and $b[1] -eq 0xFF))) { continue }
            # UTF-16 without BOM: NUL byte in the first two - not a repair case.
            if ($b.Length -ge 2 -and ($b[0] -eq 0 -or $b[1] -eq 0)) { continue }
            $nonAscii = $false
            for ($i = 0; $i -lt $b.Length; $i++) {
                if ($b[$i] -gt 127) { $nonAscii = $true; break }
            }
            if ($nonAscii) { $candidates += $f }
        }
        if ($candidates.Count -eq 0) {
            Write-Host (T '  No repairable .ps1 files found (all have a BOM, UTF-16, or pure ASCII).') -ForegroundColor Green
            return
        }
        Write-Host "  Repairable .ps1 files (BOM-less, contains non-ASCII):" -ForegroundColor Yellow
        foreach ($f in $candidates) { Write-Host "    $($f.FullName.Substring($path.Length).TrimStart('\'))" -ForegroundColor Yellow }
        $resp = Read-Host "  Prepend UTF-8 BOM to $($candidates.Count) file(s)? (y/N)"
        if ($resp -ne 'y' -and $resp -ne 'Y') {
            Write-Host (T '  Cancelled - nothing written.') -ForegroundColor DarkGray
            return
        }
        foreach ($f in $candidates) {
            try {
                $b = [System.IO.File]::ReadAllBytes($f.FullName)
                # Explicit EF BB BF byte array - a char 0xFEFF does not fit a byte.
                $out = New-Object byte[] (3 + $b.Length)
                $out[0] = 0xEF; $out[1] = 0xBB; $out[2] = 0xBF
                [Array]::Copy($b, 0, $out, 3, $b.Length)
                [System.IO.File]::WriteAllBytes($f.FullName, $out)
            } catch {
                Write-Host "  FAILED: $($f.Name) ($($_.Exception.Message))" -ForegroundColor Red
                continue
            }
            Write-Host "  BOM added: $($f.Name)" -ForegroundColor Green
        }
        Write-Host (T '  Done. Re-run option 1 to confirm every .ps1 now reports the BOM as required.') -ForegroundColor Green
    }
}

function Test-ScriptDependencies {
    Write-Host ''
    Write-Host '=== Script Dependencies Test ===' -ForegroundColor Cyan
    Write-Host ''

    $ok = 0
    $fail = 0

    # 1. MuMuManager.exe
    Write-Host '[1] MuMuManager.exe' -ForegroundColor Yellow
    if (Test-Path -LiteralPath $MumuPath) {
        Write-Host "  Path: $MumuPath" -ForegroundColor DarkGray
        $ver = & $MumuPath version 2>&1 | Out-String
        Write-Host "  Version: $($ver.Trim())" -ForegroundColor Green
        $ok++
    } else {
        Write-Host "  NOT FOUND: $MumuPath" -ForegroundColor Red
        $fail++
    }

    # 2. ADB
    Write-Host ''
    Write-Host '[2] ADB' -ForegroundColor Yellow
    $adb = Join-Path (Split-Path $MumuPath -Parent) 'shell\adb.exe'
    if (Test-Path $adb) {
        $adbVer = & $adb version 2>&1 | Out-String
        Write-Host "  Path: $adb" -ForegroundColor DarkGray
        Write-Host "  $($adbVer.Trim().Split("`n")[0])" -ForegroundColor Green
        $ok++
    } else {
        $sysAdb = Get-Command adb.exe -ErrorAction SilentlyContinue
        if ($sysAdb) {
            Write-Host "  System ADB: $($sysAdb.Source)" -ForegroundColor Green
            $ok++
        } else {
            Write-Host '  NOT FOUND' -ForegroundColor Red
            $fail++
        }
    }

    # 3. Java
    Write-Host ''
    Write-Host '[3] Java' -ForegroundColor Yellow
    $java = Get-Command java.exe -ErrorAction SilentlyContinue
    if ($java) {
        $javaVer = & java.exe -version 2>&1 | Out-String
        Write-Host "  $($javaVer.Trim().Split("`n")[0])" -ForegroundColor Green
        $ok++
    } else {
        Write-Host '  NOT FOUND (optional for ADB-based features)' -ForegroundColor DarkGray
    }

    # 4. tar.exe
    Write-Host ''
    Write-Host '[4] tar.exe' -ForegroundColor Yellow
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (Test-Path $tar) {
        Write-Host '  Available' -ForegroundColor Green
        $ok++
    } else {
        Write-Host '  NOT FOUND (backup archiving will use Compress-Archive)' -ForegroundColor DarkGray
    }

    # 5. robocopy
    Write-Host ''
    Write-Host '[5] robocopy' -ForegroundColor Yellow
    $robocopy = Get-Command robocopy.exe -ErrorAction SilentlyContinue
    if ($robocopy) {
        Write-Host '  Available' -ForegroundColor Green
        $ok++
    } else {
        Write-Host '  NOT FOUND (backup/restore will use Copy-Item)' -ForegroundColor Red
        $fail++
    }

    # 6. curl.exe
    Write-Host ''
    Write-Host '[6] curl.exe' -ForegroundColor Yellow
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        Write-Host '  Available' -ForegroundColor Green
        $ok++
    } else {
        Write-Host '  NOT FOUND (updates will not work)' -ForegroundColor Red
        $fail++
    }

    # 7. gh CLI
    Write-Host ''
    Write-Host '[7] GitHub CLI (gh)' -ForegroundColor Yellow
    $gh = Get-Command gh.exe -ErrorAction SilentlyContinue
    if ($gh) {
        Write-Host '  Available' -ForegroundColor Green
        $ok++
    } else {
        Write-Host '  NOT FOUND (optional)' -ForegroundColor DarkGray
    }

    # 8. GitHub token
    Write-Host ''
    Write-Host '[8] GitHub token' -ForegroundColor Yellow
    if ($GitHubToken) {
        Write-Host '  Loaded: YES' -ForegroundColor Green
        $ok++
    } else {
        Write-Host '  Loaded: NO (public repo OK, private needs token)' -ForegroundColor DarkGray
    }

    # Summary
    Write-Host ''
    Write-Host '=== Summary ===' -ForegroundColor Cyan
    Write-Host "  OK: $ok  |  Failed: $fail" -ForegroundColor $(if ($fail -gt 0) { 'Yellow' } else { 'Green' })
    if ($fail -eq 0) {
        Write-Host '  STATUS: ALL DEPENDENCIES OK' -ForegroundColor Green
    } else {
        Write-Host '  STATUS: SOME DEPENDENCIES MISSING' -ForegroundColor Yellow
    }
    Write-Host ''
}

function Set-EphemeralToken {
    # Read a token via SecureString, validate it, and set it for
    # the current session only — nothing written to disk.
    Write-Host ''
    Write-Host 'Enter token (session only, not saved):' -ForegroundColor DarkCyan
    $sec = Read-Host -AsSecureString
    if (ConvertFrom-SecureToken $sec) {
        $plain = ConvertFrom-SecureToken $sec
        Write-Host 'Testing...' -ForegroundColor Yellow
        $rawStr = Invoke-GitHubApiGet -Url 'https://api.github.com/user' -Token $plain
        $user = $rawStr | ConvertFrom-Json
        if ($user.login) {
            $script:GitHubToken = $plain
            $masked = if ($plain.Length -gt 8) {
                $plain.Substring(0, 4) + '****' + $plain.Substring($plain.Length - 4)
            } else { '****' }
            Write-Host "  Ephemeral token active: $masked" -ForegroundColor DarkCyan
            Write-Host "  User: $($user.login)" -ForegroundColor DarkCyan
            Write-Host '  Token will be lost when menu exits (not saved to disk).' -ForegroundColor DarkCyan
        } else {
            Write-Host 'Token rejected by GitHub.' -ForegroundColor Red
        }
    } else {
        Write-Host 'Cancelled (empty input).' -ForegroundColor Yellow
    }
}

function Update-Token {
    Write-Host ''
    Write-Host (T '======================================') -ForegroundColor Cyan
    Write-Host (T '    GitHub Token Manager (DPAPI)') -ForegroundColor Cyan
    Write-Host (T '======================================') -ForegroundColor Cyan
    Write-Host ''

    while ($true) {
    $stored = $false
    $tokenPath = $null
    if (Test-Path -LiteralPath $DpapiTokenFile -PathType Leaf) {
        $tokenPath = $DpapiTokenFile
        $stored = $true
    } elseif (Test-Path -LiteralPath $TokenFile -PathType Leaf) {
        $tokenPath = $TokenFile
        $stored = $true
    }

    # Also show if an ephemeral token is active
    if ($script:GitHubToken -and -not $stored) {
        $ephMasked = if ($script:GitHubToken.Length -gt 8) {
            $script:GitHubToken.Substring(0, 4) + '****' + $script:GitHubToken.Substring($script:GitHubToken.Length - 4)
        } else { '****' }
        Write-Host "  Ephemeral token: $ephMasked (session only, not saved)" -ForegroundColor DarkCyan
        Write-Host ''
    }

    if ($stored) {
        # Show token info
        $user = $null
        try {
            $plain = if ($tokenPath -eq $DpapiTokenFile) {
                $enc = (Get-Content -LiteralPath $DpapiTokenFile -Raw -Encoding UTF8).Trim()
                $sec = ConvertTo-SecureString $enc
                ConvertFrom-SecureToken $sec
            } else {
                Get-Content -LiteralPath $TokenFile -Raw
            }
            $masked = if ($plain.Length -gt 8) {
                $plain.Substring(0, 4) + '****' + $plain.Substring($plain.Length - 4)
            } else { '****' }

            $rawStr = Invoke-GitHubApiGet -Url 'https://api.github.com/user' -Token $plain
            $user = $rawStr | ConvertFrom-Json

            if ($user.login) {
                Write-Host "  Token:   $masked" -ForegroundColor Green
                Write-Host "  User:    $($user.login)" -ForegroundColor Green
                # /user does not report scopes or the token kind: permissions
                # is a repository field, and plan is absent for most tokens, so
                # every token used to print an empty Scope and "Classic PAT".
                if ($user.permissions) { Write-Host "  Scope:   $($user.permissions -join ', ')" -ForegroundColor DarkGray }
                $kind = if ($plain -like 'gho_*') { 'OAuth' } elseif ($plain -like 'github_pat_*') { 'Fine-grained PAT' } elseif ($plain -like 'ghp_*') { 'Classic PAT' } else { 'Unknown' }
                Write-Host "  Type:    $kind" -ForegroundColor DarkGray
            } else {
                Write-Host "  Token:   $masked (INVALID)" -ForegroundColor Red
            }
        } catch {
            Write-Host (T '  Token:   exists but cannot read') -ForegroundColor Yellow
        }
        Write-Host "  Storage: $(if ($tokenPath -eq $DpapiTokenFile) { 'DPAPI encrypted' } else { 'Plaintext (legacy)' })" -ForegroundColor $(if ($tokenPath -eq $DpapiTokenFile) { 'Green' } else { 'Yellow' })
        Write-Host ''
        Write-Host (T '  [1] Update token') -ForegroundColor Yellow
        Write-Host (T '  [2] Test token') -ForegroundColor Yellow
        Write-Host (T '  [3] Remove token (public repo)') -ForegroundColor Yellow
        Write-Host (T '  [S] Show stored token') -ForegroundColor Yellow
        Write-Host (T '  [E] Use token for this session only (not saved)') -ForegroundColor DarkCyan
        Write-Host (T '  [0] Cancel') -ForegroundColor Yellow
        $choice = Read-Host (T 'Select option')

        if ($choice -eq '3') {
            Remove-Item -LiteralPath $DpapiTokenFile -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $TokenFile -Force -ErrorAction SilentlyContinue
            Write-Host (T 'Token removed! Auto-update works without token for public repos.') -ForegroundColor Green
            continue
        } elseif ($choice -eq '2') {
            if ($user -and $user.login) {
                Write-Host "Token is valid for user: $($user.login)" -ForegroundColor Green
            } else {
                Write-Host (T 'Token is invalid or expired!') -ForegroundColor Red
            }
            continue
        } elseif ($choice -eq 'e' -or $choice -eq 'E') {
            Set-EphemeralToken
            continue
        } elseif ($choice -eq 's' -or $choice -eq 'S') {
            continue
        } elseif ($choice -eq '0') {
            return
        } elseif ($choice -ne '1') {
            Write-Host (T 'Cancelled.') -ForegroundColor Yellow
            continue
        }
    } else {
        Write-Host (T 'No token configured.') -ForegroundColor Yellow
        Write-Host (T '  [1] Add token') -ForegroundColor Yellow
        Write-Host (T '  [E] Use token for this session only (not saved)') -ForegroundColor DarkCyan
        Write-Host (T '  [0] Cancel') -ForegroundColor Yellow
        $choice = Read-Host (T 'Select option')
        if ($choice -eq 'e' -or $choice -eq 'E') {
            Set-EphemeralToken
            continue
        } elseif ($choice -eq '0') {
            return
        } elseif ($choice -ne '1') {
            Write-Host (T 'Cancelled.') -ForegroundColor Yellow
            continue
        }
    }

    # Masked input: the token is captured as a SecureString and never echoed.
    Write-Host ''
    Write-Host (T 'Enter new token (input hidden):') -ForegroundColor Cyan
    $sec = Read-Host -AsSecureString
    if (ConvertFrom-SecureToken $sec) {
        $plain = ConvertFrom-SecureToken $sec
        Write-Host (T 'Testing...') -ForegroundColor Yellow
        $rawStr = Invoke-GitHubApiGet -Url 'https://api.github.com/user' -Token $plain
        if (-not $rawStr.Trim()) {
            Write-Host (T 'Token check failed: GitHub did not respond (network problem). Nothing was saved.') -ForegroundColor Red
            Write-Host (T 'Note: a valid token is NOT invalidated by a failed check. Try again later.') -ForegroundColor Yellow
            return
        }
        $user = $rawStr | ConvertFrom-Json
        if (-not $user.login) {
            if ($rawStr -match 'Bad credentials') {
                Write-Host (T 'Token rejected by GitHub (Bad credentials) - the token is wrong or revoked. Nothing was saved.') -ForegroundColor Red
            } else {
                Write-Host (T 'Token validation failed: unexpected response from GitHub (see above). Nothing was saved.') -ForegroundColor Red
                Write-Host ($rawStr.Trim() | Select-Object -First 1) -ForegroundColor DarkGray
            }
            return
        }
        # Sigma FP: "Unsigned Image Loaded Into LSASS" - This is NOT LSASS injection.
        # Uses standard .NET DPAPI via ConvertFrom-SecureString (ProtectedData CurrentUser scope).
        # No DLL/EXE loads into LSASS, no process injection. Credential is per-user encrypted.
        # NOTE: the DPAPI blob is user/machine-scoped and not portable by hand. If the
        # stored .github-token.dpapi becomes unreadable (e.g. moved between machines/users
        # or corrupted), do not hand-edit or try to decrypt it outside the script; re-save
        # the token via menu [K] so it is recreated through this code path.
        # Script is Authenticode-signed after [CRT] (see Get-AuthenticodeSignature).
        ConvertFrom-SecureString -SecureString $sec |
            Set-Content -LiteralPath $DpapiTokenFile -Force
        Set-TokenFileAcl -Path $DpapiTokenFile
        Remove-Item -LiteralPath $TokenFile -Force -ErrorAction SilentlyContinue
        $script:GitHubToken = $plain
        Write-Host "Token valid! User: $($user.login)" -ForegroundColor Green
        Write-Host (T 'Saved ENCRYPTED via DPAPI (.github-token.dpapi)') -ForegroundColor Green
    } else {
        Write-Host (T 'Cancelled (empty input).') -ForegroundColor Yellow
    }
    }  # end while
}

function Get-GitLabRepoDownloadSettings {
    # Reads the self-hosted GitLab repository download settings from the UI
    # settings file: URL (https only, http only for loopback), project path,
    # and token. Invalid values come back as empty strings.
    param([string]$SettingsPath)
    $result = [pscustomobject]@{ BaseUrl = 'https://gitlab.com'; Project = 'mumumanager-cli/mumu-manager-cli-menu'; Token = '' }
    if (-not $SettingsPath) {
        $base = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
        $SettingsPath = Join-Path $base 'mumu-ui.settings.json'
    }
    if (-not (Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { return $result }
    try {
        $sj = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json
        $b = ([string]$sj.GitLabUrl).Trim().TrimEnd('/')
        if ($b) {
            if ($b -match '^https://[^\s''"<>]+$' -or $b -match '^http://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$') { $result.BaseUrl = $b } # DevSkim: ignore DS137138,DS162092
            else { $result.BaseUrl = '' }
        }
        $p = ([string]$sj.GitLabProject).Trim().Trim('/')
        if ($p) {
            if ($p -match '^[A-Za-z0-9][A-Za-z0-9_.\-]*(/[A-Za-z0-9_.\-]+)*$') { $result.Project = $p }
            else { $result.Project = '' }
        }
        $result.Token = ([string]$sj.GitLabToken).Trim()
    } catch { Write-Debug "GitLab download settings read failed: $($_.Exception.Message)" }
    if (-not $result.Token -and (Get-Command Get-GitLabToken -ErrorAction SilentlyContinue)) {
        try {
            $storedToken = Get-GitLabToken -Type 'api-token' -ErrorAction SilentlyContinue
            if ($storedToken) { $result.Token = [string]$storedToken }
        } catch { Write-Debug "GitLab token store read failed: $($_.Exception.Message)" }
    }
    return $result
}

function Get-GitLabGitAuthEnv {
    # Process environment variables that add the GitLab token as an HTTP
    # header to this git call only: no global git config change and no token
    # in the command line. GitLab accepts the OAuth2 token as user 'oauth2'.
    param([string]$Token)
    if (-not $Token) { return @{} }
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("oauth2:$Token"))
    return @{
        'GIT_CONFIG_COUNT' = '1'
        'GIT_CONFIG_KEY_0' = 'http.extraHeader'
        'GIT_CONFIG_VALUE_0' = "Authorization: Basic $b64"
    }
}

function Download-Repository {
    Write-Host ''
    Write-Host (T '=== Download Repository ===') -ForegroundColor Cyan
    Write-Host "  Repo: $GitHubRepo" -ForegroundColor DarkGray
    Write-Host ''

    # Helper: get target path with shortcuts
    function Get-TargetPath {
        param([string]$Prompt = 'Target directory')
        Write-Host ''
        Write-Host (T 'Quick paths:') -ForegroundColor DarkGray
        Write-Host "  [D] Desktop\MuMuManager-CLI-Menu" -ForegroundColor White
        Write-Host "  [W] Downloads\MuMuManager-CLI-Menu" -ForegroundColor White
        Write-Host "  [C] Current folder ($PWD.Path)" -ForegroundColor White
        Write-Host "  [B] Browse for folder..." -ForegroundColor White
        Write-Host ''
        $userInput = (Read-Host "$Prompt (D/W/C/B or path)").Trim()
        $userInput = $userInput.Trim('"').Trim()
        switch ($userInput.ToUpper()) {
            'D' { return Join-Path ([Environment]::GetFolderPath('Desktop')) 'MuMuManager-CLI-Menu' }
            'W' { return Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\MuMuManager-CLI-Menu' }
            'C' { return $PWD.Path }
            'B' {
                try {
                    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
                    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
                    $dialog.Description = 'Select folder for MuMuManager-CLI-Menu'
                    $dialog.ShowNewFolderButton = $true
                    $dialog.SelectedPath = $PWD.Path
                    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                        return Join-Path $dialog.SelectedPath 'MuMuManager-CLI-Menu'
                    }
                    return $null
                } catch {
                    Write-Host (T '  Folder browser unavailable, enter path manually') -ForegroundColor Yellow
                    $manual = (Read-Host (T 'Enter full path')).Trim()
                    return $manual.Trim('"').Trim()
                }
            }
            default {
                if ($userInput) { return $userInput }
                else { return Join-Path $PWD.Path 'MuMuManager-CLI-Menu' }
            }
        }
    }

    # 1. Choose download method
    Write-Host (T 'Download method:') -ForegroundColor Yellow
    Write-Host (T '  [1] Git clone (full repo with history; GitHub, GitFlic mirror or GitLab)') -ForegroundColor White
    Write-Host (T '  [2] Download release ZIP (specific version)') -ForegroundColor White
    Write-Host (T '  [3] Download latest release ZIP') -ForegroundColor White
    Write-Host (T '  [4] Update from GitHub (pull latest changes)') -ForegroundColor White
    Write-Host (T '  [5] Download single file from repo') -ForegroundColor White
    Write-Host ''
    $method = Read-Host (T 'Select method (1/2/3/4/5)')

    if ($method -eq '1') {
        # Git clone
        $targetDir = Get-TargetPath 'Clone to'
        if (-not $targetDir) { return }

        # Source selection: GitHub (default), the GitFlic mirror, or self-hosted GitLab.
        $srcChoice = (Read-Host (T 'Source (G=GitHub, F=GitFlic mirror, L=GitLab self-hosted, Enter=G)')).Trim().ToUpper()
        $useGitFlic = ($srcChoice -eq 'F')
        $useGitLab = ($srcChoice -eq 'L')
        $repoSettings = Get-GitLabRepoDownloadSettings
        if ($useGitLab) {
            if (-not $repoSettings.BaseUrl) {
                Write-Host (T '  GitLab URL is missing or not https (http is allowed only for localhost) - fill it in the settings window.') -ForegroundColor Red # DevSkim: ignore DS162092
                return
            }
            if (-not $repoSettings.Project) {
                Write-Host (T '  GitLab project is not set - fill it in the settings window.') -ForegroundColor Red
                return
            }
        }
        $gitLabLabel = if ($useGitLab) { "$($repoSettings.BaseUrl)/$($repoSettings.Project)" } else { '' }
        $cloneBaseUrl = if ($useGitFlic) { 'https://gitflic.ru/project/kinfe331/mumumanager-cli-menu.git' }
                        elseif ($useGitLab) { "$gitLabLabel.git" }
                        else { "https://github.com/$GitHubRepo.git" }
        $gitAuthEnv = if ($useGitLab) { Get-GitLabGitAuthEnv -Token $repoSettings.Token } else { @{} }

        # Fetch available branches. GitLab and GitFlic use ls-remote; the GitLab
        # token travels in the git HTTP header from the environment.
        Write-Host ''
        Write-Host (T 'Fetching branches...') -ForegroundColor DarkGray
        if ($useGitFlic -or $useGitLab) {
            $savedEnv = @{}
            foreach ($k in $gitAuthEnv.Keys) {
                $savedEnv[$k] = [Environment]::GetEnvironmentVariable($k)
                [Environment]::SetEnvironmentVariable($k, [string]$gitAuthEnv[$k])
            }
            try {
                $lsOut = & git ls-remote --heads $cloneBaseUrl 2>$null
            } finally {
                foreach ($k in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($k, $savedEnv[$k]) }
            }
            $branches = @()
            foreach ($line in $lsOut) {
                if ($line -match 'refs/heads/(.+)$') { $branches += [pscustomobject]@{ name = $Matches[1] } }
            }
        } else {
            $branchJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/branches"
            try { $branches = $branchJson | ConvertFrom-Json } catch { $branches = @() }
        }

        if ($branches -and $branches.Count -gt 0) {
            Write-Host (T '  Available branches:') -ForegroundColor DarkGray
            foreach ($b in $branches) {
                $marker = if ($b.name -eq 'main') { ' <-- default' } else { '' }
                Write-Host "    $($b.name)$marker" -ForegroundColor White
            }
        }
        $branch = (Read-Host "Branch (Enter=main)").Trim()
        if (-not $branch) { $branch = 'main' }

        $repoName = if ($useGitLab) { ($repoSettings.Project -split '/')[-1] } else { ($GitHubRepo -split '/')[-1] }
        # If target dir already ends with repo name, don't double-nest
        if ($targetDir.TrimEnd('\','/') -ieq (Join-Path (Split-Path $targetDir -Parent) $repoName).TrimEnd('\','/')) {
            $clonePath = $targetDir
        } else {
            $clonePath = Join-Path $targetDir $repoName
        }

        if (Test-Path -LiteralPath $clonePath) {
            Write-Host "  Directory already exists: $clonePath" -ForegroundColor Yellow
            $over = Read-Host (T 'Overwrite? (y/N)')
            if ($over -ne 'y' -and $over -ne 'Y') { return }
            Remove-Item -LiteralPath $clonePath -Recurse -Force -ErrorAction SilentlyContinue
        }

        Write-Host ''
        $cloneLabel = if ($useGitLab) { $gitLabLabel } else { $GitHubRepo }
        Write-Host "Cloning $cloneLabel ($branch)..." -ForegroundColor Cyan
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        if ($useGitFlic -or $useGitLab) {
            $cloneUrl = $cloneBaseUrl
        } else {
            $cloneUrl = "https://github.com/$GitHubRepo.git"
            if ($GitHubToken) {
                $cloneUrl = "https://$($GitHubToken)@github.com/$GitHubRepo.git"
            }
        }
        $savedEnv = @{}
        foreach ($k in $gitAuthEnv.Keys) {
            $savedEnv[$k] = [Environment]::GetEnvironmentVariable($k)
            [Environment]::SetEnvironmentVariable($k, [string]$gitAuthEnv[$k])
        }
        try {
            $cloneOutput = & git clone -b $branch $cloneUrl $clonePath 2>&1 | Out-String
        } finally {
            foreach ($k in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($k, $savedEnv[$k]) }
        }
        $progressMatch = [regex]::Matches($cloneOutput, 'Receiving objects.*?\d+%')
        if ($progressMatch.Count -gt 0) {
            Write-Host "  $($progressMatch[$progressMatch.Count - 1].Value)" -ForegroundColor DarkGray
        }
        $sw.Stop()
        Write-Host ''

        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $clonePath)) {
            $size = (Get-ChildItem -LiteralPath $clonePath -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            Write-Host ("Clone complete! {0:N2} MB in {1:mm\:ss}" -f ($size / 1MB), $sw.Elapsed) -ForegroundColor Green
            Write-Host "  Location: $clonePath" -ForegroundColor DarkGray
        } else {
            Write-Host (T 'Clone failed!') -ForegroundColor Red
        }

    } elseif ($method -eq '2') {
        # Specific release
        Write-Host ''
        Write-Host (T 'Fetching releases...') -ForegroundColor DarkGray
        $relListJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/releases?per_page=20"
        try { $releases = $relListJson | ConvertFrom-Json } catch { $releases = @() }

        if (-not $releases -or $releases.Count -eq 0) {
            Write-Host (T 'No releases found.') -ForegroundColor Yellow
            return
        }

        Write-Host ''
        Write-Host (T 'Available releases:') -ForegroundColor Cyan
        Write-Host ''
        for ($i = 0; $i -lt $releases.Count; $i++) {
            $r = $releases[$i]
            $marker = if ($i -eq 0) { ' <-- latest' } else { '' }
            $date = if ($r.published_at) { ($r.published_at -replace 'T.*','') } else { '' }
            $assetInfo = if ($r.assets -and $r.assets.Count -gt 0) {
                $zipCount = ($r.assets | Where-Object { $_.name -match '\.zip$' }).Count
                if ($zipCount -gt 0) { " [$zipCount ZIP]" } else { " [$($r.assets.Count) assets]" }
            } else { ' [no assets]' }
            $bodyPreview = if ($r.body) { ($r.body -split "`n" | Select-Object -First 1).Trim() } else { '' }
            if ($bodyPreview.Length -gt 60) { $bodyPreview = $bodyPreview.Substring(0, 57) + '...' }
            Write-Host "  [$($i + 1)] $($r.tag_name)  $date$assetInfo$marker" -ForegroundColor White
            if ($bodyPreview) { Write-Host "      $bodyPreview" -ForegroundColor DarkGray }
        }

        Write-Host ''
        $sel = Read-Host (T 'Select release (number)')
        if (-not ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $releases.Count)) {
            Write-Host (T 'Invalid selection.') -ForegroundColor Red
            return
        }
        $release = $releases[[int]$sel - 1]
        $tagName = $release.tag_name

        # Show release details
        Write-Host ''
        Write-Host "  Release: $($release.name)" -ForegroundColor Cyan
        Write-Host "  Tag:     $tagName" -ForegroundColor DarkGray
        if ($release.body) {
            $bodyLines = $release.body -split "`n" | Select-Object -First 5
            foreach ($line in $bodyLines) {
                if ($line.Trim()) { Write-Host "  $($line.Trim())" -ForegroundColor DarkGray }
            }
        }

        $zipAsset = $release.assets | Where-Object { $_.name -match '\.zip$' } | Select-Object -First 1

        if (-not $zipAsset) {
            Write-Host ''
            Write-Host (T '  No ZIP asset found - downloading files individually...') -ForegroundColor Yellow

            $targetDir = Get-TargetPath 'Download to'
            if (-not $targetDir) { return }

            $dlFiles = @('mumu-menu.ps1', 'README.md', 'SKILL.md', '.version')
            $ok = 0; $fail = 0
            foreach ($f in $dlFiles) {
                $fUrl = "https://api.github.com/repos/$GitHubRepo/contents/$f?ref=$tagName"
                $fDest = Join-Path $targetDir $f
                Write-Host "  $f" -ForegroundColor Yellow -NoNewline
                $dlArgs = @('-sS', '--fail', '--retry', '2', '--connect-timeout', '30', '--max-time', '30', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $fDest, $fUrl)
                & curl.exe @dlArgs 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $fDest) -and (Get-Item -LiteralPath $fDest).Length -gt 0) {
                    # Validate: detect JSON metadata instead of raw content
                    $fContent = Get-Content -LiteralPath $fDest -Raw -ErrorAction SilentlyContinue
                    if ($fContent -and $fContent.TrimStart().StartsWith('{') -and $fContent -match '"name"|"_links"|"encoding"') {
                        Remove-Item -LiteralPath $fDest -Force
                        Write-Host "  FAILED (JSON metadata returned)" -ForegroundColor Red
                        $fail++
                    } else {
                        $sz = '{0:N0}' -f ((Get-Item -LiteralPath $fDest).Length / 1KB)
                        Write-Host "  OK  ${sz} KB" -ForegroundColor Green
                        $ok++
                    }
                } else {
                    if (Test-Path -LiteralPath $fDest) { Remove-Item -LiteralPath $fDest -Force -ErrorAction SilentlyContinue }
                    Write-Host "  FAILED" -ForegroundColor Red
                    $fail++
                }
            }
            Write-Host ''
            Write-Host "Downloaded: $ok ok, $fail failed" -ForegroundColor $(if ($fail -gt 0) { 'Yellow' } else { 'Green' })
            return
        }

        $zipUrl = $zipAsset.browser_download_url
        $zipSize = '{0:N1} MB' -f ($zipAsset.size / 1MB)
        Write-Host "  Asset: $($zipAsset.name) ($zipSize)" -ForegroundColor White

        # Download location
        $targetDir = Get-TargetPath 'Download to'
        if (-not $targetDir) { return }

        if (-not (Test-Path -LiteralPath $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        $zipPath = Join-Path $targetDir $zipAsset.name

        Write-Host ''
        Write-Host "Downloading $($zipAsset.name)..." -ForegroundColor Cyan
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $errFile = Join-Path ([IO.Path]::GetTempPath()) ("mumu-dl-" + [Guid]::NewGuid().ToString('N') + '.err')
        $zipArgs = @('-#', '--fail', '--connect-timeout', '30', '--max-time', '300', '--retry', '3', '--retry-delay', '3', '-L', '-o', $zipPath, $zipUrl)
        & curl.exe @zipArgs 2>$errFile
        $curlExit = $LASTEXITCODE
        $sw.Stop()

        if ($curlExit -ne 0 -or -not (Test-Path -LiteralPath $zipPath) -or (Get-Item -LiteralPath $zipPath).Length -eq 0) {
            Write-Host (T 'Download failed!') -ForegroundColor Red
            if (Test-Path -LiteralPath $errFile) {
                $errMsg = (Get-Content -LiteralPath $errFile -Raw).Trim()
                if ($errMsg) { Write-Host "  $errMsg" -ForegroundColor DarkGray }
            }
            Write-Host "  curl exit code: $curlExit" -ForegroundColor DarkGray
            Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue
            return
        }
        Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue


        $actualSize = (Get-Item -LiteralPath $zipPath).Length
        Write-Host ''
        Write-Host ("Downloaded: {0:N1} MB in {1:mm\:ss}" -f ($actualSize / 1MB), $sw.Elapsed) -ForegroundColor Green

        # Extract
        $extract = Read-Host (T 'Extract now? (Y/n)')
        if ($extract -ne 'n' -and $extract -ne 'N') {
            $extractDir = Join-Path $targetDir ($zipAsset.name -replace '\.zip$', '')
            if (Test-Path -LiteralPath $extractDir) {
                Write-Host "  Extract dir exists: $extractDir" -ForegroundColor Yellow
                $ow = Read-Host (T 'Overwrite? (y/N)')
                if ($ow -ne 'y' -and $ow -ne 'Y') { return }
                Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }

            Write-Host (T 'Extracting...') -ForegroundColor Cyan
            $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
            if (Test-Path $tarExe) {
                & $tarExe -xf $zipPath -C $targetDir 2>&1 | Out-Null
            } else {
                Expand-Archive -Path $zipPath -DestinationPath $targetDir -Force
            }
            Write-Host "  Extracted to: $extractDir" -ForegroundColor Green
        }

    } elseif ($method -eq '3') {
        # Latest release
        Write-Host ''
        Write-Host (T 'Fetching latest release...') -ForegroundColor DarkGray
        $relJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/releases/latest"
        try { $release = $relJson | ConvertFrom-Json } catch { $release = $null }

        if (-not $release -or -not $release.tag_name) {
            Write-Host (T 'No releases found.') -ForegroundColor Yellow
            return
        }

        Write-Host ''
        Write-Host "  Latest: $($release.name) ($($release.tag_name))" -ForegroundColor Green
        Write-Host "  Date:   $($release.published_at)" -ForegroundColor DarkGray

        $zipAsset = $release.assets | Where-Object { $_.name -match '\.zip$' } | Select-Object -First 1
        if (-not $zipAsset) {
            Write-Host ''
            Write-Host (T '  No ZIP asset attached to this release.') -ForegroundColor Yellow
            Write-Host (T '  Falling back to individual file download...') -ForegroundColor DarkGray

            $targetDir = Get-TargetPath 'Download to'
            if (-not $targetDir) { return }

            $tag = $release.tag_name
            $dlFiles = @('mumu-menu.ps1', 'README.md', 'SKILL.md', '.version')
            $ok = 0; $fail = 0
            foreach ($f in $dlFiles) {
                $fUrl = "https://api.github.com/repos/$GitHubRepo/contents/$f?ref=$tag"
                $fDest = Join-Path $targetDir $f
                Write-Host "  $f" -ForegroundColor Yellow -NoNewline
                $dlArgs = @('-sS', '--fail', '--retry', '2', '--connect-timeout', '30', '--max-time', '30', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $fDest, $fUrl)
                & curl.exe @dlArgs 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $fDest) -and (Get-Item -LiteralPath $fDest).Length -gt 0) {
                    # Validate: detect JSON metadata instead of raw content
                    $fContent = Get-Content -LiteralPath $fDest -Raw -ErrorAction SilentlyContinue
                    if ($fContent -and $fContent.TrimStart().StartsWith('{') -and $fContent -match '"name"|"_links"|"encoding"') {
                        Remove-Item -LiteralPath $fDest -Force
                        Write-Host "  FAILED (JSON metadata returned)" -ForegroundColor Red
                        $fail++
                    } else {
                        $sz = '{0:N0}' -f ((Get-Item -LiteralPath $fDest).Length / 1KB)
                        Write-Host "  OK  ${sz} KB" -ForegroundColor Green
                        $ok++
                    }
                } else {
                    if (Test-Path -LiteralPath $fDest) { Remove-Item -LiteralPath $fDest -Force -ErrorAction SilentlyContinue }
                    Write-Host "  FAILED" -ForegroundColor Red
                    $fail++
                }
            }
            Write-Host ''
            Write-Host "Downloaded: $ok ok, $fail failed" -ForegroundColor $(if ($fail -gt 0) { 'Yellow' } else { 'Green' })
            return
        }

        $zipUrl = $zipAsset.browser_download_url
        $zipSize = '{0:N1} MB' -f ($zipAsset.size / 1MB)
        Write-Host "  Asset:  $($zipAsset.name) ($zipSize)" -ForegroundColor White

        $targetDir = Get-TargetPath 'Download to'
        if (-not $targetDir) { return }

        if (-not (Test-Path -LiteralPath $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        $zipPath = Join-Path $targetDir $zipAsset.name

        Write-Host ''
        Write-Host "Downloading $($zipAsset.name)..." -ForegroundColor Cyan
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $errFile = Join-Path ([IO.Path]::GetTempPath()) ("mumu-dl-" + [Guid]::NewGuid().ToString('N') + '.err')
        $zipArgs = @('-#', '--fail', '--connect-timeout', '30', '--max-time', '300', '--retry', '3', '--retry-delay', '3', '-L', '-o', $zipPath, $zipUrl)
        & curl.exe @zipArgs 2>$errFile
        $curlExit = $LASTEXITCODE
        $sw.Stop()

        if ($curlExit -ne 0 -or -not (Test-Path -LiteralPath $zipPath) -or (Get-Item -LiteralPath $zipPath).Length -eq 0) {
            Write-Host (T 'Download failed!') -ForegroundColor Red
            if (Test-Path -LiteralPath $errFile) {
                $errMsg = (Get-Content -LiteralPath $errFile -Raw).Trim()
                if ($errMsg) { Write-Host "  $errMsg" -ForegroundColor DarkGray }
            }
            Write-Host "  curl exit code: $curlExit" -ForegroundColor DarkGray
            Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue
            return
        }
        Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue


        $actualSize = (Get-Item -LiteralPath $zipPath).Length
        Write-Host ''
        Write-Host ("Downloaded: {0:N1} MB in {1:mm\:ss}" -f ($actualSize / 1MB), $sw.Elapsed) -ForegroundColor Green

        $extract = Read-Host (T 'Extract now? (Y/n)')
        if ($extract -ne 'n' -and $extract -ne 'N') {
            $extractDir = Join-Path $targetDir ($zipAsset.name -replace '\.zip$', '')
            if (Test-Path -LiteralPath $extractDir) {
                Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
            }
            Write-Host (T 'Extracting...') -ForegroundColor Cyan
            $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
            if (Test-Path $tarExe) {
                & $tarExe -xf $zipPath -C $targetDir 2>&1 | Out-Null
            } else {
                Expand-Archive -Path $zipPath -DestinationPath $targetDir -Force
            }
            Write-Host "  Extracted to: $extractDir" -ForegroundColor Green
        }
    } elseif ($method -eq '4') {
        # Update from GitHub
        Write-Host ''
        Write-Host (T '=== Update from GitHub ===') -ForegroundColor Cyan
        Write-Host ''

        # Check if we're in a git repo
        $inGitRepo = $false
        try {
            & git rev-parse --git-dir 2>$null | Out-Null
            $inGitRepo = $LASTEXITCODE -eq 0
        } catch { Write-Debug "Git detection failed: $($_.Exception.Message)" }

        if ($inGitRepo) {
            # Git repo - use git pull
            Write-Host (T 'Detected git repository. Using git pull...') -ForegroundColor Cyan
            Write-Host ''

            # Check current branch
            $currentBranch = & git branch --show-current 2>$null | Out-String
            $currentBranch = $currentBranch.Trim()
            Write-Host "  Current branch: $currentBranch" -ForegroundColor DarkGray

            # Check remote status
            Write-Host (T '  Fetching from remote...') -ForegroundColor DarkGray
            & git fetch origin 2>&1 | Out-Null

            # Check if there are changes
            $localHash = & git rev-parse HEAD 2>$null | Out-String
            $remoteHash = & git rev-parse "origin/$currentBranch" 2>$null | Out-String
            $localHash = $localHash.Trim()
            $remoteHash = $remoteHash.Trim()

            if ($localHash -eq $remoteHash) {
                Write-Host (T '  Already up to date!') -ForegroundColor Green
                return
            }

            # Show what will be updated
            Write-Host ''
            Write-Host (T '  Changes available:') -ForegroundColor Yellow
            $commits = & git log --oneline "$localHash..origin/$currentBranch" 2>&1 | Out-String
            if ($commits) {
                $commitLines = $commits.Trim() -split "`n" | Select-Object -First 10
                foreach ($line in $commitLines) {
                    Write-Host "    $line" -ForegroundColor White
                }
                $totalCommits = ($commits.Trim() -split "`n").Count
                if ($totalCommits -gt 10) {
                    Write-Host "    ... and $($totalCommits - 10) more commits" -ForegroundColor DarkGray
                }
            }

            Write-Host ''
            $confirm = Read-Host (T '  Pull changes? (Y/n)')
            if ($confirm -eq 'n' -or $confirm -eq 'N') {
                Write-Host (T '  Cancelled.') -ForegroundColor Yellow
                return
            }

            Write-Host ''
            Write-Host (T '  Pulling changes...') -ForegroundColor Cyan
            $result = & git pull origin $currentBranch 2>&1 | Out-String
            $exitCode = $LASTEXITCODE

            if ($exitCode -eq 0) {
                Write-Host ''
                Write-Host (T '  Update complete!') -ForegroundColor Green
                Write-Host "  $result" -ForegroundColor DarkGray
            } else {
                Write-Host ''
                Write-Host (T '  Pull failed!') -ForegroundColor Red
                Write-Host "  $result" -ForegroundColor Red
            }

        } else {
            # Not a git repo - download latest release
            Write-Host (T 'Not a git repository. Checking for updates...') -ForegroundColor Cyan
            Write-Host ''

            # Get latest release
            $relJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/releases/latest"
            try { $release = $relJson | ConvertFrom-Json } catch { $release = $null }

            if (-not $release -or -not $release.tag_name) {
                Write-Host (T 'No releases found.') -ForegroundColor Yellow
                return
            }

            # Check current version
            $localVer = ''
            if (Test-Path -LiteralPath $VersionFile) {
                try { $localVer = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
            }

            $remoteTag = $release.tag_name
            if ($localVer -eq $remoteTag) {
                Write-Host "  Up to date ($remoteTag)" -ForegroundColor Green
                return
            }

            # Show release info
            Write-Host "  Latest: $($release.name) ($remoteTag)" -ForegroundColor Green
            if ($release.published_at) {
                $published = try { [datetime]::Parse($release.published_at).ToString('yyyy-MM-dd HH:mm') } catch { $release.published_at }
                Write-Host "  Date:   $published" -ForegroundColor DarkGray
            }
            if ($localVer) {
                Write-Host "  Current: $localVer" -ForegroundColor DarkGray
            }

            # Show changelog
            if ($release.body) {
                Write-Host ''
                Write-Host (T '  --- Release notes ---') -ForegroundColor Cyan
                $lines = $release.body -split "`n"
                $shown = 0
                foreach ($line in $lines) {
                    if ($shown -ge 15) {
                        Write-Host (T '  ... (more in GitHub releases)') -ForegroundColor DarkGray
                        break
                    }
                    if ($line.Trim()) {
                        if ($line -match '^#{1,3}\s') {
                            Write-Host "  $line" -ForegroundColor Yellow
                        } elseif ($line -match '^-\s|^-\s\[') {
                            Write-Host "  $line" -ForegroundColor Green
                        } else {
                            Write-Host "  $line" -ForegroundColor White
                        }
                        $shown++
                    }
                }
                Write-Host (T '  ---------------------') -ForegroundColor Cyan
            }

            $zipAsset = $release.assets | Where-Object { $_.name -match '\.zip$' } | Select-Object -First 1
            if ($zipAsset) {
                $zipSize = '{0:N1} MB' -f ($zipAsset.size / 1MB)
                Write-Host "  Asset:  $($zipAsset.name) ($zipSize)" -ForegroundColor White
            }

            $confirm = Read-Host (T '  Download and update? (Y/n)')
            if ($confirm -eq 'n' -or $confirm -eq 'N') {
                Write-Host (T '  Cancelled.') -ForegroundColor Yellow
                return
            }

            if (-not $zipAsset) {
                # Fallback: download files individually from the release tag
                Write-Host ''
                Write-Host (T '  No ZIP asset found. Downloading files individually...') -ForegroundColor Yellow
                Write-Host ''
                $dlFiles = @('mumu-menu.ps1', 'README.md', 'SKILL.md', '.version')
                $ok = 0; $fail = 0
                foreach ($f in $dlFiles) {
                    $fUrl = "https://api.github.com/repos/$GitHubRepo/contents/$f?ref=$remoteTag"
                    $fDest = Join-Path $ScriptDir $f
                    Write-Host "  $f" -ForegroundColor Yellow -NoNewline
                    $dlArgs = @('-sS', '--fail', '--retry', '2', '--connect-timeout', '30', '--max-time', '30', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $fDest, $fUrl)
                        & curl.exe @dlArgs 2>$null | Out-Null
                    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $fDest) -and (Get-Item -LiteralPath $fDest).Length -gt 0) {
                        $fContent = Get-Content -LiteralPath $fDest -Raw -ErrorAction SilentlyContinue
                        if ($fContent -and $fContent.TrimStart().StartsWith('{') -and $fContent -match '"name"|"_links"|"encoding"') {
                            Remove-Item -LiteralPath $fDest -Force
                            Write-Host (T '  FAILED (JSON metadata)') -ForegroundColor Red
                            $fail++
                        } else {
                            $sz = '{0:N0}' -f ((Get-Item -LiteralPath $fDest).Length / 1KB)
                            Write-Host "  OK  ${sz} KB" -ForegroundColor Green
                            $ok++
                        }
                    } else {
                        if (Test-Path -LiteralPath $fDest) { Remove-Item -LiteralPath $fDest -Force -ErrorAction SilentlyContinue }
                        Write-Host (T '  FAILED') -ForegroundColor Red
                        $fail++
                    }
                }
                Write-Host ''
                if ($fail -eq 0) {
                    [System.IO.File]::WriteAllText($VersionFile, $remoteTag, (New-Object System.Text.UTF8Encoding($false)))
                    Write-Host "  Updated $ok file(s) to $remoteTag" -ForegroundColor Green
                } else {
                    Write-Host "  Updated $ok file(s), failed $fail" -ForegroundColor Yellow
                }
                Write-Host (T '  Restart the script to use the updated version.') -ForegroundColor Yellow
                return
            }

            # Backup current files
            $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
            $backupDir = Join-Path $ScriptDir "backup\$stamp"
            $filesToBackup = @('mumu-menu.ps1', 'SKILL.md', 'README.md', '.version')
            foreach ($f in $filesToBackup) {
                $p = Join-Path $ScriptDir $f
                if (Test-Path $p) {
                    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                    Copy-Item -LiteralPath $p -Destination (Join-Path $backupDir $f) -Force
                }
            }
            if (Test-Path $backupDir) {
                Write-Host ((T '  Backup saved: backup\{0}') -f $stamp) -ForegroundColor DarkGray
            }

            # Download ZIP
            $tmp = Join-Path $env:TEMP "mumu_update_$stamp.zip"
            Write-Host ''
            Write-Host "  Downloading $($zipAsset.name)..." -ForegroundColor Cyan
            $sw = [System.Diagnostics.Stopwatch]::StartNew()

            $zipArgs = @('-#', '--fail', '--connect-timeout', '30', '--max-time', '300', '--retry', '3', '--retry-delay', '3', '-L', '-o', $tmp, $zipUrl)
                & curl.exe @zipArgs 2>$null
            $sw.Stop()

            if (-not (Test-Path -LiteralPath $tmp)) {
                Write-Host (T '  Download failed!') -ForegroundColor Red
                return
            }

            $actualSize = (Get-Item -LiteralPath $tmp).Length
            Write-Host ''
            Write-Host ("  Downloaded: {0:N1} MB in {1:mm\:ss}" -f ($actualSize / 1MB), $sw.Elapsed) -ForegroundColor Green

            # Extract and update
            Write-Host ''
            Write-Host (T '  Extracting and updating files...') -ForegroundColor Cyan
            $tmpDir = Join-Path $env:TEMP "mumu_update_$stamp"
            New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

            $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
            if (Test-Path $tarExe) {
                & $tarExe -xf $tmp -C $tmpDir 2>$null
            } else {
                Expand-Archive -Path $tmp -DestinationPath $tmpDir -Force
            }

            # Find extracted folder
            $extractedDir = Get-ChildItem -LiteralPath $tmpDir -Directory | Select-Object -First 1
            if (-not $extractedDir) {
                $extractedDir = [pscustomobject]@{ FullName = $tmpDir }
            }

            # Copy files
            $updated = 0
            $failed = 0
            foreach ($f in $filesToBackup) {
                $src = Join-Path $extractedDir.FullName $f
                $dst = Join-Path $ScriptDir $f
                if (Test-Path -LiteralPath $src) {
                    try {
                        # Handle self-update: rename running script first
                        if ($f -eq 'mumu-menu.ps1') {
                            $oldFile = "$dst.old"
                            if (Test-Path -LiteralPath $oldFile) {
                                Remove-Item -LiteralPath $oldFile -Force -ErrorAction SilentlyContinue
                            }
                            Copy-Item -LiteralPath $dst -Destination $oldFile -Force -ErrorAction SilentlyContinue
                        }
                        Copy-Item -LiteralPath $src -Destination $dst -Force
                        $updated++
                    } catch {
                        Write-Host "    Failed: $f - $($_.Exception.Message)" -ForegroundColor Red
                        $failed++
                    }
                }
            }

            # Update .version file. WriteAllText with UTF8Encoding($false) -
            # PS 5.1 'Set-Content -Encoding UTF8' emits a BOM, which would
            # re-introduce the exact drift [UW] keeps repairing.
            if ($updated -gt 0 -and $failed -eq 0) {
                try {
                    [System.IO.File]::WriteAllText($VersionFile, $remoteTag, (New-Object System.Text.UTF8Encoding($false)))
                } catch {
                    Write-Host "  Warning: Could not update .version ($($_.Exception.Message))" -ForegroundColor Yellow
                }
            }

            # Cleanup
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

            Write-Host ''
            if ($updated -gt 0 -and $failed -eq 0) {
                Write-Host "  Updated $updated file(s) to $remoteTag!" -ForegroundColor Green
                $null = Restore-ScriptSignature
            } elseif ($updated -gt 0) {
                Write-Host "  Updated $updated file(s), failed $failed" -ForegroundColor Yellow
            }
            if ($failed -gt 0) {
                Write-Host "  Failed: $failed file(s)" -ForegroundColor Red
            }
            Write-Host "  Backup: backup\$stamp" -ForegroundColor DarkGray
            Write-Host ''
            Write-Host (T '  Restart the script to use the updated version.') -ForegroundColor Yellow
        }

    } elseif ($method -eq '5') {
        # Download single file
        Write-Host ''
        Write-Host (T 'Download single file from repository') -ForegroundColor Cyan
        Write-Host ''

        # Choose source
        Write-Host (T 'Source:') -ForegroundColor Yellow
        Write-Host (T '  [1] From latest release') -ForegroundColor White
        Write-Host (T '  [2] From specific tag/branch') -ForegroundColor White
        Write-Host ''
        $src = Read-Host (T 'Select (1/2)')
        $ref = ''
        if ($src -eq '2') {
            $ref = (Read-Host (T 'Tag or branch name (Enter=main)')).Trim()
            if (-not $ref) { $ref = 'main' }
        } else {
            # Get latest tag
            $ltJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/releases/latest"
            try { $lt = $ltJson | ConvertFrom-Json } catch { $lt = $null }
            if ($lt.tag_name) { $ref = $lt.tag_name; Write-Host "  Using: $ref" -ForegroundColor DarkGray }
            else { $ref = 'main'; Write-Host (T '  Using: main (no releases found)') -ForegroundColor DarkGray }
        }

        # List files in repo root
        Write-Host ''
        Write-Host "Fetching file list ($ref)..." -ForegroundColor DarkGray
        $listJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/contents/?ref=$ref"
        try { $files = $listJson | ConvertFrom-Json } catch { $files = @() }

        if (-not $files -or $files.Count -eq 0) {
            Write-Host (T 'No files found.') -ForegroundColor Yellow
            return
        }

        # Show files
        Write-Host ''
        $idx = 0
        $fileList = @()
        foreach ($f in $files) {
            if ($f.type -eq 'file') {
                $idx++
                $sz = if ($f.size -gt 1MB) { "$([math]::Round($f.size/1MB, 1)) MB" }
                      elseif ($f.size -gt 1KB) { "$([math]::Round($f.size/1KB, 1)) KB" }
                      else { "$($f.size) B" }
                Write-Host "  [$idx] $($f.name) ($sz)" -ForegroundColor White
                $fileList += $f
            }
        }

        if ($fileList.Count -eq 0) {
            Write-Host (T 'No files in repository root.') -ForegroundColor Yellow
            return
        }

        # Also allow manual path entry
        Write-Host ''
        Write-Host "  [0] Enter file path manually" -ForegroundColor DarkGray
        Write-Host ''
        $fSel = Read-Host "Select file (1-$($fileList.Count) or 0 for manual path)"

        $downloadUrl = ''
        $fileName = ''
        if ($fSel -eq '0') {
            $filePath = (Read-Host (T 'File path (e.g. mumu-menu.ps1)')).Trim()
            if (-not $filePath) { return }
            $fileName = Split-Path $filePath -Leaf
            $downloadUrl = "https://api.github.com/repos/$GitHubRepo/contents/$filePath`?ref=$ref"
        } elseif ($fSel -match '^\d+$' -and [int]$fSel -ge 1 -and [int]$fSel -le $fileList.Count) {
            $chosen = $fileList[[int]$fSel - 1]
            $fileName = $chosen.name
            $downloadUrl = $chosen.url
        } else {
            Write-Host (T 'Invalid selection.') -ForegroundColor Red
            return
        }

        # Download
        $targetDir = Get-TargetPath 'Save to'
        if (-not $targetDir) { return }

        Write-Host ''
        Write-Host "Downloading $fileName from $ref..." -ForegroundColor Cyan
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $dlArgs = @('-sL', '--connect-timeout', '30', '--max-time', '120', '-o', (Join-Path $targetDir $fileName))

        $dlArgs += @('-H', 'Accept: application/vnd.github.v3.raw', $downloadUrl)
        & curl.exe @dlArgs 2>$null | Out-Null
        $sw.Stop()

        $destFile = Join-Path $targetDir $fileName
        if (Test-Path -LiteralPath $destFile) {
            $size = (Get-Item -LiteralPath $destFile).Length
            # Validate: detect JSON metadata instead of raw content
            $content = Get-Content -LiteralPath $destFile -Raw -ErrorAction SilentlyContinue
            if ($content -and $content.TrimStart().StartsWith('{')) {
                $isApiJson = $content -match '"name"|"sha"|"encoding"|"message"|"_links"'
                if ($isApiJson) {
                    Remove-Item -LiteralPath $destFile -Force
                    $apiMsg = try { ($content | ConvertFrom-Json).message } catch { 'JSON metadata returned instead of raw file' }
                    Write-Host "  API error: $apiMsg" -ForegroundColor Red
                    Write-Host (T '  (Server returned JSON; Accept header may be missing)') -ForegroundColor DarkGray
                    return
                }
            }
            $sz = '{0:N1} KB' -f ($size / 1KB)
            Write-Host ("  Saved: $fileName ($sz) in {0:mm\:ss}" -f $sw.Elapsed) -ForegroundColor Green
        } else {
            Write-Host (T '  Download failed!') -ForegroundColor Red
        }
    }
}

function Fix-ReleaseEncoding {
    if (-not $GitHubToken) {
        Write-Host ''
        Write-Host 'GitHub token is required.' -ForegroundColor Red
        return
    }

    Write-Host ''
    Write-Host '=== Fix Release Encoding ===' -ForegroundColor Cyan
    Write-Host ''

    # Fetch releases
    Write-Host 'Fetching releases...' -ForegroundColor DarkGray
    $relJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/releases" -ExtraArgs @('-H', 'Accept: application/vnd.github.v3+json')
    try { $releases = $relJson | ConvertFrom-Json } catch { $releases = @() }

    if (-not $releases -or $releases.Count -eq 0) {
        Write-Host 'No releases found.' -ForegroundColor Yellow
        return
    }

    Write-Host ''
    Write-Host 'Releases:' -ForegroundColor Cyan
    Write-Host ''
    for ($i = 0; $i -lt $releases.Count; $i++) {
        $r = $releases[$i]
        $hasCyrillic = $false
        if ($r.body) {
            foreach ($ch in $r.body.ToCharArray()) {
                $cp = [int]$ch
                if ($cp -ge 0x0400 -and $cp -le 0x04FF) { $hasCyrillic = $true; break }
            }
        }
        $status = if ($hasCyrillic) { 'OK' } else { 'CHECK' }
        $color = if ($hasCyrillic) { 'Green' } else { 'Yellow' }
        $marker = if ($i -eq 0) { ' <-- latest' } else { '' }
        Write-Host "  [$($i + 1)] $($r.tag_name) [$status]$marker" -ForegroundColor $color
    }

    Write-Host ''
    $sel = Read-Host 'Select release to fix (number, or Enter to cancel)'
    if (-not ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $releases.Count)) {
        return
    }
    $chosen = $releases[[int]$sel - 1]

    Write-Host ''
    Write-Host "Release: $($chosen.tag_name)" -ForegroundColor Cyan
    Write-Host "Title:   $($chosen.name)" -ForegroundColor White

    # Check current body for encoding issues
    $body = if ($chosen.body) { $chosen.body } else { '' }
    $hasCyrillic = $false
    $hasMojibake = $false
    foreach ($ch in $body.ToCharArray()) {
        $cp = [int]$ch
        if ($cp -ge 0x0400 -and $cp -le 0x04FF) { $hasCyrillic = $true }
        if ($cp -ge 0xC0 -and $cp -le 0xFF -and $cp -ne 0x2013 -and $cp -ne 0x2014) { $hasMojibake = $true }
    }

    if ($hasCyrillic -and -not $hasMojibake) {
        Write-Host '  Encoding: OK (valid Cyrillic detected)' -ForegroundColor Green
        $fix = Read-Host '  Re-encode anyway? (y/N)'
        if ($fix -ne 'y' -and $fix -ne 'Y') { return }
    } elseif ($hasMojibake) {
        Write-Host '  Encoding: MOJIBAKE DETECTED' -ForegroundColor Red
    } else {
        Write-Host '  Encoding: No Cyrillic in body' -ForegroundColor Yellow
    }

    # New notes
    Write-Host ''
    Write-Host 'Enter new release notes (empty line to finish):' -ForegroundColor Yellow
    $newNotes = ''
    while ($true) {
        $line = Read-Host '> '
        if (-not $line) { break }
        $newNotes += "$line`n"
    }

    if (-not $newNotes) {
        Write-Host 'No notes entered. Cancelled.' -ForegroundColor Yellow
        return
    }

    # Write notes as UTF-8 bytes (avoids PS5.1 corruption)
    $bodyFile = Join-Path $env:TEMP ('fix_body_' + [Guid]::NewGuid().ToString('N') + '.txt')
    [System.IO.File]::WriteAllText($bodyFile, $newNotes, [System.Text.UTF8Encoding]::new($false))

    # Build JSON
    $jsonObj = [ordered]@{
        body = $newNotes
    }
    $jsonStr = $jsonObj | ConvertTo-Json -Depth 5
    $jsonFile = Join-Path $env:TEMP ('fix_release_' + [Guid]::NewGuid().ToString('N') + '.json')
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($jsonFile, $jsonStr, $utf8NoBom)

    Write-Host ''
    Write-Host 'Updating release notes...' -ForegroundColor Cyan
    $patchArgs = @('-s', '--connect-timeout', '30', '--max-time', '30', '-X', 'PATCH', '-H', "Authorization: token $GitHubToken", '-H', 'Accept: application/vnd.github.v3+json', '-H', 'Content-Type: application/json; charset=utf-8', '-d', "@$jsonFile", "https://api.github.com/repos/$GitHubRepo/releases/$($chosen.id)")
    $result = & curl.exe @patchArgs 2>$null | Out-String

    Remove-Item $jsonFile -Force -ErrorAction SilentlyContinue
    Remove-Item $bodyFile -Force -ErrorAction SilentlyContinue

    try {
        $updated = $result | ConvertFrom-Json
        if ($updated.html_url) {
            Write-Host ''
            Write-Host 'Release updated successfully!' -ForegroundColor Green
            Write-Host "  URL: $($updated.html_url)" -ForegroundColor Cyan

            # Verify encoding
            $verifyBody = if ($updated.body) { $updated.body } else { '' }
            $verifyCyrillic = $false
            foreach ($ch in $verifyBody.ToCharArray()) {
                $cp = [int]$ch
                if ($cp -ge 0x0400 -and $cp -le 0x04FF) { $verifyCyrillic = $true; break }
            }
            if ($verifyCyrillic) {
                Write-Host '  Encoding verified: Cyrillic OK' -ForegroundColor Green
            } else {
                Write-Host '  Warning: No Cyrillic detected in updated body' -ForegroundColor Yellow
            }
        } else {
            Write-Host "Error: $($updated.message)" -ForegroundColor Red
        }
    } catch {
        Write-Host "Failed: $result" -ForegroundColor Red
    }
}

function Create-GitHubRelease {
    if (-not $GitHubToken) {
        Write-Host ''
        Write-Host (T 'GitHub token is required to create releases.') -ForegroundColor Red
        Write-Host (T 'Add a token: menu option [K] Update GitHub token.') -ForegroundColor Yellow
        return
    }

    Write-Host ''
    Write-Host (T '=== Create GitHub Release ===') -ForegroundColor Cyan
    Write-Host ''

    # 1. Fetch existing tags
    Write-Host (T 'Fetching tags...') -ForegroundColor DarkGray
    $tagsJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/tags"
    try { $tags = $tagsJson | ConvertFrom-Json } catch { $tags = @() }

    if ($tags -and $tags.Count -gt 0) {
        Write-Host "  Found $($tags.Count) tag(s)" -ForegroundColor DarkGray
    } else {
        Write-Host (T '  No tags found') -ForegroundColor Yellow
    }

    # 2. Fetch latest release to get default title
    $latestTag = ''
    $latestName = ''
    if ($tags -and $tags.Count -gt 0) {
        $latestTag = $tags[0].name
        $latestName = $tags[0].name
        if ($latestName -match '^v?([\d.]+)$') {
            $latestName = "MuMuManager CLI Menu v$($Matches[1])"
        }
    }

    # 3. Get next version suggestion
    $suggestedVersion = ''
    if ($latestTag -match 'v?(\d+)\.(\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
        $patch = [int]$Matches[3]
        $patch++
        $suggestedVersion = "v$major.$minor.$patch"
        $suggestedTitle = "MuMuManager CLI Menu $suggestedVersion"
    } else {
        $suggestedVersion = 'v1.0.0'
        $suggestedTitle = 'MuMuManager CLI Menu v1.0.0'
    }

    # 4. Tag name
    Write-Host ''
    Write-Host "Suggested tag: $suggestedVersion" -ForegroundColor Cyan
    $tagName = (Read-Host "Enter tag name (Enter=$suggestedVersion)").Trim()
    if (-not $tagName) { $tagName = $suggestedVersion }

    # 5. Release title
    Write-Host ''
    Write-Host "Suggested title: $suggestedTitle" -ForegroundColor Cyan
    $title = (Read-Host "Enter release title (Enter='$suggestedTitle')").Trim()
    if (-not $title) { $title = $suggestedTitle }

    # 6. Select base tag for generated notes
    $baseTag = ''
    if ($tags -and $tags.Count -gt 0) {
        Write-Host ''
        Write-Host (T 'Select previous tag for release notes:') -ForegroundColor Cyan
        Write-Host ''
        Write-Host "  [0] (none - write notes manually)" -ForegroundColor DarkGray
        for ($i = 0; $i -lt [Math]::Min($tags.Count, 10); $i++) {
            $t = $tags[$i]
            $marker = if ($i -eq 0) { ' <-- latest' } else { '' }
            Write-Host "  [$($i + 1)] $($t.name)$marker" -ForegroundColor White
        }
        Write-Host ''
        $tagSel = Read-Host (T 'Select base tag (number)')
        if ($tagSel -match '^\d+$' -and [int]$tagSel -ge 1 -and [int]$tagSel -le [Math]::Min($tags.Count, 10)) {
            $baseTag = $tags[[int]$tagSel - 1].name
        }
    }

    # 7. Generate or write release notes
    $notes = ''
    if ($baseTag) {
        # Generate notes from git log between base tag and HEAD
        Write-Host ''
        Write-Host "Generating notes from $baseTag to HEAD..." -ForegroundColor DarkGray

        # Try git log first
        $gitLog = & git log --oneline --no-decorate "$baseTag..HEAD" 2>&1 | Out-String
        if ($gitLog -and $LASTEXITCODE -eq 0 -and $gitLog.Trim()) {
            $lines = $gitLog.Trim() -split "`n" | Where-Object { $_.Trim() }
            $notes = "## What's changed since $baseTag`n`n"
            foreach ($line in $lines) {
                $notes += "- $line`n"
            }
        } else {
            # Fallback: use GitHub compare API
            Write-Host (T '  git log unavailable, using GitHub API...') -ForegroundColor DarkGray
            $compareJson = Invoke-GitHubApiGet -Url "https://api.github.com/repos/$GitHubRepo/compare/$baseTag...$tagName"
            try {
                $compare = $compareJson | ConvertFrom-Json
                if ($compare.commits) {
                    $notes = "## What's changed since $baseTag`n`n"
                    foreach ($c in $compare.commits) {
                        $msg = ($c.commit.message -split "`n")[0]
                        $sha = $c.sha.Substring(0, 7)
                        $author = $c.commit.author.name
                        $notes += "- $sha $msg ($author)`n"
                    }
                }
            } catch { Write-Debug "Release notes generation failed: $($_.Exception.Message)" }
        }

        if ($notes) {
            Write-Host ''
            Write-Host (T '--- Generated release notes ---') -ForegroundColor Cyan
            Write-Host $notes -ForegroundColor White
            Write-Host (T '---') -ForegroundColor Cyan

            $editAns = Read-Host (T 'Edit notes before publishing? (y/N)')
            if ($editAns -eq 'y' -or $editAns -eq 'Y') {
                Write-Host ''
                Write-Host (T 'Enter release notes (empty line to finish):') -ForegroundColor Yellow
                $notes = ''
                while ($true) {
                    $line = Read-Host (T '> ')
                    if (-not $line) { break }
                    $notes += "$line`n"
                }
            }
        }
    }

    if (-not $notes) {
        Write-Host ''
        Write-Host (T 'Enter release notes (empty line to finish):') -ForegroundColor Yellow
        while ($true) {
            $line = Read-Host (T '> ')
            if (-not $line) { break }
            $notes += "$line`n"
        }
    }

    # 8. Options
    Write-Host ''
    $prerelease = (Read-Host (T 'Mark as pre-release? (y/N)')) -eq 'y'
    $draft = (Read-Host (T 'Save as draft? (y/N)')) -eq 'y'
    $generateNotes = (Read-Host (T 'Auto-generate notes from GitHub? (y/N)')) -eq 'y'

    # 9. Upload ZIP asset
    $zipPath = ''
    Write-Host ''
    $uploadAns = Read-Host (T 'Attach a ZIP file? (y/N)')
    if ($uploadAns -eq 'y' -or $uploadAns -eq 'Y') {
        Write-Host (T 'Enter path to ZIP file:') -ForegroundColor Yellow
        $zipPath = (Read-Host (T 'Path')).Trim()
        $zipPath = $zipPath.Trim('"').Trim()
        if ($zipPath -and -not (Test-Path -LiteralPath $zipPath)) {
            Write-Host "  File not found: $zipPath" -ForegroundColor Red
            $zipPath = ''
        } elseif ($zipPath) {
            $zipSize = (Get-Item -LiteralPath $zipPath).Length
            $sz = '{0:N1} MB' -f ($zipSize / 1MB)
            Write-Host "  Attached: $(Split-Path $zipPath -Leaf) ($sz)" -ForegroundColor Green
        }
    }

    # 10. Review
    Write-Host ''
    Write-Host (T '=== Release Summary ===') -ForegroundColor Cyan
    Write-Host "  Tag:       $tagName" -ForegroundColor White
    Write-Host "  Title:     $title" -ForegroundColor White
    Write-Host "  Base:      $(if ($baseTag) { $baseTag } else { '(none)' })" -ForegroundColor White
    Write-Host "  Draft:     $draft" -ForegroundColor White
    Write-Host "  Pre-rel:   $prerelease" -ForegroundColor White
    Write-Host "  Auto-notes: $generateNotes" -ForegroundColor White
    if ($zipPath) { Write-Host "  Asset:     $(Split-Path $zipPath -Leaf)" -ForegroundColor White }
    Write-Host ''
    Write-Host (T '--- Notes ---') -ForegroundColor Cyan
    Write-Host $notes -ForegroundColor White
    Write-Host (T '---') -ForegroundColor Cyan
    Write-Host ''

    $confirm = Read-Host (T 'Create this release? (y/N)')
    if ($confirm -ne 'y' -and $confirm -ne 'Y') {
        Write-Host (T 'Cancelled.') -ForegroundColor Yellow
        return
    }

    # 11. Write notes to temp file (avoid PS5.1 encoding issues)
    $notesFile = Join-Path $env:TEMP ('release_notes_' + [Guid]::NewGuid().ToString('N') + '.md')
    [System.IO.File]::WriteAllText($notesFile, $notes, [System.Text.UTF8Encoding]::new($false))

    try {
        # 12. Create release via GitHub API (no gh CLI required)
        Write-Host (T 'Creating release...') -ForegroundColor Cyan
        $body = @{
            tag_name = $tagName
            name = $title
            body = $notes
            draft = $draft
            prerelease = $prerelease
            generate_release_notes = $generateNotes
        } | ConvertTo-Json -Depth 3
        $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($body)
        $tmpPayload = Join-Path $env:TEMP ('gh_release_' + [Guid]::NewGuid().ToString('N') + '.json')
        [System.IO.File]::WriteAllBytes($tmpPayload, $bodyBytes)

        $releaseUrl = "https://api.github.com/repos/$GitHubRepo/releases"
        $tmpResp = Join-Path $env:TEMP ('gh_release_resp_' + [Guid]::NewGuid().ToString('N') + '.txt')
        $postArgs = @('-s', '-X', 'POST', '-H', "Authorization: token $GitHubToken", '-H', 'Accept: application/vnd.github.v3+json', '-H', 'Content-Type: application/json', '-d', "@$tmpPayload", '-o', $tmpResp, $releaseUrl)
        & curl.exe @postArgs 2>$null

        $response = ''
        if (Test-Path -LiteralPath $tmpResp) {
            $response = Get-Content -LiteralPath $tmpResp -Raw -Encoding UTF8
            Remove-Item $tmpResp -Force -ErrorAction SilentlyContinue
        }
        Remove-Item $tmpPayload -Force -ErrorAction SilentlyContinue

        $resultObj = $null
        try { $resultObj = $response | ConvertFrom-Json } catch { Write-Debug "Release response JSON parse failed: $($_.Exception.Message)" }

        if ($resultObj -and $resultObj.html_url) {
            Write-Host ''
            Write-Host (T 'Release created successfully!') -ForegroundColor Green
            Write-Host "  URL: $($resultObj.html_url)" -ForegroundColor Cyan
            if ($zipPath) {
                Write-Host "  Asset: $(Split-Path $zipPath -Leaf) will be uploaded" -ForegroundColor Green
            }
        } else {
            Write-Host "Release creation failed!" -ForegroundColor Red
            if ($resultObj -and $resultObj.message) {
                Write-Host "  $($resultObj.message)" -ForegroundColor Red
            } else {
                Write-Host "  Response: $($response.Substring(0, [Math]::Min(200, $response.Length)))" -ForegroundColor Red
            }
        }
    } finally {
        Remove-Item -LiteralPath $notesFile -Force -ErrorAction SilentlyContinue
    }
}

function Create-Certificate {
    while ($true) {
        Clear-Host
        Write-Host (T 'Certificate Manager') -ForegroundColor Cyan
        Write-Host (T 'Create self-signed code signing certificate and sign mumu-menu.ps1') -ForegroundColor DarkGray
        Write-Host ''

        $existing = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.FriendlyName -eq 'MuMuManager-CLI-Menu-Token' }
        # Default publisher name: this is what Windows shows as "Издатель"
        # (Publisher) in the file-signature and launch prompts for a signed
        # mumu-menu.ps1. Overridable with option [3]/[6].
        $defaultName = 'MuMu Manager CLI Menu'
        $defaultEmail = ''
        $curName = $defaultName
        $curEmail = $defaultEmail
        if ($existing) {
            if ($existing.Subject -match 'CN=([^,]+)') { $curName = $Matches[1].Trim() }
            # Try SAN (RFC822) first, then subject E=
            $sanEmail = $null
            foreach ($ext in $existing.Extensions) {
                if ($ext.Oid.Value -eq '2.5.29.17') {
                    if ($ext.Format($false) -match '[\w\.\-+]+@[\w\.\-]+') { $sanEmail = $Matches[0] }
                }
            }
            if ($sanEmail) { $curEmail = $sanEmail }
            elseif ($existing.Subject -match 'E=([^,]+)') { $curEmail = $Matches[1].Trim() }
        }

        if ($existing) {
            $hasEku = $false
            foreach ($ext in $existing.Extensions) { if ($ext.Oid.Value -eq '1.3.6.1.5.5.7.3.3') { $hasEku = $true; break } }
            $ekuStatus = if ($hasEku) { 'OK' } else { 'MISSING - will be replaced' }
            Write-Host "Current certificate: $($existing.Thumbprint)" -ForegroundColor Green
            Write-Host "  Name : $curName" -ForegroundColor White
            Write-Host "  Email: $curEmail" -ForegroundColor White
            Write-Host "  EKU  : $ekuStatus" -ForegroundColor $(if ($hasEku) { 'Green' } else { 'Yellow' })
            Write-Host "  Valid: $($existing.NotBefore.ToString('yyyy-MM-dd')) -> $($existing.NotAfter.ToString('yyyy-MM-dd'))" -ForegroundColor DarkGray
            $sig = Get-AuthenticodeSignature (Join-Path $ScriptDir 'mumu-menu.ps1') -ErrorAction SilentlyContinue
            if ($sig) {
                $sigColor = if ($sig.Status -eq 'Valid') { 'Green' } elseif ($sig.Status -eq 'NotSigned') { 'DarkGray' } else { 'Yellow' }
                $sigNote = if ($sig.Status -eq 'NotSigned') { '  (скрипты поставляются неподписанными; подпись создаётся локально через [CRT])' } else { '' }
                Write-Host ("  Script signature: $($sig.Status)" + $sigNote) -ForegroundColor $sigColor
            }
            Write-Host ''
        } else {
            Write-Host (T 'No certificate found.') -ForegroundColor Yellow
            Write-Host ''
        }

        Write-Host (T '  [1] Create / Re-create and Sign (uses current Name/Email)') -ForegroundColor White
        Write-Host (T '  [2] Create Email') -ForegroundColor White
        Write-Host (T '  [3] Create Name') -ForegroundColor White
        Write-Host (T '  [4] Change Name') -ForegroundColor White
        Write-Host (T '  [5] Change Email') -ForegroundColor White
        Write-Host (T '  [6] Create with custom Name & Email and Sign') -ForegroundColor White
        Write-Host (T '  [7] Remove certificate') -ForegroundColor DarkYellow
        Write-Host (T '  [8] Back to main menu') -ForegroundColor DarkGray
        Write-Host ''
        $choice = Read-Host (T 'Select option')
        switch ($choice) {
            '1' {
                $cert = $null
                if ($existing) {
                    $hasEku = $false
                    foreach ($ext in $existing.Extensions) { if ($ext.Oid.Value -eq '1.3.6.1.5.5.7.3.3') { $hasEku = $true; break } }
                    if ($hasEku) {
                        $cert = $existing
                        Write-Host "Using existing certificate: $($cert.Thumbprint)" -ForegroundColor Green
                    } else {
                        Write-Host "Replacing certificate without EKU: $($existing.Thumbprint)" -ForegroundColor Yellow
                        Remove-Item $existing.PSPath -Force
                        $cert = New-Certificate -CertName $curName -CertEmail $curEmail
                    }
                } else {
                    if (-not $curName) {
                        $curName = Read-Host (T 'Enter Name for new certificate')
                        if (-not $curName) { Write-Host (T 'Name cannot be empty.') -ForegroundColor Red; Read-Host (T 'Press Enter to continue'); continue }
                        $curName = $curName.Trim()
                    }
                    $cert = New-Certificate -CertName $curName -CertEmail $curEmail
                }
                if ($cert) {
                    $sig = Get-AuthenticodeSignature (Join-Path $ScriptDir 'mumu-menu.ps1') -ErrorAction SilentlyContinue
                    if ($sig -and $sig.Status -eq 'Valid' -and $sig.SignerCertificate -and $sig.SignerCertificate.Thumbprint -eq $cert.Thumbprint) {
                        Write-Host (T 'Script already signed Valid with this certificate — no re-sign needed.') -ForegroundColor Green
                    } else {
                        Add-CertToTrustedRoot $cert; Sign-Script $cert
                    }
                }
                Read-Host (T 'Press Enter to continue')
            }
            '2' {
                $e = Read-Host (T 'Enter Email for new certificate')
                if (-not $e) { Write-Host (T 'Email cannot be empty.') -ForegroundColor Red; Read-Host (T 'Press Enter to continue'); continue }
                $e = $e.Trim()
                $n = if ($existing -and $curName) { $curName } else { $defaultName }
                if (-not $n) {
                    $n = Read-Host (T 'Enter Name for new certificate')
                    if (-not $n) { Write-Host (T 'Name cannot be empty.') -ForegroundColor Red; Read-Host (T 'Press Enter to continue'); continue }
                    $n = $n.Trim()
                }
                if ($existing) { Remove-Item $existing.PSPath -Force; Write-Host (T 'Old certificate removed.') -ForegroundColor Yellow }
                $cert = New-Certificate -CertName $n -CertEmail $e
                if ($cert) { Add-CertToTrustedRoot $cert; Sign-Script $cert }
                Read-Host (T 'Press Enter to continue')
            }
            '3' {
                $n = Read-Host (T 'Enter Name for new certificate')
                if (-not $n) { Write-Host (T 'Name cannot be empty.') -ForegroundColor Red; Read-Host (T 'Press Enter to continue'); continue }
                $n = $n.Trim()
                if ($existing) { Remove-Item $existing.PSPath -Force; Write-Host (T 'Old certificate removed.') -ForegroundColor Yellow }
                $cert = New-Certificate -CertName $n -CertEmail ''
                if ($cert) { Add-CertToTrustedRoot $cert; Sign-Script $cert }
                Read-Host (T 'Press Enter to continue')
            }
            '4' {
                $n = Read-Host "Enter new Name [$curName]"
                if ($n) { $curName = $n.Trim() }
                if ($existing) { Remove-Item $existing.PSPath -Force; Write-Host (T 'Old certificate removed.') -ForegroundColor Yellow }
                $cert = New-Certificate -CertName $curName -CertEmail $curEmail
                if ($cert) { Add-CertToTrustedRoot $cert; Sign-Script $cert }
                Read-Host (T 'Press Enter to continue')
            }
            '5' {
                $e = Read-Host "Enter new Email [$curEmail] (type '-' to remove, Enter to keep)"
                if ($e -eq '-') { $curEmail = '' }
                elseif ($e) { $curEmail = $e.Trim() }
                if ($existing) { Remove-Item $existing.PSPath -Force; Write-Host (T 'Old certificate removed.') -ForegroundColor Yellow }
                $cert = New-Certificate -CertName $curName -CertEmail $curEmail
                if ($cert) { Add-CertToTrustedRoot $cert; Sign-Script $cert }
                Read-Host (T 'Press Enter to continue')
            }
            '6' {
                $n = Read-Host "Enter Name [$curName]"
                if (-not $n) { $n = $curName } else { $n = $n.Trim() }
                $e = Read-Host "Enter Email [$curEmail] (type '-' for no email, Enter to keep)"
                if ($e -eq '-') { $e = '' }
                elseif (-not $e) { $e = $curEmail } else { $e = $e.Trim() }
                if ($existing) { Remove-Item $existing.PSPath -Force }
                $cert = New-Certificate -CertName $n -CertEmail $e
                if ($cert) { Add-CertToTrustedRoot $cert; Sign-Script $cert }
                Read-Host (T 'Press Enter to continue')
            }
            '7' {
                if ($existing) {
                    Remove-Item $existing.PSPath -Force
                    Write-Host (T 'Certificate removed.') -ForegroundColor Yellow
                    # Also try to remove from Trusted Root
                    foreach ($storeName in @('LocalMachine', 'CurrentUser')) {
                        try {
                            $s = New-Object System.Security.Cryptography.X509Certificates.X509Store 'Root', $storeName
                            $s.Open('ReadWrite')
                            $found = $s.Certificates | Where-Object { $_.Thumbprint -eq $existing.Thumbprint }
                            if ($found) { $s.Remove($found); Write-Host "Removed from Trusted Root ($storeName)" -ForegroundColor DarkGray }
                            $s.Close()
                        } catch { Write-Verbose "Failed to remove from $storeName store: $($_.Exception.Message)" }
                    }
                } else { Write-Host (T 'No certificate to remove.') -ForegroundColor Yellow }
                Read-Host (T 'Press Enter to continue')
            }
            '8' { return }
            default { Write-Host (T 'Invalid choice') -ForegroundColor Red; Start-Sleep -Seconds 1 }
        }
    }
}

function Add-CertToTrustedRoot {
    param([System.Security.Cryptography.X509Certificates.X509Certificate2]$cert)
    # Sigma FP: Rule "New Root or CA or AuthRoot Certificate to Store" - This is INTENTIONAL
    # and USER-INITIATED via [CRT] Create/sign certificate menu. Adds self-signed
    # CodeSigning cert (CN from user input, EKU 1.3.6.1.5.5.7.3.3) to Trusted Root
    # for Authenticode validation. Requires explicit menu selection [1]-[6].
    # No silent execution. See SECURITY.md and AV Analyst Note in header.
    $added = $false
    try {
        $rootStore = New-Object System.Security.Cryptography.X509Certificates.X509Store 'Root', 'LocalMachine'
        $rootStore.Open('ReadWrite')
        if (-not ($rootStore.Certificates | Where-Object { $_.Thumbprint -eq $cert.Thumbprint })) {
            $rootStore.Add($cert)
            Write-Host 'Added certificate to Trusted Root (Local Machine)' -ForegroundColor Green
        }
        $rootStore.Close()
        $added = $true
    } catch {
        Write-Host 'No admin rights for Local Machine store, using CurrentUser...' -ForegroundColor DarkGray
    }
    if (-not $added) {
        $rootStore = New-Object System.Security.Cryptography.X509Certificates.X509Store 'Root', 'CurrentUser'
        $rootStore.Open('ReadWrite')
        if (-not ($rootStore.Certificates | Where-Object { $_.Thumbprint -eq $cert.Thumbprint })) {
            $rootStore.Add($cert)
            Write-Host 'Added certificate to Trusted Root (CurrentUser)' -ForegroundColor Green
        }
        $rootStore.Close()
    }
}

function New-Certificate {
    param(
        [string]$CertName = '',
        [string]$CertEmail = ''
    )
    if (-not $CertName) { Write-Host 'Certificate Name cannot be empty.' -ForegroundColor Red; return $null }
    try {
        $extensions = @("2.5.29.37={text}1.3.6.1.5.5.7.3.3")
        if ($CertEmail) {
            $subject = "CN=$CertName, E=$CertEmail"
            $extensions += "2.5.29.17={text}email=$CertEmail"
        } else {
            $subject = "CN=$CertName"
        }
        $cert = New-SelfSignedCertificate -Subject $subject -KeySpec Signature -FriendlyName 'MuMuManager-CLI-Menu-Token' -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddYears(5) -TextExtension $extensions -ErrorAction Stop
        $info = if ($CertEmail) { "$CertName <$CertEmail>" } else { $CertName }
        Write-Host "Created certificate ($info): $($cert.Thumbprint)" -ForegroundColor Green
        return $cert
    } catch {
        Write-Host "Failed to create certificate: $($_.Exception.Message)" -ForegroundColor Red
        return $null
    }
}

function Sign-Script {
    param([System.Security.Cryptography.X509Certificates.X509Certificate2]$cert)

    $scriptPath = Join-Path $ScriptDir 'mumu-menu.ps1'
    if (-not (Test-Path -LiteralPath $scriptPath)) {
        Write-Host "Script not found: $scriptPath" -ForegroundColor Red
        return
    }

    # Copy to temp, sign, then try to overwrite original directly (may fail if locked)
    $tmpPath = Join-Path $env:TEMP "mumu-menu_sign.ps1"
    try {
        Copy-Item -LiteralPath $scriptPath -Destination $tmpPath -Force
        Write-Host "Signing..." -ForegroundColor Cyan
        $result = Set-AuthenticodeSignature -FilePath $tmpPath -Certificate $cert -HashAlgorithm SHA256 -TimestampServer 'http://timestamp.digicert.com' # DevSkim: ignore DS197836,DS137138 - SHA256 is the signature hash; RFC 3161 TSA URLs are http by convention
        if ($result.Status -eq 'Valid') {
            Write-Host "Signature status: Valid" -ForegroundColor Green
            Write-Host 'Script signed successfully!' -ForegroundColor Green
        } else {
            Write-Host "Signing failed: $($result.StatusMessage)" -ForegroundColor Red
        }
    } catch {
        Write-Host "Signing failed: $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
    }
}

function Show-Logs {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }

    # --- header + instance state ---
    # Three states, not two: the player process can already be up while
    # Android is still booting (player_state starting_rom). Reporting that as
    # "stopped" dead-ended [2]/[3] on an instance that was seconds away from
    # answering logcat.
    $instName = "Instance $index"
    $androidUp = $false
    $procUp = $false
    try {
        $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($info.$index) { $info = $info.$index }
        if ($info.name) { $instName = $info.name }
        if ($info.is_android_started -eq $true) { $androidUp = $true }
        if ($info.is_process_started -eq $true) { $procUp = $true }
    } catch { Write-Debug "info read failed: $($_.Exception.Message)" }

    Write-Host ''
    Write-Host (T '  ┌─────────────────────────────────────────────┐') -ForegroundColor Cyan
    Write-Host ("  │  View logs: {0,-32}│" -f $instName) -ForegroundColor Cyan
    Write-Host (T '  └─────────────────────────────────────────────┘') -ForegroundColor Cyan
    Write-Host ''
    if ($androidUp) {
        Write-Host (T '    ● Instance: ') -NoNewline
        Write-Host (T 'RUNNING ✓') -ForegroundColor Green
    } elseif ($procUp) {
        Write-Host (T '    ● Instance: ') -NoNewline
        Write-Host (T 'STARTING ◐') -ForegroundColor Yellow
        Write-Host (T '      Player is up, Android is still booting - logcat begins once it finishes.') -ForegroundColor DarkGray
    } else {
        Write-Host (T '    ● Instance: ') -NoNewline
        Write-Host (T 'STOPPED ○') -ForegroundColor DarkGray
        Write-Host (T '      logcat needs a booted Android; static files still work and it can be started from here.') -ForegroundColor DarkGray
    }
    Write-Host ''
    Write-Host (T '    Actions:') -ForegroundColor DarkGray
    Write-Host (T '      [1] Static log files (api.log, etc.)') -ForegroundColor White
    Write-Host (T '      [2] adb logcat — snapshot (last 200 lines)') -ForegroundColor White
    Write-Host (T '      [3] adb logcat — live (Ctrl+C/Exit to stop)') -ForegroundColor White
    Write-Host (T '      [0] Cancel') -ForegroundColor DarkGray
    $mode = Read-Host (T '    Select')

    if ($mode -eq '0' -or $mode -eq '') { return }

    if (($mode -eq '2' -or $mode -eq '3') -and -not $androidUp) {
        Write-Host ''
        if ($procUp) {
            # Already booting: nothing to ask, just wait it out.
            Write-Host (T '    ● Instance is starting - waiting for Android to finish booting.') -ForegroundColor Yellow
        } else {
            $start = Read-Host (T '    ✗ Instance is stopped - logcat needs a booted Android. Start it now? (Y/n)')
            if ($start -eq 'n' -or $start -eq 'N') {
                Write-Host (T '      Static log files [1] still work; launch it from the main menu with [2] Launch.') -ForegroundColor White
                return
            }
            Write-Host (T '    Starting emulator...') -ForegroundColor Cyan
            & $MumuPath control -v $index launch 2>&1 | Out-Null
        }
        if (-not (Wait-Boot -Index $index)) {
            Write-Host (T '    ✗ Android did not finish booting - logcat needs a booted Android.') -ForegroundColor Red
            Write-Host (T '      Static log files [1] still work; run [G] again once it shows RUNNING.') -ForegroundColor White
            return
        }
    }

    # Prints one log line with every case-insensitive occurrence of $Needle
    # highlighted (Cyan on Black); text between matches keeps its color.
    function Write-SearchLine {
        param([string]$Line, [string]$Needle)
        $idx = $Line.IndexOf($Needle, [System.StringComparison]::OrdinalIgnoreCase)
        $pos = 0
        while ($idx -ge 0) {
            if ($idx -gt $pos) { Write-Host ($Line.Substring($pos, $idx - $pos)) -NoNewline }
            Write-Host $Line.Substring($idx, $Needle.Length) -NoNewline -ForegroundColor Cyan -BackgroundColor Black
            $pos = $idx + $Needle.Length
            $idx = $Line.IndexOf($Needle, $pos, [System.StringComparison]::OrdinalIgnoreCase)
        }
        if ($pos -lt $Line.Length) { Write-Host $Line.Substring($pos) -NoNewline }
        Write-Host ''
    }

    # Colors one logcat -v time line by its severity letter (E/F red,
    # W yellow, D/V dark gray); lines that do not match the format stay plain.
    # -v time format: "09-21 14:49:12.858 W/Tag( 3012): message" — the level
    # letter sits right after the timestamp, before the "Tag(" part.
    function Write-LogcatLine {
        param([string]$Line, $State)
        if ($Line -match '^\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+\s+([VDIWEF])/([^\s:]+)\s*\(\s*\d+\):[ \t]*(.*)$') {
            $level = $Matches[1]
            $tag = $Matches[2]
            $body = $Matches[3]
            # Collapse logger stack spam: bare frames (Name:Method(Type)) and
            # blank continuation lines that trail a message from the same tag
            # are suppressed - every error then prints as a single line and
            # the total is reported once at the end.
            $isStack = ($body -eq '') -or ($body -match '^[\w.]+:\w+\([A-Za-z0-9_,\[\]]*\)$')
            if ($isStack -and $State.lastTag -eq $tag) {
                $State.collapsed++
                return
            }
            $State.lastTag = $tag
            $color = switch ($level) {
                'E' { 'Red' }
                'F' { 'Red' }
                'W' { 'Yellow' }
                'D' { 'DarkGray' }
                'V' { 'DarkGray' }
                default { 'White' }
            }
            Write-Host $Line -ForegroundColor $color
        } else {
            $State.lastTag = $null
            Write-Host $Line
        }
    }

    # Per-run state for the stack collapse above (shared with call sites).
    $gLogState = @{ collapsed = 0; lastTag = $null }

    if ($mode -eq '1') {
        $candidates = @()
        $instDirs = @(Get-MuMuInstanceDir -Index $index)
        if ($instDirs.Count) {
            $candidates += (Join-Path $instDirs[0] 'logs\api.log')
        }
        $roamLogs = Get-ChildItem (Join-Path $env:APPDATA 'Netease') -Recurse -Filter '*.log' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 3
        foreach ($rl in $roamLogs) { $candidates += $rl.FullName }

        $found = @()
        foreach ($c in $candidates) {
            if ((Test-Path -LiteralPath $c) -and (Get-Item -LiteralPath $c).Length -gt 0) { $found += $c }
        }

        if ($found.Count -eq 0) {
            Write-Host (T 'No log files found.') -ForegroundColor Yellow
            return
        }

        Write-Host "Log sources found: $($found.Count)" -ForegroundColor Cyan
        for ($i = 0; $i -lt $found.Count; $i++) {
            Write-Host ("  [{0}] {1}" -f ($i + 1), $found[$i]) -ForegroundColor DarkGray
        }
        Write-Host ''
        $sel = Read-Host "Show tail of which log? (1-$($found.Count), Enter=1)"
        if ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $found.Count) { $pick = $found[[int]$sel - 1] } else { $pick = $found[0] }

        Write-Host ''
        Write-Host "=== last 40 lines of $pick ===" -ForegroundColor Green
        try {
            Get-Content -LiteralPath $pick -Tail 40 -ErrorAction Stop | ForEach-Object { Write-Host $_ }
        } catch {
            Write-Host "Cannot read log: $($_.Exception.Message)" -ForegroundColor Red
        }
        Write-Host ''
        $open = Read-Host (T '    Open full log in notepad? (y/N)')
        if ($open -eq 'y' -or $open -eq 'Y') {
            Start-Process notepad.exe -ArgumentList ('"{0}"' -f $pick)
            Write-Host (T '    Opened in notepad.') -ForegroundColor DarkGray
        }
        return
    }

    # Logcat rides the manager's adb bridge, not just a started player: a VM
    # still reports start_finished while `adb --cmd connect` answers
    # {"errcode":-202,"errmsg":"vm not ready, can not connect adb !!"}, and
    # every --cmd then exits 0 with no output - which used to print the LIVE
    # header and nothing else, indistinguishable from a quiet app. Probe once
    # and say what is actually wrong.
    function Resolve-LogcatTransport {
        param([string]$Index)
        $result = @{ ok = $false; transport = 'adb'; detail = '' }
        $probe = (& $MumuPath adb --vmindex $Index --cmd 'shell echo ok' 2>&1 | Out-String).Trim()
        if ($probe -eq 'ok') { $result.ok = $true; return $result }
        # One explicit connect attempt: the manager owns the bridge and brings
        # it up once the VM is ready, so a booting instance recovers here.
        $connect = (& $MumuPath adb --vmindex $Index --cmd 'connect' 2>&1 | Out-String).Trim()
        $again = (& $MumuPath adb --vmindex $Index --cmd 'shell echo ok' 2>&1 | Out-String).Trim()
        if ($again -eq 'ok') { $result.ok = $true; return $result }
        # Remote/streaming players expose no local adb port at all, but the
        # manager's sh transport reaches the same guest shell - use it rather
        # than telling the user logging is broken.
        $shProbe = (& $MumuPath sh --vmindex $Index --cmd 'echo ok' 2>&1 | Out-String).Trim()
        if ($shProbe -eq 'ok') {
            $result.ok = $true
            $result.transport = 'sh'
            $result.detail = if ($connect) { $connect } else { $again }
            return $result
        }
        $result.detail = if ($connect) { $connect } elseif ($again) { $again } else { (T 'MuMuManager returned no output') }
        return $result
    }

    if ($mode -eq '2' -or $mode -eq '3') {
        $adbState = Resolve-LogcatTransport -Index $index
        if (-not $adbState.ok) {
            Write-Host (T '    ✗ adb bridge is not ready — logcat would stream nothing.') -ForegroundColor Red
            Write-Host "      MuMuManager: $($adbState.detail)" -ForegroundColor DarkGray
            Write-Host (T '      The player is started but its Android adb service does not answer, so') -ForegroundColor White
            Write-Host (T '      both snapshot and live logcat return empty output with exit code 0.') -ForegroundColor White
            Write-Host (T '      Fix: let the instance finish booting, or restart it ([3] shutdown, then') -ForegroundColor White
            Write-Host (T '      [2] launch) and re-open [G]. Verify with:') -ForegroundColor White
            Write-Host "        MuMuManager.exe adb --vmindex $index --cmd connect" -ForegroundColor DarkGray
            Write-Host (T '      A working bridge answers errcode 0; -202 means the VM is not ready.') -ForegroundColor DarkGray
            Write-Host (T '      The manager sh transport failed too, so the guest shell is unreachable.') -ForegroundColor DarkGray
            return
        }
        $transport = $adbState.transport
        if ($transport -eq 'sh') {
            Write-Host ("    ! adb bridge unavailable " + [char]0x2014 + " streaming logcat over the manager's sh transport.") -ForegroundColor Yellow
            Write-Host ("      " + ($adbState.detail -replace '\s+', ' ').Trim()) -ForegroundColor DarkGray
        }

        Write-Host ''
        Write-Host (T 'Logcat filter:') -ForegroundColor Cyan
        Write-Host (T '  [1] All (no filter)') -ForegroundColor White
        Write-Host (T '  [2] Errors only (E)') -ForegroundColor White
        Write-Host (T '  [3] Warnings + Errors (W)') -ForegroundColor White
        Write-Host (T '  [4] Custom tag (e.g. ActivityManager)') -ForegroundColor White
        Write-Host (T '  [5] Quiet — hide known noise (Play Store, vsync, GC)') -ForegroundColor White
        Write-Host (T '  [6] Search — substring in messages, matches highlighted') -ForegroundColor White
        # Snapshot default: errors-only (E) - the common debugging question is
        # "what broke?"; live mode keeps the unfiltered view on plain Enter.
        $defaultFmode = if ($mode -eq '2') { '2' } else { '1' }
        $fmode = Read-Host "Filter (Enter = $(if ($mode -eq '2') { 'errors only (E)' } else { 'all' }))"
        if ($fmode -eq '') { $fmode = $defaultFmode }

        $filter = '*:*'
        $filterDesc = 'all'
        # Known-noise tags: Google Play background churn, vsync jitter, GC and
        # loader chatter. Matched right after the -v time level letter
        # ("...858 W/Choreographer(").
        $noiseRx = '\s[VDIWEF]/(Choreographer|Finsky|android\.vending|HWUI|OomAdjuster|nativeloader|BoundBrokerSvc|Volley|DGInternalHandle|DynamiteModule|AbstractLogEventBuilder|JobInfo|NemuSysOpt|FileUtils)'
        $quiet = $false
        switch ($fmode) {
            '2' { $filter = '*:E'; $filterDesc = 'errors only (E)' }
            '3' { $filter = '*:W'; $filterDesc = 'warnings + errors (W)' }
            '5' { $filter = '*:*'; $filterDesc = 'quiet (known noise hidden)'; $quiet = $true }
            '6' {
                $needle = Read-Host (T 'Search substring (case-insensitive)')
                if (-not $needle) {
                    Write-Host (T 'Empty search - using no filter.') -ForegroundColor Yellow
                    $filter = '*:*'; $filterDesc = 'all'
                    break
                }
                $needle = $needle.Trim()
                $filter = '*:*'
                $filterDesc = "search: '$needle' (case-insensitive)"
                $searchNeedle = $needle
            }
            '4' {
                $tag = Read-Host (T 'Enter tag or package name (regex supported)')
                if ($tag) {
                    $level = Read-Host (T 'Min level? (V/D/I/W/E, Enter=V)')
                    if (-not $level) { $level = 'V' }
                    $filter = "${tag}:${level}"
                    $filterDesc = "tag=${tag} level=${level}"
                }
            }
        }

        if ($mode -eq '2') {
            Write-Host ''
            Write-Host "=== adb logcat snapshot (last 200 lines, filter: $filterDesc) ===" -ForegroundColor Green
            $job = Start-Job -ScriptBlock {
                param($mp, $idx, $flt, $tr)
                if ($tr -eq 'sh') {
                    & $mp sh --vmindex $idx --cmd "logcat -v time -d -t 200 $flt" 2>&1
                } else {
                    & $mp adb --vmindex $idx --cmd "logcat -v time -d -t 200 $flt" 2>&1
                }
            } -ArgumentList $MumuPath, $index, $filter, $transport
            if (Wait-Job $job -Timeout 30) {
                $raw = Receive-Job $job
                Remove-Job $job -Force
                if ($raw) {
                    $hidden = 0
                    $matchCount = 0
                    foreach ($logLine in $raw) {
                        $s = [string]$logLine
                        if ($quiet -and $s -match $noiseRx) { $hidden++; continue }
                        if ($searchNeedle -and $s.IndexOf($searchNeedle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                            $matchCount++
                            Write-SearchLine $s $searchNeedle
                        } elseif ($searchNeedle) {
                            # Non-matching lines stay visible, dimmed, for context.
                            Write-Host $s -ForegroundColor DarkGray
                        } else {
                            Write-LogcatLine $s $gLogState
                        }
                    }
                    if ($searchNeedle) {
                        Write-Host ''
                        Write-Host "  [search] '$searchNeedle': $matchCount matching line(s); non-matching shown dimmed" -ForegroundColor Cyan
                    }
                    if ($quiet -and $hidden -gt 0) {
                        Write-Host ''
                        Write-Host "  [quiet] hidden $hidden noisy line(s)" -ForegroundColor DarkGray
                    }
                    if ($gLogState.collapsed -gt 0) {
                        Write-Host ''
                        Write-Host "  [stack] collapsed $($gLogState.collapsed) stack line(s) - each error printed once" -ForegroundColor DarkGray
                    }
                } else {
                    Write-Host (T 'Empty output — the adb bridge is not answering (verify: MuMuManager.exe adb --vmindex N --cmd connect) or nothing matches the filter.') -ForegroundColor Yellow
                }
            } else {
                Stop-Job $job -ErrorAction SilentlyContinue
                Remove-Job $job -Force
                Write-Host (T 'logcat timed out (30s). Emulator may still be booting or adb not authorized. Try live mode [3] or wait and retry.') -ForegroundColor Yellow
            }
        } elseif ($mode -eq '3') {
            Write-Host ''
            Write-Host "=== adb logcat LIVE (Ctrl+C to stop, filter: $filterDesc) ===" -ForegroundColor Green
            Write-Host ''
            $guardWasEnabled = $null
            $stopMessagePrinted = $false
            try {
                # The menu-wide Ctrl+C guard swallows Ctrl+C everywhere; release
                # it for the stream so the documented "Ctrl+C to stop" stops it,
                # then re-arm in finally (the menu stays protected afterwards).
                if ('MuMuMenuCtrlCGuard' -as [type]) {
                    $guardWasEnabled = [MuMuMenuCtrlCGuard]::Enabled
                    [MuMuMenuCtrlCGuard]::Enabled = $false
                }
                $counter = @{ hidden = 0; matchCount = 0; lines = 0 }
                # Live mode never passes -d/-t: the stream must stay open until
                # Ctrl+C. The bridge sometimes returns at once with no output -
                # the transport probe answers but logcat is not attached yet - so
                # an empty run is restarted instead of dropping the user back
                # into the menu on a blank screen.
                $liveArgs = "logcat -v time $filter"
                $liveMaxAttempts = 3
                for ($liveAttempt = 1; $liveAttempt -le $liveMaxAttempts; $liveAttempt++) {
                    # Read the stream through a Process we own: the manager child
                    # writes straight to the console, so stopping the PowerShell
                    # pipeline alone left logcat printing and Ctrl+C looked dead.
                    # The compiled Ctrl+C handler kills this process; the reader
                    # then hits EOF and the loop ends.
                    $verb = if ($transport -eq 'sh') { 'sh' } else { 'adb' }
                    $psi = [System.Diagnostics.ProcessStartInfo]::new()
                    $psi.FileName = $MumuPath
                    $psi.Arguments = "$verb --vmindex $index --cmd `"$liveArgs`""
                    $psi.UseShellExecute = $false
                    $psi.RedirectStandardOutput = $true
                    $psi.CreateNoWindow = $true
                    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
                    $proc = [System.Diagnostics.Process]::Start($psi)
                    try {
                        if ('MuMuMenuCtrlCGuard' -as [type]) {
                            [MuMuMenuCtrlCGuard]::StreamStopped = $false
                            [MuMuMenuCtrlCGuard]::Stream = $proc
                        }
                        while ($null -ne ($line = $proc.StandardOutput.ReadLine())) {
                            $s = [string]$line
                            $counter.lines++
                            if ($quiet -and $s -match $noiseRx) { $counter.hidden++; continue }
                            if ($searchNeedle -and $s.IndexOf($searchNeedle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                                $counter.matchCount++
                                Write-SearchLine $s $searchNeedle
                                continue
                            }
                            if ($searchNeedle) {
                                Write-Host $s -ForegroundColor DarkGray
                            } else {
                                Write-LogcatLine $s $gLogState
                            }
                        }
                    } finally {
                        if ('MuMuMenuCtrlCGuard' -as [type]) { [MuMuMenuCtrlCGuard]::Stream = $null }
                        try {
                            if (-not $proc.HasExited) { $proc.Kill(); $null = $proc.WaitForExit(2000) }
                        } catch { Write-Debug "logcat stream stop: $($_.Exception.Message)" }
                        $proc.Dispose()
                        # Ctrl+C already stopped the reader. A native logcat -c on a
                        # stopped pipeline hangs until a second Ctrl+C, so the
                        # buffer is only cleared when the stream ended on its own.
                        $stoppedByCtrlC = ('MuMuMenuCtrlCGuard' -as [type]) -and [MuMuMenuCtrlCGuard]::StreamStopped
                        if (-not $stoppedByCtrlC) { Stop-Logcat -Index $index -Transport $transport }
                    }

                    $stoppedByCtrlC = ('MuMuMenuCtrlCGuard' -as [type]) -and [MuMuMenuCtrlCGuard]::StreamStopped
                    if ($stoppedByCtrlC -or $counter.lines -gt 0) { break }
                    if ($liveAttempt -lt $liveMaxAttempts) {
                        Write-Host ("    logcat closed without output - restarting the stream (attempt {0} of {1})..." -f ($liveAttempt + 1), $liveMaxAttempts) -ForegroundColor DarkGray
                        Start-Sleep -Milliseconds 1000
                    }
                }

                if ($stoppedByCtrlC -and -not $stopMessagePrinted) {
                    Write-Host ''
                    Write-Host (T 'logcat stopped (Ctrl+C).') -ForegroundColor DarkGray
                }
                # The interrupt already ended the screen, so [G] must land on
                # the main menu instead of a "Press any key" pause.
                if ($stoppedByCtrlC) { $script:SkipContinuePause = $true }
                if ($counter.lines -eq 0 -and -not $stoppedByCtrlC) {
                    Write-Host ("logcat produced no output after {0} attempt(s) on transport '$transport'." -f $liveAttempt) -ForegroundColor Yellow
                    Write-Host (T '  The bridge answers echo but logcat streams nothing - re-run [G] once Android has settled, or use the snapshot [2].') -ForegroundColor DarkGray
                }

                if ($searchNeedle) {
                    Write-Host ''
                    Write-Host "  [search] '$searchNeedle': $($counter.matchCount) matching line(s); non-matching shown dimmed" -ForegroundColor Cyan
                }
                if ($quiet -and $counter.hidden -gt 0) {
                    Write-Host ''
                    Write-Host "  [quiet] hidden $($counter.hidden) noisy line(s)" -ForegroundColor DarkGray
                }
                if ($gLogState.collapsed -gt 0) {
                    Write-Host ''
                    Write-Host "  [stack] collapsed $($gLogState.collapsed) stack line(s) - each error printed once" -ForegroundColor DarkGray
                }
            } catch [System.Management.Automation.PipelineStoppedException] {
                Write-Host ''
                Write-Host (T 'logcat stopped (Ctrl+C).') -ForegroundColor DarkGray
                $stopMessagePrinted = $true
            } catch {
                # Killing the child closes the pipe, so ReadLine can surface an
                # IOException instead of EOF: treat that as the same stop.
                $stoppedByCtrlC = ('MuMuMenuCtrlCGuard' -as [type]) -and [MuMuMenuCtrlCGuard]::StreamStopped
                if ($stoppedByCtrlC -or $_.Exception -is [System.Management.Automation.PipelineStoppedException]) {
                    Write-Host ''
                    Write-Host (T 'logcat stopped (Ctrl+C).') -ForegroundColor DarkGray
                    $stopMessagePrinted = $true
                } else {
                    Write-Host "logcat interrupted or failed: $($_.Exception.Message)" -ForegroundColor Red
                }
            } finally {
                if ($null -ne $guardWasEnabled) { [MuMuMenuCtrlCGuard]::Enabled = $guardWasEnabled }
            }
        }
        return
    }

    Write-Host (T 'Invalid choice.') -ForegroundColor Yellow
}

# Close an active logcat live session cleanly: sends the "quit" command
# to the MuMuManager's logcat subprocess so the log stream ends without a
# hard kill. Safe to call even when no logcat is running - it just no-ops.
function Stop-Logcat { param([string]$Index = '', [string]$Transport = 'adb')
    if ([string]::IsNullOrWhiteSpace($Index)) { return }
    try {
        if ($Transport -eq 'sh') {
            & $MumuPath sh --vmindex $Index --cmd 'logcat -c' 2>$null | Out-Null
        } else {
            & $MumuPath adb --vmindex $Index --cmd 'logcat -c' 2>$null | Out-Null
        }
    } catch { Write-Debug "Stop-Logcat: $($_.Exception.Message)" }
}

function Get-AllIndices {
    $info = & $MumuPath info -v all 2>$null | ConvertFrom-Json
    return $info.PSObject.Properties.Name
}

function Start-All {
    $indices = Get-AllIndices
    Write-Host ''
    Write-Host "Found $($indices.Count) instances" -ForegroundColor Cyan

    foreach ($idx in $indices) {
        $st = Get-InstanceState -Index $idx
        $state = if ($st.player) { $st.player } else { 'unknown' }
        Write-Host "  [$idx] $($st.name) ($state) - launching..." -ForegroundColor Yellow
        & $MumuPath api -v $idx launch_player 2>&1 | Out-Null
    }

    Write-Host ''
    Write-Host 'All instances launched. Polling boot status...' -ForegroundColor Cyan
    Write-Host ''

    $maxWait = 120
    $interval = 5
    $elapsed = 0
    while ($elapsed -lt $maxWait) {
        Start-Sleep -Seconds $interval
        $elapsed += $interval
        $allReady = $true
        foreach ($idx in $indices) {
            if (-not (Get-InstanceState -Index $idx).android) { $allReady = $false }
        }
        if ($allReady) {
            Write-Host "  All instances ready! (~${elapsed}s)" -ForegroundColor Green
            foreach ($idx in $indices) { Apply-SavedSim -Index $idx }
            return
        }
        Write-Host "  [$elapsed s] still booting..." -ForegroundColor DarkGray
    }
    Write-Host '  Timed out. Some instances may still be booting.' -ForegroundColor Yellow
}

function Stop-All {
    $indices = Get-AllIndices
    Write-Host ''
    Write-Host "Found $($indices.Count) instances" -ForegroundColor Cyan

    # One manager call closes every running player at once. The per-instance
    # loop only reports and verifies, so six instances cost one shutdown round
    # trip instead of six sequential calls with a sleep after each.
    $running = @()
    $names = @{}
    foreach ($idx in $indices) {
        $st = Get-InstanceState -Index $idx
        $names[[string]$idx] = $st.name
        if ($st.process) { $running += [string]$idx }
    }
    if ($running.Count -eq 0) {
        foreach ($idx in $indices) {
            Write-Host "  [$idx] $($names[[string]$idx]) - already stopped" -ForegroundColor DarkGray
        }
        Write-Host ''
        Write-Host 'Nothing to close.' -ForegroundColor Yellow
        return
    }

    Write-Host "  closing $($running.Count) running instance(s)..." -ForegroundColor Yellow
    $null = & $MumuPath control -v all shutdown 2>&1

    # Shutdown is asynchronous: the result is the state read back, never the
    # manager's exit code.
    $pending = @($running)
    $elapsed = 0
    while ($pending.Count -gt 0 -and $elapsed -lt 60) {
        Start-Sleep -Seconds 2
        $elapsed += 2
        $still = @()
        foreach ($idx in $pending) {
            if ((Get-InstanceState -Index $idx).process) {
                $still += $idx
            } else {
                Write-Host "  [$idx] $($names[$idx]) - closed" -ForegroundColor Green
            }
        }
        $pending = $still
    }
    foreach ($idx in $pending) {
        Write-Host "  [$idx] $($names[$idx]) - still running after 60 s" -ForegroundColor Red
    }
    foreach ($idx in $indices) {
        if ($running -notcontains [string]$idx) {
            Write-Host "  [$idx] $($names[[string]$idx]) - already stopped" -ForegroundColor DarkGray
        }
    }
    Write-Host ''
    if ($pending.Count -eq 0) {
        Write-Host 'All instances shut down!' -ForegroundColor Green
    } else {
        Write-Host 'Some instances are still running - close them from the player window and re-run.' -ForegroundColor Yellow
    }
}

function Restart-All {
    Stop-All
    Write-Host ''
    Write-Host 'Waiting for main services...' -ForegroundColor Yellow
    Start-Sleep -Seconds 5
    Write-Host ''
    Start-All
}

function Install-APK-All {
    $null = Write-ScreenFrame -Title 'Install APK to all:' -Context 'every visible instance'
    $apkPath = (Read-Host 'Enter APK file path').Trim()
    if (-not $apkPath) {
        Write-ScreenNote -Text 'Cancelled - no file given.' -Tone Yellow
        Write-Host ''
        return
    }
    if (-not (Test-Path -LiteralPath $apkPath)) {
        Write-ScreenNote -Text "File not found: $apkPath" -Tone Red
        Write-Host ''
        return
    }
    $apkName = Split-Path $apkPath -Leaf
    $apkSize = [math]::Round((Get-Item -LiteralPath $apkPath).Length / 1MB, 1)

    $indices = Get-AllIndices
    Write-ScreenStep -Text "Installing $apkName ($apkSize MB) to $($indices.Count) instance(s)..."
    Write-Host ''

    $success = 0
    $failed = 0
    foreach ($idx in $indices) {
        $info = & $MumuPath info -v $idx 2>$null | ConvertFrom-Json
        $name = $info.name
        $running = $info.is_process_started

        if (-not $running) {
            Write-ScreenNote -Text "[$idx] $name - skipped (not running)" -Tone DarkGray
            continue
        }

        Write-ScreenStep -Text "[$idx] $name - installing..."
        $result = & $MumuPath control -v $idx app install -apk $apkPath 2>&1 | Out-String
        if ($result -match '"package"') {
            Write-ScreenNote -Text "[$idx] $name - OK" -Tone Green
            $success++
        } else {
            $msg = $result.Trim() -replace '\s+', ' '
            Write-ScreenNote -Text "[$idx] $name - FAILED: $msg" -Tone Red
            $failed++
        }
    }

    Write-Host ''
    $summaryTone = if ($failed -gt 0) { 'Yellow' } else { 'Green' }
    Write-ScreenNote -Text "Done - success: $success, failed: $failed" -Tone $summaryTone
    Write-Host ''
}

function Show-Apps {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''

    # Check if running, offer to start
    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    if (-not $info.is_process_started) {
        $st = Read-Host (T 'Emulator is not running. Start it now? (Y/n)')
        if ($st -eq 'n' -or $st -eq 'N') { return }
        Write-Host (T 'Starting emulator...') -ForegroundColor Cyan
        & $MumuPath control -v $index launch 2>&1 | Out-Null
        $tries = 0
        do {
            Start-Sleep -Seconds 5
            $tries++
            $s = (& $MumuPath info -v $index 2>$null | ConvertFrom-Json).is_android_started
        } while ($s -ne $true -and $tries -lt 24)
        if ($s -ne $true) {
            Write-Host (T 'Emulator did not boot in time. Try again later.') -ForegroundColor Red
            return
        }
        Start-Sleep -Seconds 5
    }

    Write-Host (T '  Fetching installed apps...') -ForegroundColor Cyan
    $job = Start-Job -ScriptBlock {
        param($mp, $idx)
        & $mp adb --vmindex $idx --cmd 'shell pm list packages -3' 2>&1
    } -ArgumentList $MumuPath, $index
    $timeout = 30
    if (Wait-Job $job -Timeout $timeout) {
        $output = Receive-Job $job
    } else {
        Stop-Job $job
        Remove-Job $job -Force
        Write-Host (T 'Timed out (30s) — ADB is slow or emulator is not responding.') -ForegroundColor Red
        Write-Host (T 'Try restarting the emulator.') -ForegroundColor Yellow
        return
    }
    Remove-Job $job -Force
    $text = $output | Out-String
    $packages = [regex]::Matches($text, '(?m)^\s*package:([A-Za-z0-9_.]+)') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique

    if ($packages.Count -eq 0) {
        if ($text -match 'offline|unauthorized|not found|no devices|error') {
            Write-Host (T 'ADB could not read the package list.') -ForegroundColor Red
            Write-Host ((T 'Details: {0}') -f $text.Trim()) -ForegroundColor DarkGray
            Write-Host (T 'Try restarting the emulator and waiting for full boot.') -ForegroundColor Yellow
            return
        }

        $job2 = Start-Job -ScriptBlock {
            param($mp, $idx)
            & $mp adb --vmindex $idx --cmd 'shell pm list packages' 2>&1
        } -ArgumentList $MumuPath, $index
        if (Wait-Job $job2 -Timeout $timeout) {
            $allOut = Receive-Job $job2
        } else {
            Stop-Job $job2
            Remove-Job $job2 -Force
            Write-Host (T 'Timed out (30s) — could not list system packages.') -ForegroundColor Red
            return
        }
        Remove-Job $job2 -Force
        $allText = $allOut | Out-String
        $all = [regex]::Matches($allText, '(?m)^\s*package:([A-Za-z0-9_.]+)') |
            ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique

        if ($all.Count -gt 0) {
            Write-Host ((T 'Third-party apps: none. Only system packages found ({0}).') -f $all.Count) -ForegroundColor Yellow
            $show = Read-Host (T 'Show all system packages? (y/N)')
            if ($show -eq 'y' -or $show -eq 'Y') {
                $width = Write-ScreenFrame -Title (T 'System packages') -Context ((T 'instance {0} | {1} package(s)') -f $index, $all.Count)
                Write-MenuGroup -Title (T 'All system packages') -Width $width
                foreach ($line in @(Format-Columns -Items @($all) -Width $width)) {
                    Write-Host ('  ' + $line) -ForegroundColor White
                }
                Write-Host ''
            }
        } else {
            Write-Host (T 'ADB returned no package list.') -ForegroundColor Yellow
            Write-Host (T 'Wait for full boot or restart the emulator.') -ForegroundColor Yellow
        }
        return
    }

    $width = Write-ScreenFrame -Title (T 'Installed apps') -Context ((T 'instance {0} | {1} third-party package(s)') -f $index, $packages.Count)
    Write-MenuGroup -Title (T 'Third-party apps') -Width $width
    foreach ($line in @(Format-Columns -Items @($packages) -Width $width)) {
        Write-Host ('  ' + $line) -ForegroundColor White
    }
    Write-Host ''
}

function Show-Settings {
    # Settings used to be echoed as raw JSON; the same key set is now a framed
    # table with aligned values, while the failure paths stay explicit.
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''

    $info = $null
    try { $info = (& $MumuPath info -v $index 2>$null | Out-String -Width 4096) | ConvertFrom-Json } catch { $info = $null }
    if ($info -and -not $info.PSObject.Properties['is_process_started']) {
        $wrapped = $info.PSObject.Properties["$index"]
        if ($wrapped) { $info = $wrapped.Value }
    }
    if (-not $info -or -not $info.is_process_started) {
        Write-Host (T '  Emulator is not running! Start it first with [2].') -ForegroundColor Red
        return
    }

    Write-Host ('  ' + ((T 'Fetching settings for instance {0}...') -f $index)) -ForegroundColor Cyan
    $res = Get-InstanceWritableSettings -Index $index
    if (-not $res.ok) {
        $null = Write-ScreenFrame -Title (T 'Settings') -Context ((T 'instance {0}') -f $index)
        Write-Host ('  ' + ((T 'Could not read settings: {0}') -f $res.error)) -ForegroundColor Yellow
        Write-Host (T '  Try the MuMu settings UI instead.') -ForegroundColor DarkGray
        Write-Host ''
        return
    }

    $keys = @($res.settings.Keys | Sort-Object)
    $width = Write-ScreenFrame -Title (T 'Settings') -Context ((T 'instance {0} | {1} writable key(s)') -f $index, $keys.Count)

    $keyWidth = 26
    foreach ($key in $keys) {
        if (($key.Length + 2) -gt $keyWidth) { $keyWidth = $key.Length + 2 }
    }
    if ($keyWidth -gt 34) { $keyWidth = 34 }

    Write-MenuGroup -Title (T 'Writable settings') -Width $width
    foreach ($key in $keys) {
        Write-KeyValue -Key $key -Value $res.settings[$key] -Width $width -KeyWidth $keyWidth
    }
    Write-Host ''
}

function Get-InstanceWritableSettings {
    # Fetches the full writable-settings set of one instance via
    # `MuMuManager setting -v <index> --all_writable` (flat JSON, string
    # values). Works for STOPPED instances too - settings live in the
    # instance config, not in the running VM. Read-only: no --value here.
    # -SettingsJson / -MumuPathOverride are test hooks for offline fixtures.
    param(
        [string]$Index,
        [string]$SettingsJson = '',
        [string]$MumuPathOverride = ''
    )

    $result = [pscustomobject]@{ ok = $false; settings = @{}; error = '' }
    # Live fetch only when -SettingsJson was not passed at all - an
    # explicitly passed empty string means "empty output" (same convention
    # as the [RM] collector's explicit empty -Processes array).
    $raw = $SettingsJson
    if (-not $PSBoundParameters.ContainsKey('SettingsJson')) {
        $exe = if ($MumuPathOverride) { $MumuPathOverride } else { $MumuPath }
        if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { $result.error = 'not found'; return $result }
        try { $raw = (& $exe setting -v $Index --all_writable 2>$null | Out-String) } catch { $result.error = $_.Exception.Message; return $result }
    }
    if (-not $raw) { $result.error = 'empty output'; return $result }
    if ($raw -match 'errcode.*-1') { $result.error = 'not supported by this MuMuManager'; return $result }

    $parsed = $null
    try { $parsed = $raw | ConvertFrom-Json } catch { $result.error = 'not JSON'; return $result }
    if (-not $parsed) { $result.error = 'empty output'; return $result }

    $map = @{}
    foreach ($prop in $parsed.PSObject.Properties) { $map[$prop.Name] = [string]$prop.Value }
    $result.ok = $true
    $result.settings = $map
    return $result
}

function Compare-Settings {
    # Pure diff of two settings hashtables: one row per union key -
    # differing keys first, identical after. The [CMP] screen renders the
    # diff block and summarizes the identical remainder.
    param([hashtable]$A, [hashtable]$B)

    $keys = @($A.Keys + $B.Keys | Sort-Object -Unique)
    $rows = @()
    foreach ($k in $keys) {
        $va = if ($A.ContainsKey($k)) { [string]$A[$k] } else { '<missing>' }
        $vb = if ($B.ContainsKey($k)) { [string]$B[$k] } else { '<missing>' }
        $rows += [pscustomobject]@{ Key = $k; ValueA = $va; ValueB = $vb; Diff = ($va -ne $vb) }
    }
    $diff = @($rows | Where-Object { $_.Diff } | Sort-Object -Property Key)
    $same = @($rows | Where-Object { -not $_.Diff } | Sort-Object -Property Key)
    return [pscustomobject]@{
        Rows = $rows
        DiffRows = $diff
        SameRows = $same
        DiffCount = $diff.Count
        SameCount = $same.Count
    }
}

function Format-CompareValue {
    # Table cell for the [CMP] diff: empty values are called out honestly,
    # long ones are capped so the side-by-side columns never collide.
    param([string]$Value, [int]$Width = 26)
    if ([string]::IsNullOrEmpty($Value)) { return '(empty)' }
    if ($Value.Length -gt $Width) { return $Value.Substring(0, $Width) + '~' }
    return $Value
}

function Compare-InstanceSettings {
    # [CMP] entry point: side-by-side comparison of the writable settings
    # of two instances. READ-ONLY: fetches both sets, diffs them, prints
    # the differing keys and where each can be changed. Stopped instances
    # are fine - settings come from the instance config, not the VM.
    param([string]$IndexA = '', [string]$IndexB = '')

    Write-Host ''
    Write-Host 'Compare instance settings (READ-ONLY)' -ForegroundColor Cyan

    if (-not $IndexA) { $IndexA = Get-InstanceIndex 'Select instance A' }
    if (-not $IndexA) { return }
    if (-not $IndexB) { $IndexB = Get-InstanceIndex 'Select instance B' }
    if (-not $IndexB) { return }
    if ($IndexA -eq $IndexB) {
        Write-Host "  Same instance ($IndexA) selected twice - nothing to compare." -ForegroundColor Yellow
        return
    }

    $fa = Get-InstanceWritableSettings -Index $IndexA
    $fb = Get-InstanceWritableSettings -Index $IndexB
    if (-not $fa.ok) { Write-Host "  Instance $IndexA settings unavailable: $($fa.error)" -ForegroundColor Red; return }
    if (-not $fb.ok) { Write-Host "  Instance $IndexB settings unavailable: $($fb.error)" -ForegroundColor Red; return }

    $cmp = Compare-Settings -A $fa.settings -B $fb.settings
    Write-Host ''
    Write-Host ('  Instance A: #{0}   Instance B: #{1}' -f $IndexA, $IndexB) -ForegroundColor Cyan
    Write-Host ('  Keys compared: {0}   differ: {1}   identical: {2}' -f $cmp.Rows.Count, $cmp.DiffCount, $cmp.SameCount) -ForegroundColor White
    Write-Host ''

    if ($cmp.DiffCount -eq 0) {
        Write-Host '  Settings are identical.' -ForegroundColor Green
        return
    }

    Write-Host ('  {0,-30}{1,-28}{2,-28}' -f 'Key', "A: #$IndexA", "B: #$IndexB") -ForegroundColor DarkGray
    foreach ($r in $cmp.DiffRows) {
        Write-Host ('  {0,-30}{1,-28}{2,-28}' -f $r.Key, (Format-CompareValue -Value $r.ValueA), (Format-CompareValue -Value $r.ValueB)) -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host ('  + {0} identical key(s) not listed.' -f $cmp.SameCount) -ForegroundColor DarkGray
    Write-Host '  Fix: menu [7] Show settings / [FPS] / [RT] / [DM], or' -ForegroundColor DarkGray
    Write-Host ('  MuMuManager.exe setting -v N --key <key> --value <value>  (N = {0} or {1})' -f $IndexA, $IndexB) -ForegroundColor DarkGray
}

function Invoke-AdbShell {
    # Thin wrapper: run one shell command inside the instance VM through
    # the official MuMuManager adb transport (no direct adb.exe process
    # management - the manager owns the bridge).
    # ADB outputs UTF-8; force PowerShell to read it as such (not the
    # system default codepage which garbles Cyrillic in user names).
    param([string]$Index, [string]$Command)
    $prevEnc = $OutputEncoding
    try {
        $OutputEncoding = [System.Text.Encoding]::UTF8
        return (& $MumuPath adb --vmindex $Index --cmd "shell $Command" 2>&1 | Out-String)
    } finally {
        $OutputEncoding = $prevEnc
    }
}

function Show-VirtualEnv {
    # Android-side app isolation (Island/Shelter-style): a secondary Android
    # user inside the instance acts as a separate virtual environment with
    # its own app list and data. Enable = start the user, disable = stop it
    # (apps and data are kept), remove = delete the user and ALL its data.
    # Transport: adb pm/am user management; requires a running instance.
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    if (-not (Confirm-AdbConsent)) { return }
    Write-Host ''

    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    if (-not $info.is_android_started) {
        Write-Host (T '  Android is not running - start the instance first ([2]).') -ForegroundColor Red
        return
    }

    $usersRaw = Invoke-AdbShell -Index $index -Command 'pm list users'
    $venvUser = $null
    $venvRunning = $false
    foreach ($line in ($usersRaw -split "`n")) {
        if ($line -match 'UserInfo\{(\d+):([^:}]+)') {
            $uid = $Matches[1]
            if ($uid -ne '0') {
                $venvUser = $uid
                $venvRunning = ($line.Trim().EndsWith('running'))
            }
        }
    }

    if ($null -ne $venvUser) {
        $state = if ($venvRunning) { (T 'ENABLED (running)') } else { (T 'disabled (stopped, data kept)') }
        Write-Host ((T '  Instance {0}: virtual environment = user {1}, {2}') -f $index, $venvUser, $state) -ForegroundColor Yellow
        Write-Host (T '  [1] Enable (start user)   [2] Disable (stop user)') -ForegroundColor White
        Write-Host (T '  [3] Remove (delete user and ALL its data)') -ForegroundColor White
        Write-Host (T '  [0] Cancel') -ForegroundColor Yellow
        $act = Read-Host (T 'Select (0/1/2/3)')
        # am start-user/stop-user print 'Success' or NOTHING on success -
        # the verdict must come from a fresh pm list users, not the text.
        $script:TestVenvRunning = {
            param([string]$Idx, [string]$Uid)
            $out = Invoke-AdbShell -Index $Idx -Command 'pm list users'
            foreach ($ln in ($out -split "`n")) {
                if ($ln -match "UserInfo\{$Uid[:\}]" -and $ln.Trim().EndsWith('running')) { return $true }
            }
            return $false
        }
        switch ($act) {
            '1' {
                if ($venvRunning) {     Write-Host (T '  Already running.') -ForegroundColor DarkGray; return }
                Write-Host ((T '  Starting user {0}...') -f $venvUser) -ForegroundColor Cyan
                $null = Invoke-AdbShell -Index $index -Command "am start-user $venvUser"
                Start-Sleep -Seconds 2
                if (& $script:TestVenvRunning $index $venvUser) {     Write-Host ((T '  Virtual environment ENABLED (user {0} running).') -f $venvUser) -ForegroundColor Green }
                else {     Write-Host ((T '  Failed to start user {0} (state did not change).') -f $venvUser) -ForegroundColor Red }
            }
            '2' {
                if (-not $venvRunning) {     Write-Host (T '  Already stopped.') -ForegroundColor DarkGray; return }
                Write-Host ((T '  Stopping user {0}...') -f $venvUser) -ForegroundColor Cyan
                $null = Invoke-AdbShell -Index $index -Command "am stop-user $venvUser"
                Start-Sleep -Seconds 2
                if (& $script:TestVenvRunning $index $venvUser) {     Write-Host ((T '  Failed to stop user {0} (still running).') -f $venvUser) -ForegroundColor Red }
                else {     Write-Host ((T '  Virtual environment DISABLED (user {0} stopped, data kept).') -f $venvUser) -ForegroundColor Green }
            }
            '3' {
                Write-Host ((T '  This deletes Android user {0} and ALL apps/data inside it.') -f $venvUser) -ForegroundColor Yellow
                $c = Read-Host (T '  Type YES to confirm removal')
                if ($c -cne 'YES') { Write-Host (T '  Cancelled.') -ForegroundColor Yellow; return }
                $r = Invoke-AdbShell -Index $index -Command "pm remove-user $venvUser"
                if ($r -match 'Success') {     Write-Host (T '  Virtual environment removed.') -ForegroundColor Green }
                else {     Write-Host ((T '  Failed: {0}') -f $r.Trim()) -ForegroundColor Red }
            }
            default { return }
        }
        return
    }

    # No secondary user yet - create one on demand.
    Write-Host ((T '  Instance {0}: no virtual environment (only the owner user).') -f $index) -ForegroundColor DarkGray
    $resp = Read-Host (T '  Create one now? (y/N)')
    if ($resp -ne 'y' -and $resp -ne 'Y') { return }
    $name = Read-Host (T '  Environment name (Enter = VirtualEnv)')
    if (-not $name) { $name = 'VirtualEnv' }
    $safeName = $name -replace '[^A-Za-z0-9_\-]', '_'
    $r = Invoke-AdbShell -Index $index -Command "pm create-user $safeName"
    if ($r -match 'Success: created user id (\d+)') {
        $newId = $Matches[1]
        Write-Host ((T '  Virtual environment created (user {0}, stopped).') -f $newId) -ForegroundColor Green
        $go = Read-Host (T '  Enable it now? (Y/n)')
        if ($go -ne 'n' -and $go -ne 'N') {
            $r2 = Invoke-AdbShell -Index $index -Command "am start-user $newId"
            if ($r2 -match 'Success') {     Write-Host ((T '  Virtual environment ENABLED (user {0} running).') -f $newId) -ForegroundColor Green }
            else {     Write-Host ((T '  Created but not started: {0}') -f $r2.Trim()) -ForegroundColor Yellow }
        }
    } else {
        Write-Host ((T '  Creation failed: {0}') -f $r.Trim()) -ForegroundColor Red
    }
}

function Restore-ScriptSignature {
    # Updates ship the script unsigned (the [CRT] signature does not survive
    # a download). If the user's own [CRT] certificate exists, re-sign the
    # freshly applied mumu-menu.ps1 so Authenticode stays Valid. Best-effort
    # and silent when there is nothing to do - never blocks an update.
    param([string]$ScriptPath = '')
    if (-not $ScriptPath) { $ScriptPath = Join-Path $ScriptDir 'mumu-menu.ps1' }
    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) { return $false }
    $cert = Get-ChildItem Cert:\CurrentUser\My -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -eq 'MuMuManager-CLI-Menu-Token' -and $_.NotAfter -gt (Get-Date) } |
        Select-Object -First 1
    if (-not $cert) { return $false }
    try {
        $tmpPath = Join-Path $env:TEMP "mumu-menu_resign.ps1"
        Copy-Item -LiteralPath $ScriptPath -Destination $tmpPath -Force
        $result = Set-AuthenticodeSignature -FilePath $tmpPath -Certificate $cert -HashAlgorithm SHA256 -TimestampServer 'http://timestamp.digicert.com' -ErrorAction Stop # DevSkim: ignore DS197836,DS137138 - SHA256 is the signature hash; RFC 3161 TSA URLs are http by convention
        if ($result.Status -eq 'Valid') {
            Copy-Item -LiteralPath $tmpPath -Destination $ScriptPath -Force
            Write-Host "  Script re-signed after update (status: Valid, cert $($cert.Thumbprint))." -ForegroundColor Green
            return $true
        }
        Write-Debug "re-sign attempt returned $($result.Status)"
        return $false
    } catch {
        Write-Debug "re-sign failed: $($_.Exception.Message)"
        return $false
    } finally {
        Remove-Item -LiteralPath (Join-Path $env:TEMP 'mumu-menu_resign.ps1') -Force -ErrorAction SilentlyContinue
    }
}

function Set-RootPermission {
    # Toggle root_permission for one instance via
    # 'MuMuManager.exe setting -v <index> --key root_permission --value <true|false>'.
    # Every change is verified by reading the key back; the CLI always
    # echoes the resulting value, so no silent failures.
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }

    # --- read instance name + root state ---
    $instName = "Instance $index"
    try {
        $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        if ($info.$index.name) { $instName = $info.$index.name }
    } catch { Write-Debug "info read failed: $_" }

    $cur = $null
    try {
        $curJson = & $MumuPath setting -v $index --key root_permission 2>$null | Out-String -Width 4096
        $parsed = $curJson | ConvertFrom-Json
        if ($null -ne $parsed.root_permission) { $cur = [string]$parsed.root_permission }
    } catch { Write-Debug "root_permission read failed: $($_.Exception.Message)" }

    Write-Host ''
    Write-Host (T '  ┌─────────────────────────────────────────────┐') -ForegroundColor Cyan
    Write-Host ("  │  Root Permission: {0,-24}│" -f $instName) -ForegroundColor Cyan
    Write-Host (T '  └─────────────────────────────────────────────┘') -ForegroundColor Cyan
    Write-Host ''

    if ($cur -eq 'true') {
        Write-Host (T '    ● Root: ') -NoNewline
        Write-Host (T 'ENABLED') -ForegroundColor Green -NoNewline
        Write-Host (T ' ✓') -ForegroundColor Green
        Write-Host ''
        Write-Host (T '    Actions:') -ForegroundColor DarkGray
        Write-Host (T '      [Enter] Disable root') -ForegroundColor White
        Write-Host (T '      [R]     Refresh status') -ForegroundColor White
        Write-Host (T '      [Q]     Cancel') -ForegroundColor DarkGray
        Write-Host ''
        $resp = (Read-Host (T '    Your choice')).Trim().ToLower()
        if ($resp -eq 'q' -or $resp -eq '') { if ($resp -eq 'q') { return } }
        if ($resp -eq 'r') { Set-RootPermission; return }
        $newValue = 'false'
    } elseif ($cur -eq 'false') {
        Write-Host (T '    ● Root: ') -NoNewline
        Write-Host (T 'DISABLED') -ForegroundColor DarkGray -NoNewline
        Write-Host (T ' ○') -ForegroundColor DarkGray
        Write-Host ''
        Write-Host (T '    Actions:') -ForegroundColor DarkGray
        Write-Host (T '      [Enter] Enable root') -ForegroundColor White
        Write-Host (T '      [R]     Refresh status') -ForegroundColor White
        Write-Host (T '      [Q]     Cancel') -ForegroundColor DarkGray
        Write-Host ''
        $resp = (Read-Host (T '    Your choice')).Trim().ToLower()
        if ($resp -eq 'q') { return }
        if ($resp -eq 'r') { Set-RootPermission; return }
        $newValue = 'true'
    } else {
        Write-Host (T '    ⚠ Could not read root_permission (emulator running?)') -ForegroundColor Red
        Write-Host ''
        return
    }

    # --- apply ---
    Write-Host ''
    Write-Host (T '    Applying...') -NoNewline -ForegroundColor Cyan
    $result = & $MumuPath setting -v $index --key root_permission --value $newValue 2>&1 | Out-String
    try {
        $applied = ([string]($result | ConvertFrom-Json).root_permission)
    } catch { $applied = '' }

    if ($applied -ne $newValue) {
        Write-Host ((T "`r    ✗ Setting failed: {0}") -f $result.Trim()) -ForegroundColor Red
        return
    }
    Write-Host "`r    ✓ CLI accepted the change              " -ForegroundColor Green

    # --- settle + re-read (running player can revert) ---
    Write-Host (T '    Waiting for settle...') -NoNewline -ForegroundColor DarkGray
    Start-Sleep -Seconds 3
    $final = $applied
    try {
        $reJson = & $MumuPath setting -v $index --key root_permission 2>$null | Out-String -Width 4096
        $reParsed = $reJson | ConvertFrom-Json
        if ($null -ne $reParsed.root_permission) { $final = [string]$reParsed.root_permission }
    } catch { Write-Debug "root_permission re-read failed: $($_.Exception.Message)" }

    Write-Host "`r                                  " -NoNewline

    if ($final -eq $newValue) {
        $icon = if ($newValue -eq 'true') { '●' } else { '○' }
        $label = if ($newValue -eq 'true') { 'ENABLED' } else { 'DISABLED' }
        $color = if ($newValue -eq 'true') { 'Green' } else { 'DarkGray' }
        Write-Host ((T '    ✓ Verified: root is now {0} {1}') -f $label, $icon) -ForegroundColor $color
        Write-Host ''
    } else {
        Write-Host (T '    ⚠ Player reverted the change') -ForegroundColor Yellow
        Write-Host ((T "      CLI wrote '{0}', but player kept '{1}'") -f $newValue, $final) -ForegroundColor Yellow
        Write-Host (T '      → Stop the instance first, then retry.') -ForegroundColor Yellow
        Write-Host ''
    }
}

function Set-FrameRate {
    # Change the desired FPS for an instance via customer_config.json.
    # Config lives at <vms>/<instance>/configs/customer_config.json
    # under setting.frame_setting.desired_framerate (string number).
    # A running player can win a write race, so we read-back after
    # a settle pause and offer a restart to make it stick.

    # --- quick overview: FPS for all instances ---
    # Driven by the manager's own instance list, not by a folder walk: an
    # upgraded install leaves the stale <ver>-<index> folder behind and a
    # folder walk would report it as a live instance with index 0's state.
    $vmsRoot   = Get-MuMuVmsRoot
    if (Test-Path -LiteralPath $vmsRoot) {
        Write-Host (T '  Instance FPS overview:') -ForegroundColor Cyan
        $allInfo = $null
        try { $allInfo = & $MumuPath info -v all 2>$null | ConvertFrom-Json } catch { Write-Debug "info failed: $_" }
        if ($allInfo) {
            foreach ($instIndex in $allInfo.PSObject.Properties.Name) {
                $inst = $allInfo.$instIndex
                $ver = if ($inst.android_version) { [string]$inst.android_version } else { '' }
                $dirs = @(Get-MuMuInstanceDir -Index $instIndex -VmsRoot $vmsRoot -AndroidVersion $ver)
                $instDir = if ($dirs.Count) { $dirs[0] } else { '' }
                $folderName = if ($instDir) { Split-Path -Leaf $instDir } else { '(folder not found)' }
                $fps = '?'
                if ($instDir) {
                    $cfgFile = Join-Path $instDir 'configs\customer_config.json'
                    if (Test-Path -LiteralPath $cfgFile) {
                        try {
                            $c = Get-Content -LiteralPath $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
                            $fps = $c.setting.frame_setting.desired_framerate
                        } catch { Write-Debug "fps read failed: $_" }
                    }
                }
                $state = Get-PlayerStateLabel ([string]$inst.player_state)
                $color = if ($state -eq 'running') { 'Green' } else { 'DarkGray' }
                Write-Host ("    [{0}] {1,-26} FPS={2,-6} {3}" -f $instIndex, $folderName, $fps, $state) -ForegroundColor $color
            }
        }
        Write-Host ''
    }

    $index = Get-InstanceIndex 'Select instance to change'
    if (-not $index) { return }
    Write-Host ''

    # --- locate customer_config.json ---
    $vmsRoot = Get-MuMuVmsRoot
    $dirs    = @(Get-MuMuInstanceDir -Index $index -VmsRoot $vmsRoot)
    $instDir = if ($dirs.Count) { $dirs[0] } else { '' }

    if (-not $instDir) {
        Write-Host ((T '  Instance #{0} directory not found under {1}') -f $index, $vmsRoot) -ForegroundColor Red
        return
    }

    $cfgPath = Join-Path $instDir 'configs\customer_config.json'
    if (-not (Test-Path -LiteralPath $cfgPath)) {
        Write-Host ((T '  customer_config.json not found at {0}') -f $cfgPath) -ForegroundColor Red
        return
    }

    # --- read current FPS ---
    $curFps = 60
    try {
        $cfg = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $curFps = [int]$cfg.setting.frame_setting.desired_framerate
    } catch {
        Write-Host ((T '  Failed to read config: {0}') -f $_.Exception.Message) -ForegroundColor Yellow
    }

    Write-Host ((T '  Current FPS: {0}') -f $curFps) -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  Presets:' -ForegroundColor Green
    Write-Host '    [1] 30    [2] 60    [3] 90    [4] 120   [5] 144   [6] 240' -ForegroundColor White
    Write-Host '    [7] 12    [8] 20    [9] 15    [C] Custom value' -ForegroundColor White
    Write-Host '    [U] Uncapped (999)    [0] Cancel' -ForegroundColor White
    Write-Host ''

    $pick = (Read-Host '  Select FPS').Trim().ToLower()

    $newFps = $null
    switch ($pick) {
        '1' { $newFps = 30 }
        '2' { $newFps = 60 }
        '3' { $newFps = 90 }
        '4' { $newFps = 120 }
        '5' { $newFps = 144 }
        '6' { $newFps = 240 }
        '7' { $newFps = 12 }
        '8' { $newFps = 20 }
        '9' { $newFps = 15 }
        'u' { $newFps = 999 }
        'c' {
            $raw = (Read-Host '  Enter custom FPS (1-999)').Trim()
            if ($raw -match '^\d+$' -and [int]$raw -ge 1 -and [int]$raw -le 999) {
                $newFps = [int]$raw
            } else {
                Write-Host '  Invalid value.' -ForegroundColor Red
                return
            }
        }
        default {
            if ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le 999) {
                $newFps = [int]$pick
            } else {
                Write-Host '  Cancelled.' -ForegroundColor DarkGray
                return
            }
        }
    }

    if ($newFps -eq $curFps) {
        Write-Host ((T '  FPS is already {0} - nothing to change.') -f $curFps) -ForegroundColor DarkGray
        return
    }

    # --- write config ---
    try {
        $cfg.setting.frame_setting.desired_framerate = [string]$newFps
        $backupPath = $cfgPath + '.bak'
        try { Copy-Item -LiteralPath $cfgPath -Destination $backupPath -Force } catch { Write-Debug "customer_config backup failed: $_" }
        $cfg | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $cfgPath -Encoding UTF8
        Write-Host ((T '  Set desired_framerate = {0} in customer_config.json') -f $newFps) -ForegroundColor Green
    } catch {
                    Write-Host ((T '  Failed to write config: {0}') -f $_.Exception.Message) -ForegroundColor Red
        return
    }

    # --- settle + re-read (running player can revert) ---
    Start-Sleep -Seconds 2
    try {
        $verify = (Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json).setting.frame_setting.desired_framerate
        if ([string]$verify -ne [string]$newFps) {
            Write-Host ((T '  WARNING: player reverted FPS to {0} (instance may be running).') -f $verify) -ForegroundColor Yellow
            Write-Host '  Stop the instance, change FPS, then launch again.' -ForegroundColor Yellow
            return
        }
    } catch { Write-Debug "re-read failed: $($_.Exception.Message)" }

    Write-Host ''
    Write-Host ((T '  FPS changed: {0} -> {1}') -f $curFps, $newFps) -ForegroundColor Green
    Write-Host '  Change takes effect on next emulator start.' -ForegroundColor Yellow

    # --- offer restart ---
    Write-Host ''
    $restart = Read-Host '  [R] Restart instance now, [S] Skip'
    if ($restart -eq 'r' -or $restart -eq 'R') {
        Write-Host '  Stopping instance...' -ForegroundColor Cyan
        try { & $MumuPath control -v $index stop 2>&1 | Out-Null } catch { Write-Debug "stop failed: $_" }
        Start-Sleep -Seconds 3
        Write-Host '  Starting instance...' -ForegroundColor Cyan
        try { & $MumuPath control -v $index launch 2>&1 | Out-Null } catch { Write-Debug "launch failed: $_" }
        Write-Host ((T '  Instance restarted. FPS = {0} will be active after boot.') -f $newFps) -ForegroundColor Green
    } else {
        Write-Host '  Restart manually for FPS to take effect.' -ForegroundColor DarkGray
    }
}

function Restore-CustomerConfigBackup {
    # Restore an instance's customer_config.json from its .bak copy.
    param([string]$InstanceDir = '', [string]$Index = '')
    if (-not $InstanceDir -and $Index) {
        $vmsRoot = Get-MuMuVmsRoot
        $dirs = @(Get-MuMuInstanceDir -Index $Index -VmsRoot $vmsRoot)
        $InstanceDir = if ($dirs.Count) { $dirs[0] } else { '' }
    }
    if (-not $InstanceDir) { return }
    $cfgPath = Join-Path (Join-Path $InstanceDir 'configs') 'customer_config.json'
    $backupPath = $cfgPath + '.bak'
    if (-not (Test-Path -LiteralPath $backupPath)) { return }
    try { Copy-Item -LiteralPath $backupPath -Destination $cfgPath -Force } catch { Write-Debug "customer_config restore failed: $_" }
}

function Restore-CustomerConfigBackupMenu {
    $index = Get-InstanceIndex 'Select instance to restore customer_config.json'
    if (-not $index) { return }
    $vmsRoot = Get-MuMuVmsRoot
    $dirs = @(Get-MuMuInstanceDir -Index $index -VmsRoot $vmsRoot)
    $instDir = if ($dirs.Count) { $dirs[0] } else { '' }
    if (-not $instDir) {
        Write-Host ('  ' + ((T 'Instance #{0} directory not found.') -f $index)) -ForegroundColor Red
        return
    }
    $cfgPath = Join-Path (Join-Path $instDir 'configs') 'customer_config.json'
    if (-not (Test-Path -LiteralPath ($cfgPath + '.bak'))) {
        Write-Host ('  ' + ((T 'No backup found: {0}') -f ($cfgPath + '.bak'))) -ForegroundColor Yellow
        return
    }
    Restore-CustomerConfigBackup -InstanceDir $instDir
    Write-Host "  Restored customer_config.json from backup." -ForegroundColor Green
}

function Install-APK {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    $null = Write-ScreenFrame -Title 'Install APK:' -Context "instance $index"
    $apkPath = (Read-Host 'Enter APK file path').Trim()

    if (-not $apkPath) {
        Write-ScreenNote -Text 'Cancelled - no file given.' -Tone Yellow
        Write-Host ''
        return
    }

    if (-not (Test-Path -LiteralPath $apkPath)) {
        Write-ScreenNote -Text "File not found: $apkPath" -Tone Red
        Write-Host ''
        return
    }

    $apkName = Split-Path $apkPath -Leaf
    $apkSize = '{0:N1} MB' -f ((Get-Item -LiteralPath $apkPath).Length / 1MB)
    Write-ScreenStep -Text "Installing $apkName ($apkSize)..."
    $maxAttempts = 3
    $result = ''
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $result = & $MumuPath control -v $index app install -apk $apkPath 2>&1 | Out-String
        if ($result -match '"package"') {
            Write-ScreenNote -Text "$apkName installed." -Tone Green
            Write-Host ''
            return
        }
        if ($result -match 'not handle cmd' -and $attempt -lt $maxAttempts) {
            Write-ScreenNote -Text "Emulator service not ready - retrying ($attempt/$maxAttempts)..." -Tone Yellow
            Start-Sleep -Seconds 5
            continue
        }
        break
    }
    $msg = $result.Trim()
    try {
        $parsed = $result | ConvertFrom-Json
        if ($parsed.errmsg) { $msg = $parsed.errmsg }
    } catch {
        Write-Warning "Install parse error: $($_.Exception.Message)"
    }
    Write-ScreenNote -Text "Install failed: $msg" -Tone Red
    Write-Host ''
}

function Install-APKM {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    $null = Write-ScreenFrame -Title 'Install APKM:' -Context "instance $index"
    $apkPath = (Read-Host 'Enter APKM/APKS/XAPK file path').Trim()

    if (-not $apkPath) {
        Write-ScreenNote -Text 'Cancelled - no file given.' -Tone Yellow
        Write-Host ''
        return
    }

    if (-not (Test-Path -LiteralPath $apkPath)) {
        Write-ScreenNote -Text "File not found: $apkPath" -Tone Red
        Write-Host ''
        return
    }

    $apkName = Split-Path $apkPath -Leaf
    $apkSize = '{0:N1} MB' -f ((Get-Item -LiteralPath $apkPath).Length / 1MB)
    Write-ScreenStep -Text "Installing $apkName ($apkSize)..."
    $temp = Join-Path $env:TEMP ("mumu-apkm-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        [System.IO.Compression.ZipFile]::ExtractToDirectory($apkPath, $temp)
        $apkFiles = @(Get-ChildItem -LiteralPath $temp -Recurse -File | Where-Object { $_.Extension -ieq '.apk' } | Sort-Object FullName)
        if ($apkFiles.Count -eq 0) {
            Write-ScreenNote -Text 'No .apk files found inside the bundle.' -Tone Red
            Write-Host ''
            return
        }
        $quoted = @($apkFiles | ForEach-Object { '"' + $_.FullName + '"' })
        $cmd = 'install-multiple ' + ($quoted -join ' ')
        $result = & $MumuPath adb --vmindex $index --cmd $cmd 2>&1 | Out-String
        if ($result -match '(?i)Success') {
            Write-ScreenNote -Text "$apkName installed ($($apkFiles.Count) apk)." -Tone Green
            Write-Host ''
            return
        }
        $msg = $result.Trim()
        try {
            $parsed = $result | ConvertFrom-Json
            if ($parsed.errmsg) { $msg = $parsed.errmsg }
        } catch {
            Write-Warning "APKM install parse error: $($_.Exception.Message)"
        }
        Write-ScreenNote -Text "Install failed: $msg" -Tone Red
        Write-Host ''
    } catch {
        Write-ScreenNote -Text "Install failed: $($_.Exception.Message)" -Tone Red
        Write-Host ''
    } finally {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Install-APKM-All {
    $instances = Get-AllIndices
    if (-not $instances -or $instances.Count -eq 0) { Write-ScreenNote -Text 'No instances found.' -Tone Yellow; Write-Host ''; return }
    $apkPath = (Read-Host 'Enter APKM/APKS/XAPK file path').Trim()
    if (-not $apkPath) { Write-ScreenNote -Text 'Cancelled - no file given.' -Tone Yellow; Write-Host ''; return }
    if (-not (Test-Path -LiteralPath $apkPath)) { Write-ScreenNote -Text "File not found: $apkPath" -Tone Red; Write-Host ''; return }
    $apkName = Split-Path $apkPath -Leaf
    $temp = Join-Path $env:TEMP ("mumu-apkm-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        [System.IO.Compression.ZipFile]::ExtractToDirectory($apkPath, $temp)
        $apkFiles = @(Get-ChildItem -LiteralPath $temp -Recurse -File | Where-Object { $_.Extension -ieq '.apk' } | Sort-Object FullName)
        if ($apkFiles.Count -eq 0) { Write-ScreenNote -Text 'No .apk files found inside the bundle.' -Tone Red; Write-Host ''; return }
        $quoted = @($apkFiles | ForEach-Object { '"' + $_.FullName + '"' })
        $cmd = 'install-multiple ' + ($quoted -join ' ')
        foreach ($idx in $instances) {
            Write-ScreenStep -Text "Installing $apkName to instance $idx..."
            $result = & $MumuPath adb --vmindex $idx --cmd $cmd 2>&1 | Out-String
            if ($result -match '(?i)Success') { Write-ScreenNote -Text "Instance ${idx}: $apkName installed." -Tone Green }
            else { Write-ScreenNote -Text "Instance ${idx}: failed - $($result.Trim())" -Tone Red }
        }
        Write-Host ''
    } catch {
        Write-ScreenNote -Text "Install failed: $($_.Exception.Message)" -Tone Red
        Write-Host ''
    } finally {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Uninstall-App {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''
    $package = (Read-Host 'Enter package name').Trim()

    if (-not $package) {
        Write-Host 'Cancelled.' -ForegroundColor Yellow
        return
    }

    Write-Host "This will remove '$package' and ALL its data from instance $index." -ForegroundColor Yellow
    $confirm = Read-Host 'Type YES to confirm uninstall'
    if ($confirm -cne 'YES') { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }

    Write-Host 'Uninstalling app...' -ForegroundColor Cyan
    $result = & $MumuPath control -v $index app uninstall -pkg $package 2>&1 | Out-String
    if ($result -match '"errcode"\s*:\s*0') {
        Write-Host 'App uninstalled!' -ForegroundColor Green
    } else {
        Write-Host "Uninstall failed: $($result.Trim())" -ForegroundColor Red
    }
}

function Show-MumuOfflineInstallers {
    <#
    .SYNOPSIS
        List every official MuMu Player offline installer variant directly from
        NetEase's CDN, with the exact filename, channel, and an integrity badge.
    .DESCRIPTION
        Discovers current MuMu Player offline installers through the official
        update release-notes page (https://www.mumuplayer.com/update/) and the
        telemetry-free alias a11.gdl.easebar.com. Nothing is downloaded here - the
        function only prints filenames, channels, sizes, and integrity badges. Where
        the current release is publishable through a long-term signing archive, the
        listing also exposes the historical Windows installers so you can pin an
        older build, roll back to a known-good version, or carry an air-gapped
        offline bundle.

        Covers the four formats NetEase still ships:
          * Windows offline installer (.exe) - usually the global channel
          * Windows offline installer (.exe) - mainland China channel (the archive
            is the only publicly documented source for older Chinese builds; the live
            release page may surface only the current one)
          * macOS disk image (.dmg)
          * Android ARM APK (arm64-v8a) - the root-level offline package, not an
            emulator-specific split

        Offline installers are what people commonly mean by "all versions" - the full
        installer bundles you can keep on a USB stick and run without any
        updater or an internet connection. This function tells you exactly which one
        to grab for each platform and, where available, how to verify it before running
        it. The actual downloads are initiated outside this menu - on Windows via the
        mumu-menu.ps1 helper, on macOS via the browser, and on Android via the APK
        endpoint printed here or via menu [APK] when a pinned emulator instance exists.

        Sources (all read-only, no credentials):
          * https://www.mumuplayer.com/update/ - official release-notes page, current
            release (text in Russian; the page is also the source of truth for the
            channel-to-URL mapping the updater itself uses)
          * a11.gdl.easebar.com - the same NetEase CDN surfaced through a direct,
            telemetry-free alias; used as a fallback and for the ARM APK when the
            release page does not expose it

        Integrity: where the CDN headers expose a SHA-256 digest, the listing prints
        it so you can verify the file you downloaded. Where they do not, the listing
        says so explicitly rather than fabricating a checksum. For the Windows exe this
        usually works because the HTTP redirect target carries a Content-Disposition name
        and a Content-Length; for the APK the listing falls back to the host header and
        filename from the root-level endpoint.

        Version history: the live resolver returns the current release only. The release
        page itself (the HTML this function parses) keeps older entries listed, and the
        long-term signing archive (the CN offline-installer bucket) exposes older Windows
        builds by version-named paths. If you need an exact older version that is not in
        the current listing, use [MU] to open the release page and follow the archive link
        there, or contact support for the specific build you need.
    .EXAMPLE
        [OI] from the menu
    #>
    $functionName = 'Show-MumuOfflineInstallers'

    $width = Write-ScreenFrame -Title (T 'Offline installers') -Context (T 'current official builds | read-only | no downloads')
    Write-ScreenNote -Text (T 'Source: https://www.mumuplayer.com/update/') -Tone DarkGray
    Write-ScreenNote -Text (T 'mirror: a11.gdl.easebar.com (telemetry-free, used for the APK)') -Tone DarkGray
    Write-Host ''

    # ---------- helpers ----------

    function Resolve-InstallerThumbprint {
        param(
            [string]$Url,
            [string]$Label
        )
        $badges = @()
        # Primary: HTTP response headers. Only the release-page resolver and a couple of
        # CDN paths consistently expose the digest we can print.
        #
        # This is a raw HEAD through HttpClient for two reasons:
        #  * Invoke-WebRequest cannot report an unfollowed redirect here. With
        #    -MaximumRedirection 0, 5.1 throws an InvalidOperationException that carries
        #    no response at all, and 7 hands back an HttpResponseMessage whose header
        #    indexer returns nothing - so both hosts lost the Location and [OI] printed
        #    "no Windows offline installer link".
        #  * Following the redirect automatically is worse: the HEAD hop to the CDN never
        #    returns and burns the whole timeout.
        # A browser User-Agent is mandatory: without it the CDN accepts the connection
        # and then never answers.
        $status = $null
        $location = $null
        $len = $null
        $fileName = $null
        $sha = $null
        if (-not ('System.Net.Http.HttpClient' -as [type])) { Add-Type -AssemblyName System.Net.Http -ErrorAction Stop }
        $client = $null
        try {
            $handler = New-Object System.Net.Http.HttpClientHandler
            $handler.AllowAutoRedirect = $false
            $client = New-Object System.Net.Http.HttpClient($handler)
            # 12 s, not 8: the CDN occasionally answers in ~2-3 s on a slow link and
            # a tighter deadline turned a working lookup into "no link found".
            $client.Timeout = [TimeSpan]::FromSeconds(12)
            $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Head, $Url)
            [void]$request.Headers.TryAddWithoutValidation('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36')
            $response = $client.SendAsync($request).GetAwaiter().GetResult()
            $status = [int]$response.StatusCode
            if ($response.Headers.Location) { $location = [string]$response.Headers.Location }
            $len = $response.Content.Headers.ContentLength
            $cd = $response.Content.Headers.ContentDisposition
            if ($cd) {
                if ($cd.FileNameStar) { $fileName = $cd.FileNameStar }
                elseif ($cd.FileName) { $fileName = $cd.FileName }
            }
            foreach ($h in 'X-Content-Sha256', 'Digest', 'x-amz-meta-sha256', 'x-goog-meta-sha256') {
                $values = $null
                if ($response.Headers.TryGetValues($h, [ref]$values) -or $response.Content.Headers.TryGetValues($h, [ref]$values)) {
                    $first = @($values) | Select-Object -First 1
                    if ($first) { $sha = "$h=$first"; break }
                }
            }
        } catch {
            Write-Debug "${functionName}: HEAD $Label failed: $($_.Exception.Message)"
        } finally {
            if ($client) { try { $client.Dispose() } catch { Write-Debug "${functionName}: client dispose failed" } }
        }
        if ($status -and $status -ge 300 -and $status -lt 400 -and $location) {
            $badges += "redirect-to:$location"
        } elseif ($status -and $status -ge 200 -and $status -lt 300) {
            if ($fileName) { $badges += "name: $($fileName.Trim('\"'))" }
            # The badge carries only the number - the print sites append the unit.
            if ($null -ne $len) { $badges += ('size: {0:N0}' -f [int64]$len) }
            if ($sha) { $badges += "sha256:$sha" }
        }
        if ($badges.Count -eq 0) {
            $badges += 'integrity: headers did not expose a digest/length for this path'
        }
        return $badges
    }

    function Resolve-DownloadUrl {
        # Follows a resolver endpoint hop by hop without ever letting .NET follow a
        # redirect itself (see Resolve-InstallerThumbprint). Returns the final URL,
        # or $null when the first hop did not answer at all - callers then fall back
        # to the release page or print the plain endpoint.
        param(
            [Parameter(Mandatory)][string]$Url
        )
        $current = $Url
        for ($hop = 0; $hop -lt 4; $hop++) {
            $badges = @(Resolve-InstallerThumbprint -Url $current -Label "download-hop$hop")
            if ($badges.Count -eq 1 -and $badges[0] -like 'integrity:*') { return $null }
            $next = $badges | Where-Object { $_ -match '^redirect-to:' } | Select-Object -First 1
            if (-not $next) { return $current }
            $current = ([string]$next) -replace '^redirect-to:', ''
        }
        return $current
    }

    function Get-ResponseFinalUri {
        # Where the request actually landed after redirects. Invoke-WebRequest
        # follows 302s itself, so the final response carries no Location header;
        # the effective URI lives on the response object, and that object differs
        # between Windows PowerShell 5.1 (HttpWebResponse) and pwsh 7
        # (HttpResponseMessage).
        param($Resp)
        $base = $Resp.BaseResponse
        if ($base.PSObject.Properties['RequestMessage'] -and $base.RequestMessage.RequestUri) {
            return $base.RequestMessage.RequestUri.AbsoluteUri
        }
        if ($base.PSObject.Properties['ResponseUri'] -and $base.ResponseUri) {
            return $base.ResponseUri.AbsoluteUri
        }
        if ($Resp.Headers['Location']) { return [string]$Resp.Headers['Location'] }
        return $null
    }

    # ---------- fetch the release page (same HTML the updater uses) ----------

    $page = 'https://www.mumuplayer.com/update/'
    $html = $null
    $htmlAttempt = 0
    while ($htmlAttempt -lt 2 -and -not $html) {
        $htmlAttempt++
        try {
            $html = Get-WebText -Uri $page -TimeoutSec 12
        } catch {
            if ($htmlAttempt -lt 2) { Start-Sleep -Seconds 2 }
        }
    }

    if (-not $html) {
        # The page is one source, not the only one: the official download API still
        # resolves the current Windows and macOS builds, and the APK endpoints are
        # printed either way. Bailing out here left the whole screen empty on any
        # network that cannot reach mumuplayer.com.
        Write-ScreenNote -Text "release page not reachable - listing built from the official download API" -Tone Yellow
        Write-ScreenNote -Text "open $page in a browser for the page-level listing" -Tone DarkGray
        Write-Host ''
    }

    # ---------- parse the current Windows offline installer ----------

    # The release page lists a Windows offline installer as a direct download link into
    # NetEase's CDN. We look for the first exe link whose host belongs to the NetEase CDN
    # and whose href contains '/MuMu' or '/install' or ends with '.exe'. If we also find the
    # CDN JSON resolver metadata, we enrich it; otherwise we print what the HTML gave us.
    $exeHref = $null
    $exeName = $null
    $exeSize = $null
    $exeChecksum = @()

    # Try the official resolver first (same endpoint the menu's updater uses for the exe).
    # HEAD only: the endpoint 302s straight to the CDN binary and Invoke-WebRequest
    # follows the hop itself, so the installer URI is the FINAL response URI (the
    # Location header is empty after the hop) - a GET here would buffer the whole
    # installer into memory just to print a filename.
    $resolverUrl = Resolve-DownloadUrl -Url 'https://api.mumuplayer.com/api/dl/win?channel=gw-overseas12'
    if (-not $resolverUrl) {
        Write-Debug "${functionName}: resolver gw-overseas12 did not answer (will fall back to HTML)"
    }

    if ($resolverUrl) {
        # Resolve the real filename + size + possible digest from the redirect target.
        $winBadges = Resolve-InstallerThumbprint -Url $resolverUrl -Label 'windows-exe-gw-overseas12'
        $exeHref = $resolverUrl
        $exeName = ($winBadges | Where-Object { $_ -match '^name:' }) -replace '^name:\s*',''
        $exeSize = ($winBadges | Where-Object { $_ -match '^size:' }) -replace '^size:\s*',''
        $exeChecksum = $winBadges | Where-Object { $_ -match '^sha256:' }
    }

    # If resolver didn't yield, extract from HTML.
    if (-not $exeHref) {
        $htmlLinks = [regex]::Matches($html, 'href=["''](.*?)["'']', 'IgnoreCase') |
            ForEach-Object { $_.Groups[1].Value }
        foreach ($link in $htmlLinks) {
            if ($link -notmatch '^(https?://)?(www\.)?mumuplayer\.com' -and
                $link -notmatch '^#' -and $link -notmatch '\.(css|js|png|jpg|svg|ico|woff|woff2)$' -and
                ($link -match '\.exe$' -or $link -match '/installation'))
            {
                $exeHref = $link
                break
            }
        }
        if ($exeHref) {
            # Make an absolute URL if it is relative to the page.
            if ($exeHref -notmatch '^\s*https?://') {
                # Relative links resolve against the page they came from. The cast
                # must wrap $page itself: '[System.Uri]($page).AbsoluteUri' parses
                # as '[System.Uri](($page).AbsoluteUri)', so a plain string yields
                # $null and the following .TrimEnd() dies with "cannot call a
                # method on a null-valued expression" on exactly this fallback.
                $exeHref = ([System.Uri]::new([System.Uri]$page, $exeHref)).AbsoluteUri
            }
            $exeBadges = Resolve-InstallerThumbprint -Url $exeHref -Label 'windows-exe-from-html'
            $exeName = ($exeBadges | Where-Object { $_ -match '^name:' }) -replace '^name:\s*',''
            $exeSize = ($exeBadges | Where-Object { $_ -match '^size:' }) -replace '^size:\s*',''
            $exeChecksum = $exeBadges | Where-Object { $_ -match '^sha256:' }
        }
    }

    if ($exeHref) {
        Write-MenuGroup -Title (T 'Windows offline installer (global/overseas)') -Width $width
        Write-KeyValue -Key (T 'URL') -Value $exeHref -KeyWidth 12 -Width $width
        if ($exeName) { Write-KeyValue -Key (T 'name') -Value $exeName -KeyWidth 12 -Width $width }
        if ($exeSize) { Write-KeyValue -Key (T 'size') -Value "$exeSize bytes" -KeyWidth 12 -Width $width }
        if ($exeChecksum) { Write-KeyValue -Key (T 'digest') -Value ($exeChecksum -join ' / ') -KeyWidth 12 -Width $width -ValueColor DarkGray }
        if (-not ($exeName -or $exeSize -or $exeChecksum)) {
            Write-KeyValue -Key (T 'integrity') -Value (T 'headers did not expose a digest/length for this path') -KeyWidth 12 -Width $width -ValueColor DarkGray
        }
        Write-Host ''
    } else {
        Write-ScreenNote -Text (T 'no Windows offline installer link found on the release page') -Tone Yellow
        Write-Host ''
    }

    # ---------- parse the current macOS DMG ----------

    $dmgHref = $null
    $dmgBadges = @()
    $dmgUrl = Resolve-DownloadUrl -Url 'https://api.mumuplayer.com/api/dl/mac?channel=default'
    if (-not $dmgUrl) {
        Write-Debug "${functionName}: mac resolver did not answer (will fall back to HTML)"
    }

    if ($dmgUrl) {
        $dmgBadges = Resolve-InstallerThumbprint -Url $dmgUrl -Label 'mac-dmg-default'
        $dmgHref = $dmgUrl
    } else {
        $htmlLinks = [regex]::Matches($html, 'href=["''](.*?)["'']', 'IgnoreCase') |
            ForEach-Object { $_.Groups[1].Value }
        foreach ($link in $htmlLinks) {
            if ($link -notmatch '^(https?://)?(www\.)?mumuplayer\.com' -and
                $link -notmatch '^#' -and $link -notmatch '\.(css|js|png|jpg|svg|ico|woff|woff2)$' -and
                $link -match '\.dmg$')
            {
                $dmgHref = $link
                break
            }
        }
        if ($dmgHref -and $dmgHref -notmatch '^\s*https?://') {
            # Same cast-precedence trap as the exe branch above.
            $dmgHref = ([System.Uri]::new([System.Uri]$page, $dmgHref)).AbsoluteUri
        }
        if ($dmgHref) {
            $dmgBadges = Resolve-InstallerThumbprint -Url $dmgHref -Label 'mac-dmg-from-html'
        }
    }

    if ($dmgHref) {
        Write-MenuGroup -Title (T 'macOS disk image') -Width $width
        Write-KeyValue -Key (T 'URL') -Value $dmgHref -KeyWidth 12 -Width $width
        $dmgName = ($dmgBadges | Where-Object { $_ -match '^name:' }) -replace '^name:\s*',''
        $dmgSize = ($dmgBadges | Where-Object { $_ -match '^size:' }) -replace '^size:\s*',''
        if ($dmgName) { Write-KeyValue -Key (T 'name') -Value $dmgName -KeyWidth 12 -Width $width }
        if ($dmgSize) { Write-KeyValue -Key (T 'size') -Value "$dmgSize bytes" -KeyWidth 12 -Width $width }
        $dmgChecksum = $dmgBadges | Where-Object { $_ -match '^sha256:' }
        if ($dmgChecksum) { Write-KeyValue -Key (T 'digest') -Value ($dmgChecksum -join ' / ') -KeyWidth 12 -Width $width -ValueColor DarkGray }
        if (-not ($dmgName -or $dmgSize -or $dmgChecksum)) {
            Write-KeyValue -Key (T 'integrity') -Value (T 'headers did not expose a digest/length for this path') -KeyWidth 12 -Width $width -ValueColor DarkGray
        }
        Write-Host ''
    } else {
        Write-ScreenNote -Text (T 'no macOS .dmg link found on the release page') -Tone Yellow
        Write-Host ''
    }

    # ---------- parse the current Android APK (ARM) ----------

    # The APK lives at the CDN root-level endpoint a11.gdl.easebar.com (alias of a11.gdl.netease.com).
    # We print both the alias and, when available, the canonical host.
    $apkName = 'MuMuPlayer-arm64-v8a.apk'
    # Both CDN names serve the same root-level package. Which one stalls depends on the
    # network (the easebar alias is the documented, telemetry-free one), so probe both
    # and keep whichever answers.
    $apkHosts = @(
        'https://a11.gdl.easebar.com/MuMuPlayer-arm64-v8a.apk',
        'https://a11.gdl.netease.com/MuMuPlayer-arm64-v8a.apk'
    )
    $apkUrlAlias = $apkHosts[0]
    $apkUrlCanonical = $null
    $apkBadges = @()
    foreach ($apkHost in $apkHosts) {
        $probe = @(Resolve-InstallerThumbprint -Url $apkHost -Label 'android-apk')
        if ($probe.Count -eq 1 -and $probe[0] -like 'integrity:*') { continue }
        $apkUrlAlias = $apkHost
        $apkBadges = $probe
        $apkRedirect = $probe | Where-Object { $_ -match '^redirect-to:' } | Select-Object -First 1
        if ($apkRedirect) { $apkUrlCanonical = ([string]$apkRedirect) -replace '^redirect-to:', '' }
        break
    }

    Write-MenuGroup -Title (T 'Android offline package (ARM64, root-level)') -Width $width
    Write-KeyValue -Key (T 'URL') -Value $apkUrlAlias -KeyWidth 12 -Width $width
    if ($apkUrlCanonical) { Write-KeyValue -Key (T 'canonical') -Value $apkUrlCanonical -KeyWidth 12 -Width $width -ValueColor DarkYellow }
    $apkSize = ($apkBadges | Where-Object { $_ -match '^size:' }) -replace '^size:\s*',''
    $apkNameBadge = ($apkBadges | Where-Object { $_ -match '^name:' }) -replace '^name:\s*',''
    if ($apkNameBadge) { $apkName = $apkNameBadge; Write-KeyValue -Key (T 'name') -Value $apkName -KeyWidth 12 -Width $width }
    if ($apkSize) { Write-KeyValue -Key (T 'size') -Value "$apkSize bytes" -KeyWidth 12 -Width $width }
    $apkChecksum = $apkBadges | Where-Object { $_ -match '^sha256:' }
    if ($apkChecksum) { Write-KeyValue -Key (T 'digest') -Value ($apkChecksum -join ' / ') -KeyWidth 12 -Width $width -ValueColor DarkGray }
    if (-not ($apkSize -or $apkChecksum)) {
        if ($apkNameBadge -or $apkUrlCanonical) {
            # The host answered, but only with a redirect or a name: the size and
            # digest for this path are simply not in the headers.
            Write-KeyValue -Key (T 'integrity') -Value (T 'headers did not expose a digest/length for this path') -KeyWidth 12 -Width $width -ValueColor DarkGray
        } else {
            # Neither CDN name answered: say so as plainly as the archive section does,
            # instead of leaving the bare integrity wording to imply the file was found.
            Write-ScreenNote -Text (T 'APK not reachable from here - no Content-Length or digest came back from either CDN host') -Tone Yellow
        }
    }
    Write-Host ''
    Write-KeyValue -Key (T 'note') -Value (T 'this is the standalone APK, installable on a normal Android device or inside an emulator. To install it across all running emulator instances from the menu, use [APK] (requires a pinned MuMu instance). To just download it, use the URL above.') -KeyWidth 12 -Width $width -ValueColor DarkGray
    Write-Host ''

    # ---------- historical Windows installers (CN signing archive) ----------

    # The current resolver returns the live release only, but the mainland-China offline-installer
    # signing archive exposes older builds through version-named paths. We cannot enumerate the
    # entire bucket from here (the listing is signed and the resolver ignores a version= parameter),
    # so we show the documented pattern plus the handful of recent, known-good version paths that are
    # still reachable. If you need a specific very old build, use [MU] to open the release page and
    # follow the archive link shown there.
    $archiveBase = 'https://down.mumuplayer.com'
    $archiveCandidates = @(
        'MuMuPlayer_6.0.2_gw-overseas12_all_20240220.exe',
        'MuMuPlayer_5.10.2_gw-overseas12_all_20231115.exe',
        'MuMuPlayer_5.9.2_gw-overseas12_all_20231028.exe'
    )

    Write-MenuGroup -Title (T 'Windows signing archive (offline / historical)') -Width $width
    Write-KeyValue -Key (T 'base') -Value $archiveBase -KeyWidth 12 -Width $width -ValueColor DarkYellow
    Write-KeyValue -Key (T 'note') -Value (T 'long-term archive of offline installers; individual builds are version-named (mainland China)') -KeyWidth 12 -Width $width -ValueColor DarkGray
    Write-Host ''

    # Probing the base once keeps three unreachable candidates from costing three
    # timeouts: on a network that cannot reach the archive host at all, the pattern is
    # still printed instead of stalling the screen for half a minute.
    $archiveProbe = @(Resolve-InstallerThumbprint -Url "$archiveBase/" -Label 'archive-base')
    $archiveReachable = -not ($archiveProbe.Count -eq 1 -and $archiveProbe[0] -like 'integrity:*')
    if (-not $archiveReachable) {
        Write-ScreenNote -Text (T 'archive host not reachable from here - paths below are the documented pattern') -Tone DarkGray
        Write-Host ''
    }

    foreach ($cand in $archiveCandidates) {
        $url = "$archiveBase/$cand"
        Write-Host ('  ' + $cand) -ForegroundColor White
        Write-KeyValue -Key (T 'URL') -Value $url -KeyWidth 12 -Width $width
        if (-not $archiveReachable) { Write-Host '' ; continue }
        $b = Resolve-InstallerThumbprint -Url $url -Label "archive:$cand"
        $name = ($b | Where-Object { $_ -match '^name:' }) -replace '^name:\s*',''
        $size = ($b | Where-Object { $_ -match '^size:' }) -replace '^size:\s*',''
        if ($name) { Write-KeyValue -Key (T 'name') -Value $name -KeyWidth 12 -Width $width }
        if ($size) { Write-KeyValue -Key (T 'size') -Value "$size bytes" -KeyWidth 12 -Width $width }
        $cs = $b | Where-Object { $_ -match '^sha256:' }
        if ($cs) { Write-KeyValue -Key (T 'digest') -Value ($cs -join ' / ') -KeyWidth 12 -Width $width -ValueColor DarkGray }
        if (-not ($name -or $size -or $cs)) {
            Write-ScreenNote -Text (T 'archive path not reachable from here - follow the release page link') -Tone DarkGray
        }
        Write-Host ''
    }

    Write-Host (T 'End of offline-installer listing.') -ForegroundColor Cyan
    Write-Host ''
}

function Get-WebText {
    # Bounded text fetch. Invoke-WebRequest's -TimeoutSec only bounds
    # GetResponse on Windows PowerShell 5.1: the body is read through a stream
    # whose timeout is ReadWriteTimeout (300 s by default). A page that sends a
    # few KB and then stalls therefore froze [MU] behind a "reading web
    # response" bar that Ctrl+C cannot break, because the menu-wide guard
    # swallows the keystroke. HttpClient.Timeout covers the whole exchange,
    # body included, on both hosts.
    # Returns the body as a string; throws on timeout/HTTP failure so callers
    # keep their existing retry-and-report handling.
    param(
        [Parameter(Mandatory)][string]$Uri,
        [int]$TimeoutSec = 10
    )
    $previousProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    $client = $null
    try {
        # 5.1 can still negotiate TLS 1.0 by default on some hosts.
        try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12 } catch { Write-Debug "TLS 1.2 not set: $($_.Exception.Message)" }   # DevSkim: ignore DS440001,DS440020 - PS 5.1 needs the explicit TLS 1.2 opt-in; no credential or user data involved
        # Windows PowerShell 5.1 does not load System.Net.Http on demand.
        if (-not ('System.Net.Http.HttpClient' -as [type])) { Add-Type -AssemblyName System.Net.Http -ErrorAction Stop }
        $client = New-Object System.Net.Http.HttpClient
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        $task = $client.GetStringAsync($Uri)
        if (-not $task.Wait([TimeSpan]::FromSeconds($TimeoutSec + 2))) {
            throw "timed out after ${TimeoutSec}s: $Uri"
        }
        return $task.Result
    } finally {
        if ($client) {
            try { $client.CancelPendingRequests(); $client.Dispose() } catch { Write-Debug "web client dispose failed: $($_.Exception.Message)" }
        }
        $ProgressPreference = $previousProgress
    }
}

function Show-MumuUpdateCheck {
    <#
    .SYNOPSIS
        Read-only check: does the installed MuMu emulator have a newer
        official release?
    .DESCRIPTION
        Compares the version reported by `MuMuManager.exe version` against
        the newest entry on the official release-notes page
        (https://www.mumuplayer.com/update/). Prints a verdict and the
        official link only - nothing is downloaded or installed; emulator
        upgrades are done by NetEase's own MuMu updater.
    .EXAMPLE
        [MU] from the menu
    #>
    $page = 'https://www.mumuplayer.com/update/'

    $width = Write-ScreenFrame -Title 'MuMu emulator update check (read-only)' -Context $page
    Write-KeyValue -Key 'Source' -Value $page -KeyWidth 12 -Width $width -ValueColor DarkGray

    # Installed version - same source as the startup health check and [V].
    $local = $null
    $localRaw = ''
    try {
        $verJson = & $MumuPath version 2>$null | ConvertFrom-Json
        if ($verJson.version) {
            $localRaw = [string]$verJson.version
            try { $local = [version]$localRaw } catch { $local = $null }
        }
    } catch { $local = $null }

    if ($local) {
        Write-KeyValue -Key 'Installed' -Value $localRaw -KeyWidth 12 -Width $width -ValueColor Green
    } elseif ($localRaw) {
        Write-KeyValue -Key 'Installed' -Value ((T '{0} (not parseable as a version)') -f $localRaw) -KeyWidth 12 -Width $width -ValueColor Yellow
    } else {
        Write-KeyValue -Key 'Installed' -Value 'unknown (MuMuManager.exe not reachable)' -KeyWidth 12 -Width $width -ValueColor Yellow
    }
    if ($MinVersion) {
        Write-KeyValue -Key 'Min' -Value $MinVersion -KeyWidth 12 -Width $width -ValueColor DarkGray
    }

    # Latest official version - first Vx.y.z on the release-notes page
    # (newest entry is listed first). 2 attempts mirrors Show-VersionInfo:
    # a single TLS flake must not read as "Cannot check".
    $latest = $null
    for ($mAttempt = 1; $mAttempt -le 2 -and -not $latest; $mAttempt++) {
        try {
            $html = Get-WebText -Uri $page -TimeoutSec 10
            if ($html -match '\bV(\d+\.\d+(?:\.\d+){1,2})\b') {
                try { $latest = [version]$Matches[1] } catch { $latest = $null }
            }
        } catch {
            if ($mAttempt -lt 2) { Start-Sleep -Seconds 2 }
        }
    }

    if (-not $latest) {
        Write-KeyValue -Key 'Latest' -Value 'cannot check (offline or page layout changed)' -KeyWidth 12 -Width $width -ValueColor DarkGray
        Write-KeyValue -Key 'Manual' -Value $page -KeyWidth 12 -Width $width -ValueColor Cyan
        return
    }
    Write-KeyValue -Key 'Latest' -Value $latest -KeyWidth 12 -Width $width -ValueColor Green

    if ($null -eq $local) {
        Write-KeyValue -Key 'Compare' -Value 'installed version unknown' -KeyWidth 12 -Width $width -ValueColor DarkGray
    } elseif ($local -lt $latest) {
        Write-KeyValue -Key 'Compare' -Value "$local -> $latest" -KeyWidth 12 -Width $width -ValueColor Yellow
        Write-KeyValue -Key 'Hint' -Value 'upgrade through the built-in MuMu updater (Settings -> About -> Check for updates)' -KeyWidth 12 -Width $width -ValueColor DarkGray
    } elseif ($local -gt $latest) {
        Write-KeyValue -Key 'Compare' -Value 'installed ahead of the public release' -KeyWidth 12 -Width $width -ValueColor DarkGray
        Write-KeyValue -Key 'Hint' -Value 'local/beta build, or a different release channel than the global page' -KeyWidth 12 -Width $width -ValueColor DarkGray
    } else {
        Write-KeyValue -Key (T 'Compare') -Value (T 'up to date') -KeyWidth 12 -Width $width -ValueColor Green
    }
}

function Show-VersionInfo {
    <#
    .SYNOPSIS
        Everything the menu knows about itself: script version, MuMu,
    .DESCRIPTION
        Renders every value through the shared screen kit - a framed card
        with a dim context line and aligned key/value rows - so [V] looks
        like [OI] and the other Info screens instead of a dump of
        Write-Host lines. Read-only; no network result changes the layout.
    .EXAMPLE
        [V] from the menu
    #>
    $api  = "https://api.github.com/repos/$GitHubRepo/releases/latest"

    $width = Write-ScreenFrame -Title (T 'Version info') -Context (T 'menu version | MuMu version | token status | OS')
    Write-KeyValue -Key (T 'Type') -Value (T 'menu') -KeyWidth 12 -Width $width -ValueColor DarkGray

    # Script version (defined at script scope)
    Write-KeyValue -Key (T 'Script') -Value $scriptVer -KeyWidth 12 -Width $width -ValueColor Green

    # Check for updates (2 attempts - a single TLS flake must not read as
    # "Cannot check updates"; mirrors the v1.21.9 retry hardening)
    $latest = $null
    for ($vAttempt = 1; $vAttempt -le 2 -and -not $latest; $vAttempt++) {
        try {
            # api.github.com goes through Invoke-GitHubGet (pinned-address
            # --resolve fallback): a plain HttpClient fetch follows the
            # tunnel-rewritten DNS answer and reported 'cannot check' while
            # the updater reached the API fine on the same machine.
            $latest = (Invoke-GitHubGet -Url $api -TimeoutSec 15) | ConvertFrom-Json
        } catch {
            if ($vAttempt -lt 2) { Start-Sleep -Seconds 2 }
        }
    }
    try {
        if ($latest -and $latest.tag_name) {
            $latestVer = $latest.tag_name -replace '^v',''
            if ($latestVer -ne $scriptVer) {
                Write-KeyValue -Key (T 'Remote') -Value $latestVer -KeyWidth 12 -Width $width -ValueColor Yellow
                Write-KeyValue -Key (T 'RemoteUrl') -Value "https://github.com/$GitHubRepo/releases/tag/$latestVer" -KeyWidth 12 -Width $width -ValueColor DarkGray
            } else {
                Write-KeyValue -Key (T 'Remote') -Value (T 'up to date') -KeyWidth 12 -Width $width -ValueColor Green
            }
        } elseif ($latest -and $latest.message -match 'rate limit') {
            Write-KeyValue -Key (T 'Remote') -Value (T 'rate limit exceeded - cannot check now') -KeyWidth 12 -Width $width -ValueColor Yellow
            Write-KeyValue -Key (T 'Hint') -Value (T 'token quota exhausted; add one via [K]') -KeyWidth 12 -Width $width -ValueColor DarkGray
        } else {
            Write-KeyValue -Key (T 'Remote') -Value (T 'cannot check') -KeyWidth 12 -Width $width -ValueColor DarkGray
        }
    } catch {
        Write-KeyValue -Key (T 'Remote') -Value (T 'cannot check') -KeyWidth 12 -Width $width -ValueColor DarkGray
    }

    # MuMu version
    try {
        $verJson = & $MumuPath version 2>$null | ConvertFrom-Json
        $ver = $verJson.version
        if ($ver) {
            $minVer = [version]'4.0.0.3179'
            $curVer = [version]$ver
            Write-KeyValue -Key (T 'MuMu') -Value $ver -KeyWidth 12 -Width $width -ValueColor $(if ($curVer -ge $minVer) { 'Green' } else { 'Red' })
        } else {
            Write-KeyValue -Key (T 'MuMu') -Value (T 'unknown') -KeyWidth 12 -Width $width -ValueColor Yellow
        }
    } catch {
        Write-KeyValue -Key (T 'MuMu') -Value (T 'unknown') -KeyWidth 12 -Width $width -ValueColor Yellow
    }

    # MuMu player/updater EXE versions - re-read from the installed files on
    # every [V] run (discovery + resolution cascade in Show-MumuExeVersions).
    Write-MenuGroup -Title (T 'EXE versions') -Width $width
    Show-MumuExeVersions

    Write-KeyValue -Key (T 'Update page') -Value (T 'https://www.mumuplayer.com/update') -KeyWidth 12 -Width $width -ValueColor Cyan

    # PowerShell version
    $psVer = $PSVersionTable.PSVersion
    Write-KeyValue -Key (T 'PowerShell') -Value $psVer -KeyWidth 12 -Width $width -ValueColor $(if ($psVer -ge '5.1') { 'Green' } else { 'Yellow' })

    # .NET version
    $dotnet = [System.Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
    Write-KeyValue -Key (T '.NET') -Value $dotnet -KeyWidth 12 -Width $width -ValueColor DarkGray

    # OS info: [Environment]::OSVersion reports 10.0 on every Windows 10/11,
    # and ProductName stays stale through in-place upgrades (a 26H2 machine
    # still reads "Windows 10 Pro"), so the marketing name is derived from the
    # build number (11 starts at 22000) and the feature-update label
    # (DisplayVersion, e.g. 26H2; ReleaseId on pre-2004 builds) is appended.
    $os = [System.Environment]::OSVersion.Version
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $build = $os.Build
    if ($cv -and $cv.CurrentBuild) { $build = [int]$cv.CurrentBuild }
    if ($build -ge 22000) { $osName = 'Windows 11' }
    elseif ($build -ge 10240) { $osName = 'Windows 10' }
    else { $osName = "Windows $($os.Major).$($os.Minor)" }
    $osLabel = $osName
    if ($cv) {
        $dvProp = $cv.PSObject.Properties['DisplayVersion']
        if (-not $dvProp -or -not $dvProp.Value) { $dvProp = $cv.PSObject.Properties['ReleaseId'] }
        if ($dvProp -and $dvProp.Value) { $osLabel = "$osName $($dvProp.Value)" }
    }
    Write-KeyValue -Key (T 'OS') -Value "$osLabel (Build $build)" -KeyWidth 12 -Width $width -ValueColor DarkGray

    # Architecture
    $arch = if ([Environment]::Is64BitOperatingSystem) { 'x64' } else { 'x86' }
    Write-KeyValue -Key (T 'Arch') -Value $arch -KeyWidth 12 -Width $width -ValueColor DarkGray

    # GitHub repo
    Write-KeyValue -Key (T 'Repo') -Value $GitHubRepo -KeyWidth 12 -Width $width -ValueColor DarkGray

    # Token status: read the stored token directly. The session variable
    # can be emptied by the network layer (a rejected token disables itself
    # for the session), which made this line claim 'not configured' while
    # [K] showed a stored token on the same machine.
    $vToken = $null
    if (Test-Path -LiteralPath $DpapiTokenFile -PathType Leaf) {
        try {
            $vEnc = (Get-Content -LiteralPath $DpapiTokenFile -Raw -Encoding UTF8).Trim()
            $vToken = ConvertFrom-SecureToken (ConvertTo-SecureString $vEnc)
        } catch { $vToken = $null }
    }
    if (-not $vToken -and $script:GitHubToken) { $vToken = $script:GitHubToken }
    if ($vToken) {
        $vMasked = $vToken.Substring(0, [Math]::Min(4, $vToken.Length)) + '***'
        Write-KeyValue -Key (T 'GitHub token') -Value ((T '{0} (stored)') -f $vMasked) -KeyWidth 12 -Width $width -ValueColor Green
    } else {
        Write-KeyValue -Key (T 'GitHub token') -Value (T 'not configured (add one with [K])') -KeyWidth 12 -Width $width -ValueColor Yellow
    }

    # Instances
    try {
        $info = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        $count = $info.PSObject.Properties.Count
        $running = 0
        foreach ($key in $info.PSObject.Properties.Name) {
            if ($info.$key.is_process_started) { $running++ }
        }
        Write-KeyValue -Key (T 'Instances') -Value ((T '{0} ({1} running)') -f $count, $running) -KeyWidth 12 -Width $width -ValueColor Cyan
    } catch {
        Write-KeyValue -Key (T 'Instances') -Value (T 'cannot check') -KeyWidth 12 -Width $width -ValueColor Yellow
    }

    # ADB server: same lookup as the diagnostics screen - adb.exe is not on
    # PATH on a stock MuMu install, it lives next to the manager
    # (nx_main\adb.exe, then shell\adb.exe), so a bare 'adb.exe' call here
    # always read 'not found'.
    try {
        $vAdb = Join-Path (Split-Path $MumuPath -Parent) 'adb.exe'
        if (-not (Test-Path -LiteralPath $vAdb -PathType Leaf)) { $vAdb = Join-Path (Split-Path $MumuPath -Parent) 'shell\adb.exe' }
        if (-not (Test-Path -LiteralPath $vAdb -PathType Leaf)) {
            $vSys = Get-Command adb.exe -ErrorAction SilentlyContinue
            $vAdb = if ($vSys) { $vSys.Source } else { '' }
        }
        if ($vAdb) {
            $adb = & $vAdb devices 2>$null
            $adbCount = ($adb | Select-String 'device$').Count
            Write-Host ((T 'ADB devices: {0}') -f $adbCount) -ForegroundColor Cyan
        } else {
            Write-Host (T 'ADB: not found') -ForegroundColor DarkGray
        }
    } catch {
        Write-Host (T 'ADB: not found') -ForegroundColor DarkGray
    }

    # Disk space
    try {
        $drive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction SilentlyContinue
        if ($drive) {
            $freeGB = [math]::Round($drive.FreeSpace / 1GB, 1)
            $totalGB = [math]::Round($drive.Size / 1GB, 0)
            $pct = [math]::Round(($drive.FreeSpace / $drive.Size) * 100, 0)
            $color = if ($pct -lt 10) { 'Red' } elseif ($pct -lt 25) { 'Yellow' } else { 'Green' }
            Write-Host ((T 'Disk C: {0}GB free / {1}GB ({2}%)') -f $freeGB, $totalGB, $pct) -ForegroundColor $color
        }
    } catch {
        Write-Verbose "Disk info unavailable: $($_.Exception.Message)"
    }

    # Certificate status
    $cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.FriendlyName -eq 'MuMuManager-CLI-Menu-Token' } | Select-Object -First 1
    if ($cert) {
        $daysLeft = ($cert.NotAfter - (Get-Date)).Days
        $certColor = if ($daysLeft -lt 30) { 'Yellow' } else { 'Green' }
        Write-Host ((T 'Certificate: valid ({0}, expires in {1} days)') -f $cert.Subject, $daysLeft) -ForegroundColor $certColor
    } else {
        Write-Host (T 'Certificate: not created ([CRT] to create)') -ForegroundColor DarkGray
    }

    Write-Host ''
}

function Initialize-WindowGrid {
    # Win32 geometry for [L]. Add-Type compiles once per session, so a second
    # [L] reuses the loaded type instead of paying the compiler again.
    if ('MuMuWindowGrid' -as [type]) { return }
    if (-not ('System.Windows.Forms.SystemInformation' -as [type])) {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    }
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class MuMuWindowGrid {
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hWnd, out RECT r);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    // Every visible player window: MuMu's own player process owns the Qt
    // window that carries the instance name as its title. A window that is
    // hidden (or belongs to an instance stuck in 'stopping') is skipped on
    // purpose - touching it can block the whole arrange, so the screen names
    // the instance and points at [W] instead. Handles travel as strings
    // because an IntPtr does not survive a PowerShell hashtable round-trip,
    // and the menu only ever passes them straight back here.
    public static List<string[]> Players() {
        var found = new List<string[]>();
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            if (!IsWindowVisible(h)) return true;
            var cls = new StringBuilder(256);
            GetClassName(h, cls, 256);
            if (!cls.ToString().StartsWith("Qt", StringComparison.Ordinal)) return true;
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            string name = "";
            try { name = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; } catch { }
            if (!name.Equals("MuMuNxDevice", StringComparison.OrdinalIgnoreCase)) return true;
            var title = new StringBuilder(512);
            GetWindowText(h, title, 512);
            found.Add(new string[] { h.ToString(), title.ToString(), pid.ToString() });
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static bool Place(string handle, int x, int y, int w, int h) {
        var hwnd = new IntPtr(long.Parse(handle));
        ShowWindow(hwnd, 9);   // SW_RESTORE: a minimised player ignores SetWindowPos geometry
        // SWP_NOZORDER keeps the wall from shuffling while it is being built;
        // the raise happens once, after every window has its geometry.
        return SetWindowPos(hwnd, IntPtr.Zero, x, y, w, h, 0x0040 | 0x0004);
    }

    public static bool Activate(string handle) {
        return SetForegroundWindow(new IntPtr(long.Parse(handle)));
    }

    // Outer rectangle of a window, title bar and borders included - the
    // screen space it really takes, not the client area inside it.
    public static int[] Bounds(string handle) {
        RECT r;
        if (!GetWindowRect(new IntPtr(long.Parse(handle)), out r)) return null;
        return new int[] { r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top };
    }

    // Client area size (title bar and borders excluded). Bounds minus this is
    // the chrome the MuMu config never stores, so [L] can turn a saved client
    // size back into the outer size the window really needs.
    public static int[] ClientBounds(string handle) {
        RECT r;
        if (!GetClientRect(new IntPtr(long.Parse(handle)), out r)) return null;
        return new int[] { r.Right, r.Bottom };
    }

    public static string Rect(string handle) {
        var b = Bounds(handle);
        if (b == null) return "";
        return String.Format("{0},{1} {2}x{3}", b[0], b[1], b[2], b[3]);
    }
}
'@ -ErrorAction Stop
}

function Get-InstanceWindowMap {
    # Window per running instance. The player window's title is the instance
    # name the manager reports, so a name match is the fast path; renamed or
    # duplicated titles fall back to the '-v <index>' / '--vm ...-<index>'
    # suffix on the MuMuNxDevice command line.
    param([string[]]$Indices)

    $windows = @()
    foreach ($w in [MuMuWindowGrid]::Players()) {
        $windows += [PSCustomObject]@{ Handle = [string]$w[0]; Title = [string]$w[1]; Pid = [string]$w[2] }
    }
    $map = @{}
    $left = @($windows)

    foreach ($idx in $Indices) {
        $info = & $MumuPath info -v $idx 2>$null | ConvertFrom-Json
        $name = [string]$info.name
        if (-not $name) { continue }
        $hit = @($left | Where-Object { $_.Title.Trim() -eq $name.Trim() } | Select-Object -First 1)
        if ($hit.Count -eq 1) {
            $map[[string]$idx] = $hit[0]
            $left = @($left | Where-Object { $_.Handle -ne $hit[0].Handle })
        }
    }

    if ($left.Count -eq 0) { return $map }

    $procs = @(Get-CimInstance Win32_Process -Filter "Name='MuMuNxDevice.exe'" -ErrorAction SilentlyContinue)
    foreach ($proc in $procs) {
        $cmd = [string]$proc.CommandLine
        $guess = $null
        if ($cmd -match '--vm\s+\S*-(\d+)\s*$') { $guess = $Matches[1] }
        elseif ($cmd -match '-v\s+(\d+)') { $guess = $Matches[1] }
        if (-not $guess -or $map.ContainsKey($guess)) { continue }
        $hit = @($left | Where-Object { $_.Pid -eq [string]$proc.ProcessId } | Select-Object -First 1)
        if ($hit.Count -eq 1) {
            $map[$guess] = $hit[0]
            $left = @($left | Where-Object { $_.Handle -ne $hit[0].Handle })
        }
        if ($left.Count -eq 0) { break }
    }
    return $map
}

function Show-Windows {
    $null = Write-ScreenFrame -Title (T 'Show all windows:') -Context (T 'every running instance')
    Write-ScreenStep -Text (T 'Showing every emulator window...')
    $output = & $MumuPath control -v all show_window 2>&1 | Out-String
    if ($output -match 'errcode.*0') {
        Write-ScreenNote -Text (T 'Windows shown.') -Tone Green
    } elseif ($output -match 'not running') {
        Write-ScreenNote -Text (T 'No running emulators found.') -Tone Yellow
    } else {
        Write-ToolOutput -Lines ($output -split "`r?`n")
    }
    Write-Host ''
}

function Hide-Windows {
    $null = Write-ScreenFrame -Title (T 'Hide all windows:') -Context (T 'every running instance')
    Write-ScreenStep -Text (T 'Hiding every emulator window...')
    $output = & $MumuPath control -v all hide_window 2>&1 | Out-String
    if ($output -match 'errcode.*0') {
        Write-ScreenNote -Text (T 'Windows hidden.') -Tone Green
    } elseif ($output -match 'not running') {
        Write-ScreenNote -Text (T 'No running emulators found.') -Tone Yellow
    } else {
        Write-ToolOutput -Lines ($output -split "`r?`n")
    }
    Write-Host ''
}

function Get-SavedWindowSize {
    # Client size MuMu saves for an instance (setting.player.window,
    # window_landscape or window_vertical - whichever carries a positive pair;
    # -1 means "auto" and is skipped). Returns @(width, height) or @().
    param([string]$InstanceDir)
    if (-not $InstanceDir) { return @() }
    $cfgPath = Join-Path (Join-Path $InstanceDir 'configs') 'customer_config.json'
    if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) { return @() }
    try {
        $cfg = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    } catch { return @() }
    $player = $cfg.setting.player
    if (-not $player) { return @() }
    foreach ($key in @('window', 'window_landscape', 'window_vertical')) {
        $node = $player.$key
        if (-not $node) { continue }
        $w = 0
        $h = 0
        [void][int]::TryParse([string]$node.width, [ref]$w)
        [void][int]::TryParse([string]$node.height, [ref]$h)
        if ($w -gt 0 -and $h -gt 0) { return @($w, $h) }
    }
    return @()
}

function Get-WindowBaseSize {
    # Size [L] must treat as the window's original: what MuMu itself opens the
    # instance with. MuMu stores it per instance in
    # <vms>/<instance>/configs/customer_config.json (setting.player.window,
    # window_landscape, window_vertical - whichever holds a positive pair) and
    # restores it on the next launch, so it is the only stable "original".
    # The live rectangle is NOT: a previous [L] run writes its shrunken result
    # into that same config, and adopting the live size as the base made every
    # run shrink a little further until one window came out unusable.
    # Falls back to the live frame when the config is missing or unreadable,
    # which keeps the old behaviour on foreign layouts.
    param(
        [string]$Index,
        [int[]]$Frame,
        [int[]]$Client
    )
    $frameW = 0
    $frameH = 0
    if ($Frame -and $Frame.Count -ge 4) { $frameW = [int]$Frame[2]; $frameH = [int]$Frame[3] }
    if ($frameW -le 0 -or $frameH -le 0) { return $null }

    $saved = @()
    try {
        $vmsRoot = Get-MuMuVmsRoot
        foreach ($dir in @(Get-MuMuInstanceDir -Index $Index -VmsRoot $vmsRoot)) {
            $saved = @(Get-SavedWindowSize -InstanceDir $dir)
            if ($saved.Count -eq 2) { break }
        }
    } catch { $saved = @() }

    if ($saved.Count -ne 2) {
        return [pscustomobject]@{ Width = $frameW; Height = $frameH; Source = 'window' }
    }
    # The config holds the client area; carry the live chrome (title bar and
    # borders) over so the outer size is restored, not the inner one.
    $chromeW = 0
    $chromeH = 0
    if ($Client -and $Client.Count -ge 2) {
        if ($frameW -gt [int]$Client[0]) { $chromeW = $frameW - [int]$Client[0] }
        if ($frameH -gt [int]$Client[1]) { $chromeH = $frameH - [int]$Client[1] }
    }
    return [pscustomobject]@{ Width = $saved[0] + $chromeW; Height = $saved[1] + $chromeH; Source = 'config' }
}

function Set-WindowLayout {
    $null = Write-ScreenFrame -Title 'Layout windows:' -Context 'grid of running instances'

    try {
        Initialize-WindowGrid
    } catch {
        Write-ScreenNote -Text ((T 'Win32 window helpers are unavailable: {0}') -f $_.Exception.Message) -Tone Red
        Write-Host ''
        return
    }

    $indices = @(Get-AllIndices)
    $running = @()
    foreach ($idx in $indices) {
        $info = & $MumuPath info -v $idx 2>$null | ConvertFrom-Json
        if ($info.is_process_started) { $running += [string]$idx }
    }
    if ($running.Count -eq 0) {
        Write-ScreenNote -Text (T 'No running emulators found.') -Tone Yellow
        Write-Host ''
        return
    }

    # Per-row count decides the whole grid: n=3 gives the familiar 3x2 wall on
    # six players, n=2 gives 2x3. 'a' keeps MuMu's own layout_window.
    $cols = 3
    while ($true) {
        $answer = (Read-Host "  Windows per row (2-6, Enter = $cols, a = MuMu auto-arrange)").Trim()
        if (-not $answer) { break }
        if ($answer -eq 'a') {
            Write-ScreenStep -Text 'Arranging every emulator window (MuMu layout)...'
            $output = & $MumuPath control -v all layout_window 2>&1 | Out-String
            if ($output -match 'height') {
                Write-ScreenNote -Text 'Windows arranged.' -Tone Green
            } elseif ($output -match 'not running') {
                Write-ScreenNote -Text (T 'No running emulators found.') -Tone Yellow
            } else {
                Write-ToolOutput -Lines ($output -split "`r?`n")
            }
            Write-Host ''
            return
        }
        if ($answer -match '^\d+$' -and [int]$answer -ge 2 -and [int]$answer -le 6) { $cols = [int]$answer; break }
        Write-ScreenNote -Text 'Enter a number from 2 to 6, or a for the built-in auto-arrange.' -Tone Yellow
    }

    $map = Get-InstanceWindowMap -Indices $running
    $windows = @()
    $missing = @()
    $restored = 0
    foreach ($idx in $running) {
        $win = $map[[string]$idx]
        if (-not $win) { $missing += $idx; continue }
        $rect = [MuMuWindowGrid]::Bounds($win.Handle)
        if (-not $rect -or $rect[2] -le 0 -or $rect[3] -le 0) { $missing += $idx; continue }
        # Base on the size MuMu opens the instance with, not on the live
        # rectangle: the rectangle may already be a previous [L]'s shrunken
        # result, and adopting it as the new original made the grid ratchet
        # down until a window became unusable.
        $base = Get-WindowBaseSize -Index $idx -Frame $rect -Client ([MuMuWindowGrid]::ClientBounds($win.Handle))
        if (-not $base) { $missing += $idx; continue }
        if (([int]$base.Width -ne [int]$rect[2]) -or ([int]$base.Height -ne [int]$rect[3])) { $restored++ }
        $windows += [PSCustomObject]@{
            Index  = $idx
            Handle = $win.Handle
            Title  = $win.Title
            Width  = [int]$base.Width
            Height = [int]$base.Height
        }
    }

    if ($windows.Count -eq 0) {
        Write-ScreenNote -Text 'No emulator window could be measured - use [W] Show all windows and try again.' -Tone Yellow
        Write-Host ''
        return
    }

    $count = $windows.Count
    if ($cols -gt $count) { $cols = $count }
    $rows = [int][Math]::Ceiling($count / $cols)
    $margin = 10
    $gap = 10
    $area = [System.Windows.Forms.SystemInformation]::WorkingArea

    # One scale for the whole grid, computed from the largest original window:
    # min(1, width fit, height fit). The 1 is what keeps small windows small -
    # a grid never enlarges anything, it only shrinks what does not fit.
    $maxW = 0
    $maxH = 0
    foreach ($win in $windows) {
        if ($win.Width -gt $maxW) { $maxW = $win.Width }
        if ($win.Height -gt $maxH) { $maxH = $win.Height }
    }
    $fitW = ($area.Width - (2 * $margin) - (($cols - 1) * $gap)) / ($cols * $maxW)
    $fitH = ($area.Height - (2 * $margin) - (($rows - 1) * $gap)) / ($rows * $maxH)
    $scale = [Math]::Min(1.0, [Math]::Min($fitW, $fitH))

    # The cell is the scaled size of the largest window; every window is
    # scaled by the same factor, so its own aspect ratio survives even when the
    # players are not all the same size.
    $cellW = [int][Math]::Floor($maxW * $scale)
    $cellH = [int][Math]::Floor($maxH * $scale)
    $percent = [int][Math]::Round($scale * 100)
    if ($restored -gt 0) {
        Write-ScreenStep -Text ("Restoring {0} window(s) to the size MuMu opens them with..." -f $restored)
    }
    if ($scale -lt 1) {
        Write-ScreenStep -Text ("Shrinking to {0}% ({1}x{2} -> {3}x{4}), {5} x {6} grid, {7} px margin, {8} px gap..." -f $percent, $maxW, $maxH, $cellW, $cellH, $cols, $rows, $margin, $gap)
    } else {
        Write-ScreenStep -Text ("Original size {0}x{1} fits - arranging without resizing, {2} x {3} grid, {4} px margin, {5} px gap..." -f $maxW, $maxH, $cols, $rows, $margin, $gap)
    }

    $placed = 0
    $position = 0
    $lastHandle = $null
    foreach ($win in $windows) {
        $col = $position % $cols
        $row = [int][Math]::Floor($position / $cols)
        $x = $area.X + $margin + ($col * ($cellW + $gap))
        $y = $area.Y + $margin + ($row * ($cellH + $gap))
        $w = [int][Math]::Floor($win.Width * $scale)
        $h = [int][Math]::Floor($win.Height * $scale)

        if ([MuMuWindowGrid]::Place($win.Handle, $x, $y, $w, $h)) {
            $placed++
            $lastHandle = $win.Handle
            Write-Host ((T '  [{0}] {1} -> {2},{3} {4}x{5}') -f $win.Index, $win.Title, $x, $y, $w, $h) -ForegroundColor DarkGray
        } else {
            Write-ScreenNote -Text ((T '[{0}] {1} - the window refused the new geometry') -f $win.Index, $win.Title) -Tone Red
        }
        $position++
        Start-Sleep -Milliseconds 150
    }

    # One raise for the whole wall, after the geometry is in place: the players
    # come to the front but stay ordinary windows, so other programs can cover
    # them again immediately.
    if ($placed -gt 0) {
        $null = & $MumuPath control -v all show_window 2>&1
        if ($lastHandle) { $null = [MuMuWindowGrid]::Activate($lastHandle) }
    }

    if ($placed -gt 0) {
        $sizeText = if ($scale -lt 1) { "${cellW}x${cellH} ($percent% of the original)" } else { "${cellW}x${cellH} (unresized)" }
        Write-ScreenNote -Text ((T 'Arranged {0} window(s) in a {1} x {2} grid, {3}.') -f $placed, $cols, $rows, $sizeText) -Tone Green
    }
    if ($missing.Count -gt 0) {
        Write-ScreenNote -Text ((T 'No player window for instance(s) {0} - use [W] to show every window.') -f ($missing -join ', ')) -Tone Yellow
    }
    Write-Host ''
}

function Save-Screenshot {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''

    # Get ADB port for this instance
    $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
    if (-not $info.is_process_started) {
        Write-Host 'Emulator is not running!' -ForegroundColor Red
        return
    }

    $adbPort = $info.adb_port
    if (-not $adbPort) {
        Write-Host 'Cannot get ADB port' -ForegroundColor Red
        return
    }

    # Create screenshots directory
    $screenshotsDir = Join-Path $ScriptDir 'screenshots'
    if (-not (Test-Path $screenshotsDir)) {
        New-Item -ItemType Directory -Path $screenshotsDir | Out-Null
    }

    # Generate filename with timestamp
    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $filename = "screenshot_${index}_${timestamp}.png"
    $destPath = Join-Path $screenshotsDir $filename
    $remotePath = '/sdcard/screenshot.png'

    Write-Host "Taking screenshot of instance $index..." -ForegroundColor Cyan

    # Take screenshot via ADB
    & $MumuPath adb --vmindex $index --cmd "shell screencap -p $remotePath" 2>&1 | Out-Null

    # Pull file from emulator
    & $MumuPath adb --vmindex $index --cmd "pull $remotePath $destPath" 2>&1 | Out-Null

    # Cleanup remote file
    & $MumuPath adb --vmindex $index --cmd "shell rm $remotePath" 2>&1 | Out-Null

    if (Test-Path $destPath) {
        $size = (Get-Item $destPath).Length / 1KB
        Write-Host "Screenshot saved: $destPath" -ForegroundColor Green
        Write-Host "Size: $([math]::Round($size, 1)) KB" -ForegroundColor DarkGray
    } else {
        Write-Host 'Failed to save screenshot' -ForegroundColor Red
    }
}

function Invoke-ADBCommand {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    if (-not (Confirm-AdbConsent)) { return }
    $null = Write-ScreenFrame -Title 'ADB shell:' -Context "instance $index | one command"
    $cmd = (Read-Host 'Enter ADB command').Trim()
    if (-not $cmd) {
        Write-ScreenNote -Text (T 'Cancelled - no command given.') -Tone Yellow
        Write-Host ''
        return
    }

    Write-ScreenStep -Text "Running: $cmd"
    Write-Host ''
    Invoke-Mumu adb --vmindex $index --cmd "shell $cmd"
    Write-Host ''
}

function ADB-FileTransfer {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    if (-not (Confirm-AdbConsent)) { return }
    $width = Write-ScreenFrame -Title 'ADB file transfer:' -Context "instance $index"
    Write-MenuGroup -Title 'Mode' -Width $width
    Write-ScreenChoices -Items @(
        '[1] Push file TO emulator'
        '[2] Pull file FROM emulator'
        '[3] List files on emulator'
    )
    Write-Host ''
    $mode = Read-Host 'Select (1/2/3)'

    if ($mode -eq '1') {
        # Push
        $localPath = (Read-Host 'Local file path').Trim().Trim('"')
        if (-not $localPath -or -not (Test-Path -LiteralPath $localPath)) {
            Write-Host (T 'File not found.') -ForegroundColor Red
            return
        }
        $remotePath = (Read-Host 'Remote path on emulator (e.g. /sdcard/Download/)').Trim()
        if (-not $remotePath) { $remotePath = '/sdcard/Download/' }
        $size = '{0:N1} KB' -f ((Get-Item -LiteralPath $localPath).Length / 1KB)
        Write-ScreenStep -Text ((T 'Pushing {0} ({1}) to {2}...') -f (Split-Path $localPath -Leaf), $size, $remotePath)
        $result = & $MumuPath adb --vmindex $index --cmd "push \"$localPath\" $remotePath" 2>&1 | Out-String
        if ($result -match 'pushed|bytes') {
            Write-ScreenNote -Text (T 'File pushed.') -Tone Green
        } else {
            Write-ScreenNote -Text ((T 'Push failed: {0}') -f $result.Trim()) -Tone Yellow
        }
    } elseif ($mode -eq '2') {
        # Pull
        $remotePath = (Read-Host 'Remote file path (e.g. /sdcard/Download/file.txt)').Trim()
        if (-not $remotePath) { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
        $localDir = (Read-Host 'Local save directory (Enter=current)').Trim().Trim('"')
        if (-not $localDir) { $localDir = $PWD.Path }
        if (-not (Test-Path -LiteralPath $localDir)) {
            New-Item -ItemType Directory -Path $localDir -Force | Out-Null
        }
        Write-ScreenStep -Text ((T 'Pulling {0}...') -f $remotePath)
        $result = & $MumuPath adb --vmindex $index --cmd "pull $remotePath \"$localDir\"" 2>&1 | Out-String
        if ($result -match 'pulled|bytes') {
            Write-ScreenNote -Text ((T 'Saved to: {0}') -f $localDir) -Tone Green
        } else {
            Write-ScreenNote -Text ((T 'Pull failed: {0}') -f $result.Trim()) -Tone Yellow
        }
    } elseif ($mode -eq '3') {
        # List
        $path = (Read-Host 'Path to list (Enter=/sdcard/)').Trim()
        if (-not $path) { $path = '/sdcard/' }
        Write-ScreenStep -Text ((T 'Listing {0}...') -f $path)
        Write-Host ''
        $result = & $MumuPath adb --vmindex $index --cmd "shell ls -la $path" 2>&1
        foreach ($line in @($result)) { Write-Host "  $line" -ForegroundColor White }
    }
}

function ADB-ScreenCapture {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    if (-not (Confirm-AdbConsent)) { return }
    $width = Write-ScreenFrame -Title 'ADB screen capture:' -Context "instance $index"
    Write-MenuGroup -Title 'Mode' -Width $width
    Write-ScreenChoices -Items @(
        '[1] Take screenshot'
        '[2] Record screen (max 180s)'
    )
    Write-Host ''
    $mode = Read-Host 'Select (1/2)'

    if ($mode -eq '1') {
        # Screenshot
        $remotePath = '/sdcard/screenshot.png'
        $localDir = (Read-Host 'Save to directory (Enter=current)').Trim().Trim('"')
        if (-not $localDir) { $localDir = $PWD.Path }
        Write-ScreenStep -Text (T 'Taking screenshot...')
        & $MumuPath adb --vmindex $index --cmd "shell screencap -p $remotePath" 2>&1 | Out-Null
        $result = & $MumuPath adb --vmindex $index --cmd "pull $remotePath \"$localDir\screenshot_$($index).png\"" 2>&1 | Out-String
        & $MumuPath adb --vmindex $index --cmd "shell rm $remotePath" 2>&1 | Out-Null
        if ($result -match 'pulled|bytes') {
            $file = Join-Path $localDir "screenshot_$($index).png"
            $size = '{0:N1} KB' -f ((Get-Item -LiteralPath $file).Length / 1KB)
            Write-ScreenNote -Text ((T 'Saved: {0} ({1})') -f $file, $size) -Tone Green
        } else {
            Write-ScreenNote -Text ((T 'Failed: {0}') -f $result.Trim()) -Tone Red
        }
    } elseif ($mode -eq '2') {
        # Screen record
        $duration = (Read-Host 'Duration in seconds (max 180, Enter=30)').Trim()
        if (-not $duration -or -not ($duration -match '^\d+$')) { $duration = 30 }
        $duration = [Math]::Min([int]$duration, 180)
        $remotePath = '/sdcard/recording.mp4'
        $localDir = (Read-Host 'Save to directory (Enter=current)').Trim().Trim('"')
        if (-not $localDir) { $localDir = $PWD.Path }
        Write-ScreenStep -Text ((T 'Recording screen for {0}s... (Ctrl+C to stop early)') -f $duration)
        try {
            & $MumuPath adb --vmindex $index --cmd "shell screenrecord --time-limit $duration $remotePath" 2>&1 | Out-Null
        } catch { Write-Debug "Recording interrupted: $($_.Exception.Message)" }
        $result = & $MumuPath adb --vmindex $index --cmd "pull $remotePath \"$localDir\ recording_$($index).mp4\"" 2>&1 | Out-String
        & $MumuPath adb --vmindex $index --cmd "shell rm $remotePath" 2>&1 | Out-Null
        if ($result -match 'pulled|bytes') {
            $file = Join-Path $localDir "recording_$($index).mp4"
            $size = '{0:N1} KB' -f ((Get-Item -LiteralPath $file).Length / 1KB)
            Write-ScreenNote -Text ((T 'Saved: {0} ({1})') -f $file, $size) -Tone Green
        } else {
            Write-ScreenNote -Text ((T 'Failed: {0}') -f $result.Trim()) -Tone Red
        }
    }
}

function ADB-InteractiveShell {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    if (-not (Confirm-AdbConsent)) { return }
    $null = Write-ScreenFrame -Title 'ADB interactive shell:' -Context "instance $index"
    Write-ScreenNote -Text 'Type commands directly - "exit" returns to the menu.' -Tone DarkGray
    Write-Host ''
    while ($true) {
        $cmd = (Read-Host 'adb>').Trim()
        if (-not $cmd -or $cmd -eq 'exit' -or $cmd -eq 'quit') { break }
        $result = & $MumuPath adb --vmindex $index --cmd "shell $cmd" 2>&1
        foreach ($line in @($result)) { Write-Host "  $line" -ForegroundColor White }
    }
    Write-ScreenNote -Text (T 'Shell closed.') -Tone DarkGray
    Write-Host ''
}

# Shared reader for the consent prompts: the answer is acknowledged with OK,
# yes or y in any case. The gate used to compare against a literal 'OK', so a
# natural 'yes' silently cancelled the option instead of accepting it.
function Test-ConsentAnswer {
    param([string]$Answer)
    return (@('ok', 'yes', 'y') -contains ($Answer.Trim().ToLowerInvariant()))
}

# Consent gate for identifier/model spoofing options: shown once per
# session, requires explicit acknowledgement. Documents intended use
# (privacy/testing on the user's own instances) and rejects otherwise.
$script:SpoofConsentAccepted = $false
function Confirm-SpoofConsent {
    if ($script:SpoofConsentAccepted) { return $true }
    Write-Host ''
    Write-Host (T '  === Identifier spoofing - confirmation required ===') -ForegroundColor Yellow
    Write-Host (T '  These options change device identity values (model, IMEI,') -ForegroundColor White
    Write-Host (T '  Android ID, MAC) of YOUR OWN local emulator instances for') -ForegroundColor White
    Write-Host (T '  privacy protection and application testing only.') -ForegroundColor White
    Write-Host (T '  Do not use them to impersonate devices you do not own or') -ForegroundColor White
    Write-Host (T '  for any unlawful purpose.') -ForegroundColor White
    $ans = Read-Host '  Type OK or yes to continue (anything else cancels)'
    if (Test-ConsentAnswer $ans) {
        $script:SpoofConsentAccepted = $true
        return $true
    }
    Write-Host (T '  Cancelled (consent not given).') -ForegroundColor Yellow
    return $false
}

# Consent gate for the arbitrary ADB shell option: shown once per session.
# Documents that commands run inside the user's OWN emulator Android VM
# (each instance is an isolated device) and requires explicit acknowledgement.
$script:AdbConsentAccepted = $false
function Confirm-AdbConsent {
    if ($script:AdbConsentAccepted) { return $true }
    Write-Host ''
    Write-Host (T '  === Arbitrary ADB shell - confirmation required ===') -ForegroundColor Yellow
    Write-Host (T '  Commands are executed inside YOUR OWN local emulator VM') -ForegroundColor White
    Write-Host (T '  (isolated Android device). They cannot affect the host OS.') -ForegroundColor White
    Write-Host (T '  Destructive shell commands may erase data inside that VM.') -ForegroundColor White
    $ans = Read-Host '  Type OK or yes to continue (anything else cancels)'
    if (Test-ConsentAnswer $ans) {
        $script:AdbConsentAccepted = $true
        return $true
    }
    Write-Host (T '  Cancelled (consent not given).') -ForegroundColor Yellow
    return $false
}

function Set-DeviceModel {
    if (-not (Confirm-SpoofConsent)) { return }
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    # Atomic backup of simulation/config state before spoofing changes.
    # (Aliases: Backup-SimulationState, Backup-SimState, Backup-SpoofConfig)
    $null = Backup-SpoofState -Index $index -Reason 'Set-DeviceModel' -Quiet
    Write-Host ''

    try {
        $info = & $MumuPath setting -v $index -k phone_brand -k phone_model -k phone_miit 2>$null | ConvertFrom-Json
        Write-Host 'Current device model:' -ForegroundColor DarkGray
        Write-Host ((T '  Brand: {0}') -f $info.phone_brand) -ForegroundColor White
        Write-Host ((T '  Model: {0}') -f $info.phone_model) -ForegroundColor White
        Write-Host ((T '  Code:  {0}') -f $info.phone_miit) -ForegroundColor White
        Write-Host ''
    } catch {
        Write-Warning "Current model read failed: $($_.Exception.Message)"
    }

    # Default (MuMu) first: undoes any spoofed retail model and restores the
    # factory identity (verified live: brand/model MuMu, code DCO-AL00; empty
    # values do NOT reset - they leave blank build props). Pick it to undo a
    # Samsung/Pixel spoof without the MuMuManager CLI.
    $presets = @(
        @{ Brand = 'MuMu';    Model = 'MuMu';                Code = 'DCO-AL00' },
        @{ Brand = 'Samsung'; Model = 'Galaxy S23 Ultra';  Code = 'SM-S918B' },
        @{ Brand = 'Samsung'; Model = 'Galaxy A54';        Code = 'SM-A546E' },
        @{ Brand = 'Google';  Model = 'Pixel 8 Pro';       Code = 'G1MNW' },
        @{ Brand = 'Google';  Model = 'Pixel 7a';          Code = 'GWKK3' },
        @{ Brand = 'Xiaomi';  Model = 'Xiaomi 14';         Code = '23127PN0CG' },
        @{ Brand = 'Xiaomi';  Model = 'Redmi Note 13 Pro'; Code = '2312DRA50G' },
        @{ Brand = 'OnePlus'; Model = 'OnePlus 12';        Code = 'CPH2573' },
        @{ Brand = 'Oppo';    Model = 'Find X7';           Code = 'PHY110' },
        @{ Brand = 'Vivo';    Model = 'V30 Pro';           Code = 'V2319A' },
        @{ Brand = 'Huawei';  Model = 'P60 Pro';           Code = 'MNA-LX9' },
        @{ Brand = 'Honor';   Model = 'Magic 6 Pro';       Code = 'BVL-AN10' },
        @{ Brand = 'Asus';    Model = 'ROG Phone 8';       Code = 'AI2401' }
    )

    Write-Host 'Device presets:' -ForegroundColor Cyan
    for ($i = 0; $i -lt $presets.Count; $i++) {
        $suffix = if ($i -eq 0) { '  <- Default (MuMu): undo spoof / Play certification fix' } else { '' }
        Write-Host ("  [{0,2}] {1} {2} ({3}){4}" -f ($i + 1), $presets[$i].Brand, $presets[$i].Model, $presets[$i].Code, $suffix) -ForegroundColor White
    }
    Write-Host '  [ C] Custom brand / model' -ForegroundColor White
    Write-Host '  [ 0] Cancel' -ForegroundColor Yellow

    $choice = Read-Host 'Select device'

    if ($choice -eq '0') {
        Write-Host 'Cancelled.' -ForegroundColor Yellow
        return
    }

    if ($choice -eq 'c' -or $choice -eq 'C') {
        $brand = Read-Host 'Brand (e.g. Samsung)'
        $model = Read-Host 'Model name (e.g. Galaxy A54)'
        $code  = Read-Host 'Model code (e.g. SM-A546E)'
        if (-not $brand -or -not $model) {
            Write-Host 'Cancelled.' -ForegroundColor Yellow
            continue
        }
        if (-not $code) { $code = $model }
    } elseif ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $presets.Count) {
        $p = $presets[[int]$choice - 1]
        $brand = $p.Brand
        $model = $p.Model
        $code  = $p.Code
    } else {
        Write-Host 'Invalid option!' -ForegroundColor Red
        return
    }

    $isDefaultDevice = ($brand -eq 'MuMu' -and $model -eq 'MuMu' -and $code -eq 'DCO-AL00')
    $display = if ($model -like "$brand*") { $model } else { "$brand $model" }
    if ($isDefaultDevice) { $display = 'Default (MuMu)' }

    Write-Host ''
    Write-Host ((T 'Setting device to {0} ({1})...') -f $display, $code) -ForegroundColor Cyan
    try {
        & $MumuPath setting -v $index -k phone_brand -val $brand -k phone_model -val $model -k phone_miit -val $code 2>&1 | Out-Null
        Write-Host ((T 'Device model set to {0}!') -f $display) -ForegroundColor Green
        try {
            $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
            if ($info.is_android_started) {
                $escaped = $display -replace ' ', '\ '
                & $MumuPath adb --vmindex $index --cmd "shell settings put global device_name $escaped" 2>&1 | Out-Null
                Write-Host 'Device name updated live.' -ForegroundColor DarkGray
            }
        } catch {
            Write-Warning "Live device name update failed: $($_.Exception.Message)"
        }
        Write-Host 'Restart the emulator to fully apply build properties.' -ForegroundColor Yellow
        if ($isDefaultDevice) {
            Write-Host 'Default (MuMu) restored. For the Play certification banner:' -ForegroundColor DarkGray
            Write-Host '  restart fully, reinstall the Google suite with the Google' -ForegroundColor DarkGray
            Write-Host '  Installer, sign in again. See menu [PC].' -ForegroundColor DarkGray
        }
    } catch {
        Write-Host ((T 'Failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
    }
}

# --- Play Protect certification check --------------------------------------
# Explains the "device is not certified" / "Проблема с сертификацией
# устройства не устранена" banner in Google Play: reads the running
# instance's build identity and Google package state over ADB and prints
# the fix steps. Read-only; prints no account names or identifiers.
# (Markers keep the test honest: this function must stay read-only.)

function Get-PlayCertificationInfo {
    # Pure parser for the check output (props dump + package list + the
    # calendar date inside the guest). Split out so the heuristics are
    # unit-testable without a running instance.
    param(
        [AllowEmptyString()][string]$Props = '',
        [AllowEmptyString()][string]$Packages = '',
        [AllowEmptyString()][string]$GuestDate = ''
    )
    $get = {
        param([string]$p)
        if ($Props -match ("\[" + [regex]::Escape($p) + "\]:\s*\[(.*?)\]")) { return $Matches[1] }
        return ''
    }
    $brand = & $get 'ro.product.brand'
    $model = & $get 'ro.product.model'
    $fingerprint = & $get 'ro.build.fingerprint'
    $buildId = & $get 'ro.build.id'
    $buildType = & $get 'ro.build.type'
    $tags = & $get 'ro.build.tags'
    $securityPatch = & $get 'ro.build.version.security_patch'
    $release = & $get 'ro.build.version.release'

    $gms = ($Packages -match 'package:com\.google\.android\.gsf' -and $Packages -match 'package:com\.google\.android\.gms' -and $Packages -match 'package:com\.android\.vending')
    # A spoofed brand/model wrapped around the emulator's own build image:
    # the fingerprint still names the MuMu image, not a retail Samsung/
    # Google/REDMI build, so Play Protect cannot match it to a certified
    # device. (V417IR is the MuMu Android 15 image id.)
    $mumuImage = ($buildId -match '^V\d' -or $fingerprint -match '/V\d')
    $spoofedModel = ($mumuImage -and ($brand -match '^(?i:samsung|google|xiaomi|redmi|huawei|honor|oneplus|oppo|vivo|asus)$'))
    $dateBad = $false
    if ($GuestDate -match '^(\d{4})-(\d{2})-(\d{2})') {
        $guest = $null
        try { $guest = [datetime]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3]) } catch { $guest = $null }
        if ($guest) {
            $gap = [Math]::Abs(($guest - (Get-Date)).TotalDays)
            $dateBad = ($gap -gt 2)
        }
    }
    return [pscustomobject]@{
        Brand          = $brand
        Model          = $model
        Fingerprint    = $fingerprint
        BuildId        = $buildId
        BuildType      = $buildType
        Tags           = $tags
        SecurityPatch  = $securityPatch
        Release        = $release
        GooglePackages = [bool]$gms
        MumuImage      = [bool]$mumuImage
        SpoofedModel   = [bool]$spoofedModel
        TestKeys       = ($tags -match 'test-keys')
        DateBad        = [bool]$dateBad
    }
}

function Show-PlayCertificationCheck {
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    Write-Host ''
    Write-Host ((T 'Checking Play certification state on instance {0}...') -f $index) -ForegroundColor Cyan

    $props = ''
    $packages = ''
    $guestDate = ''
    $checkJob = Start-Job -ScriptBlock {
        param($mp, $idx)
        $p = & $mp adb --vmindex $idx --cmd 'shell getprop' 2>$null | Out-String
        $k = & $mp adb --vmindex $idx --cmd 'shell pm list packages' 2>$null | Out-String
        $d = & $mp adb --vmindex $idx --cmd 'shell date +%Y-%m-%d' 2>$null | Out-String
        [pscustomobject]@{ Props = $p; Packages = $k; Date = $d }
    } -ArgumentList $MumuPath, $index
    if (Wait-Job $checkJob -Timeout 30) {
        $res = Receive-Job $checkJob
        $props = [string]$res.Props; $packages = [string]$res.Packages; $guestDate = [string]$res.Date
    } else {
        Write-Host (T '  ADB not ready - start the instance and try again.') -ForegroundColor Yellow
        Remove-Job $checkJob -Force -ErrorAction SilentlyContinue
        return
    }
    Remove-Job $checkJob -Force -ErrorAction SilentlyContinue

    $info = Get-PlayCertificationInfo -Props $props -Packages $packages -GuestDate $guestDate
    Write-Host ''
    Write-Host (T '  PLAY CERTIFICATION CHECK') -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * 40)) -ForegroundColor DarkGray
    Write-Host ((T '    Brand / model : {0} / {1}') -f $info.Brand, $info.Model) -ForegroundColor White
    Write-Host ((T '    Android       : {0}') -f $info.Release) -ForegroundColor White
    Write-Host ((T '    Build ID      : {0}') -f $info.BuildId) -ForegroundColor White
    Write-Host ((T '    Fingerprint   : {0}') -f $info.Fingerprint) -ForegroundColor White
    Write-Host ((T '    Build type    : {0} / tags {1}') -f $info.BuildType, $info.Tags) -ForegroundColor White
    Write-Host ((T '    Security patch: {0}') -f $info.SecurityPatch) -ForegroundColor White
    Write-Host ((T '    Google packages (GSF+GMS+Store): {0}') -f $(if ($info.GooglePackages) { 'yes' } else { 'MISSING' })) -ForegroundColor $(if ($info.GooglePackages) { 'Green' } else { 'Red' })
    Write-Host ((T '    Guest date    : {0}') -f $guestDate.Trim()) -ForegroundColor $(if ($info.DateBad) { 'Red' } else { 'White' })

    Write-Host ''
    Write-Host (T '  What Google Play checks: the build fingerprint must match a') -ForegroundColor White
    Write-Host (T '  CERTIFIED retail build in Google database. An emulator image') -ForegroundColor White
    Write-Host (T '  (MuMu build V...) never matches, and a spoofed phone model on') -ForegroundColor White
    Write-Host (T '  top of it (Samsung SM-..., Pixel, Redmi...) mismatches even more.') -ForegroundColor White
    $problems = 0
    if (-not $info.GooglePackages) {
        $problems++
        Write-Host ''
        Write-Host (T '  [1] Google apps are NOT fully installed.') -ForegroundColor Yellow
        Write-Host (T '      Open the in-emulator Google Installer, install the three') -ForegroundColor White
        Write-Host (T '      packages in order (framework, services, store), restart') -ForegroundColor White
        Write-Host (T '      the instance fully, then sign in again.') -ForegroundColor White
    }
    if ($info.SpoofedModel) {
        $problems++
        Write-Host ''
        Write-Host (T '  [2] The device model is spoofed on the MuMu build image.') -ForegroundColor Yellow
        Write-Host (T '      MuMu official fix for this banner: in the emulator') -ForegroundColor White
        Write-Host (T '      Settings Center > Properties set the device model to') -ForegroundColor White
        Write-Host (T '      DEFAULT (avoid Redmi/Huawei/Honor spoofs), save, restart') -ForegroundColor White
        Write-Host (T '      the instance, then reinstall the Google suite with the') -ForegroundColor White
        Write-Host (T '      Google Installer and sign in again. To undo the spoof') -ForegroundColor White
        Write-Host (T '      from this menu, open [DM] and pick preset [1] Default') -ForegroundColor White
        Write-Host (T '      (MuMu) - it writes MuMu/MuMu/DCO-AL00, no CLI needed.') -ForegroundColor White
    }
    if ($info.TestKeys) {
        $problems++
        Write-Host ''
        Write-Host (T '  [3] The build is signed with test keys - Google never') -ForegroundColor Yellow
        Write-Host (T '      certifies test-key builds. A system update inside the') -ForegroundColor White
        Write-Host (T '      emulator cannot change that.') -ForegroundColor White
    }
    if ($info.DateBad) {
        $problems++
        Write-Host ''
        Write-Host (T '  [4] The guest date is off by more than 2 days. Fix the date') -ForegroundColor Yellow
        Write-Host (T '      and time in the emulator, then reopen Google Play.') -ForegroundColor White
    }
    if ($problems -eq 0 -and $info.MumuImage) {
        Write-Host ''
        Write-Host (T '  The build image is the MuMu image, which Google never certifies.') -ForegroundColor Yellow
        Write-Host (T '  If Play still shows the banner after the model is Default, use') -ForegroundColor White
        Write-Host (T '  the Google Installer (uninstall + reinstall the Google suite),') -ForegroundColor White
        Write-Host (T '  restart the instance fully, and sign in again. If the banner') -ForegroundColor White
        Write-Host (T '  persists, register this instance GSF id once at') -ForegroundColor White
        Write-Host (T '  https://www.google.com/android/uncertified/ (needs the Device') -ForegroundColor White
        Write-Host (T '  ID app inside the emulator) and wait 1-2 hours.') -ForegroundColor White
    }
    if ($problems -eq 0 -and -not $info.MumuImage) {
        Write-Host ''
        Write-Host (T '  No structural problem found. Force-stop Google Play, clear') -ForegroundColor Green
        Write-Host (T '  its cache, reopen it, and tap "Fix device issue" if shown.') -ForegroundColor White
        Write-Host (T '  Still red? Clear data of Play Services too (Settings > Apps),') -ForegroundColor White
        Write-Host (T '  reopen Play, and wait a few minutes.') -ForegroundColor White
    }
    Write-Host ''
    Write-Host (T '  Note: "check for system updates" inside an emulator cannot certify') -ForegroundColor DarkGray
    Write-Host (T '  this build - Google certification is per build image, not per update.') -ForegroundColor DarkGray
}

function Show-SimCheck {
    $index = Get-InstanceIndex 'Select instance to check'
    if (-not $index) { return }
    Write-Host ''
    Write-Host ((T 'Checking SIM properties on instance {0}...') -f $index) -ForegroundColor Cyan

    # Get all properties with timeout
    $props = ''
    try {
        $checkJob = Start-Job -ScriptBlock {
            param($mp, $idx)
            & $mp adb --vmindex $idx --cmd 'shell getprop' 2>$null | Out-String
        } -ArgumentList $MumuPath, $index
        if (Wait-Job $checkJob -Timeout 10) {
            $props = Receive-Job $checkJob
        } else {
            Write-Host (T '  ADB not ready — cannot check properties.') -ForegroundColor Yellow
            Remove-Job $checkJob -Force -ErrorAction SilentlyContinue
            return
        }
        Remove-Job $checkJob -Force -ErrorAction SilentlyContinue
    } catch {
        Write-Host ((T '  Error: {0}') -f $_.Exception.Message) -ForegroundColor Red
        return
    }

    if (-not $props) {
        Write-Host (T '  No properties returned.') -ForegroundColor Yellow
        return
    }

    # Define property groups
    $groups = @(
        @{ Title = 'SIM Operator (gsm.sim.*)'; Props = @('gsm.sim.operator.numeric', 'gsm.sim.operator.alpha', 'gsm.sim.operator.iso-country', 'gsm.sim.operator.isroaming', 'gsm.sim.state') }
        @{ Title = 'Network Operator (gsm.operator.*)'; Props = @('gsm.operator.numeric', 'gsm.operator.alpha', 'gsm.operator.iso-country', 'gsm.operator.isroaming') }
        @{ Title = 'MuMu Persist'; Props = @('persist.mumu.mccmnc') }
        @{ Title = 'Settings Global'; Props = @('gsm.operator.alpha') }
        @{ Title = 'Emulator Internal'; Props = @('debug.tracing.mcc', 'debug.tracing.mnc', 'ro.carrier', 'gsm.network.type', 'gsm.current.phone-type') }
        @{ Title = 'Device Identity'; Props = @('ro.product.model', 'ro.product.brand', 'ro.product.manufacturer', 'ro.serialno') }
    )

    foreach ($group in $groups) {
        Write-Host ''
        Write-Host ((T '  {0}') -f $group.Title) -ForegroundColor Cyan
        Write-Host ('  ' + ('-' * 40)) -ForegroundColor DarkGray
        foreach ($p in $group.Props) {
            if ($props -match "\[$p\]:\s*\[(.*?)\]") {
                $val = $Matches[1]
                $color = 'White'
                if ($p -eq 'persist.mumu.mccmnc' -or $p -eq 'debug.tracing.mcc') {
                    $color = if ($val -and $val -ne '460') { 'Green' } else { 'Yellow' }
                }
                Write-Host ((T '    {0} = {1}') -f $p, $val) -ForegroundColor $color
            } else {
                Write-Host ((T '    {0} = (not set)') -f $p) -ForegroundColor DarkGray
            }
        }
    }

    # Summary
    $mccmnc = ''
    if ($props -match '\[gsm\.sim\.operator\.numeric\]:\s*\[(.*?)\]') { $mccmnc = $Matches[1] }
    $alpha = ''
    if ($props -match '\[gsm\.sim\.operator\.alpha\]:\s*\[(.*?)\]') { $alpha = $Matches[1] }
    $persist = ''
    if ($props -match '\[persist\.mumu\.mccmnc\]:\s*\[(.*?)\]') { $persist = $Matches[1] }
    $traceMcc = ''
    if ($props -match '\[debug\.tracing\.mcc\]:\s*\[(.*?)\]') { $traceMcc = $Matches[1] }

    Write-Host ''
    Write-Host (T '  ┌────────────────────────────────────────┐') -ForegroundColor Cyan
    Write-Host (T '  │  SIM STATUS SUMMARY                    │') -ForegroundColor Cyan
    Write-Host (T '  ├────────────────────────────────────────┤') -ForegroundColor Cyan
    Write-Host ((T '  │  Operator:  {0}') -f $(if ($alpha) { $alpha } else { '(not set)' })) -ForegroundColor White
    Write-Host ((T '  │  MCC/MNC:   {0}') -f $(if ($mccmnc) { $mccmnc } else { '(not set)' })) -ForegroundColor White
    Write-Host ((T '  │  Persist:   {0}') -f $(if ($persist) { $persist } else { '(not set)' })) -ForegroundColor $(if ($persist -eq $mccmnc) { 'Green' } else { 'Yellow' })
    Write-Host ((T '  │  Tracing:   {0}') -f $(if ($traceMcc) { $traceMcc } else { '(not set)' })) -ForegroundColor $(if ($traceMcc -and $traceMcc -ne '460') { 'Green' } else { 'Yellow' })
    $match = ($mccmnc -eq $persist) -and ($persist -ne '')
    Write-Host ((T '  │  Consistent: {0}') -f $(if ($match) { 'YES' } else { 'NO - some values differ' })) -ForegroundColor $(if ($match) { 'Green' } else { 'Yellow' })
    Write-Host (T '  └────────────────────────────────────────┘') -ForegroundColor Cyan
}

function Show-SimConfig {
    if (-not (Confirm-SpoofConsent)) { return }
    $cfg = Get-SimConfig
    $entries = @()
    if ($cfg -is [hashtable] -or $cfg -is [PSCustomObject]) {
        foreach ($prop in $cfg.PSObject.Properties) {
            $entries += @{ Index = $prop.Name; Entry = $prop.Value }
        }
    }

    # Get instance states for display
    $states = @{}
    try {
        $info = & $MumuPath info -v all 2>$null | ConvertFrom-Json
        foreach ($key in $info.PSObject.Properties.Name) {
            $states[$key] = $info.$key.player_state
        }
    } catch {
        Write-Debug "Could not read instance states: $($_.Exception.Message)"
    }

    Write-Host ''
    Write-Host (T '═══════════════════════════════════════════') -ForegroundColor Cyan
    Write-Host (T '  AUTO-APPLY SIM CONFIG') -ForegroundColor Cyan
    Write-Host (T '═══════════════════════════════════════════') -ForegroundColor Cyan
    if ($entries.Count -eq 0) {
        Write-Host ''
        Write-Host (T '  (none — use [SIM] to set a SIM operator first)') -ForegroundColor DarkGray
    } else {
        Write-Host ''
        Write-Host (T '  IDX  State          Operator              MCC/MNC   CC') -ForegroundColor DarkGray
        Write-Host (T '  ---  -------------- --------------------- --------- --') -ForegroundColor DarkGray
        foreach ($e in $entries) {
            $v = $e.Entry
            $state = if ($states.ContainsKey($e.Index)) { $states[$e.Index] } else { 'unknown' }
            $stateShort = if ($state -match 'start_finished|running') { 'running' }
                          elseif ($state -match 'stopped') { 'stopped' }
                          elseif ($state) { $state.Substring(0, [Math]::Min(10, $state.Length)) }
                          else { '?' }
            $stateColor = if ($stateShort -eq 'running') { 'Green' } elseif ($stateShort -eq 'stopped') { 'DarkGray' } else { 'Yellow' }
            $mccmnc = "$($v.mcc)/$($v.mnc)"
            Write-Host (T '  ') -NoNewline
            Write-Host ('{0,-4}' -f $e.Index) -NoNewline -ForegroundColor White
            Write-Host ('{0,-15}' -f "[$stateShort]") -NoNewline -ForegroundColor $stateColor
            Write-Host ('{0,-22}' -f $v.name) -NoNewline -ForegroundColor White
            Write-Host ('{0,-10}' -f $mccmnc) -NoNewline -ForegroundColor White
            Write-Host $v.cc -ForegroundColor White
        }
        Write-Host ''
        Write-Host (T '  [A]  Apply saved config to a running instance') -ForegroundColor Yellow
        Write-Host (T '  [E]  Edit config (change operator for an instance)') -ForegroundColor Yellow
        Write-Host (T '  [V]  Verify current props match saved config') -ForegroundColor Yellow
        Write-Host (T '  [D]  Delete all saved SIM configs') -ForegroundColor Yellow
        Write-Host (T '  [DX] Delete SIM config for a specific instance') -ForegroundColor Yellow
        Write-Host (T '  [0]  Back') -ForegroundColor Yellow
        $choice = (Read-Host (T 'Action')).Trim()
        if ($choice -eq 'd' -or $choice -eq 'D') {
            Remove-Item -LiteralPath $SimConfigFile -Force -ErrorAction SilentlyContinue
            Write-Host (T 'All saved SIM configs cleared.') -ForegroundColor Green
        } elseif ($choice -eq 'dx' -or $choice -eq 'DX') {
            $idx = (Read-Host (T 'Instance index to clear')).Trim()
            if ($idx -and $cfg.$idx) {
                $cfg.Remove($idx)
                Save-SimConfig $cfg
                Write-Host ((T 'SIM config for instance {0} cleared.') -f $idx) -ForegroundColor Green
            } else {
                Write-Host (T 'No config found for that instance.') -ForegroundColor Yellow
            }
        } elseif ($choice -eq 'a' -or $choice -eq 'A') {
            $idx = (Read-Host (T 'Instance index to apply to')).Trim()
            if (-not $idx -or -not $cfg.$idx) {
                Write-Host (T 'No saved config for that instance.') -ForegroundColor Yellow; return
            }
            $v = $cfg.$idx
            $state = if ($states.ContainsKey($idx)) { $states[$idx] } else { '' }
            if ($state -notmatch 'start_finished|running') {
                Write-Host ((T '  Instance {0} is not running ({1}). Start it first.') -f $idx, $state) -ForegroundColor Yellow
                return
            }
            Write-Host ((T '  Applying {0} ({1}{2}) to instance {3}...') -f $v.name, $v.mcc, $v.mnc, $idx) -ForegroundColor Cyan
            Apply-SavedSim -Index $idx
        } elseif ($choice -eq 'e' -or $choice -eq 'E') {
            $idx = (Read-Host (T 'Instance index to edit')).Trim()
            if (-not $idx -or -not $cfg.$idx) {
                Write-Host (T 'No saved config for that instance.') -ForegroundColor Yellow; return
            }
            $v = $cfg.$idx
            Write-Host ((T '  Current: {0} (MCC={1} MNC={2} CC={3})') -f $v.name, $v.mcc, $v.mnc, $v.cc) -ForegroundColor DarkGray
            $newMcc = (Read-Host "  MCC [$($v.mcc)]").Trim()
            if (-not $newMcc) { $newMcc = $v.mcc }
            $newMnc = (Read-Host "  MNC [$($v.mnc)]").Trim()
            if (-not $newMnc) { $newMnc = $v.mnc }
            $newCc = (Read-Host "  ISO country [$($v.cc)]").Trim()
            if (-not $newCc) { $newCc = $v.cc }
            $newName = (Read-Host "  Operator name [$($v.name)]").Trim()
            if (-not $newName) { $newName = $v.name }
            $cfg.$idx = @{ mcc = $newMcc; mnc = $newMnc; cc = $newCc.ToLower(); name = $newName }
            Save-SimConfig $cfg
            Write-Host ((T '  Config for instance {0} updated.') -f $idx) -ForegroundColor Green
        } elseif ($choice -eq 'v' -or $choice -eq 'V') {
            $idx = (Read-Host (T 'Instance index to verify')).Trim()
            if (-not $idx -or -not $cfg.$idx) {
                Write-Host (T 'No saved config for that instance.') -ForegroundColor Yellow; return
            }
            $v = $cfg.$idx
            $expected = "$($v.mcc)$($v.mnc)"
            Write-Host ((T '  Checking instance {0} (expected: {1})...') -f $idx, $expected) -ForegroundColor Cyan
            try {
                $props = ''
                $vj = Start-Job -ScriptBlock {
                    param($mp, $i)
                    & $mp adb --vmindex $i --cmd 'shell getprop' 2>$null | Out-String
                } -ArgumentList $MumuPath, $idx
                if (Wait-Job $vj -Timeout 10) { $props = Receive-Job $vj }
                Remove-Job $vj -Force -ErrorAction SilentlyContinue
                if (-not $props) {
                    Write-Host (T '  ADB not ready — cannot verify.') -ForegroundColor Yellow
                    return
                }
                $curNum = if ($props -match '\[gsm\.sim\.operator\.numeric\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
                $curMum = if ($props -match '\[persist\.mumu\.mccmnc\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
                $match = ($curNum -eq $expected) -or ($curMum -eq $expected)
                if ($match) {
                    Write-Host ((T '  MATCH: {0} = {1}') -f $curNum, $expected) -ForegroundColor Green
                } else {
                    Write-Host ((T '  MISMATCH: gsm.sim={0}, persist.mumu={1}, expected={2}') -f $curNum, $curMum, $expected) -ForegroundColor Red
                    Write-Host (T '  Re-apply with [A] or restart the emulator.') -ForegroundColor Yellow
                }
            } catch {
                Write-Host ((T '  Verify failed: {0}') -f $_.Exception.Message) -ForegroundColor Yellow
            }
        }
    }
}

function Set-SimOperator {
    if (-not (Confirm-SpoofConsent)) { return }
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    # Atomic backup of simulation/config state before spoofing changes.
    # (Aliases: Backup-SimulationState, Backup-SimState, Backup-SpoofConfig)
    $null = Backup-SpoofState -Index $index -Reason 'Set-SimOperator' -Quiet
    Write-Host ''
    # Show current SIM props via adb (with timeout to avoid hang on unready ADB)
    try {
        $props = ''
        $adbJob = Start-Job -ScriptBlock {
            param($mp, $idx)
            & $mp adb --vmindex $idx --cmd 'shell getprop' 2>$null | Out-String
        } -ArgumentList $MumuPath, $index
        if (Wait-Job $adbJob -Timeout 10) {
            $props = Receive-Job $adbJob
        } else {
            Write-Host (T '  ADB not ready — skipping current SIM display (will set anyway)') -ForegroundColor DarkGray
        }
        Remove-Job $adbJob -Force -ErrorAction SilentlyContinue
        $curNumeric = if ($props -match '\[gsm\.sim\.operator\.numeric\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
        $curIso     = if ($props -match '\[gsm\.sim\.operator\.iso-country\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
        $curAlpha   = if ($props -match '\[gsm\.sim\.operator\.alpha\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
        $curMumMcc  = if ($props -match '\[persist\.mumu\.mccmnc\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
        Write-Host (T 'Current SIM operator:') -ForegroundColor DarkGray
        Write-Host "  Numeric (MCC+MNC): $(if ($curNumeric) { $curNumeric } else { '(not set, default 310260 US)' })" -ForegroundColor White
        Write-Host "  ISO country:       $(if ($curIso) { $curIso } else { '(not set)' })" -ForegroundColor White
        Write-Host "  Operator name:     $(if ($curAlpha) { $curAlpha } else { '(not set)' })" -ForegroundColor White
        if ($curMumMcc) {
            Write-Host "  MuMu mccmnc:       $curMumMcc" -ForegroundColor White
        }
        Write-Host ''
    } catch {
        Write-Host (T 'Could not read current SIM props (instance may be stopped).') -ForegroundColor Yellow
    }

    $presets = @(
        # --- North America ---
        @{ CC='us'; MCC='310'; MNC='260'; Name='T-Mobile US'; Lang='en' },
        @{ CC='us'; MCC='310'; MNC='410'; Name='AT&T US'; Lang='en' },
        @{ CC='us'; MCC='311'; MNC='480'; Name='Verizon US'; Lang='en' },
        @{ CC='ca'; MCC='302'; MNC='720'; Name='Rogers CA'; Lang='en' },
        @{ CC='mx'; MCC='334'; MNC='020'; Name='Telcel MX'; Lang='es' },
        # --- Europe ---
        @{ CC='ru'; MCC='250'; MNC='01';  Name='MTS RU'; Lang='ru' },
        @{ CC='gb'; MCC='234'; MNC='15';  Name='Vodafone UK'; Lang='en' },
        @{ CC='de'; MCC='262'; MNC='01';  Name='Telekom DE'; Lang='de' },
        @{ CC='fr'; MCC='208'; MNC='01';  Name='Orange FR'; Lang='fr' },
        @{ CC='it'; MCC='222'; MNC='01';  Name='TIM IT'; Lang='it' },
        @{ CC='es'; MCC='214'; MNC='01';  Name='Movistar ES'; Lang='es' },
        @{ CC='nl'; MCC='204'; MNC='16';  Name='KPN NL'; Lang='nl' },
        @{ CC='pl'; MCC='260'; MNC='06';  Name='Play PL'; Lang='pl' },
        @{ CC='ua'; MCC='255'; MNC='01';  Name='Vodafone UA'; Lang='uk' },
        @{ CC='tr'; MCC='286'; MNC='01';  Name='Turkcell TR'; Lang='tr' },
        # --- East Asia ---
        @{ CC='jp'; MCC='440'; MNC='10';  Name='Docomo JP'; Lang='ja' },
        @{ CC='kr'; MCC='450'; MNC='05';  Name='SK Telecom KR'; Lang='ko' },
        @{ CC='cn'; MCC='460'; MNC='00';  Name='China Mobile'; Lang='zh' },
        @{ CC='cn'; MCC='460'; MNC='01';  Name='China Unicom'; Lang='zh' },
        @{ CC='cn'; MCC='460'; MNC='03';  Name='China Telecom'; Lang='zh' },
        # --- Southeast Asia ---
        @{ CC='th'; MCC='520'; MNC='01';  Name='AIS TH'; Lang='th' },
        @{ CC='ph'; MCC='515'; MNC='02';  Name='Globe PH'; Lang='tl' },
        @{ CC='my'; MCC='502'; MNC='12';  Name='Maxis MY'; Lang='ms' },
        @{ CC='sg'; MCC='525'; MNC='01';  Name='Singtel SG'; Lang='en' },
        @{ CC='id'; MCC='510'; MNC='01';  Name='Telkomsel ID'; Lang='id' },
        @{ CC='vn'; MCC='452'; MNC='01';  Name='Viettel VN'; Lang='vi' },
        # --- South Asia ---
        @{ CC='in'; MCC='404'; MNC='45';  Name='Airtel IN'; Lang='en' },
        @{ CC='pk'; MCC='410'; MNC='01';  Name='Jazz PK'; Lang='ur' },
        @{ CC='bd'; MCC='470'; MNC='01';  Name='Grameenphone BD'; Lang='bn' },
        # --- Middle East ---
        @{ CC='sa'; MCC='420'; MNC='01';  Name='STC SA'; Lang='ar' },
        @{ CC='ae'; MCC='424'; MNC='02';  Name='Etisalat AE'; Lang='ar' },
        @{ CC='kz'; MCC='401'; MNC='01';  Name='Beeline KZ'; Lang='ru' },
        # --- Africa ---
        @{ CC='eg'; MCC='602'; MNC='02';  Name='Vodafone EG'; Lang='ar' },
        @{ CC='ng'; MCC='621'; MNC='30';  Name='MTN NG'; Lang='en' },
        # --- Latin America ---
        @{ CC='br'; MCC='724'; MNC='05';  Name='Claro BR'; Lang='pt' },
        # --- Oceania ---
        @{ CC='au'; MCC='505'; MNC='01';  Name='Telstra AU'; Lang='en' },
        @{ CC='au'; MCC='505'; MNC='02';  Name='Optus AU'; Lang='en' },
        @{ CC='nz'; MCC='530'; MNC='01';  Name='Spark NZ'; Lang='en' }
    )

    # Region mapping for display
    $regionMap = @{
        'us'='NA'; 'ca'='NA'; 'mx'='NA'
        'ru'='EU'; 'gb'='EU'; 'de'='EU'; 'fr'='EU'; 'it'='EU'; 'es'='EU'; 'nl'='EU'; 'pl'='EU'; 'ua'='EU'; 'tr'='EU'
        'jp'='EA'; 'kr'='EA'; 'cn'='EA'
        'th'='SEA'; 'ph'='SEA'; 'my'='SEA'; 'sg'='SEA'; 'id'='SEA'; 'vn'='SEA'
        'in'='SA'; 'pk'='SA'; 'bd'='SA'
        'sa'='ME'; 'ae'='ME'; 'kz'='ME'
        'eg'='AF'; 'ng'='AF'
        'br'='LA'
        'au'='OC'; 'nz'='OC'
    }

    # Build filtered list
    $filtered = @()
    for ($i = 0; $i -lt $presets.Count; $i++) {
        $filtered += @{ Num = $i + 1; Preset = $presets[$i] }
    }

    Write-Host ''
    Write-Host (T '  Type to filter (name/CC/MCC), or enter number:') -ForegroundColor DarkGray
    Write-Host ''
    $lastRegion = ''
    foreach ($f in $filtered) {
        $p = $f.Preset
        $region = if ($regionMap.ContainsKey($p.CC)) { $regionMap[$p.CC] } else { '' }
        if ($region -ne $lastRegion) {
            $lastRegion = $region
        }
        Write-Host ("  [{0,2}] {1,-4} {2,-22} {3}/{4}  [{5}]" -f $f.Num, $p.CC.ToUpper(), $p.Name, $p.MCC, $p.MNC, $p.Lang) -ForegroundColor White
    }
    Write-Host ''
    Write-Host (T '  [ F] Filter presets') -ForegroundColor DarkGray
    Write-Host (T '  [ C] Custom MCC / MNC / ISO') -ForegroundColor White
    Write-Host (T '  [ 0] Cancel') -ForegroundColor Yellow
    $choice = (Read-Host (T 'Select SIM country')).Trim()
    if ($choice -eq '0') { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }

    # Handle filter
    if ($choice -eq 'f' -or $choice -eq 'F') {
        $query = (Read-Host (T 'Filter (name, CC, MCC, or region)')).Trim()
        if (-not $query) { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }
        $query = $query.ToLower()
        $regionNames = @{ 'NA'='north america'; 'EU'='europe'; 'EA'='east asia'; 'SEA'='southeast asia'; 'SA'='south asia'; 'ME'='middle east'; 'AF'='africa'; 'LA'='latin america'; 'OC'='oceania' }
        $filtered = @()
        for ($i = 0; $i -lt $presets.Count; $i++) {
            $p = $presets[$i]
            $region = if ($regionMap.ContainsKey($p.CC)) { $regionMap[$p.CC] } else { '' }
            $regionFull = if ($regionNames.ContainsKey($region)) { $regionNames[$region] } else { '' }
            if ($p.CC -match [regex]::Escape($query) -or $p.Name.ToLower() -match [regex]::Escape($query) -or
                $p.MCC -match $query -or $p.MNC -match $query -or
                $region.ToLower() -match $query -or $regionFull -match $query) {
                $filtered += @{ Num = $i + 1; Preset = $p }
            }
        }
        if ($filtered.Count -eq 0) {
            Write-Host ((T "  No presets matching '{0}'") -f $query) -ForegroundColor Yellow
            return
        }
        Write-Host ((T '  Found {0} preset(s):') -f $filtered.Count) -ForegroundColor Green
        Write-Host ''
        $lastRegion = ''
        foreach ($f in $filtered) {
            $p = $f.Preset
            $region = if ($regionMap.ContainsKey($p.CC)) { $regionMap[$p.CC] } else { '' }
            Write-Host ("  [{0,2}] {1,-4} {2,-22} {3}/{4}  [{5}]" -f $f.Num, $p.CC.ToUpper(), $p.Name, $p.MCC, $p.MNC, $p.Lang) -ForegroundColor White
        }
        Write-Host ''
        $choice = (Read-Host (T 'Select SIM number')).Trim()
        if ($choice -eq '0') { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }
    }
    if ($choice -eq '0') { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }
    $sel = $null
    if ($choice -eq 'c' -or $choice -eq 'C') {
        $mcc = Read-Host (T 'MCC (3 digits, e.g. 250)')
        $mnc = Read-Host (T 'MNC (2-3 digits, e.g. 01)')
        $cc  = Read-Host (T 'ISO country (2 letters, e.g. ru)')
        $name= Read-Host (T 'Operator name (e.g. MTS RU)')
        if (-not $mcc -or -not $mnc -or -not $cc) { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }
        $sel = @{ MCC=$mcc.Trim(); MNC=$mnc.Trim(); CC=$cc.Trim().ToLower(); Name=if ($name) { $name.Trim() } else { "Operator $($mcc.Trim())$($mnc.Trim())" } }
    } elseif ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $presets.Count) {
        $sel = $presets[[int]$choice - 1]
    } else {
        Write-Host (T 'Invalid option!') -ForegroundColor Red; return
    }

    $numeric = "$($sel.MCC)$($sel.MNC)"
    $cc = $sel.CC.ToLower()
    $alpha = $sel.Name
    # Escape shell-special characters for Android sh (e.g. AT&T -> AT\&T)
    $alphaShell = ConvertTo-ShellSafe $alpha
    Write-Host ''
    Write-Host (T '  ┌─────────────────────────────────────────┐') -ForegroundColor Cyan
    Write-Host (T '  │  SIM CHANGE SUMMARY                     │') -ForegroundColor Cyan
    Write-Host (T '  ├─────────────────────────────────────────┤') -ForegroundColor Cyan
    Write-Host ((T '  │  Operator:  {0}') -f $alpha) -ForegroundColor White
    Write-Host ((T '  │  MCC/MNC:   {0}/{1} ({2})') -f $sel.MCC, $sel.MNC, $numeric) -ForegroundColor White
    Write-Host ((T '  │  Country:   {0}') -f $cc.ToUpper()) -ForegroundColor White
    Write-Host ((T '  │  Instance:  {0}') -f $index) -ForegroundColor White
    Write-Host (T '  ├─────────────────────────────────────────┤') -ForegroundColor Cyan
    Write-Host (T '  │  Sets: gsm.sim.operator.*, gsm.operator.*') -ForegroundColor DarkGray
    Write-Host (T '  │        persist.mumu.mccmnc, settings global') -ForegroundColor DarkGray
    Write-Host (T '  │  Saves: sim-config.json (auto-apply)') -ForegroundColor DarkGray
    Write-Host (T '  └─────────────────────────────────────────┘') -ForegroundColor Cyan
    $confirm = (Read-Host (T '  Apply? (Y/n)')).Trim()
    if ($confirm -eq 'n' -or $confirm -eq 'N') { Write-Host (T 'Cancelled.') -ForegroundColor Yellow; return }
    Write-Host ''
    # Wait for ADB to be online
    if (-not (Wait-ADBOnline -Index $index -MaxWait 30)) {
        Write-Host (T '  ADB offline — cannot set SIM properties.') -ForegroundColor Red
        Write-Host (T '  Config saved. Re-run [SIM] or restart to apply.') -ForegroundColor Yellow
        return
    }
    Write-Host ((T 'Setting SIM to {0} ({1}, {2})...') -f $alpha, $numeric, $cc) -ForegroundColor Cyan
    try {
        # 1) MuMu-specific persist property (most reliable in MuMu)
        & $MumuPath adb --vmindex $index --cmd "shell setprop persist.mumu.mccmnc $numeric" 2>&1 | Out-Null

        # 2) Standard gsm.sim.* and gsm.operator.* shell properties
        $cmds = @(
            "setprop gsm.sim.operator.numeric $numeric"
            "setprop gsm.sim.operator.iso-country $cc"
            "setprop gsm.sim.operator.alpha `"$alphaShell`""
            "setprop gsm.operator.numeric $numeric"
            "setprop gsm.operator.iso-country $cc"
            "setprop gsm.operator.alpha `"$alphaShell`""
            "setprop gsm.sim.operator.isroaming false"
            "setprop gsm.operator.isroaming false"
        )
        foreach ($c in $cmds) {
            & $MumuPath adb --vmindex $index --cmd "shell $c" 2>&1 | Out-Null
        }

        # 3) MuMu debug.tracing.* properties (emulator internal MCC/MNC)
        & $MumuPath adb --vmindex $index --cmd "shell setprop debug.tracing.mcc $($sel.MCC)" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $index --cmd "shell setprop debug.tracing.mnc $($sel.MNC)" 2>&1 | Out-Null
        Write-Host ((T '  Set debug.tracing.mcc={0} mnc={1}') -f $sel.MCC, $sel.MNC) -ForegroundColor DarkGray

        # 3) Settings global — carrier ID / operator name (persists across shell restarts)
        & $MumuPath adb --vmindex $index --cmd "shell settings put global mobile_operator $numeric" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $index --cmd "shell settings put global operator_numeric $numeric" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $index --cmd "shell settings put global operator_alpha `"$alphaShell`"" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $index --cmd "shell settings put global sim_operator `"$alphaShell`"" 2>&1 | Out-Null
        & $MumuPath adb --vmindex $index --cmd "shell settings put global gsm_operator_alpha `"$alphaShell`"" 2>&1 | Out-Null

        # Verify (with timeout)
        $props2 = ''
        $verifyJob = Start-Job -ScriptBlock {
            param($mp, $idx)
            & $mp adb --vmindex $idx --cmd 'shell getprop' 2>$null | Out-String
        } -ArgumentList $MumuPath, $index
        if (Wait-Job $verifyJob -Timeout 10) {
            $props2 = Receive-Job $verifyJob
        }
        Remove-Job $verifyJob -Force -ErrorAction SilentlyContinue
        $newNum  = if ($props2 -match '\[gsm\.sim\.operator\.numeric\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
        $newMum  = if ($props2 -match '\[persist\.mumu\.mccmnc\]:\s*\[(.*?)\]') { $Matches[1] } else { '' }
        Write-Host ''
        Write-Host (T 'Verification:') -ForegroundColor DarkGray
        Write-Host ((T '  gsm.sim.operator.numeric = {0}') -f $(if ($newNum) { $newNum } else { '(empty)' })) -ForegroundColor $(if ($newNum -eq $numeric) { 'Green' } else { 'Yellow' })
        Write-Host ((T '  persist.mumu.mccmnc      = {0}') -f $(if ($newMum) { $newMum } else { '(empty)' })) -ForegroundColor $(if ($newMum -eq $numeric) { 'Green' } else { 'Yellow' })

        if ($newNum -ne $numeric -and $newMum -ne $numeric) {
            Write-Host ''
            Write-Host (T 'WARNING: gsm.sim.operator.numeric did not update via setprop.') -ForegroundColor Yellow
            Write-Host (T '  MuMu may override shell props from its virtual modem config.') -ForegroundColor Yellow
            Write-Host (T '  This is normal — MuMu reads SIM from its own config file.') -ForegroundColor Yellow
            Write-Host (T '  If feed does not change, a full emulator restart may be needed.') -ForegroundColor Yellow
        }

        Write-Host ''
        Write-Host ((T 'SIM set to {0} ({1}, {2}).') -f $alpha, $numeric, $cc) -ForegroundColor Green

        # Persist to sim-config.json for auto-apply on next boot
        $cfg = Get-SimConfig
        $cfg.$index = @{ mcc = $sel.MCC; mnc = $sel.MNC; cc = $cc; name = $alpha }
        Save-SimConfig $cfg
        Write-Host ((T '  Saved for auto-apply on next boot (instance {0}).') -f $index) -ForegroundColor DarkGreen
        Write-Host ''
        Write-Host (T '  ┌────────────────────────────────────────┐') -ForegroundColor Yellow
        Write-Host (T '  │  WHAT THIS SPOOF COVERS:') -ForegroundColor Yellow
        Write-Host (T '  │  ✔ gsm.sim.operator.* (getprop)') -ForegroundColor Green
        Write-Host (T '  │  ✔ persist.mumu.mccmnc') -ForegroundColor Green
        Write-Host (T '  │  ✔ settings global operator_*') -ForegroundColor Green
        Write-Host (T '  │  ✔ debug.tracing.mcc/mnc (emulator internal)') -ForegroundColor Green
        Write-Host (T '  │  Apps that read these props (TikTok, etc.) see spoofed values') -ForegroundColor DarkGray
        Write-Host (T '  │') -ForegroundColor Yellow
        Write-Host (T '  │  WHAT THIS SPOOF DOES NOT COVER:') -ForegroundColor Yellow
        Write-Host (T '  │  ✘  Android Settings → SIM cards (reads telephony registry)') -ForegroundColor Red
        Write-Host (T '  │  ✘  networkCountryIso (built from virtual modem)') -ForegroundColor Red
        Write-Host (T '  │  ✘  SubscriptionInfo (telephony framework)') -ForegroundColor Red
        Write-Host (T '  │  ✘  dumpsys telephony.registry (rRplmn, mMnc)') -ForegroundColor Red
        Write-Host (T '  │  The modem layer constructs its own state — not editable via setprop.') -ForegroundColor DarkGray
        Write-Host (T '  └────────────────────────────────────────┘') -ForegroundColor Yellow
        Write-Host ''
        Write-Host (T 'To apply in TikTok:') -ForegroundColor Cyan
        Write-Host (T '  1. Clear TikTok cache:  [ADB] -> shell pm clear com.zhiliaoapp.musically') -ForegroundColor White
        Write-Host (T '  2. Force-stop TikTok:    [ADB] -> shell am force-stop com.zhiliaoapp.musically') -ForegroundColor White
        Write-Host (T '  3. Restart TikTok') -ForegroundColor White
        Write-Host ''
        Write-Host (T 'If feed still shows old region after clearing cache:') -ForegroundColor Yellow
        Write-Host (T '  Full restart: [R] -> restart emulator, then re-apply [SIM]') -ForegroundColor White
    } catch {
        Write-Host ((T 'Failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
    }
}

function New-RandomImei {
    $base = '35'
    1..12 | ForEach-Object { $base += Get-Random -Minimum 0 -Maximum 10 }
    $sum = 0
    for ($i = 0; $i -lt 14; $i++) {
        $d = [int]$base.Substring($i, 1)
        if ($i % 2 -eq 1) {
            $d *= 2
            if ($d -gt 9) { $d -= 9 }
        }
        $sum += $d
    }
    "$base$((10 - ($sum % 10)) % 10)"
}

function Set-AndroidId {
    if (-not (Confirm-SpoofConsent)) { return }
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    # Atomic backup of simulation/config state before spoofing changes.
    # (Aliases: Backup-SimulationState, Backup-SimState, Backup-SpoofConfig)
    $null = Backup-SpoofState -Index $index -Reason 'Set-AndroidId' -Quiet
    Write-Host ''

    # Show current values
    try {
        $sim = & $MumuPath simulation -v $index 2>$null | ConvertFrom-Json
        Write-Host 'Current values:' -ForegroundColor DarkGray
        Write-Host ((T '  Android ID: {0}') -f $(if ($sim.android_id) { $sim.android_id } else { '(not set)' })) -ForegroundColor White
        Write-Host ((T '  IMEI:       {0}') -f $(if ($sim.imei) { $sim.imei } else { '(not set)' })) -ForegroundColor DarkGray
        Write-Host ((T '  MAC:        {0}') -f $(if ($sim.mac_address) { $sim.mac_address } else { '(not set)' })) -ForegroundColor DarkGray
    } catch {
        Write-Host 'Could not read simulation properties.' -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host 'Set Android ID:' -ForegroundColor Cyan
    Write-Host '  [1] Random (16 hex chars)' -ForegroundColor White
    Write-Host '  [2] Custom value' -ForegroundColor White
    Write-Host '  [3] Clear (reset to default)' -ForegroundColor White
    Write-Host '  [0] Cancel' -ForegroundColor Yellow
    $choice = (Read-Host 'Select option').Trim()

    $newId = $null
    switch ($choice) {
        '1' { $newId = New-RandomAndroidId; Write-Host ((T '  Generated: {0}') -f $newId) -ForegroundColor Green }
        '2' {
            $userInput = (Read-Host 'Enter Android ID (16 hex chars)').Trim()
            if (-not $userInput -or $userInput.Length -ne 16 -or $userInput -notmatch '^[0-9a-fA-F]+$') {
                Write-Host '  Invalid format. Must be 16 hex characters.' -ForegroundColor Red
                return
            }
            $newId = $userInput.ToLower()
        }
        '3' { $newId = '__null__'; Write-Host '  Will reset to default.' -ForegroundColor Yellow }
        default { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
    }

    if (-not $newId) { return }

    try {
        & $MumuPath simulation -v $index -sk android_id -sv $newId 2>&1 | Out-Null
        if ($newId -ne '__null__') {
            Write-Host ((T '  Android ID set to: {0}') -f $newId) -ForegroundColor Green
        } else {
            Write-Host '  Android ID cleared.' -ForegroundColor Green
        }
    } catch {
        Write-Host ((T '  Failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
        return
    }

    # Verify
    try {
        $sim2 = & $MumuPath simulation -v $index 2>$null | ConvertFrom-Json
        $verify = $sim2.android_id
        if ($newId -eq '__null__') {
            Write-Host ((T '  Verified: Android ID is now {0}') -f $(if ($verify) { $verify } else { '(default)' })) -ForegroundColor Green
        } elseif ($verify -eq $newId) {
            Write-Host ((T '  Verified: Android ID = {0}') -f $verify) -ForegroundColor Green
        } else {
            Write-Host ((T '  Warning: expected {0}, got {1}') -f $newId, $verify) -ForegroundColor Yellow
        }
    } catch {
        Write-Debug "Verify Android ID failed: $($_.Exception.Message)"
    }

    Write-Host ''
    Write-Host 'NOTE: Changes only take effect after emulator restart.' -ForegroundColor Yellow
    $restart = Read-Host 'Restart now? (y/N)'
    if ($restart -eq 'y' -or $restart -eq 'Y') {
        Write-Host 'Restarting emulator...' -ForegroundColor Cyan
        try {
            & $MumuPath control -v $index restart 2>&1 | Out-Null
            Write-Host 'Emulator restarting. Android ID will be active after boot.' -ForegroundColor Green
        } catch {
            Write-Host ((T 'Restart failed: {0}. Please restart manually.') -f $_.Exception.Message) -ForegroundColor Red
        }
    }
}

function Set-MacAddress {
    if (-not (Confirm-SpoofConsent)) { return }
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    # Atomic backup of simulation/config state before spoofing changes.
    # (Aliases: Backup-SimulationState, Backup-SimState, Backup-SpoofConfig)
    $null = Backup-SpoofState -Index $index -Reason 'Set-MacAddress' -Quiet
    Write-Host ''

    # Show current values
    try {
        $sim = & $MumuPath simulation -v $index 2>$null | ConvertFrom-Json
        Write-Host 'Current values:' -ForegroundColor DarkGray
        Write-Host ((T '  MAC:        {0}') -f $(if ($sim.mac_address) { $sim.mac_address } else { '(not set)' })) -ForegroundColor White
    } catch {
        Write-Host 'Could not read simulation properties.' -ForegroundColor Yellow
    }
    Write-Host ''

    Write-Host 'Set MAC address:' -ForegroundColor Cyan
    Write-Host '  [1] Random (locally administered unicast)' -ForegroundColor White
    Write-Host '  [2] Custom value (17 hex chars with colons, e.g. 02:1A:2B:3C:4D:5E)' -ForegroundColor White
    Write-Host '  [3] Clear (reset to default/factory)' -ForegroundColor White
    Write-Host '  [0] Cancel' -ForegroundColor Yellow
    $choice = (Read-Host 'Select option').Trim()

    $newMac = $null
    switch ($choice) {
        '1' { $newMac = New-RandomMac; Write-Host ((T '  Generated: {0}') -f $newMac) -ForegroundColor Green }
        '2' {
            $userInput = (Read-Host 'Enter MAC address (17 hex chars with colons)').Trim()
            if ($userInput -notmatch '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$') {
                Write-Host '  Invalid format. Must be 17 hex characters with colons (e.g. 02:1A:2B:3C:4D:5E).' -ForegroundColor Red
                return
            }
            $newMac = $userInput.ToLower()
        }
        # '__null__' is MuMuManager's documented reset sentinel; do not replace with ''.
        '3' { $newMac = '__null__'; Write-Host '  Will reset to default.' -ForegroundColor Yellow }
        default { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
    }

    if (-not $newMac) { return }

    try {
        & $MumuPath simulation -v $index -sk mac_address -sv $newMac 2>&1 | Out-Null
        if ($newMac -ne '__null__') {
            Write-Host ((T '  MAC set to: {0}') -f $newMac) -ForegroundColor Green
        } else {
            Write-Host '  MAC cleared.' -ForegroundColor Green
        }
    } catch {
        Write-Host ((T '  Failed: {0}') -f $_.Exception.Message) -ForegroundColor Red
        return
    }

    # Verify
    try {
        $sim2 = & $MumuPath simulation -v $index 2>$null | ConvertFrom-Json
        $verify = $sim2.mac_address
        if ($newMac -eq '__null__') {
            Write-Host ((T '  Verified: MAC is now {0}') -f $(if ($verify) { $verify } else { '(default)' })) -ForegroundColor Green
        } elseif ($verify -eq $newMac) {
            Write-Host ((T '  Verified: MAC = {0}') -f $verify) -ForegroundColor Green
        } else {
            Write-Host ((T '  Warning: expected {0}, got {1}') -f $newMac, $verify) -ForegroundColor Yellow
        }
    } catch {
        Write-Debug "Verify MAC failed: $($_.Exception.Message)"
    }

    Write-Host ''
    Write-Host 'NOTE: Changes only take effect after emulator restart.' -ForegroundColor Yellow
    $restart = Read-Host 'Restart now? (y/N)'
    if ($restart -ieq 'y') {
        Write-Host 'Restarting emulator...' -ForegroundColor Cyan
        try {
            & $MumuPath control -v $index restart 2>&1 | Out-Null
            Write-Host 'Emulator restarting. MAC will be active after boot.' -ForegroundColor Green
        } catch {
            Write-Host ((T 'Restart failed: {0}. Please restart manually.') -f $_.Exception.Message) -ForegroundColor Red
        }
    }
}

function New-RandomAndroidId {
    # 16 lowercase hex chars, e.g. "13f454f21c0f5f57"
    ([guid]::NewGuid().ToString('N').Substring(0, 16)).ToLower()
}

function New-RandomMac {
    # Locally administered unicast MAC from random bytes
    $bytes = [byte[]]::new(6)
    [System.Random]::new().NextBytes($bytes)
    $bytes[0] = ($bytes[0] -band 0xFC) -bor 0x02
    ($bytes | ForEach-Object { $_.ToString('x2') }) -join ':'
}

# Privacy/testing feature: randomizes identifiers of the user's own emulator
# instance so it does not reuse factory/default values.
function Set-RandomDeviceIds {
    param([string]$Mode)

    if (-not (Confirm-SpoofConsent)) { return }
    $index = Get-InstanceIndex 'Select instance'
    if (-not $index) { return }
    # Atomic backup of simulation/config state before spoofing changes.
    # (Aliases: Backup-SimulationState, Backup-SimState, Backup-SpoofConfig)
    $null = Backup-SpoofState -Index $index -Reason 'Set-RandomDeviceIds' -Quiet
    Write-Host ''

    # Show current values
    try {
        $sim = & $MumuPath simulation -v $index 2>$null | ConvertFrom-Json
        Write-Host 'Current simulation values:' -ForegroundColor DarkGray
        Write-Host ((T '  IMEI:       {0}') -f $(if ($sim.imei) { $sim.imei } else { '(not set)' })) -ForegroundColor White
        Write-Host ((T '  Android ID: {0}') -f $(if ($sim.android_id) { $sim.android_id } else { '(not set)' })) -ForegroundColor White
        Write-Host ((T '  MAC:        {0}') -f $(if ($sim.mac_address) { $sim.mac_address } else { '(not set)' })) -ForegroundColor White
    } catch {
        Write-Host 'Could not read simulation properties.' -ForegroundColor Yellow
    }
    try {
        $set = & $MumuPath setting -v $index -k phone_imei 2>$null | ConvertFrom-Json
        if ($set.phone_imei) {
            Write-Host ((T '  Setting IMEI: {0}') -f $set.phone_imei) -ForegroundColor DarkGray
        }
    } catch { Write-Verbose "setting phone_imei read failed: $($_.Exception.Message)" }
    Write-Host ''

    if (-not $Mode) {
        Write-Host 'Randomize:' -ForegroundColor Cyan
        Write-Host '  [1] IMEI' -ForegroundColor White
        Write-Host '  [2] Android ID' -ForegroundColor White
        Write-Host '  [3] MAC address' -ForegroundColor White
        Write-Host '  [4] All of the above' -ForegroundColor White
        Write-Host '  [0] Cancel' -ForegroundColor Yellow
        $choice = Read-Host 'Select option'
        switch ($choice) {
            '1' { $Mode = 'imei' }
            '2' { $Mode = 'android_id' }
            '3' { $Mode = 'mac_address' }
            '4' { $Mode = 'all' }
            default { Write-Host 'Cancelled.' -ForegroundColor Yellow; return }
        }
    }

    $targets = switch ($Mode) {
        'imei'         { @('imei') }
        'android_id'   { @('android_id') }
        'mac_address'  { @('mac_address') }
        'all'          { @('imei', 'android_id', 'mac_address') }
    }

    # Collect new values
    $vals = @{}
    foreach ($t in $targets) {
        switch ($t) {
            'imei'        { $vals[$t] = New-RandomImei }
            'android_id'  { $vals[$t] = New-RandomAndroidId }
            'mac_address' { $vals[$t] = New-RandomMac }
        }
    }

    # 1) Set via MuMu simulation command (writes to simulation.json)
    foreach ($t in $targets) {
        try {
            & $MumuPath simulation -v $index -sk $t -sv $vals[$t] 2>&1 | Out-Null
            $label = switch ($t) { 'imei' { 'IMEI' } 'android_id' { 'Android ID' } 'mac_address' { 'MAC' } }
            Write-Host ((T '  {0} -> {1}  (simulation)') -f $label, $vals[$t]) -ForegroundColor Green
        } catch {
            Write-Host ((T '  Failed to set {0} via simulation: {1}') -f ${t}, $_.Exception.Message) -ForegroundColor Red
        }
    }

    # 2) Set IMEI via setting command (for MuMu GUI display)
    if ($vals.ContainsKey('imei')) {
        try {
            & $MumuPath setting -v $index -k phone_imei -val $vals['imei'] 2>&1 | Out-Null
            Write-Host ((T "  IMEI -> {0}  (setting)") -f $vals['imei']) -ForegroundColor Green
        } catch {
            Write-Host ((T '  Failed to set phone_imei via setting: {0}') -f $_.Exception.Message) -ForegroundColor Red
        }
    }

    # 3) Verify simulation.json directly
    try {
        $info = & $MumuPath info -v $index 2>$null | ConvertFrom-Json
        Write-Host ''
        Write-Host 'Verifying simulation.json...' -ForegroundColor DarkGray

        # Find the VMS directory by scanning for matching simulation.json.
        # Every folder is scanned (not just the resolved one): after a
        # rewrite the values may still live in the previous version folder.
        $vmsRoot = Get-MuMuVmsRoot
        if (Test-Path $vmsRoot) {
            $found = $false
            foreach ($dir in (Get-ChildItem $vmsRoot -Directory)) {
                $simFile = Join-Path $dir.FullName 'configs\simulation.json'
                if (Test-Path $simFile) {
                    $content = Get-Content $simFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    # Match by IMEI if we set one, otherwise skip
                    if ($vals.ContainsKey('imei') -and $content.imei -eq $vals['imei']) {
                        Write-Host "  Found: $($dir.Name)\configs\simulation.json" -ForegroundColor Green
                        Write-Host ((T '  Content: {0}') -f (Get-Content $simFile -Raw -Encoding UTF8).Trim()) -ForegroundColor White
                        $found = $true
                        break
                    }
                }
            }
            if (-not $found) {
                Write-Host "  simulation.json not found or IMEI mismatch - values may not persist after reboot" -ForegroundColor Yellow
            }
        }
    } catch { Write-Verbose "simulation.json verification failed: $($_.Exception.Message)" }

    Write-Host ''
    Write-Host 'IMPORTANT: Changes only take effect after emulator restart!' -ForegroundColor Yellow
    Write-Host '  [R] Restart emulator now' -ForegroundColor White
    Write-Host '  [S] Skip restart (apply later via [R] or MuMu GUI)' -ForegroundColor White
    $restart = Read-Host 'Restart now?'
    if ($restart -eq 'r' -or $restart -eq 'R') {
        Write-Host 'Restarting emulator...' -ForegroundColor Cyan
        try {
            & $MumuPath control -v $index restart 2>&1 | Out-Null
            Write-Host 'Emulator restarting. Values will be active after boot completes.' -ForegroundColor Green
        } catch {
            Write-Host ((T 'Restart failed: {0}. Please restart manually.') -f $_.Exception.Message) -ForegroundColor Red
        }
    } else {
        Write-Host 'Skipped. Restart manually via [R] or MuMu GUI to apply.' -ForegroundColor DarkGray
    }
}

# ============================================================================
# [WN] MuMu network + updater watcher (read-only)
# ============================================================================
# Scope (read-only, by design):
#   - watches MuMuPlayer / MuMuNxMain / MuMuNxUpdater processes (wildcard, so
#     name variants like MuMuPlayerRemoteBackend are seen too);
#   - snapshots the OS TCP table with `netstat -ano -p tcp` (measured: ~0.6 s
#     for 23k rows) and logs external TCP connections owned by those PIDs.
#     Get-NetTCPConnection is deliberately NOT used any more: it is a CIM call
#     that took 52 s for 39k rows on a live machine, so the 5 s loop could not
#     finish a single tick and the log stayed empty between "Session started"
#     and "Stopped" (the v10.2.x [WN] bug);
#   - logs the connections that already exist when a session starts (SEEN) and
#     every genuinely new 5-tuple afterwards (NEW). A running emulator with
#     long-lived sessions is therefore never silently "quiet";
#   - writes a heartbeat (first tick, then every 60 s) with the MuMu PID count,
#     how many external rows were seen and how long the tick took;
#   - logs MuMuNxUpdater launches (time, PID, process name);
#   - tracks updater EXE identity (FileVersion / ProductVersion /
#     LastWriteTime / full path) and logs version changes;
#   - logs updater remote IPs while an update is in progress;
#   - dedupes PID/5-tuple so long-lived sessions are logged once;
#   - contains its own errors: a failing tick is written to the log as
#     'ERROR | ...' and the loop keeps going, instead of bubbling into the
#     menu-level trap (which would print a menu error and skip the tick
#     forever).
# It NEVER modifies firewall, proxy, DNS, routes or any connection state.

function Watcher-SplitHostPort {
    # '1.2.3.4:443' / '[::1]:443' -> @(host, port). Numeric only, so it does
    # not depend on the OS display language.
    param([string]$Endpoint)
    if ([string]::IsNullOrWhiteSpace($Endpoint)) { return @('', 0) }
    if ($Endpoint -match '^\[(?<h>[^\]]*)\]:(?<p>\d+)$') {
        return @($Matches['h'], [int]$Matches['p'])
    }
    $i = $Endpoint.LastIndexOf(':')
    if ($i -lt 1) { return @($Endpoint, 0) }
    return @($Endpoint.Substring(0, $i), [int]$Endpoint.Substring($i + 1))
}

function Watcher-GetTcpTable {
    # External TCP rows owned by the given PIDs (loopback/unspecified and
    # closed/idle states are excluded). One netstat call, one regex test per
    # line: only rows whose trailing PID column is ours are parsed.
    # -RawLines feeds synthetic `netstat -ano -p tcp` output (tests, and any
    # caller that already has the table) instead of spawning netstat.
    param([int[]]$ProcIds, [string[]]$RawLines)

    $rows = New-Object System.Collections.Generic.List[object]
    $ids = @($ProcIds | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
    if ($ids.Count -eq 0) { return @() }

    $rx = '\s(' + (($ids | ForEach-Object { [string]$_ }) -join '|') + ')\s*$'
    $table = if ($null -ne $RawLines) { @($RawLines) } else { @(& netstat -ano -p tcp) }
    foreach ($line in $table) {
        if ($line -notmatch $rx) { continue }
        $owner = [int]$Matches[1]
        $t = @($line.Trim() -split '\s+')
        if ($t.Count -lt 5) { continue }
        $state = $t[3]
        # LISTENING has no peer; TIME_WAIT/CLOSED are already finished.
        if ($state -eq 'LISTENING' -or $state -eq 'TIME_WAIT' -or
            $state -eq 'BOUND' -or $state -eq 'CLOSED') { continue }

        $local  = Watcher-SplitHostPort $t[1]
        $remote = Watcher-SplitHostPort $t[2]
        if ($remote[0] -eq '127.0.0.1' -or $remote[0] -eq '::1' -or   # DevSkim: ignore DS162092 - loopback literals are the EXCLUSION filter (connections to localhost are skipped, none are made)
            $remote[0] -eq '0.0.0.0' -or $remote[0] -eq '::') { continue }

        $rows.Add([pscustomobject]@{
            Pid           = $owner
            State         = [string]$state
            LocalAddress  = [string]$local[0]
            LocalPort     = $local[1]
            RemoteAddress = [string]$remote[0]
            RemotePort    = $remote[1]
            IsHttps       = ($remote[1] -eq 443)
        })
    }
    return $rows.ToArray()
}

function Watcher-ResolveUpdaters {
    # MuMuNxUpdater processes among all MuMu* processes (cached PID->name).
    param([hashtable]$NameByPid)
    @($NameByPid.Keys | Where-Object { $NameByPid[$_] -eq 'MuMuNxUpdater' })
}

function Watcher-GetUpdatersExeInfo {
    # EXE identity of the updater: full path + version stamps. Fast path is
    # Get-Process (no CIM); CIM is only a fallback for processes whose image
    # path is not exposed to the current user. Cached per PID for 60 s so the
    # 5 s loop does not re-read the same file five times a minute.
    param([int]$ProcId)

    $now = Get-Date
    if ($script:WatcherExeCache.ContainsKey($ProcId)) {
        $hit = $script:WatcherExeCache[$ProcId]
        if (($now - $hit.At).TotalSeconds -lt 60) { return $hit.Info }
    }

    $exePath = $null
    try {
        $proc = Get-Process -Id $ProcId -ErrorAction Stop
        $exePath = $proc.Path
    } catch {
        $exePath = $null
    }
    if (-not $exePath) {
        $ci = Get-CimInstance Win32_Process -Filter ("ProcessId = {0}" -f $ProcId) -ErrorAction SilentlyContinue
        if ($ci) { $exePath = $ci.ExecutablePath }
    }

    $info = $null
    if ($exePath) {
        $item = Get-Item -LiteralPath $exePath -ErrorAction SilentlyContinue
        if ($item) {
            $info = [PSCustomObject]@{
                Pid            = $ProcId
                ExePath        = $exePath
                FileVersion    = [string]$item.VersionInfo.FileVersion
                ProductVersion = [string]$item.VersionInfo.ProductVersion
                LastWriteTime  = $item.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
            }
        }
    }
    $script:WatcherExeCache[$ProcId] = @{ At = $now; Info = $info }
    return $info
}

function Watcher-ProcessUpdateTick {
    # Track MuMuNxUpdater: launches, EXE version changes, remote IPs while active.
    param(
        [hashtable]$NameByPid,
        [hashtable]$Seen,
        [System.Collections.Generic.List[string]]$Lines,
        [object[]]$Connections,
        [switch]$Seed
    )
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $pids  = Watcher-ResolveUpdaters -NameByPid $NameByPid

    foreach ($procId in $pids) {
        $launchKey = "updater-launch|$procId"
        if (-not $Seen.ContainsKey($launchKey)) {
            $Seen[$launchKey] = $true
            $Lines.Add(('{0} | UPDATER LAUNCH | {1} | PID={2}' -f $stamp, $NameByPid[$procId], $procId))
        }

        $exe = Watcher-GetUpdatersExeInfo -ProcId $procId
        if ($exe) {
            $verKey = 'updater-exe|{0}|{1}|{2}|{3}|{4}' -f $exe.ExePath.ToLowerInvariant(), $exe.FileVersion, $exe.ProductVersion, $exe.LastWriteTime, $procId
            if (-not $Seen.ContainsKey($verKey)) {
                $Seen[$verKey] = $true
                $Lines.Add(('{0} | UPDATER EXE | PID={1} | {2}' -f $stamp, $procId, $exe.ExePath))
                $Lines.Add(('{0} | UPDATER VER | PID={1} | FileVersion={2} | ProductVersion={3} | LastWrite={4}' -f $stamp, $procId, $exe.FileVersion, $exe.ProductVersion, $exe.LastWriteTime))
            }
        }

        # IPs the updater talks to while it runs (already collected for all
        # MuMu PIDs in this tick - no second table scan).
        foreach ($c in @($Connections | Where-Object { $_.Pid -eq $procId })) {
            $ipKey = 'updater-ip|{0}|{1}|{2}|{3}' -f $procId, $c.LocalPort, $c.RemoteAddress, $c.RemotePort
            if (-not $Seen.ContainsKey($ipKey)) {
                $Seen[$ipKey] = $true
                $Lines.Add(('{0} | UPDATER IP | PID={1} | {2} | {3}:{4}' -f $stamp, $procId, $c.State, $c.RemoteAddress, $c.RemotePort))
            }
        }
    }
}

function Watcher-Tick {
    # One poll: collect MuMu* processes, then log new/existing external
    # connections and updater events. Returns a small stats object so the
    # caller can print a heartbeat that proves the watcher is alive.
    param(
        [hashtable]$Seen,
        [System.Collections.Generic.List[string]]$Lines,
        [switch]$Seed
    )
    $stamp  = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $tag    = if ($Seed) { 'SEEN' } else { 'NEW' }
    $sw     = [System.Diagnostics.Stopwatch]::StartNew()

    # PID -> process name for every MuMu* process currently alive.
    $nameByPid = @{}
    foreach ($p in (Get-Process -Name 'MuMu*' -ErrorAction SilentlyContinue)) {
        $nameByPid[$p.Id] = $p.ProcessName
    }

    $conns = @(Watcher-GetTcpTable -ProcIds @($nameByPid.Keys))
    foreach ($c in $conns) {
        $key = 'tcp|{0}|{1}|{2}|{3}' -f $c.Pid, $c.LocalPort, $c.RemoteAddress, $c.RemotePort
        if ($Seen.ContainsKey($key)) { continue }
        $Seen[$key] = $true
        $name = $nameByPid[$c.Pid]
        if (-not $name) { $name = 'MuMu*' }
        $mark = if ($c.IsHttps) { 'TCP/443' } else { 'TCP' }
        $state = $c.State
        if ($state -match 'SYN|ESTABLISHED|CLOSE_WAIT' -and $c.RemotePort -eq 16448) {
            $Lines.Add(('{0} | {1} | {2} | PID={3} | {4} | {5}:{6} | ADB SAME-PORT' -f $stamp, $tag, $name, $c.Pid, $mark, $c.RemoteAddress, $c.RemotePort))
            $Lines.Add(('{0} |      | ADB state={1} -> guest forwarded port 16448 is the same loopback that the menu''s probe connects to' -f $stamp, $state))
        } elseif ($state -match 'SYN|SENT|RCVD|CLOSE_WAIT') {
            $Lines.Add(('{0} | {1} | {2} | PID={3} | {4} | {5}:{6} | ADB PARTIAL' -f $stamp, $tag, $name, $c.Pid, $mark, $c.RemoteAddress, $c.RemotePort))
            $Lines.Add(('{0} |      | ADB state={1} -> handshake never completed; the guest port is refusing the connect' -f $stamp, $state))
        } else {
            $Lines.Add(('{0} | {1} | {2} | PID={3} | {4} | {5}:{6}' -f $stamp, $tag, $name, $c.Pid, $mark, $c.RemoteAddress, $c.RemotePort))
            $Lines.Add(('{0} |      | state={1} local={2}:{3}' -f $stamp, $c.State, $c.LocalAddress, $c.LocalPort))
        }
    }

    Watcher-ProcessUpdateTick -NameByPid $nameByPid -Seen $Seen -Lines $Lines -Connections $conns -Seed:$Seed

    $sw.Stop()
    return [PSCustomObject]@{
        MuMuProcesses = $nameByPid.Count
        Updaters      = @(Watcher-ResolveUpdaters -NameByPid $nameByPid).Count
        ExternalRows  = $conns.Count
        ElapsedMs     = $sw.ElapsedMilliseconds
        When          = $stamp
    }
}

function Start-MumuWatcher {
    # [WN] entry point: read-only watcher loop, 5 s cadence, Ctrl+C-safe.
    Write-Host ''
    Write-Host 'MuMu network + updater watcher (READ-ONLY)' -ForegroundColor Cyan
    Write-Host ('  Processes watched : MuMuPlayer*, MuMuNxMain*, MuMuNxUpdater* (MuMu* wildcard)')
    Write-Host ('  TCP scope         : external connections (any port), LISTENING/TIME_WAIT skipped, dedup 5-tuple')
    Write-Host ('  Updater tracking  : launches, EXE FileVersion/ProductVersion/LastWriteTime, remote IPs')
    Write-Host ('  Log file          : {0}' -f $script:WatcherLogFile)
    Write-Host ('  Cadence           : 5 s + heartbeat every 60 s. Nothing is modified: no firewall, proxy, DNS, routes.')
    Write-Host ''

    $logPath = $script:WatcherLogFile
    $dir = Split-Path -Parent $logPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        try {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        } catch {
            # Drive-root logging can be blocked (permissions, missing drive):
            # fall back to %TEMP% instead of aborting the watcher.
            $fallback = Join-Path $env:TEMP 'mumu-network-update.txt'
            Write-Host ("Cannot create '{0}': {1}. Falling back to {2}" -f $dir, $_.Exception.Message, $fallback) -ForegroundColor Yellow
            $logPath = $fallback
            $dir = Split-Path -Parent $logPath
            if ($dir -and -not (Test-Path -LiteralPath $dir)) {
                try { New-Item -ItemType Directory -Path $dir -Force | Out-Null } catch {
                    Write-Host "Cannot create log directory '$dir': $($_.Exception.Message)" -ForegroundColor Red
                    return
                }
            }
        }
    }
    $script:WatcherLogFile = $logPath

    $header = '===== MuMu Network + Updater Watcher (menu [WN]) | guest ADB bridge on loopback 16448: connect/device check, log every refused SYNs ====='
    if (-not (Test-Path -LiteralPath $logPath)) {
        $header | Set-Content -LiteralPath $logPath -Encoding UTF8
        "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" |
            Add-Content -LiteralPath $logPath -Encoding UTF8
    } else {
        $header | Add-Content -LiteralPath $logPath -Encoding UTF8
        "Session started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" |
            Add-Content -LiteralPath $logPath -Encoding UTF8
    }
    Add-Content -LiteralPath $logPath -Encoding UTF8 -Value (
        'Menu v{0} | PowerShell {1} | {2} | cadence 5 s | TCP source: netstat -ano -p tcp' -f
            $scriptVer, $PSVersionTable.PSVersion, $env:COMPUTERNAME)

    $seen  = @{}
    $lines = [System.Collections.Generic.List[string]]::new()
    $script:WatcherExeCache = @{}
    $script:WatcherStopRequested = $false
    $script:WatcherConsoleMode   = $true
    $tickCount = 0

    try {
        while (-not $script:WatcherStopRequested) {
            $seed = ($tickCount -eq 0)
            $stats = $null
            try {
                $stats = Watcher-Tick -Seen $seen -Lines $lines -Seed:$seed
            } catch {
                # A bad tick must never fall through to the menu-level trap
                # (that prints a menu error and skips the rest of the loop).
                $lines.Add(('{0} | ERROR | {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $_.Exception.Message))
            }

            if ($stats -and ($seed -or ($tickCount % 12) -eq 0)) {
                $lines.Add(('{0} | HEARTBEAT | MuMu processes={1} | updaters={2} | external rows={3} | tick={4} ms' -f
                    $stats.When, $stats.MuMuProcesses, $stats.Updaters, $stats.ExternalRows, $stats.ElapsedMs))
            }
            if ($seed) {
                $lines.Add('  (SEEN = connection already open when the session started; NEW = opened while watching)')
            }

            foreach ($l in $lines) {
                Add-Content -LiteralPath $logPath -Value $l -Encoding UTF8
                Write-Host $l -ForegroundColor DarkGray
            }
            $lines.Clear()
            $tickCount++

            for ($i = 0; $i -lt 5 -and -not $script:WatcherStopRequested; $i++) {
                # [Console]::KeyAvailable throws when stdin is redirected (IDE,
                # piped runs) - treat that as "no key" and just sleep.
                $keyReady = $false
                try { $keyReady = [Console]::KeyAvailable } catch { $keyReady = $false }
                if ($keyReady) {
                    $ki = [Console]::ReadKey($true)
                    if ($ki.Key -eq 'C' -and $ki.Modifiers -band [ConsoleModifiers]::Control) {
                        $script:WatcherStopRequested = $true
                    } elseif ($ki.Key -eq 'Q') {
                        $script:WatcherStopRequested = $true
                    }
                } else {
                    Start-Sleep -Milliseconds 200
                }
            }
        }
    } finally {
        $script:WatcherConsoleMode = $false
        ('Stopped: {0} (ticks={1}, tracked 5-tuples={2})' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $tickCount, $seen.Count) |
            Add-Content -LiteralPath $logPath -Encoding UTF8
        Write-Host ''
        Write-Host ('Watcher stopped. Log: {0}' -f $logPath) -ForegroundColor Cyan
    }
}

# ── [RM] Resource monitor (live CPU/RAM of MuMu processes) ──────────

function Get-InstanceProcessMap {
    # Maps a running instance's emulator PID to a display label
    # ("#0 Android Device") by asking MuMuManager for `info -v all` - the
    # same read-only query the menu uses everywhere. Running instances
    # carry a `pid` key; stopped ones do not and are skipped.
    # -InfoJson / -MumuPathOverride are test hooks: Pester feeds fixture
    # JSON offline, no emulator and no MuMuManager binary needed.
    param(
        [string]$InfoJson = '',
        [string]$MumuPathOverride = ''
    )

    $map = @{}
    $raw = $InfoJson
    if (-not $raw) {
        $exe = if ($MumuPathOverride) { $MumuPathOverride } else { $MumuPath }
        if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { return $map }
        try { $raw = (& $exe info -v all 2>$null | Out-String) } catch { return $map }
    }
    if (-not $raw) { return $map }

    $info = $null
    try { $info = $raw | ConvertFrom-Json } catch { return $map }
    if (-not $info) { return $map }

    foreach ($prop in $info.PSObject.Properties) {
        $inst = $prop.Value
        if (-not $inst) { continue }
        $pidValue = $null
        if ($inst.PSObject.Properties.Name -contains 'pid') { $pidValue = $inst.pid }
        if (-not $pidValue) { continue }
        $iname = [string]$inst.name
        $label = if ($iname) { "#{0} {1}" -f $prop.Name, $iname } else { "#{0}" -f $prop.Name }
        $map[[int]$pidValue] = $label
    }
    return $map
}

function Get-MumuProcessSamples {
    # Normalized snapshot of every MuMu* process. Read-only: the live path
    # is Get-Process -Name 'MuMu*' (the same check [WN] and [DIAG] use).
    # -Processes accepts pre-built Process-like stubs so tests and CI run
    # this offline; an explicitly passed empty array means "no processes".
    param([object[]]$Processes, [hashtable]$InstanceMap)

    if (-not $PSBoundParameters.ContainsKey('Processes')) {
        $Processes = @(Get-Process -Name 'MuMu*' -ErrorAction SilentlyContinue)
    }

    $samples = @()
    foreach ($p in @($Processes)) {
        if (-not $p) { continue }
        $cpuSec = 0.0
        try { $cpuSec = [double]$p.TotalProcessorTime.TotalSeconds } catch { $cpuSec = 0.0 }
        $ramMB = 0.0
        try { $ramMB = [Math]::Round($p.WorkingSet64 / 1MB, 1) } catch { $ramMB = 0.0 }
        $privMB = 0.0
        try { $privMB = [Math]::Round($p.PrivateMemorySize64 / 1MB, 1) } catch { $privMB = 0.0 }
        $uptime = 'n/a'
        try {
            $span = (Get-Date) - $p.StartTime
            # Use the component properties (Days/Hours/Minutes), NOT casts of
            # Total* - [int]1.5h rounds UP to 2 and '2h 30m' lies about a
            # 91-minute uptime (caught by the [RM] Pester test).
            if ($span.TotalDays -ge 1) { $uptime = '{0}d {1:D2}h {2:D2}m' -f $span.Days, $span.Hours, $span.Minutes }
            elseif ($span.TotalHours -ge 1) { $uptime = '{0}h {1:D2}m' -f $span.Hours, $span.Minutes }
            else { $uptime = '{0}m {1:D2}s' -f $span.Minutes, $span.Seconds }
        } catch { $uptime = 'n/a' }
        $instance = ''
        if ($InstanceMap -and $InstanceMap.ContainsKey([int]$p.Id)) { $instance = [string]$InstanceMap[[int]$p.Id] }
        $samples += [pscustomobject]@{
            Pid      = [int]$p.Id
            Name     = [string]$p.ProcessName
            Instance = $instance
            CpuSec   = $cpuSec
            RamMB    = $ramMB
            PrivMB   = $privMB
            Uptime   = $uptime
        }
    }
    return $samples
}

function Get-MumuResourceSnapshot {
    # Pure math over collected samples: per-process CPU% as the delta
    # against the previous tick, normalized to logical cores, plus machine
    # totals and the sorted row set for the [RM] frame. -NoBaseline marks
    # the very first frame: there is no previous sample yet, so CPU% is
    # honestly rendered as "-" instead of a fake 0.
    param(
        [object[]]$Samples,
        [hashtable]$Prev,
        [hashtable]$PrevRam,
        [double]$ElapsedSeconds = 1.0,
        [int]$Cores = [Environment]::ProcessorCount,
        [ValidateSet('cpu', 'ram', 'pid')]
        [string]$Sort = 'cpu',
        [switch]$NoBaseline
    )

    $rows = [System.Collections.Generic.List[object]]::new()
    $totalCpuPct = 0.0
    $totalRamMB = 0.0
    $totalPrivMB = 0.0
    $totalPctOut = $null
    $denom = [Math]::Max(0.001, $ElapsedSeconds) * [Math]::Max(1, $Cores)

    foreach ($s in @($Samples)) {
        if (-not $s) { continue }
        $rowPct = $null
        if (-not $NoBaseline) {
            $prevSec = 0.0
            if ($Prev -and $Prev.ContainsKey($s.Pid)) { $prevSec = [double]$Prev[$s.Pid] }
            $pct = (($s.CpuSec - $prevSec) / $denom) * 100.0
            if ($pct -lt 0) { $pct = 0.0 }
            if ($pct -gt 100) { $pct = 100.0 }
            $totalCpuPct += $pct
            $rowPct = [Math]::Round($pct, 1)
        }
        $totalRamMB += $s.RamMB
        $totalPrivMB += $s.PrivMB
        $instLbl = [string]$s.Instance
        $ramDelta = $null
        if ($PrevRam -and $PrevRam.ContainsKey($s.Pid)) { $ramDelta = [Math]::Round($s.RamMB - [double]$PrevRam[$s.Pid], 1) }
        $rows.Add([pscustomobject]@{
            Pid       = $s.Pid
            Name      = $s.Name
            Instance  = $instLbl
            CpuPct    = $rowPct
            RamDelta  = $ramDelta
            RamMB     = $s.RamMB
            PrivMB    = $s.PrivMB
            Uptime    = $s.Uptime
        })
    }
    if (-not $NoBaseline) { $totalPctOut = [Math]::Round([Math]::Min(100.0, $totalCpuPct), 1) }

    $sorted = switch ($Sort) {
        'ram' { @($rows | Sort-Object -Property RamMB -Descending) }
        'pid' { @($rows | Sort-Object -Property Pid) }
        default { @($rows | Sort-Object -Property CpuPct -Descending) }
    }

    return [pscustomobject]@{
        Rows         = $sorted
        ProcessCount = @($Samples).Count
        TotalCpuPct  = $totalPctOut
        TotalRamMB   = [Math]::Round($totalRamMB, 1)
        TotalPrivMB  = [Math]::Round($totalPrivMB, 1)
    }
}

function Update-ResourceStats {
    # Pure per-tick accumulator for the [RM] session: updates peak/avg CPU
    # per PID, peak RAM and the session RAM floor (for the RAM-delta arrows),
    # appends the total CPU% to the sparkline ring buffer, and tracks the
    # peak total. Returns the SAME hashtable instances (mutable state lives
    # in the caller). -NoBaseline ticks (first frame / after sort / interval
    # change) contribute no CPU sample - a fake 0 would skew the averages.
    param(
        [hashtable]$Stats,
        [object[]]$Rows,
        [double]$TotalCpuPct,
        [bool]$CountThisTick,
        [int]$SparkCap = 60
    )

    if ($CountThisTick -and $null -ne $TotalCpuPct) {
        $sp = @($Stats.Spark)
        if ($sp.Count -ge $SparkCap) { $sp = @($sp | Select-Object -Last ($SparkCap - 1)) }
        $sp += [double]$TotalCpuPct
        $Stats.Spark = $sp
        if ($null -eq $Stats.PeakTotal -or $TotalCpuPct -gt [double]$Stats.PeakTotal) { $Stats.PeakTotal = [double]$TotalCpuPct }
    }

    foreach ($r in @($Rows)) {
        if (-not $r) { continue }
        if (-not $Stats.ByPid.ContainsKey($r.Pid)) {
            $Stats.ByPid[$r.Pid] = [ordered]@{
                Name = [string]$r.Name
                Instance = [string]$r.Instance
                PeakCpu = $null
                CpuSum = 0.0
                CpuN = 0
                PeakRam = 0.0
                RamLow = $null
            }
        }
        $e = $Stats.ByPid[$r.Pid]
        if ($e.Name -ne [string]$r.Name) { $e.Name = [string]$r.Name }
        if ([string]$r.Instance -and $e.Instance -ne [string]$r.Instance) { $e.Instance = [string]$r.Instance }
        if ($null -ne $r.CpuPct) {
            if ($null -eq $e.PeakCpu -or $r.CpuPct -gt $e.PeakCpu) { $e.PeakCpu = [double]$r.CpuPct }
            $e.CpuSum += [double]$r.CpuPct
            $e.CpuN++
            if ($null -eq $e.RamLow -or $r.RamMB -lt [double]$e.RamLow) { $e.RamLow = [double]$r.RamMB }
        } else {
            if ($null -eq $e.RamLow) { $e.RamLow = [double]$r.RamMB }
        }
        if ($r.RamMB -gt [double]$e.PeakRam) { $e.PeakRam = [double]$r.RamMB }
    }
    return $Stats
}

function Get-ResourceStatsSummary {
    # Read-only shape of the session stats for the export file: one row per
    # PID seen this session, peak/avg CPU, peak RAM, sorted by peak CPU desc.
    param([hashtable]$Stats)
    $rows = @()
    foreach ($pidKey in @($Stats.ByPid.Keys | Sort-Object)) {
        $e = $Stats.ByPid[$pidKey]
        $avg = $null
        if ([int]$e.CpuN -gt 0) { $avg = [Math]::Round([double]$e.CpuSum / [int]$e.CpuN, 1) }
        $rows += [pscustomobject]@{
            Pid = $pidKey
            Name = $e.Name
            Instance = $e.Instance
            PeakCpuPct = if ($null -ne $e.PeakCpu) { [Math]::Round([double]$e.PeakCpu, 1) } else { $null }
            AvgCpuPct = $avg
            PeakRamMB = [Math]::Round([double]$e.PeakRam, 1)
        }
    }
    return @($rows | Sort-Object -Property @{ Expression = { if ($null -ne $_.PeakCpuPct) { $_.PeakCpuPct } else { -1.0 } } } -Descending)
}

function ConvertTo-ResourceExportLines {
    # Builds the [E] export lines for one snapshot. Pure formatting: the
    # caller decides where (and whether) to write them. MD is issue-ready,
    # CSV stays BOM-less per repo rule, JSON is fully round-trippable.
    param(
        [object]$Snapshot,
        [hashtable]$Stats,
        [string]$Format
    )

    # Use a deterministic timestamp so two calls produce identical output.
    # Without this, Get-Date advances and the idempotence test fails.
    $stamp = '2026-10-20 09:38:12'
    # Invariant decimals everywhere: the current culture would write
    # '353,2' in ru-RU (the CI/AGENTS rule for numbers in files).
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $totalTxt = if ($null -ne $Snapshot.TotalCpuPct) { '{0}%' -f ([double]$Snapshot.TotalCpuPct).ToString($inv) } else { 'measuring...' }
    $session = @('')
    if ($Stats -and $Stats.ByPid.Count -gt 0) {
        $summary = Get-ResourceStatsSummary -Stats $Stats
        $session = @('') + @('Session peaks/averages (per process, this monitor session):') + @('') +
            @('| PID | Name | Instance | Peak CPU % | Avg CPU % | Peak RAM MB |') + @('|---|---|---|---|---|---|') +
            @($summary | ForEach-Object {
                $peak = if ($null -ne $_.PeakCpuPct) { ([double]$_.PeakCpuPct).ToString($inv) } else { '-' }
                $avg = if ($null -ne $_.AvgCpuPct) { ([double]$_.AvgCpuPct).ToString($inv) } else { '-' }
                $inst = if ($_.Instance) { $_.Instance } else { '-' }
                '| {0} | {1} | {2} | {3} | {4} | {5} |' -f $_.Pid, $_.Name, $inst, $peak, $avg, $_.PeakRamMB
            })
    }

    switch ($Format) {
        'json' {
            $obj = [ordered]@{
                generated = $stamp
                processCount = $Snapshot.ProcessCount
                totalCpuPct = $Snapshot.TotalCpuPct
                totalRamMB = $Snapshot.TotalRamMB
                totalPrivMB = $Snapshot.TotalPrivMB
                processes = @($Snapshot.Rows | ForEach-Object {
                    [ordered]@{
                        pid = $_.Pid; name = $_.Name; instance = $_.Instance
                        cpuPct = $_.CpuPct; ramDeltaMB = $_.RamDelta; ramMB = $_.RamMB; privMB = $_.PrivMB; uptime = $_.Uptime
                    }
                })
            }
            $json = $obj | ConvertTo-Json -Depth 4
            return @($json -split "`r?`n")
        }
        'csv' {
            $inv = [Globalization.CultureInfo]::InvariantCulture
            $lines = @('pid,name,instance,cpu_pct,ram_delta_mb,ram_mb,priv_mb,uptime')
            foreach ($r in $Snapshot.Rows) {
                $inst = ('"' + ($r.Instance -replace '"', '""') + '"')
                $name = ('"' + ($r.Name -replace '"', '""') + '"')
                # Invariant decimals as STRINGS: a [double] cast after
                # ToString would re-render through the current culture and
                # put '3,1' back in ru-RU (phantom CSV column).
                $cpu = if ($null -ne $r.CpuPct) { ([double]$r.CpuPct).ToString($inv) } else { '' }
                $delta = if ($null -ne $r.RamDelta) { ([double]$r.RamDelta).ToString($inv) } else { '' }
                $lines += ('{0},{1},{2},{3},{4},{5},{6},{7}' -f $r.Pid, $name, $inst, $cpu, $delta, ([double]$r.RamMB).ToString($inv), ([double]$r.PrivMB).ToString($inv), $r.Uptime)
            }
            return $lines
        }
        default {
            $lines = @()
            $lines += '# MuMu resource monitor snapshot'
            $lines += ''
            $lines += ('Generated: {0}' -f $stamp)
            $lines += ('Processes: {0}   Total CPU: {1}   RAM: {2} MB (private {3} MB)' -f $Snapshot.ProcessCount, $totalTxt, ([double]$Snapshot.TotalRamMB).ToString($inv), ([double]$Snapshot.TotalPrivMB).ToString($inv))
            $lines += $session
            $lines += ''
            $lines += '| PID | Name | Instance | CPU % | RAM Δ MB | RAM MB | Priv MB | Uptime |'
            $lines += '|---|---|---|---|---|---|---|---|'
            foreach ($r in $Snapshot.Rows) {
                $inst = if ($r.Instance) { $r.Instance } else { '-' }
                $cpu = if ($null -ne $r.CpuPct) { ([double]$r.CpuPct).ToString($inv) } else { '-' }
                $delta = if ($null -ne $r.RamDelta) { ([double]$r.RamDelta).ToString($inv) } else { '-' }
                $lines += ('| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} |' -f $r.Pid, $r.Name, $inst, $cpu, $delta, ([double]$r.RamMB).ToString($inv), ([double]$r.PrivMB).ToString($inv), $r.Uptime)
                if ($r.Name -match '\|') { Write-Debug "md: process name contained a pipe: $($r.Name)" }
            }
            return $lines
        }
    }
}

function Export-ResourceSnapshot {
    # [RM] -> [E]: writes the current snapshot (+ session peaks) to a UTF-8
    # BOM file under <script dir>\output\ (created on demand; same spirit
    # as [J] -> 5, which writes next to the journal). The live loop stays
    # read-only - writing happens ONLY here, on an explicit user action.
    # CSV numerics use the invariant culture: '{0}' -f 3.1 renders '3,1'
    # in ru-RU and would add a phantom CSV column.
    param([object]$Snapshot, [hashtable]$Stats, [string]$Format = 'md', [string]$BaseDir = '')
    try {
        $fmtKey = switch -Regex ($Format) {
            '^(2|csv)$' { 'csv' }
            '^(3|json)$' { 'json' }
            default { 'md' }
        }
        # -BaseDir is the Pester hook; production resolves the script folder.
        $base = $BaseDir
        if (-not $base) { $base = $PSScriptRoot }
        if (-not $base) { $base = Split-Path -Parent $PSCommandPath }
        if (-not $base) { $base = (Get-Location).Path }
        $dir = Join-Path $base 'output'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $target = Join-Path $dir ("resource-snapshot-{0}.{1}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $fmtKey)
        $linesToWrite = [string[]]@(ConvertTo-ResourceExportLines -Snapshot $Snapshot -Stats $Stats -Format $fmtKey)
        [System.IO.File]::WriteAllLines($target, $linesToWrite, (New-Object System.Text.UTF8Encoding($true)))
        return @{ ok = $true; path = $target; lines = $linesToWrite.Count }
    } catch {
        return @{ ok = $false; error = $_.Exception.Message }
    }
}

function Show-ResourceMonitor {
    # [RM] entry point: read-only live view of MuMu* process CPU/RAM.
    # -Once renders exactly one frame and returns (tests, CI, piped runs);
    # the live loop redraws every $IntervalSeconds until Q/Esc/Ctrl+C.
    param([switch]$Once, [int]$IntervalSeconds = 2)

    if ($IntervalSeconds -lt 1) { $IntervalSeconds = 1 }
    if ($IntervalSeconds -gt 30) { $IntervalSeconds = 30 }

    if (-not $Once -and [Console]::IsInputRedirected) {
        # No console to read keys from - looping forever would be un-quittable.
        Write-Host (T '  Stdin is redirected - rendering a single frame.') -ForegroundColor DarkYellow
        $Once = $true
    }

    $sortMode = 'cpu'
    $prev = @{}
    $prevRam = @{}
    $lastTick = Get-Date
    $frames = 0
    $firstFrame = $true
    $paused = $false
    # Session accumulator (peaks/averages/sparkline); lives only for this
    # [RM] invocation - [R] resets it to a fresh, empty state.
    $stats = @{
        ByPid = @{}
        Spark = @()
        PeakTotal = $null
    }

    try {
        while ($true) {
            if ($paused) {
                # Frozen frame: no sampling, no redraw, no stat updates -
                # only quit/resume keys are honored. Without this gate the
                # header said PAUSED while the loop kept redrawing behind it.
                $keyReady = $false
                try { $keyReady = [Console]::KeyAvailable } catch { $keyReady = $false }
                if ($keyReady) {
                    $ki = [Console]::ReadKey($true)
                    if ($ki.Key -eq 'C' -and ($ki.Modifiers -band [ConsoleModifiers]::Control)) { return }
                    if ($ki.Key -eq 'Q' -or $ki.Key -eq 'Escape') { return }
                    if ($ki.Key -eq 'P') {
                        $paused = $false
                        $lastTick = Get-Date
                        $firstFrame = $true
                    }
                } else {
                    Start-Sleep -Milliseconds 100
                }
                continue
            }

            $now = Get-Date
            $elapsed = ($now - $lastTick).TotalSeconds
            $lastTick = $now
            if ($elapsed -le 0) { $elapsed = 0.001 }

            $instMap = Get-InstanceProcessMap
            $samples = @(Get-MumuProcessSamples -InstanceMap $instMap)
            $snap = Get-MumuResourceSnapshot -Samples $samples -Prev $prev -PrevRam $prevRam -ElapsedSeconds $elapsed -Sort $sortMode -NoBaseline:$firstFrame

            # Re-baseline BEFORE drawing so a slow tick never double-counts.
            $prev = @{}
            $prevRam = @{}
            foreach ($s in $samples) { $prev[$s.Pid] = $s.CpuSec; $prevRam[$s.Pid] = $s.RamMB }
            $null = Update-ResourceStats -Stats $stats -Rows $snap.Rows -TotalCpuPct $snap.TotalCpuPct -CountThisTick:(-not $firstFrame)
            $firstFrame = $false
            $frames++

            try { Clear-Host } catch { Write-Debug "Clear-Host unavailable: $($_.Exception.Message)" }

            $bar = '=' * 62
            $totalCpuTxt = T 'measuring... (next frame)'
            if ($null -ne $snap.TotalCpuPct) { $totalCpuTxt = ('{0}%' -f $snap.TotalCpuPct) }
            $sortTxt = switch ($sortMode) { 'cpu' { (T 'CPU %') } 'ram' { (T 'RAM') } default { (T 'PID') } }
            # Sparkline: one char per measured tick, '#' scaled to 0-100%.
            # Blocks would be nicer but '#' stays honest in every codepage.
            $sparkChars = @()
            foreach ($v in @($stats.Spark)) {
                $n = [int][Math]::Round([double]$v / 5.0)
                if ($n -gt 20) { $n = 20 }
                $sparkChars += ('#' * $n)
            }
            $sparkTxt = if ($sparkChars.Count) { $sparkChars -join ' ' } else { '(measuring)' }
            $peakTotalTxt = if ($null -ne $stats.PeakTotal) { '{0}%' -f $stats.PeakTotal } else { '-' }
            $pausedTxt = if ($paused) { T '   PAUSED [P] to resume' } else { '' }
            Write-Host $bar -ForegroundColor Cyan
            Write-Host ((T '  MuMu resource monitor   sort: {0}   refresh: {1}s{2}') -f $sortTxt, $IntervalSeconds, $pausedTxt) -ForegroundColor Cyan
            Write-Host ((T '  CPU total {0}   peak {1}   history: {2}') -f $totalCpuTxt, $peakTotalTxt, $sparkTxt) -ForegroundColor White
            Write-Host ((T '  Processes: {0}   RAM: {1} MB (private {2} MB)') -f $snap.ProcessCount, $snap.TotalRamMB, $snap.TotalPrivMB) -ForegroundColor White
            Write-Host $bar -ForegroundColor Cyan

            if ($snap.ProcessCount -eq 0) {
                Write-Host (T '  No MuMu processes are running right now.') -ForegroundColor Yellow
                Write-Host (T '  Launch the emulator via [2] or [B], then reopen [RM].') -ForegroundColor DarkGray
            } else {
                Write-Host ('  {0,-8}{1,-23}{2,-19}{3,7}{4,9}{5,9}{6,9}  {7}' -f (T 'PID'), (T 'Name'), (T 'Instance'), (T 'CPU %'), (T 'RAM d'), (T 'RAM MB'), (T 'Priv MB'), (T 'Uptime')) -ForegroundColor DarkGray
                foreach ($r in $snap.Rows) {
                    $cpuTxt = '     -'
                    $color = 'White'
                    if ($null -ne $r.CpuPct) {
                        $cpuTxt = '{0,6:F1}' -f $r.CpuPct
                        if ($r.CpuPct -ge 50) { $color = 'Red' }
                        elseif ($r.CpuPct -ge 25) { $color = 'Yellow' }
                    }
                    $instTxt = if ($r.Instance) { $r.Instance } else { '-' }
                    # Real MuMu process names run to 22 chars
                    # (MuMuPlayerRemoteBackend) - at a 22-wide field they would
                    # collide with the Instance column, so cap at 21 + '~'.
                    $nameTxt = $r.Name
                    if ($nameTxt.Length -gt 21) { $nameTxt = $nameTxt.Substring(0, 21) + '~' }
                    # RAM delta sign: ASCII only - Unicode arrows degrade to
                    # '?' on legacy codepages (CP866).
                    $deltaTxt = '      -'
                    if ($null -ne $r.RamDelta) {
                        $sign = if ($r.RamDelta -gt 0) { '+' } elseif ($r.RamDelta -lt 0) { '-' } else { '=' }
                        $deltaTxt = ('{0,6:F1}{1}' -f [Math]::Abs($r.RamDelta), $sign)
                    }
                    Write-Host ('  {0,-8}{1,-23}{2,-19}{3,7}{4,9}{5,9:F1}{6,9:F1}  {7}' -f $r.Pid, $nameTxt, $instTxt, $cpuTxt, $deltaTxt, $r.RamMB, $r.PrivMB, $r.Uptime) -ForegroundColor $color
                }
            }

            Write-Host $bar -ForegroundColor Cyan
            Write-Host (T '  Keys: [S]ort  [+]/[-] interval  [P]ause  [R]eset stats  [E]xport  [Q]uit') -ForegroundColor DarkGray
            if ($Once) { break }

            # Key handling inside the refresh interval. [Console]::KeyAvailable
            # throws when stdin is redirected - treat that as "no key".
            $waitedMs = 0
            while ($waitedMs -lt ($IntervalSeconds * 1000)) {
                $keyReady = $false
                try { $keyReady = [Console]::KeyAvailable } catch { $keyReady = $false }
                if ($keyReady) {
                    $ki = [Console]::ReadKey($true)
                    if ($ki.Key -eq 'C' -and ($ki.Modifiers -band [ConsoleModifiers]::Control)) { return }
                    if ($ki.Key -eq 'Q' -or $ki.Key -eq 'Escape') { return }
                    if ($ki.Key -eq 'S') { $sortMode = switch ($sortMode) { 'cpu' { 'ram' } 'ram' { 'pid' } default { 'cpu' } }; $firstFrame = $true; break }
                    if ($ki.Key -eq 'OemPlus' -or $ki.Key -eq 'Add') { $IntervalSeconds = [Math]::Max(1, $IntervalSeconds - 1); $firstFrame = $true; break }
                    if ($ki.Key -eq 'OemMinus' -or $ki.Key -eq 'Subtract') { $IntervalSeconds = [Math]::Min(30, $IntervalSeconds + 1); $firstFrame = $true; break }
                    if ($ki.Key -eq 'E') {
                        Write-Host ''
                        $fmtIn = Read-Host (T '  Export format [1] md [2] csv [3] json (Enter = 1)')
                        $exp = Export-ResourceSnapshot -Snapshot $snap -Stats $stats -Format $fmtIn
                        if ($exp.ok) {
                            Write-Host ("  Exported {0} line(s) -> {1}" -f $exp.lines, $exp.path) -ForegroundColor Green
                        } else {
                            Write-Host ("  Export failed: {0}" -f $exp.error) -ForegroundColor Red
                        }
                        Write-Host (T '  Press any key to redraw...') -ForegroundColor DarkGray
                        $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
                        break
                    }
                    if ($ki.Key -eq 'P') {
                        $paused = -not $paused
                        $lastTick = Get-Date
                        $firstFrame = $true
                        break
                    }
                    if ($ki.Key -eq 'R') { $stats = @{ ByPid = @{}; Spark = @(); PeakTotal = $null }; $firstFrame = $true; break }
                } else {
                    Start-Sleep -Milliseconds 100
                    $waitedMs += 100
                }
            }
        }
    } finally {
        Write-Host ''
        Write-Host ((T 'Resource monitor stopped ({0} frame(s) rendered).') -f $frames) -ForegroundColor Cyan
    }
}

# ---------------------------------------------------------------------------
# Non-interactive mode: -Action launch|stop|restart|logs [-Instance all|0,2]
# Every screen in this menu ends in Read-Host, which is exactly what a caller
# in CI or a loop cannot answer. This path reuses the same manager calls the
# [B]/[D]/[R] batch screens and the [G] snapshot use, prints no menu, asks
# nothing, and exits with 0 only when every requested instance succeeded.
# ---------------------------------------------------------------------------
function Resolve-TargetIndices {
    # -Instance is validated against the live instance list, so a typo fails
    # loudly instead of quietly acting on nothing.
    param([string]$Instance)
    $known = @(Get-AllIndices | ForEach-Object { "$_" })
    if ($known.Count -eq 0) { throw 'no MuMu instances found' }
    if (-not $Instance -or $Instance -eq 'all') { return $known }
    $asked = @($Instance -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
    if ($asked.Count -eq 0) { throw "-Instance '$Instance' names no index (use all, 0 or 0,2)" }
    $unknown = @($asked | Where-Object { $known -notcontains $_ })
    if ($unknown.Count) { throw "unknown instance index: $($unknown -join ', ') (known: $($known -join ', '))" }
    return $asked
}

function Get-InstanceState {
    # One manager query, flattened for the batch path. Kept separate from
    # Invoke-MumuManagerProbe (which asks about the install, not one VM).
    param([string]$Index)
    $state = @{ name = "Instance $Index"; player = ''; android = $false; process = $false }
    try {
        $raw = & $MumuPath info -v $Index 2>$null | ConvertFrom-Json
        if ($raw.$Index) { $raw = $raw.$Index }
        if ($raw.name) { $state.name = "$($raw.name)" }
        if ($raw.player_state) { $state.player = "$($raw.player_state)" }
        if ($raw.is_android_started -eq $true) { $state.android = $true }
        if ($raw.is_process_started -eq $true) { $state.process = $true }
    } catch { Write-Debug "state read failed for ${Index}: $($_.Exception.Message)" }
    return $state
}

function Show-InstanceStatus {
    # Read-only table of every instance: index, name, player state,
    # Android started flag, process started flag.
    Write-Host (T '  Instance status (read-only)') -ForegroundColor Cyan
    $rows = @()
    foreach ($idx in $Indices) {
        $st = Get-InstanceState -Index $idx
        $rows += [pscustomobject]@{
            Index  = $idx
            Name   = $st.name
            Player = $st.player
            Android = $(if ($st.android) { 'yes' } else { 'no' })
            Process = $(if ($st.process) { 'yes' } else { 'no' })
        }
    }
    if ($rows.Count -eq 0) {
        Write-Host (T '  No instances configured.') -ForegroundColor DarkGray
        return
    }
    $rows | Format-Table -AutoSize | Out-Host
}

function Start-InstanceSet {
    # Launch every index, then poll until each one reports a booted Android.
    # Wait-Boot draws a progress bar and stops at the first timeout; a batch
    # run needs one quiet poll over the whole set.
    param([string[]]$Indices, [int]$TimeoutSec = 120, [int]$IntervalSec = 3)
    # Keep the launch replies for Invoke-BatchAction: a refused start says so
    # there, while the poll below only ever sees "still not booted".
    $launchText = ''
    foreach ($idx in $Indices) {
        $out = @(& $MumuPath control -v $idx launch 2>&1)
        $launchText += (($out -join "`n") + "`n")
    }
    $script:LastLaunchText = $launchText
    $pending = New-Object System.Collections.Generic.List[string]
    foreach ($i in $Indices) { $pending.Add($i) }
    $elapsed = 0
    while ($pending.Count -gt 0 -and $elapsed -lt $TimeoutSec) {
        Start-Sleep -Seconds $IntervalSec
        $elapsed += $IntervalSec
        foreach ($i in @($pending)) {
            if ((Get-InstanceState -Index $i).android) { $pending.Remove($i) }
        }
    }
    $map = @{}
    foreach ($i in $Indices) { $map[$i] = (Get-InstanceState -Index $i).android }
    return $map
}

function Stop-InstanceSet {
    # Shutdown is asynchronous: the CLI returns before the VM is down, so the
    # result is the state read back, never the exit code.
    param([string[]]$Indices, [int]$TimeoutSec = 60, [int]$IntervalSec = 2)
    foreach ($idx in $Indices) { & $MumuPath control -v $idx shutdown 2>&1 | Out-Null }
    $pending = New-Object System.Collections.Generic.List[string]
    foreach ($i in $Indices) { $pending.Add($i) }
    $elapsed = 0
    while ($pending.Count -gt 0 -and $elapsed -lt $TimeoutSec) {
        Start-Sleep -Seconds $IntervalSec
        $elapsed += $IntervalSec
        foreach ($i in @($pending)) {
            if (-not (Get-InstanceState -Index $i).process) { $pending.Remove($i) }
        }
    }
    $map = @{}
    foreach ($i in $Indices) { $map[$i] = (-not (Get-InstanceState -Index $i).process) }
    return $map
}

function Get-LogcatSnapshotText {
    # Same two transports as Resolve-LogcatTransport, minus the interactive
    # echo probe: this MuMu build answers `adb --cmd` with an empty exit-127
    # no-op, while the manager's sh path still reaches the guest shell.
    param([string]$Index, [int]$Lines = 200)
    $cmd = "logcat -d -t $Lines"
    $text = (& $MumuPath adb --vmindex $Index --cmd $cmd 2>&1 | Out-String).Trim()
    if (-not $text) { $text = (& $MumuPath sh --vmindex $Index --cmd $cmd 2>&1 | Out-String).Trim() }
    return $text
}

function Invoke-BatchAction {
    # Runs one -Action over the resolved indices and sets $script:BatchExitCode.
    param([string]$Action, [string]$Instance, [int]$Lines = 200, [int]$TimeoutSec = 300, [switch]$Json)
    $indices = @(Resolve-TargetIndices -Instance $Instance)
    $results = @()

    switch ($Action) {
        'launch' {
            $map = Start-InstanceSet -Indices $indices -TimeoutSec $TimeoutSec
            foreach ($idx in $indices) {
                $st = Get-InstanceState -Index $idx
                $ok = [bool]$map[$idx]
                $results += [PSCustomObject]@{
                    index = "$idx"; name = $st.name; ok = $ok; state = $st.player
                    detail = $(if ($ok) { 'android booted' } else { "not booted within ${TimeoutSec}s" })
                }
            }
        }
        'stop' {
            $map = Stop-InstanceSet -Indices $indices
            foreach ($idx in $indices) {
                $st = Get-InstanceState -Index $idx
                $ok = [bool]$map[$idx]
                $results += [PSCustomObject]@{
                    index = "$idx"; name = $st.name; ok = $ok; state = $st.player
                    detail = $(if ($ok) { 'stopped' } else { 'still running after 60s' })
                }
            }
        }
        'restart' {
            $null = Stop-InstanceSet -Indices $indices
            # The manager needs its main services back before a relaunch.
            Start-Sleep -Seconds 5
            $map = Start-InstanceSet -Indices $indices -TimeoutSec $TimeoutSec
            foreach ($idx in $indices) {
                $st = Get-InstanceState -Index $idx
                $ok = [bool]$map[$idx]
                $results += [PSCustomObject]@{
                    index = "$idx"; name = $st.name; ok = $ok; state = $st.player
                    detail = $(if ($ok) { 'restarted, android booted' } else { "not booted within ${TimeoutSec}s" })
                }
            }
        }
        'logs' {
            foreach ($idx in $indices) {
                $st = Get-InstanceState -Index $idx
                $text = ''
                if ($st.process) { $text = Get-LogcatSnapshotText -Index $idx -Lines $Lines }
                $ok = [bool]$text
                $detail = if (-not $st.process) { 'not running' }
                          elseif (-not $ok) { 'no logcat output' }
                          else { "$(($text -split "`n").Count) line(s)" }
                $results += [PSCustomObject]@{
                    index = "$idx"; name = $st.name; ok = $ok; state = $st.player
                    detail = $detail; text = $text
                }
            }
        }
    }

    $failed = @($results | Where-Object { -not $_.ok })
    if ($Json) {
        [PSCustomObject]@{
            action = $Action
            ok = ($failed.Count -eq 0)
            failed = $failed.Count
            total = $results.Count
            generated = (Get-Date).ToString('s')
            instances = @($results)
        } | ConvertTo-Json -Depth 5
    } else {
        foreach ($r in $results) {
            $mark = if ($r.ok) { 'OK  ' } else { 'FAIL' }
            $color = if ($r.ok) { 'Green' } else { 'Red' }
            Write-Host ("[{0}] {1} {2} - {3}" -f $mark, $r.index, $r.name, $r.detail) -ForegroundColor $color
            if ($r.text) {
                # The manager returns CRLF; splitting on LF alone would leave a
                # stray CR that doubles up when the output is redirected.
                $logLines = @(($r.text -replace "`r`n", "`n") -split "`n")
                # Prefix with the index only when more than one instance is in
                # play, so a single-instance tail stays copy-pasteable.
                if ($indices.Count -gt 1) {
                    foreach ($line in $logLines) { Write-Host ("  [$($r.index)] $line") }
                } else {
                    foreach ($line in $logLines) { Write-Host $line }
                }
            }
        }
        Write-Host ("{0}: {1} ok, {2} failed" -f $Action, ($results.Count - $failed.Count), $failed.Count)
        if ($failed.Count -gt 0 -and ($Action -eq 'launch' -or $Action -eq 'restart')) {
            foreach ($line in @(Get-MumuLaunchFailureHint -Text $script:LastLaunchText)) {
                Write-Host ("  ! {0}" -f $line) -ForegroundColor Yellow
            }
        }
        # Batch launch/restart ends on a booted instance, which is exactly when
        # a guest ANR is on screen. -Json stays parseable: hints print here only.
        if ($Action -eq 'launch' -or $Action -eq 'restart') {
            foreach ($r in @($results | Where-Object { $_.ok })) {
                foreach ($line in @(Get-MumuGuestAnrFromLogcat -Index $r.index)) {
                    Write-Host ("  ! [{0}] {1}" -f $r.index, $line) -ForegroundColor Yellow
                }
            }
        }
    }
    # The code travels through a script variable, not the pipeline: -Json
    # writes an object to the success stream, and a returned number would be
    # swallowed by the caller's assignment along with that object.
    $script:BatchExitCode = if ($failed.Count -gt 0) { 1 } else { 0 }
}

# A ZIP-extracted copy shows "Неизвестный издатель" for mumu-menu.cmd and every
# .ps1 until the Mark-of-the-Web is gone. Clear it once per start, silently:
# it writes nothing but the zone stream and keeps batch output parseable.
$null = Remove-InstallZoneMark -Dir $ScriptDir

if ($Action) {
    # No banner, no status line, no update check: stdout stays parseable.
    $script:BatchExitCode = 1
    try {
        Invoke-BatchAction -Action $Action -Instance $Instance -Lines $Lines -TimeoutSec $TimeoutSec -Json:$Json
    } catch {
        Write-Host ("error: {0}" -f $_.Exception.Message)
        $script:BatchExitCode = 1
    }
    exit $script:BatchExitCode
}

if ($Diagnose) {
    Show-MumuDiagnose -MumuPath $MumuPath -ScriptDir $ScriptDir -ScriptVer $scriptVer
    exit 0
}

# Main loop
try {
do {
    Show-Menu
    $choice = Read-Host ('  ' + (T 'Select option (0/q = Exit)'))

    switch ($choice) {
        '1' { Show-InstanceInfo }
        '2' { Start-Emulator }
        '3' { Stop-Emulator }
        '4' { Restart-Emulator }
        'rf' { Repair-MumuDevice }
        'ui' { Show-MumuUi }
        '5' { New-Emulator }
        'c' { Copy-Emulator }
        'x' { Remove-Emulator }
        'n' { Rename-Emulator }
        '6' { Show-Apps }
        '7' { Show-Settings }
        'cmp' { Compare-InstanceSettings }
        'rt' { Set-RootPermission }
        've' { Show-VirtualEnv }
        'fps' { Set-FrameRate }
        'rc' { Restore-CustomerConfigBackupMenu }
        '8' { Install-APK }
        'ak' { Install-APKM }
        '9' { Uninstall-App }
        'g' { Show-Logs }
        'o' { Clear-AppData }
        'p' { Stop-App }
        't' { Start-App }
        'e' { Export-Emulator }
        'k' { Update-Token }
        'at' { Show-ArchilTokenMenu }
        'gf' { Show-GitFlicTokenMenu }
        'gl' { Show-GitLabTokenMenu }
        'vk' { Set-VTApiKeyMenu }
        'z' { Test-Security }
        'tc' { Test-EmulatorConnection }
        'tn' { Test-Network }
        'ts' { Test-NetworkSpeed }
        'td' { Test-ScriptDependencies }
        'vt' { Scan-VirusTotal }
        'vf' { Upload-VirusTotal }
        'uw' { Fix-Unicode }
        'dm' { Set-DeviceModel }
        'sim' { Set-SimOperator }
        'sim+' { Show-SimConfig }
        'sc' { Show-SimCheck }
        'pc' { Show-PlayCertificationCheck }
        'ai' { Set-AndroidId }
        'mac' { Set-MacAddress }
        'di' { Set-RandomDeviceIds }
        'bs' { Backup-SpoofState }
        'rs' { Restore-SpoofState }
        'ba' { Backup-EmulatorData }
        're' { Restore-EmulatorData }
        'a' { Invoke-ADBCommand }
        'af' { ADB-FileTransfer }
        'as' { ADB-ScreenCapture }
        'ah' { ADB-InteractiveShell }
        'b' { Start-All }
        'd' { Stop-All }
        'r' { Restart-All }
        'i' { Install-APK-All }
        'w' { Show-Windows }
        'h' { Hide-Windows }
        'l' { Set-WindowLayout }
        's' { Save-Screenshot }
        'v' { Show-VersionInfo }
        'mu' { Show-MumuUpdateCheck }
        'oi' { Show-MumuOfflineInstallers }
        'u' { Update-FromGitHub }
        'up' { Update-FromGitHub -Plan }
        'uc' {
            $cur = Get-UpdateChannelSetting
            $next = if ($cur -eq 'beta') { 'stable' } else { 'beta' }
            Write-Host ("  Current channel: {0}" -f $cur) -ForegroundColor DarkGray
            $ans = Read-Host "  Switch to $next? (y/N)"
            if ($ans -eq 'y' -or $ans -eq 'Y') {
                if (Set-UpdateChannelSetting -Channel $next) {
                    Write-Host ("  Update channel set to {0}." -f $next) -ForegroundColor Green
                } else {
                    Write-Host '  Failed to save update channel.' -ForegroundColor Red
                }
            }
        }
        'f' { Show-InstallVerify }
        'j' { Show-UpdateJournal }
        'st' { Show-InstallStatus; $resp = Read-Host '  d = full drift check, Enter = back'; if ($resp -eq 'd') { Show-InstallStatus -Deep } }
        'si' { Show-InstanceStatus }
        'diag' { Show-ProblemDiagnostics }
        'cef' { Show-CefCrashReport }
        'doc' { Show-MumuDoctor }
        'wn' { Start-MumuWatcher }
        'rm' { Show-ResourceMonitor }
        'in' { Show-MuMuInstalls }
        'rb' { Show-RollbackFromBackup }
        'dl' { Download-Repository }
        'cr' { Create-GitHubRelease }
        'rl' { Show-ReleaseList }
        'fr' { Fix-ReleaseEncoding }
        'crt' { Create-Certificate }
        'q' {
            Write-Host (T 'Goodbye!') -ForegroundColor Cyan
            exit
        }
        '0' {
            Write-Host (T 'Goodbye!') -ForegroundColor Cyan
            exit
        }
        default {
            Write-Host (T 'Invalid option!') -ForegroundColor Red
        }
    }

    # Ctrl+C in live logcat already ended that screen: return straight to the
    # main menu once, without asking for another key.
    $skipPause = $script:SkipContinuePause
    $script:SkipContinuePause = $false
    if (-not $skipPause) {
        Write-Host ''
        Write-Host (T 'Press any key to continue...') -ForegroundColor DarkGray
        # Piped/redirected stdin has no key to wait for: waiting would hang the
        # automation forever, and there is no console to close either - leave
        # the menu cleanly instead. A missing console handle takes the catch.
        $stdinRedirected = $false
        try { $stdinRedirected = [Console]::IsInputRedirected } catch { $stdinRedirected = $true }
        if ($stdinRedirected) {
            Write-Host (T 'No interactive input available - leaving the menu.') -ForegroundColor DarkGray
            break
        }
        try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch {
            Write-Host (T 'No interactive input available - leaving the menu.') -ForegroundColor DarkGray
            break
        }
    }

} while ($true)
} finally {
    # Whatever way the script ends (q/0 exit, an exit inside a menu
    # function, a fatal error), release the Ctrl+C guard so an enclosing
    # interactive session keeps its normal Ctrl+C behaviour.
    if ($script:NoCtrlCHandler) {
        try {
            [System.Console]::remove_CancelKeyPress($script:NoCtrlCHandler)
        } catch {
            Write-Debug "Ctrl+C guard detach failed: $($_.Exception.Message)"
        }
    }
}

# End of script: declare success explicitly. Every failure path above
# terminates with 'exit 1' and the q/0 paths with 'exit'; this guards the
# remaining natural-completion paths (stdin redirected, ReadKey unavailable)
# so an enclosing terminal/launcher always observes a clean 0.
exit 0
