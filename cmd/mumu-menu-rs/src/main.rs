//
// mumu-menu-cmd - CLI facade for mumu-menu.ps1 (Rust port of cmd/mumu-menu-cmd).
//
// Build:
//   cargo build --manifest-path cmd/mumu-menu-rs/Cargo.toml --release
//
// Usage (pick exactly one top-level verb):
//   mumu-menu-cmd run            interactive menu (default)
//   mumu-menu-cmd run --once     one-shot mode: render menu once, exit 0
//   mumu-menu-cmd start [--index N] [--restore]   launch + wait for boot
//   mumu-menu-cmd wait [--index N] [--timeout s]  poll until android_started
//   mumu-menu-cmd status         machine-readable instance table (JSON)
//
// Environment:
//   MUUMU_EXE        path to MuMuManager.exe (defaults to an adjacent search)
//   MUUMU_INDEX      default instance index for verbs that need one
//   MUUMU_RESTORE    "1" enables --restore behaviour by default
//
// The behaviour is kept identical to the Go implementation in
// cmd/mumu-menu-cmd: same verbs, same flags, same messages, same exit codes.
// Both are thin dispatchers over the same PS invocation
// (`powershell -NoProfile -ExecutionPolicy Bypass -File mumu-menu.ps1 ...`).

use std::env;
use std::path::PathBuf;
use std::process::{Command, Stdio};

use serde::{Deserialize, Serialize};

fn main() {
    if let Err(err) = run(env::args().skip(1).collect()) {
        eprintln!("mumu-menu-cmd: {err}");
        std::process::exit(1);
    }
}

fn run(args: Vec<String>) -> Result<(), String> {
    let (verb, rest) = split_verb(&args)?;
    match verb.as_str() {
        "run" => run_menu(&rest),
        "start" => start_emulator(&rest),
        "wait" => wait_for_boot(&rest),
        "status" => status_tree(&rest),
        other => Err(format!(
            "unknown verb {other:?}; expected run|start|wait|status"
        )),
    }
}

fn split_verb(args: &[String]) -> Result<(String, Vec<String>), String> {
    let first = match args.first() {
        Some(v) => v,
        None => return Ok(("run".to_string(), Vec::new())),
    };
    match first.as_str() {
        "run" | "start" | "wait" | "status" => Ok((first.clone(), args[1..].to_vec())),
        "-h" | "--help" | "help" => {
            print_help();
            std::process::exit(0);
        }
        other => Err(format!(
            "unknown verb {other:?}; expected run|start|wait|status"
        )),
    }
}

fn print_help() {
    print!(
        r#"Usage: mumu-menu-cmd <verb> [options]

Verbs:
  run            Start the interactive menu (default).
  run --once     One-shot mode: render the menu once and exit 0.
  start [--index N] [--restore]
                 Launch the instance and wait for boot.
  wait [--index N] [--timeout s]
                 Poll until android_started (default timeout 120s).
  status         Print a machine-readable instance/status tree (JSON).

Environment:
  MUUMU_EXE      path to MuMuManager.exe
  MUUMU_INDEX    default instance index
  MUUMU_RESTORE  set to "1" to prefer --restore by default
"#
    );
}

fn ps_script_dir() -> Result<PathBuf, String> {
    let cwd = env::current_dir().map_err(|e| e.to_string())?;
    if cwd.join("mumu-menu.ps1").is_file() {
        return Ok(cwd);
    }
    // Fallback: walk up to 3 parent levels for a repo checkout.
    let mut dir = cwd.clone();
    for _ in 0..3 {
        if dir.join("mumu-menu.ps1").is_file() {
            return Ok(dir.clone());
        }
        match dir.parent() {
            Some(parent) if parent != dir => dir = parent.to_path_buf(),
            _ => break,
        }
    }
    Err(format!(
        "mumu-menu.ps1 not found under {} (set MUUMU_SCRIPT_DIR)",
        cwd.display()
    ))
}

fn ps_exe() -> Result<PathBuf, String> {
    for name in ["powershell", "pwsh"] {
        if let Some(path) = look_path(name) {
            return Ok(path);
        }
    }
    Err("neither powershell.exe nor pwsh.exe found on PATH".to_string())
}

/// Mirrors Go's exec.LookPath: try PATHEXT suffixes for every PATH entry.
fn look_path(name: &str) -> Option<PathBuf> {
    let path = env::var_os("PATH")?;
    let exts: Vec<String> = if cfg!(windows) {
        env::var("PATHEXT")
            .unwrap_or_else(|_| ".COM;.EXE;.BAT;.CMD".to_string())
            .split(';')
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect()
    } else {
        vec![String::new()]
    };
    for dir in env::split_paths(&path) {
        for ext in &exts {
            let candidate = dir.join(format!("{name}{ext}"));
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

fn build_ps_args(verb: &str, rest: &[String]) -> Result<Vec<String>, String> {
    let script_dir = ps_script_dir()?;
    let exe = ps_exe()?;

    let mut base: Vec<String> = vec![
        "-NoProfile".to_string(),
        "-ExecutionPolicy".to_string(),
        "Bypass".to_string(),
        "-File".to_string(),
        script_dir.join("mumu-menu.ps1").display().to_string(),
    ];

    match verb {
        "run" => {
            base.push("Run-Menu".to_string());
            if has_flag(rest, "--once") {
                base.push("--once".to_string());
            }
        }
        "start" => {
            base.push("Start-Emulator".to_string());
            let (idx, restore) = parse_start_flags(rest)?;
            if let Some(idx) = idx {
                base.push("--index".to_string());
                base.push(idx.to_string());
            }
            if restore {
                base.push("--restore".to_string());
            }
        }
        "wait" => {
            base.push("Wait-ForBoot".to_string());
            let (idx, timeout) = parse_wait_flags(rest)?;
            if let Some(idx) = idx {
                base.push("--index".to_string());
                base.push(idx.to_string());
            }
            if let Some(timeout) = timeout {
                base.push("--timeout".to_string());
                base.push(timeout.to_string());
            }
        }
        "status" => {
            base.push("Get-StatusTree".to_string());
            let (idx, deep) = parse_status_flags(rest)?;
            if let Some(idx) = idx {
                base.push("--index".to_string());
                base.push(idx.to_string());
            }
            if deep {
                base.push("--deep".to_string());
            }
        }
        _ => {}
    }

    let mut args = vec![exe.display().to_string()];
    args.extend(base);
    Ok(args)
}

fn run_menu(rest: &[String]) -> Result<(), String> {
    let args = build_ps_args("run", rest)?;
    run_ps(&args)
}

fn start_emulator(rest: &[String]) -> Result<(), String> {
    let args = build_ps_args("start", rest)?;
    run_ps(&args)
}

fn wait_for_boot(rest: &[String]) -> Result<(), String> {
    let args = build_ps_args("wait", rest)?;
    run_ps(&args)
}

fn status_tree(rest: &[String]) -> Result<(), String> {
    let args = build_ps_args("status", rest)?;
    let out = run_ps_output(&args)?;
    let rendered = render_status(&out)?;
    print!("{rendered}");
    Ok(())
}

fn run_ps(args: &[String]) -> Result<(), String> {
    let status = Command::new(&args[0])
        .args(&args[1..])
        .stdin(Stdio::inherit())
        .stdout(Stdio::inherit())
        .stderr(Stdio::inherit())
        .status()
        .map_err(|e| format!("{}: {e}", args[0]))?;
    if status.success() {
        Ok(())
    } else {
        Err(status.to_string())
    }
}

fn run_ps_output(args: &[String]) -> Result<String, String> {
    let output = Command::new(&args[0])
        .args(&args[1..])
        .output()
        .map_err(|e| format!("{}: {e}", args[0]))?;
    if !output.status.success() {
        let code = output.status.code().unwrap_or(1);
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!("ps exit {code}: {}", stderr.trim()));
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim().to_string())
}

/// Decodes the status JSON, drops unknown fields and re-encodes it with a
/// two-space indent - the same shape the Go implementation prints.
fn render_status(raw: &str) -> Result<String, String> {
    let st: StatusOutput =
        serde_json::from_str(raw).map_err(|e| format!("status JSON parse failed: {e}"))?;
    let mut rendered =
        serde_json::to_string_pretty(&st).map_err(|e| format!("status JSON encode failed: {e}"))?;
    rendered.push('\n');
    Ok(rendered)
}

// ---------------------------------------------------------------------------
// flag helpers
// ---------------------------------------------------------------------------

/// Returns the value that follows the named flag, if both are present.
fn flag_value(rest: &[String], name: &str) -> Option<String> {
    for pair in rest.windows(2) {
        if pair[0].eq_ignore_ascii_case(name) {
            return Some(pair[1].clone());
        }
    }
    None
}

/// Reports whether the named flag is anywhere in rest.
fn has_flag(rest: &[String], name: &str) -> bool {
    rest.iter().any(|r| r.eq_ignore_ascii_case(name))
}

/// Reads --index from rest, then falls back to MUUMU_INDEX.
/// Returns None when neither is given.
fn index_flag(rest: &[String]) -> Result<Option<i32>, String> {
    if let Some(value) = flag_value(rest, "--index") {
        return parse_index(&value).map(Some);
    }
    match env::var_os("MUUMU_INDEX") {
        None => Ok(None),
        Some(raw) => {
            let value = raw.to_string_lossy().to_string();
            parse_index(&value)
                .map(Some)
                .map_err(|e| format!("MUUMU_INDEX: {e}"))
        }
    }
}

fn parse_start_flags(rest: &[String]) -> Result<(Option<i32>, bool), String> {
    let idx = index_flag(rest)?;
    let restore = has_flag(rest, "--restore") || env::var("MUUMU_RESTORE").as_deref() == Ok("1");
    Ok((idx, restore))
}

fn parse_wait_flags(rest: &[String]) -> Result<(Option<i32>, Option<i32>), String> {
    let idx = index_flag(rest)?;
    let timeout = match flag_value(rest, "--timeout") {
        None => None,
        Some(value) => {
            Some(parse_positive_int(&value).map_err(|e| format!("invalid --timeout: {e}"))?)
        }
    };
    Ok((idx, timeout))
}

fn parse_status_flags(rest: &[String]) -> Result<(Option<i32>, bool), String> {
    let idx = index_flag(rest)?;
    Ok((idx, has_flag(rest, "--deep")))
}

fn parse_index(s: &str) -> Result<i32, String> {
    parse_positive_int(s).map_err(|e| format!("invalid --index {s:?}: {e}"))
}

fn parse_positive_int(s: &str) -> Result<i32, String> {
    let n: i32 = s.parse().map_err(|_| format!("not an integer: {s:?}"))?;
    if n < 1 {
        return Err(format!("must be >= 1: {s:?}"));
    }
    Ok(n)
}

// ---------------------------------------------------------------------------
// status output shape
// ---------------------------------------------------------------------------

#[derive(Debug, Default, Deserialize, Serialize)]
struct StatusOutput {
    #[serde(rename = "scriptVersion", default)]
    script_version: String,
    #[serde(rename = "muMuVersion", default)]
    mu_mu_version: String,
    #[serde(default)]
    instances: Option<Vec<StatusInstance>>,
}

#[derive(Debug, Default, Deserialize, Serialize)]
struct StatusInstance {
    #[serde(default)]
    index: String,
    #[serde(default)]
    name: String,
    #[serde(rename = "playerState", default)]
    player_state: String,
    #[serde(default)]
    running: bool,
    #[serde(rename = "androidStarted", default)]
    android_started: bool,
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    // Every env-dependent test takes this lock: cargo runs tests in parallel
    // and the process environment is shared.
    static ENV_LOCK: Mutex<()> = Mutex::new(());

    struct EnvGuard {
        key: &'static str,
        old: Option<String>,
    }

    impl EnvGuard {
        fn set(key: &'static str, value: &str) -> Self {
            let old = env::var(key).ok();
            env::set_var(key, value);
            Self { key, old }
        }

        fn unset(key: &'static str) -> Self {
            let old = env::var(key).ok();
            env::remove_var(key);
            Self { key, old }
        }
    }

    impl Drop for EnvGuard {
        fn drop(&mut self) {
            match &self.old {
                Some(value) => env::set_var(self.key, value),
                None => env::remove_var(self.key),
            }
        }
    }

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn split_verb_cases() {
        let cases: Vec<(Vec<String>, &str, Vec<String>)> = vec![
            (args(&[]), "run", vec![]),
            (args(&["run"]), "run", vec![]),
            (args(&["run", "--once"]), "run", args(&["--once"])),
            (
                args(&["start", "--index", "2"]),
                "start",
                args(&["--index", "2"]),
            ),
            (args(&["start", "--restore"]), "start", args(&["--restore"])),
            (
                args(&["wait", "--index", "3", "--timeout", "30"]),
                "wait",
                args(&["--index", "3", "--timeout", "30"]),
            ),
            (args(&["status", "--deep"]), "status", args(&["--deep"])),
            (
                args(&["status", "--index", "1"]),
                "status",
                args(&["--index", "1"]),
            ),
        ];
        for (input, want_verb, want_rest) in cases {
            let (verb, rest) = split_verb(&input).expect("split_verb must not fail");
            assert_eq!(verb, want_verb, "verb for {input:?}");
            assert_eq!(rest, want_rest, "rest for {input:?}");
        }
    }

    #[test]
    fn split_verb_unknown_names_the_verb() {
        let err = split_verb(&args(&["bogus"])).expect_err("bogus must fail");
        assert!(err.contains("bogus"), "error = {err}");
    }

    #[test]
    fn parse_positive_int_cases() {
        let cases: Vec<(&str, Option<i32>)> = vec![
            ("1", Some(1)),
            ("120", Some(120)),
            ("999", Some(999)),
            ("0", None),
            ("-1", None),
            ("abc", None),
            ("3.14", None),
        ];
        for (input, want) in cases {
            match want {
                Some(want) => assert_eq!(parse_positive_int(input), Ok(want), "{input:?}"),
                None => assert!(parse_positive_int(input).is_err(), "{input:?} must fail"),
            }
        }
    }

    #[test]
    fn parse_index_cases() {
        assert_eq!(parse_index("1"), Ok(1));
        assert_eq!(parse_index("3"), Ok(3));
        assert!(parse_index("0").is_err());
        assert!(parse_index("-1").is_err());
        let err = parse_index("x").expect_err("x must fail");
        assert!(
            err.contains("--index") && err.contains("not an integer"),
            "error = {err}"
        );
    }

    #[test]
    fn index_flag_cases() {
        let _lock = ENV_LOCK.lock().unwrap();

        // Flag wins over env.
        let _env = EnvGuard::set("MUUMU_INDEX", "5");
        assert_eq!(index_flag(&args(&["--index", "2"])), Ok(Some(2)));

        // Case-insensitive flag name.
        assert_eq!(index_flag(&args(&["--INDEX", "3"])), Ok(Some(3)));

        // Env used when no flag is given.
        assert_eq!(index_flag(&args(&["--restore"])), Ok(Some(5)));

        // Flag without a value falls back to env.
        assert_eq!(index_flag(&args(&["--index"])), Ok(Some(5)));

        // Bad flag value is an error that names --index.
        let err = index_flag(&args(&["--index", "x"])).expect_err("bad flag must fail");
        assert!(err.contains("--index"), "error = {err}");

        // Bad env value is an error that names MUUMU_INDEX.
        let _bad = EnvGuard::set("MUUMU_INDEX", "x");
        let err = index_flag(&[]).expect_err("bad env must fail");
        assert!(err.contains("MUUMU_INDEX"), "error = {err}");

        // No flag and no env gives None.
        let _none = EnvGuard::unset("MUUMU_INDEX");
        assert_eq!(index_flag(&args(&["--deep"])), Ok(None));
    }

    #[test]
    fn parse_start_flags_cases() {
        let _lock = ENV_LOCK.lock().unwrap();
        let _index = EnvGuard::set("MUUMU_INDEX", "5");

        let _off = EnvGuard::set("MUUMU_RESTORE", "0");
        let (idx, restore) = parse_start_flags(&args(&["--index", "2", "--restore"])).unwrap();
        assert_eq!(idx, Some(2));
        assert!(restore, "restore must be true");

        let (idx, restore) = parse_start_flags(&[]).unwrap();
        assert_eq!(idx, Some(5));
        assert!(!restore, "restore must be false without the flag");

        let _on = EnvGuard::set("MUUMU_RESTORE", "1");
        let (_, restore) = parse_start_flags(&[]).unwrap();
        assert!(restore, "MUUMU_RESTORE=1 must enable restore");

        let err = parse_start_flags(&args(&["--index", "0"])).expect_err("--index 0 must fail");
        assert!(err.contains("--index"), "error = {err}");
    }

    #[test]
    fn parse_wait_flags_cases() {
        let _lock = ENV_LOCK.lock().unwrap();
        let _index = EnvGuard::set("MUUMU_INDEX", "5");

        let (idx, timeout) = parse_wait_flags(&args(&["--index", "3", "--timeout", "30"])).unwrap();
        assert_eq!((idx, timeout), (Some(3), Some(30)));

        let (idx, timeout) = parse_wait_flags(&[]).unwrap();
        assert_eq!((idx, timeout), (Some(5), None));

        let err = parse_wait_flags(&args(&["--timeout", "0"])).expect_err("--timeout 0 must fail");
        assert!(err.contains("--timeout"), "error = {err}");
    }

    #[test]
    fn parse_status_flags_cases() {
        let _lock = ENV_LOCK.lock().unwrap();
        let _index = EnvGuard::set("MUUMU_INDEX", "5");

        let (idx, deep) = parse_status_flags(&args(&["--deep"])).unwrap();
        assert_eq!(idx, Some(5));
        assert!(deep, "deep must be true");

        let _none = EnvGuard::unset("MUUMU_INDEX");
        let (idx, deep) = parse_status_flags(&[]).unwrap();
        assert_eq!(idx, None);
        assert!(!deep, "deep must be false");

        let _bad = EnvGuard::set("MUUMU_INDEX", "x");
        assert!(parse_status_flags(&[]).is_err(), "bad env must fail");
    }

    #[test]
    fn status_output_shape_drops_unknown_fields() {
        let raw = r#"{"scriptVersion":"v10.3.5","muMuVersion":"10.3.5.0","instances":[{"index":"1","name":"Test","playerState":"start_finished","running":true,"androidStarted":true}]}"#;
        let rendered = render_status(raw).expect("status must parse");
        let value: serde_json::Value = serde_json::from_str(&rendered).unwrap();
        assert_eq!(value["scriptVersion"], "v10.3.5");
        assert_eq!(value["instances"][0]["index"], "1");
        assert_eq!(value["instances"][0]["androidStarted"], true);
        assert!(
            rendered.contains("\n  \"scriptVersion\""),
            "must be indented: {rendered}"
        );

        let raw2 = r#"{"scriptVersion":"v10.3.5","muMuVersion":"10.3.5.0","instances":[],"extra":"ignore"}"#;
        let rendered2 = render_status(raw2).expect("status with unknown field must parse");
        let value2: serde_json::Value = serde_json::from_str(&rendered2).unwrap();
        assert!(
            value2.get("extra").is_none(),
            "unknown field must be dropped"
        );
        assert_eq!(value2["instances"].as_array().map(|a| a.len()), Some(0));
    }
}
