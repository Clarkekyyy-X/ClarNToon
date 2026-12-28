//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Unity-Native Screen-Space Depth & Shared Alpha/Falloff Utilities
// - Standard ComputeScreenPos + Perspective/Orthographic Eye Depth (zero flicker in SceneView, Iso, GameView, Mirrors, VR)
// - VRChat Mirror Mode Guard (_VRChatMirrorMode > 0.5 -> clean Fresnel fallback, zero phantom depth silhouettes in Full-Res Mirrors!)
// - Canonical Premultiplied-Alpha helper (clarGetTransparentAlphaMask) matching stock lilToon LIL_PREMULTIPLY 1:1
// - Shared Physical Stage-Focus Distance Attenuation helper (clarShapeMultiLightFalloff)
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_DEPTH_UTILS_INCLUDED
#define CLARNTOON_DEPTH_UTILS_INCLUDED

// VRChat built-in global mirror flag (0 = normal camera, 1 = VR mirror, 2 = Desktop mirror; defaults to 0 in Unity Editor)
uniform float _VRChatMirrorMode;

float3 clarSafeNormalize(float3 v, float3 fallback)
{
    float lenSq = dot(v, v);
    // Invalid input must not turn into infinity multiplied by zero.
    // A squared length is nonnegative. Unsigned range excludes NaN and infinity
    // even with fast math. Test the strict lower bound before using the result.
    uint first = asuint(1e-8f) + 1u;
    bool valid = (asuint(lenSq) - first) < (0x7F800000u - first);
    return valid ? (v * rsqrt(max(lenSq, 1e-8))) : fallback;
}

// Shift away the sign bit before comparing IEEE-754 magnitudes. This keeps
// both signs of zero valid even when FXC folds abs(0) into negative zero.
bool clarIsFinite1(float x)
{
    return (asuint(x) << 1u) < 0xFF000000u;
}

bool clarIsFinite3(float3 v)
{
    return all((asuint(v) << 1u) < 0xFF000000u);
}

bool clarIsFinite4(float4 v)
{
    return all((asuint(v) << 1u) < 0xFF000000u);
}

// Matches lil_common_frag.hlsl LIL_PREMULTIPLY 1:1 so post-premultiply specular/metal/SSS/tonemap modules
// NEVER leak opaque highlights onto Alpha=0 transparent pixels in Transparent / OnePass / TwoPass shaders!
float clarGetTransparentAlphaMask(float colAlpha)
{
    #if defined(LIL_RENDER) && LIL_RENDER == 2 && !defined(LIL_REFRACTION)
        #if defined(LIL_PASS_FORWARDADD)
            return saturate(colAlpha * _AlphaBoostFA);
        #else
            return saturate(colAlpha);
        #endif
    #else
        return 1.0;
    #endif
}

// Camera-facing normal helper for Cull Off double-sided meshes when stock lilToon _FlipNormal == 0 (default):
// Prevents negative dot(N, V) from saturating to 0.0 and triggering 100% Fresnel/Blush/SSCS across hood/skirt interiors!
float3 clarGetFacingNormal(float3 N, float facing)
{
    #if !defined(LIL_OUTLINE)
        return (facing < 0.0 && _FlipNormal < 0.5) ? -N : N;
    #else
        return N;
    #endif
}

// Snapshot at the reflection hook after shadow and backlight evaluation.
// Keep local normals, unclipped irradiance and capped highlight color distinct.
struct ClarSurface
{
    float3 N, V, L, light, capped;
};

ClarSurface clarSurfaceAtReflection(lilFragData fd)
{
    ClarSurface surf;
    surf.N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0,1,0)), fd.facing);
    surf.V = clarSafeNormalize(fd.V, float3(0,0,1));
    surf.L = clarSafeNormalize(fd.L, float3(0,1,0));
    surf.light = clarIsFinite3(fd.lightColor) ? max(fd.lightColor, 0.0) : 0.0;
    surf.capped = min(surf.light, max(_LightMaxLimit, 0.0));
    return surf;
}

// Returns [0..1] unlit 2nd/3rd decal coverage mask (1.0 = opaque unlit badge/paw/tattoo that must ignore shadows/GI/blush)
float clarGetUnlitDecalMask(float4 clarDecal2nd, float4 clarDecal3rd)
{
    float litKeep = 1.0;
    #if defined(LIL_FEATURE_MAIN2ND) && !defined(LIL_OUTLINE)
        if (_UseMain2ndTex) litKeep *= saturate(1.0 - (clarDecal2nd.a - clarDecal2nd.a * _Main2ndEnableLighting));
    #endif
    #if defined(LIL_FEATURE_MAIN3RD) && !defined(LIL_OUTLINE)
        if (_UseMain3rdTex) litKeep *= saturate(1.0 - (clarDecal3rd.a - clarDecal3rd.a * _Main3rdEnableLighting));
    #endif
    return saturate(1.0 - litKeep);
}

// Shared _ShadowStrengthMask & _UseShadow exclusion helper (protects eye sclera & teeth on merged Face+Eye Booth materials!)
// Respects _ShadowMaskType == 1 (Flat Face normal mode) so flat-masked faces still receive gentle cast shadows properly.
// Set once on entry to BEFORE_RIMSHADE. Like the lilToon lighting
// overrides, this static value is private to the current invocation.
static float clarShadowMask = 0.0;
float clarGetShadowExclusionWeight(float2 uvMain)
{
    #if defined(LIL_FEATURE_SHADOW) && !defined(LIL_LITE) && !defined(LIL_GEM) && !defined(LIL_OUTLINE)
        if (!_UseShadow || _ShadowStrength <= 0.001) return 0.0;
        float w = 1.0;
        #if defined(LIL_FEATURE_ShadowStrengthMask)
            float4 clarSsm = LIL_SAMPLE_2D(_ShadowStrengthMask, lil_sampler_linear_repeat, uvMain);
            if (_ShadowMaskType == 0)      w *= saturate(clarSsm.r);
            else if (_ShadowMaskType == 2) w *= saturate(clarSsm.a);
        #endif
        return saturate(w);
    #elif defined(LIL_LITE) && !defined(LIL_OUTLINE)
        return _UseShadow ? 1.0 : 0.0;
    #elif !defined(LIL_FEATURE_SHADOW) && !defined(LIL_LITE) && !defined(LIL_GEM) && !defined(LIL_OUTLINE)
        // lilToon's build optimizer only strips LIL_FEATURE_SHADOW when _UseShadow == 0 across all avatar materials & clips!
        return 0.0;
    #else
        return 1.0;
    #endif
}

// Shared stage-focus distance attenuation shaper (used by ForwardAdd body, 4-Vertex-Lights, and ForwardAdd Outline!)
float clarShapeMultiLightFalloff(float rawDistAtten, float focus)
{
    float d = max(rawDistAtten, 0.0);
    float f = saturate(focus);
    if (f <= 0.001 || d <= 1e-5) return d;

    float shaped = pow(saturate(d), lerp(1.0, 2.05, f)) * lerp(1.0, 1.32, f);
    return (d > 1.0) ? (d * lerp(1.0, 1.32, f)) : shaped;
}

//------------------------------------------------------------------------------------------------------------------------------
// Single Source of Truth for Stock lilToon Smoothness & Metallic Map Sampling (Editor & Build-Optimized Parity!)
// When lilToon's build optimizer strips LIL_FEATURE_REFLECTION (because stock _UseReflection == 0), lil_common_input_base.hlsl
// omits _Smoothness, _Metallic, _SmoothnessTex_ST, and _MetallicGlossMap_ST even while ShaderLab Properties still bind them.
// Re-declaring those exact uniforms here guarantees 100% identical Editor-vs-Build results across MatCap, GGX, IBL, and LTCGI.
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_BRP) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD)) && !defined(LIL_LITE) && !defined(LIL_OUTLINE)
    #if !defined(LIL_MULTI)
        #if !defined(LIL_FEATURE_REFLECTION)
            float4 _MetallicGlossMap_ST;
            float  _Metallic;
        #endif
        #if !defined(LIL_FEATURE_REFLECTION) && !defined(LIL_REFRACTION_BLUR2)
            float4 _SmoothnessTex_ST;
        #endif
        #if !defined(LIL_FEATURE_REFLECTION) && !defined(LIL_GEM) && !defined(LIL_REFRACTION_BLUR2)
            float  _Smoothness;
        #endif
    #else
        #if !defined(LIL_MULTI_INPUTS_REFLECTION)
            float4 _MetallicGlossMap_ST;
            float  _Metallic;
        #endif
        #if !defined(LIL_MULTI_INPUTS_REFLECTION) && !defined(LIL_REFRACTION_BLUR2)
            float4 _SmoothnessTex_ST;
        #endif
        #if !defined(LIL_MULTI_INPUTS_REFLECTION) && !defined(LIL_GEM) && !defined(LIL_REFRACTION_BLUR2)
            float  _Smoothness;
        #endif
    #endif

float clarSampleLilSmoothness(float2 uvMain)
{
    #if defined(LIL_FEATURE_SmoothnessTex)
        float mapSmooth = saturate(LIL_SAMPLE_2D_ST(_SmoothnessTex, sampler_MainTex, uvMain).r);
    #else
        float mapSmooth = 1.0; // Unassigned _SmoothnessTex defaults to "white" in ShaderLab Properties
    #endif
    return saturate(mapSmooth * saturate(_Smoothness));
}

// When fallbackIfZero >= 0 and _Metallic <= 0.001, uses fallbackIfZero (artist ergonomics for MatCap / IBL);
// when fallbackIfZero < 0, multiplies strictly by saturate(_Metallic) (LTCGI dielectric/metal separation).
float clarSampleLilMetallic(float2 uvMain, float fallbackIfZero)
{
    #if defined(LIL_FEATURE_MetallicGlossMap)
        float mapMetal = saturate(LIL_SAMPLE_2D_ST(_MetallicGlossMap, sampler_MainTex, uvMain).r);
    #else
        float mapMetal = 1.0; // Unassigned _MetallicGlossMap defaults to "white" in ShaderLab Properties
    #endif
    float scale = (fallbackIfZero >= 0.0 && _Metallic <= 0.001) ? saturate(fallbackIfZero) : saturate(_Metallic);
    return saturate(mapMetal * scale);
}
#endif

float clarWorldToEyeDepth(float3 positionWS)
{
    return max(-lilTransformWStoVS(positionWS).z, 1e-4);
}

float2 clarWorldToScreenUV(float3 positionWS)
{
    float4 clipPos = lilTransformWStoCS(positionWS);
    #if defined(LIL_BRP)
        float4 screenPos = ComputeScreenPos(clipPos);
        return screenPos.xy / max(screenPos.w, 1e-5);
    #else
        float2 ndc = clipPos.xy / max(clipPos.w, 1e-5);
        float2 uv = ndc * 0.5 + 0.5;
        #if UNITY_UV_STARTS_AT_TOP
            if (_ProjectionParams.x < 0.0) uv.y = 1.0 - uv.y;
        #endif
        return uv;
    #endif
}

bool clarIsSkyDepth(float rawDepth)
{
    #if UNITY_REVERSED_Z
        return rawDepth <= 0.00001;
    #else
        return rawDepth >= 0.99999;
    #endif
}

#if defined(UNITY_SINGLE_PASS_STEREO)
// Both eyes are fixed cbuffer slots. Avoid FXC relative indexing across a
// divergent early return in the large ForwardBase depth and lighting path.
float4 clarStereoEyeRect()
{
    return unity_StereoEyeIndex == 0 ? unity_StereoScaleOffset[0] : unity_StereoScaleOffset[1];
}

// _ScreenParams can report the full double-wide atlas. Multiplying the
// inset by the eye scale again would leave only 0.275 texels at the seam.
float4 clarStereoSampleBounds()
{
    float4 eye = clarStereoEyeRect();
    float2 pad = min(eye.xy * 0.5, max(1e-4, 0.55 / max(LIL_SCREENPARAMS.xy, 1.0)));
    return float4(eye.zw + pad, eye.zw + eye.xy - pad);
}
#endif

float2 clarScaleStereoUVOffset(float2 uvOffset)
{
    #if defined(UNITY_SINGLE_PASS_STEREO)
        uvOffset *= clarStereoEyeRect().xy;
    #endif
    return uvOffset;
}

bool clarIsInsideStereoEyeUV(float2 uv)
{
    #if defined(UNITY_SINGLE_PASS_STEREO)
        float4 bounds = clarStereoSampleBounds();
        return all(uv > bounds.xy) && all(uv < bounds.zw);
    #else
        return (uv.x > 0.001 && uv.x < 0.999 && uv.y > 0.001 && uv.y < 0.999);
    #endif
}

float2 clarClampStereoUV(float2 screenUV)
{
    float2 uv = saturate(screenUV);
    #if defined(UNITY_SINGLE_PASS_STEREO)
        float4 bounds = clarStereoSampleBounds();
        uv = clamp(uv, bounds.xy, bounds.zw);
    #endif
    return uv;
}

float clarSampleRawDepthUV(float2 screenUV)
{
    float2 uv = clarClampStereoUV(screenUV);
    #if defined(UNITY_STEREO_INSTANCING_ENABLED) || defined(UNITY_STEREO_MULTIVIEW_ENABLED)
        return LIL_SAMPLE_2D_ARRAY_LOD(_CameraDepthTexture, lil_sampler_linear_clamp, uv, (float)unity_StereoEyeIndex, 0).r;
    #else
        return LIL_SAMPLE_2D_LOD(_CameraDepthTexture, lil_sampler_linear_clamp, uv, 0).r;
    #endif
}

float clarRawDepthToEye(float rawDepth)
{
    if (clarIsSkyDepth(rawDepth)) return 10000.0;
    #if defined(LIL_BRP)
        // Orthographic cameras (Unity SceneView Iso / Ortho photo cams) store linear depth rather than perspective Z!
        if (unity_OrthoParams.w > 0.5)
        {
            #if defined(UNITY_REVERSED_Z)
                return lerp(_ProjectionParams.z, _ProjectionParams.y, rawDepth);
            #else
                return lerp(_ProjectionParams.y, _ProjectionParams.z, rawDepth);
            #endif
        }
        return LinearEyeDepth(rawDepth);
    #else
        return LinearEyeDepth(rawDepth, _ZBufferParams);
    #endif
}

float clarSampleEyeDepthUV(float2 screenUV)
{
    return clarRawDepthToEye(clarSampleRawDepthUV(screenUV));
}

// Robust depth-texture presence check:
// Rejects VRChat Mirrors (_VRChatMirrorMode > 0.5, where _CameraDepthTexture holds main-camera depth even at Full-Res!)
// and dummy 1x1/4x4 buffers while tolerating <=4px HiDPI/SceneView rounding.
bool clarHasDepthTex()
{
    if (!clarIsFinite1(_VRChatMirrorMode) || _VRChatMirrorMode > 0.5) return false;
    #if defined(LIL_BRP) && !defined(SHADER_API_GLES) && !defined(SHADER_API_GLES3) && !defined(SHADER_API_WEBGL)
        uint w = 0, h = 0;
        #if defined(UNITY_STEREO_INSTANCING_ENABLED) || defined(UNITY_STEREO_MULTIVIEW_ENABLED)
            uint el = 0;
            _CameraDepthTexture.GetDimensions(w, h, el);
            if (el <= unity_StereoEyeIndex) return false;
        #else
            _CameraDepthTexture.GetDimensions(w, h);
        #endif
        if (w <= 16 || h <= 16) return false;
        float scrW = max(LIL_SCREENPARAMS.x, 1.0);
        float scrH = max(LIL_SCREENPARAMS.y, 1.0);
        float tolW = max(16.0, scrW * 0.05);
        float tolH = max(16.0, scrH * 0.05);
        bool matchSingleEye = (abs((float)w - scrW) <= tolW);
        #if defined(UNITY_SINGLE_PASS_STEREO)
            matchSingleEye = matchSingleEye || abs((float)w - scrW * 2.0) <= tolW * 2.0;
        #endif
        return matchSingleEye && (abs((float)h - scrH) <= tolH);
    #else
        return LIL_ENABLED_DEPTH_TEX;
    #endif
}

// Shared by the two forward passes. Keep legacy sampling (including SSRim) independent.
float clarFiniteUnit(float x)
{
    return clarIsFinite1(x) ? saturate(x) : 0.0;
}

bool clarUnifiedLighting()
{
    return clarFiniteUnit(_ClarUnifiedLighting) > 0.5;
}

#if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE)
// The vertex stage still owns availability. Never write back to lilToon's gain or
// enable its flat sum alongside reconstruction. The floor can be used alone.
float clarVertexLightGain()
{
    float gain = clarIsFinite1(_VertexLightStrength) ? max(_VertexLightStrength, 0.0) : 0.0;
    if (_ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5 && _ClarVertexLightFloor > 0.0)
        gain = max(gain, clarFiniteUnit(_ClarVertexLightFloor));
    return gain;
}
#endif

// Fragment-local data. xyz = world direction / nonnegative RGB.
// ray.w keeps physical attenuation for SSCS, color.w the artistic falloff.
// Outline runs in its own pass. ForwardAdd never reads the four BRP lights.
struct ClarVertexLightCache
{
    float4 ray[4];
    float4 color[4];
    float available;
    float gain;
};

ClarVertexLightCache clarBuildVertexLights(float3 positionWS, float available)
{
    ClarVertexLightCache lights = (ClarVertexLightCache)0;
    #if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE)
        // In Unity the flag arrives via an interpolator. A single return keeps
        // both arrays completely defined when the branch stays dynamic in FXC.
        UNITY_BRANCH
        if (available >= 0.5 && (_ClarUseSSCS >= 0.5 ||
            (_ClarUseMultiLight >= 0.5 && _ClarAddLightVertexPerPixel >= 0.5)))
        {
            lights.available = 1.0;
            lights.gain = clarVertexLightGain();
            float4 x = unity_4LightPosX0 - positionWS.x;
            float4 y = unity_4LightPosY0 - positionWS.y;
            float4 z = unity_4LightPosZ0 - positionWS.z;
            float4 d2 = max(x*x + y*y + z*z, 1e-5);
            float4 invD = rsqrt(d2);
            float4 scaled = d2 * max(unity_4LightAtten0, 0.0);
            float4 raw = saturate(saturate((25.0 - scaled) * 0.111375) / (0.987725 + scaled));
            float f = clarFiniteUnit(_ClarAddLightFalloff);
            float4 shaped = raw;
            if (f > 0.001)
                shaped = (raw <= 1e-5) ? raw : pow(max(raw, 1e-5), lerp(1.0, 2.05, f)) * lerp(1.0, 1.32, f);
            [unroll]
            for (int i = 0; i < 4; ++i)
            {
                float3 dir = float3(x[i], y[i], z[i]) * invD[i];
                float3 rgb = unity_LightColor[i].rgb;
                bool valid = clarIsFinite4(float4(dir, unity_4LightAtten0[i])) && clarIsFinite3(rgb);
                lights.ray[i] = valid ? float4(dir, raw[i]) : 0.0;
                lights.color[i] = valid ? float4(max(rgb, 0.0), shaped[i]) : 0.0;
            }
        }
    #endif
    return lights;
}

bool clarPorcelainEnabled()
{
    #if defined(LIL_BRP) && !defined(LIL_OUTLINE) && !defined(UNITY_COLORSPACE_GAMMA) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD))
        return clarFiniteUnit(_ClarUsePorcelainSkin) > 0.5;
    #else
        return false;
    #endif
}

#if defined(LIL_BRP) && !defined(LIL_PASS_FORWARDADD) && !defined(LIL_OUTLINE)
// ComputeScreenPos already packs double-wide UVs. Keep a full texel inside the current eye.
float clarEyeBorderFade(float2 uv)
{
    #if defined(UNITY_SINGLE_PASS_STEREO)
        float4 rect = clarStereoEyeRect();
        uv = (uv - rect.zw) / max(rect.xy, float2(1e-4, 1e-4));
    #endif
    float2 edgePx = min(uv, 1.0 - uv) * LIL_SCREENPARAMS.xy;
    return smoothstep(1.0, 8.0, min(edgePx.x, edgePx.y));
}

float clarPixelFootprint(float eyeZ)
{
    float scale = unity_OrthoParams.w > 0.5 ? 1.0 : eyeZ;
    return clamp(2.0 * scale / max(abs(UNITY_MATRIX_P._m11) * LIL_SCREENPARAMS.y, 1e-4), 0.0001, 0.02);
}

// Fail closed on mirrors, oblique clips, wrong array slices and dummy/stale depth.
// Do not use a second camera's depth to infer occlusion or to blur across a silhouette.
bool clarDepthViewValid()
{
    if (!clarIsFinite1(_VRChatMirrorMode) || _VRChatMirrorMode > 0.5 ||
        !clarIsFinite4(_ProjectionParams) || !clarIsFinite4(LIL_SCREENPARAMS) ||
        _ProjectionParams.z <= _ProjectionParams.y ||
        abs(UNITY_MATRIX_P._m20) + abs(UNITY_MATRIX_P._m21) > 1e-5) return false;
    #if defined(SHADER_API_D3D11)
        uint w, h;
        #if defined(UNITY_STEREO_INSTANCING_ENABLED) || defined(UNITY_STEREO_MULTIVIEW_ENABLED)
            uint layers;
            _CameraDepthTexture.GetDimensions(w, h, layers);
            if (layers < 2u || (uint)unity_StereoEyeIndex >= layers) return false;
        #else
            _CameraDepthTexture.GetDimensions(w, h);
        #endif
        if (w <= 16u || h <= 16u) return false;
        float2 size = float2((float)w, (float)h);
        float2 expected = LIL_SCREENPARAMS.xy;
        #if defined(UNITY_SINGLE_PASS_STEREO)
            // Depending on backend, _ScreenParams may describe one eye or the atlas.
            if (abs(size.x - expected.x * 2.0) < abs(size.x - expected.x)) expected.x *= 2.0;
        #endif
        return all(abs(size - expected) <= max(expected * 0.01, 4.0));
    #else
        return clarHasDepthTex();
    #endif
}

bool clarTryEyeDepth(float2 uv, out float eyeZ)
{
    eyeZ = 0.0;
    if (!clarIsInsideStereoEyeUV(uv)) return false;
    float raw = clarSampleRawDepthUV(uv);
    if (!clarIsFinite1(raw) || raw <= 0.0 || raw >= 1.0 || clarIsSkyDepth(raw)) return false;
    eyeZ = clarRawDepthToEye(raw);
    return clarIsFinite1(eyeZ) && eyeZ > _ProjectionParams.y && eyeZ < _ProjectionParams.z;
}

float clarReceiverConfidence(float2 uv, float eyeZ, float footprint, out float sceneZ)
{
    sceneZ = eyeZ;
    if (!clarIsFinite1(eyeZ) || !clarIsFinite1(footprint) || !clarDepthViewValid()) return 0.0;
    float border = clarEyeBorderFade(uv);
    if (border <= 0.0) return 0.0;
    if (!clarTryEyeDepth(uv, sceneZ)) return 0.0;
    #if LIL_RENDER == 2
        float tolerance = clamp(footprint * 1.25, 0.0008, 0.0030);
    #else
        float tolerance = clamp(footprint * 3.0, 0.002, 0.018);
    #endif
    return border * (1.0 - smoothstep(0.25 * tolerance, tolerance, abs(sceneZ - eyeZ)));
}
#endif

#endif // CLARNTOON_DEPTH_UTILS_INCLUDED
