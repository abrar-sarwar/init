import Foundation

#if DEBUG
    /// Measures how steadily the time-lapse is actually drawn: the gap between successive frames the
    /// timeline delivers. Debug builds only. This is runtime frame pacing on whatever device or
    /// simulator is running it; it is not the CPU drawing benchmark in the package tests.
    @MainActor
    final class EndingFrameStats {
        private var last: Date?
        private(set) var intervals: [Double] = []

        static let fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ending-frame-stats.txt")

        func tick(_ date: Date) {
            defer { last = date }
            guard let last else { return }
            let gap = date.timeIntervalSince(last)
            // A gap over half a second is the app being away or paused, not a slow frame.
            if gap > 0, gap < 0.5, intervals.count < 4000 {
                intervals.append(gap)
                // Also written to a file, so the numbers can be read without any UI test polling the
                // app (which itself stalls an animating main thread).
                if intervals.count % 30 == 0, let url = Self.fileURL {
                    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? summary.write(to: url, atomically: true, encoding: .utf8)
                }
            }
        }

        /// "frames:N median:33.4ms p95:34.9ms max:41.0ms over33ms:12%" (the budget is 33.3 ms at 30 fps).
        var summary: String {
            guard intervals.count >= 5 else { return "frames:\(intervals.count)" }
            let sorted = intervals.sorted()
            func ms(_ q: Double) -> String {
                String(format: "%.1f", sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] * 1000)
            }
            let late = Double(intervals.filter { $0 > 1.0 / 30.0 * 1.25 }.count) / Double(intervals.count) * 100
            return "frames:\(intervals.count) median:\(ms(0.5))ms p95:\(ms(0.95))ms max:\(ms(0.999))ms late:\(String(format: "%.0f", late))%"
        }
    }
#endif
