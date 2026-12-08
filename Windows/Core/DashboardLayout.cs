namespace AIUsage;

public enum CardWidth { Standard, Wide, FullRow }
public enum CardDetail { Detailed, Summary }

public static class DashboardLayout
{
    public static int Span(CardWidth width, int columns) => width switch
    {
        CardWidth.Wide => Math.Min(2, columns),
        CardWidth.FullRow => columns,
        _ => 1
    };

    public static IReadOnlyList<int[]> Rows(IReadOnlyList<CardWidth> widths, int columns)
    {
        columns = Math.Max(1, columns);
        var rows = new List<int[]>();
        var row = new List<int>();
        var used = 0;
        for (var index = 0; index < widths.Count; index++)
        {
            var span = Span(widths[index], columns);
            if (used + span > columns)
            {
                rows.Add(row.ToArray());
                row.Clear();
                used = 0;
            }
            row.Add(index);
            used += span;
        }
        if (row.Count > 0) rows.Add(row.ToArray());
        return rows;
    }
}
