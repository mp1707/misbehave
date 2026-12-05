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
            ) { note, _ in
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
            if event.hasImage {
                PointPhoto(id: event.id)
                    .padding(.vertical, 2)
            }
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
        let photo = event.hasImage ? ", " + String(localized: "with a photo") : ""
        return Text(verbatim: "\(giver), \(points)\(photo), \(event.comment), \(time)\(edited)")
    }
}

/// The photo that came with a point, as a small picture in the bubble; a tap shows it full screen.
private struct PointPhoto: View {
    var id: String
    @Environment(AppModel.self) private var model
    @State private var thumbnail: UIImage?
    @State private var isMissing = false
    @State private var isShowingFull = false

    private let width: CGFloat = 220

    var body: some View {
        Group {
            if let thumbnail {
                let ratio = thumbnail.size.height / max(thumbnail.size.width, 1)
                Button { isShowingFull = true } label: {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: min(max(width * ratio, 130), 290))
                        .clipShape(.rect(cornerRadius: 16))
                }
                .buttonStyle(SquishyButtonStyle())
                .accessibilityLabel(Text("Photo"))
            } else if !isMissing {
                RoundedRectangle(cornerRadius: 16)
                    .fill(.white.opacity(0.25))
                    .frame(width: width, height: width * 0.75)
            }
        }
        .task(id: id) {
            let images = model.images
            let loaded = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: images.thumbnailURL(for: id).path)
                    ?? UIImage(contentsOfFile: images.url(for: id).path)?.preparingThumbnail(of: CGSize(width: 640, height: 640))
            }.value
            thumbnail = loaded
            isMissing = loaded == nil
        }
        .fullScreenCover(isPresented: $isShowingFull) {
            FullPhotoView(url: model.images.url(for: id))
        }
    }
}

private struct FullPhotoView: View {
    var url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel(Text("Photo"))
            }
        }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.18), in: .circle)
                .padding(16)
        }
        .contentShape(.rect)
        .onTapGesture { dismiss() }
        .statusBarHidden()
        .task {
            image = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path) }.value
        }
    }
}
