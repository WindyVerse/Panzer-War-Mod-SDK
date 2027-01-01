using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEditor.Build.Content;
using UnityEditor.Build.Pipeline;
using UnityEditor.Build.Pipeline.Utilities;

namespace WindyVerse.ModBuild
{
    // Object ids for assets generated during the build. The default ids come from the file ids Unity draws at random for
    // a new asset, so unchanged sources would give a bundle with other bytes and every update would download it again.
    // A registered object gets its id from its key; every other object keeps the default one.
    internal sealed class MiniGameStableIds : Unity5PackedIdentifiers
    {
        private readonly Dictionary<string, string> _keys = new Dictionary<string, string>(StringComparer.Ordinal);

        // key: unique in the pack and the same in every build ("Assets/.../Player.prefab/0/2#1").
        public void Add(UnityEngine.Object asset, string key)
        {
            if (!AssetDatabase.TryGetGUIDAndLocalFileIdentifier(asset, out var guid, out long fileId))
            {
                throw new InvalidOperationException("Not a saved asset: " + key);
            }

            _keys.Add(Identity(guid, fileId), key);
        }

        public override long SerializationIndexFromObjectIdentifier(ObjectIdentifier objectID)
        {
            if (_keys.TryGetValue(Identity(objectID.guid.ToString(), objectID.localIdentifierInFile), out var key))
            {
                return BitConverter.ToInt64(HashingMethods.Calculate<MD4>(key).ToBytes(), 0);
            }

            return base.SerializationIndexFromObjectIdentifier(objectID);
        }

        private static string Identity(string guid, long fileId)
        {
            return guid + ":" + fileId;
        }
    }
}
