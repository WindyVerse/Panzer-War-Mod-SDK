Shader "Hidden/ShanghaiWindy/Atlas/GpuGrass"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Opaque" "Queue" = "Geometry+10" }
        Cull Off
        ZWrite On

        HLSLINCLUDE
        #pragma target 4.5
        #pragma only_renderers d3d11 vulkan metal
        #include "../Common/AtlasGrassInput.hlsl"
        #include "AtlasGpuGrassData.hlsl"
        #include "../Common/AtlasGrassPasses.hlsl"
        ENDHLSL

        Pass
        {
            Name "Forward"
            Tags { "LightMode" = "UniversalForward" }
            HLSLPROGRAM
            #pragma vertex GrassVertex
            #pragma fragment GrassColor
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
            #pragma vertex GrassVertex
            #pragma fragment GrassDepth
            ENDHLSL
        }

        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode" = "ShadowCaster" }
            ColorMask 0
            HLSLPROGRAM
            #pragma vertex GrassShadowVertex
            #pragma fragment GrassDepth
            ENDHLSL
        }
    }
}
