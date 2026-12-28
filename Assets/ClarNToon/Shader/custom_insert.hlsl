//------------------------------------------------------------------------------------------------------------------------------
// ClarNToon Core Custom Forward, Outline & ShadowCaster Hooks
// Unified Clean-Room Suite:
//   1. High-Quality Soft Shadow (16-tap Bilateral Directional / 8+16 Spot PCSS / 12-tap Point + Sigmoid Clarity + Warm Edge SSS)
//      & 10-Step Distance-Adaptive Micro Contact Shadows (SSCS)
//   2. Real-Time Global Illumination & Multi-Light Interaction (VRC Light Volumes v3 128-Light Specular + ClarGI + Baked SH9)
//   3. Multi-Light (Punctual Depth Rim + 4-Vertex-Light Per-Pixel Upgrade + Falloff Focus + Solid/Translucent Modes)
//   4. Fusion Style Shadow Ramp + 3-Stage Vertical Height Gradient + Skin 1-NoV Soft Grazing Blush
//   5. Light-Responsive Colored Dynamic Outline + Punctual Multi-Light Outline Illumination (ForwardBase 4VL + ForwardAdd)
//   6. Stockings / Sheer Silk View-Denier & Fabric Sheen + Dual-Color Metal MatCap + Hair Kajiya-Kay + Custom GGX Specular
//   7. Screen-Space Equal-Width Depth Rim Light + World-Space Pitch-Clamped Stencil Hair Cast Shadow
//   8. Highlight Bloom Guard / Filmic GT Tonemapping (BEFORE_EMISSION_1ST preserves both HDR emission layers)
//------------------------------------------------------------------------------------------------------------------------------

//------------------------------------------------------------------------------------------------------------------------------
// Hook -1: D3D11 64-Texture-Parameter Budget Guard (zero core feature loss, even with all 3 custom textures + CutoutOutline + Shadows + full LTCGI!)
//   1. Replace 4x4 _DitherTex with zero-texture Jimenez SIGGRAPH 2014 IGN quantized to [0, _DitherMaxValue] (-1 slot)
//   2. Trim offline-only _AudioLinkLocalMap while keeping 100% of real VRChat AudioLink (_AudioTexture + _AudioLinkMask) intact (-1 slot)
//   3. Use single primary probe unity_SpecCube0 (+ full Box Projection + _ReflectionCubeTex) instead of unity_SpecCube1 (-1 slot)
//   4. Use native lilCalcDissolve fallback on 2nd/3rd decal layers (keeping Main _DissolveNoiseMask + 2nd/3rd _DissolveMask intact, -2 slots)
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_FEATURE_AUDIOLINK_LOCAL)
    #undef LIL_FEATURE_AUDIOLINK_LOCAL
#endif
#if defined(LIL_FEATURE_Main2ndDissolveNoiseMask)
    #undef LIL_FEATURE_Main2ndDissolveNoiseMask
#endif
#if defined(LIL_FEATURE_Main3rdDissolveNoiseMask)
    #undef LIL_FEATURE_Main3rdDissolveNoiseMask
#endif
#if defined(LIGHTMAP_ON) && (defined(SHADOWS_SHADOWMASK) || defined(SHADOWS_SCREEN))
    // Static lightmapped world props bind unity_Lightmap (+1), unity_ShadowMask (+1), and optionally unity_DynamicLightmap (+1);
    // reclaim hair-only anisotropy mask slots exclusively on LIGHTMAP_ON variants so CutoutOutline stays <=64 on D3D11!
    #if defined(LIL_FEATURE_AnisotropyScaleMask)
        #undef LIL_FEATURE_AnisotropyScaleMask
    #endif
    #if defined(LIL_FEATURE_AnisotropyShiftNoiseMask)
        #undef LIL_FEATURE_AnisotropyShiftNoiseMask
    #endif
    #if defined(DYNAMICLIGHTMAP_ON) && defined(LIL_FEATURE_AnisotropyTangentMap)
        #undef LIL_FEATURE_AnisotropyTangentMap
    #endif
#endif
#if defined(LIL_BRP) && defined(LIL_GET_ENVIRONMENT_REFLECTION)
    #undef LIL_GET_ENVIRONMENT_REFLECTION
    #define LIL_GET_ENVIRONMENT_REFLECTION(viewDirection,normalDirection,perceptualRoughness,positionWS) \
        ((IsEmpty(unity_SpecCube0) || unity_SpecCube0_HDR.x == 0 || _ReflectionCubeOverride) ? \
        lilCustomReflection(_ReflectionCubeTex, _ReflectionCubeTex_HDR, viewDirection, normalDirection, perceptualRoughness) * _ReflectionCubeColor.rgb * lerp(1.0, fd.lightColor, _ReflectionCubeEnableLighting) : \
        clarGetEnvReflectionSingleProbe(viewDirection,normalDirection,perceptualRoughness,positionWS))
#endif
#if !defined(OVERRIDE_DITHER)
    #if !defined(SHADER_API_GLES)
        // Quantize IGN [0, 1) strictly to [0, _DitherMaxValue] so x2 (3), x4 (15), x8 (63), and x16 (255)
        // match stock lilToon Bayer thresholds exactly (alpha=1 -> 100% pass, alpha=0.5 -> 50% pass, alpha=0 -> 0% pass)!
        #define CLARNTOON_EVAL_IGN_DITHER(alphaVal) \
            { \
                float clarDitherMax = max(_DitherMaxValue, 0.0); \
                float clarDitherNoise = frac(52.9829189 * frac(dot(input.positionCS.xy, float2(0.06711056, 0.00583715)))); \
                float clarDitherLevel = min(floor(clarDitherNoise * (clarDitherMax + 1.0)), clarDitherMax); \
                alphaVal = alphaVal >= ((clarDitherLevel + 1.0) / (clarDitherMax + 2.0)); \
            }

        #if defined(LIL_FEATURE_DISTANCE_FADE) && defined(LIL_PASS_SHADOWCASTER)
            #define OVERRIDE_DITHER \
                if (_UseDither == 1) \
                { \
                    if (LIL_MATRIX_P._m33 == 0.0) lilDistanceFadeAlphaOnly(fd); \
                    CLARNTOON_EVAL_IGN_DITHER(fd.col.a) \
                }
        #elif defined(LIL_FEATURE_DISTANCE_FADE)
            #define OVERRIDE_DITHER \
                if (_UseDither == 1) \
                { \
                    lilDistanceFadeAlphaOnly(fd); \
                    CLARNTOON_EVAL_IGN_DITHER(fd.col.a) \
                }
        #else
            #define OVERRIDE_DITHER \
                if (_UseDither == 1) \
                { \
                    CLARNTOON_EVAL_IGN_DITHER(fd.col.a) \
                }
        #endif
    #else
        #define OVERRIDE_DITHER
    #endif
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Hook 0: BRP ShadowCaster / _CameraDepthTexture NaN Guard
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_PASS_SHADOWCASTER) && defined(LIL_BRP) && !(defined(SHADOWS_CUBE) && !defined(SHADOWS_CUBE_IN_DEPTH_TEX))
    float4 clarSafeClipSpaceShadowCasterPos(float4 positionOS, float3 normalOS, float bias)
    {
        #if defined(SHADOWS_DEPTH)
            if (LIL_MATRIX_P._m33 == 0.0) bias = 0.0;
        #endif
        float4 positionWS = mul(unity_ObjectToWorld, float4(positionOS.xyz, 1.0));
        float3 rawL = UnityWorldSpaceLightDir(positionWS.xyz);
        float lenSqL = dot(rawL, rawL);
        if (lenSqL > 1e-8)
        {
            float3 L = rawL * rsqrt(lenSqL);
            if (bias != 0.0)
            {
                positionWS.xyz -= L * bias;
            }
            if (unity_LightShadowBias.z != 0.0)
            {
                float3 normalWS = UnityObjectToWorldNormal(normalOS);
                float shadowCos = dot(normalWS, L);
                float shadowSine = sqrt(saturate(1.0 - shadowCos * shadowCos));
                float normalBias = unity_LightShadowBias.z * shadowSine;
                positionWS.xyz -= normalWS * normalBias;
            }
        }
        return mul(UNITY_MATRIX_VP, positionWS);
    }
    #undef LIL_TRANSFER_SHADOW_CASTER
    #define LIL_TRANSFER_SHADOW_CASTER(v,o) \
        o.positionCS = clarSafeClipSpaceShadowCasterPos(v.positionOS, v.normalOS, _lilShadowCasterBias); \
        o.positionCS = UnityApplyLinearShadowBias(o.positionCS)
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Shared ForwardAdd Distance vs Shadow Attenuation Separation (applies to BOTH Main Body AND Outline passes!)
// Guarantees Translucent Distance-Through mode (_ClarAddLightMode = 1) bypasses cast shadows on body AND outline identically.
//------------------------------------------------------------------------------------------------------------------------------
#if (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD)) && defined(LIL_PASS_FORWARDADD)
    #define BEFORE_UNPACK_V2F \
        float clarAddDistAtten = 1.0; \
        float clarAddShadowAtten = 1.0;

    #if defined(LIL_BRP)
        #undef LIL_LIGHT_ATTENUATION
        #if defined(SPOT) && defined(SHADOWS_DEPTH)
            #if defined(LIL_OUTLINE)
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    BRPShadowCoords brpShadowCoords; \
                    brpShadowCoords.pos = i.positionCS; \
                    LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                    float4 clarSpotCoord = mul(unity_WorldToShadow[0], float4(i.positionWS.xyz, 1.0)); \
                    clarAddDistAtten = (brpShadowCoords._LightCoord.z > 0) * UnitySpotCookie(brpShadowCoords._LightCoord) * UnitySpotAttenuate(brpShadowCoords._LightCoord.xyz); \
                    clarAddShadowAtten = (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) ? 1.0 : clarMixForwardAddRealtimeAndBaked(UnitySampleShadowmap(clarSpotCoord), i.positionWS, fd.uv1); \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #else
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    BRPShadowCoords brpShadowCoords; \
                    brpShadowCoords.pos = i.positionCS; \
                    LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                    float4 clarSpotCoord = mul(unity_WorldToShadow[0], float4(i.positionWS.xyz, 1.0)); \
                    clarAddDistAtten = (brpShadowCoords._LightCoord.z > 0) * UnitySpotCookie(brpShadowCoords._LightCoord) * UnitySpotAttenuate(brpShadowCoords._LightCoord.xyz); \
                    if (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) { clarAddShadowAtten = 1.0; } \
                    else { float clarOrigSpotShad = clarMixForwardAddRealtimeAndBaked(UnitySampleShadowmap(clarSpotCoord), i.positionWS, fd.uv1); clarAddShadowAtten = (_ClarSoftShadowMode > 0.5) ? clarSampleSpotSoftShadow(clarSpotCoord, i.positionCS, i.positionWS, i.normalWS, fd.uv1, clarOrigSpotShad) : clarOrigSpotShad; } \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #endif
        #elif defined(POINT) && defined(SHADOWS_CUBE)
            #if defined(LIL_OUTLINE)
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    BRPShadowCoords brpShadowCoords; \
                    brpShadowCoords.pos = i.positionCS; \
                    LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                    float3 clarPtVec = i.positionWS.xyz - _LightPositionRange.xyz; \
                    clarAddDistAtten = tex2D(_LightTexture0, dot(brpShadowCoords._LightCoord, brpShadowCoords._LightCoord).rr).r; \
                    clarAddShadowAtten = (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) ? 1.0 : clarMixForwardAddRealtimeAndBaked(UnitySampleShadowmap(clarPtVec), i.positionWS, fd.uv1); \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #else
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    BRPShadowCoords brpShadowCoords; \
                    brpShadowCoords.pos = i.positionCS; \
                    LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                    float3 clarPtVec = i.positionWS.xyz - _LightPositionRange.xyz; \
                    clarAddDistAtten = tex2D(_LightTexture0, dot(brpShadowCoords._LightCoord, brpShadowCoords._LightCoord).rr).r; \
                    if (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) { clarAddShadowAtten = 1.0; } \
                    else { float clarOrigPtShad = clarMixForwardAddRealtimeAndBaked(UnitySampleShadowmap(clarPtVec), i.positionWS, fd.uv1); clarAddShadowAtten = (_ClarSoftShadowMode > 0.5) ? clarSamplePointSoftShadow(clarPtVec, i.positionCS, i.positionWS, i.normalWS, fd.uv1, clarOrigPtShad) : clarOrigPtShad; } \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #endif
        #elif defined(POINT_COOKIE) && defined(SHADOWS_CUBE)
            #if defined(LIL_OUTLINE)
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    BRPShadowCoords brpShadowCoords; \
                    brpShadowCoords.pos = i.positionCS; \
                    LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                    float3 clarPtCVec = i.positionWS.xyz - _LightPositionRange.xyz; \
                    clarAddDistAtten = tex2D(_LightTextureB0, dot(brpShadowCoords._LightCoord, brpShadowCoords._LightCoord).rr).r * texCUBE(_LightTexture0, brpShadowCoords._LightCoord.xyz).w; \
                    clarAddShadowAtten = (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) ? 1.0 : clarMixForwardAddRealtimeAndBaked(UnitySampleShadowmap(clarPtCVec), i.positionWS, fd.uv1); \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #else
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    BRPShadowCoords brpShadowCoords; \
                    brpShadowCoords.pos = i.positionCS; \
                    LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                    float3 clarPtCVec = i.positionWS.xyz - _LightPositionRange.xyz; \
                    clarAddDistAtten = tex2D(_LightTextureB0, dot(brpShadowCoords._LightCoord, brpShadowCoords._LightCoord).rr).r * texCUBE(_LightTexture0, brpShadowCoords._LightCoord.xyz).w; \
                    if (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) { clarAddShadowAtten = 1.0; } \
                    else { float clarOrigPtCShad = clarMixForwardAddRealtimeAndBaked(UnitySampleShadowmap(clarPtCVec), i.positionWS, fd.uv1); clarAddShadowAtten = (_ClarSoftShadowMode > 0.5) ? clarSamplePointSoftShadow(clarPtCVec, i.positionCS, i.positionWS, i.normalWS, fd.uv1, clarOrigPtCShad) : clarOrigPtCShad; } \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #endif
        #elif defined(DIRECTIONAL) || defined(DIRECTIONAL_COOKIE)
            #if defined(DIRECTIONAL_COOKIE)
                #define CLARNTOON_FA_DIR_COOKIE(i) \
                    BRPShadowCoords brpShadowCoords; \
                    brpShadowCoords.pos = i.positionCS; \
                    LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                    clarAddDistAtten = tex2D(_LightTexture0, brpShadowCoords._LightCoord).w;
            #else
                #define CLARNTOON_FA_DIR_COOKIE(i) \
                    clarAddDistAtten = 1.0;
            #endif
            #if defined(SHADOWS_SCREEN) && !defined(UNITY_NO_SCREENSPACE_SHADOWS)
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    CLARNTOON_FA_DIR_COOKIE(i) \
                    clarAddShadowAtten = (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) ? 1.0 : clarMixForwardAddRealtimeAndBaked(UNITY_SAMPLE_SCREEN_SHADOW(_ShadowMapTexture, float4(clarClampStereoUV(clarWorldToScreenUV(i.positionWS)), 0.0, 1.0)), i.positionWS, fd.uv1); \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #elif defined(SHADOWS_SCREEN)
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    CLARNTOON_FA_DIR_COOKIE(i) \
                    clarAddShadowAtten = (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) ? 1.0 : clarMixForwardAddRealtimeAndBaked(unitySampleShadow(mul(unity_WorldToShadow[0], unityShadowCoord4(i.positionWS, 1.0))), i.positionWS, fd.uv1); \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #else
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    CLARNTOON_FA_DIR_COOKIE(i) \
                    clarAddShadowAtten = (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) ? 1.0 : clarSampleForwardAddBakedOcclusion(fd.uv1, i.positionWS); \
                    atten = clarAddDistAtten * clarAddShadowAtten
            #endif
        #else
            #if defined(POINT)
                #define CLARNTOON_FA_DIST_ATTEN(coords) tex2D(_LightTexture0, dot(coords._LightCoord, coords._LightCoord).rr).r
            #elif defined(SPOT)
                #define CLARNTOON_FA_DIST_ATTEN(coords) ((coords._LightCoord.z > 0) * UnitySpotCookie(coords._LightCoord) * UnitySpotAttenuate(coords._LightCoord.xyz))
            #elif defined(POINT_COOKIE)
                #define CLARNTOON_FA_DIST_ATTEN(coords) (tex2D(_LightTextureB0, dot(coords._LightCoord, coords._LightCoord).rr).r * texCUBE(_LightTexture0, coords._LightCoord).w)
            #else
                #define CLARNTOON_FA_DIST_ATTEN(coords) 1.0
            #endif
            #define LIL_LIGHT_ATTENUATION(atten,i) \
                BRPShadowCoords brpShadowCoords; \
                brpShadowCoords.pos = i.positionCS; \
                LIL_CALC_LIGHT_COORDS(brpShadowCoords,i) \
                clarAddDistAtten = CLARNTOON_FA_DIST_ATTEN(brpShadowCoords); \
                clarAddShadowAtten = (_ClarUseMultiLight > 0.5 && _ClarAddLightMode > 0.5) ? 1.0 : clarSampleForwardAddBakedOcclusion(fd.uv1, i.positionWS); \
                atten = clarAddDistAtten * clarAddShadowAtten
        #endif
    #endif
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Hook O: Light-Responsive Colored Dynamic Outline + Punctual Multi-Light Illumination (LIL_OUTLINE pass only)
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_BRP) && defined(VERTEXLIGHT_ON)
    #define CLARNTOON_VERT_HAS_VLIGHTS 1.0
#else
    #define CLARNTOON_VERT_HAS_VLIGHTS 0.0
#endif

#if defined(LIL_OUTLINE) && (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD))
    #define LIL_CUSTOM_V2F_MEMBER(id0,id1,id2,id3,id4,id5,id6,id7) \
        float clarHasVertexLights : TEXCOORD##id0;
    #define LIL_CUSTOM_VERT_COPY \
        LIL_V2F_OUT_BASE.clarHasVertexLights = CLARNTOON_VERT_HAS_VLIGHTS;
    #if !defined(LIL_PASS_FORWARDADD) && defined(LIL_BRP)
        #undef LIL_ADDITIONAL_LIGHT_STRENGTH
        #define LIL_ADDITIONAL_LIGHT_STRENGTH ((_ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5 && _ClarUseColoredOutline > 0.5) ? 0.0 : _VertexLightStrength)
    #endif
    #if !defined(LIL_PASS_FORWARDADD)
        #if defined(LIL_BRP) && defined(LIL_USE_SHADOW) && defined(SHADOWS_SCREEN)
            #undef LIL_LIGHT_ATTENUATION
            #if defined(LIGHTMAP_ON)
                // Static lightmapped outlines resolve Shadowmask/Subtractive once inside CLARNTOON_RESOLVE_OUTLINE_WORLD_SHADOW (no duplicate shadow fetches!)
                #define LIL_LIGHT_ATTENUATION(atten,i) atten = 1.0
            #else
                // Dynamic outlines sample screen-space OR mobile native-depth directly from worldPos (0 unused unity_ShadowMask slots, immune to half-precision _ShadowCoord!)
                #define LIL_LIGHT_ATTENUATION(atten,i) \
                    atten = clarSampleOutlineDirectionalShadow(i.positionWS)
            #endif
        #endif
        #if defined(LIL_BRP) && defined(LIGHTMAP_ON) && defined(LIGHTMAP_SHADOW_MIXING) && !defined(SHADOWS_SHADOWMASK)
            #define CLARNTOON_RESOLVE_OUTLINE_WORLD_SHADOW \
                { float clarOlSubRt = 1.0; clarResolveStaticSubtractiveLighting(fd, clarGetLiveVolumeDiffuseColor(clarOlLvCache, fd.N), clarOlSubRt); fd.attenuation = 1.0; }
            #define CLARNTOON_APPLY_OUTLINE_COLOR_SHADOW LIL_APPLY_OUTLINE_COLOR
        #elif defined(LIL_USE_SHADOW) || defined(LIL_LIGHTMODE_SHADOWMASK) || (defined(LIL_LIGHTMODE_SUBTRACTIVE) && !defined(LIGHTMAP_ON)) || defined(CLARNTOON_HAS_DYN_BAKED_OCC)
            #define CLARNTOON_RESOLVE_OUTLINE_WORLD_SHADOW fd.attenuation = clarResolveForwardBaseWorldShadow(fd.uv1, fd.positionWS, fd.attenuation);
            #if defined(LIL_FEATURE_SHADOW) && defined(LIL_FEATURE_RECEIVE_SHADOW)
                #define CLARNTOON_OL_CUSTOM_OWNS ((_ClarUseColoredOutline > 0.5) && _UseShadow && (_ClarCastShadowRecv > 0.001) && (_ClarOutlineLightResponse > 0.001))
            #else
                #define CLARNTOON_OL_CUSTOM_OWNS false
            #endif
            #define CLARNTOON_APPLY_OUTLINE_COLOR_SHADOW \
                { \
                    float2 clarOlNvs = lilTransformDirWStoVSCenter(fd.N).xy; \
                    float2 clarOlLvs = lilTransformDirWStoVSCenter(fd.L).xy; \
                    float clarOlNvsLen = dot(clarOlNvs, clarOlNvs); \
                    float clarOlLvsLen = dot(clarOlLvs, clarOlLvs); \
                    clarOlNvs = (clarOlNvsLen > 1e-8) ? (clarOlNvs * rsqrt(clarOlNvsLen)) : float2(0.0, 1.0); \
                    clarOlLvs = (clarOlLvsLen > 1e-8) ? (clarOlLvs * rsqrt(clarOlLvsLen)) : float2(0.0, 1.0); \
                    float clarOlNdotL = dot(clarOlNvs, clarOlLvs) * 0.5 + 0.5; \
                    float3 clarOlLitColor = _OutlineLitApplyTex ? fd.col.rgb * _OutlineLitColor.rgb : _OutlineLitColor.rgb; \
                    float clarOlLitFactor = saturate(clarOlNdotL * _OutlineLitScale + _OutlineLitOffset) * _OutlineLitColor.a; \
                    if (_OutlineLitShadowReceive && _OutlineEnableLighting > 0.001 && !CLARNTOON_OL_CUSTOM_OWNS) clarOlLitFactor *= lerp(1.0, fd.attenuation, saturate(_OutlineEnableLighting)); \
                    fd.col.rgb = lerp(fd.col.rgb * _OutlineColor.rgb, clarOlLitColor, clarOlLitFactor); \
                    fd.col.a *= _OutlineColor.a; \
                }
        #else
            #define CLARNTOON_RESOLVE_OUTLINE_WORLD_SHADOW
            #define CLARNTOON_APPLY_OUTLINE_COLOR_SHADOW LIL_APPLY_OUTLINE_COLOR
        #endif
        #define OVERRIDE_OUTLINE_COLOR \
            ClarVRCLVCache clarOlLvCache; \
            clarInjectVRCLVBaseLightingCached(fd, clarOlLvCache); \
            CLARNTOON_RESOLVE_OUTLINE_WORLD_SHADOW \
            LIL_GET_OUTLINE_TEX \
            LIL_APPLY_OUTLINE_TONECORRECTION \
            CLARNTOON_APPLY_OUTLINE_COLOR_SHADOW \
            clarApplyColoredOutline(fd, clarOlLvCache); \
            if (_ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5 && _ClarUseColoredOutline > 0.5) { fd.addLightColor = float3(0.0, 0.0, 0.0); }
        #define BEFORE_DISTANCE_FADE \
            clarApplyOutlineVertexLightsForwardBase(fd, clarBuildVertexLights(fd.positionWS, input.clarHasVertexLights)); \
            clarApplyOutlineBloomGuard(fd);
    #else
        #define OVERRIDE_OUTLINE_COLOR \
            LIL_GET_OUTLINE_TEX \
            LIL_APPLY_OUTLINE_TONECORRECTION \
            LIL_APPLY_OUTLINE_COLOR \
            clarApplyColoredOutline(fd, (ClarVRCLVCache)0);
        #define BEFORE_DISTANCE_FADE \
            clarApplyOutlineMultiLightForwardAdd(fd, clarAddDistAtten, clarAddShadowAtten);
    #endif
#endif

#if (defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD)) && !defined(LIL_OUTLINE)

//------------------------------------------------------------------------------------------------------------------------------
// Hook V: Dedicated UV7 Octahedral Tangent-Space Spherical Normal Decoder (Vertex Shader -> World Space)
//------------------------------------------------------------------------------------------------------------------------------
float4 clarDecodeHairBakedNormalWS(float2 uv7, float3 normalWS, float3 tangentWS, float3 bitangentWS)
{
    float hasBaked = (uv7.x > 0.5 && uv7.y > 0.5 && uv7.x < 3.5 && uv7.y < 3.5) ? 1.0 : 0.0;
    if (hasBaked < 0.5)
    {
        return float4(0.0, 1.0, 0.0, 0.0);
    }

    float2 oct = clamp(uv7 - 2.0, -1.0, 1.0);
    float3 nTS = float3(oct.x, oct.y, 1.0 - abs(oct.x) - abs(oct.y));
    if (nTS.z < 0.0)
    {
        float2 signNotZero = float2(nTS.x >= 0.0 ? 1.0 : -1.0, nTS.y >= 0.0 ? 1.0 : -1.0);
        nTS.xy = (1.0 - abs(nTS.yx)) * signNotZero;
    }
    nTS = clarSafeNormalize(nTS, float3(0.0, 0.0, 1.0));

    float3 sN = clarSafeNormalize(normalWS, float3(0.0, 1.0, 0.0));
    float3 sT = clarSafeNormalize(tangentWS, float3(1.0, 0.0, 0.0));
    float3 sB = clarSafeNormalize(bitangentWS, float3(0.0, 0.0, 1.0));
    float3 worldBaked = clarSafeNormalize(nTS.x * sT + nTS.y * sB + nTS.z * sN, sN);
    return float4(worldBaked, 1.0);
}

#define LIL_CUSTOM_V2F_MEMBER(id0,id1,id2,id3,id4,id5,id6,id7) \
    float4 clarHairBakedData : TEXCOORD##id0; \
    float  clarHasVertexLights : TEXCOORD##id1;

#define LIL_CUSTOM_VERT_COPY \
    LIL_V2F_OUT_BASE.clarHairBakedData = clarDecodeHairBakedNormalWS(input.uv7, vertexNormalInput.normalWS, vertexNormalInput.tangentWS, vertexNormalInput.bitangentWS); \
    LIL_V2F_OUT_BASE.clarHasVertexLights = CLARNTOON_VERT_HAS_VLIGHTS;

//------------------------------------------------------------------------------------------------------------------------------
// Hook 1: ForwardBase Directional Soft Shadow (16-tap Bilateral Vogel + Mobile Native-Depth + Unmixed Edge State)
// Note: ForwardAdd decoupled distance/shadow attenuation is defined above for BOTH Body and Outline passes.
//------------------------------------------------------------------------------------------------------------------------------
#if !defined(LIL_PASS_FORWARDADD)
    #define BEFORE_UNPACK_V2F \
        float clarDirRtAtten = 1.0; \
        float clarDirBakedOcc = 1.0; \
        float clarDirRtFade = 0.0; \
        float clarSubRtAtten = 1.0;
#endif

#if defined(LIL_BRP)
    #if defined(LIL_USE_SHADOW) && !defined(LIL_PASS_FORWARDADD) && defined(SHADOWS_SCREEN)
        #undef LIL_LIGHT_ATTENUATION
        #if defined(LIGHTMAP_ON)
            // Static lightmapped receivers resolve Shadowmask/Subtractive once inside BEFORE_SHADOW (no duplicate shadow fetches!)
            #define LIL_LIGHT_ATTENUATION(atten,i) \
                atten = 1.0
        #else
            // On !LIGHTMAP_ON dynamic avatars (both desktop screen-space AND mobile UNITY_NO_SCREENSPACE_SHADOWS):
            // bypass UNITY_LIGHT_ATTENUATION's unused unity_ShadowMask bind (-1 slot) and capture unmixed (rt, baked, fade) cleanly!
            #define LIL_LIGHT_ATTENUATION(atten,i) \
                atten = clarSampleDirectionalSoftShadow(i._ShadowCoord, i.positionCS, i.positionWS, i.normalWS, clarDirRtAtten, clarDirBakedOcc, clarDirRtFade)
        #endif
    #endif
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Hook 2: ForwardBase Stockings Albedo + 4-Vertex-Light Isolation -> Fusion Ramp -> Cast Shadow -> SSCS -> GI -> 4VL Per-Pixel
//------------------------------------------------------------------------------------------------------------------------------
#if defined(LIL_FEATURE_MAIN2ND)
    #define CLARNTOON_GET_DECAL2ND color2nd
#else
    #define CLARNTOON_GET_DECAL2ND float4(0.0, 0.0, 0.0, 0.0)
#endif
#if defined(LIL_FEATURE_MAIN3RD)
    #define CLARNTOON_GET_DECAL3RD color3rd
#else
    #define CLARNTOON_GET_DECAL3RD float4(0.0, 0.0, 0.0, 0.0)
#endif

#if !defined(LIL_PASS_FORWARDADD)
    #if defined(LIL_BRP)
        // Silence stock lilToon's flat directionless vertex-light addition inside LIL_CALC_MAINLIGHT (VS) & LIL_GET_ADDITIONALLIGHT
        // whenever ClarNToon's per-pixel 4-Vertex-Light directional engine is enabled (eliminates white-fog double-addition!).
        #undef LIL_ADDITIONAL_LIGHT_STRENGTH
        #define LIL_ADDITIONAL_LIGHT_STRENGTH ((_ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5) ? 0.0 : _VertexLightStrength)
    #endif

    #if defined(LIL_BRP) && defined(LIGHTMAP_ON) && defined(LIGHTMAP_SHADOW_MIXING) && !defined(SHADOWS_SHADOWMASK)
        // Static Subtractive: preserve true baked lightmap baseline, keep live VRC Light Volumes WITHOUT adding baked sun back,
        // clear clarLvCache.worldMatched so post-shadow Soft-Toe GI cannot lift baked/realtime-subtracted shadows back above finalLm,
        // and subtract ONLY realtime-occluded direct sun when SHADOWS_SCREEN is active!
        #define BEFORE_SHADOW \
            ClarVRCLVCache clarLvCache; \
            clarInjectVRCLVBaseLightingCached(fd, clarLvCache); \
            clarResolveStaticSubtractiveLighting(fd, clarGetLiveVolumeDiffuseColor(clarLvCache, fd.N), clarSubRtAtten); \
            clarLvCache.worldMatched = 0.0; \
            fd.attenuation = 1.0; \
            clarApplyStockingsAlbedo(fd); \
            if (_ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5) { fd.addLightColor = float3(0.0, 0.0, 0.0); }
        #define BEFORE_RIMSHADE \
            clarShadowMask = clarGetShadowExclusionWeight(fd.uvMain); \
            float clarUnlitDecalMask = clarGetUnlitDecalMask(CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD); \
            float clarUnlitKeep = saturate(1.0 - clarUnlitDecalMask) * (1.0 - saturate(_AsUnlit)); \
            ClarGIData clarGI = clarGatherRealtimeGI(fd, clarLvCache); \
            ClarVertexLightCache clarLights = clarBuildVertexLights(fd.positionWS, input.clarHasVertexLights); \
            float clarSSCSFactor = clarResolveSSCS(fd, fd.origL, clarGI.active, clarGI.dominantDirWS, clarGI.directionality, clarLights, clarGI.L0); \
            clarApplyFusionShadowRamp(fd, clarGI.active, clarGI.L0, clarGI.dominantColor, clarGI.worldMatched * clarGI.bakedOnlyRatio, CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD); \
            float3 clarCleanUnlitDecalCol = fd.col.rgb; \
            fd.shadowmix = min(fd.shadowmix, clarSubRtAtten); \
            clarApplySSCSPostShadow(fd, clarSSCSFactor, clarUnlitKeep); \
            clarApplyRealtimeGIPostShadow(fd, clarGI, clarUnlitKeep, clarSubRtAtten, 0.0); \
            clarApplyHeightGradient(fd, clarUnlitKeep); \
            if (clarUnlitDecalMask > 0.001) { fd.col.rgb = lerp(fd.col.rgb, clarCleanUnlitDecalCol, clarUnlitDecalMask); } \
            clarApplyVertexLightsPerPixel(fd, clarLights, CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD);
        #define BEFORE_BACKLIGHT \
            fd.attenuation = clarSubRtAtten;
    #elif defined(LIL_USE_SHADOW) || defined(LIL_LIGHTMODE_SHADOWMASK) || (defined(LIL_LIGHTMODE_SUBTRACTIVE) && !defined(LIGHTMAP_ON)) || defined(CLARNTOON_HAS_DYN_BAKED_OCC)
        #if defined(LIL_BRP) && !defined(LIGHTMAP_ON) && !defined(LIL_USE_SHADOW) && !defined(LIL_LIGHTMODE_SHADOWMASK) && (defined(LIL_LIGHTMODE_SUBTRACTIVE) || defined(CLARNTOON_HAS_DYN_BAKED_OCC)) && defined(LIL_FEATURE_SHADOW) && defined(LIL_FEATURE_RECEIVE_SHADOW)
            // Baked-only dynamic Subtractive & Distance Shadowmask LPPV/Instanced (e.g. Queue 3000 Transparent):
            // stock lilGetShading ignores fd.attenuation when neither LIL_USE_SHADOW nor LIL_LIGHTMODE_SHADOWMASK is defined ->
            // apply stock _ShadowReceive diffuse (honoring _ShadowColorTex too!) & fd.shadowmix cleanly ONLY when ClarNToon's custom cast-shadow pass is disabled!
            #if defined(LIL_FEATURE_ShadowColorTex)
                #define CLARNTOON_STOCK_SUB_TEX(texVar) texVar = LIL_SAMPLE_2D(_ShadowColorTex, sampler_MainTex, fd.uvMain);
            #else
                #define CLARNTOON_STOCK_SUB_TEX(texVar)
            #endif
            #define CLARNTOON_APPLY_STOCK_DYN_BAKED_OCC \
                if (!clarCustomCastOwns && _UseShadow && clarSoftCastAtten < 0.999) \
                { \
                    float clarSubMask = clarShadowMask; \
                    float clarSubCalc = saturate(clarSoftCastAtten + distance(fd.L, fd.origL)); \
                    float clarSubGate = lerp(1.0, clarSubCalc, saturate(_ShadowReceive)); \
                    float clarSubMix = saturate((1.0 - clarSubGate) * saturate(_ShadowStrength) * clarSubMask * clarUnlitKeep); \
                    float4 clarSubTex = float4(0.0, 0.0, 0.0, 0.0); \
                    CLARNTOON_STOCK_SUB_TEX(clarSubTex) \
                    float3 clarSubAlbedo = lerp(fd.albedo, clarSubTex.rgb, clarSubTex.a) * _ShadowColor.rgb; \
                    float3 clarSubCol = min(clarSubAlbedo * fd.lightColor, fd.col.rgb); \
                    fd.col.rgb = lerp(fd.col.rgb, clarSubCol, clarSubMix); \
                    fd.shadowmix = min(fd.shadowmix, lerp(1.0, clarSubGate, clarSubMask)); \
                }
        #else
            #define CLARNTOON_APPLY_STOCK_DYN_BAKED_OCC
        #endif
        #define BEFORE_SHADOW \
            ClarVRCLVCache clarLvCache; \
            clarInjectVRCLVBaseLightingCached(fd, clarLvCache); \
            float clarSoftCastAtten = clarResolveForwardBaseWorldShadow(fd.uv1, fd.positionWS, fd.attenuation); \
            bool clarCustomCastOwns = (_ClarCastShadowRecv > 0.001); \
            fd.attenuation = clarCustomCastOwns ? 1.0 : clarSoftCastAtten; \
            clarApplyStockingsAlbedo(fd); \
            if (_ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5) { fd.addLightColor = float3(0.0, 0.0, 0.0); }
        #define BEFORE_RIMSHADE \
            clarShadowMask = clarGetShadowExclusionWeight(fd.uvMain); \
            float clarUnlitDecalMask = clarGetUnlitDecalMask(CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD); \
            float clarUnlitKeep = saturate(1.0 - clarUnlitDecalMask) * (1.0 - saturate(_AsUnlit)); \
            CLARNTOON_APPLY_STOCK_DYN_BAKED_OCC \
            ClarGIData clarGI = clarGatherRealtimeGI(fd, clarLvCache); \
            ClarVertexLightCache clarLights = clarBuildVertexLights(fd.positionWS, input.clarHasVertexLights); \
            float clarSSCSFactor = clarResolveSSCS(fd, fd.origL, clarGI.active, clarGI.dominantDirWS, clarGI.directionality, clarLights, clarGI.L0); \
            clarApplyFusionShadowRamp(fd, clarGI.active, clarGI.L0, clarGI.dominantColor, clarGI.worldMatched * clarGI.bakedOnlyRatio, CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD); \
            float3 clarCleanUnlitDecalCol = fd.col.rgb; \
            float4 clarCastEnv = 0.0; \
            if (clarSoftCastAtten < 0.999 && clarUnlitKeep > 0.001 && clarCustomCastOwns && _UseShadow) \
                clarCastEnv = clarGetCastShadowEnvironment(fd.positionWS, clarLvCache); \
            float clarSkinRibbon; \
            clarApplySoftShadowPostShadow(fd, clarSoftCastAtten, clarDirRtAtten, clarDirBakedOcc, clarDirRtFade, fd.origL, clarUnlitKeep, clarCastEnv.w, clarCastEnv.rgb, clarSkinRibbon); \
            clarApplySSCSPostShadow(fd, clarSSCSFactor, clarUnlitKeep); \
            clarApplyRealtimeGIPostShadow(fd, clarGI, clarUnlitKeep, clarSoftCastAtten, clarSkinRibbon); \
            clarApplyHeightGradient(fd, clarUnlitKeep); \
            if (clarUnlitDecalMask > 0.001) { fd.col.rgb = lerp(fd.col.rgb, clarCleanUnlitDecalCol, clarUnlitDecalMask); } \
            clarApplyVertexLightsPerPixel(fd, clarLights, CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD);
        #define BEFORE_BACKLIGHT \
            fd.attenuation = clarSoftCastAtten;
    #else
        #define BEFORE_SHADOW \
            ClarVRCLVCache clarLvCache; \
            clarInjectVRCLVBaseLightingCached(fd, clarLvCache); \
            clarApplyStockingsAlbedo(fd); \
            if (_ClarUseMultiLight > 0.5 && _ClarAddLightVertexPerPixel > 0.5) { fd.addLightColor = float3(0.0, 0.0, 0.0); }
        #define BEFORE_RIMSHADE \
            clarShadowMask = clarGetShadowExclusionWeight(fd.uvMain); \
            float clarUnlitDecalMask = clarGetUnlitDecalMask(CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD); \
            float clarUnlitKeep = saturate(1.0 - clarUnlitDecalMask) * (1.0 - saturate(_AsUnlit)); \
            ClarGIData clarGI = clarGatherRealtimeGI(fd, clarLvCache); \
            ClarVertexLightCache clarLights = clarBuildVertexLights(fd.positionWS, input.clarHasVertexLights); \
            float clarSSCSFactor = clarResolveSSCS(fd, fd.origL, clarGI.active, clarGI.dominantDirWS, clarGI.directionality, clarLights, clarGI.L0); \
            clarApplyFusionShadowRamp(fd, clarGI.active, clarGI.L0, clarGI.dominantColor, clarGI.worldMatched * clarGI.bakedOnlyRatio, CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD); \
            float3 clarCleanUnlitDecalCol = fd.col.rgb; \
            clarApplySSCSPostShadow(fd, clarSSCSFactor, clarUnlitKeep); \
            clarApplyRealtimeGIPostShadow(fd, clarGI, clarUnlitKeep, 1.0, 0.0); \
            clarApplyHeightGradient(fd, clarUnlitKeep); \
            if (clarUnlitDecalMask > 0.001) { fd.col.rgb = lerp(fd.col.rgb, clarCleanUnlitDecalCol, clarUnlitDecalMask); } \
            clarApplyVertexLightsPerPixel(fd, clarLights, CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD);
    #endif

    // Baked-only dynamic Subtractive & Distance Shadowmask LPPV/Instanced: stock lilBacklight omits both -> preserve _BacklightReceiveShadow cleanly!
    #if defined(LIL_BRP) && !defined(LIL_USE_SHADOW) && !defined(LIL_LIGHTMODE_SHADOWMASK) && !defined(LIGHTMAP_ON) && (defined(LIL_LIGHTMODE_SUBTRACTIVE) || defined(CLARNTOON_HAS_DYN_BAKED_OCC)) && defined(LIL_FEATURE_BACKLIGHT) && !defined(LIL_LITE) && !defined(LIL_GEM)
        #if defined(LIL_FEATURE_NORMAL_1ST) || defined(LIL_FEATURE_NORMAL_2ND)
            #define CLARNTOON_BL_NORMAL(nVar) nVar = lerp(fd.origN, fd.N, _BacklightNormalStrength);
        #else
            #define CLARNTOON_BL_NORMAL(nVar)
        #endif
        #if defined(LIL_FEATURE_BacklightColorTex)
            #define CLARNTOON_BL_TEX(colVar) colVar *= LIL_SAMPLE_2D_ST(_BacklightColorTex, sampler_MainTex, fd.uvMain);
        #else
            #define CLARNTOON_BL_TEX(colVar)
        #endif
        #define OVERRIDE_BACKLIGHT \
            if (_UseBacklight) \
            { \
                float3 clarBlN = fd.N; \
                CLARNTOON_BL_NORMAL(clarBlN) \
                float4 clarBlCol = _BacklightColor; \
                CLARNTOON_BL_TEX(clarBlCol) \
                float clarBlFac = pow(saturate(-fd.hl * 0.5 + 0.5), _BacklightDirectivity); \
                float clarBlLN = dot(clarSafeNormalize(-fd.headV * _BacklightViewStrength + fd.L, fd.L), clarBlN) * 0.5 + 0.5; \
                if (_BacklightReceiveShadow) clarBlLN *= saturate(fd.attenuation + distance(fd.L, fd.origL)); \
                clarBlLN = lilTooningScale(_AAStrength, clarBlLN, _BacklightBorder, _BacklightBlur); \
                float clarBl = (fd.facing < (_BacklightBackfaceMask - 1.0)) ? 0.0 : saturate(clarBlFac * clarBlLN); \
                clarBlCol.rgb = lerp(clarBlCol.rgb, clarBlCol.rgb * fd.albedo, _BacklightMainStrength); \
                fd.col.rgb += clarBl * clarBlCol.a * clarBlCol.rgb * fd.lightColor; \
            }
    #endif

    // Baked-only Shadowmask / dynamic Subtractive / Distance Shadowmask LPPV: stock lilReflection hardcodes specular attenuation=1.0 without SHADOWS_SCREEN ->
    // honor fd.shadowmix cleanly so baked Shadowmask roofs suppress stock sun specular highlights identically to realtime shadows!
    #if defined(LIL_BRP) && !defined(SHADOWS_SCREEN) && (defined(LIL_LIGHTMODE_SHADOWMASK) || (!defined(LIGHTMAP_ON) && (defined(LIL_LIGHTMODE_SUBTRACTIVE) || defined(CLARNTOON_HAS_DYN_BAKED_OCC)))) && defined(LIL_FEATURE_REFLECTION) && !defined(LIL_LITE) && !defined(LIL_GEM)
        #if defined(LIL_FEATURE_SmoothnessTex)
            #define CLARNTOON_REFL_SMOOTH_TEX fd.smoothness *= LIL_SAMPLE_2D_ST(_SmoothnessTex, sampler_MainTex, fd.uvMain).r;
        #else
            #define CLARNTOON_REFL_SMOOTH_TEX
        #endif
        #if !defined(LIL_REFRACTION_BLUR2)
            #define CLARNTOON_REFL_CALC_ROUGH \
                fd.smoothness = _Smoothness; \
                CLARNTOON_REFL_SMOOTH_TEX \
                GSAAForSmoothness(fd.smoothness, fd.N, _GSAAStrength); \
                fd.perceptualRoughness = fd.perceptualRoughness - fd.smoothness * fd.perceptualRoughness; \
                fd.roughness = fd.perceptualRoughness * fd.perceptualRoughness;
        #else
            #define CLARNTOON_REFL_CALC_ROUGH
        #endif
        #if defined(LIL_FEATURE_MetallicGlossMap)
            #define CLARNTOON_REFL_METAL_TEX(mVar) mVar *= LIL_SAMPLE_2D_ST(_MetallicGlossMap, sampler_MainTex, fd.uvMain).r;
        #else
            #define CLARNTOON_REFL_METAL_TEX(mVar)
        #endif
        #if defined(LIL_FEATURE_ReflectionColorTex)
            #define CLARNTOON_REFL_COL_TEX(cVar) cVar *= LIL_SAMPLE_2D_ST(_ReflectionColorTex, sampler_MainTex, fd.uvMain);
        #else
            #define CLARNTOON_REFL_COL_TEX(cVar)
        #endif
        #if LIL_RENDER == 2 && !defined(LIL_REFRACTION)
            #define CLARNTOON_REFL_TRANS_ALPHA(cVar) if (_ReflectionApplyTransparency) cVar.a *= fd.col.a;
        #else
            #define CLARNTOON_REFL_TRANS_ALPHA(cVar)
        #endif
        #if defined(LIL_FEATURE_NORMAL_1ST) || defined(LIL_FEATURE_NORMAL_2ND)
            #define CLARNTOON_REFL_ENV_NORMAL(nVar) nVar = lerp(fd.origN, fd.reflectionN, _ReflectionNormalStrength);
        #else
            #define CLARNTOON_REFL_ENV_NORMAL(nVar)
        #endif
        #if defined(LIL_COLORSPACE_GAMMA)
            #define CLARNTOON_REFL_SURF_RED (1.0 - 0.28 * fd.roughness * fd.perceptualRoughness)
        #else
            #define CLARNTOON_REFL_SURF_RED (1.0 / (fd.roughness * fd.roughness + 1.0))
        #endif
        #if defined(LIL_REFRACTION)
            #define CLARNTOON_REFL_ENV_APPLY(rVar, envVar, redVar, specVar, grazVar) \
                fd.col.rgb = lerp(envVar, fd.col.rgb, fd.col.a + (1.0 - fd.col.a) * pow(fd.nvabs, abs(_RefractionStrength) * 0.5 + 0.25)); \
                rVar = fd.col.a * redVar * envVar * lilFresnelLerp(specVar, grazVar, fd.nv); \
                fd.col.a = 1.0;
        #else
            #define CLARNTOON_REFL_ENV_APPLY(rVar, envVar, redVar, specVar, grazVar) \
                rVar = redVar * envVar * lilFresnelLerp(specVar, grazVar, fd.nv);
        #endif
        #define OVERRIDE_REFLECTION \
            if (_UseReflection) \
            { \
                float3 clarReflCol = 0; \
                CLARNTOON_REFL_CALC_ROUGH \
                float clarMetallic = _Metallic; \
                CLARNTOON_REFL_METAL_TEX(clarMetallic) \
                fd.col.rgb = fd.col.rgb - clarMetallic * fd.col.rgb; \
                float3 clarSpec = lerp(_Reflectance, fd.albedo, clarMetallic); \
                float4 clarReflColor = _ReflectionColor; \
                CLARNTOON_REFL_COL_TEX(clarReflColor) \
                CLARNTOON_REFL_TRANS_ALPHA(clarReflColor) \
                if (_ApplySpecular) \
                { \
                    clarReflCol = lilCalcSpecular(fd, fd.L, clarSpec, fd.shadowmix LIL_SAMP_IN(sampler_MainTex)); \
                    fd.col.rgb = lilBlendColor(fd.col.rgb, clarReflColor.rgb * fd.lightColor, clarReflCol * clarReflColor.a, _ReflectionBlendMode); \
                } \
                if (_ApplyReflection) \
                { \
                    float3 clarEnvN = fd.reflectionN; \
                    CLARNTOON_REFL_ENV_NORMAL(clarEnvN) \
                    float3 clarEnvCol = LIL_GET_ENVIRONMENT_REFLECTION(fd.V, clarEnvN, fd.perceptualRoughness, fd.positionWS); \
                    float clarOneMinusRefl = LIL_DIELECTRIC_SPECULAR.a - clarMetallic * LIL_DIELECTRIC_SPECULAR.a; \
                    float clarGrazing = saturate(fd.smoothness + (1.0 - clarOneMinusRefl)); \
                    float clarSurfRed = CLARNTOON_REFL_SURF_RED; \
                    CLARNTOON_REFL_ENV_APPLY(clarReflCol, clarEnvCol, clarSurfRed, clarSpec, clarGrazing) \
                    fd.col.rgb = lilBlendColor(fd.col.rgb, clarReflColor.rgb, clarReflCol * clarReflColor.a, _ReflectionBlendMode); \
                } \
            }
    #endif
#else
    #define BEFORE_SHADOW \
        clarApplyStockingsAlbedo(fd);
    #define BEFORE_RIMSHADE \
            clarShadowMask = clarGetShadowExclusionWeight(fd.uvMain); \
        float clarAddUnlitKeep = saturate(1.0 - clarGetUnlitDecalMask(CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD)) * (1.0 - saturate(_AsUnlit)); \
        clarApplyMultiLightForwardAdd(fd, clarAddDistAtten, clarAddShadowAtten, CLARNTOON_GET_DECAL2ND, CLARNTOON_GET_DECAL3RD);
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Hook 3: Stylized Surface Specular Layer (Hair Kajiya-Kay + Dual-Color Metal MatCap + Stockings + Charlie Sheen Velvet + GGX + Skin Blush)
//------------------------------------------------------------------------------------------------------------------------------
// Only the premultiplied part may be divided by alpha. Retain the positive
// contribution of the stock layers, including highlights on a black eye card.
bool clarKeepStockHighlights()
{
    if (_ClarProtectHighlights > 0.5) return true;
    #if LIL_RENDER == 2
        #if defined(LIL_FEATURE_REFLECTION)
            if (_UseReflection && !_ReflectionApplyTransparency) return true;
        #endif
        #if defined(LIL_FEATURE_MATCAP)
            if (_UseMatCap && !_MatCapApplyTransparency) return true;
        #endif
        #if defined(LIL_FEATURE_MATCAP_2ND)
            if (_UseMatCap2nd && !_MatCap2ndApplyTransparency) return true;
        #endif
        #if defined(LIL_FEATURE_RIMLIGHT)
            if (_UseRim && !_RimApplyTransparency) return true;
        #endif
        #if defined(LIL_FEATURE_GLITTER)
            if (_UseGlitter && !_GlitterApplyTransparency) return true;
        #endif
    #endif
    return false;
}

#if !defined(LIL_PASS_FORWARDADD)
    #define BEFORE_REFLECTION \
        ClarSurface clarSurf = clarSurfaceAtReflection(fd); \
        clarApplyHairKajiyaKay(fd, clarSurf, input.clarHairBakedData, clarGI.active, clarGI.dominantDirWS, clarGI.dominantColor, clarGI.directionality, clarLights, clarUnlitKeep); \
        clarApplyMetalMatCap(fd, clarSurf, clarGI.active, clarGI.dominantColor, clarUnlitKeep); \
        clarApplyStockingsSpecular(fd, clarSurf, clarUnlitKeep); \
        clarApplyCharlieSheen(fd, clarSurf, clarGI.active, clarGI.dominantDirWS, clarGI.dominantColor, clarGI.directionality, clarLights, clarUnlitKeep); \
        clarApplyCustomGGXSpecular(fd, clarSurf, clarGI.active, clarGI.dominantDirWS, clarGI.dominantColor, clarGI.directionality, clarUnlitKeep); \
        clarApplyIBLReflection(fd, clarSurf, clarGI.active, clarGI.L0, clarGI.L1r, clarGI.L1g, clarGI.L1b, clarUnlitKeep); \
        clarApplyLTCGI(fd, clarSurf, clarUnlitKeep); \
        clarApplySkinRimSSS(fd, clarUnlitKeep); \
        float3 clarLitBase = fd.col.rgb;
#else
    #define BEFORE_REFLECTION \
        ClarSurface clarSurf = clarSurfaceAtReflection(fd); \
        clarApplyHairKajiyaKay(fd, clarSurf, input.clarHairBakedData, 0.0, float3(0.0, 1.0, 0.0), float3(0.0, 0.0, 0.0), 0.0, (ClarVertexLightCache)0, clarAddUnlitKeep); \
        clarApplyMetalMatCap(fd, clarSurf, 0.0, float3(0.0, 0.0, 0.0), clarAddUnlitKeep); \
        clarApplyStockingsSpecular(fd, clarSurf, clarAddUnlitKeep); \
        clarApplyCharlieSheen(fd, clarSurf, 0.0, float3(0.0, 1.0, 0.0), float3(0.0, 0.0, 0.0), 0.0, (ClarVertexLightCache)0, clarAddUnlitKeep); \
        clarApplyCustomGGXSpecular(fd, clarSurf, 0.0, float3(0.0, 1.0, 0.0), float3(0.0, 0.0, 0.0), 0.0, clarAddUnlitKeep); \
        float3 clarLitBase = fd.col.rgb;
#endif

//------------------------------------------------------------------------------------------------------------------------------
// Hook 4: Screen-Space Equal-Width Depth Rim Light & Hook 5: ForwardBase and ForwardAdd anti-blowout
//------------------------------------------------------------------------------------------------------------------------------
#if !defined(LIL_PASS_FORWARDADD)
    #define BEFORE_RIMLIGHT \
        clarApplySSRim(fd, clarSurf, clarGI.active, clarGI.L0, clarGI.L1r, clarGI.L1g, clarGI.L1b, clarGI.dominantDirWS, clarGI.directionality, clarUnlitKeep);
    #define BEFORE_EMISSION_1ST \
        float3 clarOriginalColor = fd.col.rgb; \
        float3 clarHighlight = clarKeepStockHighlights() ? max(fd.col.rgb - clarLitBase, 0.0) : 0.0; \
        fd.col.rgb -= clarHighlight; \
        clarApplyGTTonemap(fd); \
        fd.col.rgb = lerp(clarOriginalColor, fd.col.rgb + clarHighlight, _ClarProtectHighlights > 0.5 ? clarUnlitKeep : 1.0);
#else
    #define BEFORE_DISTANCE_FADE \
        float3 clarHighlight = clarKeepStockHighlights() ? max(fd.col.rgb - clarLitBase, 0.0) : 0.0; \
        fd.col.rgb -= clarHighlight; \
        clarApplyForwardAddBloomGuard(fd); \
        fd.col.rgb = clarBudgetForwardAdd(fd.col.rgb + clarHighlight);
#endif

#endif // (UNITY_PASS_FORWARDBASE || UNITY_PASS_FORWARDADD) && !LIL_OUTLINE

// A black BRP frame can still contain roundoff after the stock emission and fog
// blends. Only remove sub-epsilon residuals in the no-key, zero-floor base pass.
// Keep alpha, real directional light, lightmaps and additive passes unchanged.
#if defined(UNITY_PASS_FORWARDBASE) || defined(UNITY_PASS_FORWARDADD)
float3 clarFinishLighting(float3 rgb)
{
    if (!clarIsFinite3(rgb)) return 0.0;
    #if defined(UNITY_PASS_FORWARDBASE) && defined(LIL_BRP) && !defined(LIGHTMAP_ON)
        if (_AsUnlit == 0.0 && _LightMinLimit == 0.0 && !any(_LightColor0.rgb)
            && all(abs(rgb) < 5.96046448e-8)) return 0.0;
    #endif
    return rgb;
}

#if defined(UNITY_PASS_FORWARDBASE) && !defined(LIL_OUTLINE)
    // Keep authored HDR emission, including deliberate sub-epsilon signals.
    #define BEFORE_OUTPUT if (!any(fd.emissionColor) || !clarIsFinite3(fd.col.rgb)) { fd.col.rgb = clarFinishLighting(fd.col.rgb); }
#else
    #define BEFORE_OUTPUT fd.col.rgb = clarFinishLighting(fd.col.rgb);
#endif
#endif
