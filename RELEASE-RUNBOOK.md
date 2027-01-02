# MuMuManager CLI Menu — Archil experiment release runbook

This is a handoff for **publishing the `@mumu-manager/archil-experiment`** release artifact.
It is a local planning doc, not an automated pipeline. Running the steps here requires
state-changing Git actions and possibly npm registry + CI dispatch, which are not done
automatically in this workspace.

## What is being released

- Package: `@mumu-manager/archil-experiment` 0.1.0
- Generated release artifact: `archil/release-notes.json`
- Generator: `archil/release-notes.cjs`
- Readme: `archil/README.md`

The experiment is meant to be shipped as a small independent bundle alongside the main
MuMuManager CLI Menu repo. It is **not** part of the main MuMu release.

## Before running this

1. Decide the shipping mechanism first:
   - npm publish of the experiment package, or
   - attaching the experiment bundle to a MuMu release artifact, or
   - some other distribution channel.
2. Make sure the generated release artifact is up to date:
   ```powershell
   node archil\release-notes.cjs
   ```
3. Confirm the generated artifact looks right:
   - `bundleFiles` should be forward-slash, repo-root-relative paths.
   - `archiveManifest` should list the same files with sizes and paths.
   - `commitish` should be the HEAD you intend to ship.

## Release notes used here

This experiment uses **machine-readable** release notes in `archil/release-notes.json`.
They are generated from the package manifest + tree state + current git HEAD and are meant
for a bundler/CI, not for human prose.

If you want human-readable release notes tied to previous tags, that is a separate feature
(not implemented in this experiment). The GitHub “generate release notes” / “select a previous
tag” workflow is about prose release notes linked to tags; this experiment does not provide that
UI.

## Release steps (template)

1. Regenerate the release artifact:
   ```powershell
   node archil\release-notes.cjs
   ```
2. Verify the generated artifact:
   - inspect `archil/release-notes.json`
   - confirm `bundleFiles` and `archiveManifest` are the files you expect
   - confirm `commitish` matches the intended HEAD
3. Commit the experiment source you intend to ship:
   - `archil/package.json`
   - `archil/README.md`
   - `archil/release-notes.cjs`
   - plus the repo-root files the experiment references:
     - `archil-storage.mjs`
     - `check-archil-persistence.mjs`
     - `mumu-menu.ps1`  (contains the built-in Archil/GitFlic token managers, DPAPI; see README "Organizations")
4. Do **not** commit `archil/release-notes.json` as permanent source. It is generated output
   and is ignored by `.gitignore`. Regenerate it from the committed generator when needed.
5. Choose and run the publishing step for your chosen mechanism:
   - npm publish, or
   - attach bundle to a MuMu release, or
   - other distribution channel.
6. After publishing, update any pointers that consumers use to find the experiment
   (readme pointers, package registry links, release artifact manifests, etc.).

## Scope and boundaries

- This runbook is only for the archil experiment release artifact.
- The main MuMu release workflow and main release ZIP list are separate and unchanged.
- Publishing steps that require auth, CI dispatch, or remote git operations are not run
  automatically here; they are described so a human or another automation can execute them.

## Archil auto-sync (CI secret setup)

The GitHub workflow `.github/workflows/sync-archil.yml` writes every file from
`release-files.txt` plus `update-bundle.sha256` to the Archil disk from
`ARCHIL_DISK_ID` under `main/` (script `scripts/sync-archil.mjs`, local run:
`npm run sync:archil`). It runs on every push to `main`, after a successful
Release run, and on manual dispatch. Until the secrets are set the job skips
with a note and stays green, like the GitLab and GitFlic syncs.

Secrets / variables (names only, never print the values):

```powershell
gh secret set ARCHIL_API_KEY --repo genrihx2/MuMuManager-CLI-Menu   # key-... from https://console.archil.com/api-keys
gh secret set ARCHIL_DISK_ID --repo genrihx2/MuMuManager-CLI-Menu   # dsk-... target disk
gh variable set ARCHIL_REGION --repo genrihx2/MuMuManager-CLI-Menu --body aws-us-east-1   # optional
```

Verify: `gh secret list --repo genrihx2/MuMuManager-CLI-Menu` shows
`ARCHIL_API_KEY` and `ARCHIL_DISK_ID`; a manual run of the workflow ends with
`Synced N file(s) + update-bundle.sha256 to Archil under main/`. Turn it off by
deleting the two secrets. A local check with a real key: `npm run check:archil`.

## GitFlic mirror sync (CI secret setup)

The GitHub workflow `.github/workflows/sync-gitflic.yml` pushes `main` to the
GitFlic repository as branch `master` on every push to `main`. GitFlic rejects
personal API tokens for HTTPS git push (verified live: all three URL forms
failed), so CI uses a project deploy token with `REPOSITORY_WRITE` scope.
This is the working path, verified live on 2026-12-12: run `48995396343`
pushed `ffcc0ea` to `master`. Until the secrets below are set, the workflow
runs and skips the push gracefully.

The SSH secret `GITFLIC_SSH_KEY` is **not used anymore** and is deleted from
the GitHub repository secrets. Do not recreate it: adding a CI SSH key to
GitFlic via `POST /user/settings/add-ssh-key` returned HTTP 500 for every
token (including a fresh `USER_WRITE` access token), the admin endpoint is
not accessible to a normal user, and the GitFlic server rejected the CI key
with `Permission denied` even when the matching public key was pasted on the
SSH keys page. Local pushes keep using the machine key
`~/.ssh/id_ed25519_gitflic` directly and are unaffected.

### Deploy token secrets `GITFLIC_DEPLOY_TOKEN` + `GITFLIC_TOKEN_USER` (working path)

1. Create the token. Either in the GitFlic project settings open
   **Deploy Tokens**, create a token with scope `REPOSITORY_WRITE`, and copy
   the value once (GitFlic shows it only at creation); **or** create it via
   the API with an existing authorized token kept only in memory and never
   printed:
   ```powershell
   # POST https://api.gitflic.ru/project/kinfe331/mumumanager-cli-menu/setting/deploy-token/create
   # header: Authorization: token <existing token>
   # body:   {"title":"github-actions-sync","scopes":["REPOSITORY_READ","REPOSITORY_WRITE"],"expiresAt":"2030-01-01"}
   ```
   A personal API token from the profile **API Tokens** page does **not**
   work for git push. GitFlic accepts only the project deploy token here.
2. Store the secrets in GitHub without printing the value:
   ```powershell
   gh secret set GITFLIC_DEPLOY_TOKEN --repo genrihx2/MuMuManager-CLI-Menu
   gh secret set GITFLIC_TOKEN_USER --repo genrihx2/MuMuManager-CLI-Menu
   # GITFLIC_TOKEN_USER value: kinfe331 (the alias of the token creator;
   # the workflow defaults to kinfe331 when this secret is absent)
   gh secret delete GITFLIC_SSH_KEY --repo genrihx2/MuMuManager-CLI-Menu
   ```
   Verify names only: `gh secret list --repo genrihx2/MuMuManager-CLI-Menu`
   must show `GITFLIC_DEPLOY_TOKEN` and `GITFLIC_TOKEN_USER`, and must not
   show `GITFLIC_SSH_KEY`.
3. The workflow pushes over HTTPS in the documented form
   `https://<alias>:<deploy token>@gitflic.ru/project/kinfe331/mumumanager-cli-menu.git`.
   If `GITFLIC_SSH_KEY` ever appears again, the workflow ignores it and
   still pushes with the deploy token.
4. Trigger a test run: push any commit to `main` (the workflow has no
   `workflow_dispatch` trigger). A green run plus
   `git ls-remote https://gitflic.ru/project/kinfe331/mumumanager-cli-menu.git refs/heads/master`
   equal to `main` proves the secrets work.

### Rotation and revocation

- To rotate the deploy token: create a new project deploy token with
  `REPOSITORY_WRITE`, replace the `GITFLIC_DEPLOY_TOKEN` secret, delete the
  old token on the GitFlic Deploy Tokens page, then run step 4 again.
- To turn CI sync off: delete the `GITFLIC_DEPLOY_TOKEN` and
  `GITFLIC_TOKEN_USER` secrets. The workflow then skips the push and stays
  green.
- Local pushes keep working without any of this: they use the machine key
  `~/.ssh/id_ed25519_gitflic` directly.

## Generated artifact notes

- `release-notes.json` is regenerated, not hand-edited.
- It is intentionally ignored by Git; do not treat it as the source of truth for release
  metadata. The source of truth is the generator + the committed experiment files.

## Pushing to main (bot auto-commit race)

`origin/main` can move between a `git pull` and a `git push`: the
RELEASES.md sync bot commits between them. A plain `git push` then fails
with "non-fast-forward", and a manual rebase can conflict on
RELEASES.md.

Use the retry helper instead of a bare push:

```bash
bash scripts/push-main.sh
```

It pulls with rebase, pushes, and retries on a rejected push (up to 5
attempts, with a short backoff). A rebase conflict stops the script so
you can resolve it by hand.

When the change needs no version bump (docs, tests, workflow), set
`MUMU_ALLOW_NO_BUMP=1` before calling the helper:

```bash
MUMU_ALLOW_NO_BUMP=1 bash scripts/push-main.sh
```

## Debugging releases without a valid gh token

The `gh` CLI token can be invalid (HTTP 401). When that happens, release
debugging (listing runs, reading job steps, checking drafts) still works
through the local git credential store and `curl`.

Get the token from git's credential store (never print it in logs):

```bash
TOKEN=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')
```

Use it with `curl` and the GitHub REST API:

```bash
curl -s -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/genrihx2/MuMuManager-CLI-Menu/actions/runs?head_sha=$SHA&per_page=10"
```

Notes:

- On Git Bash / Windows, do not write curl output to `/tmp/x.json` and then
  `require()` it with node: the path is not readable by node. Pipe curl's
  stdout straight into node via stdin instead.
- Asset uploads must go to `https://uploads.github.com/...`, not
  `api.github.com`. Posting the same path to `api.github.com` fails every
  time.
- `releases/tags/<tag>` returns 404 for a draft even with a push token. Use
  the list endpoint `releases?per_page=100` and filter by `tag_name`.
- `gh api` prints error bodies on stdout; trust only exit code 0 and a
  numeric id.

## Local machine note: GitHub hosts entries (this machine only)

This section is for the maintainer machine, not for installs. It is kept here because a
tunnel tool rewrites the Windows hosts file silently, and a rewrite there breaks `gh` and
Copilot without any error in this repo.

On this machine the tunnel tool writes its own address `217.60.179.6` for many names,
including `api.github.com` and the two Copilot hosts. That address accepts a connection
but never finishes the TLS handshake, so `api.github.com` times out. `github.com` keeps
working because it resolves to a different, real address. The known-good mapping is:

| Host | Address | Why |
| --- | --- | --- |
| `api.github.com` | `140.82.121.6` | Real GitHub API address. The tunnel address stalls the TLS handshake. |
| `api.individual.githubcopilot.com` | tunnel fake-IP, resolved live | Tunnel fake-IP (198.18.0.0/15). The real Copilot server presents a `*.individual.githubcopilot.com` certificate. |
| `proxy.individual.githubcopilot.com` | tunnel fake-IP, resolved live | Tunnel fake-IP, same certificate as above. |

The two Copilot addresses are resolved at run time from the tunnel DNS (system resolver,
bypassing the hosts file) instead of being hard-coded, because the tunnel can reallocate
them. Today they resolve to `198.18.4.96` (api) and `198.18.4.101` (proxy). A resolved
value is trusted only inside `198.18.0.0/15`; anything else is refused and nothing is
changed. A Copilot line holding an older fake-IP is `[STALE]`: check exits 1, `-Apply`
moves it to the live address.

The two Copilot hosts must not point at `140.82.121.6`: that server presents a
`*.github.com` certificate, so the Copilot name check fails. When both Copilot hosts
share one tunnel fake-IP, both still resolve and present the correct certificate.

Check and repair with `scripts/fix-github-hosts.ps1` (repo-only, not shipped):

```powershell
# Check only (no write). Exit 0 = all three correct, exit 1 = a line is wrong or missing.
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\fix-github-hosts.ps1

# Fix (administrator). Writes hosts.bak-ghhosts-<stamp> next to the hosts file first,
# then flushes the DNS cache.
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\fix-github-hosts.ps1 -Apply
```

The fixture tests `tests/test-github-hosts.ps1` and `tests/test-github-hosts-logon.ps1` run in CI (the `github-hosts` job in `.github/workflows/tests.yml`, both engines, one fixture per step) and gate releases via REQUIRED_LEGS in `release.yml`. Locally they prove the check/apply/backup behaviour
against a TEMP copy; it never touches the real hosts file.

A logon check catches a silent rewrite early. The task `MuMuManager-GitHubHostsCheck`
runs `scripts/check-github-hosts-logon.ps1` 30 seconds after logon (delay lets the
tunnel write land first). The wrapper only reads: on success it appends one OK line to
`%LOCALAPPDATA%\MuMuManager-CLI-Menu\github-hosts-check.log`; on failure it logs the
checker output there and shows one warning popup with the `-Apply` fix command. Install
it once from an elevated PowerShell (this machine denies limited users when registering
a root task):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-github-hosts-check.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-github-hosts-check.ps1 -RunNow   # test it now
```

The installer uses the Task Scheduler COM API, not `schtasks.exe`: on this machine
`schtasks /DELAY` rejects every value format, and `New-ScheduledTaskTrigger` has no
`-Delay` parameter in Windows PowerShell 5.1, while the COM trigger exposes `Delay`
directly (`PT30S`). Remove the task with `-Remove`. The fixture test
`tests/test-github-hosts-logon.ps1` proves the wrapper log/exit behaviour against a
stub checker.
