//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon High-Quality Dual-Tier Soft Shadow & Anime Cast-Shadow Engine (clar_soft_shadow.hlsl)
//   - High Mode: 16-tap Depth-Aware Bilateral Rotated Vogel PCF (Directional), 8+16-tap Lite PCSS (Spot), 12-tap Vogel Disk (Point)
//   - Slope-Scale Grazing-Angle Anti-Acne Guard (eliminates dark shadowmap stripes across cloth folds & curved cheeks)
//   - Sigmoid Anime Shadow Clarity Reshaping (_ClarCastShadowSharpness: denoises blocky shadowmaps FIRST, then sculpts crisp cel curves!)
//   - Cast-Shadow Terminator Warm SSS Red/Coral Band (_ClarCastShadowEdgeSSS + _ClarCastShadowEdgeColor) + Anti-Mud Saturation Purify
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_SOFT_SHADOW_INCLUDED
#define CLARNTOON_SOFT_SHADOW_INCLUDED

static const float CLARNTOON_PI = 3.14159265359;
static const float CLARNTOON_GOLDEN_ANGLE = 2.39996322973;

// Public Jorge Jimenez (2014) Interleaved Gradient Noise
float clarInterleavedGradientNoise(float2 pixelPos)
{
    return frac(52.9829189 * frac(dot(pixelPos, float2(0.06711056, 0.00583715))));
}

float2 clarVogelDiskSample(int sampleIndex, int sampleCount, float phi)
{
    float r = sqrt(((float)sampleIndex + 0.5) / (float)sampleCount);
    float theta = (float)sampleIndex * CLARNTOON_GOLDEN_ANGLE + phi;
    float s, c;
    sincos(theta, s, c);
    return float2(c, s) * r;
}

// Smooth Sigmoid shadow-clarity reshaping (shared by ForwardBase main shadows & ForwardAdd local shadows!):
// sharpness = 0 -> untouched silky soft penumbra; sharpness = 1 -> crisp, anti-aliased cel shadow boundary!
float clarReshapeCastShadow(float rawAtten, float sharpness)
{
    float s = saturate(rawAtten);
    float k = saturate(sharpness);
    if (k <= 0.001) return s;

    // Smooth Sigmoid curve centered at 0.50 (re-normalized exactly to [0..1] so pure 0 stays 0 and pure 1 stays 1!)
    float slope = lerp(1.0, 11.0, k * k);
    float halfSpan = rcp(1.0 + exp(-0.5 * slope)) - 0.5;
    float sig = (rcp(1.0 + exp(-(s - 0.5) * slope)) - 0.5) / max(halfSpan, 1e-4) * 0.5 + 0.5;
    return lerp(s, saturate(sig), k);
}

float clarGetCastShadowFaceSoft()
{
    return clarIsFinite1(_ClarCastShadowFaceSoft) ? saturate(_ClarCastShadowFaceSoft) : 0.0;
}

#if defined(LIL_BRP)

bool clarUseAdaptivePenumbra()
{
    #if defined(SHADER_API_D3D11) && !defined(LIL_OUTLINE)
        return clarFiniteUnit(_ClarAdaptivePenumbra) > 0.5 &&
            clarIsFinite1(_ClarSoftShadowMode) && clarIsFinite1(_ClarSoftShadowRadius) &&
            clarIsFinite1(_ClarSoftShadowPenumbra) && clarIsFinite1(_ClarSoftShadowBias);
    #else
        return false;
    #endif
}

// Radius multiplier and receiver depth tolerance. Material choice is explicit even on unlit hair/cloth presets.
float2 clarPenumbraProfile()
{
    float p = clarIsFinite1(_ClarPenumbraProfile) ? _ClarPenumbraProfile : 0.0;
    if (p > 1.5) return float2(0.72, 0.62);
    if (p > 0.5) return float2(1.16, 1.18);
    return float2(1.0, 1.0);
}

float clarReceiverSlope(float3 meshNormal, float3 toLight)
{
    float normSq = dot(meshNormal, meshNormal) * dot(toLight, toLight);
    if (!clarIsFinite1(normSq) || normSq < 1e-8) return 0.0;
    float cosine = saturate(abs(dot(meshNormal, toLight)) * rsqrt(max(normSq, 1e-8)));
    return 1.0 - cosine;
}

// Dynamic non-lightmapped objects in Distance Shadowmask (e.g., Queue 3000 Transparent hair/clothes/outlines with LPPV,
// or GPU-instanced objects) receive neither SHADOWS_SHADOWMASK nor LIGHTMAP_SHADOW_MIXING nor SHADOWS_SCREEN (UnityShadowLibrary.cginc:271-276).
// Enable safe baked-occlusion resolution whenever LPPV or instanced SHC.w is supported (zero-cost early-out when unity_OcclusionMaskSelector == 0!).
#if !defined(LIGHTMAP_ON) && (UNITY_LIGHT_PROBE_PROXY_VOLUME || (defined(UNITY_INSTANCING_ENABLED) && defined(UNITY_USE_SHCOEFFS_ARRAYS)))
    #define CLARNTOON_HAS_DYN_BAKED_OCC 1
#endif

// Safe Forward-rendering dynamic-object baked occlusion sampler (0 extra unity_ShadowMask slots on !LIGHTMAP_ON!):
//   - Guards against unity_OcclusionMaskSelector == (0,0,0,0) (e.g., realtime-only directional light in a Shadowmask scene -> returns 1.0, never false black!)
//   - Samples LPPV 3D probe occlusion when unity_ProbeVolumeParams.x == 1.0
//   - Preserves unity_SHC.w for GPU instancing
//   - Returns 1.0 for standard non-LPPV Light Probes in Forward where Unity C++ already attenuates _LightColor0 on CPU
//     (avoids Deferred-only unity_ProbesOcclusion which can be zeroed (0,0,0,0) in Forward and cause false-shadowing!)
float clarSampleDynamicBakedOcclusion(float3 positionWS)
{
    float maskSum = dot(unity_OcclusionMaskSelector, float4(1.0, 1.0, 1.0, 1.0));
    if (maskSum <= 1e-4)
    {
        return 1.0;
    }

    #if UNITY_LIGHT_PROBE_PROXY_VOLUME
        if (unity_ProbeVolumeParams.x == 1.0)
        {
            return saturate(dot(LPPV_SampleProbeOcclusion(positionWS), unity_OcclusionMaskSelector));
        }
    #endif

    #if defined(UNITY_INSTANCING_ENABLED) && defined(UNITY_USE_SHCOEFFS_ARRAYS)
        return saturate(unity_SHC.w);
    #else
        return 1.0;
    #endif
}

//------------------------------------------------------------------------------------------------------------------------------
// Stereo-Safe Zero-Gradient Screen-Space Shadow Sampler (eliminates D3D11 gradient-in-loop warning X3570!)
//------------------------------------------------------------------------------------------------------------------------------
#if !defined(LIL_PASS_FORWARDADD) && defined(SHADOWS_SCREEN) && !defined(UNITY_NO_SCREENSPACE_SHADOWS)
float clarSampleScreenShadowLod(float2 uv)
{
    #if defined(UNITY_STEREO_INSTANCING_ENABLED) || defined(UNITY_STEREO_MULTIVIEW_ENABLED)
        return UNITY_SAMPLE_TEX2DARRAY_LOD(_ShadowMapTexture, float3(uv, (float)unity_StereoEyeIndex), 0.0).r;
    #else
        return tex2Dlod(_ShadowMapTexture, float4(uv, 0.0, 0.0)).r;
    #endif
}
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Path A: Directional Light Shadow Sampler (ForwardBase, SHADOWS_SCREEN, !LIGHTMAP_ON — desktop screen-space AND mobile native-depth!)
//------------------------------------------------------------------------------------------------------------------------------
#if !defined(LIL_PASS_FORWARDADD) && defined(SHADOWS_SCREEN) && !defined(LIGHTMAP_ON)
// Lightweight 1-tap directional shadow + dynamic baked occlusion mixer (used by Outline pass so dynamic outlines never bind unity_ShadowMask
// and never read corrupted half-precision _ShadowCoord on UNITY_NO_SCREENSPACE_SHADOWS!)
float clarSampleOutlineDirectionalShadow(float3 positionWS)
{
    float zDist = dot(_WorldSpaceCameraPos.xyz - positionWS, UNITY_MATRIX_V[2].xyz);
    float fadeDist = UnityComputeShadowFadeDistance(positionWS, zDist);
    float rtToBakedFade = UnityComputeShadowFade(fadeDist);
    float bakedOcc = clarSampleDynamicBakedOcclusion(positionWS);
    if (rtToBakedFade >= 0.999)
    {
        return bakedOcc;
    }
    #if !defined(UNITY_NO_SCREENSPACE_SHADOWS)
        float rawCenter = clarSampleScreenShadowLod(clarClampStereoUV(clarWorldToScreenUV(positionWS)));
    #else
        float rawCenter = unitySampleShadow(mul(unity_WorldToShadow[0], unityShadowCoord4(positionWS, 1.0)));
    #endif
    return UnityMixRealtimeAndBakedShadows(rawCenter, bakedOcc, rtToBakedFade);
}

#if !defined(UNITY_NO_SCREENSPACE_SHADOWS) && !defined(LIL_OUTLINE)
// BRP directional data is visibility, not blocker depth. A steep, binary transition
// keeps a tight contact kernel. Soft intermediate values permit a wider filter.
float clarAdaptiveDirectional(float2 uv, float2 pixel, float3 ws, float3 meshNormal, float center)
{
    float eyeZ = clarWorldToEyeDepth(ws);
    if (!clarIsFinite1(eyeZ) || !clarIsFinite1(center) || !clarIsInsideStereoEyeUV(uv)) return center;
    float footprint = clarPixelFootprint(eyeZ);
    float sceneZ;
    float trust = clarReceiverConfidence(uv, eyeZ, footprint, sceneZ);
    #if LIL_RENDER == 2
        if (trust <= 0.001) return center;
    #endif
    float slope = clarReceiverSlope(meshNormal, _WorldSpaceLightPos0.xyz);
    float2 profile = clarPenumbraProfile();
    float focus = clamp(0.00165 / max(footprint, 1e-4), 0.55, 1.85);
    float radius = clamp(_ClarSoftShadowRadius, 0.0, 10.0) * profile.x * focus;
    float depthSpan = profile.y * clamp(footprint * (3.0 + radius), 0.002, 0.035);
    float2 texel = clarScaleStereoUVOffset(rcp(max(LIL_SCREENPARAMS.xy, 1.0)));
    float angle = clarInterleavedGradientNoise(floor(pixel)) * (2.0 * CLARNTOON_PI);
    float sn, cs;
    sincos(angle, sn, cs);
    float2 axis = float2(cs, sn);
    float2 ring = axis;
    float lo = center, hi = center;
    float partial = 0.0;
    float probeRadius = clamp(radius * 0.6, 0.5, 2.0);
    [loop]
    for (int j = 0; j < 4; ++j)
    {
        float2 probeUV = uv + ring * texel * probeRadius;
        ring = float2(-ring.y, ring.x);
        if (!clarIsInsideStereoEyeUV(probeUV)) continue;
        float probe = clarSampleScreenShadowLod(probeUV);
        if (!clarIsFinite1(probe)) continue;
        probe = saturate(probe);
        lo = min(lo, probe);
        hi = max(hi, probe);
        partial += probe * (1.0 - probe);
    }
    float hard = smoothstep(0.30, 0.94, hi - lo) * (1.0 - saturate(partial));
    float spread = saturate(0.32 + 0.68 * partial + center * (1.0 - center) - 0.54 * hard);
    float sizePx = radius * lerp(0.52, 1.0 + clamp(_ClarSoftShadowPenumbra, 0.0, 2.0), spread);
    sizePx = lerp(min(sizePx, 1.15), min(sizePx, 12.0), trust);
    float sum = center * 0.85;
    float total = 0.85;
    int taps = _ClarSoftShadowMode > 1.5 ? 12 : 4;
    float invTaps = _ClarSoftShadowMode > 1.5 ? (1.0 / 12.0) : 0.25;
    // Golden angle recurrence uses one sincos per pixel, including the probe ring.
    [loop]
    for (int i = 0; i < taps; ++i)
    {
        float r2 = ((float)i + 0.5) * invTaps;
        float2 sampleUV = uv + axis * (sqrt(r2) * sizePx) * texel;
        axis = axis * -0.73736888 + float2(-axis.y, axis.x) * 0.67549029;
        if (!clarIsInsideStereoEyeUV(sampleUV)) continue;
        float w = 1.0 - 0.48 * r2;
        if (trust > 0.001)
        {
            float sampleZ;
            if (!clarTryEyeDepth(sampleUV, sampleZ)) continue;
            w *= 1.0 - smoothstep(depthSpan * 0.20, depthSpan, abs(sampleZ - sceneZ));
        }
        float visibility = clarSampleScreenShadowLod(sampleUV);
        if (!clarIsFinite1(visibility)) continue;
        sum += saturate(visibility) * w;
        total += w;
    }
    float pcf = sum / max(total, 1e-4);
    // No receiver Z is available on a resolved screen map. Only relax narrow grazing acne within sampled bounds.
    float relief = slope * slope * saturate(_ClarSoftShadowBias * 80.0) * (1.0 - hard);
    pcf += min(max(hi - pcf, 0.0), 0.15) * relief;
    #if LIL_RENDER == 2
        return lerp(center, saturate(pcf), trust);
    #else
        return lerp(center, saturate(pcf), clarEyeBorderFade(uv));
    #endif
}
#endif

float clarSampleDirectionalSoftShadow(float4 shadowCoord, float4 positionCS, float3 positionWS, float3 meshNormal, out float outRtAtten, out float outBakedOcc, out float outRtFade)
{
    float zDist = dot(_WorldSpaceCameraPos.xyz - positionWS, UNITY_MATRIX_V[2].xyz);
    float fadeDist = UnityComputeShadowFadeDistance(positionWS, zDist);
    float rtToBakedFade = UnityComputeShadowFade(fadeDist);
    float bakedOcc = clarSampleDynamicBakedOcclusion(positionWS);
    outBakedOcc = bakedOcc;
    outRtFade = rtToBakedFade;

    // Beyond realtime shadow distance, realtime contributes 0 in both Shadowmask and Distance Shadowmask -> skip all shadow fetches!
    if (rtToBakedFade >= 0.999)
    {
        outRtAtten = 1.0;
        return bakedOcc;
    }

    #if defined(UNITY_NO_SCREENSPACE_SHADOWS)
        // Mobile / Quest / OpenGLES native-depth path: compute shadow coord directly from positionWS (immune to half-precision atlas UV _ShadowCoord!)
        float rtNative = unitySampleShadow(mul(unity_WorldToShadow[0], unityShadowCoord4(positionWS, 1.0)));
        outRtAtten = saturate(rtNative);
        return UnityMixRealtimeAndBakedShadows(rtNative, bakedOcc, rtToBakedFade);
    #else
        // Always derive screen UV via ComputeScreenPos(positionWS) rather than shadowCoord.xy / shadowCoord.w:
        // under SHADOWS_SHADOWMASK (AutoLight.cginc:132), shadowCoord.xy holds lightmapUV (0,0) instead of screenPos!
        float2 centerUV = clarWorldToScreenUV(positionWS);
        float2 baseUV = centerUV;
        float rawCenter = clarSampleScreenShadowLod(clarClampStereoUV(baseUV));
        rawCenter = clarIsFinite1(rawCenter) ? saturate(rawCenter) : 1.0;

        bool skipSoftPcf = (_ClarSoftShadowMode < 0.5 || _ClarSoftShadowRadius <= 0.001 || _ClarCastShadowRecv <= 0.001);
        #if defined(LIL_FEATURE_SHADOW) && defined(LIL_FEATURE_RECEIVE_SHADOW) && !defined(LIL_LITE) && !defined(LIL_GEM)
            float clarMaxShadowRecv = max(_ShadowReceive, _Shadow2ndReceive);
            #if defined(LIL_FEATURE_SHADOW_3RD)
                clarMaxShadowRecv = max(clarMaxShadowRecv, _Shadow3rdReceive);
            #endif
            if (!_UseShadow || clarMaxShadowRecv <= 0.001) skipSoftPcf = true;
        #endif
        if (skipSoftPcf)
        {
            outRtAtten = saturate(rawCenter);
            return UnityMixRealtimeAndBakedShadows(rawCenter, bakedOcc, rtToBakedFade);
        }

        #if !defined(LIL_OUTLINE)
            UNITY_BRANCH
            if (clarUseAdaptivePenumbra())
            {
                float v = clarAdaptiveDirectional(centerUV, positionCS.xy, positionWS, meshNormal, rawCenter);
                outRtAtten = clarIsFinite1(v) ? saturate(v) : 1.0;
                return UnityMixRealtimeAndBakedShadows(outRtAtten, bakedOcc, rtToBakedFade);
            }
        #endif

        float2 invScreen = rcp(max(LIL_SCREENPARAMS.xy, float2(1.0, 1.0)));

        float fragEyeDepth = clarWorldToEyeDepth(positionWS);
        bool hasDepth = clarHasDepthTex() && clarIsInsideStereoEyeUV(centerUV);
        float centerEyeDepth = hasDepth ? clarSampleEyeDepthUV(centerUV) : fragEyeDepth;
        hasDepth = hasDepth && clarIsFinite1(centerEyeDepth);

        // Resolution & distance adaptive pixel radius so softness feels consistent at close-up and mid-range.
        float resScale = LIL_SCREENPARAMS.y / 1080.0;
        float distScale = (_ClarSoftShadowMode > 1.5) ? clamp(1.35 / max(fragEyeDepth, 0.50), 0.65, 1.85) : 1.0;
        float penumbraScale = (_ClarSoftShadowMode > 1.5) ? (1.0 + _ClarSoftShadowPenumbra * 1.15) : 1.0;
        float pixelRadius = _ClarSoftShadowRadius * 1.65 * resScale * distScale * penumbraScale;

        // High Mode upgraded to 16-tap Depth-Aware Bilateral Vogel Disk for ultra-clean denoising before Sigmoid reshaping!
        int sampleCount = (_ClarSoftShadowMode > 1.5) ? 16 : 6;
        float phi = clarInterleavedGradientNoise(positionCS.xy) * (2.0 * CLARNTOON_PI);

        // Distance-adapted bilateral sensitivity stops shadows leaking across silhouettes while staying silky on curved skin
        float bilateralScale = clamp(28.0 / max(fragEyeDepth * 0.65, 0.45), 14.0, 48.0);
        float accumShadow = rawCenter * 0.35;
        float accumWeight = 0.35;

        [loop]
        for (int i = 0; i < sampleCount; i++)
        {
            float2 disk = clarVogelDiskSample(i, sampleCount, phi);
            float2 offsetUV = clarScaleStereoUVOffset(disk * pixelRadius * invScreen);
            float2 sampleUV = baseUV + offsetUV;
            if (!clarIsInsideStereoEyeUV(sampleUV)) continue;
            float s = clarSampleScreenShadowLod(sampleUV);
            if (!clarIsFinite1(s)) continue;

            float w = 1.0;
            if (hasDepth)
            {
                float sampleEyeDepth = clarSampleEyeDepthUV(sampleUV);
                if (!clarIsFinite1(sampleEyeDepth)) continue;
                float depthDelta = abs(sampleEyeDepth - centerEyeDepth);
                w = exp(-depthDelta * bilateralScale);
            }

            accumShadow += s * w;
            accumWeight += w;
        }

        float pcfRealtime = accumShadow / max(accumWeight, 1e-4);
        outRtAtten = saturate(pcfRealtime);
        return UnityMixRealtimeAndBakedShadows(pcfRealtime, bakedOcc, rtToBakedFade);
    #endif
}
#endif

// Shared ForwardAdd baked occlusion & realtime/baked shadow mixer (used by ALL softness modes 0/1/2, Outline, Spot, Point, Directional!)
// NOTE: Per UnityShadowLibrary.cginc:261-264, Unity NEVER defines LIGHTMAP_ON in ForwardAdd — it sets SHADOWS_SHADOWMASK on static lightmapped
// receivers and LIGHTMAP_SHADOW_MIXING (without SHADOWS_SHADOWMASK) on dynamic receivers!
#if defined(LIL_PASS_FORWARDADD)
float clarSampleForwardAddBakedOcclusion(float2 uv1, float3 positionWS)
{
    float maskSum = dot(unity_OcclusionMaskSelector, float4(1.0, 1.0, 1.0, 1.0));
    if (maskSum <= 1e-4)
    {
        return 1.0;
    }
    #if defined(SHADOWS_SHADOWMASK)
        float2 lmUV = uv1 * unity_LightmapST.xy + unity_LightmapST.zw;
        return saturate(UnitySampleBakedOcclusion(lmUV, positionWS));
    #else
        return clarSampleDynamicBakedOcclusion(positionWS);
    #endif
}

float clarMixForwardAddRealtimeAndBaked(float rtShadowWithStrength, float3 positionWS, float2 uv1)
{
    float zDist = dot(_WorldSpaceCameraPos.xyz - positionWS, UNITY_MATRIX_V[2].xyz);
    float fadeDist = UnityComputeShadowFadeDistance(positionWS, zDist);
    float rtToBakedFade = UnityComputeShadowFade(fadeDist);
    float bakedOcc = clarSampleForwardAddBakedOcclusion(uv1, positionWS);
    return saturate(UnityMixRealtimeAndBakedShadows(rtShadowWithStrength, bakedOcc, rtToBakedFade));
}

float clarMixLocalShadowWithFadeAndBaked(float rawShadow, float3 positionWS, float2 uv1)
{
    float rtShadow = lerp(_LightShadowData.r, 1.0, rawShadow);
    return clarMixForwardAddRealtimeAndBaked(rtShadow, positionWS, uv1);
}
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Path B: Spot Light Raw Depth Shadow Map (ForwardAdd, SPOT + SHADOWS_DEPTH)
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_PASS_FORWARDADD) && defined(SPOT) && defined(SHADOWS_DEPTH)
#if !defined(SHADOWMAPSAMPLER_AND_TEXELSIZE_DEFINED)
    float4 _ShadowMapTexture_TexelSize;
#endif

#if (defined(SHADER_API_D3D11) && defined(SHADOWS_NATIVE)) || !defined(SHADOWS_NATIVE)
    #define CLARNTOON_SPOT_PCSS_SUPPORTED 1
    float clarSampleSpotRawDepth(float2 uv)
    {
        #if defined(SHADER_API_D3D11) && defined(SHADOWS_NATIVE)
            return _ShadowMapTexture.SampleLevel(lil_sampler_linear_clamp, uv, 0).r;
        #else
            return UNITY_SAMPLE_DEPTH(tex2D(_ShadowMapTexture, uv));
        #endif
    }
#else
    #define CLARNTOON_SPOT_PCSS_SUPPORTED 0
#endif

float clarSampleSpotCompare(float2 uv, float compareZ)
{
    #if defined(SHADOWS_NATIVE)
        return UNITY_SAMPLE_SHADOW(_ShadowMapTexture, float3(uv, compareZ));
    #else
        float d = UNITY_SAMPLE_DEPTH(tex2Dlod(_ShadowMapTexture, float4(uv, 0.0, 0.0)));
        #if defined(UNITY_REVERSED_Z)
            return step(d, compareZ);
        #else
            return step(compareZ, d);
        #endif
    #endif
}

#if defined(SHADER_API_D3D11) && defined(SHADOWS_NATIVE)
// Compare and search in the same biased depth space. A point load avoids blending
// unrelated blocker depths at discontinuities. The near/far planes are not exposed.
float clarAdaptiveSpot(float3 proj, float2 pixel, float3 ws, float3 meshNormal, float2 uv1, float original)
{
    if (!clarIsFinite3(proj) || proj.z <= 0.0 || proj.z >= 1.0) return original;
    uint width, height;
    _ShadowMapTexture.GetDimensions(width, height);
    if (width <= 4u || height <= 4u) return original;
    float2 size = float2((float)width, (float)height);
    float2 texel = rcp(max(size, 1.0));
    float slope = clarReceiverSlope(meshNormal, UnityWorldSpaceLightDir(ws));
    #if defined(UNITY_REVERSED_Z)
        const float depthSign = 1.0;
        float q = proj.z;
    #else
        const float depthSign = -1.0;
        float q = 1.0 - proj.z;
    #endif
    float bias = clamp(_ClarSoftShadowBias, 0.0, 0.05) * clamp(12.0 * q * q, 0.0005, 1.0);
    float receiver = saturate(proj.z + depthSign * min(bias * (1.0 + 2.0 * slope * slope), 0.015));
    float phi = clarInterleavedGradientNoise(floor(pixel)) * (2.0 * CLARNTOON_PI);
    float radius = clamp(_ClarSoftShadowRadius, 0.0, 10.0) * clarPenumbraProfile().x;
    float pen = clamp(_ClarSoftShadowPenumbra, 0.0, 2.0);
    float2 search = texel * clamp(radius * (1.0 + pen), 1.0, 16.0);
    int probes = _ClarSoftShadowMode > 1.5 ? 8 : 4;
    float gapSum = 0.0;
    float blockers = 0.0;
    [loop]
    for (int b = 0; b < probes; ++b)
    {
        float2 uv = proj.xy + clarVogelDiskSample(b, probes, phi) * search;
        if (any(uv <= 0.0) || any(uv >= 1.0)) continue;
        float d = _ShadowMapTexture.Load(int3((int2)(uv * size), 0)).r;
        if (!clarIsFinite1(d) || d < 0.0 || d > 1.0) continue;
        float gap = (d - receiver) * depthSign;
        if (gap > 0.0)
        {
            gapSum += gap;
            blockers += 1.0;
        }
    }
    if (blockers < 0.5) return original;
    float ratio = gapSum / max(blockers * q, 1e-4);
    float2 kernel = texel * min(radius * lerp(0.32, 1.0 + pen * 1.6, smoothstep(0.0, 0.56, ratio)), 18.0);
    int taps = _ClarSoftShadowMode > 1.5 ? 16 : 6;
    float sum = 0.0;
    float total = 0.0;
    [loop]
    for (int i = 0; i < taps; ++i)
    {
        float2 disk = clarVogelDiskSample(i, taps, phi + 1.17);
        float2 uv = proj.xy + disk * kernel;
        if (any(uv <= 0.0) || any(uv >= 1.0)) continue;
        float w = 1.0 - 0.42 * dot(disk, disk);
        sum += clarSampleSpotCompare(uv, receiver) * w;
        total += w;
    }
    if (total <= 1e-4 || !clarIsFinite1(sum)) return original;
    return clarMixLocalShadowWithFadeAndBaked(saturate(sum / max(total, 1e-4)), ws, uv1);
}
#endif

float clarSampleSpotSoftShadow(float4 shadowCoord, float4 positionCS, float3 positionWS, float3 meshNormal, float2 uv1, float origShadow)
{
    if (_ClarSoftShadowMode < 0.5 || _ClarSoftShadowRadius <= 0.001 || _ClarAddLightShadowStr <= 0.001)
    {
        return origShadow;
    }

    float zDistEarly = dot(_WorldSpaceCameraPos.xyz - positionWS, UNITY_MATRIX_V[2].xyz);
    float fadeDistEarly = UnityComputeShadowFadeDistance(positionWS, zDistEarly);
    if (UnityComputeShadowFade(fadeDistEarly) >= 0.999)
    {
        return clarSampleForwardAddBakedOcclusion(uv1, positionWS);
    }

    float invW = rcp(max(shadowCoord.w, 1e-5));
    float3 proj = shadowCoord.xyz * invW;
    if (proj.x < 0.0 || proj.x > 1.0 || proj.y < 0.0 || proj.y > 1.0)
    {
        return origShadow;
    }

    #if defined(SHADER_API_D3D11) && defined(SHADOWS_NATIVE)
        UNITY_BRANCH
        if (clarUseAdaptivePenumbra())
        {
            if (!clarIsFinite4(shadowCoord) || shadowCoord.w <= 1e-4) return origShadow;
            return clarAdaptiveSpot(proj, positionCS.xy, positionWS, meshNormal, uv1, origShadow);
        }
    #endif

    float2 texelSize = (dot(_ShadowMapTexture_TexelSize.xy, _ShadowMapTexture_TexelSize.xy) > 1e-12)
        ? _ShadowMapTexture_TexelSize.xy
        : float2(1.0 / 2048.0, 1.0 / 2048.0);
    float phi = clarInterleavedGradientNoise(positionCS.xy) * (2.0 * CLARNTOON_PI);
    float receiverZ = proj.z;
    float filterUVRadius = _ClarSoftShadowRadius * texelSize.x;

    // High Mode: Upgraded 8-tap Vogel Blocker Search + 16-tap Variable-Radius Vogel PCSS!
    #if CLARNTOON_SPOT_PCSS_SUPPORTED
    if (_ClarSoftShadowMode > 1.5)
    {
        // Perspective NDC depth compression scales quadratically with distance (|dz_ndc/dz| proportional to receiverZ^2 in Reversed-Z).
        // Scaling blocker bias prevents fixed bias from swallowing real occluders at mid/far spot distances!
        #if defined(UNITY_REVERSED_Z)
            float perspBiasScale = clamp(receiverZ * receiverZ * 12.0, 0.0005, 1.0);
        #else
            float invZ = 1.0 - receiverZ;
            float perspBiasScale = clamp(invZ * invZ * 12.0, 0.0005, 1.0);
        #endif
        float scaledBias = _ClarSoftShadowBias * perspBiasScale;

        float searchRadius = max(filterUVRadius * (1.2 + _ClarSoftShadowPenumbra * 1.5), texelSize.x * 2.0);
        float blockerSum = 0.0;
        float blockerCount = 0.0;

        [unroll]
        for (int b = 0; b < 8; b++)
        {
            float2 bOff = clarVogelDiskSample(b, 8, phi) * searchRadius;
            float d = clarSampleSpotRawDepth(saturate(proj.xy + bOff));
            #if defined(UNITY_REVERSED_Z)
                bool isBlocker = (d > receiverZ + scaledBias);
            #else
                bool isBlocker = (d < receiverZ - scaledBias);
            #endif
            if (isBlocker)
            {
                blockerSum += d;
                blockerCount += 1.0;
            }
        }

        if (blockerCount < 0.5)
        {
            // Fallback to Unity's verified origShadow (preserves shadow fade, baked occlusion, and grazing occluders!)
            return origShadow;
        }

        float avgBlocker = blockerSum / blockerCount;
        #if defined(UNITY_REVERSED_Z)
            float depthRatio = saturate((avgBlocker - receiverZ) / max(1.0 - avgBlocker, 0.02));
        #else
            float depthRatio = saturate((receiverZ - avgBlocker) / max(avgBlocker, 0.02));
        #endif
        float penumbraScale = lerp(0.18, 1.0 + _ClarSoftShadowPenumbra * 2.0, saturate(depthRatio * 6.0));
        filterUVRadius *= penumbraScale;
    }
    #endif

    int pcfCount = (_ClarSoftShadowMode > 1.5) ? 16 : 6;
    float pcfPhi = phi + 1.17;
    float shadowSum = 0.0;

    [loop]
    for (int i = 0; i < pcfCount; i++)
    {
        float2 off = clarVogelDiskSample(i, pcfCount, pcfPhi) * filterUVRadius;
        shadowSum += clarSampleSpotCompare(saturate(proj.xy + off), receiverZ);
    }

    float rawShadow = shadowSum / (float)pcfCount;
    return clarMixLocalShadowWithFadeAndBaked(rawShadow, positionWS, uv1);
}
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Path C: Point Light Cubemap Soft Shadow (ForwardAdd, POINT / POINT_COOKIE + SHADOWS_CUBE)
// Upgraded IGN-rotated orthonormal Vogel disk (6-tap Eco / 12-tap High)
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_PASS_FORWARDADD) && defined(SHADOWS_CUBE)
float clarSamplePointSoftShadow(float3 vec, float4 positionCS, float3 positionWS, float3 meshNormal, float2 uv1, float origShadow)
{
    if (_ClarSoftShadowMode < 0.5 || _ClarSoftShadowRadius <= 0.001 || _ClarAddLightShadowStr <= 0.001)
    {
        return origShadow;
    }

    float zDistEarly = dot(_WorldSpaceCameraPos.xyz - positionWS, UNITY_MATRIX_V[2].xyz);
    float fadeDistEarly = UnityComputeShadowFadeDistance(positionWS, zDistEarly);
    if (UnityComputeShadowFade(fadeDistEarly) >= 0.999)
    {
        return clarSampleForwardAddBakedOcclusion(uv1, positionWS);
    }

    bool adaptive = clarUseAdaptivePenumbra();
    if (adaptive)
    {
        if (!clarIsFinite3(vec) || !clarIsFinite3(meshNormal) || !clarIsFinite4(_LightProjectionParams)) return origShadow;
        // Offset toward the light-facing side of the actual receiver, limited to 3 mm.
        float slope = clarReceiverSlope(meshNormal, -vec);
        float3 oriented = dot(meshNormal, vec) > 0.0 ? -meshNormal : meshNormal;
        float offset = min(0.003, max(_ClarSoftShadowBias, 0.0) * slope * 0.55);
        vec += clarSafeNormalize(oriented, float3(0.0, 0.0, 0.0)) * min(offset, length(vec) * 0.01);
    }
    float vecLen = length(vec);
    if (!clarIsFinite1(vecLen) || vecLen <= 1e-4)
    {
        return origShadow;
    }
    float3 dir = vec / vecLen;

    float3 refUp = (abs(dir.y) < 0.92) ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
    float3 tangU = clarSafeNormalize(cross(refUp, dir), float3(0.0, 0.0, 1.0));
    float3 tangV = cross(dir, tangU);

    float penumbraScale = (_ClarSoftShadowMode > 1.5) ? (1.0 + _ClarSoftShadowPenumbra * 0.85) : 1.0;
    float diskRadius = max(vecLen * 0.0065, 0.0035) * _ClarSoftShadowRadius * penumbraScale;

    #if defined(SHADOWS_CUBE_IN_DEPTH_TEX)
        float3 absVec = abs(vec);
        float dominantAxis = max(max(absVec.x, absVec.y), absVec.z);
        dominantAxis = max(0.00001, dominantAxis - _LightProjectionParams.z);
        dominantAxis *= _LightProjectionParams.w;
        if (adaptive && (!clarIsFinite1(dominantAxis) || dominantAxis < 1e-5)) return origShadow;
        float mydist = -_LightProjectionParams.x + _LightProjectionParams.y / dominantAxis;
        #if defined(UNITY_REVERSED_Z)
            mydist = 1.0 - mydist;
        #endif
    #else
        float mydist = vecLen * _LightPositionRange.w * _LightProjectionParams.w;
    #endif

    int sampleCount = (_ClarSoftShadowMode > 1.5) ? 12 : 6;
    float phi = clarInterleavedGradientNoise(positionCS.xy) * (2.0 * CLARNTOON_PI);
    if (adaptive)
    {
        if (!clarIsFinite1(mydist) || !clarIsFinite1(vecLen)) return origShadow;
        float baseRadius = max(vecLen * 0.0065, 0.0035) * clamp(_ClarSoftShadowRadius, 0.0, 10.0) * clarPenumbraProfile().x;
        float visibility = 0.0;
        [unroll]
        for (int j = 0; j < 4; ++j)
        {
            float2 probe = clarVogelDiskSample(j, 4, phi + 1.17) * baseRadius * 0.48;
            float3 probeVec = vec + tangU * probe.x + tangV * probe.y;
            #if defined(SHADOWS_CUBE_IN_DEPTH_TEX)
                visibility += UNITY_SAMPLE_TEXCUBE_SHADOW(_ShadowMapTexture, float4(probeVec, mydist));
            #else
                visibility += step(mydist, SampleCubeDistance(probeVec));
            #endif
        }
        visibility *= 0.25;
        if (!clarIsFinite1(visibility)) return origShadow;
        float edge = saturate(4.0 * visibility * (1.0 - visibility));
        diskRadius = baseRadius * lerp(0.52, 1.0 + clamp(_ClarSoftShadowPenumbra, 0.0, 2.0), edge);
        sampleCount = _ClarSoftShadowMode > 1.5 ? 8 : 4;
        phi += 2.4;
    }
    float shadowSum = 0.0;

    [loop]
    for (int i = 0; i < sampleCount; i++)
    {
        float2 disk = clarVogelDiskSample(i, sampleCount, phi) * diskRadius;
        float3 sampleVec = vec + tangU * disk.x + tangV * disk.y;
        #if defined(SHADOWS_CUBE_IN_DEPTH_TEX)
            shadowSum += UNITY_SAMPLE_TEXCUBE_SHADOW(_ShadowMapTexture, float4(sampleVec, mydist));
        #else
            float d = SampleCubeDistance(sampleVec);
            shadowSum += (d < mydist) ? 0.0 : 1.0;
        #endif
    }

    if (adaptive && !clarIsFinite1(shadowSum)) return origShadow;
    float rawShadow = shadowSum / (float)sampleCount;
    return clarMixLocalShadowWithFadeAndBaked(rawShadow, positionWS, uv1);
}
#endif

#endif // LIL_BRP

//------------------------------------------------------------------------------------------------------------------------------
// Static Subtractive Lightmap Resolver (LIGHTMAP_ON + LIGHTMAP_SHADOW_MIXING without SHADOWS_SHADOWMASK):
// Preserves the true baked lightmap (dim baked shadows & indirect bounce) as baseline instead of stock lilToon's
// max(sun, lightmapColor), combines any live VRC Light Volume diffuse cleanly WITHOUT adding the baked sun back,
// and subtracts ONLY the realtime-occluded direct sun contribution via Unity's official formula when SHADOWS_SCREEN is active!
//------------------------------------------------------------------------------------------------------------------------------
#if !defined(LIL_PASS_FORWARDADD) && defined(LIL_BRP) && defined(LIGHTMAP_ON) && defined(LIGHTMAP_SHADOW_MIXING) && !defined(SHADOWS_SHADOWMASK)
void clarResolveStaticSubtractiveLighting(inout lilFragData fd, float3 liveVolumeCol, out float outRtAtten)
{
    outRtAtten = 1.0;
    float3 bakedLm = lilGetLightMapColor(fd.uv1, fd.uv2);
    float3 finalLm = bakedLm;
    #if defined(SHADOWS_SCREEN)
        float zDist = dot(_WorldSpaceCameraPos.xyz - fd.positionWS, UNITY_MATRIX_V[2].xyz);
        float fadeDist = UnityComputeShadowFadeDistance(fd.positionWS, zDist);
        float rtToBakedFade = UnityComputeShadowFade(fadeDist);
        #if !defined(UNITY_NO_SCREENSPACE_SHADOWS)
            float rtShadow = clarSampleScreenShadowLod(clarClampStereoUV(clarWorldToScreenUV(fd.positionWS)));
        #else
            float rtShadow = unitySampleShadow(mul(unity_WorldToShadow[0], unityShadowCoord4(fd.positionWS, 1.0)));
        #endif
        outRtAtten = saturate(rtShadow + rtToBakedFade);
        float3 Nsub = clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0));
        float3 Lsub = clarSafeNormalize(_WorldSpaceLightPos0.xyz, float3(0.0, 1.0, 0.0));
        float ndotlSub = saturate(dot(Nsub, Lsub));
        float3 dirLightCol = clarIsFinite3(_LightColor0.rgb) ? max(_LightColor0.rgb, 0.0) : float3(0.0, 0.0, 0.0);
        float3 estDirect = ndotlSub * (1.0 - outRtAtten) * dirLightCol;
        float3 subtracted = max(bakedLm - estDirect, unity_ShadowColor.rgb);
        float3 rtSubLm = lerp(subtracted, bakedLm, _LightShadowData.x);
        finalLm = min(bakedLm, rtSubLm);
    #endif
    if (clarIsFinite3(liveVolumeCol))
    {
        finalLm = max(finalLm, max(liveVolumeCol, 0.0));
    }
    LIL_CORRECT_LIGHTCOLOR_PS(finalLm);
    fd.lightColor = finalLm;
}
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Unified ForwardBase World Shadow Resolver (used ONCE per fragment by BOTH Body and Colored Outline passes!):
//   - Realtime Directional Shadows (SHADOWS_SCREEN, both screen-space AND mobile UNITY_NO_SCREENSPACE_SHADOWS)
//   - Static Lightmapped Shadowmask / Distance Shadowmask (LIGHTMAP_ON + SHADOWS_SHADOWMASK with proper unity_LightmapST & all 4 RGBA channels)
//   - Static Lightmapped Baked Indirect (LIGHTMAP_ON + SHADOWS_SCREEN without SHADOWS_SHADOWMASK/LIGHTMAP_SHADOW_MIXING)
//   - Dynamic Avatar LPPV / Instanced Probe Occlusion in Mixed Shadowmask & Subtractive worlds even without SHADOWS_SCREEN
//   - Uses insert-time LIL_FEATURE_OUTLINE_RECEIVE_SHADOW (never late-defined LIL_V2F_SHADOW!) to avoid include-order traps
//------------------------------------------------------------------------------------------------------------------------------
#if !defined(LIL_PASS_FORWARDADD)
float clarResolveForwardBaseWorldShadow(float2 uv1, float3 positionWS, float baseAtten)
{
    float atten = clarIsFinite1(baseAtten) ? saturate(baseAtten) : 1.0;

    #if defined(LIL_BRP)
        #if defined(SHADOWS_SHADOWMASK)
            #if defined(LIGHTMAP_ON)
                float maskSum = dot(unity_OcclusionMaskSelector, float4(1.0, 1.0, 1.0, 1.0));
                float2 lmUV = uv1 * unity_LightmapST.xy + unity_LightmapST.zw;
                float bakedOcc = (maskSum > 1e-4) ? saturate(UnitySampleBakedOcclusion(lmUV, positionWS)) : 1.0;
                #if defined(SHADOWS_SCREEN)
                    float zDist = dot(_WorldSpaceCameraPos.xyz - positionWS, UNITY_MATRIX_V[2].xyz);
                    float fadeDist = UnityComputeShadowFadeDistance(positionWS, zDist);
                    float rtToBakedFade = UnityComputeShadowFade(fadeDist);
                    #if !defined(UNITY_NO_SCREENSPACE_SHADOWS)
                        float rtShadow = clarSampleScreenShadowLod(clarClampStereoUV(clarWorldToScreenUV(positionWS)));
                    #else
                        float rtShadow = unitySampleShadow(mul(unity_WorldToShadow[0], unityShadowCoord4(positionWS, 1.0)));
                    #endif
                    atten = saturate(UnityMixRealtimeAndBakedShadows(rtShadow, bakedOcc, rtToBakedFade));
                #else
                    atten = bakedOcc;
                #endif
            #elif !defined(SHADOWS_SCREEN)
                atten = min(atten, clarSampleDynamicBakedOcclusion(positionWS));
            #elif defined(LIL_OUTLINE) && !defined(LIL_FEATURE_OUTLINE_RECEIVE_SHADOW)
                atten = clarSampleOutlineDirectionalShadow(positionWS);
            #endif
        #elif defined(LIGHTMAP_ON) && defined(SHADOWS_SCREEN) && !defined(LIGHTMAP_SHADOW_MIXING)
            // Static Baked Indirect with realtime directional shadows (neither Shadowmask nor Subtractive):
            // sample realtime directional shadow directly with proper shadow-distance fade!
            float zDist = dot(_WorldSpaceCameraPos.xyz - positionWS, UNITY_MATRIX_V[2].xyz);
            float fadeDist = UnityComputeShadowFadeDistance(positionWS, zDist);
            float rtToBakedFade = UnityComputeShadowFade(fadeDist);
            #if !defined(UNITY_NO_SCREENSPACE_SHADOWS)
                float rtShadow = clarSampleScreenShadowLod(clarClampStereoUV(clarWorldToScreenUV(positionWS)));
            #else
                float rtShadow = unitySampleShadow(mul(unity_WorldToShadow[0], unityShadowCoord4(positionWS, 1.0)));
            #endif
            atten = saturate(UnityMixRealtimeAndBakedShadows(rtShadow, 1.0, rtToBakedFade));
        #elif (defined(LIGHTMAP_SHADOW_MIXING) || defined(CLARNTOON_HAS_DYN_BAKED_OCC)) && !defined(LIGHTMAP_ON) && !defined(SHADOWS_SCREEN)
            atten = min(atten, clarSampleDynamicBakedOcclusion(positionWS));
        #elif defined(LIL_OUTLINE) && !defined(LIL_FEATURE_OUTLINE_RECEIVE_SHADOW) && defined(SHADOWS_SCREEN) && !defined(LIGHTMAP_ON)
            atten = clarSampleOutlineDirectionalShadow(positionWS);
        #endif
    #endif

    return atten;
}
#endif

// Share the cast-shadow palette across the body and outline without sampling another probe.
static const float3 CLARNTOON_CAST_SHADOW_LUMA = float3(0.2126, 0.7152, 0.0722);

float3 clarResolveCastShadowBaseTint(float mono, float giActive, float3 envCol)
{
    float3 baseTint = clarIsFinite3(_ClarCastShadowTint.rgb) ? clamp(_ClarCastShadowTint.rgb, 0.05, 1.0) : float3(0.58, 0.59, 0.68);
    baseTint = lerp(baseTint, lilGray(baseTint).xxx, mono);

    float worldMatch = saturate(_ClarWorldLightMatch);
    if (giActive > 0.001 && worldMatch > 0.0 && mono < 0.999 && clarIsFinite3(envCol))
    {
        float envLuma = dot(envCol, CLARNTOON_CAST_SHADOW_LUMA);
        if (envLuma > 0.01)
        {
            float envWeight = 0.48 * worldMatch * smoothstep(0.01, 0.08, envLuma) * (1.0 - mono);
            #if defined(UNITY_COLORSPACE_GAMMA)
                // GI arrives in linear space; match the tint's working space after testing probe energy.
                envCol = LinearToGammaSpace(max(envCol, 0.0));
                envLuma = dot(envCol, CLARNTOON_CAST_SHADOW_LUMA);
            #endif
            float3 envChroma = clamp(envCol / max(envLuma, 1e-4), 0.65, 1.38);
            float baseLuma = max(dot(baseTint, CLARNTOON_CAST_SHADOW_LUMA), 1e-4);
            baseTint = lerp(baseTint, baseLuma * envChroma, envWeight);
        }
    }
    return baseTint;
}

#if defined(LIL_BRP)
#if defined(UNITY_COLORSPACE_GAMMA)
float clarCastShadowGammaToLinear(float c)
{
    // Match Unity's exact conversion, with explicit nonnegative pow bases for the D3D11 compiler.
    if (c <= 0.04045) return c / 12.92;
    if (c < 1.0) return pow(abs((c + 0.055) / 1.055), 2.4);
    return pow(abs(c), 2.2);
}

float clarCastShadowLinearToGamma(float c)
{
    if (c <= 0.0) return 0.0;
    if (c <= 0.0031308) return 12.92 * c;
    if (c < 1.0) return 1.055 * pow(abs(c), 0.4166667) - 0.055;
    return pow(abs(c), 0.45454545);
}
#endif

float3 clarApplyCastShadowFaceWarmth(float3 col, float mono, float shadowWeight)
{
    float weight = saturate(shadowWeight);
    float faceWarm = clarIsFinite1(_ClarCastShadowFaceWarmth) ? saturate(_ClarCastShadowFaceWarmth) * (1.0 - mono) : 0.0;
    if (faceWarm <= 0.001 || weight <= 0.0 || !clarIsFinite3(col) || any(col < 0.0))
        return col;

    float3 linearCol = col;
    #if defined(UNITY_COLORSPACE_GAMMA)
        linearCol = float3(clarCastShadowGammaToLinear(col.r), clarCastShadowGammaToLinear(col.g), clarCastShadowGammaToLinear(col.b));
        if (!clarIsFinite3(linearCol))
            return col;
    #endif
    float luma = dot(linearCol, CLARNTOON_CAST_SHADOW_LUMA);
    if (luma <= 1e-4)
        return col;

    float3 shifted = linearCol * float3(1.08, 0.94, 0.87);
    float shiftedLuma = dot(shifted, CLARNTOON_CAST_SHADOW_LUMA);
    if (shiftedLuma <= 1e-4 || !clarIsFinite1(shiftedLuma))
        return col;
    float3 delta = shifted * (luma / shiftedLuma) - linearCol;

    // Shorten the whole color shift at the gamut boundary; clipping separate channels would change luminance.
    float hiCap = max(max(linearCol.r, max(linearCol.g, linearCol.b)), 1.0);
    float maxT = 1.0;
    if (delta.r < -1e-5) maxT = min(maxT, linearCol.r / -delta.r);
    else if (delta.r > 1e-5) maxT = min(maxT, (hiCap - linearCol.r) / delta.r);
    if (delta.g < -1e-5) maxT = min(maxT, linearCol.g / -delta.g);
    else if (delta.g > 1e-5) maxT = min(maxT, (hiCap - linearCol.g) / delta.g);
    if (delta.b < -1e-5) maxT = min(maxT, linearCol.b / -delta.b);
    else if (delta.b > 1e-5) maxT = min(maxT, (hiCap - linearCol.b) / delta.b);
    float t = faceWarm * 0.85 * weight * saturate(maxT);
    if (t <= 0.0)
        return col;

    float3 warmed = max(linearCol + delta * t, 0.0);
    #if defined(UNITY_COLORSPACE_GAMMA)
        return float3(clarCastShadowLinearToGamma(warmed.r), clarCastShadowLinearToGamma(warmed.g), clarCastShadowLinearToGamma(warmed.b));
    #else
        return warmed;
    #endif
}

float3 clarBlendCastShadowFaceWarmth(float3 litCol, float3 shadowTarget, float mixAmt, float mono)
{
    #if defined(UNITY_COLORSPACE_GAMMA)
        // Blend the original colors first: a gamma-space lerp of equal-luminance targets can change linear luminance.
        return clarApplyCastShadowFaceWarmth(lerp(litCol, shadowTarget, mixAmt), mono, mixAmt);
    #else
        return lerp(litCol, clarApplyCastShadowFaceWarmth(shadowTarget, mono, 1.0), mixAmt);
    #endif
}
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Decoupled Cast/Self-Shadow Layering for ForwardBase:
//   - Slope-scale grazing-angle anti-acne protection (eliminates raw shadowmap stair-stripes on grazing sleeves/cheeks)
//   - Sigmoid anime shadow edge clarity reshaping (_ClarCastShadowSharpness — unmixed realtime shadow or static shadowmask ONLY!)
//   - Cast-shadow terminator warm coral/orange SSS edge (_ClarCastShadowEdgeSSS — derived strictly from unmixed spatial edges,
//     so uniform LPPV occlusion during Distance Shadowmask partial fade or regular Shadowmask NEVER produces a false coral band!)
//   - Shadow saturation purification (_ClarCastShadowSatPurify) so cast shadows stay luminous and never muddy grey!
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_BRP) && !defined(LIL_PASS_FORWARDADD) && !defined(LIL_OUTLINE)
void clarApplySoftShadowPostShadow(inout lilFragData fd, float softCastAtten, float rtAtten, float bakedOcc, float rtFade, float3 origL, float unlitKeep, float giActive, float3 envCol, out float skinRibbon)
{
    skinRibbon = 0.0;
    if (softCastAtten >= 0.999 || unlitKeep <= 0.001)
    {
        return;
    }

    #if defined(LIL_FEATURE_SHADOW) && defined(LIL_FEATURE_RECEIVE_SHADOW)
        float shadMaskW = clarShadowMask;
        float maxShadowRecv = max(_ShadowReceive, _Shadow2ndReceive);
        #if defined(LIL_FEATURE_SHADOW_3RD)
            maxShadowRecv = max(maxShadowRecv, _Shadow3rdReceive);
        #endif
        float stockRecvGate = saturate(maxShadowRecv * 2.0);
        if (shadMaskW <= 0.001 || stockRecvGate <= 0.001)
        {
            return;
        }

        float3 N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
        float lenSqL = dot(origL, origL);
        float3 sunL = (lenSqL > 1e-6) ? (origL * rsqrt(lenSqL)) : clarSafeNormalize(fd.L, float3(0.0, 1.0, 0.0));

        // Weight directional cast shadow by actual direct-sun energy share & dominant L alignment:
        // prevents a 0.01 dummy Directional Light in baked-probe / VRCLV night worlds from carving ghost black shadows!
        float3 dirSunCol = clarIsFinite3(_LightColor0.rgb) ? max(_LightColor0.rgb, 0.0) : float3(0.0, 0.0, 0.0);
        float mono = saturate(_MonochromeLighting);
        dirSunCol = lerp(dirSunCol, lilGray(dirSunCol).xxx, mono);
        float dirSunPeak = max(dirSunCol.r, max(dirSunCol.g, dirSunCol.b));
        if (dirSunPeak <= 1e-4)
        {
            return;
        }

        float3 safeTotalLight = clarIsFinite3(fd.lightColor) ? max(fd.lightColor, 0.0) : 0.0;
        float totalLightPeak = max(max(safeTotalLight.r, max(safeTotalLight.g, safeTotalLight.b)), 1e-4);
        float directSunShare = saturate(dirSunPeak / totalLightPeak);
        float dirAlignGate = saturate(1.25 - distance(clarSafeNormalize(fd.L, sunL), sunL) * 0.72);
        float sunPresence = directSunShare * lerp(0.35, 1.0, dirAlignGate);

        float effRecv = max(_ClarCastShadowRecv, 0.0) * shadMaskW * stockRecvGate * sunPresence * unlitKeep;
        if (effRecv <= 0.001)
        {
            return;
        }

        // Slope-scale grazing anti-acne protection: on surfaces already turning away from the sun (NdotL <= 0),
        // Fusion Ramp already shades them cleanly, so soften shadowmap acne right at the grazing terminator!
        float grazingGuard = smoothstep(-0.14, 0.14, dot(N, sunL));
        float faceSoft = clarGetCastShadowFaceSoft();
        float effSharpness = _ClarCastShadowSharpness * (1.0 - faceSoft * 0.65);

        float rawAtten = saturate(softCastAtten);
        // Derive Sigmoid reshaping & coral SSS strictly from true spatial shadow edges (never from uniform LPPV probe occlusion!):
        //   - LIGHTMAP_ON: static shadowmask / realtime shadow are both true 2D spatial maps -> reshape & edge-SSS rawAtten directly
        //   - !LIGHTMAP_ON && SHADOWS_SCREEN (BRP): reshape UNMIXED rtAtten FIRST, then re-mix with bakedOcc via UnityMixRealtimeAndBakedShadows!
        //     Edge SSS reads strictly from unmixed (rtAtten, shapedRt) weighted by (1 - rtFade) * bakedOcc ->
        //     zero false coral band on uniform LPPV occlusion during partial Distance Shadowmask fade OR regular Shadowmask at fade=0!
        //   - Pure LPPV (!SHADOWS_SCREEN && !LIGHTMAP_ON): zero reshaping, zero coral band
        float shapedAtten = rawAtten;
        float edgeRawAtten = 1.0;
        float edgeShapedAtten = 1.0;
        float spatialEdgeWeight = 0.0;
        #if defined(LIGHTMAP_ON)
            shapedAtten = clarReshapeCastShadow(rawAtten, effSharpness);
            edgeRawAtten = rawAtten;
            edgeShapedAtten = shapedAtten;
            spatialEdgeWeight = 1.0;
        #elif defined(SHADOWS_SCREEN) && defined(LIL_BRP)
            float safeRt = saturate(rtAtten);
            float safeBaked = saturate(bakedOcc);
            float safeFade = saturate(rtFade);
            float shapedRt = clarReshapeCastShadow(safeRt, effSharpness);
            shapedAtten = saturate(UnityMixRealtimeAndBakedShadows(shapedRt, safeBaked, safeFade));
            edgeRawAtten = safeRt;
            edgeShapedAtten = shapedRt;
            spatialEdgeWeight = saturate(1.0 - safeFade) * safeBaked;
        #elif defined(SHADOWS_SCREEN)
            shapedAtten = clarReshapeCastShadow(rawAtten, effSharpness);
            edgeRawAtten = rawAtten;
            edgeShapedAtten = shapedAtten;
            spatialEdgeWeight = 1.0;
        #endif

        float effAtten = lerp(1.0, shapedAtten, grazingGuard);

        float castAmt = saturate(1.0 - effAtten);
        float litMask = lerp(0.45, 1.0, saturate(fd.shadowmix));
        float mixAmt = saturate(castAmt * saturate(effRecv) * litMask);

        // Purify shadow albedo chroma slightly inside cast shadow so white cloth & skin stay vivid & clean (zero muddy grey!)
        float3 curCol = fd.col.rgb;
        float satPurify = max(_ClarCastShadowSatPurify, 0.0) * (1.0 - mono);
        if (satPurify > 0.001)
        {
            float luma = dot(curCol, CLARNTOON_CAST_SHADOW_LUMA);
            float3 pureCol = max(lerp(float3(luma, luma, luma), curCol, 1.0 + satPurify * 0.28), 0.0);
            curCol = lerp(curCol, pureCol, mixAmt * 0.85);
        }

        // Adjust only luminance so deepening a shadow does not amplify its color cast.
        float3 baseTint = clarResolveCastShadowBaseTint(mono, giActive, envCol);
        float baseLuma = max(dot(baseTint, CLARNTOON_CAST_SHADOW_LUMA), 1e-4);
        float depthPow = lerp(0.88, 1.24, saturate(effRecv * 0.68));
        float targetLuma = pow(baseLuma, depthPow);
        float3 tintedCol = clamp(baseTint * (targetLuma / baseLuma), 0.04, 1.0);
        float darkCrush = saturate(-_ClarDarkShadowLift);
        float3 castTint = tintedCol * (1.0 - darkCrush * 0.90);
        // Carry some of the lit-side highlight compression into the cast tint to preserve contrast.
        if (clarIsBloomGuardEnabled() && clarIsFinite3(curCol))
        {
            float curPeak = max(curCol.r, max(curCol.g, curCol.b));
            float guardCeil = clarGetBloomGuardCeiling();
            if (curPeak > guardCeil * 0.68)
            {
                float mappedLitPeak = clarSoftShoulderScalar(curPeak, guardCeil, 0.68);
                float contrastComp = clamp(mappedLitPeak / max(curPeak, 1e-4), 0.55, 1.0);
                castTint *= contrastComp;
            }
        }
        float3 shadowedCol;
        if (clarPorcelainEnabled())
        {
            shadowedCol = lerp(curCol, curCol * castTint, mixAmt);
            skinRibbon = mixAmt * clarFiniteUnit(_ClarCastShadowFaceWarmth) * 0.48;
        }
        else
        {
            shadowedCol = clarBlendCastShadowFaceWarmth(curCol, curCol * castTint, mixAmt, mono);
        }

        // Cast-Shadow Terminator Warm Subsurface Scattering Red/Coral Edge:
        // Strictly derived from unmixed spatial edge (edgeRawAtten / edgeShapedAtten) & weighted by spatialEdgeWeight!
        #if defined(SHADOWS_SCREEN) || defined(LIGHTMAP_ON)
            float edgeStr = max(_ClarCastShadowEdgeSSS, 0.0);
            float edgeSunGate = smoothstep(0.08, 0.55, dirSunPeak) * sunPresence * spatialEdgeWeight;
            if (edgeStr > 0.001 && edgeSunGate > 0.001)
            {
                float rawPenumbra = saturate(edgeRawAtten * (1.0 - edgeRawAtten) * 4.0);
                float shpPenumbra = saturate(edgeShapedAtten * (1.0 - edgeShapedAtten) * 4.0);
                // Bias slightly toward the shadow-entry side (edgeRawAtten ~ 0.35..0.62) for genuine light-bleed-into-shadow feel
                float entryBias = smoothstep(0.06, 0.48, edgeRawAtten) * smoothstep(0.96, 0.48, edgeRawAtten) * 1.15;
                float sssRibbon = saturate(max(shpPenumbra, max(rawPenumbra * 0.80, entryBias * 0.72))) * grazingGuard * litMask;
                if (clarPorcelainEnabled())
                {
                    // Keep face softness in the sigmoid only. Use the unshaped spatial band.
                    skinRibbon += rawPenumbra * grazingGuard * edgeSunGate * saturate(effRecv)
                                * min(edgeStr, 1.5) * 0.86;
                }
                else
                {
                    float faceEdgeDamp = 1.0 - faceSoft * 0.72;
                    float3 edgeCol = clarIsFinite3(_ClarCastShadowEdgeColor.rgb) ? max(_ClarCastShadowEdgeColor.rgb, 0.0) : float3(1.0, 0.42, 0.28);
                    edgeCol = lerp(edgeCol, lilGray(edgeCol).xxx, mono);
                    float ribbonWeight = saturate(sssRibbon * edgeStr * saturate(effRecv) * faceEdgeDamp * edgeSunGate * 0.72);

                    float3 sunSssLight = min(dirSunCol, _LightMaxLimit);
                    shadowedCol = lerp(shadowedCol, shadowedCol * (edgeCol * 1.20), ribbonWeight * 0.55)
                                + fd.albedo * edgeCol * sunSssLight * (ribbonWeight * 0.16);
                }
            }
        #endif

        if (clarIsFinite3(shadowedCol))
        {
            fd.col.rgb = max(shadowedCol, 0.0);
            fd.shadowmix = min(fd.shadowmix, lerp(1.0, effAtten, saturate(effRecv)));
        }
    #endif
}
#else
void clarApplySoftShadowPostShadow(inout lilFragData fd, float softCastAtten, float rtAtten, float bakedOcc, float rtFade, float3 origL, float unlitKeep, float giActive, float3 envCol, out float skinRibbon) { skinRibbon = 0.0; }
#endif

#endif // CLARNTOON_SOFT_SHADOW_INCLUDED
