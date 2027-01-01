Shader "Hidden/ShanghaiWindy/Atlas/Occluder"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Name "Occluder"
            Cull Off
            ZWrite On
            ZTest LEqual
            ColorMask R
            HLSLPROGRAM
            #pragma target 4.5
            #pragma only_renderers d3d11 vulkan metal
            #pragma vertex DepthVertex
            #pragma fragment DepthFragment

            #include "AtlasGpuPlacement.hlsl"

            float4x4 _AtlasDepthMatrix;
            StructuredBuffer<uint> _AtlasOccluderIndices;
            int _AtlasOccluderStart;

            struct Varyings
            {
                float4 position : SV_Position;
                float eyeDepth : TEXCOORD0;
            };

            Varyings DepthVertex(float3 position : POSITION, uint id : SV_InstanceID)
            {
                uint index = _AtlasOccluderIndices[_AtlasOccluderStart + id];
                Placement item = FetchPlacement(index);
                float3 local = RotatePlacement(position, item.rotation);
                float3 world = (local * item.scale + item.position) * float3(1, 1, -1);
                Varyings output;
                output.position = mul(_AtlasDepthMatrix, float4(world, 1));
                output.eyeDepth = output.position.w;
                return output;
            }

            float DepthFragment(Varyings input) : SV_Target
            {
                return input.eyeDepth;
            }
            ENDHLSL
        }
    }
}
