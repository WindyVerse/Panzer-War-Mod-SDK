using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace WindyVerse.ModBuild
{
    // A small JSON reader for editor tools (the stage atlas manifest): objects become Dictionary<string, object>, arrays
    // List<object>, numbers double, plus string, bool and null. Throws FormatException on bad input.
    internal sealed class MiniGameJson
    {
        private const int HexDigits = 4;
        private const int HexRadix = 16;

        private readonly string _text;
        private int _at;

        private MiniGameJson(string text)
        {
            _text = text;
        }

        public static object Parse(string text)
        {
            var reader = new MiniGameJson(text);
            var value = reader.ReadValue();
            reader.SkipSpace();
            if (reader._at != text.Length)
            {
                throw new FormatException("Trailing content at " + reader._at);
            }

            return value;
        }

        public static Dictionary<string, object> Object(object value, string key)
        {
            var map = value as Dictionary<string, object>;
            if (map == null || !map.TryGetValue(key, out var found))
            {
                return null;
            }

            return found as Dictionary<string, object>;
        }

        public static double Number(Dictionary<string, object> map, string key, double fallback)
        {
            if (map == null || !map.TryGetValue(key, out var found) || !(found is double))
            {
                return fallback;
            }

            return (double)found;
        }

        public static string Text(Dictionary<string, object> map, string key)
        {
            if (map == null || !map.TryGetValue(key, out var found))
            {
                return null;
            }

            return found as string;
        }

        private object ReadValue()
        {
            SkipSpace();
            if (_at >= _text.Length)
            {
                throw new FormatException("Unexpected end");
            }

            var c = _text[_at];
            if (c == '{')
            {
                return ReadObject();
            }

            if (c == '[')
            {
                return ReadArray();
            }

            if (c == '"')
            {
                return ReadString();
            }

            if (Match("true"))
            {
                return true;
            }

            if (Match("false"))
            {
                return false;
            }

            if (Match("null"))
            {
                return null;
            }

            return ReadNumber();
        }

        private Dictionary<string, object> ReadObject()
        {
            var map = new Dictionary<string, object>(StringComparer.Ordinal);
            _at++;
            SkipSpace();
            if (Peek('}'))
            {
                _at++;
                return map;
            }

            while (true)
            {
                SkipSpace();
                var key = ReadString();
                SkipSpace();
                Expect(':');
                map[key] = ReadValue();
                SkipSpace();
                if (Peek(','))
                {
                    _at++;
                    continue;
                }

                Expect('}');
                return map;
            }
        }

        private List<object> ReadArray()
        {
            var list = new List<object>();
            _at++;
            SkipSpace();
            if (Peek(']'))
            {
                _at++;
                return list;
            }

            while (true)
            {
                list.Add(ReadValue());
                SkipSpace();
                if (Peek(','))
                {
                    _at++;
                    continue;
                }

                Expect(']');
                return list;
            }
        }

        private string ReadString()
        {
            Expect('"');
            var builder = new StringBuilder();
            while (_at < _text.Length)
            {
                var c = _text[_at++];
                if (c == '"')
                {
                    return builder.ToString();
                }

                if (c != '\\')
                {
                    builder.Append(c);
                    continue;
                }

                if (_at >= _text.Length)
                {
                    break;
                }

                var escape = _text[_at++];
                switch (escape)
                {
                    case 'n':
                        builder.Append('\n');
                        break;
                    case 't':
                        builder.Append('\t');
                        break;
                    case 'r':
                        builder.Append('\r');
                        break;
                    case 'b':
                        builder.Append('\b');
                        break;
                    case 'f':
                        builder.Append('\f');
                        break;
                    case 'u':
                        if (_at + HexDigits > _text.Length)
                        {
                            throw new FormatException("Bad escape at " + _at);
                        }

                        builder.Append((char)Convert.ToInt32(_text.Substring(_at, HexDigits), HexRadix));
                        _at += HexDigits;
                        break;
                    default:
                        builder.Append(escape);
                        break;
                }
            }

            throw new FormatException("Unterminated string");
        }

        private double ReadNumber()
        {
            var start = _at;
            while (_at < _text.Length && "+-0123456789.eE".IndexOf(_text[_at]) >= 0)
            {
                _at++;
            }

            if (start == _at || !double.TryParse(_text.Substring(start, _at - start), NumberStyles.Float,
                    CultureInfo.InvariantCulture, out var value))
            {
                throw new FormatException("Bad value at " + start);
            }

            return value;
        }

        private bool Match(string word)
        {
            if (string.CompareOrdinal(_text, _at, word, 0, word.Length) != 0)
            {
                return false;
            }

            _at += word.Length;
            return true;
        }

        private bool Peek(char c)
        {
            return _at < _text.Length && _text[_at] == c;
        }

        private void Expect(char c)
        {
            if (!Peek(c))
            {
                throw new FormatException("Expected '" + c + "' at " + _at);
            }

            _at++;
        }

        private void SkipSpace()
        {
            while (_at < _text.Length && char.IsWhiteSpace(_text[_at]))
            {
                _at++;
            }
        }
    }
}
