Shader "Hidden/ShanghaiWindy/Atlas/Sky"
{
    Properties
    {
        [NoScaleOffset] _AtlasClouds("Clouds", 2D) = "white" {}
    }
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Opaque" "Queue" = "Transparent-499" }
        Pass
        {
            Name "Sky"
            Tags { "LightMode" = "UniversalForward" }
            Cull Off
            ZWrite Off
            ZTest LEqual
            HLSLPROGRAM
            #pragma target 3.5
            #pragma only_renderers d3d11 vulkan metal gles3
            #pragma vertex SkyVertex
            #pragma fragment SkyFragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            CBUFFER_START(UnityPerMaterial)
            float4 _AtlasSky;
            #include "AtlasLookMembers.hlsl"
            float4 _AtlasSun;
            CBUFFER_END

            #include "AtlasSkyDome.hlsl"

            struct Rays
            {
                float4 clipPos : SV_POSITION;
                float3 direction : TEXCOORD0;
            };

            Rays SkyVertex(float3 vertex : POSITION)
            {
                Rays output;
                output.clipPos = float4(vertex.xy, UNITY_RAW_FAR_CLIP_VALUE, 1);
                float3 view = mul(UNITY_MATRIX_I_P, float4(vertex.xy, 0.5, 1)).xyz;
                output.direction = mul((float3x3)UNITY_MATRIX_I_V, view);
                return output;
            }

            half4 SkyFragment(Rays input) : SV_Target
            {
                return half4(AtlasFinite(AtlasSkyRadiance(AtlasSafeDirection(input.direction))), 1);
            }
            ENDHLSL
        }
    }
}
