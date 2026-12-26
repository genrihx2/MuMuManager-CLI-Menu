#!/usr/bin/env bash
# Test harness for scripts/audit-mirrors.sh using mocked git/curl/gh.
# Usage: bash tests/test-audit-mirrors.sh
set -u

PASS=0
FAIL=0
TEST_TMP=""
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
AUDIT_SCRIPT="$SCRIPT_DIR/scripts/audit-mirrors.sh"

setup_tmp() {
  TEST_TMP="$(mktemp -d)"
  export TEST_TMP
}

teardown_tmp() {
  if [ -n "$TEST_TMP" ] && [ -d "$TEST_TMP" ]; then
    rm -rf "$TEST_TMP"
  fi
}

# Make a directory of mock commands and prepend to PATH.
make_mock_bin() {
  local d="$TEST_TMP/bin"
  mkdir -p "$d"
  echo "$d"
}

run_audit() {
  # args: mock-bin-dir extra-env...
  local bin="$1"; shift
  PATH="$bin:$PATH" "$@" bash "$AUDIT_SCRIPT" 2>&1
}

assert_contains() {
  local needle="$1" haystack="$2" label="$3"
  if echo "$haystack" | grep -qF "$needle"; then
    PASS=$((PASS+1))
    echo "  PASS: $label"
  else
    FAIL=$((FAIL+1))
    echo "  FAIL: $label (missing '$needle')"
  fi
}

assert_not_contains() {
  local needle="$1" haystack="$2" label="$3"
  if echo "$haystack" | grep -qF "$needle"; then
    FAIL=$((FAIL+1))
    echo "  FAIL: $label (unexpected '$needle')"
  else
    PASS=$((PASS+1))
    echo "  PASS: $label"
  fi
}

assert_exit() {
  local code="$1" expected="$2" label="$3"
  if [ "$code" -eq "$expected" ]; then
    PASS=$((PASS+1))
    echo "  PASS: $label (exit $code)"
  else
    FAIL=$((FAIL+1))
    echo "  FAIL: $label (exit $code, expected $expected)"
  fi
}
echo "=== Test 1: missing GH_TOKEN fails fast ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
echo "abc123"
MOCK
chmod +x "$BIN/git"
OUT=$(GH_TOKEN="" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 1 "missing GH_TOKEN exits 1"
assert_contains "GH_TOKEN is required" "$OUT" "missing GH_TOKEN message"
teardown_tmp

echo "=== Test 2: GH_TOKEN alone passes fail-fast ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
case "$1 $2" in
  "rev-parse HEAD") echo "abc123" ;;
  "show -s") echo "1700000000" ;;
  *) echo "abc123" ;;
esac
MOCK
chmod +x "$BIN/git"
# Just verify fail-fast does not require another secret
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
echo "[]"
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
echo ""
MOCK
chmod +x "$BIN/gh" "$BIN/curl"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" --dry-run 2>&1); RC=$?
assert_not_contains "is required" "$OUT" "no extra secret required"
teardown_tmp

echo "=== Test 3: missing REPO fails fast ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
echo "abc123"
MOCK
chmod +x "$BIN/git"
OUT=$(GH_TOKEN="x" REPO="" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 1 "missing REPO exits 1"
assert_contains "REPO is required" "$OUT" "missing REPO message"
teardown_tmp

echo "=== Test 4: --source-only exits 0 and defines functions ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
case "$1 $2" in
  "rev-parse HEAD") echo "abc123" ;;
  "show -s") echo "1700000000" ;;
  *) echo "abc123" ;;
esac
MOCK
chmod +x "$BIN/git"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash -c 'source "$1" --source-only; type check_mirror; type count_lines' _ "$AUDIT_SCRIPT" 2>&1); RC=$?
# source-only returns 0
assert_contains "check_mirror" "$OUT" "check_mirror defined after source"
assert_contains "count_lines" "$OUT" "count_lines defined after source"
teardown_tmp

echo "=== Test 5: static - no 'git ls-remote origin' usage ==="
if grep -n 'git ls-remote.*origin' "$AUDIT_SCRIPT" >/dev/null 2>&1; then
  FAIL=$((FAIL+1)); echo "  FAIL: script uses origin remote (regression)"
else
  PASS=$((PASS+1)); echo "  PASS: no origin remote usage"
fi

echo "=== Test 6: static - gh issue calls guarded with || true ==="
# Check that gh issue create/edit/close/comment lines contain || true
bad=0
while IFS= read -r line; do
  if ! echo "$line" | grep -q '|| true'; then
    bad=1
  fi
done < <(grep -n 'gh issue \(create\|edit\|close\|comment\)' "$AUDIT_SCRIPT")
if [ "$bad" -eq 0 ]; then
  PASS=$((PASS+1)); echo "  PASS: gh issue calls guarded"
else
  FAIL=$((FAIL+1)); echo "  FAIL: unguarded gh issue call"
fi

echo "=== Test 7: count_lines handles empty input under set -e pipefail ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
case "$1 $2" in
  "rev-parse HEAD") echo "abc123" ;;
  "show -s") echo "1700000000" ;;
  *) echo "abc123" ;;
esac
MOCK
chmod +x "$BIN/git"
# Source and call count_lines with empty arg
OUT=$(GH_TOKEN="x" REPO="o/r" PATH="$BIN:$PATH" bash -c 'set -euo pipefail; source "$1" --source-only; count_lines ""' _ "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 0 "count_lines empty does not fail under pipefail"
# Output should be 0
if [ "$OUT" = "0" ]; then
  PASS=$((PASS+1)); echo "  PASS: count_lines('') == 0"
else
  FAIL=$((FAIL+1)); echo "  FAIL: count_lines('') == '$OUT' (expected 0)"
fi
teardown_tmp

echo "=== Test 8: --dry-run flag accepted ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
case "$1" in
  rev-parse) echo "abc123" ;;
  show) echo "1700000000" ;;
  ls-remote) echo "abc123	refs/heads/main" ;;
  *) echo "" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
echo "1.0.0"
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
echo "[]"
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" --dry-run 2>&1); RC=$?
echo "  (dry-run exit=$RC)"
teardown_tmp

echo "=== Test 9: end-to-end lagging mirror reports problem and exits 1 (issue create path) ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"rev-parse"*) echo "abc123" ;;
  *"-s"*) echo "0" ;;
  *"fetch"*) exit 0 ;;
  *"merge-base"*diverged*) exit 1 ;;
  *"merge-base"*) exit 0 ;;
  *"ls-remote"*gitflic*) printf 'def456\trefs/heads/master\n' ;;
  *"ls-remote"*gitlab.com*tags*) printf 'v10.4.121\trefs/tags/v10.4.121\n' ;;
  *"ls-remote"*github.com*tags*) printf 'v10.4.121\trefs/tags/v10.4.121\n' ;;
  *":"*) echo "MATCHED" ;;
  *) echo "abc123" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
out=""
url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -o) out="${args[$((i+1))]}"; i=$((i+2)); continue ;;
    -*) i=$((i+1)); continue ;;
    *) url="${args[$i]}"; i=$((i+1)) ;;
  esac
done
content=""
case "$url" in
  *"cdn.jsdelivr.net"*"@main/.version"*) content="v10.4.121" ;;
  *"cdn.jsdelivr.net"*) content="MATCHED" ;;
  *"gitlab.com"*".version"*) content="v10.4.121" ;;
  *) content="" ;;
esac
if [ -n "$out" ]; then
  printf '%s
' "$content" > "$out"
else
  printf '%s
' "$content"
fi
exit 0
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"run list"*) echo "999" ;;
  *"run view"*) echo "Run completed; no missing secret" ;;
  *"issue list"*) echo "" ;;
  *"issue create"*) echo "https://github.com/o/r/issues/42" ;;
  *) echo "" ;;
esac
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
SUMMARY="$TEST_TMP/summary.txt"
: > "$SUMMARY"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" GITHUB_STEP_SUMMARY="$SUMMARY" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 1 "lagging mirror exits 1"
SUMMARY_OUT=$(cat "$SUMMARY" 2>/dev/null || echo "")
assert_contains "GitFlic mirror is at def456" "$SUMMARY_OUT" "reports lagging GitFlic mirror"
assert_contains "Opened a new issue" "$OUT" "creates issue on failure"
teardown_tmp

echo "=== Test 10: end-to-end lagging mirror updates existing issue (issue update path) ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"rev-parse"*) echo "abc123" ;;
  *"-s"*) echo "0" ;;
  *"fetch"*) exit 0 ;;
  *"merge-base"*diverged*) exit 1 ;;
  *"merge-base"*) exit 0 ;;
  *"ls-remote"*gitflic*) printf 'def456\trefs/heads/master\n' ;;
  *"ls-remote"*gitlab.com*tags*) printf 'v10.4.121\trefs/tags/v10.4.121\n' ;;
  *"ls-remote"*github.com*tags*) printf 'v10.4.121\trefs/tags/v10.4.121\n' ;;
  *":"*) echo "MATCHED" ;;
  *) echo "abc123" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
out=""
url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -o) out="${args[$((i+1))]}"; i=$((i+2)); continue ;;
    -*) i=$((i+1)); continue ;;
    *) url="${args[$i]}"; i=$((i+1)) ;;
  esac
done
content=""
case "$url" in
  *"cdn.jsdelivr.net"*"@main/.version"*) content="v10.4.121" ;;
  *"cdn.jsdelivr.net"*) content="MATCHED" ;;
  *"gitlab.com"*".version"*) content="v10.4.121" ;;
  *) content="" ;;
esac
if [ -n "$out" ]; then
  printf '%s
' "$content" > "$out"
else
  printf '%s
' "$content"
fi
exit 0
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"run list"*) echo "999" ;;
  *"run view"*) echo "Run completed; no missing secret" ;;
  *"issue list"*) echo "37" ;;
  *"issue edit"*) echo "Updated issue #37" ;;
  *) echo "" ;;
esac
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 1 "lagging mirror (existing issue) exits 1"
assert_contains "Updated issue #37" "$OUT" "updates existing issue on failure"
teardown_tmp

echo "=== Test 11: success path closes an existing open issue ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"rev-parse"*) echo "abc123" ;;
  *"-s"*) echo "$(date +%s)" ;;
  *"fetch"*) exit 0 ;;
  *"merge-base"*diverged*) exit 1 ;;
  *"merge-base"*) exit 0 ;;
  *"ls-remote"*gitflic*) printf 'abc123	refs/heads/master
' ;;
  *"ls-remote"*gitlab.com*tags*) printf 'v10.4.121	refs/tags/v10.4.121
' ;;
  *"ls-remote"*github.com*tags*) printf 'v10.4.121	refs/tags/v10.4.121
' ;;
  *":"*) echo "MATCHED" ;;
  *) echo "abc123" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
out=""
url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -o) out="${args[$((i+1))]}"; i=$((i+2)); continue ;;
    -*) i=$((i+1)); continue ;;
    *) url="${args[$i]}"; i=$((i+1)) ;;
  esac
done
content=""
case "$url" in
  *"cdn.jsdelivr.net"*"@main/.version"*) content="v10.4.121" ;;
  *"cdn.jsdelivr.net"*) content="MATCHED" ;;
  *"gitlab.com"*".version"*) content="v10.4.121" ;;
  *) content="" ;;
esac
if [ -n "$out" ]; then
  printf '%s
' "$content" > "$out"
else
  printf '%s
' "$content"
fi
exit 0
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"run list"*) echo "999" ;;
  *"run view"*) echo "Run completed; no missing secret" ;;
  *"issue list"*) echo "37" ;;
  *"issue comment"*) echo "Commented" ;;
  *"issue close"*) echo "Closed" ;;
  *) echo "" ;;
esac
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 0 "success path exits 0"
assert_contains "Closed issue #37" "$OUT" "closes existing issue on success"
teardown_tmp

echo "=== Test 12: success path with no open issue ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"rev-parse"*) echo "abc123" ;;
  *"-s"*) echo "$(date +%s)" ;;
  *"fetch"*) exit 0 ;;
  *"merge-base"*diverged*) exit 1 ;;
  *"merge-base"*) exit 0 ;;
  *"ls-remote"*gitflic*) printf 'abc123	refs/heads/master
' ;;
  *"ls-remote"*gitlab.com*tags*) printf 'v10.4.121	refs/tags/v10.4.121
' ;;
  *"ls-remote"*github.com*tags*) printf 'v10.4.121	refs/tags/v10.4.121
' ;;
  *":"*) echo "MATCHED" ;;
  *) echo "abc123" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
out=""
url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -o) out="${args[$((i+1))]}"; i=$((i+2)); continue ;;
    -*) i=$((i+1)); continue ;;
    *) url="${args[$i]}"; i=$((i+1)) ;;
  esac
done
content=""
case "$url" in
  *"cdn.jsdelivr.net"*"@main/.version"*) content="v10.4.121" ;;
  *"cdn.jsdelivr.net"*) content="MATCHED" ;;
  *"gitlab.com"*".version"*) content="v10.4.121" ;;
  *) content="" ;;
esac
if [ -n "$out" ]; then
  printf '%s
' "$content" > "$out"
else
  printf '%s
' "$content"
fi
exit 0
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"run list"*) echo "999" ;;
  *"run view"*) echo "Run completed; no missing secret" ;;
  *"issue list"*) echo "" ;;
  *) echo "" ;;
esac
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 0 "success (no issue) exits 0"
assert_contains "All mirrors match; no open issue to close." "$OUT" "reports no open issue on success"
teardown_tmp

echo "=== Test 13: read-only divergence is reported as a problem ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"rev-parse"*) echo "abc123" ;;
  *"-s"*) echo "$(date +%s)" ;;
  *"fetch"*) exit 0 ;;
  *"merge-base"*diverged*) exit 1 ;;
  *"merge-base"*) exit 0 ;;
  *"ls-remote"*gitflic*) printf 'diverged123	refs/heads/master
' ;;
  *"ls-remote"*gitlab.com*tags*) printf 'v10.4.121	refs/tags/v10.4.121
' ;;
  *"ls-remote"*github.com*tags*) printf 'v10.4.121	refs/tags/v10.4.121
' ;;
  *":"*) echo "MATCHED" ;;
  *) echo "abc123" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
out=""
url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -o) out="${args[$((i+1))]}"; i=$((i+2)); continue ;;
    -*) i=$((i+1)); continue ;;
    *) url="${args[$i]}"; i=$((i+1)) ;;
  esac
done
content=""
case "$url" in
  *"cdn.jsdelivr.net"*"@main/.version"*) content="v10.4.121" ;;
  *"cdn.jsdelivr.net"*) content="MATCHED" ;;
  *"gitlab.com"*".version"*) content="v10.4.121" ;;
  *) content="" ;;
esac
if [ -n "$out" ]; then
  printf '%s
' "$content" > "$out"
else
  printf '%s
' "$content"
fi
exit 0
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"run list"*) echo "999" ;;
  *"run view"*) echo "Run completed; no missing secret" ;;
  *"issue list"*) echo "" ;;
  *"issue create"*) echo "https://github.com/o/r/issues/42" ;;
  *) echo "" ;;
esac
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
SUMMARY="$TEST_TMP/summary.txt"
: > "$SUMMARY"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" GITHUB_STEP_SUMMARY="$SUMMARY" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 1 "divergence exits 1"
SUMMARY_OUT=$(cat "$SUMMARY" 2>/dev/null || echo "")
assert_contains "read-only violation" "$SUMMARY_OUT" "reports read-only divergence"
teardown_tmp

echo "=== Test 14: tag set mismatch within grace period is a note, not a problem ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"rev-parse"*) echo "abc123" ;;
  *"-s"*) echo "$(($(date +%s) - 60))" ;;
  *"fetch"*) exit 0 ;;
  *"merge-base"*diverged*) exit 1 ;;
  *"merge-base"*) exit 0 ;;
  *"ls-remote"*gitflic*) printf 'abc123\trefs/heads/master\n' ;;
  *"ls-remote"*gitlab.com*tags*) printf 'v10.4.120\trefs/tags/v10.4.120\n' ;;
  *"ls-remote"*github.com*tags*) printf 'v10.4.120\trefs/tags/v10.4.120\nv10.4.121\trefs/tags/v10.4.121\n' ;;
  *":"*) echo "MATCHED" ;;
  *) echo "abc123" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
out=""
url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -o) out="${args[$((i+1))]}"; i=$((i+2)); continue ;;
    -*) i=$((i+1)); continue ;;
    *) url="${args[$i]}"; i=$((i+1)) ;;
  esac
done
content=""
case "$url" in
  *"cdn.jsdelivr.net"*"@main/.version"*) content="v10.4.121" ;;
  *"cdn.jsdelivr.net"*) content="MATCHED" ;;
  *"gitlab.com"*".version"*) content="v10.4.121" ;;
  *) content="" ;;
esac
if [ -n "$out" ]; then
  printf '%s\n' "$content" > "$out"
else
  printf '%s\n' "$content"
fi
exit 0
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"run list"*) echo "999" ;;
  *"run view"*) echo "Run completed; no missing secret" ;;
  *"issue list"*) echo "" ;;
  *"issue create"*) echo "https://github.com/o/r/issues/42" ;;
  *) echo "" ;;
esac
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 0 "tag mismatch within grace period exits 0"
assert_contains "within the 30-minute grace period" "$OUT" "tag mismatch is a grace note"
assert_not_contains "Opened a new issue" "$OUT" "no issue for grace-period tag mismatch"
teardown_tmp

echo "=== Test 15: old tag set mismatch is still a problem ==="
setup_tmp
BIN=$(make_mock_bin)
cat > "$BIN/git" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"rev-parse"*) echo "abc123" ;;
  *"-s"*) echo "0" ;;
  *"fetch"*) exit 0 ;;
  *"merge-base"*diverged*) exit 1 ;;
  *"merge-base"*) exit 0 ;;
  *"ls-remote"*gitflic*) printf 'abc123\trefs/heads/master\n' ;;
  *"ls-remote"*gitlab.com*tags*) printf 'v10.4.120\trefs/tags/v10.4.120\n' ;;
  *"ls-remote"*github.com*tags*) printf 'v10.4.120\trefs/tags/v10.4.120\nv10.4.121\trefs/tags/v10.4.121\n' ;;
  *":"*) echo "MATCHED" ;;
  *) echo "abc123" ;;
esac
MOCK
cat > "$BIN/curl" << 'MOCK'
#!/usr/bin/env bash
out=""
url=""
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in
    -o) out="${args[$((i+1))]}"; i=$((i+2)); continue ;;
    -*) i=$((i+1)); continue ;;
    *) url="${args[$i]}"; i=$((i+1)) ;;
  esac
done
content=""
case "$url" in
  *"cdn.jsdelivr.net"*"@main/.version"*) content="v10.4.121" ;;
  *"cdn.jsdelivr.net"*) content="MATCHED" ;;
  *"gitlab.com"*".version"*) content="v10.4.121" ;;
  *) content="" ;;
esac
if [ -n "$out" ]; then
  printf '%s\n' "$content" > "$out"
else
  printf '%s\n' "$content"
fi
exit 0
MOCK
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"run list"*) echo "999" ;;
  *"run view"*) echo "Run completed; no missing secret" ;;
  *"issue list"*) echo "" ;;
  *"issue create"*) echo "https://github.com/o/r/issues/42" ;;
  *) echo "" ;;
esac
MOCK
chmod +x "$BIN/git" "$BIN/curl" "$BIN/gh"
SUMMARY="$TEST_TMP/summary.txt"
: > "$SUMMARY"
OUT=$(GH_TOKEN="x" REPO="o/r" GITHUB_RUN_ID="1" GITHUB_STEP_SUMMARY="$SUMMARY" PATH="$BIN:$PATH" bash "$AUDIT_SCRIPT" 2>&1); RC=$?
assert_exit "$RC" 1 "old tag mismatch exits 1"
SUMMARY_OUT=$(cat "$SUMMARY" 2>/dev/null || echo "")
assert_contains "GitLab tag set differs from GitHub" "$SUMMARY_OUT" "old tag mismatch reported"
teardown_tmp

echo
echo "=== Summary ==="
echo "PASS: $PASS"
echo "FAIL: $FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
