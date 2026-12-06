import copy
import importlib.util
from pathlib import Path

_SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "check_encoders_json.py"
_spec = importlib.util.spec_from_file_location("check_encoders_json", _SCRIPT)
check = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check)

HDR = "/usr/local/bin/HandBrakeCLI-hdr"
VALID = {
    "schema": 1,
    "handbrake_version": "1.11.2",
    "svt_av1_hdr_version": "4.3.1",
    "default_binary": "/usr/local/bin/HandBrakeCLI",
    "virtual_encoders": {
        "svt_av1_hdr": {"binary": HDR, "encoder": "svt_av1"},
        "svt_av1_hdr_10bit": {"binary": HDR, "encoder": "svt_av1_10bit"},
    },
}


def _doc(**changes):
    doc = copy.deepcopy(VALID)
    doc.update(changes)
    return doc


def test_valid_document_has_no_problems():
    assert check.validate(VALID, "1.11.2", "4.3.1") == []


def test_version_mismatch_is_reported():
    problems = check.validate(VALID, "1.11.3", "4.3.1")
    assert len(problems) == 1
    assert "handbrake_version" in problems[0]


def test_missing_encoder_field_is_reported():
    doc = _doc(virtual_encoders={"svt_av1_hdr": {"binary": HDR}})
    problems = check.validate(doc, "1.11.2", "4.3.1")
    assert any("svt_av1_hdr" in p and "encoder" in p for p in problems)


def test_virtual_name_equal_to_real_name_is_reported():
    doc = _doc(virtual_encoders={"svt_av1": {"binary": HDR, "encoder": "svt_av1"}})
    problems = check.validate(doc, "1.11.2", "4.3.1")
    assert any("svt_av1" in p and "real encoder" in p for p in problems)


def test_wrong_schema_is_reported():
    problems = check.validate(_doc(schema=2), "1.11.2", "4.3.1")
    assert any("schema" in p for p in problems)


def test_non_object_document_is_reported():
    assert check.validate([], "1.11.2", "4.3.1") != []


def test_parse_encoder_block_reads_indented_names():
    help_text = (
        "   -e, --encoder <string>  Select video encoder:\n"
        "                               svt_av1\n"
        "                               svt_av1_10bit\n"
        "   -q, --quality <float>   Set video quality\n"
    )
    assert check.parse_encoder_block(help_text) == ["svt_av1", "svt_av1_10bit"]


def test_probe_through_a_run_prefix_skips_the_local_file_check(monkeypatch):
    seen = []
    help_text = (
        "   -e, --encoder <string>  Select video encoder:\n"
        "                               svt_av1\n"
        "                               svt_av1_10bit\n"
        "   -q, --quality <float>   Set video quality\n"
    )

    def fake_run(cmd, **_kwargs):
        seen.append(cmd)
        return type("R", (), {"stdout": help_text, "stderr": "", "returncode": 0})()

    monkeypatch.setattr(check.subprocess, "run", fake_run)
    assert check.probe(VALID, run_prefix=["docker", "run", "--rm", "img"]) == []
    assert seen == [["docker", "run", "--rm", "img", HDR, "--help"]]


def test_probe_reports_an_encoder_the_binary_lacks(monkeypatch):
    help_text = "   -e, --encoder <string>  Select video encoder:\n                               x264\n   -q\n"
    monkeypatch.setattr(
        check.subprocess, "run",
        lambda cmd, **_k: type("R", (), {"stdout": help_text, "stderr": "", "returncode": 0})(),
    )
    problems = check.probe(VALID, run_prefix=["docker", "run", "--rm", "img"])
    assert any("svt_av1_10bit" in p for p in problems)
