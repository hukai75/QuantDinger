from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


def test_gitnexus_runtime_data_is_ignored():
    ignored = (ROOT / ".gitignore").read_text(encoding="utf-8")
    assert "/.gitnexus/" in ignored
