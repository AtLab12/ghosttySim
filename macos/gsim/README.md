# gsim run

Open GhosttySim and select an iOS simulator in the Herdr workspace with **⌥⌘S**. From your project, run `gsim run`. The app reveals the saved simulator, boots it if needed, and waits for the Metal display to attach. If you have not selected a phone, choose one in the panel and repeat the command. No project files are read for runner configuration.

The terminal invokes the configured executable directly, preserving its PATH, interactive input, output, signals, and exit status. Your runner owns the build, install and launch. It must honor the supplied device identifier. Its own behavior determines whether it opens Device Hub.

## Configuration

The default directory is `~/.config/gsim` (or `$XDG_CONFIG_HOME/gsim` when absolute). The global `config.toml` runs from the calling directory. For Flutter, start in the directory containing pubspec.yaml.

```toml
[commands.run]
command = "flutter"
args = ["run", "-d", "{device.udid}"]
```

For a project with an internal build tool, create a file like `~/.config/gsim/projects/work.toml`. The filename is arbitrary. No change to the project repository is required.

```toml
[project]
root = "~/Developer/Company/ios"

[commands.run]
command = "./tools/ios-run"
args = ["--target", "//ios/App:MainApp", "--simulator", "{device.udid}"]
```

A matching root applies to the whole directory tree and runs from that root. The deepest match in each priority group wins and replaces the entire global command. Duplicate matching roots and malformed settings fail before launching. Use absolute roots or paths starting with ~/ and double quotes. The supported TOML subset includes the two sections above, double-quoted JSON-compatible strings, string arrays, and # comments. No shell substitution occurs. Use one executable in command and one entry per argument. To use pipelines or shell-specific setup, point command at a trusted executable script.

The CLI substitutes `{device.udid}` within each argument. The child also receives `GSIM_DEVICE_UDID`, `GSIM_WORKSPACE_ID`, `GSIM_PROJECT_ROOT` and `GSIM_CONFIG_PATH`. Standalone mode has an empty workspace ID. While preparing the device, a different Herdr workspace or a changed simulator cancels the request. Once the child starts, its target stays fixed even during workspace changes.

## Monorepo run targets

In Herdr, use **Run target → Add Target** in the footer. Choose a directory inside the checkout, an executable and a JSON array of arguments. The first target becomes the repository default. Choose a target to pin it to just this worktree. **Reset to Repository Default** resumes inheritance. **Set as Repository Default** changes all unpinned worktrees. Use **Manage Targets** to edit or remove an app across the repository.

Press **▶** or **⌘R** to run in the native App run pane. Running `gsim run` anywhere in the same Git checkout uses the same selection. The simulator still belongs to the Herdr workspace. The `gsim-setup` skill asks for apps and paths on first setup. It recognizes existing project settings on later visits and asks only about path updates.

For manual setup, put the targets in the project file for the **main checkout root**. Keep the IDs stable when renaming apps or changing paths.

```toml
[project]
root = "~/Developer/Company"
default_target = "shop"

[targets.shop]
name = "Shop"
path = "apps/shop"
command = "flutter"
args = ["run", "-d", "{device.udid}"]

[targets.admin]
name = "Admin"
path = "."
command = "./tools/ios-run"
args = ["--target", "//ios/Admin:App", "--simulator", "{device.udid}"]
```

Paths resolve inside the active checkout. A missing folder stops the run before simulator startup. Targets take precedence over directory commands throughout this checkout. Removing the last target restores the previous directory and global rules. Worktree selections are stored locally under `gsim/worktrees/`. Removed targets fall back to the default. `GSIM_TARGET` contains the selected ID and `GSIM_BUILD_DIR` is unique per checkout and target. Use `gsim --targets` to inspect the local selection without launching anything. Its JSON includes your project configuration, so keep it private.

## Git worktrees

Configure the main checkout once per Mac. A config for `~/Developer/Company/ios` also applies in the corresponding `ios` directory of any registered linked worktree, including a new one created later. Running from `/tmp/feature/ios/Sources` executes the command in `/tmp/feature/ios`. Relative executables come from that checkout. Only run commands in worktrees you trust.

An explicit directory override wins over inherited settings, followed by the global fallback. A checkout nested inside the main checkout still runs its own code. Discovery uses the local Git worktree list. Separate clones, bare repositories and non-Git folders use directory matching. The simulator still comes from the current Herdr workspace.

Runners receive `GSIM_WORKTREE_ROOT` (the checkout root or the effective project directory outside Git) and `GSIM_BUILD_DIR`. The latter is a suggested output path under `~/Library/Caches/dev.atlab12.ghosttysim/build`, keyed by the full resolved project path, or checkout path for a global Git runner. Identically named worktrees have distinct paths. Pass `{build.dir}` in an argument or use the variable in a wrapper. For example, an Xcode runner can use `-derivedDataPath "$GSIM_BUILD_DIR"`. The runner creates the directory and controls which outputs use it.

## Another Mac

Place GhosttySim.app in its permanent location and launch it once. GhosttySim links the bundled CLI into `~/.local/bin/gsim`. If that directory is outside PATH, run `~/.local/bin/gsim run` directly. The app leaves shell profiles alone.

### Configure a project with an agent

Start a new local agent session in the project directory and ask, for example,

> Set up gsim for this project. I usually run `flutter run --flavor staging -d "iPhone 17"`.

The bundled `gsim-setup` skill guides the agent to create a project override, preserving your flags and replacing the device with the workspace UDID. Ask explicitly for a global default to change config.toml. The agent needs permission to write your local settings. Setup does not launch your command.

GhosttySim registers links to `Contents/Resources/skills/gsim-setup` in `~/.agents/skills` and `~/.claude/skills`. Agents must support one of these user skill locations and allow local skills. Restart an agent that caches skills. For other tools, point the agent at the bundled SKILL.md if it can read local files. Remote agents need access to the Mac running gsim.

Existing files and custom links are preserved. Replacing the app at the same path updates the linked skill. To stop automatic registration, run `defaults write dev.atlab12.ghosttysim DisableGsimIntegration -bool true` and remove only the links pointing into GhosttySim.app. This also disables CLI link creation. Your runner configuration remains in place.

Xcode and the selected iOS runtime must be available. One GhosttySim instance serves the local login session via a CFMessagePort. The app only resolves the device. It never accepts a build command over IPC.

## Test

After compiling the panel harness as described in ../SimulatorCheck, point GSIM_CHECK_BINARY at the bundled CLI. Use the dedicated gsimtest server and test phone specified there.

```sh
GSIM_TEST_ENDPOINT=gsimtest GSIM_CHECK_BINARY="$PWD/macos/build/ReleaseLocal/Ghostty.app/Contents/MacOS/gsim" /tmp/PanelTest
```
