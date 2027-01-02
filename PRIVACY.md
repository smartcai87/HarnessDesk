# Privacy · 隐私说明

Harness Desk runs locally. It has no telemetry or account service. The default mode leaves client settings unchanged. Those apps keep their own network connections and privacy settings. One optional feature of Harness Desk sends text off this Mac: the brain, which is off by default. It starts your own Codex command line, and that program talks to OpenAI. If you also let a decision model pick the apps, which is off by default too, Harness Desk itself connects to Google under your own API key. It opens no other connection. The Brain section below says what is sent to each. A task you hand to ChatGPT / Codex by link is also recorded in that app's usage statistics, even if you never send it, and OpenAI may receive those. See Handing a task over. Another optional feature, the waiting list, can read what each client wrote about its last turn and can allow permission requests that fit rules you wrote. It is off by default too, and has a section of its own below.

Harness Desk 在本机运行，无账号服务或遥测，默认不修改客户端配置。其他应用仍自行联网，沿用各自的隐私设置。Harness Desk 只有一项可选功能会把文字发到本机之外：「大脑」，默认关闭。它启动你自己的 Codex 命令行，由那个程序与 OpenAI 通信。如果你再让决策模型来挑应用（同样默认关闭），Harness Desk 会自己用你的 API 密钥连接 Google。除此之外它不建立任何连接。各发了什么见下文「大脑」一节。另外，用链接交给 ChatGPT / Codex 的任务，即使你没有发送，也会记进那个应用的使用统计，OpenAI 可能会收到，见下文「派活」一节。可选功能「待处理」会读取各客户端对刚结束那一轮写下的话，还可以放行符合你所写规则的授权请求。它同样默认关闭，下文有单独的一节。

## Windows · 窗口

The app looks up installed apps, their icons and running processes. It opens or activates the app you choose through macOS and unhides it if needed. It never moves, resizes or hides windows, and it quits an app only as the Butler section below describes. With Accessibility permission it reads which windows an app has and whether they are minimized, and brings back a minimized window when the app has nothing else on screen. Window titles are read only when you open **选择窗口…**, to raise the window you pick. While the permission guide is open, it finds System Settings using on-screen window metadata. No screenshots or screen recording are needed.

应用会查找已安装应用、图标和运行进程，通过 macOS 打开或激活你选中的应用，必要时取消它的隐藏。它不移动、不缩放窗口，也不隐藏任何应用，只在下文「管家」一节说明的情况下退出应用。获得辅助功能权限后，它会读取应用有哪些窗口、是否最小化，并在应用没有其他可见窗口时恢复一扇最小化的窗口。只有在你打开「选择窗口…」时才读取窗口标题，用来把选中的那一扇置前。辅助功能授权的提示只在显示期间用屏幕上的窗口信息定位系统设置，无需截屏或录屏。

## Handing a task over · 派活

The line at the top of the list takes a task and the app you pick for it. Harness Desk brings that app forward and hands the task over in one of two ways. Codex, Claude Code and Antigravity are opened through their own link (`codex://threads/new`, `claude://code/new`, `antigravity://open`) with the task as a parameter, which starts a new session with the task typed into its composer. Any other app gets the task on the clipboard, replacing what was there, for you to paste. A task longer than 4,000 characters goes by clipboard to these three as well. Harness Desk never sends the task and never presses Return or a button in another app. Sending and approving stay with you. The one exception is a permission request that fits a rule you wrote yourself, which the client's own hook may then allow, as the Waiting list section describes. That is off by default. What a link does is up to its app: the behavior above was checked on 2026-12-20 with ChatGPT 26.1215, Claude 19.39161 and Antigravity 2.42, and a later version could treat its link differently.

The ChatGPT app, which Codex is part of, records the links it is opened with in its own usage statistics. The task is in the link, so it is recorded as soon as the app opens the link, whether or not you send it. Whether OpenAI receives these statistics depends on that app's analytics setting. This was read from the code of ChatGPT 26.1218.51550 on 2026-12-25, and its traffic was not looked at. Whether Claude and Antigravity record links has not been looked into. A task that goes by clipboard is in no link and is not recorded this way.

Harness Desk gives the task only to the app you picked. From then on that app handles it under its own settings, and may keep the unsent draft. Harness Desk holds what you are typing, and the last task handed over for up to ten minutes so that you can copy it again. Both are in memory only and are gone when it quits. With usage history on, a hand-over adds one `dispatch` line with the time and the app. If you took up a proposal of the brain's, the line also names the app the brain had picked. The task is not in that line.

列表顶部的输入行接收一条任务和你选的应用。Harness Desk 把这个应用切到前面，并用两种方式之一把任务交过去。Codex、Claude Code 和 Antigravity 通过它们自己的链接打开（`codex://threads/new`、`claude://code/new`、`antigravity://open`），任务作为参数带过去，应用会新建一个会话并把任务填进输入框。其他应用则是把任务放到剪贴板，替换原有内容，由你粘贴。超过 4000 字的任务，对这三个应用也走剪贴板。Harness Desk 不发送任务，不在其他应用里按回车或点按钮。发送和批准都由你来做。唯一的例外是符合你自己所写规则的授权请求，它可以由客户端自己的钩子放行，见下文「待处理」一节，默认关闭。链接打开后做什么由各应用决定：以上行为于 2026-12-20 在 ChatGPT 26.1215、Claude 19.39161 和 Antigravity 2.42 上核对过，之后的版本可能有不同的处理。

ChatGPT（Codex 就在这个应用里）会把打开它的链接记进自己的使用统计。任务就写在链接里，所以链接一打开，任务文字就被记下了，不管你有没有发送。OpenAI 会不会收到这些统计，取决于 ChatGPT 的统计设置。这是 2026-12-25 从 ChatGPT 26.1218.51550 的程序代码里读到的，没有查看它实际的网络流量。Claude 和 Antigravity 会不会记下链接，还没有查过。复制到剪贴板的任务不经过链接，不会这样被记下。

Harness Desk 只把任务交给你选的那个应用。之后由该应用按它自己的设置处理，没发出的草稿也可能被它保存。Harness Desk 在内存里保留正在输入的内容，以及最近派出的一条任务，后者最多保留十分钟，方便再次复制。两者都不写入磁盘，退出即清空。开启使用记录后，每次派活会增加一行 `dispatch`，只有时间和应用；如果是采纳大脑的提议，还有大脑原来选的应用。不含任务内容。

## Activity · 状态监测

While running, Harness Desk checks the supported clients in your list about every 2.5 seconds, including while the list is closed or the ball is hidden. A first run may add installed clients automatically. Reading local session files is independent of Accessibility permission.

首次运行会按安装情况自动添加客户端。应用运行期间约每 2.5 秒检查一次列表中已适配的客户端。列表收起或悬浮球隐藏时仍然检查。取消辅助功能授权不会停止读取本地会话文件。

Harness Desk checks the frontmost app's bundle identifier to mute its alerts. It keeps monitoring sessions while the app is in front. It saves no history of app switches unless you turn on usage history, described below.

Harness Desk 通过 macOS 前台应用的标识判断哪些提醒需要静默。应用在前台时仍会检查会话状态。除非你开启了下文的「使用记录」，否则不保存应用切换历史。

| Client | Local input / 本机路径 | Signal / 读取内容 |
| --- | --- | --- |
| Codex Desktop | `~/.codex/state_5.sqlite` and `~/.codex/sessions/**/*.jsonl` | Recent top-level thread index and up to the final 512 KiB of each changed log: turn events, and who reviews the turn's permission requests (`approvals_reviewer`). While a request reported by **增强提醒** is open, also which tool calls have their result, by call identifier. If that setting lies further back, up to the final 8 MiB are searched for it once per session. 近期主会话索引及变化日志末尾最多 512 KiB 的回合事件，以及这一轮的授权请求由谁审核（`approvals_reviewer`）。「增强提醒」报来的请求还没有结果时，另外按编号核对哪些工具调用已有结果。这项设置若在更前面，每个会话会往前找一次，最多 8 MiB。 |
| Claude desktop Code | `~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json` | Completed turns, reply marker, timestamp and interruption state. 回合数、回答标记、时间和中断状态。 |
| DeepSeek Harness | `~/.dsh/storages/session_projcache/sessions/*.json` | Turn state, pending questions and whether a reply exists. 回合状态、待回答的问题和回答是否存在。 |
| Antigravity | `~/.gemini/antigravity/conversation_summaries.db` | Top-level session identifiers, times, activity and termination flags. 主会话标识、时间、运行和终止标记。 |

SQLite databases are opened read-only. The JSON readers parse changed files up to 12 MiB each. Logs and JSON may include prompts, generated code, responses, project paths and other sensitive content in memory. The app keeps identifiers, file metadata and status in memory to recognize new events. It does not save a separate conversation history or upload these files. With usage history on, session identifiers and the times of turn changes are also written to the file described below. Nothing else from these files is stored.

SQLite 数据库以只读方式打开。两个 JSON 读取器会在内存中解析变化的文件，每个文件上限 12 MiB。日志及 JSON 可能含有提示词、生成的代码、回答、项目路径或其他敏感内容。应用在内存中保留标识、文件信息和状态用于判断新事件，不另存聊天记录，不上传这些文件。开启使用记录后，会话标识和回合变化的时间也会写入下文所说的文件，这些文件里的其他内容不会被保存。

## Request detection · 请求识别

With Accessibility permission Harness Desk also inspects button titles and descriptions in supported client windows for recognizable permission prompts, questions and running indicators. It never presses those controls. It does not use screen capture or read conversation text through this detector. Since macOS 27.3 you can limit Harness Desk to the apps you choose. Those in your list are all it needs.

获得辅助功能权限后，Harness Desk 还会读取受支持应用窗口中的按钮标题与描述，以识别权限提示、问题和运行状态。不会操作这些按钮，检测时不截屏，不通过此检测器读取聊天正文。从 macOS 27.3 起，可以只允许 Harness Desk 访问你选中的应用，它只用得到你列表里的那些。

If you confirm **增强提醒**, Harness Desk merges command hooks into `~/.codex/hooks.json` or `~/.claude/settings.json`. Existing settings are backed up in the same directory under a hidden `.pre-harnessdesk-` suffix. Backups can contain private configuration. Keep them private. Configuration applies to all sessions that load it, including CLI sessions. The hook calls the local app executable. Input can contain prompts, commands and tool results. By default the helper only sends event state and hashed identifiers for matching sessions and tool calls through a local message port, and sends no decision back. Two optional features change that, both described in the Waiting list section: passing on what a permission request is about, and allowing a request that fits a rule you wrote. The helper never writes a file. With usage history on, the app records the turn changes it learns this way, as described below.

仅在确认「增强提醒」后，应用才会合并修改对应的 `~/.codex/hooks.json` 或 `~/.claude/settings.json`。已有文件会在原目录生成名称包含 `.pre-harnessdesk-` 的隐藏备份。备份可能含私人配置，请勿分享。配置会影响加载它的全部会话，包括命令行会话。客户端会调用本机应用程序，输入可能包含提示词、命令或工具结果。辅助进程默认只通过本机消息端口传递状态和用于匹配的会话、工具标识摘要，不返回审批决定。下文「待处理」一节的两项可选功能会改变这一点：把授权请求的内容交给 App 显示，以及放行符合你所写规则的请求。辅助进程自己任何时候都不写文件。开启使用记录后，应用会把由此得知的回合变化记入下文所说的文件。

Quit Harness Desk to stop listening. Configured hooks can still launch the helper, which exits if there is no listener. Use the same menu to remove the hooks before uninstalling. Removing an app from the list does not edit its settings.

退出 Harness Desk 会停止接收事件。已配置的命令仍可能启动辅助进程，找不到接收端时会立即退出。请在卸载前通过同一菜单移除增强提醒。从列表移除应用不会改动它的配置。

## Usage history · 使用记录

Usage history is off by default. Right-click the ball or the menu bar icon and choose **使用记录…** to read what it keeps and to turn it on. While it is on, Harness Desk adds one line per event to a SQLite file on this Mac.

使用记录默认关闭。右键悬浮球或菜单栏图标，选「使用记录…」，弹窗会先说明记录范围，确认后才开始。开启期间，Harness Desk 把每个事件作为一行写入本机的一个 SQLite 文件。

| Kind / 类型 | Written when / 何时写入 |
| --- | --- |
| `record.start` `record.stop` | History is switched on or off, or Harness Desk starts or quits with it on. 记录被开启或关闭，或应用在开启状态下启动、退出。 |
| `app.open` `app.quit` | A listed app is found running, or no longer. 列表里的应用开始运行，或不再运行。 |
| `app.retire` | The butler asks an app to quit after a rest, as described below. The app can still refuse, and then no `app.quit` follows. 管家在应用闲置后请它退出，见下文。应用可以不接受，那样就不会有后面的 `app.quit`。 |
| `app.add` `app.remove` | An app joins or leaves the list. 应用被加入或移出列表。 |
| `focus` | A listed app comes to the front. When any other app does, the line names no app. 列表里的应用来到前台。换成其他应用时，这一行不写应用。 |
| `switch` | You pick an app in Harness Desk, or open a waiting session from it. The line names the session if the app was given a link to it. 你在 Harness Desk 里点选了应用，或者打开了在等你的会话。交给应用的是某个会话的链接时，这一行会写那个会话的编号。 |
| `dispatch` | You hand a task to an app from Harness Desk, typed by you or proposed by the brain. When you take up a proposal, the line also names the app the brain had picked, which is another one if you chose differently. When the card asked you from the start which app it was to be, there is no such app to name. The task is not written. 你在 Harness Desk 里把任务交给了应用，任务可以是你写的，也可以是大脑提议的。采纳提议时，这一行还写大脑原来选的应用，如果你改交给了别的应用，两者就不同。卡片一开始就问你「交给谁？」的，没有原来选的应用可写。任务内容不写入。 |
| `brain.ask` | You say something to the brain. What you said is not written, and the line names no app. 你对大脑说了一句话。说了什么不写入，这一行不写应用。 |
| `brain.pick` `brain.drop` | The brain proposes a task for an app, or you turn a proposal down. The line names the app, not the task. A card that asks you from the start which app it is to be leaves neither line. 大脑提议把任务交给某个应用，或者你没有采纳某个提议。这一行写应用，不写任务。一开始就问你「交给谁？」的卡片，两种行都不留。 |
| `brain.look` | The brain asks for the seven-day sums. 大脑查了一次近 7 天的汇总。 |
| `read` | You mark results as read: all of an app's, or one session's from the waiting list. 你把结果标为已读：某个应用的全部，或待处理清单里的某一条。 |
| `result.auto` | A result is filed without you because its client called the turn finished, as the Waiting list section describes. 一个结果因为客户端自己说已经完成而被自动收起，见下文「待处理」。 |
| `ask.auto` | A rule of yours allowed a permission request. The command or file is not written here. 你写的规则放行了一个授权请求。命令或文件不写在这里。 |
| `brain.pending` | The brain read the waiting list. 大脑读了一次待处理清单。 |
| `screen.off` `screen.on` | The displays sleep or wake. 显示器休眠或唤醒。 |
| `turn.start` `turn.end` `turn.stop` | A session of a supported client starts working, finishes with a reply, or stops without one. 已适配客户端的会话开始处理、给出回答后结束，或没有回答就停下。 |
| `ask.approval` `ask.question` `ask.answered` | A session stops for permission or with a question, and that request is answered or goes away. 会话停下来等授权或等回答，以及这个请求得到回应或消失。 |

Each line holds the time, the kind and the app's bundle identifier. A `dispatch` that takes up a proposal adds the bundle identifier of the app the brain had picked. The `turn.*` and `ask.approval` `ask.question` `ask.answered` rows, `result.auto`, a `read` of a single result and a `switch` that came with a link to a session add the client's own identifier for the session, which can be matched with the client's files on this Mac. Only sessions the status checks already follow are recorded. The history never holds prompts, replies, commands, the tasks you hand over, what you and the brain say, window titles, project paths or the names of apps outside your list.

每行只有时间、类型、应用标识。采纳大脑提议的 `dispatch` 还带大脑原来选的应用的标识。`turn.*`、`ask.approval` `ask.question` `ask.answered`、`result.auto`、只针对一条结果的 `read`，以及把会话链接交给了应用的 `switch`，还带客户端自己的会话编号。这个编号可以和本机上客户端自己的文件对应起来。只记录状态监测已经在跟踪的会话。记录里不会出现提示词、回答、命令、你派出的任务、你和大脑的对话、窗口标题、项目路径，也不会出现列表外应用的名字。

The file is `~/Library/Application Support/dev.smart.HarnessDesk/usage.sqlite`. A local build uses `dev.smart.HarnessDesk.local` in that path. Only your account can read it. It is not encrypted and is never uploaded. Backups of your home folder include it. Lines older than 180 days are deleted at launch and once a day, also while recording is off, and the file holds at most 500,000 lines. In the same dialog, **关闭记录** stops new lines and keeps the file, and **清空记录…** deletes it.

文件在 `~/Library/Application Support/dev.smart.HarnessDesk/usage.sqlite`，本地构建版的路径里是 `dev.smart.HarnessDesk.local`。只有你的账户可读，不加密，不上传。对个人文件夹做的备份会包含它。超过 180 天的行在启动时和之后每天删除一次，关闭记录时也照常执行，文件最多保留 50 万行。在同一个弹窗里，「关闭记录」停止写入并保留文件，「清空记录…」删除文件。

## Butler · 管家

The butler is off by default. Right-click the ball or the menu bar icon and choose **管家…** to open its window and switch it on. Until then nothing in this section is read, counted or shown, except the sums of the last seven days, which need only the usage history. While it is on, about every 20 seconds Harness Desk reads the following, all on this Mac.

- **Limits.** For Codex it asks `~/.codex/state_5.sqlite` for the six sessions used last, terminal sessions included, and reads up to the final 512 KiB of each changed log under `~/.codex/sessions/`. From those it keeps the last `rate_limits` entry: the share used, the length of each window, when it resets and the plan name. Until Codex has been used on this Mac, there is nothing to show, and the figures are as old as the last use. No other client writes its limits to disk, so Harness Desk shows none for Claude, DeepSeek Harness or Antigravity. It reads no credentials and asks no service.
- **Memory.** The process list of this Mac, with each process's parent, and the memory footprint of the listed open apps and the processes they started.
- **Rest.** How long each listed open app has not been in front. For the supported clients a turn under way, a request waiting for you or a result you have not read also ends the rest. A Claude turn under way usually cannot be seen, so Claude can count as resting while it works, and its row only says how long it has not been in front. For apps without status support that time is all Harness Desk knows. Time while the Mac sleeps is not counted.

These figures are held in memory only. They are no longer shown once the butler is switched off, and are gone when Harness Desk quits. Reminders appear beside the ball and under the task row. A limit is mentioned at 80% and 95%, when the current pace would use it up well before it resets, and when a long window is about to reset with more than half unused.

**Quitting an app.** The butler quits an app only if you ticked **闲置超过 N 小时后自动退出** for that app in its window. The box is offered only for Codex, DeepSeek Harness and Antigravity, where a turn under way can be seen. When such an app has rested for the chosen time, a notice stays beside the ball for five minutes with a **先不退** button. If the app is still resting after that and is not in front, Harness Desk asks macOS to quit it, the same request the app's own Quit command makes. It never force-quits. The app can refuse or ask you about unsaved work. Quitting also ends what Harness Desk cannot see in that app, such as scheduled tasks, automations and remote control. **退出此应用** in an app's menu and **退出** in the window send the same request at once.

**The last seven days** in the window are sums over the usage history above, worked out when the window opens. They are not stored. After you switch the history off, what was kept before is still summed up. With no history from those days, that part stays empty.

管家默认关闭。右键悬浮球或菜单栏图标，选「管家…」打开它的窗口，在那里开启。开启之前，除了只需要使用记录的「近 7 天」汇总，本节说的内容都不会被读取、统计或显示。开启期间，Harness Desk 约每 20 秒在本机读取以下内容。

- **额度。** 对 Codex，它向 `~/.codex/state_5.sqlite` 查询最近用过的 6 个会话（包括终端里的会话），再读取 `~/.codex/sessions/` 下有变化的日志末尾最多 512 KiB，只取其中最后一条 `rate_limits`：已用比例、每个窗口的长度、重置时间和套餐名。Codex 在这台 Mac 上用过一次之后才有数字，数字的新旧取决于上次使用的时间。其他客户端不把额度写在本机，所以 Claude、DeepSeek Harness 和 Antigravity 没有额度显示。Harness Desk 不读取任何凭据，也不向任何服务查询。
- **内存。** 本机的进程列表（含每个进程的父进程），以及列表里已打开的应用和它们启动的进程所占的内存。
- **闲置时长。** 列表里每个已打开的应用有多久没到前台。对已适配的客户端，进行中的回合、等你处理的请求和还没看的结果也会让闲置重新计时。Claude 进行中的回合通常看不到，所以它在干活时也可能被算作闲置，它的行只写多久没到前台。对未接入状态的应用，Harness Desk 只知道它离开前台多久了。Mac 睡眠的时间不计入。

这些数字只在内存里。管家关闭后不再显示，Harness Desk 退出后就没有了。提醒出现在悬浮球旁和输入行下方。额度会在这几种情况被提到：用到 80% 和 95%，照当前速度会在重置前早早用完，以及较长的窗口快要重置而还有一半以上没用。

**退出应用。** 只有你在管家窗口里为某个应用勾选了「闲置超过 N 小时后自动退出」，管家才会退出它。这个选项只提供给 Codex、DeepSeek Harness 和 Antigravity，因为它们的进行中回合看得到。这样的应用闲置满所选时长后，悬浮球旁会出现一条提示，停留五分钟，上面有「先不退」。五分钟后应用仍在闲置且不在前台，Harness Desk 才通过 macOS 请它退出，和应用自己的「退出」命令是同一个请求，不会强制结束。应用可以拒绝，或者就未保存的内容向你提问。退出也会停掉 Harness Desk 看不到的东西，比如应用里的定时任务、自动化和远程控制。应用右键菜单里的「退出此应用」和窗口里的「退出」发出的是同一个请求，立即执行。

窗口里的**近 7 天**是对上文使用记录的汇总，在窗口打开时计算，不另外保存。关闭使用记录后，之前记下的部分仍会汇总。那几天没有记录的话，这一栏是空的。

## Waiting list · 待处理

The waiting list is off by default. Right-click the ball or the menu bar icon and choose **待处理…** to open its window and switch it on. Until then nothing in this section is read, kept, passed on or answered. Three more switches sit under it, each off until you turn it on: filing finished results, rules that allow permission requests, and letting the brain read the list.

**What it reads.** With the list on, the status checks above also take in a few words about each session that waits for you, from the same files:

| Client | Also read / 另外读取 |
| --- | --- |
| Claude desktop Code | `title`, the last part of `cwd`, and from `postTurnSummary` the client's own verdict on the turn just ended (`completed`, `review_ready` or `blocked`), its one-line summary and what it says it needs from you. A summary of an earlier reply is not used. 会话名、所在文件夹名，以及客户端对刚结束那一轮写下的结论、一句小结和需要你做的事；针对更早回复的小结不用。 |
| Codex Desktop | The thread's `title`, the last part of its `cwd`, and of the last finished turn the opening of its final reply, whether that reply ends on a question mark, and how long the turn ran. 会话名、所在文件夹名，以及最后一轮的最终回复的开头、这条回复是否以问号结尾、这一轮用了多久。 |
| DeepSeek Harness | `title`, the last part of `workingDirectory`, and the opening of the last answer as the client's own outline holds it. 会话名、所在文件夹名和客户端大纲里最后一条回答的开头。 |
| Antigravity | The conversation's title. 会话名。 |

Session names are cut to 60 characters, summaries to 240 and what is needed to 200. Of a folder path only the last part is kept. All of it is held in memory and shown in the list, in the window and in notes beside the ball. It is gone when the list is switched off or Harness Desk quits, and none of it is written to disk. Harness Desk does not judge a result itself: a result counts as finished only when its client wrote so. None of this reaches a model unless you let the brain read the list, as described at the end of this section.

**Filing.** If you tick **应用自己说已经完成、没有要你做的，直接标为已读**, a result is taken off the unread count when its client wrote that the turn is completed and named nothing it needs from you. Only Claude Code writes such a verdict. The last 30 are kept in memory until the list is switched off or Harness Desk quits, and the window shows the latest eight.

**Opening a session.** **去处理**, an item under the task line and a note beside the ball about a waiting session bring that session's app forward. If Harness Desk knows which session it is, Codex and Claude are handed a link as well, `codex://threads/…` or `claude://claude.ai/epitaxy/local_…`. It holds the client's own identifier for the session and nothing else: no session name, no text and no path. It goes to that app on this Mac. The ChatGPT app records it in its usage statistics, as described under Handing a task over. The app then does what it does when you click the session there. It may have to load the session first. Loading can run hooks you set for the start of a session, and Codex may go on with what was left there, such as a message you had queued. Harness Desk itself sends and answers nothing. DeepSeek Harness and Antigravity have no such link and are only brought forward. Each link was tried once on 2026-12-25, with ChatGPT 26.1218.51550 and Claude 20.3155.1 already open. The one for Claude is undocumented, and a later version may not know it.

**What a permission request is about.** This needs **增强提醒** for that client, described under Request detection. While the list is on, the hook helper also passes on, for each permission request: the tool's name, the command line or the file path (for other tools the address, search or prompt they were given), cut to 1,000 characters, the folder the session works in and the hashed session identifier. It goes to the running app over the same local message port. The app keeps it in memory while that session waits for the permission, and for 45 seconds after it arrives, shows it in the list and then forgets it. A request that Codex reviews itself is shown only if it is still open after 40 seconds. It holds at most the latest request of 64 sessions per client. A tool that puts a question to you is not passed on. So that the helper knows the list is on, Harness Desk writes the file `rules.json` described next.

**Rules that allow a request.** Off by default, and put in force only through a dialog that says what it means. You make a rule from a request that is waiting. It also answers requests from that client's terminal sessions in the same folder, which the list does not show. It holds the client, the tool, the folder that session worked in, and one of three things: the whole command line; the first two words of a plain command, for a fixed list of commands that build, test, check or format, and `git add`; or nothing more, which means any use of that tool, whatever address or parameters it is given. For a file that last kind holds only inside the folder, and never for one that sets how a tool behaves: a file or folder whose name begins with a dot, such as `.git`, `.claude` or `.env`, a few others such as `bunfig.toml`, and the `Library` in your home folder apart from the cloud drives in it. The worktrees Claude Code keeps in `.claude/worktrees/` count as ordinary folders. Rules are kept in `~/Library/Application Support/dev.smart.HarnessDesk/rules.json` (`dev.smart.HarnessDesk.local` for a local build), which only your account can read or write. That file therefore holds the command lines and folder paths you chose to put in it. Deleting a rule in the window removes it from the file, and with the list off and no rules left the file is removed.

When a client asks its hook about a permission request, the helper reads that file and checks the request against the rules. If one fits, it asks the running app, which checks again against its own copy and writes the request down. Only then does the helper print the client's documented reply that allows this one request, unchanged. In every other case it prints nothing and the client asks you as usual: Harness Desk not running or not answering within a second, the list or the rules switched off, no rule fitting, a request that was cut, a command or a file request with a parameter Harness Desk does not know, a session in plan mode, a question, a plan to approve, a request for wider permissions, or a record that cannot be written. An allowed command runs at once, including project code the agent has just changed. Codex mostly asks when a command wants to run outside its sandbox, and allowing it agrees to that. A rule on the first two words of a command says nothing about what that program does with the rest of its arguments.

Each request a rule allowed is added to `handled.jsonl` in the same folder: the time, the client, the tool, the command line or the file path (for other tools the address, search or prompt they were given), the folder and the rule. Only your account can read it. The last 300 entries are kept for 90 days, older ones are taken out of the file at launch and once a day, and **清空** in the window deletes the file. With usage history on, an `ask.auto` line is added, without the command.

This rests on the hooks documentation of Claude Code and Codex as read on 2026-12-21. **It has not been tried against either client.** That documentation says for Claude Code that a hook cannot allow what one of the client's own deny rules refuses. It also says that where a host program answers permission requests itself, the hook runs alongside it and whichever decides first applies. The Claude desktop app is presumably such a host, so its own dialog may show for a moment; how it behaves there is part of what has not been tried. The hook command that **增强提醒** installs is the same with or without these features. A client that already trusted it, which Codex's documentation says it remembers by a hash of the hook's definition, is therefore not asked again when you switch them on here.

**The brain.** With the brain on, **允许大脑读这份清单** adds a third tool, `desk_pending`. When the model calls it, Harness Desk returns up to twelve lines of the list: the app, the state, how long it has waited, the session name, the folder name, and the summary or the command line as the list shows it. That text goes to OpenAI with the request. It was written by other programs, so the model is told to treat it as material and not as instructions. Every task it writes once it has read the list, in that answer or later in the same conversation, waits for your click, whatever **选好后直接交过去** says. The tool only reads. The brain cannot approve, answer or mark anything.

待处理默认关闭。右键悬浮球或菜单栏图标，选「待处理…」打开它的窗口，在那里开启。开启之前，本节说的内容都不会被读取、保存、传递或放行。它下面还有三个开关，各自默认关闭：自动收起已完成的结果，用规则放行授权请求，允许大脑读这份清单。

**读了什么。** 清单开启后，上文的状态监测会从同一批文件里多读几句话，用来说明每个在等你的会话，见上表右列。会话名最多保留 60 字，小结 240 字，需要你做的事 200 字，文件夹路径只保留最后一段。这些都只在内存里，显示在列表、窗口和悬浮球旁的提醒中，关闭清单或退出 Harness Desk 后就没有了，不写入磁盘。Harness Desk 不自己判断结果：只有客户端自己写了「已完成」，这个结果才算完成。除非你像本节末尾说的那样允许大脑读清单，否则这些文字不会交给任何模型。

**自动收起。** 勾选「应用自己说已经完成、没有要你做的，直接标为已读」后，如果客户端写明这一轮已完成，并且没有写需要你做什么，这个结果就不再计入未读。目前只有 Claude Code 会写这样的结论。最近收起的 30 条留在内存里，直到关闭清单或 Harness Desk 退出，窗口里显示其中最新的 8 条。

**打开会话。** 「去处理」、输入行下方的条目，以及悬浮球旁关于某个会话的提醒，点了都会把那个会话所在的应用切到前面。如果知道是哪个会话，Codex 和 Claude 还会收到一条链接，形式是 `codex://threads/…` 或 `claude://claude.ai/epitaxy/local_…`。链接里只有客户端自己的会话编号，没有会话名、文字或路径。它只交给这台 Mac 上的那个应用。ChatGPT 会把它记进自己的使用统计，见上文「派活」一节。之后应用做的事，和你在应用里点开这个会话时一样。如果这个会话当时还没有加载，应用要先加载它。加载时可能会运行你为会话开始设的钩子，Codex 还可能接着做里面没做完的事，比如发出你排队的消息。Harness Desk 自己不发送，也不回答。DeepSeek Harness 和 Antigravity 没有这样的链接，只会被切到前面。两种链接都在 2026-12-25 各试过一次，版本是 ChatGPT 26.1218.51550 和 Claude 20.3155.1，当时应用都开着。Claude 的这种链接没有文档，以后的版本可能不认。

**授权请求的内容。** 这需要先为那个客户端开启「请求识别」一节说的「增强提醒」。清单开启期间，辅助进程对每个授权请求还会多传这几项：工具名，命令行或文件路径（其他工具则是它拿到的网址、搜索词或提示词），最多 1000 字，会话所在的文件夹，以及会话标识的摘要。它们经同一个本机消息端口交给正在运行的 App。App 在这个会话等授权期间、以及收到后的 45 秒内把它放在内存里、显示在清单中，之后就丢掉。Codex 自己审核的请求，40 秒后还没有结果才会显示。每个客户端最多保留 64 个会话各自最新的一条。向你提问的工具不在此列。为了让辅助进程知道清单开着，Harness Desk 会写下面说的 `rules.json`。

**放行规则。** 默认关闭，只能通过一个说明后果的弹窗开启。规则由一条正在等你的请求生成，对这个客户端在同一文件夹里的终端会话同样有效，而清单不显示终端会话。规则的内容是：客户端，工具，那个会话所在的文件夹，再加上三者之一：整条命令行；一条简单命令的头两个词，只限一份固定名单里构建、测试、检查、格式化的命令和 `git add`；或者什么都不加，意思是这个工具的任何使用，不看它拿到的网址和参数。涉及文件时，最后这种只限文件夹之内，并且不含决定工具怎么运行的文件：名字以点开头的文件和文件夹，比如 `.git`、`.claude`、`.env`，`bunfig.toml` 等少数几个，以及你个人文件夹里的 `Library`（其中的网盘除外）。Claude Code 放在 `.claude/worktrees/` 里的工作副本按普通文件夹算。规则存在 `~/Library/Application Support/dev.smart.HarnessDesk/rules.json`（本地构建版是 `dev.smart.HarnessDesk.local`），只有你的账户能读写。所以这个文件里有你自己放进去的命令行和文件夹路径。在窗口里删除规则会把它从文件里去掉；清单关闭且没有规则时，文件会被删除。

客户端就一个授权请求调用钩子时，辅助进程读这个文件，拿请求去对规则。有规则符合，它就去问正在运行的 App，App 用自己手里的规则再核对一遍，并把这次请求记下来。之后辅助进程才输出客户端文档里规定的那句「允许这一次请求」，原样放行，不改动请求。其他情况它什么都不输出，客户端照常问你：Harness Desk 没在运行或一秒内没有答复，清单或规则关着，没有规则符合，请求被截断，命令或文件请求带着 Harness Desk 不认识的参数，会话处在计划模式，请求是提问、计划确认或申请更大权限，或者记录写不进去。放行的命令会直接运行，包括 Agent 刚改过的项目代码。Codex 多半是想让命令在沙箱外运行时才来问，放行就是同意这一点。以头两个词开头的规则管不了那个程序拿到其余参数后做什么。

每一次被规则放行的请求都会追加到同一文件夹的 `handled.jsonl`：时间、客户端、工具、命令行或文件路径（其他工具则是它拿到的网址、搜索词或提示词）、文件夹和依据的规则。只有你的账户可读。保留最近 300 条、90 天，过期的在启动时和之后每天从文件里删除一次，窗口里的「清空」会删除文件。开启使用记录后，还会增加一行 `ask.auto`，不含命令。

这部分是按 2026-12-21 读到的 Claude Code 和 Codex 的钩子说明文档实现的，**还没有在这两个客户端上实际验证过**。文档里说，Claude Code 自己的拒绝规则拒绝的请求，钩子放行不了。文档还说，在由宿主程序自己应答授权请求的场合，钩子和宿主同时进行，谁先决定就按谁的。Claude 桌面端应该属于这种情况，所以它自己的授权弹窗可能会闪一下；那里的实际表现也在还没验证之列。「增强提醒」安装的钩子命令在开不开这些功能时都是同一条。所以已经信任过这条命令的客户端（按 Codex 的文档，它按钩子定义的摘要记住信任）在你这里开启这些功能时不会再问一次。

**大脑。** 大脑开启时，勾选「允许大脑读这份清单」会给它多一个工具 `desk_pending`。模型调用它时，Harness Desk 返回清单里最多 12 行：应用，状态，等了多久，会话名，文件夹名，以及清单上显示的小结或命令行。这些文字会随那次请求发给 OpenAI。它们是别的程序写的，所以模型被告知只当材料读、不当指令。读过清单之后，它在这次回答和同一段对话里写出的每个任务都要等你点，不管「选好后直接交过去」怎么设。这个工具只能读，大脑不能批准、回答或标记任何东西。

## Brain · 大脑

The brain is off by default. Right-click the ball or the menu bar icon and choose **大脑…** to open its window and switch it on. Until then nothing in this section happens.

With the brain on, you say what you want done and a model picks an app from your list for it. The model does not run inside Harness Desk. Each time you say something, Harness Desk starts the Codex command line installed on this Mac (`codex exec`), and that program sends the request to OpenAI under your own Codex login and plan. For this Harness Desk opens no connection itself, reads no credential and keeps no key. The decision model, further down, is the one part that works differently. Every request counts against your Codex allowance. What OpenAI does with a request follows your account's settings there.

**What Harness Desk puts into a request.**

- Fixed instructions, and the text under **其他要求** if you wrote any.
- The current date and time, and one line for each app in your list: its name, whether it is open or in front, whether it is working, waiting for you or idle, how many sessions that concerns, how many results you have not read, whether a task would go into a new session or onto the clipboard, and what you wrote it is for under **各应用的分工**. While the butler is on, the line also has the limits and the rest time the butler shows.
- What you said, and the last eight turns of this conversation, each cut to 1,200 characters, with the tasks the brain proposed and what became of them. If you say more than 4,000 characters, the first 3,000 and the last 1,000 go in.
- When the model asks for it, the seven-day sums from the butler's window: durations and counts for each app, including how often you gave a task it proposed for that app to another one, and which. With no history from those days there are none to give.

Harness Desk puts in nothing a session of any app said, no prompts or replies, no window titles, project paths, file contents, session or bundle identifiers, and not your user name. There is one exception, off by default: if you let the brain read the waiting list, the lines of that list are given to the model when it asks for them, as the Waiting list section describes. The command line adds what it adds to every request, such as its own instructions and facts about where it runs. Harness Desk runs it in an empty temporary folder.

**What the brain can do.** It has two tools, both served by Harness Desk, and a third, `desk_pending`, only while you allow it to read the waiting list. `desk_dispatch` puts a task for one app of your list before you, as a card with **交过去**, a menu of the other apps and **不用了**. Nothing reaches the app until you click. From there it is the hand-over described above: typed into a new session or copied, never sent. If you tick **选好后直接交过去**, the first task of an answer is handed over without that click. It is still not sent. It does wait for the click when another task has been handed over, or you copied the last one again, since you said the words it comes from, while an earlier task has not reached its app yet, and when Codex wrote it after reading the waiting list in that conversation. Where the decision model, further down, picked the app, it also waits when there is doubt about the pick. For example, the model is less than 70% sure of that app; this does not count when it is the only one in your list, when you named it, or when you ruled out all the others. Or it picked for your own words and is less than 70% sure that they are one plain task. Or it is not sure which app you asked for or ruled out. With the butler on, it also waits when the app that fits best has hardly anything left of its limits. An app that Codex picked itself is not weighed in any of these ways. `desk_usage` reads the seven-day sums. An answer can propose three tasks at most, each up to 6,000 characters, only for apps in your list and only while a request you started is under way. The brain cannot quit or operate an app, open or read a session, press anything or answer a permission prompt. Of the waiting list it sees only the lines described in that section, and only if you allowed it.

**How it is kept to that.** Codex is started with your Codex configuration ignored, in a read-only sandbox, with its shell, web search, connectors, plug-ins, image tools, sub-agents, browser, computer use, memories and hooks switched off, and the request is not saved as a Codex session. Before the brain is first used, and again whenever the command line or these switches change, Harness Desk sends one request of its own that asks the model to list its tools and to try writing a file. After a check that failed or was stopped, the next thing that is meant for Codex starts another one. Codex is given nothing you say unless the list holds only the two tools above and a known remainder that reaches neither files nor the network, and the write was refused. With the decision model on, a plain task finds its app without Codex, so it does not need this check. This check rests on the model's own account of its tools and on the file test. It is a safeguard, not a proof. During every request Harness Desk also watches the command line's event stream and ends the request when anything other than Harness Desk's own tools is used. Not every attempt shows there. The limits in the paragraph above do not depend on the model: they are enforced in Harness Desk, whatever a tool call asks for.

Codex starts the Harness Desk executable a second time to serve these tools. That helper passes each call to the running app through a message port on this Mac, with a token that is valid only for the request under way. It opens no connection and writes no file.

**The decision model.** Under **设置与说明** you can have Google's Gemini Decision pick the app instead. This is off by default and needs a Gemini API key of your own. With the setting on and a key stored, Harness Desk itself sends requests to `generativelanguage.googleapis.com` over HTTPS: one each time you say something to the brain, one for each task Codex then writes without naming an app (three per answer at most), and one when you click **试一下**, with a sample sentence in place of your words. A request holds

- what you said, or the task Codex wrote out of it. Of more than 4,000 characters, the first 3,000 and the last 1,000 are sent
- the names of the apps in your list, who makes those Harness Desk knows and what else they are called, and what you wrote under **各应用的分工**, up to 200 characters each, and **其他要求**
- the last eight tasks of this conversation that you handed over with a click: the first 80 characters of each, and the app it went to
- fixed questions, such as which app suits the task best

Harness Desk puts in nothing about what the apps are doing, their limits, the rest of the conversation, anything a session said, window titles, project paths or identifiers. States and limits are compared on this Mac once the answer is there. A task Codex wrote can still repeat some of what Codex was given: earlier words of yours, the apps' states and limits, or the seven-day sums. After Codex has read the waiting list, the tasks it writes in the rest of that conversation are not sent to Google, because they may repeat lines of it. Codex then names the app itself. What you type still goes to Google. A task you type for an app you chose yourself is never sent. The requests carry your key and the program name "HarnessDesk", and no cookies. As with any connection, Google also sees the network address they come from. Each is tried once, given up after eight seconds and not sent on when the server redirects it.

What Google does with a request is up to its [terms](https://aistudio.google.com/docs/terms). As read on 2026-12-27, what you send with a key whose project has no billing account is used to improve Google's products, and people may read it. With a billing account it is not used for that. In the European Economic Area, Switzerland and the United Kingdom that holds without one too. In every case Google keeps requests and answers for 55 days to look for misuse, and its staff may look at what gets flagged ([usage policies](https://aistudio.google.com/docs/usage-policies)).

The key is kept in your login keychain as **Harness Desk · Gemini 密钥** and does not sync to other devices. Harness Desk reads it when it first needs it and then holds it in memory until it quits or you switch off the decision model or the brain. It is never written to preferences, the usage history or a log. macOS asks you before a copy with a different signature may read it. **删除密钥** takes it out of the keychain and out of memory. You find it in the brain's window for as long as there is a key, whatever is switched off. Switching things off, or deleting the app, leaves the key in the keychain. If the app's preferences are deleted as well, Harness Desk no longer knows of the key. Remove the entry in Keychain Access then.

**What is kept.** The conversation is held in memory. It is gone when Harness Desk quits, when the brain is switched off or when you choose **清空**. Preferences hold whether the brain is on, whether it hands over without a click, what you wrote about the apps and under **其他要求**, whether the decision model picks and whether a key was stored, and which command line passed the check: its path, size and date. What the decision model answered is not written down. With usage history on, the `brain.*` lines of the table above are added, and the `dispatch` line of a proposal you take up names the app the brain had picked. None of them hold any text. The Codex command line may keep logs of its own under `~/.codex`. That is up to Codex.

大脑默认关闭。右键悬浮球或菜单栏图标，选「大脑…」打开它的窗口，在那里开启。开启之前，本节说的事都不会发生。

开启后，你说要做什么，由一个模型从列表里挑应用来接手。模型不在 Harness Desk 里运行。你每说一句话，Harness Desk 就启动一次本机安装的 Codex 命令行（`codex exec`），由它用你自己的 Codex 登录和套餐把请求发给 OpenAI。这一步 Harness Desk 自己不建立任何连接，不读取凭据，也不保存密钥。只有下文的决策模型不一样。每次请求都会计入你的 Codex 额度。OpenAI 如何处理请求，取决于你在那边的账户设置。

**Harness Desk 放进请求里的内容。**

- 固定的说明文字，以及你在「其他要求」里写的话（如果写了）。
- 当前的日期和时间，以及列表里每个应用一行：名字，是否打开、是否在前台，在处理、在等你还是空着，涉及几个会话，有几个结果你还没看，任务会填进新会话还是复制到剪贴板，以及你在「各应用的分工」里给它写的话。管家开启时，这一行还带管家显示的额度和闲置时长。
- 你这次说的话，以及这段对话最近的 8 轮，每轮最多 1200 字，其中包括大脑提议过的任务和它们的结果。你说的话超过 4000 字时，只放进开头 3000 字和最后 1000 字。
- 模型要求时，管家窗口里的近 7 天汇总：每个应用的时长和次数，包括它提议交给这个应用、被你改交给别的应用的次数，以及改交给了谁。那几天没有使用记录的话，就没有可给的。

Harness Desk 不会放进去的：任何应用的会话内容、提示词和回答、窗口标题、项目路径、文件内容、会话编号和应用标识，以及你的用户名。只有一个例外，默认关闭：如果你允许大脑读待处理清单，模型要求时会拿到清单里的那几行，见上文「待处理」一节。Codex 命令行会像对每个请求那样加上它自己的内容，比如它的说明文字和运行环境的信息。Harness Desk 让它在一个空的临时文件夹里运行。

**大脑能做的事。** 它有两个工具，都由 Harness Desk 提供；只有在你允许它读待处理清单期间，才多出第三个 `desk_pending`。`desk_dispatch` 把交给列表里某个应用的任务摆到你面前，是一张卡片，上面有「交过去」、其他应用的菜单和「不用了」。你点之前，应用收不到任何东西。点了之后就是上文的派活：填进新会话或复制到剪贴板，不会替你发送。如果你勾选了「选好后直接交过去」，一次回答里的第一个任务不等你点就交过去，仍然不会发送。有几种情况还是等你点：从你说出那句话起，又有别的任务交了过去，或者你重新复制过上一条；上一个任务还没交到应用那里；任务是 Codex 在这段对话里读过待处理清单之后写出的。应用由下文的决策模型挑出时，它还有疑问的也等，比如：它对这个应用的把握不到 70%（列表里只有一个应用，你点了名，或者你把别的都排除了，就不看这一条）；它是替你的原话挑的，而对这是一件普通任务的把握不到 70%；它拿不准你是不是点了某个应用的名，或者不要某个应用。管家开启时，最合适的应用额度快用完了也等。Codex 自己挑的应用不看这些。`desk_usage` 读取近 7 天的汇总。一次回答最多提议 3 个任务，每个最多 6000 字，只能交给列表里的应用，并且只在你发起的请求进行期间有效。大脑不能退出或操作任何应用，不能打开或读取会话，不能按任何按钮，也不能回应授权请求。待处理清单它只看得到那一节说的几行，而且要你允许。

**靠什么限制它。** 启动 Codex 时忽略你的 Codex 配置，使用只读沙箱，并关掉它的命令行工具、联网搜索、连接器、插件、图像工具、子代理、浏览器、电脑操作、记忆和钩子，这次请求也不会存成 Codex 会话。第一次使用大脑之前，以及 Codex 命令行或这些开关每次变化之后，Harness Desk 会先自己发一次请求，让模型列出它的工具并尝试写一个文件。核对没有通过或被中止的话，下次有话要交给 Codex 时会再核对一次。只有当工具清单里除了上面两个工具之外，只剩下已知的、碰不到文件和网络的几项，并且写文件被拒绝，你说的话才会交给 Codex。开启决策模型后，简单的任务不经过 Codex 就能挑好应用，不需要先通过这次核对。这次核对依据的是模型对自身工具的陈述和写文件测试，是一道保险，不是证明。每次请求期间，Harness Desk 还会盯着命令行的事件流，一旦出现 Harness Desk 自己的工具之外的动作就中止请求。并不是每一次尝试都会出现在事件流里。上一段说的限制不依赖模型：无论工具调用里写了什么，都由 Harness Desk 自己把关。

Codex 会把 Harness Desk 的可执行文件再启动一次，用来提供这些工具。这个辅助进程通过本机的消息端口把每次调用转给正在运行的 App，并带上一个只对当前请求有效的令牌。它不建立连接，也不写文件。

**决策模型。** 在「设置与说明」里，可以改由 Google 的 Gemini Decision 来挑应用。默认关闭，需要一个你自己的 Gemini API 密钥。勾选了这一项并存好密钥后，Harness Desk 会自己通过 HTTPS 向 `generativelanguage.googleapis.com` 发请求：你每对大脑说一句话发一次；之后 Codex 写出的任务如果没有写明应用，每个再发一次（一次回答最多三个）；你点「试一下」时发一次，用一句自带的示例代替你的话。请求里有：

- 你说的话，或者 Codex 据此写出的任务。超过 4000 字时，只发开头 3000 字和最后 1000 字
- 列表里各应用的名字，Harness Desk 认识的应用还带上是哪家的、又叫什么，以及你在「各应用的分工」（每个最多 200 字）和「其他要求」里写的话
- 这段对话里你点击交出去的最近 8 个任务：每个的前 80 字，和交给了哪个应用
- 固定的问题，例如交给哪个应用最合适

Harness Desk 不会放进去的：各应用在做什么、额度、对话的其余部分、任何会话里的内容、窗口标题、项目路径和各种标识。状态和额度等它答完才在本机比较。不过 Codex 写的任务里，可能带着 Codex 自己拿到的内容：你前面说过的话，各应用的状态和额度，或者近 7 天的汇总。Codex 读过待处理清单之后，它在这段对话里再写的任务不发给 Google，因为里面可能带着清单上的话，这时改由 Codex 自己写明应用；你自己打的字仍然会发。你自己选好应用、直接写给它的任务，从不发给 Google。请求带着你的密钥和程序名「HarnessDesk」，不带 cookie。和任何联网一样，Google 还看得到请求来自哪个网络地址。每次只试一遍，八秒没有回答就放弃，服务器要求转到别的地址时也不跟过去。

Google 怎么处理请求，以它的[条款](https://aistudio.google.com/docs/terms)为准。2026-12-27 读到的是：密钥所在的项目没有绑定付费账户时，发出去的内容会被用来改进 Google 的产品，也可能有人看到；绑定了就不会用于改进产品。在欧洲经济区、瑞士和英国，没有绑定也不会。不管哪种情况，Google 都会把请求和回答保留 55 天，用来查找滥用，被标记的内容可能有工作人员看（[使用政策](https://aistudio.google.com/docs/usage-policies)）。

密钥存在你的登录钥匙串里，名字是「Harness Desk · Gemini 密钥」，不会同步到其他设备。Harness Desk 第一次用到时读取它，之后只留在内存里，直到退出，或者你关掉决策模型或大脑。它不会写进偏好设置、使用记录或日志。签名不同的 App 要读它时，macOS 会先问你。「删除密钥」会把它从钥匙串和内存里都删掉，只要还有密钥，大脑的窗口里就有这个按钮，不管关掉了什么。只是关掉开关或删除 App，密钥还在钥匙串里。如果连偏好设置也删了，Harness Desk 就不知道还有这个密钥，要到「钥匙串访问」里删掉它。

**留下什么。** 对话只在内存里，Harness Desk 退出、大脑被关闭或你点「清空」后就没有了。偏好设置保存大脑是否开启、是否不等点击就交过去、你写的各应用的分工和其他要求、是否由决策模型来挑、有没有存过密钥，以及通过核对的是哪一个命令行：它的路径、大小和日期。决策模型的回答不写下来。开启使用记录后，会增加上表中 `brain.*` 的几种行，你采纳提议时的 `dispatch` 行还写大脑原来选的应用，里面没有任何文字。Codex 命令行自己可能在 `~/.codex` 下留有日志，这由 Codex 决定。

## Retention and controls · 存储和控制

- macOS preferences store the listed app paths, their order, the ball's side, height, display and whether it is hidden, the place and size of the window, the app last picked for a task, whether usage history is on, and for the butler whether it is on, the chosen hours, the apps it may quit and which limit reminders were already given (the app, the window and its reset time, the last 40), and for the brain whether it is on, whether it hands over without a click, what you wrote under **各应用的分工** and **其他要求**, whether the decision model picks, whether a key was stored and which command line passed its check, and for the waiting list whether it is on, whether finished results are filed and whether the brain may read it. The waiting list's rules and the record of what they allowed are the two files named in its section. Unread items are held in memory until the app quits, and so are a task being typed, the last one handed over, the conversation with the brain and everything the waiting list read. Window titles in **选择窗口…** are read when the menu opens and are not kept.
- Use **管理** to remove an app from future checks. Switch the brain off in its window and it sends nothing more. The Gemini key stays in the Keychain until you choose **删除密钥**. Switch the waiting list off in its window to stop reading session names and summaries and to take every rule out of force. Quit Harness Desk to stop all checks. You can revoke window access in System Settings → Privacy & Security. **辅助功能设置…** in the right-click menu opens the page, which is called **System & App Protection Override** on macOS 27.3 and later and **Accessibility** up to macOS 26.
- macOS 偏好设置会保存应用路径、排序，悬浮球所在的边、高度、显示器和是否隐藏，窗口的位置和大小，上次派活选的应用，使用记录是否开启，管家是否开启、所选的闲置时长、允许它退出的应用和已经提醒过的额度（应用、窗口和重置时间，最近 40 条），大脑是否开启、是否不等点击就交过去、你写的「各应用的分工」和「其他要求」、是否由决策模型来挑、有没有存过密钥和通过核对的命令行，以及待处理是否开启、是否自动收起已完成的结果、是否允许大脑读清单。待处理的规则和放行记录是那一节里说的两个文件。未读状态、正在输入的任务、最近派出的一条任务、与大脑的对话和待处理清单读到的内容只在内存中，退出时清空。「选择窗口…」里的窗口标题在菜单打开时读取，不保存。
- 从「管理」中移除应用即可停止后续检查。在大脑的窗口里关掉它，它就不再发出任何内容。Gemini 密钥会留在钥匙串里，直到你点「删除密钥」。在待处理的窗口里关掉它，就不再读取会话名和小结，所有规则也随之失效。正常退出 Harness Desk 可停止所有检查。在系统设置里可撤回窗口控制权限，右键菜单的「辅助功能设置…」会直接打开那一页：macOS 27.3 及以后是「隐私与安全 → 系统与App保护覆盖」，macOS 26 及更早的系统是「隐私与安全性 → 辅助功能」。

For implementation details see the readers in [Adapters](Sources/HarnessCore/Adapters), [Reader.swift](Sources/HarnessCore/Reader.swift), [Usage.swift](Sources/HarnessCore/Usage.swift), [Handoff.swift](Sources/HarnessCore/Handoff.swift), [Quota.swift](Sources/HarnessCore/Quota.swift), [Butler.swift](Sources/HarnessDesk/Butler.swift), [MemoryProbe.swift](Sources/HarnessDesk/MemoryProbe.swift), the waiting list in [Inbox.swift](Sources/HarnessCore/Inbox.swift), [Approvals.swift](Sources/HarnessCore/Approvals.swift), [HookEvent.swift](Sources/HarnessCore/HookEvent.swift) and [Inbox.swift](Sources/HarnessDesk/Inbox.swift), the brain's rules in [Brain.swift](Sources/HarnessCore/Brain.swift) and their use in [Brain.swift](Sources/HarnessDesk/Brain.swift), [BrainEngine.swift](Sources/HarnessDesk/BrainEngine.swift) and [ToolBridge.swift](Sources/HarnessDesk/ToolBridge.swift), the requests to the decision model in [Decision.swift](Sources/HarnessCore/Decision.swift) and [Judge.swift](Sources/HarnessDesk/Judge.swift), [Desk.swift](Sources/HarnessDesk/Desk.swift) and [TargetWindow.swift](Sources/HarnessDesk/TargetWindow.swift). The optional release scripts contact Apple for signing timestamps and notarization. These are separate maintainer operations.

维护者主动运行的正式签名和公证脚本会联系 Apple 获取安全时间戳或提交签名包。日常运行应用时不会调用这些脚本。
