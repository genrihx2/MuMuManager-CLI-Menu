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
     - `mumu-menu.ps1`  (contains the built-in Depot/Archil token managers, DPAPI; see README "Organizations")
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

## GitFlic mirror sync (CI secret setup)

The GitHub workflow `.github/workflows/sync-gitflic.yml` pushes `main` to the
GitFlic repository as branch `master` on every push to `main`. GitFlic rejects
personal API tokens for HTTPS git push (verified live: all three URL forms
failed), so CI needs one of two credentials. The SSH key is the preferred one.
Until a secret is set, the workflow runs and skips the push gracefully.

### Option A — SSH key secret `GITFLIC_SSH_KEY` (preferred)

One-time setup. Do not reuse the key that lives on this machine
(`~/.ssh/id_ed25519_gitflic`); create a separate CI-only key pair so it can be
revoked without touching the local setup.

1. Create the CI key pair with no passphrase:
   ```powershell
   ssh-keygen -t ed25519 -C "github-actions-sync-gitflic" -f "$env:TEMP\id_ed25519_gitflic_ci" -N ""
   ```
2. Add the **public** key to GitFlic:
   - Open https://gitflic.ru/settings/keys (the SSH keys page — not the GPG page).
   - Paste the contents of `$env:TEMP\id_ed25519_gitflic_ci.pub` into the **Key** field.
   - Name it, for example `github-actions-sync-gitflic`, and save.
   - Confirm the fingerprint shown by GitFlic matches the local one:
     ```powershell
     ssh-keygen -lf "$env:TEMP\id_ed25519_gitflic_ci.pub"
     ```
3. Add the **private** key as a GitHub Actions secret:
   - Open the repository on GitHub → **Settings → Secrets and variables → Actions**.
   - Click **New repository secret**.
   - Name: `GITFLIC_SSH_KEY`
   - Value: the full text of `$env:TEMP\id_ed25519_gitflic_ci` (the private key,
     including the `-----BEGIN OPENSSH PRIVATE KEY-----` first line and the
     `-----END OPENSSH PRIVATE KEY-----` last line). Paste it exactly; do not
     strip line breaks.
   - Save.
4. Delete the local temp copies when done:
   ```powershell
   Remove-Item "$env:TEMP\id_ed25519_gitflic_ci", "$env:TEMP\id_ed25519_gitflic_ci.pub" -Force
   ```
   The secret now lives only in GitHub Actions. Never commit the private key,
   and never print it in chat or logs.
5. Trigger a test run: push any commit to `main`, or open the **Sync main to
   GitFlic** workflow in the Actions tab and check the run. A green run that
   pushed `main -> master` proves the secret works.

When `GITFLIC_SSH_KEY` is set, the workflow writes it to `~/.ssh/id_ed25519`,
pins the host key with `ssh-keyscan`, and pushes over
`git@gitflic.ru:kinfe331/mumumanager-cli-menu.git`.

### Option B — deploy token secrets (fallback)

Use this only if SSH cannot be added.

1. In the GitFlic project settings, open **Deploy Tokens**, create a token, and
   set its scope to `REPOSITORY_WRITE`. Copy the value once; GitFlic shows it
   only at creation.
2. In the GitHub repository, go to **Settings → Secrets and variables → Actions**
   and add:
   - `GITFLIC_DEPLOY_TOKEN` — the deploy token value.
   - `GITFLIC_TOKEN_USER` — the alias of the GitFlic user who created the token
     (the workflow defaults to `kinfe331` when this secret is absent).
3. The workflow then pushes over HTTPS in the documented form
   `https://<alias>:<deploy token>@gitflic.ru/project/kinfe331/mumumanager-cli-menu.git`.

### Rotation and revocation

- To rotate the SSH key: create a new CI key pair, add its public key in
  GitFlic, replace the `GITFLIC_SSH_KEY` secret value, delete the old key on
  the GitFlic SSH keys page, then run step 5 of Option A again.
- To turn CI sync off: delete the `GITFLIC_SSH_KEY` secret (and the deploy
  token secrets). The workflow then skips the push and stays green.
- Local pushes keep working without any of this: they use the machine key
  `~/.ssh/id_ed25519_gitflic` directly.

## Generated artifact notes

- `release-notes.json` is regenerated, not hand-edited.
- It is intentionally ignored by Git; do not treat it as the source of truth for release
  metadata. The source of truth is the generator + the committed experiment files.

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
