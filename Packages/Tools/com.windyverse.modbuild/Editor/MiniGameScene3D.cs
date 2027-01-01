using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using UnityEditor;
using UnityEngine;
using UnityEngine.Rendering;

namespace WindyVerse.ModBuild
{
    // The pack's Scene3D/scene3d.json ({"prefabs": {"<Name>": {"model": "Models/x.glb", "animations": "Models/y.glb"}}})
    // becomes one prefab per entry, addressed "Scene3D/<Name>.prefab" in scene3d.bundle (client Docs/dev/MiniGame/README.md,
    // "Pack format"). glTF is right-handed, Unity left-handed: X is mirrored (positions and normals -x, quaternions
    // (x, -y, -z, w), inverse bind matrices S*M*S, triangle winding reversed). Materials use the stage shader with the
    // glTF base colour; the animations GLB becomes legacy clips on an Animation component at the prefab root, bound by
    // node name paths. Generated assets live in Assets/MiniGameBuild/<pack>/Scene3D and are rebuilt every time.
    internal static class MiniGameScene3D
    {
        public const string AddressPrefix = "Scene3D/";
        public const string ShaderName = "WindyVerse/MiniStage3D/Lit";
        public const string ColorProperty = "_BaseColor";

        private const string Folder = "Scene3D";
        private const string ManifestName = "scene3d.json";
        private const string PrefabsKey = "prefabs";
        private const string ModelKey = "model";
        private const string AnimationsKey = "animations";
        private const string PrefabExtension = ".prefab";
        private const string ContainerExtension = ".asset";
        private const string BuildFolder = "Assets/MiniGameBuild";
        private const string DefaultMaterialName = "Default";
        private const int TrianglesMode = 4;
        private const int MaxBoneInfluences = 4;
        private const int MaxUInt16Vertices = 65535;
        private const float ClipFrameRate = 30f;
        private const float ConstantEpsilon = 1e-6f;
        private const float BoundsGrowth = 2f;
        private const int ReportedUnresolved = 8;
        private static readonly Regex PrefabName = new Regex("^[A-Za-z0-9_-]+$");

        public sealed class Source
        {
            public string Name;
            public string Model; // physical paths
            public string Animations;
        }

        // Prefab name -> its sources from root/Scene3D/scene3d.json; a later root replaces an earlier one's entry.
        public static void Collect(string root, SortedDictionary<string, Source> found)
        {
            var folder = root + "/" + Folder;
            var manifest = Physical(folder + "/" + ManifestName);
            if (!File.Exists(manifest))
            {
                return;
            }

            var json = MiniGameJson.Parse(File.ReadAllText(manifest)) as Dictionary<string, object>;
            var prefabs = MiniGameJson.Object(json, PrefabsKey);
            if (prefabs == null)
            {
                throw new InvalidOperationException(manifest + ": \"prefabs\" must be an object");
            }

            foreach (var pair in prefabs)
            {
                if (!PrefabName.IsMatch(pair.Key))
                {
                    throw new InvalidOperationException(manifest + ": prefab name " + pair.Key + " must match [A-Za-z0-9_-]+");
                }

                var entry = pair.Value as Dictionary<string, object>;
                var model = MiniGameJson.Text(entry, ModelKey);
                if (string.IsNullOrEmpty(model))
                {
                    throw new InvalidOperationException(manifest + ": " + pair.Key + " has no model");
                }

                var source = new Source { Name = pair.Key, Model = Physical(folder + "/" + model) };
                var animations = MiniGameJson.Text(entry, AnimationsKey);
                if (!string.IsNullOrEmpty(animations))
                {
                    source.Animations = Physical(folder + "/" + animations);
                }

                found[pair.Key] = source;
            }
        }

        // Builds every prefab and gives its objects stable ids; returns address -> prefab asset path.
        public static SortedDictionary<string, string> BuildAll(string packName, SortedDictionary<string, Source> sources,
            MiniGameStableIds ids)
        {
            var built = new SortedDictionary<string, string>(StringComparer.Ordinal);
            var folder = BuildFolder + "/" + packName + "/" + Folder;
            AssetDatabase.DeleteAsset(folder);
            if (sources.Count == 0)
            {
                return built;
            }

            EnsureFolder(folder);
            var shader = Shader.Find(ShaderName);
            if (shader == null)
            {
                throw new InvalidOperationException("The shader " + ShaderName + " is missing (com.windyverse.modbuild/Runtime)");
            }

            foreach (var pair in sources)
            {
                built[AddressPrefix + pair.Key + PrefabExtension] = new Builder(pair.Value, shader).Build(folder, ids);
            }

            return built;
        }

        private static string Physical(string assetPath)
        {
            return Path.GetFullPath(FileUtil.GetPhysicalPath(assetPath));
        }

        private static void EnsureFolder(string folder)
        {
            if (AssetDatabase.IsValidFolder(folder))
            {
                return;
            }

            var parent = Path.GetDirectoryName(folder).Replace('\\', '/');
            EnsureFolder(parent);
            AssetDatabase.CreateFolder(parent, Path.GetFileName(folder));
        }

        private sealed class Builder
        {
            private readonly Source _source;
            private readonly Shader _shader;
            private readonly Dictionary<int, Transform> _nodes = new Dictionary<int, Transform>();
            private readonly Dictionary<string, Transform> _paths = new Dictionary<string, Transform>(StringComparer.Ordinal);
            private readonly HashSet<string> _ambiguous = new HashSet<string>(StringComparer.Ordinal);
            private readonly Dictionary<int, Material> _materials = new Dictionary<int, Material>();
            private readonly Dictionary<long, Mesh> _meshes = new Dictionary<long, Mesh>();
            private readonly List<UnityEngine.Object> _assets = new List<UnityEngine.Object>();
            private readonly StringBuilder _report = new StringBuilder();
            private MiniGameGlb _model;
            private Material _defaultMaterial;
            private int _vertices;
            private int _triangles;

            public Builder(Source source, Shader shader)
            {
                _source = source;
                _shader = shader;
            }

            public string Build(string folder, MiniGameStableIds ids)
            {
                _model = MiniGameGlb.Load(_source.Model);
                var root = new GameObject(_source.Name);
                try
                {
                    foreach (var node in SceneRoots(_model))
                    {
                        CreateNode(node, root.transform, string.Empty);
                    }

                    var renderers = 0;
                    foreach (var pair in _nodes)
                    {
                        if (AddRenderer(pair.Key, pair.Value, root.transform))
                        {
                            renderers++;
                        }
                    }

                    _report.Append("Scene3D/" + _source.Name + ": " + _nodes.Count + " nodes, " + renderers +
                                   " renderers, " + _meshes.Count + " meshes, " + _vertices + " vertices, " +
                                   _triangles + " triangles, " + _materials.Count + " materials");
                    if (_source.Animations != null)
                    {
                        AddAnimations(root);
                    }

                    if (_assets.Count == 0)
                    {
                        throw new InvalidOperationException(_source.Model + " has no meshes");
                    }

                    // The main object takes the file's name, so it is an empty placeholder: the sub-assets keep
                    // their glTF names (the client recolours materials by name).
                    var containerPath = folder + "/" + _source.Name + ContainerExtension;
                    AssetDatabase.CreateAsset(new Mesh { name = _source.Name }, containerPath);
                    for (var i = 0; i < _assets.Count; i++)
                    {
                        AssetDatabase.AddObjectToAsset(_assets[i], containerPath);
                    }

                    AssetDatabase.SaveAssets();
                    var prefabPath = folder + "/" + _source.Name + PrefabExtension;
                    bool saved;
                    PrefabUtility.SaveAsPrefabAsset(root, prefabPath, out saved);
                    if (!saved)
                    {
                        throw new InvalidOperationException("The prefab did not save: " + prefabPath);
                    }

                    for (var i = 0; i < _assets.Count; i++)
                    {
                        ids.Add(_assets[i], containerPath + "#" + i);
                    }

                    AddIds(AssetDatabase.LoadAssetAtPath<GameObject>(prefabPath).transform, prefabPath, ids);

                    Debug.Log(_report.ToString());
                    return prefabPath;
                }
                finally
                {
                    UnityEngine.Object.DestroyImmediate(root);
                }
            }

            // Keys by sibling index: names may repeat.
            private static void AddIds(Transform node, string key, MiniGameStableIds ids)
            {
                ids.Add(node.gameObject, key);
                var components = node.GetComponents<Component>();
                for (var i = 0; i < components.Length; i++)
                {
                    ids.Add(components[i], key + "#" + i);
                }

                for (var i = 0; i < node.childCount; i++)
                {
                    AddIds(node.GetChild(i), key + "/" + i, ids);
                }
            }

            private static List<object> SceneRoots(MiniGameGlb glb)
            {
                var scene = glb.Item("scenes", MiniGameGlb.Int(glb.Json, "scene", 0));
                var nodes = MiniGameGlb.List(scene, "nodes");
                if (nodes == null)
                {
                    return new List<object>();
                }

                return nodes;
            }

            private void CreateNode(object index, Transform parent, string parentPath)
            {
                var nodeIndex = (int)(double)index;
                if (_nodes.ContainsKey(nodeIndex))
                {
                    throw new InvalidOperationException(_model.Path + ": node " + nodeIndex + " has two parents");
                }

                var node = _model.Item("nodes", nodeIndex);
                var name = NodeName(node, nodeIndex);
                var go = new GameObject(name);
                var transform = go.transform;
                transform.SetParent(parent, false);
                ApplyTransform(node, transform);
                _nodes.Add(nodeIndex, transform);

                var path = name;
                if (parentPath.Length > 0)
                {
                    path = parentPath + "/" + name;
                }

                if (_paths.ContainsKey(path))
                {
                    _ambiguous.Add(path);
                }
                else
                {
                    _paths.Add(path, transform);
                }

                var children = MiniGameGlb.List(node, "children");
                if (children == null)
                {
                    return;
                }

                foreach (var child in children)
                {
                    CreateNode(child, transform, path);
                }
            }

            private bool AddRenderer(int nodeIndex, Transform transform, Transform root)
            {
                var node = _model.Item("nodes", nodeIndex);
                if (!MiniGameGlb.Has(node, "mesh"))
                {
                    return false;
                }

                var meshIndex = MiniGameGlb.Int(node, "mesh", 0);
                var skinIndex = -1;
                if (MiniGameGlb.Has(node, "skin"))
                {
                    skinIndex = MiniGameGlb.Int(node, "skin", 0);
                }

                Material[] materials;
                var mesh = GetMesh(meshIndex, skinIndex, out materials);
                if (skinIndex < 0)
                {
                    transform.gameObject.AddComponent<MeshFilter>().sharedMesh = mesh;
                    transform.gameObject.AddComponent<MeshRenderer>().sharedMaterials = materials;
                    return true;
                }

                var skin = _model.Item("skins", skinIndex);
                var joints = MiniGameGlb.List(skin, "joints");
                var bones = new Transform[joints.Count];
                for (var i = 0; i < joints.Count; i++)
                {
                    if (!_nodes.TryGetValue((int)(double)joints[i], out bones[i]))
                    {
                        throw new InvalidOperationException(_model.Path + ": skin " + skinIndex + " joint " + joints[i] +
                                                            " is not in the scene");
                    }
                }

                var rootBone = transform;
                if (bones.Length > 0)
                {
                    rootBone = bones[0];
                }

                Transform skeleton;
                if (MiniGameGlb.Has(skin, "skeleton") && _nodes.TryGetValue(MiniGameGlb.Int(skin, "skeleton", 0), out skeleton))
                {
                    rootBone = skeleton;
                }

                var renderer = transform.gameObject.AddComponent<SkinnedMeshRenderer>();
                renderer.sharedMesh = mesh;
                renderer.sharedMaterials = materials;
                renderer.bones = bones;
                renderer.rootBone = rootBone;
                renderer.updateWhenOffscreen = false;
                renderer.localBounds = GenerousBounds(mesh.bounds, root, rootBone);
                return true;
            }

            // The mesh bounds (skin space, the prefab root at identity) in the root bone's space, grown so an
            // animated pose stays inside.
            private static Bounds GenerousBounds(Bounds meshBounds, Transform root, Transform rootBone)
            {
                var toBone = rootBone.worldToLocalMatrix * root.localToWorldMatrix;
                var local = new Bounds(toBone.MultiplyPoint3x4(meshBounds.center), Vector3.zero);
                for (var corner = 0; corner < 8; corner++)
                {
                    var offset = new Vector3(Sign(corner, 1) * meshBounds.extents.x, Sign(corner, 2) * meshBounds.extents.y,
                        Sign(corner, 4) * meshBounds.extents.z);
                    local.Encapsulate(toBone.MultiplyPoint3x4(meshBounds.center + offset));
                }

                var size = Mathf.Max(local.size.x, Mathf.Max(local.size.y, local.size.z)) * BoundsGrowth;
                return new Bounds(local.center, new Vector3(size, size, size));
            }

            private static float Sign(int corner, int bit)
            {
                if ((corner & bit) != 0)
                {
                    return 1f;
                }

                return -1f;
            }

            private Mesh GetMesh(int meshIndex, int skinIndex, out Material[] materials)
            {
                var info = _model.Item("meshes", meshIndex);
                var primitives = MiniGameGlb.List(info, "primitives");
                materials = new Material[primitives.Count];
                for (var i = 0; i < primitives.Count; i++)
                {
                    var primitive = (Dictionary<string, object>)primitives[i];
                    materials[i] = GetMaterial(MiniGameGlb.Int(primitive, "material", -1));
                }

                var key = ((long)meshIndex << 32) | (uint)skinIndex;
                if (_meshes.TryGetValue(key, out var cached))
                {
                    return cached;
                }

                var mesh = BuildMesh(info, meshIndex, skinIndex >= 0);
                if (skinIndex >= 0)
                {
                    mesh.bindposes = BindPoses(skinIndex);
                }

                _meshes.Add(key, mesh);
                _assets.Add(mesh);
                return mesh;
            }

            private Mesh BuildMesh(Dictionary<string, object> info, int meshIndex, bool skinned)
            {
                var primitives = MiniGameGlb.List(info, "primitives");
                var vertices = new List<Vector3>();
                var normals = new List<Vector3>();
                var uvs = new List<Vector2>();
                var colors = new List<Color>();
                var weights = new List<BoneWeight>();
                var submeshes = new List<List<int>>();
                var allNormals = true;
                var anyUv = false;
                var anyColor = false;
                var anyWeights = false;
                for (var p = 0; p < primitives.Count; p++)
                {
                    var primitive = (Dictionary<string, object>)primitives[p];
                    var mode = MiniGameGlb.Int(primitive, "mode", TrianglesMode);
                    if (mode != TrianglesMode)
                    {
                        throw new InvalidOperationException(_model.Path + ": mesh " + meshIndex + " primitive " + p +
                                                            " has mode " + mode + "; only TRIANGLES (4) is supported");
                    }

                    if (MiniGameGlb.Has(primitive, "targets"))
                    {
                        _report.Append("\n  warning: morph targets of mesh " + meshIndex + " are ignored");
                    }

                    var attributes = MiniGameJson.Object(primitive, "attributes");
                    if (!MiniGameGlb.Has(attributes, "POSITION"))
                    {
                        throw new InvalidOperationException(_model.Path + ": mesh " + meshIndex + " has no POSITION");
                    }

                    var start = vertices.Count;
                    var positions = _model.ReadFloats(MiniGameGlb.Int(attributes, "POSITION", 0), false);
                    var count = positions.Length / 3;
                    for (var i = 0; i < count; i++)
                    {
                        vertices.Add(new Vector3(-positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]));
                    }

                    if (MiniGameGlb.Has(attributes, "NORMAL"))
                    {
                        var values = _model.ReadFloats(MiniGameGlb.Int(attributes, "NORMAL", 0), false);
                        for (var i = 0; i < count; i++)
                        {
                            normals.Add(new Vector3(-values[i * 3], values[i * 3 + 1], values[i * 3 + 2]));
                        }
                    }
                    else
                    {
                        allNormals = false;
                        for (var i = 0; i < count; i++)
                        {
                            normals.Add(Vector3.up);
                        }
                    }

                    if (MiniGameGlb.Has(attributes, "TEXCOORD_0"))
                    {
                        anyUv = true;
                        var values = _model.ReadFloats(MiniGameGlb.Int(attributes, "TEXCOORD_0", 0), false);
                        Fill(uvs, start, Vector2.zero);
                        for (var i = 0; i < count; i++)
                        {
                            uvs.Add(new Vector2(values[i * 2], 1f - values[i * 2 + 1]));
                        }
                    }

                    if (MiniGameGlb.Has(attributes, "COLOR_0"))
                    {
                        anyColor = true;
                        var accessor = MiniGameGlb.Int(attributes, "COLOR_0", 0);
                        var components = _model.Components(accessor);
                        var values = _model.ReadFloats(accessor, false);
                        Fill(colors, start, Color.white);
                        for (var i = 0; i < count; i++)
                        {
                            var alpha = 1f;
                            if (components == 4)
                            {
                                alpha = values[i * 4 + 3];
                            }

                            colors.Add(new Color(values[i * components], values[i * components + 1],
                                values[i * components + 2], alpha).gamma);
                        }
                    }

                    if (skinned && MiniGameGlb.Has(attributes, "JOINTS_0") && MiniGameGlb.Has(attributes, "WEIGHTS_0"))
                    {
                        anyWeights = true;
                        var joints = _model.ReadInts(MiniGameGlb.Int(attributes, "JOINTS_0", 0));
                        var influence = _model.ReadFloats(MiniGameGlb.Int(attributes, "WEIGHTS_0", 0), true);
                        Fill(weights, start, new BoneWeight { weight0 = 1f });
                        for (var i = 0; i < count; i++)
                        {
                            weights.Add(Weight(joints, influence, i));
                        }
                    }

                    var triangles = new List<int>();
                    if (MiniGameGlb.Has(primitive, "indices"))
                    {
                        var indices = _model.ReadInts(MiniGameGlb.Int(primitive, "indices", 0));
                        for (var t = 0; t + 2 < indices.Length; t += 3)
                        {
                            triangles.Add(start + indices[t]);
                            triangles.Add(start + indices[t + 2]);
                            triangles.Add(start + indices[t + 1]);
                        }
                    }
                    else
                    {
                        for (var t = 0; t + 2 < count; t += 3)
                        {
                            triangles.Add(start + t);
                            triangles.Add(start + t + 2);
                            triangles.Add(start + t + 1);
                        }
                    }

                    submeshes.Add(triangles);
                    _triangles += triangles.Count / 3;
                }

                var mesh = new Mesh { name = MeshName(info, meshIndex) };
                if (vertices.Count > MaxUInt16Vertices)
                {
                    mesh.indexFormat = IndexFormat.UInt32;
                }

                mesh.SetVertices(vertices);
                mesh.SetNormals(normals);
                if (anyUv)
                {
                    Fill(uvs, vertices.Count, Vector2.zero);
                    mesh.SetUVs(0, uvs);
                }

                if (anyColor)
                {
                    Fill(colors, vertices.Count, Color.white);
                    mesh.SetColors(colors);
                }

                if (anyWeights)
                {
                    Fill(weights, vertices.Count, new BoneWeight { weight0 = 1f });
                    mesh.boneWeights = weights.ToArray();
                }

                mesh.subMeshCount = submeshes.Count;
                for (var i = 0; i < submeshes.Count; i++)
                {
                    mesh.SetTriangles(submeshes[i], i, false);
                }

                mesh.RecalculateBounds();
                if (!allNormals)
                {
                    mesh.RecalculateNormals();
                }

                _vertices += vertices.Count;
                return mesh;
            }

            private static void Fill<T>(List<T> list, int count, T value)
            {
                while (list.Count < count)
                {
                    list.Add(value);
                }
            }

            // The four influences sorted by weight, normalized to sum 1.
            private static BoneWeight Weight(int[] joints, float[] influence, int vertex)
            {
                var index = new int[MaxBoneInfluences];
                var weight = new float[MaxBoneInfluences];
                var sum = 0f;
                for (var i = 0; i < MaxBoneInfluences; i++)
                {
                    index[i] = joints[vertex * MaxBoneInfluences + i];
                    weight[i] = Mathf.Max(0f, influence[vertex * MaxBoneInfluences + i]);
                    sum += weight[i];
                }

                for (var i = 1; i < MaxBoneInfluences; i++)
                {
                    for (var j = i; j > 0 && weight[j] > weight[j - 1]; j--)
                    {
                        var w = weight[j];
                        weight[j] = weight[j - 1];
                        weight[j - 1] = w;
                        var b = index[j];
                        index[j] = index[j - 1];
                        index[j - 1] = b;
                    }
                }

                if (sum <= 0f)
                {
                    return new BoneWeight { boneIndex0 = index[0], weight0 = 1f };
                }

                return new BoneWeight
                {
                    boneIndex0 = index[0], weight0 = weight[0] / sum,
                    boneIndex1 = index[1], weight1 = weight[1] / sum,
                    boneIndex2 = index[2], weight2 = weight[2] / sum,
                    boneIndex3 = index[3], weight3 = weight[3] / sum,
                };
            }

            private Matrix4x4[] BindPoses(int skinIndex)
            {
                var skin = _model.Item("skins", skinIndex);
                var joints = MiniGameGlb.List(skin, "joints");
                var poses = new Matrix4x4[joints.Count];
                float[] values = null;
                if (MiniGameGlb.Has(skin, "inverseBindMatrices"))
                {
                    values = _model.ReadFloats(MiniGameGlb.Int(skin, "inverseBindMatrices", 0), false);
                }

                for (var i = 0; i < poses.Length; i++)
                {
                    if (values == null)
                    {
                        poses[i] = Matrix4x4.identity;
                        continue;
                    }

                    poses[i] = Mirror(ColumnMajor(values, i * 16));
                }

                return poses;
            }

            private Material GetMaterial(int index)
            {
                if (index < 0)
                {
                    if (_defaultMaterial == null)
                    {
                        _defaultMaterial = NewMaterial(DefaultMaterialName, Color.white);
                    }

                    return _defaultMaterial;
                }

                if (_materials.TryGetValue(index, out var cached))
                {
                    return cached;
                }

                var info = _model.Item("materials", index);
                var name = MiniGameJson.Text(info, "name");
                if (string.IsNullOrEmpty(name))
                {
                    name = "Material" + index;
                }

                var pbr = MiniGameJson.Object(info, "pbrMetallicRoughness");
                var factor = MiniGameGlb.Floats(pbr, "baseColorFactor");
                var color = Color.white;
                if (factor != null && factor.Length == 4)
                {
                    color = new Color(factor[0], factor[1], factor[2], factor[3]).gamma;
                }

                if (MiniGameGlb.Has(pbr, "baseColorTexture"))
                {
                    _report.Append("\n  warning: material " + name + " has a baseColorTexture; it is ignored");
                }

                var material = NewMaterial(name, color);
                _materials.Add(index, material);
                return material;
            }

            private Material NewMaterial(string name, Color color)
            {
                var material = new Material(_shader) { name = name };
                material.SetColor(ColorProperty, color);
                _assets.Add(material);
                return material;
            }

            private void AddAnimations(GameObject root)
            {
                var glb = MiniGameGlb.Load(_source.Animations);
                var nodePaths = new Dictionary<int, string>();
                foreach (var node in SceneRoots(glb))
                {
                    CollectPaths(glb, (int)(double)node, string.Empty, nodePaths);
                }

                var animations = glb.Array("animations");
                if (animations == null)
                {
                    throw new InvalidOperationException(_source.Animations + " has no animations");
                }

                var clips = new List<AnimationClip>();
                var keys = 0;
                var curves = 0;
                var unresolved = 0;
                var unsupported = 0;
                var unresolvedPaths = new SortedDictionary<string, int>(StringComparer.Ordinal);
                for (var a = 0; a < animations.Count; a++)
                {
                    var info = (Dictionary<string, object>)animations[a];
                    var name = MiniGameJson.Text(info, "name");
                    if (string.IsNullOrEmpty(name))
                    {
                        name = "Animation" + a;
                    }

                    var clip = new AnimationClip { name = name, legacy = true, frameRate = ClipFrameRate, wrapMode = WrapMode.Loop };
                    var samplers = MiniGameGlb.List(info, "samplers");
                    foreach (var channelValue in MiniGameGlb.List(info, "channels"))
                    {
                        var channel = (Dictionary<string, object>)channelValue;
                        var target = MiniGameJson.Object(channel, "target");
                        var property = MiniGameJson.Text(target, "path");
                        if (!MiniGameGlb.Has(target, "node"))
                        {
                            unresolved++;
                            continue;
                        }

                        var nodeIndex = MiniGameGlb.Int(target, "node", 0);
                        string path;
                        if (!nodePaths.TryGetValue(nodeIndex, out path) || !_paths.ContainsKey(path) ||
                            _ambiguous.Contains(path))
                        {
                            unresolved++;
                            var shown = path;
                            if (shown == null)
                            {
                                shown = "node " + nodeIndex;
                            }

                            unresolvedPaths[shown] = 1;
                            continue;
                        }

                        var sampler = (Dictionary<string, object>)samplers[MiniGameGlb.Int(channel, "sampler", 0)];
                        var added = AddChannel(glb, clip, path, property, sampler);
                        if (added == 0)
                        {
                            unsupported++;
                            continue;
                        }

                        curves += added;
                        keys += added * glb.Count(MiniGameGlb.Int(sampler, "input", 0));
                    }

                    clips.Add(clip);
                    _assets.Add(clip);
                }

                var animation = root.AddComponent<Animation>();
                AnimationUtility.SetAnimationClips(animation, clips.ToArray());
                animation.clip = null;
                animation.playAutomatically = false;
                animation.cullingType = AnimationCullingType.AlwaysAnimate;

                _report.Append("\n  " + clips.Count + " clips, " + curves + " curves, " + keys + " source keys, " +
                               unresolved + " unresolved channels, " + unsupported + " unsupported channels (weights)");
                var listed = 0;
                foreach (var pair in unresolvedPaths)
                {
                    if (listed++ >= ReportedUnresolved)
                    {
                        _report.Append("\n  ...");
                        break;
                    }

                    _report.Append("\n  unresolved: " + pair.Key);
                }

                foreach (var clip in clips)
                {
                    _report.Append("\n  clip " + clip.name + " " + clip.length.ToString("0.###") + " s");
                }
            }

            private static void CollectPaths(MiniGameGlb glb, int nodeIndex, string parentPath, Dictionary<int, string> paths)
            {
                var node = glb.Item("nodes", nodeIndex);
                var path = NodeName(node, nodeIndex);
                if (parentPath.Length > 0)
                {
                    path = parentPath + "/" + path;
                }

                paths[nodeIndex] = path;
                var children = MiniGameGlb.List(node, "children");
                if (children == null)
                {
                    return;
                }

                foreach (var child in children)
                {
                    CollectPaths(glb, (int)(double)child, path, paths);
                }
            }

            // Curves added for one channel (0 for an unsupported target path).
            private int AddChannel(MiniGameGlb glb, AnimationClip clip, string path, string property,
                Dictionary<string, object> sampler)
            {
                var interpolation = MiniGameJson.Text(sampler, "interpolation");
                var step = false;
                if (interpolation == "STEP")
                {
                    step = true;
                }
                else if (interpolation == "CUBICSPLINE")
                {
                    throw new InvalidOperationException(_source.Animations + ": CUBICSPLINE animation samplers are not supported");
                }
                else if (interpolation != null && interpolation != "LINEAR")
                {
                    throw new InvalidOperationException(_source.Animations + ": unknown interpolation " + interpolation);
                }

                var times = glb.ReadFloats(MiniGameGlb.Int(sampler, "input", 0), false);
                var values = glb.ReadFloats(MiniGameGlb.Int(sampler, "output", 0), false);
                if (property == "translation")
                {
                    MirrorVectors(values, 3, 0);
                    SetCurves(clip, path, "localPosition.", Vector3Names, times, values, step);
                    return 3;
                }

                if (property == "rotation")
                {
                    MirrorQuaternions(values);
                    SetCurves(clip, path, "localRotation.", QuaternionNames, times, values, step);
                    return 4;
                }

                if (property == "scale")
                {
                    SetCurves(clip, path, "localScale.", Vector3Names, times, values, step);
                    return 3;
                }

                return 0;
            }

            private static readonly string[] Vector3Names = { "x", "y", "z" };
            private static readonly string[] QuaternionNames = { "x", "y", "z", "w" };

            private static void MirrorVectors(float[] values, int components, int component)
            {
                for (var i = component; i < values.Length; i += components)
                {
                    values[i] = -values[i];
                }
            }

            // (x, y, z, w) -> (x, -y, -z, w), each key on the same hemisphere as the one before it.
            private static void MirrorQuaternions(float[] values)
            {
                for (var i = 0; i + 3 < values.Length; i += 4)
                {
                    values[i + 1] = -values[i + 1];
                    values[i + 2] = -values[i + 2];
                    if (i == 0)
                    {
                        continue;
                    }

                    var dot = values[i] * values[i - 4] + values[i + 1] * values[i - 3] + values[i + 2] * values[i - 2] +
                              values[i + 3] * values[i - 1];
                    if (dot < 0f)
                    {
                        for (var c = 0; c < 4; c++)
                        {
                            values[i + c] = -values[i + c];
                        }
                    }
                }
            }

            private static void SetCurves(AnimationClip clip, string path, string prefix, string[] names, float[] times,
                float[] values, bool step)
            {
                var components = names.Length;
                if (values.Length < times.Length * components)
                {
                    throw new InvalidOperationException("Animation " + clip.name + " " + path + ": fewer values than keys");
                }

                for (var c = 0; c < components; c++)
                {
                    clip.SetCurve(path, typeof(Transform), prefix + names[c], Curve(times, values, components, c, step));
                }
            }

            private static AnimationCurve Curve(float[] times, float[] values, int components, int component, bool step)
            {
                var count = times.Length;
                if (count == 0)
                {
                    return new AnimationCurve();
                }

                var first = values[component];
                var constant = true;
                for (var i = 1; i < count && constant; i++)
                {
                    constant = Mathf.Abs(values[i * components + component] - first) <= ConstantEpsilon;
                }

                if (constant)
                {
                    if (count == 1 || times[count - 1] <= times[0])
                    {
                        return new AnimationCurve(new Keyframe(times[0], first, 0f, 0f));
                    }

                    return new AnimationCurve(new Keyframe(times[0], first, 0f, 0f),
                        new Keyframe(times[count - 1], first, 0f, 0f));
                }

                var keys = new Keyframe[count];
                for (var i = 0; i < count; i++)
                {
                    var value = values[i * components + component];
                    if (step)
                    {
                        keys[i] = new Keyframe(times[i], value, float.PositiveInfinity, float.PositiveInfinity);
                        continue;
                    }

                    var inSlope = 0f;
                    var outSlope = 0f;
                    if (i > 0)
                    {
                        inSlope = Slope(times, values, components, component, i - 1);
                    }

                    if (i + 1 < count)
                    {
                        outSlope = Slope(times, values, components, component, i);
                    }

                    if (i == 0)
                    {
                        inSlope = outSlope;
                    }

                    if (i + 1 == count)
                    {
                        outSlope = inSlope;
                    }

                    keys[i] = new Keyframe(times[i], value, inSlope, outSlope);
                }

                return new AnimationCurve(keys);
            }

            private static float Slope(float[] times, float[] values, int components, int component, int from)
            {
                var dt = times[from + 1] - times[from];
                if (dt <= 0f)
                {
                    return 0f;
                }

                return (values[(from + 1) * components + component] - values[from * components + component]) / dt;
            }

            private static string NodeName(Dictionary<string, object> node, int index)
            {
                var name = MiniGameJson.Text(node, "name");
                if (string.IsNullOrEmpty(name))
                {
                    return "Node" + index;
                }

                return name;
            }

            private static string MeshName(Dictionary<string, object> info, int index)
            {
                var name = MiniGameJson.Text(info, "name");
                if (string.IsNullOrEmpty(name))
                {
                    return "Mesh" + index;
                }

                return name;
            }

            private static void ApplyTransform(Dictionary<string, object> node, Transform transform)
            {
                var matrix = MiniGameGlb.Floats(node, "matrix");
                if (matrix != null && matrix.Length == 16)
                {
                    var m = Mirror(ColumnMajor(matrix, 0));
                    transform.localPosition = m.GetColumn(3);
                    var x = (Vector3)m.GetColumn(0);
                    var y = (Vector3)m.GetColumn(1);
                    var z = (Vector3)m.GetColumn(2);
                    var scale = new Vector3(x.magnitude, y.magnitude, z.magnitude);
                    if (Vector3.Dot(Vector3.Cross(x, y), z) < 0f)
                    {
                        scale.x = -scale.x;
                        x = -x;
                    }

                    if (scale.y > 0f && scale.z > 0f)
                    {
                        transform.localRotation = Quaternion.LookRotation(z / scale.z, y / scale.y);
                    }

                    transform.localScale = scale;
                    return;
                }

                var t = MiniGameGlb.Floats(node, "translation");
                if (t != null && t.Length == 3)
                {
                    transform.localPosition = new Vector3(-t[0], t[1], t[2]);
                }

                var r = MiniGameGlb.Floats(node, "rotation");
                if (r != null && r.Length == 4)
                {
                    transform.localRotation = new Quaternion(r[0], -r[1], -r[2], r[3]);
                }

                var s = MiniGameGlb.Floats(node, "scale");
                if (s != null && s.Length == 3)
                {
                    transform.localScale = new Vector3(s[0], s[1], s[2]);
                }
            }

            private static Matrix4x4 ColumnMajor(float[] values, int offset)
            {
                var m = new Matrix4x4();
                for (var column = 0; column < 4; column++)
                {
                    for (var row = 0; row < 4; row++)
                    {
                        m[row, column] = values[offset + column * 4 + row];
                    }
                }

                return m;
            }

            // S * M * S with S = diag(-1, 1, 1, 1): row 0 and column 0 flip sign, m00 keeps it.
            private static Matrix4x4 Mirror(Matrix4x4 m)
            {
                for (var i = 1; i < 4; i++)
                {
                    m[0, i] = -m[0, i];
                    m[i, 0] = -m[i, 0];
                }

                return m;
            }
        }
    }
}
