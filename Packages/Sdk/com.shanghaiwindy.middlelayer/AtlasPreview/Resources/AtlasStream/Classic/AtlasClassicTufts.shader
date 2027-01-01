Shader "Hidden/ShanghaiWindy/Atlas/ClassicTufts"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Name "Tufts"
            Cull Off
            ZTest Always
            ZWrite Off
            HLSLPROGRAM
            #pragma target 3.5
            #pragma only_renderers d3d11 vulkan metal gles3
            #pragma vertex MapVertex
            #pragma fragment ChooseTuft
            #include "Packages/com.unity.render-pipelines.core/ShaderLibrary/Common.hlsl"
            #include "../Common/AtlasTuftChoice.hlsl"
            #include "AtlasTuftMap.hlsl"

            struct TuftTexels
            {
                float4 growth : SV_Target0;
                float4 kind : SV_Target1;
            };

            float4 MapVertex(uint vertexID : SV_VertexID) : SV_POSITION
            {
                return GetFullScreenTriangleVertexPosition(vertexID);
            }

            TuftTexels ChooseTuft(float4 pixel : SV_POSITION)
            {
                TuftTexels empty = (TuftTexels)0;
                int seed = int(_AtlasTuftLattice.w);
                int2 cell = int2(_AtlasTuftLattice.xy) + int2(pixel.xy);
                float2 key = CellKey(cell, seed);
                float2 jitter = CellJitter(key);
                float2 xz = CellRoot(cell, jitter, _AtlasTuftLattice.z);
                float2 uv = (xz - _AtlasGrassRect.xy) * _AtlasGrassRect.z;
                if (any(uv <= 0) || any(uv >= 1))
                    return empty;

                float4 layers = HabitatLayers(uv);
                if (!Suitable(layers))
                    return empty;
                int species = SpeciesAt(key, xz, layers, seed);
                float scale = TuftScale(key);
                if (species == NoSpecies || !Fits(uv, PlantClearance(_AtlasPlant[species], _AtlasWindReach) * scale))
                    return empty;

                float4 ground = _AtlasHabitat.SampleLevel(sampler_AtlasHabitat, uv, 0);
                float3 root = float3(xz.x, ground.x, xz.y);
                Tuft tuft = GrowTuft(species, root, scale, key, jitter.y, ground);
                TuftTexels result;
                result.growth = float4(tuft.root.y, tuft.scale, tuft.light);
                result.kind = float4(float3(species, (tuft.palette >> 8) & 255u, (tuft.palette >> 16) & 255u) / 255,
                                     tuft.angle / FullTurn);
                return result;
            }
            ENDHLSL
        }
    }
}
