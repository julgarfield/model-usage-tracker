import AppKit
import UsageCore

@MainActor
struct GeminiUsageTab {
    private let chromeURL: URL?

    static func open() -> Self? {
        let workspace = NSWorkspace.shared
        guard let usagePage = Provider.gemini.accountPage else { return nil }
        let chromeID = "com.google.Chrome"
        let profile = Bundle.main.object(forInfoDictionaryKey: "AIUsageGeminiChromeProfile") as? String
        let slot = Bundle.main.object(forInfoDictionaryKey: "AIUsageGeminiAccountSlot") as? Int ?? 0
        let page = slot == 0 ? usagePage : URL(string: "/u/\(slot)/usage", relativeTo: usagePage)!.absoluteURL

        if profile == nil, workspace.urlForApplication(toOpen: page).flatMap({ Bundle(url: $0)?.bundleIdentifier }) != chromeID {
            return workspace.open(page) ? Self(chromeURL: nil) : nil
        }

        // Give this tab its own address so existing Gemini tabs can't match it.
        var components = URLComponents(url: page, resolvingAgainstBaseURL: true)!
        components.fragment = "aiusage-reconnect-\(UUID().uuidString)"
        let tabURL = components.url!
        guard let profile else {
            return workspace.open(tabURL) ? Self(chromeURL: tabURL) : nil
        }
        guard let chrome = workspace.urlForApplication(withBundleIdentifier: chromeID),
              let executable = Bundle(url: chrome)?.executableURL else { return nil }
        let browser = Process()
        browser.executableURL = executable
        browser.arguments = ["--profile-directory=\(profile)", tabURL.absoluteString]
        browser.standardOutput = FileHandle.nullDevice
        browser.standardError = FileHandle.nullDevice
        do {
            try browser.run()
            return Self(chromeURL: tabURL)
        } catch {
            return nil
        }
    }

    func close() {
        guard let chromeURL else { return }
        let script = """
        on run args
            set reconnectURL to item 1 of args
            if application id "com.google.Chrome" is not running then return
            tell application id "com.google.Chrome"
                repeat with browserWindow in windows
                    set matchingTabs to every tab of browserWindow whose URL is reconnectURL
                    repeat with reconnectTab in matchingTabs
                        if URL of reconnectTab is reconnectURL then
                            close reconnectTab
                            return
                        end if
                    end repeat
                end repeat
            end tell
        end run
        """
        let closer = Process()
        closer.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        closer.arguments = ["-e", script, chromeURL.absoluteString]
        closer.standardOutput = FileHandle.nullDevice
        closer.standardError = FileHandle.nullDevice
        try? closer.run()
    }
}
