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
    // Batch-mode entry that builds a mini-game pack's ui.bundle for the active build target:
    //   -executeMethod WindyVerse.ModBuild.MiniGameBuild.Build -miniGamePack Packages/<package name>
    //       [-miniGameShared Packages/<shared>,Packages/<shared>] -miniGameOutput <folder>
    // The bundle holds UI/ (UXML, USS) of the shared sources and the pack under their pack-relative paths
    // ("UI/Gomoku/Main.uxml"; the pack wins on the same path) and one sprite atlas of every texture under their Art/,
    // addressed "Art/Sprites.spriteatlas"; a sprite keeps its file name without the extension ("icon.gomoku"). Each
    // Art/Stage/<Atlas>/ folder is a stage atlas of its own, addressed "Art/Stage/<Atlas>.spriteatlas", and stays out
    // of the UI atlas; a folder with atlas.json is pre-packed instead: its manifest, page PNGs and scenes/*.json go in
    // as they are, addressed "Art/Stage/<Atlas>/<file>" (MiniGameStageAtlasImporter). Each Scene3D/scene3d.json entry
    // becomes a prefab addressed "Scene3D/<Name>.prefab" (MiniGameScene3D; the pack wins on a name). The bundle lands in
    // <folder>/<platform>/ui.bundle (Docs/minigames.md).
    public static class MiniGameBuild
    {
        public const string AtlasAddress = "Art/Sprites.spriteatlas";

        private const string PackArgument = "-miniGamePack";
        private const string SharedArgument = "-miniGameShared";
        private const char SharedSeparator = ',';
        private const string OutputArgument = "-miniGameOutput";
        private const string BundleName = "ui.bundle";
        private const string UiFolder = "UI";
        private const string ArtFolder = "Art";
        private const string StageFolder = "Art/Stage";
        private const string StageAddressPrefix = "Art/Stage/";
        private const string AtlasAddressExtension = ".spriteatlas";
        private const string StageScenesFolder = "scenes";
        private const string JsonExtension = ".json";
        private const string AtlasFolder = "Assets/MiniGameBuild";
        private const string AtlasExtension = ".spriteatlasv2";
        private const string UxmlExtension = ".uxml";
        private const string UssExtension = ".uss";
        private const string TssExtension = ".tss";
        private const int AtlasPadding = 4;
        private const int AtlasMaxTextureSize = 2048;
        private const int ExitSuccess = 0;
        private const int ExitFailure = 1;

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
                var stageFiles = new SortedDictionary<string, string>(StringComparer.Ordinal);
                var scenePrefabs = new SortedDictionary<string, MiniGameScene3D.Source>(StringComparer.Ordinal);
                foreach (var root in roots)
                {
                    CollectUi(root, ui);
                    CollectTextures(root, textures);
                    CollectStageTextures(root, stageAtlases, stageFiles);
                    MiniGameScene3D.Collect(root, scenePrefabs);
                }

                var assets = new List<string>();
                var addresses = new List<string>();
                foreach (var pair in ui)
                {
                    addresses.Add(pair.Key);
                    assets.Add(pair.Value);
                }

                foreach (var pair in stageFiles)
                {
                    addresses.Add(pair.Key);
                    assets.Add(pair.Value);
                }

                var atlasPath = BuildAtlas(Path.GetFileName(packRoot), new List<string>(textures.Values), target);
                if (atlasPath != null)
                {
                    assets.Add(atlasPath);
                    addresses.Add(AtlasAddress);
                }

                foreach (var pair in stageAtlases)
                {
                    var stagePath = BuildAtlas(Path.GetFileName(packRoot) + "." + pair.Key,
                        new List<string>(pair.Value.Values), target);
                    if (stagePath != null)
                    {
                        assets.Add(stagePath);
                        addresses.Add(StageAddressPrefix + pair.Key + AtlasAddressExtension);
                    }
                }

                foreach (var pair in MiniGameScene3D.BuildAll(Path.GetFileName(packRoot), scenePrefabs))
                {
                    addresses.Add(pair.Key);
                    assets.Add(pair.Value);
                }

                if (assets.Count == 0)
                {
                    throw new InvalidOperationException("Nothing to build: " + packRoot + " has no UI/, Art/ or Scene3D/ assets");
                }

                var bundleFolder = Path.Combine(output, platform);
                BuildBundle(target, assets, addresses, bundleFolder);
                Debug.Log("Mini-game bundle built: " + Path.Combine(bundleFolder, BundleName) + " (" + assets.Count +
                          " assets)\n" + string.Join("\n", addresses));
                EditorApplication.Exit(ExitSuccess);
            }
            catch (Exception e)
            {
                Debug.LogException(e);
                EditorApplication.Exit(ExitFailure);
            }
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
        // its files to prePacked instead (address -> asset path).
        private static void CollectStageTextures(string root, SortedDictionary<string, Dictionary<string, string>> found,
            SortedDictionary<string, string> prePacked)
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
                    CollectPrePacked(atlasFolder, manifest, StageAddressPrefix + name + "/", prePacked);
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

        private static void BuildBundle(BuildTarget target, List<string> assets, List<string> addresses, string bundleFolder)
        {
            var staging = Path.Combine(Path.GetFullPath(Path.Combine(Application.dataPath, "..")), "Temp", "MiniGameBundle");
            if (Directory.Exists(staging))
            {
                Directory.Delete(staging, true);
            }

            var build = new AssetBundleBuild
            {
                assetBundleName = BundleName,
                assetNames = assets.ToArray(),
                addressableNames = addresses.ToArray(),
            };
            var content = new BundleBuildContent(new[] { build });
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
                var code = ContentPipeline.BuildAssetBundles(parameters, content, out results);
                if (code < ReturnCode.Success)
                {
                    throw new InvalidOperationException("The bundle build failed: " + code);
                }
            }
            finally
            {
                ContentPipeline.BuildCallbacks.PostDependencyCallback = savedPostDependency;
                ContentPipeline.BuildCallbacks.PostWritingCallback = savedPostWriting;
            }

            Directory.CreateDirectory(bundleFolder);
            File.Copy(Path.Combine(staging, BundleName), Path.Combine(bundleFolder, BundleName), true);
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
