import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import release_mac as release


class ReleaseTests(unittest.TestCase):
    def test_merge_verifies_remote_tree_without_local_topic_branch(self):
        user = dict(login="terrytan95")
        origin = dict(full_name=release.REPO)
        for repo, merger, tree, valid in [(origin, user, "same", True), (None, user, "same", False),
                                          (origin, None, "same", False), (origin, user, "other", False)]:
            pr = dict(number=54, merged=True, merge_commit_sha="merge", base=dict(ref="main"),
                      user=user, merged_by=merger, head=dict(repo=repo, sha="topic"))
            replies = [[dict(number=54, merge_commit_sha="merge")], pr, dict(commit=dict(tree=dict(sha=tree)))]
            with patch.object(release, "verify_main"), patch.object(release, "api", side_effect=replies) as api, \
                 patch.object(release, "read", return_value="same") as git:
                if valid:
                    self.assertEqual(release.verify_merge("merge"), 54)
                    api.assert_called_with("/commits/topic")
                    git.assert_called_once_with("git", "rev-parse", "merge^{tree}")
                else:
                    with self.assertRaises(SystemExit):
                        release.verify_merge("merge")

    def test_detach_retries_busy_volume_and_preserves_validation_failure(self):
        with patch.object(release.time, "sleep"), patch.object(release.sp, "run") as run, patch("sys.stderr"):
            run.return_value.returncode = 1
            with self.assertRaisesRegex(ValueError, "invalid layout"):
                try:
                    raise ValueError("invalid layout")
                finally:
                    release.detach("test-mount")
            self.assertEqual(run.call_count, 4)
            run.assert_called_with(["hdiutil", "detach", "-force", "test-mount"])

    def test_version_limits(self):
        for patch_number in [0, 1, 65535, 65536]:
            with patch.object(release, "read", return_value=f"MARKETING_VERSION = 0.0.{patch_number}"):
                if patch_number in (1, 65535):
                    self.assertEqual(release.version("HEAD"), patch_number)
                else:
                    with self.assertRaises(SystemExit):
                        release.version("HEAD")

    def test_hook_skips_squash_task_branch_and_unchanged_version(self):
        with patch.object(release, "read") as read, patch.object(release, "version", return_value=52), \
             patch.object(release, "build") as build, patch.object(release, "vacant") as vacant:
            for argument, branch in [("1", "main"), ("0", "topic"), ("0", "main")]:
                with patch.object(sys, "argv", ["post-merge", argument]):
                    read.return_value = branch
                    release.main()
            vacant.assert_not_called()
            build.assert_not_called()

    def test_existing_tag_and_draft_are_preserved(self):
        with patch.object(release, "read", return_value="existing"):
            self.assertFalse(release.vacant("v0.0.52"))
        with patch.object(release, "read", side_effect=["", "v0.0.52"]):
            with self.assertRaisesRegex(SystemExit, "Draft"):
                release.vacant("v0.0.52")

    def test_only_current_public_fommi_main_can_publish(self):
        repo = dict(id=1516677938, private=False, visibility="public", full_name=release.REPO, default_branch="main")
        with patch.object(release, "api", side_effect=[repo, dict(sha="checked")]), \
             patch.object(release, "read", side_effect=["checked", "main"]):
            release.verify_main("checked")
        for changed in [dict(private=True), dict(visibility="internal"), dict(id=1),
                        dict(full_name="other/fommi"), dict(default_branch="other")]:
            with self.subTest(changed=changed), patch.object(release, "api", return_value=repo | changed):
                with self.assertRaisesRegex(SystemExit, "public Fommi"):
                    release.verify_main("checked")
        with patch.object(release, "api", side_effect=[repo, dict(sha="changed")]):
            with self.assertRaisesRegex(SystemExit, "main moved"):
                release.verify_main("checked")

    def test_delayed_pr_link_is_retried_but_never_skips_verification(self):
        user = dict(login="terrytan95")
        pr = dict(number=56, merged=True, merge_commit_sha="merge", base=dict(ref="main"),
                  user=user, merged_by=user, head=dict(repo=dict(full_name=release.REPO), sha="topic"))
        replies = [[], [pr], pr, dict(commit=dict(tree=dict(sha="same")))]
        with patch.object(release, "verify_main") as verify, patch.object(release.time, "sleep") as wait, \
             patch.object(release, "api", side_effect=replies), patch.object(release, "read", return_value="same"):
            self.assertEqual(release.verify_merge("merge"), 56)
            wait.assert_called_once()
            self.assertEqual(verify.call_count, 2)
        with patch.object(release, "verify_main"), patch.object(release.time, "sleep") as wait, \
             patch.object(release, "api", return_value=[]):
            with self.assertRaisesRegex(SystemExit, "owner-merged"):
                release.verify_merge("merge")
            self.assertEqual(wait.call_count, 3)

    def test_publish_only_after_verified_download(self):
        with tempfile.TemporaryDirectory() as directory:
            dmg = Path(directory) / "Fommi-0.0.52-Installer.dmg"
            dmg.write_bytes(b"test dmg")
            draft = dict(id=1, draft=True, tag_name="v0.0.52", target_commitish="checked", body="notes",
                         assets=[dict(state="uploaded", name=dmg.name, id=2)])
            for data in [b"changed", dmg.read_bytes()]:
                replies = [draft, draft, dict(draft=False, html_url="published"), dict(sha="checked"), dict(id=1)]
                with patch.object(release, "api", side_effect=replies) as api, \
                     patch.object(release, "verify_main"), patch.object(release, "vacant", return_value=True), \
                     patch.object(release, "read", return_value=""), patch.object(release.sp, "run"), \
                     patch.object(release.sp, "check_output", return_value=data), patch("sys.stdout"):
                    if data == b"changed":
                        with self.assertRaisesRegex(SystemExit, "differs"):
                            release.publish("checked", "v0.0.52", "notes", dmg)
                        self.assertEqual(api.call_count, 2)
                    else:
                        release.publish("checked", "v0.0.52", "notes", dmg)
                        self.assertIn("draft=false", api.call_args_list[2].args)


if __name__ == "__main__":
    unittest.main()
