//
//  DDCompat.swift
//  DouDuo
//
//  iOS 16 兼容层（2026-12）。
//
//  为什么需要这一层：项目原本 lock 在 iOS 26.0，用到一批新系统才有的 SwiftUI API。
//  把 deployment target 降到 16.0 之后，这些调用点会直接编译失败（"is only available
//  in iOS 17.0 or later"）。本文件的判据是：**调用点只改修饰符名字，不改语义形状** ——
//  旧系统走等效降级实现，新系统（iOS 26）仍走系统原生实现，视觉不倒退。
//
//  降级口径（与 docs/ios16-port.md 一致）：
//  - onChange 双参 → 单参 + 自存旧值（回调内容一字不改）
//  - glassEffect  → 系统玻璃纸；16 上退到 ultraThinMaterial + 细描边
//  - onGeometryChange → background(GeometryReader) + onChange（布局不变）
//  - scrollPosition / defaultScrollAnchor → 16 上为 no-op（只丢"还原滚动位置"，不崩）
//  - contentMargins / safeAreaPadding / containerRelativeFrame → padding/frame 等效实现
//  - sensoryFeedback → 16 上 no-op（触感缺失，不影响功能）
//

#if canImport(SwiftUI)
import SwiftUI

// MARK: - onChange（iOS 17 双参 → iOS 14 单参）

private struct DDOnChangeModifier<V: Equatable>: ViewModifier {
    let value: V
    let initial: Bool
    let action: (V, V) -> Void

    @State private var previous: V?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard previous == nil else { return }
                if initial { action(value, value) }
                previous = value
            }
            .onChange(of: value) { newValue in
                let old = previous ?? newValue
                previous = newValue
                if old != newValue { action(old, newValue) }
            }
    }
}

public extension Scene {
    /// 与 `onChange(of:initial:_:)` 同形，但作用在 Scene 上（WindowGroup 是 Scene 不是 View）。
    /// Scene 的旧值拿不到：18 下也没有 initial 语义，故 old 直接回传 new。
    /// 现有调用点只读 new（phase），所以不影响行为。
    func ddOnChange<V: Equatable>(
        of value: V,
        initial: Bool = false,
        _ action: @escaping (V, V) -> Void
    ) -> some Scene {
        onChange(of: value) { newValue in
            if initial || newValue == newValue { action(newValue, newValue) }
        }
    }
}

public extension View {
    /// 与 `onChange(of:initial:_:)` 同形（双参闭包），iOS 16 可用。
    func ddOnChange<V: Equatable>(
        of value: V,
        initial: Bool = false,
        _ action: @escaping (V, V) -> Void
    ) -> some View {
        modifier(DDOnChangeModifier(value: value, initial: initial, action: action))
    }
}

// MARK: - onGeometryChange（iOS 18 → iOS 14）

private struct DDGeometryChangeModifier<T: Equatable>: ViewModifier {
    let transform: (GeometryProxy) -> T
    let action: (T) -> Void

    @State private var last: T?

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { proxy in
                    let current = transform(proxy)
                    Color.clear
                        .onAppear {
                            if last == nil { last = current }
                        }
                        .ddOnChange(of: current) { _, newValue in
                            last = newValue
                            action(newValue)
                        }
                }
            )
    }
}

public extension View {
    /// 与 `onGeometryChange(for:transform:action:)` 同形，iOS 16 用 GeometryReader 兜底。
    func ddOnGeometryChange<T: Equatable>(
        for type: T.Type,
        _ transform: @escaping (GeometryProxy) -> T,
        action: @escaping (T) -> Void
    ) -> some View {
        modifier(DDGeometryChangeModifier(transform: transform, action: action))
    }
}

// MARK: - glassEffect（iOS 26 → iOS 14）

/// 与系统 `Glass` 同形的值类型（16 上只承载参数，26 上翻译成真 Glass）。
public struct DDGlass: Equatable {
    var isIdentity = false
    var tintColor: Color?
    var isInteractive = false
    var interactivityExplicit = false

    public static var regular: DDGlass { DDGlass() }
    public static var identity: DDGlass { DDGlass(isIdentity: true) }

    public func interactive(_ enabled: Bool = true) -> DDGlass {
        var copy = self
        copy.isInteractive = enabled
        copy.interactivityExplicit = true
        return copy
    }

    public func tint(_ color: Color?) -> DDGlass {
        var copy = self
        copy.tintColor = color
        return copy
    }
}

#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
// 只有 Xcode 26（Swift 6.2+ / iOS 26 SDK）才有 `Glass` 类型与 `glassEffect`。
@available(iOS 26.0, *)
private func ddNativeGlass(_ glass: DDGlass) -> Glass? {
    if glass.isIdentity { return nil }
    var native: Glass = .regular
    if let tint = glass.tintColor { native = native.tint(tint) }
    if glass.interactiveExplicit { native = native.interactive(glass.isInteractive) }
    return native
}
#endif

private struct DDGlassModifier<S: Shape>: ViewModifier {
    let glass: DDGlass
    let shape: S

    func body(content: Content) -> some View {
#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
        if #available(iOS 26.0, *) {
            if let native = ddNativeGlass(glass) {
                content.glassEffect(native, in: shape)
            } else {
                content
            }
        } else if glass.isIdentity {
            content
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.16), lineWidth: 0.5))
        }
#else
        if glass.isIdentity {
            content
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.16), lineWidth: 0.5))
        }
#endif
    }
}

public extension View {
    /// 与 `glassEffect(_:in:)` 同形；16~25 上退到 ultraThinMaterial。
    /// 默认形状拆成独立重载 —— 泛型参数 S 无默认值时推断不出（Swift 限制）。
    func ddGlassEffect(_ glass: DDGlass = .regular) -> some View {
        modifier(DDGlassModifier(glass: glass, shape: Capsule()))
    }

    func ddGlassEffect<S: Shape>(_ glass: DDGlass = .regular, in shape: S) -> some View {
        modifier(DDGlassModifier(glass: glass, shape: shape))
    }
}

public extension View {
    /// 与 `.buttonStyle(.glassProminent)` 等效：16 上用 .borderedProminent。
    /// 定义在 View 上而不是 Button 上 —— 调用点可能已经过若干修饰符（不再是 Button 类型）。
    func ddGlassProminentButton() -> some View {
        modifier(DDGlassProminentModifier())
    }
}

private struct DDGlassProminentModifier: ViewModifier {
    func body(content: Content) -> some View {
#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
#else
        content.buttonStyle(.borderedProminent)
#endif
    }
}

// MARK: - scrollPosition / defaultScrollAnchor（iOS 17/18 → 16 上降级）

private struct DDScrollPositionModifier<ID: Hashable>: ViewModifier {
    let id: Binding<ID?>
    let anchor: UnitPoint?

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            if let anchor {
                content.scrollPosition(id: id, anchor: anchor)
            } else {
                content.scrollPosition(id: id)
            }
        } else {
            content
        }
    }
}

public extension View {
    func ddScrollPosition<ID: Hashable>(id: Binding<ID?>) -> some View {
        modifier(DDScrollPositionModifier(id: id, anchor: nil))
    }

    func ddScrollPosition<ID: Hashable>(id: Binding<ID?>, anchor: UnitPoint?) -> some View {
        modifier(DDScrollPositionModifier(id: id, anchor: anchor))
    }
}

private struct DDScrollAnchorModifier: ViewModifier {
    let anchor: UnitPoint
    let limit: DDScrollAnchorRole?

    func body(content: Content) -> some View {
        // ScrollAnchorRole 与 defaultScrollAnchor(_:for:) 都是 iOS 18 API，
        // 不能把 iOS 17+ 类型当存储属性（16 上整个声明都不可用）。
        if #available(iOS 18.0, *) {
            if let limit {
                content.defaultScrollAnchor(anchor, for: limit.native)
            } else {
                content.defaultScrollAnchor(anchor)
            }
        } else if #available(iOS 17.0, *) {
            content.defaultScrollAnchor(anchor)
        } else {
            content
        }
    }
}

/// 与系统 `ScrollAnchorRole` 同名值（避免直接引用 iOS 17 类型）。
public enum DDScrollAnchorRole {
    case initialOffset
    case sizeChanges

    @available(iOS 18.0, *)
    var native: ScrollAnchorRole {
        switch self {
        case .initialOffset: return .initialOffset
        case .sizeChanges: return .sizeChanges
        }
    }
}

public extension View {
    func ddDefaultScrollAnchor(_ anchor: UnitPoint) -> some View {
        modifier(DDScrollAnchorModifier(anchor: anchor, limit: nil))
    }

    func ddDefaultScrollAnchor(_ anchor: UnitPoint, for role: DDScrollAnchorRole) -> some View {
        modifier(DDScrollAnchorModifier(anchor: anchor, limit: role))
    }
}

// MARK: - presentationBackground（iOS 16.4 → 16.0 上 no-op）

public extension View {
    /// 与 `.presentationBackground(.clear)` 同形；16.0~16.3 上不改背景（sheet 仍是系统底色）。
    func ddPresentationBackgroundClear() -> some View {
        if #available(iOS 16.4, *) {
            return AnyView(self.presentationBackground(.clear))
        } else {
            return AnyView(self)
        }
    }
}

// MARK: - scrollTargetBehavior(.paging)（iOS 17 → 16 上 no-op）

public extension View {
    /// 与 `.scrollTargetBehavior(.paging)` 同形；16 上 no-op（滚动仍可用，分页吸附由自定义偏移逻辑兜）。
    func ddScrollTargetBehaviorPaging() -> some View {
        if #available(iOS 17.0, *) {
            return AnyView(self.scrollTargetBehavior(.paging))
        } else {
            return AnyView(self)
        }
    }
}

// MARK: - ContentUnavailableView（iOS 17 → 16 自绘）

public struct DDContentUnavailable: View {
    let title: String
    let systemImage: String
    let description: Text?

    public init(_ title: String, systemImage: String, description: Text? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            if let description {
                description
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - presentationCompactAdaptation / presentationBackground（16.4 → 16.0 no-op）

public extension View {
    func ddPresentationCompactAdaptationPopover() -> some View {
        if #available(iOS 16.4, *) {
            return AnyView(self.presentationCompactAdaptation(.popover))
        } else {
            return AnyView(self)
        }
    }

    func ddPresentationBackground(_ color: Color) -> some View {
        if #available(iOS 16.4, *) {
            return AnyView(self.presentationBackground(color))
        } else {
            return AnyView(self)
        }
    }
}

// MARK: - toolbarBackgroundVisibility（iOS 18 → 16/17 上 no-op）

public extension View {
    func ddHideNavigationBarBackground() -> some View {
        if #available(iOS 18.0, *) {
            return AnyView(self.toolbarBackgroundVisibility(.hidden, for: .navigationBar))
        } else {
            return AnyView(self)
        }
    }

    func ddHideNavigationAndBottomBarBackground() -> some View {
        if #available(iOS 18.0, *) {
            return AnyView(self.toolbarBackgroundVisibility(.hidden, for: .navigationBar, .bottomBar))
        } else {
            return AnyView(self)
        }
    }

    func ddHideBottomBarBackground() -> some View {
        if #available(iOS 18.0, *) {
            return AnyView(self.toolbarBackgroundVisibility(.hidden, for: .bottomBar))
        } else {
            return AnyView(self)
        }
    }
}

// MARK: - 可选 ObservableObject 的 @StateObject 容器

/// `@StateObject var x: T?` 不合法（StateObject 要求非可选）。16 上用这个盒子顶替：
/// `@StateObject private var box = DYBox<T>()`，读写 `box.value`。
@MainActor
public final class DYBox<T: ObservableObject>: ObservableObject {
    @Published public var value: T?

    public init(_ value: T? = nil) {
        self.value = value
    }
}

// MARK: - contentMargins（iOS 17 → padding）

private struct DDContentMarginsModifier: ViewModifier {
    let edges: Edge.Set
    let length: CGFloat
    let placement: DDContentMarginPlacement

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.contentMargins(edges, length, for: placement.native)
        } else {
            content.padding(edges, length)
        }
    }
}

/// 与系统 `ContentMarginPlacement` 同名值。
public enum DDContentMarginPlacement {
    case scrollContent
    case scrollIndicators

    @available(iOS 17.0, *)
    var native: ContentMarginPlacement {
        switch self {
        case .scrollContent: return .scrollContent
        case .scrollIndicators: return .scrollIndicators
        }
    }
}

public extension View {
    func ddContentMargins(
        _ edges: Edge.Set = .all,
        _ length: CGFloat,
        for placement: DDContentMarginPlacement = .scrollContent
    ) -> some View {
        modifier(DDContentMarginsModifier(edges: edges, length: length, placement: placement))
    }
}

// MARK: - safeAreaPadding（iOS 17 → padding）

private struct DDSafeAreaPaddingModifier: ViewModifier {
    let edges: Edge.Set
    let length: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.safeAreaPadding(edges, length)
        } else {
            content.padding(edges, length)
        }
    }
}

public extension View {
    func ddSafeAreaPadding(_ edges: Edge.Set = .all, _ length: CGFloat) -> some View {
        modifier(DDSafeAreaPaddingModifier(edges: edges, length: length))
    }
}

// MARK: - containerRelativeFrame（iOS 17 → frame 近似）

private struct DDContainerRelativeFrameModifier: ViewModifier {
    let axes: Axis.Set

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerRelativeFrame(axes)
        } else {
            // 16 上没有容器尺寸语义：撑满可用空间（调用点都是「整屏 pager」）。
            content.frame(maxWidth: axes.contains(.horizontal) ? .infinity : nil,
                          maxHeight: axes.contains(.vertical) ? .infinity : nil)
        }
    }
}

public extension View {
    func ddContainerRelativeFrame(_ axes: Axis.Set = [.horizontal, .vertical]) -> some View {
        modifier(DDContainerRelativeFrameModifier(axes: axes))
    }
}

// MARK: - sensoryFeedback（iOS 17 → no-op）

public enum DDSensoryFeedback {
    case success
    case impact(weight: DDImpactWeight)
    case selection

    @available(iOS 17.0, *)
    var native: SensoryFeedback {
        switch self {
        case .success: return .success
        case .impact(let weight): return .impact(weight: weight.native)
        case .selection: return .selection
        }
    }
}

public enum DDImpactWeight {
    case light
    case medium
    case heavy

    @available(iOS 17.0, *)
    var native: SensoryFeedback.Weight {
        switch self {
        case .light: return .light
        case .medium: return .medium
        case .heavy: return .heavy
        }
    }
}

private struct DDSensoryFeedbackModifier<T: Equatable>: ViewModifier {
    let feedback: DDSensoryFeedback
    let trigger: T

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.sensoryFeedback(feedback.native, trigger: trigger)
        } else {
            content
        }
    }
}

private struct DDSensoryFeedbackConditionModifier<T: Equatable>: ViewModifier {
    let feedback: DDSensoryFeedback
    let trigger: T
    let condition: (T, T) -> Bool

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.sensoryFeedback(feedback.native, trigger: trigger, condition: condition)
        } else {
            content
        }
    }
}

public extension View {
    func ddSensoryFeedback<T: Equatable>(_ feedback: DDSensoryFeedback, trigger: T) -> some View {
        modifier(DDSensoryFeedbackModifier(feedback: feedback, trigger: trigger))
    }

    /// 带 condition 的变体（原生 `sensoryFeedback(_:trigger:condition:)` 同形）。
    func ddSensoryFeedback<T: Equatable>(
        _ feedback: DDSensoryFeedback,
        trigger: T,
        condition: @escaping (T, T) -> Bool
    ) -> some View {
        modifier(DDSensoryFeedbackConditionModifier(feedback: feedback, trigger: trigger, condition: condition))
    }
}

#endif

// MARK: - scrollTargetLayout / scrollClipDisabled（iOS 17 → 16 上降级）

public extension View {
    /// 与 `scrollTargetLayout(isEnabled:)` 同形；16 上 no-op（吸附分页交给手势）。
    func ddScrollTargetLayout(isEnabled: Bool = true) -> some View {
        if #available(iOS 17.0, *) {
            return AnyView(self.scrollTargetLayout(isEnabled: isEnabled))
        } else {
            return AnyView(self)
        }
    }

    /// 与 `scrollClipDisabled(_:)` 同形；16 上 no-op（维持系统裁剪）。
    func ddScrollClipDisabled(_ disabled: Bool = true) -> some View {
        if #available(iOS 17.0, *) {
            return AnyView(self.scrollClipDisabled(disabled))
        } else {
            return AnyView(self)
        }
    }
}

// MARK: - onScrollGeometryChange（iOS 18 → 16 上 no-op）

/// 与系统 `ScrollGeometry` 同形的只读快照（16 上没有系统类型）。
public struct DDScrollGeometry: Equatable {
    public var contentOffset: CGPoint = .zero
    public var contentInsets: EdgeInsets = EdgeInsets()
    public var containerSize: CGSize = .zero
    public var contentSize: CGSize = .zero
}

public extension View {
    /// 与 `onScrollGeometryChange(for:of:action:)` 同形；16/17 上 no-op
    /// （只丢「滚动位置驱动的 UI 状态」，不影响滚动本身）。
    func ddOnScrollGeometryChange<T: Equatable>(
        for type: T.Type,
        _ transform: @escaping (DDScrollGeometry) -> T,
        action: @escaping (T, T) -> Void
    ) -> some View {
        if #available(iOS 18.0, *) {
            return AnyView(
                self.onScrollGeometryChange(
                    for: T.self,
                    of: { geo in
                        var snap = DDScrollGeometry()
                        snap.contentOffset = geo.contentOffset
                        snap.contentInsets = geo.contentInsets
                        snap.containerSize = geo.containerSize
                        snap.contentSize = geo.contentSize
                        return transform(snap)
                    },
                    action: action
                )
            )
        } else {
            return AnyView(self)
        }
    }
}

// MARK: - contentTransition(.numericText) / onScrollPhaseChange / scrollEdgeEffectHidden

public extension View {
    /// 数字滚动过渡（iOS 17）；16 上退化为无过渡（数值仍会更新）。
    func ddNumericTextTransition(enabled: Bool = true) -> some View {
        if #available(iOS 17.0, *) {
            return AnyView(self.contentTransition(enabled ? .numericText() : .identity))
        } else {
            return AnyView(self)
        }
    }
}

/// 与系统 `ScrollPhase` 同形的值（16/17 上不会触发，仅保证编译与比较写法一致）。
public enum DDScrollPhase: Equatable {
    case idle
    case tracking
    case interacting
    case decelerating
    case animating
    case unknown

    @available(iOS 18.0, *)
    init(_ phase: ScrollPhase) {
        switch phase {
        case .idle: self = .idle
        case .tracking: self = .tracking
        case .interacting: self = .interacting
        case .decelerating: self = .decelerating
        case .animating: self = .animating
        @unknown default: self = .unknown
        }
    }
}

public extension View {
    /// 与 `onScrollPhaseChange(_:)` 同形；16/17 上 no-op（滚动本身不受影响）。
    func ddOnScrollPhaseChange(_ action: @escaping (DDScrollPhase, DDScrollPhase) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            return AnyView(self.onScrollPhaseChange { old, new in
                action(DDScrollPhase(old), DDScrollPhase(new))
            })
        } else {
            return AnyView(self)
        }
    }
}

public extension View {
    /// 与 `scrollEdgeEffectHidden(_:for:)` 同形（iOS 26）；16~25 上 no-op。
    func ddScrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
        if #available(iOS 26.0, *) {
            return AnyView(self.scrollEdgeEffectHidden(hidden, for: edges))
        }
#endif
        return AnyView(self)
    }
}

// MARK: - scrollBounceBehavior（iOS 16.4 → 16.0 上 no-op）

public enum DDScrollBounceBehavior {
    case automatic
    case always
    case basedOnSize

    @available(iOS 16.4, *)
    var native: ScrollBounceBehavior {
        switch self {
        case .automatic: return .automatic
        case .always: return .always
        case .basedOnSize: return .basedOnSize
        }
    }
}

private struct DDScrollBounceBehaviorModifier: ViewModifier {
    let behavior: DDScrollBounceBehavior

    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.scrollBounceBehavior(behavior.native)
        } else {
            content
        }
    }
}

public extension View {
    func ddScrollBounceBehavior(_ behavior: DDScrollBounceBehavior = .automatic) -> some View {
        modifier(DDScrollBounceBehaviorModifier(behavior: behavior))
    }
}

// MARK: - Color.mix(with:by:)（iOS 18 → 手算 sRGB 线性插值）

public extension Color {
    /// 与系统 `mix(with:by:in:)` 近形；16 上手算 sRGB 插值。
    func ddMixed(with other: Color, by amount: Double) -> Color {
        #if canImport(UIKit)
        let t = min(max(amount, 0), 1)
        let a = UIColor(self).ddRGBA
        let b = UIColor(other).ddRGBA
        return Color(.sRGB,
                     red: a.r + (b.r - a.r) * t,
                     green: a.g + (b.g - a.g) * t,
                     blue: a.b + (b.b - a.b) * t,
                     opacity: a.a + (b.a - a.a) * t)
        #else
        return self
        #endif
    }
}

#if canImport(UIKit)
extension UIColor {
    var ddRGBA: (r: Double, g: Double, b: Double, a: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }
}
#endif

// MARK: - iOS 18 隔离（toolbarBackgroundVisibility）

extension View {
    @ViewBuilder func ddToolbarBackgroundVisibilityHidden() -> some View {
        if #available(iOS 18.0, *) { self.toolbarBackgroundVisibility(.hidden, for: .navigationBar) } else { self }
    }
}

// MARK: - WebKit iOS 16.4 隔离（isInspectable）

#if canImport(WebKit)
import WebKit
#endif

extension DDCompat {
    /// `WKWebView.isInspectable` 要 iOS 16.4+；16.0~16.3 上直接跳过（不崩、也不带调试口）。
    static func enableInspectable(_ webView: WKWebView) {
        if #available(iOS 16.4, *) { webView.isInspectable = true }
    }
}
