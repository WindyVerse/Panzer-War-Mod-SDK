Shader "Hidden/ShanghaiWindy/Atlas/Resolve"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Name "Resolve"
            Cull Off ZWrite Off ZTest Always

            HLSLPROGRAM
            #pragma target 4.5
            #pragma only_renderers d3d11 vulkan metal
            #pragma vertex Vert
            #pragma fragment ResolveFragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"
            #include "Packages/com.unity.render-pipelines.core/Runtime/Utilities/Blit.hlsl"
            #include "../Shared/AtlasLattice.hlsl"
#include "../Common/AtlasOutput.hlsl"
            #include "../Shared/AtlasDaylightModel.hlsl"
            #include "../Shared/AtlasSurfaceModel.hlsl"
            #include "../Shared/AtlasShadingModel.hlsl"

            float4 _AtlasWater;
            float4 _BlitTexture_TexelSize;

            float4 ResolveTexel(int2 cell)
            {
                return LOAD_TEXTURE2D_X(_BlitTexture, cell);
            }

            float3 ResolveColor(float2 uv)
            {
                return SAMPLE_TEXTURE2D_X_LOD(_BlitTexture, sampler_LinearClamp, uv, 0).rgb;
            }

            float ResolveRange(int2 cell)
            {
                return LinearEyeDepth(LOAD_TEXTURE2D_X(_CameraDepthTexture, cell).r, _ZBufferParams);
            }

            #include "../Shared/AtlasResolveModel.hlsl"

            float4 ResolveFragment(Varyings input) : SV_Target
            {
                // Rows of the view matrix, with Z turned to the south of the map.
                const float3 toMap = float3(1, 1, -1);
                float2 slope = 1 / abs(float2(UNITY_MATRIX_P._m00, UNITY_MATRIX_P._m11));
                ResolveView view;
                view.eye = GetCameraPositionWS() * toMap;
                view.forward = -UNITY_MATRIX_V[2].xyz * toMap;
                view.across = UNITY_MATRIX_V[0].xyz * toMap * slope.x;
                view.along = UNITY_MATRIX_V[1].xyz * toMap * slope.y;
                view.pixel = _BlitTexture_TexelSize.xy;
                view.focal = 0.5 * _BlitTexture_TexelSize.w / slope.y;
                view.water = _AtlasWater.rgb;
                int2 cell = int2(input.texcoord * _BlitTexture_TexelSize.zw);
                float3 color = SmoothEdges(input.texcoord, view.pixel, true);
                return float4(AtlasFinite(FinishPixel(view, color, cell, true)), 1);
            }
            ENDHLSL
        }
    }
}
