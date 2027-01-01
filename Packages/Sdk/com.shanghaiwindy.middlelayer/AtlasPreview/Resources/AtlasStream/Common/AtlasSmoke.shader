Shader "Hidden/ShanghaiWindy/Atlas/Smoke"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Transparent" "Queue" = "Transparent" }
        Pass
        {
            Name "Smoke"
            Tags { "LightMode" = "UniversalForward" }
            Blend One OneMinusSrcAlpha
            ZWrite Off
            ZTest LEqual
            Cull Off

            HLSLPROGRAM
            #pragma target 3.5
            #pragma only_renderers d3d11 vulkan metal gles3
            #pragma vertex SmokeVertex
            #pragma fragment SmokeFragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            CBUFFER_START(UnityPerMaterial)
            float4 _AtlasWorld;
            float4 _AtlasHaze;
            float4 _AtlasWater;
            #include "AtlasLightingMembers.hlsl"
            float4 _AtlasSmoke;
            float _AtlasTime;
            float _AtlasNoiseScale;
            CBUFFER_END

            #include "AtlasClipSpace.hlsl"
            #include "AtlasNoise.hlsl"
            #include "AtlasAtmosphere.hlsl"
            #include "../Shared/AtlasSurfaceModel.hlsl"

            struct Billow
            {
                float3 source : POSITION;
                float4 cornerPhase : TEXCOORD0;
                float4 shape : TEXCOORD1;
            };

            struct Varyings
            {
                float4 clipPos : SV_POSITION;
                float4 noiseUv : TEXCOORD0;
                float3 state : TEXCOORD1;
            };

            Varyings SmokeVertex(Billow input)
            {
                float phase = input.cornerPhase.z + input.shape.w * 0.371;
                float age = frac(phase + _AtlasTime / _AtlasSmoke.w);
                float life = smoothstep(0, 0.12, age) * (1 - smoothstep(0.44, 1, age));
                float seed = input.cornerPhase.w;
                float2 wind = _AtlasWind.xy;
                float radius = input.shape.y * (0.33 + 1.24 * age);
                float3 centre = input.source;
                centre.y += input.shape.x * age;
                centre.xz += wind * (_AtlasWind.z * _AtlasSmoke.w * age * age);
                centre.xz += float2(-wind.y, wind.x) * (sin(seed * 3.2 + age * 5) * radius * 0.27);

                float3 right = UNITY_MATRIX_I_V._m00_m10_m20;
                float3 up = UNITY_MATRIX_I_V._m01_m11_m21;
                float2 corner = input.cornerPhase.xy;
                float3 world = centre + (corner.x * right + corner.y * up * 1.3) * radius;
                float3 eye = GetCameraPositionWS() - centre;
                float visible = AtlasVisibility(centre, eye) * smoothstep(0.20, 0.95, length(eye) / radius);

                Varyings output;
                output.clipPos = AtlasWorldToClip(world);
                output.noiseUv = float4(corner, corner * 1.4 + float2(seed * 5.2, seed - age * 1.6));
                output.state = float3(age, life * visible * input.shape.z, dot(AtlasSafeDirection(_AtlasSun.xyz), right));
                return output;
            }

            half4 SmokeFragment(Varyings input) : SV_Target
            {
                float2 p = input.noiseUv.zw;
                float coarse = WeatherNoise(p);
                float fine = WeatherNoise(AcrossWind(p) * 2.45 + coarse);
                float whorls = WeatherNoise(p * 5.13 + fine * 1.8);
                float density = 0.51 * coarse + 0.31 * fine + 0.18 * whorls;
                float radial = dot(input.noiseUv.xy, input.noiseUv.xy);
                float profile = saturate(1 - radial + (density - 0.5) * 0.78);
                float opacity = smoothstep(0, 0.82, profile) * (1 - smoothstep(0.65, 1, radial));
                opacity *= input.state.y * smoothstep(0.11, 0.75, density);
                float rim = saturate(dot(input.noiseUv.xy, float2(input.state.z, 0.75)));
                float3 color = _AtlasSmoke.rgb * (0.56 + 0.48 * density + input.state.x * 0.82);
                color *= lerp(1, max(0.05, _AtlasAmbientSky.rgb), _AtlasShadows.z);
                color = lerp(color, _AtlasSky.rgb, rim * 0.22 + (1 - profile) * 0.08);
                return half4(AtlasFinite(color * opacity), opacity);
            }
            ENDHLSL
        }
    }
}
