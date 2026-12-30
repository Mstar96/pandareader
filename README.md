# 熊猫阅读 PandaReader

基于 Flutter 的本地电子书阅读器，仿华为阅读的沉浸式体验，通过视线控制翻页。阅读核心使用 [foliate-js](https://github.com/johnfactotum/foliate-js) 本地打包，书籍与阅读进度都保存在设备本地，无需联网。

## 功能

- **多格式本地书架**：导入 `.txt`、`.epub`、`.mobi`、`.azw`、`.azw3`、`.fb2`、`.fbz`、`.cbz` 漫画、`.pdf`，自动按最近阅读排序、长按删除；TXT 会自动识别 UTF-8 / UTF-16 / GBK / Big5 编码并分章生成目录。
- **原生 foliate-js 渲染**：EPUB 2/3、Kindle MOBI/AZW3、FB2、CBZ 漫画、PDF 与固定版式统一由 foliate-js 排版，本地 HTTP 服务提供 ES Module 与 PDF.js worker，支持目录、阅读进度恢复、纸张主题、字号/行距/段距/缩进与翻页/滚动切换。
- **上下 / 左右自选视线翻页**：
  - 上下方向：低头→抬头（文字书默认）、抬头→低头；
  - 左右方向：看左→看右（左→右漫画）、看右→看左（日漫右→左）；
  - 每本书可单独记住方向，并同步调整点击左右边缘与方向键对应的翻页方向。
- **眼动引擎**：iOS 真机使用 ARKit 原深感摄像头同时采集垂直与水平视线、眨眼保护与姿势慢速自适应；桌面端提供模拟滑块与校准调试条；手感参数（停留时长、触发线、冷却时间、震动与自适应）可持久化。

## 使用

```bash
flutter pub get
flutter run
```

Windows 调试需要安装 [NuGet](https://www.nuget.org/downloads) 并加入 PATH（`flutter_inappwebview_windows` 依赖它下载 WebView2 组件）；iOS 真机需授权前置摄像头。

- 点击右上角「导入书籍」选择本地文件或漫画包。
- 阅读时轻点屏幕中间 50% 呼出/收起工具栏；点击左右 25% 区域翻页（方向随阅读顺序自动适配）；桌面端支持方向键 / 空格翻页。
- 工具栏中「↔」按钮可为当前书籍切换视线翻页方向，「tune」按钮调整眼动手感与校准基准。
