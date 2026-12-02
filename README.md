# Launcher

Launcher is a macOS launcher for Alfred-format workflows, web search, and calculation. It runs your existing Alfred workflows from their `info.plist` files, so you don't rewrite them. You create and edit workflows in a visual editor like Alfred's.

## Install

```sh
make install
```

`make install` builds `build/Launcher.app`, copies it to `~/Applications`, and opens it. Launcher runs as a magnifying-glass icon in the menu bar, with no Dock icon.

On first launch, Launcher reads your Alfred preferences and writes `~/.config/launcher/config.json`. It imports your hotkey, web searches, fallback searches, terminal app, and workflow folder.

Alfred and Launcher can't hold the same hotkey. Quit Alfred before you use `⌘Space`, or set a different hotkey in **Settings**.

macOS asks for permission the first time Launcher needs it:

- **Documents folder**: Launcher reads workflows in `~/Documents/service`.
- **Automation**: workflows control iTerm, Terminal, and System Events.
- **Accessibility**: workflows that move windows through System Events need it.

## Use

| Key | Action |
| --- | --- |
| `⌘Space` (configurable) | Show or hide the launcher. |
| `↑` `↓` | Move the selection. |
| `Return` | Run the selected result. |
| `Tab` | Complete the selected keyword. |
| `⌘1` to `⌘9` | Run result 1 to 9. |
| `⌘,` | Open **Settings**. |
| `Esc` | Leave a workflow step, or close the launcher. |

Type a web search keyword, a space, and the search text. For example, `gg swift actors` opens Google. If no keyword matches, Launcher shows your fallback searches for the whole query.

Type a URL or a domain such as `github.com/apple` and press Return to open it. `localhost:3000` and IP addresses open over `http`.

Type a math expression such as `12*(3+4)` to see the result, and press Return to copy it. Start with `=` to force calculation, as in `=pi` or `=42`. The calculator supports `+ - * / % ^`, parentheses, `pi`, `e`, and the functions `sqrt`, `abs`, `round`, `floor`, `ceil`, `ln`, `log`, `log2`, `exp`, `sin`, `cos`, `tan`, `asin`, `acos`, and `atan`.

## Settings

Press `⌘,` in the launcher, or choose **Settings…** from the menu bar icon. Launcher saves every change to `config.json` and applies it right away.

- **General**: hotkey, terminal app for Terminal Command actions, result count, and launch at login.
- **Web Search**: icon, keyword, title, URL, on, and fallback for each search. Put `{query}` in the URL where the search text goes. A URL without `{query}` opens when you type the keyword. Fallbacks appear in table order.
- **Workflows**: the visual workflow editor. See [Edit workflows](#edit-workflows).

Each web search shows Alfred's icon for it when Alfred has one. Launcher copies those icons into `~/Library/Application Support/Launcher/Icons`. Other searches show the site's own icon, which Launcher downloads once from that site. Click an icon in **Web Search** to choose your own image. Right-click it and choose **Use the Site's Icon** to undo that.

## Edit workflows

Open **Settings**, then **Workflows**. The sidebar lists every workflow. The canvas shows the selected workflow's objects and connections.

- To create a workflow, click **+** under the sidebar. Launcher saves it in the first workflow folder.
- To add an object, click **+** above the canvas and choose a type.
- To connect two objects, drag from the blue dot on the right of one object to the other object.
- To edit an object, double-click it.
- To remove a connection or an object, right-click the object.
- To change the workflow folders, click the folder button under the sidebar.

Launcher saves each change to the workflow's `info.plist` right away. It keeps keys it doesn't edit, so Alfred can still open the workflow.

## Supported workflow objects

Launcher runs these Alfred workflow objects:

| Object | Notes |
| --- | --- |
| Keyword | Argument required, optional, or none. |
| List Filter | Fuzzy filter over the static items. |
| Script Filter | Alfred JSON output, with item and top-level `variables`. A Script Filter without a keyword opens when a flow reaches it. |
| Conditional | Equal, not equal, greater, less, regex, contains, begins with, and ends with. |
| Arg and Vars | Sets the argument and variables. `{query}` and `{var:name}` work. |
| Run Script | bash, zsh, zsh `--no-rcs`, AppleScript, JXA, python3, ruby, perl, php, and an external file. |
| Open URL | `{query}` is URL-encoded unless the object turns encoding off. |
| Terminal Command | Runs in iTerm (new tab) or Terminal. |
| Post Notification | Uses `display notification`. |

Scripts get workflow variables and the `alfred_workflow_*` environment variables, and they run from the workflow folder. A script that runs `tell application id "com.runningwithcrayons.Alfred" to search "…"` reopens Launcher with that query.

Launcher doesn't support hotkey triggers, external triggers, modifier-key connections, or Script Filter `rerun`.

## Command line and URLs

`Launcher --query "<text>"` prints the results for a query and exits. Add `--perform N` to run result `N`.

```sh
~/Applications/Launcher.app/Contents/MacOS/Launcher --query "co tod"
```

These URLs control a running Launcher:

- `launcher://show` opens the launcher.
- `launcher://search?q=co%20` opens it with a query.
- `launcher://settings` opens **Settings**.
- `launcher://reload` reloads `config.json`.

## Develop

```sh
make test   # run the unit tests
make run    # build the app and open it with the launcher showing
```

The code is in two targets. `Sources/LauncherCore` holds the workflow engine, the config, and the Alfred importer, with tests in `Tests/LauncherCoreTests`. `Sources/Launcher` holds the AppKit and SwiftUI app.
