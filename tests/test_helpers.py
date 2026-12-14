"""Offline fixtures only. No account, external requests or user data."""
import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from uuid import uuid4

import focusbar_io as storage
import notion_ticks as notion
import whoop_pull as whoop


class Helpers(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / "focusbar"
        self.env = patch.dict(os.environ, {}, clear=True)
        self.env.start()
        self.addCleanup(self.env.stop)
        for setting in (patch.object(storage, "ROOT", self.root),
                        patch("urllib.request.OpenerDirector.open", side_effect=AssertionError("network"))):
            setting.start()
            self.addCleanup(setting.stop)

    def test_unconfigured(self):
        output = io.StringIO()
        with contextlib.redirect_stderr(output), contextlib.redirect_stdout(output), \
                patch.object(whoop, "request") as fetch, patch.object(notion, "api") as api:
            self.assertEqual((whoop.main(), notion.main()), (0, 0))
            fetch.assert_not_called()
            api.assert_not_called()
        self.assertEqual(output.getvalue(), "")
        self.assertFalse(self.root.exists())

    def test_empty_configuration(self):
        storage.prepare()
        for name in ("whoop.json", "config.json"):
            (self.root / name).touch()
        with patch.object(whoop, "request") as fetch, patch.object(notion, "api") as api:
            self.assertEqual((whoop.main(), notion.main()), (0, 0))
            fetch.assert_not_called()
            api.assert_not_called()
        self.assertFalse((self.root / whoop.OUT).exists())

    def test_rotation_and_scores(self):
        os.environ.update(WHOOP_CLIENT_ID="example", WHOOP_CLIENT_SECRET="example",
                          WHOOP_REFRESH_TOKEN="initial")
        stages = {"total_light_sleep_time_milli": 14400000,
                  "total_slow_wave_sleep_time_milli": 7200000,
                  "total_rem_sleep_time_milli": 5400000,
                  "total_awake_time_milli": 900000}
        replies = iter([{"records": [{"score": {"strain": 9.24, "steps": 3200}}]},
                        {"records": [{"score": {"recovery_score": 84}}]},
                        {"records": [{"nap": True}, {"score": {"stage_summary": stages}}]}])

        def response(url, headers, body=None):
            if body:
                self.assertIn(b"refresh_token=initial", body)
                return {"refresh_token": "rotated", "access_token": "temporary"}
            self.assertEqual(storage.read(whoop.STORE), {"refresh_token": "rotated"})
            return next(replies)

        with patch.object(whoop, "request", side_effect=response):
            self.assertEqual(whoop.main(), 0)
        data = storage.read(whoop.OUT)
        self.assertEqual([data[key] for key in ("recovery", "sleep_hours", "strain", "steps")],
                         [84, 7.5, 9.2, 3200])
        self.assertEqual(whoop.credentials()["refresh_token"], "rotated")
        self.assertNotIn("temporary", json.dumps(data))
        self.assertEqual(self.root.stat().st_mode & 0o777, 0o700)
        for path in self.root.iterdir():
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        (self.root / whoop.STORE).chmod(0o644)
        whoop.credentials()
        self.assertEqual((self.root / whoop.STORE).stat().st_mode & 0o777, 0o600)

    def test_partial_read(self):
        storage.save(whoop.STORE, {"access_token": "temporary"})
        storage.save(whoop.OUT, {"checked": "original", "strain": 3})
        with patch.object(whoop, "request", return_value={"records": []}), \
                contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(whoop.main(), 1)
        result = storage.read(whoop.OUT)
        self.assertEqual((result["status"], result["checked"], result["strain"]),
                         ("incomplete_pull", "original", 3))

    def test_notion_sync(self):
        source, page = str(uuid4()), str(uuid4())
        storage.save("config.json", {"notion": {"enabled": True, "data_source_id": source}})
        os.environ["NOTION_TOKEN"] = "example"
        local = {"id": str(uuid4()), "title": "Same title", "done": False}
        storage.save("tasks.json", [local])
        result = {"object": "page", "id": page, "properties": {
            "Name": {"title": [{"plain_text": "Same title"}]}, "Done": {"checkbox": True}}}
        first = {"results": [], "has_more": True, "next_cursor": "next"}
        last = {"results": [result], "has_more": False}
        with patch.object(notion, "api", side_effect=[first, last, last, last]) as api:
            with contextlib.redirect_stdout(io.StringIO()):
                notion.sync(notion.settings(), True)
            self.assertEqual(storage.read("tasks.json"), [local])
            notion.sync(notion.settings(), False)
            notion.sync(notion.settings(), False)
            self.assertEqual(api.call_count, 4)
        rows = storage.read("tasks.json")
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0], local)
        self.assertTrue(rows[1]["done"])
        os.environ["NOTION_DIRECTION"] = "two-way"

        def edit_during_pull(*args):
            rows[1].update(done=False, pending=True)
            storage.save("tasks.json", rows)
            return last

        with patch.object(notion, "api", side_effect=edit_during_pull) as api:
            notion.sync(notion.settings(), False)
            self.assertEqual(api.call_count, 1)
        self.assertEqual(storage.read("tasks.json"), rows)
        with patch.object(notion, "api", side_effect=[last, {}]) as api:
            notion.sync(notion.settings(), False)
            self.assertEqual(api.call_args.args[1:], ("pages/" + page,
                             {"properties": {"Done": {"checkbox": False}}}, "PATCH"))
        self.assertNotIn("pending", storage.read("tasks.json")[1])

    def test_invalid_store(self):
        storage.save("tasks.json", {"wrong": True})
        with self.assertRaises(ValueError):
            notion.load_tasks()
        self.assertEqual(storage.read("tasks.json"), {"wrong": True})


if __name__ == "__main__":
    unittest.main()
