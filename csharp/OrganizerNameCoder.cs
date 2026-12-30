using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;

// Puts codes (N1, N2...) in place of the names of folders and files in text: the same name gets the same code in
// every file, so rows still line up. Names the organizer's own lists know (Desktop, Games, bin...) stay readable.
// The key (code -> name) is kept by the tester and never goes into the testing data.
public sealed class OrganizerNameCoder {
    private readonly Dictionary<string, string> codeOf = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    private readonly List<string> codes = new List<string>();
    private readonly Dictionary<string, List<string>> namesOf = new Dictionary<string, List<string>>(StringComparer.Ordinal);
    // Known names in any case: "d:\olena" learned hides "Olena" and "OLENA" in other text too.
    private readonly HashSet<string> known = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    // The same names as they were spelled, and the organizer's own words (from its script, without comments): a word
    // of its own, spelled its way ("the profile folders"), stays when a known name is spelled otherwise ("Profile").
    private readonly HashSet<string> knownExact = new HashSet<string>(StringComparer.Ordinal);
    private readonly HashSet<string> ownWords = new HashSet<string>(StringComparer.Ordinal);
    // The words of the organizer's own default settings, as the list of effective settings shows them.
    private readonly HashSet<string> defaultWords = new HashSet<string>(StringComparer.Ordinal);
    // The same for each setting, with the languages of its lists ("summer" is a default of EventWords, not of
    // NeverRemoveNames, where it is a tester's own word).
    private readonly Dictionary<string, HashSet<string>> settingDefaults = new Dictionary<string, HashSet<string>>(StringComparer.OrdinalIgnoreCase);
    // Lines of the logs that only go on with one of the organizer's lines about the settings (LearnLog): coded whole,
    // after the log's own time at their start if they have one (its length).
    private readonly Dictionary<string, int> wholeLines = new Dictionary<string, int>(StringComparer.Ordinal);
    private readonly HashSet<string> knownReadable = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> firstKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, string> forced = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    private readonly List<string> forcedTexts = new List<string>();
    private readonly List<string> forcedFirst = new List<string>();
    // Forced words of two letters: hidden where quotes or brackets hold them ('Ян'), not inside other words.
    private readonly List<string> forcedShort = new List<string>();
    private readonly List<string> protectedTexts = new List<string>();
    private readonly List<string> ownPlaces = new List<string>();
    private readonly HashSet<string> readable = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> extensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, bool> readableCache = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
    private readonly List<Regex> readablePatterns = new List<Regex>();
    private Regex copyMark;
    private int nextCode = 1;
    private int longest = 0;
    private int serialCount = 0;

    // What the organizer writes right after a path in its log lines. A known name followed by one of these ends there
    // (", which you chose not to move"; "(...\keep-in-place.json) is not valid JSON"; "(D:\Docs); the other copy";
    // "-> X:\...\Album; the original is now at"; "Scanned: D:\Photos · 14 files"; "D:\a.jpg  | undo:"; "D:\Mods is
    // inside the game (has ..."; "D:\Tool\Sub is inside a running program or installed app (D:\Tool)"; "C:\Windows could
    // not be looked up"). Only the organizer's own words: a bare ", " or "; " could be part of a longer name ("2019,
    // Wedding.jpg").
    private static readonly Regex AfterKnown = new Regex(@"^(?:[\s.;,'\u2019\u201D)\]]*$|'?\s\(needs\s|\s\(\d[\d,. ]*\s(?:files?|folders?)\b|\s\(FolderNameMode=|;\sprogress saved|\sis one\s|\sis inside (?:the (?:game|program|project|photo set|music album|unit)|a running program or installed app)\s\(|\scould not be looked up\b|'\sis gone after this removal|'\s|\s*-$|\)\sat\s*$|\)[;,]?\s|,\swhich you chose not to move|,\sthrough a link(?::|$)|\s\(It is really at\s|'?;\sthe original\s|\s\u00B7\s\d|\s{2}\|)", RegexOptions.CultureInvariant);
    // The same words, looked for in a name not known: the name ends before them (" -" is what is left of " -> ", and
    // "'.)" at the end is an error's quote closed before "): ", as in "(Could not find file 'D:\a.dll'.): D:\b").
    private static readonly Regex Marker = new Regex(@"'?\s\(needs\s|\s\(\d[\d,. ]*\s(?:files?|folders?)\)|\s\(FolderNameMode=|;\sprogress saved|\sis one\s|\sis inside (?:the (?:game|program|project|photo set|music album|unit)|a running program or installed app)\s\(|\scould not be looked up\b|'\sis gone after this removal|'\sis missing or changed,\s|\)\sat\s*$|,\swhich you chose not to move|,\sthrough a link(?::|$)|\s\(It is really at\s|'\sbecause\s|'\sis denied\b|'\scannot be removed(?::|$)|'\.?\)$|'?;\sthe original\s|\)(?=[;,]\s)|'\sback to\s'|'\s\(the original is also in\s|'\sfrom the Recycle Bin|\s+-$|\s{2}\|", RegexOptions.CultureInvariant);
    // Where a name Windows quotes in an error ends: at the end of the text or of a sentence, before ": ", "; " or ", ",
    // before one of these words, or before the next quoted name (" to '", " into '", " from '", " with '").
    private const string QuotedEnd = @"(?=\.?(?:$|\)|\s*$)|\.\s|:(?:\s|$)|[;,]\s|\s(?:is|are|because|already|does|do|was|were|cannot|could|has|not|exists|refers)\b|\s(?:to|into|from|with)\s')";
    // A quoted name with an apostrophe and a space in it ("Kids' not sorted Olena.docx') ends early by those words; the
    // longer name, up to a later quote they end too, is learned as well: more is hidden, never less. Never across the
    // start of another quoted name (" '").
    private static readonly Regex QuotedTail = new Regex(@"\G'(?<t>(?:(?!\s')[^\\\t\r\n""])+?)'" + QuotedEnd, RegexOptions.CultureInvariant);
    // Names the organizer writes without their path, between words of its own: why a group or an archive stays, a
    // file of personal papers, the folder whose files another holds, a unit's name, a name in the list file it does
    // not know, the file or folder that makes a folder one project or game ("one project (has Thesis.sln)", "has a
    // MyGame_Data folder next to its program"). Learned from these words, so the name gets its code wherever it turns
    // up (a name has no ':' or '"'; a path in them is learned as a path).
    private static readonly Regex NameInWords = new Regex(
        @"Holds an item that (?:is never moved|was left out of the scan), (?<n>[^:\t\r\n""]+): " +
        @"|\((?:installed, )?has (?:the uninstaller )?(?!an?\s|\.exe and \.dll files\))(?<n>(?:[^\\\t\r\n""()]|\([^\\\t\r\n""()]*\))+)\)" +
        @"|has an? (?<n>[^\\\t\r\n""]+?_Data) folder next to its program" +
        @"|\('(?<n>[^\t\r\n""]+?)'\)" +
        @"|(?:Stays|Goes) with the folder '(?<n>[^\t\r\n""]+?)' next to it" +
        @"|personal papers inside\? \((?<n>[^\t\r\n""]+?)\): review by hand" +
        @"|(?:holds every file of|named like a lab, version or project:|has a name the organizer does not know:) '(?<n>[^\t\r\n""]+?)'(?=$|[\s.,;:)""\\])" +
        // A name Windows quotes in an error ("Access to the path 'Notes' is denied.", "Could not find file 'a.txt'.",
        // "Cannot rename because item at 'Notes' does not exist.", "Cannot copy 'a.txt' to 'Notes' because"), also in .NET's
        // double quotes ("Cannot create "Notes" because a file or directory with the same name already exists."): a
        // path there is learned as a path. A name ends where QuotedEnd says; never before a bare "to" or "from": "Kids'
        // from Olena.docx" and "Parents' to Ivanka" are one name each.
        @"|(?:[Pp]ath|[Ff]ile|[Dd]irectory|[Ff]older|[Ii]tem(?: at)?|[Cc]reate|[Rr]ename|[Mm]ove|[Cc]opy|[Dd]elete|[Rr]emove|[Oo]verwrite|[Rr]eplace|[Oo]pen|[Tt]o|[Ii]nto|[Ff]rom|[Ww]ith) '(?<n>[^\\\t\r\n""]+?)'" + QuotedEnd +
        @"|[Cc]annot create ""(?<n>[^\\\t\r\n""]+?)"" because\s" +
        // The file a removal tells you to restore ("restore 'Photo (2).jpg' from the Recycle Bin"): another name than
        // the kept copy's when the copies are named differently.
        @"|restore '(?<n>[^\\\t\r\n""]+?)' from the Recycle Bin",
        RegexOptions.CultureInvariant);
    // The profile folders the organizer lists without their paths ("Profile folders side by side on a drive (Desktop,
    // Documents, Pictures)", and on D:\ on the page): only names from its own list, which stay readable, but each is
    // learned, so a name not on that list would still get its code.
    private static readonly Regex ProfileList = new Regex(@"Profile folders side by side on (?:a drive|[A-Za-z]:\\) \((?<list>[^()\t\r\n""]+)\)", RegexOptions.CultureInvariant);
    // The folder a move to another drive copies into (step 9): ".organizer-moving-<time>-<name>". The organizer's part
    // stays readable, the name gets its code.
    private static readonly Regex MovingName = new Regex(@"^(\.organizer-moving-\d{8}-\d{6}-)(.+)$", RegexOptions.CultureInvariant);
    // A second one at the same time gets a number ("-2-"): only taken as that number when the rest is a known name,
    // so a name that starts with digits ("0671234567-scan.pdf") is never shown in part.
    private static readonly Regex MovingIndex = new Regex(@"^(\d{1,3}-)(.+)$", RegexOptions.CultureInvariant);
    // Characters above U+FFFF written as numeric entities (&#128193;): WebUtility.HtmlDecode leaves them as they are.
    private static readonly Regex WideEntity = new Regex("&#(?:([0-9]{5,7})|[xX]([0-9A-Fa-f]{5,6}));", RegexOptions.CultureInvariant);
    // A volume as the organizer writes it: drive letter and serial number ("F: 1A2B3C4D").
    private static readonly Regex VolumeField = new Regex(@"^[A-Za-z]:\s([0-9A-Fa-f]{8})$", RegexOptions.CultureInvariant);
    private static readonly Regex VolumeInTable = new Regex("(?<=^|[\\t,\"])\"?[A-Za-z]:\\s([0-9A-Fa-f]{8})\"?(?=$|[\\t,\\r])", RegexOptions.CultureInvariant);
    private static readonly string[] Openers = { "(has ", "'", "\u2018", "\u201C", "\u00AB", "(" };
    private static readonly Regex HtmlAttribute = new Regex("(=\\s*)(\"[^\"]*\"|'[^']*')", RegexOptions.CultureInvariant);

    public int CodeCount { get { return codes.Count; } }

    // ---- what stays readable, what is always hidden
    public void AddReadable(string name) { if (!string.IsNullOrEmpty(name) && name.Trim().Length > 0) readable.Add(name.Trim()); readableCache.Clear(); }
    public void AddReadablePattern(Regex pattern) { if (pattern != null) readablePatterns.Add(pattern); readableCache.Clear(); }
    public void AddDefaultWord(string word) { if (!string.IsNullOrEmpty(word)) defaultWords.Add(word); }
    // A default text or language of one setting; with no word, the setting is known with no defaults (an empty list).
    public void AddSettingDefault(string setting, string word) {
        if (string.IsNullOrEmpty(setting)) return;
        HashSet<string> words;
        if (!settingDefaults.TryGetValue(setting, out words)) { words = new HashSet<string>(StringComparer.Ordinal); settingDefaults[setting] = words; }
        if (!string.IsNullOrEmpty(word)) words.Add(word);
    }
    // One of the setting's own defaults; for a setting the organizer no longer has, one of its default words at all.
    public bool IsSettingDefault(string setting, string text) {
        HashSet<string> words;
        if (setting != null && settingDefaults.TryGetValue(setting, out words)) return words.Contains(text);
        return defaultWords.Contains(text);
    }
    // Readable whole without a pattern: no letter or digit, one character, a year or counter, or a name on the
    // organizer's own lists. A tester's word that only a pattern reads as generic ("100APPLE_Olena") is not.
    public bool IsPlainReadable(string name) {
        if (string.IsNullOrEmpty(name)) return true;
        bool word = false, digits = true;
        foreach (char c in name) { if (char.IsLetterOrDigit(c)) word = true; if (!char.IsDigit(c)) digits = false; }
        if (!word || name.Length == 1) return true;
        if (digits) return name.Length <= 4;
        return readable.Contains(name);
    }
    public void SetCopyMark(Regex pattern) { copyMark = pattern; readableCache.Clear(); }
    public void AddExtension(string extension) {
        if (string.IsNullOrEmpty(extension)) return;
        extensions.Add(extension.StartsWith(".") ? extension : "." + extension);
    }
    // Text of the organizer's own that holds a backslash (regular expressions, "steamapps\common"): left as it is
    // where it stands whole, as an own place does (a setting's value, a game's "...\steamapps\common\Game", the
    // settings list's "\bcv\b" in its quotes). "Olena's Documents\My Games", "steamapps\common Petro 0501234567" and a
    // folder "bcv\backup Olena" only hold the text, so they are coded like any other.
    public void AddProtected(string text) { if (!string.IsNullOrEmpty(text) && text.IndexOf('\\') >= 0 && !protectedTexts.Contains(text)) protectedTexts.Add(text); }
    // The place of one of the organizer's own files in its folder ("src\Scan.ps1", "web/index.html"), in any case: left
    // as it is only where it stands whole, after the start of the text or a hard character ('\', ':', '"'...), and
    // with only what OwnPlaceEnd allows after it (a compiler's "(15) ") before the next hard character. "Olena
    // web\index.html" and "web\index.html - Olena.txt" are a tester's own names, coded like any other.
    public void AddOwnPlace(string text) { if (!string.IsNullOrEmpty(text) && (text.IndexOf('\\') >= 0 || text.IndexOf('/') >= 0) && !ownPlaces.Contains(text)) ownPlaces.Add(text); }
    // Always hidden, in any case, also inside other text: the user name, the computer name, the tester's own words.
    // A code may be given (USER, COMPUTER); without one the value gets the next N code.
    public string AddForced(string value, string code) {
        if (value == null) return null;
        value = value.Trim();
        if (value.Length == 0) return null;
        string existing;
        if (forced.TryGetValue(value, out existing)) return existing;
        if (string.IsNullOrEmpty(code)) code = CodeOfStem(value);
        else AddName(code, value);
        forced[value] = code;
        readableCache.Clear();
        if (value.IndexOf('\\') >= 0) forcedFirst.Add(value);
        else if (value.Length >= 3) forcedTexts.Add(value);
        else if (value.Length == 2) forcedShort.Add(value);
        forcedFirst.Sort((a, b) => b.Length.CompareTo(a.Length));
        forcedTexts.Sort((a, b) => b.Length.CompareTo(a.Length));
        // A line break in it ("family\nadia" typed with single backslashes) splits a log line: each line of it too.
        if (value.IndexOf('\n') >= 0 || value.IndexOf('\r') >= 0)
            foreach (string part in value.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                if (!IsPlainReadable(part.Trim())) AddForced(part, null);
        return code;
    }

    // A volume serial number ("1A2B3C4D" of "F: 1A2B3C4D"): it tells one disk from another, so it is hidden too (VOL1...).
    public string AddSerial(string serial) {
        if (string.IsNullOrEmpty(serial) || serial.Trim().Length == 0) return null;
        string existing;
        if (forced.TryGetValue(serial.Trim(), out existing)) return existing;
        serialCount++;
        return AddForced(serial, "VOL" + serialCount);
    }

    public bool IsReadable(string name) {
        if (string.IsNullOrEmpty(name)) return true;
        bool result;
        if (readableCache.TryGetValue(name, out result)) return result;
        result = DecideReadable(name);
        readableCache[name] = result;
        return result;
    }

    private bool DecideReadable(string name) {
        if (forced.ContainsKey(name)) return false;
        bool word = false, digits = true;
        foreach (char c in name) { if (char.IsLetterOrDigit(c)) word = true; if (!char.IsDigit(c)) digits = false; }
        if (!word || name.Length == 1) return true;          // a mark or one letter says nothing about anyone
        if (digits) return name.Length <= 4;                  // years and counters; longer numbers may be a phone or an ID
        if (Listed(name)) return true;
        if (copyMark != null) {
            string bare = copyMark.Replace(name, "").Trim();
            if (bare.Length > 0 && bare != name && Listed(bare)) return true;
        }
        return false;
    }

    private bool Listed(string name) {
        if (readable.Contains(name)) return true;
        foreach (Regex pattern in readablePatterns) if (pattern.IsMatch(name)) return true;
        return false;
    }

    // ---- codes
    public string CodeName(string name) {
        if (string.IsNullOrEmpty(name)) return name;
        string code;
        if (forced.TryGetValue(name, out code)) return code;
        if (IsReadable(name)) return name;
        Match moving = MovingName.Match(name);
        if (moving.Success) {
            Remember(name);
            string rest = moving.Groups[2].Value;
            Match index = MovingIndex.Match(rest);
            if (index.Success && !IsKnownName(rest) && (IsKnownName(index.Groups[2].Value) || IsReadable(index.Groups[2].Value)))
                return moving.Groups[1].Value + index.Groups[1].Value + CodeName(index.Groups[2].Value);
            return moving.Groups[1].Value + CodeName(rest);
        }
        string stem = name, extension = "";
        int dot = name.LastIndexOf('.');
        if (dot > 0 && dot < name.Length - 1 && extensions.Contains(name.Substring(dot))) { stem = name.Substring(0, dot); extension = name.Substring(dot); }
        if (extension.Length > 0) {
            if (forced.TryGetValue(stem, out code)) return code + extension;
            if (IsReadable(stem)) return name;
        }
        code = CodeOfStem(stem);
        Remember(name);
        return code + extension;
    }

    private string CodeOfStem(string stem) {
        string code;
        if (!codeOf.TryGetValue(stem, out code)) {
            code = "N" + nextCode++;
            codeOf[stem] = code;
        }
        AddName(code, stem);
        return code;
    }

    private void AddName(string code, string name) {
        List<string> names;
        if (!namesOf.TryGetValue(code, out names)) { names = new List<string>(); namesOf[code] = names; codes.Add(code); }
        if (!names.Contains(name)) names.Add(name);
    }

    private void Remember(string name) {
        if (name.Length < 2) return;
        knownExact.Add(name);
        if (!known.Add(name)) return;
        firstKeys.Add(FirstKey(name, 0));
        if (name.Length > longest) longest = name.Length;
    }

    // code <tab> name, one line per name (a code with names that differ only in case has a line for each).
    public string KeyText() {
        StringBuilder text = new StringBuilder();
        foreach (string code in codes) foreach (string name in namesOf[code]) text.Append(code).Append('\t').Append(name).Append("\r\n");
        return text.ToString();
    }

    public string[] KnownNames() { string[] names = new string[known.Count]; known.CopyTo(names); return names; }

    // ---- learning names before coding, so a name is known wherever it turns up
    public void LearnPath(string path) { LearnPathOutside(path, null); }

    // Every name of a path but those the organizer's own text covers ("Olena\web\index.html" gives Olena, and
    // "Olena\Documents\My Games\save.dat" gives Olena and save.dat), as Code leaves exactly those names as they are.
    private void LearnPathOutside(string path, bool[] taken) {
        if (string.IsNullOrEmpty(path)) return;
        int start = 0;
        for (int k = 0; k <= path.Length; k++) {
            if (k < path.Length && path[k] != '\\') continue;
            string name = path.Substring(start, k - start).Trim();
            if (name.Length > 0 && !name.EndsWith(":") && name != "?" && !Taken(taken, start, k)) Learn(name);
            start = k + 1;
        }
    }

    public void Learn(string name) {
        if (string.IsNullOrEmpty(name) || !HasWord(name) || forced.ContainsKey(name)) return;
        if (IsReadable(name)) { knownReadable.Add(name); return; }
        CodeName(name);
    }

    // Names next to a backslash, and names between the organizer's own words (NameInWords). With fields (a table, a
    // JSON value), a field that is a whole path also gives its last name.
    public void LearnText(string text, bool fields) {
        if (string.IsNullOrEmpty(text)) return;
        foreach (Match phrase in NameInWords.Matches(text)) {
            Group found = phrase.Groups["n"];
            string name = found.Value;
            Learn(TrimName(name.Trim()));
            int end = found.Index + found.Length;
            if (found.Index == 0 || text[found.Index - 1] != '\'') continue;
            for (Match tail = QuotedTail.Match(text, end); tail.Success; tail = QuotedTail.Match(text, end)) {
                name += "'" + tail.Groups["t"].Value;
                Learn(TrimName(name.Trim()));
                end = tail.Groups["t"].Index + tail.Groups["t"].Length;
            }
        }
        foreach (Match list in ProfileList.Matches(text)) {
            foreach (string item in list.Groups["list"].Value.Split(new string[] { ", " }, StringSplitOptions.RemoveEmptyEntries)) Learn(TrimName(item.Trim()));
        }
        if (text.IndexOf('\\') < 0) return;
        bool[] taken = ProtectedMask(text);
        List<int> runs = Runs(text);
        int n = text.Length;
        for (int r = 0; r < runs.Count; r += 2) {
            int s = runs[r], e = runs[r + 1];
            bool left = s > 0 && text[s - 1] == '\\', right = e < n && text[e] == '\\';
            if (!left || Taken(taken, s, e) || (char.IsWhiteSpace(text[s]) && AfterDriveRoot(text, s))) continue;
            string run = text.Substring(s, e - s);
            if (right) {
                string name = TrimName(run.TrimStart());
                int[] joined = Joined(name);
                if (joined == null) Learn(name);
                else { Learn(name.Substring(0, joined[0])); Learn(name.Substring(joined[1])); }
            }
            else if (fields && (e == n || IsFieldEnd(text[e])) && IsPathStart(text, FieldStart(text, s))) Learn(TrimName(run.TrimStart()));
        }
    }

    // A table field that is a path below a folder ("sound\shared\s1.fsb") or a bare file name ("Letter.txt"), as in
    // the file lists of duplicate folders: every name in it. Whole paths are learned by LearnText.
    public void LearnFields(string line) {
        if (string.IsNullOrEmpty(line)) return;
        // A volume in a tab- or comma-separated table (the Volume column): its serial number is hidden.
        foreach (Match volume in VolumeInTable.Matches(line)) AddSerial(volume.Groups[1].Value);
        foreach (string raw in line.Split('\t')) {
            string field = raw.Trim().Trim('"').Trim();
            if (VolumeField.IsMatch(field)) continue;
            if (field.Length < 2 || field.Length > 400 || IsPathStart(field, 0)) continue;
            bool clean = true;
            foreach (char c in field) if (c != '\\' && IsHard(c)) { clean = false; break; }
            if (!clean) continue;
            if (field.IndexOf('\\') >= 0) { LearnPathOutside(field, ProtectedMask(field)); continue; }
            int dot = field.LastIndexOf('.');
            if (dot <= 0 || dot >= field.Length - 1 || field.Length - dot > 11) continue;
            bool extension = true, letter = false;
            for (int k = dot + 1; k < field.Length; k++) if (!char.IsLetterOrDigit(field[k])) { extension = false; break; }
            for (int k = 0; k < dot; k++) if (char.IsLetter(field[k])) { letter = true; break; }
            if (extension && letter) Learn(TrimName(field));
        }
    }

    public void LearnJson(string json) { MapJsonStrings(json, delegate(string value, bool isKey) { LearnText(value, true); return null; }); }

    public void LearnHtml(string html) { MapHtml(html, delegate(string text) { LearnText(text, false); return null; }); }

    public static string[] JsonStrings(string json) {
        List<string> values = new List<string>();
        MapJsonStrings(json, delegate(string value, bool isKey) { values.Add(value); return null; });
        return values.ToArray();
    }

    // ---- coding
    public string Code(string text) {
        if (string.IsNullOrEmpty(text)) return text;
        int n = text.Length;
        bool[] mask = ProtectedMask(text);
        bool[] taken = new bool[n];
        List<int[]> edits = new List<int[]>();
        List<string> replacements = new List<string>();
        List<int> runs = Runs(text);

        // 0. The organizer's lines about the settings and its personal-papers note (OwnSettingWords).
        OwnSettingWords(text, taken, edits, replacements);

        // 1. The tester's own words that hold a backslash (a regular expression or a path of theirs), before paths.
        foreach (string value in forcedFirst) ReplaceForced(text, value, mask, taken, edits, replacements, true);
        if (mask != null) for (int k = 0; k < n; k++) if (mask[k]) taken[k] = true;

        // 2. Paths: every name next to a backslash.
        if (text.IndexOf('\\') >= 0) {
            for (int r = 0; r < runs.Count; r += 2) {
                int s = runs[r], e = runs[r + 1];
                bool left = s > 0 && text[s - 1] == '\\', right = e < n && text[e] == '\\';
                if ((!left && !right) || Taken(taken, s, e)) continue;
                string run = text.Substring(s, e - s);
                if (!HasWord(run)) continue;
                if (left && right) {
                    int lead = run.Length - run.TrimStart().Length;
                    string name = TrimName(run.Substring(lead));
                    if (name.Length == 0) continue;
                    int[] joined = Joined(name);
                    if (joined == null) Replace(s + lead, name.Length, CodeName(name), taken, edits, replacements);
                    else {
                        Replace(s + lead, joined[0], CodeName(name.Substring(0, joined[0])), taken, edits, replacements);
                        Replace(s + lead + joined[1], name.Length - joined[1], CodeName(name.Substring(joined[1])), taken, edits, replacements);
                    }
                } else if (left) {
                    // A drive root followed by words ("drive D:\ is too full"); a name may start with a space elsewhere.
                    if (char.IsWhiteSpace(run[0]) && AfterDriveRoot(text, s)) continue;
                    int length = LastNameLength(run);
                    if (length > 0) Replace(s, length, CodeName(run.Substring(0, length)), taken, edits, replacements);
                } else {
                    int start = FirstNameStart(run);
                    string name = TrimName(run.Substring(start));
                    if (name.Length > 0 && HasWord(name)) Replace(s + start, name.Length, CodeName(name), taken, edits, replacements);
                }
            }
        }
        FolderMarkers(text, taken, edits, replacements);

        // 3. The user name, the computer name and the tester's own words, anywhere and in any case.
        foreach (string value in forcedTexts) ReplaceForced(text, value, mask, taken, edits, replacements, false);
        foreach (string value in forcedShort) {
            for (int found = text.IndexOf(value, StringComparison.OrdinalIgnoreCase); found >= 0; found = text.IndexOf(value, found + 1, StringComparison.OrdinalIgnoreCase)) {
                if (Enclosed(text, found, found + value.Length) && !Taken(taken, found, found + value.Length)) Replace(found, value.Length, forced[value], taken, edits, replacements);
            }
        }

        // 4. A field or a quoted part that is a whole known name, also after an icon ("📁 Name" in the report).
        for (int r = 0; r < runs.Count; r += 2) {
            int s = runs[r], e = runs[r + 1];
            while (s < e && char.IsWhiteSpace(text[s])) s++;
            while (e > s && char.IsWhiteSpace(text[e - 1])) e--;
            int t = s;
            while (t < e && (char.IsSurrogate(text[t]) || char.IsSymbol(text[t]) || char.IsWhiteSpace(text[t]) || text[t] == '\uFE0F')) t++;
            foreach (int begin in (t > s && t < e ? new int[] { s, t } : new int[] { s })) {
                if (e - begin < 2 || Taken(taken, begin, e)) continue;
                string run = text.Substring(begin, e - begin);
                string code;
                if (forced.TryGetValue(run, out code)) { Replace(begin, run.Length, code, taken, edits, replacements); break; }
                if (known.Contains(run) && !IsOwnSpelling(run)) { Replace(begin, run.Length, CodeName(run), taken, edits, replacements); break; }
            }
        }

        // 5. Known names inside other text: whole words only, in any case (see IsOwnSpelling), three letters or more
        // (two letters where quotes or brackets hold them: 'ОП', (ОП)).
        if (known.Count > 0) {
            for (int i = 0; i < n; i++) {
                if (taken != null && taken[i]) continue;
                char c = text[i];
                if (IsHard(c)) continue;
                bool word = char.IsLetterOrDigit(c);
                if (word && i > 0 && char.IsLetterOrDigit(text[i - 1])) continue;
                string key = word ? FirstKey(text, i) : c.ToString();
                if (!firstKeys.Contains(key)) { if (word) i += key.Length - 1; continue; }
                int best = 0, limit = Math.Min(n, i + longest);
                for (int j = i + 1; j <= limit; j++) {
                    char last = text[j - 1];
                    if (IsHard(last) || (taken != null && taken[j - 1])) break;
                    if (j < n && char.IsLetterOrDigit(text[j]) && char.IsLetterOrDigit(last)) continue;
                    if ((j - i >= 3 || (j - i == 2 && Enclosed(text, i, j))) && known.Contains(text.Substring(i, j - i)) && !IsOwnSpelling(text.Substring(i, j - i))) best = j - i;
                }
                if (best > 0) { Replace(i, best, CodeName(text.Substring(i, best)), taken, edits, replacements); i += best - 1; }
                else if (word) i += key.Length - 1;
            }
        }

        if (edits.Count == 0) return text;
        int[] order = new int[edits.Count];
        for (int k = 0; k < order.Length; k++) order[k] = k;
        Array.Sort(order, (a, b) => edits[a][0].CompareTo(edits[b][0]));
        StringBuilder result = new StringBuilder(n);
        int at = 0;
        foreach (int k in order) {
            result.Append(text, at, edits[k][0] - at).Append(replacements[k]);
            at = edits[k][0] + edits[k][1];
        }
        result.Append(text, at, n - at);
        return result.ToString();
    }

    public string CodeJson(string json, bool keys) {
        return MapJsonStrings(json, delegate(string value, bool isKey) {
            if (isKey && !keys) return null;
            string coded = Code(value);
            return coded == value ? null : coded;
        });
    }

    // Text between tags and the values of attributes; style and script blocks are left as they are.
    public string CodeHtml(string html) { return MapHtml(html, delegate(string text) { string coded = Code(text); return coded == text ? null : coded; }); }

    // ---- files: read even while the organizer writes to them
    public static string ReadText(string path) {
        using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (StreamReader reader = new StreamReader(stream, new UTF8Encoding(false), true)) return reader.ReadToEnd();
    }

    // A file that should be JSON but has more than JSON outside its strings (a list file broken by hand: a path without
    // quotes, a comment) is read and coded as plain text, so that nothing outside the strings slips through.
    public static bool IsPlainJson(string json) {
        if (json == null) return false;
        StringBuilder outside = new StringBuilder();
        int i = 0, n = json.Length;
        while (i < n) {
            char c = json[i];
            if (c != '"') { outside.Append(c); i++; continue; }
            i++;
            while (i < n && json[i] != '"') i += json[i] == '\\' ? 2 : 1;
            i++;
            outside.Append(' ');
        }
        string rest = Regex.Replace(outside.ToString().TrimStart('\uFEFF'), @"\b(?:true|false|null)\b", " ");
        return Regex.IsMatch(rest, @"^[\s{}\[\]:,0-9eE+\-.]*$");
    }

    // The lines of a text, with \uXXXX letters written out (a broken JSON file read as text).
    private static IEnumerable<string> TextLines(string text) {
        string plain = Regex.Replace(text, @"\\u([0-9a-fA-F]{4})", delegate(Match m) { char c = (char)Convert.ToInt32(m.Groups[1].Value, 16); return char.IsLetterOrDigit(c) ? c.ToString() : m.Value; });
        using (StringReader reader = new StringReader(plain)) { string line; while ((line = reader.ReadLine()) != null) yield return line; }
    }

    public void LearnFile(string path, string kind) {
        if (kind == "json") {
            string json = ReadText(path);
            if (IsPlainJson(json)) { LearnJson(json); return; }
            foreach (string line in TextLines(json)) { LearnText(line, true); LearnLoose(line); }
            foreach (string value in JsonStrings(json)) LearnText(value, true);
            return;
        }
        if (kind == "html") { LearnHtml(ReadText(path)); return; }
        bool fields = kind == "table";
        using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (StreamReader reader = new StreamReader(stream, new UTF8Encoding(false), true)) {
            string line;
            while ((line = reader.ReadLine()) != null) { LearnText(line, fields); if (fields) LearnFields(line); }
        }
    }

    // ---- the organizer's lines about the settings, in its logs
    // A log of the organizer's, of any session, before every other file: its lines about the settings are read whole,
    // across the line breaks a tester's word may hold (Write-Log writes the next line of such a word with no time
    // before it; a list of settings errors gives each line of an error a line of its own, with the time). What they
    // show of the tester's own is hidden wherever it turns up, as the words of the settings file are, also after it
    // was taken out of the file: each text or key in the list of effective settings that is not a default of its
    // setting (ValueTexts), the name of an unknown setting. A line that only goes on with one of these lines is
    // coded whole (OwnSettingWords).
    public void LearnLog(string path) { LearnLogLines(FileLines(path)); }
    public void LearnLogText(string text) { LearnLogLines(TextLinesAsWritten(text)); }

    private static IEnumerable<string> FileLines(string path) {
        using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (StreamReader reader = new StreamReader(stream, new UTF8Encoding(false), true)) {
            string line;
            while ((line = reader.ReadLine()) != null) yield return line;
        }
    }

    private static IEnumerable<string> TextLinesAsWritten(string text) {
        using (StringReader reader = new StringReader(text ?? "")) { string line; while ((line = reader.ReadLine()) != null) yield return line; }
    }

    private void LearnLogLines(IEnumerable<string> lines) {
        StringBuilder entry = null;
        bool errorItem = false;
        long second = 0;
        string form = null;
        foreach (string line in lines) {
            Match lead = StampLead.Match(line);
            // A log writes its time one way all through, from its first line: a line whose start only looks like a time
            // written another way ("24-12-2026 14:30:00" in a log of "2026-12-24 14.30.00") goes on with the line before.
            if (lead.Success) {
                string own = StampForm(lead.Groups["t"].Value);
                if (form == null) form = own;
                else if (own != form) lead = Match.Empty;
            }
            if (!lead.Success) {
                if (entry == null) continue;
                entry.Append('\n').Append(line);
                if (HasWord(line) && !SettingError.IsMatch(line)) AddWholeLine(line, 0);
                continue;
            }
            string body = line.Substring(lead.Length);
            long at = StampSecond(lead.Groups["t"].Value);
            // An item's text goes on in the lines written with it, also one that starts like an item ("  - Stepanenko"):
            // each of the organizer's own items is an entry of its own.
            if (entry != null && errorItem && !SettingsEntry.IsMatch(body) && at >= second && at - second <= 1) {
                entry.Append('\n').Append(body);
                if (HasWord(body)) AddWholeLine(line, lead.Length);
                continue;
            }
            if (entry != null) LearnSettingsEntry(entry.ToString());
            entry = null;
            if (!SettingsEntry.IsMatch(body)) continue;
            entry = new StringBuilder(body);
            errorItem = body.StartsWith("  - ", StringComparison.Ordinal);
            second = at;
        }
        if (entry != null) LearnSettingsEntry(entry.ToString());
    }

    private void AddWholeLine(string line, int time) {
        int known;
        if (!wholeLines.TryGetValue(line, out known) || time < known) wholeLines[line] = time;
    }

    // How a log's time is written, without the time itself: each part of the date as its number of digits, or "x" when
    // it is not digits, and the separators of the time ("d4-d2-d2 00.00.00", "x-x-x 00:00:00").
    private static string StampForm(string stamp) {
        int space = stamp.IndexOf(' ');
        if (space < 0) return stamp;
        StringBuilder form = new StringBuilder();
        foreach (string part in stamp.Substring(0, space).Split('-')) {
            bool digits = part.Length > 0;
            foreach (char c in part) if (c < '0' || c > '9') { digits = false; break; }
            if (form.Length > 0) form.Append('-');
            form.Append(digits ? "d" + part.Length.ToString(CultureInfo.InvariantCulture) : "x");
        }
        form.Append(' ');
        foreach (char c in stamp.Substring(space + 1)) form.Append(c >= '0' && c <= '9' ? '0' : c);
        return form.ToString();
    }

    // The second a log line was written, from the digits of its time (the same in every culture); 0 if they do not read.
    private static long StampSecond(string stamp) {
        StringBuilder digits = new StringBuilder(14);
        foreach (char c in stamp) if (c >= '0' && c <= '9') digits.Append(c);
        DateTime at;
        if (digits.Length == 14 && DateTime.TryParseExact(digits.ToString(), "yyyyMMddHHmmss", CultureInfo.InvariantCulture, DateTimeStyles.None, out at)) return at.Ticks / TimeSpan.TicksPerSecond;
        // Another calendar ("08-12-24" in Japanese eras, Hebrew letters): the date as written, then the time of day.
        if (digits.Length < 6) return 0;
        string time = digits.ToString(digits.Length - 6, 6);
        int space = stamp.IndexOf(' ');
        long day = space > 0 ? (stamp.Substring(0, space).GetHashCode() & 0x7FFFFFFFL) : 0;
        return day * 100000 + int.Parse(time.Substring(0, 2), CultureInfo.InvariantCulture) * 3600 + int.Parse(time.Substring(2, 2), CultureInfo.InvariantCulture) * 60 + int.Parse(time.Substring(4, 2), CultureInfo.InvariantCulture);
    }

    private void LearnSettingsEntry(string entry) {
        Match line = SettingLine.Match(entry);
        if (line.Success) {
            string setting = line.Groups["name"].Value, value = line.Groups["value"].Value;
            foreach (int[] part in ValueTexts(value)) {
                string piece = value.Substring(part[0], part[1]);
                if (!HasWord(piece) || IsSettingDefault(setting, piece) || IsPlainReadable(piece.Trim()) || DriveLike.IsMatch(piece.Trim())) continue;
                AddForced(piece, null);
            }
        }
        foreach (Match unknown in UnknownSetting.Matches(entry)) ForceOwn(unknown.Groups[1].Value);
        Match names = UnknownNames.Match(entry);
        if (names.Success) foreach (Match name in UnknownName.Matches(entry, names.Index + names.Length)) ForceOwn(name.Groups["n"].Value);
    }

    private void ForceOwn(string word) { if (HasWord(word) && !IsPlainReadable(word.Trim())) AddForced(word, null); }

    // Writes the coded copy of a file to a stream (an entry of the zip). kind: table, text, json, html.
    public void CodeFile(string path, string kind, Stream output) {
        bool bom = kind != "json" && !path.EndsWith(".tsv", StringComparison.OrdinalIgnoreCase);
        using (StreamWriter writer = new StreamWriter(output, new UTF8Encoding(bom), 65536)) {
            if (kind == "json") {
                string json = ReadText(path);
                if (IsPlainJson(json)) { writer.Write(CodeJson(json, true)); return; }
                foreach (string line in TextLines(json)) { writer.Write(CodeLoose(Code(line))); writer.Write("\r\n"); }
                return;
            }
            if (kind == "html") { writer.Write(CodeHtml(ReadText(path))); return; }
            using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (StreamReader reader = new StreamReader(stream, new UTF8Encoding(false), true)) {
                string line;
                while ((line = reader.ReadLine()) != null) { writer.Write(Code(line)); writer.Write("\r\n"); }
            }
        }
    }

    // A line of a JSON file that is not valid (edited by hand), already coded: every word outside its strings that is
    // not JSON's own (true, false, null), a number, a drive letter, a code or a readable name gets a code too, so a
    // comment or a bare word ("// Olena's folders", [ Secrets ]) never goes through as it is.
    private static readonly Regex LooseWord = new Regex(@"[\p{L}\p{N}_](?:[\p{L}\p{N}_'\u2019.-]*[\p{L}\p{N}_])?", RegexOptions.CultureInvariant);
    private static readonly Regex OwnToken = new Regex(@"^(?:N\d+(?:\.\w+)?|VOL\d+|USER|COMPUTER|DOMAIN|true|false|null|\d[\d.eE+-]*|[A-Za-z])$", RegexOptions.CultureInvariant);
    private string CodeLoose(string line) {
        StringBuilder result = new StringBuilder(line.Length);
        int i = 0, n = line.Length, outside = 0;
        while (i <= n) {
            if (i == n || line[i] == '"') {
                if (i > outside) result.Append(LooseWord.Replace(line.Substring(outside, i - outside), delegate(Match m) { return OwnToken.IsMatch(m.Value) || IsReadable(m.Value) ? m.Value : CodeName(m.Value); }));
                if (i == n) break;
                // A string: copied as it is (Code has already coded it), up to its closing quote.
                int end = i + 1;
                while (end < n && line[end] != '"') end += line[end] == '\\' ? 2 : 1;
                end = Math.Min(end + 1, n);
                result.Append(line, i, end - i);
                i = outside = end;
                continue;
            }
            i++;
        }
        return result.ToString();
    }

    // The words outside the strings of such a line, learned first, so they get the same code in every file.
    private void LearnLoose(string line) {
        bool inString = false;
        int outside = 0;
        for (int i = 0; i <= line.Length; i++) {
            if (i < line.Length && line[i] == '\\' && inString) { i++; continue; }
            if (i < line.Length && line[i] != '"') continue;
            if (!inString && i > outside) {
                foreach (Match word in LooseWord.Matches(line.Substring(outside, i - outside))) if (!OwnToken.IsMatch(word.Value)) Learn(word.Value);
            }
            inString = !inString;
            outside = i + 1;
        }
    }

    // ---- helpers
    private static bool IsHard(char c) { return c < ' ' || c == '"' || c == '<' || c == '>' || c == '|' || c == '*' || c == '?' || c == '/' || c == ':' || c == '\\'; }
    private static bool IsFieldEnd(char c) { return c == '\t' || c == '\r' || c == '\n' || c == '"' || c == '|' || c == '<' || c == '>'; }
    private static bool IsAsciiLetter(char c) { return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z'); }
    private static bool HasWord(string s) { foreach (char c in s) if (char.IsLetterOrDigit(c)) return true; return false; }
    private static string TrimName(string s) { return s.TrimEnd(' ', '.'); }   // a Windows name never ends with a space or a dot

    private static int FieldStart(string text, int at) {
        while (at > 0 && !IsFieldEnd(text[at - 1])) at--;
        return at;
    }
    private static bool IsPathStart(string text, int at) {
        if (at + 2 < text.Length && IsAsciiLetter(text[at]) && text[at + 1] == ':' && text[at + 2] == '\\') return true;
        return at + 1 < text.Length && text[at] == '\\' && text[at + 1] == '\\';
    }

    private static string FirstKey(string text, int i) {
        if (!char.IsLetterOrDigit(text[i])) return text[i].ToString();
        int j = i;
        while (j < text.Length && char.IsLetterOrDigit(text[j])) j++;
        return text.Substring(i, j - i);
    }

    // Stretches of characters a name can hold. A stretch also ends where another path starts ("C:\a; D:\").
    private static List<int> Runs(string text) {
        List<int> runs = new List<int>();
        int n = text.Length, start = 0;
        for (int i = 0; i <= n; i++) {
            bool end = i == n || IsHard(text[i]);
            bool drive = !end && i > start && i + 2 < n && text[i + 1] == ':' && text[i + 2] == '\\' && IsAsciiLetter(text[i]) && !char.IsLetterOrDigit(text[i - 1]);
            if (end || drive) {
                if (i > start) { runs.Add(start); runs.Add(i); }
                start = end ? i + 1 : i;
            }
        }
        return runs;
    }

    // Protected texts and own places are left as they are only where they stand whole (see AddProtected).
    private bool[] ProtectedMask(string text) {
        bool[] taken = null;
        foreach (string value in protectedTexts) MaskWhole(text, value, StringComparison.Ordinal, true, ref taken);
        foreach (string value in ownPlaces) MaskWhole(text, value, StringComparison.OrdinalIgnoreCase, false, ref taken);
        return taken;
    }

    // Whole: at the start of the text or after a hard character, with only what OwnPlaceEnd allows after it. A
    // protected text may also stand in the one sentence the organizer writes around a game-data folder, word for
    // word (OwnLead before it in the same run, OwnTail after it): "Game data in Documents\My Games: ..." (Organize.ps1)
    // and "game (its saves, settings and add-ins in Documents\My Games) at C:\..." (Duplicates.ps1). Anything else in
    // that run ("Olena's Documents\My Games", "Will's Documents\My Games", "steamapps\common Petro") is coded.
    private static void MaskWhole(string text, string value, StringComparison comparison, bool prose, ref bool[] taken) {
        int at = 0;
        while ((at = text.IndexOf(value, at, comparison)) >= 0) {
            int end = at + value.Length;
            bool before = at == 0 || IsHard(text[at - 1]) || (prose && OwnLead.IsMatch(text.Substring(RunStart(text, at), at - RunStart(text, at))));
            bool after = OwnPlaceEnd.IsMatch(text, end) || (prose && OwnTail.IsMatch(text, end));
            if (before && after) {
                if (taken == null) taken = new bool[text.Length];
                for (int k = at; k < end; k++) taken[k] = true;
            }
            at = end;
        }
    }

    private static readonly Regex OwnLead = new Regex(@"^ *(?:Game data in|(?:(?:Part of the|inside the|one|a) )?game \(its saves, settings and add-ins in) $", RegexOptions.CultureInvariant);
    private static readonly Regex OwnTail = new Regex(@"\G\) at [A-Za-z](?=:)", RegexOptions.CultureInvariant);

    private static int RunStart(string text, int at) { while (at > 0 && !IsHard(text[at - 1])) at--; return at; }
    private static int RunEnd(string text, int at) { while (at < text.Length && !IsHard(text[at])) at++; return at; }

    // What may follow an own place that stands whole, up to the next hard character: a compiler's "(15)" or "(15,9)"
    // (a line of up to 4 digits, a column of up to 3, 0-9 only), spaces, and the marks that close a sentence or a
    // quote. Nothing else: "web\index.html 380501234567", "index.html(12345)", a date or "index.html Ⓞⓛⓔⓝⓐ" is a
    // tester's own name.
    private static readonly Regex OwnPlaceEnd = new Regex(@"\G(?:\([0-9]{1,4}(?:,[0-9]{1,3})?\))?[ .,;)\]'\u2019\u201D]*(?:$|[\x00-\x1F""<>|*?/:\\])", RegexOptions.CultureInvariant);

    private static bool Taken(bool[] taken, int start, int end) {
        if (taken == null) return false;
        for (int k = start; k < end; k++) if (taken[k]) return true;
        return false;
    }

    private static void Replace(int start, int length, string replacement, bool[] taken, List<int[]> edits, List<string> replacements) {
        edits.Add(new int[] { start, length });
        replacements.Add(replacement);
        for (int k = start; k < start + length; k++) taken[k] = true;
    }

    // A tester's own word (the user name, a word, path or pattern of theirs in the settings file) wherever it stands, in
    // any case, also where the organizer's protected text is part of it ("\bcv\b|olena"); not where it is only a part
    // of that text itself ("\bcv" of "\bcv\b"). Where it covers only part of a name, the whole name is coded with it:
    // for a word with a backslash the whole run ("Olena Steam\steamapps\common" for "Steam\steamapps\common"), for
    // any other the whole word ("Olena2024" and "100APPLEOlena" for "Olena"), unless that word is the organizer's own
    // ("Scanned" for "Ann"). A name left as it is because it reads as generic ("100APPLE_Olena", "Documents - copy
    // (0501234567)") does not keep the word readable; where the word reaches into a name already coded ("Olena
    // Petrenko Ivanna" for "Olena Petrenko" after "Petrenko Ivanna"), both are coded as one. Coding more than the word
    // costs nothing; a part left readable would show the name.
    private void ReplaceForced(string text, string value, bool[] mask, bool[] taken, List<int[]> edits, List<string> replacements, bool path) {
        int at = 0, n = text.Length;
        while ((at = text.IndexOf(value, at, StringComparison.OrdinalIgnoreCase)) >= 0) {
            int end = at + value.Length, s = at, e = end;
            if (path) {
                if (at > 0 && !IsHard(text[at - 1]) && !IsHard(text[at])) s = RunStart(text, at);
                if (end < n && !IsHard(text[end]) && !IsHard(text[end - 1])) e = RunEnd(text, end);
                while (s < at && char.IsWhiteSpace(text[s])) s++;
                while (e > end && char.IsWhiteSpace(text[e - 1])) e--;
            } else {
                while (s > 0 && char.IsLetterOrDigit(text[s - 1]) && char.IsLetterOrDigit(text[s])) s--;
                while (e < n && char.IsLetterOrDigit(text[e]) && char.IsLetterOrDigit(text[e - 1])) e++;
            }
            bool whole = s == at && e == end;
            string wider = text.Substring(s, e - s);
            if (AllTaken(mask, at, end) || (!whole && !path && ownWords.Contains(wider))) { at = end; continue; }
            // Only where something is coded or kept there already can an edit be in the way: the edits are looked
            // through only then, so a line holding the word thousands of times is still coded at once.
            bool near = Taken(taken, s, e);
            if (near && Covered(text, edits, replacements, s, e)) { at = end; continue; }
            int from = s, to = e;
            for (bool grew = near; grew; ) {
                grew = false;
                for (int k = edits.Count - 1; k >= 0; k--) {
                    int first = edits[k][0], last = first + edits[k][1];
                    if (first >= to || from >= last) continue;
                    bool kept = replacements[k] == text.Substring(first, last - first);
                    edits.RemoveAt(k);
                    replacements.RemoveAt(k);
                    if (!kept && (first < from || last > to)) { from = Math.Min(from, first); to = Math.Max(to, last); grew = true; }
                }
            }
            string code;
            if (from == s && to == e) {
                code = whole ? forced[value] : CodeName(wider);
                if (code == wider) code = forced[value];
            } else {
                string union = text.Substring(from, to - from);
                if (!forced.TryGetValue(union, out code)) code = CodeOfStem(union);
            }
            Replace(from, to - from, code, taken, edits, replacements);
            at = end;
        }
    }

    private static bool AllTaken(bool[] taken, int start, int end) {
        if (taken == null) return false;
        for (int k = start; k < end; k++) if (!taken[k]) return false;
        return true;
    }

    // Whether every character of the stretch is inside an edit that changed the text (a name kept as it is does not count).
    private static bool Covered(string text, List<int[]> edits, List<string> replacements, int start, int end) {
        bool[] cover = new bool[end - start];
        for (int k = 0; k < edits.Count; k++) {
            int first = edits[k][0], last = first + edits[k][1];
            if (first >= end || last <= start || replacements[k] == text.Substring(first, last - first)) continue;
            for (int p = Math.Max(first, start); p < Math.Min(last, end); p++) cover[p - start] = true;
        }
        foreach (bool c in cover) if (!c) return false;
        return true;
    }

    // The organizer's own lines about the settings, in the log of any session (a setting the tester has changed or
    // taken out since is no longer among the forced words), and its notes that quote what may be the tester's: what in
    // them may be the tester's own is coded whole. In the list of effective settings ("  * NeverRemoveNames = [...]"),
    // each text and each key of a list per language that is not a default of that setting (ValueTexts); after
    // "invalid setting 'Name'" or "not valid JSON...:", the rest of the line (it may quote the tester's pattern or key);
    // the name in "Unknown setting '...' ignored" and each name in "Unknown names in the settings file: ...", also
    // where a line break cuts it; and what a personal-papers note quotes from a path, which a tester's pattern may
    // have found ("personal papers? ('Olenka' in the path)"). A line that only goes on with one of these lines
    // (LearnLog) is coded whole. The time at the start of a log line may be written in any culture's way.
    private void OwnSettingWords(string text, bool[] taken, List<int[]> edits, List<string> replacements) {
        int time;
        if (wholeLines.TryGetValue(text, out time)) {
            int first = time, last = text.Length;
            while (first < last && char.IsWhiteSpace(text[first])) first++;
            while (last > first && char.IsWhiteSpace(text[last - 1])) last--;
            CodeSpan(text, first, last - first, taken, edits, replacements);
            return;
        }
        Match line = SettingLine.Match(text);
        if (line.Success) {
            string setting = line.Groups["name"].Value;
            Group value = line.Groups["value"];
            foreach (int[] part in ValueTexts(value.Value)) {
                string piece = value.Value.Substring(part[0], part[1]);
                if (HasWord(piece) && !IsSettingDefault(setting, piece) && (part[2] == 0 || !IsPlainReadable(piece)))
                    CodeSpan(text, value.Index + part[0], part[1], taken, edits, replacements);
            }
        }
        Match error = SettingError.Match(text);
        if (!error.Success) error = JsonError.Match(text);
        if (error.Success) {
            int start = error.Index + error.Length;
            string rest = text.Substring(start).TrimEnd();
            if (HasWord(rest)) CodeSpan(text, start, rest.Length, taken, edits, replacements);
        }
        MatchCollection unknown = UnknownSetting.Matches(text);
        if (unknown.Count == 0) unknown = UnknownSettingCut.Matches(text);
        foreach (Match name in unknown) CodeSpan(text, name.Groups[1].Index, name.Groups[1].Length, taken, edits, replacements);
        Match names = UnknownNames.Match(text);
        if (names.Success) {
            int after = names.Index + names.Length;
            foreach (Match name in UnknownName.Matches(text, after)) {
                CodeSpan(text, name.Groups["n"].Index, name.Groups["n"].Length, taken, edits, replacements);
                after = name.Index + name.Length;
            }
            // A name a line break cuts ("'Olena" here, the rest on the next line): what follows its quote.
            int quote = text.IndexOf('\'', after), end = text.TrimEnd().Length;
            if (quote >= 0 && end > quote + 1 && text.IndexOf(". Acknowledge the warning", after, StringComparison.Ordinal) < 0 && HasWord(text.Substring(quote + 1, end - quote - 1)))
                CodeSpan(text, quote + 1, end - quote - 1, taken, edits, replacements);
        }
        foreach (Match note in PaperNote.Matches(text)) CodeSpan(text, note.Groups[1].Index, note.Groups[1].Length, taken, edits, replacements);
    }

    // The folder that makes a game one ("one game (has a Olena_Saves folder)", in a log, a table or the results), unless
    // it reads as one of the organizer's own markers: after the paths, so the name of a path before it still ends at
    // the organizer's words.
    private void FolderMarkers(string text, bool[] taken, List<int[]> edits, List<string> replacements) {
        foreach (Match marker in FolderMarker.Matches(text)) {
            Group found = marker.Groups[1];
            if (Taken(taken, found.Index, found.Index + found.Length)) continue;
            string code = CodeName(found.Value);
            if (code != found.Value) Replace(found.Index, found.Length, code, taken, edits, replacements);
        }
    }

    // A log line's time as Write-Log writes it, in any culture ("14:53:10", "14.53.10", "14h53h10"), also with a
    // separator of the user's own choice (none, " godz. ") and a date in another calendar ("08-12-24" in Japanese eras,
    // "115-12-24" in Taiwan's, Hebrew letters): its "-" and " " are Write-Log's own; hours, minutes and seconds digits.
    private const string Stamp = @"[^\s-]{1,8}-[^\s-]{1,8}-[^\s-]{1,8} \d{2}\D{0,16}?\d{2}\D{0,16}?\d{2}";
    private static readonly Regex StampLead = new Regex("^(?<t>" + Stamp + ")  ", RegexOptions.CultureInvariant);
    private static readonly Regex SettingLine = new Regex("^(?:" + Stamp + @" {2})? {2}[ *] (?<name>[A-Z][A-Za-z]*) = (?<value>.+)$", RegexOptions.CultureInvariant | RegexOptions.Singleline);
    private static readonly Regex SettingError = new Regex("^(?:" + Stamp + @" {2})?(?:  - )?invalid setting '[A-Za-z]+'(?::\s*|\s+)", RegexOptions.CultureInvariant);
    private static readonly Regex JsonError = new Regex(@"not valid JSON(?: at line \d+, position \d+)?:\s*", RegexOptions.CultureInvariant);
    // The start of a line of the organizer's about the settings (its text after the time), for LearnLog.
    private static readonly Regex SettingsEntry = new Regex(@"^ {2}[ *] [A-Z][A-Za-z]* = |^(?:  - )?invalid setting '|not valid JSON|Unknown setting '|Unknown names in the settings file: |must be fixed first:", RegexOptions.CultureInvariant);
    private static readonly Regex UnknownSetting = new Regex(@"Unknown setting '(.+)' ignored; closest valid key: '", RegexOptions.CultureInvariant | RegexOptions.Singleline);
    private static readonly Regex UnknownSettingCut = new Regex(@"Unknown setting '(.+)$", RegexOptions.CultureInvariant);
    private static readonly Regex UnknownNames = new Regex(@"Unknown names in the settings file: ", RegexOptions.CultureInvariant);
    private static readonly Regex UnknownName = new Regex(@"\G(?:, )?'(?<n>.+?)' \(did you mean '[^'\r\n]*'\?\)", RegexOptions.CultureInvariant | RegexOptions.Singleline);
    private static readonly Regex FolderMarker = new Regex(@"\(has a ((?:[^()\t\r\n""]|\([^()\t\r\n""]*\))+?) folder(?: next to its program)?\)", RegexOptions.CultureInvariant);
    private static readonly Regex PaperNote = new Regex(@"personal papers\? \((?:'|&#39;)(.+?)(?:'|&#39;) in the path\)", RegexOptions.CultureInvariant);
    private static readonly Regex DriveLike = new Regex(@"^[A-Za-z]:?\\?$", RegexOptions.CultureInvariant);

    // The texts of a setting's value as Format-SettingValue writes it ("text", ["a", "b"] or { en: ["a"]; ua: [] }),
    // each as { start, length, 0 }, and the languages of a list per language as { start, length, 1 }. A text is written
    // as it is, so it may hold quotes, ", " or a line break: the value is cut only where the writer's own marks stand,
    // and a mark inside a text cuts it in two, each part coded on its own (more is coded, never less). A bare value (a
    // number, true) has none.
    private static readonly Regex ValueMark = new Regex(
        "^\\{ (?<k>[^\\s:;\"\\[\\]{}]+): \\[\"?|\"?\\]; (?<k>[^\\s:;\"\\[\\]{}]+): \\[\"?|\"?\\] \\}$|^\\[\"?|\"?\\]$|\", \"|^\"|\"$",
        RegexOptions.CultureInvariant);
    private static List<int[]> ValueTexts(string value) {
        List<int[]> parts = new List<int[]>();
        if (value.Length == 0 || (value[0] != '"' && value[0] != '[' && value[0] != '{')) return parts;
        int from = 0;
        foreach (Match mark in ValueMark.Matches(value)) {
            if (mark.Index > from) parts.Add(new int[] { from, mark.Index - from, 0 });
            Group key = mark.Groups["k"];
            if (key.Success) parts.Add(new int[] { key.Index, key.Length, 1 });
            from = mark.Index + mark.Length;
        }
        if (from < value.Length) parts.Add(new int[] { from, value.Length - from, 0 });
        return parts;
    }

    // A stretch coded whole, as the tester's forced word or with a code of its own (not learned as a name elsewhere).
    private void CodeSpan(string text, int start, int length, bool[] taken, List<int[]> edits, List<string> replacements) {
        if (length <= 0 || Taken(taken, start, start + length)) return;
        string name = text.Substring(start, length), code;
        if (!forced.TryGetValue(name, out code)) code = CodeOfStem(name);
        Replace(start, length, code, taken, edits, replacements);
    }

    private static void ReplaceAll(string text, string value, string code, bool[] taken, List<int[]> edits, List<string> replacements) {
        int at = 0, n = text.Length;
        while ((at = text.IndexOf(value, at, StringComparison.OrdinalIgnoreCase)) >= 0) {
            int end = at + value.Length;
            bool startOk = at == 0 || !char.IsLetterOrDigit(text[at - 1]) || !char.IsLetterOrDigit(text[at]);
            bool endOk = end == n || !char.IsLetterOrDigit(text[end]) || !char.IsLetterOrDigit(text[end - 1]);
            if (startOk && endOk && !Taken(taken, at, end)) Replace(at, value.Length, code, taken, edits, replacements);
            at = end;
        }
    }

    private bool IsKnownName(string name) { return forced.ContainsKey(name) || known.Contains(name) || codeOf.ContainsKey(name) || knownReadable.Contains(name); }

    // The last name of a path in free text, where nothing marks its end: a known name followed by the organizer's
    // own words, else everything up to those words or to the end.
    private int LastNameLength(string run) {
        string whole = TrimName(run);
        if (whole.Length == 0) return 0;
        if (IsKnownName(whole) || IsReadable(whole)) return whole.Length;
        for (int k = whole.Length - 1; k > 0; k--) {
            if (char.IsLetterOrDigit(run[k]) && char.IsLetterOrDigit(run[k - 1])) continue;
            string prefix = TrimName(run.Substring(0, k));
            if (prefix.Length == 0 || !IsKnownName(prefix) || !Balanced(prefix)) continue;
            if (AfterKnown.IsMatch(run.Substring(prefix.Length))) return prefix.Length;
        }
        // A name never ends inside its own brackets: "Photo (Dad), Mum.jpg" is not cut at "), ".
        string name = run;
        foreach (Match marker in Marker.Matches(run)) {
            if (Balanced(run.Substring(0, marker.Index))) { name = run.Substring(0, marker.Index); break; }
        }
        name = name.TrimEnd(' ', '.', ';', ',', '\'', '\u2019', '\u201D');
        if (name.EndsWith(")") && Count(name, ')') > Count(name, '(')) name = name.Substring(0, name.Length - 1);
        if (name.EndsWith("]") && Count(name, ']') > Count(name, '[')) name = name.Substring(0, name.Length - 1);
        return TrimName(name).Length;
    }

    private static int Count(string s, char c) { int count = 0; foreach (char x in s) if (x == c) count++; return count; }
    private static bool Balanced(string s) { return Count(s, '(') == Count(s, ')'); }
    private static readonly Regex WordRun = new Regex(@"[\p{L}\p{N}_]+", RegexOptions.CultureInvariant);
    // The organizer's own words, from the text of its script.
    public void AddOwnWords(string text) { if (text == null) return; foreach (Match word in WordRun.Matches(text)) ownWords.Add(word.Value); }
    // Text that matches a known name only in another case and is all words of the organizer's
    // own, each spelled just as the organizer spells it ("profile" or "WARNING" when a folder is named Profile or
    // warning): the organizer's word, not the name. The own words come from the text of its messages and page, not
    // from its comments or code, so a name in an example ("Olena") or a variable ($mark) is not one of them.
    // Only words in lower case or in capitals count: a capitalized word ("Mark", "June") may well be a name.
    private bool IsOwnSpelling(string found) {
        if (knownExact.Contains(found) || ownWords.Count == 0) return false;
        bool any = false;
        foreach (Match word in WordRun.Matches(found)) {
            string value = word.Value;
            if (!ownWords.Contains(value) || (value != value.ToLowerInvariant() && value != value.ToUpperInvariant())) return false;
            any = true;
        }
        return any;
    }
    // Text held by quotes or brackets on both sides: 'ОП', "ОП", (ОП), «ОП».
    private static bool Enclosed(string text, int start, int end) {
        return start > 0 && end < text.Length && "'\"(\u2018\u201C\u00AB".IndexOf(text[start - 1]) >= 0 && "'\")\u2019\u201D\u00BB".IndexOf(text[end]) >= 0;
    }
    // Text right after a drive root ("D:\ is too full"), where words are the organizer's, not a name.
    private static bool AfterDriveRoot(string text, int s) { return s >= 3 && text[s - 1] == '\\' && text[s - 2] == ':' && IsAsciiLetter(text[s - 3]) && (s == 3 || !char.IsLetterOrDigit(text[s - 4])); }

    // A stretch between two backslashes that ends one path and starts another, with the organizer's words between
    // ("Dragon Age Origins is one game (has bin_ship"): where the first name ends and the second starts, else null.
    private int[] Joined(string name) {
        if (name.IndexOf("(has ", StringComparison.Ordinal) < 0 || IsKnownName(name)) return null;
        int start = FirstNameStart(name);
        if (start <= 0 || start >= name.Length) return null;
        int length = LastNameLength(name.Substring(0, start));
        return length > 0 && length < start ? new int[] { length, start } : null;
    }

    // The first name of a path written from a folder down ("has bin_ship\Game.exe"): it starts after an opening
    // word or mark, else at the start of the stretch.
    private int FirstNameStart(string run) {
        int lead = run.Length - run.TrimStart().Length;
        string whole = TrimName(run.Substring(lead));
        if (IsKnownName(whole) || IsReadable(whole)) return lead;
        // Every place a name may start, the latest first: one followed by a known name wins. Else after the last
        // "(has ", else after the earliest mark, so a quote inside a name ("Yaryna's Game") never cuts it.
        List<int> starts = new List<int>();
        int hasStart = -1;
        foreach (string opener in Openers) {
            for (int at = run.IndexOf(opener, StringComparison.Ordinal); at >= 0; at = run.IndexOf(opener, at + 1, StringComparison.Ordinal)) {
                starts.Add(SkipSpace(run, at + opener.Length));
                if (opener == "(has " && at + opener.Length > hasStart) hasStart = SkipSpace(run, at + opener.Length);
            }
        }
        if (starts.Count == 0) return SkipSpace(run, 0);
        starts.Sort();
        for (int k = starts.Count - 1; k >= 0; k--) {
            string candidate = TrimName(run.Substring(starts[k]));
            if (candidate.Length > 0 && (IsKnownName(candidate) || IsReadable(candidate))) return starts[k];
        }
        return hasStart >= 0 ? hasStart : starts[0];
    }

    private static int SkipSpace(string run, int start) { while (start < run.Length && char.IsWhiteSpace(run[start])) start++; return start; }

    private delegate string JsonMap(string value, bool isKey);
    private static string MapJsonStrings(string json, JsonMap map) {
        if (json == null) return null;
        StringBuilder result = new StringBuilder(json.Length);
        int i = 0, n = json.Length;
        while (i < n) {
            char c = json[i];
            if (c != '"') { result.Append(c); i++; continue; }
            StringBuilder value = new StringBuilder();
            int j = i + 1;
            while (j < n && json[j] != '"') {
                if (json[j] == '\\' && j + 1 < n) {
                    char e = json[j + 1];
                    if (e == 'u' && j + 5 < n) { value.Append((char)Convert.ToInt32(json.Substring(j + 2, 4), 16)); j += 6; continue; }
                    switch (e) {
                        case 'n': value.Append('\n'); break;
                        case 'r': value.Append('\r'); break;
                        case 't': value.Append('\t'); break;
                        case 'b': value.Append('\b'); break;
                        case 'f': value.Append('\f'); break;
                        default: value.Append(e); break;
                    }
                    j += 2;
                } else { value.Append(json[j]); j++; }
            }
            int k = j + 1;
            while (k < n && char.IsWhiteSpace(json[k])) k++;
            bool isKey = k < n && json[k] == ':';
            int end = Math.Min(j + 1, n);
            string mapped = map(value.ToString(), isKey);
            if (mapped == null) result.Append(json, i, end - i); else result.Append(JsonQuote(mapped));
            i = end;
        }
        return result.ToString();
    }

    private static string JsonQuote(string value) {
        StringBuilder result = new StringBuilder(value.Length + 2);
        result.Append('"');
        foreach (char c in value) {
            if (c == '"') result.Append("\\\"");
            else if (c == '\\') result.Append("\\\\");
            else if (c == '\n') result.Append("\\n");
            else if (c == '\r') result.Append("\\r");
            else if (c == '\t') result.Append("\\t");
            else if (c < ' ') result.Append("\\u").Append(((int)c).ToString("x4"));
            else result.Append(c);
        }
        return result.Append('"').ToString();
    }

    private delegate string TextMap(string text);
    private static string MapHtml(string html, TextMap map) {
        StringBuilder result = new StringBuilder(html.Length);
        int i = 0, n = html.Length;
        while (i < n) {
            int lt = html.IndexOf('<', i);
            if (lt < 0) lt = n;
            if (lt > i) result.Append(MapHtmlText(html.Substring(i, lt - i), map));
            if (lt >= n) break;
            int gt = html.IndexOf('>', lt);
            if (gt < 0) gt = n - 1;
            string tag = html.Substring(lt, gt - lt + 1);
            result.Append(HtmlAttribute.Replace(tag, delegate(Match m) {
                string quoted = m.Groups[2].Value;
                string mapped = MapHtmlText(quoted.Substring(1, quoted.Length - 2), map);
                return m.Groups[1].Value + quoted[0] + mapped + quoted[0];
            }));
            i = gt + 1;
            string lower = tag.ToLowerInvariant();
            string close = lower.StartsWith("<style") ? "</style" : (lower.StartsWith("<script") ? "</script" : null);
            if (close != null) {
                int end = html.IndexOf(close, i, StringComparison.OrdinalIgnoreCase);
                if (end < 0) end = n;
                result.Append(html, i, end - i);
                i = end;
            }
        }
        return result.ToString();
    }

    private static string MapHtmlText(string encoded, TextMap map) {
        string text = WideEntity.Replace(WebUtility.HtmlDecode(encoded), delegate(Match m) {
            int value = m.Groups[1].Success ? int.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture) : int.Parse(m.Groups[2].Value, NumberStyles.HexNumber, CultureInfo.InvariantCulture);
            return value >= 0x10000 && value <= 0x10FFFF ? char.ConvertFromUtf32(value) : m.Value;
        });
        string mapped = map(text);
        return mapped == null ? encoded : WebUtility.HtmlEncode(mapped);
    }
}
