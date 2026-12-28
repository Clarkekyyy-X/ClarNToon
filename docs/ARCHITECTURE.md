# ClarNToon 1.0.0 架构与验证

## 资产边界

`Assets/ClarNToon` 是可导出的包目录。包外的 `tools` 存放测试，验证脚本只复制到临时工程的独立 Editor 目录。运行时依赖 lilToon 的自定义容器导入器。包内有十个材质入口和三个 `Hidden/cntpass_*` 通道着色器。入口覆盖不透明、镂空、透明、单次透明、双次透明及各自的描边版本。三份独立的 WorldGI Shader 位于 `WorldGI/Shaders`。

`lilCustomShaderProperties.lilblock` 声明 183 个扩展属性，其中包括原有的三个贴图槽。`custom.hlsl` 声明材质常量和纹理。`lilCustomShaderInsert.lilblock` 按依赖顺序引入模块，最后由 `custom_insert.hlsl` 将计算接至 lilToon 的片元阶段。高阶设置使用材质参数，未增加 `shader_feature` 或 `multi_compile`。

## 光照数据流

1. **四灯解包**　BRP 顶点阶段将当前变体的灯可用性传给片元。ForwardBase 使用 `clarBuildVertexLights` 按四个分量计算相对位置、距离平方和衰减。每个 `ClarVertexLightCache` 同时保存单位方向、原始衰减、非负颜色、艺术调节后的衰减和有效增益。接触影保留原始衰减，发丝、织物和多光源着色复用同一份输入。描边有自己的片元调用。ForwardAdd 只处理当前附加灯。
2. **光源与接收面**　当多灯和逐像素选项同时开启时，`_ClarVertexLightFloor` 可以提高原生顶点灯的有效增益。原材质的 `_VertexLightStrength` 保持不变。没有可用变体时缓存归零。法线、观察向量、屏幕边缘光的中心深度和像素覆盖范围在相应灯循环外准备。`ClarLocalCurve` 缓存材质相关的柔度与次表面散射参数。每灯用同一向量计算中性和 RGB 漫反射。写入四灯缓存时展开固定索引，读取时保留循环，避免 FXC 复制大段片元计算。
3. **环境光**　`clar_realtime_gi.hlsl` 缓存实时探针和烘焙探针的 L0、L1。统一模式优先使用有效的常规 VRC Light Volumes，再按 ClarGI 的局部权重混合。有效的全黑体积会被保留。静态光照贴图接收面避免重复注入烘焙环境光。体积点光通过内嵌库的贡献函数一次累积漫反射和可选镜面项。LTCGI 使用世界提供的面光数据。
4. **阴影**　自适应半影根据已有阴影、深度、法线与像素覆盖范围调节滤波。布料、脸部/皮肤、头发的半径与深度跨度倍率分别为 (1, 1)、(1.16, 1.18)、(0.72, 0.62)。稳定接触影按候选光强与次强光的差值降低交接时的对比度。镜面模式、无效深度与越过当前眼视口的样本会被拒绝。屏幕外遮挡无法从相机深度恢复。
5. **亮度边界**　线性瓷肌仅用于 Linear 路径。逆光恢复取决于有效方向光、环境能量与亮度缺口。`_UdonForceSceneLighting` 生效时，扩展光照下限返回零。主光为零、`_AsUnlit` 与 `_LightMinLimit` 也为零时，BRP 非光照贴图 ForwardBase 在输出前将三个通道绝对值均低于 2⁻²⁴ 的残差归零。该阈值也会清除同范围的真实微弱信号。正常自发光、反射和雾仍可产生非零颜色，黑房测试关闭这些输入。

世界侧通过 `_UdonClarGI_*` 传入球谐系数或 4×1 纹理。UdonSharp 管理器位于独立的条件编译脚本中。第三方头文件与许可保持原始字节，集成层负责验证外部输入。

## 材质迁移与撤回

转换按来源材质去重。常规 lilToon 保留原生属性、混合和渲染队列，默认关闭扩展效果。旧版保留源 Shader 时可读取类型并映射字段。工具在新副本的 `m_SavedProperties` 中更名浮点、整数、颜色/向量和纹理条目，避免 Linear 项目重复转换 sRGB 数值。未存储的字段使用类型匹配的材质 API 读取。贴图对象、缩放和偏移一起迁移。角色部位标签单独映射。

Renderer 分配支持 Unity Undo/Redo。原材质恢复依据完整的资产 GUID 与本地文件 ID，重名文件不会被直接覆盖。换装动画在副本上重映射，覆盖只在动画中出现的来源材质。控制器与材质槽分配可一起撤回。还原菜单只恢复材质槽，直接使用旧属性路径的浮点曲线仍需人工复核。

## 基准与误差

实测使用 Windows、Unity 2022.3.22f1、lilToon 2.4.1、Built-in Forward、Linear 和 GeForce RTX 4060 Laptop GPU。对照组是原始 6.0.0 源码。每个版本清空隔离工程的 Library 后启动一次 Editor，关闭异步编译，同步调用 `ShaderVariantCollection.WarmUp()`。每次预热仅包含一个变体，清空集合后在同一进程中预热第二个变体。两版都通过编译器工作日志核对 D3D11 顶点与片元编译。每组只有一次墙钟采样，包含引擎和驱动开销。第三行另计含 `LIGHTPROBE_SH` 的首次实际绘制与回读。

| 测试 | 6.0.0 | 1.0.0 | 降幅 |
| --- | ---: | ---: | ---: |
| DIRECTIONAL VERTEXLIGHT_ON | 139.3538 s | 77.7788 s | 44.19% |
| 另启 SHADOWS_SCREEN | 155.1184 s | 96.7655 s | 37.62% |
| 首次绘制，含 LIGHTPROBE_SH | 128.9754 s | 88.9783 s | 31.01% |

离线测量使用 `d3dcompiler_47.dll` 与 `ps_5_0 /WX`。测试加载实际属性、头文件和片元钩子，以最小 BRP 接口提供外部符号。DXBC 大小只统计 SHDR/SHEX 指令段，排除反射、调试与容器数据。40 个编译组合涵盖光照贴图、阴影、立体模式、Gamma、ForwardAdd、裁剪路径和世界光照接口。54 个数值探针通过 FXC 常量折叠检查实际函数。

沿用历史对照条件时，片元显式启用 `VERTEXLIGHT_ON`，两版都将可选的 VRC Light Volumes 与 LTCGI 全局开关设为关闭。普通四灯从 200,652 B 降至 177,648 B，带屏幕阴影从 231,508 B 降至 205,356 B。实际 Unity 编译记录中，顶点阶段接收这个关键字，片元使用插值标志。另两组 `WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG` 对照保留世界开关和插值标志的运行时分支，数值列在[验证记录](VERIFICATION.md)。离线测试宏不会进入发布包。

渲染对照采用 96×96 ARGBFloat、球体、一个方向光与四个 ForceVertex 点光源，原生顶点灯强度为零，扩展下限为 0.7。两个有光帧各比较 27,648 个 RGB 分量。四灯帧的最大绝对误差在 2.62261×10⁻⁶ 以内，单方向光帧在 2.65241×10⁻⁶ 以内。重排浮点计算会带来末位差异。旧版零光帧的峰值约为 1.27578×10⁻⁸。新版测试共回读 16 帧，其中八组预期全黑的回读均为零，包含高阶全开、场景强制光照、顶点增益双零和全黑探针纹理等条件。

验证工程同时加载新旧版本。2,300 条 Editor 断言覆盖 10 种旧版材质的 1,830 次属性映射、10 种原生材质转换、共享槽、源文件保护、动画、风格与氛围、健康修复、关闭效果和撤回。另有 17 条渲染与帧对照断言。Unity 针对每个 Shader 的默认材质逐一同步检查活动 SubShader 的全部 Pass，核对支持状态与编译诊断。范围不包括所有关键字排列、头显双眼实测、真实 VRChat 世界、UdonSharp SDK 或其他渲染后端。

## 复测

使用 Windows 和 Python 3.10 或更高版本。脚本从环境变量读取本机路径。

| 变量 | 用途 |
| --- | --- |
| `CLAR_UNITY` | Unity 2022.3.22f1 可执行文件 |
| `CLAR_LILTOON` | lilToon 2.4.1 包目录，包含 package.json |
| `CLAR_INCLUDES` | lilToon 2.4.1 包的 `Shader/Includes` 目录，缺省从工作区的 `_refs_liltoon/Includes` 读取 |
| `CLAR_SEED` | 原始 6.0.0 包目录。Unity 测试及重新编译四项离线对照需要该副本 |
| `CLAR_OLD` | 可选的历史 GUID 基线包目录。默认核对 `tools/reference.json` 中的历史 GUID 摘要 |

```powershell
New-Item -ItemType Directory -Force work | Out-Null
python tools/verify_clarntoon_static.py
python -u tools/clarntoon_dx11_smoke.py | Tee-Object -FilePath work/dx-v1.log
python tools/run_unity.py before
python tools/run_unity.py after
python tools/run_unity.py verify
python tools/verify_package.py
python tools/run_unity.py install
python tools/record_verification.py work/dx-v1.log
python tools/run_unity.py clean
```

按顺序运行各阶段，检查每条命令的退出状态。脚本在系统临时目录的 `ClarNToon_BuildVerify` 中复制依赖并用相对 `file:` 引用本地副本。临时项目不应同时在其他 Editor 中打开。每次冷测会清空该项目的缓存。验证通过后，Unity 递归导出 `Assets/ClarNToon` 到 `dist`。审计工具在内存中检查路径、GUID、源码与元数据字节。`install` 移除隔离工程的测试资产与两版源码，导入原生包并重启，检查两个程序集、16 个 Shader 和逐文件一致性。生成测量记录后运行最后一条命令，脚本会核对目录、项目标记、Editor 锁和导出包摘要，再删除临时项目。
