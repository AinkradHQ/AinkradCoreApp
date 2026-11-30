import AppKit
import CoreUI
import SwiftUI
import UniformTypeIdentifiers

/// Sending and attaching: what Return and the paperclip do.
extension ComposerView {
    func submit() {
        voice.stop()  // a late partial result must not put the sent words back in the field
        if model.canStopTurn(session) { model.enqueue(session.id) } else { Task { await model.send(session.id) } }
    }

    /// The 📎 button: pick files to attach.
    func attach() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        add(p.urls)
        focused.wrappedValue = true
    }

    /// Attach files, once each.
    func add(_ urls: [URL]) {
        var list = files
        for u in urls where !list.contains(u) { list.append(u) }
        model.attachments[session.id] = list
    }

    /// The attached files above the field: a thumbnail for an image, a document glyph otherwise, and a way to remove each.
    var attachmentsRow: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            ScrollView(.horizontal) {
                HStack(spacing: Space.s2) {
                    ForEach(files, id: \.self) { url in AttachmentChip(url: url) { remove(url) } }
                }
            }
            .scrollIndicators(.never)
        }
    }

    func remove(_ url: URL) { model.attachments[session.id] = files.filter { $0 != url } }
}
