Shader "Hidden/ShanghaiWindy/Atlas/RoadMask"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Name "RoadMask"
            ZWrite Off
            ZTest Always
            Cull Off
            ColorMask BA
            Blend One One
            BlendOp Max
            HLSLPROGRAM
            #pragma target 4.5
            #pragma only_renderers d3d11 vulkan metal
            #pragma vertex RoadVertex
            #pragma fragment RoadFragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            CBUFFER_START(UnityPerMaterial)
            float4 _AtlasShadeRect;
            float4 _AtlasAuthoredBounds;
            CBUFFER_END

            // AtlasCorridor uses 24 bytes on all three backends.
            struct Corridor
            {
                float2 start;
                float2 finish;
                float width;
                uint kind;
            };
            StructuredBuffer<Corridor> _AtlasCorridors;

            struct Varyings
            {
                float4 clipPos : SV_POSITION;
                float2 source : TEXCOORD0;
                float2 local : TEXCOORD1;
                nointerpolation float3 lane : TEXCOORD2;
            };

            Varyings RoadVertex(uint vertexID : SV_VertexID, uint instanceID : SV_InstanceID)
            {
                const float2 corners[6] = {
                    float2(-1, -1), float2(-1, 1), float2(1, 1),
                    float2(1, 1), float2(1, -1), float2(-1, -1)
                };
                const uint trackKind = 4;
                Corridor path = _AtlasCorridors[instanceID];
                float2 delta = path.finish - path.start;
                float lengthMeters = length(delta);
                float2 axis = lengthMeters > 0.001 ? delta / lengthMeters : float2(1, 0);
                float2 crossAxis = float2(-axis.y, axis.x);
                float radius = path.width * 0.5;
                float halfLength = lengthMeters * 0.5;
                float2 reach = float2(halfLength, 0) + radius + _AtlasShadeRect.w;
                float2 local = corners[vertexID] * reach;
                float2 source = path.start + axis * (local.x + halfLength) + crossAxis * local.y;
                float2 world = source * float2(1, -1);
                float2 uv = (world - _AtlasShadeRect.xy) * _AtlasShadeRect.z;

                Varyings output;
                output.clipPos = float4(uv * float2(2, -2) + float2(-1, 1), 0.5, 1);
                output.source = source;
                output.local = local;
                output.lane = float3(halfLength, radius, path.kind == trackKind ? 1 : 0.58);
                return output;
            }

            half4 RoadFragment(Varyings input) : SV_Target
            {
                if (all(input.source >= _AtlasAuthoredBounds.xy) && all(input.source <= _AtlasAuthoredBounds.zw))
                    discard;
                // Match stream/contact.cpp. A capsule closes joints and smooths
                // the ends. Maximum blending never doubles the mark at a bend.
                const float rutRadiusFraction = 0.38;
                const float rutHalfWidth = 0.21;
                float2 offset = float2(max(0, abs(input.local.x) - input.lane.x), input.local.y);
                float distanceToPath = length(offset);
                float radius = input.lane.y;
                float filterWidth = 0.65 * _AtlasShadeRect.w;
                float road = 1 - smoothstep(radius - filterWidth, radius + filterWidth, distanceToPath);
                float wheel = abs(distanceToPath - radius * rutRadiusFraction);
                float rut = 1 - smoothstep(0, rutHalfWidth + filterWidth, wheel);
                return half4(0, 0, road, input.lane.z * rut * road);
            }
            ENDHLSL
        }
    }
}
