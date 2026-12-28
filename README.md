# ClarNToon

**面向 VRChat 角色的 lilToon 扩展 · A lilToon extension for VRChat avatars**

[中文手册](Assets/ClarNToon/README.md) · [English](#english) · [架构与复测](docs/ARCHITECTURE.md) · [实测数据](docs/VERIFICATION.md) · [更新记录](CHANGELOG.md) · [第三方声明](THIRD_PARTY_NOTICES.md)

## 中文

ClarNToon 1.0.0 使用 Unity 内置渲染管线中的场景光、阴影、光照探针和世界提供的 GI。角色无需绑定额外灯光。可按部位选择线性瓷肌、脸部与头发半影、接触阴影、各向异性发丝高光和织物光泽。11 项高阶参数初始值均为零。

### 安装与转换

1. 在 Unity 2022.3 的内置管线项目中先安装 [lilToon](https://github.com/lilxyzw/lilToon) 2.4.1。包声明接受更高版本，本次验证使用 2.4.1。
2. 导入 `ClarNToon-v1.0.0.unitypackage`。从源码安装时，将 `Assets/ClarNToon` 和同级 `ClarNToon.meta` 一起复制到项目的 `Assets` 下。
3. 选择角色根节点，执行 **ClarNToon → 一键转换选中角色**。常规 lilToon 材质会保留原始设置。旧版 NaToon 迁移需保留旧 Shader，工具会将已保存的 `_Na*` 值迁移到 `_Clar*`。副本位于 `Assets/ClarNToon_Materials/<AvatarName>/`。
4. 在 **ClarNToon → ClarNToon** 确认部位、风格与光照氛围，执行上传前体检。撤回整次操作可用 Unity Undo。也可以通过 **还原选中角色的原材质** 恢复来源材质槽。

Fur、Lite、Gem 等特殊 Shader 会保留原样。材质切换动画可复制后重映射。直接控制旧字段的动画曲线需要另行检查。详见[包内手册](Assets/ClarNToon/README.md)。

### 四灯路径实测

同机对照原始 6.0.0 源码与 1.0.0。两项均使用 `DIRECTIONAL VERTEXLIGHT_ON`，第二项另开 `SHADOWS_SCREEN`。

| ForwardBase | DXBC 可执行段 | 体积降幅 | Unity 冷预热 | 耗时降幅 |
| --- | ---: | ---: | ---: | ---: |
| 标准 | 200,652 → 177,648 B | 11.46% | 139.3538 → 77.7788 s | 44.19% |
| 屏幕阴影 | 231,508 → 205,356 B | 11.30% | 155.1184 → 96.7655 s | 37.62% |

DXBC 取自离线 FXC 片元测试。Unity 为每版重建一次 Library，依次同步预热这两个变体，各计时一次。结果包含引擎开销，不能据此推算帧率。实测环境为 Unity 2022.3.22f1、Windows D3D11、Linear、GeForce RTX 4060 Laptop GPU。两组受光画面的 RGB 最大绝对差为 2.66×10⁻⁶ 以内，八组预期全黑的画面均回读为零。详见[实测数据](docs/VERIFICATION.md)和[复测方法](docs/ARCHITECTURE.md)。

## English

ClarNToon 1.0.0 shades avatars with scene lights, shadows, probes and supported world GI on Unity’s Built-in Render Pipeline. It requires no lights attached to the avatar. Eleven advanced settings start at zero. The material workbench includes seven material roles, four styles, four lighting moods and a pre-upload health check.

Install lilToon 2.4.1 first, then import the Unity package. For a source install, copy both the package folder and its sibling `ClarNToon.meta` into `Assets`. Select the avatar root and run **ClarNToon → 一键转换选中角色**. Keep legacy shaders installed during migration. The tool clones supported materials, reuses shared slots and preserves the original assets. Unity Undo reverses the assignment. **还原选中角色的原材质** restores source material slots while keeping generated assets. Review animated property names separately.

The table above compares executable pixel shader bytes and synchronous Unity warm-up times against the 6.0.0 source baseline. The second row includes screen-space shadows. Each timing is a single local sample taken after rebuilding the project cache for each version. The [test record](docs/VERIFICATION.md) includes the package checksum, per-pass counts, float readbacks and DX11 matrix. See [architecture and verification](docs/ARCHITECTURE.md) for the test conditions.

## License

Original contributions use [The Unlicense](LICENSE). Embedded components retain their own licenses. See [third-party notices](THIRD_PARTY_NOTICES.md).
