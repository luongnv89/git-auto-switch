#!/usr/bin/env python3
"""Setup script for git-auto-switch that bundles bash scripts."""

import shutil
from pathlib import Path

from setuptools import setup
from setuptools.command.build_py import build_py


class BuildPyCommand(build_py):
    """Custom build command that copies bash scripts into the package."""

    def run(self):
        # Run the standard build
        super().run()

        # Source and destination paths
        src_dir = Path(__file__).parent
        dest_dir = Path(self.build_lib) / "git_auto_switch" / "scripts"

        # Create destination directory
        dest_dir.mkdir(parents=True, exist_ok=True)

        # Copy main script
        shutil.copy2(src_dir / "git-auto-switch", dest_dir / "git-auto-switch")

        # Copy the directories the main script reads
        for name in ("lib", "completions"):
            dest = dest_dir / name
            if dest.exists():
                shutil.rmtree(dest)
            shutil.copytree(src_dir / name, dest)

        # Make scripts executable
        for script in dest_dir.rglob("*.sh"):
            script.chmod(0o755)
        (dest_dir / "git-auto-switch").chmod(0o755)


setup(cmdclass={"build_py": BuildPyCommand})
