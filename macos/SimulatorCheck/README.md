# GhosttySim

Use a normal terminal window and a single local Herdr session. Start Herdr as usual. Press **⌥⌘S**, then pick an installed iOS simulator in the top bar. Each Herdr workspace keeps its own selected device. The sidebar layout is shared across workspaces and worktrees in the same Herdr session. Switching keeps the same tab, split view or closed state and preserves the shared tab width and individual split widths. On upgrade, the first active workspace supplies the initial layout. Hiding or changing workspaces detaches the display without shutting down the phone. A workspace without a saved selection starts collapsed. Use the house button, Escape while the phone has focus, or right-click for Home. Click the terminal to return keyboard input.

Click the camera next to Home to save a full-resolution PNG of the selected simulator to Downloads. A checkmark confirms the save. Resizing or scrolling the panel does not crop the screenshot.

A green dot in the picker marks each booted simulator. Status refreshes when the panel opens, when the picker opens and when GhosttySim becomes active. Choose a running device and click the power button beside Home to shut it down. Confirming stops apps on that device across all workspaces. It does not erase the simulator. The panel remembers the selection and shows **Start** when you return. Click **Start**, select the device again or use `gsim run` to boot it.

Drag the left grip to resize the sidebar. In Herdr, Notes, Todos and Simulator share a single-tab width of 300–700 points. Split panels keep independent widths. The standalone simulator and split simulator use 380–700 points. Double-click to reset to 380 points. The panel leaves 240 points for the terminal, so narrow windows can temporarily limit its size. Scroll vertically over the enlarged display to reach the rest of the phone. The app listens to the local Herdr socket even if the shell in this window is not attached. When the socket is unavailable, the panel uses a separate standalone preference. Named sessions require setting HERDR_SESSION or HERDR_SOCKET_PATH when launching the Mac app. Multiple simultaneous Herdr clients with independent focus are outside this version’s scope.

This build uses private Xcode 27.3 interfaces for direct IOSurface import and input. Rotation, multitouch and full international keyboard translation are not implemented. There is no dependency on SurfaceLab or AXe. [AXe's private interface references](https://github.com/cameroncooke/AXe/tree/ecbc4f831eae81ae22d6566c9589ad48bd5f8ce8/Packages/IDBKit) informed the input layout. The app is separately identified as dev.atlab12.ghosttysim. Upstream Sparkle updates are disabled to preserve the feature. Ghostty’s usual config file locations still apply.

## Homebrew updates

The [Homebrew tap](https://github.com/AtLab12/homebrew-ghosttysim#finder-and-the-dock) adds a launcher and an update prompt when it builds GhosttySim from the release source. The standalone DMG updates manually.

- **Existing managed app** — Run `brew update && brew upgrade ghosttysim` inside GhosttySim. Wait for the build to finish. Choose **Restart** to reopen the new version, or **Later** to install when you next quit. Finish important work before restarting.
- **Migrating from the old Homebrew shortcut** — Quit GhosttySim and run `brew update && brew upgrade ghosttysim && ghosttysim` in Terminal.app once. The launcher converts the old shortcut into a managed app in `~/Applications`. If your Dock icon points to a versioned Homebrew folder, pin the managed app once.
- **Upgrading while the app is closed** — Run `ghosttysim` to sync and open the new version. If you open the existing copy from the Dock, it will offer the update.

## App run shortcut

Press **⌘R** with a local Herdr terminal focused or click **▶** beside the [run target picker](../gsim/README.md#monorepo-run-targets). GhosttySim looks for a pane named **App run** in the current tab. The first run uses the focused pane’s directory and keeps keyboard focus where it was. The new pane is a regular Herdr split, so you can resize or close it. A zoomed tab returns to its split layout so the output is visible.

Keep **App run** dedicated to builds with an empty shell prompt between runs. Herdr submits `gsim run` as terminal input. Each invocation passes the current checkout or focused directory to the bundled CLI, even on reuse. The pane’s shell stays in its own directory. If another process is in the foreground, the shortcut beeps and leaves it running. To stop it, focus that pane and press **Ctrl+C**.

To check the shortcut, try a single pane, then side-by-side and stacked panes in separate tabs. Confirm the single-pane split spans the bottom, the other layouts get a bottom-right split, and the original pane keeps focus. Press **⌘R** during a build and after it finishes. Only the latter should start another build. Switch workspaces and check that each runs on its selected simulator. Outside Herdr, **⌘R** keeps its usual binding.

## Notes, Todos and Simulator

In Herdr, click **Notes** or **Todos** in the footer, or use **⌥⌘N** for Notes, **⌥⌘T** for Todos and **⌥⌘S** for Simulator. Use the split icon to choose any two panels side by side. Click either tab to return to a single view. Switching tabs leaves a running simulator booted. Below 900 points of available width after the resource sidebar, a split temporarily shows one panel. Widening the window restores the split. Drag the left edge of a panel to resize it. Double-click to reset the width.

### Daily todos

All Herdr workspaces and worktrees share one local list in `~/Library/Application Support/GhosttySim/Todos/tasks.json`. Choose **New task** and enter a title. **Due date** defaults to today. Click the date to choose another day. A web link and formatted description are optional. Use **⌘Return** to save or **Escape** to cancel. Click a task to preview its description. Click outside the preview to dismiss it or click another task to switch previews. The editor stays open until you save or cancel. Check **In progress** in the upper right to show a badge on the row, or uncheck it to clear the badge. This saves immediately. Click **Edit** to change the task or the trash icon at bottom left to delete it. **Link** opens the website in your default browser. Click the circle to complete or reopen a task. Completing a task clears its progress badge.

Open tasks appear in **Today**, **Delayed**, then **Planned tasks**. Future tasks are sorted by due date. On their due date they move to **Today**. The next local calendar day, unfinished tasks move to **Delayed**. These groups also update after waking the Mac or reopening the app. Click the task and choose **Edit** to change its due date, or use **… → Move to Today**. Expand **Completed** to review past work. The footer counts tasks finished today out of those finished today plus those still due today.

### Workspace notes

The formatting toolbar supports font size, bold, italic, underline and strikethrough. With the editor focused use **⌘B**, **⌘I**, **⌘U**, **⌘+**, **⌘−**, **⌘Z** and **⌘⇧Z**. Escape returns focus to the terminal. If the old shared scratchpad contains text, use the import button to insert a copy at the selection.

GhosttySim saves rich text locally in `~/Library/Application Support/GhosttySim/Notes` after 300 ms of inactivity and when switching workspaces. The index and panel preferences live in the app defaults. Each Herdr workspace, including a linked worktree workspace, owns a separate note. Closing the workspace deletes its note. Closing a tab in the sidebar, quitting the app or losing the socket connection preserves notes. A successful workspace list after reconnect removes notes for missing workspaces. Herdr exposes a session socket, workspace ID and optional checkout path. Reusing all three while GhosttySim is offline is indistinguishable from restoring the workspace.

### Offscreen Notes and Todos check

Run from the repository root. This uses synthetic workspace events and temporary notes and tasks without selecting a phone.

```sh
set -e
base=macos/Sources/Features/Simulator
out=$(mktemp -d)
for file in "$base"/*.m; do
  xcrun clang -Wall -fobjc-arc -fmodules -I"$base" -c "$file" -o "$out/$(basename "$file").o"
done
printf '#import "GSPanel.h"\n#import "GSWorkspace.h"\n' > "$out/Notes.h"
xcrun swiftc -import-objc-header "$out/Notes.h" -I "$base" "$base"/{TodoStore,TodoPanel,TodoForm,WorkspaceNotes,WorkspaceSidebar,NotesPanel,CodexUsage,AppRunPane,RunTargets,CodexUsageBar}.swift macos/SimulatorCheck/NotesCheck.swift "$out"/*.o -framework MetalKit -framework Metal -framework Cocoa -framework IOSurface -o "$out/NotesCheck"
"$out/NotesCheck"
```

## Rebuild on Apple silicon

Use Zig 0.17.1, Xcode with the Metal component and Nushell. From the repository root in an Xcode-readable location, run

```sh
zig build -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast
macos/build.nu --configuration ReleaseLocal
ditto macos/build/ReleaseLocal/Ghostty.app ../GhosttySim.app
```

## Panel integration test

Requires the iPhone 17 Pro iOS 26.5 simulator, Herdr at ~/.local/bin/herdr, and a dedicated local test server called gsimtest containing two test workspaces w1 and w2. This changes focus in that test session and boots the phone. It does not drive the macOS shortcut.

```sh
base=macos/Sources/Features/Simulator
xcrun clang -Wall -fobjc-arc -fmodules -I"$base" macos/SimulatorCheck/PanelTest.m "$base"/*.m -framework MetalKit -framework Metal -framework Cocoa -framework IOSurface -o /tmp/PanelTest
/tmp/PanelTest
```

## Screenshot test

Set `TEST_UDID` to an already booted iPhone simulator. This checks both toolbar layouts, verifies two full-resolution PNGs in a temporary directory, tests an unavailable destination and removes the test captures.

```sh
base=macos/Sources/Features/Simulator
out=$(mktemp -d)
xcrun clang -Wall -fobjc-arc -fmodules -I"$base" macos/SimulatorCheck/ScreenshotTest.m "$base"/*.m -framework MetalKit -framework Metal -framework Cocoa -framework IOSurface -o "$out/ScreenshotTest"
"$out/ScreenshotTest" "$TEST_UDID"
```

## Simulator power test

Set `TEST_UDID` to an available, powered-off iOS simulator reserved for testing. The test boots and shuts it down twice and checks the picker, confirmation sheet, restored selection and CLI restart path.

```sh
base=macos/Sources/Features/Simulator
xcrun clang -Wall -fobjc-arc -fmodules -I"$base" macos/SimulatorCheck/PowerTest.m "$base"/*.m -framework MetalKit -framework Metal -framework Cocoa -framework IOSurface -o /tmp/PowerTest
/tmp/PowerTest "$TEST_UDID"
```

## Panel resize test

Set `TEST_UDID` to a running iPhone. The test drives divider events, checks the Metal view size and scroll range, resets the divider, restores the panel and narrows the window.

```sh
base=macos/Sources/Features/Simulator
xcrun clang -Wall -fobjc-arc -fmodules -I"$base" macos/SimulatorCheck/ResizeTest.m "$base"/*.m -framework MetalKit -framework Metal -framework Cocoa -framework IOSurface -o /tmp/ResizeTest
/tmp/ResizeTest "$TEST_UDID"
```

## Git worktree CLI test

Run `python3 macos/SimulatorCheck/WorktreeTest.py /Applications/GhosttySim.app/Contents/MacOS/gsim` from the repository root. This uses a temporary repository and an isolated device-selection endpoint. It checks shared configs, nested app roots, explicit overrides, build paths and independent clones without launching a simulator.

## CPU and RAM monitor

The footer shows total CPU and RAM while Herdr is visible. Click **Detailed stats** at the far left to open the workspace sidebar. Click again to reclaim its full width. It starts hidden and remembers whether to show titles. Click the chevron to show titles or hover over a row to see its title and process count. The current workspace is highlighted. The **Shared** row includes GhosttySim, its other local children, the local Herdr server and any descendants outside a workspace. The footer sums the displayed rows, including Shared. On narrow windows the footer uses two lines.

Every two seconds the app reads the configured local Herdr session's workspace and pane IDs and requests each pane's shell and foreground PIDs. A macOS process tree snapshot assigns descendants to the nearest pane root across all tabs. Each PID counts once. CPU uses changes in user and system time between samples. A busy core is 100%, so multi-core work can exceed 100%. RAM uses physical footprint in decimal GB, shown to three decimal places. The first reading shows a dash for CPU until the second sample. A partial label indicates missing process information.

This is sampled local usage. Short-lived processes between samples, jobs detached before observation, remote processes, and separate system services such as CoreSimulator may be absent. GhosttySim does not divide the cost of the app or the server among workspaces.

### Resource monitor check

Run with a local Herdr client running and Codex configured for the existing footer. The test uses an offscreen window, checks process grouping and verifies the footer arithmetic against fixed rows. Set `HERDR_SOCKET_PATH` to also sample a live local session. Omit the PID to run only the synthetic process tree check.

```sh
base=macos/Sources/Features/Simulator
out=$(mktemp -d)
xcrun clang -Wall -fobjc-arc -fmodules -I"$base" -c "$base/GSWorkspace.m" -o "$out/GSWorkspace.o"
xcrun swiftc -import-objc-header "$base/GSWorkspace.h" -I "$base" "$base"/{ResourceSampler,ResourceSidebar,CodexUsage,AppRunPane,RunTargets,CodexUsageBar}.swift macos/SimulatorCheck/ResourceCheck.swift "$out/GSWorkspace.o" -framework Cocoa -o "$out/ResourceCheck"
HERDR_SOCKET_PATH="$HOME/.config/herdr/herdr.sock" "$out/ResourceCheck" "$(pgrep -x herdr | head -1)"
```

## Codex usage prototype

The footer spans the window whenever any terminal split has a foreground process named `herdr`. It stays visible with the simulator closed. A Herdr server running elsewhere is insufficient. The footer reads account-wide limits for the local Codex client, independent of the selected simulator or Git worktree. It checks every 30 seconds while visible. Use the refresh button for an immediate update and hover over the text for reset dates.

The footer uses the Codex app-server `account/rateLimits/read` request over standard input and output. It does not read auth files, session history or prompts. It shows remaining percentages for reported windows. Individual company spending caps use the reported remaining percentage and the difference between the cap and amount used in USD or credits. Mixed limits use a compact display with details on hover. A shared organization pool or an undisclosed limit cannot be inferred from a credit balance. Sign in to Codex with the account you want to monitor.

The token meter shows remaining tokens and the percentage left. The current Codex account schema supports credits and USD. GhosttySim also accepts an explicit individual limit in `token` or `tokens` units. It never converts credits, time windows or per-goal counts to account tokens.

For a company token budget, a trusted local exporter can write a JSON file such as `{"tokenBudget":1000000,"tokensUsed":250000}` with the total allowance and cumulative usage. Refresh the file at least once every five minutes. Run `defaults write dev.atlab12.ghosttysim GsimTokenBudgetPath -string "/absolute/path/to/budget.json"` and restart GhosttySim to use that file instead of account polling. The footer reads it every 30 seconds. Missing, stale or invalid files show unavailable. Run `defaults delete dev.atlab12.ghosttysim GsimTokenBudgetPath` and restart to restore normal account polling.

The default lookup checks the bundled ChatGPT/Codex clients, Homebrew, ~/.local/bin and nvm. To choose another installation, run `defaults write dev.atlab12.ghosttysim GsimCodexPath -string "$(command -v codex)"` from a shell where codex resolves to an absolute executable path, then restart GhosttySim. Remove the override with `defaults delete dev.atlab12.ghosttysim GsimCodexPath`.

For the offscreen check, pass the PID of a local Herdr process with a signed-in Codex client. Omit the argument for the offline fixtures.

```sh
xcrun swiftc macos/Sources/Features/Simulator/CodexUsage*.swift macos/SimulatorCheck/CodexUsageCheck.swift -o /tmp/CodexUsageCheck
/tmp/CodexUsageCheck "$HERDR_PID"
```

### Run target settings check

Run from the repository root with the updated application path. This test uses a temporary checkout and configuration directory.

```sh
base=macos/Sources/Features/Simulator
out=$(mktemp -d)
xcrun clang -Wall -fobjc-arc -fmodules -I"$base" -c "$base/GSWorkspace.m" -o "$out/GSWorkspace.o"
xcrun swiftc -import-objc-header "$base/GSWorkspace.h" -I "$base" "$base"/{AppRunPane,RunTargets}.swift macos/SimulatorCheck/TargetCheck.swift "$out/GSWorkspace.o" -framework Cocoa -o "$out/TargetCheck"
"$out/TargetCheck" /Applications/GhosttySim.app/Contents/MacOS/gsim
```
