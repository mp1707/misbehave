import MisbehaveKit
import PhotosUI
import SwiftUI

/// Asked after tapping + or −: a point only goes out with a note, so the partner knows what it is for.
/// A photo can come along; it is compressed right after picking. With `editing`, the same sheet
/// changes the note of a point already given (the photo stays as it is).
struct PointNoteSheet: View {
    var delta: Int
    var partnerName: String
    var partnerRole: Role
    var partnerMascot: String
    /// The note as it is now, when changing it.
    var editing: String?
    var send: (String, Data?) -> Void
    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var isFocused: Bool
    @State private var pickedItem: PhotosPickerItem?
    @State private var photo: Data?
    @State private var preview: UIImage?
    @State private var isLoadingPhoto = false

    init(
        delta: Int,
        partnerName: String,
        partnerRole: Role,
        partnerMascot: String,
        editing: String? = nil,
        send: @escaping (String, Data?) -> Void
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
    private var canSend: Bool { !note.isEmpty && note != editing && !isLoadingPhoto }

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

            HStack(spacing: 12) {
                if editing == nil {
                    photoButton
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

    /// A round button that becomes the picked photo, with a little cross to drop it again.
    private var photoButton: some View {
        let label = PhotoButtonLabel(preview: preview, isLoading: isLoadingPhoto, tint: look.tint(for: partnerRole), card: look.palette.card)
        return PhotosPicker(selection: $pickedItem, matching: .images, preferredItemEncoding: .compatible) {
            label
        }
        .buttonStyle(SquishyButtonStyle())
        .accessibilityLabel(preview == nil ? Text("Add a photo") : Text("Change the photo"))
        .overlay(alignment: .topTrailing) {
            if preview != nil {
                Button {
                    withAnimation(.snappy) {
                        pickedItem = nil
                        photo = nil
                        preview = nil
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, look.tint(for: partnerRole))
                }
                .accessibilityLabel(Text("Remove the photo"))
                .offset(x: 5, y: -5)
            }
        }
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        isLoadingPhoto = true
        defer { isLoadingPhoto = false }
        guard let raw = try? await item.loadTransferable(type: Data.self) else { return }
        let compressed = await Task.detached(priority: .userInitiated) { PointImages.compress(raw) }.value
        guard pickedItem == item, let compressed else { return }
        withAnimation(.snappy) {
            photo = compressed
            preview = UIImage(data: compressed)
        }
    }

    private func submit() {
        guard canSend else { return }
        send(note, photo)
        dismiss()
    }
}

private struct PhotoButtonLabel: View {
    var preview: UIImage?
    var isLoading: Bool
    var tint: Color
    var card: Color

    var body: some View {
        ZStack {
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFill()
            } else if isLoading {
                ProgressView()
            } else {
                Image(systemName: "photo.badge.plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: 54, height: 54)
        .background(card)
        .clipShape(.circle)
        .overlay { Circle().strokeBorder(tint.opacity(0.25), lineWidth: 1.5) }
    }
}
