using System.Text.Json;

namespace AIUsage;

public sealed record Preferences(Placement[] Providers, bool Remaining = false, int RefreshMinutes = 5,
    int DashboardColumns = 0, bool TightSpacing = false)
{
    public static Preferences Default() => new(ProviderOption.BuiltIns.Select(provider => new Placement(provider)).ToArray());
}

public sealed class LocalData(string directory)
{
    private string SettingsFile => Path.Combine(directory, "preferences.json");
    private string CacheFile => Path.Combine(directory, "usage-cache.json");

    public Preferences LoadPreferences()
    {
        var preferences = Read(SettingsFile, Preferences.Default());
        var placements = (preferences.Providers ?? [])
            .Where(placement => placement?.Provider is { Id: not null, Name: not null } provider &&
                ProviderOption.IsSupported(provider.Id))
            .DistinctBy(placement => placement.Provider.Id)
            .Select(placement => placement with
            {
                Width = Enum.IsDefined(placement.Width) ? placement.Width : CardWidth.Standard,
                Detail = Enum.IsDefined(placement.Detail) ? placement.Detail : CardDetail.Detailed
            })
            .ToArray();
        return preferences with
        {
            Providers = placements,
            RefreshMinutes = Math.Clamp(preferences.RefreshMinutes, 1, 60),
            DashboardColumns = preferences.DashboardColumns is >= 0 and <= 4 ? preferences.DashboardColumns : 0
        };
    }

    public Dictionary<string, Snapshot> LoadCache() => Read(CacheFile, new Dictionary<string, Snapshot>())
        .Where(entry => ProviderOption.IsSupported(entry.Key) && entry.Value is { Quotas.Length: > 0 })
        .ToDictionary();

    public void SavePreferences(Preferences preferences) => Write(SettingsFile, preferences);
    public void SaveCache(Dictionary<string, Snapshot> cache) => Write(CacheFile, cache);

    private static T Read<T>(string path, T fallback)
    {
        try { return JsonSerializer.Deserialize<T>(File.ReadAllText(path)) ?? fallback; }
        catch (IOException) { return fallback; }
        catch (UnauthorizedAccessException) { return fallback; }
        catch (JsonException) { return fallback; }
    }

    private void Write<T>(string path, T value)
    {
        Directory.CreateDirectory(directory);
        var pending = Path.Combine(directory, Path.GetRandomFileName());
        try
        {
            File.WriteAllText(pending, JsonSerializer.Serialize(value));
            File.Move(pending, path, overwrite: true);
        }
        finally
        {
            if (File.Exists(pending)) File.Delete(pending);
        }
    }
}
