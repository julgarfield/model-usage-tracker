namespace AIUsage;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args is ["--smoke-test", var output]) return SmokeTest.Run(output);
        using var instance = new Mutex(true, "Local\\AIUsageDashboard", out var firstInstance);
        if (!firstInstance)
        {
            MessageBox.Show("AI Usage is already open. Look for its icon near the clock.", "AI Usage");
            return 0;
        }
        ApplicationConfiguration.Initialize();
        var local = new LocalData(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AI Usage"));
        var backend = new CodexBar(Path.Combine(AppContext.BaseDirectory, "CodexBar", "codexbar-cli.exe"));
        Application.Run(new Dashboard(local, backend));
        return 0;
    }
}
