from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


def test_gitnexus_runtime_data_is_ignored():
    ignored = (ROOT / ".gitignore").read_text(encoding="utf-8")
    assert "/.gitnexus/" in ignored


def test_gitnexus_installer_pins_version_and_local_prefix():
    script = (ROOT / "scripts" / "install_gitnexus.ps1").read_text(encoding="utf-8")
    assert "gitnexus@1.6.9" in script
    assert ".local_tools" in script
    assert "GITNEXUS_SKIP_OPTIONAL_GRAMMARS" in script


def test_gitnexus_installer_searches_ancestor_workspace_roots():
    script = (ROOT / "scripts" / "install_gitnexus.ps1").read_text(encoding="utf-8")
    assert "$candidateRoot = Split-Path $repoRoot -Parent" in script
    assert "while ($candidateRoot)" in script
    assert 'Join-Path $candidateRoot ".tools\\node-v22.23.1-win-x64"' in script
    assert "$candidateRoot = Split-Path $candidateRoot -Parent" in script

def test_gitnexus_installer_exposes_workspace_node_to_npm_children():
    script = (ROOT / "scripts" / "install_gitnexus.ps1").read_text(encoding="utf-8")
    assert '$env:Path = "$nodeRoot;$env:Path"' in script