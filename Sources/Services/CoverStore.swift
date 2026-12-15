import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Covers are made once per icon, off the main thread, and kept on disk in Caches, where iOS and
/// "Clear Cache" may remove them at any time.
actor CoverStore {
    static let shared = CoverStore()

    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        return cache
    }()
    private var working: [String: Task<UIImage?, Never>] = [:]
    private let folder: URL

    static var defaultFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Covers", isDirectory: true)
    }

    init(folder: URL = CoverStore.defaultFolder) { self.folder = folder }

    /// The cover if it is already in memory, so a screen that was open before shows it at once.
    nonisolated static func ready(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }

    /// Names a cover by what is in the picture, so a changed icon gets a new cover. Views ask each time
    /// they are rebuilt, so each icon is looked at once.
    nonisolated static func key(icon: UIImage?, name: String, layout: CoverArt.Layout) -> String {
        "\(fingerprints.value(icon, name: name))-\(layout.height)-\(CoverArt.recipe)"
    }

    private static let fingerprints = Fingerprints()

    private final class Fingerprints: @unchecked Sendable {
        /// By identity: `UIImage` compares pictures otherwise, which is the work being saved.
        private let known = NSMapTable<UIImage, NSString>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
        private let lock = NSLock()

        func value(_ icon: UIImage?, name: String) -> String {
            guard let icon else { return CoverStore.hash(nil, name: name) }
            return lock.withLock {
                if let value = known.object(forKey: icon) { return value as String }
                let value = CoverStore.hash(icon, name: name)
                known.setObject(value as NSString, forKey: icon)
                return value
            }
        }
    }

    nonisolated private static func hash(_ icon: UIImage?, name: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func add(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        if let image = icon?.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) {
            var small = [UInt8](repeating: 0, count: 24 * 24 * 4)
            small.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 24 * 4,
                                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24))
            }
            small.forEach(add)
        } else {
            name.utf8.forEach(add)
        }
        return String(hash, radix: 16)
    }

    func cover(icon: UIImage?, name: String, layout: CoverArt.Layout) async -> UIImage? {
        let key = Self.key(icon: icon, name: name, layout: layout)
        if let image = Self.ready(key) { return image }
        if let task = working[key] { return await task.value }
        let folder = folder, source = icon?.cgImage
        let task = Task.detached(priority: .userInitiated) {
            Self.load(key, from: folder) ?? Self.make(key, icon: source, name: name, layout: layout, in: folder)
        }
        working[key] = task
        let image = await task.value
        working[key] = nil
        if let image { Self.memory.setObject(image, forKey: key as NSString) }
        return image
    }

    nonisolated private static func load(_ key: String, from folder: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(key + ".heic")) else { return nil }
        return UIImage(data: data)?.preparingForDisplay()
    }

    nonisolated private static func make(_ key: String, icon: CGImage?, name: String, layout: CoverArt.Layout, in folder: URL) -> UIImage? {
        guard let made = CoverArt.render(icon: icon, name: name, layout: layout)?.image else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = NSMutableData()
        if let destination = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, made, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            // Not being able to save is fine: the cover is made again next time.
            if CGImageDestinationFinalize(destination) {
                try? (data as Data).write(to: folder.appendingPathComponent(key + ".heic"), options: .atomic)
            }
        }
        return UIImage(cgImage: made)
    }
}
