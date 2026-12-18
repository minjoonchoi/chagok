import Foundation

/// The history list has already applied visibility, time cutoff, search and filters.
/// Keep its ordering and aggregate each Seoul day with the same Totals as the list.
struct LedgerCalendar {
    struct Day: Identifiable {
        let id: Date
        let number: Int
        let rows: [Entry]
        let totals: Totals
        let isToday: Bool
        let isFuture: Bool
    }

    let days: [Day]
    let leadingBlanks: Int
    let totals: Totals

    init(month: Date, displayed: [Entry], includeExcluded: Bool, now: Date) {
        let cal = Seoul.calendar
        let start = Seoul.month(month)
        let today = cal.startOfDay(for: now)
        leadingBlanks = cal.component(.weekday, from: start) - 1  // Sunday first
        let grouped = Dictionary(grouping: displayed) { cal.startOfDay(for: $0.date) }
        let range = cal.range(of: .day, in: .month, for: start)!
        days = range.map { number in
            let date = cal.date(byAdding: .day, value: number - 1, to: start)!
            let rows = grouped[date] ?? []
            return Day(
                id: date, number: number, rows: rows, totals: Totals(rows, include: includeExcluded),
                isToday: date == today, isFuture: date > today)
        }
        totals = Totals(displayed, include: includeExcluded)
    }

    func selection(_ requested: Date?) -> Day? {
        if let requested, let chosen = days.first(where: { $0.id == requested && !$0.isFuture }) {
            return chosen
        }
        return days.last(where: { !$0.rows.isEmpty && !$0.isFuture })
            ?? days.first(where: { $0.isToday }) ?? days.first(where: { !$0.isFuture })
    }

    // Exact won values remain available in the selected day and VoiceOver.
    static func compact(_ amount: Int64) -> String {
        let value = amount.magnitude
        guard value >= 100_000 else { return amount.comma }
        let units: [(UInt64, String)] = [
            (10_000, "만"), (100_000_000, "억"), (1_000_000_000_000, "조"),
            (10_000_000_000_000_000, "경"),
        ]
        let sign = amount < 0 ? "−" : ""
        for (scale, suffix) in units {
            if value / scale >= 10_000 { continue }
            if value >= 100 * scale {
                let rounded = (value + scale / 2) / scale
                if rounded == 10_000 { continue }
                return sign + String(rounded) + suffix
            }
            let tenths = (value + scale / 20) / (scale / 10)
            return sign + String(tenths / 10) + (tenths % 10 == 0 ? "" : ".\(tenths % 10)") + suffix
        }
        return amount.comma
    }
}
