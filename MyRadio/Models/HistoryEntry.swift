import Foundation

struct HistoryEntry: Codable, Identifiable {
    let id: UUID
    let stationUUID: String
    let stationName: String
    let playedAt: Date
    var duration: TimeInterval  // seconds

    var durationFormatted: String {
        DurationLabel.narrow(seconds: duration)
    }

    var timeFormatted: String {
        // Locale-aware: respects 12/24-hour conventions and localized numerals
        // (e.g. Persian digits), unlike a hard-coded "HH:mm".
        playedAt.formatted(date: .omitted, time: .shortened)
    }
}

struct HistoryGroup: Identifiable {
    let day: Date
    var items: [HistoryEntry]

    var id: Date { day }

    var dayLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return String(localized: "Today") }
        if cal.isDateInYesterday(day) { return String(localized: "Yesterday") }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: day)
    }
}
