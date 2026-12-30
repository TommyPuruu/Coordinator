import SwiftUI

/// Tutti gli allegati delle note visibili. Un clic apre la nota, il doppio clic apre il file.
struct AttachmentsGrid: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let items = navigator.attachments
        if items.isEmpty {
            ContentUnavailableView("Nessun allegato", systemImage: "paperclip", description: Text("Qui compaiono i file, le foto e l'audio delle note."))
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 180), spacing: 12)], spacing: 14) {
                    ForEach(items) { item in
                        Button { navigator.selection = [item.note.id] } label: { tile(item) }
                            .buttonStyle(.plain)
                            .simultaneousGesture(TapGesture(count: 2).onEnded { open(item) })
                            .contextMenu {
                                Button("Mostra nella nota") { navigator.selection = [item.note.id] }
                                Button("Apri") { open(item) }.disabled(item.note.locked)
                                Button("Rinomina…") { navigator.dialog = .renameFile(item.file, note: item.note.id) }
                            }
                    }
                }.padding(14)
            }
        }
    }

    private func open(_ item: AttachmentItem) {
        if let url = navigator.library.fileURL(item.file, in: item.note.id) { NSWorkspace.shared.open(url) }
    }

    private func tile(_ item: AttachmentItem) -> some View {
        VStack(spacing: 5) {
            Group {
                if !item.note.locked, Attachments.isImage(item.file) { Thumbnail(url: navigator.library.fileURL(item.file, in: item.note.id)) }
                else { Image(systemName: icon(item.file)).font(.largeTitle).foregroundStyle(.tint) }
            }
            .frame(maxWidth: .infinity).frame(height: 90)
            .background(.background.secondary).clipShape(.rect(cornerRadius: 10))
            Text(item.file).font(.caption).lineLimit(1).truncationMode(.middle)
            Text(item.note.displayTitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }.contentShape(.rect)
    }

    private func icon(_ file: String) -> String {
        switch (file as NSString).pathExtension.lowercased() {
        case "m4a", "mp3", "wav", "aiff": "waveform"
        case "mov", "mp4", "m4v": "film"
        case "pdf": "doc.richtext"
        default: "doc"
        }
    }
}
