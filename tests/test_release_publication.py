"""Protect publication identity and recover the exact existing draft."""
from contextlib import redirect_stdout
import hashlib
import io
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import publish_release as publisher


SOURCE = "a" * 40


class ReleasePublication(unittest.TestCase):
    def test_notes_belong_to_their_release(self):
        current = publisher.release_notes("0.6.19", SOURCE)
        self.assertIn("ringo", current)
        self.assertNotIn("{source}", current)
        future = publisher.release_notes("99.0.1", SOURCE)
        self.assertNotIn("ringo", future)
        self.assertIn("99.0.1", future)
        for body in (current, future):
            self.assertEqual(body.count(publisher.marker(SOURCE)), 1)

    def test_repository_metadata_uses_the_canonical_api_resource(self):
        with patch.dict(publisher.os.environ, GH_TOKEN="fixture"), patch.object(publisher, "urlopen") as request:
            request.return_value.__enter__.return_value.read.return_value = b'{"default_branch":"main"}'
            self.assertEqual(publisher.api(""), {"default_branch": "main"})
        self.assertEqual(request.call_args.args[0].full_url, "https://api.github.com/repos/dnuow/kairo")

    def test_draft_lookup_paginates_and_refreshes_by_release_id(self):
        draft = {"id": 42, "tag_name": "v0.6.16", "draft": True, "assets": [{"name": "original.exe"}]}
        first = [{"id": n + 100, "tag_name": "old-" + str(n)} for n in range(100)]
        responses = {"releases?per_page=100&page=1": first,
                     "releases?per_page=100&page=2": [draft], "releases/42": draft}
        with patch.object(publisher, "api", side_effect=lambda path: responses[path]) as api:
            self.assertEqual(publisher.release_for_tag("v0.6.16"), draft)
        self.assertEqual([call.args[0] for call in api.call_args_list], list(responses))

    def test_ambiguous_or_changed_draft_is_refused(self):
        draft = {"id": 42, "tag_name": "v0.6.16", "draft": True}
        with patch.object(publisher, "api", return_value=[draft, dict(draft, id=43)]) as api:
            with self.assertRaisesRegex(RuntimeError, "Multiple releases"):
                publisher.release_for_tag("v0.6.16")
            api.assert_called_once()
        with patch.object(publisher, "api", side_effect=[[draft], dict(draft, tag_name="v0.6.17")]):
            with self.assertRaisesRegex(RuntimeError, "changed during draft discovery"):
                publisher.release_for_tag("v0.6.16")

    def test_promotion_wait_requires_the_exact_current_source(self):
        with patch.object(publisher, "identity", return_value=("0.6.16", SOURCE, "release/0.6.16")) as identity, \
                patch.object(publisher, "default_branch_head", side_effect=["b" * 40, SOURCE]), \
                patch.object(publisher.time, "monotonic", side_effect=[0, 0]), \
                patch.object(publisher.time, "sleep") as sleep, redirect_stdout(io.StringIO()):
            publisher.wait_for_default_source(timeout=30)
        self.assertEqual(identity.call_count, 2)
        sleep.assert_called_once_with(10)
        with patch.object(publisher, "default_branch_head", return_value="b" * 40):
            with self.assertRaisesRegex(RuntimeError, "must be the default branch head"):
                publisher.require_default_source(SOURCE)

    def test_promotion_wait_stops_on_timeout_or_superseded_source(self):
        identity = ("0.6.16", SOURCE, "release/0.6.16")
        with patch.object(publisher, "identity", return_value=identity), \
                patch.object(publisher, "default_branch_head", return_value="b" * 40), \
                patch.object(publisher.time, "monotonic", side_effect=[0, 30]), \
                patch.object(publisher.time, "sleep") as sleep, redirect_stdout(io.StringIO()):
            with self.assertRaises(TimeoutError):
                publisher.wait_for_default_source(timeout=30)
            sleep.assert_not_called()
        with patch.object(publisher, "identity", side_effect=[identity, RuntimeError("superseded source")]), \
                patch.object(publisher, "default_branch_head", return_value="b" * 40), \
                patch.object(publisher.time, "monotonic", side_effect=[0, 0]), \
                patch.object(publisher.time, "sleep"), redirect_stdout(io.StringIO()):
            with self.assertRaisesRegex(RuntimeError, "superseded source"):
                publisher.wait_for_default_source(timeout=30)

    def test_default_branch_changes_are_refused(self):
        with patch.object(publisher, "api", return_value={"default_branch": "other"}) as api:
            with self.assertRaisesRegex(RuntimeError, "default branch changed"):
                publisher.default_branch_head()
            api.assert_called_once_with("")

    def test_public_or_unrelated_release_is_never_mutated(self):
        with tempfile.TemporaryDirectory(prefix="kairo-publication-") as temporary:
            root = Path(temporary)
            manifest = []
            for name in publisher.release_assets("0.6.16"):
                data = ("fixture " + name).encode("ascii")
                (root / name).write_bytes(data)
                manifest.append(hashlib.sha256(data).hexdigest() + "  " + name + "\n")
            (root / "SHA256SUMS.txt").write_text("".join(manifest), encoding="ascii")
            args = SimpleNamespace(assets=root, state=root / "state.json")
            for draft, body in ((False, publisher.marker(SOURCE)), (True, publisher.marker("b" * 40))):
                with self.subTest(draft=draft), \
                        patch.object(publisher, "identity", return_value=("0.6.16", SOURCE, "release/0.6.16")), \
                        patch.object(publisher, "require_default_source"), \
                        patch.object(publisher, "release_for_tag", return_value={"draft": draft, "body": body}), \
                        patch.object(publisher, "api") as api, patch.object(publisher, "gh") as gh, \
                        patch.object(publisher, "validate_tag") as tag:
                    with self.assertRaisesRegex(RuntimeError, "public or unrelated"):
                        publisher.stage(args)
                    api.assert_not_called()
                    gh.assert_not_called()
                    tag.assert_not_called()
                    self.assertFalse(args.state.exists())

    def test_refresh_archives_before_advancing_and_rolls_back_on_failed_publication(self):
        original = "b" * 40
        tag, candidate_tag = "v0.6.16", "v0.6.16-candidate-" + SOURCE[:12]
        previous = {"release_id": 1, "tag": tag, "source": original,
                    "archive_tag": "v0.6.16-original-" + original[:12], "name": "KAIRO 0.6.16"}
        state = {"source": SOURCE, "tag": candidate_tag, "release_id": 2, "previous": previous}
        for fails in (False, True):
            with self.subTest(fails=fails):
                releases = {"releases/1": {"tag_name": tag, "draft": False},
                            "releases/2": {"tag_name": candidate_tag, "draft": True}}
                ref = original
                writes = []

                def request(path, *, method="GET", data=None):
                    nonlocal ref
                    if method == "GET":
                        return {"object": {"sha": ref}} if path.startswith("git/") else dict(releases[path])
                    writes.append(path)
                    if path.startswith("git/"):
                        ref = data["sha"]
                    elif path == "releases/2" and fails:
                        raise RuntimeError("publish failed")
                    else:
                        releases[path].update(data)
                        return dict(releases[path])

                def check_tag(_, expected):
                    self.assertEqual(ref, expected)

                with patch.object(publisher, "api", side_effect=request), \
                        patch.object(publisher, "release_being_replaced", return_value=previous), \
                        patch.object(publisher, "validate_tag", side_effect=check_tag):
                    if fails:
                        with self.assertRaisesRegex(RuntimeError, "publish failed"):
                            publisher.publish_refresh(state)
                        self.assertEqual((ref, releases["releases/1"]["tag_name"]), (original, tag))
                        self.assertTrue(releases["releases/2"]["draft"])
                    else:
                        self.assertFalse(publisher.publish_refresh(state)["draft"])
                        self.assertEqual(ref, SOURCE)
                        self.assertEqual(releases["releases/1"]["tag_name"], previous["archive_tag"])
                self.assertEqual(writes[:3], ["releases/1", "git/refs/tags/" + tag, "releases/2"])


if __name__ == "__main__":
    unittest.main()
