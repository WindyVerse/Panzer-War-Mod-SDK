#ifndef ATLAS_RESOLVE_MODEL
#define ATLAS_RESOLVE_MODEL

// The last pass over the picture: edges, contact shade and the banks mirrored in still water. The native preview and
// the Unity client compile this file. PanzerWarArt owns it, in tools/scripts/atlas_native/shaders/shared, and
// AtlasDetailCook --unity copies it to the client. It follows shading_model, and the includer declares the picture first:
//
//   float4 ResolveTexel(int2 cell)     linear colour and the code of the surface
//   float3 ResolveColor(float2 uv)     linear colour, filtered
//   float ResolveRange(int2 cell)      distance along the view axis in metres

// Directions are in map metres, for one metre of range and half the picture.
struct ResolveView
{
    float3 eye;
    float3 forward;
    float3 across;  // towards growing U
    float3 along;   // towards growing V
    float2 pixel;   // in UV
    float focal;    // length in pixels
    float3 water;   // colour of the water body
};

float PerceivedLight(float3 color)
{
    return sqrt(max(0, dot(color, LumaWeights)));
}

// Compares gradients in perceptual space and integrates colour in linear light.
float3 SmoothEdges(float2 uv, float2 pixel, bool sharpen)
{
    float3 center = ResolveColor(uv);
    float middle = PerceivedLight(center);
    float3 a = ResolveColor(uv - pixel);
    float3 b = ResolveColor(uv + pixel);
    float3 c = ResolveColor(uv + float2(pixel.x, -pixel.y));
    float3 d = ResolveColor(uv + float2(-pixel.x, pixel.y));
    float nw = PerceivedLight(a), se = PerceivedLight(b), ne = PerceivedLight(c), sw = PerceivedLight(d);
    float darkest = min(middle, min(min(nw, se), min(ne, sw)));
    float lightest = max(middle, max(max(nw, se), max(ne, sw)));

    const float absoluteThreshold = 0.025;
    const float relativeThreshold = 0.115;
    if (lightest - darkest < max(absoluteThreshold, relativeThreshold * lightest))
    {
        // Restores low-contrast surface detail without sharpening silhouettes.
        float3 detail = center - 0.25 * (a + b + c + d);
        return sharpen ? center + clamp(detail * 0.25, -center * 0.1, 0.023) : center;
    }

    // Follows the edge, then rejects long taps that leave the contrast range of the neighbourhood.
    float2 tangent = float2(sw + se - nw - ne, nw + sw - ne - se);
    float reduction = max((nw + ne + sw + se) * 0.03125, 0.008);
    const float maxSpan = 6;
    float divisor = min(abs(tangent.x), abs(tangent.y)) + reduction;
    float2 offset = pixel * clamp(tangent / divisor, -maxSpan, maxSpan);
    float3 inner = 0.5 * (ResolveColor(uv - offset / 6) + ResolveColor(uv + offset / 6));
    float3 outer = 0.5 * (ResolveColor(uv - offset * 0.5) + ResolveColor(uv + offset * 0.5));
    float3 filtered = 0.5 * (inner + outer);
    float value = PerceivedLight(filtered);
    return value < darkest || value > lightest ? inner : filtered;
}

// Offset from the eye of the surface in a pixel.
float3 ResolvePoint(ResolveView view, int2 cell)
{
    float2 screen = (float2(cell) + 0.5) * view.pixel * 2 - 1;
    return ResolveRange(cell) * (view.forward + view.across * screen.x + view.along * screen.y);
}

float3 ResolveTangent(ResolveView view, float3 p, int2 cell, int2 axis)
{
    float3 before = p - ResolvePoint(view, cell - axis);
    float3 after = ResolvePoint(view, cell + axis) - p;
    return dot(before, before) < dot(after, after) ? before : after;
}

float ContactShade(ResolveView view, int2 cell)
{
    const float nearRadiusMeters = 1.35;
    const float farRadiusMeters = 4;
    const float minRange = 0.08;
    const float horizonBias = 0.12;
    const float maxPixelRadius = 42;
    const uint tapCount = 12;
    float3 p = ResolvePoint(view, cell);
    float range = dot(p, view.forward);
    if (range > 1100 || range < minRange)
        return 1;
    float3 n = cross(ResolveTangent(view, p, cell, int2(1, 0)), ResolveTangent(view, p, cell, int2(0, 1)));
    n = dot(n, n) > 1e-10 ? normalize(n) : float3(0, 1, 0);
    if (dot(n, p) > 0)
        n = -n;

    float radius = lerp(nearRadiusMeters, farRadiusMeters, smoothstep(25, 290, range));
    float pixels = min(maxPixelRadius, radius * view.focal / range);
    float sum = 0;
    const float goldenAngle = 2.39996323;
    [unroll] for (uint i = 0; i < tapCount; ++i)
    {
        float2 ray = float2(cos(i * goldenAngle), sin(i * goldenAngle));
        float extent = max(1.0, pixels * (i + 0.5) / tapCount);
        float3 v = ResolvePoint(view, cell + int2(round(ray * extent))) - p;
        float distance2 = max(dot(v, v), 1e-7);
        float falloff = saturate(1 - distance2 / (radius * radius));
        sum += saturate(dot(n, v) * rsqrt(distance2) - horizonBias) * falloff;
    }
    float occlusion = min(0.49, sum * (2.65 / tapCount));
    return 1 - occlusion * (1 - smoothstep(500, 1100, range));
}

// Place in the picture of an offset from the eye. Z is the range, and negative behind the eye.
float3 ResolvePlace(ResolveView view, float3 offset)
{
    float range = dot(offset, view.forward);
    float2 screen = float2(dot(offset, view.across) / dot(view.across, view.across),
                           dot(offset, view.along) / dot(view.along, view.along)) / range;
    return float3(screen * 0.5 + 0.5, range);
}

// Follows the mirrored ray over the visible picture. At its border, behind the eye, or without a hit the water keeps
// the analytic sky.
float3 MirrorBank(ResolveView view, float3 color, int2 cell)
{
    float3 p = ResolvePoint(view, cell);
    float range = length(p);
    if (range > 96 || p.y >= -0.05)
        return color;
    float2 place = p.xz + view.eye.xz;
    float2 waves = float2(WeatherNoise(place * float2(2.7, 5.3)), WeatherNoise(place.yx * float2(1.7, 3.7))) - 0.5;
    float fine = WeatherNoise(place * float2(7.5, 14.3)) - 0.5;
    float2 slope = waves * 0.083 + fine * float2(0.022, -0.049);
    float3 ray = reflect(p / range, normalize(float3(slope.x, 1, slope.y)));
    if (ray.y < 0.015 || ray.y > 0.84)
        return color;
    float t = 0.19;
    float previous = 0.02;
    [loop] for (int i = 0; i < 21; ++i)
    {
        float3 hit = ResolvePlace(view, p + ray * t);
        if (hit.z <= 0.02 || any(hit.xy < 0) || any(hit.xy >= 1))
            break;
        float gap = hit.z - ResolveRange(int2(hit.xy / view.pixel));
        if (gap > 0)
        {
            [unroll] for (int j = 0; j < 4; ++j)
            {
                float middle = (previous + t) * 0.5;
                float3 probe = ResolvePlace(view, p + ray * middle);
                float depth = probe.z - ResolveRange(int2(probe.xy / view.pixel));
                if (depth > 0)
                {
                    hit = probe;
                    t = middle;
                    gap = depth;
                }
                else
                {
                    previous = middle;
                }
            }
            float2 border = min(hit.xy, 1 - hit.xy);
            float fade = smoothstep(0, 0.055, min(border.x, border.y)) * (1 - smoothstep(52, 96, range));
            fade *= 1 - smoothstep(0.25, 1.9, gap);
            float strength = saturate(0.94 - 0.46 * ray.y + 0.09 * fine);
            float3 mirrored = ResolveColor(hit.xy) * float3(0.73, 0.67, 0.54) + view.water * (0.25 + 0.22 * waves.y);
            return lerp(color, mirrored, fade * strength);
        }
        previous = t;
        t = 1.24 * t + 0.17;
    }
    return color;
}

// The finished colour of a pixel. Water never takes a contact shade.
float3 FinishPixel(ResolveView view, float3 color, int2 cell, bool contact)
{
    float code = ResolveTexel(cell).a;
    [branch] if (abs(code - WaterCode) < 0.001)
    {
        color = MirrorBank(view, color, cell);
    }
    else if (contact)
    {
        float visibility = lerp(1, ContactShade(view, cell), code);
        color *= visibility * lerp(1, visibility, 0.7);
    }
    return color;
}

#endif
