# GhosttySim

Use a normal terminal window and a single local Herdr session. Start Herdr as usual. Press **⌘⇧S**, then pick an installed iOS simulator in the top bar. The selection and whether the panel is open are saved independently under the fork’s defaults, keyed by Herdr socket and workspace ID. Hiding or changing workspaces detaches the display without shutting down the phone. A workspace without a saved selection starts collapsed. Use the house button, Escape while the phone has focus, or right-click for Home. Click the terminal to return keyboard input.

A green dot in the picker marks each booted simulator. Status refreshes when the panel opens, when the picker opens and when GhosttySim becomes active. Choose a running device and click the power button beside Home to shut it down. Confirming stops apps on that device across all workspaces. It does not erase the simulator. The panel remembers the selection and shows **Start** when you return. Click **Start**, select the device again or use `gsim run` to boot it.

Drag the grip on the left edge of the panel to resize it from 380 to 700 points. Double-click to reset. Each workspace remembers its preferred width. The panel leaves 240 points for the terminal, so narrow windows can temporarily limit its size. Scroll vertically over the enlarged display to reach the rest of the phone. The app listens to the local Herdr socket even if the shell in this window is not attached. When the socket is unavailable, the panel uses a separate standalone preference. Named sessions require setting HERDR_SESSION or HERDR_SOCKET_PATH when launching the Mac app. Multiple simultaneous Herdr clients with independent focus are outside this version’s scope.

This build uses private Xcode 27.3 interfaces for direct IOSurface import and input. Rotation, multitouch and full international keyboard translation are not implemented. There is no dependency on SurfaceLab or AXe. [AXe's private interface references](https://github.com/cameroncooke/AXe/tree/ecbc4f831eae81ae22d6566c9589ad48bd5f8ce8/Packages/IDBKit) informed the input layout. The app is separately identified as dev.atlab12.ghosttysim. Upstream Sparkle updates are disabled to preserve the feature. Ghostty’s usual config file locations still apply.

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

## Codex usage prototype

The footer spans the window whenever any terminal split has a foreground process named `herdr`. It stays visible with the simulator closed. Notes opens a plain-text scratchpad saved locally in GhosttySim preferences and shared across workspaces. A Herdr server running elsewhere is insufficient. The footer reads account-wide limits for the local Codex client, independent of the selected simulator or Git worktree. It checks every 30 seconds while visible. Use the refresh button for an immediate update and hover over the text for reset dates.

The footer uses the Codex app-server `account/rateLimits/read` request over standard input and output. It does not read auth files, session history or prompts. It shows remaining percentages for reported windows. Individual company spending caps use the reported remaining percentage and the difference between the cap and amount used in USD or credits. Mixed limits use a compact display with details on hover. A shared organization pool or an undisclosed limit cannot be inferred from a credit balance. Sign in to Codex with the account you want to monitor.

The token meter shows remaining tokens and the percentage left. The current Codex account schema supports credits and USD. GhosttySim also accepts an explicit individual limit in `token` or `tokens` units. It never converts credits, time windows or per-goal counts to account tokens.

For a company token budget, a trusted local exporter can write a JSON file such as `{"tokenBudget":1000000,"tokensUsed":250000}` with the total allowance and cumulative usage. Refresh the file at least once every five minutes. Run `defaults write dev.atlab12.ghosttysim GsimTokenBudgetPath -string "/absolute/path/to/budget.json"` and restart GhosttySim to use that file instead of account polling. The footer reads it every 30 seconds. Missing, stale or invalid files show unavailable. Run `defaults delete dev.atlab12.ghosttysim GsimTokenBudgetPath` and restart to restore normal account polling.

The default lookup checks the bundled ChatGPT/Codex clients, Homebrew, ~/.local/bin and nvm. To choose another installation, run `defaults write dev.atlab12.ghosttysim GsimCodexPath -string "$(command -v codex)"` from a shell where codex resolves to an absolute executable path, then restart GhosttySim. Remove the override with `defaults delete dev.atlab12.ghosttysim GsimCodexPath`.

For the offscreen check, pass the PID of a local Herdr process with a signed-in Codex client. Omit the argument for the offline fixtures.

```sh
xcrun swiftc macos/Sources/Features/Simulator/CodexUsage*.swift macos/SimulatorCheck/CodexUsageCheck.swift -o /tmp/CodexUsageCheck
/tmp/CodexUsageCheck "$HERDR_PID"
```
