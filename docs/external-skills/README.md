# 外部参考资料：emilkowalski/skills

来源：https://github.com/emilkowalski/skills（MIT，68k stars，2026-12-17 更新）
下载日期：2026-12-25

**这些不是 DSH skill，没有注册进 `~/.dsh/skills/`**，只是下载到项目里当参考文档读。
原因：该仓库 23 个 skill 绝大多数面向 Web/React（CSS、Pointer Events、framer-motion、Base UI、Sonner），
而本项目是 AppKit 纯程序化界面、连 SwiftUI 都不是，整包注册会在无关任务上误触发。

## 四个文件

| 文件 | 大小 | 依赖 | 可用性 |
|---|---|---|---|
| `write-swift.md` | 42KB | 无（纯语言层） | ⭐ 原则全部适用，**但基线是 Swift 6.3** |
| `apple-design.md` | 23KB | CSS / Pointer Events | 设计原则可迁移，代码示例不可用 |
| `gestures.md` | 9.5KB | React / Motion | 两阶段模型适用，API 不可用 |
| `break-ui.md` | 15KB | 浏览器 DevTools | 方法论适用，工具链不可用 |

## ⚠️ `write-swift` 的版本前提

它的工具链基线是 **Swift 6.3 + Approachable Concurrency**，而 `build.sh` 用的是 `-swift-version 5`。
以下特性在当前构建下**编译不过**，读到时不要照抄：

- `@concurrent`、`nonisolated` 的默认行为（Swift 6.2 模型）
- `InlineArray<N, T>`、`Span` / `RawSpan` / `OutputSpan`（Swift 6.2）
- `borrow` / `mutate` 访问器、`UniqueArray`、`Ref` / `MutableRef`（Swift 6.4，未发布）
- `@specialized(where:)`（Swift 6.3）
- Swift Testing（我们没有测试 target）

适用的是**语言层判断力**：值类型 vs 引用类型、枚举表达互斥状态、`some` vs `any`、
错误处理分层（`throw` vs `precondition`）、ARC 生命周期、性能复杂度、API 设计。

## 对本项目最有价值的几条

### `write-swift`

- **§1 枚举表达互斥状态**：侧栏现在是 `selectedDisplay` / `selectedLibrary` /
  `selectedPreset` / `selectedPlaylist` 四个 Optional 并排，正是它说的「一堆可选属性」反模式。
  2026-12-25 那个 `case .playlist: break` 漏派发的 bug，本质就是这个问题的症状。
- **§9 复杂度**：`Array.remove(at:)` 是 O(n)，循环里调是 O(n²)；链式 `map`/`filter` 每级分配一个数组。
  `Playlist.removeItem` / `insertItem` / `moveItem` 就是这个模式，列表长了要留意。
- **§10 ARC**：对象保证生命周期止于**最后一次使用**，不是右花括号；依赖 `deinit` 时机是潜在 bug。
  判据：`weak`/`unowned` 只用于打破循环引用，别无用途。
- **§4 Sendable**：`ThumbnailStore` / `PreviewCache` 用了 `DispatchQueue` + `NSLock` + `inFlight` 去重，
  恰好是它点名的「check cache → await → write cache」经典竞态（我们用锁解决了，值得对照复查）。

### `gestures` — 下一步做拖拽重排时读

两阶段模型与框架无关：

```
指针按下 → TRACK：1:1 跟手，无缓动、无时长
指针抬起 → RELEASE：物理接管，用释放速度播种弹簧
```

现有 `handleCardPan`（显示器卡片拖拽排序）已是这个结构，但缺三条：

- **橡皮筋边界**：拖过头应阻尼而非撞墙停死（`dragElastic` ≈ 0.2）
- **释放速度继承**：现在松手是固定时长；应以松手速度播种弹簧
- **距离或速度双阈值**：快速轻扫也应触发换位，只有距离阈值会让轻扫「被忽略」

另有一条我们已经踩过：**永远不要在可被手势触碰的东西上用 keyframe 动画** ——
keyframe 从零重播、不可中途抓住，这正是网格缩放那 4 种失败方案里 `CABasicAnimation` 反复闪烁的同类问题。

### `break-ui` — 我们的真实暴露面

核心方法论是「用最坏的**真实**数据打界面」（不是 `aaaa…` 这种无意义长串）。对照 L10n：

- 复数全靠 `item(s)` / `display(s)` 这种写法（532 条文案），它特别点名「count of exactly 1」是最常漏的一类
- 文件名常是 UUID（`IMG_3559.JPG`），分类名与播放列表名由用户随便起，都可能很长

### `apple-design`

只读设计原则：运动从当前屏幕值出发、继承用户速度、可随时被抓回并反向。
代码示例（CSS / Pointer Events）对本项目零价值。

## 未下载的 19 个

Web 专属或流程编排过重：`animate`、`animate-expo`、`mobile-native`、`pick-ui-library`、
`ask-sonner`、`prototype`、`fix-layout-shift`、`ui-research`、`learn-taste`、`emil-design-eng`、
`choreograph`、`review-animations`、`improve-animations`、`find-animation-opportunities`、
`remove-animations`、`animation-vocabulary`、`animation-performance`、`interrupt-ui`、`ask-emil`。

需要时用 `curl` 从 raw.githubusercontent.com 单个补下即可。
