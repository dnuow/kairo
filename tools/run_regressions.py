"""Shard Windows tests by module. Release checks still discover the entire suite."""
import argparse
from pathlib import Path
import sys
import unittest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=("rooms", "player", "all"))
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    suite = unittest.defaultTestLoader.discover("tests")
    if args.suite != "all":
        def selected(tests):
            for test in tests:
                if isinstance(test, unittest.TestSuite):
                    yield from selected(test)
                else:
                    module = test.__class__.__module__.split(".")[-1]
                    room = module.startswith(("test_jams", "test_watch"))
                    if room == (args.suite == "rooms"):
                        yield test
        suite = unittest.TestSuite(selected(suite))
    if not suite.countTestCases():
        parser.error("no tests selected")
    print(f"{args.suite}: {suite.countTestCases()} tests", flush=True)
    if not args.list:
        return not unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful()


if __name__ == "__main__":
    sys.exit(main())
