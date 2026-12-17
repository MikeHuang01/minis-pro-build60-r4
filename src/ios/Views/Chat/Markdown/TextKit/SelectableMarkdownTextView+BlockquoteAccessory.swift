//
//  SelectableMarkdownTextView+BlockquoteAccessory.swift
//  Minis - markdown renderer module (Views/Chat/Markdown)
//
//  Layer: TextKit - SelectableMarkdownTextView, blockquote copy affordance.
//
//  A rendered blockquote (Markdown `> …` — the quote with the thin orange bar
//  down its left edge) carries a small copy control at its TOP-RIGHT, in the
//  same slot as the code-block card's copy button and the agent Result card's
//  trailing copy action. A tap copies THAT quote and nothing else: not the
//  paragraphs around it, not the whole reply ("Copy All" stays a whole-reply
//  action in the long-press menu), and not the tool/turn statistics.
//
//  Space is reserved for the control rather than overlaid on the text:
//  `MarkdownNSRenderer.renderBlockquote` sets a trailing inset
//  (`tailIndent = -BlockquoteAccessoryMetrics.gutter`) on the quote's first
//  paragraph, so the quote's own text wraps short of the icon. The gutter and
//  the button width are the same constant on purpose — changing one without
//  the other re-introduces the overlap.
//
//  Which characters belong to which quote comes from the renderer, not from
//  geometry: `renderBlockquote` stamps `.blockquoteQuoteRange` on every
//  outermost quote. Grouping by line rects alone cannot separate two adjacent
//  multi-paragraph quotes, and a quote wrapping a code block has a single
//  attachment glyph whose rect says nothing about where the quote ends.
//
//  The bars (+BlockquoteBars) keep their own drawing path untouched; this file
//  only reads the same attributes.
//
//  Module map and conventions: Bridge/SelectableMarkdownView.swift.
//

import AVFoundation
import Combine
import CoreText
import Photos
import SwiftUI
import UIKit

// MARK: - Quote

/// One outermost blockquote: where it is on screen and which text it owns.
///
/// `charRange` is document-relative; `rect` and `firstLineMidY` are in TEXT
/// CONTAINER coordinates, exactly like the line fragments they come from. Only
/// `BlockquoteAccessoryMetrics.origin` converts to view coordinates.
struct BlockquoteQuote: Equatable {
    /// Every character of the quote, nested quotes included.
    var charRange: NSRange
    /// Union of the quote's laid-out line fragments (attachments included).
    var rect: CGRect
    /// Vertical centre of the quote's FIRST line — the icon's baseline anchor.
    var firstLineMidY: CGFloat
}

/// Cache identity for `blockquoteQuotes()`: storage length plus laid-out column
/// width. Either moving invalidates every rect.
struct BlockquoteQuoteCacheKey: Equatable {
    let length: Int
    let width: Int
}

// MARK: - Metrics

/// Sizes shared by the renderer (which reserves the room) and the text view
/// (which places the icon).
enum BlockquoteAccessoryMetrics {
    /// Trailing space reserved on a top-level quote's first paragraph. Equals
    /// `buttonSize` so the tap target and the reserved strip coincide.
    static let gutter: CGFloat = 44
    /// Touch target. 44×44 is the Apple HIG minimum, and it is what the
    /// code-block copy button already uses, so both read as the same control.
    static let buttonSize: CGFloat = 44
    /// The button and its visible icon sit above the first-line centre, giving
    /// the affordance a top-right placement without shrinking its hit target.
    static let verticalOffset: CGFloat = 10
    static let iconPointSize: CGFloat = 11
    /// Below this column width a quote has no room for an icon; the quote keeps
    /// its full width and simply loses the affordance (Copy All still exists).
    static let minimumContainerWidth: CGFloat = 200

    /// Top-right origin of the control, in VIEW coordinates.
    ///
    /// Pure CGFloat arithmetic — no UIKit — so a Foundation-only harness can
    /// pin it (BlockquoteCopyAccessoryTests compiles this very function).
    ///
    /// - Parameters:
    ///   - containerWidth: the text container's width.
    ///   - firstLineMidY: vertical centre of the quote's FIRST line.
    ///   - insetLeft/insetTop: `textContainerInset`. Added because line
    ///     fragments are container-relative while subview frames are not.
    ///
    /// `y` is clamped at 0 instead of being rejected, so a quote at the top of
    /// the view still has the full hit target. Any part of the 10pt upward move
    /// that the clamp prevents is applied to the image inside the target by
    /// `iconVerticalOffset`; the visible icon therefore moves consistently.
    static func origin(containerWidth: CGFloat,
                       firstLineMidY: CGFloat,
                       insetLeft: CGFloat,
                       insetTop: CGFloat) -> CGPoint? {
        guard containerWidth >= minimumContainerWidth else { return nil }
        let x = insetLeft + containerWidth - buttonSize
        guard x > insetLeft else { return nil }
        let y = max(0, insetTop + firstLineMidY - buttonSize / 2 - verticalOffset)
        return CGPoint(x: x, y: y)
    }

    /// Extra image-only movement needed when the top edge clamp prevents the
    /// full target frame from moving upward. Positive values shift the glyph
    /// up inside the 44pt target while leaving its hit geometry intact.
    static func iconVerticalOffset(firstLineMidY: CGFloat,
                                   insetTop: CGFloat) -> CGFloat {
        let originalY = insetTop + firstLineMidY - buttonSize / 2
        return max(0, verticalOffset - max(0, originalY))
    }
}

// MARK: - Quotes

extension SelectableMarkdownTextView {
    /// Every outermost quote in this content, document order.
    ///
    /// Reads `.blockquoteQuoteRange` (stamped by the renderer) rather than
    /// re-deriving groups from `.blockquoteDepth`, which cannot say where one
    /// quote ends and the next begins.
    ///
    /// Cached on (storage length, column width): a layout pass and the
    /// subsequent draw both want it, and enumerating attributes over a long
    /// reply is not free. Content changes clear the key (see the `attributedText`
    /// setter and `appendRenderedTail`).
    func blockquoteQuotes() -> [BlockquoteQuote] {
        guard let textStorage = self.textStorage as? NSTextStorage,
              let layoutManager = self.layoutManager as? MinisLayoutManager,
              textStorage.length > 0,
              textContainer.size.width > 1 else { return [] }
        let key = BlockquoteQuoteCacheKey(
            length: textStorage.length,
            width: Int(textContainer.size.width.rounded()))
        if cachedBlockquoteQuotesKey == key { return cachedBlockquoteQuotes }

        let fullRange = NSRange(location: 0, length: textStorage.length)
        var ranges: [NSRange] = []
        textStorage.enumerateAttribute(.blockquoteQuoteRange, in: fullRange, options: []) { value, _, _ in
            guard let range = (value as? NSValue)?.rangeValue,
                  range.length > 0 else { return }
            // Two runs can legitimately claim the SAME quote. Streaming commits
            // the tail through `appendRenderedTail`, which keeps the prefix's
            // attributes as they were — including a `.blockquoteQuoteRange` that
            // covered only the quote so far — while the appended tail carries
            // the now-longer range. Left unmerged that is two controls for one
            // quote, the first on stale geometry. Quotes are disjoint runs, so
            // any overlap means "same quote, different length": take the union.
            // Adjacency is NOT merged — two separately authored quotes can sit
            // back to back and each deserves its own control.
            if let last = ranges.last, NSIntersectionRange(last, range).length > 0 {
                ranges[ranges.count - 1] = NSUnionRange(last, range)
            } else {
                ranges.append(range)
            }
        }
        guard !ranges.isEmpty else {
            cachedBlockquoteQuotes = []
            cachedBlockquoteQuotesKey = key
            return []
        }

        var quotes: [BlockquoteQuote] = []
        quotes.reserveCapacity(ranges.count)
        for range in ranges {
            let clamped = NSIntersectionRange(range, fullRange)
            guard clamped.length > 0 else { continue }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: clamped,
                                                      actualCharacterRange: nil)
            guard glyphRange.length > 0 else { continue }
            var union: CGRect = .null
            var firstMidY: CGFloat = 0
            var sawLine = false
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
                if !sawLine {
                    sawLine = true
                    firstMidY = usedRect.midY
                }
                union = union.isNull ? usedRect : union.union(usedRect)
            }
            guard !union.isNull, union.height > 0 else { continue }
            quotes.append(BlockquoteQuote(charRange: clamped, rect: union,
                                          firstLineMidY: firstMidY))
        }
        cachedBlockquoteQuotes = quotes
        cachedBlockquoteQuotesKey = key
        return quotes
    }

    // MARK: Accessory

    /// Layout-pass entry point: refresh quote geometry, then place the controls.
    /// A named alias rather than a bare call so `layoutSubviews` reads as one
    /// step and the two call sites there (width-change and steady-state) are
    /// greppable.
    func positionBlockquoteAccessories() {
        updateBlockquoteAccessories()
    }

    /// Create / reposition / retire the per-quote copy controls.
    ///
    /// Called from `layoutSubviews` (content, width and Dynamic Type changes all
    /// land there) and after attachment views are rebuilt. Idempotent: the
    /// control count tracks the number of outermost quotes, and a view with no
    /// quotes tears its controls down.
    func updateBlockquoteAccessories() {
        guard !blockquoteAccessorySuppressed else {
            removeAllBlockquoteAccessories()
            return
        }
        let quotes = blockquoteQuotes()
        let width = textContainer.size.width
        guard !quotes.isEmpty,
              width >= BlockquoteAccessoryMetrics.minimumContainerWidth else {
            removeAllBlockquoteAccessories()
            return
        }
        blockquoteAccessoryQuotes = quotes
        // Build the index→control mapping BEFORE creating anything: a quote
        // whose origin comes back nil (a degenerate rect, or a container too
        // narrow for the icon) must not shift every later control's tag by one,
        // or a tap would copy the neighbouring quote.
        var placeable: [(index: Int, origin: CGPoint)] = []
        placeable.reserveCapacity(quotes.count)
        let inset = textContainerInset
        for (index, quote) in quotes.enumerated() {
            guard let origin = BlockquoteAccessoryMetrics.origin(
                containerWidth: width,
                firstLineMidY: quote.firstLineMidY,
                insetLeft: inset.left,
                insetTop: inset.top) else { continue }
            placeable.append((index, origin))
        }
        while blockquoteAccessoryButtons.count > placeable.count {
            blockquoteAccessoryButtons.removeLast().removeFromSuperview()
        }
        for (slot, entry) in placeable.enumerated() {
            let button: UIButton
            if slot < blockquoteAccessoryButtons.count {
                button = blockquoteAccessoryButtons[slot]
            } else {
                button = makeBlockquoteAccessoryButton()
                blockquoteAccessoryButtons.append(button)
                addSubview(button)
            }
            button.tag = entry.index
            button.frame = CGRect(x: entry.origin.x, y: entry.origin.y,
                                  width: BlockquoteAccessoryMetrics.buttonSize,
                                  height: BlockquoteAccessoryMetrics.buttonSize)
            let iconOffset = BlockquoteAccessoryMetrics.iconVerticalOffset(
                firstLineMidY: quotes[entry.index].firstLineMidY,
                insetTop: inset.top)
            button.imageEdgeInsets = UIEdgeInsets(top: -iconOffset, left: 0,
                                                  bottom: iconOffset, right: 0)
        }
    }

    /// Drop every quote copy control (no quote in this content, a share/export
    /// snapshot, or the view was recycled onto a different message).
    func removeAllBlockquoteAccessories() {
        for button in blockquoteAccessoryButtons { button.removeFromSuperview() }
        blockquoteAccessoryButtons.removeAll()
        blockquoteAccessoryQuotes.removeAll()
    }

    /// Whether `point` (this view's coordinates) lands on a quote copy control.
    ///
    /// The controls are real subviews and get their own touches — but the text
    /// view's inline-code tap recognizer also runs and recognizes simultaneously
    /// with other taps. Without this check the same tap reads as a BLANK tap,
    /// and `onTapBlank` would toggle the reply's token-usage capsule every time
    /// the user copied a quote.
    func pointHitsBlockquoteAccessory(_ point: CGPoint) -> Bool {
        blockquoteAccessoryButtons.contains { $0.frame.contains(point) }
    }

    /// Icon configuration for the control, shared with the confirmation swap.
    private var blockquoteAccessoryIconConfig: UIImage.SymbolConfiguration {
        UIImage.SymbolConfiguration(pointSize: BlockquoteAccessoryMetrics.iconPointSize,
                                    weight: .medium)
    }

    private func makeBlockquoteAccessoryButton() -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: CompatSymbol.resolve("doc.on.doc"),
                                withConfiguration: blockquoteAccessoryIconConfig),
                        for: .normal)
        button.tintColor = UIColor.secondaryLabel
        button.backgroundColor = .clear
        button.accessibilityLabel = AppLocalized("Copy")
        button.accessibilityIdentifier = "blockquoteCopyButton"
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let button else { return }
            self?.performBlockquoteCopy(quoteIndex: button.tag)
        }, for: .touchUpInside)
        // [T-ios16-codeblock-copy-regression] The same control-event path that
        // went dead for the code-block copy button can go dead here: the host
        // text view's gesture/interaction graph cancels the control's touches.
        // Bind an independent tap recognizer as well; the copy itself is
        // debounced, so a double delivery stays one copy.
        let tap = UITapGestureRecognizer(target: self,
                                        action: #selector(handleBlockquoteCopyTap(_:)))
        tap.cancelsTouchesInView = false
        button.addGestureRecognizer(tap)
        return button
    }

    @objc private func handleBlockquoteCopyTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let button = gesture.view as? UIButton else { return }
        performBlockquoteCopy(quoteIndex: button.tag)
    }

    /// Copy the quote at `quoteIndex` — that quote's text and nothing else.
    ///
    /// `SelectionTextExpander` is this module's single "rendered range → plain
    /// text" choke point, so a quote holding a list, a table, a code block or
    /// inline code copies exactly what a selection copy of the same range would
    /// produce (with the invisible CJK spacers stripped).
    fileprivate func performBlockquoteCopy(quoteIndex: Int) {
        guard quoteIndex >= 0, quoteIndex < blockquoteAccessoryQuotes.count else { return }
        // One physical tap → one copy and one confirmation, even when both the
        // control path and the fallback gesture fire.
        let now = Date()
        guard now.timeIntervalSince(blockquoteCopyDebounceAt) > 0.3 else { return }
        let quote = blockquoteAccessoryQuotes[quoteIndex]
        let text = SelectionTextExpander.expand(attributedText ?? NSAttributedString(),
                                                in: quote.charRange,
                                                includeCode: true)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        blockquoteCopyDebounceAt = now
        UIPasteboard.general.string = text
        showBlockquoteCopied(quoteIndex: quoteIndex)
    }

    /// Brief green checkmark on the tapped control, then back to the doc icon.
    /// Re-checks that the button still belongs to the same quote, so a control
    /// recycled onto another quote is never left showing a confirmation it did
    /// not perform.
    private func showBlockquoteCopied(quoteIndex: Int) {
        guard quoteIndex < blockquoteAccessoryButtons.count else { return }
        let button = blockquoteAccessoryButtons[quoteIndex]
        button.setImage(UIImage(systemName: CompatSymbol.resolve("checkmark"),
                                withConfiguration: blockquoteAccessoryIconConfig),
                        for: .normal)
        button.tintColor = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak button] in
            guard let self, let button,
                  let current = self.blockquoteAccessoryButtons.firstIndex(of: button),
                  current == quoteIndex else { return }
            button.setImage(UIImage(systemName: CompatSymbol.resolve("doc.on.doc"),
                                    withConfiguration: self.blockquoteAccessoryIconConfig),
                            for: .normal)
            button.tintColor = UIColor.secondaryLabel
        }
    }
}
