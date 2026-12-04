import SwiftUI

/// What the finale's scene draws into: the screen's own context, or a recording made away from the
/// main thread. The scene only ever fills and strokes shapes and moves, scales or turns its coordinates.
protocol ScenePainter {
    mutating func fill(_ path: Path, with shading: GraphicsContext.Shading, style: FillStyle)
    mutating func stroke(_ path: Path, with shading: GraphicsContext.Shading, style: StrokeStyle)
    mutating func translateBy(x: CGFloat, y: CGFloat)
    mutating func scaleBy(x: CGFloat, y: CGFloat)
    mutating func rotate(by angle: Angle)
}

extension ScenePainter {
    mutating func fill(_ path: Path, with shading: GraphicsContext.Shading) {
        fill(path, with: shading, style: FillStyle())
    }

    mutating func stroke(_ path: Path, with shading: GraphicsContext.Shading, lineWidth: CGFloat = 1) {
        stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth))
    }
}

extension GraphicsContext: ScenePainter {}

/// A picture of one layer as a list of shapes. Building the shapes (thousands of leaf curves) is the
/// expensive part and happens on a background thread; painting them on screen is quick.
struct SceneRecording: ScenePainter, @unchecked Sendable {
    fileprivate enum Op {
        case fill(Path, GraphicsContext.Shading, FillStyle, CGAffineTransform)
        case stroke(Path, GraphicsContext.Shading, StrokeStyle, CGAffineTransform)
    }

    /// Shared by copies, like a context: a copy moved elsewhere still draws into the same picture.
    fileprivate final class Store {
        var ops: [Op] = []
    }

    fileprivate let store = Store()
    private var transform = CGAffineTransform.identity

    mutating func fill(_ path: Path, with shading: GraphicsContext.Shading, style: FillStyle) {
        store.ops.append(.fill(path, shading, style, transform))
    }

    mutating func stroke(_ path: Path, with shading: GraphicsContext.Shading, style: StrokeStyle) {
        store.ops.append(.stroke(path, shading, style, transform))
    }

    mutating func translateBy(x: CGFloat, y: CGFloat) {
        transform = CGAffineTransform(translationX: x, y: y).concatenating(transform)
    }

    mutating func scaleBy(x: CGFloat, y: CGFloat) {
        transform = CGAffineTransform(scaleX: x, y: y).concatenating(transform)
    }

    mutating func rotate(by angle: Angle) {
        transform = CGAffineTransform(rotationAngle: angle.radians).concatenating(transform)
    }

    func replay(into context: inout GraphicsContext) {
        let base = context.transform
        for op in store.ops {
            switch op {
            case let .fill(path, shading, style, t):
                context.transform = t.concatenating(base)
                context.fill(path, with: shading, style: style)
            case let .stroke(path, shading, style, t):
                context.transform = t.concatenating(base)
                context.stroke(path, with: shading, style: style)
            }
        }
        context.transform = base
    }
}

/// Records the finale's layers ahead of the story on background threads, one queue per layer, so the
/// main thread never builds the scene's shapes itself and never misses a frame doing it.
final class ScenePrerender: @unchecked Sendable {
    struct Key: Hashable {
        let layer: LifetimeLayer
        /// The step's age in thousandths, so equal ages always make equal keys.
        let milli: Int

        init(_ layer: LifetimeLayer, _ age: Double) {
            self.layer = layer
            milli = Int((age * 1000).rounded())
        }
    }

    struct Inputs: Equatable {
        let leaves: [GardenState.Leaf]
        let peas: [GardenState.Pea]
        let size: CGSize
    }

    /// One for the app: the hidden copy of the finale built ahead of time and the finale itself share
    /// it, so what the first records the second paints.
    static let shared = ScenePrerender()

    private let lock = NSLock()
    private var inputs: Inputs?
    private var ready: [Key: SceneRecording] = [:]
    private var pending: Set<Key> = []
    /// Where the story is, per layer (in thousandths of age): steps before it are not worth drawing.
    private var storyFloor: [LifetimeLayer: Int] = [:]
    private var generation = 0
    private let queues: [LifetimeLayer: DispatchQueue] = Dictionary(
        uniqueKeysWithValues: LifetimeLayer.allCases.map {
            ($0, DispatchQueue(label: "init.finale.prerender.\($0)", qos: .userInitiated))
        }
    )

    /// What the scene is drawn from. Changing it (a new size, new leaves) starts over.
    func use(_ new: Inputs) {
        lock.lock()
        defer { lock.unlock() }
        if inputs != new {
            inputs = new
            ready = [:]
            pending = []
            generation += 1
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        inputs = nil
        ready = [:]
        pending = []
        storyFloor = [:]
        generation += 1
    }

    /// The ready recording closest to `wanted`, never one from before `notBefore`, with the age it
    /// was recorded at. Used when the exact step is not ready yet, so the screen shows a picture a
    /// step away instead of stopping to build one.
    /// Only one `within` of `wanted` counts, so a layer never shows a picture from another part of
    /// the year.
    func nearest(
        _ layer: LifetimeLayer,
        to wanted: Double,
        within: Double,
        notBefore: Double = -.infinity
    ) -> (age: Double, recording: SceneRecording)? {
        lock.lock()
        defer { lock.unlock() }
        let target = Key(layer, wanted).milli
        let floor = notBefore.isFinite ? Key(layer, notBefore).milli : Int.min
        let reach = Int((within * 1000).rounded(.up))
        let best = ready.filter { $0.key.layer == layer && $0.key.milli >= floor && abs($0.key.milli - target) <= reach }
            .min { abs($0.key.milli - target) < abs($1.key.milli - target) }
        return best.map { (Double($0.key.milli) / 1000, $0.value) }
    }

    /// Asks for these steps, in order, and forgets the ones the story has passed.
    func prepare(_ layer: LifetimeLayer, ages: [Double], time: Double, forgetBefore oldest: Double) {
        lock.lock()
        guard let inputs else {
            lock.unlock()
            return
        }
        let floor = Key(layer, oldest).milli
        storyFloor[layer] = floor
        for key in ready.keys where key.layer == layer && key.milli < floor {
            ready[key] = nil
        }
        let wanted = ages.map { (Key(layer, $0), $0) }.filter { ready[$0.0] == nil && !pending.contains($0.0) }
        for (key, _) in wanted {
            pending.insert(key)
        }
        let generation = generation
        lock.unlock()
        guard let queue = queues[layer] else { return }
        for (key, age) in wanted {
            queue.async { [weak self] in
                guard let self, isCurrent(generation), !isPassed(key) else { return }
                var recording = SceneRecording()
                LifetimeRenderer(
                    leaves: inputs.leaves, peas: inputs.peas, age: age, time: time, size: inputs.size, layer: layer
                ).draw(into: &recording)
                lock.lock()
                if self.generation == generation {
                    ready[key] = recording
                    pending.remove(key)
                }
                lock.unlock()
            }
        }
    }

    /// A step the story has already gone past is not drawn late: the queue never falls behind.
    private func isPassed(_ key: Key) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard key.milli < storyFloor[key.layer] ?? Int.min else { return false }
        pending.remove(key)
        return true
    }

    private func isCurrent(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.generation == generation
    }
}
