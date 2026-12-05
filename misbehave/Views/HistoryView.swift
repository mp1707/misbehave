import MisbehaveKit
import SwiftUI

/// Every point of a connection with its note, newest first, like a little chat:
/// what the partner gave on the left under their mascot, what this person gave on the right.
/// Holding one of your own points changes its note, or takes it back within `AppConfig.deleteWindow`.
struct HistoryView: View {
    var connection: Connection
    @Environment(AppModel.self) private var model
    @Environment(\.look) private var look
    @State private var editing: PointEvent?
    /// Moved forward when a point's time to be taken back runs out, so the view catches up.
    @State private var clock = Date.now

    private struct Day: Identifiable {
        var id: Date
        var events: [PointEvent]
    }

    private var days: [Day] {
        let calendar = Calendar.current
        let sorted = connection.events.sorted { $0.createdAt > $1.createdAt }
        var days: [Day] = []
        for event in sorted {
            let start = calendar.startOfDay(for: event.createdAt)
            if days.last?.id == start {
                days[days.count - 1].events.append(event)
            } else {
                days.append(Day(id: start, events: [event]))
            }
        }
        return days
    }

    /// The next moment one of your points can no longer be taken back.
    private var nextDeleteDeadline: Date? {
        connection.events
            .filter { $0.from == connection.side }
            .map { $0.createdAt.addingTimeInterval(AppConfig.deleteWindow) }
            .filter { $0 > .now }
            .min()
    }

    var body: some View {
        let _ = clock
        let deadline = nextDeleteDeadline
        VStack(spacing: 12) {
            Text("History")
                .cozyFont(.title3, weight: .heavy)
                .ink()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)

            if deadline != nil {
                Label("Tapped by accident? Hold your point to take it back.", systemImage: "hand.tap")
                    .cozyFont(.footnote)
                    .foregroundStyle(.secondary)
                    .ink()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .transition(.opacity)
            }

            if connection.events.isEmpty {
                Text("Every point lands here, together with why it was given.")
                    .cozyFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .ink()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(days) { day in
                        DayLabel(date: day.id)
                            .padding(.top, 4)
                        ForEach(day.events) { event in
                            HistoryRow(
                                event: event,
                                connection: connection,
                                canDelete: event.from == connection.side && event.canBeDeleted(),
                                edit: { editing = event },
                                delete: { withAnimation(.snappy) { model.deletePoint(event.id, in: connection.id) } }
                            )
                        }
                    }
                }
            }
        }
        .animation(.snappy, value: deadline == nil)
        .task(id: deadline) {
            guard let deadline else { return }
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow) + 0.2))
            guard !Task.isCancelled else { return }
            clock = .now
        }
        .sheet(item: $editing) { event in
            PointNoteSheet(
                delta: event.delta,
                partnerName: connection.partnerDisplayName,
                partnerRole: connection.resolvedPartnerRole,
                partnerMascot: connection.partnerMascot,
                editing: event.comment
            ) { note in
                model.editNote(of: event.id, in: connection.id, to: note)
            }
            .themed(look)
        }
    }
}

private struct DayLabel: View {
    var date: Date
    @Environment(\.look) private var look

    var body: some View {
        Group {
            if Calendar.current.isDateInToday(date) {
                Text("Today")
            } else if Calendar.current.isDateInYesterday(date) {
                Text("Yesterday")
            } else if Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) {
                Text(date, format: .dateTime.weekday(.wide).day().month(.wide))
            } else {
                Text(date, format: .dateTime.day().month(.wide).year())
            }
        }
        .cozyFont(.caption, weight: .bold)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(look.palette.blush, in: .capsule)
        .ink()
    }
}

private struct HistoryRow: View {
    var event: PointEvent
    var connection: Connection
    var canDelete: Bool
    var edit: () -> Void
    var delete: () -> Void
    @Environment(\.look) private var look

    private var received: Bool { event.from == connection.side.other }
    private var partnerRole: Role { connection.resolvedPartnerRole }
    /// Whose points these are: the bubble wears their colours.
    private var receiverRole: Role { received ? connection.myRole : partnerRole }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if received {
                MascotSticker(face: connection.partnerMascot, size: 34)
                bubble
                Spacer(minLength: 44)
            } else {
                Spacer(minLength: 44)
                bubble
                    .contentShape(.contextMenuPreview, bubbleShape)
                    .contextMenu {
                        Button("Change note", systemImage: "pencil", action: edit)
                        if canDelete {
                            Button("Delete point", systemImage: "trash", role: .destructive, action: delete)
                        }
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityActions {
            if !received {
                Button("Change note", action: edit)
                if canDelete { Button("Delete point", action: delete) }
            }
        }
    }

    private var bubbleShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 22,
            bottomLeadingRadius: received ? 6 : 22,
            bottomTrailingRadius: received ? 22 : 6,
            topTrailingRadius: 22
        )
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: PushText.signed(event.delta))
                    .cozyFont(.title3, weight: .heavy)
                    .foregroundStyle(received ? AnyShapeStyle(look.tint(for: receiverRole)) : AnyShapeStyle(.white))
                Text(verbatim: event.delta > 0 ? "💕" : "💔")
                    .font(.subheadline)
            }
            // Room for the time, which sits in the top corner however wide the note makes the bubble.
            .padding(.trailing, event.editedAt == nil ? 64 : 80)
            if !event.comment.isEmpty {
                Text(verbatim: event.comment)
                    .cozyFont(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(received ? AnyShapeStyle(look.palette.ink) : AnyShapeStyle(.white))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 3) {
                if event.unsent {
                    Image(systemName: "clock")
                } else if event.editedAt != nil {
                    Image(systemName: "pencil")
                }
                Text(event.createdAt, format: .dateTime.hour().minute())
            }
            .cozyFont(.caption2, weight: .semibold)
            .foregroundStyle(received ? AnyShapeStyle(look.palette.ink) : AnyShapeStyle(.white))
            .opacity(0.7)
            .padding(.top, 15)
            .padding(.trailing, 14)
        }
        .background {
            let shape = bubbleShape
            if received {
                shape.fill(look.palette.card).shadow(color: look.palette.shadow, radius: 8, y: 3)
            } else {
                shape.fill(look.gradient(for: receiverRole)).shadow(color: look.palette.shadow.opacity(1.4), radius: 8, y: 3)
            }
        }
    }

    private var accessibilityText: Text {
        let points = PushText.signed(event.delta)
        let time = event.createdAt.formatted(date: .omitted, time: .shortened)
        let giver = received ? connection.partnerDisplayName : String(localized: "You")
        let edited = event.editedAt == nil ? "" : ", " + String(localized: "edited")
        return Text(verbatim: "\(giver), \(points), \(event.comment), \(time)\(edited)")
    }
}
