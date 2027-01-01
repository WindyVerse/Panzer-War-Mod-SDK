// Places a vertex of an instanced track link. TrackLinkDraws writes the table and the per-draw values.
#ifndef TRACK_LINKS_INCLUDED
#define TRACK_LINKS_INCLUDED

// Must match TrackLinkDraws. Two rows per link: world position from _TrackLinkOrigin, world rotation.
#define TRACK_LINK_ROWS 1022

CBUFFER_START(TrackLinkTable)
    float4 _TrackLinkRows[TRACK_LINK_ROWS];
CBUFFER_END

// Mesh space to link space with every parent's scale in it, and the inverse transpose of its 3x3.
float4x4 _TrackLinkMesh;
float4x4 _TrackLinkNormal;
// x: first link of the draw, y: links from one instance to the next, z: -1 when the mesh is mirrored
float4 _TrackLinkDraw;
// A point near the track: large world coordinates enter once, as with any other renderer.
float4 _TrackLinkOrigin;

float3 RotateByLink(float4 rotation, float3 v)
{
    float3 t = 2.0 * cross(rotation.xyz, v);
    return v + rotation.w * t + cross(rotation.xyz, t);
}

// World position from _TrackLinkOrigin.
float3 TrackLinkPosition(uint instanceID, float3 positionOS, out float4 rotation)
{
    uint link = uint(_TrackLinkDraw.x) + instanceID * uint(_TrackLinkDraw.y);
    uint row = min(link * 2u, uint(TRACK_LINK_ROWS - 2));
    rotation = _TrackLinkRows[row + 1u];
    return _TrackLinkRows[row].xyz + RotateByLink(rotation, mul(_TrackLinkMesh, float4(positionOS, 1.0)).xyz);
}

#endif
