# ClarNToon

基于 **lilToon** 的 VRChat 角色卡通渲染扩展着色器（Unity 2022.3 · Built-in RP）。  
不给模型挂假光源、不改原版 lilToon 文件，纯靠地图自己的真实光照，把角色的**肤色润泽感、软阴影层次和多光源表现**拉到位。

> **下载安装包（推荐）**：[ClarNToon-v1.0.0.unitypackage](https://github.com/Clarkekyyy-X/ClarNToon/releases/download/v1.0.0/ClarNToon-v1.0.0.unitypackage)（[Release 页面](https://github.com/Clarkekyyy-X/ClarNToon/releases/tag/v1.0.0)）  
> **给 AI Agent / 自动化助手看**：请直接阅读 [docs/AGENT_GUIDE.md](docs/AGENT_GUIDE.md)（含完整 Shader/属性索引、C# API 与迁移契约）。  
> **更多资料**：[包内操作手册](Assets/ClarNToon/README.md) · [技术架构](docs/ARCHITECTURE.md) · [实测记录](docs/VERIFICATION.md) · [更新日志](CHANGELOG.md) · [第三方声明](THIRD_PARTY_NOTICES.md) · [English](#english)

---

## 这套着色器实际能给你带来什么效果？

在 VRChat 里跑图、拍照，用原版基础卡通材质最常遇到四件事：**进冷光/逆光图脸发灰发惨白、地图投影锯齿生硬、暗房里多盏点光糊成一片、纯黑房要么全黑看不清要么自己像电灯泡一样发光**。ClarNToon 就是冲着解决这几个问题做的：

- **脸部与肌肤「瓷润感」（Linear Porcelain Skin）**  
  专门给日系白皙二次元肤色打磨过：在冷光图、背光教室或阴影交界处，脸颊和脖颈会透出自然的桃粉暖润感，不再像蒙了一层冷灰泥；同时守住线性亮度不偷偷提亮成「塑料反光脸」，也会避开纯白眼白、白发和蓝白衣服，不把衣服头发染黄。
- **不挂假灯的 PCSS 级软阴影（Adaptive Penumbra）**  
  不需要像部分假光方案那样在角色身上绑黑光灯或跟随点光——只采样地图本身的真实阴影，并按 **布料 / 脸部 / 头发** 区分柔边宽度：脸上的阴影柔和干净不长锯齿，头发和衣褶依然保留利落层次。
- **更稳的近距离接触自阴影（Stable SSCS）**  
  给刘海、下颌、衣领和手指补出细腻的微距接触阴影；进了镜子、换了相机角度或遇到多盏灯竞争时会自动降权淡出，不容易在脸上闪黑斑或留鬼影。
- **多光源层次 & 全世界光照兼容**  
  原版材质经常因为 `_VertexLightStrength` 默认是 0，导致进酒吧/霓虹/夜景图时四盏非重要点光源完全没反应。ClarNToon 支持逐像素重算这四盏点光，并提供了无损下限开关（`_ClarVertexLightFloor`）兜底；同时统一整合 **Unity SH / LPPV、VRC Light Volumes、ClarGI、LTCGI** 屏幕面光，多盏彩灯叠在一起也不会一下把高光炸穿。
- **纯黑房不瞎发光、逆光不死灰**  
  开启室内逆光恢复时，只会在「既有太阳/主光又有环境光」的背光暗面把脸轻轻救回来；进了真正零光源的纯黑房（关闭自发光与最低亮度时）输出严格为 `0`，尊重地图的 `_UdonForceSceneLighting` 强制光照设定。
- **一整套日系细节 + 自带工作台**  
  还整合了彩色动态描边、Kajiya-Kay 天使环发丝高光（自带 UV7 球形法线烘焙）、丝袜/织物光泽、防过曝 GT 护色、7 类部位自动识别、4 套风格预设、4 档氛围切换，以及上传前自动体检。

> 11 项高阶特性出厂默认全部为 `0`（零负担按需打开），不新增 shader 变体关键字，也不占新的贴图槽。

---

## 三步上手

1. **装好前置并导入**  
   Unity `2022.3.22f1`（Built-in RP，建议 Linear 色彩空间）里先装好 [lilToon >= 2.4.1](https://github.com/lilxyzw/lilToon)，再双击导入 [ClarNToon-v1.0.0.unitypackage](https://github.com/Clarkekyyy-X/ClarNToon/releases/download/v1.0.0/ClarNToon-v1.0.0.unitypackage)。  
   （从源码安装时，把 `Assets/ClarNToon` 和同级 `ClarNToon.meta` 一起放进工程的 `Assets/` 即可。）
2. **一键无损转换角色**  
   在 Hierarchy 选中角色根节点，点顶部菜单 **ClarNToon → 一键转换选中角色**。  
   - 原材质完全不动，会自动克隆到 `Assets/ClarNToon_Materials/<角色名>/`；
   - 支持原生 `lilToon` 材质转换，也支持**旧版 `NaToon` 材质无损迁移**（迁移时先保留旧着色器，工具会自动把 `_Na*` 参数、贴图与缩放偏移一一搬到 `_Clar*`）；
   - 想反悔随时可以 Unity Undo，或者点 **还原选中角色的原材质** 切回源材质槽。
3. **打开工作台调参 & 跑上传体检**  
   点 **ClarNToon → ClarNToon** 打开一站式面板：确认一下各材质的部位（脸 / 皮肤 / 头发 / 衣服 / 金属 / 眼睛 / 特效），按喜好选风格和光照氛围，最后展开「上传体检」把常见暗坑（比如顶点灯双零失效、非皮肤误开瓷肌、半影部位错配、暗室过亮风险）一键修干净就能上传了。

*(注：换装动画切换材质会自动重映射副本；如果你有自定义动画曲线直接 K 帧驱动了旧的 `_Na*` 浮点属性名，记得把曲线属性名同步改成对应的 `_Clar*`。)*

---

## v1.0.0 优化与实测

相比早期原型重构，v1.0.0 把四盏顶点灯拆成片元级共享缓存（`ClarVertexLightCache`），大幅压低了 `VERTEXLIGHT_ON` 变体的编译体积和冷启动等待时间（实测环境：Windows · Unity 2022.3.22f1 · lilToon 2.4.1 · D3D11 · Linear · RTX 4060 Laptop）：

| ForwardBase 变体 | DXBC 可执行段 | 体积降幅 | Unity 冷预热耗时 | 耗时降幅 |
| :--- | ---: | ---: | ---: | ---: |
| `DIRECTIONAL VERTEXLIGHT_ON` | 200,652 → **177,648 B** | **-11.46%** | 139.35 s → **77.78 s** | **-44.19%** |
| `+ SHADOWS_SCREEN` | 231,508 → **205,356 B** | **-11.30%** | 155.12 s → **96.77 s** | **-37.62%** |

更多编译矩阵、54 项数值探针、2,300 项 Editor 断言与安装包校验摘要见 [docs/VERIFICATION.md](docs/VERIFICATION.md)。

---

## English

**ClarNToon** is a VRChat avatar toon-shading extension built on top of **lilToon** (Unity 2022.3 · Built-in RP). It never attaches fake lights to your avatar and never modifies stock lilToon files—everything is driven purely by real world lights, shadows, probes, and world GI.

- **What it looks like**:
  - **Linear Porcelain Skin**: Keeps fair anime skin rosy and luminous in cool daylight or backlit rooms without washing out to plastic or yellowing white sclera/hair/clothes; strictly `0` in pitch-black rooms.
  - **World-Light Adaptive Penumbra & Stable SSCS**: Softens real world cast shadows per material role (`Cloth` / `Face` / `Hair`) and adds mirror/camera-safe contact shadows.
  - **Multi-Light & World GI Ready**: Per-pixel reconstruction for Unity's 4 non-important vertex point lights (with an opt-in floor rescuing legacy `_VertexLightStrength = 0` materials), unified with Unity SH / LPPV, VRC Light Volumes, ClarGI, and LTCGI, while respecting `_UdonForceSceneLighting`.
  - **All-in-One Workbench**: Colored dynamic outline, Kajiya-Kay hair angel ring + UV7 normal baker, fabric/stocking sheen, GT highlight protection, role-aware presets, pre-upload health check, and non-destructive migration from both `lilToon` and legacy `NaToon`.
- **Quick Start**:
  1. Install [lilToon >= 2.4.1](https://github.com/lilxyzw/lilToon), then import [ClarNToon-v1.0.0.unitypackage](https://github.com/Clarkekyyy-X/ClarNToon/releases/download/v1.0.0/ClarNToon-v1.0.0.unitypackage).
  2. Select your avatar root and run **ClarNToon → 一键转换选中角色**.
  3. Open **ClarNToon → ClarNToon** to verify roles, tweak styles, and run the pre-upload health check.
- **For AI Agents**: See [docs/AGENT_GUIDE.md](docs/AGENT_GUIDE.md).

---

## 开源协议 / License

本项目所有原创与修改代码以最宽容的 **[The Unlicense](LICENSE)** 发布至公有领域——你可以任意商用、闭源、魔改或再分发，无需署名，也不附加额外限制。  
内嵌的第三方头文件（`VRC Light Volumes` 与 `LTCGI`）保留其各自原始许可（MIT / BSD-3），详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
