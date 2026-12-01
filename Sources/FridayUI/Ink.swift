import AppKit
import FridayChat
import WebKit

public enum InkEngine {
    public static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["FRIDAY_INK_ENGINE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        if let bundled = Bundle.module.url(forResource: "InkEngine", withExtension: nil) {
            return bundled
        }
        if let appRes = Bundle.main.resourceURL?.appendingPathComponent("InkEngine"),
           FileManager.default.fileExists(atPath: appRes.appendingPathComponent("engine.js").path) {
            return appRes
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Friday/ink")
    }

    public static var available: Bool { text("engine.js") != nil && text("pieces.js") != nil && text("names.js") != nil }

    static func text(_ name: String) -> String? {
        try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }

    static func font(_ name: String) -> String {
        (try? Data(contentsOf: directory.appendingPathComponent(name)))?.base64EncodedString() ?? ""
    }

    public static func canvas(for screen: NSScreen, width: Double = 1280) -> CGSize {
        CGSize(width: width, height: (width * screen.frame.height / screen.frame.width).rounded())
    }
}

@MainActor
public final class InkOverlay: NSObject, WKScriptMessageHandler {
    public static let shared = InkOverlay()

    public var log: (String) -> Void = { print($0) }
    public var invisible = false
    public var dismissOnInput = true
    public var dismissFadeDuration: TimeInterval = 0.2
    public var spokenLines: ([String]) -> Void = { _ in }
    public var finished: (_ errors: [String]) -> Void = { _ in }
    public var dismissed: () -> Void = {}
    public var onReady: (() -> Void)?

    private var panel: NSPanel?
    private var web: WKWebView?
    private var ready = false
    private var pending: [String] = []
    private var warned = false
    private var monitors: [Any] = []
    private var active = false
    private var session = 0

    public var isActive: Bool { active }
    public var isReady: Bool { ready }
    var isMonitoringInput: Bool { !monitors.isEmpty }
    var isPanelVisible: Bool { panel?.isVisible ?? false }
    var fadeCompleted: (() -> Void)?

    static func shouldDismiss(type: NSEvent.EventType, ownProcess: Bool, momentum: Bool, deltaX: CGFloat, deltaY: CGFloat) -> Bool {
        guard !ownProcess else { return false }
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return true
        case .scrollWheel:
            return !momentum && (abs(deltaX) > 0 || abs(deltaY) > 0)
        default:
            return false
        }
    }

    static func shouldDismiss(_ event: NSEvent) -> Bool {
        let own = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
        guard event.type == .scrollWheel else {
            return shouldDismiss(type: event.type, ownProcess: own, momentum: false, deltaX: 0, deltaY: 0)
        }
        let dx = event.scrollingDeltaX != 0 ? event.scrollingDeltaX : event.deltaX
        let dy = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
        return shouldDismiss(type: event.type, ownProcess: own, momentum: !event.momentumPhase.isEmpty, deltaX: dx, deltaY: dy)
    }

    public func prewarm() {
        guard web == nil else { return }
        guard let engine = InkEngine.text("engine.js"), let pieces = InkEngine.text("pieces.js"), let names = InkEngine.text("names.js") else { return }
        open(engine: engine, pieces: pieces, names: names)
    }

    @discardableResult
    public func begin(on screen: NSScreen, ink: String = EyeColor.current.hex, spoken: Bool = false, backdrop: CGImage? = nil, width: Double = 1280) -> Bool {
        guard let engine = InkEngine.text("engine.js"), let pieces = InkEngine.text("pieces.js"), let names = InkEngine.text("names.js") else {
            if !warned { log("Ink is off: no drawing engine in \(InkEngine.directory.path)") }
            warned = true
            return false
        }
        if web == nil { open(engine: engine, pieces: pieces, names: names) }
        session += 1
        active = true
        if let panel {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().alphaValue = invisible ? 0 : 1
            }
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
        }
        if dismissOnInput && !invisible { startWatching() } else { stopWatching() }
        let canvas = InkEngine.canvas(for: screen, width: width)
        if let backdrop { run("fridayInk.setBrightness(\(Self.brightness(of: backdrop)))") }
        run("fridayInk.begin({w:\(Int(canvas.width)),h:\(Int(canvas.height)),ink:\(Self.literal(ink)),spoken:\(spoken)})")
        return true
    }

    public func feed(_ program: String, done: Bool) {
        guard active else { return }
        run("fridayInk.feed(\(Self.literal(program)),\(done))")
    }

    public func lineStart(_ index: Int) {
        guard active else { return }
        run("fridayInk.lineStart(\(index))")
    }

    public func lineEnd(_ index: Int) {
        guard active else { return }
        run("fridayInk.lineEnd(\(index))")
    }

    public func finish() {
        guard active else { return }
        run("fridayInk.finish()")
    }

    public func clear() {
        session += 1
        active = false
        stopWatching()
        run("fridayInk.clear()")
        panel?.orderOut(nil)
    }

    func handleInput(_ event: NSEvent) {
        guard active, Self.shouldDismiss(event) else { return }
        dismiss()
    }

    func dismiss() {
        guard active else { return }
        active = false
        stopWatching()
        let token = session
        run("fridayInk.stop()")
        dismissed()
        if let panel, dismissFadeDuration > 0, !invisible {
            var completed = false
            var fallback: DispatchWorkItem?
            let finish: @MainActor () -> Void = { [weak self] in
                guard !completed else { return }
                completed = true
                fallback?.cancel()
                fallback = nil
                guard let self else { return }
                defer { self.fadeCompleted?() }
                guard self.session == token else { return }
                panel.alphaValue = 0
                self.run("fridayInk.clear()")
                panel.orderOut(nil)
            }
            let work = DispatchWorkItem { MainActor.assumeIsolated { finish() } }
            fallback = work
            DispatchQueue.main.asyncAfter(deadline: .now() + dismissFadeDuration + 0.05, execute: work)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = self.dismissFadeDuration
                panel.animator().alphaValue = 0
            }) {
                MainActor.assumeIsolated { finish() }
            }
        } else {
            run("fridayInk.clear()")
            panel?.orderOut(nil)
        }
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

    public func snapshot(to file: URL, done: @escaping (Bool) -> Void) {
        guard let web else { return done(false) }
        web.takeSnapshot(with: nil) { image, _ in
            MainActor.assumeIsolated {
                guard let tiff = image?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return done(false) }
                done((try? png.write(to: file)) != nil)
            }
        }
    }

    private func open(engine: String, pieces: String, names: String) {
        let controller = WKUserContentController()
        controller.add(self, name: "ink")
        let kernel = [InkEngine.text("solid.js"), InkEngine.text("solid-parts.js")].compactMap { $0 }
        for source in [engine] + (kernel.count == 2 ? kernel : []) + [names, Self.glue, Self.stage, "fridayInk.setPieces(\(Self.literal(pieces)))"] {
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        let initial = NSRect(x: 0, y: 0, width: 1, height: 1)
        let web = WKWebView(frame: initial, configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")
        let panel = NSPanel(contentRect: initial, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        panel.contentView = web
        self.web = web
        self.panel = panel
        web.loadHTMLString("""
        <!doctype html><meta charset="utf-8"><style>
        @font-face{font-family:'Friday Hand';src:url(data:font/woff2;base64,\(InkEngine.font("hand.woff2"))) format('woff2');font-weight:100 900}
        svg text{font-weight:800!important}
        html,body{margin:0;overflow:hidden;background:transparent}#stage{position:absolute;inset:0}
        </style><div id="stage"></div>
        """, baseURL: nil)
    }

    private func run(_ script: String) {
        guard ready, let web else { return pending.append(script) }
        web.evaluateJavaScript(script) { [weak self] _, error in
            MainActor.assumeIsolated {
                if let error { self?.log("Ink call failed: \(error.localizedDescription)") }
            }
        }
    }

    public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            onReady?()
            let queued = pending
            pending = []
            queued.forEach(run)
        case "lines":
            guard active else { return }
            spokenLines(body["lines"] as? [String] ?? [])
        case "done":
            guard active else { return }
            finished(body["errors"] as? [String] ?? [])
        default:
            log(body["text"] as? String ?? "")
        }
    }

    private static func literal(_ text: String) -> String {
        String(data: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), encoding: .utf8) ?? "\"\""
    }

    private static func brightness(of image: CGImage) -> String {
        let columns = 64, rows = 40
        var pixels = [UInt8](repeating: 0, count: columns * rows)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        }
        return "\(columns),\(rows),[\(pixels.map(String.init).joined(separator: ","))]"
    }

    private static let stage = #"""
    (function () {
      const hex = c => { const m = /^#?([0-9a-f]{6})$/i.exec(c || ''); return m ? [0, 2, 4].map(i => parseInt(m[1].slice(i, i + 2), 16) / 255) : null };
      const mul = (a, b) => { const o = new Float32Array(16); for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) o[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3]; return o };
      const identity = () => new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
      const translate = p => { const m = identity(); m[12] = p[0]; m[13] = p[1]; m[14] = p[2]; return m };
      const scale = s => { const v = Array.isArray(s) ? s : [s, s, s], m = identity(); m[0] = v[0]; m[5] = v[1]; m[10] = v[2]; return m };
      const turn = (axis, degrees) => {
        const a = degrees * Math.PI / 180, c = Math.cos(a), s = Math.sin(a), m = identity(), [i, j] = axis === 0 ? [1, 2] : axis === 1 ? [2, 0] : [0, 1];
        m[i * 4 + i] = c; m[j * 4 + j] = c; m[i * 4 + j] = s; m[j * 4 + i] = -s; return m;
      };
      const apply = (m, p) => [m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12], m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13], m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14]];
      const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]], cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
      const unit = v => { const l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l] };
      const lookAt = (eye, at) => {
        const z = unit(sub(eye, at)), x = unit(cross([0, 1, 0], z)), y = cross(z, x), d = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
        return new Float32Array([x[0], y[0], z[0], 0, x[1], y[1], z[1], 0, x[2], y[2], z[2], 0, -d(x, eye), -d(y, eye), -d(z, eye), 1]);
      };
      const perspective = (fov, aspect, near, far) => { const f = 1 / Math.tan(fov / 2); return new Float32Array([f / aspect, 0, 0, 0, 0, f, 0, 0, 0, 0, (far + near) / (near - far), -1, 0, 0, 2 * far * near / (near - far), 0]) };
      const seconds = text => (parseFloat(text) || 0) * (/ms$/.test(text) ? 0.001 : 1);
      const vertex = `attribute vec3 p; attribute vec3 n; uniform mat4 mvp; uniform mat4 model; varying vec3 vn; varying vec3 vp;
        void main() { vn = mat3(model) * n; vp = (model * vec4(p, 1.0)).xyz; gl_Position = mvp * vec4(p, 1.0); }`;
      const fragment = `precision mediump float; varying vec3 vn; varying vec3 vp; uniform vec3 eye; uniform vec3 ink; uniform float time; uniform float alpha;
        void main() {
          vec3 n = normalize(vn), v = normalize(eye - vp);
          float rim = pow(1.0 - abs(dot(n, v)), 2.0);
          float scan = 0.78 + 0.22 * sin(vp.y * 52.0 - time * 2.6);
          float sweep = smoothstep(0.985, 1.0, sin(vp.y * 2.4 - time * 1.1) * 0.5 + 0.5);
          float a = clamp((0.16 + 0.95 * rim + 0.4 * sweep) * scan * alpha, 0.0, 1.0);
          gl_FragColor = vec4(mix(ink, vec3(1.0), rim * 0.5 + sweep * 0.5) * a, a);
        }`;
      const stages = new Map();
      let warned = false;

      function open(el) {
        const [cw] = (el.getAttribute('data-canvas') || '1280 800').split(' ').map(Number), k = window.innerWidth / cw;
        const box = ['x', 'y', 'width', 'height'].map(a => Number(el.getAttribute(a)) * k), ratio = window.devicePixelRatio || 1;
        const canvas = document.createElement('canvas'), words = document.createElement('div'), ink = window.fridayInkColour || '#FFFFFF';
        canvas.width = box[2] * ratio; canvas.height = box[3] * ratio;
        for (const node of [canvas, words]) { node.style.cssText = `position:absolute;left:${box[0]}px;top:${box[1]}px;width:${box[2]}px;height:${box[3]}px;pointer-events:none`; document.body.appendChild(node) }
        canvas.style.background = 'radial-gradient(closest-side at 50% 52%, rgba(5,9,18,.86), rgba(5,9,18,.74) 52%, rgba(5,9,18,.3) 82%, rgba(5,9,18,0) 100%)';
        for (const [width, bottom, strength] of [[62, 9, .55], [44, 11.5, .3]]) {
          const ring = document.createElement('div');
          ring.style.cssText = `position:absolute;left:${50 - width / 2}%;bottom:${bottom}%;width:${width}%;height:${width * 0.16}%;border-radius:50%;border:1px solid ${ink};opacity:${strength};box-shadow:0 0 14px ${ink}, inset 0 0 10px ${ink}`;
          words.appendChild(ring);
        }
        const gl = canvas.getContext('webgl', { alpha: true, premultipliedAlpha: true, antialias: true });
        if (!gl) { if (!warned) { warned = true; window.fridayInkLog && window.fridayInkLog('3D is off: the overlay got no WebGL context') } canvas.remove(); words.remove(); return null }
        const program = gl.createProgram();
        for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) { const s = gl.createShader(type); gl.shaderSource(s, source); gl.compileShader(s); gl.attachShader(program, s) }
        gl.linkProgram(program); gl.useProgram(program);
        gl.disable(gl.DEPTH_TEST); gl.disable(gl.CULL_FACE); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE);
        const camera = JSON.parse(el.getAttribute('data-camera') || '{}');
        return { el, canvas, words, gl, program, box, k, camera, parts: new Map(), labels: new Map(), motions: [], meshes: new Map(), born: performance.now() / 1000, ink };
      }

      function mesh(stage, part) {
        if (part.kind === 'group') return null;
        const key = part.kind + part.recipe;
        if (stage.meshes.has(key)) return stage.meshes.get(key);
        let built = null;
        try { built = inkBuild(part.kind, part.recipe) } catch (e) { if (!warned) { warned = true; window.fridayInkLog && window.fridayInkLog('3D part ' + part.kind + ' was not built: ' + e.message) } }
        if (built) {
          const { gl } = stage, buffer = (target, data) => { const b = gl.createBuffer(); gl.bindBuffer(target, b); gl.bufferData(target, data, gl.STATIC_DRAW); return b };
          built = { positions: buffer(gl.ARRAY_BUFFER, built.positions), normals: buffer(gl.ARRAY_BUFFER, built.normals), indices: buffer(gl.ELEMENT_ARRAY_BUFFER, new Uint32Array(built.indices)), count: built.indices.length, samples: Array.from(built.samples) };
        }
        stage.meshes.set(key, built);
        return built;
      }

      function sync() {
        const root = document.getElementById('stage');
        for (const el of root.getElementsByTagName('scene3d')) if (!stages.has(el.id)) { const s = open(el); if (s) { stages.set(el.id, s); s.gl.getExtension('OES_element_index_uint') } }
        const now = performance.now() / 1000;
        for (const el of root.getElementsByTagName('part3d')) {
          const stage = stages.get(el.getAttribute('data-stage')), part = JSON.parse(el.getAttribute('data-part'));
          if (!stage || stage.parts.has(part.id)) continue;
          stage.parts.set(part.id, { part, mesh: mesh(stage, part), born: now + seconds(el.style.animationDelay), grow: seconds(el.style.animationDuration) || 0.3 });
          stage.frame = null;
        }
        for (const el of root.getElementsByTagName('label3d')) {
          const stage = stages.get(el.getAttribute('data-stage')), label = JSON.parse(el.getAttribute('data-label'));
          if (!stage || stage.labels.has(label.id)) continue;
          const node = document.createElement('div');
          node.textContent = label.text;
          node.style.cssText = `position:absolute;white-space:nowrap;transform:translate(-50%,-100%);font-family:'Friday Hand',ui-monospace,monospace;font-weight:800;font-size:${Number(el.getAttribute('font-size')) * stage.k}px;color:${stage.ink};text-shadow:0 0 6px rgba(5,9,18,.95), 0 1px 2px rgba(5,9,18,.9), 0 0 14px ${stage.ink}55;opacity:0;transition:opacity .25s`;
          stage.words.appendChild(node);
          stage.labels.set(label.id, { label, node, born: now + seconds(el.style.animationDelay) });
        }
        for (const el of root.getElementsByTagName('motion3d')) {
          const stage = stages.get(el.getAttribute('data-stage'));
          if (!stage || el.__seen) continue;
          el.__seen = true;
          stage.motions.push({ op: JSON.parse(el.getAttribute('data-op')), born: now + seconds(el.style.animationDelay) });
        }
      }

      function matrix(stage, id, t, full) {
        const entry = stage.parts.get(id);
        if (!entry) return identity();
        const { part } = entry;
        let at = part.at, rotate = part.rotate || [0, 0, 0], size = part.scale == null ? 1 : part.scale, spin = null;
        for (const { op, born } of stage.motions) {
          if (op.target !== id || t < born) continue;
          const u = ((t - born) % (op.period || 4)) / (op.period || 4);
          if (op.kind === 'path' && op.points && op.points.length > 1) {
            const pts = op.closed ? op.points.concat([op.points[0]]) : op.points, lengths = pts.slice(1).map((p, i) => Math.hypot(...sub(p, pts[i]))), total = lengths.reduce((a, b) => a + b, 0);
            let d = u * total, i = 0;
            while (i < lengths.length - 1 && d > lengths[i]) d -= lengths[i++];
            const f = lengths[i] ? d / lengths[i] : 0;
            at = pts[i].map((v, j) => v + (pts[i + 1][j] - v) * f);
          } else if (op.kind === 'spin') {
            const ax = Array.isArray(op.axis) ? (Math.abs(op.axis[0]) > 0.5 ? 0 : Math.abs(op.axis[2]) > 0.5 ? 2 : 1)
              : (op.axis === 'x' ? 0 : op.axis === 'z' ? 2 : 1);
            spin = [ax, u * 360];
          }
          else if (op.kind === 'bob') at = [at[0], at[1] + (op.amount || 0.1) * Math.sin(u * 2 * Math.PI), at[2]];
          else if (op.kind === 'pulse') size = (Array.isArray(size) ? size : [size, size, size]).map(v => v * (1 + (op.amount || 0.1) * Math.sin(u * 2 * Math.PI)));
        }
        const grown = full ? 1 : Math.min(1, Math.max(0, (t - entry.born) / entry.grow)), eased = 1 - Math.pow(1 - grown, 3);
        let m = mul(mul(mul(translate(at), turn(0, rotate[0])), turn(1, rotate[1])), turn(2, rotate[2]));
        if (spin) m = mul(m, turn(spin[0], spin[1]));
        m = mul(m, mul(scale(size), scale(eased)));
        return part.parent ? mul(matrix(stage, part.parent, t, true), m) : m;
      }

      function frame(stage, t) {
        if (stage.frame) return stage.frame;
        const points = [];
        for (const [id, entry] of stage.parts) {
          if (!entry.mesh) continue;
          const m = matrix(stage, id, entry.born + 100, true), s = entry.mesh.samples;
          for (let i = 0; i < s.length; i += 3) points.push(apply(m, [s[i], s[i + 1], s[i + 2]]));
        }
        if (!points.length) return { centre: [0, 0, 0], radius: 1, rise: 1 };
        const lo = [0, 1, 2].map(i => Math.min(...points.map(p => p[i]))), hi = [0, 1, 2].map(i => Math.max(...points.map(p => p[i])));
        const centre = lo.map((v, i) => (v + hi[i]) / 2);
        return stage.frame = { centre, radius: Math.max(...points.map(p => Math.hypot(p[0] - centre[0], p[2] - centre[2]))) || 1, rise: (hi[1] - lo[1]) / 2 + 0.25 };
      }

      function draw(stage, t) {
        const { gl, program, canvas, camera } = stage, goal = frame(stage, t), seen = stage.seen || (stage.seen = { centre: goal.centre.slice(), radius: goal.radius, rise: goal.rise });
        seen.centre = seen.centre.map((v, i) => v + (goal.centre[i] - v) * 0.08); seen.radius += (goal.radius - seen.radius) * 0.08; seen.rise += (goal.rise - seen.rise) * 0.08;
        const { centre, radius, rise } = seen;
        const fov = (camera.fov || 35) * Math.PI / 180, aspect = canvas.width / canvas.height, tilt = (camera.tilt == null ? 15 : camera.tilt) * Math.PI / 180;
        const wide = 2 * Math.atan(Math.tan(fov / 2) * aspect), distance = Math.max(radius / Math.tan(wide / 2), rise / Math.tan(fov / 2) + radius * Math.sin(Math.abs(tilt))) * 1.22;
        const angle = -0.3 + 0.6 * Math.sin((t - stage.born) * (camera.spin || 0.7) * 0.5);
        const eye = [centre[0] + distance * Math.cos(tilt) * Math.sin(angle), centre[1] + distance * Math.sin(tilt), centre[2] + distance * Math.cos(tilt) * Math.cos(angle)];
        const view = lookAt(eye, centre), both = mul(perspective(fov, aspect, distance * 0.05, distance * 4), view);
        gl.viewport(0, 0, canvas.width, canvas.height); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
        const u = name => gl.getUniformLocation(program, name);
        gl.uniform3fv(u('eye'), eye); gl.uniform1f(u('time'), t - stage.born);
        const ink = hex(stage.ink) || [1, 1, 1];
        for (const [id, entry] of stage.parts) {
          if (!entry.mesh || t < entry.born) continue;
          const m = matrix(stage, id, t, false), material = entry.part.material || {}, own = hex(material.color) || hex(material.tint);
          const grown = Math.min(1, (t - entry.born) / 0.6), flicker = grown < 1 ? 0.55 + 0.45 * Math.sin(t * 70) * (1 - grown) + 0.45 * grown : 1;
          gl.uniformMatrix4fv(u('mvp'), false, mul(both, m)); gl.uniformMatrix4fv(u('model'), false, m);
          gl.uniform3fv(u('ink'), own ? own.map((v, i) => v * 0.6 + ink[i] * 0.4) : ink);
          gl.uniform1f(u('alpha'), flicker * (material.mat === 'glow' || material.emissive ? 1.5 : material.mat === 'glass' || material.mat === 'water' ? 0.6 : 1));
          for (const [name, buffer] of [['p', entry.mesh.positions], ['n', entry.mesh.normals]]) { const a = gl.getAttribLocation(program, name); gl.bindBuffer(gl.ARRAY_BUFFER, buffer); gl.enableVertexAttribArray(a); gl.vertexAttribPointer(a, 3, gl.FLOAT, false, 0, 0) }
          gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, entry.mesh.indices); gl.drawElements(gl.TRIANGLES, entry.mesh.count, gl.UNSIGNED_INT, 0);
        }
        const placed = [];
        for (const { label, node, born } of stage.labels.values()) {
          const entry = stage.parts.get(label.follow);
          let point = label.point;
          if (entry && entry.mesh) { const m = matrix(stage, label.follow, t, true), s = entry.mesh.samples; let top = -1e9; for (let i = 1; i < s.length; i += 3) top = Math.max(top, s[i]); point = apply(m, [0, top + 0.06, 0]) }
          if (!point || t < born) continue;
          const x = both[0] * point[0] + both[4] * point[1] + both[8] * point[2] + both[12], y = both[1] * point[0] + both[5] * point[1] + both[9] * point[2] + both[13], w = both[3] * point[0] + both[7] * point[1] + both[11] * point[2] + both[15];
          const left = (x / w * 0.5 + 0.5) * stage.box[2], line = parseFloat(node.style.fontSize) * 1.15;
          let top = (0.5 - y / w * 0.5) * stage.box[3];
          while (placed.some(q => Math.abs(q[0] - left) < (q[2] + node.offsetWidth) / 2 + 6 && Math.abs(q[1] - top) < line)) top -= line;
          placed.push([left, top, node.offsetWidth]);
          node.style.left = left + 'px'; node.style.top = top + 'px'; node.style.opacity = 1;
        }
      }

      function tick() {
        if (stages.size) { const t = performance.now() / 1000; for (const stage of stages.values()) draw(stage, t) }
        if (document.hidden) setTimeout(tick, 100); else requestAnimationFrame(tick);
      }

      window.fridayStage = {
        clear() { for (const s of stages.values()) { s.canvas.remove(); s.words.remove() } stages.clear() },
        count() { return [...stages.values()].map(s => ({ parts: s.parts.size, built: [...s.parts.values()].filter(p => p.mesh).length, labels: s.labels.size, motions: s.motions.length })) },
      };
      new MutationObserver(sync).observe(document.getElementById('stage'), { childList: true, subtree: true });
      tick();
    })();
    """#

    private static let glue = #"""
    (function () {
      const post = m => window.webkit.messageHandlers.ink.postMessage(m);
      window.addEventListener('error', e => post({ type: 'log', text: 'Ink script error: ' + e.message + ' at line ' + e.lineno }));
      window.fridayInkLog = text => post({ type: 'log', text });
      let live = null, pieces = '', canvas = { w: 1280, h: 800 }, light = null;
      const stage = document.getElementById('stage');
      const brightness = (x, y, w, h) => {
        if (!light) return 0;
        const sx = light.cols / canvas.w, sy = light.rows / canvas.h;
        const x0 = Math.max(0, Math.floor(x * sx)), x1 = Math.min(light.cols - 1, Math.floor((x + w) * sx));
        const y0 = Math.max(0, Math.floor(y * sy)), y1 = Math.min(light.rows - 1, Math.floor((y + h) * sy));
        let sum = 0, n = 0;
        for (let r = y0; r <= y1; r++) for (let c = x0; c <= x1; c++) { sum += light.values[r * light.cols + c]; n++ }
        return n ? sum / n / 255 : 0;
      };
      window.__inkFor = (x, y, w, h) => brightness(x, y, w, h) > 0.55 ? '#15171C' : '#FFFFFF';
      window.__lumFor = brightness;
      window.fridayInk = {
        setPieces(source) { pieces = source },
        setBrightness(cols, rows, values) { light = { cols, rows, values } },
        begin(o) {
          this.clear();
          canvas = { w: o.w, h: o.h };
          inkSetColour(o.ink);
          window.fridayInkColour = o.ink;
          const bright = light ? light.values.reduce((a, b) => a + b, 0) / light.values.length / 255 > 0.45 : false;
          inkDraw.setPen({ per: 1400, base: 0.25, min: 0.3, max: 1.4, ease: 'cubic-bezier(0.35,0.2,0.55,0.95)', wash: true, washMaxArea: 60000,
            halo: bright ? { [o.ink]: [['#080E1E', 0.16, 7], ['#080E1E', 0.45, 3]] } : null });
          window.__canvasUnitPoints = window.innerWidth / o.w;
          live = inkDraw.live({ w: o.w, h: o.h, surface: 'none' }, stage, {
            width: window.innerWidth, pace: 'speech', speech: o.spoken ? 'external' : 'estimate', codeStart: pieces.length + 1,
            onSay: lines => post({ type: 'lines', lines: lines.map(l => l.text || l) }),
            onDone: report => post({ type: 'done', errors: (report && report.errors || []).map(String) }),
          });
        },
        feed(code, done) { if (live) live.update(pieces + '\n' + code, !!done) },
        lineStart(k) { if (live) live.lineStart(k) },
        lineEnd(k) { if (live) live.lineEnd(k) },
        finish() { if (live) live.finishNow() },
        stop() { if (live) { live.stop(); live = null } },
        clear() { if (live) { live.stop(); live = null } stage.innerHTML = ''; if (window.fridayStage) fridayStage.clear() },
      };
      post({ type: 'ready' });
    })();
    """#
}
