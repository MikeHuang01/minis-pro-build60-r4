//
//  MinisShareSheet.swift
//  MinisApp
//
//  UIKit UIActivityViewController wrapper used throughout the chat UI
//  to share minis:// files, images, audio, video, links, and previews.
//  Extracted from AIChatView.swift.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// UIKit share sheet wrapper for sharing a single URL (file or link).
struct MinisShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let safeURL = MinisShareSheet.sanitizedShareURL(url) ?? url
        return MinisSharePolicy.controller(items: [safeURL])
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}

    /// [T-share-sheet-uti] Catalyst ShareKit crash mitigation
    /// (`Minis-2026-05-18-205557.ips`): `SHKItemIsPDF` →
    /// `UTTypeGetForIdentifier` traps on file URLs whose path extension
    /// produces a malformed UTI string (empty / non-ASCII / very long
    /// extensions, or when iOS can't map the extension to a registered
    /// type). Workaround: if the URL is a file URL whose extension
    /// isn't a short ASCII-alphanumeric token that resolves to a known
    /// `UTType`, copy the file to a `.bin` neighbor in `tmp/` so the
    /// share sheet sees a vanilla `public.data` UTI and skips the
    /// PDF-detection assert. http/https URLs pass through unchanged;
    /// other schemes (minis://, file:// with no path, etc.) return
    /// nil so the caller can fall back to the raw URL — those scheme
    /// strings reach ShareKit through a different code path and have
    /// not been observed to crash.
    static func sanitizedShareURL(_ url: URL) -> URL? {
        // Non-file URLs: only sanitize http/https; let everything else
        // through untouched (ShareKit handles raw URLs via the URL
        // branch, not the file-UTI branch).
        guard url.isFileURL else {
            return nil
        }
        let ext = url.pathExtension
        if isSafePathExtension(ext) {
            return nil // original URL is fine — no copy needed
        }
        // Make a sanitized copy in tmp with a `.bin` extension. We
        // keep the basename to retain hint value in the share UI but
        // strip non-ASCII / control chars so the receiving app sees a
        // sane filename.
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("share-sanitized", isDirectory: true)
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let baseName = sanitizedBaseName(url.deletingPathExtension().lastPathComponent)
        let stamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let safeURL = tmpDir.appendingPathComponent("\(baseName)-\(stamp).bin")
        // If the source file doesn't exist or copy fails, returning
        // nil makes the caller fall back to the raw URL — better to
        // attempt the share with the original (and risk the assert
        // again) than to silently swallow the user's share request.
        guard fm.fileExists(atPath: url.path) else { return nil }
        try? fm.removeItem(at: safeURL)
        do {
            try fm.copyItem(at: url, to: safeURL)
            return safeURL
        } catch {
            return nil
        }
    }

    /// `true` iff `ext` is a short ASCII-alphanumeric string that maps
    /// to a registered `UTType`. Empty extensions, anything containing
    /// non-ASCII or punctuation, and extensions that don't resolve to
    /// a known type all fail the check — those are the inputs that
    /// can produce the ShareKit assertion.
    private static func isSafePathExtension(_ ext: String) -> Bool {
        guard !ext.isEmpty, ext.count <= 8 else { return false }
        for scalar in ext.unicodeScalars {
            // 0-9 / A-Z / a-z only.
            let v = scalar.value
            let isDigit = v >= 0x30 && v <= 0x39
            let isUpper = v >= 0x41 && v <= 0x5A
            let isLower = v >= 0x61 && v <= 0x7A
            if !(isDigit || isUpper || isLower) { return false }
        }
        return UTType(filenameExtension: ext) != nil
    }

    /// Strip non-ASCII-alnum / non-`-_.` chars from a basename so the
    /// share-sheet's filename hint is benign even if the source name
    /// contained CJK or punctuation that contributed to the original
    /// UTI mishap.
    private static func sanitizedBaseName(_ name: String) -> String {
        let allowed: Set<Character> = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let filtered = String(name.filter { allowed.contains($0) })
        return filtered.isEmpty ? "share" : String(filtered.prefix(40))
    }
}

/// Central policy for system share sheets.
///
/// iOS 16.0.x can crash in MobileIcons/CoreImage while ShareSheet asks
/// `UIAirDropActivity` for its icon. The crash happens before the user chooses
/// an activity, so callers must exclude AirDrop when constructing the controller
/// rather than trying to recover from `completionWithItemsHandler`.
enum MinisSharePolicy {
    static func configure(_ controller: UIActivityViewController) {
        // Preserve normal AirDrop behavior on newer iOS releases; exclude it
        // only on the affected OS generations where icon rasterization crashes.
        if #available(iOS 16.4, *) { return }
        controller.excludedActivityTypes = [.airDrop]
    }

    static func controller(items: [Any]) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        configure(controller)
        return controller
    }
}

/// PDF preview that does not instantiate PDFKit/PDFView.
///
/// PDFKit on the device's iOS 16.0.2 build has a repeatable EXC_BREAKPOINT
/// family while laying out/rendering documents. Core Graphics is the same PDF
/// parser used to create Minis exports, but avoids PDFKit's view/layout stack.
struct MinisPDFPreviewView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> MinisPDFScrollView {
        MinisPDFScrollView()
    }

    func updateUIView(_ view: MinisPDFScrollView, context: Context) {
        guard view.loadedURL != url else { return }
        view.load(url: url)
    }
}

final class MinisPDFScrollView: UIScrollView {
    private(set) var loadedURL: URL?
    private let pageView = UIImageView()
    private let pageLabel = UILabel()
    private var generation = 0
    private var pageCount = 0
    private var pageIndex = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        alwaysBounceVertical = true
        backgroundColor = .secondarySystemBackground
        contentInsetAdjustmentBehavior = .never
        pageView.contentMode = .scaleAspectFit
        pageView.backgroundColor = .white
        pageView.layer.cornerRadius = 4
        pageView.clipsToBounds = true
        addSubview(pageView)
        pageLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        pageLabel.textColor = .secondaryLabel
        pageLabel.textAlignment = .center
        pageLabel.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.9)
        pageLabel.layer.cornerRadius = 8
        pageLabel.clipsToBounds = true
        addSubview(pageLabel)

        let previous = UISwipeGestureRecognizer(target: self, action: #selector(showPreviousPage(_:)))
        previous.direction = .right
        addGestureRecognizer(previous)
        let next = UISwipeGestureRecognizer(target: self, action: #selector(showNextPage(_:)))
        next.direction = .left
        addGestureRecognizer(next)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let pageWidth = bounds.width - 32
        if pageView.image != nil {
            let ratio = pageView.image!.size.height / max(pageView.image!.size.width, 1)
            let height = pageWidth * ratio
            pageView.frame = CGRect(x: 16, y: 16, width: pageWidth, height: height)
            contentSize = CGSize(width: bounds.width, height: height + 32)
        }
        pageLabel.frame = CGRect(x: max(16, bounds.width - 92), y: 16, width: 76, height: 28)
    }

    func load(url: URL) {
        loadedURL = url
        generation += 1
        let token = generation
        pageView.image = nil
        pageCount = 0
        pageIndex = 1
        pageLabel.text = ""
        render(url: url, index: 1, token: token, loadCount: true)
    }

    @objc private func showPreviousPage(_ gesture: UISwipeGestureRecognizer) {
        guard pageIndex > 1, let url = loadedURL else { return }
        pageIndex -= 1
        generation += 1
        render(url: url, index: pageIndex, token: generation, loadCount: false)
    }

    @objc private func showNextPage(_ gesture: UISwipeGestureRecognizer) {
        guard pageIndex < pageCount, let url = loadedURL else { return }
        pageIndex += 1
        generation += 1
        render(url: url, index: pageIndex, token: generation, loadCount: false)
    }

    private func render(url: URL, index: Int, token: Int, loadCount: Bool) {
        pageLabel.text = pageCount > 0 ? "\(index) / \(pageCount)" : "…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // The renderer derives its own device scale, so no scale is passed
            // here (an earlier version clamped it to 1.5, which was one of the
            // reasons the page looked soft).
            let result = Self.renderPage(url: url, index: index,
                                         needsCount: loadCount)
            DispatchQueue.main.async {
                guard let self, self.generation == token, self.loadedURL == url else { return }
                if let count = result.count { self.pageCount = count }
                guard let image = result.image else {
                    self.pageLabel.text = AppLocalized("Could not read PDF")
                    return
                }
                self.pageView.image = image
                self.pageLabel.text = "\(index) / \(self.pageCount)"
                self.setNeedsLayout()
                self.layoutIfNeeded()
                self.setContentOffset(.zero, animated: false)
            }
        }
    }

    private static func renderPage(url: URL, index: Int,
                                   needsCount: Bool) -> (count: Int?, image: UIImage?) {
        guard let document = CGPDFDocument(url as CFURL), document.numberOfPages >= index,
              let page = document.page(at: index) else { return (needsCount ? 0 : nil, nil) }
        let box = page.getBoxRect(.mediaBox).standardized
        guard box.width > 0, box.height > 0 else { return (needsCount ? document.numberOfPages : nil, nil) }

        // [T-pdf-preview-upside-down] Draw with the PDF page's OWN transform and
        // rasterise at the device pixel density.
        //
        // What was wrong before:
        //   * orientation — the old code applied
        //         translate(0, height); scale(s, -s); translate(-minX, -minY)
        //     which is the flip for a UIKit-style y-DOWN context. A
        //     `CGContext(data:...)` bitmap context is y-UP already, and
        //     `drawPDFPage` maps the page's y-UP space straight into it. So the
        //     extra scale(-s) mirrored the page and it rendered upside down.
        //     The correct y-UP sequence scales only by +s.
        //   * sharpness — the old code capped the raster at 1800 px on the long
        //     edge and, worse, handed the result to `UIImage(cgImage:scale:)`
        //     with that same small factor. `UIImage` then reports a SIZE in
        //     points equal to pixels/scale, so the image view laid it out at a
        //     point size that had nothing to do with the page's real size, and
        //     `scaleAspectFit` resampled it again. Text went soft.
        //
        // Now the bitmap is exactly what the screen can show (page points ×
        // this device's scale, capped only to stay inside a sane allocation),
        // the image carries `scale` so its point size equals the PDF page size,
        // and the render uses the page's own text/vector drawing — the same
        // Core Graphics path the export writer uses, so glyphs stay vector-
        // crisp rather than being resampled from an unrelated bitmap.
        let deviceScale = max(UIScreen.main.scale, 1)
        // Raster at the pixels this screen can actually show, with 1.5x
        // headroom so the view's downscale stays crisp (downscaling is what
        // makes vector text look soft). 4096 is only a safety cap: an A4 page
        // at the 1.5x target is ~1935x2737 (~21 MB), well inside a phone
        // budget — the earlier 1800px cap was the actual blur source.
        let screenWidthPixels = UIScreen.main.bounds.width * deviceScale
        let targetWidthPixels = max(screenWidthPixels * 1.5, 1200)
        let pixelScale = min(targetWidthPixels / box.width,
                             4096 / max(box.width, box.height))
        let width = max(1, Int((box.width * pixelScale).rounded()))
        let height = max(1, Int((box.height * pixelScale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (needsCount ? document.numberOfPages : nil, nil)
        }
        // White page, like a PDF reader; the document itself may be transparent.
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // y-UP bitmap: scale by +s and shift the media box origin. No flip.
        context.saveGState()
        context.scaleBy(x: pixelScale, y: pixelScale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        context.restoreGState()

        // `scale: pixelScale` makes `image.size` equal the page's point size, so
        // the view shows it 1:1 and does not resample.
        let image = context.makeImage().map { UIImage(cgImage: $0, scale: pixelScale, orientation: .up) }
        return (needsCount ? document.numberOfPages : nil, image)
    }
}

struct MinisPDFPreviewSheet: View {
    let url: URL
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        CompatNavigationStack {
            MinisPDFPreviewView(url: url)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .compatTopBarTrailing) {
                        Button(AppLocalized("Done")) { presentationMode.wrappedValue.dismiss() }
                    }
                }
        }
    }
}
