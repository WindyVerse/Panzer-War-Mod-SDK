Shader "Hidden/ShanghaiWindy/Atlas/ClassicSurface"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Opaque" "Queue" = "Geometry" }
        Cull Off
        ZWrite On

        HLSLINCLUDE
        #pragma target 3.5
        // OpenGL ES first. The others use it when the GPU pipeline does not run.
        #pragma only_renderers d3d11 vulkan metal gles3
        #pragma multi_compile_local ATLAS_TERRAIN ATLAS_TERRAIN_LOW ATLAS_MODEL ATLAS_MODEL_LOW ATLAS_REGION ATLAS_REGION_LOW ATLAS_PROXY ATLAS_BUILDING
        #define ATLAS_PIPELINE_CLASSIC 1
        #include "../Common/AtlasSurfaceInput.hlsl"
        #include "AtlasClassicData.hlsl"
        #include "../Common/AtlasSurface.hlsl"
        ENDHLSL

        Pass
        {
            Name "Forward"
            Tags { "LightMode" = "UniversalForward" }
            HLSLPROGRAM
            #pragma vertex AtlasVertex
            #pragma fragment AtlasColor
            #pragma multi_compile_local_fragment _ ATLAS_DIAGNOSTICS
            #pragma multi_compile_fragment _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile_fragment _ _SHADOWS_SOFT
            #pragma multi_compile_fragment _ _WINDY_SURFACE_WEATHER
            ENDHLSL
        }

        Pass
        {
            Name "DepthOnly"
            Tags { "LightMode" = "DepthOnly" }
            ColorMask R
            HLSLPROGRAM
            #pragma vertex AtlasVertex
            #pragma fragment AtlasDepth
            ENDHLSL
        }

        Pass
        {
            Name "DepthNormals"
            Tags { "LightMode" = "DepthNormals" }
            HLSLPROGRAM
            #pragma vertex AtlasVertex
            #pragma fragment AtlasNormals
            #pragma multi_compile_fragment _ _GBUFFER_NORMALS_OCT
            ENDHLSL
        }

        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode" = "ShadowCaster" }
            ColorMask 0
            HLSLPROGRAM
            #pragma vertex AtlasShadow
            #pragma fragment AtlasDepth
            #pragma multi_compile_vertex _ _CASTING_PUNCTUAL_LIGHT_SHADOW
            ENDHLSL
        }
    }
}
