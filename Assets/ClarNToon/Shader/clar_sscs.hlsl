//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon High-Quality Stylized Screen-Space Contact Self-Shadows (clar_sscs.hlsl)
//   - Upgraded 10-step IGN-jittered raymarch in _CameraDepthTexture
//   - Camera-distance adaptive thickness & ray scaling (razor-clean close-up portraits + crisp full-body folds, zero thick black halos!)
//   - Tri-source ray guidance: Physical Main Light -> Live GI Dominant Bounce -> Strongest BRP Vertex Point Light in dark night rooms!
//   - Anti-mud saturation-purified anime contact tinting + gentle cheek protection
//------------------------------------------------------------------------------------------------------------------------------
#ifndef CLARNTOON_SSCS_INCLUDED
#define CLARNTOON_SSCS_INCLUDED

#if !defined(LIL_PASS_FORWARDADD) && !defined(LIL_OUTLINE)

#if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE)
// Trace a measured direction only. No camera-up guide, override vector or minimum-light fallback.
// Lower confidence near a handoff so competing lamps do not flip a full-strength contact.
void clarConsiderContactLight(float3 dir, float energy, inout float3 bestDir, inout float best, inout float nextBest)
{
    float lenSq = dot(dir, dir);
    if (!clarIsFinite1(energy) || energy <= 0.0 || !clarIsFinite1(lenSq) || lenSq <= 1e-6) return;
    nextBest = max(nextBest, min(best, energy));
    if (energy > best)
    {
        best = energy;
        bestDir = dir * rsqrt(max(lenSq, 1e-6));
    }
}

float clarStableSSCS(lilFragData fd, float giActive, float3 giDir, float giDirectionality, float3 giL0, ClarVertexLightCache lights)
{
    if (clarFiniteUnit(_ClarUseSSCS) < 0.5 || clarFiniteUnit(_ClarSSCSStrength) <= 0.001 ||
        !clarIsFinite3(fd.positionWS) || !clarIsFinite3(fd.N) || !clarIsFinite4(fd.positionCS) ||
        !clarIsFinite1(_ClarSSCSBias) || !clarIsFinite1(_ClarSSCSLength) || !clarIsFinite1(_ClarSSCSThickness)) return 1.0;
    float eyeZ = clarWorldToEyeDepth(fd.positionWS);
    float confidence = smoothstep(0.035, 0.16, eyeZ) * (1.0 - smoothstep(3.0, 7.0, eyeZ));
    #if LIL_RENDER == 2
        confidence *= smoothstep(0.55, 0.98, clarFiniteUnit(fd.col.a)) * 0.42;
    #endif
    if (confidence <= 0.001) return 1.0;
    float footprint = clarPixelFootprint(eyeZ);
    float centerZ;
    confidence *= clarReceiverConfidence(clarWorldToScreenUV(fd.positionWS), eyeZ, footprint, centerZ);
    if (confidence <= 0.001) return 1.0;

    float3 L = 0.0;
    float best = 0.0, runnerUp = 0.0;
    if (_WorldSpaceLightPos0.w < 0.5 && clarIsFinite3(_LightColor0.rgb))
        clarConsiderContactLight(_WorldSpaceLightPos0.xyz, dot(max(_LightColor0.rgb, 0.0), CLARNTOON_CAST_SHADOW_LUMA), L, best, runnerUp);
    if (giActive > 0.001 && giDirectionality > 0.08 && clarIsFinite3(giL0))
        clarConsiderContactLight(giDir, dot(max(giL0, 0.0), CLARNTOON_CAST_SHADOW_LUMA) *
            clarFiniteUnit(giActive) * clarFiniteUnit(giDirectionality), L, best, runnerUp);
    float vertexGain = lights.gain;
    // Even a bright key can be overtaken by a nearby lamp. Retain the
    // runner-up on either side of the handoff so confidence stays continuous.
    if (lights.available > 0.5 && vertexGain > 1e-4)
    {
        [loop]
        for (int k = 0; k < 4; ++k)
        {
            float y = dot(lights.color[k].rgb, CLARNTOON_CAST_SHADOW_LUMA);
            clarConsiderContactLight(lights.ray[k].xyz, y * lights.ray[k].w * vertexGain, L, best, runnerUp);
        }
    }
    if (best <= 0.001) return 1.0;
    confidence *= smoothstep(0.001, 0.055, best) * smoothstep(0.0, 0.35, (best - runnerUp) / max(best, 1e-4));
    float3 N = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 0.0, 0.0)), fd.facing);
    float nl = saturate(dot(N, L));
    float face = clarGetCastShadowFaceSoft();
    confidence *= smoothstep(0.04, 0.30 + 0.14 * face, nl);
    if (confidence <= 0.001) return 1.0;

    float rayLen = clamp(_ClarSSCSLength, 0.005, 0.25) * lerp(0.68, 1.0, smoothstep(0.20, 1.40, eyeZ));
    float bias = clamp(_ClarSSCSBias, 0.0005, 0.020) + footprint * (0.26 + (1.0 - nl) * 0.55);
    float thick = clamp(_ClarSSCSThickness, 0.002, 0.10) * lerp(0.50, 1.20, smoothstep(0.25, 2.60, eyeZ));
    thick = max(thick * (1.0 - 0.22 * face), bias + 0.001);
    // Project endpoints once. Interpolate homogeneous coordinates, then divide per sample (also valid in ortho).
    float3 start = fd.positionWS + N * bias;
    float3 endWS = start + L * rayLen;
    float4 a = ComputeScreenPos(lilTransformWStoCS(start));
    float4 b = ComputeScreenPos(lilTransformWStoCS(endWS));
    float z0 = -lilTransformWStoVS(start).z;
    float z1 = -lilTransformWStoVS(endWS).z;
    if (!clarIsFinite4(a) || !clarIsFinite4(b) || !clarIsFinite1(z0) || !clarIsFinite1(z1)) return 1.0;
    float jitter = clarInterleavedGradientNoise(floor(fd.positionCS.xy));
    float hit = 0.0, previous = 0.0;
    [loop]
    for (int i = 0; i < 10; ++i)
    {
        float u = ((float)i + 0.18 + 0.64 * frac(jitter + (float)i * 0.618034)) * 0.1;
        float t = u * (0.55 + 0.45 * u);
        float rayZ = lerp(z0, z1, t);
        float4 clipUV = lerp(a, b, t);
        if (rayZ <= max(_ProjectionParams.y, 0.001) || clipUV.w <= 1e-4) break;
        float2 uv = clipUV.xy / max(clipUV.w, 1e-4);
        float edge = clarEyeBorderFade(uv);
        if (edge <= 0.0) break;
        float sceneZ;
        float sampleHit = 0.0;
        if (clarTryEyeDepth(uv, sceneZ))
        {
            float delta = rayZ - sceneZ;
            float span = max((thick - bias) * (0.72 + t * 0.28), 0.001);
            float enter = smoothstep(bias, bias + 0.24 * span, delta);
            float leave = 1.0 - smoothstep(bias + 0.55 * span, bias + span, delta);
            sampleHit = enter * leave * edge * (1.0 - smoothstep(0.32, 1.0, t));
        }
        // Two adjacent hits outweigh a lone depth outlier (especially on the face).
        hit = max(hit, lerp(sampleHit, min(previous, sampleHit), 0.36 + 0.32 * face));
        previous = sampleHit;
    }
    float amount = hit * confidence * clarFiniteUnit(_ClarSSCSStrength);
    return clarIsFinite1(amount) ? 1.0 - saturate(amount) : 1.0;
}
#endif

float clarComputeSSCS(lilFragData fd, float3 trueOrigL, float giActive, float3 giDomDirWS, float giDirectionality, ClarVertexLightCache lights)
{
    if (_ClarUseSSCS < 0.5 || _ClarSSCSStrength <= 0.001 || !clarHasDepthTex())
    {
        return 1.0;
    }

    float3 physL = clarSafeNormalize(trueOrigL, clarSafeNormalize(fd.L, float3(0.0, 1.0, 0.0)));
    float mainLum = dot(max(fd.lightColor, 0.0), float3(0.2126, 0.7152, 0.0722));

    // 1. In dim indoor/multi-light rooms, guide ray using dominant live GI direction when available
    bool hasAltGuide = false;
    if (giActive > 0.05 && giDirectionality > 0.08)
    {
        float giGuide = saturate((0.50 - mainLum) * 2.0) * saturate(giActive * giDirectionality * 1.45);
        if (giGuide > 0.05)
        {
            physL = clarSafeNormalize(lerp(physL, clarSafeNormalize(giDomDirWS, physL), giGuide), physL);
            hasAltGuide = true;
        }
    }

    // 2. Fallback in night rooms with Non-Important Unity Vertex Lights: steer contact shadow toward strongest local lamp!
    #if defined(LIL_BRP)
        if (lights.available > 0.5 && !hasAltGuide && mainLum < 0.45)
        {
            float bestScore = 0.0;
            float3 bestDir = physL;
            [loop]
            for (int k = 0; k < 4; k++)
            {
                float s = lights.ray[k].w * dot(lights.color[k].rgb, float3(0.299, 0.587, 0.114));
                if (s > bestScore) { bestScore = s; bestDir = lights.ray[k].xyz; }
            }
            if (bestScore > 0.04)
            {
                float vlGuide = saturate((0.45 - mainLum) * 2.2) * smoothstep(0.04, 0.25, bestScore);
                physL = clarSafeNormalize(lerp(physL, bestDir, vlGuide), physL);
            }
        }
    #endif

    // Stylized camera-biased top-front self-shadow direction (grounds chin, collar, sleeves & ribbons cleanly)
    float3 upWS = clarSafeNormalize(mul((float3x3)LIL_MATRIX_M, float3(0.0, 1.0, 0.0)), float3(0.0, 1.0, 0.0));
    float3 V = clarSafeNormalize(fd.V, float3(0.0, 0.0, 1.0));
    float3 stylizedTopL = clarSafeNormalize(V * 0.42 + upWS * 0.90, upWS);
    float3 lightDir = clarSafeNormalize(lerp(physL, stylizedTopL, saturate(_ClarSSCSViewBias)), stylizedTopL);

    float3 faceN = clarGetFacingNormal(clarSafeNormalize(fd.N, float3(0.0, 1.0, 0.0)), fd.facing);
    float ndotl = dot(faceN, lightDir);
    if (ndotl <= 0.02)
    {
        return 1.0;
    }

    float fragEyeDepth = clarWorldToEyeDepth(fd.positionWS);
    float2 centerUV = clarWorldToScreenUV(fd.positionWS);
    if (!clarIsInsideStereoEyeUV(centerUV)) return 1.0;
    float centerEyeDepth = clarSampleEyeDepthUV(centerUV);
    if (!clarIsFinite1(centerEyeDepth) || abs(centerEyeDepth - fragEyeDepth) > max(0.10, fragEyeDepth * 0.07))
    {
        return 1.0;
    }

    // Distance-adaptive thickness & bias: prevents thick dark halos on close-ups while keeping full-body crevices sharp!
    float distAdapt = clamp(fragEyeDepth / 1.55, 0.45, 1.75);
    float effBias = _ClarSSCSBias * lerp(0.75, 1.35, saturate((fragEyeDepth - 0.5) / 2.5));
    float effThickness = _ClarSSCSThickness * distAdapt;
    float effRayLen = _ClarSSCSLength * lerp(0.85, 1.20, saturate((fragEyeDepth - 0.6) / 2.2));
    float3 startWS = fd.positionWS + faceN * effBias;

    const int STEPS = 10;
    float stepLen = effRayLen / (float)STEPS;
    float jitter = clarInterleavedGradientNoise(fd.positionCS.xy);
    float occlusion = 0.0;

    // Keep the legacy ten-step march at one copy of the explicit-LOD depth path.
    [loop]
    for (int i = 0; i < STEPS; i++)
    {
        float t = ((float)i + 0.25 + jitter * 0.75) * stepLen;
        float3 sampleWS = startWS + lightDir * t;
        float rayEyeDepth = clarWorldToEyeDepth(sampleWS);
        if (rayEyeDepth <= 0.02)
        {
            break;
        }
        float2 sampleUV = clarWorldToScreenUV(sampleWS);
        if (!clarIsInsideStereoEyeUV(sampleUV))
        {
            break;
        }

        float rawDepth = clarSampleRawDepthUV(sampleUV);
        if (!clarIsFinite1(rawDepth) || clarIsSkyDepth(rawDepth)) continue;

        float sceneEyeDepth = clarRawDepthToEye(rawDepth);
        float depthDiff = rayEyeDepth - sceneEyeDepth;

        if (depthDiff > effBias && depthDiff < effThickness)
        {
            float distFade = 1.0 - ((float)i / (float)STEPS) * 0.62;
            float nearRamp = smoothstep(effBias, effBias + effThickness * 0.22, depthDiff);
            float thickFade = 1.0 - saturate((depthDiff - effThickness * 0.58) / max(effThickness * 0.42, 1e-4));
            occlusion = max(occlusion, distFade * nearRamp * thickFade);
        }
    }

    float grazingFade = smoothstep(0.02, 0.24, ndotl);
    return 1.0 - saturate(occlusion * _ClarSSCSStrength * grazingFade);
}

// Explicit merge avoids FXC X4000 on a nested return from a dynamically selected march.
float clarResolveSSCS(lilFragData fd, float3 trueOrigL, float giActive, float3 giDomDirWS, float giDirectionality, ClarVertexLightCache lights, float3 giL0)
{
    float factor = 1.0;
    #if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE)
        UNITY_BRANCH
        if (clarFiniteUnit(_ClarSSCSStable) > 0.5)
            factor = clarStableSSCS(fd, giActive, giDomDirWS, giDirectionality, giL0, lights);
        else
    #endif
        factor = clarComputeSSCS(fd, trueOrigL, giActive, giDomDirWS, giDirectionality, lights);
    return factor;
}

void clarApplySSCSPostShadow(inout lilFragData fd, float clarSSCSFactor, float unlitKeep)
{
    if (_ClarUseSSCS < 0.5 || clarSSCSFactor >= 0.999 || unlitKeep <= 0.001)
    {
        return;
    }

    float shadMaskW = clarShadowMask;
    if (shadMaskW <= 0.001)
    {
        return;
    }

    float mono = saturate(_MonochromeLighting);
    float contactAmt = saturate(1.0 - clarSSCSFactor) * (1.0 - saturate(_ClarCastShadowFaceSoft) * 0.48) * shadMaskW * unlitKeep;
    float3 baseTint = clarIsFinite3(_ClarSSCSColor.rgb) ? clamp(_ClarSSCSColor.rgb, 0.05, 1.0) : float3(0.48, 0.46, 0.68);
    baseTint = lerp(baseTint, lilGray(baseTint).xxx, mono);
    #if defined(LIL_BRP) && defined(UNITY_PASS_FORWARDBASE)
        if (clarFiniteUnit(_ClarSSCSStable) > 0.5)
        {
            // Pure attenuation. Limit the entire discontinuity when depth disappears in another view.
            float face = clarGetCastShadowFaceSoft();
            float amount = min(clarFiniteUnit(contactAmt), lerp(0.42, 0.16, face));
            float3 tint = lerp(baseTint, lilGray(baseTint).xxx, 0.55 * face);
            float3 result = fd.col.rgb * lerp(float3(1.0, 1.0, 1.0), saturate(tint),
                amount * lerp(0.30, 1.0, clarFiniteUnit(fd.shadowmix)));
            if (clarIsFinite3(result)) fd.col.rgb = result;
            return;
        }
    #endif
    float3 effTint = pow(abs(baseTint), lerp(1.0, 1.48, saturate(_ClarSSCSStrength * 0.85)));
    float mixAmt = saturate(contactAmt * lerp(0.54, 1.0, saturate(fd.shadowmix)));

    // Gentle saturation purification inside micro contact crevices so jaw/collar/folds never turn muddy grey
    float3 curCol = fd.col.rgb;
    float luma = dot(curCol, float3(0.2126, 0.7152, 0.0722));
    float3 pureCol = max(lerp(float3(luma, luma, luma), curCol, 1.0 + 0.24 * (1.0 - mono)), 0.0);
    curCol = lerp(curCol, pureCol, mixAmt * 0.55);

    float3 outCol = lerp(curCol, curCol * effTint, mixAmt);
    if (clarIsFinite3(outCol))
    {
        fd.col.rgb = max(outCol, 0.0);
    }
}

#endif

#endif // CLARNTOON_SSCS_INCLUDED
