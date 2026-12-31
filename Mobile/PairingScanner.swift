import AVFoundation
import SwiftUI
import VisionKit

struct PairingScanner: View {
    let model: Workspace
    var addManually: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var authorized = false
    @State private var scanned: String?
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let issue {
                    ScrollView {
                        VStack(spacing: 18) {
                            Image(systemName: "qrcode.viewfinder").font(.largeTitle).accessibilityHidden(true)
                            Text(issue)
                            if scanned != nil {
                                Button(L("Scan again")) {
                                    scanned = nil
                                    self.issue = nil
                                }.buttonStyle(PrimaryButton()).accessibilityIdentifier("scan.retry")
                            } else if AVCaptureDevice.authorizationStatus(for: .video) == .denied,
                                      let settings = URL(string: UIApplication.openSettingsURLString) {
                                Button(L("Settings")) { UIApplication.shared.open(settings) }.buttonStyle(PrimaryButton())
                            }
                            Button(addManually == nil ? L("Back") : L("Add manually")) {
                                addManually?()
                                dismiss()
                            }.buttonStyle(.glass).controlSize(.large).accessibilityIdentifier("scan.alternative")
                        }.frame(maxWidth: .infinity)
                    }.defaultScrollAnchor(.center, for: .alignment)
                } else if scanned != nil {
                    ProgressView(L("Verifying computer…"))
                } else if authorized {
                    Text(L("Scan the Fommi QR code on your own Mac or PC. This saves the computer without granting control."))
                    CameraReader { value in
                        guard scanned == nil, issue == nil else { return }
                        if let value { scanned = value }
                        else { issue = L("QR scanning is unavailable. Use a pairing code or enter an address.") }
                    }
                    .clipShape(.rect(cornerRadius: 24))
                    Text(L("On Mac, choose Settings → Pair a mobile device → Show QR code. On Windows, choose Pair mobile."))
                        .font(.callout).foregroundStyle(.secondary)
                } else { ProgressView() }
            }
            .multilineTextAlignment(.center).padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Mist())
            .navigationTitle(L("Scan QR code")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
        }
        .task {
            guard !model.demo, model.session.target == nil else { issue = Problem.busy.message; return }
            guard !model.storageError else { issue = Problem.secureStore.message; return }
            guard DataScannerViewController.isSupported,
                  await AVCaptureDevice.requestAccess(for: .video),
                  DataScannerViewController.isAvailable else {
                issue = AVCaptureDevice.authorizationStatus(for: .video) == .denied
                    ? L("Camera unavailable. Allow camera access in Settings or add an address manually.")
                    : L("QR scanning is unavailable. Use a pairing code or enter an address.")
                return
            }
            authorized = true
        }
        .task(id: scanned) {
            guard let scanned else { return }
            do {
                try await model.pair(scanned)
                dismiss()
            } catch is CancellationError { return }
            catch let problem as Problem {
                switch problem {
                case .ended, .lost, .timeout, .portClosed, .unreachable:
                    issue = L("Pairing didn’t finish. Check both devices are on the same network and show a new code.")
                default: issue = problem.message
                }
            } catch { issue = Problem.invalidCode.message }
        }
        .onChange(of: phase) { _, value in if value == .background { dismiss() } }
    }
}

private struct CameraReader: UIViewControllerRepresentable {
    let result: @MainActor (String?) -> Void

    func makeUIViewController(context: Context) -> Preview {
        let view = Preview()
        view.result = result
        return view
    }

    func updateUIViewController(_ controller: Preview, context: Context) {}

    @MainActor final class Preview: UIViewController, DataScannerViewControllerDelegate {
        var result: @MainActor (String?) -> Void = { _ in }
        private let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true
        )

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scanner.delegate = self
            do { try scanner.startScanning() } catch { result(nil) }
        }

        override func viewWillDisappear(_ animated: Bool) {
            scanner.delegate = nil
            scanner.stopScanning()
            super.viewWillDisappear(animated)
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for case .barcode(let item) in items {
                guard let text = item.payloadStringValue else { continue }
                scanner.stopScanning()
                result(text)
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            result(nil)
        }
    }
}
