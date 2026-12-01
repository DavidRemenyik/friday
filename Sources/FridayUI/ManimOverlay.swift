import AppKit
import AVFoundation
import CoreVideo
import QuartzCore

@MainActor
public final class ManimOverlay: NSObject {
    public static let shared = ManimOverlay()

    public var log: (String) -> Void = { print($0) }
    public var invisible = false
    public var dismissOnInput = true
    public var finished: () -> Void = {}
    public var dismissed: () -> Void = {}
    var dismissFadeDuration: TimeInterval = 0.18
    var fadeCompleted: (() -> Void)?

    private var panel: NSPanel?
    private var stage: ManimStageView?
    private var player: AVPlayer?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var endObserver: NSObjectProtocol?
    private var clearWork: DispatchWorkItem?
    private var currentURL: URL?
    private var currentBright = false
    private var generation = 0
    private var active = false
    private var monitors: [Any] = []

    var isMonitoringInput: Bool { !monitors.isEmpty }
    var isPanelVisible: Bool { panel?.isVisible == true }

    @discardableResult
    public func play(
        url: URL,
        on screen: NSScreen,
        brightBackdrop: Bool = false,
        holdAfterFinish: TimeInterval = 5.0,
        onFinished: (() -> Void)? = nil
    ) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            log("manim overlay: file not found at \(url.path)")
            return false
        }
        stopPlayback(orderOut: false)
        generation += 1
        let activeGen = generation
        active = true
        currentURL = url
        currentBright = brightBackdrop

        let host = ensurePanel(on: screen)
        host.configure(brightBackdrop: brightBackdrop)

        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        ])
        item.add(output)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.actionAtItemEnd = .pause
        avPlayer.isMuted = true

        host.playerLayer.player = avPlayer
        host.alphaValue = 0

        self.player = avPlayer
        self.videoOutput = output

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == activeGen else { return }
                onFinished?()
                self.finished()
                guard holdAfterFinish >= 0 else { return }
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.generation == activeGen else { return }
                        self.fadeOutAndClear(generation: activeGen)
                    }
                }
                self.clearWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + holdAfterFinish, execute: work)
            }
        }

        panel?.setFrame(screen.frame, display: true)
        panel?.alphaValue = invisible ? 0 : 1
        panel?.orderFrontRegardless()
        if !invisible && dismissOnInput { startWatching() } else { stopWatching() }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            host.animator().alphaValue = 1
        }
        avPlayer.play()
        return true
    }

    public func clear() {
        generation += 1
        active = false
        stopPlayback(orderOut: true)
    }

    func handleInput(_ event: NSEvent) {
        guard active, InkOverlay.shouldDismiss(event) else { return }
        dismiss()
    }

    public func dismiss() {
        guard active else { return }
        active = false
        stopWatching()
        generation += 1
        let activeGen = generation
        dismissed()
        if let stage, dismissFadeDuration > 0, !invisible {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = self.dismissFadeDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                stage.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    defer { self?.fadeCompleted?() }
                    guard let self, self.generation == activeGen else { return }
                    self.stopPlayback(orderOut: true)
                }
            })
        } else {
            stopPlayback(orderOut: true)
            fadeCompleted?()
        }
    }

    public var isShowing: Bool {
        active && panel?.isVisible == true && player != nil
    }

    public func snapshot(at seconds: Double? = nil, to file: URL, done: @escaping (Bool) -> Void) {
        guard let url = currentURL else { return done(false) }
        let frameSize = panel?.frame.size ?? CGSize(width: 1280, height: 720)
        let bright = currentBright

        if seconds == nil, let output = videoOutput, let item = player?.currentItem {
            let time = item.currentTime()
            if time.isNumeric, output.hasNewPixelBuffer(forItemTime: time),
               let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                let ciImage = CIImage(cvPixelBuffer: buffer)
                let context = CIContext()
                if let cgImage = context.createCGImage(ciImage, from: ciImage.extent) {
                    done(Self.writeComposite(frame: cgImage, canvasSize: frameSize, brightBackdrop: bright, to: file))
                    return
                }
            }
        }

        let targetSeconds = seconds ?? max(0.2, (player?.currentTime().seconds ?? 0.5))
        Task {
            let saved = await Self.captureFrame(from: url, at: targetSeconds, canvasSize: frameSize, brightBackdrop: bright, to: file)
            done(saved)
        }
    }

    public static func captureFrame(
        from url: URL,
        at seconds: Double,
        canvasSize: CGSize = CGSize(width: 1280, height: 720),
        brightBackdrop: Bool = false,
        to file: URL
    ) async -> Bool {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        do {
            let (cgImage, _) = try await generator.image(at: target)
            return writeComposite(frame: cgImage, canvasSize: canvasSize, brightBackdrop: brightBackdrop, to: file)
        } catch {
            return false
        }
    }

    private static func writeComposite(frame: CGImage, canvasSize: CGSize, brightBackdrop: Bool, to file: URL) -> Bool {
        let width = max(1, Int(canvasSize.width.rounded()))
        let height = max(1, Int(canvasSize.height.rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let stageRect = ManimStageView.videoRect(in: CGRect(x: 0, y: 0, width: width, height: height))
        ManimStageView.drawRadialScrim(in: ctx, bounds: stageRect, brightBackdrop: brightBackdrop)

        let aspect = CGFloat(frame.width) / max(1, CGFloat(frame.height))
        let fitted = ManimStageView.aspectFit(aspect: aspect, inside: stageRect)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.draw(frame, in: fitted)
        ctx.restoreGState()

        guard let out = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: file)) != nil
    }

    private func fadeOutAndClear(generation activeGen: Int) {
        guard let stage, self.generation == activeGen else { return }
        active = false
        stopWatching()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            stage.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == activeGen else { return }
                self.stopPlayback(orderOut: true)
            }
        })
    }

    private func startWatching() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleInput(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleInput(event) }
            return event
        }) { monitors.append(local) }
    }

    private func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func stopPlayback(orderOut: Bool) {
        clearWork?.cancel()
        clearWork = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        videoOutput = nil
        stage?.playerLayer.player = nil
        if orderOut {
            active = false
            stopWatching()
            currentURL = nil
            panel?.orderOut(nil)
        }
    }

    private func ensurePanel(on screen: NSScreen) -> ManimStageView {
        if let stage { return stage }
        let view = ManimStageView(frame: CGRect(origin: .zero, size: screen.frame.size))
        let panel = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        panel.contentView = view
        self.panel = panel
        self.stage = view
        return view
    }
}

private final class ManimStageView: NSView {
    let playerLayer = AVPlayerLayer()
    private let scrimLayer = CALayer()
    private var brightBackdrop = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false

        scrimLayer.backgroundColor = NSColor.clear.cgColor
        scrimLayer.isOpaque = false
        layer?.addSublayer(scrimLayer)

        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.clear.cgColor
        playerLayer.isOpaque = false
        playerLayer.shadowColor = NSColor.black.cgColor
        playerLayer.shadowOpacity = 0.78
        playerLayer.shadowRadius = 9
        playerLayer.shadowOffset = CGSize(width: 0, height: -2)
        layer?.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(brightBackdrop: Bool) {
        self.brightBackdrop = brightBackdrop
        updateScrim()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let target = Self.videoRect(in: bounds)
        scrimLayer.frame = target.insetBy(dx: -target.width * 0.08, dy: -target.height * 0.1)
        playerLayer.frame = target
        updateScrim()
        CATransaction.commit()
    }

    private func updateScrim() {
        let size = scrimLayer.bounds.size
        guard size.width > 4, size.height > 4 else { return }
        let w = Int(min(640, size.width.rounded()))
        let h = Int(min(360, size.height.rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        Self.drawRadialScrim(in: ctx, bounds: CGRect(x: 0, y: 0, width: w, height: h), brightBackdrop: brightBackdrop)
        scrimLayer.contents = ctx.makeImage()
    }

    static func videoRect(in bounds: CGRect) -> CGRect {
        let insetX = bounds.width * 0.09
        let insetY = bounds.height * 0.11
        return bounds.insetBy(dx: insetX, dy: insetY)
    }

    static func aspectFit(aspect: CGFloat, inside rect: CGRect) -> CGRect {
        let rectAspect = rect.width / max(1, rect.height)
        if aspect > rectAspect {
            let h = rect.width / aspect
            return CGRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h)
        } else {
            let w = rect.height * aspect
            return CGRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: rect.height)
        }
    }

    static func drawRadialScrim(in ctx: CGContext, bounds: CGRect, brightBackdrop: Bool) {
        let centerAlpha: CGFloat = brightBackdrop ? 0.82 : 0.46
        let midAlpha: CGFloat = brightBackdrop ? 0.56 : 0.22
        let colors = [
            NSColor(calibratedRed: 0.02, green: 0.04, blue: 0.08, alpha: centerAlpha).cgColor,
            NSColor(calibratedRed: 0.02, green: 0.04, blue: 0.08, alpha: midAlpha).cgColor,
            NSColor(calibratedRed: 0.02, green: 0.04, blue: 0.08, alpha: 0).cgColor,
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.62, 1.0]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
        ctx.saveGState()
        ctx.translateBy(x: bounds.midX, y: bounds.midY)
        ctx.scaleBy(x: bounds.width * 0.5, y: bounds.height * 0.5)
        ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        ctx.restoreGState()
    }
}
