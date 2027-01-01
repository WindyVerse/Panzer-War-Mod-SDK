#ifndef WINDY_ATLAS_SURFACE_KINDS
#define WINDY_ATLAS_SURFACE_KINDS

// The only place that interprets the surface kind keywords. The entry shader defines its pipeline before the includes.
#if defined(ATLAS_PIPELINE_GPU) && defined(ATLAS_PIPELINE_CLASSIC)
    #error "Define only one of ATLAS_PIPELINE_GPU and ATLAS_PIPELINE_CLASSIC."
#elif !defined(ATLAS_PIPELINE_GPU) && !defined(ATLAS_PIPELINE_CLASSIC)
    #error "Define ATLAS_PIPELINE_GPU or ATLAS_PIPELINE_CLASSIC before including AtlasSurfaceInput.hlsl."
#endif

// Low variants share the terrain, region and model geometry, depth and shadow passes.
#if defined(ATLAS_TERRAIN_LOW)
    #define ATLAS_TERRAIN 1
#elif defined(ATLAS_REGION_LOW)
    #define ATLAS_REGION 1
#elif defined(ATLAS_MODEL_LOW)
    #define ATLAS_MODEL 1
#endif

// Resident detail and architecture arrays. C# twin: AtlasPipeline.SupportsDetailArray (true only for Gpu).
// Classic never has them: its terrain is near the 16-texture limit. Low terrain and model kinds never read them.
#if defined(ATLAS_PIPELINE_GPU) && !defined(ATLAS_TERRAIN_LOW) && !defined(ATLAS_MODEL_LOW)
    // Mobile terrain can produce invalid HDR values even when detail is disabled at runtime.
    #if !defined(SHADER_API_MOBILE) || !defined(ATLAS_TERRAIN)
        #define ATLAS_DETAIL_ARRAY 1
    #endif
#endif

#endif
