# iOS 26 → iOS 16 降级移植（2026-12）

## 结论先说

- `deploymentTarget` 已从 **26.0** 降到 **16.0**（`project.yml` + `DouDuo.xcodeproj`）。
- 新增 `DouDuo/DDCompat.swift`：把 5 类系统新 API 收成一个兼容层，**新系统仍走原生实现**，16 上走等效降级。
- 调用点由两个 codemod 改写（可重跑、可回滚）：
  - `scripts/port_ios16.py`：SwiftUI 修饰符改名（`onChange` 双参 / `glassEffect` / `onGeometryChange` / `scrollPosition` / `contentMargins` / `defaultScrollAnchor` / `safeAreaPadding` / `containerRelativeFrame` / `sensoryFeedback` / `scrollTargetLayout` / `scrollClipDisabled` / `onScrollGeometryChange`）
  - `scripts/port_ios16_observation.py`：`@Observable` → `ObservableObject`
- **没有编译验证**：本机只有 Command Line Tools（无 Xcode），`swiftc -parse` 只过了语法（156/156 文件），类型检查必须在你的 Xcode 里跑。

## 改了什么（按量）

| 类别 | 处数 | 处理 |
| --- | --- | --- |
| `.onChange(of:)` 双参闭包（iOS 17） | 155 | → `.ddOnChange`（内部单参 + 自存旧值，闭包体一字不改） |
| `.glassEffect` / `.buttonStyle(.glassProminent)`（iOS 26） | 23 | → `.ddGlassEffect` / `.ddGlassProminentButton`；16~25 用 `ultraThinMaterial` + 描边近似 |
| `.onGeometryChange`（iOS 18） | 16 | → `.ddOnGeometryChange`；`background(GeometryReader)` 兜底，布局不变 |
| `.scrollTargetLayout` / `.scrollClipDisabled`（iOS 17） | 6 | → `.dd…`，16 上 no-op（滚动本身不受影响） |
| `.scrollPosition(id:)`（iOS 17） | 3 | → `.ddScrollPosition`，16 上 no-op（丢失「还原滚动位置」） |
| `.onScrollGeometryChange`（iOS 18） | 2 | → `.ddOnScrollGeometryChange`，16 上 no-op |
| `.sensoryFeedback`（iOS 17） | 4 | → `.ddSensoryFeedback`，16 上 no-op（仅少触感） |
| `.contentMargins` / `.safeAreaPadding` / `.containerRelativeFrame`（iOS 17） | 6 | → `.dd…`，16 上退到 `padding` / `maxWidth: .infinity` |
| `@Observable` 类（iOS 17） | 9 | → `ObservableObject` + `@Published`；持有方 `@State`→`@StateObject`、`@Bindable`→`@ObservedObject` |
| iOS 17 静态 Shape 简写 `.in: .capsule/.circle/.rect(…)`、`clipShape(.circle/…)` | 34 | → `Capsule()` / `Circle()` / `RoundedRectangle(…)` |
| `.contentTransition(.numericText())`（iOS 17） | 4 | → `.ddNumericTextTransition()`，16 上无过渡 |
| `.onScrollPhaseChange`（iOS 18） | 3 | → `.ddOnScrollPhaseChange`，16/17 上 no-op |
| `.scrollEdgeEffectHidden`（iOS 26） | 5 | → `.ddScrollEdgeEffectHidden`，16~25 上 no-op |

`@Entry`（37 处）**不用改**：它是编译期宏，展开成 `EnvironmentKey`，运行时 iOS 16 可用。

## 兼容层语义（`DouDuo/DDCompat.swift`）

| shim | iOS 26/18/17 上 | iOS 16 上 |
| --- | --- | --- |
| `ddOnChange(of:initial:_:)` | 系统 `onChange` 双参 | 单参 `onChange` + `@State` 记旧值 |
| `ddOnGeometryChange(for:_:action:)` | 系统实现 | `background(GeometryReader)` + `onChange` |
| `ddGlassEffect(_:in:)` / `ddGlassProminentButton()` | 真液态玻璃 | `ultraThinMaterial` + 0.5pt 白描边 |
| `ddScrollPosition(id:)` | 系统实现 | no-op |
| `ddScrollTargetLayout` / `ddScrollClipDisabled` | 系统实现 | no-op |
| `ddOnScrollGeometryChange` | 系统实现（`ScrollGeometry` 转 `DDScrollGeometry`） | no-op |
| `ddSensoryFeedback` | 系统实现 | no-op |
| `ddContentMargins` / `ddSafeAreaPadding` | 系统实现 | `padding` |
| `ddContainerRelativeFrame` | 系统实现 | `frame(maxWidth/maxHeight: .infinity)` |

## iOS 16 上已知的观感/行为差异

1. **滚动位置不恢复**：`scrollPosition(id:)` 降级为 no-op，评论/搜索列表退出再进从头开始。
2. **pager 几何**：`containerRelativeFrame` 退到「撑满可用空间」，`DYVideoOptionsPanel` 的「拖到顶再上滑关面板」在 16 上失效。
3. **玻璃质感**：26 的液态玻璃在 16~25 上是半透明材质 + 描边，边缘折射/动态高光没有。
4. **触感反馈**：`sensoryFeedback` 在 16 上静默。
5. **`@State var searchSession: DYSearchSession?`（DouyinFeedView 两处）仍是 `@State`**：可选类型没法用 `@StateObject`。搜索面板自身持有引用，功能可用，但**父视图不会因子对象内部属性变化重绘** —— 若在 16 上发现搜索页状态不刷新，改法是把这两个可选会话包成 `@StateObject var box = SessionBox()` 里的单一非可选实例。
6. **`@Entry` + iOS 26 专属分支**（30 处 `#available(iOS 27.1…)`、3 处 `#available(iOS 26.0…)`）：保持不动，16 上走 else 分支。

## 在你的机器上继续（我这边没法编译）

```sh
# 1. 生成工程（developmentTarget 已是 16.0）
brew install xcodegen            # 若没装
xcodegen generate

# 2. 打开工程，选你自己的 Team 与真机，Build
open DouDuo.xcodeproj
```

预期会浮出一批**类型级**报错（语法已全绿），按类处理：

- 某个 `.ddOnChange` 的闭包参数个数/类型与实际值不符 → 改成单参形态或补 `Equatable`。
- 某个 `.ddGlassEffect(…, in: someShape)` 的 `someShape` 是 `AnyShape`/不透明类型 → 显式写 `in: RoundedRectangle(cornerRadius: 20)` 或给 shim 加 `AnyShape` 重载。
- `@Published` 与既有 `private(set)`/`didSet` 冲突的少数属性 → 去掉 `@Published` 或改 `@Published private(set)`。
- 依赖 Observation 自动追踪的深层子视图（若有）不再刷新 → 换成 `@ObservedObject`/`@StateObject` 显式持有。

把报错（文件:行 + 完整信息）贴回来，我按批改；codemod 是幂等的，可随时 `git checkout -- DouDuo` 回滚调用点改写、只保留 `DDCompat.swift`。

## 回滚

```sh
git checkout -- DouDuo project.yml DouDuo.xcodeproj   # 丢掉全部调用点改写
rm DouDuo/DDCompat.swift scripts/port_ios16*.py       # 丢掉兼容层与 codemod
```
