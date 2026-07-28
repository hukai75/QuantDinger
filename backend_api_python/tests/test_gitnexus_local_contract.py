from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


def test_gitnexus_runtime_data_is_ignored():
    ignored = (ROOT / ".gitignore").read_text(encoding="utf-8")
    assert "/.gitnexus/" in ignored


def test_reindex_wrapper_preserves_agent_rules_and_uses_lock():
    script = (ROOT / "scripts" / "gitnexus_reindex.ps1").read_text(encoding="utf-8")
    assert "--skip-agents-md" in script
    assert "--skip-skills" in script
    assert "FileShare]::None" in script
    assert ".gitnexus" in script
    assert "analyze" in script
    assert "finally" in script
    assert '$ErrorActionPreference = "Continue"' in script
