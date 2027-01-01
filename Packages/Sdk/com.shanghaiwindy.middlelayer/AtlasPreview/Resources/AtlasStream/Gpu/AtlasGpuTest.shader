Shader "Hidden/ShanghaiWindy/Atlas/GpuTest"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Cull Off
            ZTest Always
            ZWrite Off
            HLSLPROGRAM
            #pragma target 4.5
            #pragma only_renderers d3d11 vulkan metal
            #pragma vertex TestVertex
            #pragma fragment TestFragment
            #pragma multi_compile_local _ ATLAS_TEST_UPLOADS
            #define ATLAS_PIPELINE_GPU 1
            #include "../Common/AtlasSurfaceInput.hlsl"
            #include "AtlasGpuData.hlsl"
            #include "../Common/AtlasTest.hlsl"

            TestVaryings TestVertex(float3 corner : POSITION, uint instanceID : SV_InstanceID)
            {
                Placement item = FetchPlacement(_AtlasVisible[instanceID]);
                bool valid = item.position.y == TestMark && item.scale == 1 && item.rotation.w > 0.99 &&
                    _AtlasSurfaces[0].parameters.w == TestMark;
                return TestCell(corner.xy, item.position.x, valid);
            }
            ENDHLSL
        }
    }
}
