// Generated from VehicleCockpit.windyshader by RuntimeSupportExport. Do not edit.
Shader "WindyVerse/Vehicle/Cockpit"
{
    Properties
    {
        [MainTexture][NoScaleOffset]_BaseMap ("Base Map", 2D) = "white" {}
        [MainColor]_BaseColor ("Base Color", Color) = (1, 1, 1, 1)
        [NoScaleOffset]_BumpMap ("Normal Map", 2D) = "bump" {}
        [NoScaleOffset]_MaskMap ("Mask Map (R metallic, G occlusion, A smoothness)", 2D) = "white" {}
        [Toggle] _HasMaps ("Has Normal And Mask", Float) = 0
        _Cutoff ("Alpha Clip", Float) = 0
        [Enum(UnityEngine.Rendering.BlendMode)] _SrcBlend ("Source Blend", Float) = 1
        [Enum(UnityEngine.Rendering.BlendMode)] _DstBlend ("Destination Blend", Float) = 0
        [Toggle] _ZWrite ("Depth Write", Float) = 1
        _Glow ("Own Light", Range(0, 1)) = 0
        [Enum(UnityEngine.Rendering.CompareFunction)] _ZTest ("Depth Test", Float) = 4
        [Enum(UnityEngine.Rendering.CompareFunction)] _StencilComp ("Sight Stencil Test", Float) = 8
        [Enum(UnityEngine.Rendering.StencilOp)] _StencilPass ("Sight Stencil Write", Float) = 0
        _ColorMask ("Color Mask", Float) = 15
        // Moves the maps along U and V: a counter drum's digits (FlightCockpitInstrumentComponent).
        [HideInInspector] _UVOffset ("UV Offset", Vector) = (0, 0, 0, 0)
    }
    HLSLINCLUDE
#line 4 "Packages/com.shanghaiwindy.middlelayer/Shader/Common/WindyCommon.windyshaderinc"
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"

        #define WINDY_URP 1

        #define WINDY_ObjectToWorld(positionOS) TransformObjectToWorld(positionOS)
        #define WINDY_ObjectToWorldNormal(normalOS) TransformObjectToWorldNormal(normalOS)
        #define WINDY_WorldToHClip(positionWS) TransformWorldToHClip(positionWS)
        #define WINDY_ObjectToHClip(positionOS) TransformObjectToHClip(positionOS)
        #define WINDY_ViewVector(positionWS) (_WorldSpaceCameraPos.xyz - (positionWS))
        #define WINDY_AbsolutePositionWS(positionWS) (positionWS)
        #define WINDY_ScreenSize (_ScreenParams.xy)
        #define WINDY_SceneEyeDepth(positionCS) LinearEyeDepth(LoadSceneDepth(uint2((positionCS).xy)), _ZBufferParams)
        // Soft edges against the scene (particle / depth fades): SceneDepth says whether the depth texture exists
        // this frame and the player wants them; off = skip the read and keep the raw alpha.
        float _WindySoftParticles;
        #define WINDY_SOFT_PARTICLES (_WindySoftParticles > 0.5)
        // URP renders in unexposed linear, so both of these fold away.
        #define WINDY_Exposure (half(1.0))
        #define WINDY_DeExposure (half(1.0))

        // Same contract as UNITY_FOG_COORDS/TRANSFER/APPLY; no-ops on HDRP, so
        // callers never touch the fog field or wrap fog in #if themselves.
        #define WINDY_FOG_COORDS(idx) half fogFactor : TEXCOORD##idx;
        #define WINDY_TRANSFER_FOG(output, clipPos) output.fogFactor = half(ComputeFogFactor((clipPos).z))
        #define WINDY_APPLY_FOG(input, color) color = MixFog(color, input.fogFactor)
        // Blend modes other than alpha have their own "invisible" colour, and
        // lerping them toward the fog colour brightens or darkens instead of
        // hiding: additive fades to black, multiply fades to white.
        #define WINDY_APPLY_FOG_TO(input, color, target) color = MixFogColor(color, target, input.fogFactor)
#line 10 "Packages/com.shanghaiwindy.middlelayer/Shader/Common/WindyLit.windyshaderinc"
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
        // SampleSH9 home; URP 17 no longer pulls it in through Lighting.hlsl.
        #include "Packages/com.unity.render-pipelines.core/ShaderLibrary/SphericalHarmonics.hlsl"

        // Set by ShadowUtils.SetupShadowCasterConstantBuffer, not per material.
        float3 _LightDirection;
        float3 _LightPosition;

        // ShadowCaster vertex math; the pass supplies _CASTING_PUNCTUAL_LIGHT_SHADOW
        // via multi_compile_vertex.
        float4 WindyShadowCasterPositionCS(float3 positionOS, float3 normalOS)
        {
            float3 positionWS = TransformObjectToWorld(positionOS);
            float3 normalWS = TransformObjectToWorldNormal(normalOS);

            #if defined(_CASTING_PUNCTUAL_LIGHT_SHADOW)
            float3 lightDirectionWS = normalize(_LightPosition - positionWS);
            #else
            float3 lightDirectionWS = _LightDirection;
            #endif

            float4 positionCS = TransformWorldToHClip(ApplyShadowBias(positionWS, normalWS, lightDirectionWS));
            #if UNITY_REVERSED_Z
            positionCS.z = min(positionCS.z, UNITY_NEAR_CLIP_VALUE);
            #else
            positionCS.z = max(positionCS.z, UNITY_NEAR_CLIP_VALUE);
            #endif
            return positionCS;
        }

        // URP 17 removed SampleSH(normal); evaluate the object probe directly.
        half3 WindyAmbientSH(half3 normalWS)
        {
            real4 sh[7] = { unity_SHAr, unity_SHAg, unity_SHAb, unity_SHBr, unity_SHBg, unity_SHBb, unity_SHC };
            return half3(max(real3(0.0, 0.0, 0.0), SampleSH9(sh, real3(normalWS))));
        }
#line 34 "Packages/com.shanghaiwindy.middlelayer/Shader/Vehicle/VehicleCockpit.windyshader"
        void CockpitSun(out half3 color, out half3 direction)
        {
            Light sun = GetMainLight();
            color = sun.color;
            direction = sun.direction;
        }

        half3 CockpitAmbient(half3 normalWS)
        {
            return WindyAmbientSH(normalWS);
        }

        // The probes are the aircraft's (renderer.probeAnchor), not the stage's at the origin.
        half3 CockpitEnvironment(half3 reflectWS, half perceptualRoughness, half occlusion, half shading)
        {
            half3 environment;
            UNITY_BRANCH
            if (shading > half(1.5))
            {
                environment = GlossyEnvironmentReflection(reflectWS, perceptualRoughness, occlusion);
            }
            else
            {
                environment = WindyAmbientSH(reflectWS) * occlusion;
            }

            return environment;
        }

        half3 CockpitOutput(half3 color)
        {
            return color;
        }
#line 67 "Packages/com.shanghaiwindy.middlelayer/Shader/Common/WindyCommon.windyshaderinc"
        // Shadergraph Simple Noise: 3-octave value noise, kept bit-identical so
        // converted effects keep their exact patterns.
        float WindyNoiseRandomValue(float2 uv)
        {
            return frac(sin(dot(uv, float2(12.9898, 78.233))) * 43758.5453);
        }

        float WindyNoiseValue(float2 uv)
        {
            float2 i = floor(uv);
            float2 f = frac(uv);
            f = f * f * (3.0 - 2.0 * f);
            float r0 = WindyNoiseRandomValue(i);
            float r1 = WindyNoiseRandomValue(i + float2(1.0, 0.0));
            float r2 = WindyNoiseRandomValue(i + float2(0.0, 1.0));
            float r3 = WindyNoiseRandomValue(i + float2(1.0, 1.0));
            return lerp(lerp(r0, r1, f.x), lerp(r2, r3, f.x), f.y);
        }

        float WindySimpleNoise(float2 uv, float scale)
        {
            float t = WindyNoiseValue(uv * scale) * 0.125;
            t += WindyNoiseValue(uv * (scale * 0.5)) * 0.25;
            t += WindyNoiseValue(uv * (scale * 0.25)) * 0.5;
            return t;
        }
#line 6 "Packages/com.shanghaiwindy.middlelayer/Shader/Common/WindyBRDF.windyshaderinc"
        // Same value as URP's kDielectricSpec, restated so the shared shading path
        // does not depend on a URP-only symbol.
        static const half4 WINDY_DIELECTRIC_SPEC = half4(0.04, 0.04, 0.04, 1.0 - 0.04);

        // Lazarov's analytic DFG fit (Siggraph 2013 "Getting More Physical in Call of
        // Duty: Black Ops II") in Karis' two-constant form, standing in for a BRDF LUT.
        half2 EnvBRDFApprox(half perceptualRoughness, half NoV)
        {
            const half4 c0 = half4(-1.0, -0.0275, -0.572, 0.022);
            const half4 c1 = half4(1.0, 0.0425, 1.04, -0.04);
            half4 r = perceptualRoughness * c0 + c1;
            half a004 = min(r.x * r.x, exp2(half(-9.28) * NoV)) * r.x + r.y;
            return half2(-1.04, 1.04) * a004 + r.zw;
        }

        // Transcribed from URP's DirectBRDFSpecular, including the parts that look
        // like noise but are not. The half-vector dot and the squared denominator
        // stay in float: at maximum smoothness roughness^2 bottoms out at HALF_MIN
        // and d collapses to it, so d*d lands near 1e-9 and flushes to zero in fp16,
        // making the reciprocal INF and every downstream sum NaN. The 1.00001
        // epsilon and the REAL_IS_HALF clamp guard the same failure from the other
        // end (overflow). Do not "simplify" this back into a single half rcp.
        half WindyDirectSpecularTerm(half roughness, half roughness2, half3 normalWS,
            half3 lightDirWS, half3 viewDirWS)
        {
            float3 lightDirFloat = float3(lightDirWS);
            float3 halfDir = SafeNormalize(lightDirFloat + float3(viewDirWS));

            float NoH = saturate(dot(float3(normalWS), halfDir));
            half LoH = half(saturate(dot(lightDirFloat, halfDir)));

            half roughness2MinusOne = roughness2 - half(1.0);
            half normalizationTerm = roughness * half(4.0) + half(2.0);

            float d = NoH * NoH * roughness2MinusOne + 1.00001f;
            half LoH2 = LoH * LoH;
            half specularTerm = half(roughness2 / ((d * d) * max(half(0.1), LoH2) * normalizationTerm));

            #if REAL_IS_HALF
                specularTerm = specularTerm - HALF_MIN;
                specularTerm = clamp(specularTerm, 0.0, 1000.0);
            #endif

            return specularTerm;
        }
#line 95 "Packages/com.shanghaiwindy.middlelayer/Shader/Vehicle/VehicleCockpit.windyshader"
        TEXTURE2D(_BaseMap);    SAMPLER(sampler_BaseMap);
        TEXTURE2D(_BumpMap);    SAMPLER(sampler_BumpMap);
        TEXTURE2D(_MaskMap);    SAMPLER(sampler_MaskMap);

        CBUFFER_START(UnityPerMaterial)
            half4 _BaseColor;
            half _Cutoff;
            half _HasMaps;
            half _Glow;
            float4 _UVOffset;
        CBUFFER_END

        // Global, set by FlightCockpitComponent. Outside the material buffer so the SRP Batcher layout stays the
        // cockpit's own. Unset reads 0: the flat look.
        half _WindyCockpitShading;

        // The ambient never drops below this: a pilot's surroundings stay readable with the sun behind.
        static const half COCKPIT_AMBIENT_FLOOR = half(0.18);
        // Sunlight inside the fuselage, which casts no shadow here: the canopy frame and the walls block much of it.
        static const half COCKPIT_SUN = half(0.55);

        // mask: R metallic, G occlusion, A smoothness.
        half3 CockpitShade(half3 albedo, half3 normalWS, float3 positionWS, half4 mask)
        {
            half3 sunColor;
            half3 sunDir;
            CockpitSun(sunColor, sunDir);
            half3 ambient = max(CockpitAmbient(normalWS), half3(COCKPIT_AMBIENT_FLOOR, COCKPIT_AMBIENT_FLOOR,
                COCKPIT_AMBIENT_FLOOR));
            half3 viewWS = half3(SafeNormalize(WINDY_ViewVector(positionWS)));
            half metallic = mask.r;
            half occlusion = mask.g;
            half smoothness = mask.a;

            if (_WindyCockpitShading < half(0.5))
            {
                // Wrapped sun and a soft highlight, no reflection: the cheapest look.
                half wrapped = saturate(dot(normalWS, sunDir) * half(0.5) + half(0.5));
                half facing = saturate(dot(normalWS, half3(SafeNormalize(float3(viewWS + sunDir)))));
                half highlight = pow(facing, half(6.0) + half(76.0) * smoothness) * smoothness
                    * (half(0.025) + half(0.15) * metallic);
                half3 flat = albedo * (ambient + sunColor * (wrapped * COCKPIT_SUN))
                    * (half(0.78) + half(0.22) * occlusion) + sunColor * highlight;
                return CockpitOutput(flat);
            }

            half perceptualRoughness = half(1.0) - smoothness;
            half roughness = max(perceptualRoughness * perceptualRoughness, HALF_MIN_SQRT);
            half roughness2 = max(roughness * roughness, HALF_MIN);
            half3 diffuseColor = albedo * (WINDY_DIELECTRIC_SPEC.a - metallic * WINDY_DIELECTRIC_SPEC.a);
            half3 specularColor = lerp(WINDY_DIELECTRIC_SPEC.rgb, albedo, metallic);

            // The diffuse sun stays wrapped so a shaded wall is not black; the highlight takes the real angle.
            half wrappedSun = saturate(dot(normalWS, sunDir) * half(0.5) + half(0.5));
            half NoL = saturate(dot(normalWS, sunDir));
            half specularTerm = WindyDirectSpecularTerm(roughness, roughness2, normalWS, sunDir, viewWS);
            sunColor *= COCKPIT_SUN;
            half3 direct = diffuseColor * sunColor * wrappedSun + specularColor * sunColor * (specularTerm * NoL);

            half NoV = saturate(dot(normalWS, viewWS));
            half2 envBRDF = EnvBRDFApprox(perceptualRoughness, NoV);
            half3 environment = CockpitEnvironment(reflect(-viewWS, normalWS), perceptualRoughness, occlusion,
                _WindyCockpitShading);
            half3 indirect = diffuseColor * ambient * occlusion
                + environment * (specularColor * envBRDF.x + envBRDF.y);

            half3 lit = direct + indirect;
            return CockpitOutput(min(lit, half3(HALF_MAX, HALF_MAX, HALF_MAX)));
        }

        struct Attributes
        {
            float3 positionOS : POSITION;
            float3 normalOS : NORMAL;
            float4 tangentOS : TANGENT;
            float2 uv : TEXCOORD0;
        };

        struct Varyings
        {
            float4 positionCS : SV_POSITION;
            float2 uv : TEXCOORD0;
            float3 normalWS : TEXCOORD1;
            float4 tangentWS : TEXCOORD2;
            float3 positionWS : TEXCOORD3;
            WINDY_FOG_COORDS(4)
        };

        Varyings Vert(Attributes input)
        {
            Varyings output;
            output.positionCS = WINDY_ObjectToHClip(input.positionOS);
            output.uv = input.uv + _UVOffset.xy;
            output.normalWS = WINDY_ObjectToWorldNormal(input.normalOS);
            output.tangentWS = float4(TransformObjectToWorldDir(input.tangentOS.xyz),
                input.tangentOS.w * GetOddNegativeScale());
            output.positionWS = WINDY_ObjectToWorld(input.positionOS);
            WINDY_TRANSFER_FOG(output, output.positionCS);
            return output;
        }

        half4 Frag(Varyings input) : SV_Target
        {
            half4 color = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, input.uv) * _BaseColor;
            clip(color.a - _Cutoff);
            float3 normalWS = normalize(input.normalWS);
            // Without maps: flat normal, no occlusion, no highlight.
            half4 mask = half4(0.0, 1.0, 0.0, 0.0);
            if (_HasMaps > half(0.5))
            {
                float3 normalTS = UnpackNormal(SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, input.uv));
                float3 tangentWS = normalize(input.tangentWS.xyz);
                float3 bitangentWS = cross(normalWS, tangentWS) * input.tangentWS.w;
                normalWS = normalize(normalTS.x * tangentWS + normalTS.y * bitangentWS + normalTS.z * normalWS);
                mask = half4(SAMPLE_TEXTURE2D(_MaskMap, sampler_MaskMap, input.uv));
            }

            half3 lit = CockpitShade(color.rgb, half3(normalWS), input.positionWS, mask);
            color.rgb = lerp(lit, color.rgb * WINDY_DeExposure, _Glow);
            return color;
        }

        half4 FragDepth(Varyings input) : SV_Target
        {
            half alpha = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, input.uv).a * _BaseColor.a;
            clip(alpha - _Cutoff);
            return 0;
        }
    ENDHLSL
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Opaque" "IgnoreProjector" = "True" }

        Pass
        {
            Name "Forward"
            Tags { "LightMode" = "UniversalForward" }

            Blend [_SrcBlend] [_DstBlend]
            ZWrite [_ZWrite]
            Cull Back
            ZTest [_ZTest]
            ColorMask [_ColorMask]
            Stencil
            {
                Ref 32
                ReadMask 32
                WriteMask 32
                Comp [_StencilComp]
                Pass [_StencilPass]
            }

            HLSLPROGRAM
            #pragma target 3.0
            #pragma vertex Vert
            #pragma fragment Frag
            #pragma multi_compile_fog
            ENDHLSL
        }

        Pass
        {
            Name "DepthOnly"
            Tags { "LightMode" = "DepthOnly" }

            ZWrite On
            ColorMask R
            Cull Back

            HLSLPROGRAM
            #pragma target 3.0
            #pragma vertex Vert
            #pragma fragment FragDepth
            ENDHLSL
        }
    }
    Fallback "Universal Render Pipeline/Unlit"
}
