from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


def test_gitnexus_runtime_data_is_ignored():
    ignored = (ROOT / ".gitignore").read_text(encoding="utf-8")
    assert "/.gitnexus/" in ignored
    assert "/reports/gitnexus-strategy-acceptance.json" in ignored


def test_reindex_wrapper_preserves_agent_rules_and_uses_lock():
    script = (ROOT / "scripts" / "gitnexus_reindex.ps1").read_text(encoding="utf-8")
    assert "--skip-agents-md" in script
    assert "--skip-skills" in script
    assert "FileShare]::None" in script
    assert ".gitnexus" in script
    assert "analyze" in script
    assert "finally" in script
    assert '$ErrorActionPreference = "Continue"' in script


def test_post_commit_hook_calls_reindex_without_rewriting_git_history():
    hook = (ROOT / ".githooks" / "post-commit").read_text(encoding="utf-8")
    assert "gitnexus_reindex.ps1" in hook
    assert "reset" not in hook
    assert "checkout" not in hook


def test_enable_script_sets_repo_local_hooks_path():
    script = (ROOT / "scripts" / "enable_gitnexus.ps1").read_text(encoding="utf-8")
    assert "core.hooksPath" in script
    assert ".githooks" in script


def test_mcp_example_is_pinned_and_uses_stdio():
    example = (ROOT / "docs" / "agent" / "gitnexus-mcp.example.toml").read_text(encoding="utf-8")
    assert "[mcp_servers.gitnexus]" in example
    assert "dist/cli/index.js" in example
    assert '"mcp"' in example
    assert "latest" not in example


def test_verifier_checks_version_index_hook_and_strategy_queries():
    script = (ROOT / "scripts" / "verify_gitnexus.ps1").read_text(encoding="utf-8")
    for required in ("1.6.9", "core.hooksPath", "strategy_v2", "backtest", ".gitnexus"):
        assert required in script


def test_git_resolver_is_shared_by_enable_reindex_and_verify_scripts():
    resolver = (ROOT / "scripts" / "git_resolver.ps1").read_text(encoding="utf-8")
    assert "Get-Command git.exe" in resolver
    assert '$env:Path' in resolver
    for name in ("enable_gitnexus.ps1", "gitnexus_reindex.ps1", "verify_gitnexus.ps1"):
        script = (ROOT / "scripts" / name).read_text(encoding="utf-8")
        assert "git_resolver.ps1" in script


def test_reindex_wrapper_recognizes_only_safe_fts_recovery_signatures():
    script = (ROOT / "scripts" / "gitnexus_reindex.ps1").read_text(encoding="utf-8")
    assert "Test-KnownGitNexusFtsIncrementalFailure" in script
    assert "backups" in script