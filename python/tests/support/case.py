import atexit
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

from support.github import FakeGitHub
from support.remotes import REAL_GIT, bare_remote, worktree
from timvisher.testing import fresh_home

TIMVISHER_GH = pathlib.Path(__file__).resolve().parents[2] / "bin" / "timvisher_gh"

_fixtures = {}


# Built once per process and copied into each test, rather than five
# git subprocesses per test: that was most of a GhTestCase's setUp.
def _git_fixture(repo):
    if repo not in _fixtures:
        tmp = tempfile.TemporaryDirectory()
        atexit.register(tmp.cleanup)
        root = pathlib.Path(tmp.name)
        remote = bare_remote(root, repo)
        worktree(root, remote)
        _fixtures[repo] = (tmp, root, remote.relative_to(root))
    _, root, remote = _fixtures[repo]
    return root, remote


class GhTestCase(unittest.TestCase):
    repo = "testuser/testrepo"

    def setUp(self):
        home = fresh_home()
        self.home = pathlib.Path(home.__enter__())
        self.addCleanup(home.__exit__, None, None, None)

        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)

        self.github = FakeGitHub(self.tmp / "github")
        self.github.add_repo(self.repo)
        (self.github.bin / "git").symlink_to(REAL_GIT)

        fixture, remote = _git_fixture(self.repo)
        shutil.copytree(fixture / "remotes", self.tmp / "remotes", symlinks=True)
        shutil.copytree(fixture / "work", self.tmp / "work", symlinks=True)
        config = self.tmp / "work" / ".git" / "config"
        config.write_text(config.read_text().replace(str(fixture / remote), str(self.tmp / remote)))
        self.remote = self.tmp / remote
        self.work = self.tmp / "work"

    def env(self, **extra):
        return {**os.environ, **self.github.env(), "FAKE_GH_REMOTES": str(self.tmp / "remotes"),
                "PATH": f"{self.github.bin}:{os.environ['PATH']}", **extra}

    def run_gh(self, *args, cwd=None, stdin=None, **env):
        done = subprocess.run([sys.executable, str(TIMVISHER_GH), *args], cwd=cwd or self.work,
                              env=self.env(**env), input=stdin,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        return done.returncode, done.stdout, done.stderr

    def run_gh_as_tim(self, *args, **env):
        log = self.tmp / "aictl.jsonl"
        log.write_text("")
        rc, out, err = self.run_gh(*args, TIMVISHER_AGENT="", TIMVISHER_AICTL_LOG=str(log), **env)
        return rc, out, err + log.read_text()

    def gh(self, *args, cwd=None, stdin=None):
        done = subprocess.run(["gh", *args], cwd=cwd or self.work, env=self.env(), input=stdin,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        return done.returncode, done.stdout, done.stderr
