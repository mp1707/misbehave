import MisbehaveKit
import SwiftUI

/// Asked after tapping + or −: a point only goes out with a note, so the partner knows what it is for.
/// With `editing`, the same sheet changes the note of a point already given.
struct PointNoteSheet: View {
    var delta: Int
    var partnerName: String
    var partnerRole: Role
    var partnerMascot: String
    /// The note as it is now, when changing it.
    var editing: String?
    var send: (String) -> Void
    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(
        delta: Int,
        partnerName: String,
        partnerRole: Role,
        partnerMascot: String,
        editing: String? = nil,
        send: @escaping (String) -> Void
    ) {
        self.delta = delta
        self.partnerName = partnerName
        self.partnerRole = partnerRole
        self.partnerMascot = partnerMascot
        self.editing = editing
        self.send = send
        _text = State(initialValue: editing ?? "")
    }

    private var note: String { AppConfig.cleanComment(text) }
    private var isGift: Bool { delta > 0 }
    private var canSend: Bool { !note.isEmpty && note != editing }

    private var question: LocalizedStringKey {
        if editing != nil { return "What should the note say?" }
        return isGift ? "What was so nice?" : "What went wrong?"
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 14) {
                MascotSticker(face: partnerMascot, size: 60, badge: isGift ? "💖" : "💔")
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(PushText.signed(delta)) · \(partnerName)")
                        .cozyFont(.title2, weight: .heavy)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(question)
                        .cozyFont(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .ink()

            TextField("Because you…", text: $text, axis: .vertical)
                .lineLimit(1...4)
                .cozyFont(.body)
                .submitLabel(.send)
                .focused($isFocused)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(look.palette.card, in: .rect(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(look.tint(for: partnerRole).opacity(isFocused ? 0.5 : 0.2), lineWidth: 1.5) }
                .onChange(of: text) { _, new in
                    // Return sends instead of starting a new line.
                    guard new.contains("\n") else { return }
                    text = new.replacingOccurrences(of: "\n", with: "")
                    submit()
                }

            Button(action: submit) {
                if editing != nil {
                    Label("Save the note", systemImage: "checkmark")
                } else {
                    Label(isGift ? "Give the point" : "Take the point", systemImage: "paperplane.fill")
                }
            }
            .buttonStyle(ProminentButtonStyle(role: partnerRole))
            .disabled(!canSend)
            .opacity(canSend ? 1 : 0.45)
            .animation(.snappy, value: canSend)
        }
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(262)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(look.palette.background)
        .onAppear { isFocused = true }
    }

    private func submit() {
        guard canSend else { return }
        send(note)
        dismiss()
    }
}
