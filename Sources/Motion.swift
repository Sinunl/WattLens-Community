import SwiftUI

// Apply animation only to the moving decoration. Never animate the containing
// stack, its measured text, or a whole batch of hardware readings.
private struct CoveredDashboard:EnvironmentKey {static let defaultValue=false}
extension EnvironmentValues {
    var suppressDashboardMotion:Bool {
        get {self[CoveredDashboard.self]}
        set {self[CoveredDashboard.self]=newValue}
    }
}
enum LensMotion {
    static let select = Animation.linear(duration: 0.15)
    static let reading = Animation.linear(duration: 0.22)
    static let refresh = Animation.linear(duration: 0.32)
}

struct SelectionHighlight: View {
    let index: Int?
    let count: Int
    let spacing: CGFloat
    let radius: CGFloat
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { region in
            if let index, (0..<count).contains(index) {
                let pitch = (region.size.width + spacing) / CGFloat(count)
                RoundedRectangle(cornerRadius: radius)
                    .fill(tint)
                    .frame(width: max(0, pitch - spacing))
                    .offset(x: CGFloat(index) * pitch)
                    .animation(reduceMotion ? nil : LensMotion.select, value: index)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LevelBar: View {
    @Environment(\.suppressDashboardMotion) private var covered
    let fraction: Double?
    let tint: Color
    var track: Color? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let amount = min(1, max(0, fraction ?? 0))
        GeometryReader { region in
            Capsule().fill(track ?? tint.opacity(0.12))
            if fraction != nil {
                // Translate a fixed-size capsule instead of laying out its
                // parent on every animation frame.
                Capsule().fill(tint)
                    .offset(x:region.size.width*(amount-1))
                    .animation(reduceMotion || covered ? nil : LensMotion.reading, value: amount)
                    .clipShape(Capsule())
            }
        }
    }
}

// A new sample arrives at the right edge. Move the previously drawn points by
// one interval, leaving the grid still. The transform is identity at rest.
// Canvas keeps its paths; the animation does not create extra sensor samples.
struct TraceScroll: GeometryEffect {
    private let end: Double
    private let interval: Double
    private let count: Int
    private let growing: Bool
    var animatableData: Double

    init(end: Double, interval: Double, count: Int, growing: Bool) {
        self.end = end
        self.interval = interval
        self.count = count
        self.growing = growing
        animatableData = end
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard count >= 3, interval > 0, interval <= 7 else {
            return ProjectionTransform(CGAffineTransform.identity)
        }
        let remaining = min(1, max(0, (end - animatableData) / interval))
        if growing && count > 13 {
            // During warm-up the chart stretches to fill its width. The first
            // sample stays pinned to the left until the history window is full.
            let scale = 1 + remaining / Double(count - 2)
            return ProjectionTransform(CGAffineTransform(scaleX: scale, y: 1))
        }
        let dx = size.width * remaining / Double(max(12, count - 1))
        return ProjectionTransform(CGAffineTransform(translationX: dx, y: 0))
    }
}
