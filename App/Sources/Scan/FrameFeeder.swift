#if DEBUG
import CoreImage
import os
import UIKit

/// Feeds JPEG frames to the pipeline about 10 times a second, as the camera would. A folder shows each for 4 seconds.
enum FrameFeeder {
    static func run(path: String, into pipeline: ScanPipeline, show: @escaping (UIImage) -> Void) {
        let url = URL(fileURLWithPath: path)
        let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        let files = inside.isEmpty ? [url] : inside.filter { $0.pathExtension == "jpg" }.sorted { $0.path < $1.path }
        Task {
            let busy = OSAllocatedUnfairLock(initialState: false)
            for (number, file) in files.enumerated() {
                guard let data = try? Data(contentsOf: file), let picture = UIImage(data: data), let image = CIImage(data: data) else {
                    print("FRAME unreadable \(file.path)")
                    continue
                }
                show(picture)
                print("FRAME \(file.deletingPathExtension().lastPathComponent)")
                fflush(stdout)
                var sent = 0
                while sent < 40 || number == files.count - 1 {
                    // Like the camera, drop a frame while the previous one is still being looked at.
                    if !busy.withLock({ $0 }) {
                        busy.withLock { $0 = true }
                        pipeline.queue.async {
                            pipeline.process(image)
                            busy.withLock { $0 = false }
                        }
                    }
                    sent += 1
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }
}
#endif
