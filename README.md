# AI Usage

A native SwiftUI dashboard and menu bar utility for checking AI subscription usage. It runs locally on macOS 14 or later. It builds for the Mac's native architecture, and the included dependency setup targets Apple Silicon.

## Install and run

From the project directory, with Xcode or Swift 6 command-line tools available:

```sh
make setup
make run
```

`make setup` downloads the official CodexBar CLI v0.85.0 into the project’s ignored `.tools` directory and verifies its SHA-256. The build includes that copy when present. An existing CodexBar CLI in Homebrew, `/usr/local/bin`, or `~/.local/bin`, or its app under Applications, also works when the packaged copy is absent. Use a recent release with the Gemini app web source. To build against an independently updated CodexBar, move the project-local `.tools/codexbar-0.85.0` directory aside and rebuild.

```sh
make install                        # installs to ~/Applications
open "$HOME/Applications/AI Usage.app"
make test
```

`make build` creates an ad hoc-signed `dist/AI Usage.app`. You can choose an installation destination with `make install APPLICATIONS_DIR=/path/to/Applications`. Quit the old copy before installing an update. `make clean` removes build products and leaves the downloaded dependency and preferences available.

## Provider setup and quota scope

| Card | CodexBar source | What it measures | How to connect |
| --- | --- | --- | --- |
| ChatGPT | `codex --source oauth` | The allowance returned by Codex's signed-in usage endpoint, including named model-specific windows when supplied. OpenAI documents shared Work/Codex allowances and a December rollout for eligible ChatGPT usage. The CodexBar payload does not identify rollout status or enumerate separate consumer feature limits, so the dashboard labels the data “Codex-reported allowance.” | Run `codex login` and choose **Sign in with ChatGPT**. |
| Claude | `claude --source oauth`, then `--source cli` through Claude Code if authentication or quota data is unavailable, with `--source web` as a final fallback | Claude and Claude Code share the subscription allowance. Common Pro windows are the five-hour session and all-model weekly quota. Additional model windows appear when CodexBar supplies them. | Run `claude auth login` with the Claude subscription account, or sign in to claude.ai in a CodexBar-supported browser. If browser import is unavailable, use CodexBar’s Claude web connection settings. |
| Gemini | `gemini --source web` | Usage limits shown by the consumer Gemini app for the browser account. Gemini CLI, Code Assist, and Antigravity have separate quotas. | Sign in at [Gemini usage](https://gemini.google.com/usage) with the intended Google account. If CodexBar cannot import that session, use **CodexBar → Settings → Providers → Gemini → Gemini app** and its cookie settings. |

Select **Settings → Providers** to see connection status, open provider usage pages, or enable and disable monitoring. For a browser with multiple signed-in accounts, verify the account in CodexBar and the provider’s usage page. The card uses the expected subscription tier when CodexBar does not provide a recognized tier. AI Usage never requests credentials directly. Keep any manual authentication material inside CodexBar’s own settings.

References for the retrieval methods and scope are [CodexBar CLI](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/cli.md), [Codex integration](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/codex.md), [Claude integration](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/claude.md), [Gemini integration](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/gemini.md), [OpenAI’s shared usage rules](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-usage-limits), and [Claude’s usage rules](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work).

## Using the app

- The inner ring shows the short-term window, and the outer ring shows the weekly window. Other reported limits appear as separate rows.
- Refresh runs at launch and every five minutes by default. Use **⌘R** or the Refresh button for an immediate check. The dashboard shows the latest successful source timestamp. A failed refresh keeps prior readings marked stale.
- **Reconnect Gemini** on the Gemini card opens the usage page and retries Gemini in the background for about a minute. If Google asks you to sign in or verify, complete that in the browser. A pinned connection opens the configured Chrome profile and account. After a successful refresh, AI Usage closes the Chrome tab it opened if macOS has granted it Automation access to Chrome.
- Double-click **Refresh Connections.command** in the project folder to launch AI Usage and retry every enabled provider. From Terminal, run `"./Refresh Connections.command"`. For an installed copy, pass its app path as the first argument. The script uses your existing sign-ins. If a provider asks you to sign in again, follow its instructions in **Settings → Providers**, then rerun the script.
- To pin a Gemini account, create `.tools/gemini-account.json` with content like `{"profile":"Default","slot":2,"email":"you@example.com"}`. The profile is the last component of **Profile Path** at `chrome://version`. The slot is the number in the Gemini usage URL, such as `2` in `/u/2/usage`, or `0` for the primary account. Run `make setup` if the bundled CLI is missing, then run `make build` and relaunch AI Usage. The tracker checks the email on the Gemini usage page before reading that account's quotas.
- To grant Chrome Safe Storage access for that connection, run `"./Refresh Connections.command" --reconnect-gemini`. Choose **Always Allow** in the macOS prompt to enable background refreshes.
- If AI Usage reports **Chrome access required**, open **AI Usage Settings → Providers → Gemini → Choose Chrome Folder** and grant access to the Chrome folder. You can also enable **Google Chrome** under **System Settings → Privacy & Security → Files & Folders → AI Usage**.
- For local builds that need to retain macOS privacy grants across updates, put your Apple Development signing identity from `security find-identity -v -p codesigning` in `.tools/signing-identity`. Rebuild with the same identity each time. macOS may ask for Chrome access again when you switch from ad hoc signing.
- Reset countdowns update from the local clock. **Reset due** means the reported timestamp has passed. The next provider refresh supplies the new measurement.
- Use **⌘,** for Settings, **⌘1** for the dashboard, and **⌘W** to close it. Monitoring continues through the menu bar icon until you quit with **⌘Q** or the menu bar Quit button.
- Settings controls the refresh interval, percentage display, appearance, launch at login, menu-bar-only mode, and floating dashboard. Launch at login uses macOS Login Items. macOS may ask for approval in System Settings after you enable it.

## Architecture

`UsageCore` contains the provider interface, CodexBar adapter, normalized windows, countdowns, and atomic cache. `AIUsage` contains the SwiftUI views, concurrent refresh scheduler, and macOS window, login, and preference integration.

The scheduler coalesces overlapping refreshes by provider and applies bounded exponential backoff on errors. It honors rate-limit backoff during manual refreshes. Each CLI invocation has a deadline and an output size limit. Three independent provider requests can finish and update the dashboard separately.

Only normalized quota readings and timestamps are stored in `~/Library/Application Support/AI Usage/usage-v1.json`. The app discards CLI stderr and does not log stdout, account details, cookies, or tokens. It uses provider usage requests through CodexBar and makes no inference calls. Provider changes may make windows temporarily unavailable until CodexBar updates its integration. Unit tests use local fixtures and make no network requests.

Provider marks come from the [CodexBar artwork](https://github.com/steipete/CodexBar/tree/main/Sources/CodexBar/Resources), with attribution in [CodexBar-LICENSE](Resources/CodexBar-LICENSE). Provider names and logos belong to their respective owners.
