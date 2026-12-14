"""Windows CI retries must never turn a repeatable failure into success."""
import io
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from runner_timeout import RunnerTimeout, retry_windows_timeout


class TimeoutPolicy(unittest.TestCase):
    def exercise(self, outcomes, platform="nt", actions="true"):
        self.probe = Mock(side_effect=outcomes, __name__="probe")
        self.log = io.StringIO()
        env = SimpleNamespace(name=platform, environ={"GITHUB_ACTIONS": actions})
        with patch("runner_timeout.os", env), patch("sys.stderr", self.log):
            return retry_windows_timeout(self.probe)()

    def test_once_with_warning(self):
        self.assertEqual(self.exercise([RunnerTimeout("private details"), 42]), 42)
        self.assertEqual(self.probe.call_count, 2)
        self.assertIn("::warning::", self.log.getvalue())
        self.assertNotIn("private details", self.log.getvalue())

    def test_failures_remain_visible(self):
        for error in (AssertionError(), RuntimeError(), TimeoutError()):
            with self.assertRaises(type(error)):
                self.exercise([error, None])
            self.assertEqual(self.probe.call_count, 1)
        with self.assertRaisesRegex(RunnerTimeout, "second"):
            self.exercise([RunnerTimeout("first"), RunnerTimeout("second"), None])
        self.assertEqual(self.probe.call_count, 2)

    def test_local_and_linux_do_not_retry(self):
        for platform, actions in (("posix", "true"), ("nt", "false")):
            with self.assertRaises(RunnerTimeout):
                self.exercise([RunnerTimeout(), None], platform, actions)
            self.assertEqual(self.probe.call_count, 1)
