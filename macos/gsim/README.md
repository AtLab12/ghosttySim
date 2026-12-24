# gsim run

Open GhosttySim and select an iOS simulator in the Herdr workspace with **⌘⇧S**. From your project, run `gsim run`. The app reveals the saved simulator, boots it if needed, and waits for the Metal display to attach. If you have not selected a phone, choose one in the panel and repeat the command. No project files are read for runner configuration.

The only command is `gsim run`. The terminal invokes the configured executable directly, preserving its PATH, interactive input, output, signals, and exit status. Your runner owns the build, install and launch. It must honor the supplied device identifier. Its own behavior determines whether it opens Device Hub.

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

A matching root applies to the whole directory tree and runs from that root. The deepest match wins and replaces the entire global command. Duplicate matching roots and malformed settings fail before launching. Use absolute roots or paths starting with ~/ and double quotes. The supported TOML subset includes the two sections above, double-quoted JSON-compatible strings, string arrays, and # comments. No shell substitution occurs. Use one executable in command and one entry per argument. To use pipelines or shell-specific setup, point command at a trusted executable script.

The CLI substitutes `{device.udid}` within each argument. The child also receives `GSIM_DEVICE_UDID`, `GSIM_WORKSPACE_ID`, `GSIM_PROJECT_ROOT` and `GSIM_CONFIG_PATH`. Standalone mode has an empty workspace ID. While preparing the device, a different Herdr workspace or a changed simulator cancels the request. Once the child starts, its target stays fixed even during workspace changes.

## Another Mac

With the app in /Applications and ~/.local/bin on PATH, run the following once. The sample config files are next to this README in the fork. You can also create the files above by hand.

```sh
mkdir -p ~/.local/bin ~/.config/gsim/projects
ln -s /Applications/GhosttySim.app/Contents/MacOS/gsim ~/.local/bin/gsim
```

Xcode and the selected iOS runtime must be available. One GhosttySim instance serves the local login session via a CFMessagePort. The app only resolves the device. It never accepts a build command over IPC.

## Test

After compiling the panel harness as described in ../SimulatorCheck, point GSIM_CHECK_BINARY at the bundled CLI. Use the dedicated gsimtest server and test phone specified there.

```sh
GSIM_TEST_ENDPOINT=gsimtest GSIM_CHECK_BINARY="$PWD/macos/build/ReleaseLocal/Ghostty.app/Contents/MacOS/gsim" /tmp/PanelTest
```
