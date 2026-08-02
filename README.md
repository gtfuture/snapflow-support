# Snapflow

Snapflow 是一款本地处理的 iOS 长截图工具。

产品设计见 [PRODUCT_DESIGN.md](PRODUCT_DESIGN.md)。

## 发布信息

- 客服邮箱：gtfuture@gmail.com
- 隐私政策：待上线（上架 App Store 前必须提供 URL）
- 支持设备：iPhone / iPad（iOS 18+）

## MVP 技术方案

- SwiftUI
- PhotosPicker 导入截图
- Core Graphics 合成图片
- Photos 保存结果
- SwiftData 保存历史元数据（后续迭代）

当前已支持：选择截图、识别固定顶部区域、自动去除重叠内容、生成长图、保存与分享。

App 图标母版位于 `Snapflow/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`，使用三段截图汇成连续长带的视觉概念。

## 真实样本验证

中国移动页面的 7 张连续截图保存在 `SnapflowTests/Fixtures`。运行：

```bash
swift -module-cache-path /tmp/snapflow-swift-cache Tools/validate_samples.swift SnapflowTests/Fixtures
```

当前 6 个接缝均在可信阈值内。验证长图输出在 `ValidationOutput/china-mobile-long.jpg`。

已知限制：固定悬浮控件可能在长图中重复出现；后续需要单独检测覆盖层，不能把它与滚动内容按同一种方式处理。
