<h1 align="center">FocusBar</h1>
<p align="center">Dock your day at the edge of your Mac. Other windows make room, then move back when you tuck it away.</p>
<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-343d49?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/-Swift-c24729?style=flat-square">
  <img alt="Local-first" src="https://img.shields.io/badge/-Local--first-23644a?style=flat-square">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-465572?style=flat-square"></a>
</p>

<p align="center">
  <img src="assets/focusbar-preview.svg" width="100%" alt="FocusBar docked on the left of a Mac desktop. WHOOP scores, Big 3, Quick Tasks and Health Tasks beside a shifted window, with docked and tucked views.">
</p>

## Your day at a glance

- **Big 3** highlights the first unfinished priority with **NOW**. Add a “Done when” line to give it a clear finish. Check the circle to move to the next card.
- **Quick Tasks** keeps the next few errands in view. Click a row to check it off. Expand the list to see finished tasks and reopen them.
- **Health Tasks** shows the next reminder, a countdown, your full timeline, a steps ring and tonight’s sleep plan.
- **WHOOP** adds Recovery, Sleep and Strain above the list and adjusts morning reminders to your recorded wake time. Without a connection the header stays out of the way.
- **Optional Notion sync** imports tasks and can send checkbox changes back. The sidebar works offline without either service.

## 60-second install

You need **macOS 13.0 or later** and **Xcode Command Line Tools**. If needed, run `xcode-select --install` and finish the installer first.

```sh
git clone https://github.com/liamthomas9000/focusbar-oss.git
cd focusbar-oss
./build.sh
open build/FocusBar.app
```

Look for **◧** in the menu bar. A fresh install starts with three example priorities, three quick tasks and five daily reminders. The illustration uses sample readings. No health measurements ship with the app.

**Want other windows to make room?** Allow FocusBar in **System Settings → Privacy & Security → Accessibility**, then relaunch. The 200-point sidebar moves or resizes ordinary windows on its display. It skips minimized and full-screen windows. When you tuck, change sides or quit, it restores windows still where it put them. Some apps limit resizing. You can decline access and use the sidebar without window movement.

## Controls

| To do this | Use this |
| --- | --- |
| Add or replace an item | Click **+** beside the section. Enter a title and press Return. For Health Tasks, choose a time. If Big 3 is full, remove one first. |
| Remove an item | In edit mode, click **×** on the row. This removes it locally right away. Click **×** in the heading to finish editing. |
| Tuck or reopen | Click the dotted handle. Tucking pauses the clock until you reopen. |
| Change edges or displays | Drag the handle to either edge on any screen, or use **◧ → Screen** and the edge command. |
| Review reminders | Click **Full day** for all times and checkmarks. |
| Refresh or customize | Choose **◧ → Reload** or **Open data folder**. Saved file changes also refresh the open bar automatically. |

Local checks reset at **04:00**. Titles stay until you remove them. Previously saved checklists open in Quick Tasks with existing marks intact. Notion tasks follow their remote checkboxes.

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

## WHOOP watch data

The included [WHOOP helper](whoop_pull.py) uses the Python 3 standard library. Run the commands from the project folder. Use your own WHOOP account and keep credentials outside the checkout.

1. [Create a WHOOP developer app](https://developer.whoop.com/docs/developing/getting-started/). Register the callback URL of your OAuth client.
2. Follow [WHOOP’s authorization code flow](https://developer.whoop.com/docs/developing/oauth/) to authorize your account and exchange the code. Request `offline read:recovery read:sleep read:cycles` for refresh access and the [three scores](https://developer.whoop.com/api/).
3. After the first launch, create a private file and open it in your editor.

```sh
(umask 077 && touch ~/.config/focusbar/whoop.json)
chmod 600 ~/.config/focusbar/whoop.json
open -e ~/.config/focusbar/whoop.json
```

Fill in the three empty values, save as plain text and close the editor.

```json
{
  "client_id": "",
  "client_secret": "",
  "refresh_token": ""
}
```

Run `/usr/bin/python3 -B whoop_pull.py`. The app reads the scores from `whoop.local.json`. A failed pull keeps the last good reading and shows a warning. A missing configuration exits quietly.

You can also supply `WHOOP_CLIENT_ID`, `WHOOP_CLIENT_SECRET` and `WHOOP_REFRESH_TOKEN` through the environment, or use `WHOOP_ACCESS_TOKEN` alone for a short test. File values take priority. Each new refresh token replaces the previous one in `whoop.json`. Use the file for scheduled pulls because a login agent does not inherit your shell variables.

<details>
<summary><strong>Refresh WHOOP every 30 minutes</strong></summary>

Keep this checkout in place. The agent runs at load and every 30 minutes. Install it once from the project folder.

```sh
agent="$HOME/Library/LaunchAgents/com.focusbar.whoop.plist"
mkdir -p "$HOME/Library/LaunchAgents" &&
  cp -n com.focusbar.whoop.plist.example "$agent" &&
  plutil -replace ProgramArguments.2 -string "$PWD/whoop_pull.py" "$agent" &&
  launchctl bootstrap "gui/$(id -u)" "$agent"
```

To stop, run `launchctl bootout "gui/$(id -u)/com.focusbar.whoop"` and delete the installed plist. To disconnect, revoke the connection in WHOOP and remove `whoop.json` and `whoop.local.json` from the data folder.

</details>

## Optional Notion sync

1. Connect a dedicated Notion task database to your integration. Grant read access for imports. Use a title column and a checkbox column. Copy its [data source ID](https://developers.notion.com/reference/query-a-data-source).
2. After launching FocusBar, copy the [disabled example](extras/config.example.json) into the data folder. Set `enabled` to `true`, enter the data source ID and match the column names exactly.
3. Supply `NOTION_TOKEN` through your environment or put a `token` field inside the private `notion` object. Test the mapping, then import.

```sh
(umask 077 && cp -n extras/config.example.json ~/.config/focusbar/config.json)
chmod 600 ~/.config/focusbar/config.json
open -e ~/.config/focusbar/config.json
```

Save the file as plain text, then run each command separately.

```sh
DRY_RUN=1 ./notion_sync.sh
./notion_sync.sh
```

Run again whenever you want to sync. **import** brings all named pages into Quick Tasks and refreshes their titles and checks. It never writes to Notion. **two-way** also sends deliberate [checkbox changes](https://developers.notion.com/reference/patch-page) back to linked pages. Enable that direction only after granting update access. Pending local checks win in this mode. Sync never creates or deletes remote pages, sends health data or matches by title. Removing a linked task locally leaves its source page intact, so the next run imports it again.

Environment overrides are `NOTION_ENABLED=1`, `NOTION_DATA_SOURCE_ID`, `NOTION_TITLE_PROPERTY`, `NOTION_DONE_PROPERTY`, `NOTION_DIRECTION` and `NOTION_TOKEN`.

## Local data and privacy

The Swift app loads only its bundled WebKit page. Only the optional helpers contact their respective services. The folder `~/.config/focusbar/` uses mode `0700` and its data files use `0600`. These are plain text files accessible to apps running as you. Keep them out of source control.

| File | Contents |
| --- | --- |
| `tasks.json` | Priorities and quick tasks with stable IDs. Use `[]` for an empty list. |
| `health.json` | Editable timeline, sleep plan, caffeine cutoff and step goals. Use a time such as `12:30`, `wake+15` or `bed-30`. |
| `ticks.json` | Health checkmarks for up to 21 days. |
| `steps.txt` | Optional daily count as a number. The ring uses the newer local or WHOOP reading when available. |
| `prefs.json` | Edge, screen and open state. |
| `whoop.json`, `whoop.local.json` | Optional private OAuth settings and separate health readings. |
| `config.json`, `sync.json` | Optional Notion settings and latest sync status. |

Back up files before editing. Missing task and health files are seeded again. Invalid task data is preserved for repair.

<details>
<summary><strong>Build details and local checks</strong></summary>

The build targets macOS 13.0 for the current architecture and applies an ad hoc signature. Set `BUILD_DIR` to change the output folder. Choose **◧ → Quit FocusBar** before rebuilding.

From a logged-in Mac desktop, run the checks in the project folder.

```sh
bash tests/check.sh
```

Checks use temporary files, a hidden WebKit view, simulated window changes and offline API fixtures. They verify private storage, failed saves, page restrictions, the ad hoc signature and the minimum macOS version.

</details>

## MIT License

[MIT](LICENSE) © 2026 FocusBar Contributors
