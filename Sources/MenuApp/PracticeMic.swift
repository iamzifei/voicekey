import MetalKit
import SwiftUI

/// The same accepted down edge drives the model for a radio, USB or screen tap.
/// Nothing here handles shortcuts, owns an audio session or polls a device.
struct PracticeMic: View {
    let count: Int
    var resultIndex = 0
    var graphics: MicGraphics? = nil
    let tap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    @ViewState private var entered = false

    // AppKit accessibility hit testing uses a rectangular button frame, even
    // for a SwiftUI path with a hole. End the button above the power cap and
    // let the artwork extend below it. The original model has one button.
    static func simulationSize(mini2: Bool) -> CGSize {
        mini2 ? CGSize(width: 168, height: 114) : CGSize(width: 240, height: 192)
    }

    var body: some View {
        let minimizeMotion = reduced
        let startTurn = entered
        let side: CGFloat = VoiceBridge.isApp ? 1 : -1
        let target = Self.simulationSize(mini2: side > 0)
        Button(action: tap) {
            Color.clear
                .frame(width: 240, height: 192)
                .keyframeAnimator(initialValue: 0.0, trigger: side > 0 ? resultIndex : count) { base, progress in
                    let amount = side > 0 || count > 0 ? progress : 0
                    base.overlay {
                        Color.clear.keyframeAnimator(initialValue: 0.0, trigger: startTurn) { _, orbit in
                            let angle = minimizeMotion ? 1.0 : orbit
                            TransmitterView(
                                pose: PracticePose(turn: angle, pressure: minimizeMotion ? 0 : amount),
                                graphics: graphics
                            )
                            .overlay {
                                Capsule()
                                    .fill(.tint.opacity(0.24))
                                    .stroke(.tint, lineWidth: 1.25)
                                    .frame(width: 14, height: 39)
                                    .offset(x: side * (58 - (minimizeMotion ? 0 : 2 * amount)), y: -5)
                                    .opacity(amount * min(1, max(0, (angle - 0.68) * 5)))
                            }
                            .overlay {
                                // Anchor the two labels to the right-hand caps
                                // only once the illustrated Mini 2 has turned.
                                if side > 0 {
                                    VStack(alignment: .leading, spacing: 13) {
                                        Self.annotation("配对键", detail: "单击触发", active: true)
                                        Self.annotation("电源键", detail: "保留原功能", active: false)
                                    }
                                    .fixedSize()
                                    .frame(width: 134, alignment: .leading)
                                    .offset(x: 130, y: 16)
                                    .opacity(min(1, max(0, (angle - 0.8) * 5)))
                                    .accessibilityHidden(true)
                                }
                            }
                        } keyframes: { _ in
                            if minimizeMotion {
                                MoveKeyframe(1)
                            } else {
                                LinearKeyframe(1, duration: 0.78)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                } keyframes: { _ in
                    if count > 0 || (side > 0 && resultIndex > 0) {
                        CubicKeyframe(1, duration: 0.05)
                        LinearKeyframe(1, duration: 0.05)
                        CubicKeyframe(0, duration: 0.10)
                    } else {
                        MoveKeyframe(0)
                    }
                }
                .frame(width: target.width, height: target.height, alignment: .top)
                .contentShape(.rect(cornerRadius: 12).inset(by: side > 0 ? 0 : 18))
        }
        .buttonStyle(.plain)
        .frame(width: 240, height: 192, alignment: .top)
        .onAppear { entered = true }
        .accessibilityLabel("试按配对键")
        .accessibilityHint(VoiceBridge.isApp ? "点按可模拟单击。图中上方是配对键，下方电源键保留原功能。试按不发送快捷键。" : "可以单击、双击或三击。试按不会发出快捷键。")
    }

    private nonisolated static func annotation(_ title: String, detail: String, active: Bool) -> some View {
        HStack(spacing: 8) {
            Capsule().frame(width: 36, height: 1)
                .foregroundStyle(active ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

/// Reference positions of the Cycles lighting samples along the orbit.
/// This view redraws only while entering Practice or pressing the cap.
nonisolated struct PracticePose: Equatable {
    static let stops: [Float] = [0, 8, 12, 15, 18, 21, 24, 27, 35]
    static let textures = stops.dropLast().map { "Turn\(Int($0))" } + ["Rest", "Down"]

    let first: Int
    let blend: Float
    let camera: SIMD4<Float>

    init(turn: Double, pressure: Double) {
        let press = Float(max(0, min(1, pressure)))
        let time = Float(max(0, min(1, turn))) * 35
        func progress(_ frame: Float) -> Float {
            let u = Double(frame) / 35
            return Float(u * u * u * (10 + u * (-15 + 6 * u)))
        }
        if let next = Self.stops.firstIndex(where: { $0 > time }) {
            first = next - 1
            let lo = progress(Self.stops[first])
            let hi = progress(Self.stops[next])
            let angle = progress(time)
            camera = SIMD4(angle, lo, hi, press)
            blend = max(0, min(1, (angle - lo) / (hi - lo)))
        } else {
            first = Self.stops.count - 1
            camera = SIMD4(1, 1, 1, press)
            blend = press
        }
    }
}

private struct TransmitterView: NSViewRepresentable {
    let pose: PracticePose
    let graphics: MicGraphics?

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: 240, height: 192)
    }

    func makeNSView(context: Context) -> NSView {
        let folder = Bundle.main.resourceURL?.appendingPathComponent("Practice", isDirectory: true)
        if let graphics { return MicView(graphics: graphics) }
        if !VoiceBridge.isApp, let folder, let renderer = try? MicView(resources: folder) { return renderer }
        let fallback = NSImageView()
        fallback.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fallback.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        fallback.imageScaling = .scaleProportionallyUpOrDown
        fallback.image =
            folder.flatMap { NSImage(contentsOf: $0.appendingPathComponent("Rest.png")) }
            ?? NSImage(systemSymbolName: "mic", accessibilityDescription: nil)
        return fallback
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? MicView)?.pose = pose
    }
}

/// Build immutable Metal resources off the main thread. The view keeps them
/// alive across pane changes. Only the main-thread MTKView submits draws.
nonisolated struct MicGraphics: @unchecked Sendable {
    let device: MTLDevice
    let commands: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let vertices: MTLBuffer
    let maps: [MTLTexture]
    init(resources: URL) throws {
        let data = try Data(contentsOf: resources.appendingPathComponent("Transmitter.mesh"))
        let z = MTLDepthStencilDescriptor()
        z.depthCompareFunction = .less
        z.isDepthWriteEnabled = true
        guard !data.isEmpty, data.count <= 512 * 1024, data.count.isMultiple(of: 24),
            let gpu = MTLCreateSystemDefaultDevice(),
            let queue = gpu.makeCommandQueue(), let depth = gpu.makeDepthStencilState(descriptor: z),
            let buffer = data.withUnsafeBytes({ ptr in
                ptr.baseAddress.flatMap { gpu.makeBuffer(bytes: $0, length: ptr.count) }
            })
        else { throw CocoaError(.fileReadCorruptFile) }
        device = gpu
        commands = queue
        self.depth = depth
        vertices = buffer
        let loader = MTKTextureLoader(device: gpu)
        maps = try PracticePose.textures.map { file in
            try loader.newTexture(
                URL: resources.appendingPathComponent(file + ".png"),
                options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft])
        }
        // The Mini 2 has right-hand controls. Match the Blender camera and
        // button travel to the mesh being loaded, even in preview builds.
        let sign = Self.rightButton(in: data) ? "-1.0f" : "1.0f"
        let library = try gpu.makeLibrary(source: "#define SIDE " + sign + "\n" + Self.program, options: nil)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "pose")
        desc.fragmentFunction = library.makeFunction(name: "light")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.depthAttachmentPixelFormat = .depth32Float
        desc.rasterSampleCount = 4
        pipeline = try gpu.makeRenderPipelineState(descriptor: desc)
    }

    // The packed vertex's fourth component identifies the moving cap. Use
    // its actual X coordinate so the same renderer also loads first-gen art.
    static func rightButton(in data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            for offset in stride(from: 0, to: raw.count - 7, by: 8) {
                if raw.loadUnaligned(fromByteOffset: offset + 6, as: Int16.self) != 0 {
                    return raw.loadUnaligned(fromByteOffset: offset, as: Int16.self) > 0
                }
            }
            return false
        }
    }

    // XYZ is the studio mesh in units of 24 mm. W identifies the moving cap.
    // Rotate the lens in object space. Reproject both neighbouring lighting maps
    // onto each triangle, including the newly revealed side of the transmitter.
    private static let program = """
        #include <metal_stdlib>
        using namespace metal;
        struct Point { float4 clip [[position]]; float2 first; float2 second; };
        float3 project(float3 pos, float u) {
            float yaw = (-32.20576f*M_PI_F/180.0f) * u * SIDE;
            float pitch = (15.4f*M_PI_F/180.0f) * u;
            float3 p = pos - float3(0,0.28f,0.57f*u)/24.0f;
            float3 right = float3(cos(yaw),sin(yaw),0);
            float3 eye = float3(sin(yaw)*cos(pitch),-cos(yaw)*cos(pitch),sin(pitch));
            float3 view = float3(dot(p,right),dot(p,cross(eye,right)),dot(p,eye));
            float k = 1.0f - view.z*(18.0f/103.0f);
            float2 xy = (view.xy/k+float2(0.052f*SIDE,-0.012f)*u)*float2(1,1.25f);
            return float3(xy,0.5f-0.45f*view.z);
        }
        float2 uv(float3 p) { return 0.5f + p.xy*float2(0.5f,-0.5f); }
        vertex Point pose(device const short4 *mesh [[buffer(0)]], constant float4 &lens [[buffer(1)]],
                          uint id [[vertex_id]]) {
            short4 v = mesh[id];
            float3 p = float3(v.xyz)/32767.0f;
            float3 down = p + float3(float(v.w)*(0.512f/24.0f)*SIDE,0,0);
            float3 eye = project(mix(p,down,lens.w),lens.x);
            return {float4(eye,1), uv(project(p,lens.y)), uv(project(lens.y==1.0f ? down : p,lens.z))};
        }
        fragment half4 light(Point in [[stage_in]], texture2d<half> first [[texture(0)]],
                             texture2d<half> second [[texture(1)]], constant float &blend [[buffer(0)]]) {
            constexpr sampler s(filter::linear, address::clamp_to_edge);
            half4 a = first.sample(s,in.first), b = second.sample(s,in.second);
            half4 c = mix(a,b,half(blend));
            return half4(c.rgb*c.a,c.a);
        }
        """
}

/// The cap moves along its own axis, independently of the housing. No display link.
final class MicView: MTKView {
    private let commands: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let vertices: MTLBuffer
    private let maps: [MTLTexture]
    var pose = PracticePose(turn: 0, pressure: 0) {
        didSet { if oldValue != pose { needsDisplay = true } }
    }

    convenience init(resources: URL) throws {
        self.init(graphics: try MicGraphics(resources: resources))
    }

    init(graphics: MicGraphics) {
        commands = graphics.commands
        pipeline = graphics.pipeline
        vertices = graphics.vertices
        depth = graphics.depth
        maps = graphics.maps
        super.init(frame: .zero, device: graphics.device)
        isPaused = true
        enableSetNeedsDisplay = true
        depthStencilPixelFormat = .depth32Float
        sampleCount = 4
        layer?.isOpaque = false
        clearColor = MTLClearColorMake(0, 0, 0, 0)
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("Programmatic view") }
    override var isOpaque: Bool { false }

    override func draw(_ rect: NSRect) {
        guard let pass = currentRenderPassDescriptor, let surface = currentDrawable,
            let command = commands.makeCommandBuffer(),
            let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        var lens = pose.camera
        var blend = pose.blend
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&lens, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentTexture(maps[pose.first], index: 0)
        encoder.setFragmentTexture(maps[pose.first + 1], index: 1)
        encoder.setFragmentBytes(&blend, length: MemoryLayout<Float>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.length / 8)
        encoder.endEncoding()
        command.present(surface)
        command.commit()
    }

}
