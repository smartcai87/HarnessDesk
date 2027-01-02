# Harness Desk

[简体中文](README.zh-CN.md) · [Privacy](PRIVACY.md) · [Release notes](docs/releases/v0.3.1.md)

**One floating ball for your native AI apps on macOS.** See which background app needs permission, has a question, has finished a turn or is still working. The app you're using stays quiet.

[Download v0.3.1 for Apple silicon](https://github.com/smartcai87/HarnessDesk/releases/download/v0.3.1/HarnessDesk-0.3.1.zip) · [SHA-256](https://github.com/smartcai87/HarnessDesk/releases/download/v0.3.1/HarnessDesk-0.3.1.zip.sha256) · macOS 14+

Quit any running copy of Harness Desk, unzip the download and move **Harness Desk.app** to Applications. Open it from there.

> The main branch now uses a floating ball and has not been released yet. The v0.3.1 download above is the earlier sidebar and workspace. This page describes a build from source.

![Harness Desk v0.3.1 showing a Claude notification, switching apps and reordering the sidebar](docs/demo.gif)

*The demo was recorded with the v0.3.1 sidebar and has not been redone for the ball. Indicator colors and hold-to-reorder work the same way. It uses sample activity and placeholder icons. The app uses icons from your Mac. The interface is currently in Simplified Chinese.*

## Build and run

On macOS 14 or later with Xcode installed, run these commands from the project root. Tested on Apple silicon. The Swift package has no third-party dependencies.

```sh
swift test
Scripts/package.sh --local
open "dist/local/Harness Desk Local.app"
```

This build needs no developer account and has its own bundle ID, preferences and Accessibility grant. By default it is signed ad hoc, so macOS takes it for a new app each time the code has changed, and you have to grant access again. If you have a Developer ID Application certificate, save your Team ID in a file named `.local/team-id` in the project folder. The build is then signed with that certificate, which needs a network connection, and later builds can usually keep their permissions. The script stops unless it finds exactly one valid certificate for the team. Quit other copies first to avoid duplicate alerts.

## Use the ball

1. Open Harness Desk. A small ball appears at the right edge of the screen and follows you to every desktop. On first launch its list opens once.
2. Click the ball to open or close the list of apps. Opening it does not bring Harness Desk to the front. The list only takes the keyboard while it is open. Press Esc, click elsewhere or click the ball again to close it.
3. Choose an app to bring it to the front, as if you had clicked it in the Dock. An app that is not running is opened first. Harness Desk never moves, resizes or hides windows.
4. The line at the top of the list hands a task to an app: pick the app, type the task and press Return. The task lands in a new session there for you to send. See **Hand over a task** below.
5. Drag the ball to move it. It snaps to the nearer side of the screen and remembers the spot. To put it away for a while, right-click the ball or the menu bar icon and choose **隐藏悬浮球**. Click the menu bar icon or the Dock icon to bring it back.
6. Hold a row for about 0.3 seconds and drag to reorder. Press Esc to cancel. Use **管理** to add or remove apps.
7. Accessibility access is optional. Choose **开启辅助功能** at the bottom of the list and follow the guide that appears with System Settings. The steps changed in macOS 27.3. See **Accessibility access** below. With access, Harness Desk detects permission prompts and questions in background apps, brings back a minimized window when an app has nothing else on screen, and offers **选择窗口…** when you right-click a running app.

The apps keep their own windows and still appear in the Dock and ⌘Tab. An app with several windows returns to the one it used last. Monitoring continues while the list is closed or the ball is hidden. To quit, to open the brain or the butler, or to turn usage history on or off, right-click the ball or the menu bar icon.

### Accessibility access

While access is missing, **开启辅助功能** and **辅助功能设置…** in the right-click menu open the right page of System Settings with a guide next to it. The guide follows that window by its position and size and needs no screen recording permission. It steps aside while another app is in front. It goes away once access works, when you close System Settings or the guide, or after ten minutes.

**macOS 27.3 and later.** Access is granted step by step under **Privacy & Security → System & App Protection Override**. Dropping an icon into the list no longer does it.

![The guide for macOS 27.3](docs/accessibility-guide-27.3.png)

1. Click **+** below the list, choose **Choose App…**, find Harness Desk and click **Add**. A build from source is called Harness Desk Local and lies in `dist/local` of the project folder. If the app is listed already but has no effect, select it and click **−** first.
2. Click **Choose Apps**. A second window with an empty list opens. Click the **+** at its lower left first, add the apps you use and set each to **Always**. Codex is called ChatGPT there.
3. Click **Done** after that. With an empty list, macOS takes back the whole entry and you have to start over.

To change the apps later, click the **ⓘ** next to Harness Desk. An app you left out can still be switched to, but Harness Desk cannot read the permission and question buttons in its windows, list its windows under **选择窗口…** or bring back a minimized one.

In step 2 you can also click **Override System Protections**, confirm each item and choose **Allow System & App Protection Override**. That spares you adding apps one by one, but lets Harness Desk control your entire Mac, which is more than it needs.

**Earlier versions.** Drag the icon from the strip into the list above it, then enable the switch. You can also use the **+** button.

![The strip used to drag Harness Desk into Accessibility settings](docs/accessibility-guide.png)

## Hand over a task

The line at the top of the list takes a task. Click the icon on its left to pick an app, type the task and press Return. Harness Desk brings that app to the front and hands the task over.

| App | How the task arrives |
| --- | --- |
| ChatGPT / Codex, Claude, Antigravity | The app's own link starts a new session with the task typed into its composer. |
| DeepSeek Harness and other apps | The task is copied to the clipboard, replacing what was there. Start a session in the app and paste. |

Neither way sends the task. Read it in the app and press Return there. From then on the ball and the list show its progress as usual.

- The new session opens in whichever project or folder the app has selected. Harness Desk cannot choose one yet. A task for Claude opens a new Code session in the desktop app.
- A task longer than 4,000 characters is copied to the clipboard instead of going through the link.
- For ten minutes after a hand-over, a line under the input offers **复制** to copy the task again. Use it if the task did not show up in the new session.
- The app you picked is remembered. Harness Desk never writes the task to disk or to its usage history.
- What a link does is up to its app. Filling in without sending was checked on 2026-12-20 with ChatGPT 26.1215, Claude 19.39161 and Antigravity 2.42.
- The ChatGPT app records the links it is opened with in its own usage statistics. The task is part of the link, so it is recorded as well, even if you never send it. Whether the statistics are sent depends on that app's analytics setting. This was read from the code of ChatGPT 26.1218.51550 on 2026-12-25, and its traffic was not looked at. Whether Claude and Antigravity do the same has not been looked into. A task on the clipboard is in no link and is not recorded this way.

## Brain (optional)

The brain is off by default. Right-click the ball or the menu bar icon, choose **大脑…** and switch it on in the window that opens. The menu on the left of the task line then has one more entry, **大脑 · 由它挑应用**, which is selected when you switch the brain on.

- **Using it.** Type what you want done in the task line and press Return. Some ten seconds later the brain's reply appears under the line with a card: which app it would give the task to, and the task as it would write it. **交过去** hands it over exactly as described above. The task lands in a new session of that app or on the clipboard, and you send it. **改交给** picks another app, **不用了** drops it. If the list is closed when the reply arrives, the card shows beside the ball. You can also ask it things like which app is idle.
- **Who does the thinking.** The brain runs in your own Codex command line on this Mac (`codex exec`), under your Codex login and allowance. Install the Codex command line and sign in first. Harness Desk itself uses no network for this and keeps no key. In a test, one request with a proposal took about 25,000 input tokens, two thirds of them cached, and some fifteen seconds.
- **What it is told.** Every request carries the names of the apps in your list, whether each is open, working, waiting for you or idle and how many results you have not read, what you said and the last eight turns, and what you wrote in the window: what each app is for (**各应用的分工**) and anything else you ask for (**其他要求**). With the butler on it also carries the limits and rest times. The brain can ask for the seven-day sums, if there is a usage history to sum up. Nothing a session said, no window title and no project path is sent, unless you let it read the waiting list described below.
- **What it can do.** Two things: propose tasks for apps in your list, three per answer at most, and read the seven-day sums. A third, reading the waiting list, only if you allow it there. It cannot quit or operate an app, open a session or send anything for you. These limits are enforced in Harness Desk's code, not asked for in a prompt.
- **The check.** When you first switch it on, and after every update of the Codex command line, Harness Desk spends one request to check that Codex, started this way, has no tool besides Harness Desk's two that can reach files or the network. If the check fails, Codex is given nothing, the window says why, and the next thing that is meant for it starts another check.
- **Straight over.** Under **设置与说明** you can tick **选好后直接交过去，不用我再点一次**. The brain then brings the app forward and fills the task in as soon as it has chosen. Of several tasks in one answer only the first goes over this way. Sending is still yours. It is off by default.
- **The whole conversation** is in the same window, where you can also talk to the brain. It is held in memory and is gone when Harness Desk quits or the brain is switched off.

### Let a decision model pick the app (optional)

A decision model writes no text. It gets a question with its possible answers and returns a probability for each. Google's Gemini Decision can pick the app in place of Codex: under **设置与说明**, tick **由决策模型挑应用（Google Gemini Decision 2）** and store a Gemini API key of your own. This is off by default. Without both, Harness Desk opens no connection of its own.

- **What changes.** What you say to the brain goes to Google first. A plain task gets its app right away, in your own words and without starting Codex. Everything else goes on to Codex: questions, several tasks at once, words that only make sense with what came before, and tasks that depend on what the apps are doing, such as "give it to whichever is free". In that last case Codex picks the app itself. Otherwise the decision model picks one for each task Codex writes, unless you named it or Codex has read the waiting list in that conversation.
- **When Google cannot be reached,** Codex picks as before and the reply says why. If that happens only after Codex has written its tasks, their cards ask you.
- **How the pick is made.** An app you ask for gets the task, and one you rule out ("not Codex") does not. Otherwise the card says how sure the model was and which app came second, with a button for that one as well. Once you have ruled one out, the figures are about the others only. Harness Desk does not tell the model what the apps are doing or how full their limits are. It looks at that afterwards, on this Mac. Of two apps that come out about even it takes the one with less on its hands, and when that does not decide it, the card asks you: **交给谁？** With the butler on, an app that has used 95% of a limit is passed over unless you named it.
- **What each app is for.** Write a line for each under **各应用的分工**. Without that, the model has little more than their names to go by. An app Harness Desk knows nothing about, such as one you added yourself, is considered only once it has a line, or when you ask for it by name.
- **Straight over.** With **选好后直接交过去** ticked, a pick of the decision model goes over without a click only when there is little doubt about it. The model must be at least 70% sure of the app, or that you named it, or that you ruled out all the others. With a single app in your list this does not count. When it picks for your own words, it must be as sure that they are one plain task. With the butler on, the app that fits best must also have something left of its limits. Where Codex picks the app itself, none of this is checked.
- **How well it picks has not been measured.** The probabilities are the model's own and the thresholds are starting points. The code was tested against stand-ins, and with real requests only for the built-in example.
- **The key, the price and the rules are Google's.** You create the key in Google AI Studio ([about keys](https://aistudio.google.com/docs/api-key)). Google says [where its API may be used](https://aistudio.google.com/docs/available-regions) and [on what terms](https://aistudio.google.com/docs/terms). On 2026-12-27 mainland China and Hong Kong were not on that list. What you send with a key that has no billing behind it is used to improve Google's products, and people may read it. With billing it is not used for that, but Google still keeps it for 55 days to look for misuse, and its staff may see what gets flagged.

The **Brain** section of the [privacy notes](PRIVACY.md) lists what is sent, how the brain is kept to its tools and what is stored.

## Butler (optional)

The butler is off by default. Right-click the ball or the menu bar icon, choose **管家…** and switch it on in the window that opens. Then:

- **Limits.** The Codex row shows how much of each window is used, for example `5 小时 38% · 周 86%`, in orange from 80% and red from 95%. The figures are the official ones Codex writes to its session logs on this Mac. They appear after Codex has been used here once and change only when it is used again. Claude, DeepSeek Harness and Antigravity do not write their limits to disk, and the window says so.
- **Reminders.** A limit at 80% or 95%, a pace that will not last until the reset, and a weekly window about to reset with more than half unused are each said once beside the ball and kept as a line under the task row.
- **Rest.** An app that has rested longer than the chosen time (4 hours by default, 1 to 24) says so in its row. Resting means not in front, no turn under way, no request waiting for you and no unread result. A Claude turn under way usually cannot be seen, and Orbit and magpie have no status support, so their rows only say how long they have not been in front.
- **Quitting on its own.** No app is quit unless you tick **闲置超过 N 小时后自动退出** for it in the butler's window. Such an app gets a five-minute notice beside the ball first, and **先不退** starts the count again. Then it is asked to quit the way its own Quit command asks, never by force. The box is offered only for Codex, DeepSeek Harness and Antigravity. Scheduled tasks, automations and remote control inside an app are invisible to Harness Desk and stop when the app quits, so leave such an app unticked.
- **Quitting by hand.** With the butler on, an open app's menu in the list has **退出此应用**, and the window has **退出** beside each app.
- **The last seven days.** The bottom of the window sums up each app's week: time in front and open, turns, how long it waited for you, how long results went unread, hand-overs, the brain's proposals and those you gave to another app, and quits after a rest. It is drawn from the usage history below and stays empty without one.

The butler reads files and process information already on this Mac. It uses no network and reads no credentials. The window also shows each app's memory use. The [privacy notes](PRIVACY.md) list what is read.

## Waiting list (optional)

The waiting list is off by default. Right-click the ball or the menu bar icon, choose **待处理…** and switch it on in the window that opens. The sessions that wait for you in any app are then listed together: the first three under the task line, all of them in the window.

- **What is listed.** Sessions that wait for permission, ask a question or have a result you have not read. Each says which app and session it is, the project folder, how long it has waited and one line about it. What needs you comes first: a permission request, a question, a session that is stuck or that ended on a question. Results to look over follow, and what its client calls finished comes last. The app in front is left out.
- **Where the line comes from.** Claude Code writes after each turn whether it is completed, ready for review or blocked, and what it needs from you. Harness Desk shows that as written. For Codex it reads the opening of the last reply, and a reply that ends on a question mark counts as waiting for your answer. For DeepSeek Harness it reads the opening of the last answer, for Antigravity only the session's name. Harness Desk does not judge a result itself and uses no model for this.
- **Notes.** A new thing that needs you is said once beside the ball. Click the note to go there, as with **去处理**. It leaves after a few seconds, or a little later if you move the pointer onto it.
- **Acting on it.** **去处理**, an item under the task line and a note beside the ball all bring the app forward. Codex and Claude open the very session that waits. DeepSeek Harness and Antigravity have no link that opens a given session, so you pick it there. Every approval and answer stays with you in the app. A result can be marked read from here.
  - Once you are there, the app's other results count as read too, as whenever you switch to it.
  - Opening a session this way is the same as clicking it in the app, with whatever the app does then. Codex, for one, may go on to send a message you had queued in it.
  - Each link was tried once on 2026-12-25, with ChatGPT 26.1218.51550 and Claude 20.3155.1 already open. OpenAI documents the one for ChatGPT. The one for Claude is undocumented, and a later version may not know it.
- **Results you need not look at.** Tick **应用自己说已经完成、没有要你做的，直接标为已读** and a result whose client calls the turn completed, and names nothing it needs from you, no longer raises a red alert. The window shows the latest eight of them until the list is switched off or Harness Desk quits. Only Claude Code writes such a verdict. Off by default.
- **What a request is about.** With **增强提醒** set up for Claude Code or Codex (see below), a waiting permission request shows the command to run or the file to change. For a file change in Codex only the tool's name shows, and no rule can be made from it. Without that setting the line only says that the session waits for permission.
- **Allowing by rule.** Off by default. On a waiting permission request, **以后自动允许** writes a rule. Then tick **符合下面规则的授权请求，直接允许，不再弹窗** and confirm the dialog to put the rules in force. Every rule is for one client and for the project folder it was made in. That includes the client's terminal sessions there, which the list does not show. A rule is one of three kinds:
  - The whole command, letter for letter.
  - A plain command that begins with the same two words, with no quotes, `;`, pipes or redirections. Only a fixed list can be used this way: building, testing, checking or formatting with `swift`, `cargo`, `go`, `dotnet`, `flutter` or `dart`, `test` with `npm`, `pnpm`, `yarn` or `bun`, and `git add`. In commands such as `uv run`, `npm run`, `docker run` or `find` a later word decides what happens, so they get whole-command rules only.
  - Any use of one tool. For web and connector tools, the address and the parameters are not looked at. For files, the rule holds only inside the project folder and leaves out files and folders whose names begin with a dot, such as `.git`, `.claude` and `.env`, tool settings such as `bunfig.toml`, and the `Library` in your home folder apart from the cloud drives in it. Changing those can decide what runs later, so you are always asked. The worktrees Claude Code keeps in `.claude/worktrees/` count as ordinary project folders.

  Questions, plans to approve, requests for wider permissions, commands and file requests with parameters Harness Desk does not know, and sessions in plan mode are never answered by a rule. Each request a rule allowed is written down on this Mac, where the window shows it and can erase it. Nothing is allowed while Harness Desk is not running.
- **The brain.** With the brain on, the window has one more box, **允许大脑读这份清单**, unticked by default. With it you can ask the brain what is waiting for you. The lines of the list then go to OpenAI with that request. From then on every task the brain writes in that conversation waits for your click.

Allowing by rule follows the hooks documentation of Claude Code and Codex as read on 2026-12-21. **It has not been tried against either client yet.** Try it with a harmless command first. An allowed command runs at once, including project code the agent has just changed. Codex mostly asks when a command wants to run outside its sandbox, and allowing it agrees to that. A rule on the first two words says nothing about what the program does with the rest of its arguments, so use whole-command rules where that matters. The **Waiting list** section of the [privacy notes](PRIVACY.md) lists what is read, what is written down and where.

## Activity indicators

| Priority | Indicator | Meaning |
| --- | --- | --- |
| 1 | 🟠 等待授权 | The client is requesting permission. |
| 2 | 🟡 等待回答 | A question or request for input is pending. |
| 3 | 🔴 有新结果 | A turn ended, or Antigravity returned to idle. |
| 4 | 🔵 处理中 | A turn is running. |

**Only background apps show alerts.** Focusing an app via the ball, ⌘Tab or Dock mutes its indicators in the list, on the ball, in the menu bar and in the Dock. Across all its sessions, existing results and results completed in the foreground count as read. When you switch away, unresolved requests and questions reappear. Other apps keep their alerts.

The highest priority wins in each row, on the ball and in the menu bar. Right-click the ball or the menu bar icon for a breakdown. Marking results read only clears red alerts. The Dock counts unread results. Respond to questions and approve or deny requests in the original client. Harness Desk makes no decision for you. The one exception is a permission request that fits a rule you wrote in the optional waiting list above.

By default, Harness Desk uses local activity records and, with Accessibility permission, looks for specific button labels in the four supported clients. Hidden windows, localization and interface changes can limit detection.

### Optional background events

Keep the .app in a stable location. Right-click the menu bar icon and choose **Codex 增强提醒…** or **Claude Code 增强提醒…** to configure [Codex hooks](https://learn.chatgpt.com/docs/hooks) or [Claude Code hooks](https://code.claude.com/docs/en/hooks). The app asks before backing up and updating settings. Review and trust the commands in the client and reload the configuration as needed. Use **更新路径** after moving the app and **移除增强提醒** before uninstalling. The [privacy notes](PRIVACY.md) explain what runs and where settings are stored.

The client must support these events. Only events matched to indexed desktop sessions are displayed. DeepSeek Harness and Antigravity rely on local records and accessible controls.

Codex can be set to review permission requests itself ("Approve for me"), and its hooks report those requests all the same. Harness Desk recognises them from the session log and shows the session as working. Only a request that is still open after 40 seconds counts as waiting for you. Once you have answered a request, the session goes back to working, mostly within half a minute, even while the command still runs.

### What triggers a red alert

Harness Desk checks local activity about every 2.5 seconds. A red dot marks a turn that appears to have ended. You still need to check the result. The first scan sets a baseline. Each session counts once until you open its app or mark it read. Unread counts reset on quit.

| App | What triggers an alert |
| --- | --- |
| ChatGPT / Codex | A top-level Codex Desktop turn completes. Subagents, aborted turns and regular ChatGPT chats are excluded. |
| Claude | A Claude desktop Code session records a completed turn and a reply. Regular chats, Cowork and standalone CLI sessions are outside this scope. |
| DeepSeek Harness | A turn ends with a response and no open question. |
| Antigravity | The main session and its subtasks return to idle. **已回到空闲** can also appear after an error or while input is needed. |
| Orbit, magpie and other apps | App switching only. |

The app relies on local client formats, which can change. Short transitions, log rotation and stale records can cause missed or inaccurate alerts. If you see **状态暂不可用**, app switching still works.

## Usage history (optional)

Usage history is off by default. Right-click the ball or the menu bar icon and choose **使用记录…**. The dialog says what is kept before anything is recorded. While it is on, Harness Desk notes in a SQLite file on this Mac when:

- a listed app opens, quits, comes to the front, or joins or leaves the list
- you pick an app in Harness Desk or open a waiting session from it, hand an app a task, or mark results as read
- the butler asks an app to quit after a rest
- you say something to the brain, the brain proposes a task for an app or looks up the seven-day sums, or you turn a proposal down or give it to another app
- a rule of yours allows a permission request, a finished result is filed without you, or the brain reads the waiting list
- a session starts a turn, stops for permission or a question, has that request answered, or ends
- the displays sleep or wake, and history itself is switched on or off

Each line holds a time, a kind, an app identifier and a session identifier. When you take up a proposal of the brain's, the line also names the app the brain had picked. Prompts, replies, commands, the tasks you hand over, what you and the brain say, window titles and project paths are never recorded. When an app outside your list comes to the front, only the time is kept. The file is readable only by your account, is not encrypted, is never uploaded, and each line is kept for 180 days. The same dialog turns history off or deletes the file.

The butler's window sums up the last seven days of it for each app. You can also query it directly. A local build uses `dev.smart.HarnessDesk.local` in the path.

```sh
sqlite3 ~/Library/Application\ Support/dev.smart.HarnessDesk/usage.sqlite \
  "SELECT datetime(at,'unixepoch','localtime'), kind, app, session, proposed FROM events ORDER BY id DESC LIMIT 20"
```

What is recorded about turns depends on the signals each client leaves on disk:

| App | Turn events |
| --- | --- |
| ChatGPT / Codex | Start, permission requests and questions, end and abort of top-level sessions. |
| Claude | Permission requests, questions and ends. Starts and interrupted turns need **Claude Code 增强提醒**. |
| DeepSeek Harness | Start, permission requests and questions, end and stop. |
| Antigravity | Start, return to idle and termination. No permission requests or questions. |
| Other apps | App events only. |

A turn already running when recording begins has no start line, and nothing is known about the time Harness Desk was not running. The [privacy notes](PRIVACY.md) list every kind of line, the file location and the retention rules.

## Privacy and development

The app runs locally without telemetry. With the optional brain switched on, what you say to it goes to OpenAI through your own Codex command line. If you also let a decision model pick the apps, Harness Desk sends it to Google under your own API key. That is the only connection the app opens itself. With the optional waiting list, permission requests that fit rules you wrote can be allowed without asking. The rules and each request they allowed are written down on this Mac. Some files parsed in memory can contain prompts, responses and paths. Read [what the app accesses](PRIVACY.md) before using it.

[HarnessCore](Sources/HarnessCore) reads local signals and tracks unread sessions. Each supported client is one adapter in [Adapters](Sources/HarnessCore/Adapters): its name, what it covers, its hook settings, its session reader and, where it has them, its links for a new session with a task typed in and for an existing one. [HarnessDesk](Sources/HarnessDesk) contains the AppKit and SwiftUI interface. Use synthetic fixtures for bug reports and tests. Please keep chat logs, databases and credentials private.

See the [maintainer guide](docs/RELEASING.md) for signing, notarization and manual checks. The [MIT license](LICENSE) covers this project. Harness Desk is independent of the apps it lists.
