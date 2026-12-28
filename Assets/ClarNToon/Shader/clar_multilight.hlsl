//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Real-Time Multi-Light Engine (clar_multilight.hlsl)
// Punctual multi-light shading with 100% VRChat BRP compatibility:
//   1. Per-Light Screen-Space Equal-Width Punctual Depth Rim (shifts screen UV along lightDirVS.xy + auto Fresnel fallback!)
//   2. Physical Stage-Focus Distance Attenuation Shaping (_ClarAddLightFalloff)
//   3. Dual Shading Modes: Solid Cast-Shadow (with Sigmoid clarity & warm cast-shadow SSS edge!) vs Translucent Distance-Through
//   4. Zero-DrawCall Per-Pixel 4-Vertex-Light Upgrade in ForwardBase (replaces stock lilToon's flat fog-like vertex addition!)
//   5. Linear-Toe Chroma-Preserving Soft-Knee HDR Limiter (rich saturated red/cyan/gold lamps with zero washed-out whiteout)
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_MULTILIGHT_INCLUDED
#define CLARNTOON_MULTILIGHT_INCLUDED

#if defined(LIL_BRP) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD)) && !defined(LIL_OUTLINE)

//------------------------------------------------------------------------------------------------------------------------------
// Shared Multi-Light Helpers (Used by both ForwardAdd Pixel Lights & ForwardBase 4-Vertex Lights!)
// Note: clarShapeMultiLightFalloff() is shared from clar_depth_utils.hlsl (also used by clar_colored_outline.hlsl).
//------------------------------------------------------------------------------------------------------------------------------
float3 clarApplyMultiLightSoftKnee(float3 scaledLight, float lim)
{
    if (!clarIsFinite3(scaledLight)) return 0.0;
    float peak = max(max(scaledLight.r, scaledLight.g), scaledLight.b);
    if (peak <= 1e-5) return float3(0.0, 0.0, 0.0);
    float safeLim = clarIsFinite1(lim) ? max(lim, 0.05) : 0.95;
    float compressedPeak = clarSoftShoulderScalar(peak, safeLim, 0.62);
    return scaledLight * (compressedPeak / peak);
}

// The center sample, pixel footprint and view normal are per receiver.
// Only the offset sample depends on the current light.
struct ClarRimReceiver
{
    float2 uv, offset;
    float3 normalVS;
    float depth, scale, sole, fresnel;
};

ClarRimReceiver clarPrepareRim(float3 pos, float3 N, float3 V)
{
    ClarRimReceiver rim = (ClarRimReceiver)0;
    if (_ClarAddLightRim <= 0.001) return rim;
    rim.fresnel = pow(1.0 - saturate(abs(dot(N,V))), 2.75);
    if (_ClarAddLightRimDepthMix <= 0.001 || _ClarAddLightRimWidth <= 0.01 || !clarHasDepthTex()) return rim;
    float z = clarWorldToEyeDepth(pos);
    rim.uv = clarWorldToScreenUV(pos);
    if (!clarIsInsideStereoEyeUV(rim.uv)) return rim;
    float center = clarSampleEyeDepthUV(rim.uv);
    if (!clarIsFinite1(center) || abs(center - z) >= max(0.14, z * 0.09)) return rim;
    rim.depth = center;
    float width = _ClarAddLightRimWidth * (LIL_SCREENPARAMS.y / 1080.0) * clamp(1.25 / max(z, 0.60), 0.48, 1.38);
    rim.offset = clarScaleStereoUVOffset(width / max(LIL_SCREENPARAMS.xy, 1.0));
    rim.normalVS = clarSafeNormalize(mul((float3x3)LIL_MATRIX_V, N), float3(0,0,1));
    rim.scale = clamp(z * 0.85, 0.55, 2.0);
    rim.sole = smoothstep(-0.68, -0.18, N.y);
    return rim;
}

float clarComputePunctualRimFactor(ClarRimReceiver rim, float3 L, float ndl, float faceProt, float thruAmt)
{
    float mask = smoothstep(-0.38, 0.36, ndl);
    if (thruAmt > 0.001) mask = lerp(mask, max(mask, 0.32), thruAmt * 0.45);
    float fresnel = rim.fresnel * mask;
    float depthRim = fresnel;
    if (rim.scale > 0.0)
    {
        float3 viewL = mul((float3x3)LIL_MATRIX_V, L);
        float d2 = dot(viewL.xy, viewL.xy);
        if (d2 > 1e-4)
        {
            float2 uv = rim.uv + viewL.xy * rsqrt(d2) * rim.offset;
            if (clarIsInsideStereoEyeUV(uv))
            {
                float diff = clarSampleEyeDepthUV(uv) - rim.depth;
                float threshold = 0.042 * rim.scale;
                float area = smoothstep(threshold, threshold + 0.065 * rim.scale, diff);
                float gate = saturate(dot(rim.normalVS, clarSafeNormalize(viewL, float3(0,0,1))) * 1.15 + 0.12);
                if (thruAmt > 0.001) gate = lerp(gate, max(gate, 0.38), thruAmt * 0.42);
                if (clarIsFinite1(diff)) depthRim = area * gate * rim.sole * 1.35;
            }
        }
    }
    return lerp(fresnel, max(depthRim, fresnel * 0.25), saturate(_ClarAddLightRimDepthMix)) * lerp(1.0, 0.54, faceProt);
}

// The RGB lanes use the material's scattering profile. W is the neutral
// diffuse response used by shadowmix and porcelain. All four lanes share
// a dot product, the same two toon edges and a single vector transfer.
struct ClarLocalCurve
{
    float4 wrap, exponent, shift;
    float3 transmission;
    float lo, hi, toonMix;
};

ClarLocalCurve clarPrepareLocalCurve(float soft, float faceProt)
{
    ClarLocalCurve curve;
    float crush = saturate(-_ClarDarkShadowLift);
    float scale = 1.0 - crush * 0.88;
    float baseWrap = lerp(0.10, 0.44, soft) * scale;
    float wrap = lerp(baseWrap, max(baseWrap, 0.58 * scale), faceProt * 0.72);
    float basePow = lerp(1.65, 0.90, saturate(soft + faceProt * 0.30));
    float border = lerp(0.46, 0.51, crush);
    float blur = lerp(0.03, 0.28, saturate(soft + faceProt * 0.25)) * lerp(1.0, 0.65, crush);
    curve.lo = border - blur;
    curve.hi = border + blur;
    curve.toonMix = saturate((0.55 - soft) / 0.55) * (1.0 - faceProt * 0.72);
    float sss = saturate(_ClarAddLightSSS);
    float3 profile = 0.0;
    if (sss > 0.001)
    {
        profile = clarIsFinite3(_ClarAddLightSSSColor.rgb) ? max(_ClarAddLightSSSColor.rgb, 0.0) : float3(1.0, 0.34, 0.22);
        profile = lerp(profile, lilGray(profile).xxx, saturate(_MonochromeLighting));
        profile = saturate(profile / max(max(profile.r, profile.g), max(profile.b, 1e-4)));
    }
    float sssScale = 1.0 - crush * 0.75;
    curve.wrap = float4(wrap + profile * (sss * 0.46 * sssScale), wrap);
    curve.exponent = float4(lerp(basePow.xxx, max(basePow * 0.80, 0.72).xxx, profile * sss), basePow);
    curve.shift = float4(profile * (sss * 0.095 * sssScale), 0.0);
    curve.transmission = profile * sss;
    return curve;
}

float4 clarLocalDiffuse(ClarLocalCurve curve, float ndl, float thruAmt)
{
    float4 w = saturate((ndl + curve.wrap) / max(1.0 + curve.wrap, 1.0));
    float4 smoothDiffuse = pow(max(w, 1e-6), curve.exponent) * saturate(w * 1e4);
    float4 toon = smoothstep(curve.lo, curve.hi, ndl * 0.5 + 0.5 + curve.shift);
    float4 diffuse = lerp(smoothDiffuse, toon, curve.toonMix);
    if (thruAmt > 0.001)
        diffuse.rgb = saturate(diffuse.rgb + curve.transmission * (smoothstep(0.25, -0.75, ndl) * thruAmt * 0.32));
    return diffuse;
}

void clarEvaluateSingleLocalLight(
    float3 albedo,
    ClarRimReceiver rim,
    float3 N,
    float3 L,
    float3 V,
    float3 effLightCol,
    float rawShadow,
    float effShadow,
    float shapedShadow,
    float effShadStr,
    bool translucentMode,
    float thruAmt,
    ClarLocalCurve curve,
    float faceProt,
    float skinMask,
    out float3 outDiffusePlusSSS,
    out float3 outRim,
    out float outDiffFactor)
{
    float ndl = dot(N, L);
    float4 diffuse = clarLocalDiffuse(curve, ndl, thruAmt);
    float3 diffRGB = diffuse.rgb;
    float diffFactor = diffuse.w;
    outDiffFactor = diffFactor;

    float3 shadowedLight = effLightCol * effShadow;
    float3 diffuseOut = albedo * shadowedLight * diffRGB;

    // GDC 2011 Barré-Brisebois & Bouchard Back-Lit Subsurface Translucency (Shadowless Translucent Mode _ClarAddLightThru):
    //   _ClarAddLightThru == 0.0 -> 100% pure Shadowless 3D Sculpted Multi-Light (zero cast shadows, full 3D volume!)
    //   _ClarAddLightThru  > 0.0 -> adds view-dependent back-lit subsurface glow along thin contours (ears, bangs, sleeves, hems)
    //                             without flattening front-facing 3D shading!
    float3 transOut = float3(0.0, 0.0, 0.0);
    if (translucentMode && thruAmt > 0.001)
    {
        float3 transH = clarSafeNormalize(L + N * 0.42, L);
        float backScatter = pow(saturate(dot(V, -transH)), 3.0);
        float nvAbs = saturate(abs(dot(N, V)));
        float thinContour = lerp(0.24, 1.0, pow(1.0 - nvAbs, 1.60));
        float backSideMask = smoothstep(0.40, -0.35, ndl);
        // Optional gentle ambient wrap only when user explicitly pushes thruAmt past 0.65
        float softWrap = saturate((thruAmt - 0.65) / 0.35) * 0.24 * saturate(ndl * 0.40 + 0.60);
        float transWeight = (backScatter * thinContour * 0.92 + backSideMask * thinContour * 0.22 + softWrap) * thruAmt;
        float3 transTint = saturate(albedo * 1.15 + 0.06);
        transOut = transTint * shadowedLight * (transWeight * 0.72);
    }

    // Local-Light Cast-Shadow Terminator Warm SSS Edge (in Solid Mode when this local lamp casts a real shadow!):
    // Strictly spectral-conserving (multiplies by real effLightCol so white/warm lamps show warm coral penumbra while cyan lamps stay pure cyan!).
    float skinEdge = 0.0;
    float3 castEdgeOut = float3(0.0, 0.0, 0.0);
    // A baked occlusion channel is not a realtime penumbra. The mixed factor alone
    // cannot identify which part came from the shadow map, so skip ambiguous lights.
    #if defined(UNITY_PASS_FORWARDADD) && (defined(SHADOWS_DEPTH) || defined(SHADOWS_CUBE) || defined(SHADOWS_SCREEN))
    if (dot(unity_OcclusionMaskSelector, unity_OcclusionMaskSelector) < 0.001 &&
        !translucentMode && effShadStr > 0.01 && _ClarCastShadowEdgeSSS > 0.001 && rawShadow < 0.995)
    {
        float rawPen = saturate(rawShadow * (1.0 - rawShadow) * 4.0);
        float shpPen = saturate(shapedShadow * (1.0 - shapedShadow) * 4.0);
        float penRibbon = max(shpPen, rawPen * 0.78) * smoothstep(-0.08, 0.28, ndl);
        if (clarPorcelainEnabled())
        {
            // The local lamp already supplies the incident spectrum and mask. No second additive lobe.
            float band = rawPen * smoothstep(-0.08, 0.28, ndl) * effShadStr;
            skinEdge = band * min(_ClarCastShadowEdgeSSS, 1.5);
        }
        else
        {
            float3 edgeTint = clarIsFinite3(_ClarCastShadowEdgeColor.rgb) ? max(_ClarCastShadowEdgeColor.rgb, 0.0) : float3(1.0, 0.42, 0.28);
            edgeTint = lerp(edgeTint, lilGray(edgeTint).xxx, saturate(_MonochromeLighting));
            float faceEdgeDamp = 1.0 - clarGetCastShadowFaceSoft() * 0.72;
            castEdgeOut = albedo * edgeTint * effLightCol * (penRibbon * _ClarCastShadowEdgeSSS * effShadStr * faceEdgeDamp * 0.56);
        }
    }

    #endif
    outDiffusePlusSSS = diffuseOut + transOut + castEdgeOut;
    // A non-shadow-casting point light and every vertex lamp still have a
    // terminator. Tint diffuse/transmission once, before independent rim and GGX.
    if (skinMask > 0.0)
    {
        float graze = 1.0 - smoothstep(0.02, 0.84, abs(dot(N, V)));
        float back = 1.0 - smoothstep(-0.76, 0.46, ndl);
        float energy = dot(shadowedLight, CLARNTOON_CAST_SHADOW_LUMA);
        float2 weights = clarPorcelainWeights(saturate(diffFactor * effShadow), graze, back, energy);
        float wet = skinMask * smoothstep(0.0005, 0.018, energy);
        outDiffusePlusSSS = clarPorcelainChroma(outDiffusePlusSSS, albedo,
            (weights.x + skinEdge) * wet, weights.y * wet);
    }

    // Per-Light Punctual Equal-Width Depth Rim (or Fresnel blend)
    outRim = float3(0.0, 0.0, 0.0);
    float rimAmt = max(_ClarAddLightRim, 0.0);
    if (rimAmt > 0.001)
    {
        float rimMask = clarComputePunctualRimFactor(rim, L, ndl, faceProt, thruAmt);
        float3 rimTint = saturate(albedo + 0.32);
        outRim = rimTint * shadowedLight * (rimMask * rimAmt * 0.64);
    }
}

//------------------------------------------------------------------------------------------------------------------------------
// Path 1: ForwardAdd Pixel Lights (Unlimited Important Point / Spot / Directional Lights)
//------------------------------------------------------------------------------------------------------------------------------
#if defined(UNITY_PASS_FORWARDADD)
void clarApplyMultiLightForwardAdd(inout lilFragData fd, float addDistAtten, float addShadowAtten, float4 clarDecal2nd, float4 clarDecal3rd)
{
    if (_ClarUseMultiLight < 0.5) return;

    float unlitKeep = saturate(1.0 - clarGetUnlitDecalMask(clarDecal2nd, clarDecal3rd));

    bool translucentMode = (_ClarAddLightMode > 0.5);

    float rawDist = clarIsFinite1(addDistAtten) ? max(addDistAtten, 0.0) : 0.0;
    float shapedDist = clarShapeMultiLightFalloff(rawDist, _ClarAddLightFalloff);

    float rawShad = translucentMode ? 1.0 : (clarIsFinite1(addShadowAtten) ? saturate(addShadowAtten) : 1.0);
    float castFaceProt = clarGetCastShadowFaceSoft();
    float effAddSharp = _ClarCastShadowSharpness * (1.0 - castFaceProt * 0.65);
    float shapedShad = translucentMode ? 1.0 : clarReshapeCastShadow(rawShad, effAddSharp);
    float shadExcl = clarShadowMask;
    float effShadStr = translucentMode ? 0.0 : (saturate(_ClarAddLightShadowStr) * shadExcl);
    float effShadow = lerp(1.0, shapedShad, effShadStr);

    float3 rawLight = clarIsFinite3(_LightColor0.rgb) ? max(_LightColor0.rgb, 0.0) * shapedDist : float3(0.0, 0.0, 0.0);
    rawLight = lerp(rawLight, lilGray(rawLight), saturate(_MonochromeLighting));
    rawLight = lerp(rawLight, 0.0, saturate(_AsUnlit));

    float3 scaledLight = rawLight * max(_ClarAddLightStrength, 0.0);
    float3 effLightCol = clarApplyMultiLightSoftKnee(scaledLight, _ClarAddLightLimit);
    float peak = max(max(effLightCol.r, effLightCol.g), effLightCol.b);
    if (peak <= 1e-5 || unlitKeep <= 1e-4)
    {
        fd.col.rgb = float3(0.0, 0.0, 0.0);
        fd.lightColor = float3(0.0, 0.0, 0.0);
        return;
    }

    float3 N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
    float3 L = clarSafeNormalize(fd.L, float3(0.0, 1.0, 0.0));
    float3 V = clarSafeNormalize(fd.V, float3(0.0, 0.0, 1.0));
    float soft = saturate(_ClarAddLightSoftness);
    float faceProt = saturate(_ClarAddLightFaceSoft);
    float thruAmt = translucentMode ? saturate(_ClarAddLightThru) : 0.0;

    float skinMask = clarPorcelainEnabled() ? clarFiniteUnit(shadExcl) * clarFiniteUnit(clarGetTransparentAlphaMask(fd.col.a)) : 0.0;
    float3 diffPlusSSS, rimOut;
    float diffFactor;
    clarEvaluateSingleLocalLight(
        fd.albedo, clarPrepareRim(fd.positionWS, N, V), N, L, V,
        effLightCol, rawShad, effShadow, shapedShad, effShadStr,
        translucentMode, thruAmt, clarPrepareLocalCurve(soft, faceProt), faceProt, skinMask,
        diffPlusSSS, rimOut, diffFactor);

    float3 rawOut = (diffPlusSSS + rimOut) * unlitKeep;
    float3 outCol = max(rawOut, 0.0);
    float3 downstreamLight = effLightCol * effShadow * unlitKeep;
    if (clarIsFinite3(rawOut) && clarIsFinite3(outCol) && clarIsFinite3(downstreamLight))
    {
        fd.col.rgb = outCol;
        // Propagate soft-knee & shadow-masked light color so downstream GGX / Metal / Stockings / stock lilReflection specular obeys local shadows once!
        fd.lightColor = max(downstreamLight, 0.0);
        fd.shadowmix = saturate(diffFactor * effShadow);
        fd.attenuation = 1.0;
    }
    else
    {
        fd.col.rgb = float3(0.0, 0.0, 0.0);
        fd.lightColor = float3(0.0, 0.0, 0.0);
        fd.attenuation = 1.0;
    }
}
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Path 2: ForwardBase Zero-DrawCall Per-Pixel 4-Vertex-Light Upgrade (VRChat Non-Important Point Lights!)
// Replaces stock lilToon's directionless flat fog sum (unity_4LightPosX0..Z0) with true per-pixel directional shading,
// depth-offset contour rim, local GGX specular & soft-knee saturation guard!
//------------------------------------------------------------------------------------------------------------------------------
#if defined(UNITY_PASS_FORWARDBASE)
void clarApplyVertexLightsPerPixel(inout lilFragData fd, ClarVertexLightCache lights, float4 clarDecal2nd, float4 clarDecal3rd)
{
    if (lights.available < 0.5 || _ClarUseMultiLight < 0.5 || _ClarAddLightVertexPerPixel < 0.5) return;

    float unlitKeep = saturate(1.0 - clarGetUnlitDecalMask(clarDecal2nd, clarDecal3rd));
    if (unlitKeep <= 1e-4) return;

    float vlGain = lights.gain;
    if (vlGain <= 1e-4) return;


    float3 N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
    float3 V = clarSafeNormalize(fd.V, float3(0.0, 0.0, 1.0));
    bool translucentMode = (_ClarAddLightMode > 0.5);
    float thruAmt = translucentMode ? saturate(_ClarAddLightThru) : 0.0;
    float soft = saturate(_ClarAddLightSoftness);
    float faceProt = saturate(_ClarAddLightFaceSoft);
    float addStr = max(_ClarAddLightStrength, 0.0) * vlGain;
    float mono = saturate(_MonochromeLighting);
    float unlit = saturate(_AsUnlit);

    float skinMask = clarPorcelainEnabled() ? clarFiniteUnit(clarShadowMask)
                   * clarFiniteUnit(clarGetTransparentAlphaMask(fd.col.a)) : 0.0;
    float3 accumCol = float3(0.0, 0.0, 0.0);
    float3 accumSpec = float3(0.0, 0.0, 0.0);
    bool doSpec = (_ClarUseGGXSpec > 0.5 && _ClarGGXStrength > 0.001 && _ClarAddLightSpecScale > 0.001);
    float effRough = 0.5;
    if (doSpec) effRough = clarGGXRoughness(fd.uvMain);
    float3 coreCol = lerp(_ClarGGXCoreColor.rgb, lilGray(_ClarGGXCoreColor.rgb).xxx, mono);
    float ggxAlpha = max(0.0025, effRough * effRough * max(_ClarGGXScale, 0.05));
    float ggxAlpha2 = ggxAlpha * ggxAlpha;
    float NoV = saturate(abs(dot(N, V)));
    float specFresnel = lerp(0.65, 1.25, pow(1.0 - NoV, 4.0));
    float3 metalTint = lerp(float3(1.0, 1.0, 1.0), max(fd.albedo, 0.08) * 1.25, saturate(_ClarGGXAlbedoTint));

    ClarRimReceiver rim = clarPrepareRim(fd.positionWS, N, V);
    ClarLocalCurve curve = clarPrepareLocalCurve(soft, faceProt);
    // Keep one copy of local lighting, depth rim and GGX in the vertex-light variant.
    [loop]
    for (int idx = 0; idx < 4; idx++)
    {
        float3 lColRaw = lights.color[idx].rgb;
        float a = lights.color[idx].w;
        float3 lCol = lColRaw * a * addStr;
        lCol = lerp(lCol, lilGray(lCol), mono);
        lCol = lerp(lCol, 0.0, unlit);
        if (max(max(lCol.r, lCol.g), lCol.b) <= 1e-5) continue;

        float3 effCol = clarApplyMultiLightSoftKnee(lCol, _ClarAddLightLimit);
        float3 L = lights.ray[idx].xyz;

        float3 diffPlusSSS, rimOut;
        float diffFactor;
        clarEvaluateSingleLocalLight(
            fd.albedo, rim, N, L, V,
            effCol, 1.0, 1.0, 1.0, 0.0,
            translucentMode, thruAmt, curve, faceProt, skinMask,
            diffPlusSSS, rimOut, diffFactor);

        accumCol += diffPlusSSS + rimOut;

        if (doSpec)
        {
            float NoL = saturate(dot(N, L));
            if (NoL > 0.001)
            {
                float3 H = clarSafeNormalize(L + V, N);
                float NoH = saturate(dot(N, H));
                float denom = (NoH * ggxAlpha2 - NoH) * NoH + 1.0;
                float ggxRatio = ggxAlpha2 / max(denom, 1e-7);
                float normGGX = saturate(ggxRatio * ggxRatio);
                float specShape = pow(max(normGGX, 1e-5), max(_ClarGGXFalloff, 0.2));
                accumSpec += coreCol * metalTint * effCol * (specShape * specFresnel * smoothstep(0.0, 0.16, NoL) * _ClarGGXStrength * _ClarAddLightSpecScale * 0.85);
            }
        }
    }

    // Soft-knee compress the combined 4-light sum so overlapping colored lamps stay saturated & balanced!
    float3 totalAdd = (accumCol + accumSpec) * unlitKeep;
    float sumPeak = max(max(totalAdd.r, totalAdd.g), totalAdd.b);
    if (sumPeak > 1e-5 && clarIsFinite3(totalAdd))
    {
        float3 safeSum = clarEvaluateGTForwardAdd(clarApplyMultiLightSoftKnee(totalAdd, max(_ClarAddLightLimit, 0.2) * 1.25));
        if (clarIsBloomGuardEnabled())
        {
            safeSum = max(safeSum, 0.0);
            float vlCeil = max(clarGetBloomGuardCeiling() * 1.08, 0.65);
            float3 headroom = max(vlCeil - fd.col.rgb, 0.0);
            safeSum *= headroom / (headroom + safeSum + 1e-4);
        }
        float3 outCol = fd.col.rgb + clarBudgetAddition(fd.col.rgb, safeSum, clarBaseLightCeiling());
        if (clarIsFinite3(outCol)) fd.col.rgb = max(outCol, 0.0);
    }
}
#endif

#else
void clarApplyMultiLightForwardAdd(inout lilFragData fd, float addDistAtten, float addShadowAtten, float4 clarDecal2nd, float4 clarDecal3rd) {}
void clarApplyVertexLightsPerPixel(inout lilFragData fd, ClarVertexLightCache lights, float4 clarDecal2nd, float4 clarDecal3rd) {}
#endif

#endif // CLARNTOON_MULTILIGHT_INCLUDED
