namespace AIUsage;

internal static class SmokeTest
{
    public static int Run(string output)
    {
        var directory = Directory.CreateTempSubdirectory("ai-usage-smoke-");
        try
        {
            ApplicationConfiguration.Initialize();
            var local = new LocalData(directory.FullName);
            var backend = new CodexBar(Path.Combine(AppContext.BaseDirectory, "CodexBar", "codexbar-cli.exe"));
            var providers = backend.ListAsync(CancellationToken.None).GetAwaiter().GetResult();
            if (!providers.Any(p => p.Id == "cursor") || !providers.Any(p => p.Id == "gemini"))
                throw new InvalidOperationException("Bundled helper did not return the expected provider catalog.");

            var gemini = ProviderOption.BuiltIns.Single(p => p.Id == "gemini");
            var claude = ProviderOption.BuiltIns.Single(p => p.Id == "claude");
            var cursor = providers.Single(p => p.Id == "cursor");
            local.SavePreferences(new([new Placement(gemini, Tray: false, Width: CardWidth.FullRow, Detail: CardDetail.Summary),
                new Placement(claude), new Placement(cursor, Dashboard: false)], DashboardColumns: 3));
            local.SaveCache(new()
            {
                ["gemini"] = new(DateTimeOffset.UtcNow, [new("5-hour", 20, null), new("Weekly", 30, null), new("Extra", 40, null)])
            });
            using var dashboard = new Dashboard(local, backend, demo: true);
            dashboard.Show();
            Application.DoEvents();
            if (!dashboard.Visible || dashboard.Controls.Find("provider-gemini", true).Length != 1 ||
                dashboard.Controls.Find("provider-cursor", true).Length != 0 ||
                dashboard.Controls.Find("ReconnectGemini", true).Length != 1)
                throw new InvalidOperationException("Dashboard provider placement or reconnect visibility failed.");
            var geminiCard = dashboard.Controls.Find("provider-gemini", true).Single();
            var claudeCard = dashboard.Controls.Find("provider-claude", true).Single();
            if (geminiCard.Width <= claudeCard.Width || geminiCard.Bottom > claudeCard.Top ||
                geminiCard.Controls.OfType<ProgressBar>().Any() ||
                geminiCard.Controls.OfType<Label>().Any(label => label.Text.StartsWith("Extra")))
                throw new InvalidOperationException("Card width, order, or summary detail failed.");

            var trayLabels = dashboard.SmokeTrayLabels();
            if (!trayLabels.Any(label => label.StartsWith("Cursor")) || trayLabels.Any(label => label.StartsWith("Gemini")))
                throw new InvalidOperationException("System tray provider placement failed.");
            using var settings = new ProviderSettings(local.LoadPreferences(), backend);
            settings.Show(dashboard);
            Application.DoEvents();
            if (!settings.Visible) throw new InvalidOperationException("Settings did not open.");
            settings.Close();
            dashboard.Close();
            File.WriteAllText(output, "PASS: bundled helper, dashboard, reconnect, tray placement, and settings.");
            return 0;
        }
        catch (Exception error)
        {
            File.WriteAllText(output, $"FAIL: {error.GetType().Name}: {error.Message}");
            return 1;
        }
        finally { directory.Delete(recursive: true); }
    }
}
