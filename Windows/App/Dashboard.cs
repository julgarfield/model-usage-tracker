using System.ComponentModel;
using System.Diagnostics;

namespace AIUsage;

internal sealed class Dashboard : Form
{
    private readonly LocalData local;
    private readonly CodexBar backend;
    private readonly bool demo;
    private readonly Dictionary<string, Snapshot> cache;
    private readonly Dictionary<string, Reading> readings;
    private readonly Dictionary<string, DateTimeOffset> rateLimitedUntil = [];
    private readonly CancellationTokenSource lifetime = new();
    private readonly SemaphoreSlim refreshGate = new(1);
    private readonly System.Windows.Forms.Timer timer = new();
    private readonly FlowLayoutPanel cards = new() { Dock = DockStyle.Fill, AutoScroll = true, Padding = new(20, 8, 20, 12) };
    private readonly Label status = new() { Dock = DockStyle.Bottom, Padding = new(20, 6, 0, 0), Height = 35 };
    private readonly Button refresh = new() { Text = "Refresh", AutoSize = true };
    private readonly ContextMenuStrip menu = new();
    private readonly Font cardTitle = new("Segoe UI", 16, FontStyle.Bold);
    private readonly NotifyIcon tray;
    private Preferences preferences;
    private bool exiting;
    private bool reconnecting;
    private string? storageIssue;

    public Dashboard(LocalData local, CodexBar backend, bool demo = false)
    {
        this.local = local;
        this.backend = backend;
        this.demo = demo;
        preferences = local.LoadPreferences();
        cache = local.LoadCache();
        readings = cache.ToDictionary(entry => entry.Key, entry => new Reading(entry.Value, Cached: true));
        if (demo && cache.TryGetValue("gemini", out var sample))
            readings["gemini"] = new Reading(sample, UsageIssue.SignIn);

        Text = "AI Usage";
        Font = new Font("Segoe UI", 10);
        Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath) ?? SystemIcons.Application;
        MinimumSize = new(490, 430);
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new(930, 610);
        BackColor = SystemInformation.HighContrast ? SystemColors.Window : Color.FromArgb(239, 244, 250);
        ForeColor = SystemColors.WindowText;

        var header = new TableLayoutPanel
        {
            Dock = DockStyle.Top, AutoSize = true, Padding = new(20, 16, 20, 10),
            ColumnCount = 3, BackColor = BackColor
        };
        header.ColumnStyles.Add(new(SizeType.Percent, 100));
        header.ColumnStyles.Add(new(SizeType.AutoSize));
        header.ColumnStyles.Add(new(SizeType.AutoSize));
        var heading = new Label { Text = "AI Usage", AutoSize = true, Font = new Font(Font.FontFamily, 24, FontStyle.Bold) };
        var settings = new Button { Text = "Settings", Name = "Settings", AutoSize = true };
        refresh.Click += async (_, _) => await RefreshAsync();
        settings.Click += async (_, _) => await EditSettingsAsync();
        header.Controls.Add(heading, 0, 0);
        header.Controls.Add(refresh, 1, 0);
        header.Controls.Add(settings, 2, 0);
        Controls.Add(cards);
        Controls.Add(status);
        Controls.Add(header);
        cards.SizeChanged += (_, _) => ResizeCards();

        tray = new NotifyIcon { Text = "AI Usage", Icon = Icon, ContextMenuStrip = menu, Visible = !demo };
        tray.DoubleClick += (_, _) => ShowDashboard();
        menu.Opening += (_, _) => RefreshTrayMenu();
        timer.Interval = preferences.RefreshMinutes * 60_000;
        timer.Tick += async (_, _) =>
        {
            if (refresh.Enabled) await RefreshAsync();
        };
        Shown += async (_, _) =>
        {
            if (demo) return;
            timer.Start();
            await RefreshAsync();
        };
        FormClosing += (_, args) =>
        {
            if (!exiting && !demo && args.CloseReason == CloseReason.UserClosing)
            {
                args.Cancel = true;
                Hide();
            }
        };
        FormClosed += (_, _) =>
        {
            lifetime.Cancel();
            timer.Dispose();
            tray.Dispose();
            menu.Dispose();
            cardTitle.Dispose();
        };
        Render();
    }

    public void ShowDashboard()
    {
        Show();
        if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
        Activate();
    }

    private async Task RefreshAsync(string? target = null)
    {
        try { await refreshGate.WaitAsync(lifetime.Token); }
        catch (OperationCanceledException) { return; }
        try
        {
            if (lifetime.IsCancellationRequested) return;
            var providers = preferences.Providers.Where(p => p.Visible && (target is null || p.Provider.Id == target)
                && rateLimitedUntil.GetValueOrDefault(p.Provider.Id) <= DateTimeOffset.UtcNow).ToArray();
            if (providers.Length == 0) return;
            refresh.Enabled = false;
            status.Text = "Refreshing usage…";
            using var slots = new SemaphoreSlim(3);
            await Task.WhenAll(providers.Select(async placement =>
            {
                await slots.WaitAsync(lifetime.Token);
                try { await RefreshProviderAsync(placement.Provider.Id); }
                finally { slots.Release(); }
            }));
            if (lifetime.IsCancellationRequested) return;
            try { local.SaveCache(cache); }
            catch (IOException) { storageIssue = "Usage readings could not be saved on this PC."; }
            catch (UnauthorizedAccessException) { storageIssue = "Usage readings could not be saved on this PC."; }
            Render();
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        finally
        {
            if (!lifetime.IsCancellationRequested) refresh.Enabled = true;
            refreshGate.Release();
        }
    }

    private async Task RefreshProviderAsync(string id)
    {
        try
        {
            var snapshot = await backend.FetchAsync(id, lifetime.Token);
            cache[id] = snapshot;
            readings[id] = new Reading(snapshot);
        }
        catch (UsageException error)
        {
            if (error.Issue == UsageIssue.RateLimited)
                rateLimitedUntil[id] = DateTimeOffset.UtcNow.AddMinutes(5);
            readings[id] = new Reading(cache.GetValueOrDefault(id), error.Issue);
        }
        catch (IOException)
        {
            readings[id] = new Reading(cache.GetValueOrDefault(id), UsageIssue.Unavailable);
        }
    }

    private async Task EditSettingsAsync()
    {
        using var dialog = new ProviderSettings(preferences, backend);
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        try
        {
            local.SavePreferences(dialog.Selection);
            preferences = dialog.Selection;
            timer.Interval = preferences.RefreshMinutes * 60_000;
            storageIssue = null;
        }
        catch (IOException) { storageIssue = "Settings could not be saved on this PC."; }
        catch (UnauthorizedAccessException) { storageIssue = "Settings could not be saved on this PC."; }
        Render();
        await RefreshAsync();
    }

    private async Task ReconnectAsync()
    {
        if (reconnecting || !OpenProvider(ProviderOption.BuiltIns[2])) return;
        reconnecting = true;
        Render();
        try
        {
            foreach (var seconds in new[] { 4, 16, 40 })
            {
                await Task.Delay(TimeSpan.FromSeconds(seconds), lifetime.Token);
                if (!preferences.Providers.Any(p => p.Provider.Id == "gemini" && p.Visible)) return;
                var issue = readings.GetValueOrDefault("gemini")?.Issue;
                if (issue is not (UsageIssue.SignIn or UsageIssue.BrowserAccess or UsageIssue.Unavailable)) return;
                await RefreshAsync("gemini");
            }
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        finally
        {
            reconnecting = false;
            if (!lifetime.IsCancellationRequested) Render();
        }
    }

    private void Render()
    {
        cards.SuspendLayout();
        var scroll = cards.AutoScrollPosition;
        foreach (var control in cards.Controls.Cast<Control>().ToArray()) control.Dispose();
        foreach (var placement in preferences.Providers.Where(p => p.Dashboard))
            cards.Controls.Add(BuildCard(placement));
        if (cards.Controls.Count == 0)
            cards.Controls.Add(new Label { Text = "Choose providers in Settings to show them here.", AutoSize = true });
        ResizeCards();
        cards.ResumeLayout();
        cards.AutoScrollPosition = new Point(-scroll.X, -scroll.Y);

        var times = preferences.Providers.Where(p => p.Dashboard)
            .Select(p => readings.GetValueOrDefault(p.Provider.Id)?.Snapshot?.UpdatedAt).OfType<DateTimeOffset>().ToArray();
        status.Text = storageIssue ?? (times.Length > 0 ? $"Latest reading {times.Max().LocalDateTime:g}" : "No usage readings yet");
    }

    private Control BuildCard(Placement placement)
    {
        var provider = placement.Provider;
        var summary = placement.Detail == CardDetail.Summary;
        var card = new TableLayoutPanel
        {
            Name = $"provider-{provider.Id}", AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink,
            ColumnCount = 1, Padding = new(preferences.TightSpacing ? 8 : 14), BackColor = SystemColors.Window
        };
        card.ColumnStyles.Add(new(SizeType.Percent, 100));
        card.Controls.Add(new Label { Text = provider.Name, AutoSize = true, Font = cardTitle });
        card.Controls.Add(new Label { Text = provider.Scope, AutoSize = true, Margin = new(3, 2, 3, 10) });
        var reading = readings.GetValueOrDefault(provider.Id);
        if (reading?.Snapshot is { } snapshot)
        {
            if (snapshot.Plan is { } plan)
                card.Controls.Add(new Label { Text = plan, AutoSize = true });
            var quotas = summary ? snapshot.Quotas.Take(2) : snapshot.Quotas;
            foreach (var quota in quotas)
            {
                var percent = quota.Percent(preferences.Remaining);
                var direction = preferences.Remaining ? "remaining" : "used";
                card.Controls.Add(new Label { Text = $"{quota.Title}\u00a0 · {percent:0.##}% {direction}", AutoSize = true });
                if (!summary) card.Controls.Add(new ProgressBar
                {
                    Anchor = AnchorStyles.Left | AnchorStyles.Right, Height = 9, Value = (int)Math.Round(percent),
                    AccessibleName = $"{quota.Title}, {percent:0.##} percent {direction}"
                });
                card.Controls.Add(new Label
                {
                    Text = quota.ResetsAt is { } reset ? $"Resets {reset.LocalDateTime:g}" : "Reset time unavailable",
                    AutoSize = true, Margin = new(3, 2, 3, 8)
                });
            }
            if (reading.Issue is null)
                card.Controls.Add(new Label
                {
                    Text = reading.Cached ? "Cached · awaiting refresh" : $"Updated {snapshot.UpdatedAt.LocalDateTime:t}",
                    AutoSize = true
                });
        }
        if (reading?.Issue is { } issue)
        {
            var text = IssueText(issue);
            if (reading.Snapshot is not null) text = $"Stale · {text}";
            card.Controls.Add(new Label { Text = text, AutoSize = true, MaximumSize = new(235, 0) });
        }
        else if (reading?.Snapshot is null)
        {
            card.Controls.Add(new Label { Text = "Waiting for usage", AutoSize = true });
        }
        var link = new LinkLabel
        {
            Text = ProviderOption.BuiltIns.Any(p => p.Id == provider.Id) ? "Open usage page" : "Provider setup guide",
            AutoSize = true
        };
        link.LinkClicked += (_, _) => OpenProvider(provider);
        card.Controls.Add(link);
        if (reading?.CanReconnect(provider.Id) == true)
        {
            var reconnect = new Button
            {
                Text = reconnecting ? "Retrying Gemini…" : "Reconnect Gemini", Name = "ReconnectGemini",
                AutoSize = true, Enabled = !reconnecting
            };
            reconnect.Click += async (_, _) => await ReconnectAsync();
            card.Controls.Add(reconnect);
        }
        return card;
    }

    private void ResizeCards()
    {
        var panels = cards.Controls.OfType<TableLayoutPanel>().ToArray();
        if (panels.Length == 0) return;
        var widths = preferences.Providers.Where(p => p.Dashboard).Select(p => p.Width).ToArray();
        if (panels.Length != widths.Length) return;
        var gap = LogicalToDeviceUnits(preferences.TightSpacing ? 8 : 16);
        var available = Math.Max(1, cards.ClientSize.Width - cards.Padding.Horizontal - SystemInformation.VerticalScrollBarWidth);
        var capacity = Math.Clamp((available + gap) / (LogicalToDeviceUnits(245) + gap), 1, 4);
        var requested = preferences.DashboardColumns == 0 ? Math.Min(4, widths.Length) : preferences.DashboardColumns;
        var columns = Math.Min(capacity, requested);
        var columnWidth = (available - (columns - 1) * gap) / columns;
        cards.SuspendLayout();
        foreach (var row in DashboardLayout.Rows(widths, columns))
        {
            foreach (var index in row)
            {
                var panel = panels[index];
                var span = DashboardLayout.Span(widths[index], columns);
                var width = columnWidth * span + gap * (span - 1);
                var endsRow = index == row[^1];
                if (panel.MinimumSize.Width > width) panel.MinimumSize = Size.Empty;
                panel.MaximumSize = new Size(width, 0);
                panel.MinimumSize = new Size(width, 0);
                panel.Margin = new(0, 0, endsRow ? 0 : gap, gap);
                cards.SetFlowBreak(panel, endsRow);
            }
        }
        cards.ResumeLayout();
    }

    private void RefreshTrayMenu()
    {
        foreach (var item in menu.Items.Cast<ToolStripItem>().ToArray()) item.Dispose();
        menu.Items.Add("Open AI Usage", null, (_, _) => ShowDashboard());
        menu.Items.Add("Refresh usage", null, async (_, _) => await RefreshAsync());
        menu.Items.Add("Settings", null, async (_, _) => { ShowDashboard(); await EditSettingsAsync(); });
        foreach (var placement in preferences.Providers.Where(p => p.Tray))
        {
            var reading = readings.GetValueOrDefault(placement.Provider.Id);
            var quota = reading?.Snapshot?.Quotas.FirstOrDefault();
            var label = quota is null ? "Usage unavailable"
                : $"{quota.Percent(preferences.Remaining):0.##}% {(preferences.Remaining ? "remaining" : "used")}";
            if (quota is not null && reading is not null)
            {
                if (reading.Issue is not null) label += " (stale)";
                else if (reading.Cached) label += " (cached)";
            }
            var provider = new ToolStripMenuItem($"{placement.Provider.Name} · {label}");
            provider.DropDownItems.Add("Open Usage", null, (_, _) => OpenProvider(placement.Provider));
            if (reading?.CanReconnect(placement.Provider.Id) == true)
            {
                var reconnect = provider.DropDownItems.Add("Reconnect Gemini", null, async (_, _) => await ReconnectAsync());
                reconnect.Enabled = !reconnecting;
            }
            menu.Items.Add(provider);
        }
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit AI Usage", null, (_, _) => { exiting = true; Close(); });
    }

    internal static bool OpenProvider(ProviderOption provider)
    {
        try { Process.Start(new ProcessStartInfo(provider.UsagePage) { UseShellExecute = true }); return true; }
        catch (Win32Exception)
        {
            MessageBox.Show("Windows couldn’t open the browser. Open the provider’s usage page in your browser.", "AI Usage");
            return false;
        }
    }

    private static string IssueText(UsageIssue issue) => issue switch
    {
        UsageIssue.SignIn => "Sign in on the usage page in Firefox, then refresh.",
        UsageIssue.BrowserAccess => "The browser protects this session. Sign in to the same service in Firefox, then refresh.",
        UsageIssue.RateLimited => "Rate limited. AI Usage will try again in five minutes.",
        UsageIssue.Timeout => "The usage request took too long.",
        UsageIssue.MissingHelper => "The usage helper is missing. Extract the whole Windows folder again.",
        _ => "The provider did not return a usable quota."
    };

    internal IReadOnlyList<string> SmokeTrayLabels()
    {
        RefreshTrayMenu();
        return menu.Items.Cast<ToolStripItem>().Select(item => item.Text ?? "").ToArray();
    }
}
