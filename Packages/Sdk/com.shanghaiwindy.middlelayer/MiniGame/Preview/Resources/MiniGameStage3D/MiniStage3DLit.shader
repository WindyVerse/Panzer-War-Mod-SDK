// Mini-game 3D stage surfaces (MiniStage3D): base colour lit by the stage's own sun, fill and sky/ground ambient,
// with linear distance fog. The stage sets the _MiniStage3D* globals before its camera renders; scene lights,
// shadows and lightmaps are not used. Every pack material is drawn with this shader.
Shader "WindyVerse/MiniStage3D/Lit"
{
    Properties
    {
        _BaseColor ("Base Color", Color) = (1, 1, 1, 1)
    }

    SubShader
    {
        Tags { "RenderType" = "Opaque" "RenderPipeline" = "UniversalPipeline" "Queue" = "Geometry" }

        Pass
        {
            Tags { "LightMode" = "UniversalForward" }
            Cull Back
            ZWrite On

            HLSLPROGRAM
            #pragma vertex Vertex
            #pragma fragment Fragment
            #pragma target 3.0
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.core/ShaderLibrary/Color.hlsl"

            CBUFFER_START(UnityPerMaterial)
                half4 _BaseColor;
            CBUFFER_END

            float4 _MiniStage3DSunDirection;
            half4 _MiniStage3DSunColor;
            float4 _MiniStage3DFillDirection;
            half4 _MiniStage3DFillColor;
            half4 _MiniStage3DSky;
            half4 _MiniStage3DGround;
            half4 _MiniStage3DFogColor;
            float4 _MiniStage3DFog;

            struct Attributes
            {
                float4 positionOS : POSITION;
                half4 color : COLOR;
                float3 normalOS : NORMAL;
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float3 normalWS : TEXCOORD0;
                float3 positionWS : TEXCOORD1;
                half3 tint : TEXCOORD2;
            };

            Varyings Vertex(Attributes input)
            {
                Varyings output;
                float3 positionWS = TransformObjectToWorld(input.positionOS.xyz);
                output.positionWS = positionWS;
                // MiniGameScene3D stores glTF vertex colors in gamma space. Uncolored shapes
                // have no color stream and can arrive as either white or zero on different APIs.
                half3 tint = any(input.color.rgb) ? input.color.rgb : half3(1, 1, 1);
                #if !defined(UNITY_COLORSPACE_GAMMA)
                    tint = SRGBToLinear(tint);
                #endif
                output.tint = tint;
                output.positionCS = TransformWorldToHClip(positionWS);
                output.normalWS = TransformObjectToWorldNormal(input.normalOS);
                return output;
            }

            half4 Fragment(Varyings input) : SV_Target
            {
                float3 normal = normalize(input.normalWS);
                half3 ambient = lerp(_MiniStage3DGround.rgb, _MiniStage3DSky.rgb, saturate(normal.y * 0.5 + 0.5));
                half3 light = ambient;
                light += _MiniStage3DSunColor.rgb * saturate(dot(normal, _MiniStage3DSunDirection.xyz));
                light += _MiniStage3DFillColor.rgb * saturate(dot(normal, _MiniStage3DFillDirection.xyz));
                half3 color = _BaseColor.rgb * light * input.tint;
                float distance = length(input.positionWS - _WorldSpaceCameraPos);
                float fog = saturate((distance - _MiniStage3DFog.x) * _MiniStage3DFog.y) * _MiniStage3DFog.z;
                color = lerp(color, _MiniStage3DFogColor.rgb, fog);
                return half4(color, 1);
            }
            ENDHLSL
        }
    }
}
