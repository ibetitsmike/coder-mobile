#!/usr/bin/env python3
"""Print user-visible entries added since an older commit."""

import json
import subprocess
import sys
import unittest

ASSET = "android/app/src/main/assets/whats-new.json"
LIMIT = 500
MORE = "- And more"


def known_commit(commit):
    result = subprocess.run(
        ["git", "rev-parse", "--verify", "--quiet", f"{commit}^{{commit}}"],
        capture_output=True,
        text=True,
    )
    if result.returncode:
        raise RuntimeError(f"Unknown commit: {commit}")


def read_entries(commit, missing_ok=False):
    result = subprocess.run(
        ["git", "show", f"{commit}:{ASSET}"],
        capture_output=True,
        text=True,
    )
    if result.returncode:
        if missing_ok:
            return []
        raise RuntimeError(result.stderr.strip() or f"Cannot read {commit}")
    entries = json.loads(result.stdout)
    if not isinstance(entries, list):
        raise ValueError(f"{commit}:{ASSET} is not a list")
    return entries


def release_notes(old_entries, new_entries):
    highest_old = max((entry["number"] for entry in old_entries), default=0)
    added = sorted(
        (entry for entry in new_entries if entry["number"] > highest_old),
        key=lambda entry: entry["number"],
        reverse=True,
    )
    if not added:
        return ""

    lines = []
    for entry in added:
        line = "- " + entry["text"]
        if len("\n".join(lines + [line])) > LIMIT:
            break
        lines.append(line)
    else:
        return "\n".join(lines)

    with_more = "\n".join(lines + [MORE])
    if len(with_more) <= LIMIT:
        lines.append(MORE)
    return "\n".join(lines)


class ReleaseNotesSelfTest(unittest.TestCase):
    def test_filters_from_highest_old_and_sorts_newest_first(self):
        old = [{"number": 1}, {"number": 3}]
        new = [
            {"number": 2, "text": "old"},
            {"number": 4, "text": "four", "try": "not included"},
            {"number": 5, "text": "five"},
        ]
        self.assertEqual(release_notes(old, new), "- five\n- four")

    def test_no_new_entry_is_empty(self):
        self.assertEqual(release_notes([{"number": 3}], [{"number": 3, "text": "same"}]), "")

    def test_truncates_at_the_next_line_and_adds_more(self):
        new = [
            {"number": 2, "text": "x" * 480},
            {"number": 1, "text": "this line does not fit"},
        ]
        output = release_notes([], new)
        self.assertLessEqual(len(output), LIMIT)
        self.assertTrue(output.endswith(MORE))
        self.assertNotIn("does not fit", output)

    def test_long_first_entry_still_reports_more(self):
        output = release_notes([], [{"number": 1, "text": "x" * 600}])
        self.assertEqual(output, MORE)

    def test_all_lines_fit_without_more(self):
        output = release_notes([], [{"number": 2, "text": "two"}, {"number": 1, "text": "one"}])
        self.assertEqual(output, "- two\n- one")


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    if args == ["--self-test"]:
        result = unittest.TextTestRunner().run(
            unittest.defaultTestLoader.loadTestsFromTestCase(ReleaseNotesSelfTest)
        )
        return 0 if result.wasSuccessful() else 1
    if not args or len(args) > 2 or args[0].startswith("--"):
        print(f"Usage: {sys.argv[0]} OLD_COMMIT [NEW_COMMIT]", file=sys.stderr)
        return 2

    old_commit = args[0]
    new_commit = args[1] if len(args) == 2 else "HEAD"
    try:
        known_commit(old_commit)
        known_commit(new_commit)
        old_entries = read_entries(old_commit, missing_ok=True)
        new_entries = read_entries(new_commit)
        output = release_notes(old_entries, new_entries)
    except (RuntimeError, ValueError, json.JSONDecodeError) as error:
        print(error, file=sys.stderr)
        return 2
    if not output:
        return 1
    sys.stdout.write(output)
    if len(output) < LIMIT:
        sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
