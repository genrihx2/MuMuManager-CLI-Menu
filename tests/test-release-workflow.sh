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
#     broken published release); the "Delete draft release on failure"
#     step then deletes that draft, but never a published release
#   - the fake gh has NO releases/tags/<tag> endpoint: GitHub returns 404
#     there for drafts (v10.4.269), so the steps must use the list endpoint
#     and the release id
#   - uploads must use https://uploads.github.com (v10.4.270 failed 4 times
#     posting the asset path to api.github.com)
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
    m = re.search(r'(?m)^      - name: ' + re.escape(name) + r'\n(.*?)(?=^      - name: |^  [a-zA-Z_]+:|^  # |\Z)', text, re.S)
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

for step, fname in (('Verify tag content', 'verify.sh'), ('Create release', 'create.sh'), ('Delete draft release on failure', 'cleanup.sh')):
    with open(outdir + '/' + fname, 'w', encoding='utf-8', newline='\n') as f:
        f.write(extract(step))
PY

[ -s "$TEST_TMP/verify.sh" ] && [ -s "$TEST_TMP/create.sh" ] && [ -s "$TEST_TMP/cleanup.sh" ] || { echo "FAIL: could not extract workflow steps"; exit 1; }

# --- fake gh ---------------------------------------------------------------
BIN="$TEST_TMP/bin"
mkdir -p "$BIN"
cat > "$BIN/gh" << 'MOCK'
#!/usr/bin/env bash
# Fake gh for the release workflow steps. State is in $GH_STATE:
#   id, draft                  -> the release that "exists" on GitHub
#   assets                     -> one "<asset-id> <name>" line per asset
#   create_failures, upload_failures, publish_failures -> pending failures
#   calls.log                  -> every gh call, for assertions
# The by-tag endpoint (releases/tags/<tag>) is deliberately unsupported:
# GitHub answers 404 there for drafts, and the steps must not use it.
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
notfound() {
  echo '{"message":"Not Found","documentation_url":"https://docs.github.com/rest/releases/releases","status":"404"}'
  echo "gh: Not Found (HTTP 404)" >&2
  exit 1
}
http500() {
  echo '{"message":"Server Error","status":"500"}'
  echo "gh: Server Error (HTTP 500)" >&2
  exit 1
}
cmd="${1:-}"; shift || true
case "$cmd" in
  api)
    method="GET"; jqexpr=""; input=""; fields=""; url=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --method) method="$2"; shift 2 ;;
        --jq) jqexpr="$2"; shift 2 ;;
        -f|-F) fields="$fields $2"; shift 2 ;;
        -H) shift 2 ;;
        --input) input="$2"; shift 2 ;;
        --paginate) shift ;;
        *) url="$1"; shift ;;
      esac
    done
    log "api $method $url --jq $jqexpr"
    case "$url" in
      "repos/o/r/releases/tags/"*)
        echo "fake gh: releases/tags endpoint must not be used (404 for drafts)" >&2
        exit 1 ;;
      "repos/o/r/releases?per_page=100")
        if [ -f "$S/id" ]; then
          case "$jqexpr" in
            *'select(.tag_name == "'*'| .id')
              cat "$S/id" ;;
            *'select(.tag_name == "'*)
              if [ "$(cat "$S/draft")" = "true" ]; then
                echo draft
              else
                awk '{print $2}' "$S/assets"
              fi ;;
            *) echo "fake gh: unsupported jq: $jqexpr" >&2; exit 1 ;;
          esac
        fi ;;
      "repos/o/r/releases")
        [ "$method" = "POST" ] || { echo "fake gh: unsupported: $method $url" >&2; exit 1; }
        case "$fields" in
          *tag_name=*draft=true*) ;;
          *) echo "fake gh: create needs tag_name and draft=true (got:$fields)" >&2; exit 1 ;;
        esac
        case "$fields" in
          *body=@*)
            f="${fields#*body=@}"; f="${f%% *}"
            [ -s "$f" ] || { echo "fake gh: body file missing: $f" >&2; exit 1; } ;;
        esac
        if fail_once create_failures; then http500; fi
        echo 506790380 > "$S/id"
        echo true > "$S/draft"
        : > "$S/assets"
        echo 9001 > "$S/next_asset_id"
        if [ "$jqexpr" = ".id" ]; then echo 506790380; else echo '{"id":506790380,"draft":true}'; fi ;;
      "repos/o/r/releases/assets/"*)
        [ "$method" = "DELETE" ] || { echo "fake gh: unsupported: $method $url" >&2; exit 1; }
        [ -f "$S/id" ] || notfound
        aid="${url##*/}"
        if grep -q "^$aid " "$S/assets" 2>/dev/null; then
          grep -v "^$aid " "$S/assets" > "$S/assets.tmp" || true
          mv "$S/assets.tmp" "$S/assets"
        else
          notfound
        fi ;;
      "repos/o/r/releases/"*"/assets?name="*)
        echo "fake gh: asset upload must go to uploads.github.com, not api.github.com" >&2
        exit 1 ;;
      "https://uploads.github.com/repos/o/r/releases/"*"/assets?name="*)
        [ "$method" = "POST" ] || { echo "fake gh: unsupported: $method $url" >&2; exit 1; }
        [ -f "$S/id" ] || notfound
        name="${url##*?name=}"
        [ -n "$input" ] && [ -f "$input" ] || { echo "fake gh: upload input missing: $input" >&2; exit 1; }
        if fail_once upload_failures; then http500; fi
        if awk '{print $2}' "$S/assets" | grep -qxF "$name"; then
          echo '{"message":"Validation Failed"}'
          echo "gh: Validation Failed (HTTP 422)" >&2
          exit 1
        fi
        nid="$(cat "$S/next_asset_id" 2>/dev/null || echo 9001)"
        echo "$((nid + 1))" > "$S/next_asset_id"
        echo "$nid $name" >> "$S/assets"
        echo "{\"name\":\"$name\"}" ;;
      "repos/o/r/releases/"*"/assets?per_page=100")
        [ -f "$S/id" ] || notfound
        case "$jqexpr" in
          *'\(.id) \(.name)'*) cat "$S/assets" ;;
          *) echo "fake gh: unsupported jq: $jqexpr" >&2; exit 1 ;;
        esac ;;
      "repos/o/r/releases/"*)
        [ -f "$S/id" ] || notfound
        case "$method $jqexpr" in
          "GET .draft") cat "$S/draft" ;;
          "GET .assets[].name") awk '{print $2}' "$S/assets" ;;
          "DELETE ")
            rm -f "$S/id" "$S/draft"
            : > "$S/assets"
            echo '{}' ;;
          "PATCH "*)
            case "$fields" in
              *draft=false*) ;;
              *) echo "fake gh: patch needs -F draft=false (got:$fields)" >&2; exit 1 ;;
            esac
            if fail_once publish_failures; then http500; fi
            echo false > "$S/draft"
            echo '{"draft":false}' ;;
          *) echo "fake gh: unsupported: $method $url --jq $jqexpr" >&2; exit 1 ;;
        esac ;;
      *) echo "fake gh: unsupported api url: $url" >&2; exit 1 ;;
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

# Workspace for the Create release step: the ZIP, its sidecar, checksums and
# relnotes.md, as the earlier workflow steps leave them.
WORK="$TEST_TMP/work"
mkdir -p "$WORK"
printf 'zip\n' > "$WORK/$ZIP"
printf 'hash  %s\n' "$ZIP" > "$WORK/$ZIP.sha256"
printf 'hash  mumu-menu.ps1\n' > "$WORK/checksums.sha256"
printf '## Release notes\n' > "$WORK/relnotes.md"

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

# seed_release <draft:true|false> [asset ...] -> the release that exists
seed_release() {
  local draft="$1"; shift
  echo 506790380 > "$GH_STATE/id"
  echo "$draft" > "$GH_STATE/draft"
  : > "$GH_STATE/assets"
  local next=9001
  for n in "$@"; do
    echo "$next $n" >> "$GH_STATE/assets"
    next=$((next + 1))
  done
  echo "$next" > "$GH_STATE/next_asset_id"
}

# run_create -> runs the workflow's "Create release" step; sets RC, OUT
run_create() {
  OUT="$(cd "$WORK" && PATH="$BIN:$PATH" bash "$TEST_TMP/create.sh" 2>&1)"
  RC=$?
}

# run_cleanup -> runs "Delete draft release on failure" with the release_id
# the Create release step wrote to GITHUB_OUTPUT; sets RC, OUT
run_cleanup() {
  export RELEASE_ID; RELEASE_ID="$(sed -n 's/^release_id=//p' "$GITHUB_OUTPUT" | tail -n 1)"
  OUT="$(cd "$WORK" && PATH="$BIN:$PATH" bash "$TEST_TMP/cleanup.sh" 2>&1)"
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
  have="$(awk '{print $2}' "$GH_STATE/assets" | sort)"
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
check_output_has_line "used_pat=false" "writes used_pat=false"
check_output_has_line "release_id=506790380" "writes release_id for the cleanup step"
check_assets "all 3 assets attached"
check_file_eq "$GH_STATE/id" "506790380" "release created as a draft first"
check_file_eq "$GH_STATE/draft" "false" "release is no longer a draft"
check_call_count "^api POST repos/o/r/releases --jq \.id" 1 "draft created once"
check_call_count "^api POST https://uploads\.github\.com/repos/o/r/releases/506790380/assets\?name=" 3 "3 assets uploaded by release id on uploads.github.com"
check_call_count "^api POST repos/o/r/releases/506790380/assets" 0 "no asset posted to api.github.com"
check_call_count "^api PATCH repos/o/r/releases/506790380" 1 "release published once"
check_call_count "releases/tags" 0 "never uses the by-tag endpoint"

echo "=== Test 2: failed asset upload is retried and then published ==="
reset_state
echo 1 > "$GH_STATE/upload_failures"
run_create
check_exit 0 "upload retry succeeds"
check_contains "asset upload $ZIP attempt 1 failed" "logs the failed upload attempt"
check_contains "=== Release $TAG published with 3 assets ===" "reports published release"
check_assets "all 3 assets attached after retry"
check_file_eq "$GH_STATE/draft" "false" "release is published after retry"
check_call_count "^api POST https://uploads\.github\.com/repos/o/r/releases/506790380/assets\?name=" 4 "asset upload tried 4 times (3 + 1 retry)"
check_call_count "^api POST repos/o/r/releases --jq \.id" 1 "draft created once"

echo "=== Test 3: failed asset upload every time exits 1, cleanup deletes the draft ==="
reset_state
echo 10 > "$GH_STATE/upload_failures"
run_create
check_exit 1 "permanent upload failure exits 1"
check_contains "Failed to upload release asset" "reports upload failure"
check_file_eq "$GH_STATE/id" "506790380" "creates the draft even when a no-release lookup happens first"
check_file_eq "$GH_STATE/draft" "true" "release stays a draft when the step exits"
check_call_count "^api PATCH " 0 "draft is never published"
check_call_count "^api POST https://uploads\.github\.com/repos/o/r/releases/506790380/assets\?name=$ZIP " 4 "failed asset tried 4 times"
check_output_has_line "release_id=506790380" "writes release_id for the cleanup step"
run_cleanup
check_exit 0 "cleanup exits 0"
check_contains "Deleted draft release $TAG (id 506790380)" "cleanup deletes the orphan draft"
check_file_eq "$GH_STATE/id" "" "draft release is gone after cleanup"
check_call_count "^api DELETE repos/o/r/releases/506790380 " 1 "draft deleted once"

echo "=== Test 4: failed draft create is retried ==="
reset_state
echo 1 > "$GH_STATE/create_failures"
run_create
check_exit 0 "create retry succeeds"
check_contains "create draft release attempt 1 failed" "logs the failed create attempt"
check_call_count "^api POST repos/o/r/releases --jq \.id" 2 "draft create tried twice"
check_file_eq "$GH_STATE/draft" "false" "release is published after create retry"

echo "=== Test 5: re-run repairs an existing draft (partial asset) ==="
reset_state
seed_release true checksums.sha256
run_create
check_exit 0 "draft repair exits 0"
check_contains "already exists (id 506790380) - reusing it" "reuses the existing draft"
check_call_count "^api POST repos/o/r/releases --jq \.id" 0 "does not create a second release"
check_call_count "^api DELETE repos/o/r/releases/assets/" 1 "deletes the leftover asset before upload"
check_call_count "^api POST https://uploads\.github\.com/repos/o/r/releases/506790380/assets\?name=" 3 "uploads all 3 assets again"
check_assets "all 3 assets present"
check_file_eq "$GH_STATE/draft" "false" "draft is published"

echo "=== Test 6: re-run repairs a published release with a missing asset ==="
reset_state
seed_release false checksums.sha256 "$ZIP"
run_create
check_exit 0 "published-release repair exits 0"
check_call_count "^api POST repos/o/r/releases --jq \.id" 0 "does not create a second release"
check_assets "all 3 assets attached"
check_call_count "^api PATCH " 0 "already published release is not edited"

echo "=== Test 7: publish failure can be retried ==="
reset_state
echo 1 > "$GH_STATE/publish_failures"
run_create
check_exit 0 "publish retry succeeds"
check_contains "publish (draft=false) attempt 1 failed" "logs the failed publish attempt"
check_call_count "^api PATCH repos/o/r/releases/506790380" 2 "publish tried twice"
check_file_eq "$GH_STATE/draft" "false" "release is published after retry"

echo "=== Test 8: Verify skips a published release with all 3 assets ==="
reset_state
REPO_DIR="$(make_tag_repo)"
seed_release false $ASSET_NAMES
run_verify "$REPO_DIR"
check_exit 0 "verify exits 0"
check_contains "already published with all assets" "reports the release is complete"
check_output_has_line "skip=true" "sets skip=true"
check_call_count "releases/tags" 0 "never uses the by-tag endpoint"

echo "=== Test 9: Verify does not skip a draft ==="
reset_state
REPO_DIR="$(make_tag_repo)"
seed_release true $ASSET_NAMES
run_verify "$REPO_DIR"
check_exit 0 "verify exits 0 for a draft"
check_contains "exists but is incomplete" "reports the draft as incomplete"
check_output_has_line "skip=false" "sets skip=false for a draft"

echo "=== Test 10: Verify does not skip a published release with a missing asset ==="
reset_state
REPO_DIR="$(make_tag_repo)"
seed_release false checksums.sha256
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

echo "=== Test 12: cleanup keeps a published release ==="
reset_state
seed_release false $ASSET_NAMES
printf 'release_id=506790380\n' > "$GITHUB_OUTPUT"
run_cleanup
check_exit 0 "cleanup exits 0 for a published release"
check_contains "is published - leaving it in place" "cleanup reports the published release"
check_file_eq "$GH_STATE/id" "506790380" "published release is not deleted"
check_call_count "^api DELETE " 0 "no delete call for a published release"

echo "=== Test 13: cleanup does nothing when the release cannot be read ==="
reset_state
printf 'release_id=999\n' > "$GITHUB_OUTPUT"
run_cleanup
check_exit 0 "cleanup exits 0 when the release is missing"
check_contains "not deleting anything" "cleanup warns when the state is unknown"
check_call_count "^api DELETE " 0 "no delete call when the state is unknown"

echo "=== Test 14: permanent publish failure exits 1, cleanup deletes the draft ==="
reset_state
echo 10 > "$GH_STATE/publish_failures"
run_create
check_exit 1 "permanent publish failure exits 1"
check_file_eq "$GH_STATE/draft" "true" "release is still a draft after publish failures"
check_output_has_line "release_id=506790380" "writes release_id for the cleanup step"
run_cleanup
check_exit 0 "cleanup exits 0"
check_file_eq "$GH_STATE/id" "" "unpublished draft is gone after cleanup"
check_call_count "^api DELETE repos/o/r/releases/506790380 " 1 "draft deleted once"

echo
echo "=== Summary ==="
echo "PASS: $PASS"
echo "FAIL: $FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
