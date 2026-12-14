"""Bounded recovery for explicitly classified Windows runner timeouts."""
from functools import wraps
import os
import sys


class RunnerTimeout(AssertionError):
    """Only raise for the specific slow subprocess paths covered by these tests."""


def retry_windows_timeout(test):
    @wraps(test)
    def run(*args, **kwargs):
        try:
            return test(*args, **kwargs)
        except RunnerTimeout:
            if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true":
                raise
            # Leave only the test name in the annotation. Subprocess output can
            # include credentials, request URLs and private fixture data.
            print(f"\n::warning::{test.__name__} timed out. Retrying once with a fresh fixture.",
                  file=sys.stderr, flush=True)
        return test(*args, **kwargs)
    return run
