#!/usr/bin/env python3
"""Sync GitHub releases to GitLab (upsert by tag name).

Environment:
  GITLAB_TOKEN   required, GitLab PAT with api scope
  GITHUB_TOKEN   optional, GitHub token for API rate limits
  GITLAB_PROJECT_ID default 90374351
  GITLAB_API_BASE   default https://gitlab.com/api/v4
  GITHUB_REPO       default genrihx2/MuMuManager-CLI-Menu
  TAG               optional, sync only this tag; otherwise all releases
"""
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime

GITLAB_TOKEN = os.environ.get("GITLAB_TOKEN", "").strip()
GITHUB_TOKEN = os.environ.get("GITHUB_TOKEN", "").strip()
PROJECT_ID = os.environ.get("GITLAB_PROJECT_ID", "90374351").strip()
GITLAB_API = os.environ.get("GITLAB_API_BASE", "https://gitlab.com/api/v4").rstrip("/")
GITHUB_REPO = os.environ.get("GITHUB_REPO", "genrihx2/MuMuManager-CLI-Menu").strip()
TAG_FILTER = os.environ.get("TAG", "").strip()


def http_json(method, url, headers=None, body=None):
    headers = dict(headers or {})
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
        headers.setdefault("Content-Type", "application/json; charset=utf-8")
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read().decode("utf-8")
            try:
                return resp.status, (json.loads(raw) if raw else None), raw
            except json.JSONDecodeError:
                return resp.status, None, raw
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", "replace")
        try:
            return e.code, (json.loads(raw) if raw else None), raw
        except json.JSONDecodeError:
            return e.code, None, raw


def gh_headers():
    h = {"User-Agent": "mumu-gitlab-release-sync", "Accept": "application/vnd.github+json"}
    if GITHUB_TOKEN:
        h["Authorization"] = "Bearer " + GITHUB_TOKEN
    return h


def fetch_github_releases():
    out = []
    page = 1
    while page <= 20:
        url = "https://api.github.com/repos/%s/releases?per_page=100&page=%d" % (GITHUB_REPO, page)
        status, data, raw = http_json("GET", url, gh_headers())
        if status != 200 or not isinstance(data, list):
            raise RuntimeError("GitHub releases request failed: HTTP %d %s" % (status, raw[:300]))
        if not data:
            break
        out.extend(data)
        if len(data) < 100:
            break
        page += 1
    return out


def gitlab_headers():
    return {"PRIVATE-TOKEN": GITLAB_TOKEN}


def fetch_gitlab_releases():
    out = {}
    page = 1
    while True:
        url = "%s/projects/%s/releases?per_page=100&page=%d" % (GITLAB_API, PROJECT_ID, page)
        status, data, raw = http_json("GET", url, gitlab_headers())
        if status == 401:
            print("GitLab token is invalid or revoked (HTTP 401); skipping sync. Re-authorize the token.", file=sys.stderr)
            return None
        if status != 200 or not isinstance(data, list):
            raise RuntimeError("GitLab releases list failed: HTTP %d %s" % (status, raw[:300]))
        for rel in data:
            if rel and rel.get("tag_name"):
                out[rel["tag_name"]] = rel
        if len(data) < 100:
            break
        page += 1
    return out


def gitlab_links(tag):
    url = "%s/projects/%s/releases/%s/assets/links?per_page=100" % (GITLAB_API, PROJECT_ID, urllib.parse.quote(tag, safe=""))
    status, data, raw = http_json("GET", url, gitlab_headers())
    if status != 200 or not isinstance(data, list):
        return []
    return data


def delete_gitlab_link(tag, link_id):
    url = "%s/projects/%s/releases/%s/assets/links/%s" % (GITLAB_API, PROJECT_ID, urllib.parse.quote(tag, safe=""), link_id)
    status, data, raw = http_json("DELETE", url, gitlab_headers())
    return status


def post_gitlab_link(tag, name, url_value):
    url = "%s/projects/%s/releases/%s/assets/links" % (GITLAB_API, PROJECT_ID, urllib.parse.quote(tag, safe=""))
    body = {"name": name, "url": url_value, "link_type": "package"}
    status, data, raw = http_json("POST", url, gitlab_headers(), body)
    return status, raw


def iso_time(value):
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone().strftime("%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        return value


def sync_one(gr, existing):
    tag = gr["tag_name"]
    name = gr.get("name") or tag
    description = gr.get("body") or ""
    released_at = iso_time(gr.get("published_at"))
    gh_links = [(a.get("name"), a.get("browser_download_url"))
                for a in (gr.get("assets") or [])
                if a.get("name") and a.get("browser_download_url")]

    if tag not in existing:
        body = {
            "tag_name": tag,
            "name": name,
            "description": description,
            "assets": {
                "links": [{"name": n, "url": u, "link_type": "package"} for (n, u) in gh_links]
            },
        }
        # GitLab needs a ref when the tag does not exist in the project yet. The
        # Release workflow creates tags with GITHUB_TOKEN, so its tag push does not
        # trigger the GitLab mirror sync. Create the missing tag from the release
        # target branch (the GitHub release object exposes it as target_commitish).
        ref = (gr.get("target_commitish") or "").strip() or "main"
        body["ref"] = ref
        if released_at:
            body["released_at"] = released_at
        url = "%s/projects/%s/releases" % (GITLAB_API, PROJECT_ID)
        status, data, raw = http_json("POST", url, gitlab_headers(), body)
        if 200 <= status < 300:
            print("created %s" % tag)
            return True
        if status != 409:
            print("FAIL create %s: HTTP %d %s" % (tag, status, raw[:300]), file=sys.stderr)
            return False
        # 409: GitLab already has a release for this tag (for example, a
        # tag-push auto release created after our release list was fetched).
        # Fall through to update it with the GitHub notes and assets.

    body = {"name": name, "description": description}
    if released_at:
        body["released_at"] = released_at
    url = "%s/projects/%s/releases/%s" % (GITLAB_API, PROJECT_ID, urllib.parse.quote(tag, safe=""))
    status, data, raw = http_json("PUT", url, gitlab_headers(), body)
    if not (200 <= status < 300):
        print("FAIL update %s: HTTP %d %s" % (tag, status, raw[:300]), file=sys.stderr)
        return False
    # Replace asset links with GitHub assets.
    for link in gitlab_links(tag):
        if link and link.get("id") is not None:
            delete_gitlab_link(tag, link["id"])
    for link_name, link_url in gh_links:
        post_gitlab_link(tag, link_name, link_url)
    print("updated %s" % tag)
    return True


def main():
    if not GITLAB_TOKEN:
        print("GITLAB_TOKEN is not set; skipping sync.", file=sys.stderr)
        return 0
    releases = fetch_github_releases()
    if TAG_FILTER:
        releases = [r for r in releases if r.get("tag_name") == TAG_FILTER]
    if not releases:
        print("No GitHub releases to sync.")
        return 0

    existing = fetch_gitlab_releases()
    if existing is None:
        return 0
    ok = True
    for gr in releases:
        if not sync_one(gr, existing):
            ok = False
    if not ok:
        return 1
    print("Synced %d release(s)." % len(releases))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY