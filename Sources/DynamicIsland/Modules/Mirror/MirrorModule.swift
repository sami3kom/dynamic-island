import AVFoundation
import AppKit
import Observation
import SwiftUI

/// Mirror: a quick look at yourself before a call. The camera runs ONLY
/// while this card is on screen (the green camera light tells the truth).
@MainActor
@Observable
final class MirrorModule: IslandModule {
    let id = "mirror"
    let priority = 5
    var isActive: Bool { false }
    var pageTitle: String? { "Mirror" }
    var isAvailableAsPage: Bool { hasCamera }
    /// Checked once at launch, on main (not on every render).
    private let hasCamera = AVCaptureDevice.default(for: .video) != nil

    @ObservationIgnored var onActiveChange: (() -> Void)?
    @ObservationIgnored var onPeek: (() -> Void)?

    /// Click the preview: the island widens and the picture grows.
    var isLarge = false
    var expandedWidthScale: CGFloat { isLarge ? 1.45 : 1 }

    func compactLeading() -> AnyView { AnyView(EmptyView()) }
    func compactTrailing() -> AnyView { AnyView(EmptyView()) }
    func expanded() -> AnyView { AnyView(MirrorCard(module: self)) }
}

/// Owns the capture session; started on appear, stopped on disappear.
/// Also pauses whenever the Mac sleeps, the screen sleeps or locks (lid
/// closed, user switched), and resumes on wake only if the card is still shown.
final class MirrorCamera: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dynamicisland.mirror")
    private var configured = false
    /// Queue-confined: the card is on screen.
    private var wanted = false
    /// Queue-confined: why the camera must stay off (Mac asleep, screen asleep,
    /// session switched away, screen locked). Each clears on its own wake event.
    private var pauseReasons: Set<String> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        let pairs: [(NotificationCenter, String, Notification.Name, Notification.Name)] = [
            (ws, "sleep", NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (ws, "screen", NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (ws, "session", NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
            (dist, "lock", Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked")),
        ]
        for (center, reason, pause, resume) in pairs {
            observers.append((center, center.addObserver(forName: pause, object: nil, queue: nil) { [weak self] _ in
                self?.setPaused(true, reason)
            }))
            observers.append((center, center.addObserver(forName: resume, object: nil, queue: nil) { [weak self] _ in
                self?.setPaused(false, reason)
            }))
        }
    }

    deinit {
        for (center, token) in observers { center.removeObserver(token) }
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    func start() {
        queue.async { [self] in
            wanted = true
            apply()
        }
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            apply()
        }
    }

    private func setPaused(_ value: Bool, _ reason: String) {
        queue.async { [self] in
            if value { pauseReasons.insert(reason) } else { pauseReasons.remove(reason) }
            apply()
        }
    }

    /// Runs the camera exactly when the card is shown and the Mac is awake.
    private func apply() {
        if wanted && pauseReasons.isEmpty {
            if !configured {
                session.beginConfiguration()
                session.sessionPreset = .high
                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                }
                session.commitConfiguration()
                configured = true
            }
            if !session.isRunning { session.startRunning() }
        } else if session.isRunning {
            session.stopRunning()
        }
    }
}

private struct MirrorCard: View {
    let module: MirrorModule
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var camera = MirrorCamera()

    var body: some View {
        Group {
            switch access {
            case .authorized:
                CameraPreview(session: camera.session)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))   // concentric with the island
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(Motion.resize) { module.isLarge.toggle() }
                        Haptics.tick()
                    }
                    .help(module.isLarge ? "Click to make it smaller" : "Click to make it bigger")
                    .onAppear { camera.start() }
                    .onDisappear {
                        camera.stop()
                        module.isLarge = false
                    }
            case .notDetermined:
                prompt(text: "See yourself before a call", button: "Turn On Camera") {
                    AVCaptureDevice.requestAccess(for: .video) { ok in
                        DispatchQueue.main.async { access = ok ? .authorized : .denied }
                    }
                }
            default:
                prompt(text: "Camera access is off", button: "Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func prompt(text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "camera")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(IslandType.secondary)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(IslandType.secondary)
            Button(button, action: action)
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(.white.opacity(0.12)))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 120)
    }
}

/// Live preview, not flipped: you see yourself the way the camera (and a call) does.
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewView { PreviewView(session: session) }
    func updateNSView(_ nsView: PreviewView, context: Context) { nsView.applyOrientation() }
}

/// Hosts the preview layer and flips it left-right, like a real mirror
/// (raise your right hand, it moves on the right).
/// The layer's connection only exists once the session runs, so the setting
/// is applied when it starts and again on every layout.
final class PreviewView: NSView {
    private let preview: AVCaptureVideoPreviewLayer
    private var observer: NSObjectProtocol?

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        layer = preview
        observer = NotificationCenter.default.addObserver(forName: AVCaptureSession.didStartRunningNotification,
                                                          object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyOrientation() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override func layout() {
        super.layout()
        applyOrientation()
    }

    func applyOrientation() {
        guard let c = preview.connection, c.isVideoMirroringSupported else { return }
        if c.automaticallyAdjustsVideoMirroring { c.automaticallyAdjustsVideoMirroring = false }
        if !c.isVideoMirrored { c.isVideoMirrored = true }
    }
}
