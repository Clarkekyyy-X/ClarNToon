//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Screen-Space Equal-Width Depth Rim Light
// - Pure View-Space Normal offset direction (360-degree camera-orbit stable, never flips across light direction)
// - ComputeScreenPos depth sampling with current-eye bounds and mirror rejection
// - Close-up width cap + grazing-angle protection (prevents nose/chin white patches when zooming in or orbiting)
// - Graceful Fresnel fallback when _CameraDepthTexture is absent
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_SS_RIM_INCLUDED
#define CLARNTOON_SS_RIM_INCLUDED

#if !defined(LIL_PASS_FORWARDADD) && !defined(LIL_OUTLINE)

void clarApplySSRim(inout lilFragData fd, ClarSurface surf, float giActive, float3 giL0, float3 giL1r, float3 giL1g, float3 giL1b, float3 giDomDir, float giDirStrength, float unlitKeep)
{
    if (_ClarUseSSRim < 0.5 || _ClarSSRimColor.a <= 0.001)
    {
        return;
    }

    // Use camera-facing normal so Cull Off hood/skirt interiors offset outward across silhouettes instead of inward!
    float3 N = surf.N;
    float3 L = surf.L;

    // Couple live directional GI into Rim Light (attenuated to 0.0000 in -1.0 Pitch-Dark mode so baked probes never leak!)
    float darkCrush = saturate(-_ClarDarkShadowLift);
    float giCouple = (_ClarUseRealtimeGI > 0.5 && giActive > 0.001) ? (_ClarGIRimCoupling * giActive * saturate(1.0 - darkCrush)) : 0.0;
    float3 localEdgeGI = 0.0;
    float localEdgeLum = 0.0;
    if (giCouple > 0.001)
    {
        localEdgeGI = max(giL0 + float3(dot(giL1r, N), dot(giL1g, N), dot(giL1b, N)), 0.0);
        localEdgeLum = dot(localEdgeGI, float3(0.299, 0.587, 0.114));
        L = clarSafeNormalize(lerp(L, giDomDir, giCouple * giDirStrength * 0.65), giDomDir);
    }

    float ndotl = dot(N, L);
    float rimFactor = 0.0;

    bool useFallback = true;
    if (clarHasDepthTex())
    {
        float fragEyeDepth = clarWorldToEyeDepth(fd.positionWS);
        float2 centerUV = clarWorldToScreenUV(fd.positionWS);
        if (!clarIsInsideStereoEyeUV(centerUV)) return;
        float centerEyeDepth = clarSampleEyeDepthUV(centerUV);

        // Verify this fragment is represented in _CameraDepthTexture (guards pure transparent surfaces)
        if (clarIsFinite1(centerEyeDepth) && abs(centerEyeDepth - fragEyeDepth) < max(0.12, fragEyeDepth * 0.08))
        {
            useFallback = false;
            // View-Space Normal XY always points cleanly outward across silhouettes (matches ComputeScreenPos UV axes!)
            float3 normalVS = mul((float3x3)LIL_MATRIX_V, N);
            float2 dirUV = normalVS.xy;
            float dirLen = length(dirUV);

            // Reject flat front-facing pixels whose normal points directly at camera (prevents chin/forehead patches)
            float normalSilhouetteGate = smoothstep(0.14, 0.45, dirLen);
            if (normalSilhouetteGate > 0.001)
            {
                dirUV /= max(dirLen, 1e-4);

                // Controlled resolution & distance scaling with tight close-up cap (never balloons to chunky white bars)
                float resScale = LIL_SCREENPARAMS.y / 1080.0;
                float distScale = clamp(1.15 / max(fragEyeDepth, 0.65), 0.50, 1.30);
                float pixelOffset = _ClarSSRimWidth * resScale * distScale;
                float2 uvOffset = clarScaleStereoUVOffset(dirUV * (pixelOffset / max(LIL_SCREENPARAMS.xy, float2(1.0, 1.0))));

                float2 sampleUV = centerUV + uvOffset;
                if (!clarIsInsideStereoEyeUV(sampleUV)) return;
                float sampleEyeDepth = clarSampleEyeDepthUV(sampleUV);
                if (!clarIsFinite1(sampleEyeDepth)) return;
                float depthDiff = sampleEyeDepth - centerEyeDepth;

                // Distance-scaled threshold keeps close-up micro creases (nose/eyelids) clean while catching true edges
                float adaptiveThresh = _ClarSSRimThreshold * clamp(fragEyeDepth * 0.85, 0.55, 2.0);
                float adaptiveSoft   = max(_ClarSSRimSoftness, 0.002) * clamp(fragEyeDepth * 0.85, 0.55, 2.0);
                rimFactor = smoothstep(adaptiveThresh, adaptiveThresh + adaptiveSoft, depthDiff);

                // Grazing Fresnel + smooth directional light gating (L modulates brightness only, never jumps direction!)
                float fresnelGate = lerp(1.0, smoothstep(0.16, 0.62, 1.0 - fd.nvabs), _ClarSSRimFresnelMask);
                float dirGate = lerp(1.0, smoothstep(-0.20, 0.40, ndotl), _ClarSSRimLightDirWeight);
                // When strong real-time GI illuminates THIS silhouette side (even opposite the main sun!), let the colored bounce rim shine!
                if (giCouple > 0.001)
                {
                    float giRimBoost = smoothstep(0.08, 0.45, localEdgeLum) * giCouple;
                    dirGate = max(dirGate, giRimBoost);
                }
                rimFactor *= normalSilhouetteGate * fresnelGate * dirGate;
            }
        }
    }
    if (useFallback && _ClarSSRimFallbackFresnel > 0.5)
    {
        float fresnel = pow(saturate(1.0 - fd.nvabs), 4.0);
        float dirGate = lerp(1.0, smoothstep(-0.15, 0.40, ndotl), _ClarSSRimLightDirWeight);
        rimFactor = smoothstep(0.34, 0.48, fresnel * dirGate);
    }

    // Suppress downward-facing shoe sole creases so sneakers pressing onto the floor don't get a glowing bottom hover-outline
    float soleGroundGate = smoothstep(-0.65, -0.15, N.y);
    rimFactor *= soleGroundGate * lerp(1.0, fd.shadowmix, _ClarSSRimShadowMask * (1.0 - giCouple * 0.65));
    #if LIL_RENDER == 2
        rimFactor *= fd.col.a;
    #endif

    float3 safeLightCol = surf.light;
    float3 lightMul = lerp(float3(1.0, 1.0, 1.0), safeLightCol, _ClarSSRimEnableLighting);
    // The response slider adjusts tint only when a source is present.
    float rimLightPresence = max(dot(safeLightCol, float3(0.2126, 0.7152, 0.0722)), dot(max(fd.col.rgb, 0.0), float3(0.2126, 0.7152, 0.0722)));
    if (rimLightPresence < 5.96046448e-8) return;
    float rimDarkCutWeight = saturate(max(_ClarSSRimEnableLighting * 2.5, darkCrush * step(0.01, _ClarSSRimEnableLighting)));
    float darkRimGate = lerp(1.0, smoothstep(0.004, 0.10, rimLightPresence), rimDarkCutWeight);
    lightMul *= darkRimGate;
    float3 rimRGB = _ClarSSRimColor.rgb * lightMul;
    if (giCouple > 0.001 && localEdgeLum > 0.02)
    {
        // Weight GI rim染色 by actual bounce saturation (edgeChroma) with strict energy conservation (NO artificial 0.65 floor!)
        float maxC = max(localEdgeGI.r, max(localEdgeGI.g, localEdgeGI.b));
        float minC = min(localEdgeGI.r, min(localEdgeGI.g, localEdgeGI.b));
        float edgeChroma = saturate((maxC - minC) / max(maxC, 0.05));
        float3 vividBounce = (localEdgeGI / max(maxC, 0.05)) * min(maxC * 1.30, 1.55);
        vividBounce = lerp(vividBounce, lilGray(vividBounce).xxx, saturate(_MonochromeLighting));
        float tintAmt = giCouple * smoothstep(0.04, 0.30, maxC) * lerp(0.25, 1.0, edgeChroma);
        rimRGB = lerp(rimRGB, vividBounce * darkRimGate, tintAmt);
    }
    float litRimKeep = lerp(1.0, unlitKeep, saturate(_ClarSSRimEnableLighting * 1.35));
    float alpha = saturate(rimFactor * _ClarSSRimColor.a * litRimKeep);

    float3 rimTarget = max(fd.col.rgb * 0.50 + rimRGB * 0.80, fd.col.rgb + rimRGB * 0.48);
    if (!clarIsFinite3(rimTarget) || !clarIsFinite1(alpha)) return;
    if (clarIsBloomGuardEnabled())
    {
        float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
        if (!clarIsFinite1(alphaMask) || alphaMask <= 1e-4) return;
        float3 rimAdd = max(rimTarget - fd.col.rgb, 0.0) * alpha;
        float3 unpremulCol = fd.col.rgb / alphaMask;
        float3 unpremulRimAdd = rimAdd / alphaMask;
        if (!clarIsFinite3(unpremulCol) || !clarIsFinite3(unpremulRimAdd)) return;

        float3 headroom = max(clarGetBloomGuardCeiling() * 1.06 - unpremulCol, 0.0);
        float3 safeRimAdd = unpremulRimAdd * (headroom / (headroom + unpremulRimAdd + 1e-4));
        float3 outCol = (unpremulCol + safeRimAdd) * alphaMask;
        if (clarIsFinite3(outCol)) fd.col.rgb = max(outCol, 0.0);
    }
    else
    {
        float3 outCol = lerp(fd.col.rgb, rimTarget, alpha);
        if (clarIsFinite3(outCol)) fd.col.rgb = outCol;
    }
}

#endif

#endif // CLARNTOON_SS_RIM_INCLUDED
