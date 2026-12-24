"""Run with python3 WorktreeTest.py /path/to/gsim. No real device required."""
import contextlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import uuid


@contextlib.contextmanager
def endpoint(tmp, device):
    server = tmp / "TestEndpoint"
    source = Path(__file__).with_name("TestEndpoint.m")
    subprocess.run(["xcrun", "clang", "-fobjc-arc", str(source), "-framework",
                    "Foundation", "-o", str(server)], check=True)
    env = dict(os.environ, GSIM_TEST_ENDPOINT="worktree-" + str(uuid.uuid4()),
               TEST_UDID=device)
    with subprocess.Popen([server], env=env, stdout=subprocess.PIPE) as process:
        try:
            assert process.stdout.readline() == b"ready\n"
            yield env
        finally:
            process.terminate()


def check(binary, tmp, env):
    env["XDG_CONFIG_HOME"] = str(tmp)
    folder = tmp / "gsim/projects"
    folder.mkdir(parents=True)
    main = tmp / "main checkout"
    main.mkdir()

    def git(*args):
        subprocess.run(["git", "-C", main, *args], check=True)

    def config(name, root=None):
        file = folder / (name + ".toml") if root else folder.parent / "config.toml"
        project = f'[project]\nroot = "{root}"\n' if root else ""
        file.write_text(project + '[commands.run]\ncommand = "/bin/sh"\n'
                        'args = ["-c", "echo $PWD; echo $GSIM_WORKTREE_ROOT; '
                        'echo $GSIM_CONFIG_PATH; echo $GSIM_BUILD_DIR; echo $1; '
                        'echo $2", "test", "{build.dir}", "{device.udid}"]\n')
        return file

    def run(cwd, root, checkout, file):
        output = subprocess.check_output([binary, "run"], cwd=cwd, env=env, text=True)
        actual, top, selected, build, arg, device = output.splitlines()
        assert (Path(actual).resolve(), Path(top).resolve(), Path(selected).resolve()) == (root, checkout, file), output
        assert build and build == arg and device == env["TEST_UDID"]
        return build

    fallback = config("global")
    run(tmp, tmp, tmp, fallback)
    git("init", "-q")
    git("-c", "user.name=Test", "-c", "user.email=test@example.com",
        "commit", "-qm", "fixture", "--allow-empty")
    shared = config("shared", main)
    nested = config("ios", main / "iOS")
    paths = {run(main, main, main, shared)}
    for tree in (tmp / "A/app", tmp / "B/app", main / "nested checkout"):
        git("worktree", "add", "-q", "--detach", tree)
        sub = tree / "iOS/Sources"
        sub.mkdir(parents=True)
        paths.add(run(tree, tree, tree, shared))
        build = run(sub, sub.parent, tree, nested)
        assert build == run(sub.parent, sub.parent, tree, nested)
        override = config("override", tree)
        run(sub, tree, tree, override)
        override.unlink()
    assert len(paths) == 4
    other = tmp / "other"
    subprocess.run(["git", "clone", "-q", main, other], check=True)
    run(other, other, other, fallback)
    print("PASS worktree inheritance, overrides, isolated outputs and fallback")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory).resolve()
        with endpoint(tmp, str(uuid.uuid4())) as env:
            check(Path(sys.argv[1]).resolve(), tmp, env)
