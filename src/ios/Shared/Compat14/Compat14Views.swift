//
//  Compat14Views.swift
//  iOS 14 back-compat layer — part 4: the view helpers the Views/ tree needs.
//
//  Every symbol here is a `compat...` twin of an iOS 15/16 modifier. The iOS 15+
//  path calls the SDK API verbatim (so shipping behaviour on 15+ is unchanged);
//  the iOS 14 path is the documented downgrade in the comment above each one.
//

import AVFoundation
import SwiftUI
import UIKit

// MARK: - Button(role:) — ButtonRole is iOS 15
//
// `Role` only ever changes *emphasis*: `.destructive` paints the title red,
// `.cancel` bolds it. That is reproducible with `.compatTint(.red)` on 14, so the
// three `Button(role:...)` initialisers get one stand-in type instead of a
// hand-appended modifier at every call site.

extension CompatButtonRole {
    /// The colour the system would paint the title with.
    var compatTintColor: Color {
        switch self {
        case .destructive: return Color(UIColor.systemRed)
        case .cancel, .default: return Color.accentColor
        }
    }
}

struct CompatRoleButton<Label: View>: View {
    private let role: CompatButtonRole
    private let action: () -> Void
    private let label: Label

    init(_ role: CompatButtonRole,
         action: @escaping () -> Void,
         @ViewBuilder label: () -> Label) {
        self.role = role
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(action: action) { label }
            .compatTint(role.compatTintColor)
    }
}

extension CompatRoleButton where Label == Text {
    /// `Button("Title", role: .destructive) { }` — the title is already
    /// localized by the caller (`AppLocalized`), so it is used verbatim.
    init(_ role: CompatButtonRole, _ title: String, action: @escaping () -> Void) {
        self.init(role, action: action) { Text(title) }
    }
}

// MARK: - .controlSize(_:) — iOS 15
//
// `ControlSize` has no effect this app depends on for layout (it only shrinks
// system controls such as ProgressView and Button); on 14 the control keeps its
// regular metrics. Behaviour, not content, so the loss is cosmetic.

enum CompatControlSize {
    case mini, small, regular, large, extraLarge

    @available(iOS 15.0, *)
    var native: ControlSize {
        switch self {
        case .mini: return .mini
        case .small: return .small
        case .regular: return .regular
        case .large: return .large
        case .extraLarge: return .large   // iOS 17 only; clamp down
        }
    }
}

extension View {
    @ViewBuilder
    func compatControlSize(_ size: CompatControlSize) -> some View {
        if #available(iOS 15.0, *) {
            self.controlSize(size.native)
        } else {
            self
        }
    }
}

// MARK: - .overlay(alignment:content:) / .background(alignment:content:) /
//         .mask(alignment:_:) — iOS 15
//
// The alignment-taking closure forms are 15; the 13-era forms take a plain
// View, so the closure is simply built first on 14.

extension View {
    @ViewBuilder
    func compatOverlay<V: View>(alignment: Alignment = .center,
                                @ViewBuilder content: () -> V) -> some View {
        if #available(iOS 15.0, *) {
            self.overlay(alignment: alignment, content: content)
        } else {
            self.overlay(content(), alignment: alignment)
        }
    }

    @ViewBuilder
    func compatBackground<V: View>(alignment: Alignment = .center,
                                   @ViewBuilder content: () -> V) -> some View {
        if #available(iOS 15.0, *) {
            self.background(alignment: alignment, content: content)
        } else {
            self.background(content(), alignment: alignment)
        }
    }

    @ViewBuilder
    func compatMask<V: View>(alignment: Alignment = .center,
                             @ViewBuilder content: () -> V) -> some View {
        if #available(iOS 15.0, *) {
            self.mask(alignment: alignment) { content() }
        } else {
            self.mask(content())
        }
    }

    /// `.background(_:)` — without this the leading-dot colour overloads resolve
    /// to the ShapeStyle + `ignoresSafeAreaEdges` form (iOS 15). Taking a
    /// concrete `V: View` pins the 13-era View overload on every OS.
    func compatBackground<V: View>(_ content: V) -> some View {
        self.background(content)
    }
}

// MARK: - Color(uiColor:) — iOS 15
//
// The initialiser is 15; the components of the (resolved) UIColor rebuild the
// same colour through the sRGB initialiser, which is 13.

extension Color {
    init(compat14UIColor color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            self.init(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
        } else {
            var white: CGFloat = 0
            color.getWhite(&white, alpha: &a)
            self.init(.sRGB, white: Double(white), opacity: Double(a))
        }
    }

    /// The hierarchical styles (`.quaternary`) are 15; on 14 the same tone is
    /// available as a system fill colour.
    static var compat14Quaternary: Color {
        Color(UIColor.quaternaryLabel)
    }
}

// MARK: - LabelStyle.titleAndIcon — iOS 14.5
//
// `.titleAndIcon` only says "always show both"; on 14.0 the same body is an
// HStack of the label's icon and title.

struct Compat14TitleAndIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

extension View {
    func compatTitleAndIconLabelStyle() -> some View {
        self.labelStyle(Compat14TitleAndIconLabelStyle())
    }
}

// MARK: - UIWindowScene.keyWindow — iOS 15

extension UIWindowScene {
    var compat14KeyWindow: UIWindow? {
        if #available(iOS 15.0, *) {
            return keyWindow
        } else {
            return windows.first { $0.isKeyWindow }
        }
    }
}

// MARK: - UITextView(usingTextLayoutManager:) — iOS 16
//
// TextKit 2 is the 16 default; on 14 the plain initialiser (TextKit 1) is the
// only one that exists — and it is what the app used before the port.

enum Compat14TextViewFactory {
    static func make() -> UITextView {
        if #available(iOS 16.0, *) {
            return UITextView(usingTextLayoutManager: true)
        } else {
            return UITextView()
        }
    }
}

// MARK: - Accessibility modifiers — iOS 15 / 16
//
// Neither changes layout: `.accessibilityRespondsToUserInteraction` is a hint to
// VoiceOver's hit testing and `.accessibilityActions` adds rotor actions on top
// of the ones the buttons already carry. Both are no-ops on 14.

extension View {
    func compatAccessibilityRespondsToUserInteraction(_ enabled: Bool = true) -> some View {
        if #available(iOS 15.0, *) {
            return AnyView(self.accessibilityRespondsToUserInteraction(enabled))
        }
        return AnyView(self)
    }

    @ViewBuilder
    func compatAccessibilityActions<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 16.0, *) {
            self.accessibilityActions { content() }
        } else {
            self
        }
    }

    /// `.persistentSystemOverlays(.hidden)` — iOS 16.
    @ViewBuilder
    func compatPersistentSystemOverlaysHidden() -> some View {
        if #available(iOS 16.0, *) {
            self.persistentSystemOverlays(.hidden)
        } else {
            self
        }
    }

    /// `.contentShape(.contextMenuPreview, shape)` — the interaction shape is 15;
    /// on 14 the plain hit-test shape is the closest equivalent (the context
    /// menu preview itself does not exist there).
    func compatContextMenuPreviewShape<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 15.0, *) {
            return AnyView(self.contentShape(.contextMenuPreview, shape))
        }
        return AnyView(self.contentShape(shape))
    }
}

// MARK: - ToolbarItemPlacement.secondaryAction / .keyboard — iOS 15/16
//
// `.secondaryAction` puts the item in the overflow menu; on 14 the closest slot
// is the trailing navigation-bar group. `.keyboard` is the shortcut bar above the
// keyboard — 14 has no SwiftUI placement for it, so the item stays in the bar.

extension ToolbarItemPlacement {
    static var compatSecondaryAction: ToolbarItemPlacement {
        if #available(iOS 16.0, *) {
            return .secondaryAction
        } else {
            return .navigationBarTrailing
        }
    }

    static var compatKeyboard: ToolbarItemPlacement {
        if #available(iOS 15.0, *) {
            return .keyboard
        } else {
            return .bottomBar
        }
    }
}

// MARK: - .navigationSplitViewColumnWidth — iOS 16

extension View {
    @ViewBuilder
    func compatNavigationSplitViewColumnWidth(min: CGFloat? = nil,
                                             ideal: CGFloat,
                                             max: CGFloat? = nil) -> some View {
        if #available(iOS 16.0, *) {
            self.navigationSplitViewColumnWidth(min: min, ideal: ideal, max: max)
        } else {
            self
        }
    }
}

// MARK: - .scrollDismissesKeyboard — iOS 16 (thin alias so Views/ does not need
// the CompatToolbar enum at every call site)

extension View {
    func compat14ScrollDismissesKeyboardImmediately() -> some View {
        if #available(iOS 16.0, *) {
            return AnyView(self.scrollDismissesKeyboard(.immediately))
        }
        return AnyView(self)
    }
}

// MARK: - OpenURLAction.Result — iOS 15
//
// iOS 14's `OpenURLAction` handler returns nothing, so the "did I handle it?"
// answer cannot even be expressed there, and `EnvironmentValues.openURL` is
// get-only (the `environment(_:_:)` overload for read-only key paths is 16).
// Call sites therefore talk to this mirror type; on 14 the handler still runs,
// it just cannot suppress the system's own open.

enum CompatURLActionResult {
    case handled, discarded, systemAction

    @available(iOS 15.0, *)
    var native: OpenURLAction.Result {
        switch self {
        case .handled: return .handled
        case .discarded: return .discarded
        case .systemAction: return .systemAction
        }
    }
}

struct CompatOpenURLAction {
    private let handler: (URL) -> CompatURLActionResult

    init(_ handler: @escaping (URL) -> CompatURLActionResult) {
        self.handler = handler
    }

    func callAsFunction(_ url: URL) -> CompatURLActionResult {
        handler(url)
    }

    func handle(_ url: URL) {
        _ = handler(url)
    }
}

extension View {
    @ViewBuilder
    func compatOpenURL(_ action: CompatOpenURLAction) -> some View {
        if #available(iOS 15.0, *) {
            self.environment(\.openURL, OpenURLAction { url in action.callAsFunction(url).native })
        } else {
            self
        }
    }
}

// MARK: - Single-line row of chips (replacement for a `Layout` container)
//
// `Layout` is iOS 16, so a wrapping flow container cannot be written for 14.
// The chips stay reachable by scrolling instead of wrapping whenever the flow
// container is not available.

struct Compat14ScrollRow<Content: View>: View {
    var spacing: CGFloat = 6

    private let content: () -> Content

    init(spacing: CGFloat = 6, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) {
                content()
            }
        }
    }
}

// MARK: - NavigationSplitView column visibility — iOS 16
//
// `NavigationSplitView` does not exist on 14 (the fallback is a two-column
// `NavigationView`), but the state that drives it still has to be declared, so
// the enum is a mirror of `NavigationSplitViewVisibility`.

enum Compat14SplitColumnVisibility: Equatable {
    case automatic, all, doubleColumn, detailOnly

    @available(iOS 16.0, *)
    var native: NavigationSplitViewVisibility {
        switch self {
        case .automatic: return .automatic
        case .all: return .all
        case .doubleColumn: return .doubleColumn
        case .detailOnly: return .detailOnly
        }
    }

    @available(iOS 16.0, *)
    init(_ native: NavigationSplitViewVisibility) {
        switch native {
        case .all: self = .all
        case .doubleColumn: self = .doubleColumn
        case .detailOnly: self = .detailOnly
        default: self = .automatic
        }
    }
}

// MARK: - AVFoundation async loaders — iOS 15 / 16
//
// `load(_:)` / `loadTracks(withMediaType:)` / `loadMetadata(for:)` and
// `AVAssetImageGenerator.image(at:)` are 15/16. The synchronous properties they
// replace are still readable on 14 (deprecated from 16, but present), so the
// media views keep the exact same numbers.

enum Compat14MediaLoading {
    static func firstVideoTrack(of asset: AVAsset) async -> AVAssetTrack? {
        if #available(iOS 15.0, *) {
            return try? await asset.loadTracks(withMediaType: .video).first
        }
        return asset.tracks(withMediaType: .video).first
    }

    static func naturalSizeAndTransform(of track: AVAssetTrack) async -> (CGSize, CGAffineTransform)? {
        if #available(iOS 15.0, *) {
            return try? await track.load(.naturalSize, .preferredTransform)
        }
        return (track.naturalSize, track.preferredTransform)
    }

    static func metadataItems(of asset: AVAsset, format: AVMetadataFormat) async -> [AVMetadataItem]? {
        if #available(iOS 15.0, *) {
            return try? await asset.loadMetadata(for: format)
        }
        return asset.metadata(forFormat: format)
    }

    static func commonMetadata(of asset: AVAsset) async -> [AVMetadataItem]? {
        if #available(iOS 15.0, *) {
            return try? await asset.load(.commonMetadata)
        }
        return asset.commonMetadata
    }

    static func dataValue(of item: AVMetadataItem) async -> Data? {
        if #available(iOS 15.0, *) {
            return try? await item.load(.dataValue)
        }
        return item.dataValue
    }

    static func duration(of asset: AVAsset) async -> CMTime? {
        if #available(iOS 15.0, *) {
            return try? await asset.load(.duration)
        }
        return asset.duration
    }

    static func image(at time: CMTime, from generator: AVAssetImageGenerator) async -> CGImage? {
        if #available(iOS 16.0, *) {
            return try? await generator.image(at: time).image
        }
        var actual = CMTime.zero
        return try? generator.copyCGImage(at: time, actualTime: &actual)
    }
}

// MARK: - `.dropDestination(for:action:isTargeted:)` — iOS 16
//
// The 14-era API is `.onDrop(of:isTargeted:perform:)`, which carries the same
// payload (`String` session ids travel as plain text). The helper keeps the
// call-site shape of the 16 modifier — payload closure first, `isTargeted`
// second — so only the leading dot changes.

extension View {
    func compatDropDestinationOfText(_ action: @escaping ([String], CGPoint) -> Bool,
                                     isTargeted: @escaping (Bool) -> Void) -> some View {
        modifier(Compat14DropTargetModifier(action: action, onTargeted: isTargeted))
    }

    /// `.draggable(_:)` (iOS 16) for a plain string payload.
    func compatDraggableText(_ text: String) -> some View {
        self.onDrag { NSItemProvider(object: text as NSString) }
    }

    /// `.contextMenu(menuItems:preview:)` (iOS 16); before 16 the menu is shown
    /// without the lifted preview card.
    @ViewBuilder
    func compatContextMenu<M: View, P: View>(@ViewBuilder menu: @escaping () -> M,
                                            @ViewBuilder preview: @escaping () -> P) -> some View {
        if #available(iOS 16.0, *) {
            self.contextMenu(menuItems: menu, preview: preview)
        } else {
            self.contextMenu(menuItems: menu)
        }
    }
}

struct Compat14DropTargetModifier: ViewModifier {
    let action: ([String], CGPoint) -> Bool
    let onTargeted: (Bool) -> Void

    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content.onDrop(of: [.text],
                       isTargeted: Binding(get: { isTargeted },
                                           set: { value in
                                               isTargeted = value
                                               onTargeted(value)
                                           })) { providers, location in
            var payload: [String] = []
            let group = DispatchGroup()
            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    if let text = object as? NSString {
                        payload.append(text as String)
                    }
                    group.leave()
                }
            }
            group.wait()
            guard !payload.isEmpty else { return false }
            return action(payload, location)
        }
    }
}


// MARK: - iOS 15 system colours

// `UIColor.systemCyan` / `.systemMint` / `.systemBrown` are iOS 15; the other
// system colours the app uses (indigo, teal, …) are iOS 13 and stay direct.
//
// [T-compat-color-recursion] These three used to return THEMSELVES on iOS 15+
// (`return Color.compatCyan` — the `.cyan` → `.compatCyan` migration rewrote the
// shim's own body). The tail call compiled to an endless loop of availability
// checks, so any view showing one of these colours froze the main thread until
// the 10 s watchdog killed the app: Settings on iOS 17+ (the iCloud row), file
// tool capsules in chat, the translation/finance/support session icons, …
extension Color {
    static var compatCyan: Color {
        if #available(iOS 15.0, *) { return Color.cyan }
        return Color(red: 0.196, green: 0.678, blue: 0.902)   // light-mode systemCyan
    }
    static var compatMint: Color {
        if #available(iOS 15.0, *) { return Color.mint }
        return Color(red: 0.0, green: 0.780, blue: 0.745)
    }
    static var compatBrown: Color {
        if #available(iOS 15.0, *) { return Color.brown }
        return Color(red: 0.635, green: 0.518, blue: 0.369)
    }
}
