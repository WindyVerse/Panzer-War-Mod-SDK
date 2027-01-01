Shader "Hidden/ShanghaiWindy/Atlas/GroundShade"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Name "GroundShade"
            ZWrite Off
            ZTest Always
            Cull Off
            Blend One One
            BlendOp Max
            HLSLPROGRAM
            #pragma target 4.5
            #pragma only_renderers d3d11 vulkan metal
            #pragma vertex ProjectCaster
            #pragma fragment ShadeFootprint
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "AtlasGpuPlacement.hlsl"

            CBUFFER_START(UnityPerMaterial)
            float4 _AtlasShadeRect;
            float3 _AtlasLightVector;
            uint _AtlasPlacementFirst;
            uint _AtlasTreeStart;
            CBUFFER_END

            StructuredBuffer<float4> _AtlasSpheres;
            StructuredBuffer<float4> _AtlasDimensions; // half size, share of the shade

            struct Varyings
            {
                float4 clipPos : SV_POSITION;
                float2 local : TEXCOORD0;
                nointerpolation float4 sizeTree : TEXCOORD1;
                nointerpolation float4 cast : TEXCOORD2;
            };

            Varyings ProjectCaster(uint vertexID : SV_VertexID, uint instanceID : SV_InstanceID)
            {
                const float2 corners[6] = {
                    float2(-1, -1), float2(-1, 1), float2(1, 1),
                    float2(1, 1), float2(1, -1), float2(-1, -1)
                };
                uint id = _AtlasPlacementFirst + instanceID;
                float4 sphere = _AtlasSpheres[id];
                if (sphere.w <= 0)
                {
                    Varyings hidden = (Varyings)0;
                    hidden.clipPos = float4(2, 2, 0, 1);
                    return hidden;
                }
                Placement item = FetchPlacement(id);
                float2 centre = sphere.xz;
                float4 dimensions = _AtlasDimensions[FetchModel(id)];
                float3 size = dimensions.xyz * item.scale;
                float3 xAxis = RotatePlacement(float3(1, 0, 0), item.rotation);
                float2 axis = xAxis.xz * float2(1, -1);
                axis *= rsqrt(max(0.0001, dot(axis, axis)));
                float2 crossAxis = float2(-axis.y, axis.x);

                // Limit the length of a projected silhouette at grazing sun.
                const float lowSun = 0.24;
                const float maximumLength = 28;
                float height = 2 * size.y;
                float2 light = float2(dot(_AtlasLightVector.xz, axis), dot(_AtlasLightVector.xz, crossAxis));
                float2 cast = -light * min(maximumLength, height / max(lowSun, _AtlasLightVector.y));
                float canopy = instanceID >= _AtlasTreeStart ? 1 : 0;
                // A fence or lamppost may be much narrower than a texel.
                // Scale its contribution before inflating to raster width.
                const float minimumHeight = 0.16;
                const float fullHeight = 1.6;
                const float maximumSoftness = 1.6;
                float shortSide = 2 * min(size.x, size.z);
                float footprint = saturate(shortSide / _AtlasShadeRect.w);
                float density = dimensions.w * smoothstep(minimumHeight, fullHeight, height);
                density *= lerp(0.20, 1, footprint);
                float penumbra = max(_AtlasShadeRect.w, min(maximumSoftness, height * 0.14));
                float2 reach = size.xz + abs(cast) * 0.5 + penumbra * 1.5;
                float2 local = cast * 0.5 + reach * corners[vertexID];
                float2 pos = centre + local.x * axis + local.y * crossAxis;
                float2 uv = (pos - _AtlasShadeRect.xy) * _AtlasShadeRect.z;

                Varyings output;
                output.clipPos = float4(uv * float2(2, -2) + float2(-1, 1), 0.5, 1);
                output.local = local;
                output.sizeTree = float4(max(size.xz, _AtlasShadeRect.w * 0.35), penumbra, canopy);
                output.cast = float4(cast, density, smoothstep(0.02, lowSun, _AtlasLightVector.y));
                return output;
            }

            // Red is contact occlusion. Green is the soft extension of the
            // direct shadow. Maximum blending keeps overlapping trees stable.
            half4 ShadeFootprint(Varyings input) : SV_Target
            {
                float2 size = input.sizeTree.xy;
                float penumbra = input.sizeTree.z;
                bool tree = input.sizeTree.w > 0;
                float2 local = input.local;
                float2 cast = input.cast.xy;
                float2 direction = cast / size;
                float along = dot(local / size, direction) / max(0.001, dot(direction, direction));
                float2 crown = local - cast * clamp(along, 0.38, 0.82);
                float2 swept = local - cast * saturate(along);
                float root, shadow;
                if (tree)
                {
                    float canopy = length(crown / size);
                    root = 0.27 * (1 - smoothstep(0.03, 1.2, length(local / size)));
                    shadow = 0.50 * (1 - smoothstep(0.5, 1.02, canopy));
                }
                else
                {
                    float2 edge = abs(local) - size;
                    float2 projected = abs(swept) - size * 0.94;
                    root = 0.46 * (1 - smoothstep(-penumbra * 0.33, penumbra, max(edge.x, edge.y)));
                    shadow = 0.57 * (1 - smoothstep(-penumbra, penumbra, max(projected.x, projected.y)));
                }
                return half4(root, shadow * input.cast.w, 0, 0) * input.cast.z;
            }
            ENDHLSL
        }
    }
}
