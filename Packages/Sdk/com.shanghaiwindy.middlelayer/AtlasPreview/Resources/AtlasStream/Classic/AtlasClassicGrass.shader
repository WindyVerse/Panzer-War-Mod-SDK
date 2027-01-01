Shader "Hidden/ShanghaiWindy/Atlas/ClassicGrass"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Opaque" "Queue" = "Geometry+10" }
        Cull Off
        ZWrite On

        HLSLINCLUDE
        #pragma target 3.5
        #pragma only_renderers d3d11 vulkan metal gles3
        #include "../Common/AtlasGrassInput.hlsl"
        #include "../Shared/AtlasLattice.hlsl"
        #include "AtlasClassicGrassData.hlsl"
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
    }
}
