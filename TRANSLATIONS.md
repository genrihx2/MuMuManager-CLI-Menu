# Translations (Russian language layer)

This project shows Russian text when `mumu-menu.ps1` runs in Russian mode.
English is the source language. All user-facing text goes through `T`.

## How translation works

- `T 'English text'` returns the Russian text from `$script:MenuRuPairs`.
- If no pair exists, `T` returns the original English text.
- `Write-Host` and `Read-Host` call `T` on any string they receive.
- Other helpers (for example `Write-ScreenFrame`) call `T` on their text.

## Add a dictionary pair

1. Open `mumu-menu.ps1`.
2. Find `$script:MenuRuPairs = @(`.
3. Add a new line before the closing `)`:

```powershell
@('English text', 'Russian text')
```

4. Keep the English text exactly as it appears in the code.
5. Keep leading and trailing spaces in the key. `T` keeps them.
6. Do not add duplicate keys. The CI check fails on duplicates.
7. If a line needs a trailing comment, put it after the closing `)`.

Example:

```powershell
@('Launch emulator:', 'Запуск эмулятора:')
```

## Wrap a dynamic string

Use a template with `{0}`, `{1}`, and so on. Pass the values with `-f`.

```powershell
Write-Host ((T 'Instance {0} started.') -f $index)
```

Do not build the string with variables first:

```powershell
# Wrong: T cannot find this key.
Write-Host (T "Instance $index started.")
```

For a conditional or multi-line message, wrap the whole template:

```powershell
Write-Host (T 'No spoof-state backups found.') -ForegroundColor Yellow
```

## List untranslated dynamic strings

```powershell
pwsh -NoProfile -File scripts/list-untranslated.ps1
```

Use this list to plan translation batches.

## Run the check

```powershell
pwsh -NoProfile -File tests/test-menu-language.ps1
```

The check fails when:
- a `T` literal has no matching pair in `$script:MenuRuPairs`, or
- a static `Write-Host` or `Read-Host` string is not wrapped in `T`.

## Tips

- Keep English text short and stable. Changing it breaks the pair.
- Test both languages: set `$script:MenuLang = 'ru'` and `'en'`.
- Run `tests/run-pester.ps1` before you push.