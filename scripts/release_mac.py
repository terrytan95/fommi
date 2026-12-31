#!/usr/bin/env python3
"""Public Fommi macOS releases after a verified main fast-forward on the build Mac."""

import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess as sp
import sys
import tempfile
import time

REPO = "terrytan95/fommi"
REMOTE = f"https://github.com/{REPO}.git"


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def read(*args):
    return sp.check_output(args, text=True).strip()


def api(path="", *args):
    return json.loads(read("gh", "api", "--hostname", "github.com", f"repos/{REPO}{path}", *args))


def version(ref):
    value = read("git", "show", f"{ref}:Version.xcconfig")
    match = re.fullmatch(r"MARKETING_VERSION = 0\.0\.([1-9][0-9]{0,4})", value)
    check(match and int(match[1]) <= 65535, "Invalid Fommi version")
    return int(match[1])


def verify_main(sha):
    repo = api()
    check(repo["id"] == 1516677938 and repo["full_name"] == REPO and repo["default_branch"] == "main"
          and repo["private"] is False and repo["visibility"] == "public",
          "Only the public Fommi repository is eligible")
    check(api("/commits/main")["sha"] == sha == read("git", "rev-parse", "HEAD")
          and read("git", "branch", "--show-current") == "main", "main moved")


def verify_merge(sha):
    # GitHub may expose main before it indexes the associated pull request.
    for delay in (0, 2, 4, 8):
        if delay:
            time.sleep(delay)
        verify_main(sha)
        links = [p for p in api(f"/commits/{sha}/pulls") if p["merge_commit_sha"] == sha]
        if links:
            break
    for link in links:
        pr = api(f"/pulls/{link['number']}")
        if (pr["merged"] and pr["merge_commit_sha"] == sha and pr["base"]["ref"] == "main"
                and (pr["head"]["repo"] or {}).get("full_name") == REPO
                and pr["user"]["login"] == (pr["merged_by"] or {}).get("login") == REPO.split("/")[0]
                and api(f"/commits/{pr['head']['sha']}")["commit"]["tree"]["sha"]
                == read("git", "rev-parse", sha + "^{tree}")):
            return pr["number"]
    raise SystemExit("Expected an owner-merged Fommi PR with an identical tree")


def detach(mount):
    # Only retry our own temporary, read-only volume.
    for attempt in range(3):
        if sp.run(["hdiutil", "detach", mount], capture_output=True).returncode == 0:
            return
        time.sleep(0.5 * (attempt + 1))
    if sp.run(["hdiutil", "detach", "-force", mount]).returncode:
        if sys.exc_info()[0] is None:
            raise SystemExit("Installer volume could not be detached")
        print("Installer volume could not be detached", file=sys.stderr)


def build(sha, sky, dmg):
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        archive = root / "source.tar"
        sp.run(["git", "archive", "-o", archive, sha], check=True)
        src = root / "src"
        src.mkdir()
        sp.run(["tar", "-xf", archive, "-C", src], check=True)
        # Git exports repository variables to hooks. Keep the detached build independent.
        env = os.environ.copy()
        for key in read("git", "rev-parse", "--local-env-vars").splitlines():
            env.pop(key, None)
        env.pop("GH_TOKEN", None)
        env.pop("GITHUB_TOKEN", None)
        sp.run(["./scripts/build-mac.sh", "--universal-internal"], cwd=src, env=env, check=True)
        app = src / ".build/app/Fommi.app"
        binary = app / "Contents/MacOS/Fommi"
        check(set(read("xcrun", "lipo", "-archs", binary).split()) == {"arm64", "x86_64"}, "Missing slice")
        check(os.fsencode(Path.home()) + b"/" not in binary.read_bytes() and not (app / "Contents/embedded.provisionprofile").exists(),
              "Unexpected local build data")
        sp.run(["uv", "run", "--no-project", "scripts/build-dmg.py", app, sky, dmg],
               cwd=src, env=env, check=True)
        mount = root / "volume"
        mount.mkdir()
        sp.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount, dmg],
               check=True)
        try:
            installed = mount / "Fommi.app"
            sp.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", installed], check=True)
            sp.run(["diff", "-qr", app, installed], check=True)
            check((mount / "Applications").readlink() == Path("/Applications")
                  and (mount / ".DS_Store").is_file() and (mount / ".background.tiff").is_file(),
                  "Incomplete installer layout")
            info = plistlib.loads((installed / "Contents/Info.plist").read_bytes())
            check(dmg.name == f"Fommi-{info['CFBundleShortVersionString']}-Installer.dmg", "Version mismatch")
            return info["LSMinimumSystemVersion"]
        finally:
            detach(mount)


def vacant(tag):
    if read("git", "ls-remote", "--tags", REMOTE, f"refs/tags/{tag}"):
        return False
    drafts = read("gh", "api", "--hostname", "github.com", "--paginate",
                  f"repos/{REPO}/releases?per_page=100", "--jq", ".[] | select(.draft) | .tag_name")
    check(tag not in drafts.splitlines(), "Draft already exists. Inspect it before continuing.")
    return True


def publish(sha, tag, notes, dmg):
    verify_main(sha)
    check(vacant(tag), "Tag appeared during build")
    draft = api("/releases", "-f", f"tag_name={tag}", "-f", f"target_commitish={sha}",
                "-f", f"name=Fommi {tag[1:]}", "-f", f"body={notes}", "-F", "draft=true")
    url = f"/releases/{draft['id']}"
    check(draft["draft"] and draft["tag_name"] == tag and draft["target_commitish"] == sha, "Unexpected draft")
    sp.run(["gh", "release", "upload", tag, str(dmg), "--repo", f"github.com/{REPO}"], check=True)
    record = api(url)
    check(record["draft"] and record["tag_name"] == tag and record["target_commitish"] == sha
          and record["body"].replace("\r\n", "\n").strip() == notes, "Unexpected draft")
    check(len(record["assets"]) == 1, "Unexpected asset count")
    asset, = record["assets"]
    check(asset["state"] == "uploaded" and asset["name"] == dmg.name, "Wrong asset")
    data = sp.check_output(["gh", "api", "--hostname", "github.com",
                            f"repos/{REPO}/releases/assets/{asset['id']}", "-H", "Accept: application/octet-stream"])
    check(data == dmg.read_bytes(), "Downloaded DMG differs from the build")
    verify_main(sha)
    check(not read("git", "ls-remote", "--tags", REMOTE, f"refs/tags/{tag}"), "Tag already exists")
    release = api(url, "-X", "PATCH", "-F", "draft=false", "-f", "make_latest=true")
    check(not release["draft"] and api(f"/commits/{tag}")["sha"] == sha
          and api("/releases/latest")["id"] == draft["id"], "Check published release and tag")
    print(release["html_url"])


def main():
    if sys.argv[1:] != ["0"] or read("git", "branch", "--show-current") != "main":
        return
    sha = read("git", "rev-parse", "HEAD")
    patch = version(sha)
    if patch <= version(sha + "^1"):
        return
    check(read("git", "remote", "get-url", "origin") == REMOTE, "Unexpected remote")
    check(read("git", "rev-parse", "origin/main") == sha, "Expected a synced main")
    tag = f"v0.0.{patch}"
    common = Path(read("git", "rev-parse", "--git-common-dir")).resolve()
    with (common / "fommi-release.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit("A release is already running")
        if not vacant(tag):
            print(f"Preserving existing tag {tag}")
            return
        number = verify_merge(sha)
        check(read("git", "status", "--porcelain") == "", "Expected a clean checkout")
        sky = common / "fommi-installer-sky.png"
        check(sky.is_file(), "Missing local DMG artwork")
        with tempfile.TemporaryDirectory() as tmp:
            dmg = Path(tmp) / f"Fommi-{tag[1:]}-Installer.dmg"
            minimum = build(sha, sky, dmg)
            changes = api("/releases/generate-notes", "-f", f"tag_name={tag}",
                          "-f", f"target_commitish={sha}")["body"].strip()
            check(changes and f"/pull/{number}" in changes, "Check generated notes for the merged PR")
            notes = (f"{changes.replace(' [skip ci]', '')}\n\n## macOS\n\n"
                     f"macOS {minimum}+ · Apple silicon & Intel · Apple Development\n\n"
                     "公开测试版，未经 Apple 公证。请先结束会话并退出旧版，再将 Fommi 拖到「应用程序」。\n\n"
                     "Public test build without Apple notarization. End sessions and quit before dragging Fommi into Applications.")
            publish(sha, tag, notes, dmg)


if __name__ == "__main__":
    main()
