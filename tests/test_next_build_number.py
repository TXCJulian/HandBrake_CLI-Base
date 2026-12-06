import subprocess
from pathlib import Path

_SCRIPT = Path(__file__).resolve().parent.parent / ".github" / "scripts" / "next-build-number.sh"
VERSION = "1.11.2-svthdr4.3.1"


def _next(tags: str) -> str:
    done = subprocess.run(["sh", str(_SCRIPT), VERSION], input=tags, capture_output=True, text=True, check=True)
    return done.stdout.strip()


def test_first_build_is_one():
    assert _next("") == "1"


def test_one_more_than_the_highest_build_of_this_version():
    assert _next(f"{VERSION}-1\n{VERSION}-3\n{VERSION}\nlatest\n") == "4"


def test_other_versions_and_lookalikes_are_ignored():
    # 4.3.10 must not count as 4.3.1; the dots are literal.
    assert _next("1.11.2-svthdr4.3.10-7\n1x11x2-svthdr4x3x1-9\n") == "1"
