//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Natural Feathered Silk & 3D-Clump-Hugging Hair Angel Ring (clar_hair_specular.hlsl)
// Clean-room stylized anime hair specular:
//   - ForwardBase-only: real-time Point / Spot Lights (ForwardAdd) NEVER stamp unwanted extra rings onto hair!
//   - Default View-Locked Crown Halo (_ClarHairLightFollow = 0): stays gracefully on the bangs/crown regardless of light direction,
//     gliding subtly with camera vertical pitch; smooth 0..1 blend to follow main directional light when desired.
//   - Pattern Mode 0 (Default — Natural Feathered Strands): organic non-repeating domain-warped anime brush arches coupled with
//     real 3D hair-clump surface geometry (dot(meshN, bakedN) crease taper + clump curvature tilt) and layered pearl core + silky
//     translucent halo -> eliminates robotic procedural-noise / electrocardiogram look!
//   - Pattern Mode 1 (Spherical Neat Zigzag): classic disciplined alternating M/W triangular crown ribbon.
//   - Pattern Mode 2 (UV Strand) & Mode 3 (Custom Shift Texture) also supported cleanly.
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_HAIR_SPECULAR_INCLUDED
#define CLARNTOON_HAIR_SPECULAR_INCLUDED

#if defined(LIL_BRP) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD)) && !defined(LIL_OUTLINE)

float clarKajiyaKayLobe(float3 T, float3 H, float exponent)
{
    float dotTH = clamp(dot(T, H), -1.0, 1.0);
    float sinTH = sqrt(max(1.0 - dotTH * dotTH, 0.0));
    float dirAtten = smoothstep(-1.0, -0.35, dotTH);
    return dirAtten * pow(max(sinTH, 1e-4), max(exponent, 1.0));
}

float3 clarRotateVectorAroundAxis(float3 v, float3 axis, float rad)
{
    float s = sin(rad);
    float c = cos(rad);
    return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
}

float clarHairHash11(float p)
{
    p = frac(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return frac(p);
}

// Mode 0: Fine Combed Silky Hair Filaments (anti-aliased vertical hair fibers ||||||| + sleek curved upper arc!)
// Combines multi-scale hair-thin combed bristles (120..210 around 360 deg with GPU fwidth AA so zero shimmer at distance!)
// with organic non-repeating clump grouping so the highlight reads as real lustrous hair fibers rather than a blurred wave!
void clarEvaluateSilkyCombedFibers(float ringU, float density, out float outUpperShift, out float outLowerShift, out float outFiberSheen)
{
    float a = ringU * 6.28318530718;

    // Gentle non-repeating periodic domain warp (0 back seam, breaks uniform repetition)
    float wU = frac(ringU
        + sin(a * 3.0 + 0.65) * 0.011
        + sin(a * 5.0 - 1.25) * 0.006
        + cos(a * 8.0 + 2.05) * 0.003);

    float D = max(floor(density + 0.5), 6.0);

    // 1. Sleek broad crown arch (upper edge stays clean & graceful)
    float macroArc = sin(a * 3.0 + 0.4) * 0.14 + sin(a * 6.0 - 0.8) * 0.08;

    // 2. Medium hair-lock bundles (~1.3x density -> ~28 around head -> ~10 organic locks across bangs)
    float nClump = max(floor(D * 1.35 + 0.5), 8.0);
    float cPhase = wU * nClump;
    float cId = fmod(floor(cPhase) + nClump * 32.0, nClump);
    float cF = frac(cPhase);
    float cArch = pow(saturate(sin(cF * 3.14159265)), 0.78);
    float cLen = lerp(0.35, 1.0, clarHairHash11(cId * 2.17 + 4.3));

    // 3. Hair-thin combed vertical silk fibers (5.5x & 9.0x density -> 120..200 fine filaments around head!)
    float nFine1 = floor(D * 5.5 + 0.5);
    float nFine2 = floor(D * 9.0 + 0.5);
    float fine1 = 0.5 + 0.5 * sin(wU * nFine1 * 6.28318530718 + sin(a * 11.0) * 1.2);
    float fine2 = 0.5 + 0.5 * sin(wU * nFine2 * 6.28318530718 + 1.9);
    // Sharpened silk hair fiber gleam peaks (bright fine strands separated by slender dark hair valleys!)
    float combedStrands = saturate(pow(fine1, 1.35) * 0.62 + pow(fine2, 1.65) * 0.38);

    // Per-strand bristle length (feathers the lower edge into delicate combed hair tips)
    float bristleLen = cArch * cLen * 0.52 + combedStrands * 0.58 - 0.42;

    // Automatic screen-space anti-aliasing: continuous trig derivative (0 wrap seam at azimuth ±pi!),
    // keeps fine hair fibers crisp close-up and smoothly blends to silk sheen far away (zero shimmer!)
    float2 ringDir = float2(cos(a), sin(a));
    float fw = length(fwidth(ringDir)) * (nFine1 * 0.15915494309);
    float aa = saturate(1.0 - fw * 0.55);

    outUpperShift = macroArc * 0.45 + (cArch * cLen - 0.5) * 0.16;
    outLowerShift = macroArc * 0.30 + lerp(cArch * cLen - 0.45, bristleLen, aa) * 0.92;

    // Vertical silk filament striation inside the highlight band (eliminates flat milky plastic look!)
    float rawSheen = lerp(0.28, 1.24, saturate(combedStrands * 0.72 + cArch * 0.35));
    outFiberSheen = lerp(lerp(0.75, 1.08, cArch), rawSheen, aa);
}

// Mode 1: Classic disciplined alternating M/W triangular crown zigzag (integer-periodic around 360 deg -> 0 wrap seam)
float clarEvaluateSphericalNeatZigzag(float ringU, float teethCount)
{
    float N = max(floor(teethCount + 0.5), 4.0);
    float phase = ringU * N;
    float id = fmod(floor(phase) + N * 32.0, N);
    float f = frac(phase);

    float tri = 1.0 - abs(f * 2.0 - 1.0);
    float sharpTri = pow(saturate(tri), 1.18);

    float altHeight = (fmod(id, 2.0) < 0.5) ? 1.0 : 0.72;
    float subtleVar = lerp(0.93, 1.07, clarHairHash11(id * 1.73 + 5.1));
    float mainWave = sharpTri * (altHeight * subtleVar);

    float subTri = 1.0 - abs(frac(phase * 2.0) * 2.0 - 1.0);
    float wave = mainWave * 0.88 + subTri * 0.12;
    return wave * 2.0 - 1.0;
}

// Mode 2: UV-space strand zigzag fallback (for avatars with cleanly unwrapped uniform hair UV strips)
float clarEvaluateUVStrandZigzag(float2 uv, float tangentRotateDeg, float freq)
{
    float rad = tangentRotateDeg * 0.0174532925;
    float acrossU = uv.x * cos(rad) - uv.y * sin(rad);
    float f = max(freq, 4.0);
    return clarEvaluateSphericalNeatZigzag(frac(acrossU), f);
}

void clarApplyHairKajiyaKay(inout lilFragData fd, ClarSurface surf, float4 bakedSphereData, float giActive, float3 giDomDirWS, float3 giDomColor, float giDirectionality, ClarVertexLightCache lights, float unlitKeep)
{
    if (_ClarUseHairSpec < 0.5 || unlitKeep <= 0.001) return;

    float mono = saturate(_MonochromeLighting);
    float3 meshN = clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0));
    float3 origN = clarSafeNormalize(fd.origN, meshN);
    float3 V = surf.V;

    // 1. Resolve Hair Shading Normal based on selected Normal Source mode
    float hasBaked = step(0.5, bakedSphereData.w);
    float3 bakedN = clarSafeNormalize(bakedSphereData.xyz, meshN);
    float smoothFactor = saturate(_ClarHairNormalSmooth);

    float3 hairN = meshN;
    if (_ClarHairNormalSource < 0.5)
    {
        hairN = (hasBaked > 0.5) ? clarSafeNormalize(lerp(meshN, bakedN, smoothFactor), bakedN) : meshN;
    }
    else if (_ClarHairNormalSource < 1.5)
    {
        hairN = (hasBaked > 0.5) ? bakedN : meshN;
    }
    else if (_ClarHairNormalSource < 2.5)
    {
        hairN = meshN;
    }
    else
    {
        hairN = origN;
    }

    // 2. Construct Smooth Strand Flow Tangent (meridian running upward along the spherical cranium)
    float3 upAxisWS = clarSafeNormalize(mul((float3x3)LIL_MATRIX_M, float3(0.0, 1.0, 0.0)), float3(0.0, 1.0, 0.0));
    float3 smoothFlow = upAxisWS - hairN * dot(upAxisWS, hairN);
    if (dot(smoothFlow, smoothFlow) < 1e-6)
    {
        float3 fallbackAxis = float3(0.0, 0.0, 1.0);
        smoothFlow = fallbackAxis - hairN * dot(fallbackAxis, hairN);
    }
    smoothFlow = clarSafeNormalize(smoothFlow, float3(0.0, 1.0, 0.0));

    float3 uvB = clarSafeNormalize(fd.TBN[1], smoothFlow);
    if (_ClarHairZigzagMode > 1.5 && abs(_ClarHairTangentRotate) > 0.01)
    {
        uvB = clarSafeNormalize(clarRotateVectorAroundAxis(uvB, hairN, _ClarHairTangentRotate * 0.0174532925), uvB);
    }
    if (dot(uvB, smoothFlow) < 0.0)
    {
        uvB = -uvB;
    }

    float flowBlend = (_ClarHairNormalSource > 2.5) ? (smoothFactor * 0.35) : smoothFactor;
    float3 strandT = clarSafeNormalize(lerp(uvB, smoothFlow, flowBlend), smoothFlow);

    // 3. Procedural Hair-Lock Center Ridge Fresnel + 3D Crease Mask:
    //    Compares actual 3D bangs normal (meshN) vs smooth skull sphere (bakedN) with ZERO extra texture needed!
    //    Peaks along the shiny center crest of every 3D hair lock and tapers gently into real inter-lock grooves & side edges!
    float clumpCreaseMask = 1.0;
    float clumpCurvTilt = 0.0;
    float lockRidgeFresnel = 1.0;
    if (hasBaked > 0.5)
    {
        float clumpAlign = saturate(dot(meshN, bakedN));
        clumpCreaseMask = smoothstep(0.42, 0.88, clumpAlign);
        clumpCurvTilt = clamp(dot(meshN - bakedN, smoothFlow), -0.45, 0.45);
        float3 lockSide = clarSafeNormalize(cross(bakedN, smoothFlow), float3(1.0, 0.0, 0.0));
        lockRidgeFresnel = 1.0 - saturate(abs(dot(meshN, lockSide)) * 1.35);
    }

    // 4. View-Locked Crown Key Direction (default _ClarHairLightFollow = 0) vs Main Light Follow (0..1)
    //    In ForwardAdd, keeps the EXACT same view-locked crown halo shape (zero chaotic extra rings!)
    //    while picking up each local lamp's directional color so dark multi-light rooms keep a lustrous multi-colored halo!
    float3 viewLockedL = clarSafeNormalize(V + upAxisWS * 0.95, upAxisWS);
    float3 effL = viewLockedL;
    float3 lightCol = float3(0.0, 0.0, 0.0);

    #if defined(UNITY_PASS_FORWARDADD)
        float3 ptL = surf.L;
        float lampFace = smoothstep(-0.28, 0.52, dot(hairN, ptL));
        float3 rawAddL = surf.light;
        lightCol = rawAddL * (lampFace * max(_ClarAddLightSpecScale, 0.0) * 0.62);
        if (max(max(lightCol.r, lightCol.g), lightCol.b) <= 1e-4) return;
    #else
        float3 mainL = clarSafeNormalize(fd.L, viewLockedL);
        float lightFollow = saturate(_ClarHairLightFollow);
        lightCol = surf.capped;
        if (giActive > 0.001)
        {
            if (giDirectionality > 0.08 && lightFollow > 0.001)
            {
                float giWeight = saturate(giActive * giDirectionality * 0.32) * lightFollow;
                mainL = clarSafeNormalize(lerp(mainL, clarSafeNormalize(giDomDirWS, mainL), giWeight), mainL);
            }
            float3 giCol = lerp(giDomColor, lilGray(giDomColor).xxx, mono);
            lightCol = max(lightCol, giCol * (giActive * 0.45));
        }
        // Gently fold VRChat's 4 Non-Important Vertex Point Lights into crown halo color in dark rooms!
        float vlGain = lights.gain;
        if (lights.available > 0.5 && _ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5 && vlGain > 1e-4)
        {
            float3 vlSum = float3(0.0, 0.0, 0.0);
            [loop]
            for (int vk = 0; vk < 4; vk++)
            {
                float3 vc = lights.color[vk].rgb;
                vc = lerp(vc, lilGray(vc).xxx, mono);
                float va = lights.color[vk].w;
                float vf = smoothstep(-0.28, 0.52, dot(hairN, lights.ray[vk].xyz));
                vlSum += vc * (va * vf * vlGain * max(_ClarAddLightStrength, 0.0) * 0.52);
            }
            vlSum = clarBudgetAddition(lightCol, vlSum, clarBaseLightCeiling());
            lightCol += min(vlSum, float3(1.5, 1.5, 1.5));
        }
        effL = clarSafeNormalize(lerp(viewLockedL, mainL, lightFollow), viewLockedL);
    #endif

    float3 H = clarSafeNormalize(effL + V, hairN);

    // 5. Pattern Evaluation:
    //    Mode 0 (Default): Natural Feathered Strands (organic varied locks + 3D clump crease hugging!)
    //    Mode 1: Spherical Neat Zigzag (classic crisp M/W crown ribbon)
    //    Mode 2: UV Strand Zigzag
    //    Mode 3 (or legacy _ClarHairUseShiftTex = 1): Custom Shift Texture
    float rawShift = 0.0;
    float upperShift = 0.0;
    float strandLuster = 1.0;
    bool isNaturalMode = (_ClarHairZigzagMode < 0.5) && (_ClarHairUseShiftTex < 0.5);
    bool useShiftTex = (_ClarHairZigzagMode > 2.5) || (_ClarHairUseShiftTex > 0.5);

    if (useShiftTex)
    {
        float texSample = LIL_SAMPLE_2D_LOD(_ClarHairShiftTex, lil_sampler_linear_repeat, fd.uv0, 0).r;
        rawShift = (texSample - 0.5) * 2.0;
        upperShift = rawShift * 0.25;
    }
    else if (_ClarHairZigzagMode < 1.5)
    {
        float3 azimWS = (hasBaked > 0.5) ? bakedN : hairN;
        float3 localN = clarSafeNormalize(mul((float3x3)LIL_MATRIX_I_M, azimWS), float3(0.0, 0.0, 1.0));
        float azimuth = atan2(localN.x, localN.z);
        float ringU = frac(azimuth * 0.15915494309 + 0.5 + _ClarHairTangentRotate * (1.0 / 360.0));
        float poleAtten = smoothstep(0.96, 0.72, abs(localN.y));

        if (isNaturalMode)
        {
            float fiberSheen = 1.0;
            clarEvaluateSilkyCombedFibers(ringU, _ClarHairShiftScale, upperShift, rawShift, fiberSheen);
            rawShift *= poleAtten;
            upperShift *= poleAtten;
            // Couple with actual 3D hair lock curvature + procedural G-channel ridge Fresnel & painted dark-crevice respect!
            rawShift += clumpCurvTilt * 0.34;
            upperShift += clumpCurvTilt * 0.16;
            float lockMask = lerp(0.32, 1.06, lockRidgeFresnel * 0.55 + clumpCreaseMask * 0.45);
            strandLuster = fiberSheen * lockMask;
        }
        else
        {
            rawShift = clarEvaluateSphericalNeatZigzag(ringU, _ClarHairShiftScale) * poleAtten;
            upperShift = rawShift * 0.20;
        }
    }
    else
    {
        rawShift = clarEvaluateUVStrandZigzag(fd.uv0, _ClarHairTangentRotate, _ClarHairShiftScale);
        upperShift = rawShift * 0.25;
    }

    float shiftAmp = max(_ClarHairShiftAmp, 0.0);
    float shiftOffset = rawShift * (shiftAmp * (isNaturalMode ? 0.95 : 1.15));
    float upperShiftOffset = upperShift * (shiftAmp * (isNaturalMode ? 0.85 : 1.15));

    // 6. Dual-Layer Kajiya-Kay: R (Primary Combed Silk Angel Ring) & TRT (Secondary Hair-Tinted Translucent Sheen)
    float3 T1 = clarSafeNormalize(strandT + (_ClarHairSpec1Shift + shiftOffset) * hairN, strandT);
    float3 T2 = clarSafeNormalize(strandT + (_ClarHairSpec2Shift + shiftOffset * 0.55) * hairN, strandT);

    float w1 = clamp(_ClarHairSpec1Width, 0.02, 0.85);
    float w2 = clamp(_ClarHairSpec2Width, 0.04, 0.95);
    float exp1 = clamp(1.8 / (w1 * w1) - 1.0, 6.0, 360.0);
    float exp2 = clamp(1.8 / (w2 * w2) - 1.0, 3.0, 140.0);

    float rawSpec1 = clarKajiyaKayLobe(T1, H, exp1);
    float rawSpec2 = clarKajiyaKayLobe(T2, H, exp2);

    // Layered Fine-Fiber Pearl Core + Translucent Hair-Silk Halo (ZERO flat chalky rubber-band look!)
    float celSharp = saturate(_ClarHairCelSharpness);
    float celSoft = lerp(0.34, 0.035, celSharp);
    float spec1;
    if (isNaturalMode)
    {
        // Modulate lobe BEFORE edge shaping so fine combed silk fibers carve razor-delicate needle tips along the bottom border!
        float combedLobe = saturate(rawSpec1 * lerp(0.65, 1.25, saturate(strandLuster * 0.85)));
        float fiberCore = smoothstep(0.44 - celSoft, 0.44 + celSoft, combedLobe);
        float silkyVeil = pow(combedLobe, 1.25);
        spec1 = saturate(lerp(silkyVeil, fiberCore * 0.72 + silkyVeil * 0.36, celSharp) * lerp(0.45, 1.12, saturate(strandLuster)));
    }
    else
    {
        float celSpec1 = smoothstep(0.34 - celSoft, 0.34 + celSoft, rawSpec1);
        spec1 = lerp(rawSpec1, celSpec1, celSharp);
    }

    float celSpec2 = smoothstep(0.24 - celSoft * 1.6, 0.24 + celSoft * 1.6, rawSpec2);
    float spec2 = lerp(rawSpec2, celSpec2, celSharp * 0.45) * lerp(1.0, saturate(strandLuster), 0.40);

    // Stylized Upper Hard-Cut Mask:
    // Upper border follows smooth curved arc (upperShiftOffset), cleanly framing the fine combed silk strands below!
    float upperCut = saturate(_ClarHairUpperCut);
    if (upperCut > 0.001)
    {
        float3 cutT = clarSafeNormalize(strandT + (_ClarHairSpec1Shift + upperShiftOffset) * hairN, strandT);
        float cutDotTH = dot(cutT, H);
        float cutThreshold = -0.08 - _ClarHairUpperCutOffset;
        float cutSoft = lerp(0.24, 0.025, upperCut);
        float cutMask = smoothstep(cutThreshold - cutSoft, cutThreshold + cutSoft, cutDotTH);
        spec1 *= lerp(1.0, cutMask, upperCut);

        float cutMask2 = smoothstep(cutThreshold - cutSoft * 2.4, cutThreshold + cutSoft * 2.4, cutDotTH);
        spec2 *= lerp(1.0, cutMask2, upperCut * 0.40);
    }

    float nv = saturate(abs(dot(hairN, V)));
    float viewFade = isNaturalMode ? smoothstep(0.10, 0.50, nv) : smoothstep(0.02, 0.20, nv);
    float shadowGate = lerp(saturate(_ClarHairShadowClamp), 1.0, saturate(fd.shadowmix));

    // Hair-chroma translucent silk tinting: keeps luster vivid and jewel-like on silver, red, blonde & dark hair (never milky fog!)
    float hairLum = dot(fd.albedo, float3(0.2126, 0.7152, 0.0722));
    float3 hairChroma = max(lerp(float3(hairLum, hairLum, hairLum), fd.albedo, 1.0 + 0.45 * (1.0 - mono)), 0.0);
    float3 silkTint1 = lerp(float3(1.0, 1.0, 1.0), saturate(hairChroma + 0.45), isNaturalMode ? 0.38 : 0.22);
    float3 spec1Col = lerp(_ClarHairSpec1Color.rgb, lilGray(_ClarHairSpec1Color.rgb).xxx, mono);
    float3 spec2Col = lerp(_ClarHairSpec2Color.rgb, lilGray(_ClarHairSpec2Color.rgb).xxx, mono);
    float3 col1 = spec1Col * silkTint1 * (_ClarHairSpec1Strength * spec1);
    float3 col2 = spec2Col * max(hairChroma, 0.18) * (_ClarHairSpec2Strength * spec2 * 1.15);
    float3 totalSpec = (col1 + col2) * lightCol * (viewFade * shadowGate);

    // 7. Hair Crown Soft Up-Light (ForwardBase only)
    float3 upLightAdd = float3(0.0, 0.0, 0.0);
    #if !defined(UNITY_PASS_FORWARDADD)
        if (_ClarHairUpLight > 0.001)
        {
            float crownMask = pow(saturate(dot(hairN, upAxisWS) * 0.5 + 0.5), 1.8);
            upLightAdd = fd.albedo * lightCol * (crownMask * saturate(_ClarHairUpLight) * 0.24);
        }
    #endif

    float3 result = (totalSpec + upLightAdd) * unlitKeep;
    float alphaMask = clarGetTransparentAlphaMask(fd.col.a);
    if (clarIsFinite1(alphaMask) && alphaMask > 1e-4 && clarIsFinite3(result))
    {
        #if defined(UNITY_PASS_FORWARDADD)
            fd.col.rgb = max(fd.col.rgb + max(result, 0.0) * alphaMask, 0.0);
        #else
            float3 unpremulCol = max(fd.col.rgb / alphaMask, 0.0);
            float3 softAdded = max(result, 0.0);
            bool guardEnabled = clarIsBloomGuardEnabled();
            float hairCeil = guardEnabled ? max(clarGetBloomGuardCeiling() * 1.06, 0.94) : 1.35;
            float3 headroom = max(hairCeil - unpremulCol, guardEnabled ? 0.04 : 0.14);
            float3 outCol = (unpremulCol + softAdded * (headroom / (headroom + softAdded * 0.50))) * alphaMask;
            if (clarIsFinite3(outCol)) fd.col.rgb = outCol;
        #endif
    }
}

#else
void clarApplyHairKajiyaKay(inout lilFragData fd, ClarSurface surf, float4 bakedSphereData, float giActive, float3 giDomDirWS, float3 giDomColor, float giDirectionality, ClarVertexLightCache lights, float unlitKeep) {}
#endif

#endif // CLARNTOON_HAIR_SPECULAR_INCLUDED
