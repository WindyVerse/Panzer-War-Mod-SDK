using System;
using System.Text;
using UnityEditor;
using UnityEngine;

namespace WindyVerse.ModBuild
{
    // Batch-mode check of a built scene3d.bundle's prefabs:
    //   -executeMethod WindyVerse.ModBuild.MiniGameBundleInspect.Run -miniGameBundle <folder>/<platform>/scene3d.bundle
    // Logs the addresses and, per prefab, its hierarchy, renderers, materials, clips, rest-pose height and the first
    // bone's position after sampling each clip at t = 0.
    public static class MiniGameBundleInspect
    {
        private const string BundleArgument = "-miniGameBundle";
        private const int ExitSuccess = 0;
        private const int ExitFailure = 1;

        public static void Run()
        {
            AssetBundle bundle = null;
            try
            {
                var args = Environment.GetCommandLineArgs();
                var index = Array.IndexOf(args, BundleArgument);
                if (index < 0 || index + 1 >= args.Length)
                {
                    throw new ArgumentException("Missing " + BundleArgument);
                }

                bundle = AssetBundle.LoadFromFile(args[index + 1]);
                if (bundle == null)
                {
                    throw new InvalidOperationException("The bundle did not load: " + args[index + 1]);
                }

                var log = new StringBuilder("Bundle " + args[index + 1] + "\n");
                foreach (var name in bundle.GetAllAssetNames())
                {
                    log.Append("  asset " + name + "\n");
                    if (name.StartsWith(MiniGameScene3D.AddressPrefix, StringComparison.OrdinalIgnoreCase))
                    {
                        Describe(bundle.LoadAsset<GameObject>(name), log);
                    }
                }

                Debug.Log(log.ToString());
                bundle.Unload(true);
                EditorApplication.Exit(ExitSuccess);
            }
            catch (Exception e)
            {
                Debug.LogException(e);
                if (bundle != null)
                {
                    bundle.Unload(true);
                }

                EditorApplication.Exit(ExitFailure);
            }
        }

        private static void Describe(GameObject prefab, StringBuilder log)
        {
            var go = UnityEngine.Object.Instantiate(prefab);
            try
            {
                log.Append("  prefab " + prefab.name + ": depth " + Depth(go.transform) + ", transforms " +
                           go.GetComponentsInChildren<Transform>(true).Length + "\n");
                foreach (var filter in go.GetComponentsInChildren<MeshFilter>(true))
                {
                    log.Append("    mesh " + filter.name + ": " + filter.sharedMesh.vertexCount + " vertices, " +
                               filter.sharedMesh.subMeshCount + " submeshes\n");
                }

                var height = new Bounds();
                var hasHeight = false;
                foreach (var renderer in go.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                {
                    log.Append("    skinned " + renderer.name + ": " + renderer.sharedMesh.vertexCount + " vertices, " +
                               renderer.bones.Length + " bones, root " + renderer.rootBone.name + "\n");
                    var baked = new Mesh();
                    renderer.BakeMesh(baked, true);
                    var toWorld = renderer.transform.localToWorldMatrix;
                    foreach (var vertex in baked.vertices)
                    {
                        var world = toWorld.MultiplyPoint3x4(vertex);
                        if (!hasHeight)
                        {
                            height = new Bounds(world, Vector3.zero);
                            hasHeight = true;
                        }

                        height.Encapsulate(world);
                    }

                    UnityEngine.Object.DestroyImmediate(baked);
                }

                if (hasHeight)
                {
                    log.Append("    rest pose world bounds min " + height.min.ToString("F3") + " max " +
                               height.max.ToString("F3") + " (height " + height.size.y.ToString("F3") + " m)\n");
                }

                foreach (var renderer in go.GetComponentsInChildren<Renderer>(true))
                {
                    foreach (var material in renderer.sharedMaterials)
                    {
                        log.Append("    material " + renderer.name + " / " + material.name + " " + material.shader.name +
                                   " " + material.GetColor(MiniGameScene3D.ColorProperty) + "\n");
                    }
                }

                var animation = go.GetComponent<Animation>();
                if (animation == null)
                {
                    return;
                }

                var pelvis = FirstBone(go);
                var rest = Vector3.zero;
                if (pelvis != null)
                {
                    rest = pelvis.position;
                    log.Append("    " + pelvis.name + " rest " + rest.ToString("F3") + "\n");
                }

                log.Append("    clips " + animation.GetClipCount() + ", playAutomatically " + animation.playAutomatically +
                           ", culling " + animation.cullingType + "\n");
                foreach (var clip in AnimationUtility.GetAnimationClips(go))
                {
                    var line = "    clip " + clip.name + " " + clip.length.ToString("F3") + " s legacy " + clip.legacy +
                               " " + clip.wrapMode;
                    if (pelvis != null)
                    {
                        clip.SampleAnimation(go, 0f);
                        line += ", " + pelvis.name + " at 0: " + pelvis.position.ToString("F3");
                    }

                    log.Append(line + "\n");
                }
            }
            finally
            {
                UnityEngine.Object.DestroyImmediate(go);
            }
        }

        private static int Depth(Transform transform)
        {
            var deepest = 0;
            foreach (Transform child in transform)
            {
                deepest = Mathf.Max(deepest, Depth(child) + 1);
            }

            return deepest;
        }

        private static Transform FirstBone(GameObject go)
        {
            foreach (var renderer in go.GetComponentsInChildren<SkinnedMeshRenderer>(true))
            {
                if (renderer.rootBone != null)
                {
                    return renderer.rootBone;
                }
            }

            return null;
        }
    }
}
