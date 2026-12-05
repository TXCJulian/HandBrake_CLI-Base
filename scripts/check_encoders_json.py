#!/usr/bin/env python3
"""Validate the image's encoders.json against the build it describes.

Run by CI against the built image (stdlib only, so the image itself needs no
Python). Without --probe it checks the document alone; with --probe it also
checks that every mapped binary exists and actually offers the real encoder
it is mapped to, so a virtual encoder can never point at nothing.

Usage:
    check_encoders_json.py <path> --handbrake-version X --svt-hdr-version Y
        [--probe [--run-prefix "docker run --rm IMAGE"]]

--run-prefix runs each binary through that command (e.g. inside the image,
which has no Python of its own) instead of on this machine.
"""

import argparse
import json
import os
import re
import subprocess
import sys

_ENCODER_FLAG = re.compile(r"^\s*-e,\s*--encoder\b")
_INDENTED_VALUE = re.compile(r"^\s{4,}(\S+)\s*$")
_ANY_FLAG = re.compile(r"^\s*-")

# Every real encoder name HandBrake 1.11 can report. A virtual name must not
# shadow one of these, or presets written for the stock encoder would silently
# be routed to the HDR build.
REAL_ENCODERS = {
    "x264", "x264_10bit", "x265", "x265_10bit", "x265_12bit", "x265_16bit",
    "svt_av1", "svt_av1_10bit", "mpeg4", "mpeg2", "VP8", "VP9", "VP9_10bit",
    "theora", "ffv1", "nvenc_h264", "nvenc_h265", "nvenc_h265_10bit",
    "nvenc_av1", "nvenc_av1_10bit", "qsv_h264", "qsv_h265", "qsv_h265_10bit",
    "qsv_av1", "qsv_av1_10bit", "vce_h264", "vce_h265", "vce_h265_10bit",
    "vce_av1", "vce_av1_10bit",
}


def parse_encoder_block(help_text: str) -> list[str]:
    """Encoder names from ``HandBrakeCLI --help``'s ``-e, --encoder`` block."""
    names: list[str] = []
    collecting = False
    for line in help_text.splitlines():
        if not collecting:
            if _ENCODER_FLAG.match(line):
                collecting = True
            continue
        if _ANY_FLAG.match(line):
            break
        match = _INDENTED_VALUE.match(line)
        if match:
            names.append(match.group(1))
    return names


def validate(doc: object, handbrake_version: str, svt_hdr_version: str) -> list[str]:
    """Every problem with *doc*, one human-readable line each; [] when valid."""
    if not isinstance(doc, dict):
        return ["the document is not a JSON object"]
    problems: list[str] = []
    if doc.get("schema") != 1:
        problems.append(f"schema must be 1, got {doc.get('schema')!r}")
    if doc.get("handbrake_version") != handbrake_version:
        problems.append(
            f"handbrake_version is {doc.get('handbrake_version')!r}, build uses {handbrake_version!r}"
        )
    if doc.get("svt_av1_hdr_version") != svt_hdr_version:
        problems.append(
            f"svt_av1_hdr_version is {doc.get('svt_av1_hdr_version')!r}, build uses {svt_hdr_version!r}"
        )
    if not isinstance(doc.get("default_binary"), str) or not doc.get("default_binary"):
        problems.append("default_binary must be a non-empty string")
    virtual = doc.get("virtual_encoders")
    if not isinstance(virtual, dict) or not virtual:
        problems.append("virtual_encoders must be a non-empty object")
        return problems
    for name, entry in virtual.items():
        if name in REAL_ENCODERS:
            problems.append(f"virtual encoder {name!r} shadows a real encoder name")
        if not isinstance(entry, dict):
            problems.append(f"virtual encoder {name!r} must map to an object")
            continue
        for key in ("binary", "encoder"):
            if not isinstance(entry.get(key), str) or not entry.get(key):
                problems.append(f"virtual encoder {name!r} needs a non-empty string {key!r}")
    return problems


def probe(doc: dict, run_prefix: list[str] | None = None) -> list[str]:
    """Problems found by running each mapped binary's ``--help``.

    With *run_prefix* the binaries run through it (inside the image), so
    their presence is proven by running them rather than by a local file
    check.
    """
    problems: list[str] = []
    offered: dict[str, list[str]] = {}
    for name, entry in doc["virtual_encoders"].items():
        binary, encoder = entry["binary"], entry["encoder"]
        if binary not in offered:
            if not run_prefix and not (os.path.isfile(binary) and os.access(binary, os.X_OK)):
                problems.append(f"{name!r}: binary {binary} is missing or not executable")
                offered[binary] = []
                continue
            done = subprocess.run(
                [*(run_prefix or []), binary, "--help"],
                capture_output=True, text=True, errors="replace", check=False,
            )
            offered[binary] = parse_encoder_block(done.stdout + "\n" + done.stderr)
        if encoder not in offered[binary]:
            problems.append(f"{name!r}: {binary} does not offer encoder {encoder!r}")
    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("path")
    parser.add_argument("--handbrake-version", required=True)
    parser.add_argument("--svt-hdr-version", required=True)
    parser.add_argument("--probe", action="store_true")
    parser.add_argument("--run-prefix", default="", help="command to run each binary through")
    args = parser.parse_args(argv)
    try:
        with open(args.path, encoding="utf-8") as fh:
            doc = json.load(fh)
    except (OSError, ValueError) as exc:
        print(f"cannot read {args.path}: {exc}", file=sys.stderr)
        return 1
    problems = validate(doc, args.handbrake_version, args.svt_hdr_version)
    if not problems and args.probe:
        problems = probe(doc, run_prefix=args.run_prefix.split() or None)
    for problem in problems:
        print(problem, file=sys.stderr)
    if not problems:
        print(f"{args.path}: OK")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
