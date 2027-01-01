Shader "Hidden/ShanghaiWindy/Atlas/Skybox"
{
    // The sky of AtlasSky.shader as RenderSettings.skybox of a battle map, so URP draws it once in its skybox pass
    // and reflection probes see it.
    Properties
    {
        [NoScaleOffset] _AtlasClouds("Clouds", 2D) = "white" {}
    }
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Background" "Queue" = "Background" "PreviewType" = "Skybox" }
        Pass
        {
            Name "Skybox"
            Cull Off
            ZWrite Off
            HLSLPROGRAM
            #pragma target 3.5
            #pragma only_renderers d3d11 vulkan metal gles3
            #pragma vertex SkyboxVertex
            #pragma fragment SkyboxFragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            CBUFFER_START(UnityPerMaterial)
            float4 _AtlasSky;
            #include "AtlasLookMembers.hlsl"
            float4 _AtlasSun;
            float4 _AtlasHorizonFog; // linear scene fog colour, 1 / sine of the band it fills above the horizon
            CBUFFER_END

            #include "AtlasSkyDome.hlsl"

            struct Dome
            {
                float4 clipPos : SV_POSITION;
                float3 direction : TEXCOORD0;
            };

            Dome SkyboxVertex(float3 vertex : POSITION)
            {
                Dome output;
                output.clipPos = TransformObjectToHClip(vertex);
                output.direction = vertex;
                return output;
            }

            half4 SkyboxFragment(Dome input) : SV_Target
            {
                float3 ray = AtlasSafeDirection(input.direction);
                float3 sky = AtlasSkyRadiance(ray);
                // The far ground ends in the scene's fog colour, so the sky starts there too.
                if (_AtlasHorizonFog.w > 0)
                    sky = lerp(_AtlasHorizonFog.rgb, sky, saturate(ray.y * _AtlasHorizonFog.w));
                return half4(AtlasFinite(sky), 1);
            }
            ENDHLSL
        }
    }
}
