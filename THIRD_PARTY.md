# Third-party notices · 第三方声明

Third-party material keeps its own terms under section 7 of the [PushPlay license](LICENSE.md).

根据 [PushPlay 使用许可](LICENSE.md)第 7 条，第三方内容沿用各自的许可。

## three.js r169 · MIT

Parts of `Light.metal` and `Surface.metal` adapt three.js shader logic, including CubeUV environment sampling, physical lighting, neutral tone mapping and normal mapping. The walking paths in `ActWalk.swift` and the cords in `Festival.swift` follow the prototype’s three.js Catmull–Rom curves. The project used three.js to prefilter two studio lighting maps in `Data/decals.bin`. The native app uses Metal and ships without the three.js JavaScript library.

`Light.metal` 和 `Surface.metal` 的部分逻辑改写自 three.js 着色器，包括 CubeUV 环境采样、物理光照、中性色调映射和法线贴图。`ActWalk.swift` 里的行走路线和 `Festival.swift` 里的绳结沿用原型中 three.js 的 Catmull–Rom 曲线。`Data/decals.bin` 中的两套棚光环境贴图用 three.js 预先过滤。原生程序用 Metal 渲染，未打包 three.js 的 JavaScript 库。

```text
The MIT License

Copyright © 2010-2024 three.js authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## macOS

The app uses Apple’s system frameworks and Swift modules, including AppKit, Foundation, Core Foundation, ColorSync, Carbon (HIToolbox), Metal, QuartzCore, Core Graphics, Core Text, Image I/O, Core Audio, Accelerate, Security, Network, Service Management, Synchronization and simd. It listens for library changes using the iTunesLibrary notification `ITLibraryDidChange`. Music control uses AppleScript and JavaScript for Automation via `osascript`. Offline tests use JavaScriptCore with simulated Music responses.

macOS supplies the menu bar symbol (`recordingtape`) and fonts at runtime. Labels and decorations request Helvetica Neue, PingFang SC and Songti SC. Some lettering was baked into textures using DIN Condensed, Menlo, Helvetica Neue and PingFang SC. No font files are bundled.

应用调用 macOS 的系统框架和 Swift 模块，监听 iTunesLibrary 的资料库变更通知，通过 AppleScript 和 JavaScript for Automation 控制「音乐」。菜单栏磁带符号和运行时字体由系统提供。车身、磁带等贴图中有已绘制的文字，应用不附带字体文件。

Apple Music is a trademark of Apple Inc. PushPlay is neither affiliated with nor endorsed by Apple.

## Production tools · 制作工具

Blender, Python, NumPy, Pillow, Node.js, Chrome and Xcode’s TextureConverter were used to prepare meshes, textures and lighting. The app icon was created in Midjourney and cropped and masked with AppKit and SwiftUI. The preview was encoded with FFmpeg and libx264 and checked with ffprobe. These tools are separate from the distributed app. The build scripts use Xcode Command Line Tools and the Python standard library.

模型、贴图和灯光数据已预先制作。图标用 Midjourney 生成，再用 AppKit 和 SwiftUI 裁切并加圆角。预览视频用 FFmpeg 和 libx264 编码，使用 ffprobe 检查。制作工具不随应用分发。编译现有源码只需 Xcode 命令行工具及其自带的 Python 标准库。
