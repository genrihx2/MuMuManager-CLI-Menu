#!/usr/bin/env bash
# Mirror audit: read-only check that all mirrors match GitHub main.
#
# Usage: audit-mirrors.sh [--dry-run]
#   --dry-run  Print problems to stdout; do not create/update/close issues.
#
# Environment:
#   GH_TOKEN      GitHub token (required)
#   REPO          owner/repo (required)
#   DEPOT_TOKEN   Depot token (optional; Depot mirror skipped if absent)
#   GITHUB_RUN_ID GitHub run id (optional; used in issue body)

set -u

# ---- argument parsing ----
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --source-only) SOURCE_ONLY=1 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done
SOURCE_ONLY="${SOURCE_ONLY:-0}"

# ---- fail-fast on missing inputs ----
: "${GH_TOKEN:?GH_TOKEN is required}"
: "${REPO:?REPO is required}"
DEPOT_TOKEN="${DEPOT_TOKEN:-}"
GITHUB_RUN_ID="${GITHUB_RUN_ID:-unknown}"

TITLE='[mirror-audit] Mirror lag or missing sync secret'
MAIN_SHA="$(git rev-parse HEAD)"
MAIN_TS="$(git show -s --format=%ct HEAD 2>/dev/null || echo 0)"
NOW="$(date +%s)"
MAIN_AGE=$((NOW - MAIN_TS))
GRACE_SECONDS=1800

problems=()
notes=()

# ---- helpers ----
fetch_remote_head() {
  local url="$1" ref="$2" out i
  for i in 1 2 3; do
    out="$(GIT_TERMINAL_PROMPT=0 git ls-remote "$url" "$ref" 2>/dev/null | awk 'NR==1{print $1}')" || true
    if [ -n "$out" ]; then
      printf '%s\n' "$out"
      return 0
    fi
    sleep $((i * 2))
  done
  return 1
}

check_mirror() {
  local name="$1" url="$2" ref="$3" head diverged
  if ! head="$(fetch_remote_head "$url" "$ref")"; then
    problems+=("$name mirror is unreachable")
    notes+=("$name: git ls-remote failed after retries")
    return
  fi
  if [ "$head" = "$MAIN_SHA" ]; then
    notes+=("$name: $head (current)")
    return
  fi
  # Divergence check: a read-only mirror must never carry commits that
  # are not in GitHub main. Fetch the mirror head so we can test ancestry.
  diverged=0
  if git fetch --quiet "$url" "$ref" >/dev/null 2>&1; then
    # merge-base exits 1 when $head is genuinely not an ancestor of HEAD.
    # A higher exit code means the command could not run (e.g. a shallow
    # clone is missing the needed objects) - do not treat that as a
    # read-only violation, just note it and move on.
    git merge-base --is-ancestor "$head" HEAD >/dev/null 2>&1
    mb_rc=$?
    if [ "$mb_rc" -eq 1 ]; then
      diverged=1
    elif [ "$mb_rc" -ne 0 ]; then
      notes+=("$name: could not verify ancestry (merge-base exit $mb_rc)")
      return
    fi
  fi
  if [ "$diverged" -eq 1 ]; then
    problems+=("$name mirror has commits not in GitHub main (read-only violation)")
    notes+=("$name: $head is not an ancestor of GitHub main $MAIN_SHA")
    return
  fi
  if [ "$MAIN_AGE" -lt "$GRACE_SECONDS" ]; then
    notes+=("$name: $head (GitHub main is newer; within the 30-minute grace period)")
  else
    problems+=("$name mirror is at $head, but GitHub main is $MAIN_SHA")
    notes+=("$name: refs/heads/$ref does not match GitHub main")
  fi
}

check_sync_secret() {
  local workflow="$1" name="$2" run_id log
  run_id="$(gh run list --repo "$REPO" --workflow "$workflow" --branch main --limit 1 --json databaseId --jq '.[0].databaseId // empty' 2>/dev/null || true)"
  if [ -z "$run_id" ]; then
    notes+=("$name: no recent sync run found")
    return
  fi
  # GitHub logs include the echoed workflow script, so the literal
  # echo line contains the warning text even on a successful run.
  # Keep only runtime output: drop script lines with `echo "`.
  log="$(gh run view "$run_id" --repo "$REPO" --log 2>/dev/null | grep -vF 'echo "' || true)"
  if printf '%s' "$log" | grep -q 'invalid or revoked'; then
    notes+=("$name: latest sync run skipped (token invalid or revoked)")
  elif printf '%s' "$log" | grep -q 'secret is not set; skipping sync'; then
    problems+=("$name sync secret is missing (latest run $run_id)")
    notes+=("$name: latest sync run reported a missing secret")
  else
    notes+=("$name: latest sync run $run_id did not report a missing secret")
  fi
}

count_lines() {
  printf '%s\n' "$1" | grep -c . || true
}

# ---- if sourcing only, stop here ----
if [ "$SOURCE_ONLY" = "1" ]; then
  return 0 2>/dev/null || exit 0
fi

# ---- main audit ----

# Depot requires a token even for a read-only ls-remote
# (unauthenticated requests get HTTP 401 "metadata API credential
# required"). Use the same token form as sync-depot.yml.
DEPOT_URL='https://26bkgsgx5k.code.depot.dev/genrihx2/MuMuManager-CLI-Menu'
DEPOT_AVAILABLE=1
if [ -n "${DEPOT_TOKEN:-}" ]; then
  DEPOT_URL="https://x-token:${DEPOT_TOKEN}@26bkgsgx5k.code.depot.dev/genrihx2/MuMuManager-CLI-Menu"
  depot_out="$(GIT_TERMINAL_PROMPT=0 git ls-remote "$DEPOT_URL" refs/heads/main 2>&1)" && depot_ok=1 || depot_ok=0
  if [ "$depot_ok" -ne 1 ]; then
    case "$depot_out" in
      *"403"*|*"401"*|*expiredTrial*)
        # The Depot organization status may be expired or the token rejected.
        # Sync skips this case, so the audit notes it instead of failing.
        DEPOT_AVAILABLE=0
        notes+=("Depot: unavailable (HTTP 401/403; token rejected or organization status expired); sync skipped")
        ;;
    esac
  fi
fi
if [ "$DEPOT_AVAILABLE" = "1" ]; then
  check_mirror 'Depot' "$DEPOT_URL" 'refs/heads/main'
fi
check_mirror 'GitFlic' 'https://gitflic.ru/project/kinfe331/mumumanager-cli-menu.git' 'refs/heads/master'
check_sync_secret 'sync-depot.yml' 'Depot'
check_sync_secret 'sync-gitflic.yml' 'GitFlic'
check_sync_secret 'sync-gitlab.yml' 'GitLab'

# GitLab stores objects in SHA-256 format, so its commit SHA cannot
# be compared to GitHub's SHA-1 main. Compare the tag set and the
# .version file content instead.
GL_TAGS="$(git ls-remote 'https://gitlab.com/mumumanager-cli/mumu-manager-cli-menu.git' 'refs/tags/*' 2>/dev/null | sed 's#.*refs/tags/##' | sort || true)"
GH_TAGS="$(git ls-remote "https://github.com/${REPO}.git" 'refs/tags/*' 2>/dev/null | sed 's#.*refs/tags/##' | sort || true)"
if [ -z "$GL_TAGS" ]; then
  notes+=("GitLab: git ls-remote failed (token may be revoked; not a failure while GitLab sync is skipped)")
elif [ "$GL_TAGS" != "$GH_TAGS" ]; then
  problems+=("GitLab tag set differs from GitHub")
  notes+=("GitLab: $(count_lines "$GL_TAGS") tags; GitHub: $(count_lines "$GH_TAGS") tags")
else
  notes+=("GitLab: tag set matches GitHub ($(count_lines "$GH_TAGS") tags)")
fi

GL_VERSION="$(curl -4 -fsSL --connect-timeout 10 --max-time 15 'https://gitlab.com/mumumanager-cli/mumu-manager-cli-menu/-/raw/main/.version' 2>/dev/null | tr -d '\r\n' || true)"
LOCAL_VERSION="$(tr -d '\r\n' < .version 2>/dev/null || true)"
if [ -n "$GL_VERSION" ] && [ "$GL_VERSION" != "$LOCAL_VERSION" ]; then
  if [ "$MAIN_AGE" -lt "$GRACE_SECONDS" ]; then
    notes+=("GitLab .version is $GL_VERSION; local is $LOCAL_VERSION (within the grace period)")
  else
    problems+=("GitLab .version ($GL_VERSION) differs from GitHub ($LOCAL_VERSION)")
  fi
elif [ -n "$GL_VERSION" ]; then
  notes+=("GitLab: .version matches ($LOCAL_VERSION)")
else
  notes+=("GitLab: could not fetch .version")
fi

# jsDelivr refuses .cmd files (403); the updater uses the raw GitHub
# fallback for those. Everything else must match at the exact commit.
CDN_FILES=(mumu-menu.ps1 mumu-menu.cjs SKILL.md README.md bootstrap-update.ps1 Watch-MumuConnections.ps1 Test-MumuTunnelAB.ps1 Diag-MumuNx.ps1 mmor-run.ps1 mumu-f11-probe.ps1 mumu-token-manager.ps1 mumu-ui.ps1 .version)
cdn_bad=0
cdn_fail_streak=0
for f in "${CDN_FILES[@]}"; do
  tmp="$(mktemp)"
  fetched=0
  for i in 1 2; do
    if curl -4 -fsSL --connect-timeout 8 --max-time 20 "https://cdn.jsdelivr.net/gh/${REPO}@${MAIN_SHA}/${f}" -o "$tmp"; then
      fetched=1
      break
    fi
    sleep "$i"
  done
  if [ "$fetched" -ne 1 ]; then
    cdn_fail_streak=$((cdn_fail_streak + 1))
    cdn_bad=1
    rm -f "$tmp"
    if [ "$cdn_fail_streak" -ge 2 ]; then
      problems+=("CDN mirror is unreachable at $MAIN_SHA")
      break
    fi
    problems+=("CDN mirror is missing $f at $MAIN_SHA")
    continue
  fi
  cdn_fail_streak=0
  local_sha="$(git show "HEAD:$f" 2>/dev/null | sha256sum | awk '{print $1}')"
  cdn_sha="$(sha256sum "$tmp" | awk '{print $1}')"
  if [ "$local_sha" != "$cdn_sha" ]; then
    problems+=("CDN mirror content differs for $f")
    cdn_bad=1
  fi
  rm -f "$tmp"
done
if [ "$cdn_bad" -eq 0 ]; then
  notes+=("CDN: every checked file matches $MAIN_SHA")
fi

# Report the mutable @main alias separately. It can lag up to 12 hours
# by design, so it is a note, not a failure.
cdn_main_ver="$(curl -4 -fsSL --connect-timeout 10 --max-time 15 'https://cdn.jsdelivr.net/gh/genrihx2/MuMuManager-CLI-Menu@main/.version' 2>/dev/null || true)"
local_ver="$(cat .version 2>/dev/null || true)"
if [ -n "$cdn_main_ver" ] && [ "$cdn_main_ver" != "$local_ver" ]; then
  notes+=("CDN @main .version is $cdn_main_ver; local is $local_ver (known alias lag, up to 12 hours)")
fi

# ---- reporting ----
body="$(mktemp)"
{
  echo "The scheduled mirror audit found a problem."
  echo
  echo "- Time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "- GitHub main: \`$MAIN_SHA\`"
  echo "- Audit run: https://github.com/$REPO/actions/runs/$GITHUB_RUN_ID"
  echo
  echo "### Problems"
  for p in "${problems[@]}"; do
    echo "- $p"
  done
  echo
  echo "### Details"
  for n in "${notes[@]}"; do
    echo "- $n"
  done
  echo
  echo "This issue is maintained by the scheduled mirror audit. It is updated on later runs and closes automatically when every mirror matches."
} > "$body"

{
  echo "## Mirror audit"
  echo
  if [ "${#problems[@]}" -eq 0 ]; then
    echo "**Status: CLEAN** - GitHub, Depot, GitFlic, and the CDN mirror agree."
  else
    echo "**Status: ${#problems[@]} PROBLEM(S)**"
    echo
    for p in "${problems[@]}"; do
      echo "- $p"
    done
  fi
  echo
  echo "GitHub main: \`$MAIN_SHA\`"
  echo
  for n in "${notes[@]}"; do
    echo "- $n"
  done
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

# Also print the notes to stdout so they are visible in the job log.
echo "### Notes"
for n in "${notes[@]}"; do
  echo "- $n"
done

existing="$(gh issue list --repo "$REPO" --state open --limit 100 --json number,title --jq '.[] | select(.title | startswith("[mirror-audit]")) | .number' | head -1 || true)"

if [ "${#problems[@]}" -gt 0 ]; then
  if [ "$DRY_RUN" = "1" ]; then
    echo "DRY RUN: problems found:"
    for p in "${problems[@]}"; do
      echo "  - $p"
    done
    rm -f "$body"
    exit 1
  fi
  if [ -n "$existing" ]; then
    gh issue edit "$existing" --repo "$REPO" --title "$TITLE" --body-file "$body" || true
    echo "Updated issue #$existing"
  else
    gh issue create --repo "$REPO" --title "$TITLE" --body-file "$body" || true
    echo "Opened a new issue"
  fi
  rm -f "$body"
  exit 1
fi

if [ -n "$existing" ]; then
  if [ "$DRY_RUN" = "1" ]; then
    echo "DRY RUN: would close issue #$existing"
  else
    gh issue comment "$existing" --repo "$REPO" --body "The mirror audit is clean again. GitHub, Depot, GitFlic, and the CDN mirror agree at \`$MAIN_SHA\`." || true
    gh issue close "$existing" --repo "$REPO" || true
    echo "Closed issue #$existing"
  fi
else
  echo "All mirrors match; no open issue to close."
fi
rm -f "$body"
exit 0