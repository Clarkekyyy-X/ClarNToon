# ClarNToon — AI Agent Technical Guide

> This document is written specifically for AI coding / VRChat avatar-modding agents inspecting, migrating, configuring, or verifying projects that use **ClarNToon v1.0.0**.
> Human-facing overview: [../README.md](../README.md) · Architecture & benchmarks: [ARCHITECTURE.md](ARCHITECTURE.md) · Verification log: [VERIFICATION.md](VERIFICATION.md)

---

## 1. Package Identity & Layout

- **Package Name**: `com.clarntoon.shader` (`1.0.0`)
- **Target Environment**: Unity `2022.3.22f1`, Built-in Render Pipeline (BRP), Linear color space, D3D11
- **Required Prerequisite**: `jp.lilxyzw.liltoon >= 2.4.1` (ClarNToon never modifies stock lilToon files)
- **Standard UnityPackage Root**: `Assets/ClarNToon/`
  - `Assets/ClarNToon/Shader/`: 13 `.lilcontainer` shaders, 15 `clar_*.hlsl` modules, `custom.hlsl`, `custom_insert.hlsl`, `lilCustomShaderProperties.lilblock`, `lilCustomShaderInsert.lilblock`, `lilCustomShaderDatas.lilblock`, `ClarHairShadowPass.lilblock`, `ClarHairShadowUsePass.lilblock`, plus embedded third-party headers under `Shader/VRC Light Volumes/` (MIT) and `Shader/LTCGI/` (MIT + BSD-3)
  - `Assets/ClarNToon/Editor/`: 10 C# scripts + `ClarNToon.Editor.asmdef` (namespace `lilToon`)
  - `Assets/ClarNToon/WorldGI/`: Optional world-side GI probe scripts + `ClarNToon.WorldGI.asmdef` + 3 world shaders + optional `ClarGIWorldManager_Udon.cs`
- **Coexistence Guarantee**: All 79 GUIDs, all 16 shader names, all `_Clar*` properties, and all C# types (`ClarNToon*` / `ClarGI*`) are 100% disjoint from legacy `NaToon`. Both packages can temporarily coexist during migration with zero symbol or GUID collisions.

---

## 2. Shader Inventory (13 Avatar + 3 WorldGI)

### Avatar Material Entry Shaders (10)
- `ClarNToon` (`cnts_opaque.lilcontainer` / `cnts.lilcontainer`)
- `Hidden/ClarNToon/OpaqueOutline`
- `Hidden/ClarNToon/Cutout`
- `Hidden/ClarNToon/CutoutOutline`
- `Hidden/ClarNToon/Transparent`
- `Hidden/ClarNToon/TransparentOutline`
- `Hidden/ClarNToon/OnePassTransparent`
- `Hidden/ClarNToon/OnePassTransparentOutline`
- `Hidden/ClarNToon/TwoPassTransparent`
- `Hidden/ClarNToon/TwoPassTransparentOutline`

### Internal Pass Containers (3)
- `Hidden/cntpass_opaque`, `Hidden/cntpass_cutout`, `Hidden/cntpass_transparent`

### WorldGI Shaders (3)
- `ClarGI_ProbeToSH.shader`, `ClarGI_ProbeToSH_CRT.shader`, `ClarGI_WorldSurface.shader`

---

## 3. Shader Contract & Key `_Clar*` Properties

- **Total custom properties**: `183` (in `lilCustomShaderProperties.lilblock`, mirrored in `custom.hlsl` `LIL_CUSTOM_PROPERTIES` / `LIL_CUSTOM_TEXTURES`)
- **Added keywords**: `0` (`shader_feature` / `multi_compile` delta = `0`)
- **Added texture slots**: `0` beyond the 3 existing slots
- **Hard invariants**:
  1. **Zero attached fake lights**: All lighting is driven solely by Unity scene lights, shadows, SH/LPPV, VRC Light Volumes, ClarGI, and LTCGI.
  2. **All 11 v1.0 advanced opt-ins default to `0`**:
     - Porcelain Skin (Linear only): `_ClarUsePorcelainSkin` (`Int=0`), `_ClarSkinMoisture` (`0..1`), `_ClarSkinTransmission` (`0..1`), `_ClarSkinVelvet` (`0..1`), `_ClarSkinNormalSmooth` (`0..1`)
     - World-Light Adaptive Penumbra & Stable SSCS: `_ClarAdaptivePenumbra` (`Int=0`), `_ClarPenumbraProfile` (`Enum: Cloth=0, Face=1, Hair=2`), `_ClarSSCSStable` (`Int=0`)
     - Unified World / Multi-Light & Backlit Recovery: `_ClarUnifiedLighting` (`Int=0`), `_ClarVertexLightFloor` (`0..1`), `_ClarBacklitRecovery` (`0..1`)
  3. **Pitch-black safety**: When directional/local lights = `0`, ambient/probes = `0`, `_LightMinLimit = 0`, `_AsUnlit = 0`, and emissions are off, BRP non-lightmapped ForwardBase outputs strict `0.0`.
  4. **World override compliance**: When `_UdonForceSceneLighting` is active, custom minimum-light floors yield `0`.

### Role-Safe Recommended Baselines (when enabling v1.0 features programmatically)
| Role (`ClarNToonMaterialRole`) | `_ClarUsePorcelainSkin` | `_ClarPenumbraProfile` | Notes |
| :--- | :---: | :---: | :--- |
| `Face` / `Skin` | `1` | `1` (`Face`) | Balanced defaults: `Moisture=0.62`, `Transmission=0.42`, `Velvet=0.28`, `NormalSmooth=0.38` |
| `Hair` | `0` | `2` (`Hair`) | Tighter penumbra radius (`0.72x`) for crisp strands |
| `Cloth` / `MetalHard` | `0` | `0` (`Cloth`) | Never enable Porcelain Skin on cloth/metal |
| `Eye` / `Effect` | `0` | `0` (`Cloth`) | Keep eye highlights protected; never enable Porcelain Skin on eyes |

---

## 4. C# Editor API Entry Points (`namespace lilToon`)

| Class | Key Public Methods / Responsibilities |
| :--- | :--- |
| `ClarNToonInspector` | Custom `lilToonInspector` binding all 183 `_Clar*` properties with multi-material editing and Undo |
| `ClarNToonAvatarTool` | Non-destructive avatar conversion from `lilToon` and legacy `NaToon` (`_Na* -> _Clar*`), material slot restoration, UV7 hair normal baking, animation swap remapping |
| `ClarNToonStylePresets` | `DetectRole(Material)`, `ApplyStylePreset(...)`, `ApplyLightingAtmosphere(...)`, `ApplyV6CoreEnhancements(...)`, `DisableAllClarNToonFeatures(...)` (zeros all 36 reset fields) |
| `ClarNToonAvatarHealthCheck` | `RunAvatarHealthCheck(GameObject, List<Material>, List<Material>, List<Material>)` & `ApplyAllAutoFixes(...)` — checks `SilentVertexLightMats`, `NonSkinPorcelainMats`, `PenumbraMismatchMats`, `DarkGlowRiskMats`, stencil hair shadow setup, UV7 collisions, reverting swap clips |
| `ClarNToonAcceptanceWindow` | Unity menu `ClarNToon / ClarNToon` — unified avatar-wide workbench GUI |

---

## 5. Migration Checklist (Legacy `NaToon` → `ClarNToon`)

When migrating an existing VRChat avatar from legacy `NaToon` to `ClarNToon`, agents MUST check all 4 layers:
1. **Keep legacy `NaToon` installed until material migration completes**, so Unity can read serialized `_Na*` property types cleanly.
2. **Material shader & property migration**: Map all 10 `NaToon` / `Hidden/NaToon/*` shaders 1:1 to `ClarNToon` / `Hidden/ClarNToon/*` and rename every `_Na*` saved float/int/color/vector/texEnv property to `_Clar*` (preserving HDR color values and texture scale/offset without sRGB double-conversion).
3. **AnimationClip float curves (CRITICAL!)**: Any `.anim` clip inside FX / Gesture / Lighting-wheel controllers that animates `material._Na*` properties (e.g., `material._NaAdaptiveShadowFill`, `material._NaDarkShadowLift`, `material._NaBakedProbeBounce`, `material._NaCastShadowRecv`, `material._NaWorldLightMatch`, `material._NaAddLightLimit`) MUST have its curve `propertyName` remapped to `material._Clar*`! Otherwise in-game radial lighting sliders will silently stop working.
4. **Post-migration audit**: Verify `0` remaining references to `NaToon` / `com.natoon.shader` across all scene, prefab, material, and animation assets before uninstalling `com.natoon.shader`; run `ClarNToonAvatarHealthCheck.RunAvatarHealthCheck(...)` and confirm `0` Console errors and `0` missing/pink shaders.

---

## 6. Local Verification Commands (Repo Dev Only)

```powershell
python tools/verify_clarntoon_static.py
python tools/clarntoon_dx11_smoke.py
```

For full isolated Unity 2022.3.22f1 compilation, assertion, benchmark, and `.unitypackage` export procedures, see [ARCHITECTURE.md](ARCHITECTURE.md#复测).
