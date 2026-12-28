//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Real-Time Global Illumination, Geomerics Non-Linear SH & Soft-Toe Dark Rescue (clar_realtime_gi.hlsl)
// Reads three world lighting sources:
//   1. Official VRC Light Volumes v3 (Bakery 3D Volumes + Additive Volumes + up to 128 Dynamic Point/Spot/Area Lights WITH per-light GGX specular!)
//   2. ClarGI Real-Time Local Probe (_UdonClarGI_SH_Tex 4x1 GPU CRT SH Integrator or _UdonClarGI_SHAr/g/b)
//   3. Standard Unity / Bakery baked light probes and LPPV fallback.
// Key mathematical guarantees (clean-room academic formulation):
//   - Per-pixel Graham Hazel / Geomerics non-linear L1 SH diffuse reconstruction: strictly non-negative (zero negative ringing),
//     energy-conserving, 100% world-normal camera-orbit invariant, with sky-up face cleanliness normal bias.
//   - Perceptual Soft-Toe Dark Exposure Lift: strictly monotonic (never flat slabs), zero-anchored (0.0000 in pitch-black horror rooms),
//     strict 1.0x identity above 0.36 linear (zero daylight washout), chroma-preserving across warm/cool/neon rooms.
//   - Anti-double-crush pure-baked decoupling + shared Body/Outline base illumination synchronization.
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_REALTIME_GI_INCLUDED
#define CLARNTOON_REALTIME_GI_INCLUDED

// The baked fallback and the world probe are used both before and after lilToon shadows.
// Keep raw signed bands separate from the clamp used by unified lighting.
struct ClarProbeBands
{
    float weight;
    float3 L0, r, g, b;
};
struct ClarVRCLVCache
{
    float  valid;
    float liveMix;
    ClarProbeBands baked;
    ClarProbeBands live;
    float  worldMatched;
    float  bakedOnlyRatio;
    float3 rescuedGeoSH;
    float3 L0;
    float3 L1r;
    float3 L1g;
    float3 L1b;
    float3 pointSpec;
    float3 dynamicPointSpec;
    float4 castShadowVolume; // Linear volume ambient RGB and validity; excludes normal-dependent point lights.
};

struct ClarGIData
{
    float3 ambientL0;         // Excludes normal-dependent VRCLV points for indoor recovery.
    float  active;            // 0..1 effective GI presence
    float  isBakedFallback;   // 1 when driven purely by Unity Baked Light Probes / LPPV (prevents double-counting L0!)
    float  baseInjectedMix;   // 0..1 fraction of L0 already injected into fd.lightColor by clarInjectVRCLVBaseLighting
    float  worldMatched;      // 0..1 effective World Light Match already applied in BEFORE_SHADOW
    float  bakedOnlyRatio;    // 0..1 fraction of illumination coming from indirect/baked SH vs realtime directional sun
    float3 rescuedGeoSH;      // Per-pixel Geomerics + Soft-Toe rescued environment irradiance
    float3 L0;                // Combined ambient bounce RGB
    float3 L1r;               // Combined directional Red SH
    float3 L1g;               // Combined directional Green SH
    float3 L1b;               // Combined directional Blue SH
    float3 dominantDirWS;     // Normalized dominant bounce direction in World Space
    float3 dominantColor;     // Vivid bounce color from dominant direction
    float  directionality;    // 0..1 strength of directional bounce
    float3 pointSpec;         // Baked volume specular (obeys Pitch-Dark crushKeep)
    float3 dynamicPointSpec;  // Dynamic VRCLV point-light specular (preserved in Pitch-Dark mode!)
};

#if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE)

#ifndef VRC_LIGHT_VOLUMES_INCLUDED
    // Keep total shader texture parameters strictly <= 64 AND D3D11 sampler registers <= 16 across ALL variants
    // (including CutoutOutline & TransparentOutline with LIGHTMAP_ON + DYNAMICLIGHTMAP_ON + SHADOWS_SCREEN + SHADOWS_SHADOWMASK!)
    // while retaining 100% of VRC Light Volumes v3 3D volumes, additive volumes, 128 dynamic lights, cookies, shadows & GGX specular!
    #ifndef VRCLV_DISABLE_CLUSTERING
        #define VRCLV_DISABLE_CLUSTERING
    #endif
    #ifndef LV_SHARED_CLAMP_SAMPLER
        #define LV_SHARED_CLAMP_SAMPLER lil_sampler_linear_clamp
    #endif
    #include "VRC Light Volumes/LightVolumes.cginc"
#endif

uniform float  _UdonClarGI_Enabled;
uniform float  _UdonClarGI_UseTex;
uniform float  _UdonClarGI_ProbeBlend;
uniform float4 _UdonClarGI_ProbeCenter; // xyz = probe world pos, w = invInfluenceRadius (0 = global)
uniform float4 _UdonClarGI_SHAr;        // xyz = L1r, w = L0.r
uniform float4 _UdonClarGI_SHAg;        // xyz = L1g, w = L0.g
uniform float4 _UdonClarGI_SHAb;        // xyz = L1b, w = L0.b
Texture2D<float4> _UdonClarGI_SH_Tex;

// Exact Graham Hazel / Geomerics non-linear L1 SH diffuse reconstruction (CEDEC 2015).
// In Unity SH convention, delta-light linear magnitude |L1| = 2 * L0, so R1 = 0.5 * L1 satisfies |R1| <= L0.
// Strictly non-negative (eliminates SH truncation ringing) and energy-conserving (spherical integral == L0).
// Evaluate three independent Geomerics lobes together. Keep the per-channel
// small-energy and isotropic cutoffs, including signed first-order directions.
float3 clarEvaluateGeomericsSH(float3 L0, float3 L1r, float3 L1g, float3 L1b, float3 N)
{
    float3 r = L1r * 0.5, g = L1g * 0.5, b = L1b * 0.5;
    float3 len = sqrt(float3(dot(r,r), dot(g,g), dot(b,b)));
    float3 invLen = rcp(max(len, 1e-5));
    float3 R = saturate(len / max(L0, 1e-5));
    float3 cosTheta = float3(dot(r * invLen.r, N), dot(g * invLen.g, N), dot(b * invLen.b, N));
    float3 q = saturate(0.5 * (1.0 + cosTheta));
    float3 p = 1.0 + 2.0 * R;
    float3 a = 1.0 - R;
    float3 response = a + (1.0 - a) * (p + 1.0) * pow(max(q, 1e-5), p);
    return (L0 <= 1e-5) ? 0.0 : (L0 * ((len <= 1e-5) ? 1.0 : response));
}

// Perceptual Soft-Toe Dark Exposure Rescue (Linear Space):
//   - Strict zero-anchor (0.0000 -> 0.0000 in pitch-black horror rooms)
//   - Strict bright-identity (>= 0.36 linear -> 1.000x untouched in bright daylight)
//   - Strictly monotonic power toe in dim/dark rooms (preserves full 3D shading relief, never flat slabs!)
//   - Scalar luminance ratio preserves true room hue (warm baked lamp / cool window / midnight neon)
float3 clarApplySoftToeDarkRescue(float3 linearCol, float liftAmt)
{
    if (!clarIsFinite3(linearCol)) return 0.0;
    linearCol = max(linearCol, 0.0);
    float lift = clarIsFinite1(liftAmt) ? saturate(liftAmt) : 0.0;
    if (lift <= 0.001) return linearCol;

    float lum = dot(linearCol, float3(0.2126, 0.7152, 0.0722));
    float gate = smoothstep(0.0004, 0.004, lum);
    if (gate <= 1e-4) return linearCol;

    const float xRef = 0.36;
    if (lum >= xRef) return linearCol;

    float t = saturate(lum / xRef);
    float liftedT = lerp(t, pow(max(t, 1e-5), 0.58), lift * gate);
    float targetLum = liftedT * xRef;
    return linearCol * (targetLum / max(lum, 1e-5));
}

float clarGetLiveProbeWeight(float3 positionWS)
{
    if (!clarIsFinite3(float3(_UdonClarGI_Enabled, _UdonClarGI_ProbeBlend, _UdonClarGI_UseTex)) ||
        !clarIsFinite4(_UdonClarGI_ProbeCenter) || !clarIsFinite3(positionWS))
        return 0.0;
    if (_UdonClarGI_Enabled < 0.5)
    {
        return 0.0;
    }

    float blend = saturate(_UdonClarGI_ProbeBlend);
    float distMask = 1.0;
    if (_UdonClarGI_ProbeCenter.w > 0.0001)
    {
        float dist = length(positionWS - _UdonClarGI_ProbeCenter.xyz);
        distMask = smoothstep(1.0, 0.25, dist * _UdonClarGI_ProbeCenter.w);
    }

    return blend * distMask;
}

void clarSampleLiveProbeSH(float3 positionWS, out float weight, out float3 L0, out float3 L1r, out float3 L1g, out float3 L1b)
{
    weight = clarGetLiveProbeWeight(positionWS);
    L0 = 0.0; L1r = 0.0; L1g = 0.0; L1b = 0.0;
    if (weight <= 0.0)
    {
        return;
    }

    if (_UdonClarGI_UseTex > 0.5)
    {
        float4 p0 = _UdonClarGI_SH_Tex.SampleLevel(lil_sampler_linear_clamp, float2(0.125, 0.5), 0);
        float4 p1 = _UdonClarGI_SH_Tex.SampleLevel(lil_sampler_linear_clamp, float2(0.375, 0.5), 0);
        float4 p2 = _UdonClarGI_SH_Tex.SampleLevel(lil_sampler_linear_clamp, float2(0.625, 0.5), 0);
        float4 p3 = _UdonClarGI_SH_Tex.SampleLevel(lil_sampler_linear_clamp, float2(0.875, 0.5), 0);
        if (!clarIsFinite4(p0) || !clarIsFinite4(p1) || !clarIsFinite4(p2) || !clarIsFinite4(p3))
        {
            weight = 0.0;
            return;
        }
        L0  = max(p0.rgb, 0.0);
        L1r = p1.xyz;
        L1g = p2.xyz;
        L1b = p3.xyz;
    }
    else
    {
        if (!clarIsFinite4(_UdonClarGI_SHAr) || !clarIsFinite4(_UdonClarGI_SHAg) || !clarIsFinite4(_UdonClarGI_SHAb))
        {
            weight = 0.0;
            return;
        }
        L0  = max(float3(_UdonClarGI_SHAr.w, _UdonClarGI_SHAg.w, _UdonClarGI_SHAb.w), 0.0);
        L1r = _UdonClarGI_SHAr.xyz;
        L1g = _UdonClarGI_SHAg.xyz;
        L1b = _UdonClarGI_SHAb.xyz;
    }
}

void clarSampleUnityBakedProbeSH(float3 positionWS, out float valid, out float3 L0, out float3 L1r, out float3 L1g, out float3 L1b)
{
    valid = 0.0;
    L0 = 0.0; L1r = 0.0; L1g = 0.0; L1b = 0.0;

    // In Unity BRP, LIGHTMAP_ON and LIGHTPROBE_SH are mutually exclusive (UNITY_SHOULD_SAMPLE_SH == 0):
    // static lightmapped meshes do NOT receive per-object Light Probes in unity_SHAr/g/b; never overwrite unity_Lightmap with stale/ambient SH!
    #if defined(LIGHTMAP_ON)
        return;
    #endif

    float4 shAr = unity_SHAr;
    float4 shAg = unity_SHAg;
    float4 shAb = unity_SHAb;
    bool usedLPPV = false;
    #if UNITY_LIGHT_PROBE_PROXY_VOLUME
        if (unity_ProbeVolumeParams.x == 1.0)
        {
            float3 lpPos = (unity_ProbeVolumeParams.y == 1.0) ? lilOptMul(unity_ProbeVolumeWorldToObject, positionWS).xyz : positionWS;
            float3 lpCoord = (lpPos - unity_ProbeVolumeMin.xyz) * unity_ProbeVolumeSizeInv.xyz;
            lpCoord.x = clamp(lpCoord.x * 0.25, 0.5 * unity_ProbeVolumeParams.z, 0.25 - 0.5 * unity_ProbeVolumeParams.z);
            shAr = UNITY_SAMPLE_TEX3D_LOD(unity_ProbeVolumeSH, lpCoord, 0);
            lpCoord.x += 0.25;
            shAg = UNITY_SAMPLE_TEX3D_LOD(unity_ProbeVolumeSH, lpCoord, 0);
            lpCoord.x += 0.25;
            shAb = UNITY_SAMPLE_TEX3D_LOD(unity_ProbeVolumeSH, lpCoord, 0);
            usedLPPV = true;
            if (!clarIsFinite3(lpCoord) || !clarIsFinite4(shAr) || !clarIsFinite4(shAg) || !clarIsFinite4(shAb))
            {
                shAr = unity_SHAr;
                shAg = unity_SHAg;
                shAb = unity_SHAb;
                usedLPPV = false;
            }
        }
    #endif

    if (!clarIsFinite4(shAr) || !clarIsFinite4(shAg) || !clarIsFinite4(shAb))
    {
        return;
    }

    // Recover exact spherical mean L0 (Unity subtracts L2_z0 / 3 from unity_SH*.w in non-LPPV SH9!)
    float3 shW = float3(shAr.w, shAg.w, shAb.w);
    if (!usedLPPV && clarIsFinite4(unity_SHBr) && clarIsFinite4(unity_SHBg) && clarIsFinite4(unity_SHBb))
    {
        shW += float3(unity_SHBr.z, unity_SHBg.z, unity_SHBb.z) * 0.33333333;
    }
    L0  = max(shW, 0.0);
    L1r = shAr.xyz;
    L1g = shAg.xyz;
    L1b = shAb.xyz;
    valid = 1.0;
}


// Preserve signed first-order direction. A missing channel cannot carry a
// directional lobe. Bound inputs before length, dot and the nonlinear SH fit.
// Probe readers and the regular-volume sampler have already checked L1.
// Check L0 after the baked L2 correction, which can overflow for corrupt SH.
void clarBoundProbe(inout float3 l0, inout float3 lr, inout float3 lg, inout float3 lb)
{
    l0 = clarIsFinite3(l0) ? clamp(l0, 0.0, 65504.0) : 0.0;
    float3 bound = l0 * 2.0;
    lr = clamp(lr, -bound.r, bound.r);
    lg = clamp(lg, -bound.g, bound.g);
    lb = clamp(lb, -bound.b, bound.b);
}

void clarBoundSH(inout float3 l0, inout float3 lr, inout float3 lg, inout float3 lb)
{
    if (!clarIsFinite3(lr)) lr = 0.0;
    if (!clarIsFinite3(lg)) lg = 0.0;
    if (!clarIsFinite3(lb)) lb = 0.0;
    clarBoundProbe(l0, lr, lg, lb);
}

// Resolve one ambient field. Regular VRCLV already includes its own probe
// transition. A valid black volume is authoritative. Only bad data falls back.
float clarResolveAmbientSH(ClarVRCLVCache cache, bool regular, inout float3 l0, inout float3 lr,
                            inout float3 lg, inout float3 lb)
{
    #if defined(LIGHTMAP_ON)
        // Baked receivers already have their ambient. Retain explicit emitters.
        l0 = 0.0; lr = 0.0; lg = 0.0; lb = 0.0;
        return 0.0;
    #else
        if (!regular)
        {
            l0 = cache.baked.L0; lr = cache.baked.r; lg = cache.baked.g; lb = cache.baked.b;
        }
        clarBoundProbe(l0, lr, lg, lb);
        float w = cache.live.weight;
        float3 p0 = cache.live.L0, pr = cache.live.r, pg = cache.live.g, pb = cache.live.b;
        if (w <= 0.001) return 0.0;
        clarBoundProbe(p0, pr, pg, pb);
        l0 = lerp(l0, p0, w);
        lr = lerp(lr, pr, w);
        lg = lerp(lg, pg, w);
        lb = lerp(lb, pb, w);
        return w;
    #endif
}

// lilToon's LIL_FORCE_SCENE_LIGHT also updates its own min/max/mono/unlit.
// Read its scene global here without changing any serialized lighting slider.
float clarSceneFloor()
{
    if (_UdonForceSceneLighting || !clarIsFinite1(_LightMinLimit) || !clarIsFinite1(_LightMaxLimit)) return 0.0;
    return clamp(_LightMinLimit, 0.0, max(_LightMaxLimit, 0.0));
}

// Only cast-shadow tint uses this continuous ambient blend; base lighting and GI bounce keep their own inputs.
float4 clarGetCastShadowEnvironment(float3 positionWS, ClarVRCLVCache lvCache)
{
    if (!clarIsFinite1(_ClarDarkShadowLift))
        return 0.0;
    float keep = 1.0 - saturate(-_ClarDarkShadowLift);
    if (_ClarUseRealtimeGI < 0.5 || _ClarWorldLightMatch <= 0.0 || _MonochromeLighting >= 0.999 || keep <= 0.0)
        return 0.0;

    if (clarUnifiedLighting()) return lvCache.castShadowVolume * float4((keep * keep * sqrt(keep)).xxx, 1.0);
    float4 ambient = lvCache.castShadowVolume;
    if (ambient.w < 0.5) ambient = float4(lvCache.baked.L0, lvCache.baked.weight);
    ambient.rgb = min(ambient.rgb, 65504.0);
    if (lvCache.live.weight > 0.0)
        ambient = float4(lerp(ambient.rgb, min(lvCache.live.L0, 65504.0), lvCache.live.weight), 1.0);

    ambient.rgb *= keep * keep * sqrt(keep);
    return ambient;
}

// Camera-invariant per-pixel World-Matched Base Illumination (Body + Outline!):
//   1. Evaluates VRC Light Volumes v3 ONCE per pixel (caches SH + 128-light specular for clarGatherRealtimeGI).
//   2. Evaluates Geomerics non-linear L1 SH + Soft-Toe Dark Rescue across VRCLV, ClarGI Probe, and Baked Light Probes,
//      smoothly synchronizing Body AND Outline to true scene lighting without flat _LightMinLimit grey washout
//      or pitch-black dark/baked collapse.
// VRCLV clustering is disabled above. Use one traversal of the public
// contribution helper for both material modes, and branch only for the BRDF.
// The provider owns cookies, shadow masks, attenuation and light shape.
#if !defined(LIL_OUTLINE)
void clarGatherVolumePoints(float3 pos, float3 N, float3 V, float smoothness, float3 f0, bool glossy,
                             inout float3 L0, inout float3 r, inout float3 g, inout float3 b, inout float3 spec)
{
    #if VRCLV_LIGHTS_SUPPORTED
        uint count = min((uint)_UdonPointLightVolumeCount, VRCLV_MAX_LIGHTS_COUNT);
        uint budget = min((uint)_UdonLightVolumeAdditiveMaxOverdraw, count);
        float perceptual = max(1.0 - smoothness, VRCLV_MIN_SPECULAR_PERCEPTUAL_ROUGHNESS);
        float rough = perceptual * perceptual;
        float nv = max(dot(N,V), VRCLV_MIN_N_DOT_V);
        [loop]
        for (uint i = 0; i < count && budget > 0u; ++i)
        {
            float3 energy, moment, dir;
            float spreadSq, visibility;
            if (!LV_PointLightVolumeContribution(i, pos, N * 1.5, 0.5, energy, moment, dir, spreadSq, visibility))
                continue;
            --budget;
            if (!clarIsFinite3(energy) || !clarIsFinite3(moment) || !clarIsFinite1(visibility)) continue;
            energy *= visibility;
            if (!any(energy)) continue;
            L0 += energy;
            r += moment * energy.r;
            g += moment * energy.g;
            b += moment * energy.b;
            UNITY_BRANCH
            if (glossy && clarIsFinite3(dir) && clarIsFinite1(spreadSq))
            {
                #if defined(LV_CUSTOM_SPECULAR_BRDF)
                    spec += LV_SpecularBRDFDirection_Custom(f0, rough, rough*rough, nv, N, V, energy, dir, spreadSq);
                #else
                    spec += LV_SpecularBRDFDirection(f0, rough, rough*rough, nv, N, V, energy, dir, spreadSq);
                #endif
            }
        }
    #endif
}
#endif

void clarInjectVRCLVBaseLightingCached(inout lilFragData fd, out ClarVRCLVCache lvCache)
{
    lvCache = (ClarVRCLVCache)0;

    float3 safeN = clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0));
    #if !defined(LIL_OUTLINE)
        float3 facingN = clarGetFacingNormal(safeN, fd.facing);
    #else
        float3 facingN = safeN;
    #endif

    // 1. Optional VRC Light Volumes v3 single-pass evaluation (strictly gated by _ClarUseRealtimeGI >= 0.5 so "Disable All" restores stock lilToon!)
    //    Separates baked Light Volumes (Regular + Additive) from dynamic VRCLV Point Light Volumes so Pitch-Dark (-1.0)
    //    crushes baked room ambient cleanly while keeping dynamic VRCLV point lights alive like realtime Unity point lights!
    bool unified = clarUnifiedLighting() && _ClarUseRealtimeGI >= 0.5;
    bool hasVRCLV = false;
    bool hasVRCLVPoints = false;
    float3 volL0 = 0.0, volL1r = 0.0, volL1g = 0.0, volL1b = 0.0;
    float3 ptL0  = 0.0, ptL1r  = 0.0, ptL1g  = 0.0, ptL1b  = 0.0;
    float3 lvL0  = 0.0, lvL1r  = 0.0, lvL1g  = 0.0, lvL1b  = 0.0;
    float3 volSpec = 0.0;
    float3 dynPtSpec = 0.0;
    bool useVolumes = _ClarUseRealtimeGI >= 0.5 && LightVolumesEnabled() > 0.5;
    if (useVolumes)
    {
        useVolumes = clarIsFinite1(_UdonLightVolumeEnabled) && clarIsFinite1(_UdonLightVolumeAdditiveMaxOverdraw) && clarIsFinite3(fd.positionWS) && clarIsFinite1(_UdonLightVolumeCount)
                  && clarIsFinite1(_UdonLightVolumeAdditiveCount) && clarIsFinite1(_UdonPointLightVolumeCount)
                  && _UdonLightVolumeCount >= _UdonLightVolumeAdditiveCount && _UdonLightVolumeAdditiveCount >= 0.0
                  && _UdonPointLightVolumeCount >= 0.0 && _UdonLightVolumeAdditiveMaxOverdraw >= 0.0
                  && _UdonLightVolumeCount <= VRCLV_MAX_VOLUMES_COUNT && _UdonPointLightVolumeCount <= VRCLV_MAX_LIGHTS_COUNT
                  && (!unified || _UdonLightVolumeCount > 0.0 || _UdonPointLightVolumeCount > 0.0);
    }
    bool regular = useVolumes && (!unified || _UdonLightVolumeCount > _UdonLightVolumeAdditiveCount);
    #if defined(LIGHTMAP_ON)
        regular = regular && !unified;
    #endif
    if (regular)
    {
        LV_LightVolumeRegularSH(fd.positionWS, volL0, volL1r, volL1g, volL1b);
        regular = clarIsFinite3(volL0) && clarIsFinite3(volL1r) && clarIsFinite3(volL1g) && clarIsFinite3(volL1b);
    }
    if (_ClarUseRealtimeGI >= 0.5)
    {
        if (!regular || !unified)
            clarSampleUnityBakedProbeSH(fd.positionWS, lvCache.baked.weight, lvCache.baked.L0,
                                      lvCache.baked.r, lvCache.baked.g, lvCache.baked.b);
        #if defined(LIGHTMAP_ON)
        if (!unified)
        #endif
            clarSampleLiveProbeSH(fd.positionWS, lvCache.live.weight, lvCache.live.L0,
                                  lvCache.live.r, lvCache.live.g, lvCache.live.b);
    }
    if (unified)
    {
        lvCache.liveMix = clarResolveAmbientSH(lvCache, regular, volL0, volL1r, volL1g, volL1b);
        if (!useVolumes)
        {
            lvL0 = volL0; lvL1r = volL1r; lvL1g = volL1g; lvL1b = volL1b;
            lvCache.L0 = lvL0; lvCache.L1r = lvL1r; lvCache.L1g = lvL1g; lvCache.L1b = lvL1b;
            lvCache.castShadowVolume = float4(volL0, 1.0);
        }
        // A bad Unity probe may already have reached the interpolated stock color.
        if (!clarIsFinite3(fd.lightColor)) fd.lightColor = 0.0;
        #if !defined(LIL_OUTLINE)
            if (!clarIsFinite3(fd.indLightColor)) fd.indLightColor = 0.0;
        #endif
        if (!clarIsFinite3(fd.L) || !clarIsFinite1(fd.ln))
        {
            fd.L = float3(0.0, 1.0, 0.0);
            fd.ln = dot(fd.L, safeN);
        }
    }
    if (useVolumes)
    {
        // Additive volumes are independent emitters, outside the probe blend.
        // Isolate them so a broken emitter cannot invalidate the entire room.
        float3 a0 = unified ? 0.0 : volL0, ar = unified ? 0.0 : volL1r;
        float3 ag = unified ? 0.0 : volL1g, ab = unified ? 0.0 : volL1b;
        LV_LightVolumeAdditiveSH(fd.positionWS, a0, ar, ag, ab);
        if (unified)
        {
            clarBoundSH(a0, ar, ag, ab);
            volL0 += a0; volL1r += ar; volL1g += ag; volL1b += ab;
        }
        else
        {
            volL0 = a0; volL1r = ar; volL1g = ag; volL1b = ab;
        }

        #if !defined(LIL_OUTLINE)
        bool glossy = _ClarUseGGXSpec > 0.5 && _ClarGGXStrength > 0.001;
        float3 safeV = clarSafeNormalize(fd.V, float3(0.0, 0.0, 1.0));
        float lvSmooth = clamp(1.0 - _ClarGGXRoughness, 0.05, 0.94);
        float3 lvF0 = lerp(float3(0.04, 0.04, 0.04), max(fd.albedo, 0.04), saturate(_ClarGGXAlbedoTint));
        if (glossy)
        {
            #if defined(LV_CUSTOM_SH_SPECULAR_BRDF)
                volSpec = LV_SpecularBRDFSH_Custom(lvF0, lvSmooth, facingN, safeV, volL0, volL1r, volL1g, volL1b);
            #else
                volSpec = LV_Specular(lvF0, lvSmooth, facingN, safeV, volL0, volL1r + volL1g + volL1b);
            #endif
        }
        clarGatherVolumePoints(fd.positionWS, facingN, safeV, lvSmooth, lvF0, glossy,
                                ptL0, ptL1r, ptL1g, ptL1b, dynPtSpec);
        #else
            LV_PointLightVolumeSH(fd.positionWS, safeN, 3.0, ptL0, ptL1r, ptL1g, ptL1b);
        #endif

        if (!clarIsFinite3(volL0) || !clarIsFinite3(volL1r) || !clarIsFinite3(volL1g) || !clarIsFinite3(volL1b))
        {
            volL0 = 0.0; volL1r = 0.0; volL1g = 0.0; volL1b = 0.0;
        }
        else
        {
            volL0 = max(volL0, 0.0);
            // Cache before the LIGHTMAP_ON early return; never feed this back into base lighting.
            lvCache.castShadowVolume = float4(volL0, 1.0);
        }

        if (!clarIsFinite3(ptL0) || !clarIsFinite3(ptL1r) || !clarIsFinite3(ptL1g) || !clarIsFinite3(ptL1b))
        {
            ptL0 = 0.0; ptL1r = 0.0; ptL1g = 0.0; ptL1b = 0.0;
        }
        else
        {
            ptL0 = max(ptL0, 0.0);
            hasVRCLVPoints = (dot(ptL0, float3(1.0, 1.0, 1.0)) > 1e-5);
        }

        if (unified) clarBoundProbe(ptL0, ptL1r, ptL1g, ptL1b);
        lvL0  = volL0  + ptL0;
        lvL1r = volL1r + ptL1r;
        lvL1g = volL1g + ptL1g;
        lvL1b = volL1b + ptL1b;
        hasVRCLV = true;
        lvCache.valid = 1.0;
        lvCache.L0 = lvL0;
        lvCache.L1r = lvL1r;
        lvCache.L1g = lvL1g;
        lvCache.L1b = lvL1b;
        lvCache.pointSpec = clarIsFinite3(volSpec) ? max(volSpec, 0.0) : 0.0;
        lvCache.dynamicPointSpec = clarIsFinite3(dynPtSpec) ? max(dynPtSpec, 0.0) : 0.0;
    }

    float mono = saturate(_MonochromeLighting);
    float unlit = saturate(_AsUnlit);
    float safeMaxLim = clarIsFinite1(_LightMaxLimit) ? clamp(_LightMaxLimit, 0.05, 16.0) : 1.0;
    bool guardEnabled = clarIsBloomGuardEnabled();
    float inputCeil = guardEnabled ? min(safeMaxLim, max(clarGetBloomGuardCeiling() * 1.12, 0.96)) : safeMaxLim;
    float3 dirSunRaw = clarIsFinite3(_LightColor0.rgb) ? max(_LightColor0.rgb, 0.0) : float3(0.0, 0.0, 0.0);

    // Preserve existing VRCLV base injection & camera-invariant dominant light direction when VRCLV is active
    // On LIGHTMAP_ON static meshes, preserve baked unity_Lightmap in fd.lightColor (never overwrite with VRCLV/stale SH)!
    #if !defined(LIGHTMAP_ON)
    if (hasVRCLV)
    {
        float3 mainDir = _WorldSpaceLightPos0.xyz * OpenLitLuminance(dirSunRaw);
        float3 sh9Dir = (lvL1r + lvL1g + lvL1b) * 0.3333333;
        float3 sh9DirAbs = float3(sh9Dir.x, abs(sh9Dir.y), sh9Dir.z);
        float3 customDir = ComputeCustomLightDirection(_LightDirectionOverride);
        float3 fallbackDir = float3(0.001, 0.002, 0.001);

        float3 newL = clarSafeNormalize(sh9DirAbs + mainDir + customDir + fallbackDir, float3(0.0, 1.0, 0.0));
        float3 domN = clarSafeNormalize(sh9Dir, newL);
        float3 l1Dom = float3(dot(lvL1r, domN), dot(lvL1g, domN), dot(lvL1b, domN));

        float3 shMax = max(lvL0 + max(l1Dom, 0.0), 0.0);
        float3 shMin = max(lvL0 - max(l1Dom, 0.0) * 0.35, lvL0 * 0.55);
        #if defined(UNITY_COLORSPACE_GAMMA)
            shMax = LinearToGammaSpace(shMax);
            shMin = LinearToGammaSpace(shMin);
        #endif

        float3 rawDirect = shMax + dirSunRaw;
        float minLight = clarSceneFloor();
        float3 directLight = guardEnabled
            ? clarApplySoftShoulderColor(max(rawDirect, min(minLight, safeMaxLim)), inputCeil, 0.65, 0.85)
            : clamp(rawDirect, minLight, safeMaxLim);
        directLight = lerp(directLight, lilGray(directLight).xxx, mono);
        directLight = lerp(directLight, float3(1.0, 1.0, 1.0), unlit);

        fd.L = newL;
        fd.ln = dot(fd.L, fd.N);
        fd.lightColor = directLight;
        #if !defined(LIL_OUTLINE)
            float3 indirectLight = guardEnabled
                ? clarApplySoftShoulderColor(max(shMin, 0.0), inputCeil, 0.65, 0.85)
                : clamp(shMin, 0.0, safeMaxLim);
            indirectLight = lerp(indirectLight, lilGray(indirectLight).xxx, mono);
            indirectLight = lerp(indirectLight, float3(0.0, 0.0, 0.0), unlit);
            fd.indLightColor = indirectLight;
        #endif
    }
    #if defined(LIL_OUTLINE)
    else
    {
        // LIL_OUTLINE omits LIL_V2F_LIGHTDIRECTION (leaving fd.L at lilInitFragData's dummy (0,1,0)):
        // reconstruct true ForwardBase dominant light direction (Directional Sun + Baked SH9/LPPV + Custom Override)!
        float3 olMainDir = _WorldSpaceLightPos0.xyz * OpenLitLuminance(dirSunRaw);
        ClarProbeBands ol = lvCache.baked;
        if (_ClarUseRealtimeGI < 0.5)
            clarSampleUnityBakedProbeSH(fd.positionWS, ol.weight, ol.L0, ol.r, ol.g, ol.b);
        float3 olShDir = (ol.weight > 0.5)
            ? ((ol.r + ol.g + ol.b) * 0.3333333)
            : ((unity_SHAr.xyz + unity_SHAg.xyz + unity_SHAb.xyz) * 0.3333333);
        float3 olShDirAbs = float3(olShDir.x, abs(olShDir.y), olShDir.z);
        float3 olCustomDir = ComputeCustomLightDirection(_LightDirectionOverride);
        float3 olFallbackDir = float3(0.001, 0.002, 0.001);
        fd.L = clarSafeNormalize(olShDirAbs + olMainDir + olCustomDir + olFallbackDir, float3(0.0, 1.0, 0.0));
        fd.ln = dot(fd.L, fd.N);
    }
    #endif
    #else
    #if defined(LIL_OUTLINE)
    {
        float3 olMainDir = _WorldSpaceLightPos0.xyz * OpenLitLuminance(dirSunRaw);
        float3 olCustomDir = ComputeCustomLightDirection(_LightDirectionOverride);
        float3 olFallbackDir = float3(0.001, 0.002, 0.001);
        fd.L = clarSafeNormalize(olMainDir + olCustomDir + olFallbackDir, float3(0.0, 1.0, 0.0));
        fd.ln = dot(fd.L, fd.N);
    }
    #endif
    return;
    #endif

    // 2. Unified World-Matched Geomerics Non-Linear SH + Bidirectional Dark Control (VRCLV -> ClarGI Live Probe -> Unity Baked SH9)
    //   _ClarDarkShadowLift > 0: Monotonic Soft-Toe Dark Rescue (reads baked probes cleanly in dim rooms)
    //   _ClarDarkShadowLift = 0: Exact 1:1 physical probes/lights
    //   _ClarDarkShadowLift < 0: Smoothly crushes ambient/probe GI toward 0.0000 (at -1.0 -> strict pure black in baked/unlit areas!)
    float crush = saturate(-_ClarDarkShadowLift);
    float worldMatch = (_ClarUseRealtimeGI >= 0.5) ? (max(saturate(_ClarWorldLightMatch), crush) * (1.0 - unlit)) : 0.0;
    if (worldMatch <= 0.001)
    {
        return;
    }

    float probeW = unified ? lvCache.liveMix : lvCache.live.weight;
    float3 prL0 = lvCache.live.L0, prL1r = lvCache.live.r, prL1g = lvCache.live.g, prL1b = lvCache.live.b;

    float3 srcL0 = 0.0, srcL1r = 0.0, srcL1g = 0.0, srcL1b = 0.0;
    float3 bakedAmbientL0 = 0.0, bakedAmbientL1r = 0.0, bakedAmbientL1g = 0.0, bakedAmbientL1b = 0.0;
    bool hasSource = false;
    if (unified)
    {
        srcL0 = lvL0; srcL1r = lvL1r; srcL1g = lvL1g; srcL1b = lvL1b;
        bakedAmbientL0 = volL0; bakedAmbientL1r = volL1r; bakedAmbientL1g = volL1g; bakedAmbientL1b = volL1b;
        hasSource = true;
    }
    else if (hasVRCLV && probeW > 0.001)
    {
        float mixLive = saturate(probeW * 0.65);
        srcL0  = lerp(lvL0,  max(lvL0 * 0.55 + prL0 * 0.75, prL0), mixLive);
        srcL1r = lerp(lvL1r, lvL1r * 0.55 + prL1r * 0.85, mixLive);
        srcL1g = lerp(lvL1g, lvL1g * 0.55 + prL1g * 0.85, mixLive);
        srcL1b = lerp(lvL1b, lvL1b * 0.55 + prL1b * 0.85, mixLive);
        bakedAmbientL0  = lerp(volL0,  max(volL0 * 0.55 + prL0 * 0.75, prL0), mixLive);
        bakedAmbientL1r = lerp(volL1r, volL1r * 0.55 + prL1r * 0.85, mixLive);
        bakedAmbientL1g = lerp(volL1g, volL1g * 0.55 + prL1g * 0.85, mixLive);
        bakedAmbientL1b = lerp(volL1b, volL1b * 0.55 + prL1b * 0.85, mixLive);
        hasSource = true;
    }
    else if (hasVRCLV)
    {
        srcL0 = lvL0; srcL1r = lvL1r; srcL1g = lvL1g; srcL1b = lvL1b;
        bakedAmbientL0 = volL0; bakedAmbientL1r = volL1r; bakedAmbientL1g = volL1g; bakedAmbientL1b = volL1b;
        hasSource = true;
    }
    else
    {
        float w = probeW > 0.001 ? probeW : 0.0;
        srcL0  = lerp(lvCache.baked.L0, prL0, w);
        srcL1r = lerp(lvCache.baked.r, prL1r, w);
        srcL1g = lerp(lvCache.baked.g, prL1g, w);
        srcL1b = lerp(lvCache.baked.b, prL1b, w);
        bakedAmbientL0 = srcL0; bakedAmbientL1r = srcL1r; bakedAmbientL1g = srcL1g; bakedAmbientL1b = srcL1b;
        hasSource = w > 0.0 || lvCache.baked.weight > 0.5;
    }

    if (!hasSource)
    {
        return;
    }

    // Sky-up normal bias on faces/skin prevents dark floor-probe blotches under cheeks/chin
    // while keeping full left/right warm-cool directional wrap and 100% camera-orbit invariance!
    #if !defined(LIL_OUTLINE)
        float upBias = saturate(_ClarGIFaceCleanliness * 0.42);
    #else
        float upBias = 0.22;
    #endif
    float3 shN = clarSafeNormalize(lerp(facingN, float3(0.0, 1.0, 0.0), upBias), facingN);

    float3 l1LumDir = srcL1r * 0.299 + srcL1g * 0.587 + srcL1b * 0.114;
    float l1Len = length(l1LumDir);
    float3 domDir = (l1Len > 1e-4) ? (l1LumDir / l1Len) : float3(0.0, 1.0, 0.0);

    float3 geoSH   = clarEvaluateGeomericsSH(srcL0, srcL1r, srcL1g, srcL1b, shN);
    float3 geoPeak = clarEvaluateGeomericsSH(srcL0, srcL1r, srcL1g, srcL1b, domDir);

    #if defined(UNITY_COLORSPACE_GAMMA)
        float3 sunLinear = GammaToLinearSpace(dirSunRaw);
    #else
        float3 sunLinear = dirSunRaw;
    #endif

    float sunLum     = dot(sunLinear, float3(0.2126, 0.7152, 0.0722));
    float geoPeakLum = dot(geoPeak,   float3(0.2126, 0.7152, 0.0722));
    float bakedOnlyRatio = saturate(geoPeakLum / max(geoPeakLum + sunLum * 2.5, 1e-4));

    // Bidirectional Dark Control:
    //   +0..+1: Monotonic Soft-Toe Dark Rescue (0.0000 in pitch-black horror rooms; 1.0x exact in bright daylight!)
    //   -0..-1: Smooth baked ambient/probe crush toward strict 0.0000 while keeping realtime sun, Unity point/spot lights,
    //           AND dynamic VRCLV Point Light Volumes vivid!
    float keepInv = saturate(1.0 - crush);
    float crushFalloff = keepInv * keepInv * sqrt(keepInv);
    float3 rescuedGeoLinear;
    if (crush > 0.001)
    {
        float3 bakedGeoSH = hasVRCLVPoints
            ? clarEvaluateGeomericsSH(bakedAmbientL0, bakedAmbientL1r, bakedAmbientL1g, bakedAmbientL1b, shN)
            : geoSH;
        float3 dynPtGeoSH = hasVRCLVPoints
            ? clarEvaluateGeomericsSH(ptL0, ptL1r, ptL1g, ptL1b, facingN)
            : float3(0.0, 0.0, 0.0);
        rescuedGeoLinear = max(bakedGeoSH, 0.0) * crushFalloff + max(dynPtGeoSH, 0.0);
    }
    else
    {
        rescuedGeoLinear = clarApplySoftToeDarkRescue(geoSH, _ClarDarkShadowLift);
    }
    float3 worldDirectLinear = sunLinear + rescuedGeoLinear;

    #if defined(UNITY_COLORSPACE_GAMMA)
        float3 worldDirect = LinearToGammaSpace(max(worldDirectLinear, 0.0));
        float3 rescuedGeo  = LinearToGammaSpace(max(rescuedGeoLinear, 0.0));
    #else
        float3 worldDirect = max(worldDirectLinear, 0.0);
        float3 rescuedGeo  = max(rescuedGeoLinear, 0.0);
    #endif

    worldDirect = guardEnabled ? clarApplySoftShoulderColor(worldDirect, inputCeil, 0.65, 0.85) : min(worldDirect, safeMaxLim);
    worldDirect = lerp(worldDirect, lilGray(worldDirect).xxx, mono);
    worldDirect = lerp(worldDirect, float3(1.0, 1.0, 1.0), unlit);

    rescuedGeo = guardEnabled ? clarApplySoftShoulderColor(rescuedGeo, inputCeil, 0.65, 0.85) : min(rescuedGeo, safeMaxLim);
    rescuedGeo = lerp(rescuedGeo, lilGray(rescuedGeo).xxx, mono);

    // Opt in explicitly: existing materials can have a nonzero stock minimum.
    // Do not inject ambient energy on top of an already lit direct path.
    UNITY_BRANCH
    if (_ClarAdaptiveShadowFill > 0.5 && _LightMinLimit > 1e-4 && clarIsFinite1(_LightMinLimit))
    {
        float minLight = min(clarSceneFloor(), safeMaxLim);
        float3 directOnly = max(worldDirect - rescuedGeo, 0.0);
        rescuedGeo = max(rescuedGeo, minLight - directOnly);
        worldDirect = max(worldDirect, minLight);
    }

    fd.lightColor = lerp(fd.lightColor, worldDirect, worldMatch);
    #if !defined(LIL_OUTLINE)
        float3 worldInd = lerp(rescuedGeo, float3(0.0, 0.0, 0.0), unlit);
        fd.indLightColor = lerp(fd.indLightColor, worldInd, worldMatch);
    #endif

    // In ClarGI-only rooms without a strong realtime directional light, also align dominant shading vector fd.L cleanly
    if (!hasVRCLV && probeW > 0.001 && l1Len > 0.01 && sunLum < 0.05)
    {
        float3 probeDirAbs = float3(domDir.x, abs(domDir.y), domDir.z);
        fd.L = clarSafeNormalize(lerp(fd.L, probeDirAbs, saturate(probeW * worldMatch * 0.85)), fd.L);
        fd.ln = dot(fd.L, fd.N);
    }

    lvCache.worldMatched = worldMatch;
    lvCache.bakedOnlyRatio = bakedOnlyRatio;
    lvCache.rescuedGeoSH = rescuedGeo;
}

void clarInjectVRCLVBaseLighting(inout lilFragData fd)
{
    ClarVRCLVCache unusedCache;
    clarInjectVRCLVBaseLightingCached(fd, unusedCache);
}

// Evaluates ONLY the live VRC Light Volume diffuse color (WITHOUT adding baked _LightColor0 sun back in!)
// Used by static Subtractive so live colored Light Volumes survive alongside dim baked lightmaps on BOTH Body and Outline.
float3 clarGetLiveVolumeDiffuseColor(ClarVRCLVCache lvCache, float3 N)
{
    if (lvCache.valid < 0.5)
    {
        return float3(0.0, 0.0, 0.0);
    }
    float3 safeN = clarSafeNormalize(N, float3(0.0, 1.0, 0.0));
    float3 lvCol = clarEvaluateGeomericsSH(lvCache.L0, lvCache.L1r, lvCache.L1g, lvCache.L1b, safeN);
    #if defined(UNITY_COLORSPACE_GAMMA)
        lvCol = LinearToGammaSpace(max(lvCol, 0.0));
    #endif
    return clarIsFinite3(lvCol) ? max(lvCol, 0.0) : float3(0.0, 0.0, 0.0);
}

#if !defined(LIL_OUTLINE)

ClarGIData clarGatherRealtimeGI(lilFragData fd, ClarVRCLVCache lvCache)
{
    ClarGIData gi = (ClarGIData)0;
    gi.active = 0.0;
    gi.isBakedFallback = 0.0;
    gi.baseInjectedMix = 0.0;
    gi.worldMatched = lvCache.worldMatched;
    gi.bakedOnlyRatio = lvCache.bakedOnlyRatio;
    gi.rescuedGeoSH = lvCache.rescuedGeoSH;
    gi.L0 = 0.0; gi.L1r = 0.0; gi.L1g = 0.0; gi.L1b = 0.0;
    gi.dominantDirWS = float3(0.0, 1.0, 0.0);
    gi.dominantColor = 0.0;
    gi.directionality = 0.0;
    gi.pointSpec = 0.0;
    gi.dynamicPointSpec = 0.0;

    if (_ClarUseRealtimeGI >= 0.5)
    {
        // 1. Reuse cached per-pixel VRC Light Volumes v3 result from BEFORE_SHADOW (zero redundant 3D/128-light sampling!)
        bool useBakedFallback = false;
        if (clarUnifiedLighting())
        {
            gi.L0 = lvCache.L0; gi.L1r = lvCache.L1r; gi.L1g = lvCache.L1g; gi.L1b = lvCache.L1b;
            gi.ambientL0 = lvCache.castShadowVolume.rgb;
            gi.active = smoothstep(0.0, 0.001, dot(gi.L0, CLARNTOON_CAST_SHADOW_LUMA));
            gi.pointSpec = lvCache.pointSpec;
            gi.dynamicPointSpec = lvCache.dynamicPointSpec;
            gi.isBakedFallback = lvCache.valid < 0.5 ? 1.0 - lvCache.liveMix : 0.0;
            gi.baseInjectedMix = max(lvCache.valid, gi.worldMatched);
        }
        else
        {
            bool hasVRCLV = (lvCache.valid > 0.5);
            float3 lvL0 = lvCache.L0, lvL1r = lvCache.L1r, lvL1g = lvCache.L1g, lvL1b = lvCache.L1b;
            if (hasVRCLV)
            {
                gi.pointSpec = lvCache.pointSpec;
                gi.dynamicPointSpec = lvCache.dynamicPointSpec;
                gi.active = 1.0;
            }

            // 2. ClarGI Real-Time Local Probe (32x32 Live Scene Capture -> 4x1 GPU CRT SH Integrator)
            gi.ambientL0 = lvCache.baked.L0;
            float probeW = lvCache.live.weight;
            float3 prL0 = lvCache.live.L0, prL1r = lvCache.live.r, prL1g = lvCache.live.g, prL1b = lvCache.live.b;
            if (probeW > 0.001)
            {
                gi.active = max(gi.active, probeW);
            }

            // 3. Layer 3 Fallback: Standard Unity / Bakery Baked Light Probes (SH9) & LPPV!
            float3 bkL0 = 0.0, bkL1r = 0.0, bkL1g = 0.0, bkL1b = 0.0;
            if (gi.active <= 0.001 && (_ClarBakedProbeBounce > 0.001 || gi.worldMatched > 0.001))
            {
                float bkValid = lvCache.baked.weight;
                bkL0 = lvCache.baked.L0; bkL1r = lvCache.baked.r; bkL1g = lvCache.baked.g; bkL1b = lvCache.baked.b;
                if (bkValid > 0.5)
                {
                    float dirEnergy = length(bkL1r) + length(bkL1g) + length(bkL1b);
                    float totalEnergy = dot(bkL0, float3(1.0, 1.0, 1.0)) + dirEnergy;
                    if (dirEnergy > 0.012 || (gi.worldMatched > 0.001 && totalEnergy > 0.001))
                    {
                        useBakedFallback = true;
                        float dirAct = smoothstep(0.012, 0.11, dirEnergy);
                        float ambAct = (gi.worldMatched > 0.001) ? smoothstep(0.001, 0.015, totalEnergy) : 0.0;
                        gi.active = max(dirAct, ambAct);
                        gi.isBakedFallback = 1.0;
                    }
                }
            }

            if (gi.active > 0.001)
            {
                if (hasVRCLV && probeW > 0.001)
                {
                    float mixLive = saturate(probeW * 0.65);
                    gi.L0  = lerp(lvL0,  max(lvL0 * 0.55 + prL0 * 0.75, prL0), mixLive);
                    gi.L1r = lerp(lvL1r, lvL1r * 0.55 + prL1r * 0.85, mixLive);
                    gi.L1g = lerp(lvL1g, lvL1g * 0.55 + prL1g * 0.85, mixLive);
                    gi.L1b = lerp(lvL1b, lvL1b * 0.55 + prL1b * 0.85, mixLive);
                    gi.baseInjectedMix = max(1.0 - mixLive, gi.worldMatched);
                }
                else if (hasVRCLV)
                {
                    gi.L0 = lvL0; gi.L1r = lvL1r; gi.L1g = lvL1g; gi.L1b = lvL1b;
                    gi.baseInjectedMix = 1.0;
                }
                else if (probeW > 0.001)
                {
                    gi.L0  = prL0  * probeW;
                    gi.L1r = prL1r * probeW;
                    gi.L1g = prL1g * probeW;
                    gi.L1b = prL1b * probeW;
                    gi.baseInjectedMix = gi.worldMatched * probeW;
                }
                else if (useBakedFallback)
                {
                    gi.L0 = bkL0; gi.L1r = bkL1r; gi.L1g = bkL1g; gi.L1b = bkL1b;
                    gi.baseInjectedMix = gi.worldMatched;
                }
            }
        }

        if (gi.active > 0.001)
        {
            float3 l1LumDir = gi.L1r * 0.299 + gi.L1g * 0.587 + gi.L1b * 0.114;
            float3 l1MaxDir = gi.L1r + gi.L1g + gi.L1b;
            float lumLen = length(l1LumDir);
            float maxLen = length(l1MaxDir);
            float3 domDir = (lumLen > 1e-4) ? (l1LumDir / lumLen) : ((maxLen > 1e-4) ? (l1MaxDir / maxLen) : float3(0.0, 1.0, 0.0));

            float l0Lum = max(dot(gi.L0, float3(0.299, 0.587, 0.114)), 0.05);
            gi.dominantDirWS = domDir;
            gi.directionality = saturate(max(lumLen, maxLen * 0.35) / max(l0Lum * 1.15, 0.10));
            gi.dominantColor = clarEvaluateGeomericsSH(gi.L0, gi.L1r, gi.L1g, gi.L1b, domDir);
            // Match the baked diffuse falloff. Do not attenuate live probes or dynamic point lights.
            if (useBakedFallback)
            {
                float keep = saturate(1.0 + _ClarDarkShadowLift);
                gi.dominantColor *= keep * keep * sqrt(keep);
            }
        }
    }

    return gi;
}

float clarBakedCastScale(float bakedWeight, float castAtten)
{
    if (!clarIsFinite1(castAtten)) return 1.0;
    float bakedScale = lerp(0.38, 1.0, saturate(castAtten));
    // A partially blended ClarGI probe has a continuous baked share.
    if (clarUnifiedLighting()) return lerp(1.0, bakedScale, saturate(bakedWeight));
    return bakedWeight > 0.5 && castAtten < 0.99 ? bakedScale : 1.0;
}

void clarResolveRealtimeGIShadow(inout lilFragData fd, ClarGIData gi, float unlitKeep,
                               float castShadowAtten, out float3 deferredSpec)
{
    deferredSpec = 0.0;
    float crush = saturate(-_ClarDarkShadowLift);
    float crushKeep = 1.0 - crush;

    // Opt in per material. Recover diffuse skylight only where both a directional
    // key and real ambient irradiance are present. No unlit or additive pedestal.
    float daylight = 0.0;
    #if defined(LIL_BRP) && !defined(LIL_PASS_FORWARDADD) && !defined(LIL_OUTLINE) && !defined(LIGHTMAP_ON)
    float indoor = clarFiniteUnit(_ClarBacklitRecovery);
    if ((indoor > 0.0 || _ClarDayShadowRecovery > 0.0) && _ClarUseRealtimeGI >= 0.5 && unlitKeep > 0.001 &&
        _WorldSpaceLightPos0.w < 0.5 && clarIsFinite4(_WorldSpaceLightPos0) &&
        dot(_WorldSpaceLightPos0.xyz, _WorldSpaceLightPos0.xyz) > 1e-6 && clarIsFinite3(_LightColor0.rgb))
    {
        float3 sky = gi.L0;
        if (clarUnifiedLighting()) sky = gi.ambientL0;
        else if (gi.active <= 0.001 || !clarIsFinite3(sky))
            sky = gi.ambientL0;
        const float3 weights = float3(0.2126, 0.7152, 0.0722);
        float3 key = max(_LightColor0.rgb, 0.0);
        #if defined(UNITY_COLORSPACE_GAMMA)
            key = GammaToLinearSpace(key);
        #endif
        float keyY = dot(key, weights);
        float skyY = dot(max(sky, 0.0), weights);
        daylight = smoothstep(0.07, 0.30, skyY) * smoothstep(0.84, 1.60, keyY)
                 * smoothstep(0.25, 0.58, crushKeep) * saturate(_ClarDayShadowRecovery);
        float shade = 1.0 - saturate(fd.shadowmix);
        float3 bounce = lerp(skyY.xxx, max(sky, 0.0), 0.36 * (1.0 - saturate(_MonochromeLighting)));
        UNITY_BRANCH
        if (_ClarAdaptiveShadowFill > 0.5)
        {
            // Indoor keys can be weak even next to a sunlit window. A real
            // irradiance signal is required, so neither gate lights a black room.
            float lift = saturate(_ClarDarkShadowLift);
            float keyGate = smoothstep(0.12, 0.52, keyY);
            float skyGate = smoothstep(0.008, 0.085, skyY);
            daylight = keyGate * skyGate * smoothstep(0.25, 0.80, crushKeep)
                     * saturate(_ClarDayShadowRecovery);
            shade = max(shade, 1.0 - saturate(castShadowAtten));
            // Limit probe tint on pale shadowed skin and cloth.
            float3 reflected = lerp(skyY.xxx, bounce, 0.55) * 1.80 + min(keyY, 1.15) * 0.41;
            bounce = min(reflected * (1.0 + lift * 0.68), 0.49 + lift * 0.26);
        }
        else
        {
            bounce = min(bounce * 0.84 + min(keyY, 2.0) * 0.052, 0.48);
        }
        // Never stack the two recoveries. Fade the existing response into the
        // new one as the independent slider rises. Pure key or pure SH gives zero.
        if (indoor > 0.0 || (clarUnifiedLighting() && _ClarAdaptiveShadowFill > 0.5))
        {
            float3 N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
            float3 keyDir = clarSafeNormalize(_WorldSpaceLightPos0.xyz, N);
            float back = 1.0 - smoothstep(-0.65, 0.15, dot(N, keyDir));
            float occluded = clarIsFinite1(castShadowAtten) ? 1.0 - saturate(castShadowAtten) : 0.0;
            float shadow = max(1.0 - clarFiniteUnit(fd.shadowmix), occluded);
            float coverage = max(shadow, back * 0.85);
            float3 current = max(fd.col.rgb, 0.0);
            #if defined(UNITY_COLORSPACE_GAMMA)
                current = GammaToLinearSpace(current);
            #endif
            float dark = 1.0 - smoothstep(0.14, 0.52, dot(current, weights));
            float signal = smoothstep(0.055, 0.46, keyY) * smoothstep(0.003, 0.065, skyY)
                         * smoothstep(0.25, 0.80, crushKeep);
            float3 skyTint = lerp(skyY.xxx, max(sky, 0.0), 0.24 * (1.0 - clarFiniteUnit(_MonochromeLighting)));
            float lift = clarFiniteUnit(_ClarDarkShadowLift);
            float3 reflected = (skyTint * 1.65 + min(keyY, 1.15) * 0.36) * (1.0 + lift * 0.52);
            float3 recovered = min(reflected, min(skyY + keyY, 0.48 + lift * 0.22));
            float day = clarFiniteUnit(_ClarDayShadowRecovery);
            float mode = clarUnifiedLighting() && _ClarAdaptiveShadowFill > 0.5 ? 1.0 : saturate(indoor / max(day, 1e-4));
            daylight = lerp(daylight, signal * max(day, indoor), mode);
            shade = lerp(shade, coverage * dark, mode);
            bounce = lerp(bounce, recovered, mode);
        }
        #if defined(UNITY_COLORSPACE_GAMMA)
            bounce = LinearToGammaSpace(bounce);
        #endif
        float3 target = fd.albedo * min(bounce, max(_LightMaxLimit, 0.0));
        if (clarIsFinite3(target))
            fd.col.rgb = lerp(fd.col.rgb, max(fd.col.rgb, target), daylight * shade * unlitKeep);
    }
    #endif

    // When _ClarDarkShadowLift < 0 on materials using stock lilToon shadow (_ClarRampMode == 0, e.g. Face/Skin),
    // smoothly deepen unlit back-facing directional shadow toward pure dark so all parts match Ramp crush!
    if (_ClarUseRealtimeGI >= 0.5 && crush > 0.001 && unlitKeep > 0.001 && _ClarRampMode < 0.5)
    {
        float backDarken = lerp(1.0 - crush * 0.96, 1.0, saturate(fd.shadowmix));
        fd.col.rgb = max(fd.col.rgb * lerp(1.0, backDarken, crush * unlitKeep * (1.0 - daylight)), 0.0);
    }

    bool noBounce = _ClarGIStrength <= 0.001 && gi.isBakedFallback < 0.5;
    if (clarUnifiedLighting())
        noBounce = max(_ClarGIStrength, _ClarBakedProbeBounce * gi.isBakedFallback) <= 0.001;
    if (_ClarUseRealtimeGI < 0.5 || gi.active <= 0.001 || unlitKeep <= 0.001 || (noBounce && gi.worldMatched <= 0.001))
    {
        return;
    }

    float mono = saturate(_MonochromeLighting);
    float safeMaxLim = clarIsFinite1(_LightMaxLimit) ? clamp(_LightMaxLimit, 0.05, 16.0) : 1.0;
    float3 baseN = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
    float3 charUpWS = clarSafeNormalize(mul((float3x3)LIL_MATRIX_M, float3(0.0, 1.0, 0.0)), float3(0.0, 1.0, 0.0));
    float3 charFwdWS = clarSafeNormalize(mul((float3x3)LIL_MATRIX_M, float3(0.0, 0.0, 1.0)), float3(0.0, 0.0, 1.0));
    float3 blendedRef = clarSafeNormalize(baseN * 0.65 + charFwdWS * 0.25 + charUpWS * 0.10, baseN);
    float3 smoothRefN = clarSafeNormalize(lerp(baseN, blendedRef, _ClarGIFaceCleanliness * 0.55), baseN);
    float shadowMask = 1.0 - saturate(fd.shadowmix);
    float faceAtten = lerp(1.0, 0.72, _ClarGIFaceCleanliness);

    // Direct + Indirect energy floor & anime shadow chroma purification (eliminates both pure-baked double-shadow crush
    // and overly dark grey shadows in bright sunlit rooms, while keeping dark neon rooms deep and pitch-black rooms 0.0000!):
    //   - Bright Daylight Room: high rescuedGeoSH softly keeps shadows airy and luminous (Direct * Ramp + Indirect).
    //   - Dark Neon Room: low rescuedGeoSH keeps unlit shadows deep & moody so realtime colored lights pop.
    //   - Pure Baked Room (bakedOnlyRatio -> 1): full Geomerics SH directional shading with zero double-crush.
    // Skybox SH does not contain the realtime caster, so it must not fill that shadow back in.
    float castIndScale = clarBakedCastScale(gi.isBakedFallback, castShadowAtten);
    float indirectFloorWeight = saturate(gi.worldMatched * lerp(0.68, 1.0, gi.bakedOnlyRatio)) * unlitKeep * crushKeep * castIndScale;
    if (indirectFloorWeight > 0.001)
    {
        float albedoLum = dot(fd.albedo, float3(0.2126, 0.7152, 0.0722));
        float chromaBoost = shadowMask * 0.34 * lerp(1.0, 0.55, _ClarGIFaceCleanliness) * (1.0 - mono);
        float3 purifiedAlbedo = max(lerp(float3(albedoLum, albedoLum, albedoLum), fd.albedo, 1.0 + chromaBoost), 0.0);
        float sculptHold = lerp(lerp(0.76, 0.86, gi.bakedOnlyRatio), 1.0, saturate(fd.shadowmix));
        float3 targetIndCol = min(purifiedAlbedo * gi.rescuedGeoSH * sculptHold, fd.albedo * safeMaxLim) * castIndScale;
        if (clarIsFinite3(targetIndCol))
        {
            fd.col.rgb = lerp(fd.col.rgb, max(fd.col.rgb, targetIndCol), indirectFloorWeight);
        }
    }

    // Layer 3 Baked Light Probe / LPPV Directional SH Path
    // Scales legacy post-shadow modulation down by (1 - worldMatched * 0.85) so zero double-counting occurs
    // when per-pixel Geomerics SH is already injected in BEFORE_SHADOW, while preserving 100% legacy behavior at _ClarWorldLightMatch = 0!
    // Both paths evaluate the same signed bands. Only the normal differs.
    float3 sharedIrradiance = 0.0;
    if (clarUnifiedLighting() || gi.isBakedFallback > 0.5)
    {
        float3 shN = smoothRefN;
        if (!clarUnifiedLighting())
            shN = clarSafeNormalize(lerp(smoothRefN, float3(0,1,0), saturate(_ClarGIFaceCleanliness * 0.35)), smoothRefN);
        sharedIrradiance = clarEvaluateGeomericsSH(gi.L0, gi.L1r, gi.L1g, gi.L1b, shN);
    }
    if (clarUnifiedLighting())
    {
        float3 irradiance = sharedIrradiance;
        #if defined(UNITY_COLORSPACE_GAMMA)
            irradiance = LinearToGammaSpace(irradiance);
        #endif
        irradiance = lerp(irradiance, lilGray(irradiance).xxx, mono);
        float strength = lerp(_ClarGIStrength, _ClarBakedProbeBounce, gi.isBakedFallback);
        float weight = saturate(strength * gi.active * faceAtten * shadowMask * max(_ClarGIShadowBounce, 0.0))
                     * unlitKeep * crushKeep * castIndScale;
        float3 goal = fd.albedo * min(irradiance, safeMaxLim);
        if (clarIsFinite3(goal)) fd.col.rgb = lerp(fd.col.rgb, max(fd.col.rgb, goal), weight);
    }
    else if (gi.isBakedFallback > 0.5)
    {
        float residualFactor = saturate(1.0 - gi.worldMatched * 0.85);
        float bakedStr = max(_ClarBakedProbeBounce, 0.0) * gi.active * unlitKeep * residualFactor * crushKeep;
        if (bakedStr <= 0.001) return;

        float3 fullSH = sharedIrradiance;
        if (!clarIsFinite3(fullSH)) return;
        fullSH = lerp(fullSH, lilGray(fullSH).xxx, mono);
        float3 baseL0 = lerp(gi.L0, lilGray(gi.L0).xxx, mono);

        float3 dirGain = max(fullSH - baseL0, 0.0);
        dirGain = dirGain / (1.0 + dirGain * 0.55);

        float3 dirRatio = clamp(fullSH / max(baseL0, float3(0.06, 0.06, 0.06)), 0.42, 1.35);
        float shadeBlend = saturate(bakedStr * 0.42 * faceAtten);
        float3 shadedCol = fd.col.rgb * lerp(float3(1.0, 1.0, 1.0), min(dirRatio, float3(1.0, 1.0, 1.0)), shadeBlend);

        float sideWeight = lerp(0.55, 0.55 + max(_ClarGIShadowBounce, 0.0) * 0.95, shadowMask);

        float shLum = dot(fullSH, float3(0.299, 0.587, 0.114));
        float shMax = max(fullSH.r, max(fullSH.g, fullSH.b));
        float shMin = min(fullSH.r, min(fullSH.g, fullSH.b));
        float shChroma = saturate((shMax - shMin) / max(shMax, 0.05)) * (1.0 - mono);
        float3 shTint = clamp(fullSH / max(shLum, 0.08), 0.38, 1.65);
        shadedCol = lerp(shadedCol, shadedCol * shTint, saturate(bakedStr * faceAtten * sideWeight * shChroma * 0.54));

        float3 rawBounce = fd.albedo * dirGain * (bakedStr * faceAtten * sideWeight * 0.92);
        float3 maxCeil = max(fd.albedo * safeMaxLim, shadedCol);
        float3 headroom = max(maxCeil - shadedCol, 0.0);
        float3 safeBounce = (rawBounce * headroom) / (headroom + rawBounce + 1e-4);
        fd.col.rgb = max(shadedCol + safeBounce, 0.0);
        return;
    }

    // Conservative per-light specular from VRC Light Volumes v3 (soft-knee clamped!):
    //   - Baked volume specular (gi.pointSpec) obeys crushKeep so Pitch-Dark rooms stay 0.0000
    //   - Dynamic point-light specular (gi.dynamicPointSpec) stays active even in Pitch-Dark mode!
    float3 safePtSpec = float3(0.0, 0.0, 0.0);
    if (_ClarUseGGXSpec > 0.5 && _ClarGGXStrength > 0.001)
    {
        float3 rawSpecIn = gi.pointSpec * crushKeep + gi.dynamicPointSpec;
        if (dot(rawSpecIn, float3(1.0, 1.0, 1.0)) > 1e-5)
        {
            float3 ptSpecCol = lerp(rawSpecIn, lilGray(rawSpecIn).xxx, mono);
            float3 scaledSpec = ptSpecCol * (max(_ClarGGXStrength, 0.0) * max(_ClarAddLightSpecScale, 0.0) * faceAtten * 0.48 * unlitKeep);
            safePtSpec = scaledSpec / (1.0 + scaledSpec * 0.75);
        }
    }

    if (clarUnifiedLighting())
    {
        deferredSpec = safePtSpec;
        return;
    }
    if (clarPorcelainEnabled())
    {
        deferredSpec = safePtSpec;
        safePtSpec = 0.0;
    }
    if (_ClarGIStrength <= 0.001)
    {
        fd.col.rgb = max(fd.col.rgb + safePtSpec, 0.0);
        return;
    }

    float3 dirL1 = float3(dot(gi.L1r, smoothRefN), dot(gi.L1g, smoothRefN), dot(gi.L1b, smoothRefN));
    // Separate directional wall-bounce contrast (L1) from bright neutral white room pedestal (L0)
    // so colored walls/screens dye shadows & silhouettes richly while pure neutral rooms stay 100% uncolored!
    // When gi.baseInjectedMix > 0 (VRCLV / ClarGI already injected into fd.lightColor), suppress lit-side L0
    // pedestal so neutral white rooms NEVER double-count brightness while shadow sides & colored L1 walls shine!
    float l0ResidualWeight = lerp(0.58, shadowMask * 0.36, saturate(gi.baseInjectedMix));
    float3 vividDir = max(gi.L0 * l0ResidualWeight + max(dirL1, 0.0) * lerp(1.65, 1.05, saturate(gi.baseInjectedMix)), 0.0);
    float3 tintRefDir = max(gi.L0 * 0.58 + dirL1 * 1.65, 0.0);
    vividDir = lerp(vividDir, lilGray(vividDir).xxx, mono);
    tintRefDir = lerp(tintRefDir, lilGray(tintRefDir).xxx, mono);

    float vividLum = dot(vividDir, float3(0.299, 0.587, 0.114));
    float maxC = max(tintRefDir.r, max(tintRefDir.g, tintRefDir.b));
    float minC = min(tintRefDir.r, min(tintRefDir.g, tintRefDir.b));
    float chroma = saturate((maxC - minC) / max(maxC, 0.05)) * (1.0 - mono);

    float3 purifiedIrr = lerp(vividDir, max(vividDir, float3(vividLum, vividLum, vividLum) * 0.80), _ClarGIFaceCleanliness * 0.45);
    float3 bounceIrr = purifiedIrr * lerp(0.55, 1.30, chroma);
    // Chroma-preserving scalar peak compression (NEVER per-channel Reinhard, which bleaches bright colored GI back to white!)
    float bouncePeak = max(bounceIrr.r, max(bounceIrr.g, bounceIrr.b));
    if (bouncePeak > 1e-4)
    {
        bounceIrr *= rcp(1.0 + bouncePeak * 0.42);
    }

    float sideWeight = lerp(0.42, 0.42 + max(_ClarGIShadowBounce, 0.0) * 1.05, shadowMask);
    // Prevent double-adding live ClarGI / VRCLV diffuse energy when BEFORE_SHADOW already injected rescuedGeoSH!
    float liveInjectDamp = lerp(1.0, 0.22, saturate(gi.worldMatched * gi.baseInjectedMix));
    float effStrength = max(_ClarGIStrength, 0.0) * gi.active * sideWeight * faceAtten * liveInjectDamp * unlitKeep * crushKeep;

    float3 diffuseBounce = fd.albedo * bounceIrr * effStrength;
    float tintLum = dot(tintRefDir, float3(0.299, 0.587, 0.114));
    float3 tintTarget = fd.col.rgb * clamp(tintRefDir / max(tintLum, 0.10), 0.28, 2.15);
    float vividChroma = saturate(chroma * 1.55);
    float tintMix = saturate(max(_ClarGIStrength, 0.0) * gi.active * lerp(0.46, 1.0, shadowMask) * vividChroma * 0.85 * faceAtten * unlitKeep * crushKeep);

    float3 baseTinted = lerp(fd.col.rgb, tintTarget, tintMix);
    float3 rawLiveBounce = diffuseBounce * 0.80;
    float3 liveCeil = max(fd.albedo * safeMaxLim, baseTinted);
    float3 liveHeadroom = max(liveCeil - baseTinted, 0.0);
    float3 safeLiveBounce = (rawLiveBounce * liveHeadroom) / (liveHeadroom + rawLiveBounce + 1e-4);

    fd.col.rgb = max(baseTinted + safeLiveBounce + safePtSpec, 0.0);
}

// Implemented by the following fusion ramp include.
void clarApplyPorcelainSkin(inout lilFragData fd, float3 ambient, float unlitKeep, float castRibbon);

void clarApplyRealtimeGIPostShadow(inout lilFragData fd, ClarGIData gi, float unlitKeep,
                                 float castShadowAtten, float castRibbon)
{
    float3 deferredSpec;
    clarResolveRealtimeGIShadow(fd, gi, unlitKeep, castShadowAtten, deferredSpec);
    if (clarPorcelainEnabled())
        clarApplyPorcelainSkin(fd, gi.L0, unlitKeep, castRibbon);
    // Apply the same specular budget once, after diffuse chroma adjustment.
    if (any(deferredSpec))
        fd.col.rgb += clarBudgetAddition(fd.col.rgb, deferredSpec, clarBaseLightCeiling());

    // Run even for inactive GI / zero SH. Use diffuse albedo before emission,
    // after the cast, back-face and probe attenuation paths (including early exits).
    UNITY_BRANCH
    if (_ClarAdaptiveShadowFill > 0.5 && _ClarUseRealtimeGI >= 0.5 &&
        _LightMinLimit > 1e-4 && clarIsFinite1(_LightMinLimit) && unlitKeep > 0.001)
    {
        float minLight = clarSceneFloor();
        float3 floorColor = fd.albedo * (minLight * unlitKeep);
        if (clarIsFinite3(floorColor)) fd.col.rgb = max(fd.col.rgb, floorColor);
    }
}

#endif // !LIL_OUTLINE

#undef VRC_LIGHT_VOLUMES_INCLUDED

#else

void clarInjectVRCLVBaseLightingCached(inout lilFragData fd, out ClarVRCLVCache lvCache) { lvCache = (ClarVRCLVCache)0; }
void clarInjectVRCLVBaseLighting(inout lilFragData fd) {}
float3 clarGetLiveVolumeDiffuseColor(ClarVRCLVCache lvCache, float3 N) { return float3(0.0, 0.0, 0.0); }
float4 clarGetCastShadowEnvironment(float3 positionWS, ClarVRCLVCache lvCache) { return 0.0; }

#if !defined(LIL_PASS_FORWARDADD) && !defined(LIL_OUTLINE)
ClarGIData clarGatherRealtimeGI(lilFragData fd, ClarVRCLVCache lvCache)
{
    ClarGIData gi = (ClarGIData)0;
    gi.dominantDirWS = float3(0.0, 1.0, 0.0);
    return gi;
}

void clarApplyRealtimeGIPostShadow(inout lilFragData fd, ClarGIData gi, float unlitKeep, float castShadowAtten, float castRibbon) {}
#endif

#endif // LIL_BRP && UNITY_PASS_FORWARDBASE

#endif // CLARNTOON_REALTIME_GI_INCLUDED
