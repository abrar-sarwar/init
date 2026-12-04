import Foundation
#if canImport(UIKit)
    import QuartzCore
    import UIKit

    #if DEBUG
        /// Debug builds only, and only with `--ui-test-frame-probe`: counts how steadily the app
        /// delivers frames on the main thread, whatever screen is showing, by watching the display
        /// link. A frame is "late" when more than 25 ms passed since the one before (the budget at
        /// 60 fps is 16.7 ms). The summary is written to Caches/frame-probe.txt about once a second.
        /// No UI test polls the app while this runs, so the numbers are not disturbed by a test.
        @MainActor
        final class FrameProbe: NSObject {
            static let shared = FrameProbe()
            private var link: CADisplayLink?
            private var last: CFTimeInterval = 0
            private var gaps: [Double] = []
            /// Per second since the probe started: how many frames took longer than 25 ms.
            private var lateBySecond: [Int] = []
            private var startedAt: CFTimeInterval = 0
            private var lastWrite: CFTimeInterval = 0

            static func startIfRequested() {
                guard ProcessInfo.processInfo.arguments.contains("--ui-test-frame-probe") else { return }
                shared.start()
            }

            private func start() {
                guard link == nil else { return }
                let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
                link.add(to: .main, forMode: .common)
                self.link = link
            }

            @objc private func tick(_ link: CADisplayLink) {
                let now = link.timestamp
                defer { last = now }
                guard last > 0 else { return }
                let gap = now - last
                if startedAt == 0 {
                    startedAt = now
                }
                let second = Int(now - startedAt)
                while lateBySecond.count <= second {
                    lateBySecond.append(0)
                }
                if gap > 0.025, gap < 0.5 {
                    lateBySecond[second] += 1
                }
                // Longer than half a second is the app being away, not a slow frame.
                if gap < 0.5, gaps.count < 20_000 {
                    gaps.append(gap)
                }
                if now - lastWrite > 1, let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                    .appendingPathComponent("frame-probe.txt") {
                    lastWrite = now
                    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? summary.write(to: url, atomically: true, encoding: .utf8)
                }
            }

            private var summary: String {
                guard gaps.count > 10 else { return "frames:\(gaps.count)" }
                let sorted = gaps.sorted()
                func ms(_ q: Double) -> String {
                    String(format: "%.1f", sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] * 1000)
                }
                let late = Double(gaps.filter { $0 > 0.025 }.count) / Double(gaps.count) * 100
                let slow = Double(gaps.filter { $0 > 0.05 }.count) / Double(gaps.count) * 100
                return "late per second: \(lateBySecond.map(String.init).joined(separator: " "))\nframes:\(gaps.count) median:\(ms(0.5))ms p95:\(ms(0.95))ms max:\(ms(0.999))ms late(>25ms):\(String(format: "%.1f", late))% slow(>50ms):\(String(format: "%.1f", slow))%"
            }
        }
    #endif
#endif
