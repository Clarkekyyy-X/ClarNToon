//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Official MIT LTCGI Real-Time Area Light / Video Screen Integration (clar_ltcgi.hlsl)
//   - Bundles PiMaker/ltcgi shader subset under Assets/ClarNToon/Shader/LTCGI/ (MIT + Eric Heitz et al. 2017 attribution)
//   - Defines LTCGI_AVATAR_MODE + binds LTCGI_SAMPLER to lil_sampler_trilinear_clamp (ZERO extra D3D11 sampler slots!)
//   - Skip contribution evaluation when the material or world disables LTCGI.
//   - Guards head-on dot(N, V) == 1.0 against upstream LTCGI acos/T1 normalization NaN
//   - Full compatibility with -1.0 Pitch-Dark mode (real area screens vividly light facing side while backsides stay pure black!)
//   - Premultiplied-alpha safe on Transparent / OnePass / TwoPass materials (zero Alpha=0 leak!)
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_LTCGI_INCLUDED
#define CLARNTOON_LTCGI_INCLUDED

#if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE) && !defined(LIL_OUTLINE)

#ifndef UNITY_PI
    #define UNITY_PI 3.14159265359f
#endif
#ifndef UNITY_HALF_PI
    #define UNITY_HALF_PI 1.57079632679f
#endif
#ifndef UNITY_TWO_PI
    #define UNITY_TWO_PI 6.28318530718f
#endif

#ifndef LTCGI_AVATAR_MODE
    #define LTCGI_AVATAR_MODE
#endif
// Stay strictly under D3D11's 64-texture-parameter ceiling across ALL lilToon variants while preserving 100% LTCGI fidelity:
//   - LTCGI_FAST_SAMPLING uses hardware trilinear mipmaps on LOD0 & LOD0_arr (drops LOD1..3 = -3 slots)
//   - LTCGI_DISABLE_LUT2 drops scalar amplitude LUT2 (-1 slot); replaced below by analytical Schlick-Roughness Fresnel
//   - LTCGI_STATIC_TEXTURES enables _Udon_LTCGI_Texture_LOD0_arr so static lightboxes (texindex > 0) never sample video!
//   - _Udon_LTCGI_static_uniforms stays enabled so SingleUV screen coords & custom quad UV sub-rects work verbatim!
#ifndef LTCGI_FAST_SAMPLING
    #define LTCGI_FAST_SAMPLING
#endif
#ifndef LTCGI_DISABLE_LUT2
    #define LTCGI_DISABLE_LUT2
#endif
#ifndef LTCGI_STATIC_TEXTURES
    #define LTCGI_STATIC_TEXTURES
#endif
#ifndef LTCGI_SAMPLER
    #define LTCGI_SAMPLER lil_sampler_trilinear_clamp
#endif

#ifndef LTCGI_INCLUDED
    #include "LTCGI/LTCGI.cginc"
#endif

void clarApplyLTCGI(inout lilFragData fd, ClarSurface surf, float unlitKeep)
{
    if (_ClarUseLTCGI < 0.5 || _Udon_LTCGI_GlobalEnable <= 0.001 || _Udon_LTCGI_ScreenCount == 0u || unlitKeep <= 0.001) return;

    if (!clarIsFinite1(_Udon_LTCGI_GlobalEnable) || !clarIsFinite3(fd.positionWS)) return;
    float diffStr = max(_ClarLTCGIDiffuseStr, 0.0);
    float specStr = max(_ClarLTCGISpecStr, 0.0);
    if (diffStr <= 0.001 && specStr <= 0.001) return;

    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    if (alphaMask <= 1e-4) return;

    float3 N = surf.N;
    float3 V = surf.V;

    // Guard upstream LTCGI_acos_fast(dot(N, V)) & T1 = normalize(V - N * dot(N, V)) against head-on NaN when N == V
    float ndv = dot(N, V);
    float3 safeV = V;
    if (abs(ndv) > 0.9992)
    {
        float3 refAxis = (abs(N.y) < 0.9) ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
        float3 ortho = clarSafeNormalize(cross(N, refAxis), float3(1.0, 0.0, 0.0));
        // Offset along the existing tangent's hemisphere. A fixed positive
        // offset can cancel an opposite tangent and make T1 exactly zero.
        safeV = clarSafeNormalize(V + ortho * (dot(V, ortho) < 0.0 ? -0.02 : 0.02), V);
    }

    float rough = clamp(_ClarLTCGIRoughness, 0.04, 0.98);
    float metalHint = (_ClarUseIBL > 0.5) ? saturate(_ClarIBLMetallic) : 0.08;
    float specMapMask = 1.0;
    float ltcMapMix = saturate(_ClarLTCGIUseMaps);
    if (ltcMapMix > 0.001)
    {
        float effSmooth = clarSampleLilSmoothness(fd.uvMain);
        float mapRough = clamp(lerp(0.98, rough, effSmooth), 0.04, 0.98);
        rough = lerp(rough, mapRough, ltcMapMix);
        specMapMask = lerp(1.0, lerp(0.06, 1.0, effSmooth), ltcMapMix);

        float mapMetal = clarSampleLilMetallic(fd.uvMain, -1.0);
        metalHint = lerp(metalHint, mapMetal, ltcMapMix);
    }

    half3 ltcDiff = half3(0.0, 0.0, 0.0);
    half3 ltcSpec = half3(0.0, 0.0, 0.0);
    float totalSpecI = 0.0;
    float totalDiffI = 0.0;
    LTCGI_Contribution(fd.positionWS, N, safeV, rough, float2(0.0, 0.0), ltcDiff, ltcSpec, totalSpecI, totalDiffI);

    float3 diffIrr = clarIsFinite3((float3)ltcDiff) ? max((float3)ltcDiff, 0.0) : float3(0.0, 0.0, 0.0);
    float3 specIrr = clarIsFinite3((float3)ltcSpec) ? max((float3)ltcSpec, 0.0) : float3(0.0, 0.0, 0.0);
    if (dot(diffIrr + specIrr, float3(1.0, 1.0, 1.0)) <= 1e-5) return;

    #if defined(UNITY_COLORSPACE_GAMMA)
        diffIrr = LinearToGammaSpace(diffIrr);
        specIrr = LinearToGammaSpace(specIrr);
    #endif

    float mono = saturate(_MonochromeLighting);
    diffIrr = lerp(diffIrr, lilGray(diffIrr).xxx, mono);
    specIrr = lerp(specIrr, lilGray(specIrr).xxx, mono);

    // Protect anime face skin from sharp screen specular glare while keeping diffuse screen bounce rich and responsive
    float specFaceDamp = lerp(1.0, 0.35, saturate(_ClarGIFaceCleanliness));
    float NoV = saturate(abs(dot(N, V)));
    float oneMinusNoV = saturate(1.0 - NoV);
    float fresnel5 = oneMinusNoV * oneMinusNoV * oneMinusNoV * oneMinusNoV * oneMinusNoV;
    float3 specF0 = lerp(float3(0.08, 0.08, 0.08), max(fd.albedo, 0.08), metalHint);
    float oneMinusRough = saturate(1.0 - rough);
    float3 specFresnel = specF0 + (max(float3(oneMinusRough, oneMinusRough, oneMinusRough), specF0) - specF0) * fresnel5;

    float3 rawDiff = fd.albedo * diffIrr * diffStr;
    if (clarPorcelainEnabled())
    {
        float wet = clarFiniteUnit(clarShadowMask) * clarFiniteUnit(alphaMask);
        float graze = 1.0 - smoothstep(0.02, 0.84, NoV);
        float2 weights = clarPorcelainWeights(1.0, graze, 0.0, dot(diffIrr, CLARNTOON_CAST_SHADOW_LUMA));
        rawDiff = clarPorcelainChroma(rawDiff, fd.albedo, weights.x * wet, weights.y * wet);
    }
    float3 rawSpec = specFresnel * specIrr * (specStr * specFaceDamp * specMapMask);
    float3 rawTotal = (rawDiff + rawSpec) * unlitKeep;

    // Chroma-preserving soft-knee HDR limiter prevents flashing music-video screens from blowing out colors to white
    float safeLim = clamp(_LightMaxLimit, 0.25, 8.0);
    float peak = max(rawTotal.r, max(rawTotal.g, rawTotal.b));
    if (peak > 1e-5)
    {
        float kneeStart = safeLim * 0.65;
        float kneeSpan = max(safeLim * 0.60, 1e-4);
        float compPeak = (peak <= kneeStart)
            ? peak
            : (kneeStart + kneeSpan * ((peak - kneeStart) / ((peak - kneeStart) + kneeSpan)));
        rawTotal *= (compPeak / peak);
    }

    if (clarIsFinite3(rawTotal))
    {
        float3 area = clarBudgetAddition(fd.col.rgb, rawTotal * alphaMask, clarBaseLightCeiling() * alphaMask);
        fd.col.rgb = max(fd.col.rgb + area, 0.0);
    }
}

#else
void clarApplyLTCGI(inout lilFragData fd, ClarSurface surf, float unlitKeep) {}
#endif

#endif // CLARNTOON_LTCGI_INCLUDED
