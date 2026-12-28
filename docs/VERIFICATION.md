# ClarNToon 1.0.0 验证记录

Unity 原生包 `ClarNToon-v1.0.0.unitypackage` 共 262,501 字节，含 307 个归档条目。

SHA-256 `596c055c28489800e16375419138d076c327bbb96f58880e1f6a87d84fdea242`

共通过 2,317 条断言，其中 Editor 2,300 条，渲染与帧对照 17 条。覆盖 10 种原生材质、1,830 次旧版属性迁移比对与 36 个归零字段。

13 个容器 Shader 和 3 个 WorldGI Shader 共检查 101 个 Pass，支持状态全部为真。C# 和 Shader 编译错误与警告均为零。移除两套源码并重建 Library 后，Unity 原生导入成功。重启后两个程序集与 16 个 Shader 均可加载，文件与元数据逐字节一致。

## 静态检查与包审计

```text
PASS lilToon 2.4.1 importer and 35 reference headers
PASS GUID 79 unique, 77 previous, overlap 0, vendor 10
PASS 307 tar entries, 79 GUIDs, 70 files, 9 folders
PASS 13 containers, 19 HLSL, 14 C#, 0 foreign paths
PASS 70 source files and 79 metadata files byte-identical
PASS 183 properties, 3 texture slots, 11 zero defaults, 13 containers, 16 includes
PASS 56 sources, 166 functions, 216 math operands, keyword delta 0
PASS 183 Inspector bindings, 36 reset fields, typed migration and restore
PASS manifest, license, notices, documentation, local-path scan
```

## Unity 冷缓存对照

两次启动各自创建 Library。按表中顺序同步预热及绘制，单位为秒。详见[测试边界](ARCHITECTURE.md)。

| ForwardBase | 6.0.0 | 1.0.0 | 耗时降幅 |
| --- | ---: | ---: | ---: |
| 四灯 | 139.3538 | 77.7788 | 44.19% |
| 四灯加屏幕阴影 | 155.1184 | 96.7655 | 37.62% |
| 首次绘制与回读 | 128.9754 | 88.9783 | 31.01% |

## GPU 浮点回读

每帧按 96 × 96 的 RGB 共 27,648 个分量统计绝对值。表中“—”表示该项没有旧版对照。

| 场景 | 旧版峰值 | 新版峰值 | 最大绝对差 | 均方根误差 |
| --- | ---: | ---: | ---: | ---: |
| 方向光与四灯 | 0.361843228 | 0.361843228 | 2.62260437e-06 | 2.32099529e-08 |
| 仅方向光 | 0.149177313 | 0.149177343 | 2.65240669e-06 | 2.22415674e-08 |
| 黑房 | 1.27578463e-08 | 0 | 1.27578463e-08 | 3.58814428e-09 |
| 黑房与高阶选项 | — | 0 | — | — |
| 镜面边缘光 | — | 0 | — | — |
| 强制场景光照 | — | 0 | — | — |
| 黑房与扩展材质叠加 | — | 0 | — | — |
| 仅四灯 | — | 0.181886598 | — | — |
| 双零增益 | — | 0 | — | — |
| ClarGI 向量 | — | 0.24681285 | — | — |
| 探针权重为零 | — | 0 | — | — |
| ClarGI 纹理 | — | 0.274288207 | — | — |
| 全黑探针纹理 | — | 0 | — | — |
| 正交深度 | — | 0.244539753 | — | — |
| 镜面与深度 | — | 0.244539753 | — | — |
| ForwardAdd 点光 | — | 0.731640279 | — | — |

## Unity Shader

统计活动 SubShader 中每个 Pass 的默认材质编译检查。共享的 UsePass 按每个入口分别计数。

| Shader | Pass 数 |
| --- | ---: |
| `ClarNToon` | 6 |
| `ClarNToon/World/ClarGI ProbeToSH (CustomRenderTexture)` | 1 |
| `ClarNToon/World/ClarGI World Surface (Capsule AO + Bounce)` | 5 |
| `Hidden/ClarNToon/ClarGI_ProbeToSH` | 1 |
| `Hidden/ClarNToon/Cutout` | 6 |
| `Hidden/ClarNToon/CutoutOutline` | 8 |
| `Hidden/ClarNToon/OnePassTransparent` | 5 |
| `Hidden/ClarNToon/OnePassTransparentOutline` | 6 |
| `Hidden/ClarNToon/OpaqueOutline` | 8 |
| `Hidden/ClarNToon/Transparent` | 6 |
| `Hidden/ClarNToon/TransparentOutline` | 8 |
| `Hidden/ClarNToon/TwoPassTransparent` | 7 |
| `Hidden/ClarNToon/TwoPassTransparentOutline` | 9 |
| `Hidden/cntpass_cutout` | 8 |
| `Hidden/cntpass_opaque` | 8 |
| `Hidden/cntpass_transparent` | 9 |

## DX11 离线矩阵

使用 `ps_5_0 /WX` 编译 40 组，另有 54 个常量折叠探针。表中为 SHDR/SHEX 段字节数。测试宏只供离线编译器使用。四项对照都从旧源码重编。

| LIL_RENDER | 测试条件 | 6.0.0 | 1.0.0 | 体积降幅 |
| ---: | --- | ---: | ---: | ---: |
| 0 | `DIRECTIONAL WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG` | 309,852 | 262,276 | 15.35% |
| 1 | `DIRECTIONAL INTERPOLATED_LIGHT_FLAG LIL_OUTLINE` | — | 29,368 | — |
| 2 | `DIRECTIONAL SHADOWS_SCREEN WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG` | — | 291,808 | — |
| 0 | `SHADOWS_SCREEN DIRECTIONAL` | — | 109,444 | — |
| 1 | `SHADOWS_SCREEN UNITY_STEREO_INSTANCING_ENABLED DIRECTIONAL` | — | 110,092 | — |
| 2 | `SHADOWS_SCREEN UNITY_SINGLE_PASS_STEREO DIRECTIONAL` | — | 112,428 | — |
| 2 | `SHADOWS_SCREEN SHADOWS_SHADOWMASK DIRECTIONAL UNITY_STEREO_INSTANCING_ENABLED` | — | 110,468 | — |
| 0 | `DIRECTIONAL` | — | 81,768 | — |
| 1 | `DIRECTIONAL STRIPPED` | — | 40,612 | — |
| 0 | `SHADOWS_SCREEN LIGHTMAP_ON LIGHTMAP_SHADOW_MIXING` | — | 62,104 | — |
| 1 | `SHADOWS_SCREEN LIGHTMAP_ON SHADOWS_SHADOWMASK` | — | 76,076 | — |
| 0 | `SHADOWS_SCREEN UNITY_COLORSPACE_GAMMA` | — | 103,248 | — |
| 0 | `SHADOWS_SCREEN LIL_OUTLINE` | — | 28,336 | — |
| 2 | `SPOT SHADOWS_DEPTH SHADOWS_NATIVE` | — | 77,764 | — |
| 1 | `SPOT SHADOWS_DEPTH SHADOWS_NATIVE FORWARD_Z` | — | 76,788 | — |
| 0 | `POINT SHADOWS_CUBE SHADOWS_CUBE_IN_DEPTH_TEX` | — | 73,208 | — |
| 2 | `POINT_COOKIE SHADOWS_CUBE SHADOWS_CUBE_IN_DEPTH_TEX` | — | 74,344 | — |
| 0 | `SPOT SHADOWS_DEPTH SHADOWS_NATIVE LIL_OUTLINE` | — | 16,244 | — |
| 0 | `DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON` | 231,508 | 205,356 | 11.30% |
| 2 | `DIRECTIONAL VERTEXLIGHT_ON UNITY_LIGHT_PROBE_PROXY_VOLUME UNITY_STEREO_INSTANCING_ENABLED` | — | 192,988 | — |
| 1 | `DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON LIL_OUTLINE` | — | 36,844 | — |
| 0 | `DIRECTIONAL VERTEXLIGHT_ON MULTI_LAMP` | — | 163,344 | — |
| 0 | `DIRECTIONAL SHADOWS_SCREEN UNITY_LIGHT_PROBE_PROXY_VOLUME BACKLIT` | — | 97,960 | — |
| 1 | `DIRECTIONAL BACKLIT FORCE_SCENE` | — | 62,916 | — |
| 0 | `POINT MULTI_LAMP` | — | 62,436 | — |
| 2 | `SPOT SHADOWS_DEPTH SHADOWS_NATIVE MULTI_LAMP` | — | 75,776 | — |
| 0 | `DIRECTIONAL LIL_PASS_FORWARDADD MULTI_LAMP` | — | 61,864 | — |
| 0 | `DIRECTIONAL UNITY_LIGHT_PROBE_PROXY_VOLUME WORLD_PROVIDERS` | — | 234,868 | — |
| 0 | `DIRECTIONAL VERTEXLIGHT_ON` | 200,652 | 177,648 | 11.46% |
| 1 | `DIRECTIONAL VERTEXLIGHT_ON SHADOWS_SCREEN UNITY_SINGLE_PASS_STEREO` | — | 209,440 | — |
| 2 | `DIRECTIONAL VERTEXLIGHT_ON SHADOWS_SCREEN UNITY_STEREO_INSTANCING_ENABLED` | — | 207,980 | — |
| 0 | `DIRECTIONAL VERTEXLIGHT_ON WORLD_PROVIDERS` | — | 262,208 | — |
| 0 | `DIRECTIONAL VERTEXLIGHT_ON UNITY_COLORSPACE_GAMMA` | — | 164,304 | — |
| 1 | `DIRECTIONAL VERTEXLIGHT_ON FORCE_SCENE` | — | 169,516 | — |
| 2 | `POINT_COOKIE SHADOWS_CUBE` | — | 74,212 | — |
| 0 | `DIRECTIONAL VERTEXLIGHT_ON STRIPPED` | — | 131,632 | — |
| 1 | `DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON UNITY_STEREO_MULTIVIEW_ENABLED` | — | 206,120 | — |
| 0 | `DIRECTIONAL SHADOWS_SCREEN WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG` | 340,680 | 289,468 | 15.03% |
| 0 | `DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON LIL_OUTLINE UNITY_SINGLE_PASS_STEREO` | — | 37,228 | — |
| 2 | `POINT SHADOWS_CUBE SHADOWS_CUBE_IN_DEPTH_TEX LIL_OUTLINE` | — | 16,224 | — |
