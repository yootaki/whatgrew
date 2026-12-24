<h1 align="center">WhatGrew</h1>

<p align="center"><strong>See which developer tools grew on your Mac, and tidy up what you can rebuild.</strong></p>

<p align="center">
  <strong>English</strong> · <a href="docs/README.ja.md">日本語</a>
</p>

<p align="center"><img src="docs/menu.png" width="320" alt="WhatGrew menu showing 4.2 GB of growth over seven days"></p>

A small cat in a box sits in your menu bar and watches how much space Xcode, npm, Gradle, Ollama and other developer tools use. Open it to see **what grew over the past 7 days**, then move the caches you can rebuild to the Trash. You have 15 seconds to undo. WhatGrew rescans once the last Undo period ends, or right after deleting a simulator. You can keep cleaning up while it scans.

WhatGrew shares its cat, colors and four time-of-day themes with [Pomemo Notch](https://github.com/yootaki/pomemo-notch), a focus timer for your Mac’s notch.

While running, WhatGrew appears in the Dock and menu bar. Click the gear or press **⌘,** to match the Dock icon to the theme or keep it white or black. See the [almost design system](docs/almost.md).

<p align="center"><img src="docs/window.png" width="640" alt="WhatGrew window listing tools by size, with a Trash button for each rebuildable cache"></p>

<p align="center"><sub>Sizes in the screenshots are sample data.</sub></p>

## Build from source

**macOS 14+** · Swift 5.9+ · Xcode or Command Line Tools. There are no third-party dependencies, accounts or API keys.

```sh
git clone https://github.com/yootaki/whatgrew.git
cd whatgrew
sh bundle.sh
open .build/WhatGrew.app
```

Click the cat in the menu bar, then **↗** to open the window. The script signs the app locally with an ad hoc signature. It is not notarized by Apple. If an older copy (or Omoi, its former name) is running from another folder, quit it first because both use the same history and settings.

To make a DMG for local testing, see [Install and distribute](docs/distribution.md) (Japanese).

To start WhatGrew in the menu bar when you sign in, turn on **… → Open at Login**. It’s off by default.

## What you can remove

| Label | Examples | What you can do |
| --- | --- | --- |
| **Rebuildable** | Xcode DerivedData, uv, npm, npx, Gradle | Move one or all to the Trash |
| **Review** | Ollama models, Codex worktrees | Read why it grew and what you would lose |
| **Protected** | SSH keys, Claude settings and credentials | Nothing. These have no remove button |

The first launch lets you practice with a sample file. After that, rebuildable items go to the Trash without a confirmation, so finish any work in the related tool first. Press **Undo** or <kbd>⌘</kbd> <kbd>Z</kbd> within 15 seconds to put them back. Free space increases after you empty the Trash. In the menu, **Select items** keeps the remaining items visible even after the 15-second Undo period ends.

### Developer files

Open **Developer files** at the top of the list to clean up leftovers from older projects. You can also choose **Rescan** after the Undo period ends.

To search more projects, choose **Folders… → Add…** and select a folder directly inside your home folder. WhatGrew checks each project inside it for `.claude/worktrees`. Symbolic links and folders with names starting with a dot are excluded. Adding or removing a search folder triggers a scan. **Remove** leaves the folder and its files in place.

<p align="center"><img src="docs/developer-files.png" width="560" alt="Developer files sheet with old build outputs and a simulator"></p>

| Item | When it appears | How it is removed |
| --- | --- | --- |
| Build outputs in Git worktrees: `build`, `.dart_tool`, `ios/Pods`, `android/.gradle` | Ignored by Git, no files that Git tracks or your ignore rules keep, and no source (submodules included) or output changed in the past 24 hours | To the Trash, one by one or together. Undo for 15 seconds |
| Xcode `Build` folders in DerivedData | Nothing changed in the past 24 hours | Same as above |
| Xcode simulators | Shut down and last used at least 24 hours ago | Deleted one at a time after a confirmation. **Its apps and data are deleted too, and this cannot be undone** |

WhatGrew checks every condition again just before it removes anything. If something changed or is in use, the item stays where it is.

## Keyboard

| Key | Action |
| --- | --- |
| <kbd>↑</kbd> <kbd>↓</kbd> | Select an item |
| <kbd>Return</kbd> | With focus in the list, move the selected rebuildable item to the Trash or expand its details for review |
| <kbd>⌘</kbd> <kbd>Z</kbd> | Undo the last move |
| <kbd>⌘</kbd> <kbd>R</kbd> | Scan again |
| <kbd>⌘</kbd> <kbd>C</kbd> | Copy a log with paths hidden |

Themes, language (English or Japanese), sound and haptics are in the **…** menu.

## Privacy

Measurements stay in a SQLite file on your Mac. WhatGrew makes no network requests and never removes anything on its own.

If you want a second opinion, **Ask AI** (✦) copies a request for Claude, ChatGPT or Grok. You paste it yourself. The request contains tool names, sizes, 7-day changes and rebuild costs, but no file paths or project names. Developer files, npx and Gradle are left out. The **Copy AI log with full paths** button does include your paths, so keep that log on your Mac.

<details>
<summary><strong>Use it from Codex or Claude Code</strong></summary>

1. Run `sh bundle.sh`, then `sh install-agent.sh`. This links the `whatgrew` command to `~/.local/bin` and the skill to `~/.agents/skills` and `~/.claude/skills`. Existing files are not overwritten. Keep the cloned folder in place.
2. In the **…** menu, turn on **Allow local AI commands**. While it is on, processes in your login session can read the information listed above.
3. Ask your agent to “tidy up with WhatGrew today, but keep Xcode”. Its suggestions appear in WhatGrew, and you decide whether to move them.

```sh
~/.local/bin/whatgrew --daily-plan
~/.local/bin/whatgrew --review "$plan_id" uv npm
```

Neither command can scan or move files. Status values and expiry rules are in the [Japanese README](docs/README.ja.md#エージェント用コマンド).

</details>

<details>
<summary><strong>How it measures and protects files</strong></summary>

- The 7-day change compares the latest scan with the oldest comparable one in the past 168 hours. WhatGrew scans at launch, every 24 hours, after cleanup and when you ask. The chart includes caches that dropped to zero after cleanup.
- If WhatGrew can’t read or save history, it still shows current sizes and developer files. A notice replaces the changes and chart until the next scan. WhatGrew never deletes the history file automatically.
- Unreadable locations in the developer file search count as skipped. If Git fails or times out while checking build outputs, WhatGrew counts the worktree once. Items whose usage can’t be checked also count, but items in use don’t. Tracked outputs and outputs Git doesn’t ignore don’t count as skipped. Open ⓘ in the menu or hover over the skipped count to see which items were skipped and why. You can quit during a scan. WhatGrew waits while moving or restoring files, deleting a simulator, or offering Undo.
- Sizes count allocated blocks, and hard links within one item count once. APFS clones can make the space you get back smaller than shown.
- WhatGrew checks folder identity (device and inode), open files and protected names such as `.env` and `.git`. Just before moving a folder, it checks open paths again with `lsof`. The folder stays in place if a check fails or times out (30 seconds per Git command, 60 seconds for the initial `lsof` check and 5 seconds for the final check). A file opened after the final check may be missed.
- If a protected file is mixed into the npx or Gradle cache, WhatGrew offers the clean subfolders of 50 MB or more, up to 12 per cache.
- Developer files may already be counted in another item, so they are not added to the total.
- Worktrees are searched in `~/worktrees`, `~/.codex/worktrees`, `~/.t3/worktrees` and the `.claude/worktrees` folder of projects in `~/development` and `~/dev`. Use **Developer files → Folders…** to add search folders. Items in `~/.claude/worktrees` are shown for review only.
- After you move some files and restart WhatGrew, other leftovers in the same folder may stay off the list for up to 24 hours because the folder itself has just changed. Xcode DerivedData as a whole may also be unavailable for bulk cleanup during that time.

</details>

<details>
<summary><strong>Development</strong></summary>

```sh
swift build
swift test
```

The tests move temporary files to the real Trash and never empty it. Set `WHATGREW_TEST_OUTPUT="$PWD/.build"` to save screenshots with sample sizes. The icon and cat frames come from `python3 Packaging/icon.py` (requires Pillow).

When [reporting a bug](https://github.com/yootaki/whatgrew/issues), include your macOS version and steps to reproduce it. Do not paste logs with full paths or credentials.

</details>

---

[MIT License](LICENSE) · © 2026 yootaki
