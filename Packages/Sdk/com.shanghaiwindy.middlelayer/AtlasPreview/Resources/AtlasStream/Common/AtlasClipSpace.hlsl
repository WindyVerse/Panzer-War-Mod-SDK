#ifndef WINDY_ATLAS_CLIP_SPACE
#define WINDY_ATLAS_CLIP_SPACE

// The clip position of every Atlas camera pass.
// Without reversed Z (OpenGL ES) clip z is almost as large as w, so the matrix product rounds it by the size of the
// world coordinates: several steps of a 24-bit depth buffer far from the map centre. Under a plain perspective z
// follows from w, which leaves only the rounding of the depth format. Orthographic and oblique cameras keep the product.
float4 AtlasWorldToClip(float3 world)
{
    float4 clipPos = TransformWorldToHClip(world);
    #if !UNITY_REVERSED_Z
        float4 depthRow = UNITY_MATRIX_P[2];
        bool plainPerspective = UNITY_MATRIX_P[3].z < 0 && depthRow.x == 0 && depthRow.y == 0;
        if (plainPerspective)
            clipPos.z = depthRow.w - depthRow.z * clipPos.w;
    #endif
    return clipPos;
}

// Clip-space z that moves a vertex towards the camera along its view ray by a fraction of the depth range.
float AtlasDepthPull(float depth, float w)
{
    #if UNITY_REVERSED_Z
        return depth * w;
    #else
        return -2 * depth * w;
    #endif
}

#endif
