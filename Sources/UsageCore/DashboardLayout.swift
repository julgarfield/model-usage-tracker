public enum CardWidth: String, CaseIterable, Codable, Sendable {
    case standard = "Standard"
    case wide = "Wide"
    case fullRow = "Full row"

    public func span(in columns: Int) -> Int {
        switch self {
        case .standard: 1
        case .wide: min(2, columns)
        case .fullRow: columns
        }
    }
}

public enum CardDetail: String, CaseIterable, Codable, Sendable {
    case detailed = "Detailed"
    case summary = "Summary"
}

public enum DashboardLayout {
    public static func rows(widths: [CardWidth], columns: Int) -> [[Int]] {
        let columns = max(1, columns)
        var rows: [[Int]] = []
        var row: [Int] = []
        var used = 0
        for (index, width) in widths.enumerated() {
            let span = width.span(in: columns)
            if used + span > columns {
                rows.append(row)
                row = []
                used = 0
            }
            row.append(index)
            used += span
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }
}
