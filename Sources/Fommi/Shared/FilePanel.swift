import SwiftUI
import UniformTypeIdentifiers

struct FileButton: View {
    let model: Workspace
    let files: FileTransfer
    var panel: Panel = .files
    var openWindow: (() -> Void)?

    var body: some View {
        let incoming = files.phase == .incoming
        let title = incoming ? L("Incoming file") : L("File transfer")
        Button {
            model.session.blur()
            openWindow?()
            model.panel = panel
        } label: {
            Label(title, systemImage: incoming ? "arrow.down.doc.fill" : "arrow.up.doc")
                .foregroundStyle(incoming ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        }
        .help(title)
        .disabled(model.panel != nil)
        .accessibilityIdentifier("session.files")
    }
}

struct FilePanel: View {
    let files: FileTransfer
    let peer: String
    var pausesInput = false
    @Environment(\.dismiss) private var dismiss
    @State private var pickerReady = false
    @State private var picking = false
    @State private var folder = false
    @State private var selection = UUID()

    private var status: String {
        switch files.phase {
        case .idle: L("Choose one file up to 8 MiB. The recipient must choose where to save it.")
        case .reading: L("Reading file…")
        case .waiting, .confirming: L("Waiting for the recipient…")
        case .incoming: L("Choose a folder to accept and save this file. Existing files won’t be replaced.")
        case .opening, .receiving: L("Receiving file…")
        case .sending: L("Sending file…")
        case .saving: L("Saving file…")
        case .sent: L("Saved by the recipient")
        case .saved: L("File saved")
        case .cancelled: L("Transfer cancelled")
        case .failed: L("Transfer failed. Check the file and folder, then try again.")
        case .tooLarge: L("Choose a file no larger than 8 MiB.")
        case .exists: L("A file with this name already exists. Nothing was replaced.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(L("File transfer"), systemImage: "doc.on.doc").font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(L("Done")) { dismiss() }
            }
            Text(verbatim: peer).font(.headline)
            if !files.name.isEmpty && files.phase != .tooLarge && files.phase != .reading {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: files.name).fixedSize(horizontal: false, vertical: true)
                    Text(Int64(files.count), format: .byteCount(style: .file)).font(.caption).foregroundStyle(.secondary)
                    if files.phase == .receiving || files.phase == .sending {
                        ProgressView(value: Double(files.offset), total: Double(max(files.count, 1)))
                            .accessibilityLabel(status)
                    }
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: .rect(cornerRadius: 14)).privacySensitive()
            }
            Text(status).fixedSize(horizontal: false, vertical: true)
            #if os(macOS)
            if pausesInput {
                Text(L("Remote input on this Mac pauses while this panel is open."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            #endif
            if files.phase == .incoming || !files.busy {
                Button {
                    folder = files.phase == .incoming
                    selection = files.selection
                    picking = true
                } label: {
                    Label(files.busy ? L("Choose folder and save") : L("Choose file to send"),
                          systemImage: files.busy ? "folder" : "arrow.up.doc")
                }.buttonStyle(PrimaryButton(wide: true))
                #if os(macOS)
                .disabled(pausesInput && !pickerReady)
                .task(id: pausesInput) {
                    pickerReady = false
                    guard pausesInput else { return }
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    pickerReady = true
                }
                #endif
            }
            if files.busy && files.phase != .saving && files.phase != .confirming {
                Button(files.phase == .incoming ? L("Decline") : L("Cancel"), role: .cancel) {
                    files.cancel()
                }.frame(maxWidth: .infinity)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: folder ? [.folder] : [.data],
                      allowsMultipleSelection: false) { result in
            files.pick(try? result.get().first, selection: selection)
        } onCancellation: {
            // Keep an incoming offer available until explicit refusal or timeout.
        }
    }
}
