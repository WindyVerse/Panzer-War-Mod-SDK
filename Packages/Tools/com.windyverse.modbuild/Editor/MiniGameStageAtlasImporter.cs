using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using UnityEditor;
using UnityEditor.U2D.Sprites;
using UnityEngine;

namespace WindyVerse.ModBuild
{
    // The pages of a pre-packed stage atlas, Art/Stage/<Atlas>/<page>.png beside atlas.json (client contract
    // "Stage atlas"; `python Tools/ci.py minigame atlas` writes them): imported pixel for pixel (point filter, no
    // mipmaps, no compression, no alpha dilation) and cut into one sprite per manifest frame with the frame's name,
    // rectangle and pivot, so the editor shows the frames the runtime draws. The runtime reads the manifest itself;
    // nothing is repacked.
    public sealed class MiniGameStageAtlasImporter : AssetPostprocessor
    {
        public const string ManifestName = "atlas.json";

        private const string StageSegment = "/Art/Stage/";
        private const int MaxPageSize = 8192;
        private const string PageImageKey = "image";

        private static readonly string[] PlatformNames = { "Standalone", "Android", "iPhone" };

        private void OnPreprocessTexture()
        {
            if (!TryReadManifest(assetPath, out var manifest, out var pageName))
            {
                return;
            }

            var page = MiniGameJson.Object(MiniGameJson.Object(manifest, "pages"), pageName);
            var bilinear = MiniGameJson.Text(page, "filter") == "bilinear";
            var compressed = page != null && page.TryGetValue("compressed", out var flag) && flag is bool on && on;

            var importer = (TextureImporter)assetImporter;
            importer.textureType = TextureImporterType.Sprite;
            importer.spriteImportMode = SpriteImportMode.Multiple;
            importer.filterMode = bilinear ? FilterMode.Bilinear : FilterMode.Point;
            importer.wrapMode = TextureWrapMode.Clamp;
            importer.mipmapEnabled = false;
            importer.alphaIsTransparency = false;
            importer.sRGBTexture = true;
            importer.isReadable = false;
            importer.npotScale = TextureImporterNPOTScale.None;
            importer.textureCompression = compressed
                ? TextureImporterCompression.CompressedHQ
                : TextureImporterCompression.Uncompressed;
            importer.maxTextureSize = MaxPageSize;
            for (var i = 0; i < PlatformNames.Length; i++)
            {
                var settings = importer.GetPlatformTextureSettings(PlatformNames[i]);
                settings.overridden = !compressed;
                settings.format = compressed ? TextureImporterFormat.Automatic : TextureImporterFormat.RGBA32;
                settings.maxTextureSize = MaxPageSize;
                settings.textureCompression = importer.textureCompression;
                importer.SetPlatformTextureSettings(settings);
            }

            var pageHeight = (float)MiniGameJson.Number(MiniGameJson.Object(page, "size"), "height", 0);
            var rects = new List<SpriteRect>();
            var frames = MiniGameJson.Object(manifest, "frames");
            foreach (var pair in frames)
            {
                var frame = pair.Value as Dictionary<string, object>;
                if (MiniGameJson.Text(frame, "page") != pageName)
                {
                    continue;
                }

                var source = MiniGameJson.Object(frame, "source");
                var anchor = MiniGameJson.Object(frame, "anchor");
                var x = (float)MiniGameJson.Number(source, "x", 0);
                var y = (float)MiniGameJson.Number(source, "y", 0);
                var width = (float)MiniGameJson.Number(source, "width", 0);
                var height = (float)MiniGameJson.Number(source, "height", 0);

                // The manifest is y down from the page's top; Unity rects and pivots are y up.
                var rect = new SpriteRect();
                rect.name = pair.Key;
                rect.spriteID = StableId(pair.Key);
                rect.rect = new Rect(x, pageHeight - y - height, width, height);
                rect.alignment = SpriteAlignment.Custom;
                rect.pivot = new Vector2((float)MiniGameJson.Number(anchor, "x", 0.5),
                    1f - (float)MiniGameJson.Number(anchor, "y", 0.5));
                rect.border = Vector4.zero;
                rects.Add(rect);
            }

            var factory = new SpriteDataProviderFactories();
            factory.Init();
            var provider = factory.GetSpriteEditorDataProviderFromObject(importer);
            provider.InitSpriteEditorDataProvider();
            provider.SetSpriteRects(rects.ToArray());
            var names = provider.GetDataProvider<ISpriteNameFileIdDataProvider>();
            if (names != null)
            {
                var pairs = new List<SpriteNameFileIdPair>();
                for (var i = 0; i < rects.Count; i++)
                {
                    pairs.Add(new SpriteNameFileIdPair(rects[i].name, rects[i].spriteID));
                }

                names.SetNameFileIdPairs(pairs);
            }

            provider.Apply();
        }

        // A changed manifest re-cuts its pages.
        private static void OnPostprocessAllAssets(string[] importedAssets, string[] deletedAssets, string[] movedAssets,
            string[] movedFromAssetPaths)
        {
            for (var i = 0; i < importedAssets.Length; i++)
            {
                var path = importedAssets[i];
                if (Path.GetFileName(path) != ManifestName || path.IndexOf(StageSegment, StringComparison.Ordinal) < 0)
                {
                    continue;
                }

                foreach (var page in PageFiles(path))
                {
                    if (File.Exists(page))
                    {
                        AssetDatabase.ImportAsset(page, ImportAssetOptions.ForceUpdate);
                    }
                }
            }
        }

        // Asset paths of the pages a manifest names.
        public static List<string> PageFiles(string manifestPath)
        {
            var files = new List<string>();
            var folder = Path.GetDirectoryName(manifestPath).Replace('\\', '/');
            Dictionary<string, object> pages;
            try
            {
                pages = MiniGameJson.Object(MiniGameJson.Parse(File.ReadAllText(manifestPath)), "pages");
            }
            catch (FormatException)
            {
                return files;
            }

            if (pages == null)
            {
                return files;
            }

            foreach (var pair in pages)
            {
                var image = MiniGameJson.Text(pair.Value as Dictionary<string, object>, PageImageKey);
                if (!string.IsNullOrEmpty(image))
                {
                    files.Add(folder + "/" + image);
                }
            }

            return files;
        }

        private static bool TryReadManifest(string texturePath, out Dictionary<string, object> manifest,
            out string pageName)
        {
            manifest = null;
            pageName = null;
            if (texturePath.IndexOf(StageSegment, StringComparison.Ordinal) < 0)
            {
                return false;
            }

            var manifestPath = Path.GetDirectoryName(texturePath).Replace('\\', '/') + "/" + ManifestName;
            if (!File.Exists(manifestPath))
            {
                return false;
            }

            try
            {
                manifest = MiniGameJson.Parse(File.ReadAllText(manifestPath)) as Dictionary<string, object>;
            }
            catch (FormatException e)
            {
                Debug.LogError(manifestPath + ": " + e.Message);
                return false;
            }

            var pages = MiniGameJson.Object(manifest, "pages");
            if (pages == null || MiniGameJson.Object(manifest, "frames") == null)
            {
                return false;
            }

            var fileName = Path.GetFileName(texturePath);
            foreach (var pair in pages)
            {
                if (MiniGameJson.Text(pair.Value as Dictionary<string, object>, PageImageKey) == fileName)
                {
                    pageName = pair.Key;
                    return true;
                }
            }

            return false;
        }

        // The same sprite id on every import, so references to a frame survive a re-cut.
        private static GUID StableId(string name)
        {
            using (var md5 = MD5.Create())
            {
                var hash = md5.ComputeHash(Encoding.UTF8.GetBytes(name));
                var hex = new StringBuilder();
                for (var i = 0; i < hash.Length; i++)
                {
                    hex.Append(hash[i].ToString("x2"));
                }

                return new GUID(hex.ToString());
            }
        }
    }
}
