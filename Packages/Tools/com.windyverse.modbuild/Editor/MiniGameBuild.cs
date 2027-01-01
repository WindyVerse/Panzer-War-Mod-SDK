using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEditor.Build.Content;
using UnityEditor.Build.Pipeline;
using UnityEditor.Build.Pipeline.Interfaces;
using UnityEditor.U2D;
using UnityEngine;
using UnityEngine.U2D;

namespace WindyVerse.ModBuild
{
    // Batch-mode entry that builds a mini-game pack's bundles for the active build target:
    //   -executeMethod WindyVerse.ModBuild.MiniGameBuild.Build -miniGamePack Packages/<package name>
    //       [-miniGameShared Packages/<shared>,Packages/<shared>] -miniGameOutput <folder>
    // They land in <folder>/<platform>/ (Docs/minigames.md), named as the client's PackBundles names them. An update
    // downloads only the bundles that changed, so art that changes on its own has its own bundle:
    // - ui.bundle: UI/ (UXML, USS) of the shared sources and the pack under their pack-relative paths
    //   ("UI/Gomoku/Main.uxml"; the pack wins on the same path) and one sprite atlas of every texture under their Art/,
    //   addressed "Art/Sprites.spriteatlas"; a sprite keeps its file name without the extension ("icon.gomoku").
    // - stage.<atlas>.bundle (lowercase): one Art/Stage/<Atlas>/ folder, a stage atlas of its own addressed
    //   "Art/Stage/<Atlas>.spriteatlas"; a folder with atlas.json is pre-packed instead: its manifest, page PNGs and
    //   scenes/*.json go in as they are, addressed "Art/Stage/<Atlas>/<file>" (MiniGameStageAtlasImporter).
    // - scene3d.bundle: each Scene3D/scene3d.json entry as a prefab addressed "Scene3D/<Name>.prefab" (MiniGameScene3D;
    //   the pack wins on a name).
    // The same sources must give the same bytes: generated assets keep fixed GUIDs and ids (MiniGameStableIds).
    public static class MiniGameBuild
    {
        public const string AtlasAddress = "Art/Sprites.spriteatlas";

        private const string PackArgument = "-miniGamePack";
        private const string SharedArgument = "-miniGameShared";
        private const char SharedSeparator = ',';
        private const string OutputArgument = "-miniGameOutput";
        private const string UiBundle = "ui.bundle";
        private const string Scene3DBundle = "scene3d.bundle";
        private const string StageBundlePrefix = "stage.";
        private const string BundleExtension = ".bundle";
        private const string UiFolder = "UI";
        private const string ArtFolder = "Art";
        private const string StageFolder = "Art/Stage";
        private const string StageAddressPrefix = "Art/Stage/";
        private const string AtlasAddressExtension = ".spriteatlas";
        private const string StageScenesFolder = "scenes";
        private const string JsonExtension = ".json";
        private const string AtlasFolder = "Assets/MiniGameBuild";
        private const string AtlasExtension = ".spriteatlasv2";
        private const string MetaExtension = ".meta";
        private const string UxmlExtension = ".uxml";
        private const string UssExtension = ".uss";
        private const string TssExtension = ".tss";
        private const int AtlasPadding = 4;
        private const int AtlasMaxTextureSize = 2048;
        private const int ExitSuccess = 0;
        private const int ExitFailure = 1;

        // The assets of one bundle and their addresses, index by index.
        private sealed class BundleContent
        {
            public readonly List<string> Assets = new List<string>();
            public readonly List<string> Addresses = new List<string>();
        }

        public static void Build()
        {
            try
            {
                var packRoot = Arg(PackArgument).TrimEnd('/');
                var output = Arg(OutputArgument);
                var target = EditorUserBuildSettings.activeBuildTarget;
                var platform = PlatformName(target);

                // Shared sources first, the pack last: a later root replaces an earlier one's file at the same path.
                var roots = new List<string>();
                foreach (var shared in OptionalArg(SharedArgument).Split(SharedSeparator))
                {
                    if (shared.Trim().Length > 0)
                    {
                        roots.Add(shared.Trim().TrimEnd('/'));
                    }
                }

                roots.Add(packRoot);
                var ui = new Dictionary<string, string>();
                var textures = new Dictionary<string, string>();
                var stageAtlases = new SortedDictionary<string, Dictionary<string, string>>(StringComparer.Ordinal);
                var prePacked = new SortedDictionary<string, SortedDictionary<string, string>>(StringComparer.Ordinal);
                var scenePrefabs = new SortedDictionary<string, MiniGameScene3D.Source>(StringComparer.Ordinal);
                foreach (var root in roots)
                {
                    CollectUi(root, ui);
                    CollectTextures(root, textures);
                    CollectStageTextures(root, stageAtlases, prePacked);
                    MiniGameScene3D.Collect(root, scenePrefabs);
                }

                var bundles = new SortedDictionary<string, BundleContent>(StringComparer.Ordinal);
                foreach (var pair in ui)
                {
                    AddAsset(bundles, UiBundle, pair.Key, pair.Value);
                }

                foreach (var atlas in prePacked)
                {
                    foreach (var pair in atlas.Value)
                    {
                        AddAsset(bundles, StageBundle(atlas.Key), pair.Key, pair.Value);
                    }
                }

                var atlasPath = BuildAtlas(Path.GetFileName(packRoot), new List<string>(textures.Values), target);
                if (atlasPath != null)
                {
                    AddAsset(bundles, UiBundle, AtlasAddress, atlasPath);
                }

                // A mode pack on the battle HUD has only its icon; the client needs the bundle either way.
                if (!bundles.ContainsKey(UiBundle))
                {
                    throw new InvalidOperationException("Nothing to build: " + packRoot + " has no UI/ or Art/ assets");
                }

                foreach (var pair in stageAtlases)
                {
                    var stagePath = BuildAtlas(Path.GetFileName(packRoot) + "." + pair.Key,
                        new List<string>(pair.Value.Values), target);
                    if (stagePath != null)
                    {
                        AddAsset(bundles, StageBundle(pair.Key), StageAddressPrefix + pair.Key + AtlasAddressExtension,
                            stagePath);
                    }
                }

                var ids = new MiniGameStableIds();
                foreach (var pair in MiniGameScene3D.BuildAll(Path.GetFileName(packRoot), scenePrefabs, ids))
                {
                    AddAsset(bundles, Scene3DBundle, pair.Key, pair.Value);
                }

                var bundleFolder = Path.Combine(output, platform);
                BuildBundles(target, bundles, ids, bundleFolder);
                foreach (var pair in bundles)
                {
                    Debug.Log("Mini-game bundle built: " + Path.Combine(bundleFolder, pair.Key) + " (" +
                              pair.Value.Assets.Count + " assets)\n" + string.Join("\n", pair.Value.Addresses));
                }

                EditorApplication.Exit(ExitSuccess);
            }
            catch (Exception e)
            {
                Debug.LogException(e);
                EditorApplication.Exit(ExitFailure);
            }
        }

        private static void AddAsset(SortedDictionary<string, BundleContent> bundles, string bundleName, string address,
            string assetPath)
        {
            if (!bundles.TryGetValue(bundleName, out var content))
            {
                content = new BundleContent();
                bundles.Add(bundleName, content);
            }

            content.Addresses.Add(address);
            content.Assets.Add(assetPath);
        }

        private static string StageBundle(string atlasName)
        {
            return StageBundlePrefix + atlasName.ToLowerInvariant() + BundleExtension;
        }

        // The platform folder names of the pack format (client Docs/dev/MiniGame/README.md, "Pack format").
        private static string PlatformName(BuildTarget target)
        {
            switch (target)
            {
                case BuildTarget.StandaloneWindows64:
                    return "windows";
                case BuildTarget.Android:
                    return "android";
                case BuildTarget.iOS:
                    return "ios";
                case BuildTarget.StandaloneOSX:
                    return "osx";
                default:
                    throw new InvalidOperationException("Mini-game bundles are not built for " + target);
            }
        }

        // Pack-relative address -> asset path of every UXML / USS under root/UI.
        private static void CollectUi(string root, Dictionary<string, string> found)
        {
            var folder = root + "/" + UiFolder;
            if (!AssetDatabase.IsValidFolder(folder))
            {
                return;
            }

            foreach (var guid in AssetDatabase.FindAssets(string.Empty, new[] { folder }))
            {
                var path = AssetDatabase.GUIDToAssetPath(guid);
                var extension = Path.GetExtension(path).ToLowerInvariant();
                if (extension == UxmlExtension || extension == UssExtension || extension == TssExtension)
                {
                    found[path.Substring(root.Length + 1)] = path;
                }
            }
        }

        // Sprite name (file name without the extension) -> asset path of every texture under root/Art, except the
        // stage atlases under root/Art/Stage.
        private static void CollectTextures(string root, Dictionary<string, string> found)
        {
            var folder = root + "/" + ArtFolder;
            if (!AssetDatabase.IsValidFolder(folder))
            {
                return;
            }

            var stagePrefix = root + "/" + StageFolder + "/";
            foreach (var guid in AssetDatabase.FindAssets("t:Texture2D", new[] { folder }))
            {
                var path = AssetDatabase.GUIDToAssetPath(guid);
                if (!path.StartsWith(stagePrefix, StringComparison.Ordinal))
                {
                    found[Path.GetFileNameWithoutExtension(path)] = path;
                }
            }
        }

        // Atlas name (the folder under root/Art/Stage) -> sprite name -> texture path; a pre-packed atlas folder adds
        // its files to prePacked instead (atlas name -> address -> asset path).
        private static void CollectStageTextures(string root, SortedDictionary<string, Dictionary<string, string>> found,
            SortedDictionary<string, SortedDictionary<string, string>> prePacked)
        {
            var folder = root + "/" + StageFolder;
            if (!AssetDatabase.IsValidFolder(folder))
            {
                return;
            }

            foreach (var atlasFolder in AssetDatabase.GetSubFolders(folder))
            {
                var name = Path.GetFileName(atlasFolder);
                var manifest = atlasFolder + "/" + MiniGameStageAtlasImporter.ManifestName;
                if (File.Exists(manifest))
                {
                    found.Remove(name);
                    if (!prePacked.TryGetValue(name, out var files))
                    {
                        files = new SortedDictionary<string, string>(StringComparer.Ordinal);
                        prePacked.Add(name, files);
                    }

                    CollectPrePacked(atlasFolder, manifest, StageAddressPrefix + name + "/", files);
                    continue;
                }

                if (!found.TryGetValue(name, out var textures))
                {
                    textures = new Dictionary<string, string>();
                    found.Add(name, textures);
                }

                foreach (var guid in AssetDatabase.FindAssets("t:Texture2D", new[] { atlasFolder }))
                {
                    var path = AssetDatabase.GUIDToAssetPath(guid);
                    textures[Path.GetFileNameWithoutExtension(path)] = path;
                }
            }
        }

        private static void CollectPrePacked(string atlasFolder, string manifest, string addressPrefix,
            SortedDictionary<string, string> found)
        {
            found[addressPrefix + MiniGameStageAtlasImporter.ManifestName] = manifest;
            foreach (var page in MiniGameStageAtlasImporter.PageFiles(manifest))
            {
                if (AssetDatabase.LoadAssetAtPath<Texture2D>(page) == null)
                {
                    throw new InvalidOperationException("Stage atlas page missing or not imported: " + page);
                }

                found[addressPrefix + Path.GetFileName(page)] = page;
            }

            var scenes = atlasFolder + "/" + StageScenesFolder;
            if (!AssetDatabase.IsValidFolder(scenes))
            {
                return;
            }

            foreach (var guid in AssetDatabase.FindAssets("t:TextAsset", new[] { scenes }))
            {
                var path = AssetDatabase.GUIDToAssetPath(guid);
                if (path.EndsWith(JsonExtension, StringComparison.OrdinalIgnoreCase))
                {
                    found[addressPrefix + StageScenesFolder + "/" + Path.GetFileName(path)] = path;
                }
            }
        }

        // The textures become single sprites in one atlas, created beside the build (Assets/MiniGameBuild, not
        // committed) and packed for the target. Null when there are none.
        private static string BuildAtlas(string atlasName, List<string> texturePaths, BuildTarget target)
        {
            var sprites = new List<UnityEngine.Object>();
            foreach (var path in texturePaths)
            {
                EnsureSprite(path);
                var texture = AssetDatabase.LoadAssetAtPath<Texture2D>(path);
                if (texture != null)
                {
                    sprites.Add(texture);
                }
            }

            if (sprites.Count == 0)
            {
                return null;
            }

            if (EditorSettings.spritePackerMode != SpritePackerMode.SpriteAtlasV2)
            {
                throw new InvalidOperationException("The project must pack Sprite Atlas V2 (Project Settings > Editor), not " +
                                                    EditorSettings.spritePackerMode);
            }

            if (!AssetDatabase.IsValidFolder(AtlasFolder))
            {
                AssetDatabase.CreateFolder("Assets", Path.GetFileName(AtlasFolder));
            }

            var atlasPath = AtlasFolder + "/" + atlasName + AtlasExtension;
            AssetDatabase.DeleteAsset(atlasPath);
            var atlasAsset = new SpriteAtlasAsset();
            atlasAsset.Add(sprites.ToArray());
            SpriteAtlasAsset.Save(atlasAsset, atlasPath);
            // The object ids in the bundle come from the GUID: a fixed one, or unchanged art would give other bytes.
            File.WriteAllText(atlasPath + MetaExtension,
                "fileFormatVersion: 2\nguid: " + Hash128.Compute(atlasPath) + "\n");
            AssetDatabase.ImportAsset(atlasPath, ImportAssetOptions.ForceSynchronousImport);

            var importer = (SpriteAtlasImporter)AssetImporter.GetAtPath(atlasPath);
            importer.includeInBuild = true;
            importer.packingSettings = new SpriteAtlasPackingSettings
            {
                padding = AtlasPadding,
                enableRotation = false,
                enableTightPacking = false,
                enableAlphaDilation = true,
            };
            importer.textureSettings = new SpriteAtlasTextureSettings
            {
                generateMipMaps = false,
                sRGB = true,
                filterMode = FilterMode.Bilinear,
                readable = false,
            };
            var platformSettings = importer.GetPlatformSettings(BuildPipeline.GetBuildTargetName(target));
            platformSettings.overridden = true;
            platformSettings.maxTextureSize = AtlasMaxTextureSize;
            importer.SetPlatformSettings(platformSettings);
            importer.SaveAndReimport();

            var atlas = AssetDatabase.LoadAssetAtPath<SpriteAtlas>(atlasPath);
            if (atlas == null)
            {
                throw new InvalidOperationException("The sprite atlas did not import: " + atlasPath);
            }

            SpriteAtlasUtility.PackAtlases(new[] { atlas }, target);
            Debug.Log("Mini-game atlas " + atlasPath + ": " + atlas.spriteCount + " sprites");
            return atlasPath;
        }

        // A texture under Art/ is a sprite the Lua side names by file name; an import set otherwise is corrected
        // here (commit the changed .meta).
        private static void EnsureSprite(string path)
        {
            var importer = AssetImporter.GetAtPath(path) as TextureImporter;
            if (importer == null)
            {
                return;
            }

            if (importer.textureType == TextureImporterType.Sprite && importer.spriteImportMode == SpriteImportMode.Single)
            {
                return;
            }

            Debug.LogWarning("Importing " + path + " as a single sprite (commit its .meta)");
            importer.textureType = TextureImporterType.Sprite;
            importer.spriteImportMode = SpriteImportMode.Single;
            importer.mipmapEnabled = false;
            importer.SaveAndReimport();
        }

        private static void BuildBundles(BuildTarget target, SortedDictionary<string, BundleContent> bundles,
            MiniGameStableIds ids, string bundleFolder)
        {
            var staging = Path.Combine(Path.GetFullPath(Path.Combine(Application.dataPath, "..")), "Temp", "MiniGameBundle");
            if (Directory.Exists(staging))
            {
                Directory.Delete(staging, true);
            }

            var builds = new List<AssetBundleBuild>();
            foreach (var pair in bundles)
            {
                builds.Add(new AssetBundleBuild
                {
                    assetBundleName = pair.Key,
                    assetNames = pair.Value.Assets.ToArray(),
                    addressableNames = pair.Value.Addresses.ToArray(),
                });
            }

            var content = new BundleBuildContent(builds);
            var parameters = new BundleBuildParameters(target, BuildPipeline.GetBuildTargetGroup(target), staging)
            {
                BundleCompression = UnityEngine.BuildCompression.LZ4,
            };
            // The FMOD editor hooks SBP to refresh banks; its native library is absent on Linux runners and the
            // hook throws, failing the build. Mini-games carry no FMOD content.
            var savedPostDependency = ContentPipeline.BuildCallbacks.PostDependencyCallback;
            var savedPostWriting = ContentPipeline.BuildCallbacks.PostWritingCallback;
            ContentPipeline.BuildCallbacks.PostDependencyCallback = null;
            ContentPipeline.BuildCallbacks.PostWritingCallback = null;
            try
            {
                IBundleBuildResults results;
                var tasks = DefaultBuildTasks.Create(DefaultBuildTasks.Preset.AssetBundleCompatible);
                var code = ContentPipeline.BuildAssetBundles(parameters, content, out results, tasks, ids);
                if (code < ReturnCode.Success)
                {
                    throw new InvalidOperationException("The bundle build failed: " + code);
                }

                foreach (var pair in results.BundleInfos)
                {
                    // The client opens a stage bundle only when its atlas is used, so nothing may need another bundle.
                    if (pair.Value.Dependencies.Length > 0)
                    {
                        throw new InvalidOperationException(pair.Key + " uses assets of " +
                                                            string.Join(", ", pair.Value.Dependencies) +
                                                            "; UI/ and Scene3D/ must not reference files under " + StageFolder);
                    }
                }
            }
            finally
            {
                ContentPipeline.BuildCallbacks.PostDependencyCallback = savedPostDependency;
                ContentPipeline.BuildCallbacks.PostWritingCallback = savedPostWriting;
            }

            Directory.CreateDirectory(bundleFolder);
            foreach (var old in Directory.GetFiles(bundleFolder, "*" + BundleExtension))
            {
                File.Delete(old);
            }

            foreach (var name in bundles.Keys)
            {
                File.Copy(Path.Combine(staging, name), Path.Combine(bundleFolder, name));
            }
        }

        private static string OptionalArg(string name)
        {
            var args = Environment.GetCommandLineArgs();
            var index = Array.IndexOf(args, name);
            if (index < 0 || index + 1 >= args.Length)
            {
                return string.Empty;
            }

            return args[index + 1];
        }

        private static string Arg(string name)
        {
            var args = Environment.GetCommandLineArgs();
            var index = Array.IndexOf(args, name);
            if (index < 0 || index + 1 >= args.Length || string.IsNullOrWhiteSpace(args[index + 1]))
            {
                throw new ArgumentException("Missing build argument " + name);
            }

            return args[index + 1];
        }
    }
}
