<h1 align="center">FocusBar</h1>
<p align="center">Keep your checklist at the edge of your Mac screen. Tuck it away with one click.</p>
<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-343d49?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/-Swift-c24729?style=flat-square">
  <img alt="Local-first" src="https://img.shields.io/badge/-Local--first-23644a?style=flat-square">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-465572?style=flat-square"></a>
</p>

<p align="center">
  <img src="assets/focusbar-preview.svg" width="100%" alt="FocusBar docked on the left of a Mac desktop. One of three example tasks is complete, with a progress bar above the list.">
</p>

## Why FocusBar

- **Stay in view.** Dock your list on either edge of any display. Tuck it into a small tab when you want the space back.
- **Built for macOS.** A native Swift panel uses the Mac’s built-in WebKit to show your list.
- **Local-first.** Your Mac keeps tasks and preferences in owner-only JSON files (`0600`) inside a private folder (`0700`).
- **No sign-up.** No account, subscription or internet connection required to use the app.

## 60-Second Install

You need **macOS 13.0 or later** and **Xcode Command Line Tools**. If the tools are missing, run `xcode-select --install` and finish the installer first.

```sh
git clone https://github.com/liamthomas9000/focusbar-oss.git
cd focusbar-oss
./build.sh
open build/FocusBar.app
```

Look for **◧** in the menu bar. On first launch, three starter tasks walk you through the controls.

<details>
<summary><strong>Start at login (optional)</strong></summary>

Add `build/FocusBar.app` to **Login Items** in System Settings. Keep the app in that location.

If you prefer a LaunchAgent, use the commands below from the project folder after a default build. Choose just one login method.

```sh
agent="$HOME/Library/LaunchAgents/com.focusbar.app.plist"
mkdir -p "$HOME/Library/LaunchAgents" &&
  cp -n com.focusbar.app.plist.example "$agent" &&
  plutil -replace ProgramArguments.1 -string "$PWD/build/FocusBar.app" "$agent" &&
  launchctl bootstrap "gui/$(id -u)" "$agent"
```

To remove the LaunchAgent, run `launchctl bootout "gui/$(id -u)/com.focusbar.app"` and delete `~/Library/LaunchAgents/com.focusbar.app.plist`.

</details>

## How It Works & Controls

| Action | Control |
| --- | --- |
| Add a task | Type in **Add a task** and press <kbd>Return</kbd> or click **+**. |
| Mark it done or reopen it | Click the task title. The count and progress bar update with the list. |
| Delete a task | Click **×**. Deletion is immediate. |
| Tuck or reopen the list | Click **↔** to tuck it away. Click the two-dot tab to bring it back. |
| Change edges or displays | Drag the dotted grip and release near the edge you want. You can also choose a side or **Screen** from **◧**. |
| Find your files | Choose **◧ → Open data folder** to open `~/.config/focusbar/`. |

**Want other windows to make room?** Give FocusBar access in **System Settings → Privacy & Security → Accessibility**, then relaunch. When you tuck the bar or quit, FocusBar tries to restore only the windows still at the size and position it set. The checklist works without this permission.

## Optional Integrations

[`extras/config.example.json`](extras/config.example.json) contains two disabled templates for your own scripts. FocusBar never reads this file. No connectors or credentials are bundled.

- **Notion** maps a title and checkbox to a task and its completion state. Keep each task’s UUID stable across imports.
- **WHOOP** names a metric and a separate output file. Health data stays out of the checklist.

If you write a script, copy the example to `~/.config/focusbar/config.json` and enable only the section you need. Have the script read credentials from the named environment variables.

## Privacy & Security

FocusBar loads its interface from the app bundle and makes no network requests. The files in `~/.config/focusbar/` are plain text. Other apps running under your account can read them.

| File | Contents |
| --- | --- |
| `tasks.json` | An array of tasks, each with a unique UUID string (`id`), a `title` string and a `done` boolean. |
| `prefs.json` | The selected edge, display preference and whether the bar is open. |

Quit FocusBar and back up your list before editing or importing tasks. Use `[]` for an empty list. If the file is missing, FocusBar recreates the three starter tasks.

<details>
<summary><strong>Build details and local checks</strong></summary>

The build targets macOS 13.0 for the current architecture and applies an ad hoc signature. Set `BUILD_DIR` to change the output folder. Choose **◧ → Quit FocusBar** before rebuilding.

From a logged-in Mac desktop, run the checks in the project folder.

```sh
bash tests/check.sh
```

The checks use temporary files, a hidden WebKit view and simulated window changes. They also build the app in a temporary directory and verify its minimum macOS version.

</details>

## MIT License

[MIT](LICENSE) © 2026 FocusBar Contributors
