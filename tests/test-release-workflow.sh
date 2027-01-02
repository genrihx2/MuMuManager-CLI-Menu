#!/usr/bin/env bash
# Harness for the "Verify tag content" and "Create release" steps of
# .github/workflows/release.yml.
#
# Extracts the real `run:` blocks from the workflow and runs them against a
# fake `gh` (state lives in a temp dir), so nothing touches GitHub:
#   - a failed asset upload (HTTP 500) is retried and the release publishes
#   - a failed draft create is retried
#   - a re-run repairs an existing draft (or a published release with a
#     missing asset) instead of failing with "already exists"
#   - the Verify step skips only a published release with all 3 assets
#   - an upload that fails every time exits 1 and leaves a draft (not a
#     broken published release)
# Usage: bash tests/test-release-workflow.sh
set -u

PASS=0
FAIL=0
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/release.yml"
TEST_TMP="$(mktemp -d)"
trap 'rm -rf "$TEST_TMP"' EXIT

TAG="v10.4.267"
ZIP="MuMuManager-CLI-Menu-${TAG}.zip"
ASSET_NAMES="checksums.sha256
${ZIP}
${ZIP}.sha256"

python3 - "$WORKFLOW" "$TEST_TMP" << 'PY'
import re, sys
wf, outdir = sys.argv[1], sys.argv[2]
text = open(wf, encoding='utf-8').read().replace('\r\n', '\n')

def extract(name):
    m = re.search(r'(?m)^      - name: ' + re.escape(name) + r'\n(.*?)(?=^      - name: |^  [a-zA-Z_]+:|\Z)', text, re.S)
    if not m:
        sys.exit('step not found in workflow: ' + name)
    body = m.group(1)
    r = re.search(r'(?m)^        run: \|\n((?:(?:          [^\n]*\n)|(?:\n))+)', body)
    if not r:
        sys.exit('run block not found in workflow step: ' + name)
    lines = []
    for line in r.group(1).split('\n'):
        if line.startswith('          '):
            lines.append(line[10:])
        elif line.strip() == '':
            lines.append('')
        else:
            break
    return '\n'.join(lines).rstrip() + '\n'

for step, fname in (('Verify tag content', 'verify.sh'), ('Create release', 'create.sh')):
    with open(outdir + '/' + fname, 'w', encoding='utf-8', newline='\n') as f:
        f.write(extract(step))
PY

[ -s "$TEST_TMP/verify.sh" ] && [ -s "$TEST_TMP/create.sh" ] || { echo "FAIL: could not extract workflow steps"; exit 1; }

# --- fake gh ---------------------------------------------------------------
BIN="$TEST_TMP/bin"
mkdir -p "$BIN"
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
# Fake gh for the release workflow steps. State is in $GH_STATE:
#   id, draft, assets, tag      -> the release that "exists" on GitHub
#   create_failures, upload_failures, publish_failures -> pending failures
#   calls.log                   -> every gh call, for assertions
set -u
S="$GH_STATE"
log() { printf '%s\n' "$*" >> "$S/calls.log"; }
fail_once() {
  local f="$S/$1"
  [ -f "$f" ] || return 1
  local n; n="$(cat "$f")"
  if [ "$n" -gt 0 ]; then echo $((n-1)) > "$f"; return 0; fi
  return 1
}
cmd="${1:-}"; shift || true
case "$cmd" in
  api)
    url="${1:-}"; shift || true
    jqexpr=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --jq) jqexpr="${2:-}"; shift 2 ;;
        *) shift ;;
      esac
    done
    log "api $url --jq $jqexpr"
    case "$url" in
      */releases/tags/*)
        if [ ! -f "$S/id" ]; then
          # Real gh prints the JSON error body to stdout even on 404 (and
          # --jq falls back to the raw body when the expression fails).
          echo '{"message":"Not Found","documentation_url":"https://docs.github.com/rest/releases/releases#get-a-release-by-tag-name","status":"404"}'
          echo "gh: Not Found (HTTP 404)" >&2
          exit 1
        fi
        case "$jqexpr" in
          *"if (.draft == true)"*)
            if [ "$(cat "$S/draft")" = "true" ]; then echo "draft"; else cat "$S/assets"; fi ;;
          ".id") cat "$S/id" ;;
          ".draft") cat "$S/draft" ;;
          ".assets[].name") cat "$S/assets" ;;
          *) echo "fake gh: unsupported jq: $jqexpr" >&2; exit 1 ;;
        esac ;;
      *) echo "fake gh: unsupported api url: $url" >&2; exit 1 ;;
    esac ;;
  release)
    sub="${1:-}"; shift || true
    tag="${1:-}"; shift || true
    log "release $sub $tag $*"
    case "$sub" in
      create)
        if fail_once create_failures; then echo "HTTP 500" >&2; exit 1; fi
        echo 506790380 > "$S/id"
        echo true > "$S/draft"
        : > "$S/assets"
        echo "$tag" > "$S/tag"
        echo "https://github.com/o/r/releases/tag/$tag" ;;
      upload)
        if fail_once upload_failures; then echo "HTTP 500 (asset upload)" >&2; exit 1; fi
        while [ $# -gt 0 ]; do
          case "$1" in
            --repo) shift 2 ;;
            --clobber) shift ;;
            *) basename "$1" >> "$S/assets"; shift ;;
          esac
        done
        # --clobber replaces an existing asset with the same name.
        sort -u -o "$S/assets" "$S/assets"
        echo "uploaded" ;;
      edit)
        if fail_once publish_failures; then echo "HTTP 500" >&2; exit 1; fi
        if [ "$#" -gt 0 ]; then
          echo false > "$S/draft"
        fi
        echo "edited" ;;
      *) echo "fake gh: unsupported release subcommand: $sub" >&2; exit 1 ;;
    esac ;;
  *)
    echo "fake gh: unsupported command: $cmd" >&2
    exit 1 ;;
esac
MOCK
chmod +x "$BIN/gh"

# Keep retry sleeps instant.
cat > "$BIN/sleep" << 'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$BIN/sleep"

reset_state() {
  rm -rf "$TEST_TMP/state"
  export GH_STATE="$TEST_TMP/state"
  mkdir -p "$GH_STATE"
  : > "$GH_STATE/assets"
  : > "$GH_STATE/calls.log"
  export GITHUB_REPOSITORY="o/r"
  export GH_TOKEN="fake-token"
  export RELEASE_PAT=""
  export TAG="$TAG"
  export ZIPNAME="$ZIP"
  export GITHUB_OUTPUT="$TEST_TMP/github_output.txt"
  : > "$GITHUB_OUTPUT"
}

# run_create -> runs the workflow's "Create release" step; sets RC, OUT
run_create() {
  OUT="$(PATH="$BIN:$PATH" bash "$TEST_TMP/create.sh" 2>&1)"
  RC=$?
}

# run_verify <repo-dir> -> runs "Verify tag content"; sets RC, OUT
run_verify() {
  local repo="$1"
  OUT="$(cd "$repo" && PATH="$BIN:$PATH" bash "$TEST_TMP/verify.sh" 2>&1)"
  RC=$?
}

# Make a tiny git repo holding the tag and a matching mumu-menu.ps1.
make_tag_repo() {
  local dir="$TEST_TMP/repo"
  rm -rf "$dir"
  mkdir -p "$dir"
  (
    cd "$dir"
    git init -q
    git config user.email "test@example.com"
    git config user.name "Test"
    printf "\$scriptVer = '%s'\n" "${TAG#v}" > mumu-menu.ps1
    git add mumu-menu.ps1
    git commit -qm "test"
    git tag "$TAG"
  )
  echo "$dir"
}

check_exit() {
  local expected="$1" label="$2"
  if [ "$RC" -eq "$expected" ]; then
    PASS=$((PASS+1)); echo "  PASS: $label (exit $RC)"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $label (exit $RC, expected $expected)"; echo "  output: $OUT"
  fi
}

check_contains() {
  local needle="$1" label="$2"
  if printf '%s\n' "$OUT" | grep -qF -- "$needle"; then
    PASS=$((PASS+1)); echo "  PASS: $label"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $label (missing '$needle')"; echo "  output: $OUT"
  fi
}

check_file_eq() {
  local file="$1" expected="$2" label="$3"
  local actual; actual="$(cat "$file" 2>/dev/null || true)"
  if [ "$actual" = "$expected" ]; then
    PASS=$((PASS+1)); echo "  PASS: $label"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $label"; echo "  actual:   [$actual]"; echo "  expected: [$expected]"
  fi
}

check_output_eq() {
  local expected="$1" label="$2"
  check_file_eq "$GITHUB_OUTPUT" "$expected" "$label"
}

check_output_has_line() {
  local want="$1" label="$2"
  if grep -qxF -- "$want" "$GITHUB_OUTPUT" 2>/dev/null; then
    PASS=$((PASS+1)); echo "  PASS: $label"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $label (missing output line '$want')"
    echo "  output file:"; sed 's/^/    /' "$GITHUB_OUTPUT" 2>/dev/null || true
  fi
}

check_assets() {
  local label="$1"
  local want have
  want="$(printf '%s\n' "$ASSET_NAMES" | sort)"
  have="$(sort "$GH_STATE/assets")"
  if [ "$have" = "$want" ]; then
    PASS=$((PASS+1)); echo "  PASS: $label"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $label"; echo "  have: [$have]"; echo "  want: [$want]"
  fi
}

check_call_count() {
  local pattern="$1" expected="$2" label="$3"
  local n; n="$(grep -cE -- "$pattern" "$GH_STATE/calls.log" || true)"
  if [ "$n" -eq "$expected" ]; then
    PASS=$((PASS+1)); echo "  PASS: $label ($n)"
  else
    FAIL=$((FAIL+1)); echo "  FAIL: $label (got $n, expected $expected)"
    echo "  calls:"; sed 's/^/    /' "$GH_STATE/calls.log"
  fi
}

echo "=== Test 1: create release publishes a draft with all 3 assets ==="
reset_state
run_create
check_exit 0 "create release exits 0"
check_contains "=== Release $TAG published with 3 assets ===" "reports published release"
check_output_eq "used_pat=false" "writes used_pat=false"
check_assets "all 3 assets attached"
check_file_eq "$GH_STATE/draft" "false" "release is no longer a draft"
check_call_count "^release create " 1 "draft created once"
check_call_count "^release upload " 1 "assets uploaded once"
check_call_count "^release edit " 1 "release published once"

echo "=== Test 2: failed asset upload is retried and then published ==="
reset_state
echo 1 > "$GH_STATE/upload_failures"
run_create
check_exit 0 "upload retry succeeds"
check_contains "asset upload attempt 1 failed" "logs the failed upload attempt"
check_contains "=== Release $TAG published with 3 assets ===" "reports published release"
check_assets "all 3 assets attached after retry"
check_file_eq "$GH_STATE/draft" "false" "release is published after retry"
check_call_count "^release upload " 2 "asset upload tried twice"
check_call_count "^release create " 1 "draft created once"

echo "=== Test 3: failed asset upload every time leaves a draft and exits 1 ==="
reset_state
echo 10 > "$GH_STATE/upload_failures"
run_create
check_exit 1 "permanent upload failure exits 1"
check_contains "Failed to upload release assets" "reports upload failure"
check_call_count "^release create " 1 "creates the draft even after a 404 body on stdout"
check_file_eq "$GH_STATE/draft" "true" "release stays a draft"
check_call_count "^release edit " 0 "draft is never published"
check_call_count "^release upload " 4 "asset upload tried 4 times"

echo "=== Test 4: failed draft create is retried ==="
reset_state
echo 1 > "$GH_STATE/create_failures"
run_create
check_exit 0 "create retry succeeds"
check_contains "gh release create (draft) attempt 1 failed" "logs the failed create attempt"
check_call_count "^release create " 2 "draft create tried twice"
check_file_eq "$GH_STATE/draft" "false" "release is published after create retry"

echo "=== Test 5: re-run repairs an existing draft (partial asset) ==="
reset_state
echo 506790380 > "$GH_STATE/id"
echo true > "$GH_STATE/draft"
printf '%s\n' "checksums.sha256" > "$GH_STATE/assets"
run_create
check_exit 0 "draft repair exits 0"
check_contains "already exists (id 506790380) - reusing it" "reuses the existing draft"
check_call_count "^release create " 0 "does not create a second release"
check_call_count "^release upload .*--clobber" 1 "uploads with --clobber"
check_assets "missing assets are added"
check_file_eq "$GH_STATE/draft" "false" "draft is published"

echo "=== Test 6: re-run repairs a published release with a missing asset ==="
reset_state
echo 506790380 > "$GH_STATE/id"
echo false > "$GH_STATE/draft"
printf '%s\n' "checksums.sha256" "$ZIP" > "$GH_STATE/assets"
run_create
check_exit 0 "published-release repair exits 0"
check_call_count "^release create " 0 "does not create a second release"
check_assets "all 3 assets attached"
check_call_count "^release edit " 0 "already published release is not edited"

echo "=== Test 7: publish failure can be retried ==="
reset_state
echo 1 > "$GH_STATE/publish_failures"
run_create
check_exit 0 "publish retry succeeds"
check_contains "publish (draft=false) attempt 1 failed" "logs the failed publish attempt"
check_call_count "^release edit " 2 "publish tried twice"
check_file_eq "$GH_STATE/draft" "false" "release is published after retry"

echo "=== Test 8: Verify skips a published release with all 3 assets ==="
reset_state
REPO_DIR="$(make_tag_repo)"
echo 506790380 > "$GH_STATE/id"
echo false > "$GH_STATE/draft"
printf '%s\n' "$ASSET_NAMES" > "$GH_STATE/assets"
run_verify "$REPO_DIR"
check_exit 0 "verify exits 0"
check_contains "already published with all assets" "reports the release is complete"
check_output_has_line "skip=true" "sets skip=true"

echo "=== Test 9: Verify does not skip a draft ==="
reset_state
REPO_DIR="$(make_tag_repo)"
echo 506790380 > "$GH_STATE/id"
echo true > "$GH_STATE/draft"
printf '%s\n' "$ASSET_NAMES" > "$GH_STATE/assets"
run_verify "$REPO_DIR"
check_exit 0 "verify exits 0 for a draft"
check_contains "exists but is incomplete" "reports the draft as incomplete"
check_output_has_line "skip=false" "sets skip=false for a draft"

echo "=== Test 10: Verify does not skip a published release with a missing asset ==="
reset_state
REPO_DIR="$(make_tag_repo)"
echo 506790380 > "$GH_STATE/id"
echo false > "$GH_STATE/draft"
printf '%s\n' "checksums.sha256" > "$GH_STATE/assets"
run_verify "$REPO_DIR"
check_exit 0 "verify exits 0 for a partial release"
check_contains "exists but is incomplete" "reports the partial release as incomplete"
check_output_has_line "skip=false" "sets skip=false for a partial release"

echo "=== Test 11: Verify does not skip when no release exists ==="
reset_state
REPO_DIR="$(make_tag_repo)"
run_verify "$REPO_DIR"
check_exit 0 "verify exits 0 with no release"
check_output_has_line "skip=false" "sets skip=false when no release exists"

echo
echo "=== Summary ==="
echo "PASS: $PASS"
echo "FAIL: $FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
