// nt-ui::state —— 视图本地状态（SwiftUI `@State` 的可移植写法规避）。
//
// 为什么不用 `@State`：本机验证腿只有 CommandLineTools（无 Xcode），其
// SwiftUI 模块**不带 SwiftUIMacros 插件**，`@State` 是宏、展开失败即编译不过。
// `@NtState` 委托给 SwiftUI 的 `State` 结构体（property wrapper 形态，非宏），
// 语义与 `@State` 完全一致（同一份存储、同一套失效），在 Xcode + iOS 上同样成立。
//
// 纪律：本仓库 iOS 代码一律 `@NtState`，直到 CI 腿确认宏插件可用再统一换回
// `@State`（届时删本文件，调用点一次性替换）。

import SwiftUI

// CI 实测（Xcode 16.4 SDK）：`State.wrappedValue` 标了 @MainActor，
// 所以包装器整体也要 @MainActor，否则「main actor-isolated property cannot be
// referenced from a nonisolated context」。本机 CLT SDK 不隔离，两端都成立。
@MainActor
@propertyWrapper
public struct NtState<Value>: DynamicProperty {
    private var state: State<Value>

    public init(wrappedValue: Value) {
        self.state = State(wrappedValue: wrappedValue)
    }

    public var wrappedValue: Value {
        get { state.wrappedValue }
        nonmutating set { state.wrappedValue = newValue }
    }

    public var projectedValue: Binding<Value> {
        state.projectedValue
    }
}

/// `@StateObject` 的可移植等价物（同样委托给非宏的 StateObject 结构体）。
@MainActor
@propertyWrapper
public struct NtStateObject<ObjectType: ObservableObject>: DynamicProperty {
    private var object: StateObject<ObjectType>

    public init(wrappedValue: @autoclosure @escaping () -> ObjectType) {
        self.object = StateObject(wrappedValue: wrappedValue())
    }

    public var wrappedValue: ObjectType { object.wrappedValue }

    public var projectedValue: ObservedObject<ObjectType>.Wrapper {
        ObservedObject(wrappedValue: object.wrappedValue).projectedValue
    }
}
