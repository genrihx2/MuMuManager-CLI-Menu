# mumu-menu-cmd

A thin Rust CLI facade over `mumu-menu.ps1` for automation and CI-friendly
instance operations. It does not reimplement any MuMu logic; it just
dispatches to PowerShell with the same verbs the interactive menu already
uses, and exposes a small machine-readable `status` output.

## Plug

> [:globe_with_meridians: Nuxt 3 starter archetype](https://nuxt.com/templates)
> helped shape the automation-facing layout here — a small CLI wrapper with
> explicit verbs, env-driven defaults, and one stable JSON shape for tooling.

## Install (no Rust needed)

Every GitHub release carries a ready Windows build, so you do not need Rust or
cargo:

- `mumu-menu-cmd-vX.Y.Z-windows-x64.exe`
- `mumu-menu-cmd-vX.Y.Z-windows-x64.exe.sha256`

Download both from the release page, check the hash, and run the `.exe` from
the repository root or from an install folder. The release workflow builds it
with `cargo build --release --target x86_64-pc-windows-gnu`.

## Build

```bash
cargo build --release --manifest-path cmd/mumu-menu-cmd/Cargo.toml
```

The binary lands in `cmd/mumu-menu-cmd/target/release/mumu-menu-cmd`
(`.exe` on Windows).

## Test

```bash
cargo test --manifest-path cmd/mumu-menu-cmd/Cargo.toml
cargo fmt --manifest-path cmd/mumu-menu-cmd/Cargo.toml --check
cargo clippy --manifest-path cmd/mumu-menu-cmd/Cargo.toml --all-targets -- -D warnings
```

## Run

```bash
./mumu-menu-cmd run
./mumu-menu-cmd run --once
./mumu-menu-cmd start --index 1 --restore
./mumu-menu-cmd wait --index 1 --timeout 120
./mumu-menu-cmd status --deep
```

## Verbs

- `run` — interactive menu (default).
- `run --once` — render the menu once and exit 0.
- `start [--index N] [--restore]` — launch the instance and wait for boot.
- `wait [--index N] [--timeout s]` — poll until `android_started`.
- `status` — JSON tree with script version, MuMu version, and per-instance state.

## Environment

| Variable | Meaning |
|---|---|
| `MUUMU_EXE` | path to `MuMuManager.exe` |
| `MUUMU_INDEX` | default instance index for verbs that need one |
| `MUUMU_RESTORE` | `"1"` enables `--restore` behaviour by default |

`mumu-menu-cmd` looks for `mumu-menu.ps1` starting from the working directory
and up to three parent levels. Run it from the repository root or from a
deployed install folder.

A bad `--index` or `MUUMU_INDEX` stops the command with exit code 1 and a
message that names the bad value, for example:

```
mumu-menu-cmd: invalid --index "x": not an integer: "x"
```

## Status output shape

`mumu-menu-cmd status` prints a JSON document like:

```json
{
  "scriptVersion": "v10.3.5",
  "muMuVersion": "10.3.5.0",
  "instances": [
    {
      "index": "1",
      "name": "Android Device 1",
      "playerState": "start_finished",
      "running": true,
      "androidStarted": true
    }
  ]
}
```

Unknown fields are ignored on input so tooling can read the shape without
being coupled to every optional field.
