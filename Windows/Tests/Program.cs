using AIUsage;

var catalog = UsageJson.Providers("""
    [{"provider":"codex","displayName":"Codex"},{"provider":"cursor","displayName":"Cursor"},
     {"provider":"cursor","displayName":"Duplicate"},{"provider":"bedrock","displayName":"Bedrock"},
     {"provider":"--help","displayName":"Invalid ID"}]
    """);
Check(catalog.Count == 4 && catalog.Single(p => p.Id == "codex").Name == "ChatGPT" &&
    catalog.Single(p => p.Id == "cursor").Name == "Cursor", "provider discovery and exclusions");
CardWidth[] widths = [CardWidth.Standard, CardWidth.Wide, CardWidth.Standard, CardWidth.FullRow, CardWidth.Wide];
Check(DashboardLayout.Rows(widths, 3).Select(row => row.Length).SequenceEqual([2, 1, 1, 1]) &&
    DashboardLayout.Rows(widths, 1).All(row => row.Length == 1) &&
    DashboardLayout.Rows(widths, 4).SelectMany(row => row).SequenceEqual(Enumerable.Range(0, widths.Length)),
    "dashboard rows preserve order and fit narrow windows");

const string gemini = """
    [{"provider":"gemini","source":"web","usage":{"updated_at":"2026-12-07T10:00:00Z",
      "account_email":"test@example.invalid","login_method":"Google AI Pro",
      "primary":{"used_percent":0,"window_minutes":300,"resets_at":"2026-12-07T15:00:00Z","usage_known":true},
      "secondary":{"used_percent":0,"window_minutes":10080,"is_placeholder":true},
      "model_specific":{"used_percent":150,"is_informational":true},
      "tertiary":{"used_percent":0,"usage_known":false},
      "extra_rate_windows":[{"title":"Unmeasured","usage_known":false,"window":{"used_percent":0}},
                            {"title":"Weekly","window":{"used_percent":35.25,"window_minutes":10080}}]}}]
    """;
var snapshot = UsageJson.Quotas(gemini, "gemini");
Check(snapshot.Quotas.Length == 2 && snapshot.Quotas[0].Used == 0 && snapshot.Quotas[1].Used == 35.25 &&
    snapshot.Quotas[1].Percent(true) == 64.75 && snapshot.Plan == "Google AI Pro", "measured quota parsing");
Check(snapshot.Quotas[0].ResetsAt?.Hour == 15, "provider reset time");
Check(new Quota("5-hour", 0, null, 300).ResetLabel() == "Starts when used" &&
    new Quota("5-hour", 18, null, 300).ResetLabel() == "Reset time unavailable" &&
    new Quota("Monthly", 0, null, 43_200).ResetLabel() == "Reset time unavailable" &&
    new Quota("5-hour", 0, DateTimeOffset.UnixEpoch, 300).ResetLabel().StartsWith("Resets "),
    "quota reset labels");
var read = new Reading(snapshot, UsageIssue.SignIn);
Check(read.CanReconnect("gemini") && !read.CanReconnect("claude") &&
    !new Reading(snapshot, Cached: true).CanReconnect("gemini") &&
    !new Reading(null, UsageIssue.SignIn).CanReconnect("gemini"), "reconnect requires stale Gemini data");
ExpectIssue(gemini.Replace("\"web\"", "\"cli\""), UsageIssue.Unavailable);
ExpectIssue(gemini.Replace("\"web\"", "\"codexbar-app\""), UsageIssue.Unavailable);
ExpectIssue("""[{"provider":"gemini","error":"Chromium App-Bound Encryption blocked automatic import"}]""", UsageIssue.BrowserAccess);
ExpectIssue("""[{"provider":"gemini","error":"HTTP 429","errorKind":"unknown"}]""", UsageIssue.RateLimited);

var work = Directory.CreateTempSubdirectory("ai-usage-tests-");
try
{
    var store = new LocalData(work.FullName);
    Check(store.LoadPreferences().Providers.Length == 3, "default provider selection");
    var cursor = catalog.Single(p => p.Id == "cursor");
    store.SavePreferences(new([new Placement(cursor, Dashboard: false, Tray: true, CardWidth.Wide, CardDetail.Summary)],
        Remaining: true, DashboardColumns: 2, TightSpacing: true));
    var loaded = store.LoadPreferences();
    Check(loaded is { Remaining: true, DashboardColumns: 2, TightSpacing: true,
        Providers: [{ Dashboard: false, Tray: true, Width: CardWidth.Wide, Detail: CardDetail.Summary }] } &&
        loaded.Providers[0].Provider.Id == "cursor", "independent placement persists");
    File.WriteAllText(Path.Combine(work.FullName, "preferences.json"),
        """{"Providers":[{"Provider":{"Id":"cursor","Name":"Cursor"},"Dashboard":false,"Tray":true}],"RefreshMinutes":5}""");
    Check(store.LoadPreferences() is
        { DashboardColumns: 0, TightSpacing: false, Providers: [{ Dashboard: false, Width: CardWidth.Standard, Detail: CardDetail.Detailed }] },
        "older preferences keep visibility and gain layout defaults");
    store.SaveCache(new() { ["gemini"] = snapshot });
    Check(store.LoadCache()["gemini"].Quotas.Length == 2 &&
        !File.ReadAllText(Path.Combine(work.FullName, "usage-cache.json")).Contains("test@example.invalid"),
        "cache round-trip stores only normalized readings");
    File.WriteAllText(Path.Combine(work.FullName, "usage-cache.json"), "invalid");
    Check(store.LoadCache().Count == 0, "corrupted cache recovery");
}
finally { work.Delete(recursive: true); }

void ExpectIssue(string json, UsageIssue issue)
{
    try { UsageJson.Quotas(json, "gemini"); }
    catch (UsageException error) when (error.Issue == issue)
    {
        Console.WriteLine($"PASS: {issue} mapping");
        return;
    }
    throw new Exception($"FAIL: expected {issue}");
}

void Check(bool passed, string test)
{
    if (!passed) throw new Exception($"FAIL: {test}");
    Console.WriteLine($"PASS: {test}");
}
