import Foundation
import AppKit
import ImageIO
import AVFoundation
import CoreMedia

// ============================================================
//  ThumbnailStore — 壁纸库缩略图（独立于全尺寸壁纸缓存）
//
//  为什么不复用 WallpaperManager.imageCache：
//    那边缓存的是铺满整块屏的位图（长边可达 4K、单张 20MB+），
//    只为「正在显示的壁纸」服务，且会被按需裁掉。
//    库里的缩略图是「一眼看构图」用的，长边 160px、单张约 75KB，
//    生命周期与全屏壁纸完全不同，混在一起会让两边的淘汰策略互相干扰。
//
//  线程模型：
//    解码全部在私有并发队列上完成，completion 统一切回主线程。
//    同一个路径的并发请求会合并成一次解码（inFlight 去重）。
// ============================================================

final class ThumbnailStore {

    static let shared = ThumbnailStore()

    /// 缩略图长边像素，按「实际显示尺寸 × 屏幕缩放」计算。
    ///
    /// 之前固定 160px：卡片在 Retina 上实际需要 400+ 像素，
    /// 被放大 2.5 倍后看着发糊。现在按需解码，清晰度足够且不浪费。
    static var maxPixel: CGFloat = 320

    /// 根据卡片宽度与屏幕倍率更新解码尺寸。
    /// 取整到 80 的倍数，避免窗口微调就触发整批重新解码。
    static func updateDecodeSize(cardWidth: CGFloat, scale: CGFloat) {
        let needed = cardWidth * scale
        let snapped = max(160, ceil(needed / 80) * 80)
        // 只有「需要更大的解码尺寸」时才清缓存（旧图会糊）。
        // 变小时**不要清** —— 小图放大一点仍然可用，
        // 而每次清空会让缩放动画期间所有缩略图重新解码，
        // 表现为动画卡顿 + 图片一张张闪回来（实测）。
        if snapped > maxPixel + 0.5 {
            maxPixel = snapped
            shared.clear()
        } else if snapped < maxPixel - 0.5 {
            // 变小时只更新目标尺寸，缓存保留：新解码会用更小的尺寸，
            // 已有的图继续显示，不再触发整批重建。
            maxPixel = snapped
        }
    }

    /// 包一层，避免直接把 CF 类型塞进 NSCache 的桥接歧义
    private final class Box {
        let image: CGImage
        var cost: Int { image.bytesPerRow * image.height }
        init(_ image: CGImage) { self.image = image }
    }

    private let cache = NSCache<NSString, Box>()
    private let queue = DispatchQueue(label: "app.walllocus.thumbnails",
                                      qos: .utility,
                                      attributes: .concurrent)
    private let lock = NSLock()
    /// 正在进行中的请求：路径 -> 待回调列表
    private var inFlight: [String: [(CGImage?) -> Void]] = [:]

    private init() {
        // 100 张 × 约 75KB ≈ 7.5MB，再设 16MB 硬上限兜底
        cache.countLimit = 100
        // 解码尺寸提高后单张成本约变成 4 倍，上限同步放宽，
        // 避免滚动时频繁淘汰、反复重解码（那才是真卡顿）。
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    // MARK: - 查询

    /// 同步取已缓存的缩略图（不触发解码）。UI 复用时先用它填，避免闪烁。
    func cachedImage(for path: String) -> CGImage? {
        cache.object(forKey: path as NSString)?.image
    }

    /// 异步取缩略图。已缓存则同步回调；否则后台生成。
    /// completion 保证在主线程调用；失败时传 nil，由调用方显示占位图。
    func thumbnail(for path: String,
                   completion: @escaping (CGImage?) -> Void) {
        if let hit = cachedImage(for: path) {
            DispatchQueue.main.async { completion(hit) }
            return
        }

        lock.lock()
        if inFlight[path] != nil {
            // 已有同路径请求在跑，挂上去等结果，避免重复解码
            inFlight[path]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[path] = [completion]
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            // 类型由扩展名推断，避免依赖 main.swift 里的 MediaKind
            let image: CGImage? = Rendering.isImagePath(path)
                ? Self.makeImageThumbnail(path: path)
                : Self.makeVideoThumbnail(path: path)
            if let image {
                let box = Box(image)
                self.cache.setObject(box, forKey: path as NSString, cost: box.cost)
            }

            self.lock.lock()
            let waiting = self.inFlight.removeValue(forKey: path) ?? []
            self.lock.unlock()

            DispatchQueue.main.async {
                for cb in waiting { cb(image) }
            }
        }
    }

    // MARK: - 缓存维护

    func remove(for path: String) {
        cache.removeObject(forKey: path as NSString)
    }

    func clear() {
        cache.removeAllObjects()
    }

    /// 仅用于测试与诊断
    var cachedCount: Int {
        // NSCache 不暴露条目数，这里只用于确认「有没有命中」
        cache.object(forKey: "__probe__" as NSString) == nil ? 0 : 1
    }

    // MARK: - 图片

    /// 按指定的像素上限解码一张图片缩略图（不走共享缓存、不污染网格卡片的缓存）。
    ///
    /// 显示器卡片的缩略图比网格卡片大（300pt × Retina ≈ 600~900px），
    /// 用共享的 320px 缓存会明显糊。这里单独解码，代价是一次性开销，
    /// 由调用方自己缓存结果。
    static func largeImage(for path: String, maxPixel: CGFloat) -> CGImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(160, maxPixel)
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    private static func makeImageThumbnail(path: String) -> CGImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    // MARK: - 视频

    private static func makeVideoThumbnail(path: String) -> CGImage? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))

        // 同步取时长与轨道；抽帧本身也是同步 API，但整段都在后台队列
        let sem = DispatchSemaphore(value: 0)
        var durationSeconds: Double = 0
        var hasVideoTrack = false

        Task {
            if let d = try? await asset.load(.duration) {
                durationSeconds = CMTimeGetSeconds(d)
            }
            if let tracks = try? await asset.loadTracks(withMediaType: .video) {
                hasVideoTrack = !tracks.isEmpty
            }
            sem.signal()
        }
        sem.wait()

        guard hasVideoTrack, durationSeconds.isFinite, durationSeconds > 0 else {
            return nil
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        // 允许一定误差，避免为了精确帧而解整段
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)

        // 取 10% 处（避开片头黑场），最长不超过 1 秒
        let t = min(1.0, durationSeconds * 0.1)
        let time = CMTime(seconds: max(0, t), preferredTimescale: 600)

        let gsem = DispatchSemaphore(value: 0)
        var result: CGImage?
        generator.generateCGImageAsynchronously(for: time) { image, _, _ in
            result = image
            gsem.signal()
        }
        gsem.wait()
        return result
    }
}
