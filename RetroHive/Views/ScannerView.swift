import SwiftUI
import AVFoundation

/// Reading a barcode with the camera.
///
/// A thin wrapper over AVFoundation rather than a library: the whole job is a
/// capture session, one metadata output and a delegate callback, and a
/// dependency for that would be more to keep current than to write.
///
/// The symbologies are the ones printed on the things this catalogues. EAN-13
/// and UPC-A cover almost every boxed release since the mid-eighties; EAN-8 is
/// the short form on small packaging; Code 128 and Code 39 are what somebody's
/// own inventory labels are printed in, which is a real case for a shelf that
/// has been catalogued before.
struct ScannerView: UIViewControllerRepresentable {
    /// Handed the code, once. The sheet closes on the first read.
    let onFound: (String) -> Void
    let onFailed: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.onFound = onFound
        c.onFailed = onFailed
        return c
    }

    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onFound: ((String) -> Void)?
    var onFailed: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    /// One code per presentation. A barcode in view is read many times a second,
    /// and without this the sheet would try to close on every frame.
    private var handled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            // A simulator has no camera, and a phone can have it disabled by
            // policy. Said plainly rather than left as a black rectangle.
            onFailed?("This device has no camera available.")
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onFailed?("The camera could not be set up for scanning.")
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        // Set after adding the output: the available types are empty until then,
        // and assigning an unavailable type raises an exception rather than
        // failing quietly.
        output.metadataObjectTypes = [.ean13, .ean8, .upce, .code128, .code39]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.layer.bounds
        view.layer.addSublayer(layer)
        preview = layer

        // Off the main thread: starting a session blocks for a noticeable
        // moment, and doing it here freezes the sheet as it appears.
        Task.detached { [session] in session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.layer.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning {
            Task.detached { [session] in session.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !handled,
              let object = objects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue?.trimmingCharacters(in: .whitespaces),
              !value.isEmpty else { return }
        handled = true
        // A short haptic, because somebody holding a phone at a shelf is looking
        // at the box rather than at the screen.
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onFound?(value)
    }
}

/// The scanner as a sheet: a live preview, a line of guidance, and a way out.
struct ScannerSheet: View {
    let title: String
    let onFound: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var problem: String?

    var body: some View {
        ZStack {
            if let problem {
                VStack(spacing: 12) {
                    Text(problem)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(palette.text)
                    Text("You can still type the number by hand.")
                        .font(.footnote)
                        .foregroundStyle(palette.dim)
                }
                .padding(28)
            } else {
                ScannerView(
                    onFound: { code in
                        onFound(code)
                        dismiss()
                    },
                    onFailed: { problem = $0 }
                )
                .ignoresSafeArea()

                VStack {
                    Spacer()
                    Text("Point the camera at the barcode")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 40)
                }
            }
        }
        .background(palette.base)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }
}
