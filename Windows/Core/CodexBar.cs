using System.ComponentModel;
using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace AIUsage;

public sealed class CodexBar(string executable)
{
    public async Task<IReadOnlyList<ProviderOption>> ListAsync(CancellationToken token)
    {
        var json = await RunAsync(["config", "providers", "--json"], token);
        try { return UsageJson.Providers(json); }
        catch (JsonException) { throw new UsageException(UsageIssue.Unavailable); }
    }

    public async Task<Snapshot> FetchAsync(string id, CancellationToken token)
    {
        if (!ProviderOption.IsSupported(id)) throw new UsageException(UsageIssue.Unavailable);
        if (id == "codex")
        {
            try { return await FetchSourceAsync(id, "oauth", token); }
            catch (UsageException error) when (error.Issue is UsageIssue.SignIn or UsageIssue.Unavailable)
            {
                return await FetchSourceAsync(id, "web", token);
            }
        }
        return await FetchSourceAsync(id, id == "gemini" ? "web" : "auto", token);
    }

    private async Task<Snapshot> FetchSourceAsync(string id, string source, CancellationToken token)
    {
        var json = await RunAsync(["usage", "--provider", id, "--format", "json", "--source", source,
            "--web-timeout", "15", "--no-credits"], token);
        try { return UsageJson.Quotas(json, id); }
        catch (JsonException) { throw new UsageException(UsageIssue.Unavailable); }
    }

    private async Task<string> RunAsync(string[] arguments, CancellationToken token)
    {
        var start = new ProcessStartInfo(executable)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8
        };
        foreach (var argument in arguments) start.ArgumentList.Add(argument);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(24));
        using var process = new Process { StartInfo = start };
        try
        {
            if (!process.Start()) throw new UsageException(UsageIssue.MissingHelper);
        }
        catch (Win32Exception) { throw new UsageException(UsageIssue.MissingHelper); }

        process.StandardInput.Close();
        var output = ReadOutputAsync(process.StandardOutput, deadline.Token);
        var errors = process.StandardError.BaseStream.CopyToAsync(Stream.Null, deadline.Token);
        try
        {
            await Task.WhenAll(process.WaitForExitAsync(deadline.Token), output, errors);
            return await output;
        }
        catch (OperationCanceledException) when (!token.IsCancellationRequested)
        {
            throw new UsageException(UsageIssue.Timeout);
        }
        finally
        {
            if (!process.HasExited)
            {
                try { process.Kill(entireProcessTree: true); }
                catch (InvalidOperationException) { }
                catch (Win32Exception) { }
            }
        }
    }

    private static async Task<string> ReadOutputAsync(StreamReader reader, CancellationToken token)
    {
        const int maximumCharacters = 1_048_576;
        var text = new StringBuilder();
        var buffer = new char[8192];
        var exceededLimit = false;
        int read;
        while ((read = await reader.ReadAsync(buffer.AsMemory(), token)) != 0)
        {
            if (exceededLimit || text.Length + read > maximumCharacters) exceededLimit = true;
            else text.Append(buffer, 0, read);
        }
        if (exceededLimit) throw new UsageException(UsageIssue.Unavailable);
        return text.ToString();
    }
}
