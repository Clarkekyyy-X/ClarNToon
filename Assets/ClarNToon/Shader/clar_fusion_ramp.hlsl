//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Procedural Shadow Ramp, Vertical Height Gradient & Skin 1-NoV Grazing Blush (clar_fusion_ramp.hlsl)
// Clean-room anime shading enhancement:
//   - Procedural 1D Shadow Ramp with warm chromatic Terminator Band & dark-side saturation purification
//   - Optional Custom 1D Ramp Texture slot (mode 2)
//   - Face Cleanliness Protection (prevents low-poly cheek polygon creases)
//   - Automatic ClarGI ambient color-temperature coupling (day/night warm<->cool shift driven by live room GI)
//   - 3-Stage Vertical Character Height Gradient (top focal lift / bottom grounding, camera-invariant)
//   - Skin 1-NoV Grazing Subsurface Blush (zero NdotL cheek-crease artifacts)
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_FUSION_RAMP_INCLUDED
#define CLARNTOON_FUSION_RAMP_INCLUDED

#if defined(LIL_BRP) && !defined(LIL_OUTLINE) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD))
// Work on diffuse radiance only. Both lobes remap chroma at constant linear Y.
// A convex mix of positive ratios preserves spectral zeros, even under saturated stage lights.
float3 clarPorcelainChroma(float3 col, float3 albedo, float warm, float velvet)
{
    if (!clarIsFinite3(col) || !clarIsFinite3(albedo) || any(col < 0.0)) return col;
    float peak = max(col.r, max(col.g, col.b));
    float y = dot(col, CLARNTOON_CAST_SHADOW_LUMA);
    float3 a = saturate(albedo);
    float ay = dot(a, CLARNTOON_CAST_SHADOW_LUMA);
    float chroma = max(a.r, max(a.g, a.b)) - min(a.r, min(a.g, a.b));
    // Classify the texture, never the illuminant. Even the faintest measured
    // cheek (0.04 spread) clears this narrow neutral ramp at any luminance.
    float white = smoothstep(0.68, 0.86, ay) * (1.0 - smoothstep(0.012, 0.026, chroma));
    float skin = smoothstep(0.018, 0.16, ay) * (1.0 - white);
    float gate = skin * (1.0 - clarFiniteUnit(_MonochromeLighting)) *
        smoothstep(0.0004, 0.009, y) * (1.0 - smoothstep(0.88, 1.05, peak));
    if (gate <= 0.0 || (warm <= 0.0 && velvet <= 0.0)) return col;

    // Slightly favor blue over green. Ease red gain on an already amber key.
    float amber = smoothstep(0.12, 0.65, (col.r - col.b) / max(peak, 1e-4));
    float3 pigment = lerp(float3(1.0, 1.0, 1.0), a, 0.10);
    float3 rose = float3(1.40 - 0.12 * amber, 0.915, 0.965) * pigment;
    float3 pearl = clamp(y / max(col, 1e-4), 0.72, 1.38);
    float3 ratio = lerp(float3(1.0, 1.0, 1.0), rose, clarFiniteUnit(warm) * 0.86);
    ratio = lerp(ratio, pearl, clarFiniteUnit(velvet) * 0.48);
    float3 target = col * ratio;
    float3 delta = target * (y / max(dot(target, CLARNTOON_CAST_SHADOW_LUMA), 1e-4)) - col;
    // Shorten the entire shift at the gamut boundary, never clip channels separately.
    float3 room = (1.0 - col) / max(delta, 1e-6);
    float weight = min(gate, saturate(min(room.x, min(room.y, room.z))));
    float3 result = col + weight * delta;
    return clarIsFinite3(result) ? result : col;
}

// Shared by the key, individual pixel/vertex lamps and area diffuse. The broad
// moisture response survives front lighting. All terms operate on paid radiance.
float2 clarPorcelainWeights(float lit, float graze, float back, float energy)
{
    float band = 4.0 * lit * (1.0 - lit);
    float dim = 1.0 - smoothstep(0.025, 0.30, energy);
    float moisture = clarFiniteUnit(_ClarSkinMoisture) *
        (0.34 + 0.32 * band + 0.19 * (1.0 - lit) + 0.10 * dim);
    float transmit = clarFiniteUnit(_ClarSkinTransmission) *
        (0.16 * back + graze * (0.24 + 0.45 * back));
    float velvet = clarFiniteUnit(_ClarSkinVelvet) * (0.16 + 0.84 * (4.0 * graze * (1.0 - graze)))
                 * (0.48 + 0.52 * lit);
    return float2(moisture + transmit, velvet);
}
#endif

#if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE) && !defined(LIL_OUTLINE)
// BEFORE_RIMSHADE, after diffuse GI recovery, before the final floor and specular.
// Raw L0 and the real sun certify lighting. Neither _LightMinLimit nor fd.lightColor may open this gate.
void clarApplyPorcelainSkin(inout lilFragData fd, float3 ambient, float unlitKeep, float castRibbon)
{
    if (!clarPorcelainEnabled() || unlitKeep <= 0.001 || !clarIsFinite4(fd.col) ||
        !clarIsFinite3(fd.N) || !clarIsFinite3(fd.origN) || !clarIsFinite3(fd.V)) return;
    float coverage = clarFiniteUnit(clarGetTransparentAlphaMask(fd.col.a));
    if (coverage <= 0.001) return;
    float mask = clarFiniteUnit(clarShadowMask);
    if (mask <= 0.001) return;

    float3 sun = clarIsFinite3(_LightColor0.rgb) ? clamp(_LightColor0.rgb, 0.0, 65504.0) : 0.0;
    float3 sunDir = _WorldSpaceLightPos0.xyz;
    float sunY = dot(sun, CLARNTOON_CAST_SHADOW_LUMA);
    if (!clarIsFinite4(_WorldSpaceLightPos0) || _WorldSpaceLightPos0.w > 0.5 || dot(sunDir, sunDir) < 1e-6)
        sunY = 0.0;
    float skyY = clarIsFinite3(ambient) ? dot(clamp(ambient, 0.0, 65504.0), CLARNTOON_CAST_SHADOW_LUMA) : 0.0;
    float illumEnergy = max(sunY, skyY);
    float powerGate = smoothstep(0.0005, 0.018, illumEnergy);
    if (powerGate <= 0.0) return;

    float3 N = clarGetFacingNormal(fd.N, fd.facing);
    float3 meshN = dot(fd.origN, N) < 0.0 ? -fd.origN : fd.origN;
    float smoothN = clarFiniteUnit(_ClarSkinNormalSmooth);
    N = clarSafeNormalize(lerp(N, meshN, smoothN), N);
    float3 V = clarSafeNormalize(fd.V, N);
    float nv = saturate(abs(dot(N, V)));
    float graze = 1.0 - smoothstep(0.02, 0.84, nv);
    // Broad wrap, with less normal sensitivity near the jaw when neighboring materials share smoothing.
    float back = 0.0;
    if (sunY > 0.0005)
    {
        float3 L = clarSafeNormalize(sunDir, N);
        float wrap = 1.0 - smoothstep(-0.76, 0.46, dot(N, L));
        back = lerp(wrap, saturate(0.5 - 0.5 * dot(V, L)), 0.45 * smoothN)
             * saturate(sunY / max(sunY + skyY, 1e-4));
    }
    float lit = clarFiniteUnit(fd.shadowmix);
    float2 weights = clarPorcelainWeights(lit, graze, back, illumEnergy);
    float rim = _ClarUseSkinRimSSS > 0.5 ? clarFiniteUnit(_ClarSkinRimSSSStrength) : 0.0;
    float w = mask * clarFiniteUnit(unlitKeep);
    float warm = (weights.x + 0.35 * rim * graze) * w + clarFiniteUnit(castRibbon);
    float wet = powerGate * coverage;
    fd.col.rgb = clarPorcelainChroma(fd.col.rgb, fd.albedo, warm * wet, weights.y * w * wet);
}


//------------------------------------------------------------------------------------------------------------------------------
// Shared Safe Color / Math Helpers (NaN-free, fast-math safe)
//------------------------------------------------------------------------------------------------------------------------------
float3 clarRampPurifyAlbedo(float3 albedo, float satBoost)
{
    float luma = dot(albedo, float3(0.2126, 0.7152, 0.0722));
    float3 sat = lerp(float3(luma, luma, luma), albedo, 1.0 + max(satBoost, 0.0) * 0.75);
    return max(sat, 0.0);
}

float3 clarRampComputeGIChroma(float3 giCol)
{
    float luma = dot(giCol, float3(0.2126, 0.7152, 0.0722));
    if (luma < 1e-4 || !clarIsFinite1(luma))
    {
        return float3(1.0, 1.0, 1.0);
    }
    float3 norm = giCol / max(luma, 1e-4);
    // Clamp extremes so strong neon rooms gently bias the shadow temperature instead of breaking skin hue
    return clamp(norm, 0.45, 1.65);
}

//------------------------------------------------------------------------------------------------------------------------------
// Core Procedural Fusion Ramp Evaluator (Mirrored 1:1 in C# ClarNToonInspector Live Ramp Preview!)
//------------------------------------------------------------------------------------------------------------------------------
float3 clarEvaluateProceduralRampMult(
    float litFactor,
    float center,
    float soft,
    float contrast,
    float3 shadowTint,
    float3 termColor,
    float termWidth,
    float termStrength,
    float faceProtect,
    float darkCrush,
    out float outLitMask)
{
    float crush = saturate(darkCrush);
    float effSoft = max(0.01, lerp(soft, max(soft, 0.24), faceProtect * (1.0 - crush * 0.5)));
    float rampU = saturate((litFactor - (center - effSoft)) / max(2.0 * effSoft, 1e-4));
    // Smooth Hermite S-curve for crisp yet anti-aliased anime terminator
    float litMask = rampU * rampU * (3.0 - 2.0 * rampU);
    outLitMask = litMask;

    // Shadow depth multiplier (face protection softly relaxes deep shadow contrast on cheeks;
    // negative _ClarDarkShadowLift smoothly unlocks darkFloor from 0.44 down to strict 0.0!)
    float baseDepth = saturate(contrast * (1.0 - faceProtect * 0.38));
    float effDepth = saturate(lerp(baseDepth, max(baseDepth, 1.0), crush));
    float minFloor = lerp(0.44, 0.0, crush);
    float darkFloor = lerp(1.0, minFloor, effDepth);
    float3 shadowMult = lerp(float3(1.0, 1.0, 1.0), shadowTint * darkFloor, effDepth);

    // Warm/chromatic terminator scatter band centered slightly into shadow entry edge
    float effTermW = max(0.015, termWidth);
    float distToBorder = (litFactor - (center - effTermW * 0.12)) / effTermW;
    float termBell = exp(-distToBorder * distToBorder * 3.0);
    // Protect faces from narrow red cheek lines while keeping silhouette/neck/cloth crisp
    float effTermStr = max(termStrength, 0.0) * (1.0 - faceProtect * 0.62);
    float termWeight = saturate(termBell * effTermStr * 0.78);
    // Subtle luminous boost on terminator so warm orange/peach glow pops cleanly without muddying
    float3 termShift = lerp(float3(1.0, 1.0, 1.0), termColor * 1.15, termWeight);

    float3 baseRamp = lerp(shadowMult, float3(1.0, 1.0, 1.0), litMask);
    return max(baseRamp * termShift, 0.0);
}

//------------------------------------------------------------------------------------------------------------------------------
// Apply Fusion Shadow Ramp Post-Shadow (100% Camera-Orbit Invariant!)
// Called in BEFORE_RIMSHADE right after stock lilToon shadow & BEFORE ClarGI bounce so GI illuminates the shadow cleanly.
//------------------------------------------------------------------------------------------------------------------------------
void clarApplyFusionShadowRamp(inout lilFragData fd, float giActive, float3 giL0, float3 giDomColor, float bakedOnlyWorldMix, float4 clarDecal2nd, float4 clarDecal3rd)
{
    float nonUnlit = 1.0 - saturate(_AsUnlit);
    if (_ClarRampMode < 0.5 || _ClarRampBlend <= 0.001 || nonUnlit <= 0.001) return;

    // Respect stock lilToon _UseShadow toggle & painted _ShadowStrengthMask exclusions (skips _ShadowMaskType == 1 SDF Face maps!)
    float shadowMaskWeight = clarShadowMask;
    if (shadowMaskWeight <= 0.001) return;

    float mono = saturate(_MonochromeLighting);
    float3 N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
    float3 L = clarSafeNormalize(fd.L, float3(0.0, 1.0, 0.0));
    float rawNdotL = dot(N, L);

    float faceProt = saturate(_ClarRampFaceProtect);
    float halfLambert = rawNdotL * 0.5 + 0.5;
    // Soften low-poly facial normal breaks while keeping body/cloth shading crisp
    halfLambert = lerp(halfLambert, saturate(halfLambert * 0.82 + 0.18), faceProt * 0.65);

    // Keep NOL shading cleanly decoupled from Cast/Self Shadows (cast shadows are applied next by clarApplySoftShadowPostShadow
    // so silky Vogel PCF / Lite PCSS penumbras are never re-hardened or ringed by the Ramp terminator band!)
    float litFactor = saturate(halfLambert);

    // Backface optional shadow consistency
    #if defined(LIL_FEATURE_SHADOW)
        float bfFactor = (fd.facing < 0.0) ? (1.0 - saturate(_BackfaceForceShadow)) : 1.0;
        litFactor *= bfFactor;
    #endif

    float center = saturate(0.5 - _ClarRampShift);
    float litMask = litFactor;
    float3 rampMult = float3(1.0, 1.0, 1.0);

    // ClarGI auto warm/cool shadow-tint temperature coupling (0% view-dependent!)
    float3 effShadowTint = lerp(_ClarRampShadowTint.rgb, lilGray(_ClarRampShadowTint.rgb).xxx, mono);
    float3 effTermColor  = lerp(_ClarRampTermColor.rgb, lilGray(_ClarRampTermColor.rgb).xxx, mono);
    if (giActive > 0.001 && _ClarRampGICoupling > 0.001 && mono < 0.999)
    {
        float3 giChroma = clarRampComputeGIChroma(giL0 + giDomColor * 0.5);
        float giCouple = saturate(giActive * _ClarRampGICoupling * 0.62) * (1.0 - mono);
        effShadowTint = lerp(effShadowTint, effShadowTint * lerp(float3(1.0, 1.0, 1.0), giChroma, 0.65), giCouple);
    }

    // Prevent double-shadow crush in pure-baked / dark-ambient worlds where per-pixel Geomerics SH already carries full 3D shading;
    // when user intentionally dials negative _ClarDarkShadowLift (crush > 0), unlock full shadow contrast down to 0.0!
    float darkCrush = saturate(-_ClarDarkShadowLift);
    float effContrast = lerp(_ClarRampContrast * (1.0 - saturate(bakedOnlyWorldMix) * 0.72), max(_ClarRampContrast, 1.0), darkCrush);

    if (_ClarRampMode < 1.5)
    {
        // Mode 1: Procedural Fusion Ramp
        rampMult = clarEvaluateProceduralRampMult(
            litFactor,
            center,
            _ClarRampSoftness,
            effContrast,
            effShadowTint,
            effTermColor,
            _ClarRampTermWidth,
            _ClarRampTermStrength,
            faceProt,
            darkCrush,
            litMask);
    }
    else
    {
        // Mode 2: Custom 1D Ramp Texture (pure dynamic float branch — 100% animatable via VRChat FX/Gesture AnimationClips!)
        float sampleU = saturate(litFactor + _ClarRampShift);
        float effSoft = max(0.02, _ClarRampSoftness);
        litMask = smoothstep(center - effSoft, center + effSoft, litFactor);
        float3 texRamp = LIL_SAMPLE_2D_LOD(_ClarRampTex, lil_sampler_linear_clamp, float2(sampleU, 0.5), 0).rgb;
        texRamp = lerp(texRamp * (1.0 - darkCrush), texRamp, litMask);
        float effDepth = saturate(lerp(effContrast * (1.0 - faceProt * 0.35), max(effContrast, 1.0), darkCrush));
        rampMult = lerp(float3(1.0, 1.0, 1.0), texRamp * lerp(float3(1.0, 1.0, 1.0), effShadowTint, 0.25 * (1.0 - litMask)), effDepth);
    }

    // Purify shadow albedo chroma so shadow side never goes muddy grey
    float3 purifiedAlbedo = clarRampPurifyAlbedo(fd.albedo, _ClarRampShadowSat * (1.0 - faceProt * 0.45) * (1.0 - mono));
    float3 baseAlbedo = lerp(purifiedAlbedo, fd.albedo, litMask);

    // Respect stock lighting & _LightMaxLimit (lil_pass_forward_normal already added fd.addLightColor into fd.lightColor before BEFORE_RIMSHADE)
    float3 safeLight = clarIsFinite3(fd.lightColor) ? max(fd.lightColor, 0.0) : 0.0;
    float3 safeAddLight = clarIsFinite3(fd.addLightColor) ? max(fd.addLightColor, 0.0) : float3(0.0, 0.0, 0.0);
    float3 safeMainLight = max(safeLight - safeAddLight, 0.0);
    float3 targetCol = baseAlbedo * rampMult * safeMainLight + fd.albedo * safeAddLight;
    targetCol = min(targetCol, fd.albedo * _LightMaxLimit);

    // Preserve stock lilToon unlit 2nd/3rd decal layers (matches lil_pass_forward_normal.hlsl:463-468)
    #if defined(LIL_FEATURE_MAIN2ND)
        if (_UseMain2ndTex) targetCol = lilBlendColor(targetCol, clarDecal2nd.rgb, clarDecal2nd.a - clarDecal2nd.a * _Main2ndEnableLighting, _Main2ndTexBlendMode);
    #endif
    #if defined(LIL_FEATURE_MAIN3RD)
        if (_UseMain3rdTex) targetCol = lilBlendColor(targetCol, clarDecal3rd.rgb, clarDecal3rd.a - clarDecal3rd.a * _Main3rdEnableLighting, _Main3rdTexBlendMode);
    #endif

    float blend = saturate(_ClarRampBlend) * shadowMaskWeight * nonUnlit;
    if (clarIsFinite3(targetCol))
    {
        fd.col.rgb = lerp(fd.col.rgb, targetCol, blend);
        // Update fd.shadowmix so downstream GGX specular shadow-clamp & SS Rim agree with the Ramp terminator!
        fd.shadowmix = saturate(lerp(fd.shadowmix, litMask, blend));
    }
}

//------------------------------------------------------------------------------------------------------------------------------
// 3-Stage Vertical Character Height Gradient ("Top Focal Lift / Bottom Grounding")
// Uses renderer-relative world height so it stays locked to feet->head even when walking upstairs!
//------------------------------------------------------------------------------------------------------------------------------
void clarApplyHeightGradient(inout lilFragData fd, float unlitKeep)
{
    float effStr = saturate(_ClarHeightGradStrength) * unlitKeep;
    if (_ClarUseHeightGrad < 0.5 || effStr <= 0.001) return;

    float relY = fd.positionWS.y - unity_ObjectToWorld._m13;
    float span = max(_ClarHeightGradTop - _ClarHeightGradBottom, 0.05);
    float h = saturate((relY - _ClarHeightGradBottom) / span);

    // 3-stage smooth curve: Bottom (0.0) -> Mid Neutral (0.45..0.60) -> Top Focal Lift (1.0)
    float lowMask  = 1.0 - smoothstep(0.0, 0.52, h);
    float highMask = smoothstep(0.48, 1.0, h);

    float mono = saturate(_MonochromeLighting);
    float3 botCol = lerp(_ClarHeightGradBottomColor.rgb, lilGray(_ClarHeightGradBottomColor.rgb).xxx, mono);
    float3 topCol = lerp(_ClarHeightGradTopColor.rgb, lilGray(_ClarHeightGradTopColor.rgb).xxx, mono);

    float3 gradTint = float3(1.0, 1.0, 1.0);
    gradTint = lerp(gradTint, botCol, lowMask);
    gradTint = lerp(gradTint, topCol, highMask);

    float3 tinted = fd.col.rgb * lerp(float3(1.0, 1.0, 1.0), gradTint, effStr);
    if (clarIsFinite3(tinted))
    {
        fd.col.rgb = max(tinted, 0.0);
    }
}

//------------------------------------------------------------------------------------------------------------------------------
// Skin 1-NoV Grazing Soft Subsurface Blush (0 NdotL cheek-crease risk)
// Combines smooth view-grazing contour translucency (calibrated for flattened anime head normals!) with gentle soft
// shadow-penumbra warmth, using energy-proportional chromatic tint so dim/dark rooms NEVER over-blush!
//------------------------------------------------------------------------------------------------------------------------------
void clarApplySkinRimSSS(inout lilFragData fd, float unlitKeep)
{
    if (clarPorcelainEnabled()) return;
    float str = saturate(_ClarSkinRimSSSStrength) * unlitKeep;
    if (_ClarUseSkinRimSSS < 0.5 || str <= 0.001) return;

    // Use fd.nvabs (|dot(N,V)|) so Cull Off backfaces with _FlipNormal == 0 never saturate nv to 0 and turn 100% red!
    float nv = saturate(fd.nvabs);
    // Anime face normals are often flattened forward (nv ~ 0.65..0.95 across cheeks/jaw).
    // Remapping grazing from [0..0.68] ensures curved cheeks, jaw, ears, shoulders & thighs read clearly!
    float rawGraze = saturate((1.0 - nv) / 0.68);
    float effPow = clamp(_ClarSkinRimSSSPower * 0.42, 0.45, 4.5);
    float grazing = pow(rawGraze, effPow);

    // Gentle shadow-entry subsurface scatter warmth (uses smooth shadowmix, never harsh raw NdotL!)
    float shMix = saturate(fd.shadowmix);
    float penumbraSSS = saturate(shMix * (1.0 - shMix) * 4.0) * 0.55;

    float mask = saturate(max(grazing, penumbraSSS * 0.85));

    // Proportional illumination scaling guarantees strict 0.0 in pitch-black horror rooms AND natural subtle warmth in 0.14 dim rooms!
    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    if (alphaMask <= 1e-4) return;
    float3 unpremulCol = max(fd.col.rgb / alphaMask, 0.0);
    float illumEnergy = dot(unpremulCol, float3(0.2126, 0.7152, 0.0722));
    float darkCut = smoothstep(0.005, 0.06, illumEnergy);
    if (darkCut <= 0.001) return;

    float propEnergy = min(illumEnergy, 1.15) * darkCut;
    float3 effBlushCol = lerp(_ClarSkinRimSSSColor.rgb, lilGray(_ClarSkinRimSSSColor.rgb).xxx, saturate(_MonochromeLighting));
    float tintWeight = saturate(mask * str * 0.92 * smoothstep(0.02, 0.45, illumEnergy));

    float3 sssTint = lerp(float3(1.0, 1.0, 1.0), effBlushCol, tintWeight);
    float3 tinted = unpremulCol * sssTint;
    float3 warmGlow = effBlushCol * fd.albedo * (mask * str * 0.22 * propEnergy);
    float3 finalCol = (tinted + warmGlow) * alphaMask;

    if (clarIsFinite3(finalCol))
    {
        fd.col.rgb = max(finalCol, 0.0);
    }
}

#else
void clarApplyPorcelainSkin(inout lilFragData fd, float3 ambient, float unlitKeep, float castRibbon) {}
void clarApplyFusionShadowRamp(inout lilFragData fd, float giActive, float3 giL0, float3 giDomColor, float bakedOnlyWorldMix, float4 clarDecal2nd, float4 clarDecal3rd) {}
void clarApplyHeightGradient(inout lilFragData fd, float unlitKeep) {}
void clarApplySkinRimSSS(inout lilFragData fd, float unlitKeep) {}
#endif

#endif // CLARNTOON_FUSION_RAMP_INCLUDED
