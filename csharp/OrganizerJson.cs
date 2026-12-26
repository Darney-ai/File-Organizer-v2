using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Globalization;
using System.Text;
public class OrganizerJsonException : Exception {
    public int Line; public int Column;
    public OrganizerJsonException(string message, int line, int column) : base(message) { Line = line; Column = column; }
}
public static class OrganizerJson {
    public static object Parse(string text) {
        Reader reader = new Reader(text ?? "");
        reader.Space();
        if (reader.End) reader.Fail("the file is empty: it must hold { } with the settings");
        object value = reader.Value();
        reader.Space();
        if (!reader.End) reader.Fail("unexpected text after the closing '}'");
        return value;
    }
    class Reader {
        readonly string s; int i;
        public Reader(string text) { s = text; i = (text.Length > 0 && text[0] == '\uFEFF') ? 1 : 0; }
        public bool End { get { return i >= s.Length; } }
        public void Fail(string message) { Fail(message, i); }
        public void Fail(string message, int at) {
            int line = 1, column = 1;
            for (int k = 0; k < at && k < s.Length; k++) {
                if (s[k] == '\n') { line++; column = 1; }
                else if (s[k] != '\r' && s[k] != '\uFEFF') column++;
            }
            throw new OrganizerJsonException(message, line, column);
        }
        public void Space() { while (i < s.Length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) i++; }
        public object Value() {
            if (End) Fail("the file ends where a value is expected");
            char c = s[i];
            if (c == '{') return Obj();
            if (c == '[') return Arr();
            if (c == '"') return Str();
            if (c == 't') return Word("true", true);
            if (c == 'f') return Word("false", false);
            if (c == 'n') return Word("null", null);
            if (c == '-' || (c >= '0' && c <= '9')) return Num();
            if (c == '/') Fail("comments are not allowed in JSON (use a name starting with _ for a note)");
            if (c == '\'') Fail("text must be in double quotes, not single quotes");
            if (c == ',') Fail("a value is missing before this comma");
            if (c == ']' || c == '}') Fail("a value is missing before '" + c + "'");
            Fail("unexpected character '" + c + "'");
            return null;
        }
        object Word(string word, object value) {
            if (i + word.Length > s.Length || string.CompareOrdinal(s, i, word, 0, word.Length) != 0) Fail("unknown word: write true, false, null, a number, or text in double quotes");
            i += word.Length;
            return value;
        }
        object Obj() {
            OrderedDictionary map = new OrderedDictionary(StringComparer.OrdinalIgnoreCase);
            i++; Space();
            if (!End && s[i] == '}') { i++; return map; }
            while (true) {
                Space();
                if (End) Fail("the file ends before the closing '}'");
                if (s[i] != '"') {
                    if (s[i] == '\'') Fail("names must be in double quotes, not single quotes");
                    if (s[i] == '/') Fail("comments are not allowed in JSON (use a name starting with _ for a note)");
                    Fail("expected a name in double quotes");
                }
                int at = i;
                string name = Str();
                if (map.Contains(name) && !name.StartsWith("_")) {
                    string first = name;
                    foreach (object key in map.Keys) { if (string.Equals((string)key, name, StringComparison.OrdinalIgnoreCase)) { first = (string)key; break; } }
                    Fail(first == name ? "the name \"" + name + "\" appears twice" : "the name \"" + name + "\" appears twice (also as \"" + first + "\"; upper and lower case count as the same)", at);
                }
                Space();
                if (End || s[i] != ':') Fail("expected ':' after \"" + name + "\"");
                i++; Space();
                map[name] = Value();
                Space();
                if (End) Fail("the file ends before the closing '}'");
                if (s[i] == ',') { int comma = i; i++; Space(); if (!End && s[i] == '}') Fail("a stray comma before '}'", comma); continue; }
                if (s[i] == '}') { i++; return map; }
                Fail("expected ',' or '}' here (is a comma missing?)");
            }
        }
        object Arr() {
            List<object> list = new List<object>();
            i++; Space();
            if (!End && s[i] == ']') { i++; return list.ToArray(); }
            while (true) {
                Space();
                list.Add(Value());
                Space();
                if (End) Fail("the file ends before the closing ']'");
                if (s[i] == ',') { int comma = i; i++; Space(); if (!End && s[i] == ']') Fail("a stray comma before ']'", comma); continue; }
                if (s[i] == ']') { i++; return list.ToArray(); }
                Fail("expected ',' or ']' here (is a comma missing?)");
            }
        }
        string Str() {
            int start = i; i++;
            StringBuilder text = new StringBuilder();
            while (true) {
                if (End) Fail("this text is not closed with '\"'", start);
                char c = s[i++];
                if (c == '"') return text.ToString();
                if (c == '\\') {
                    if (End) Fail("this text is not closed with '\"'", start);
                    char e = s[i++];
                    switch (e) {
                        case '"': text.Append('"'); break;
                        case '\\': text.Append('\\'); break;
                        case '/': text.Append('/'); break;
                        case 'b': text.Append('\b'); break;
                        case 'f': text.Append('\f'); break;
                        case 'n': text.Append('\n'); break;
                        case 'r': text.Append('\r'); break;
                        case 't': text.Append('\t'); break;
                        case 'u': {
                            int code = 0;
                            if (i + 4 > s.Length || !int.TryParse(s.Substring(i, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out code)) Fail("\\u must be followed by four hex digits", i - 2);
                            text.Append((char)code); i += 4; break;
                        }
                        default: Fail("unknown escape \\" + e + ": in JSON a backslash is written \\\\ (for example \\\\d in a regular expression)", i - 2); break;
                    }
                }
                else if (c < ' ') Fail("a line break or tab inside a text value: write it as \\n or \\t", i - 1);
                else text.Append(c);
            }
        }
        object Num() {
            int start = i;
            if (s[i] == '-') i++;
            if (End || s[i] < '0' || s[i] > '9') Fail("a digit is expected after '-'", start);
            if (s[i] == '0') { i++; if (!End && s[i] >= '0' && s[i] <= '9') Fail("a number cannot start with 0", start); }
            else { while (!End && s[i] >= '0' && s[i] <= '9') i++; }
            bool whole = true;
            if (!End && s[i] == '.') { whole = false; i++; if (End || s[i] < '0' || s[i] > '9') Fail("a digit is expected after '.'"); while (!End && s[i] >= '0' && s[i] <= '9') i++; }
            if (!End && (s[i] == 'e' || s[i] == 'E')) { whole = false; i++; if (!End && (s[i] == '+' || s[i] == '-')) i++; if (End || s[i] < '0' || s[i] > '9') Fail("a digit is expected in the exponent"); while (!End && s[i] >= '0' && s[i] <= '9') i++; }
            string token = s.Substring(start, i - start);
            long whole64;
            if (whole && long.TryParse(token, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out whole64)) return whole64;
            return double.Parse(token, CultureInfo.InvariantCulture);
        }
    }
}
