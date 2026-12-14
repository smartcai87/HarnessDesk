# Privacy · 隐私说明

Harness Desk runs locally. It has no telemetry, account service or network client. The default mode leaves client settings unchanged. Those apps keep their own network connections and privacy settings.

Harness Desk 在本机运行，无账号服务、联网请求或遥测，默认不修改客户端配置。其他应用仍自行联网，沿用各自的隐私设置。

## Windows · 窗口

The app looks up installed apps, their icons and running processes. It uses macOS Accessibility to inspect window titles, states and bounds and to move, resize and raise selected windows. It can also open, activate or hide apps through macOS. While the permission guide is open, it finds System Settings using on-screen window metadata. No screenshots or screen recording are needed.

应用会查找已安装应用、图标和运行进程。它通过辅助功能读取窗口标题、状态与位置，移动、缩放和置前窗口，也通过 macOS 打开、激活或隐藏应用。授权浮条只在显示期间用屏幕上的窗口信息定位系统设置，无需截屏或录屏。

## Activity · 状态监测

While running, Harness Desk checks the supported clients in your sidebar about every 2.5 seconds, including when the workspace is closed or minimized. A first run may add installed clients automatically. Reading local session files is independent of Accessibility permission.

首次运行会按安装情况自动添加客户端。应用运行期间约每 2.5 秒检查一次列表中已适配的客户端。关闭或最小化主窗口后仍然检查。取消辅助功能授权不会停止读取本地会话文件。

Harness Desk checks the frontmost app's bundle identifier to mute its alerts. It keeps monitoring sessions while the app is in front and does not save a history of app switches.

工作台通过 macOS 前台应用的标识判断哪些提醒需要静默。应用在前台时仍会检查会话状态，不保存应用切换历史。

| Client | Local input / 本机路径 | Signal / 读取内容 |
| --- | --- | --- |
| Codex Desktop | `~/.codex/state_5.sqlite` and `~/.codex/sessions/**/*.jsonl` | Recent top-level thread index and up to the final 512 KiB of each changed log. 近期主会话索引及变化日志末尾最多 512 KiB 的回合事件。 |
| Claude desktop Code | `~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json` | Completed turns, reply marker, timestamp and interruption state. 回合数、回答标记、时间和中断状态。 |
| DeepSeek Harness | `~/.dsh/storages/session_projcache/sessions/*.json` | Turn state, pending questions and whether a reply exists. 回合状态、待回答的问题和回答是否存在。 |
| Antigravity | `~/.gemini/antigravity/conversation_summaries.db` | Top-level session identifiers, times, activity and termination flags. 主会话标识、时间、运行和终止标记。 |

SQLite databases are opened read-only. The JSON readers parse changed files up to 12 MiB each. Logs and JSON may include prompts, generated code, responses, project paths and other sensitive content in memory. The app keeps identifiers, file metadata and status in memory to recognize new events. It does not save a separate conversation history or upload these files.

SQLite 数据库以只读方式打开。两个 JSON 读取器会在内存中解析变化的文件，每个文件上限 12 MiB。日志及 JSON 可能含有提示词、生成的代码、回答、项目路径或其他敏感内容。应用在内存中保留标识、文件信息和状态用于判断新事件，不另存聊天记录，不上传这些文件。

## Request detection · 请求识别

With Accessibility permission the workspace also inspects button titles and descriptions in supported client windows for recognizable permission prompts, questions and running indicators. It never presses those controls. It does not use screen capture or read conversation text through this detector.

获得辅助功能权限后，工作台还会读取受支持应用窗口中的按钮标题与描述，以识别权限提示、问题和运行状态。不会操作这些按钮，检测时不截屏，不通过此检测器读取聊天正文。

If you confirm **增强提醒**, Harness Desk merges command hooks into `~/.codex/hooks.json` or `~/.claude/settings.json`. Existing settings are backed up in the same directory under a hidden `.pre-harnessdesk-` suffix. Backups can contain private configuration. Keep them private. Configuration applies to all sessions that load it, including CLI sessions. The hook calls the local app executable. Input can contain prompts, commands and tool results. The helper only sends event state and hashed identifiers for matching sessions and tool calls through a local message port. It sends no decision back. No event file is written.

仅在确认「增强提醒」后，应用才会合并修改对应的 `~/.codex/hooks.json` 或 `~/.claude/settings.json`。已有文件会在原目录生成名称包含 `.pre-harnessdesk-` 的隐藏备份。备份可能含私人配置，请勿分享。配置会影响加载它的全部会话，包括命令行会话。客户端会调用本机应用程序，输入可能包含提示词、命令或工具结果。辅助进程只通过本机消息端口传递状态和用于匹配的会话、工具标识摘要，不保存事件文件，也不返回审批决定。

Quit the workspace to stop listening. Configured hooks can still launch the helper, which exits if there is no listener. Use the same menu to remove the hooks before uninstalling. Removing an app from the sidebar does not edit its settings.

退出工作台会停止接收事件。已配置的命令仍可能启动辅助进程，找不到接收端时会立即退出。请在卸载前通过同一菜单移除增强提醒。从侧栏移除应用不会改动它的配置。

## Retention and controls · 存储和控制

- macOS preferences store the managed app paths, order and workspace frame. Unread items and layout restoration data are held in memory until the app quits.
- Use **管理** to remove an app from future checks. Quit Harness Desk to stop all checks. You can revoke window access in System Settings → Privacy & Security → Accessibility.
- macOS 偏好设置会保存应用路径、排序和工作台窗口位置与尺寸。退出时清空内存中的未读状态和窗口还原记录。
- 从「管理」中移除应用即可停止后续检查。正常退出 Harness Desk 可停止所有检查。在「系统设置 → 隐私与安全性 → 辅助功能」中可撤回窗口控制权限。

For implementation details see [Reader.swift](Sources/HarnessCore/Reader.swift), [Desk.swift](Sources/HarnessDesk/Desk.swift) and [WindowManager.swift](Sources/HarnessDesk/WindowManager.swift). The optional release scripts contact Apple for signing timestamps and notarization. These are separate maintainer operations.

维护者主动运行的正式签名和公证脚本会联系 Apple 获取安全时间戳或提交签名包。日常运行应用时不会调用这些脚本。
