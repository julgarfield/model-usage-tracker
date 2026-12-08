# AI Usage

A desktop app for checking how much of your AI usage allowance you’ve used and when it resets. Use the dashboard, the macOS menu bar, or the Windows system tray.

- [Download for Mac](https://github.com/julgarfield/model-usage-tracker/releases/latest/download/AI-Usage-macOS.dmg) · [Mac installation guide](#install-on-a-mac)
- [Download for Windows](https://github.com/julgarfield/model-usage-tracker/releases/latest/download/AI-Usage-Windows-x64.zip) · [Windows installation guide](#install-on-windows)

You can download either installer without a GitHub account. [Releases and checksums](https://github.com/julgarfield/model-usage-tracker/releases/latest)

## Install on a Mac

You need **macOS 14 Sonoma or later**. The disk image works on both Intel and Apple silicon Macs. To check your version, open the Apple menu and choose **About This Mac**.

1. Double-click the **AI-Usage-macOS.dmg** file you received. It opens a window with the app, an Applications shortcut, and a **Start Here** guide. If the window doesn’t appear, choose **AI Usage** under **Locations** in Finder.
2. Drag **AI Usage** onto **Applications** in that window.
3. Open **Finder → Applications** and double-click **AI Usage**. You can eject the disk image after the app opens.

The disk image includes the usage helper. You don’t need GitHub, Terminal, Xcode, or a separate CodexBar installation to install AI Usage. If macOS says it can’t verify the app, the free build is ad hoc signed and has no Apple notarization. If you trust the copy you received, follow [Apple’s instructions for approving an app you trust](https://support.apple.com/en-us/102445).

### Connect your accounts on a Mac

1. Click the **gear icon → Providers** in AI Usage.
2. For ChatGPT, Claude, or Gemini, click **Open usage page** and sign in with your own account in Chrome. Return to AI Usage and click **Refresh Connections**.
3. To add a service like Cursor, GitHub Copilot, or Perplexity, click **Add Provider…** and search by name. If the provider needs additional setup, use its **Provider setup guide** link.
4. Set **Show on dashboard** and **Show in menu bar** independently for each provider. Clearing both stops monitoring that provider. **Remove** takes it off the list. You can add it again later.

To arrange the Mac dashboard, open **Settings → Layout**. Choose the number of columns or **Automatic**, turn on **Tight spacing** if you want more room, and set each card to **Standard**, **Wide**, or **Full row**. **Summary** shows the main limits without the gauge or extra limits. Use **Move Up** and **Move Down** to set the order. The dashboard uses fewer columns when the window narrows.

The ChatGPT card shows the allowance reported by Codex. If the browser connection is unavailable, use **Get the Codex app** in Providers and sign in there, or follow the [official Codex CLI setup](https://developers.openai.com/codex/cli). If Gemini stays stale, click **Reconnect Gemini** and finish any Google sign-in or verification in Chrome. If you’re signed into several Google accounts, check that the readings match the subscription you intended to connect. The [advanced setup](#advanced-local-setup) supports pinning a specific account in a local build.

## Install on Windows

Use the **AI-Usage-Windows-x64.zip** file you received. It’s built for **64-bit Windows 11**. To check your PC, open **Start**, search for **About your PC**, and look at **System type**. Windows 11 on Arm can run x64 apps through emulation. [Microsoft’s guide to x64 apps on Windows on Arm](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/deploy-overview)

1. In File Explorer, right-click **AI-Usage-Windows-x64.zip** and choose **Extract All**. Click **Extract**.
2. Open the extracted **AI Usage** folder and double-click **AI Usage.exe**. Windows may hide the `.exe` extension.
3. Keep the whole folder together. It includes the Windows usage helper, the app’s runtime, and a **Start Here** guide. You can move the entire folder to Documents or another location that’s easy to find.

Windows may show a SmartScreen prompt because the build is unsigned. Check that the ZIP came from someone you trust before deciding whether to open it. The app runs as your own Windows user and needs no administrator account.

### Connect your accounts on Windows

1. Open the service’s usage page in Firefox and sign in with your own account. Start with [ChatGPT’s Codex usage](https://chatgpt.com/codex/settings/usage), [Claude Usage](https://claude.ai/settings/usage), or [Gemini Usage](https://gemini.google.com/usage). Some Chrome and Edge sessions prevent third-party apps from reading their sign-in. [Get Firefox](https://www.mozilla.org/firefox/new/)
2. Return to AI Usage and click **Refresh**. If ChatGPT still asks for a sign-in, sign in to the [official Codex app](https://developers.openai.com/codex/app) and refresh. Signing in to [Claude Code](https://code.claude.com/docs/en/quickstart) can also connect Claude. For Gemini, use the account on the Gemini website that pays for the subscription.
3. In **Settings → Add Provider…**, search for another provider. **Open usage or setup page** opens the provider’s page or the backend setup guide. Some providers require their own app or authentication method.
4. Choose **Show on dashboard** and **Show in system tray** independently for each provider, then click **Save**. Clearing both stops monitoring that provider.

In **Settings**, choose **Dashboard columns** and **Tight spacing**. Set a provider’s **Card width** and **Card detail** in the table, or select its row and use **Move Up** and **Move Down**. **Summary** shows the first two limits without progress bars or extra limits. The dashboard uses fewer columns when the window narrows. Click **Save** to apply your layout.

Right-click the AI Usage icon near the Windows clock to view the system tray providers, refresh, open settings, or quit. If the icon is hidden, look under the up arrow. Closing the dashboard keeps AI Usage in the tray. When a failed refresh leaves Gemini stale, **Reconnect Gemini** opens its usage page and retries. Complete any Google prompt in the browser.

The Windows provider list comes from a pinned [Win-CodexBar](https://github.com/nesszer/Win-CodexBar/tree/9710bb1c6d48e364edd792e7ec22816250a8d5ab) build. The Windows and Mac catalogs and connection methods can differ. Windows measures the allowance reported by Codex, Claude usage, and Gemini’s browser subscription. A provider that returns only a balance can appear without a percentage quota.

## macOS provider setup and quota scope

| Card | CodexBar source | What it measures | How to connect |
| --- | --- | --- | --- |
| ChatGPT | `codex --source oauth`, then `--source web` if the local connection is unavailable | The allowance reported by Codex, including named model-specific windows when supplied. Separate ChatGPT limits may exist. | Sign in on the Codex usage page in Chrome, or use `codex login` with your ChatGPT account. |
| Claude | `claude --source oauth`, then `--source cli` through Claude Code if authentication or quota data is unavailable, with `--source web` as a final fallback | Claude and Claude Code share the subscription allowance. Common Pro windows are the five-hour session and all-model weekly quota. Additional model windows appear when CodexBar supplies them. | Run `claude auth login` with the Claude subscription account, or sign in to claude.ai in a CodexBar-supported browser. If browser import is unavailable, use CodexBar’s Claude web connection settings. |
| Gemini | `gemini --source web` | Usage limits shown by the consumer Gemini app for the browser account. Gemini CLI, Code Assist, and Antigravity have separate quotas. | Sign in at [Gemini usage](https://gemini.google.com/usage) with the intended Google account. If CodexBar cannot import that session, use **CodexBar → Settings → Providers → Gemini → Gemini app** and its cookie settings. |
| Added providers | The provider's configured or default CodexBar source | Percentage-based limits reported by the integration. Some services report API allowances or only a balance. A balance alone leaves the quota card unavailable. | Follow the [provider setup guide](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/providers.md). The sign-in method varies. |

The provider list comes from the bundled CodexBar registry and omits integrations that are known to send a model request to check limits. Browser sign-in works for some providers. Others need their own app, API credentials, or a CodexBar configuration. AI Usage never requests credentials directly. Keep any manual authentication material inside CodexBar’s own settings.

References for the retrieval methods and scope are [CodexBar CLI](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/cli.md), [Codex integration](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/codex.md), [Claude integration](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/claude.md), [Gemini integration](https://github.com/steipete/CodexBar/blob/v0.85.0/docs/gemini.md), [OpenAI’s shared usage rules](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-usage-limits), and [Claude’s usage rules](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work).

## Using the macOS app

- For ChatGPT, Claude, and Gemini, the inner ring shows the short-term window and the outer ring shows the weekly window. Added providers use the first two limits CodexBar reports. Other limits appear as separate rows.
- Refresh runs at launch and every five minutes by default. Use **⌘R** or the Refresh button for an immediate check. The dashboard shows the latest successful source timestamp. A failed refresh keeps prior readings marked stale.
- When a failed refresh leaves Gemini’s readings stale, **Reconnect Gemini** appears on its card. It opens the usage page and retries Gemini in the background for about a minute. If Google asks you to sign in or verify, complete that in the browser. A pinned connection opens the configured Chrome profile and account. After a successful refresh, AI Usage closes the Chrome tab it opened if macOS has granted it Automation access to Chrome.
- Reset countdowns update from the local clock. **Reset due** means the reported timestamp has passed. The next provider refresh supplies the new measurement.
- Use **⌘,** for Settings, **⌘1** for the dashboard, and **⌘W** to close it. Monitoring continues through the menu bar icon until you quit with **⌘Q** or the menu bar Quit button.
- Settings controls the refresh interval, percentage display, appearance, launch at login, menu-bar-only mode, and floating dashboard. Launch at login uses macOS Login Items. macOS may ask for approval in System Settings after you enable it.

## Build the macOS app

From the project folder in Terminal, with Xcode and Swift 6 available:

```sh
make setup
make run
make test
make package
```

`make setup` downloads the official CodexBar CLI v0.85.0 for your Mac and verifies the checksum. `make build` creates `dist/AI Usage.app`, and `make install` copies it to `~/Applications`. Quit AI Usage before replacing an installed copy.

`make package` builds the Intel and Apple silicon versions into one disk image and writes `dist/AI-Usage-macOS.dmg` and its SHA-256 checksum. Send the DMG itself. The package build uses its own output directory and leaves out local account pins, signing identities, credentials, preferences, and usage history.

### Advanced local setup

- If the project-local CodexBar CLI is absent from the app, AI Usage can find another installed CodexBar CLI or the CodexBar app. Use v0.85.0 or a compatible newer release.
- Double-click **Refresh Connections.command** in the project folder to launch AI Usage and retry every enabled provider. From Terminal, run `"./Refresh Connections.command"`. For an installed copy, pass its app path as the first argument. The script uses your existing sign-ins. If a provider asks you to sign in again, follow its instructions in **Settings → Providers**, then rerun the script.
- To pin a Gemini account, create `.tools/gemini-account.json` with content like `{"profile":"Default","slot":2,"email":"you@example.com"}`. The profile is the last component of **Profile Path** at `chrome://version`. The slot is the number in the Gemini usage URL, such as `2` in `/u/2/usage`, or `0` for the primary account. Run `make setup` if the bundled CLI is missing, then run `make build` and relaunch AI Usage. The tracker checks the email on the Gemini usage page before reading that account's quotas.
- To grant Chrome Safe Storage access for that connection, run `"./Refresh Connections.command" --reconnect-gemini`. Choose **Always Allow** in the macOS prompt to enable background refreshes.
- If AI Usage reports **Chrome access required**, open **AI Usage Settings → Providers → Gemini → Choose Chrome Folder** and grant access to the Chrome folder. You can also enable **Google Chrome** under **System Settings → Privacy & Security → Files & Folders → AI Usage**.
- For local builds that need to retain macOS privacy grants across updates, put your Apple Development signing identity from `security find-identity -v -p codesigning` in `.tools/signing-identity`. Rebuild with the same identity each time. macOS may ask for Chrome access again when you switch from ad hoc signing.

## Build and test the Windows app

`Windows/App` contains the Windows Forms dashboard and tray, `Windows/Core` handles the usage helper and normalized local data, and `Windows/Tests` covers data parsing, stale readings, and settings.

Install the .NET 10 SDK, Python 3.12 or later, and Rust. On Windows, add the x64 C++ tools and Windows SDK from Visual Studio Build Tools, then run these commands in its Developer PowerShell. The package script downloads the pinned helper source, verifies its checksum, and builds the helper alongside the Windows app.

```powershell
rustup target add x86_64-pc-windows-msvc
dotnet run --project Windows/Tests -c Release
python Windows/package.py
```

On a Mac, use the [llvm-mingw UCRT toolchain](https://github.com/mstorsjo/llvm-mingw/releases) and add the matching Rust target. Pass the path to the unpacked llvm-mingw directory.

```sh
rustup target add x86_64-pc-windows-gnullvm
dotnet run --project Windows/Tests -c Release
python3 Windows/package.py --mingw /path/to/llvm-mingw
```

The script writes `dist/AI-Usage-Windows-x64.zip` and its SHA-256 checksum. The [Windows workflow](.github/workflows/windows.yml) builds and launches the packaged app on a Windows runner, checks the bundled helper, and exercises the dashboard, tray, and settings with local test data. To test a real subscription, sign in on a Windows PC, refresh the app, and compare the reading with the provider’s usage page.

## Architecture

`Sources/UsageCore` contains the macOS provider interface, CodexBar adapter, normalized windows, countdowns, and atomic cache. `Sources/AIUsage` contains the SwiftUI views, concurrent refresh scheduler, and macOS window, login, and preference integration. Windows lives under `Windows/` and uses its own Windows-native helper build and data directory.

The scheduler coalesces overlapping refreshes by provider and applies bounded exponential backoff on errors. It honors rate-limit backoff during manual refreshes. Each CLI invocation has a deadline and an output size limit. Provider requests can finish and update the dashboard independently.

The Mac cache is at `~/Library/Application Support/AI Usage/usage-v1.json`. Windows keeps its preferences and normalized readings in `%LOCALAPPDATA%\AI Usage`. The dashboards discard CLI stderr and keep raw responses, account details, cookies, and tokens out of their logs and quota caches. Provider changes may make windows temporarily unavailable until the corresponding helper integration is updated. Tests use local fixtures.

Provider marks come from the [CodexBar artwork](https://github.com/steipete/CodexBar/tree/main/Sources/CodexBar/Resources), with attribution in [CodexBar-LICENSE](Resources/CodexBar-LICENSE). Provider names and logos belong to their respective owners.
