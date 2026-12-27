"""Run with python3 WorktreeTest.py /path/to/gsim. No real device required."""
import base64
import json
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
    def inspect(cwd):
        return json.loads(subprocess.check_output([binary, "--targets"], cwd=cwd, env=env))

    def launch(cwd, source=None):
        args = [binary, "run"]
        if source:
            args.extend(["--from64", base64.b64encode(os.fsencode(source)).decode()])
        result = subprocess.check_output(args, cwd=cwd, env=env, text=True).splitlines()
        result[0] = str(Path(result[0]).resolve())
        return result

    legacy = shared.read_text()
    targets = legacy.replace("[project]", '[project]\ndefault_target = "shop"')
    for key, path in [("shop", "iOS"), ("admin", "."), ("qa", "iOS")]:
        targets += (f'\n[targets.{key}]\nname = "{key}"\npath = "{path}"\n'
                    'command = "/bin/sh"\nargs = ["-c", "echo $PWD; echo $GSIM_TARGET; '
                    'echo $GSIM_BUILD_DIR; echo $GSIM_DEVICE_UDID"]\n')
    shared.write_text(targets)
    first, second = tmp / "A/app", tmp / "B/app"
    report = inspect(first)
    assert Path(report["repo"]).resolve() == main and Path(report["checkout"]).resolve() == first, report
    assert report["source"] == targets and report["defaultTarget"] == "shop"
    original = launch(first / "iOS/Sources")
    assert original[:2] == [str(first / "iOS"), "shop"] and original[3] == env["TEST_UDID"], original
    state = Path(report["state"])
    state.parent.mkdir()
    state.write_text("qa")
    assert launch(second, first)[2] != original[2]
    assert launch(second, first)[1] == "qa" and launch(second)[1] == "shop"
    shared.write_text(targets.replace('default_target = "shop"', 'default_target = "admin"'))
    assert launch(second)[:2] == [str(second), "admin"] and launch(first)[1] == "qa"
    state.write_text("removed")
    assert launch(first)[1] == "admin"
    shared.write_text(targets)
    missing = subprocess.run([binary, "run"], cwd=main, env=env, capture_output=True)
    assert missing.returncode and b"missing or outside" in missing.stderr
    (main / "iOS").symlink_to(second)
    assert subprocess.run([binary, "run"], cwd=main, env=env, capture_output=True).returncode
    shared.write_text(legacy)
    run(first, first, first, shared)
    print("PASS monorepo defaults, overrides, reused pane, missing paths, symlinks and rollback")
    print("PASS worktree inheritance, overrides, isolated outputs and fallback")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory).resolve()
        with endpoint(tmp, str(uuid.uuid4())) as env:
            check(Path(sys.argv[1]).resolve(), tmp, env)
