import SwiftUI

/// Quiet Home greeting. Time of day and first name only — no rotating slogans.
struct TaktHeroBanner: View {
    var displayName: String

    @Environment(\.colorScheme) private var colorScheme

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.timeZone = .current
        return cal
    }

    private var greetingLine: String {
        let period = periodGreeting()
        let first = firstName(from: displayName)
        if first.isEmpty {
            return period
        }
        return "\(period), \(first)"
    }

    private func firstName(from full: String) -> String {
        let t = full.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        return String(t.split(separator: " ").first ?? "")
    }

    /// Uses the user's current calendar and **TimeZone.current** (device setting).
    private func periodGreeting(now: Date = .now) -> String {
        let hour = calendar.component(.hour, from: now)
        switch hour {
        case 5 ..< 12:
            return "Good morning"
        case 12 ..< 17:
            return "Good afternoon"
        case 17 ..< 22:
            return "Good evening"
        default:
            return "Good night"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(greetingLine)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text("Start a talk, or pick up where you left off.")
                .font(.body)
                .foregroundStyle(TaktTheme.secondaryLabel(for: colorScheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    TaktHeroBanner(displayName: "Jordan")
        .padding()
        .background(Color.black)
}
