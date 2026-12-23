import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Quick Look thumbnails, cached by file and size.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    init() { cache.countLimit = 2000 }

    func cached(_ url: URL, size: CGFloat) -> NSImage? { cache.object(forKey: key(url, size)) }

    func thumbnail(_ url: URL, size: CGFloat, scale: CGFloat) async -> NSImage? {
        if let image = cached(url, size: size) { return image }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: scale,
                                                   representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            return nil
        }
        let image = representation.nsImage
        cache.setObject(image, forKey: key(url, size))
        return image
    }

    func forget(_ url: URL) {
        for size in [24, 28, 64, 240] { cache.removeObject(forKey: key(url, CGFloat(size))) }
    }

    private func key(_ url: URL, _ size: CGFloat) -> NSString { "\(Int(size))|\(url.path)" as NSString }
}

/// A file's thumbnail at a fixed square size, with the file kind's symbol while it loads.
struct Thumbnail: View {
    var url: URL
    var size: CGFloat
    var fallbackSymbol: String
    var cornerRadius: CGFloat = 4

    @Environment(\.displayScale) private var displayScale
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Palette.hover.opacity(0.5))
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            image = ThumbnailCache.shared.cached(url, size: size)
            if image == nil { image = await ThumbnailCache.shared.thumbnail(url, size: size, scale: displayScale) }
        }
    }
}
