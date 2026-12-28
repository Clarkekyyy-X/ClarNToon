//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Stockings, Sheer Silk & Charlie Sheen Velvet Module (clar_stockings.hlsl)
//   - Zero-texture view-angle denier sheer skin-through blend (pow(NdotV, power) between Outside thick rim & Inside sheer skin)
//   - Soft fabric forward-scattering sheen (removes hard plastic Fresnel specular; tints sheen with silk & shadow tones)
//   - Works consistently across ForwardBase (Main Light + GI + Vertex Lights) AND ForwardAdd (Real-Time Point/Spot Lights)
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_STOCKINGS_INCLUDED
#define CLARNTOON_STOCKINGS_INCLUDED

#if defined(LIL_BRP) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD)) && !defined(LIL_OUTLINE)

void clarApplyStockingsAlbedo(inout lilFragData fd)
{
    if (_ClarUseStockings < 0.5 || _ClarStockingsBlend <= 0.001) return;

    float3 N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
    float3 V = clarSafeNormalize(fd.V, float3(0.0, 0.0, 1.0));
    float nv = saturate(abs(dot(N, V)));

    // Smooth denier curve: center facing camera reveals sheer skin tint; grazing edges thicken toward outside nylon/silk tint
    float denierMask = pow(max(nv, 1e-4), max(_ClarStockingsPower, 0.10));
    float3 outsideCol = clarIsFinite3(_ClarStockingsOutsideColor.rgb) ? max(_ClarStockingsOutsideColor.rgb, 0.0) : float3(0.10, 0.09, 0.13);
    float3 insideCol  = clarIsFinite3(_ClarStockingsInsideColor.rgb)  ? max(_ClarStockingsInsideColor.rgb, 0.0)  : float3(0.96, 0.80, 0.74);

    // Subtle double-layer thickness contour right at very extreme grazing angles
    float edgeDeepen = lerp(0.84, 1.0, smoothstep(0.0, 0.28, nv));
    float3 silkTint = lerp(outsideCol * edgeDeepen, insideCol, denierMask);

    float3 targetAlbedo = max(fd.albedo * silkTint, 0.0);
    float blend = saturate(_ClarStockingsBlend);
    if (clarIsFinite3(targetAlbedo))
    {
        fd.albedo = lerp(fd.albedo, targetAlbedo, blend);
        fd.col.rgb = fd.albedo;
    }
}

void clarApplyStockingsSpecular(inout lilFragData fd, ClarSurface surf, float unlitKeep)
{
    float nonUnlit = (1.0 - saturate(_AsUnlit)) * unlitKeep;
    if (_ClarUseStockings < 0.5 || _ClarStockingsSpecStr <= 0.001 || nonUnlit <= 0.001) return;

    float3 N = surf.N;
    float3 V = surf.V;
    float3 L = surf.L;
    float3 lightCol = surf.capped;
    if (dot(lightCol, float3(1.0, 1.0, 1.0)) <= 1e-5) return;

    float3 H = clarSafeNormalize(L + V, N);
    float NoH = saturate(dot(N, H));
    float NoV = saturate(abs(dot(N, V)));
    float ndl = dot(N, L);

    // Fabric dielectric forward-scatter sheen (no hard plastic Fresnel!):
    // Peak-normalized broad GGX sheen + subtle velvet microfiber grazing rim
    float rough = clamp(_ClarStockingsRoughness, 0.14, 0.92);
    float a = rough * rough;
    float a2 = max(a * a, 1e-4);
    float denom = (NoH * a2 - NoH) * NoH + 1.0;
    float ggxRatio = a2 / max(denom, 1e-7);
    float normGGX = saturate(ggxRatio * ggxRatio);
    float silkLobe = pow(max(normGGX, 1e-5), 0.78) * smoothstep(-0.08, 0.35, ndl);

    // Soft nylon microfiber wrap around leg silhouette facing the light
    float microfiber = pow(saturate(1.0 - NoV), 2.2) * smoothstep(-0.25, 0.45, ndl) * 0.38;

    float3 outsideCol = clarIsFinite3(_ClarStockingsOutsideColor.rgb) ? max(_ClarStockingsOutsideColor.rgb, 0.0) : float3(0.10, 0.09, 0.13);
    float3 insideCol  = clarIsFinite3(_ClarStockingsInsideColor.rgb)  ? max(_ClarStockingsInsideColor.rgb, 0.0)  : float3(0.96, 0.80, 0.74);
    // Tint fabric sheen with sheer silk color + shadow color harmony so silk looks silky rather than chalky plastic
    float3 sheenTint = lerp(outsideCol + 0.18, insideCol, 0.55);
    sheenTint = lerp(sheenTint, lilGray(sheenTint).xxx, saturate(_MonochromeLighting));
    float shadowGate = lerp(0.28, 1.0, saturate(fd.shadowmix));
    #if defined(UNITY_PASS_FORWARDADD)
        float lightScale = max(_ClarAddLightSpecScale, 0.0) * 0.72;
    #else
        float lightScale = 0.62;
    #endif

    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    float3 rawSheen = sheenTint * lightCol * ((silkLobe + microfiber) * shadowGate * max(_ClarStockingsSpecStr, 0.0) * lightScale * nonUnlit);
    float3 sheenOut = max(rawSheen, 0.0) * alphaMask;
    if (clarIsFinite3(rawSheen) && clarIsFinite3(sheenOut))
    {
        fd.col.rgb += sheenOut;
    }
}

//------------------------------------------------------------------------------------------------------------------------------
// SIGGRAPH 2017 Estevez & Kulla "Production Friendly Microfacet Sheen BRDF" (Charlie Sheen Fabric & Fur Velvet)
// Inverted-Gaussian microfacet grazing scatter: gives hoodies, knit sweaters, skirts & fluffy animal ears a soft,
// tactile peach-fuzz velvet halo (peaks at grazing half-angle sin(theta_h) -> 1, strictly 0 in pitch-black darkness!).
//------------------------------------------------------------------------------------------------------------------------------
float clarEvaluateCharlieSheenLobe(float3 N, float3 V, float3 L, float rough)
{
    float r = clamp(rough, 0.20, 0.95);
    float invR = rcp(r * r);
    float3 H = clarSafeNormalize(L + V, N);
    float NoH = saturate(dot(N, H));
    float NoV = saturate(abs(dot(N, V)));
    float ndl = dot(N, L);
    float NoL = saturate(ndl);

    float sin2h = max(1.0 - NoH * NoH, 0.0078125);
    float charlieDist = pow(sin2h, invR * 0.5);
    float vis = rcp(4.0 * (NoL + NoV - NoL * NoV + 0.22));
    float grazingFiber = lerp(0.26, 1.0, pow(1.0 - NoV, lerp(1.35, 2.75, 1.0 - r)));
    float wrapLit = smoothstep(-0.22, 0.42, ndl);
    return saturate(charlieDist * vis * grazingFiber * 2.15) * wrapLit;
}

void clarApplyCharlieSheen(inout lilFragData fd, ClarSurface surf, float giActive, float3 giDomDirWS, float3 giDomColor, float giDirectionality, ClarVertexLightCache lights, float unlitKeep)
{
    float sheenStr = max(_ClarSheenStrength, 0.0) * unlitKeep;
    if (_ClarUseFabricSheen < 0.5 || sheenStr <= 0.001) return;

    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    if (!clarIsFinite1(alphaMask) || alphaMask <= 1e-4) return;

    float mono = saturate(_MonochromeLighting);
    float3 N = surf.N;
    float3 V = surf.V;
    float3 L = surf.L;
    float rough = clamp(_ClarSheenRoughness, 0.20, 0.95);

    float3 sheenTint = clarIsFinite3(_ClarSheenColor.rgb) ? max(_ClarSheenColor.rgb, 0.0) : float3(0.96, 0.97, 1.02);
    sheenTint = lerp(sheenTint, lilGray(sheenTint).xxx, mono);
    // Softly harmonize velvet highlight with underlying fabric albedo so colored sweaters & ears glow authentically
    float3 fabricTint = sheenTint * lerp(float3(1.0, 1.0, 1.0), saturate(fd.albedo * 1.15 + 0.35), 0.52);

    float3 rawVelvet = float3(0.0, 0.0, 0.0);

    #if defined(UNITY_PASS_FORWARDADD)
        float3 lightCol = surf.capped;
        if (dot(lightCol, float3(1.0, 1.0, 1.0)) > 1e-5)
        {
            float lobe = clarEvaluateCharlieSheenLobe(N, V, L, rough);
            rawVelvet = fabricTint * lightCol * (lobe * sheenStr * max(_ClarAddLightSpecScale, 0.0) * 0.62);
        }
    #else
        float3 mainLight = surf.capped;
        float shadowGate = lerp(0.28, 1.0, saturate(fd.shadowmix));
        if (dot(mainLight, float3(1.0, 1.0, 1.0)) > 1e-5)
        {
            float mainLobe = clarEvaluateCharlieSheenLobe(N, V, L, rough);
            rawVelvet += fabricTint * mainLight * (mainLobe * shadowGate * sheenStr * 0.68);
        }
        // Couple dominant directional GI into velvet edge sheen so colored room walls graze hoodies/ears naturally
        if (giActive > 0.001 && giDirectionality > 0.10)
        {
            float3 giCol = lerp(max(giDomColor, 0.0), lilGray(max(giDomColor, 0.0)).xxx, mono);
            float giLobe = clarEvaluateCharlieSheenLobe(N, V, clarSafeNormalize(giDomDirWS, L), rough);
            rawVelvet += fabricTint * giCol * (giLobe * giActive * giDirectionality * sheenStr * 0.42);
        }
        // Fold VRChat's 4 Non-Important Vertex Point Lights into Charlie Sheen velvet in dark rooms!
        float vlGain = lights.gain;
        if (lights.available > 0.5 && _ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5 && vlGain > 1e-4)
        {
            float3 vlVelvet = float3(0.0, 0.0, 0.0);
            // Share the Charlie sheen lobe across all four vertex lights.
            [loop]
            for (int k = 0; k < 4; k++)
            {
                float3 vc = lights.color[k].rgb;
                vc = lerp(vc, lilGray(vc).xxx, mono);
                float va = lights.color[k].w;
                if (va <= 1e-4 || dot(vc, float3(1.0, 1.0, 1.0)) <= 1e-5) continue;
                float vlLobe = clarEvaluateCharlieSheenLobe(N, V, lights.ray[k].xyz, rough);
                vlVelvet += fabricTint * vc * (vlLobe * va * vlGain * max(_ClarAddLightStrength, 0.0) * sheenStr * 0.54);
            }
            vlVelvet = clarBudgetAddition(fd.col.rgb + rawVelvet, vlVelvet, clarBaseLightCeiling());
            rawVelvet += min(vlVelvet, float3(1.4, 1.4, 1.4));
        }
    #endif

    if (!clarIsFinite3(rawVelvet)) return;
    float3 safeVelvet = max(rawVelvet, 0.0);
    #if !defined(UNITY_PASS_FORWARDADD)
        if (clarIsBloomGuardEnabled())
        {
            float3 unpremulCol = fd.col.rgb / alphaMask;
            if (!clarIsFinite3(unpremulCol)) return;
            float3 headroom = max(clarGetBloomGuardCeiling() * 1.04 - unpremulCol, 0.0);
            safeVelvet *= headroom / (headroom + safeVelvet + 1e-4);
        }
    #endif
    float3 outCol = fd.col.rgb + safeVelvet * alphaMask;
    if (clarIsFinite3(outCol)) fd.col.rgb = outCol;
}

#else
void clarApplyStockingsAlbedo(inout lilFragData fd) {}
void clarApplyStockingsSpecular(inout lilFragData fd, ClarSurface surf, float unlitKeep) {}
void clarApplyCharlieSheen(inout lilFragData fd, ClarSurface surf, float giActive, float3 giDomDirWS, float3 giDomColor, float giDirectionality, ClarVertexLightCache lights, float unlitKeep) {}
#endif

#endif // CLARNTOON_STOCKINGS_INCLUDED
