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
    var continuous = false
    var acceptsLabels = false
    var acceptingCodes = true
    let onFound: (String) -> Void
    let onFailed: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.continuous = continuous
        c.acceptsLabels = acceptsLabels
        c.acceptingCodes = acceptingCodes
        c.onFound = onFound
        c.onFailed = onFailed
        return c
    }

    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {
        uiViewController.acceptingCodes = acceptingCodes
        uiViewController.onFound = onFound
        uiViewController.onFailed = onFailed
    }
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var continuous = false
    var acceptsLabels = false
    var acceptingCodes = true
    private var lastCode: String?
    var onFound: ((String) -> Void)?
    var onFailed: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "se.retrohive.scanner.capture")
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
        var supported: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce, .code128, .code39]
        if acceptsLabels { supported.append(.qr) }
        output.metadataObjectTypes = supported.filter { output.availableMetadataObjectTypes.contains($0) }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.layer.bounds
        view.layer.addSublayer(layer)
        preview = layer

        // Off the main thread: starting a session blocks for a noticeable
        // moment, and doing it here freezes the sheet as it appears.
        captureQueue.async { [session] in session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.layer.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        captureQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard acceptingCodes, !handled,
              let object = objects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue?.trimmingCharacters(in: .whitespaces),
              !value.isEmpty else { return }
        guard value != lastCode else { return }
        lastCode = value
        handled = !continuous
        // A short haptic, because somebody holding a phone at a shelf is looking
        // at the box rather than at the screen.
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onFound?(value)
    }
}

/// The scanner as a sheet: a live preview, a line of guidance, and a way out.
struct ScannerSheet: View {
    let title: String
    var acceptsLabels = false
    let onFound: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var problem: String?
    @State private var enteringCode = false
    @State private var enteredCode = ""

    var body: some View {
        ZStack {
            if enteringCode || problem != nil {
                Form {
                    if let problem { Text(problem) }
                    TextField("Enter code", text: $enteredCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { submit(enteredCode) }
                    Button(acceptsLabels ? "Look up code" : "Use code") { submit(enteredCode) }
                        .disabled(enteredCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                ScannerView(
                    acceptsLabels: acceptsLabels,
                    onFound: submit,
                    onFailed: { problem = $0 }
                )
                .ignoresSafeArea()

                VStack {
                    Spacer()
                    Text(acceptsLabels ? "Point the camera at a barcode or RetroHive label" : "Point the camera at the barcode")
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
            if problem == nil {
                ToolbarItem(placement: .primaryAction) {
                    Button(enteringCode ? "Camera" : "Enter code") { enteringCode.toggle() }
                }
            }
        }
    }

    private func submit(_ rawCode: String) {
        let value = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        onFound(value)
        dismiss()
    }
}
