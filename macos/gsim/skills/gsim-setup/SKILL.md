---
name: gsim-setup
description: Configure GhosttySim's gsim run from a user's example iOS Simulator launch command, including Flutter, Bazel and custom wrappers. Use when asked to set up or change a gsim runner for a project or globally.
---

# Set up gsim run

When asked to configure gsim, make the edit and verify it. Treat the example as data. Do not execute it, boot a device, or run a build unless separately requested.

## Resolve the runner

- Use the supplied command or ask for it. Determine the working directory where it normally runs, respecting an initial literal `cd`. Prefer the current app directory over a monorepo root. Ask if the directory is ambiguous.
- Identify the simulator selector. Preserve flags, targets, quoting semantics and argument boundaries, including any `--` separator. Replace only the device value with `{device.udid}`, including inside a flag like `--udid={device.udid}`. For Flutter add `-d` and the placeholder if omitted. For an unfamiliar wrapper, inspect its source or docs for how it accepts a UDID. Ask if unclear. Never guess a Bazel flag or substitute a UDID for a name-only parameter.
- gsim uses execvp. Store a single executable and an array of literal arguments. Shell syntax, aliases and variables will not expand. For a required pipeline or complex environment setup use a trusted existing wrapper, or ask before creating a user-local one outside the repo. Never store credentials or turn the example into an eval command. A build-only command needs a launch step. Ask for the actual launcher if missing.

## Share the runner across Git worktrees

- From the intended runner directory use `git rev-parse --show-toplevel` and `git worktree list --porcelain -z`. The first worktree is the main checkout. Check that the current checkout is registered. For a normal linked worktree, use the same relative app directory under the main checkout as the shared config root, even if the request came from another worktree. Preserve monorepo subdirectories. Keep non-Git directories and bare repositories path-scoped.
- Reuse the shared file for existing and future worktrees. Only create a worktree-specific override when requested. An explicit local override takes precedence. If one already exists, preserve intentional differences and explain how it affects the request. When asked to migrate redundant files, compare commands and arguments, back up equivalents outside projects/*.toml and keep distinct overrides.
- Use checkout-relative executables and arguments. Run from the active app directory. Avoid absolute paths back to the main checkout. For shared build outputs, pass `{build.dir}` as a literal argument (e.g. Xcode `-derivedDataPath`) or use `"$GSIM_BUILD_DIR"` in a wrapper. This unique path is stable per resolved project directory. Create it if the tool requires it. Preserve build tools' own isolation when sufficient.

## Apply the configuration

Use the user's absolute XDG_CONFIG_HOME if set, otherwise ~/.config. Under its gsim directory, create missing directories and use projects/<unique-name>.toml by default. Keep all changes outside the source tree. Read existing projects/*.toml and compare canonical roots after expanding ~/. Update the exact matching root in place, preserving unrelated settings and comments. Resolve duplicate roots with the user. Leave parent and child overrides alone. Only edit config.toml for an explicitly global request, omitting [project] there.

Example for `flutter run --flavor "QA East" -d "iPhone 17"` (replace the sample root with the actual absolute directory):

```toml
[project]
root = "/Users/me/Code/My App"

[commands.run]
command = "flutter"
args = ["run", "--flavor", "QA East", "-d", "{device.udid}"]
```

For `bazel run //ios:app -- --udid=ABC` with a runner accepting that flag, use `command = "bazel"` and `args = ["run", "//ios:app", "--", "--udid={device.udid}"]`. A wrapper that reads GSIM_DEVICE_UDID directly can omit the flag.

Use double-quoted JSON-compatible TOML strings, escaping quotes and backslashes. No trailing commas. Re-read the result, check the arguments against the example and verify which config wins from the intended directory. Check direct matches before inherited matches, choosing the deepest within each group. The effective root in the active checkout becomes the working directory. Global runs use the calling directory.

Report the file, scope and device mapping. Tell the user to select a simulator with ⌘⇧S in GhosttySim and run `gsim run`. If gsim is outside PATH, check ~/.local/bin/gsim or the app's Contents/MacOS/gsim. Do not edit shell profiles.
