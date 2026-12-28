//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Anti-Blowout: off, highlight-only Bloom Guard (default), or Gran Turismo filmic tonemapping.
// The ForwardBase body hook runs before both emission layers so authored HDR emission can still drive bloom.
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_TONEMAP_INCLUDED
#define CLARNTOON_TONEMAP_INCLUDED

bool clarIsBloomGuardEnabled()
{
    return clarIsFinite1(_ClarUseGTTonemap) && _ClarUseGTTonemap > 0.5;
}

float clarGetBloomGuardCeiling()
{
    return clarIsFinite1(_ClarBloomGuardLimit) ? clamp(_ClarBloomGuardLimit, 0.55, 2.0) : 0.88;
}

float clarGetGTSatProtect()
{
    return clarIsFinite1(_ClarGTSatProtect) ? saturate(_ClarGTSatProtect) : 0.62;
}

// The linear and rational segments meet at the knee with a slope of 1.
float clarSoftShoulderScalar(float x, float ceiling, float kneeRatio)
{
    if (!clarIsFinite1(x)) return 0.0;
    x = max(x, 0.0);
    float P = clarIsFinite1(ceiling) ? max(ceiling, 0.05) : 0.88;
    float k = P * (clarIsFinite1(kneeRatio) ? clamp(kneeRatio, 0.1, 0.95) : 0.68);
    float s = max(P - k, 1e-4);
    if (x <= k) return x;
    float d = x - k;
    // The scaled form avoids overflowing d + s for very large finite inputs.
    return k + s * ((d > s) ? rcp(1.0 + s / max(d, s)) : (d / (d + s)));
}

float3 clarApplySoftShoulderColor(float3 col, float ceiling, float kneeRatio, float satProtect)
{
    if (!clarIsFinite3(col)) return 0.0;
    float P = clarIsFinite1(ceiling) ? max(ceiling, 0.05) : 0.88;
    float knee = clarIsFinite1(kneeRatio) ? clamp(kneeRatio, 0.1, 0.95) : 0.68;
    float peak = max(col.r, max(col.g, col.b));
    if (peak <= P * knee) return col;

    col = max(col, 0.0);
    // Process RGB and peak as four lanes. Both ratios are the same
    // shoulder, with reciprocal form for the large HDR tail.
    float4 x = float4(col, peak);
    float k = P * knee;
    float span = max(P - k, 1e-4);
    float4 d = max(x - k, 0.0);
    float4 ratio = (d > span) ? rcp(1.0 + span / max(d, span)) : (d / (d + span));
    float4 mapped = (x <= k) ? x : k + span * ratio;
    float3 chCol = mapped.rgb;
    float mappedPeak = mapped.w;
    float3 peakCol = col * (mappedPeak / peak);
    return lerp(chCol, peakCol, clarIsFinite1(satProtect) ? saturate(satProtect) : 0.62);
}

#if defined(LIL_BRP) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD))

// Shared by body and outline ForwardAdd. Use per-frame ambient when BRP clears the per-object SH.
void clarGetForwardAddBudget(out float envBudget, out float effAddCeil)
{
    const float3 lumaWeights = float3(0.2126, 0.7152, 0.0722);
    float3 shL0 = float3(unity_SHAr.w, unity_SHAg.w, unity_SHAb.w);
    if (clarIsFinite4(unity_SHBr) && clarIsFinite4(unity_SHBg) && clarIsFinite4(unity_SHBb))
    {
        shL0 += float3(unity_SHBr.z, unity_SHBg.z, unity_SHBb.z) * 0.33333333;
    }
    float3 shSafe = clarIsFinite3(shL0) ? max(shL0, 0.0) : float3(0.0, 0.0, 0.0);

    float3 ambSky = clarIsFinite3(unity_AmbientSky.rgb) ? max(unity_AmbientSky.rgb, 0.0) : float3(0.0, 0.0, 0.0);
    float3 ambEq = clarIsFinite3(unity_AmbientEquator.rgb) ? max(unity_AmbientEquator.rgb, 0.0) : ambSky;
    float3 ambGnd = clarIsFinite3(unity_AmbientGround.rgb) ? max(unity_AmbientGround.rgb, 0.0) : ambSky;
    // Flat ambient updates the sky color but can leave dim default equator and ground colors.
    float3 triAmb = ambSky * 0.35 + ambEq * 0.45 + ambGnd * 0.20;
    float3 frameAmb = max(triAmb, ambSky * 0.90);
    if (!any(frameAmb > 0.0))
    {
        // Flat lighting can also be supplied through Unity's legacy ambient variable.
        float3 flatAmb = UNITY_LIGHTMODEL_AMBIENT.rgb;
        if (clarIsFinite3(flatAmb)) frameAmb = max(flatAmb, 0.0);
    }
    #if defined(UNITY_COLORSPACE_GAMMA)
        frameAmb = GammaToLinearSpace(frameAmb);
    #endif
    float envLum = dot(max(shSafe, frameAmb), lumaWeights);
    float brightEnv = clarIsFinite1(envLum) ? smoothstep(0.08, 0.45, envLum) : 1.0;
    float addLimit = clarIsFinite1(_ClarAddLightLimit) ? max(_ClarAddLightLimit, 0.2) : 0.95;
    envBudget = lerp(1.0, 0.34, brightEnv);
    effAddCeil = min(addLimit, clarGetBloomGuardCeiling() * lerp(1.0, 0.48, brightEnv));
}

// Give the existing key and indirect light priority. A single scale for the
// incoming RGB vector preserves hue even if only one channel runs out of room.
float3 clarBudgetAddition(float3 baseColor, float3 addition, float ceiling)
{
    if (!clarUnifiedLighting()) return addition;
    if (!clarIsFinite3(baseColor) || !clarIsFinite3(addition) || !clarIsFinite1(ceiling)) return 0.0;
    float3 room = max(ceiling - max(baseColor, 0.0), 0.0);
    addition = max(addition, 0.0);
    if (any((addition > 0.0) && (room <= 0.0))) return 0.0;
    float3 load = addition / max(room, 1e-30);
    float peakLoad = max(load.r, max(load.g, load.b));
    // Unit ceiling and fixed knee. The fixed span cannot overflow a finite d.
    // A saturated ratio also handles an infinite load from an extreme HDR input.
    float d = max(peakLoad - 0.58, 0.0);
    float mapped = 0.58 + 0.42 * saturate(d / (d + 0.42));
    return (peakLoad <= 0.58) ? addition : addition * (mapped / max(peakLoad, 1e-6));
}

float clarBaseLightCeiling()
{
    float limit = clarIsFinite1(_LightMaxLimit) ? max(_LightMaxLimit, 0.0) : 1.0;
    return clarIsBloomGuardEnabled() ? min(limit, clarGetBloomGuardCeiling()) : limit;
}

// BRP draws ForwardAdd once per lamp. No destination color or other lamp
// count is available here. Use the same shoulder against an environment estimate.
float3 clarBudgetForwardAdd(float3 addition)
{
    if (!clarUnifiedLighting() || _ClarUseMultiLight < 0.5) return addition;
    float envBudget, addCeil;
    clarGetForwardAddBudget(envBudget, addCeil);
    // GT already applies the environment factor to the diffuse term.
    if (!clarIsBloomGuardEnabled())
    {
        addition *= envBudget;
        addCeil = clarIsFinite1(_ClarAddLightLimit) ? max(_ClarAddLightLimit, 0.2) : 0.95;
    }
    return clarBudgetAddition(0.0, addition, min(addCeil, clarBaseLightCeiling()));
}

// Uchimura curve with b = 0. Evaluate the shoulder only where its exponent is non-positive.
float3 clarEvaluateGTColor(float3 col, float P, float a, float m, float l, float c, float strength)
{
    col = max(col, 0.0);
    float peak = max(col.r, max(col.g, col.b));
    if (peak <= 1e-5) return col;

    // Keep a nonzero shoulder even when a low ceiling and high linear start are selected together.
    m = min(m, P - 0.05);
    float4 x = float4(col, peak);
    float S0 = m + ((P - m) * l) / a;
    float span = max(P - (m + (P - m) * l), 1e-5);
    float4 shoulder = P - span * exp(-a * (clamp(x - S0, 0.0, span * 80.0) / span));
    float4 mid = m + a * (x - m);
    float4 toe = m * pow(min(x, m) / m, c);
    float4 mapped = (x >= S0) ? shoulder : ((x >= m) ? mid : lerp(toe, mid, smoothstep(0.0, m, x)));
    float3 gtChannel = mapped.rgb;
    float mappedPeak = mapped.w;
    float3 gtChroma = col * (mappedPeak / peak);
    float3 gtFinal = lerp(gtChannel, gtChroma, clarGetGTSatProtect());
    return max(col * (1.0 - strength) + gtFinal * strength, 0.0);
}

float3 clarEvaluateGTForwardAddWithCeil(float3 col, float maxCeil)
{
    if (!clarIsFinite1(_ClarUseGTTonemap) || _ClarUseGTTonemap < 0.5) return col;
    if (!clarIsFinite3(col)) return 0.0;
    maxCeil = clarIsFinite1(maxCeil) ? maxCeil : clarGetBloomGuardCeiling();
    if (_ClarUseGTTonemap < 1.5)
    {
        return clarApplySoftShoulderColor(col, maxCeil, 0.65, clarGetGTSatProtect());
    }

    float strength = clarIsFinite1(_ClarGTStrength) ? saturate(_ClarGTStrength * 0.85) : 0.0;
    if (strength <= 0.001) return col;
    float a = clarIsFinite1(_ClarGTContrast) ? clamp(_ClarGTContrast, 0.80, 1.30) : 1.0;
    float m = clarIsFinite1(_ClarGTLinearStart) ? clamp(_ClarGTLinearStart, 0.15, 0.68) : 0.32;
    return clarEvaluateGTColor(col, max(maxCeil, 0.55), a, m, 0.42, 1.0, strength);
}

float3 clarEvaluateGTForwardAdd(float3 col)
{
    return clarEvaluateGTForwardAddWithCeil(col, clarGetBloomGuardCeiling());
}

#if defined(UNITY_PASS_FORWARDADD) && !defined(LIL_OUTLINE)
void clarApplyForwardAddBloomGuard(inout lilFragData fd)
{
    if (!clarIsBloomGuardEnabled()) return;

    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    if (!clarIsFinite1(alphaMask) || alphaMask <= 1e-4) return;
    float3 col = fd.col.rgb / alphaMask;
    if (!clarIsFinite3(col))
    {
        fd.col.rgb = 0.0;
        return;
    }

    col = max(col, 0.0);
    if (max(col.r, max(col.g, col.b)) <= 1e-5) return;

    float envBudget, effAddCeil;
    clarGetForwardAddBudget(envBudget, effAddCeil);
    float3 outCol = clarEvaluateGTForwardAddWithCeil(col * envBudget, effAddCeil);
    if (clarIsFinite3(outCol)) fd.col.rgb = max(outCol, 0.0) * alphaMask;
    else fd.col.rgb = 0.0;
}
#else
void clarApplyForwardAddBloomGuard(inout lilFragData fd) {}
#endif

#if defined(UNITY_PASS_FORWARDBASE)
void clarApplyBloomGuard(inout lilFragData fd)
{
    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    if (!clarIsFinite1(alphaMask) || alphaMask <= 1e-4) return;
    float3 col = fd.col.rgb / alphaMask;
    if (!clarIsFinite3(col)) return;

    float ceiling = clarGetBloomGuardCeiling();
    // Skip the write below the knee for exact identity, including on transparent pixels.
    if (max(col.r, max(col.g, col.b)) <= ceiling * 0.68) return;
    fd.col.rgb = clarApplySoftShoulderColor(col, ceiling, 0.68, clarGetGTSatProtect()) * alphaMask;
}
#endif

#if defined(UNITY_PASS_FORWARDBASE) && !defined(LIL_OUTLINE)
void clarApplyGTTonemap(inout lilFragData fd)
{
    if (!clarIsFinite1(_ClarUseGTTonemap) || _ClarUseGTTonemap < 0.5) return;
    if (_ClarUseGTTonemap < 1.5)
    {
        clarApplyBloomGuard(fd);
        return;
    }

    float strength = clarIsFinite1(_ClarGTStrength) ? saturate(_ClarGTStrength) : 0.0;
    if (strength <= 0.001) return;
    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    if (!clarIsFinite1(alphaMask) || alphaMask <= 1e-4) return;
    float3 col = fd.col.rgb / alphaMask;
    if (!clarIsFinite3(col)) return;

    float a = clarIsFinite1(_ClarGTContrast) ? clamp(_ClarGTContrast, 0.65, 1.55) : 1.0;
    float m = clarIsFinite1(_ClarGTLinearStart) ? clamp(_ClarGTLinearStart, 0.12, 0.68) : 0.32;
    float3 outCol = clarEvaluateGTColor(col, clarGetBloomGuardCeiling(), a, m, 0.40, 1.33, strength);
    if (clarIsFinite3(outCol)) fd.col.rgb = outCol * alphaMask;
}
#else
void clarApplyGTTonemap(inout lilFragData fd) {}
#endif

#if defined(UNITY_PASS_FORWARDBASE) && defined(LIL_OUTLINE)
void clarApplyOutlineBloomGuard(inout lilFragData fd)
{
    if (clarIsBloomGuardEnabled()) clarApplyBloomGuard(fd);
}
#else
void clarApplyOutlineBloomGuard(inout lilFragData fd) {}
#endif

#else
float3 clarBudgetForwardAdd(float3 addition) { return addition; }
float3 clarEvaluateGTForwardAddWithCeil(float3 col, float maxCeil) { return col; }
float3 clarEvaluateGTForwardAdd(float3 col) { return col; }
void clarApplyForwardAddBloomGuard(inout lilFragData fd) {}
void clarApplyGTTonemap(inout lilFragData fd) {}
void clarApplyOutlineBloomGuard(inout lilFragData fd) {}
#endif

#endif // CLARNTOON_TONEMAP_INCLUDED
