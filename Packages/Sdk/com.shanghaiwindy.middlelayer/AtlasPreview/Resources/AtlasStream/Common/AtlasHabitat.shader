Shader "Hidden/ShanghaiWindy/Atlas/Habitat"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Name "Habitat"
            Cull Off
            ZTest LEqual
            ZWrite On
            HLSLPROGRAM
            #pragma target 3.5
            #pragma only_renderers d3d11 vulkan metal gles3
            #pragma vertex CoverageVertex
            #pragma fragment CoverageFragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            CBUFFER_START(UnityPerMaterial)
            float4 _AtlasWorld;
            float4 _AtlasPage;
            float4 _AtlasBakedStrength;
            float4 _AtlasLightBounds;
            float4 _AtlasLightTexel;
            float4 _AtlasGrassRect;
            float4 _AtlasShadeRect;
            float _AtlasMinNormalY;
            float4 _AtlasEarth;
            CBUFFER_END

            #include "AtlasGround.hlsl"
            #include "AtlasGroundShade.hlsl"

            struct Vertex
            {
                float3 source : POSITION;
                float3 normal : NORMAL;
                uint material : TEXCOORD1;
            };

            struct SamplePoint
            {
                float4 clipPos : SV_POSITION;
                float3 source : TEXCOORD0;
                float slope : TEXCOORD1;
                nointerpolation uint surface : TEXCOORD2;
            };

            struct Coverage
            {
                float4 ground : SV_Target0;
                float4 layers : SV_Target1;
            };

            SamplePoint CoverageVertex(Vertex input)
            {
                SamplePoint result;
                float2 uv = (input.source.xz * float2(1, -1) - _AtlasGrassRect.xy) * _AtlasGrassRect.z;
                // Topmost triangle wins, including non-plantable roads, water and decks.
                const float verticalSpan = 2048;
                float depth = saturate(0.5 + (input.source.y - _AtlasGrassRect.w) / verticalSpan);
                #if !UNITY_REVERSED_Z
                    depth = 1 - depth;
                #endif
                // The corner of the rectangle is the first texel on every API.
                float2 clip = uv * 2 - 1;
                #if UNITY_UV_STARTS_AT_TOP
                    clip.y = -clip.y;
                #endif
                result.clipPos = float4(clip, depth, 1);
                result.source = input.source;
                result.slope = input.normal.y;
                result.surface = input.material;
                return result;
            }

            Coverage CoverageFragment(SamplePoint input)
            {
                Coverage result = (Coverage)0;
                result.ground.x = input.source.y - _AtlasGrassRect.w;
                const uint terrain = 0;
                if (input.surface != terrain)
                    return result;

                float2 meters = input.source.xz;
                float2 local = (meters - _AtlasPage.xy) / _AtlasWorld.y;
                float2 uv = AtlasPageUV(local, _AtlasPage.z);
                GroundStamp ground = SampleGroundStamp(meters * float2(1, -1));
                float4 marks = LocalContact(AtlasContactAt(local), ground);
                float4 color = SAMPLE_TEXTURE2D(_AtlasColor, sampler_AtlasColor, uv);
                float4 mixWeights = SAMPLE_TEXTURE2D(_AtlasWeights, sampler_AtlasColor, uv);
                float2 light = AtlasGroundLightAt(meters);
                float field = abs(color.a * 255 - 128) / 127;
                float slope = smoothstep(_AtlasMinNormalY, _AtlasMinNormalY + 0.12, input.slope);
                float bare = max(saturate(marks.r + 0.5 * marks.g), smoothstep(0.08, 0.68, field));
                bare = max(bare, smoothstep(0.37, 0.68, dot(mixWeights, _AtlasEarth)));
                float quality = slope * (1 - bare) * (1 - 0.7 * marks.b);
                float brightness = dot(color.rgb, float3(0.2126, 0.7152, 0.0722));
                result.ground = float4(input.source.y - _AtlasGrassRect.w, light, brightness);
                result.layers = mixWeights * quality;
                return result;
            }
            ENDHLSL
        }
    }
}
