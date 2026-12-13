# Harness Desk

[简体中文](README.zh-CN.md) · [Privacy](PRIVACY.md) · [Release notes](docs/releases/v0.2.0.md)

**One sidebar for your native AI apps on macOS.** Keep coding in one window while the others work in the background. A red dot tells you when a supported app has a new result to check.

![Harness Desk showing a Claude notification, switching apps and reordering the sidebar](docs/demo.gif)

*The demo uses sample activity and placeholder icons. The app uses icons from your Mac. The interface is currently in Simplified Chinese.*

## Build and run

On macOS 14 or later with Xcode installed, run these commands from the project root. Tested on Apple silicon. The Swift package has no third-party dependencies.

```sh
swift test
Scripts/package.sh --local
open "dist/local/Harness Desk Local.app"
```

This build uses ad hoc signing. It needs no developer account and has its own bundle ID, preferences and Accessibility grant. Rebuilding it may require a new grant. Quit other copies before managing windows.

## Use the sidebar

1. Choose **打开辅助功能设置** to open Accessibility settings. Drag the icon from the small strip into the list, then enable the switch. You can also use the **+** button. Without access, you can still switch apps, but window placement is unavailable.
2. Choose an app. Harness Desk places its native window next to the sidebar and hides the other managed apps. Their processes keep running. Use the window menu if the selected app has several windows.
3. Hold a row for about 0.3 seconds and drag to reorder. Press Esc to cancel. Use **添加应用** to add apps and **管理** to remove them.
4. Choose **还原窗口** to restore the previous layout. Closing the workspace also attempts to restore it. Monitoring continues until you quit via the menu bar or ⌘Q.

![The strip used to drag Harness Desk into Accessibility settings](docs/accessibility-guide.png)

The windows still belong to their original apps and appear in the Dock and ⌘Tab. Other windows of the selected app may remain visible. Full screen, separate Spaces, minimum window sizes and floating panels can affect alignment. Move the windows to one Space and try **重新对齐**. A forced quit loses the saved layout.

## What the red dot means

Harness Desk checks local activity about every 2.5 seconds. A dot marks a turn that appears to have ended. You still need to check the result. The first scan sets a baseline. Each session counts once until you open its app or mark it read. The Dock shows the total and the menu bar shows a dot. Unread counts reset on quit.

| App | What triggers an alert |
| --- | --- |
| ChatGPT / Codex | A top-level Codex Desktop turn completes. Subagents, aborted turns and regular ChatGPT chats are excluded. |
| Claude | A Claude desktop Code session records a completed turn and a reply. Regular chats, Cowork and standalone CLI sessions are outside this scope. |
| DeepSeek Harness | A turn ends with a response and no open question. |
| Antigravity | The main session and its subtasks return to idle. **已回到空闲** can also appear after an error or while input is needed. |
| Orbit, magpie and other apps | Window switching only. Orbit keeps its narrow window and Chrome stays independent. |

The app relies on local client formats, which can change. Short transitions, log rotation and stale records can cause missed or inaccurate alerts. If you see **状态暂不可用**, window switching still works.

## Privacy and development

The app runs locally without telemetry. Some files parsed in memory can contain prompts, responses and paths. Read [what the app accesses](PRIVACY.md) before using it.

[HarnessCore](Sources/HarnessCore) reads local signals and tracks unread sessions. [HarnessDesk](Sources/HarnessDesk) contains the AppKit and SwiftUI workspace. Use synthetic fixtures for bug reports and tests. Please keep chat logs, databases and credentials private.

See the [maintainer guide](docs/RELEASING.md) for signing, notarization and manual checks. The [MIT license](LICENSE) covers this project. Harness Desk is independent of the apps it manages.
