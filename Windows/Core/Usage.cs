using System.Text.Json;
using System.Text.RegularExpressions;

namespace AIUsage;

public sealed record ProviderOption(string Id, string Name)
{
    public static readonly ProviderOption[] BuiltIns =
    [
        new("codex", "ChatGPT"), new("claude", "Claude"), new("gemini", "Gemini")
    ];

    public const string SetupGuide =
        "https://github.com/nesszer/Win-CodexBar/tree/9710bb1c6d48e364edd792e7ec22816250a8d5ab/docs";
    private static readonly HashSet<string> Excluded =
        ["all", "both", "cli", "azureopenai", "azure-openai", "bedrock", "doubao"];

    public static bool IsSupported(string id) =>
        id.Length is > 0 and <= 64 && Regex.IsMatch(id, @"\A[a-z0-9][a-z0-9_-]*\z") && !Excluded.Contains(id);

    public string Scope => Id switch
    {
        "codex" => "Codex-reported allowance",
        "claude" => "Claude and Claude Code",
        "gemini" => "Gemini browser subscription",
        _ => "Usage reported by CodexBar"
    };

    public string UsagePage => Id switch
    {
        "codex" => "https://chatgpt.com/codex/settings/usage",
        "claude" => "https://claude.ai/settings/usage",
        "gemini" => "https://gemini.google.com/usage",
        _ => SetupGuide
    };
}

public sealed record Placement(ProviderOption Provider, bool Dashboard = true, bool Tray = true,
    CardWidth Width = CardWidth.Standard, CardDetail Detail = CardDetail.Detailed)
{
    public bool Visible => Dashboard || Tray;
}

public sealed record Quota(string Title, double Used, DateTimeOffset? ResetsAt, int? Minutes = null)
{
    public double Percent(bool remaining) => remaining ? 100 - Used : Used;

    public string ResetLabel()
    {
        if (ResetsAt is { } reset) return $"Resets {reset.LocalDateTime:g}";
        if (Used == 0 && (Minutes is <= 10_080 || (Minutes is null && Title is "5-hour" or "Session" or "Daily" or "Weekly")))
            return "Starts when used";
        return "Reset time unavailable";
    }
}

public sealed record Snapshot(DateTimeOffset UpdatedAt, Quota[] Quotas, string? Plan = null);

public sealed record Reading(Snapshot? Snapshot, UsageIssue? Issue = null, bool Cached = false)
{
    public bool CanReconnect(string provider) => provider == "gemini" && Snapshot is not null && Issue is not null;
}

public enum UsageIssue { SignIn, BrowserAccess, RateLimited, Timeout, Unavailable, MissingHelper }

public sealed class UsageException(UsageIssue issue) : Exception
{
    public UsageIssue Issue { get; } = issue;
}

public static class UsageJson
{
    public static IReadOnlyList<ProviderOption> Providers(string json)
    {
        using var document = JsonDocument.Parse(json);
        if (document.RootElement.ValueKind != JsonValueKind.Array) throw new UsageException(UsageIssue.Unavailable);
        var providers = ProviderOption.BuiltIns.ToDictionary(provider => provider.Id);
        foreach (var row in document.RootElement.EnumerateArray())
        {
            var id = Text(row, "provider");
            var name = Text(row, "displayName");
            if (id is not null && ProviderOption.IsSupported(id) && !string.IsNullOrWhiteSpace(name))
                providers.TryAdd(id, new(id, name[..Math.Min(name.Length, 60)]));
        }
        return providers.Values.OrderBy(provider => provider.Name, StringComparer.CurrentCultureIgnoreCase).ToArray();
    }

    public static Snapshot Quotas(string json, string provider)
    {
        using var document = JsonDocument.Parse(json);
        if (document.RootElement.ValueKind != JsonValueKind.Array) throw new UsageException(UsageIssue.Unavailable);
        var rows = document.RootElement.EnumerateArray().Where(row => Text(row, "provider") == provider).ToArray();
        if (rows.Length != 1) throw new UsageException(UsageIssue.Unavailable);
        var row = rows[0];
        if (Text(row, "error") is { } error)
            throw new UsageException(Error(Text(row, "errorKind"), error));

        var source = Text(row, "source");
        if (source is null or "codexbar-app" || (provider == "gemini" && source != "web"))
            throw new UsageException(UsageIssue.Unavailable);
        var usage = Value(row, "usage");
        if (Date(usage, "updated_at") is not { } updated)
            throw new UsageException(UsageIssue.Unavailable);

        var quotas = new List<Quota>();
        AddQuota(quotas, Value(usage, "primary"), Text(usage, "primary_label"), "Current limit");
        AddQuota(quotas, Value(usage, "secondary"), Text(usage, "secondary_label"), "Second limit");
        AddQuota(quotas, Value(usage, "model_specific"), null, "Model limit");
        AddQuota(quotas, Value(usage, "tertiary"), null, "Additional limit");
        var extra = Value(usage, "extra_rate_windows");
        if (extra.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in extra.EnumerateArray())
            {
                if (Value(item, "usage_known").ValueKind != JsonValueKind.False)
                    AddQuota(quotas, Value(item, "window"), Text(item, "title"), "Additional limit");
            }
        }
        if (quotas.Count == 0) throw new UsageException(UsageIssue.Unavailable);
        var plan = Text(usage, "login_method")?.ToLowerInvariant() switch
        {
            "free" => "Free", "plus" => "Plus", "pro" or "claude pro" => "Pro",
            "google ai pro" => "Google AI Pro", "max" or "claude max" => "Max",
            "ultra" or "google ai ultra" => "Ultra", "team" => "Team",
            "business" => "Business", "enterprise" => "Enterprise", _ => null
        };
        return new Snapshot(updated, quotas.ToArray(), plan);
    }

    private static void AddQuota(List<Quota> list, JsonElement window, string? title, string fallback)
    {
        if (Value(window, "is_informational").ValueKind == JsonValueKind.True ||
            Value(window, "is_placeholder").ValueKind == JsonValueKind.True ||
            Value(window, "usage_known").ValueKind == JsonValueKind.False) return;
        var percent = Value(window, "used_percent");
        if (percent.ValueKind != JsonValueKind.Number || !percent.TryGetDouble(out var used) ||
            !double.IsFinite(used) || used < 0) return;

        var minutes = Value(window, "window_minutes");
        int? duration = minutes.ValueKind == JsonValueKind.Number && minutes.TryGetInt32(out var parsed) && parsed > 0
            ? parsed : null;
        if (string.IsNullOrWhiteSpace(title))
        {
            title = duration switch { 300 => "5-hour", 1_440 => "Daily", 10_080 => "Weekly", _ => fallback };
        }
        list.Add(new(title[..Math.Min(title.Length, 80)], Math.Min(used, 100), Date(window, "resets_at"), duration));
    }

    private static UsageIssue Error(string? kind, string text)
    {
        var message = text.ToLowerInvariant();
        if (message.Contains("app-bound") || message.Contains("browser access")) return UsageIssue.BrowserAccess;
        if (message.Contains("429") || message.Contains("rate limit") || kind is "rateLimited") return UsageIssue.RateLimited;
        if (kind is "timeout" || message.Contains("timed out")) return UsageIssue.Timeout;
        if (kind is "browserSignInRequired" or "authentication" ||
            new[] { "cookie", "credential", "sign in", "log in", "token expired", "401", "403" }.Any(message.Contains))
            return UsageIssue.SignIn;
        return UsageIssue.Unavailable;
    }

    private static JsonElement Value(JsonElement row, string name) =>
        row.ValueKind == JsonValueKind.Object && row.TryGetProperty(name, out var value) ? value : default;

    private static string? Text(JsonElement row, string name) =>
        Value(row, name) is { ValueKind: JsonValueKind.String } value ? value.GetString() : null;

    private static DateTimeOffset? Date(JsonElement row, string name) =>
        Value(row, name) is { ValueKind: JsonValueKind.String } value && value.TryGetDateTimeOffset(out var date)
            ? date : null;
}
