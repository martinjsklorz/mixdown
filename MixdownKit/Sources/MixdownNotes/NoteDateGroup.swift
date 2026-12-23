import Foundation

/// The section a note is listed under, like Apple Notes: today, the seven days before, then
/// each earlier month.
public enum NoteDateGroup: Hashable, Sendable {
    case today
    /// The seven calendar days before today.
    case previousSevenDays
    /// An earlier month, as its first day's start.
    case month(Date)

    /// Dates in the future count as today.
    public init(date: Date, now: Date = .now, calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: self = .today
        case 1...7: self = .previousSevenDays
        default: self = .month(calendar.dateInterval(of: .month, for: day)?.start ?? day)
        }
    }
}

extension NoteDateGroup {
    /// Dates around `date`, which is in this group, that are surely in it too: the same day or, as
    /// a month's first week may be in another group, the same month up to that day.
    fileprivate func dates(around date: Date, calendar: Calendar) -> Range<Date> {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return date..<date }
        switch self {
        case .today, .previousSevenDays: return day.start..<day.end
        case .month(let start): return min(start, day.start)..<day.end
        }
    }
}

/// A run of notes listed under one heading: the pinned notes, or notes that share a
/// `NoteDateGroup`.
public struct NoteSection: Sendable, Equatable, Identifiable {
    public enum Group: Hashable, Sendable {
        case pinned
        case date(NoteDateGroup)
    }

    public var group: Group
    public var notes: [NoteDocument]

    public var id: Group { group }

    /// The pinned notes first, then the others grouped by date. `notes` must already be sorted
    /// newest first; each section keeps their order.
    public static func sections(
        for notes: [NoteDocument],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [NoteSection] {
        let pinned = notes.filter(\.isPinned)
        var sections = pinned.isEmpty ? [] : [NoteSection(group: .pinned, notes: pinned)]
        // The dates the last group worked out covers, as most notes share it with the one before:
        // the calendar takes a while to ask for each note, and the sidebar asks as it's drawn.
        var current: (group: NoteDateGroup, dates: Range<Date>)?
        for note in notes where !note.isPinned {
            if current?.dates.contains(note.createdAt) != true {
                let group = NoteDateGroup(date: note.createdAt, now: now, calendar: calendar)
                current = (group, group.dates(around: note.createdAt, calendar: calendar))
            }
            guard let current else { continue }
            let group = Group.date(current.group)
            if sections.last?.group == group {
                sections[sections.count - 1].notes.append(note)
            } else {
                sections.append(NoteSection(group: group, notes: [note]))
            }
        }
        return sections
    }

    /// The note to select once the one with `id` is removed from `notes`, the notes in the order
    /// the sidebar lists them: the one below it, or the one above if it was the last. `nil` if it
    /// was the only one, or isn't in `notes`.
    public static func selectionAfterRemoving(_ id: NoteDocument.ID, from notes: [NoteDocument]) -> NoteDocument.ID? {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return nil }
        let remaining = notes.filter { $0.id != id }
        return remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
    }
}
