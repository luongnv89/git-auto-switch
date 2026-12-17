"""Regression tests for scripts/base-hook-gate.py's hook-removal check.

A base hook with no ``stages``/``default_stages`` runs in every stage, so
re-staging it via ``default_stages: [pre-commit]`` must NOT be flagged as a
removal; deleting a hook or moving it to ``manual`` must be. Each test builds
a throwaway git repo with crafted base/head ``.pre-commit-config.yaml`` files
and invokes the script via subprocess with a stub ``pre-commit`` on PATH that
always succeeds, so only the removal check is exercised. Self-contained:
needs only git, python3 and pyyaml.
"""

import os
import stat
import subprocess
import sys
from pathlib import Path

import pytest

pytest.importorskip("yaml")

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "base-hook-gate.py"

BASE_CONFIG = """\
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: v5.0.0
    hooks:
      - id: trailing-whitespace
      - id: end-of-file-fixer
"""


def _write_repo(repo: Path, config: str) -> None:
    (repo / ".pre-commit-config.yaml").write_text(config)


def _git(repo: Path, *args: str) -> str:
    run = subprocess.run(
        ["git", *args], cwd=repo, capture_output=True, text=True, check=True
    )
    return run.stdout.strip()


def _build_repo(tmp_path: Path, head_config: str) -> tuple[Path, str]:
    repo = tmp_path / "repo"
    repo.mkdir()
    _git(repo, "init", "-q", ".")
    _git(repo, "config", "user.email", "test@example.com")
    _git(repo, "config", "user.name", "test")
    _write_repo(repo, BASE_CONFIG)
    _git(repo, "add", "-A")
    _git(repo, "commit", "-qm", "base")
    base = _git(repo, "rev-parse", "HEAD")
    _write_repo(repo, head_config)
    (repo / "README.md").write_text("readme\n")
    _git(repo, "add", "-A")
    _git(repo, "commit", "-qm", "head")
    return repo, base


def _run_gate(
    tmp_path: Path, repo: Path, base: str, *stages: str
) -> subprocess.CompletedProcess:
    """Run base-hook-gate.py in `repo` with a stub pre-commit that exits 0."""
    stub_dir = tmp_path / "bin"
    stub_dir.mkdir(exist_ok=True)
    stub = stub_dir / "pre-commit"
    stub.write_text("#!/bin/sh\nexit 0\n")
    stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
    env = dict(os.environ)
    env["PATH"] = f"{stub_dir}{os.pathsep}{env.get('PATH', '')}"
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--base", base, *stages],
        cwd=repo,
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


def test_default_stages_restyle_is_not_a_removal(tmp_path):
    head_config = "default_stages: [pre-commit]\n" + BASE_CONFIG
    repo, base = _build_repo(tmp_path, head_config)
    run = _run_gate(tmp_path, repo, base, "pre-push")
    assert "::error::" not in run.stdout, run.stdout
    assert "removes it" not in run.stdout, run.stdout
    assert run.returncode == 0, run.stdout + run.stderr


def test_deleted_hook_is_flagged(tmp_path):
    head_config = """\
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: v5.0.0
    hooks:
      - id: trailing-whitespace
"""
    repo, base = _build_repo(tmp_path, head_config)
    run = _run_gate(tmp_path, repo, base, "pre-push")
    assert run.returncode == 1, run.stdout + run.stderr
    assert (
        "::error::The base branch runs hook 'end-of-file-fixer' on pre-push; "
        "this PR removes it." in run.stdout
    ), run.stdout


def test_hook_moved_to_manual_is_flagged(tmp_path):
    head_config = """\
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: v5.0.0
    hooks:
      - id: trailing-whitespace
      - id: end-of-file-fixer
        stages: [manual]
"""
    repo, base = _build_repo(tmp_path, head_config)
    run = _run_gate(tmp_path, repo, base, "pre-push")
    assert run.returncode == 1, run.stdout + run.stderr
    assert "'end-of-file-fixer'" in run.stdout and "removes it" in run.stdout, (
        run.stdout
    )


def test_no_config_change_skips_gate(tmp_path):
    repo, base = _build_repo(tmp_path, BASE_CONFIG)
    run = _run_gate(tmp_path, repo, base, "pre-push")
    assert run.returncode == 0, run.stdout + run.stderr
    assert "skipped" in run.stdout, run.stdout
