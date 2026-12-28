//------------------------------------------------------------------------------------------------------------------------------
// ClarGI Probe -> 4x1 SH Integrator for Unity CustomRenderTexture (Double-Buffered VRChat World Production Shader)
// Strictly implements Unity's CustomRenderTextureVertexShader + _SelfTexture2D contract so VRChat Worlds SDK3 + UdonSharp
// can temporally smooth the live 32x32 HDR cubemap into a 4x1 RGBAHalf SH texture with zero CPU readback!
//------------------------------------------------------------------------------------------------------------------------------
Shader "ClarNToon/World/ClarGI ProbeToSH (CustomRenderTexture)"
{
    Properties
    {
        _ProbeCube ("Live Probe Cubemap", Cube) = "" {}
        _TemporalLerp ("Temporal Blend (1 = instant)", Range(0.01, 1.0)) = 0.25
        _Gain ("Probe Radiance Gain", Range(0.0, 4.0)) = 1.15
    }

    SubShader
    {
        Cull Off ZWrite Off ZTest Always

        Pass
        {
            Name "Update"

            HLSLPROGRAM
            #pragma vertex CustomRenderTextureVertexShader
            #pragma fragment clarGIFragCRT
            #pragma target 3.5
            #include "UnityCustomRenderTexture.cginc"
            #include "ClarGI_ProbeSHCore.hlsl"

            float _TemporalLerp;

            float4 clarGIFragCRT(v2f_customrendertexture IN) : SV_Target
            {
                float2 uv = IN.globalTexcoord.xy;
                float4 current = clarIntegrateProbeSHSlot(uv.x);

                if (_TemporalLerp >= 0.999)
                {
                    return current;
                }

                float4 prev = tex2D(_SelfTexture2D, uv);
                if (!clarProbeIsFinite4(prev))
                {
                    return current;
                }
                return lerp(prev, current, saturate(_TemporalLerp));
            }
            ENDHLSL
        }
    }
}
