#if UNITY_EDITOR
using UnityEditor;
using UnityEngine;
using UnityEngine.Rendering;

namespace lilToon
{
    public class ClarNToonInspector : lilToonInspector
    {
        private const string ShaderNameRoot = "ClarNToon";

        private static bool s_FoldRamp = false;
        private static bool s_FoldOutline = false;
        private static bool s_FoldHairSpec = false;
        private static bool s_FoldGGX = false;
        private static bool s_FoldGI = true;
        private static bool s_FoldSSRim = false;
        private static bool s_FoldShadow = false;
        private static bool s_FoldHairShadow = false;
        private static bool s_FoldStockings = false;
        private static bool s_FoldMetalMatCap = false;
        private static bool s_FoldGTTonemap = false;

        private static Texture2D s_InspectorRampPreviewTex;

        static ClarNToonInspector()
        {
            AssemblyReloadEvents.beforeAssemblyReload += CleanupStaticPreviewTexture;
        }

        private static void CleanupStaticPreviewTexture()
        {
            if (s_InspectorRampPreviewTex != null)
            {
                Object.DestroyImmediate(s_InspectorRampPreviewTex);
                s_InspectorRampPreviewTex = null;
            }
        }

        // 1. Fusion Shadow Ramp, Height Gradient & Skin 1-NoV Blush 
        private MaterialProperty _ClarRampMode;
        private MaterialProperty _ClarRampTex;
        private MaterialProperty _ClarRampBlend;
        private MaterialProperty _ClarRampShift;
        private MaterialProperty _ClarRampSoftness;
        private MaterialProperty _ClarRampContrast;
        private MaterialProperty _ClarRampShadowSat;
        private MaterialProperty _ClarRampShadowTint;
        private MaterialProperty _ClarRampTermColor;
        private MaterialProperty _ClarRampTermWidth;
        private MaterialProperty _ClarRampTermStrength;
        private MaterialProperty _ClarRampFaceProtect;
        private MaterialProperty _ClarRampGICoupling;

        private MaterialProperty _ClarUseHeightGrad;
        private MaterialProperty _ClarHeightGradBottom;
        private MaterialProperty _ClarHeightGradTop;
        private MaterialProperty _ClarHeightGradBottomColor;
        private MaterialProperty _ClarHeightGradTopColor;
        private MaterialProperty _ClarHeightGradStrength;

        private MaterialProperty _ClarUsePorcelainSkin;
        private MaterialProperty _ClarSkinMoisture;
        private MaterialProperty _ClarSkinTransmission;
        private MaterialProperty _ClarSkinVelvet;
        private MaterialProperty _ClarSkinNormalSmooth;
        private MaterialProperty _ClarUseSkinRimSSS;
        private MaterialProperty _ClarSkinRimSSSColor;
        private MaterialProperty _ClarSkinRimSSSStrength;
        private MaterialProperty _ClarSkinRimSSSPower;

        // 2. Light-Responsive Colored Dynamic Outline 
        private MaterialProperty _ClarUseColoredOutline;
        private MaterialProperty _ClarOutlineAlbedoTint;
        private MaterialProperty _ClarOutlineDarken;
        private MaterialProperty _ClarOutlineSatBoost;
        private MaterialProperty _ClarOutlineLightResponse;
        private MaterialProperty _ClarOutlineLitColor;
        private MaterialProperty _ClarOutlineShadowColor;
        private MaterialProperty _ClarOutlineDistFade;
        private MaterialProperty _ClarOutlineMultiLight;
        private MaterialProperty _ClarOutlineMultiLightOffset;

        // 3. Hair Kajiya-Kay Angel Ring 
        private MaterialProperty _ClarUseHairSpec;
        private MaterialProperty _ClarHairNormalSource;
        private MaterialProperty _ClarHairLightFollow;
        private MaterialProperty _ClarHairNormalSmooth;
        private MaterialProperty _ClarHairTangentRotate;
        private MaterialProperty _ClarHairSpec1Color;
        private MaterialProperty _ClarHairSpec1Shift;
        private MaterialProperty _ClarHairSpec1Width;
        private MaterialProperty _ClarHairSpec1Strength;
        private MaterialProperty _ClarHairUpperCut;
        private MaterialProperty _ClarHairUpperCutOffset;
        private MaterialProperty _ClarHairSpec2Color;
        private MaterialProperty _ClarHairSpec2Shift;
        private MaterialProperty _ClarHairSpec2Width;
        private MaterialProperty _ClarHairSpec2Strength;
        private MaterialProperty _ClarHairZigzagMode;
        private MaterialProperty _ClarHairShiftTex;
        private MaterialProperty _ClarHairUseShiftTex;
        private MaterialProperty _ClarHairCelSharpness;
        private MaterialProperty _ClarHairShiftScale;
        private MaterialProperty _ClarHairShiftAmp;
        private MaterialProperty _ClarHairUpLight;
        private MaterialProperty _ClarHairShadowClamp;

        // 4. Stylized Custom GGX Specular Dispersion / Oil-Film 
        private MaterialProperty _ClarUseGGXSpec;
        private MaterialProperty _ClarGGXRoughness;
        private MaterialProperty _ClarGGXScale;
        private MaterialProperty _ClarGGXFalloff;
        private MaterialProperty _ClarGGXStrength;
        private MaterialProperty _ClarGGXCoreColor;
        private MaterialProperty _ClarGGXDispersion;
        private MaterialProperty _ClarGGXHueShift;
        private MaterialProperty _ClarGGXAlbedoTint;
        private MaterialProperty _ClarGGXShadowClamp;
        private MaterialProperty _ClarGGXUseSmoothMap;
        private MaterialProperty _ClarUseIBL;
        private MaterialProperty _ClarIBLStrength;
        private MaterialProperty _ClarIBLRoughness;
        private MaterialProperty _ClarIBLMetallic;
        private MaterialProperty _ClarIBLUseLilMaps;

        // 5. Real-Time Global Illumination, Baked Light Probes & Real-Time Multi-Light 
        private MaterialProperty _ClarUnifiedLighting;
        private MaterialProperty _ClarVertexLightFloor;
        private MaterialProperty _ClarDayShadowRecovery;
        private MaterialProperty _ClarBacklitRecovery;
        private MaterialProperty _ClarAdaptiveShadowFill;
        private MaterialProperty _ClarUseRealtimeGI;
        private MaterialProperty _ClarWorldLightMatch;
        private MaterialProperty _ClarDarkShadowLift;
        private MaterialProperty _ClarGIStrength;
        private MaterialProperty _ClarGIShadowBounce;
        private MaterialProperty _ClarGIFaceCleanliness;
        private MaterialProperty _ClarGIRimCoupling;
        private MaterialProperty _ClarGIHairShadowCoupling;
        private MaterialProperty _ClarUseLTCGI;
        private MaterialProperty _ClarLTCGIDiffuseStr;
        private MaterialProperty _ClarLTCGISpecStr;
        private MaterialProperty _ClarLTCGIRoughness;
        private MaterialProperty _ClarLTCGIUseMaps;
        private MaterialProperty _ClarUseMultiLight;
        private MaterialProperty _ClarAddLightMode;
        private MaterialProperty _ClarAddLightThru;
        private MaterialProperty _ClarAddLightStrength;
        private MaterialProperty _ClarAddLightSoftness;
        private MaterialProperty _ClarAddLightRim;
        private MaterialProperty _ClarAddLightRimDepthMix;
        private MaterialProperty _ClarAddLightRimWidth;
        private MaterialProperty _ClarAddLightFalloff;
        private MaterialProperty _ClarAddLightVertexPerPixel;
        private MaterialProperty _ClarAddLightLimit;
        private MaterialProperty _ClarAddLightFaceSoft;
        private MaterialProperty _ClarAddLightShadowStr;
        private MaterialProperty _ClarAddLightSSS;
        private MaterialProperty _ClarAddLightSSSColor;
        private MaterialProperty _ClarAddLightSpecScale;
        private MaterialProperty _ClarBakedProbeBounce;

        // 6. Screen-Space Equal-Width Rim Light
        private MaterialProperty _ClarUseSSRim;
        private MaterialProperty _ClarSSRimColor;
        private MaterialProperty _ClarSSRimWidth;
        private MaterialProperty _ClarSSRimThreshold;
        private MaterialProperty _ClarSSRimSoftness;
        private MaterialProperty _ClarSSRimLightDirWeight;
        private MaterialProperty _ClarSSRimFresnelMask;
        private MaterialProperty _ClarSSRimShadowMask;
        private MaterialProperty _ClarSSRimEnableLighting;
        private MaterialProperty _ClarSSRimFallbackFresnel;

        // 7. Dual-Tier Soft Shadow, Decoupled Cast/Self-Shadow & Micro Contact Shadows (SSCS)
        private MaterialProperty _ClarAdaptivePenumbra;
        private MaterialProperty _ClarPenumbraProfile;
        private MaterialProperty _ClarSoftShadowMode;
        private MaterialProperty _ClarSoftShadowRadius;
        private MaterialProperty _ClarSoftShadowPenumbra;
        private MaterialProperty _ClarSoftShadowBias;
        private MaterialProperty _ClarCastShadowRecv;
        private MaterialProperty _ClarCastShadowTint;
        private MaterialProperty _ClarCastShadowFaceSoft;
        private MaterialProperty _ClarCastShadowFaceWarmth;
        private MaterialProperty _ClarCastShadowSharpness;
        private MaterialProperty _ClarCastShadowEdgeSSS;
        private MaterialProperty _ClarCastShadowEdgeColor;
        private MaterialProperty _ClarCastShadowSatPurify;
        private MaterialProperty _ClarSSCSStable;
        private MaterialProperty _ClarUseSSCS;
        private MaterialProperty _ClarSSCSLength;
        private MaterialProperty _ClarSSCSThickness;
        private MaterialProperty _ClarSSCSStrength;
        private MaterialProperty _ClarSSCSBias;
        private MaterialProperty _ClarSSCSViewBias;
        private MaterialProperty _ClarSSCSColor;

        // 8. World-Space Stencil Hair Cast Shadow
        private MaterialProperty _ClarUseHairShadow;
        private MaterialProperty _ClarHairShadowStencilRef;
        private MaterialProperty _ClarHairShadowColor;
        private MaterialProperty _ClarHairShadowOffset;
        private MaterialProperty _ClarHairShadowLightFollow;
        private MaterialProperty _ClarHairShadowDepthBias;
        private MaterialProperty _ClarHairShadowCutoff;
        private MaterialProperty _ClarHairShadowUpClamp;

        // 9. Stockings / Sheer Silk & SIGGRAPH 2017 Charlie Sheen Fabric Velvet 
        private MaterialProperty _ClarUseStockings;
        private MaterialProperty _ClarStockingsBlend;
        private MaterialProperty _ClarStockingsPower;
        private MaterialProperty _ClarStockingsInsideColor;
        private MaterialProperty _ClarStockingsOutsideColor;
        private MaterialProperty _ClarStockingsSpecStr;
        private MaterialProperty _ClarStockingsRoughness;
        private MaterialProperty _ClarUseFabricSheen;
        private MaterialProperty _ClarSheenStrength;
        private MaterialProperty _ClarSheenRoughness;
        private MaterialProperty _ClarSheenColor;

        // 10. Dual-Color Metal MatCap 
        private MaterialProperty _ClarUseMetalMatCap;
        private MaterialProperty _ClarMetalUseTex;
        private MaterialProperty _ClarMetalMatCapTex;
        private MaterialProperty _ClarMetalUseMask;
        private MaterialProperty _ClarMetalStrength;
        private MaterialProperty _ClarMetalScale;
        private MaterialProperty _ClarMetalLightColor;
        private MaterialProperty _ClarMetalDarkColor;
        private MaterialProperty _ClarMetalShadowColor;
        private MaterialProperty _ClarMetalSpecPow;
        private MaterialProperty _ClarMetalSpecMul;
        private MaterialProperty _ClarMetalTopRange;
        private MaterialProperty _ClarMetalTopColor;

        // 11. Per-Character GT Tonemapping 
        private MaterialProperty _ClarUseGTTonemap;
        private MaterialProperty _ClarProtectHighlights;
        private MaterialProperty _ClarBloomGuardLimit;
        private static readonly string[] TonemapModeLabels = { "关闭 (0)", "防爆护色·防 Bloom (1，推荐)", "电影感 GT Tonemap (2)" };
        private MaterialProperty _ClarGTStrength;
        private MaterialProperty _ClarGTLinearStart;
        private MaterialProperty _ClarGTContrast;
        private MaterialProperty _ClarGTSatProtect;

        private static readonly string[] RampModeLabels =
        {
            "关闭 (沿用原版 lilToon 阴影)",
            "程序化融合 Ramp (零贴图 · 推荐)",
            "自定义 1D Ramp 贴图"
        };

        private static readonly string[] HairNormalSourceLabels =
        {
            "自动 (优先 UV7 烘焙球面法线，无则平滑)",
            "强制 UV7 独立槽球形法线",
            "纯零烘焙平滑发丝流向",
            "模型原法线 (适配 Blender 法线传递)"
        };

        private static readonly string[] HairZigzagModeLabels =
        {
            "细梳丝滑发缕 (推荐)",
            "球面工整锯齿 (传统 M/W 折线)",
            "UV 发束锯齿 (按发片 UV 排布)",
            "自定义 Shift 灰度图"
        };

        private static readonly string[] SoftShadowModeLabels =
        {
            "关闭 (Off)",
            "省电档：旋转泊松/Vogel PCF (Eco)",
            "高画质档：轻量 Lite PCSS (High)"
        };

        protected override void LoadCustomProperties(MaterialProperty[] props, Material material)
        {
            isCustomShader = true;
            isShowRenderMode = true;
            ReplaceToCustomShaders();

            _ClarRampMode             = FindProperty("_ClarRampMode", props, false);
            _ClarRampTex              = FindProperty("_ClarRampTex", props, false);
            _ClarRampBlend            = FindProperty("_ClarRampBlend", props, false);
            _ClarRampShift            = FindProperty("_ClarRampShift", props, false);
            _ClarRampSoftness         = FindProperty("_ClarRampSoftness", props, false);
            _ClarRampContrast         = FindProperty("_ClarRampContrast", props, false);
            _ClarRampShadowSat        = FindProperty("_ClarRampShadowSat", props, false);
            _ClarRampShadowTint       = FindProperty("_ClarRampShadowTint", props, false);
            _ClarRampTermColor        = FindProperty("_ClarRampTermColor", props, false);
            _ClarRampTermWidth        = FindProperty("_ClarRampTermWidth", props, false);
            _ClarRampTermStrength     = FindProperty("_ClarRampTermStrength", props, false);
            _ClarRampFaceProtect      = FindProperty("_ClarRampFaceProtect", props, false);
            _ClarRampGICoupling       = FindProperty("_ClarRampGICoupling", props, false);

            _ClarUseHeightGrad        = FindProperty("_ClarUseHeightGrad", props, false);
            _ClarHeightGradBottom     = FindProperty("_ClarHeightGradBottom", props, false);
            _ClarHeightGradTop        = FindProperty("_ClarHeightGradTop", props, false);
            _ClarHeightGradBottomColor= FindProperty("_ClarHeightGradBottomColor", props, false);
            _ClarHeightGradTopColor   = FindProperty("_ClarHeightGradTopColor", props, false);
            _ClarHeightGradStrength   = FindProperty("_ClarHeightGradStrength", props, false);

            _ClarUsePorcelainSkin     = FindProperty("_ClarUsePorcelainSkin", props, false);
            _ClarSkinMoisture         = FindProperty("_ClarSkinMoisture", props, false);
            _ClarSkinTransmission     = FindProperty("_ClarSkinTransmission", props, false);
            _ClarSkinVelvet           = FindProperty("_ClarSkinVelvet", props, false);
            _ClarSkinNormalSmooth     = FindProperty("_ClarSkinNormalSmooth", props, false);
            _ClarUseSkinRimSSS        = FindProperty("_ClarUseSkinRimSSS", props, false);
            _ClarSkinRimSSSColor      = FindProperty("_ClarSkinRimSSSColor", props, false);
            _ClarSkinRimSSSStrength   = FindProperty("_ClarSkinRimSSSStrength", props, false);
            _ClarSkinRimSSSPower      = FindProperty("_ClarSkinRimSSSPower", props, false);

            _ClarUseColoredOutline    = FindProperty("_ClarUseColoredOutline", props, false);
            _ClarOutlineAlbedoTint    = FindProperty("_ClarOutlineAlbedoTint", props, false);
            _ClarOutlineDarken        = FindProperty("_ClarOutlineDarken", props, false);
            _ClarOutlineSatBoost      = FindProperty("_ClarOutlineSatBoost", props, false);
            _ClarOutlineLightResponse = FindProperty("_ClarOutlineLightResponse", props, false);
            _ClarOutlineLitColor      = FindProperty("_ClarOutlineLitColor", props, false);
            _ClarOutlineShadowColor   = FindProperty("_ClarOutlineShadowColor", props, false);
            _ClarOutlineDistFade      = FindProperty("_ClarOutlineDistFade", props, false);
            _ClarOutlineMultiLight    = FindProperty("_ClarOutlineMultiLight", props, false);
            _ClarOutlineMultiLightOffset = FindProperty("_ClarOutlineMultiLightOffset", props, false);

            _ClarUseHairSpec          = FindProperty("_ClarUseHairSpec", props, false);
            _ClarHairNormalSource     = FindProperty("_ClarHairNormalSource", props, false);
            _ClarHairLightFollow      = FindProperty("_ClarHairLightFollow", props, false);
            _ClarHairNormalSmooth     = FindProperty("_ClarHairNormalSmooth", props, false);
            _ClarHairTangentRotate    = FindProperty("_ClarHairTangentRotate", props, false);
            _ClarHairSpec1Color       = FindProperty("_ClarHairSpec1Color", props, false);
            _ClarHairSpec1Shift       = FindProperty("_ClarHairSpec1Shift", props, false);
            _ClarHairSpec1Width       = FindProperty("_ClarHairSpec1Width", props, false);
            _ClarHairSpec1Strength    = FindProperty("_ClarHairSpec1Strength", props, false);
            _ClarHairUpperCut         = FindProperty("_ClarHairUpperCut", props, false);
            _ClarHairUpperCutOffset   = FindProperty("_ClarHairUpperCutOffset", props, false);
            _ClarHairSpec2Color       = FindProperty("_ClarHairSpec2Color", props, false);
            _ClarHairSpec2Shift       = FindProperty("_ClarHairSpec2Shift", props, false);
            _ClarHairSpec2Width       = FindProperty("_ClarHairSpec2Width", props, false);
            _ClarHairSpec2Strength    = FindProperty("_ClarHairSpec2Strength", props, false);
            _ClarHairZigzagMode       = FindProperty("_ClarHairZigzagMode", props, false);
            _ClarHairShiftTex         = FindProperty("_ClarHairShiftTex", props, false);
            _ClarHairUseShiftTex      = FindProperty("_ClarHairUseShiftTex", props, false);
            _ClarHairCelSharpness     = FindProperty("_ClarHairCelSharpness", props, false);
            _ClarHairShiftScale       = FindProperty("_ClarHairShiftScale", props, false);
            _ClarHairShiftAmp         = FindProperty("_ClarHairShiftAmp", props, false);
            _ClarHairUpLight          = FindProperty("_ClarHairUpLight", props, false);
            _ClarHairShadowClamp      = FindProperty("_ClarHairShadowClamp", props, false);

            _ClarUseGGXSpec           = FindProperty("_ClarUseGGXSpec", props, false);
            _ClarGGXRoughness         = FindProperty("_ClarGGXRoughness", props, false);
            _ClarGGXScale             = FindProperty("_ClarGGXScale", props, false);
            _ClarGGXFalloff           = FindProperty("_ClarGGXFalloff", props, false);
            _ClarGGXStrength          = FindProperty("_ClarGGXStrength", props, false);
            _ClarGGXCoreColor         = FindProperty("_ClarGGXCoreColor", props, false);
            _ClarGGXDispersion        = FindProperty("_ClarGGXDispersion", props, false);
            _ClarGGXHueShift          = FindProperty("_ClarGGXHueShift", props, false);
            _ClarGGXAlbedoTint        = FindProperty("_ClarGGXAlbedoTint", props, false);
            _ClarGGXShadowClamp       = FindProperty("_ClarGGXShadowClamp", props, false);
            _ClarGGXUseSmoothMap      = FindProperty("_ClarGGXUseSmoothMap", props, false);
            _ClarUseIBL               = FindProperty("_ClarUseIBL", props, false);
            _ClarIBLStrength          = FindProperty("_ClarIBLStrength", props, false);
            _ClarIBLRoughness         = FindProperty("_ClarIBLRoughness", props, false);
            _ClarIBLMetallic          = FindProperty("_ClarIBLMetallic", props, false);
            _ClarIBLUseLilMaps        = FindProperty("_ClarIBLUseLilMaps", props, false);

            _ClarUnifiedLighting      = FindProperty("_ClarUnifiedLighting", props, false);
            _ClarVertexLightFloor     = FindProperty("_ClarVertexLightFloor", props, false);
            _ClarDayShadowRecovery   = FindProperty("_ClarDayShadowRecovery", props, false);
            _ClarBacklitRecovery      = FindProperty("_ClarBacklitRecovery", props, false);
            _ClarAdaptiveShadowFill   = FindProperty("_ClarAdaptiveShadowFill", props, false);
            _ClarUseRealtimeGI        = FindProperty("_ClarUseRealtimeGI", props, false);
            _ClarWorldLightMatch      = FindProperty("_ClarWorldLightMatch", props, false);
            _ClarDarkShadowLift       = FindProperty("_ClarDarkShadowLift", props, false);
            _ClarGIStrength           = FindProperty("_ClarGIStrength", props, false);
            _ClarGIShadowBounce       = FindProperty("_ClarGIShadowBounce", props, false);
            _ClarGIFaceCleanliness    = FindProperty("_ClarGIFaceCleanliness", props, false);
            _ClarGIRimCoupling        = FindProperty("_ClarGIRimCoupling", props, false);
            _ClarGIHairShadowCoupling = FindProperty("_ClarGIHairShadowCoupling", props, false);
            _ClarUseLTCGI             = FindProperty("_ClarUseLTCGI", props, false);
            _ClarLTCGIDiffuseStr      = FindProperty("_ClarLTCGIDiffuseStr", props, false);
            _ClarLTCGISpecStr         = FindProperty("_ClarLTCGISpecStr", props, false);
            _ClarLTCGIRoughness       = FindProperty("_ClarLTCGIRoughness", props, false);
            _ClarLTCGIUseMaps         = FindProperty("_ClarLTCGIUseMaps", props, false);
            _ClarUseMultiLight        = FindProperty("_ClarUseMultiLight", props, false);
            _ClarAddLightMode         = FindProperty("_ClarAddLightMode", props, false);
            _ClarAddLightThru         = FindProperty("_ClarAddLightThru", props, false);
            _ClarAddLightStrength     = FindProperty("_ClarAddLightStrength", props, false);
            _ClarAddLightSoftness     = FindProperty("_ClarAddLightSoftness", props, false);
            _ClarAddLightRim          = FindProperty("_ClarAddLightRim", props, false);
            _ClarAddLightRimDepthMix  = FindProperty("_ClarAddLightRimDepthMix", props, false);
            _ClarAddLightRimWidth     = FindProperty("_ClarAddLightRimWidth", props, false);
            _ClarAddLightFalloff      = FindProperty("_ClarAddLightFalloff", props, false);
            _ClarAddLightVertexPerPixel = FindProperty("_ClarAddLightVertexPerPixel", props, false);
            _ClarAddLightLimit        = FindProperty("_ClarAddLightLimit", props, false);
            _ClarAddLightFaceSoft     = FindProperty("_ClarAddLightFaceSoft", props, false);
            _ClarAddLightShadowStr    = FindProperty("_ClarAddLightShadowStr", props, false);
            _ClarAddLightSSS          = FindProperty("_ClarAddLightSSS", props, false);
            _ClarAddLightSSSColor     = FindProperty("_ClarAddLightSSSColor", props, false);
            _ClarAddLightSpecScale    = FindProperty("_ClarAddLightSpecScale", props, false);
            _ClarBakedProbeBounce     = FindProperty("_ClarBakedProbeBounce", props, false);

            _ClarUseSSRim             = FindProperty("_ClarUseSSRim", props, false);
            _ClarSSRimColor           = FindProperty("_ClarSSRimColor", props, false);
            _ClarSSRimWidth           = FindProperty("_ClarSSRimWidth", props, false);
            _ClarSSRimThreshold       = FindProperty("_ClarSSRimThreshold", props, false);
            _ClarSSRimSoftness        = FindProperty("_ClarSSRimSoftness", props, false);
            _ClarSSRimLightDirWeight  = FindProperty("_ClarSSRimLightDirWeight", props, false);
            _ClarSSRimFresnelMask     = FindProperty("_ClarSSRimFresnelMask", props, false);
            _ClarSSRimShadowMask      = FindProperty("_ClarSSRimShadowMask", props, false);
            _ClarSSRimEnableLighting  = FindProperty("_ClarSSRimEnableLighting", props, false);
            _ClarSSRimFallbackFresnel = FindProperty("_ClarSSRimFallbackFresnel", props, false);

            _ClarAdaptivePenumbra     = FindProperty("_ClarAdaptivePenumbra", props, false);
            _ClarPenumbraProfile      = FindProperty("_ClarPenumbraProfile", props, false);
            _ClarSoftShadowMode       = FindProperty("_ClarSoftShadowMode", props, false);
            _ClarSoftShadowRadius     = FindProperty("_ClarSoftShadowRadius", props, false);
            _ClarSoftShadowPenumbra   = FindProperty("_ClarSoftShadowPenumbra", props, false);
            _ClarSoftShadowBias       = FindProperty("_ClarSoftShadowBias", props, false);
            _ClarCastShadowRecv       = FindProperty("_ClarCastShadowRecv", props, false);
            _ClarCastShadowTint       = FindProperty("_ClarCastShadowTint", props, false);
            _ClarCastShadowFaceSoft   = FindProperty("_ClarCastShadowFaceSoft", props, false);
            _ClarCastShadowFaceWarmth = FindProperty("_ClarCastShadowFaceWarmth", props, false);
            _ClarCastShadowSharpness  = FindProperty("_ClarCastShadowSharpness", props, false);
            _ClarCastShadowEdgeSSS    = FindProperty("_ClarCastShadowEdgeSSS", props, false);
            _ClarCastShadowEdgeColor  = FindProperty("_ClarCastShadowEdgeColor", props, false);
            _ClarCastShadowSatPurify  = FindProperty("_ClarCastShadowSatPurify", props, false);

            _ClarSSCSStable           = FindProperty("_ClarSSCSStable", props, false);
            _ClarUseSSCS              = FindProperty("_ClarUseSSCS", props, false);
            _ClarSSCSLength           = FindProperty("_ClarSSCSLength", props, false);
            _ClarSSCSThickness        = FindProperty("_ClarSSCSThickness", props, false);
            _ClarSSCSStrength         = FindProperty("_ClarSSCSStrength", props, false);
            _ClarSSCSBias             = FindProperty("_ClarSSCSBias", props, false);
            _ClarSSCSViewBias         = FindProperty("_ClarSSCSViewBias", props, false);
            _ClarSSCSColor            = FindProperty("_ClarSSCSColor", props, false);

            _ClarUseHairShadow        = FindProperty("_ClarUseHairShadow", props, false);
            _ClarHairShadowStencilRef = FindProperty("_ClarHairShadowStencilRef", props, false);
            _ClarHairShadowColor      = FindProperty("_ClarHairShadowColor", props, false);
            _ClarHairShadowOffset     = FindProperty("_ClarHairShadowOffset", props, false);
            _ClarHairShadowLightFollow= FindProperty("_ClarHairShadowLightFollow", props, false);
            _ClarHairShadowDepthBias  = FindProperty("_ClarHairShadowDepthBias", props, false);
            _ClarHairShadowCutoff     = FindProperty("_ClarHairShadowCutoff", props, false);
            _ClarHairShadowUpClamp    = FindProperty("_ClarHairShadowUpClamp", props, false);

            _ClarUseStockings         = FindProperty("_ClarUseStockings", props, false);
            _ClarStockingsBlend       = FindProperty("_ClarStockingsBlend", props, false);
            _ClarStockingsPower       = FindProperty("_ClarStockingsPower", props, false);
            _ClarStockingsInsideColor = FindProperty("_ClarStockingsInsideColor", props, false);
            _ClarStockingsOutsideColor= FindProperty("_ClarStockingsOutsideColor", props, false);
            _ClarStockingsSpecStr     = FindProperty("_ClarStockingsSpecStr", props, false);
            _ClarStockingsRoughness   = FindProperty("_ClarStockingsRoughness", props, false);
            _ClarUseFabricSheen       = FindProperty("_ClarUseFabricSheen", props, false);
            _ClarSheenStrength        = FindProperty("_ClarSheenStrength", props, false);
            _ClarSheenRoughness       = FindProperty("_ClarSheenRoughness", props, false);
            _ClarSheenColor           = FindProperty("_ClarSheenColor", props, false);

            _ClarUseMetalMatCap       = FindProperty("_ClarUseMetalMatCap", props, false);
            _ClarMetalUseTex          = FindProperty("_ClarMetalUseTex", props, false);
            _ClarMetalMatCapTex       = FindProperty("_ClarMetalMatCapTex", props, false);
            _ClarMetalUseMask         = FindProperty("_ClarMetalUseMask", props, false);
            _ClarMetalStrength        = FindProperty("_ClarMetalStrength", props, false);
            _ClarMetalScale           = FindProperty("_ClarMetalScale", props, false);
            _ClarMetalLightColor      = FindProperty("_ClarMetalLightColor", props, false);
            _ClarMetalDarkColor       = FindProperty("_ClarMetalDarkColor", props, false);
            _ClarMetalShadowColor     = FindProperty("_ClarMetalShadowColor", props, false);
            _ClarMetalSpecPow         = FindProperty("_ClarMetalSpecPow", props, false);
            _ClarMetalSpecMul         = FindProperty("_ClarMetalSpecMul", props, false);
            _ClarMetalTopRange        = FindProperty("_ClarMetalTopRange", props, false);
            _ClarMetalTopColor        = FindProperty("_ClarMetalTopColor", props, false);

            _ClarUseGTTonemap         = FindProperty("_ClarUseGTTonemap", props, false);
            _ClarProtectHighlights    = FindProperty("_ClarProtectHighlights", props, false);
            _ClarBloomGuardLimit      = FindProperty("_ClarBloomGuardLimit", props, false);
            _ClarGTStrength           = FindProperty("_ClarGTStrength", props, false);
            _ClarGTLinearStart        = FindProperty("_ClarGTLinearStart", props, false);
            _ClarGTContrast           = FindProperty("_ClarGTContrast", props, false);
            _ClarGTSatProtect         = FindProperty("_ClarGTSatProtect", props, false);
        }

        public override void OnGUI(MaterialEditor materialEditor, MaterialProperty[] props)
        {
            var targets = materialEditor != null ? materialEditor.targets : null;
            int count = targets != null ? targets.Length : 0;
            Shader[] preShaders = count > 0 ? new Shader[count] : null;
            bool[] preSyncedAdd = count > 0 ? new bool[count] : null;
            for (int i = 0; i < count; i++)
            {
                if (targets[i] is Material m && m != null && m.shader != null && m.shader.name.Contains(ShaderNameRoot))
                {
                    preShaders[i] = m.shader;
                    bool mlOn = m.HasProperty("_ClarUseMultiLight") && m.GetFloat("_ClarUseMultiLight") > 0.5f;
                    bool faAdd = !m.HasProperty("_BlendOpFA") || m.GetFloat("_BlendOpFA") < 0.5f;
                    bool olAdd = !m.shader.name.Contains("Outline") || !m.HasProperty("_OutlineBlendOpFA") || m.GetFloat("_OutlineBlendOpFA") < 0.5f;
                    preSyncedAdd[i] = mlOn && faAdd && olAdd;
                }
            }

            base.OnGUI(materialEditor, props);

            for (int i = 0; i < count; i++)
            {
                if (preShaders[i] == null || !(targets[i] is Material m) || m == null || m.shader == null) continue;
                bool shaderChanged = m.shader != preShaders[i];
                if (!m.shader.name.Contains(ShaderNameRoot))
                {
                    if (shaderChanged)
                    {
                        Debug.LogWarning($"[ClarNToon] 材质「{m.name}」已切换为非 ClarNToon 着色器（{m.shader.name}）。ClarNToon 仅扩展 10 种基础/描边渲染模式，Fur / Gem / Refraction / Lite / Multi 等高级模式由原版 lilToon 处理。");
                    }
                    continue;
                }

                // Preserve ClarNToon Multi-Light Add blend ops whenever stock lilToon SetupMaterialWithRenderingMode / Preset resets _BlendOpFA to Max(4)
                // (without overwriting the user's custom _VertexLightStrength, and skipping OnePassTransparent which has no ForwardAdd pass!)
                bool mlOnNow = m.HasProperty("_ClarUseMultiLight") && m.GetFloat("_ClarUseMultiLight") > 0.5f;
                if (mlOnNow && !m.shader.name.Contains("OnePassTransparent") && (preSyncedAdd[i] || shaderChanged))
                {
                    bool changedBlend = false;
                    if (m.HasProperty("_BlendOpFA") && m.GetFloat("_BlendOpFA") >= 0.5f)
                    {
                        Undo.RecordObject(m, "Restore ClarNToon Add Blend");
                        m.SetFloat("_BlendOpFA", 0f);
                        if (m.HasProperty("_SrcBlendFA")) m.SetFloat("_SrcBlendFA", 1f);
                        if (m.HasProperty("_DstBlendFA")) m.SetFloat("_DstBlendFA", 1f);
                        changedBlend = true;
                    }
                    if (m.shader.name.Contains("Outline") && m.HasProperty("_OutlineBlendOpFA") && m.GetFloat("_OutlineBlendOpFA") >= 0.5f)
                    {
                        if (!changedBlend) Undo.RecordObject(m, "Restore ClarNToon Add Blend");
                        m.SetFloat("_OutlineBlendOpFA", 0f);
                        if (m.HasProperty("_OutlineSrcBlendFA")) m.SetFloat("_OutlineSrcBlendFA", 1f);
                        if (m.HasProperty("_OutlineDstBlendFA")) m.SetFloat("_OutlineDstBlendFA", 1f);
                        changedBlend = true;
                    }
                    if (changedBlend) EditorUtility.SetDirty(m);
                }
            }
        }

        protected override void ReplaceToCustomShaders()
        {
            lts     = Shader.Find(ShaderNameRoot);
            ltsc    = Shader.Find("Hidden/" + ShaderNameRoot + "/Cutout");
            ltst    = Shader.Find("Hidden/" + ShaderNameRoot + "/Transparent");
            ltsot   = Shader.Find("Hidden/" + ShaderNameRoot + "/OnePassTransparent");
            ltstt   = Shader.Find("Hidden/" + ShaderNameRoot + "/TwoPassTransparent");

            ltso    = Shader.Find("Hidden/" + ShaderNameRoot + "/OpaqueOutline");
            ltsco   = Shader.Find("Hidden/" + ShaderNameRoot + "/CutoutOutline");
            ltsto   = Shader.Find("Hidden/" + ShaderNameRoot + "/TransparentOutline");
            ltsoto  = Shader.Find("Hidden/" + ShaderNameRoot + "/OnePassTransparentOutline");
            ltstto  = Shader.Find("Hidden/" + ShaderNameRoot + "/TwoPassTransparentOutline");
        }

        protected override void DrawCustomProperties(Material material)
        {
            EditorGUILayout.Space(4);
            ClarNToonMaterialRole detectedRole = ClarNToonStylePresets.DetectRole(material);

            // Compact 3-line top toolbar (no outer nested foldout — flat lilToon-style sections directly below!)
            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentBrand);
            EditorGUILayout.BeginHorizontal();
            bool roleMixed = false;
            ForEachTargetMaterial(material, m =>
            {
                if (m != null && ClarNToonStylePresets.DetectRole(m) != detectedRole) roleMixed = true;
            });
            bool prevRoleMixed = EditorGUI.showMixedValue;
            EditorGUI.showMixedValue = roleMixed;
            EditorGUI.BeginChangeCheck();
            int nextRoleIdx = EditorGUILayout.Popup("ClarNToon 部位", (int)detectedRole, ClarNToonStylePresets.RoleDisplayNames);
            EditorGUI.showMixedValue = prevRoleMixed;
            if (EditorGUI.EndChangeCheck())
            {
                ForEachTargetMaterial(material, m => ClarNToonStylePresets.SetRoleOverride(m, (ClarNToonMaterialRole)nextRoleIdx, recordUndo: true));
            }
            if (GUILayout.Button("ClarNToon", GUILayout.Width(58f), GUILayout.Height(18f)))
            {
                ClarNToonAcceptanceWindow.OpenWindow();
            }
            EditorGUILayout.EndHorizontal();

            EditorGUILayout.Space(2);
            if (roleMixed || detectedRole == ClarNToonMaterialRole.Eye || detectedRole == ClarNToonMaterialRole.Face)
            {
                if (GUILayout.Button(new GUIContent("保护眼睛高光", "只处理眼睛和脸部。恢复作者开启的边缘光，眼睛同时关闭防爆、附加阴影和材质特效。可撤销。"), EditorStyles.miniButton))
                    ForEachTargetMaterial(material, m => ClarNToonStylePresets.ProtectEyeHighlights(m));
            }
            EditorGUILayout.BeginHorizontal();
            EditorGUILayout.LabelField("风格", GUILayout.Width(30f));
            if (GUILayout.Button("自然均衡", EditorStyles.miniButtonLeft, GUILayout.Height(19f)))
                ForEachTargetMaterial(material, m => ClarNToonStylePresets.ApplyStylePresetPreservingUserModes(m, ClarNToonStylePresetId.Balanced));
            if (GUILayout.Button("暖调柔透", EditorStyles.miniButtonMid, GUILayout.Height(19f)))
                ForEachTargetMaterial(material, m => ClarNToonStylePresets.ApplyStylePresetPreservingUserModes(m, ClarNToonStylePresetId.WarmSoft));
            if (GUILayout.Button("清透高亮", EditorStyles.miniButtonMid, GUILayout.Height(19f)))
                ForEachTargetMaterial(material, m => ClarNToonStylePresets.ApplyStylePresetPreservingUserModes(m, ClarNToonStylePresetId.BrightCrisp));
            if (GUILayout.Button("冷峻锐利", EditorStyles.miniButtonRight, GUILayout.Height(19f)))
                ForEachTargetMaterial(material, m => ClarNToonStylePresets.ApplyStylePresetPreservingUserModes(m, ClarNToonStylePresetId.CoolSharp));
            EditorGUILayout.EndHorizontal();

            EditorGUILayout.Space(2);
            EditorGUILayout.BeginHorizontal();
            EditorGUILayout.LabelField("光影", GUILayout.Width(30f));
            if (GUILayout.Button("高画质", EditorStyles.miniButtonLeft, GUILayout.Height(19f))) ForEachTargetMaterial(material, m => ApplyCoreLightingPreset(m, eco: false));
            if (GUILayout.Button("省电档", EditorStyles.miniButtonMid, GUILayout.Height(19f))) ForEachTargetMaterial(material, m => ApplyCoreLightingPreset(m, eco: true));
            if (GUILayout.Button("关闭特效", EditorStyles.miniButtonMid, GUILayout.Height(19f))) ForEachTargetMaterial(material, m => ClarNToonStylePresets.DisableAllClarNToonFeatures(m));
            if (GUILayout.Button(new GUIContent("定位原件", "在 Project 中定位当前材质的 lilToon 原件，以便对照设置。"), EditorStyles.miniButtonRight, GUILayout.Height(19f)))
            {
                var source = ClarNToonAvatarTool.FindOriginalMaterial(material);
                if (source != null) EditorGUIUtility.PingObject(source);
                else Debug.LogWarning("[ClarNToon] 找不到对应的 lilToon 源材质。请检查源文件是否仍在工程中。", material);
            }
            EditorGUILayout.EndHorizontal();
            ClarNToonEditorUI.EndCard();

            // Flat 1-level sections exposing ALL ClarNToon parameters directly (matches native lilToon ergonomics!)
            DrawRealtimeGISection(material);
            DrawRampSection(material);
            DrawSoftShadowSection();
            DrawSSRimSection();
            DrawColoredOutlineSection(material);
            DrawHairKajiyaKaySection();
            DrawHairCastShadowSection(material);
            DrawGGXSection();
            DrawStockingsSection();
            DrawMetalMatCapSection();
            DrawGTTonemapSection();
        }

        private void DrawPorcelainSkin(Material material)
        {
            if (_ClarUsePorcelainSkin == null) return;
            var skin = new System.Collections.Generic.List<Object>();
            bool invalid = false;
            ForEachTargetMaterial(material, m =>
            {
                if (m == null || !m.HasProperty("_ClarUsePorcelainSkin")) return;
                if (ClarNToonStylePresets.IsSkinRole(ClarNToonStylePresets.DetectRole(m))) skin.Add(m);
                else if (m.GetFloat("_ClarUsePorcelainSkin") > 0.5f) invalid = true;
            });

            if (invalid && GUILayout.Button("关闭非脸部 / 皮肤材质上的瓷肌", EditorStyles.miniButton))
            {
                ForEachTargetMaterial(material, m =>
                {
                    if (!m.HasProperty("_ClarUsePorcelainSkin") || m.GetFloat("_ClarUsePorcelainSkin") <= 0.5f ||
                        ClarNToonStylePresets.IsSkinRole(ClarNToonStylePresets.DetectRole(m))) return;
                    Undo.RecordObject(m, "Disable Misplaced Porcelain Skin");
                    m.SetFloat("_ClarUsePorcelainSkin", 0f);
                    EditorUtility.SetDirty(m);
                });
            }
            if (skin.Count == 0)
            {
                EditorGUILayout.LabelField("线性瓷润肤质仅用于脸部 / 皮肤，可在顶部选择部位。", EditorStyles.wordWrappedMiniLabel);
                return;
            }

            // Filter the property targets too, so a mixed avatar selection cannot tint eyes or clothes.
            var targets = skin.Count == _ClarUsePorcelainSkin.targets.Length ? null : skin.ToArray();
            MaterialProperty SkinProperty(MaterialProperty p)
                => targets == null || p == null ? p : MaterialEditor.GetMaterialProperty(targets, p.name);

            var enabled = SkinProperty(_ClarUsePorcelainSkin);
            bool mixed = enabled.hasMixedValue;
            if (DrawToggle(enabled, "线性瓷润肤质 (Porcelain Skin)") || mixed)
            {
                EditorGUILayout.HelpBox("只调节所选脸部和皮肤。在线性空间中替代旧版 SkinRimSSS，完全无光时不会自行发亮。", MessageType.Info);
                EditorGUI.indentLevel++;
                DrawProp(SkinProperty(_ClarSkinMoisture), "润泽暖色 (Moisture)");
                DrawProp(SkinProperty(_ClarSkinTransmission), "逆光透色 (Transmission)");
                DrawProp(SkinProperty(_ClarSkinVelvet), "绒感柔化 (Velvet)");
                DrawProp(SkinProperty(_ClarSkinNormalSmooth), "网格法线平滑");
                EditorGUI.indentLevel--;
            }
        }

        private void DrawRampSection(Material material)
        {
            bool anyOn = (_ClarRampMode != null && _ClarRampMode.floatValue > 0.5f)
                      || (_ClarUsePorcelainSkin != null && (_ClarUsePorcelainSkin.hasMixedValue || _ClarUsePorcelainSkin.floatValue > 0.5f))
                      || (_ClarUseSkinRimSSS != null && _ClarUseSkinRimSSS.floatValue > 0.5f);
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldRamp, "阴影色带 (Ramp)、渐变与肤质", ClarNToonEditorUI.AccentRamp, anyOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentRamp);
            if (_ClarRampMode != null)
            {
                int prevMode = Mathf.Clamp((int)_ClarRampMode.floatValue, 0, 2);
                bool prevMixed = EditorGUI.showMixedValue;
                EditorGUI.showMixedValue = _ClarRampMode.hasMixedValue;
                EditorGUI.BeginChangeCheck();
                int nextMode = EditorGUILayout.Popup("Shadow Ramp 模式", prevMode, RampModeLabels);
                EditorGUI.showMixedValue = prevMixed;
                if (EditorGUI.EndChangeCheck()) _ClarRampMode.floatValue = nextMode;

                if (prevMode > 0)
                {
                    // Live 1:1 Procedural Ramp Preview Bar!
                    if (prevMode == 1 && _ClarRampShift != null && _ClarRampSoftness != null && _ClarRampContrast != null &&
                        _ClarRampShadowTint != null && _ClarRampTermColor != null && _ClarRampTermWidth != null &&
                        _ClarRampTermStrength != null && _ClarRampFaceProtect != null)
                    {
                        ClarNToonStylePresets.UpdateRampPreviewTexture(
                            ref s_InspectorRampPreviewTex,
                            _ClarRampShift.floatValue,
                            _ClarRampSoftness.floatValue,
                            _ClarRampContrast.floatValue,
                            _ClarRampShadowTint.colorValue,
                            _ClarRampTermColor.colorValue,
                            _ClarRampTermWidth.floatValue,
                            _ClarRampTermStrength.floatValue,
                            _ClarRampFaceProtect.floatValue);

                        Rect previewRect = GUILayoutUtility.GetRect(10f, 26f, GUILayout.ExpandWidth(true));
                        EditorGUI.DrawPreviewTexture(previewRect, s_InspectorRampPreviewTex, null, ScaleMode.StretchToFill);
                        EditorGUI.DrawRect(new Rect(previewRect.x, previewRect.y, previewRect.width, 1f), new Color(0, 0, 0, 0.45f));
                        EditorGUI.DrawRect(new Rect(previewRect.x, previewRect.yMax - 1f, previewRect.width, 1f), new Color(0, 0, 0, 0.45f));
                        EditorGUILayout.LabelField("▲ 实时色带预览（左=暗部 / 黄标=明暗分界 / 右=亮面；上排=暖肤预览 / 下排=纯倍率）", EditorStyles.miniLabel);
                    }
                    else if (prevMode == 2 && _ClarRampTex != null)
                    {
                        m_MaterialEditor.TexturePropertySingleLine(new GUIContent("自定义 1D Ramp 贴图"), _ClarRampTex);
                    }

                    EditorGUI.indentLevel++;
                    DrawProp(_ClarRampBlend, "Ramp 混合权重");
                    DrawProp(_ClarRampContrast, "明暗对比 / 暗部压深");
                    DrawProp(_ClarRampShift, "明暗分界偏移");
                    DrawProp(_ClarRampSoftness, "交界软硬 (小=硬切 / 大=柔和)");
                    DrawProp(_ClarRampShadowSat, "暗部饱和度提纯 (防发灰)");
                    DrawProp(_ClarRampShadowTint, "暗部冷暖色调");
                    if (prevMode == 1)
                    {
                        DrawProp(_ClarRampTermColor, "交界线色散暖边色");
                        DrawProp(_ClarRampTermWidth, "交界线色散宽度");
                        DrawProp(_ClarRampTermStrength, "交界线色散强度");
                    }
                    DrawProp(_ClarRampFaceProtect, "脸部洁净保护 (防低模颊纹)");
                    DrawProp(_ClarRampGICoupling, "联动 ClarGI 自动切冷暖 Ramp");
                    EditorGUI.indentLevel--;
                }
            }

            EditorGUILayout.Space(3);
            if (_ClarUseHeightGrad != null)
            {
                if (DrawToggle(_ClarUseHeightGrad, "开启角色上下三段视觉渐变 (顶亮底沉)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarHeightGradStrength, "渐变强度");
                    DrawProp(_ClarHeightGradBottom, "脚底高度起点 Y (米)");
                    DrawProp(_ClarHeightGradTop, "头顶高度终点 Y (米)");
                    DrawProp(_ClarHeightGradBottomColor, "脚部压沉色调");
                    DrawProp(_ClarHeightGradTopColor, "上部提亮色调");
                    EditorGUI.indentLevel--;
                }
            }

            EditorGUILayout.Space(3);
            DrawPorcelainSkin(material);
            EditorGUILayout.Space(3);
            if (_ClarUseSkinRimSSS != null)
            {
                if (DrawToggle(_ClarUseSkinRimSSS, "旧版皮肤边缘透红 (SkinRimSSS)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarSkinRimSSSColor, "透红血色色调");
                    DrawProp(_ClarSkinRimSSSStrength, "透红强度");
                    DrawProp(_ClarSkinRimSSSPower, "边缘收窄锐度 (Power)");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawColoredOutlineSection(Material material)
        {
            bool olOn = _ClarUseColoredOutline != null && _ClarUseColoredOutline.floatValue > 0.5f;
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldOutline, "彩色描边", ClarNToonEditorUI.AccentRamp, olOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentRamp);
            if (_ClarUseColoredOutline != null)
            {
                bool anyMissingOutlineShader = false;
                ForEachTargetMaterial(material, m =>
                {
                    if (m != null && m.shader != null && !m.shader.name.Contains("Outline"))
                        anyMissingOutlineShader = true;
                });
                bool showOutline = DrawToggle(_ClarUseColoredOutline, "开启受光彩色描边 (需使用带描边渲染模式)");
                if (showOutline && anyMissingOutlineShader)
                {
                    EditorGUILayout.HelpBox("当前材质使用的是无描边版着色器，描边滑条暂时看不到效果。点击下方按钮即可无损切到对应的带描边 Shader。", MessageType.Warning);
                    if (GUILayout.Button("一键切换为带描边 Shader (保留所有参数)"))
                    {
                        ForEachTargetMaterial(material, m => ClarNToonStylePresets.SwitchToOutlineShader(m, recordUndo: true));
                    }
                }
                if (showOutline)
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarOutlineAlbedoTint, "原图底色自动染色比例");
                    DrawProp(_ClarOutlineDarken, "线条压暗系数");
                    DrawProp(_ClarOutlineSatBoost, "线条饱和度提纯");
                    DrawProp(_ClarOutlineLightResponse, "受光响应强度 (亮浅暗深)");
                    DrawProp(_ClarOutlineLitColor, "受光侧提亮暖调");
                    DrawProp(_ClarOutlineShadowColor, "背光侧压深冷调");
                    DrawProp(_ClarOutlineDistFade, "远距防糊黑块柔化");
                    DrawProp(_ClarOutlineMultiLight, "多光源迎光侧点亮描边强度");
                    DrawProp(_ClarOutlineMultiLightOffset, "多光源描边迎光触发范围");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawHairKajiyaKaySection()
        {
            bool hairOn = _ClarUseHairSpec != null && _ClarUseHairSpec.floatValue > 0.5f;
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldHairSpec, "头发高光 (Kajiya-Kay)", ClarNToonEditorUI.AccentHair, hairOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentHair);
            if (_ClarUseHairSpec != null)
            {
                if (DrawToggle(_ClarUseHairSpec, "开启头发 Kajiya-Kay 双层天使环 (仅头发材质)"))
                {
                    if (_ClarHairNormalSource != null)
                    {
                        int src = Mathf.Clamp((int)_ClarHairNormalSource.floatValue, 0, 3);
                        bool prevSrcMixed = EditorGUI.showMixedValue;
                        EditorGUI.showMixedValue = _ClarHairNormalSource.hasMixedValue;
                        EditorGUI.BeginChangeCheck();
                        src = EditorGUILayout.Popup("法线来源槽位", src, HairNormalSourceLabels);
                        EditorGUI.showMixedValue = prevSrcMixed;
                        if (EditorGUI.EndChangeCheck()) _ClarHairNormalSource.floatValue = src;
                    }
                    if (GUILayout.Button("打开头发球形法线烘焙工具 (写入独立 UV7 槽)"))
                    {
                        ClarNToonHairNormalBaker.OpenWindow();
                    }

                    EditorGUI.indentLevel++;
                    DrawProp(_ClarHairLightFollow, "主光方向跟随 (0=视角头顶锁定)");
                    DrawProp(_ClarHairNormalSmooth, "球面流向平滑度 (越高越整齐)");
                    DrawProp(_ClarHairTangentRotate, "锯齿环水平相位微调 (度)");
                    DrawProp(_ClarHairSpec1Color, "主天使环颜色 (R层 HDR)");
                    DrawProp(_ClarHairSpec1Strength, "主天使环强度");
                    DrawProp(_ClarHairSpec1Shift, "主天使环上下偏移");
                    DrawProp(_ClarHairSpec1Width, "主天使环带宽");
                    DrawProp(_ClarHairUpperCut, "发环上沿硬切锐度");
                    DrawProp(_ClarHairUpperCutOffset, "上沿硬切位置");
                    DrawProp(_ClarHairCelSharpness, "边缘锐度 (0=丝滑手绘 / 1=硬边赛璐璐)");
                    DrawProp(_ClarHairSpec2Color, "次级柔光带颜色 (TRT层 HDR)");
                    DrawProp(_ClarHairSpec2Strength, "次级柔光带强度");
                    DrawProp(_ClarHairSpec2Shift, "次级柔光带偏移");
                    DrawProp(_ClarHairSpec2Width, "次级柔光带宽");
                    int prevZMode = _ClarHairZigzagMode != null ? Mathf.Clamp((int)_ClarHairZigzagMode.floatValue, 0, 3) : 0;
                    if (_ClarHairUseShiftTex != null && _ClarHairUseShiftTex.floatValue > 0.5f) prevZMode = 3;
                    bool prevZMixed = EditorGUI.showMixedValue;
                    EditorGUI.showMixedValue = (_ClarHairZigzagMode != null && _ClarHairZigzagMode.hasMixedValue) ||
                                               (_ClarHairUseShiftTex != null && _ClarHairUseShiftTex.hasMixedValue);
                    EditorGUI.BeginChangeCheck();
                    int nextZMode = EditorGUILayout.Popup("天使环形态模式", prevZMode, HairZigzagModeLabels);
                    EditorGUI.showMixedValue = prevZMixed;
                    if (EditorGUI.EndChangeCheck())
                    {
                        if (_ClarHairZigzagMode != null) _ClarHairZigzagMode.floatValue = nextZMode;
                        if (_ClarHairUseShiftTex != null) _ClarHairUseShiftTex.floatValue = nextZMode == 3 ? 1f : 0f;
                    }
                    if (prevZMode == 3 && _ClarHairShiftTex != null)
                    {
                        m_MaterialEditor.TexturePropertySingleLine(new GUIContent("自定义 Shift 噪波图"), _ClarHairShiftTex);
                        ClarNToonStylePresets.DrawShiftTexLinearWarning(_ClarHairShiftTex.textureValue);
                    }
                    else
                    {
                        DrawProp(_ClarHairShiftScale, prevZMode <= 1 ? "发束/锯齿疏密度 (整圈)" : "UV 发束锯齿密度");
                    }
                    DrawProp(_ClarHairShiftAmp, "发束起伏幅度 (小=丝滑 / 大=锐齿)");
                    DrawProp(_ClarHairUpLight, "头顶柔光补光 (防背光死黑)");
                    DrawProp(_ClarHairShadowClamp, "暗部天使环保留度");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawGGXSection()
        {
            bool ggxOn = _ClarUseGGXSpec != null && _ClarUseGGXSpec.floatValue > 0.5f;
            bool iblOn = _ClarUseIBL != null && _ClarUseIBL.floatValue > 0.5f;
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldGGX, "GGX 高光 & 场景环境微反射 (IBL)", ClarNToonEditorUI.AccentSpec, ggxOn || iblOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentSpec);
            if (_ClarUseGGXSpec != null)
            {
                if (DrawToggle(_ClarUseGGXSpec, "开启风格化 GGX 高光色散"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarGGXStrength, "高光总强度");
                    DrawProp(_ClarGGXRoughness, "粗糙度 (小=金属漆皮 / 大=丝缎)");
                    DrawProp(_ClarGGXScale, "高光缩放 (HighlightScale)");
                    DrawProp(_ClarGGXFalloff, "边缘锐化幂次 (FalloffPower)");
                    DrawProp(_ClarGGXCoreColor, "高光核心色 (HDR)");
                    DrawProp(_ClarGGXDispersion, "边缘色散 / 油膜彩边强度");
                    DrawProp(_ClarGGXHueShift, "油膜色相偏移");
                    DrawProp(_ClarGGXAlbedoTint, "金属/原图底色染色比例");
                    DrawProp(_ClarGGXShadowClamp, "暗部高光残留上限 (防脏)");
                    DrawProp(_ClarGGXUseSmoothMap, "叠加原版 Smoothness 贴图权重");
                    EditorGUI.indentLevel--;
                }
            }
            if (_ClarUseIBL != null)
            {
                EditorGUILayout.Space(3);
                if (DrawToggle(_ClarUseIBL, "开启场景 IBL 环境微反射 (黑衣/皮革轮廓)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarIBLStrength, "环境反射强度");
                    DrawProp(_ClarIBLRoughness, "反射粗糙度 (小=镜面 / 大=哑光布料)");
                    DrawProp(_ClarIBLMetallic, "金属度 (0=非金属菲涅尔 / 1=金属着色)");
                    DrawProp(_ClarIBLUseLilMaps, "联动原版 Metallic / Smoothness 贴图");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawRealtimeGISection(Material material)
        {
            bool mlOrGiOn = (_ClarUseMultiLight != null && _ClarUseMultiLight.floatValue > 0.5f)
                         || (_ClarUseRealtimeGI != null && _ClarUseRealtimeGI.floatValue > 0.5f);
            string mlBadge = (_ClarUseMultiLight != null && _ClarUseMultiLight.floatValue > 0.5f)
                ? ((_ClarAddLightMode != null && _ClarAddLightMode.floatValue > 0.5f) ? "无影通透" : "实体受影")
                : (mlOrGiOn ? "仅 GI" : "已关闭");
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldGI, "多光源 & 环境光 GI", ClarNToonEditorUI.AccentLight, mlOrGiOn, mlBadge)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentLight);
            if (_ClarUseMultiLight != null)
            {
                bool anyNoForwardAdd = false;
                bool mlFlagOn = _ClarUseMultiLight.floatValue > 0.5f;
                bool mlBlendSynced = true;
                ForEachTargetMaterial(material, m =>
                {
                    if (m == null || m.shader == null) return;
                    string sName = m.shader.name;
                    if (sName.Contains("OnePassTransparent"))
                    {
                        anyNoForwardAdd = true;
                        return;
                    }
                    if (!m.HasProperty("_ClarUseMultiLight") || m.GetFloat("_ClarUseMultiLight") <= 0.5f) return;
                    if (m.HasProperty("_BlendOpFA") && m.GetFloat("_BlendOpFA") >= 0.5f) mlBlendSynced = false;
                    if (sName.Contains("Outline") && m.HasProperty("_OutlineBlendOpFA") && m.GetFloat("_OutlineBlendOpFA") >= 0.5f) mlBlendSynced = false;
                });

                bool mlOn = mlFlagOn && mlBlendSynced;
                bool prevMlMixed = EditorGUI.showMixedValue;
                EditorGUI.showMixedValue = _ClarUseMultiLight.hasMixedValue;
                EditorGUI.BeginChangeCheck();
                mlOn = EditorGUILayout.Toggle("开启实时点光/聚光多光源互动 (Add 柔叠加)", mlOn);
                EditorGUI.showMixedValue = prevMlMixed;
                if (EditorGUI.EndChangeCheck())
                {
                    ForEachTargetMaterial(material, m => ClarNToonStylePresets.ApplyMultiLightBlendMode(m, mlOn, recordUndo: true));
                }

                if (mlFlagOn && !mlBlendSynced)
                {
                    EditorGUILayout.HelpBox("当前材质的 ForwardAdd 混合模式仍为原版 Max（常见于右键新建材质），多光源柔叠加尚未完全生效。点击下方按钮一键同步即可。", MessageType.Warning);
                    if (GUILayout.Button("一键同步多光源 Add 混合状态"))
                    {
                        ForEachTargetMaterial(material, m =>
                        {
                            if (m != null && m.HasProperty("_ClarUseMultiLight") && m.GetFloat("_ClarUseMultiLight") > 0.5f)
                                ClarNToonStylePresets.ApplyMultiLightBlendMode(m, true, recordUndo: true);
                        });
                    }
                }

                if (anyNoForwardAdd)
                {
                    EditorGUILayout.HelpBox("提示：当前为 OnePass 半透明着色器（lilToon 原生无 ForwardAdd 通道），多光源由 4 盏非重要点光源逐像素引擎与 Light Volumes GI 提供；如需完整 ForwardAdd 局部光阴影，请使用 Opaque / Cutout / Transparent / TwoPassTransparent。", MessageType.Info);
                }

                if (mlFlagOn || _ClarUseMultiLight.hasMixedValue)
                {
                    EditorGUI.indentLevel++;
                    bool isTranslucent = _ClarAddLightMode != null && _ClarAddLightMode.floatValue > 0.5f;
                    if (_ClarAddLightMode != null)
                    {
                        int displayMode = _ClarAddLightMode.hasMixedValue ? -1 : (isTranslucent ? 1 : 0);
                        int nextMode = ClarNToonEditorUI.DrawSegmentedTabs(displayMode, new[] { "实体受影模式", "无影立体通透" }, ClarNToonEditorUI.AccentLight, 22f);
                        if (nextMode >= 0 && nextMode != displayMode) _ClarAddLightMode.floatValue = nextMode;
                    }
                    if (isTranslucent)
                    {
                        DrawProp(_ClarAddLightThru, "逆光次表面透射光晕 (0=纯无影立体 / 0.4=清透边缘)");
                    }
                    DrawProp(_ClarAddLightStrength, "点光/聚光响应强度");
                    DrawProp(_ClarAddLightSoftness, "受光柔和度 (0=动漫切边 / 1=丝滑柔光)");
                    DrawProp(_ClarAddLightRim, "点光源轮廓边缘光强度");
                    DrawProp(_ClarAddLightRimDepthMix, "边缘光风格 (0=菲涅尔 / 1=深度等宽彩边)");
                    DrawProp(_ClarAddLightRimWidth, "深度等宽彩边像素宽度 (px)");
                    DrawProp(_ClarAddLightFalloff, "距离衰减聚焦度 (0=默认 / 1=舞台聚光)");
                    bool perPxVL = DrawToggle(_ClarAddLightVertexPerPixel, "逐像素重建 4 盏非重要点光源");
                    if (material != null && material.HasProperty("_VertexLightStrength"))
                    {
                        string vlLabel = perPxVL ? "4 盏非重要点光源独立强度" : "原版顶点点光源补光 (_VertexLightStrength)";
                        float curVL = material.GetFloat("_VertexLightStrength");
                        bool vlMixed = false;
                        ForEachTargetMaterial(material, m =>
                        {
                            if (m != null && m.HasProperty("_VertexLightStrength") && Mathf.Abs(m.GetFloat("_VertexLightStrength") - curVL) > 1e-5f)
                                vlMixed = true;
                        });
                        bool prevVlMixed = EditorGUI.showMixedValue;
                        EditorGUI.showMixedValue = vlMixed;
                        EditorGUI.BeginChangeCheck();
                        float nextVL = EditorGUILayout.Slider(vlLabel, curVL, 0f, 1.0f);
                        EditorGUI.showMixedValue = prevVlMixed;
                        if (EditorGUI.EndChangeCheck())
                        {
                            ForEachTargetMaterial(material, m =>
                            {
                                if (m == null || !m.HasProperty("_VertexLightStrength")) return;
                                Undo.RecordObject(m, "Edit Vertex Light Strength");
                                m.SetFloat("_VertexLightStrength", nextVL);
                                EditorUtility.SetDirty(m);
                            });
                        }
                    }
                    if (perPxVL || (_ClarAddLightVertexPerPixel != null && _ClarAddLightVertexPerPixel.hasMixedValue))
                    {
                        DrawProp(_ClarVertexLightFloor, "顶点灯增益下限");
                        EditorGUILayout.HelpBox("当 _VertexLightStrength 为 0 时，可将下限设为 0.70。只响应世界中的真实顶点灯，保留原强度设置。", MessageType.Info);
                    }
                    DrawProp(_ClarAddLightLimit, "多灯防爆白上限 (Soft-Knee)");
                    DrawProp(_ClarAddLightFaceSoft, "脸部点光防颊纹柔化");
                    if (!isTranslucent)
                    {
                        DrawProp(_ClarAddLightShadowStr, "局部光投射阴影强度 (点/聚光灯)");
                    }
                    bool showAddLightSSS = _ClarAddLightSSS != null && _ClarAddLightSSS.floatValue > 0.001f;
                    DrawProp(_ClarAddLightSSS, "局部光皮肤 SSS 散射强度");
                    if (showAddLightSSS)
                    {
                        DrawProp(_ClarAddLightSSSColor, "局部光 SSS 散射色调");
                    }
                    DrawProp(_ClarAddLightSpecScale, "局部光 GGX 高光增益");
                    EditorGUI.indentLevel--;
                }
            }

            EditorGUILayout.Space(3);
            DrawToggle(_ClarUnifiedLighting, "统一世界光与多光源");
            DrawToggle(_ClarAdaptiveShadowFill, "自适应暗部下限 (Adaptive Fill)");
            if (_ClarUseRealtimeGI != null)
            {
                if (DrawToggle(_ClarUseRealtimeGI, "开启实时 GI & 普通地图烘焙探针方向解码") || _ClarUseRealtimeGI.hasMixedValue)
                {
                    bool giActiveNow;
                    string giInfo = ClarNToonStylePresets.DescribeLiveGISource(out giActiveNow);
                    EditorGUILayout.HelpBox(giInfo, giActiveNow ? MessageType.Info : MessageType.Warning);
                    EditorGUI.indentLevel++;
                    EditorGUILayout.BeginHorizontal();
                    for (int t = 0; t < ClarNToonStylePresets.AtmosphereDisplayNames.Length; t++)
                    {
                        if (GUILayout.Button(ClarNToonStylePresets.AtmosphereDisplayNames[t], GUILayout.Height(20f)))
                        {
                            var tier = (ClarNToonLightingAtmosphereId)t;
                            ForEachTargetMaterial(material, m => ClarNToonStylePresets.ApplyLightingAtmosphere(m, tier, recordUndo: true));
                            SceneView.RepaintAll();
                        }
                    }
                    EditorGUILayout.EndHorizontal();
                    DrawProp(_ClarDayShadowRecovery, "日光阴影恢复");
                    DrawProp(_ClarBacklitRecovery, "室内背光恢复 (方向光 + 环境光)");
                    DrawProp(_ClarWorldLightMatch, "环境光照融入度 (0 仍保留体积光)");
                    DrawProp(_ClarBakedProbeBounce, "普通地图烘焙探针方向互动 (Light Probes)");
                    DrawProp(_ClarGIStrength, "3D 体积光 / 实时探针反弹强度");
                    DrawProp(_ClarGIShadowBounce, "暗部吃场景反色比例");
                    DrawProp(_ClarGIFaceCleanliness, "脸部纯净防发灰保护");
                    DrawProp(_ClarGIRimCoupling, "等宽边缘光自动跟随环境染色");
                    DrawProp(_ClarGIHairShadowCoupling, "刘海阴影跟随实时强光方向");
                    DrawProp(_ClarRampGICoupling, "Shadow Ramp 冷暖自动随环境偏移");
                    EditorGUI.indentLevel--;
                }
            }
            DrawProp(_ClarDarkShadowLift, "暗部控制 (也影响局部灯光和反射)");
            if (_ClarUseLTCGI != null)
            {
                EditorGUILayout.Space(3);
                if (DrawToggle(_ClarUseLTCGI, "开启 LTCGI 实时屏幕 / 面光源响应 (无 LTCGI 地图零开销)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarLTCGIDiffuseStr, "屏幕漫反射照亮强度");
                    DrawProp(_ClarLTCGISpecStr, "屏幕镜面高光反射强度");
                    DrawProp(_ClarLTCGIRoughness, "屏幕高光粗糙度");
                    DrawProp(_ClarLTCGIUseMaps, "联动 Smoothness / Metallic 贴图");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawSSRimSection()
        {
            bool rimOn = _ClarUseSSRim != null && _ClarUseSSRim.floatValue > 0.5f;
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldSSRim, "屏幕空间边缘光 (SS Rim)", ClarNToonEditorUI.AccentShadow, rimOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentShadow);
            if (_ClarUseSSRim != null)
            {
                if (DrawToggle(_ClarUseSSRim, "开启屏幕空间等宽边缘光"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarSSRimColor, "边缘光颜色与强度 (HDR)");
                    DrawProp(_ClarSSRimWidth, "屏幕空间宽度 (px@1080p)");
                    DrawProp(_ClarSSRimThreshold, "深度跳变阈值 (米)");
                    DrawProp(_ClarSSRimSoftness, "边缘柔和度");
                    DrawProp(_ClarSSRimLightDirWeight, "主光方向亮度权重");
                    DrawProp(_ClarSSRimFresnelMask, "菲涅耳平面防误触");
                    DrawProp(_ClarSSRimShadowMask, "暗部遮罩比例");
                    DrawProp(_ClarSSRimEnableLighting, "受环境主光染色");
                    DrawToggle(_ClarSSRimFallbackFresnel, "无深度图时自动回退菲涅耳");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawSoftShadowSection()
        {
            bool shOn = (_ClarSoftShadowMode != null && _ClarSoftShadowMode.floatValue > 0.5f)
                     || (_ClarUseSSCS != null && _ClarUseSSCS.floatValue > 0.5f);
            string shTxt = _ClarSoftShadowMode != null && _ClarSoftShadowMode.floatValue > 1.5f ? "高画质 PCSS"
                : (_ClarSoftShadowMode != null && _ClarSoftShadowMode.floatValue > 0.5f ? "省电 Eco" : (shOn ? "仅 SSCS" : "已关闭"));
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldShadow, "软阴影 & 接触阴影 (SSCS)", ClarNToonEditorUI.AccentShadow, shOn, shTxt)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentShadow);
            if (_ClarSoftShadowMode != null)
            {
                int prevMode = Mathf.Clamp((int)_ClarSoftShadowMode.floatValue, 0, 2);
                bool prevShMixed = EditorGUI.showMixedValue;
                EditorGUI.showMixedValue = _ClarSoftShadowMode.hasMixedValue;
                EditorGUI.BeginChangeCheck();
                int nextMode = EditorGUILayout.Popup("软阴影档位 (平行/聚光/点光)", prevMode, SoftShadowModeLabels);
                EditorGUI.showMixedValue = prevShMixed;
                if (EditorGUI.EndChangeCheck()) _ClarSoftShadowMode.floatValue = nextMode;
                if (prevMode > 0 || _ClarSoftShadowMode.hasMixedValue)
                {
                    EditorGUI.indentLevel++;
                    if (DrawToggle(_ClarAdaptivePenumbra, "世界光自适应半影") ||
                        (_ClarAdaptivePenumbra != null && _ClarAdaptivePenumbra.hasMixedValue))
                        DrawProp(_ClarPenumbraProfile, "半影部位 (Profile)");
                    DrawProp(_ClarSoftShadowRadius, "软化半径 (Radius)");
                    if (prevMode == 2)
                    {
                        DrawProp(_ClarSoftShadowPenumbra, "近实远虚半影 (Penumbra)");
                        DrawProp(_ClarSoftShadowBias, "遮挡深度偏移 (Bias)");
                    }
                    EditorGUI.indentLevel--;
                }
            }

            EditorGUILayout.Space(2);
            DrawProp(_ClarCastShadowRecv, "主光自阴影 / 场景投影接收强度");
            DrawProp(_ClarCastShadowTint, "自阴影 / 投影染色色调");
            DrawProp(_ClarCastShadowFaceSoft, "脸部防丑鼻影保护 (柔边/抑红边/减轻接触阴影)");
            DrawProp(_ClarCastShadowFaceWarmth, "主光投影暖色洁净保护 (防脸发灰)");
            DrawProp(_ClarCastShadowSharpness, "投射阴影清晰度重塑 (0=写实柔影 / 1=清晰卡通影)");
            bool showEdgeSSS = _ClarCastShadowEdgeSSS != null && _ClarCastShadowEdgeSSS.floatValue > 0.001f;
            DrawProp(_ClarCastShadowEdgeSSS, "投射阴影边缘暖色散射红边强度");
            if (showEdgeSSS)
            {
                DrawProp(_ClarCastShadowEdgeColor, "投射阴影暖色红边色调");
            }
            DrawProp(_ClarCastShadowSatPurify, "投射阴影暗部饱和度提纯 (防发灰)");

            EditorGUILayout.Space(3);
            if (_ClarUseSSCS != null)
            {
                if (DrawToggle(_ClarUseSSCS, "开启屏幕空间微距接触自阴影 (SSCS)") || _ClarUseSSCS.hasMixedValue)
                {
                    EditorGUI.indentLevel++;
                    DrawToggle(_ClarSSCSStable, "稳定接触影 (真实光向)");
                    DrawProp(_ClarSSCSStrength, "微距自阴影强度");
                    DrawProp(_ClarSSCSViewBias, "旧版 SSCS 偏顶视角混合");
                    DrawProp(_ClarSSCSColor, "微距自阴影色调");
                    DrawProp(_ClarSSCSLength, "探测距离 (米)");
                    DrawProp(_ClarSSCSThickness, "深度厚度窗口");
                    DrawProp(_ClarSSCSBias, "起始偏移 (防自遮挡)");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawHairCastShadowSection(Material material)
        {
            bool hsOn = _ClarUseHairShadow != null && _ClarUseHairShadow.floatValue > 0.5f;
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldHairShadow, "刘海阴影 (Stencil 86)", ClarNToonEditorUI.AccentHair, hsOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentHair);
            EditorGUILayout.BeginHorizontal();
            if (GUILayout.Button("设为脸部接收者 (Stencil 86)"))
            {
                ForEachTargetMaterial(material, m =>
                {
                    Undo.RecordObject(m, "Set ClarNToon Face Stencil Receiver");
                    m.SetFloat("_StencilRef", 86f);
                    m.SetFloat("_StencilComp", (float)CompareFunction.Always);
                    m.SetFloat("_StencilPass", (float)StencilOp.Replace);
                    m.SetFloat("_ClarUseHairShadow", 0f);
                    EditorUtility.SetDirty(m);
                });
            }
            if (GUILayout.Button("设为刘海投影者 (Stencil 86)"))
            {
                ForEachTargetMaterial(material, m =>
                {
                    Undo.RecordObject(m, "Set ClarNToon Hair Shadow Caster");
                    m.SetFloat("_ClarUseHairShadow", 1f);
                    m.SetFloat("_ClarHairShadowStencilRef", 86f);
                    EditorUtility.SetDirty(m);
                });
            }
            EditorGUILayout.EndHorizontal();

            if (_ClarUseHairShadow != null)
            {
                if (DrawToggle(_ClarUseHairShadow, "开启刘海投影到脸部 (仅头发材质开启)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarHairShadowStencilRef, "目标脸部 Stencil Ref");
                    DrawProp(_ClarHairShadowColor, "投影色调与浓度 (Alpha)");
                    if (_ClarHairShadowOffset != null)
                    {
                        DrawVector4ComponentSlider(material, "_ClarHairShadowOffset", 2, "手动 X 轴偏移 (左 - / 右 +)", -0.04f, 0.04f);
                        DrawVector4ComponentSlider(material, "_ClarHairShadowOffset", 3, "手动 Y 轴偏移 (下 - / 上 +)", -0.04f, 0.04f);
                        DrawVector4ComponentSlider(material, "_ClarHairShadowOffset", 0, "随主光水平偏移幅度", 0.0f, 0.04f);
                        DrawVector4ComponentSlider(material, "_ClarHairShadowOffset", 1, "随主光竖直偏移幅度", 0.0f, 0.04f);
                    }
                    DrawProp(_ClarHairShadowLightFollow, "跟随主光方向比例");
                    DrawProp(_ClarHairShadowUpClamp, "仰拍/俯拍视角防漂移收紧");
                    DrawProp(_ClarHairShadowDepthBias, "防弧面穿模深度保护 (建议 0.006)");
                    DrawProp(_ClarHairShadowCutoff, "发丝透明裁剪阈值");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawStockingsSection()
        {
            bool stOn = (_ClarUseFabricSheen != null && _ClarUseFabricSheen.floatValue > 0.5f)
                     || (_ClarUseStockings != null && _ClarUseStockings.floatValue > 0.5f);
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldStockings, "布料微绒 & 丝袜轻纱", ClarNToonEditorUI.AccentSpec, stOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentSpec);
            if (_ClarUseFabricSheen != null)
            {
                if (DrawToggle(_ClarUseFabricSheen, "开启布料/毛衣/兽耳微绒柔光 (Charlie Sheen · 零贴图)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarSheenStrength, "微绒柔光强度");
                    DrawProp(_ClarSheenRoughness, "绒毛蓬松度 / 粗糙度 (越大越软绵)");
                    DrawProp(_ClarSheenColor, "微绒高光色调 (HDR)");
                    EditorGUI.indentLevel--;
                }
            }
            EditorGUILayout.Space(3);
            if (_ClarUseStockings != null)
            {
                if (DrawToggle(_ClarUseStockings, "开启丝袜 / 轻纱专项模块 (零贴图即可生效)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarStockingsBlend, "丝袜透肉混合比例");
                    DrawProp(_ClarStockingsPower, "丹尼数 / 透肉收窄指数 (越大越厚)");
                    DrawProp(_ClarStockingsInsideColor, "正面透肉肤色 (Inside)");
                    DrawProp(_ClarStockingsOutsideColor, "边缘厚丝袜色 (Outside)");
                    DrawProp(_ClarStockingsSpecStr, "织物绒毛柔散射高光强度");
                    DrawProp(_ClarStockingsRoughness, "织物高光粗糙度");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawMetalMatCapSection()
        {
            bool mtOn = _ClarUseMetalMatCap != null && _ClarUseMetalMatCap.floatValue > 0.5f;
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldMetalMatCap, "金属 MatCap", ClarNToonEditorUI.AccentSpec, mtOn)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentSpec);
            if (_ClarUseMetalMatCap != null)
            {
                if (DrawToggle(_ClarUseMetalMatCap, "开启金属双色 MatCap (支持零贴图程序化反射)"))
                {
                    EditorGUI.indentLevel++;
                    DrawProp(_ClarMetalStrength, "金属质感总强度");
                    DrawProp(_ClarMetalUseMask, "绑定 lilToon Metallic 贴图遮罩 (共享材质时推荐)");
                    if (DrawToggle(_ClarMetalUseTex, "使用自定义 MatCap 贴图 (关闭=内置程序化金属球)") && _ClarMetalMatCapTex != null)
                    {
                        m_MaterialEditor.TexturePropertySingleLine(new GUIContent("自定义金属 MatCap 贴图"), _ClarMetalMatCapTex);
                    }
                    DrawProp(_ClarMetalScale, "水平拉伸比例");
                    DrawProp(_ClarMetalLightColor, "金属亮部反射色调 (HDR)");
                    DrawProp(_ClarMetalDarkColor, "金属暗部环境色调");
                    DrawProp(_ClarMetalShadowColor, "阴影区金属压暗色调");
                    DrawProp(_ClarMetalSpecMul, "金属高光强度");
                    DrawProp(_ClarMetalSpecPow, "金属高光锐度 (Power)");
                    DrawProp(_ClarMetalTopRange, "顶层卡通硬切阈值");
                    DrawProp(_ClarMetalTopColor, "顶层硬切高光色 (HDR)");
                    EditorGUI.indentLevel--;
                }
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawGTTonemapSection()
        {
            if (_ClarUseGTTonemap == null) return;
            int mode = Mathf.Clamp(Mathf.RoundToInt(_ClarUseGTTonemap.floatValue), 0, TonemapModeLabels.Length - 1);
            bool mixed = _ClarUseGTTonemap.hasMixedValue;
            if (!ClarNToonEditorUI.DrawSectionHeader(ref s_FoldGTTonemap, "高光防爆 & GT 护色", ClarNToonEditorUI.AccentOk, mixed || mode > 0)) return;

            ClarNToonEditorUI.BeginCard(ClarNToonEditorUI.AccentOk);
            bool prevMixed = EditorGUI.showMixedValue;
            EditorGUI.showMixedValue = mixed;
            EditorGUI.BeginChangeCheck();
            int next = EditorGUILayout.Popup("高光处理模式", mixed ? -1 : mode, TonemapModeLabels);
            EditorGUI.showMixedValue = prevMixed;
            if (EditorGUI.EndChangeCheck() && next >= 0)
            {
                m_MaterialEditor.RegisterPropertyChangeUndo("更改高光处理模式");
                _ClarUseGTTonemap.floatValue = next;
            }

            if (_ClarProtectHighlights != null)
                DrawToggle(_ClarProtectHighlights, "保护原材质高光和不受光贴花");
            if (!mixed && mode > 0)
            {
                if (mode == 1)
                    EditorGUILayout.HelpBox("亮度在上限的 0～68% 内原样保留，高光柔和压低，以减少常见 Bloom 阈值下的泛白。自发光 Bloom 完整保留，可用 VRChat 轮盘动画调节材质参数。", MessageType.Info);
                EditorGUI.indentLevel++;
                DrawProp(_ClarBloomGuardLimit, "防爆高光上限（推荐 0.85～0.92）");
                if (mode == 2)
                {
                    DrawProp(_ClarGTStrength, "护色防爆混合强度");
                    DrawProp(_ClarGTLinearStart, "线性保真区上限 (压顶起点)");
                    DrawProp(_ClarGTContrast, "中灰微对比度");
                }
                DrawProp(_ClarGTSatProtect, "动漫高光色度保真");
                EditorGUI.indentLevel--;
            }
            ClarNToonEditorUI.EndCard();
        }

        private void DrawProp(MaterialProperty prop, string label)
        {
            if (prop != null) m_MaterialEditor.ShaderProperty(prop, label);
        }

        // Returns the PRE-CHANGE value so conditional child layouts stay identical between Layout and MouseUp/Repaint events.
        private bool DrawToggle(MaterialProperty prop, string label)
        {
            if (prop == null) return false;
            bool prevVal = prop.floatValue > 0.5f;
            bool prevMixed = EditorGUI.showMixedValue;
            EditorGUI.showMixedValue = prop.hasMixedValue;
            EditorGUI.BeginChangeCheck();
            bool nextVal = EditorGUILayout.Toggle(label, prevVal);
            EditorGUI.showMixedValue = prevMixed;
            if (EditorGUI.EndChangeCheck()) prop.floatValue = nextVal ? 1f : 0f;
            return prevVal;
        }

        private void DrawVector4ComponentSlider(Material fallback, string propName, int compIndex, string label, float min, float max)
        {
            float firstVal = 0f;
            bool hasFirst = false;
            bool mixed = false;
            ForEachTargetMaterial(fallback, m =>
            {
                if (m == null || !m.HasProperty(propName)) return;
                float v = m.GetVector(propName)[compIndex];
                if (!hasFirst) { firstVal = v; hasFirst = true; }
                else if (Mathf.Abs(v - firstVal) > 1e-5f) { mixed = true; }
            });
            if (!hasFirst) return;

            bool prevMixed = EditorGUI.showMixedValue;
            EditorGUI.showMixedValue = mixed;
            EditorGUI.BeginChangeCheck();
            float nextVal = EditorGUILayout.Slider(label, firstVal, min, max);
            EditorGUI.showMixedValue = prevMixed;
            if (EditorGUI.EndChangeCheck())
            {
                ForEachTargetMaterial(fallback, m =>
                {
                    if (m == null || !m.HasProperty(propName)) return;
                    Undo.RecordObject(m, "Edit " + propName);
                    Vector4 vec = m.GetVector(propName);
                    vec[compIndex] = nextVal;
                    m.SetVector(propName, vec);
                    EditorUtility.SetDirty(m);
                });
            }
        }

        private void ForEachTargetMaterial(Material fallback, System.Action<Material> action)
        {
            if (m_MaterialEditor != null && m_MaterialEditor.targets != null && m_MaterialEditor.targets.Length > 0)
            {
                foreach (var obj in m_MaterialEditor.targets)
                {
                    if (obj is Material m) action(m);
                }
            }
            else if (fallback != null)
            {
                action(fallback);
            }
        }

        private static void ApplyCoreLightingPreset(Material m, bool eco)
        {
            ClarNToonStylePresets.ApplyQualityTier(m, eco ? 1 : 2, true);
            var role = ClarNToonStylePresets.DetectRole(m);
            if (role == ClarNToonMaterialRole.Eye || role == ClarNToonMaterialRole.Effect) return;
            m.SetFloat("_ClarSoftShadowRadius", eco ? 2.4f : 3.2f);
            m.SetFloat("_ClarSoftShadowPenumbra", 0.75f);
            m.SetFloat("_ClarSoftShadowBias", 0.004f);
            m.SetFloat("_ClarSSCSLength", 0.06f);
            m.SetFloat("_ClarSSCSThickness", 0.025f);
            m.SetFloat("_ClarSSCSStrength", 0.65f);
            m.SetFloat("_ClarSSCSBias", 0.003f);
            m.SetFloat("_ClarSSRimWidth", 2.4f);
            m.SetFloat("_ClarSSRimThreshold", 0.05f);
            m.SetFloat("_ClarSSRimSoftness", 0.08f);
            m.SetFloat("_ClarSSRimLightDirWeight", 0.85f);
            m.SetFloat("_ClarSSRimFresnelMask", 0.45f);
            m.SetFloat("_ClarSSRimShadowMask", 0.35f);
            m.SetFloat("_ClarSSRimEnableLighting", 0.75f);
            m.SetFloat("_ClarSSRimFallbackFresnel", 1f);
            EditorUtility.SetDirty(m);
        }
    }
}
#endif
