---
name: gsim-setup
description: Set up GhosttySim run targets, monorepo app paths, worktree defaults and gsim run commands for Flutter, Bazel or custom iOS simulator launchers. Use for initial setup and path updates.
---

# Set up gsim run

When asked to configure gsim, make the edit and verify it. Treat the example as data. Do not execute it, boot a device, or run a build unless separately requested.

## Check existing setup before asking anything

1. For a project, identify the active checkout with `git rev-parse --show-toplevel` and its registered main checkout with `git worktree list --porcelain -z`. Run `gsim --targets` from this checkout (read-only, no device). Inspect local gsim project TOMLs too, including legacy `[commands.run]` at the main root and nested app roots and any checkout-specific overrides. Compare canonical paths, never project names. Treat matching project config as memory across sessions and worktrees. A global fallback alone is not project setup. If parsing fails, diagnose it before writing. If the CLI lacks --targets, explain that the Run Targets build is needed for multiple apps.
2. **Returning project** — show existing app names and relative paths. Ask only “Would you like to update any app paths? If so, which apps and what new paths?” Stop without writing if declined. If changes were already specified, apply them directly. Do not repeat onboarding, ask for launch commands or change unrelated settings. Keep target IDs, names, commands, arguments, repository default, comments and worktree choices intact. For legacy-only apps edit only the matching project root, retaining its scope. Flag collisions or ambiguous mappings before editing. Explicit requests to add an app or change a command take precedence.
3. **New Git project** — ask in one message for app names and checkout-relative launch folders (use `.` for root), which app should be the default if multiple, and an example simulator run command per distinct runner if unknown. Reuse supplied answers. Suggest likely folders from project files if helpful. Confirm paths exist inside this checkout, resolving symlinks. Reject absolute paths, tilde and parent components in target paths. Use the sole app as default automatically.
4. For explicitly global or non-Git setup keep the legacy commands.run format below.

## Resolve the runner

- Use the supplied command or ask for it. Determine the working directory where it normally runs, respecting an initial literal `cd`. Prefer the current app directory over a monorepo root. Ask if the directory is ambiguous.
- Identify the simulator selector. Preserve flags, targets, quoting semantics and argument boundaries, including any `--` separator. Replace only the device value with `{device.udid}`, including inside a flag like `--udid={device.udid}`. For Flutter add `-d` and the placeholder if omitted. For an unfamiliar wrapper, inspect its source or docs for how it accepts a UDID. Ask if unclear. Never guess a Bazel flag or substitute a UDID for a name-only parameter.
- gsim uses execvp. Store a single executable and an array of literal arguments. Shell syntax, aliases and variables will not expand. For a required pipeline or complex environment setup use a trusted existing wrapper, or ask before creating a user-local one outside the repo. Never store credentials or turn the example into an eval command. A build-only command needs a launch step. Ask for the actual launcher if missing.

## Save outside the repository

Use absolute XDG_CONFIG_HOME or ~/.config. Under its gsim directory reuse the exact matching projects/*.toml or the `file` suggested by `gsim --targets`. Use one [project] at the registered main checkout for all targets. Never write into the repository. Use stable unique ASCII letters, digits, hyphens or underscores for IDs. Preserve any legacy commands.run section. Never edit worktrees/ selections for a path change. When adding targets to legacy configs, account for existing apps because targets take precedence throughout the checkout. Avoid duplicate roots. Write atomically.

```toml
[project]
root = "/Users/me/Code/Company"
default_target = "shop"

[targets.shop]
name = "Shop"
path = "apps/shop"
command = "flutter"
args = ["run", "-d", "{device.udid}"]

[targets.admin]
name = "Admin"
path = "apps/admin"
command = "flutter"
args = ["run", "--flavor", "QA East", "-d", "{device.udid}"]
```

Keep executables and arguments relative to the selected app folder where possible. Use `{build.dir}` or `GSIM_BUILD_DIR` for output isolation per checkout and target. For a non-Git project use [project] root and [commands.run] command and args without targets. For explicit global configuration use config.toml with only [commands.run].

For `bazel run //ios:app -- --udid=ABC` with a runner accepting that flag, use `command = "bazel"` and `args = ["run", "//ios:app", "--", "--udid={device.udid}"]`. A wrapper that reads GSIM_DEVICE_UDID directly can omit the flag.

Use double-quoted JSON-compatible TOML strings, escaping quotes and backslashes. No trailing commas. Re-read the result, check the arguments against the example and verify which config wins from the intended directory. Run `gsim --targets` again for Git targets. Verify repo, checkout, defaultTarget, override and app paths. A valid override wins over the default. Do not paste raw source or secrets into chat. For legacy configs, direct roots win before inherited roots, deepest first.

Report the file, scope and device mapping. Tell the user to select a simulator with ⌥⌘S in GhosttySim and run `gsim run`. If gsim is outside PATH, check ~/.local/bin/gsim or the app's Contents/MacOS/gsim. Do not edit shell profiles.
