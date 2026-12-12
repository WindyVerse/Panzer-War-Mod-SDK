using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace WindyVerse.ModBuild
{
    // A binary glTF 2.0 (.glb) file: its JSON (MiniGameJson values) and its BIN chunk, with typed accessor reads.
    // Only the GLB's own buffer is supported (no external .bin, no data URIs, no sparse accessors).
    internal sealed class MiniGameGlb
    {
        public const uint Magic = 0x46546C67; // "glTF"
        public const int Version = 2;

        private const uint JsonChunk = 0x4E4F534A;
        private const uint BinChunk = 0x004E4942;
        private const int HeaderBytes = 12;
        private const int ChunkHeaderBytes = 8;

        private const int ComponentByte = 5120;
        private const int ComponentUnsignedByte = 5121;
        private const int ComponentShort = 5122;
        private const int ComponentUnsignedShort = 5123;
        private const int ComponentUnsignedInt = 5125;
        private const int ComponentFloat = 5126;

        private const float ByteMax = 127f;
        private const float UnsignedByteMax = 255f;
        private const float ShortMax = 32767f;
        private const float UnsignedShortMax = 65535f;

        public readonly string Path;
        public readonly Dictionary<string, object> Json;
        private readonly byte[] _bin;

        private MiniGameGlb(string path, Dictionary<string, object> json, byte[] bin)
        {
            Path = path;
            Json = json;
            _bin = bin;
        }

        public static MiniGameGlb Load(string path)
        {
            var data = File.ReadAllBytes(path);
            if (data.Length < HeaderBytes || BitConverter.ToUInt32(data, 0) != Magic)
            {
                throw new InvalidOperationException(path + " is no binary glTF (.glb)");
            }

            var version = BitConverter.ToUInt32(data, 4);
            if (version != Version)
            {
                throw new InvalidOperationException(path + " is glTF " + version + ", not 2");
            }

            var length = (int)Math.Min(BitConverter.ToUInt32(data, 8), (uint)data.Length);
            Dictionary<string, object> json = null;
            byte[] bin = null;
            var at = HeaderBytes;
            while (at + ChunkHeaderBytes <= length)
            {
                var chunkLength = (int)BitConverter.ToUInt32(data, at);
                var chunkType = BitConverter.ToUInt32(data, at + 4);
                var start = at + ChunkHeaderBytes;
                if (start + chunkLength > length)
                {
                    throw new InvalidOperationException(path + ": a chunk runs past the end of the file");
                }

                if (chunkType == JsonChunk && json == null)
                {
                    json = MiniGameJson.Parse(Encoding.UTF8.GetString(data, start, chunkLength).TrimEnd(' ', '\0'))
                        as Dictionary<string, object>;
                }
                else if (chunkType == BinChunk && bin == null)
                {
                    bin = new byte[chunkLength];
                    Buffer.BlockCopy(data, start, bin, 0, chunkLength);
                }

                at = start + chunkLength;
            }

            if (json == null)
            {
                throw new InvalidOperationException(path + " has no JSON chunk");
            }

            if (bin == null)
            {
                bin = new byte[0];
            }

            return new MiniGameGlb(path, json, bin);
        }

        public List<object> Array(string key)
        {
            return List(Json, key);
        }

        public Dictionary<string, object> Item(string key, int index)
        {
            var list = Array(key);
            if (list == null || index < 0 || index >= list.Count)
            {
                throw new InvalidOperationException(Path + ": no " + key + "[" + index + "]");
            }

            return (Dictionary<string, object>)list[index];
        }

        public static List<object> List(Dictionary<string, object> map, string key)
        {
            if (map == null || !map.TryGetValue(key, out var found))
            {
                return null;
            }

            return found as List<object>;
        }

        public static int Int(Dictionary<string, object> map, string key, int fallback)
        {
            return (int)MiniGameJson.Number(map, key, fallback);
        }

        public static bool Has(Dictionary<string, object> map, string key)
        {
            return map != null && map.ContainsKey(key);
        }

        // Numbers of a JSON array (e.g. a node's translation); null when absent.
        public static float[] Floats(Dictionary<string, object> map, string key)
        {
            var list = List(map, key);
            if (list == null)
            {
                return null;
            }

            var values = new float[list.Count];
            for (var i = 0; i < list.Count; i++)
            {
                values[i] = (float)(double)list[i];
            }

            return values;
        }

        public int Count(int accessor)
        {
            return Int(Item("accessors", accessor), "count", 0);
        }

        public int Components(int accessor)
        {
            return ComponentsOf(MiniGameJson.Text(Item("accessors", accessor), "type"));
        }

        // count * components values; floats as they are, integer types normalized when the accessor says so (or
        // normalize is forced), otherwise their plain value.
        public float[] ReadFloats(int accessor, bool normalize)
        {
            var info = Item("accessors", accessor);
            var componentType = Int(info, "componentType", 0);
            var components = ComponentsOf(MiniGameJson.Text(info, "type"));
            var count = Int(info, "count", 0);
            var normalized = normalize || (info.TryGetValue("normalized", out var flag) && flag is bool && (bool)flag);
            var values = new float[count * components];
            if (!Has(info, "bufferView"))
            {
                return values;
            }

            RequireDense(info);
            int stride;
            var offset = Start(info, componentType, components, out stride);
            var size = ComponentSize(componentType);
            for (var i = 0; i < count; i++)
            {
                var element = offset + i * stride;
                for (var c = 0; c < components; c++)
                {
                    values[i * components + c] = ReadFloat(element + c * size, componentType, normalized);
                }
            }

            return values;
        }

        // Integer accessor values (indices, joints).
        public int[] ReadInts(int accessor)
        {
            var info = Item("accessors", accessor);
            var componentType = Int(info, "componentType", 0);
            var components = ComponentsOf(MiniGameJson.Text(info, "type"));
            var count = Int(info, "count", 0);
            var values = new int[count * components];
            if (!Has(info, "bufferView"))
            {
                return values;
            }

            RequireDense(info);
            int stride;
            var offset = Start(info, componentType, components, out stride);
            var size = ComponentSize(componentType);
            for (var i = 0; i < count; i++)
            {
                var element = offset + i * stride;
                for (var c = 0; c < components; c++)
                {
                    values[i * components + c] = ReadInt(element + c * size, componentType);
                }
            }

            return values;
        }

        private void RequireDense(Dictionary<string, object> accessor)
        {
            if (Has(accessor, "sparse"))
            {
                throw new InvalidOperationException(Path + ": sparse accessors are not supported");
            }
        }

        // Byte offset of the first element in the BIN chunk; stride from the buffer view or the packed element size.
        private int Start(Dictionary<string, object> accessor, int componentType, int components, out int stride)
        {
            var view = Item("bufferViews", Int(accessor, "bufferView", 0));
            if (Int(view, "buffer", 0) != 0)
            {
                throw new InvalidOperationException(Path + ": only the GLB's own buffer is supported");
            }

            var elementSize = ComponentSize(componentType) * components;
            stride = Int(view, "byteStride", 0);
            if (stride == 0)
            {
                stride = elementSize;
            }

            var offset = Int(view, "byteOffset", 0) + Int(accessor, "byteOffset", 0);
            var count = Int(accessor, "count", 0);
            if (count > 0 && offset + (count - 1) * stride + elementSize > _bin.Length)
            {
                throw new InvalidOperationException(Path + ": an accessor runs past the BIN chunk");
            }

            return offset;
        }

        private float ReadFloat(int at, int componentType, bool normalized)
        {
            if (componentType == ComponentFloat)
            {
                return BitConverter.ToSingle(_bin, at);
            }

            float value = ReadInt(at, componentType);
            if (!normalized)
            {
                return value;
            }

            if (componentType == ComponentUnsignedByte)
            {
                return value / UnsignedByteMax;
            }

            if (componentType == ComponentUnsignedShort)
            {
                return value / UnsignedShortMax;
            }

            if (componentType == ComponentByte)
            {
                return Math.Max(value / ByteMax, -1f);
            }

            if (componentType == ComponentShort)
            {
                return Math.Max(value / ShortMax, -1f);
            }

            return value;
        }

        private int ReadInt(int at, int componentType)
        {
            if (componentType == ComponentUnsignedByte)
            {
                return _bin[at];
            }

            if (componentType == ComponentByte)
            {
                return (sbyte)_bin[at];
            }

            if (componentType == ComponentUnsignedShort)
            {
                return BitConverter.ToUInt16(_bin, at);
            }

            if (componentType == ComponentShort)
            {
                return BitConverter.ToInt16(_bin, at);
            }

            if (componentType == ComponentUnsignedInt)
            {
                return (int)BitConverter.ToUInt32(_bin, at);
            }

            if (componentType == ComponentFloat)
            {
                return (int)BitConverter.ToSingle(_bin, at);
            }

            throw new InvalidOperationException(Path + ": unknown componentType " + componentType);
        }

        private int ComponentSize(int componentType)
        {
            if (componentType == ComponentByte || componentType == ComponentUnsignedByte)
            {
                return 1;
            }

            if (componentType == ComponentShort || componentType == ComponentUnsignedShort)
            {
                return 2;
            }

            if (componentType == ComponentUnsignedInt || componentType == ComponentFloat)
            {
                return 4;
            }

            throw new InvalidOperationException(Path + ": unknown componentType " + componentType);
        }

        private int ComponentsOf(string type)
        {
            if (type == "SCALAR")
            {
                return 1;
            }

            if (type == "VEC2")
            {
                return 2;
            }

            if (type == "VEC3")
            {
                return 3;
            }

            if (type == "VEC4" || type == "MAT2")
            {
                return 4;
            }

            if (type == "MAT3")
            {
                return 9;
            }

            if (type == "MAT4")
            {
                return 16;
            }

            throw new InvalidOperationException(Path + ": unknown accessor type " + type);
        }
    }
}
