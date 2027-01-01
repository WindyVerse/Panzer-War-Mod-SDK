using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using InstaLOD;
using ShanghaiWindy.Editor;
using UnityEngine;

namespace ShanghaiWindy.Core
{
    // One reduction from arrays to arrays on the calling thread. The public wrapper of the plugin saves an asset for
    // every result and takes its folder from an EditorPref; neither happens here.
    internal sealed class InstaLodErrorReducer : InstaLODNative
    {
        private const float PercentPerUnit = 100f;
        // The optimizer's own upper limit for a deviation, in percent of the bounds.
        private const float MaxDeviationPercent = 10f;

        public static LodMeshData Reduce(LodMeshData source, in LodErrorRecipe recipe)
        {
            var pins = new List<GCHandle>();
            try
            {
                ClearErrorLog();
                InstaLODSkeleton_Dealloc();
                InstaLODMesh_Initialize();

                var input = new InstaLODMesh
                {
                    VertexCount = (uint)source.vertices.Length,
                    IndexCount = (uint)source.indices.Length,
                    Vertices = Pin(source.vertices, pins),
                    Indices = Pin(source.indices, pins),
                    Normals = Pin(source.normals, pins),
                    Tangents = Pin(source.tangents, pins),
                    TexCoords0 = Pin(source.uvs[0], pins),
                    TexCoords1 = Pin(source.uvs[1], pins),
                    TexCoords2 = Pin(source.uvs[2], pins),
                    TexCoords3 = Pin(source.uvs[3], pins),
                    Colors = Pin(source.colors, pins),
                    MaterialIDs = Pin(source.slots, pins),
                    SubmeshIDs = Pin(new uint[source.TriangleCount], pins)
                };
                InstaLODMesh_Append(ref input);

                var settings = BuildSettings(recipe, source.CalculateBounds().size.magnitude);
                var outcome = new OptimizeResult();
                OptimizeMesh(ref settings, ref outcome);
                if (!outcome.Success)
                {
                    throw new Exception($"InstaLOD gave up: {GetErrorLog()}");
                }

                var output = new InstaLODMesh();
                InstaLODMesh_Get(ref output);
                return Read(output, source);
            }
            finally
            {
                foreach (var pin in pins)
                {
                    pin.Free();
                }
            }
        }

        // The deviation is a percentage of the normalized bounds, see InstaLodMeshProvider.BuildSettings. No target of
        // triangles: with PercentTriangles 1 the optimizer changes nothing.
        private static InstaLODOptimizeSettings BuildSettings(in LodErrorRecipe recipe, float diagonal)
        {
            return new InstaLODOptimizeSettings(1f)
            {
                PercentTriangles = 0f,
                AbsoluteTriangles = 0,
                MaxDeviation = Mathf.Min(recipe.deviation / diagonal * PercentPerUnit, MaxDeviationPercent),
                WeldingThreshold = recipe.weldThreshold,
                WeldingProtectDistinctUVShells = true,
                RecalculateNormals = false,
                HardAngleThreshold = recipe.hardAngle,
                LockBoundaries = recipe.lockBoundaries,
                LockSplits = false,
                ProtectBoundaries = recipe.protectBoundaries,
                ProtectSplits = recipe.protectSplits,
                NormalizeMeshScale = true,
                OptimalPlacement = true,
                Deterministic = true,
                SilhouetteImportance = (MeshFeatureImportance)recipe.silhouette,
                BoundaryImportance = (MeshFeatureImportance)recipe.boundary,
                ShadingImportance = (MeshFeatureImportance)recipe.shading,
                TextureImportance = (MeshFeatureImportance)recipe.texture
            };
        }

        private static LodMeshData Read(in InstaLODMesh mesh, LodMeshData source)
        {
            var vertices = (int)mesh.VertexCount;
            var indices = (int)mesh.IndexCount;
            var result = new LodMeshData
            {
                vertices = ReadVectors3(mesh.Vertices, vertices),
                indices = new int[indices],
                slots = new int[indices / 3],
                slotCount = source.slotCount
            };
            if (indices > 0)
            {
                Marshal.Copy(mesh.Indices, result.indices, 0, indices);
                Marshal.Copy(mesh.MaterialIDs, result.slots, 0, indices / 3);
            }

            if (source.normals != null)
            {
                result.normals = ReadVectors3(mesh.Normals, vertices);
            }

            if (source.tangents != null)
            {
                result.tangents = ReadVectors4(mesh.Tangents, vertices);
            }

            if (source.colors != null)
            {
                result.colors = ReadColors(mesh.Colors, vertices);
            }

            var channels = new[] { mesh.TexCoords0, mesh.TexCoords1, mesh.TexCoords2, mesh.TexCoords3 };
            for (var i = 0; i < LodMeshData.UvChannels; i++)
            {
                if (source.uvs[i] != null)
                {
                    result.uvs[i] = ReadVectors2(channels[i], vertices);
                }
            }

            return result;
        }

        // A copy: the optimizer writes into the arrays it is given.
        private static IntPtr Pin(Array values, List<GCHandle> pins)
        {
            if (values == null || values.Length == 0)
            {
                return IntPtr.Zero;
            }

            var handle = GCHandle.Alloc(values.Clone(), GCHandleType.Pinned);
            pins.Add(handle);
            return handle.AddrOfPinnedObject();
        }

        private static float[] ReadFloats(IntPtr pointer, int count)
        {
            var values = new float[count];
            if (count == 0)
            {
                return values;
            }

            if (pointer == IntPtr.Zero)
            {
                throw new Exception("InstaLOD returned a mesh without one of the channels it was given");
            }

            Marshal.Copy(pointer, values, 0, count);
            return values;
        }

        private static Vector2[] ReadVectors2(IntPtr pointer, int count)
        {
            var values = ReadFloats(pointer, count * 2);
            var result = new Vector2[count];
            for (var i = 0; i < count; i++)
            {
                result[i] = new Vector2(values[i * 2], values[i * 2 + 1]);
            }

            return result;
        }

        private static Vector3[] ReadVectors3(IntPtr pointer, int count)
        {
            var values = ReadFloats(pointer, count * 3);
            var result = new Vector3[count];
            for (var i = 0; i < count; i++)
            {
                result[i] = new Vector3(values[i * 3], values[i * 3 + 1], values[i * 3 + 2]);
            }

            return result;
        }

        private static Vector4[] ReadVectors4(IntPtr pointer, int count)
        {
            var values = ReadFloats(pointer, count * 4);
            var result = new Vector4[count];
            for (var i = 0; i < count; i++)
            {
                result[i] = new Vector4(values[i * 4], values[i * 4 + 1], values[i * 4 + 2], values[i * 4 + 3]);
            }

            return result;
        }

        private static Color[] ReadColors(IntPtr pointer, int count)
        {
            var values = ReadVectors4(pointer, count);
            var result = new Color[count];
            for (var i = 0; i < count; i++)
            {
                result[i] = values[i];
            }

            return result;
        }
    }
}
