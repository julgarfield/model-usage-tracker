namespace AIUsage;

internal sealed class ProviderSettings : Form
{
    private readonly List<Placement> providers;
    private readonly CodexBar backend;
    private readonly DataGridView grid = new()
    {
        Dock = DockStyle.Fill, AllowUserToAddRows = false, AllowUserToDeleteRows = false,
        AllowUserToResizeRows = false, RowHeadersVisible = false, MultiSelect = false,
        SelectionMode = DataGridViewSelectionMode.FullRowSelect, EditMode = DataGridViewEditMode.EditOnEnter,
        AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill, BackgroundColor = SystemColors.Window
    };
    private readonly CheckBox remaining = new() { Text = "Show percentage remaining", AutoSize = true };
    private readonly NumericUpDown minutes = new() { Minimum = 1, Maximum = 60, Width = 65, AccessibleName = "Refresh interval in minutes" };
    private readonly ComboBox columns = new() { Width = 110, DropDownStyle = ComboBoxStyle.DropDownList, AccessibleName = "Dashboard columns" };
    private readonly CheckBox tightSpacing = new() { Text = "Tight spacing", AutoSize = true };
    private static readonly string[] CardWidths = ["Standard", "Wide", "Full row"];
    private static readonly string[] CardDetails = ["Detailed", "Summary"];

    public Preferences Selection => new(providers.ToArray(), remaining.Checked, (int)minutes.Value,
        columns.SelectedIndex, tightSpacing.Checked);

    public ProviderSettings(Preferences current, CodexBar backend)
    {
        this.backend = backend;
        providers = current.Providers.ToList();
        remaining.Checked = current.Remaining;
        minutes.Value = current.RefreshMinutes;
        Text = "AI Usage Settings";
        Font = new Font("Segoe UI", 10);
        StartPosition = FormStartPosition.CenterParent;
        MinimumSize = new(715, 410);
        ClientSize = new(780, 485);
        MinimizeBox = false;
        ShowInTaskbar = false;
        Padding = new(16);
        grid.Columns.Add(new DataGridViewTextBoxColumn { HeaderText = "Provider", ReadOnly = true, FillWeight = 30 });
        grid.Columns.Add(new DataGridViewCheckBoxColumn { HeaderText = "Show on dashboard", FillWeight = 19 });
        grid.Columns.Add(new DataGridViewCheckBoxColumn { HeaderText = "Show in system tray", FillWeight = 19 });
        grid.Columns.Add(new DataGridViewComboBoxColumn { HeaderText = "Card width", DataSource = CardWidths, FillWeight = 16 });
        grid.Columns.Add(new DataGridViewComboBoxColumn { HeaderText = "Card detail", DataSource = CardDetails, FillWeight = 16 });
        grid.CurrentCellDirtyStateChanged += (_, _) =>
        {
            if (grid.IsCurrentCellDirty) grid.CommitEdit(DataGridViewDataErrorContexts.Commit);
        };
        grid.CellValueChanged += (_, args) =>
        {
            if (args.RowIndex < 0 || args.ColumnIndex < 1 || args.RowIndex >= providers.Count) return;
            var placement = providers[args.RowIndex];
            var value = grid.Rows[args.RowIndex].Cells[args.ColumnIndex].Value;
            providers[args.RowIndex] = args.ColumnIndex switch
            {
                1 => placement with { Dashboard = value is true },
                2 => placement with { Tray = value is true },
                3 when value is string width && Array.IndexOf(CardWidths, width) is >= 0 and var widthIndex
                    => placement with { Width = (CardWidth)widthIndex },
                4 when value is string detail && Array.IndexOf(CardDetails, detail) is >= 0 and var detailIndex
                    => placement with { Detail = (CardDetail)detailIndex },
                _ => placement
            };
        };

        var actions = Row(DockStyle.Top);
        var add = new Button { Text = "Add Provider…", AutoSize = true };
        var open = new Button { Text = "Open usage or setup page", AutoSize = true };
        var remove = new Button { Text = "Remove", AutoSize = true };
        var up = new Button { Text = "Move Up", AutoSize = true };
        var down = new Button { Text = "Move Down", AutoSize = true };
        up.Click += (_, _) => MovePlacement(-1);
        down.Click += (_, _) => MovePlacement(1);
        grid.SelectionChanged += (_, _) =>
        {
            up.Enabled = SelectedIndex is > 0;
            down.Enabled = SelectedIndex is int index && index < providers.Count - 1;
        };
        add.Click += (_, _) => Add();
        open.Click += (_, _) =>
        {
            if (SelectedIndex is int index) Dashboard.OpenProvider(providers[index].Provider);
        };
        remove.Click += (_, _) =>
        {
            if (SelectedIndex is not int index) return;
            providers.RemoveAt(index);
            Populate();
        };
        actions.Controls.AddRange([add, open, remove, up, down]);

        var layout = Row(DockStyle.Top);
        layout.Controls.Add(new Label { Text = "Dashboard columns", AutoSize = true, Margin = new(3, 7, 3, 0) });
        columns.Items.AddRange(["Automatic", "1", "2", "3", "4"]);
        columns.SelectedIndex = current.DashboardColumns;
        tightSpacing.Checked = current.TightSpacing;
        var resetLayout = new Button { Text = "Reset Card Layout", AutoSize = true };
        resetLayout.Click += (_, _) =>
        {
            grid.EndEdit();
            columns.SelectedIndex = 0;
            tightSpacing.Checked = false;
            for (var index = 0; index < providers.Count; index++)
                providers[index] = providers[index] with { Width = CardWidth.Standard, Detail = CardDetail.Detailed };
            Populate();
        };
        layout.Controls.AddRange([columns, tightSpacing, resetLayout]);

        var footer = new TableLayoutPanel { Dock = DockStyle.Bottom, AutoSize = true, ColumnCount = 2 };
        footer.ColumnStyles.Add(new(SizeType.Percent, 100));
        footer.ColumnStyles.Add(new(SizeType.AutoSize));
        var options = Row(DockStyle.Fill);
        options.Controls.Add(remaining);
        options.Controls.Add(new Label { Text = "Refresh every", AutoSize = true, Margin = new(10, 7, 0, 0) });
        options.Controls.Add(minutes);
        options.Controls.Add(new Label { Text = "min", AutoSize = true, Margin = new(0, 7, 0, 0) });
        var buttons = Row(DockStyle.Fill);
        var save = new Button { Text = "Save", AutoSize = true, DialogResult = DialogResult.OK };
        save.Click += (_, _) => grid.EndEdit();
        var cancel = new Button { Text = "Cancel", AutoSize = true, DialogResult = DialogResult.Cancel };
        buttons.Controls.AddRange([save, cancel]);
        footer.Controls.Add(options, 0, 0);
        footer.Controls.Add(buttons, 1, 0);
        AcceptButton = save;
        CancelButton = cancel;
        Controls.Add(grid);
        Controls.Add(layout);
        Controls.Add(actions);
        Controls.Add(footer);
        Populate();
    }

    private int? SelectedIndex => grid.CurrentRow?.Index is int index && index < providers.Count ? index : null;

    private void Add()
    {
        using var addProvider = new AddProvider(backend, providers.Select(p => p.Provider.Id).ToHashSet());
        if (addProvider.ShowDialog(this) != DialogResult.OK || addProvider.SelectedProvider is not { } provider) return;
        providers.Add(new Placement(provider));
        Populate();
        grid.CurrentCell = grid.Rows[^1].Cells[0];
    }

    private void Populate()
    {
        grid.Rows.Clear();
        foreach (var placement in providers)
            grid.Rows.Add(placement.Provider.Name, placement.Dashboard, placement.Tray,
                CardWidths[(int)placement.Width], CardDetails[(int)placement.Detail]);
    }

    private void MovePlacement(int offset)
    {
        grid.EndEdit();
        if (SelectedIndex is not int index) return;
        var destination = index + offset;
        if (destination < 0 || destination >= providers.Count) return;
        (providers[index], providers[destination]) = (providers[destination], providers[index]);
        Populate();
        grid.CurrentCell = grid.Rows[destination].Cells[0];
    }

    private static FlowLayoutPanel Row(DockStyle dock) =>
        new() { Dock = dock, AutoSize = true, Padding = new(0, 5, 0, 5), WrapContents = false };
}

internal sealed class AddProvider : Form
{
    private readonly CodexBar backend;
    private readonly HashSet<string> existing;
    private readonly CancellationTokenSource lifetime = new();
    private readonly TextBox query = new() { PlaceholderText = "Search providers", AccessibleName = "Search providers", Dock = DockStyle.Top };
    private readonly ListBox list = new() { Dock = DockStyle.Fill, DisplayMember = nameof(ProviderOption.Name) };
    private readonly Label status = new() { Text = "Loading provider catalog…", Dock = DockStyle.Bottom, AutoSize = true };
    private readonly Button add = new() { Text = "Add", DialogResult = DialogResult.OK, AutoSize = true, Enabled = false };
    private IReadOnlyList<ProviderOption> catalog = ProviderOption.BuiltIns;
    public ProviderOption? SelectedProvider => list.SelectedItem as ProviderOption;

    public AddProvider(CodexBar backend, HashSet<string> existing)
    {
        this.backend = backend;
        this.existing = existing;
        Text = "Add Provider";
        Font = new Font("Segoe UI", 10);
        StartPosition = FormStartPosition.CenterParent;
        ShowInTaskbar = false;
        MinimizeBox = false;
        Padding = new(14);
        ClientSize = new(450, 360);
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, FlowDirection = FlowDirection.RightToLeft, AutoSize = true };
        var cancel = new Button { Text = "Cancel", AutoSize = true, DialogResult = DialogResult.Cancel };
        buttons.Controls.AddRange([cancel, add]);
        AcceptButton = add;
        CancelButton = cancel;
        Controls.Add(list);
        Controls.Add(query);
        Controls.Add(status);
        Controls.Add(buttons);
        list.SelectedIndexChanged += (_, _) => add.Enabled = SelectedProvider is not null;
        list.DoubleClick += (_, _) => { if (SelectedProvider is not null) DialogResult = DialogResult.OK; };
        query.TextChanged += (_, _) => Populate();
        Shown += async (_, _) => await LoadAsync();
        FormClosed += (_, _) => lifetime.Cancel();
        Populate();
    }

    private async Task LoadAsync()
    {
        try
        {
            catalog = await backend.ListAsync(lifetime.Token);
            if (lifetime.IsCancellationRequested) return;
            status.Text = "";
            Populate();
        }
        catch (UsageException)
        {
            if (!lifetime.IsCancellationRequested) status.Text = "More providers could not be loaded.";
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
    }

    private void Populate()
    {
        var search = query.Text.Trim();
        list.BeginUpdate();
        list.Items.Clear();
        foreach (var provider in catalog.Where(provider => !existing.Contains(provider.Id) &&
            (provider.Name.Contains(search, StringComparison.CurrentCultureIgnoreCase) ||
             provider.Id.Contains(search, StringComparison.OrdinalIgnoreCase))))
            list.Items.Add(provider);
        if (list.Items.Count > 0) list.SelectedIndex = 0;
        list.EndUpdate();
    }
}
