"""Windows-only isolated BRP hook compilation. No Unity project, GPU or external modules needed."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import ctypes as c
import json
import os
import re
import time
import struct

ROOT = Path(__file__).resolve().parents[1]

SHADER = Path('Assets/ClarNToon/Shader')
BASE = Path(os.environ['CLAR_SEED']) / 'Shader' if os.environ.get('CLAR_SEED') else None
REF = Path(os.environ.get('CLAR_INCLUDES', ROOT / '_refs_liltoon/Includes'))
SIZES = json.loads(Path(__file__).with_name('reference.json').read_text('utf-8'))['seed_dxbc_bytes']
# These keep the world-provider uniforms and interpolated availability dynamic,
# as in an actual BRP fragment. Only compare when the original source is present.
INTERPOLATED = {'DIRECTIONAL WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG',
                'DIRECTIONAL SHADOWS_SCREEN WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG'}


def compile_ps(source):
    """Return the executable DXBC chunk, ignoring names, debug data and reflection."""
    compile_fn = c.WinDLL('d3dcompiler_47.dll').D3DCompile
    compile_fn.restype = c.c_long
    data = source.encode('utf-8')
    code, diagnostic = c.c_void_p(), c.c_void_p()
    hr = compile_fn(data, c.c_size_t(len(data)), b'ClarNToon', None, None, b'main', b'ps_5_0',
                    0x1000 | 0x40000, 0, c.byref(code), c.byref(diagnostic))  # backwards compatible, /WX

    def blob(ptr):
        if not ptr:
            return b''
        vtable = c.cast(ptr, c.POINTER(c.POINTER(c.c_void_p))).contents
        def method(index, result):
            return c.WINFUNCTYPE(result, c.c_void_p)(vtable[index])(ptr)
        try:
            return c.string_at(method(3, c.c_void_p), method(4, c.c_size_t))
        finally:
            method(2, c.c_ulong)

    binary, msg = blob(code), blob(diagnostic)
    if hr < 0 or msg.strip(b'\0\n\r '):
        raise ValueError(msg.decode(errors='replace').rstrip('\0') or f'D3DCompile HRESULT {hr}')
    count, = struct.unpack_from('<I', binary, 28)
    for offset in struct.unpack_from(f'<{count}I', binary, 32):
        kind, size = struct.unpack_from('<4sI', binary, offset)
        if kind in (b'SHDR', b'SHEX'):
            return binary[offset + 8:offset + 8 + size]
    raise ValueError("missing executable chunk")


# Model external interfaces only. The actual ClarNToon property macros, lilFragData,
# GI structs, modified includes, and forward hook expansions are read from disk.
PRELUDE = r"""
#define SHADER_API_D3D11 1
#define SHADER_TARGET 50
#define LIL_MATRIX_I_M unity_WorldToObject
#define UNITY_DECLARE_TEX2DARRAY_NOSAMPLER(t) Texture2DArray<float4> t
#define UNITY_SAMPLE_TEX2DARRAY_SAMPLER_LOD(t,s,uv,l) t.SampleLevel(lil_sampler_trilinear_clamp,uv,l)
#define UNITY_SAMPLE_TEX3D_LOD(t,uv,l) t.SampleLevel(lil_sampler_linear_clamp,uv,l)
#define LIL_GET_OUTLINE_TEX
#define LIL_APPLY_OUTLINE_TONECORRECTION
#define LIL_APPLY_OUTLINE_COLOR fd.col *= _OutlineColor;
#define LIL_FORCE_SCENE_LIGHT if (_UdonForceSceneLighting) { _LightMinLimit=0; _LightMaxLimit=100000; _MonochromeLighting=0; _AsUnlit=0; }

#define LIL_BRP 1
#define UNITY_BRANCH [branch]
#define LIL_MATRIX_V UNITY_MATRIX_V
#define LIL_MATRIX_M unity_ObjectToWorld
#define LIL_MATRIX_P UNITY_MATRIX_P
#define UNITY_LIGHTMODEL_AMBIENT unity_AmbientSky
#define TEXTURE2D(name) Texture2D<float4> name
#define LIL_SAMPLE_2D(t,s,uv) t.Sample(s,uv)
#define LIL_SAMPLE_2D_LOD(t,s,uv,l) t.SampleLevel(s,uv,l)
#define LIL_SAMPLE_2D_ARRAY_LOD(t,s,uv,i,l) t.SampleLevel(s,float3(uv,i),l)
#define UNITY_SAMPLE_TEX2DARRAY_LOD(t,p,l) t.SampleLevel(lil_sampler_linear_clamp,p,l)
#define UNITY_SAMPLE_SHADOW(t,p) t.SampleCmpLevelZero(shadowSampler,(p).xy,(p).z)
#define UNITY_SAMPLE_TEXCUBE_SHADOW(t,p) t.SampleCmpLevelZero(shadowSampler,(p).xyz,(p).w)
#define LIL_CORRECT_LIGHTCOLOR_PS(x) x=saturate(x)
#define LIL_CALC_LIGHT_COORDS(o,i) o._LightCoord=float4(i.positionWS,1);
#if defined(POINT) || defined(POINT_COOKIE)
struct BRPShadowCoords { float4 pos; float3 _LightCoord; };
#undef LIL_CALC_LIGHT_COORDS
#define LIL_CALC_LIGHT_COORDS(o,i) o._LightCoord=i.positionWS;
#else
struct BRPShadowCoords { float4 pos; float4 _LightCoord; };
#endif
SamplerState lil_sampler_linear_clamp, lil_sampler_linear_repeat;
SamplerComparisonState shadowSampler;
Texture2D<float4> _ShadowStrengthMask;
#if defined(UNITY_STEREO_INSTANCING_ENABLED) || defined(UNITY_STEREO_MULTIVIEW_ENABLED)
Texture2DArray<float> _CameraDepthTexture;
#else
Texture2D<float> _CameraDepthTexture;
#endif
#if defined(SHADOWS_SCREEN)
#define LIL_USE_SHADOW 1
#if defined(UNITY_STEREO_INSTANCING_ENABLED) || defined(UNITY_STEREO_MULTIVIEW_ENABLED)
Texture2DArray<float> _ShadowMapTexture;
#else
sampler2D _ShadowMapTexture;
#endif
#elif defined(SHADOWS_DEPTH)
Texture2D<float> _ShadowMapTexture;
#elif defined(SHADOWS_CUBE)
TextureCube<float> _ShadowMapTexture;
#ifndef SHADOWS_CUBE_IN_DEPTH_TEX
float SampleCubeDistance(float3 dir) { return _ShadowMapTexture.SampleLevel(lil_sampler_linear_clamp, dir, 0); }
#endif
#endif
#ifdef POINT_COOKIE
samplerCUBE _LightTexture0;
#else
sampler2D _LightTexture0;
#endif
sampler2D _LightTextureB0;
float4 LIL_SCREENPARAMS, _ProjectionParams, unity_OrthoParams, _ZBufferParams;
float4 unity_StereoScaleOffset[2];
uint unity_StereoEyeIndex;
float4x4 unity_ObjectToWorld, UNITY_MATRIX_V, UNITY_MATRIX_P, unity_WorldToShadow[4];
float4 unity_OcclusionMaskSelector, unity_LightmapST, unity_ShadowColor, _LightShadowData;
float4 unity_SHAr,unity_SHAg,unity_SHAb,unity_SHBr,unity_SHBg,unity_SHBb;
float4 unity_AmbientSky, unity_AmbientEquator, unity_AmbientGround;
float4 unity_4LightPosX0, unity_4LightPosY0, unity_4LightPosZ0, unity_4LightAtten0, unity_LightColor[4];
float4 _LightPositionRange, _LightProjectionParams, _LightColor0, _WorldSpaceLightPos0;
float3 _WorldSpaceCameraPos;
float _AlphaBoostFA, _FlipNormal;
uniform float _MinIn, _MaxIn, _MonoIn, _UnlitIn;
static float _LightMinLimit = _MinIn, _LightMaxLimit = _MaxIn, _MonochromeLighting = _MonoIn, _AsUnlit = _UnlitIn;
uint _UdonForceSceneLighting;
float4 _ShadowColor, unity_SpecCube0_HDR, _LightDirectionOverride, _MainTex_ST, _Color, _OutlineColor, _OutlineLitColor, unity_SHC;
float _OutlineEnableLighting, _OutlineLitScale, _OutlineLitOffset;
bool _OutlineLitApplyTex, _OutlineLitShadowReceive;
Texture2D<float4> _MainTex;
SamplerState sampler_MainTex, lil_sampler_trilinear_clamp;
float4x4 unity_WorldToObject, unity_ProbeVolumeWorldToObject;
float4 unity_ProbeVolumeParams, unity_ProbeVolumeMin, unity_ProbeVolumeSizeInv;
Texture3D<float4> unity_ProbeVolumeSH;
float4 LPPV_SampleProbeOcclusion(float3 pos) { return UNITY_SAMPLE_TEX3D_LOD(unity_ProbeVolumeSH,pos,0); }
float4 lilOptMul(float4x4 m, float3 v) { return mul(m,float4(v,1)); }
float OpenLitLuminance(float3 v) { return dot(v,float3(0.299,0.587,0.114)); }
float3 ComputeCustomLightDirection(float4 d) { return d.xyz; }
float3 lilTransformDirWStoVSCenter(float3 v) { return mul((float3x3)UNITY_MATRIX_V,v); }
float3 lilGetEnvReflection(float3 v,float3 n,float r,float3 p) { return unity_AmbientSky.rgb * r; }
float _ShadowStrength, _ShadowMaskType, _ShadowReceive, _Shadow2ndReceive, _Shadow3rdReceive;
float _VertexLightStrength, _BackfaceForceShadow;
bool _UseShadow;
float3 lilTransformWStoVS(float3 p) { return mul(UNITY_MATRIX_V,float4(p,1)).xyz; }
float4 lilTransformWStoCS(float3 p) { return mul(UNITY_MATRIX_P,float4(lilTransformWStoVS(p),1)); }
float4 ComputeScreenPos(float4 p) { return float4(p.xy*0.5+0.5*p.w,p.zw); }
float LinearEyeDepth(float d) { return rcp(max(dot(_ZBufferParams.zw,float2(d,1)),1e-6)); }
float lilGray(float3 v) { return dot(v,float3(1.0/3.0,1.0/3.0,1.0/3.0)); }
float3 UnityWorldSpaceLightDir(float3 w) { return _WorldSpaceLightPos0.xyz - w*_WorldSpaceLightPos0.w; }
float UnityComputeShadowFadeDistance(float3 w,float z) { return abs(z); }
float UnityComputeShadowFade(float d) { return saturate(d*0.01); }
float UnitySampleBakedOcclusion(float2 uv,float3 w) { return saturate(uv.x); }
float UnityMixRealtimeAndBakedShadows(float rt,float b,float fade) { return lerp(rt,b,fade); }
float UnitySampleShadowmap(float4 v) { return saturate(v.x); }
float UnitySampleShadowmap(float3 v) { return saturate(v.z); }
float UnitySpotCookie(float4 v) { return saturate(v.z); }
float UnitySpotAttenuate(float3 v) { return saturate(1.0-dot(v,v)); }
float3 DecodeLightmap(float4 c) { return c.rgb; }
float3 lilGetLightMapColor(float2 u, float2 v) { return float3(u,v.x); }
float3 GammaToLinearSpace(float3 v) { return v*v; }
float3 LinearToGammaSpace(float3 v) { return sqrt(abs(v)); }
"""

ENTRY = r"""
struct Input {
    float4 positionCS:SV_Position;
    float3 positionWS:TEXCOORD0;
    float3 normalWS:TEXCOORD1;
    float4 _ShadowCoord:TEXCOORD2;
    float clarHasVertexLights:TEXCOORD3;
    float4 clarHairBakedData:TEXCOORD4;
    float4 color:COLOR0;
};
float4 main(Input input):SV_Target {
    LIL_FORCE_SCENE_LIGHT
    #ifndef INTERPOLATED_LIGHT_FLAG
        input.clarHasVertexLights = CLARNTOON_VERT_HAS_VLIGHTS;
    #endif
    lilFragData fd=(lilFragData)0;
    fd.TBN[1] = input.clarHairBakedData.xyz;
    fd.uv0 = input._ShadowCoord.xy;
    fd.positionCS=input.positionCS; fd.positionWS=input.positionWS; fd.uvMain=input._ShadowCoord.xy;
    fd.uv1=fd.uvMain; fd.N=input.normalWS; fd.origN=normalize(input.normalWS);
    fd.L=UnityWorldSpaceLightDir(input.positionWS); fd.origL=_WorldSpaceLightPos0.xyz;
    fd.V=normalize(_WorldSpaceCameraPos-input.positionWS); fd.nvabs=abs(dot(fd.N,fd.V));
    fd.facing=input.normalWS.z; fd.lightColor=_LightColor0.rgb; fd.col=input.color;
    fd.albedo=input.color.rgb; fd.shadowmix=input._ShadowCoord.z; fd.attenuation=1.0;
    #ifdef BEFORE_UNPACK_V2F
        BEFORE_UNPACK_V2F
    #endif
    #ifdef LIL_LIGHT_ATTENUATION
        LIL_LIGHT_ATTENUATION(fd.attenuation,input);
    #endif
    #ifdef LIL_OUTLINE
        OVERRIDE_OUTLINE_COLOR
        fd.col.rgb *= fd.lightColor;
        BEFORE_DISTANCE_FADE
        #ifdef BEFORE_OUTPUT
            BEFORE_OUTPUT
        #endif
        return fd.col*fd.attenuation;
    #else
        BEFORE_SHADOW
        fd.col.rgb *= fd.lightColor;
        BEFORE_RIMSHADE
        #ifdef BEFORE_BACKLIGHT
            BEFORE_BACKLIGHT
        #endif
        #if defined(VERTEXLIGHT_ON) || defined(WORLD_PROVIDERS) || defined(LIL_PASS_FORWARDADD)
            BEFORE_REFLECTION
            #ifndef LIL_PASS_FORWARDADD
                BEFORE_RIMLIGHT
                BEFORE_EMISSION_1ST
            #else
                BEFORE_DISTANCE_FADE
            #endif
        #else
            clarApplySkinRimSSS(fd,clarUnlitKeep);
        #endif
        #ifdef BEFORE_OUTPUT
            BEFORE_OUTPUT
        #endif
        return float4(fd.col.rgb,fd.attenuation);
    #endif
}
"""

CASES = [
    (0, 'DIRECTIONAL WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG'),
    (1, 'DIRECTIONAL INTERPOLATED_LIGHT_FLAG LIL_OUTLINE'),
    (2, 'DIRECTIONAL SHADOWS_SCREEN WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG'),
    (0, 'SHADOWS_SCREEN DIRECTIONAL'),
    (1, 'SHADOWS_SCREEN UNITY_STEREO_INSTANCING_ENABLED DIRECTIONAL'),
    (2, 'SHADOWS_SCREEN UNITY_SINGLE_PASS_STEREO DIRECTIONAL'),
    (2, 'SHADOWS_SCREEN SHADOWS_SHADOWMASK DIRECTIONAL UNITY_STEREO_INSTANCING_ENABLED'),
    (0, 'DIRECTIONAL'),
    (1, 'DIRECTIONAL STRIPPED'),
    (0, 'SHADOWS_SCREEN LIGHTMAP_ON LIGHTMAP_SHADOW_MIXING'),
    (1, 'SHADOWS_SCREEN LIGHTMAP_ON SHADOWS_SHADOWMASK'),
    (0, 'SHADOWS_SCREEN UNITY_COLORSPACE_GAMMA'),
    (0, 'SHADOWS_SCREEN LIL_OUTLINE'),
    (2, 'SPOT SHADOWS_DEPTH SHADOWS_NATIVE'),
    (1, 'SPOT SHADOWS_DEPTH SHADOWS_NATIVE FORWARD_Z'),
    (0, 'POINT SHADOWS_CUBE SHADOWS_CUBE_IN_DEPTH_TEX'),
    (2, 'POINT_COOKIE SHADOWS_CUBE SHADOWS_CUBE_IN_DEPTH_TEX'),
    (0, 'SPOT SHADOWS_DEPTH SHADOWS_NATIVE LIL_OUTLINE'),
    (0, 'DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON'),
    (2, 'DIRECTIONAL VERTEXLIGHT_ON UNITY_LIGHT_PROBE_PROXY_VOLUME UNITY_STEREO_INSTANCING_ENABLED'),
    (1, 'DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON LIL_OUTLINE'),
    (0, 'DIRECTIONAL VERTEXLIGHT_ON MULTI_LAMP'),
    (0, 'DIRECTIONAL SHADOWS_SCREEN UNITY_LIGHT_PROBE_PROXY_VOLUME BACKLIT'),
    (1, 'DIRECTIONAL BACKLIT FORCE_SCENE'),
    (0, 'POINT MULTI_LAMP'),
    (2, 'SPOT SHADOWS_DEPTH SHADOWS_NATIVE MULTI_LAMP'),
    (0, 'DIRECTIONAL LIL_PASS_FORWARDADD MULTI_LAMP'),
    (0, 'DIRECTIONAL UNITY_LIGHT_PROBE_PROXY_VOLUME WORLD_PROVIDERS'),
    (0, 'DIRECTIONAL VERTEXLIGHT_ON'),
    (1, 'DIRECTIONAL VERTEXLIGHT_ON SHADOWS_SCREEN UNITY_SINGLE_PASS_STEREO'),
    (2, 'DIRECTIONAL VERTEXLIGHT_ON SHADOWS_SCREEN UNITY_STEREO_INSTANCING_ENABLED'),
    (0, 'DIRECTIONAL VERTEXLIGHT_ON WORLD_PROVIDERS'),
    (0, 'DIRECTIONAL VERTEXLIGHT_ON UNITY_COLORSPACE_GAMMA'),
    (1, 'DIRECTIONAL VERTEXLIGHT_ON FORCE_SCENE'),
    (2, 'POINT_COOKIE SHADOWS_CUBE'),
    (0, 'DIRECTIONAL VERTEXLIGHT_ON STRIPPED'),
    (1, 'DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON UNITY_STEREO_MULTIVIEW_ENABLED'),
    (0, 'DIRECTIONAL SHADOWS_SCREEN WORLD_PROVIDERS INTERPOLATED_LIGHT_FLAG'),
    (0, 'DIRECTIONAL SHADOWS_SCREEN VERTEXLIGHT_ON LIL_OUTLINE UNITY_SINGLE_PASS_STEREO'),
    (2, 'POINT SHADOWS_CUBE SHADOWS_CUBE_IN_DEPTH_TEX LIL_OUTLINE'),
]


def source(shader, render, features):
    def read(file):
        return file.read_text(encoding='utf-8-sig')
    def include(name):
        path = shader / name
        data = read(path)
        # The dedicated world case keeps both bundled providers fully dynamic.
        # Other cases model a world with the optional Udon systems off.
        if 'WORLD_PROVIDERS' not in flags:
            for toggle in ('_UdonLightVolumeEnabled', '_Udon_LTCGI_GlobalEnable'):
                data = data.replace(f'uniform float {toggle};', f'static float {toggle} = 0.0;')
        def expand(m):
            child = path.parent / m[1]
            if not child.is_file():  # disabled external AudioLink branch
                return m[0]
            return include(child.relative_to(shader).as_posix()) + f'\n#line {data.count(chr(10),0,m.end())+2} "{name}"'
        return f'\n#line 1 "{name}"\n' + re.sub(r'(?m)^[ \t]*#include "([^"]+)"', expand, data) + '\n'
    flags = set(features.split())
    if flags & {'POINT', 'SPOT', 'POINT_COOKIE', 'LIL_PASS_FORWARDADD'}:
        flags.update(['LIL_PASS_FORWARDADD', 'UNITY_PASS_FORWARDADD'])
    else:
        flags.add('UNITY_PASS_FORWARDBASE')
    if 'FORWARD_Z' not in flags:
        flags.add('UNITY_REVERSED_Z')
    if 'STRIPPED' not in flags:
        flags.update('LIL_FEATURE_SHADOW LIL_FEATURE_RECEIVE_SHADOW LIL_FEATURE_ShadowStrengthMask LIL_FEATURE_SHADOW_3RD'.split())
    defines = f'#define LIL_RENDER {render}\n' + ''.join(f'#define {k} 1\n' for k in sorted(flags))
    common = read(REF / 'lil_common.hlsl')
    structs = re.search(r'struct lilFragData\s*\{.*?\};', common, re.S)[0]+'\n'
    props = include('custom.hlsl') + '\nLIL_CUSTOM_PROPERTIES\nLIL_CUSTOM_TEXTURES\n'
    values = {}
    if 'MULTI_LAMP' in flags:
        values.update(_ClarUnifiedLighting=1, _ClarVertexLightFloor=0.7, _ClarUseMultiLight=1,
                      _ClarAddLightVertexPerPixel=1, _ClarUsePorcelainSkin=1, _ClarSkinMoisture=0.68)
    if 'BACKLIT' in flags:
        values.update(_ClarUnifiedLighting=1, _ClarAdaptiveShadowFill=1, _ClarUseRealtimeGI=1,
                      _ClarBacklitRecovery=0.8, _ClarWorldLightMatch=0.78, _ClarDayShadowRecovery=0.4)
    uniforms = set(re.findall(r'_Clar\w+', props))
    for p in sorted(uniforms & values.keys()):
        props = props.replace('float '+p+';', '') + f'static float {p} = {float(values[p])};\n'
    if 'MULTI_LAMP' in flags:
        props += '#define _VertexLightStrength 0.0\n'
    prelude = PRELUDE
    if 'FORCE_SCENE' in flags:
        prelude = prelude.replace('uint _UdonForceSceneLighting;', '#define _UdonForceSceneLighting 1')
    entry = ENTRY
    if shader == BASE:
        if features not in SIZES and features not in INTERPOLATED:
            raise ValueError("Only unspecialized benchmarks compare against the seed")
        entry = entry.replace('CLARNTOON_', 'NA_').replace('clar', 'na')
    return defines + prelude + structs + props + include('lilCustomShaderInsert.lilblock') + '\n#line 1 "entry"\n' + entry


def check_constants():
    """Evaluate real shader functions on constant inputs with optimized FXC, without a GPU."""
    src = source(ROOT / SHADER, 0, 'DIRECTIONAL VERTEXLIGHT_ON MULTI_LAMP BACKLIT')
    head, modules = src.split('#define _VertexLightStrength 0.0\n')
    modules = modules.split('#line 1 "entry"')[0]
    count = 0

    def expect(ok, detail):
        if not ok:
            raise ValueError(f'HLSL invariant failed: {detail}')

    def probe(body, eye=None, **overrides):
        nonlocal count
        values = dict(_VertexLightStrength=0, _ClarSkinTransmission=0.48, _ClarSkinVelvet=0.32,
                      _MonochromeLighting=0, _ClarDarkShadowLift=0, _LightMaxLimit=1,
                      _LightMinLimit=0, _UdonForceSceneLighting=0, _ClarUseGTTonemap=0,
                      _ClarUseSkinRimSSS=0, _ClarUseGGXSpec=0, _FlipNormal=0, _UseShadow=0)
        values.update(overrides)
        defines = ''.join(f'#define {k} {v}\n' for k, v in values.items())
        fixture = head
        if eye is not None:
            fixture = fixture.replace('float4 unity_StereoScaleOffset[2];',
                'static const float4 unity_StereoScaleOffset[2] = {float4(.5,1,0,0),float4(.5,1,.5,0)};')
            defines += f'#define UNITY_SINGLE_PASS_STEREO 1\n#define unity_StereoEyeIndex {eye}\n'
            defines += '#define LIL_SCREENPARAMS float4(2048,1024,1,1)\n'
        if 'clarBuildVertexLights' in body:
            fixture = fixture.replace(', unity_LightColor[4];',
                '; static const float4 unity_LightColor[4] = {float4(1,0,0,1),float4(0,1,0,1),'
                'float4(0,0,1,1),float4(1,1,1,1)};')
        test_modules = modules
        if '_VRChatMirrorMode' in values:
            test_modules = modules.replace('uniform float _VRChatMirrorMode;', '')
        code = compile_ps(fixture + defines + test_modules + 'float4 main():SV_Target {\n' + body + '\n}')
        # ps_5_0 dcl_globalFlags, dcl_output o0, mov o0.xyzw, l(x,y,z,w), ret
        expect(len(code) == 60 and struct.unpack_from('<4I', code, 24) == (0x08000036, 0x001020f2, 0, 0x4002),
               f'expected a single folded float4 ({len(code)} bytes): {body}')
        count += 1
        return struct.unpack_from('<4f', code, 40)

    scales = probe('return float4(clarBakedCastScale(.499,.25), clarBakedCastScale(.5,.25),'
                   'clarBakedCastScale(.501,.25), clarBakedCastScale(0,.25));')
    expect(scales[0] > scales[1] > scales[2] and scales[0] - scales[2] < .001 and scales[3] == 1,
           ('continuous baked shadow weight', scales))
    for legacy in (0.0, 0.9):
        gain = probe('return float4(clarVertexLightGain(),0,0,1);', _VertexLightStrength=legacy)[0]
        expect(abs(gain - max(legacy, 0.7)) < 1e-6, ('vertex gain', legacy, gain))
    rgb = probe('return float4(clarBudgetAddition(float3(.5,.1,.8),float3(.8,.2,.1),1),1);')
    expect(0 < rgb[0] <= .5 and abs(rgb[0] - 8 * rgb[2]) < 1e-6, ('RGB headroom', rgb))

    # Four reference diffuse RGB inputs with synthetic view angles.
    # This tests the transfer function, not the final composition of each scene.
    def linear(x):
        return ((x / 255 + .055) / 1.055) ** 2.4 if x else 0.0

    def srgb(x):
        return 255 * (1.055 * x ** (1 / 2.4) - .055) if x > .0031308 else 255 * 12.92 * x

    def y(rgb):
        return sum(v * k for v, k in zip(rgb, (.2126, .7152, .0722)))

    for scene, pixel, lit, back in [('class', (204,197,195), .15, .9), ('cool', (201,205,208), .95, .05),
                                    ('warm', (249,213,187), .7, .25), ('black', (0,0,0), 0, 0)]:
        col = tuple(map(linear, pixel))
        body = f'''
        float2 w=clarPorcelainWeights({lit},.22,{back},.6);
        return float4(clarPorcelainChroma(float3{col},float3(.89,.866,.85),w.x,w.y),1);'''
        out = probe(body)[:3]
        delta = srgb(out[0]) - srgb(out[2]) - (pixel[0] - pixel[2])
        expect(abs(y(out) - y(col)) < 2e-6 and min(out) >= 0 and max(out) <= 1, (scene, out))
        expect(out == col if scene == 'black' else 1 < delta < 24, (scene, delta))
        print(f'  {scene} diffuse sample: change in sRGB R-B {delta:+.2f}, |dY|={abs(y(out)-y(col)):.2g}')
    for a in ('1.0', 'float3(.93,.935,.93)'):
        rgb = probe(f'return float4(clarPorcelainChroma(float3(.5,.6,.7),{a},1,1),1);')
        expect(max(abs(x-z) for x,z in zip(rgb, (.5,.6,.7))) < 1e-6, ('neutral white', rgb))

    def recover(key, sky, current, minimum=0, forced=0, direction='float4(0,0,-1,0)'):
        body = f'''
        lilFragData fd=(lilFragData)0;
        fd.N=fd.V=fd.origN=float3(0,0,1); fd.facing=1; fd.albedo=1; fd.col=float4({current},{current},{current},1);
        ClarGIData gi=(ClarGIData)0;
        gi.ambientL0={sky};
        clarApplyRealtimeGIPostShadow(fd,gi,1.0,0.25,0.0);
        return fd.col;'''
        return probe(body, _LightMinLimit=minimum, _UdonForceSceneLighting=forced,
                     _LightColor0=f'float4({key},{key},{key},1)', _WorldSpaceLightPos0=direction)[0]

    expect(recover(0, 0, 0) == 0 and recover(.8, 0, 0) == 0 and recover(0, .08, 0) == 0, 'missing source')
    expect(.05 < recover(.6, .07, .05) < .5 and abs(recover(.6, .07, .8) - .8) < 1e-6, 'shadow deficit')
    expect(abs(recover(0, 0, 0, .055) - .055) < 1e-6 and recover(0, 0, 0, .055, 1) == 0, 'forced floor')
    def near(out, expected, label):
        expect(len(out) == len(expected) and all(abs(x - y) < 2e-6 for x, y in zip(out, expected)), (label, out))

    for index, profile in enumerate(((1, 1), (1.16, 1.18), (.72, .62))):
        near(probe('return float4(clarPenumbraProfile(),clarReceiverSlope(0,0),1);',
                   _ClarPenumbraProfile=index), (*profile,0,1), 'receiver profile')
    near(probe('return float4(clarSafeNormalize(0,float3(0,1,0)),clarSceneFloor());'),
         (0,1,0,0), 'zero vector')
    near(probe('return float4(clarSafeNormalize(float3(3,4,0),float3(0,0,1)),1);'),
         (.6,.8,0,1), 'normalized vector')
    near(probe('return float4(clarIsFinite3(float3(1,2,3)),clarIsFinite3(float3(asfloat(0x7f800000),1,0)),'
               'clarIsFinite4(float4(0,0,asfloat(0x7fc00000),0)),clarFiniteUnit(asfloat(0xff800000)));'),
         (1,0,0,0), 'non-finite lanes')
    near(probe('float3 d=0; float a=0,b=0; clarConsiderContactLight(0,1,d,a,b);'
               'clarConsiderContactLight(float3(0,2,0),.4,d,a,b);'
               'clarConsiderContactLight(float3(1,0,0),.4,d,a,b);return float4(d.xy,a,b);'),
         (0,1,.4,.4), 'stable SSCS tie and invalid direction')
    near(probe('return float4(clarEvaluateGeomericsSH(float3(0,.5,1),0,0,float3(0,0,1),float3(0,0,1)),1);'),
         (0,.5,2,1), 'SH black, isotropic and directional lobes')
    near(probe('return float4(clarEvaluateGeomericsSH(0,0,0,0,0),clarSceneFloor());',
               _LightMinLimit=.4,_UdonForceSceneLighting=1), (0,0,0,0), 'forced world darkness')
    near(probe('return float4(clarApplySoftShoulderColor(float3(.2,.6,1.2),1,.6,0),1);'),
         (.2,.6,.84,1), 'vector shoulder')
    near(probe('return float4(clarEvaluateGTColor(float3(0,.32,.6),1,1,.32,.5,1,1),1);',
               _ClarGTSatProtect=0), (0,.32,.6,1), 'GT anchors')
    near(probe('return float4(clarBudgetAddition(float3(1,0,0),float3(.1,.1,.1),1),1);'),
         (0,0,0,1), 'no headroom')
    near(probe('return float4(clarFinishLighting(1e-8),1);',
               _LightColor0='float4(0,0,0,0)',_AsUnlit=0), (0,0,0,1), 'black frame residue')
    near(probe('return float4(clarFinishLighting(.06),1);',
               _LightColor0='float4(0,0,0,0)',_AsUnlit=0), (.06,.06,.06,1), 'dim frame retained')
    near(probe('return float4(clarHasDepthTex(),clarDepthViewValid(),0,1);',_VRChatMirrorMode=1),
         (0,0,0,1), 'mirror rejection')
    pack = dict(unity_4LightPosX0='float4(1,0,0,0)',unity_4LightPosY0='float4(0,1,0,0)',
                unity_4LightPosZ0='float4(0,0,1,0)',unity_4LightAtten0='float4(0,1,25,2)',
                _ClarAddLightFalloff=.6)
    cache = 'ClarVertexLightCache v=clarBuildVertexLights(0,1);'
    near(probe(cache + 'return float4(v.ray[0].x,v.ray[1].y,v.ray[2].z,length(v.ray[3].xyz));',**pack),
         (1,1,1,0), 'four light directions including coincident position')
    near(probe(cache + 'return float4(v.ray[0].w,v.ray[1].w,v.ray[2].w,v.gain);',**pack),
         (1,1/1.987725,0,.7), 'raw attenuation and floor')
    near(probe(cache + 'return float4(v.color[1].w,clarShapeMultiLightFalloff(v.ray[1].w,.6),'
               'v.color[2].b,v.color[3].g);',**pack),
         ((1/1.987725)**1.63*1.192,)*2 + (1,1), 'shared shaped falloff')
    near(probe('ClarVertexLightCache v=clarBuildVertexLights(0,0); return float4(v.color[0].rgb,v.gain);',**pack),
         (0,0,0,0), 'missing vertex light variant')
    near(probe('return float4(clarIsFinite1(0.0),clarIsFinite1(asfloat(0x80000000u)),'
               'clarIsFinite3(float3(0,-1,0)),clarIsFinite4(float4(0,0,0,0)));'),
         (1,1,1,1), 'both signs of zero')
    near(probe('return float4(clarIsFinite1(asfloat(0xffc12345u)),clarIsFinite1(asfloat(0x7f800000u)),'
               'clarIsFinite1(asfloat(0xff7fffffu)),clarIsFinite1(asfloat(0x7f7fffffu)));'),
         (0,0,1,1), 'negative NaN, infinity and finite extremes')
    expect(recover(.6,.07,0,direction='float4(0,0,0,0)')==0 and
           recover(.6,.07,0,direction='float4(0,0,-1,1)')==0, 'missing or punctual key')
    for eye in (0,1):
        near(probe('return float4(clarClampStereoUV(float2(.5,.5)).x,'
                   'clarIsInsideStereoEyeUV(float2(.5,.5)),clarIsInsideStereoEyeUV(float2(.25,.5)),'
                   'clarIsInsideStereoEyeUV(float2(.75,.5)));',eye=eye),
             (.5 + (2*eye-1)*.55/2048,0,1-eye,eye), 'double-wide bilinear seam')
    near(probe('float3 d=0; float a=0,b=0; clarConsiderContactLight(float3(0,1,0),.7,d,a,b);'
               'clarConsiderContactLight(float3(1,0,0),.71,d,a,b);return float4(d.xy,a,b);'),
         (1,0,.71,.7), 'bright local light overtakes the key')
    near(probe('ClarVRCLVCache c=(ClarVRCLVCache)0; c.baked.L0=.5; float3 z=0,r=0,g=0,b=0;'
               'float w=clarResolveAmbientSH(c,true,z,r,g,b); return float4(z,w);'),
         (0,0,0,0), 'authoritative black volume')
    near(probe('ClarVRCLVCache c=(ClarVRCLVCache)0; c.baked.L0=.5; c.live.weight=.25; c.live.L0=float3(0,1,.5);'
               'float3 z=0,r=0,g=0,b=0; float w=clarResolveAmbientSH(c,false,z,r,g,b); return float4(z,w);'),
         (.375,.625,.5,.25), 'live probe weight counted once')
    near(probe('float3 z=float3(.25,0,1),r=2,g=1,b=-4; clarBoundSH(z,r,g,b); return float4(r.x,g.y,b.z,1);'),
         (.5,0,-2,1), 'signed SH bounds')
    for sss in (0., .65):
        for nl in (-.85,-.06,.48,1.):
            c=probe(f'return clarLocalDiffuse(clarPrepareLocalCurve(.7,.3),{nl},.4);',
                    _ClarAddLightSSS=sss,_ClarAddLightSSSColor='float4(1,.5,.25,1)')
            # Scalar reference, independent of the packed RGB + neutral implementation.
            wrap=.338+(.58-.338)*.3*.72
            power=1.65+(.9-1.65)*.79
            def diffuse(profile):
                t=profile*sss
                w=wrap+t*.46
                u=min(max((nl+w)/(1+w),0),1)
                v=min(max(.25-nl,0),1)
                return min(1, max(u,1e-6)**(power+(max(.72,power*.8)-power)*t)*min(u*1e4,1)
                           + t*v*v*(3-2*v)*.4*.32)
            near(c,tuple(diffuse(p) for p in (1,.5,.25,0)), 'four-lane diffuse')
    return count


def run_case(case):
    render, features = case
    start = time.perf_counter()
    try:
        size = len(compile_ps(source(ROOT / SHADER, render, features)))
        msg = f"{features} = {size:,} B"
        if render == 0 and (features in SIZES or (BASE and features in INTERPOLATED)):
            before = len(compile_ps(source(BASE, render, features))) if BASE else SIZES[features]
            origin = "compiled" if BASE else "recorded"
            msg += f" ({origin} seed {before:,} B, {size / before - 1:+.2%})"
            if size >= before:
                raise ValueError("executable size regression")
        print(f"PASS {render} {msg} [{time.perf_counter()-start:.2f}s]", flush=True)
    except ValueError as exc:
        raise ValueError(f'LIL_RENDER={render} {features}\\n{exc}') from exc


if __name__ == '__main__':
    probes = check_constants()
    print(f'PASS {probes} folded HLSL probes', flush=True)
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(run_case, CASES))
    print(f'PASS {len(CASES)}/{len(CASES)} ps_5_0 /WX, {probes} probes')
