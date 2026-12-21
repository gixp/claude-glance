<p align="center">
  <img src="docs/logo.png" width="128" alt="Claude Glance logo">
</p>

<h1 align="center">Claude Glance</h1>

<p align="center">Progress rings for your Claude Code chats, right on the desktop.</p>

A tiny macOS overlay that shows what your **Claude Code chats in the Claude desktop app** are doing, so you don't have to keep switching back to check whether a 20-minute task is finished.

Each running chat gets a progress ring in a corner of the screen. Hover a ring to see the chat's details on a Liquid Glass card, click it to jump straight into that chat.

<p align="center">
  <img src="docs/rings.png" width="520" alt="Progress rings with a hover card">
</p>

## What it shows

| Ring | Meaning |
|---|---|
| Coral arc filling up, `42%` inside | The chat is working and has a task list. The arc and the number are the share of its steps that are done. |
| Coral arc spinning | The chat is working without a task list, so the progress can't be measured. A number inside is how many subagents are running. |
| Orange ring with a speech bubble | The chat needs you: a question, a plan to approve, or its answer ended with a question. |
| Green ring with ✓ | The chat is done. It disappears once you open that chat. |

Hovering a ring opens a card with:

1. what the chat is doing right now (the current step of its task list, the current tool, or the subagent's job);
2. what it needs from you, only when it needs something;
3. a badge with the chat's title and project folder;
4. how long it has been working.

The ring at the end of the column lines its card up with the screen edge; in the middle of the screen every card is centred on its ring.

A chat whose main turn has ended but whose **subagents are still running** stays "working" until the last subagent finishes.

The overlay hides while Claude itself is in front, and shows again when you switch to another app.

## Layouts

<p align="center">
  <img src="docs/card.png" width="420" alt="Chat cards in the style of the macOS low-battery alert">
</p>

- **Cards ↔ rings** (default): one element per chat that changes shape. On the desktop (Finder in front with no Finder window open) each chat is a card; in any app the cards fold into their rings, and hovering a ring unfolds just that card. The stack lives in one of the four screen corners (bottom-left by default): hold **Command**, drag it, and it snaps to the nearest corner. It grows away from the corner. By default the ring is on the side away from the screen edge (cards at the left edge have the ring on the right); a folding card slides its ring into the corner.
- **Rings only**: a column of rings, bottom-right corner.
- **Cards only**: the stack of chat cards, shown only while you are on the desktop; nothing over your apps.

Hold **Command** and drag the rings or the card to move them; without Command a click opens the chat. Near the bottom of the screen the ring column grows upward, near the top downward; in the right half the hover card opens to the left, in the left half to the right. Finished chats disappear from both once you open them.

## Settings

Open them from the menu bar icon, by right-clicking a ring or the card, or by launching the app again.

<p align="center">
  <img src="docs/settings.png" width="420" alt="Settings window">
</p>

- **View**: layout, position reset, ring size, percentage size, ring thickness, card width, card text size, which side of the card the ring is on (auto = away from the screen edge, left, right), card ring size and thickness, card corner radius on the text side, menu bar icon
- **Colours**: one colour per state (working, needs you, done). Each shows its current colour; "Change colour" opens presets plus hue, saturation and brightness strips
- **Behaviour**: show on top of Claude itself (on by default), show finished chats and when to remove them, interface language, open at login

The interface follows the system language (Russian or English) unless you pick one in Settings.

## Requirements

- macOS 26 or later on Apple silicon (it uses the native Liquid Glass API)
- the Claude desktop app with Claude Code sessions
- Xcode Command Line Tools to build: `xcode-select --install`

## Install

```bash
git clone https://github.com/gixp/claude-glance.git
cd claude-glance
./install.sh
```

`install.sh` builds the app into `~/Applications/ClaudeGlance.app`, adds a LaunchAgent so it starts at login, and starts it. To remove everything: `./uninstall.sh`.

There is also a prebuilt zip on the [Releases](https://github.com/gixp/claude-glance/releases) page. It is signed ad hoc, not notarized, so macOS will block it on first launch: right-click the app and choose **Open**, or run `xattr -dr com.apple.quarantine ClaudeGlance.app`.

## How it works

It only **reads** files that already exist on your Mac. It changes nothing in Claude and sends nothing anywhere.

- `~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json`: the desktop app's record of each Code session: title, folder, and whether a turn is open.
- `~/.claude/projects/<project>/<session>.jsonl`: the session transcript. The tail tells which tool is running, whether a question is waiting, and the task list (`update_plan` calls) the percentage comes from.
- `~/.claude/projects/<project>/<session>/subagents/*.meta.json`: subagents still running have no `"finished": true` yet.

Clicking a ring opens `claude://code/continue?session=<id>`, the same link the desktop app uses.

These files are internal to the Claude desktop app and not a public API. An update of the app can change them and break the overlay.

## Development

```bash
./build.sh                          # build into ~/Applications
./build/ClaudeGlance --dump    # print what the app currently sees
```

Environment variables for testing with fake data:

| Variable | Effect |
|---|---|
| `CG_SESSIONS_ROOT`, `CG_PROJECTS_ROOT` | read sessions and transcripts from other folders |
| `CG_FORCE_SHOW=1` | show even while Claude is in front |
| `CG_LAYOUT=rings\|card` | layout for this run |
| `CG_LANG=en\|ru` | interface language |
| `CG_HOVER=<session id>` | open the hover card of that chat |

The icon is drawn by `tools/make-icon.swift`.

Sources: `Sources/main.swift` (reading Claude's state, status logic), `Sources/Views.swift` (rings, cards, progress bars), `Sources/App.swift` (windows and placement), `Sources/Settings.swift` (settings, settings window, menu bar icon).

## На русском

Маленькая утилита для macOS: показывает, что делают чаты Claude Code в десктопном приложении Claude. Каждый работающий чат это кольцо в углу экрана. Если у чата есть список задач, кольцо заполняется и внутри процент; если нет, кольцо крутится, а внутри число работающих субагентов. Наведение показывает карточку с текущим шагом, что нужно от тебя, названием чата и временем работы. Клик открывает этот чат. Пока Claude на переднем плане, кольца спрятаны.

Установка: `./install.sh`, удаление: `./uninstall.sh`. Нужны macOS 26+ на Apple silicon и Command Line Tools.

---

Not affiliated with or endorsed by Anthropic. "Claude" is a trademark of Anthropic.

License: MIT.
