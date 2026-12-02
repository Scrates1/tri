// Fuzzy scoring is adapted from tobi/try (MIT); see THIRD-PARTY-NOTICES.md.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace TriV1
{
    public sealed class Item
    {
        public string Name;
        public string Path;
        public DateTime LastUsed;
    }

    public sealed class Match
    {
        public Item Item;
        public double Score;
        public int[] MatchedIndices;
    }

    public sealed class Selection
    {
        public string Action;
        public string Value;
        public string[] Values;
        public string Target;
        public string Query;

        public Selection(string action, string value)
            : this(action, value, null, null, null)
        {
        }

        public Selection(string action, string value, string target, string query)
            : this(action, value, null, target, query)
        {
        }

        public Selection(string action, string value, string[] values, string target, string query)
        {
            Action = action;
            Value = value;
            Values = values;
            Target = target;
            Query = query;
        }
    }

    public sealed class LineBuffer
    {
        private static readonly int[] EmptyOffsets = new int[0];
        private string _text;
        private int[] _offsets;
        private int _cursor;

        public LineBuffer()
        {
            _text = "";
            _offsets = EmptyOffsets;
            _cursor = 0;
        }

        public LineBuffer(string text)
        {
            SetText(text);
        }

        public string Text { get { return _text; } }
        public int Cursor { get { return _cursor; } }
        public int ElementCount { get { return _offsets.Length; } }

        public void SetText(string text)
        {
            _text = SanitizeControlChars(text);
            _offsets = _text.Length == 0 ? EmptyOffsets : StringInfo.ParseCombiningCharacters(_text);
            _cursor = _offsets.Length;
        }

        private static string SanitizeControlChars(string text)
        {
            if (String.IsNullOrEmpty(text)) return "";
            char[] chars = null;
            for (int i = 0; i < text.Length; i++)
            {
                char c = text[i];
                if (c < 32 || (c >= 127 && c < 160))
                {
                    if (chars == null) chars = text.ToCharArray();
                    chars[i] = ' ';
                }
            }
            return chars == null ? text : new string(chars);
        }

        public void Clear()
        {
            _text = "";
            _offsets = EmptyOffsets;
            _cursor = 0;
        }

        public void MoveLeft()
        {
            if (_cursor > 0) _cursor--;
        }

        public void MoveRight()
        {
            if (_cursor < _offsets.Length) _cursor++;
        }

        public void MoveHome()
        {
            _cursor = 0;
        }

        public void MoveEnd()
        {
            _cursor = _offsets.Length;
        }

        public void InsertChar(char ch, int maxElements)
        {
            if (maxElements <= 0) return;
            int pos = CharIndexAt(_cursor);
            if (Char.IsLowSurrogate(ch))
            {
                if (pos > 0 && Char.IsHighSurrogate(_text[pos - 1]))
                {
                    _text = _text.Insert(pos, ch.ToString());
                    _offsets = StringInfo.ParseCombiningCharacters(_text);
                    _cursor = FindCursorAfter(pos + 1);
                }
                return;
            }

            if (_text.Length >= maxElements * 4 + 32) return;
            UnicodeCategory cat = CharUnicodeInfo.GetUnicodeCategory(ch);
            bool isCombining = cat == UnicodeCategory.NonSpacingMark ||
                cat == UnicodeCategory.EnclosingMark ||
                cat == UnicodeCategory.Format;
            if (_offsets.Length >= maxElements && (!isCombining || _cursor == 0)) return;

            _text = _text.Insert(pos, ch.ToString());
            _offsets = StringInfo.ParseCombiningCharacters(_text);
            _cursor = FindCursorAfter(pos + 1);
        }

        public void Backspace()
        {
            if (_cursor <= 0 || _offsets.Length == 0) return;
            int idx = _cursor - 1;
            int start = _offsets[idx];
            int end = (idx + 1 < _offsets.Length) ? _offsets[idx + 1] : _text.Length;
            _text = _text.Remove(start, end - start);
            _offsets = _text.Length == 0 ? EmptyOffsets : StringInfo.ParseCombiningCharacters(_text);
            _cursor = FindCursorAfter(start);
        }

        public void Delete()
        {
            if (_cursor >= _offsets.Length) return;
            int idx = _cursor;
            int start = _offsets[idx];
            int end = (idx + 1 < _offsets.Length) ? _offsets[idx + 1] : _text.Length;
            _text = _text.Remove(start, end - start);
            _offsets = _text.Length == 0 ? EmptyOffsets : StringInfo.ParseCombiningCharacters(_text);
            _cursor = FindCursorAfter(start);
        }

        public void DeleteWordBackward()
        {
            if (_cursor <= 0 || _offsets.Length == 0) return;
            int idx = _cursor;
            while (idx > 0 && IsWhitespaceElement(idx - 1)) idx--;
            while (idx > 0 && !IsWhitespaceElement(idx - 1)) idx--;
            int startChar = CharIndexAt(idx);
            int endChar = CharIndexAt(_cursor);
            if (endChar > startChar)
            {
                _text = _text.Remove(startChar, endChar - startChar);
                _offsets = _text.Length == 0 ? EmptyOffsets : StringInfo.ParseCombiningCharacters(_text);
                _cursor = FindCursorAfter(startChar);
            }
        }

        private int CharIndexAt(int elementIndex)
        {
            if (elementIndex <= 0) return 0;
            if (elementIndex >= _offsets.Length) return _text.Length;
            return _offsets[elementIndex];
        }

        private int FindCursorAfter(int charPos)
        {
            for (int i = 0; i < _offsets.Length; i++)
            {
                if (_offsets[i] >= charPos) return i;
            }
            return _offsets.Length;
        }

        private bool IsWhitespaceElement(int elementIndex)
        {
            int start = _offsets[elementIndex];
            int end = (elementIndex + 1 < _offsets.Length) ? _offsets[elementIndex + 1] : _text.Length;
            for (int i = start; i < end; i++)
            {
                if (!Char.IsWhiteSpace(_text[i])) return false;
            }
            return true;
        }
    }

    public static class Engine
    {
        private const string Esc = "\x1b[";
        private const int HrErrorNotSameDevice = unchecked((int)0x80070011);
        private static readonly int[] EmptyIndices = new int[0];
        private static readonly Regex WhitespaceRegex = new Regex(@"\s+", RegexOptions.Compiled);
        private static readonly Regex DatePrefix = new Regex(@"^\d{4}-\d{2}-\d{2}-", RegexOptions.Compiled);
        private static readonly Regex BareDatePrefixRegex = new Regex(@"^\d{4}-\d{2}-\d{2}-$", RegexOptions.Compiled);
        private static readonly Regex DatePrefixWithSlug = new Regex(@"^\d{4}-\d{2}-\d{2}-.+", RegexOptions.Compiled);
        private static readonly Regex ControlCharsRegex = new Regex(@"[\x00-\x1f\x7f-\x9f]", RegexOptions.Compiled);
        private static readonly Regex ReservedDeviceRegex = new Regex(@"^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)", RegexOptions.Compiled);
        private static readonly Regex DriveQualifiedRegex = new Regex(@"^[A-Za-z]:[\\/]", RegexOptions.Compiled);
        private static readonly Regex UncQualifiedRegex = new Regex(@"^\\\\[^\\]+\\[^\\]+", RegexOptions.Compiled);
        private static readonly Regex DriveLetterPrefixRegex = new Regex(@"^[A-Za-z]:", RegexOptions.Compiled);
        private static readonly char[] InvalidFileNameChars = System.IO.Path.GetInvalidFileNameChars();
        private static readonly char[] InvalidPathChars = System.IO.Path.GetInvalidPathChars();
        private static readonly double[] TransitionTable = BuildTransitionTable();

        [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr GetStdHandle(int id);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetConsoleMode(IntPtr handle, out uint mode);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetConsoleMode(IntPtr handle, uint mode);

        private enum PickerMode
        {
            Browse,
            ConfirmDelete,
            Rename,
            Graduate
        }

        private sealed class FuzzyWorkspace
        {
            public char[] NormChars = new char[256];
            public int[] OrigMap = new int[256];
            public int[] FirstPos = new int[128];
            public int[] LastPos = new int[128];
            public double[] PrevDp = new double[256];
            public double[] CurDp = new double[256];
            public int[] PrevPos = new int[256];
            public int[] CurPos = new int[256];
            public int[] BackPtr = new int[2048];

            public void EnsureTextCapacity(int len)
            {
                if (NormChars.Length < len)
                {
                    int cap = Math.Max(len, NormChars.Length * 2);
                    NormChars = new char[cap];
                    OrigMap = new int[cap];
                    PrevDp = new double[cap];
                    CurDp = new double[cap];
                    PrevPos = new int[cap];
                    CurPos = new int[cap];
                }
            }

            public void EnsureQueryCapacity(int qLen)
            {
                if (FirstPos.Length < qLen)
                {
                    int cap = Math.Max(qLen, FirstPos.Length * 2);
                    FirstPos = new int[cap];
                    LastPos = new int[cap];
                }
            }

            public void EnsureBackPtrCapacity(int size)
            {
                if (BackPtr.Length < size)
                {
                    int cap = Math.Max(size, BackPtr.Length * 2);
                    BackPtr = new int[cap];
                }
            }
        }

        private static double[] BuildTransitionTable()
        {
            double[] table = new double[32];
            table[1] = 4.5;
            for (int d = 2; d < table.Length; d++)
            {
                int gap = d - 1;
                table[d] = (1.5 / Math.Sqrt(d)) - (0.08 * Math.Min(gap, 12));
            }
            return table;
        }

        private static double TransitionBonus(int dist)
        {
            if (dist < TransitionTable.Length) return TransitionTable[dist];
            return (1.5 / Math.Sqrt(dist)) - (0.08 * 12);
        }

        public static Item[] LoadItems(string root, IDictionary visits)
        {
            if (String.IsNullOrEmpty(root) || !Directory.Exists(root)) return new Item[0];

            Dictionary<string, DateTime> visitMap = null;
            if (visits != null && visits.Count > 0)
            {
                visitMap = new Dictionary<string, DateTime>(visits.Count, StringComparer.OrdinalIgnoreCase);
                foreach (DictionaryEntry entry in visits)
                {
                    if (entry.Key == null || entry.Value == null) continue;
                    string key = entry.Key as string;
                    if (key == null) key = entry.Key.ToString();

                    DateTime dt;
                    if (entry.Value is DateTime)
                    {
                        dt = ((DateTime)entry.Value).ToUniversalTime();
                    }
                    else if (entry.Value is DateTimeOffset)
                    {
                        dt = ((DateTimeOffset)entry.Value).UtcDateTime;
                    }
                    else
                    {
                        string text = entry.Value as string;
                        if (text == null || !DateTime.TryParse(
                            text,
                            CultureInfo.InvariantCulture,
                            DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal,
                            out dt))
                        {
                            continue;
                        }
                    }
                    visitMap[key] = dt;
                }
            }

            List<Item> list = new List<Item>();
            DirectoryInfo rootInfo = new DirectoryInfo(root);
            foreach (DirectoryInfo dir in rootInfo.EnumerateDirectories())
            {
                if (dir.Name.StartsWith(".", StringComparison.Ordinal)) continue;
                DateTime lastUsed;
                if (visitMap == null || !visitMap.TryGetValue(dir.Name, out lastUsed))
                {
                    lastUsed = dir.LastWriteTimeUtc;
                }
                list.Add(new Item
                {
                    Name = dir.Name,
                    Path = dir.FullName,
                    LastUsed = lastUsed
                });
            }
            return list.ToArray();
        }

        public static void DeleteDirectorySafe(string targetPath)
        {
            if (String.IsNullOrEmpty(targetPath) || !Directory.Exists(targetPath))
            {
                throw new DirectoryNotFoundException("Directory not found: " + (targetPath ?? ""));
            }

            FileAttributes attrs = File.GetAttributes(targetPath);
            if ((attrs & FileAttributes.ReparsePoint) != 0)
            {
                if ((attrs & FileAttributes.ReadOnly) != 0)
                {
                    File.SetAttributes(targetPath, attrs & ~FileAttributes.ReadOnly);
                }
                Directory.Delete(targetPath, false);
                return;
            }

            // Iterative bottom-up traversal avoids stack overflow on deep trees and never follows reparse points.
            Stack<string> visit = new Stack<string>();
            Stack<string> dirsToDelete = new Stack<string>();
            visit.Push(targetPath);

            while (visit.Count > 0)
            {
                string current = visit.Pop();
                FileAttributes curAttrs = File.GetAttributes(current);
                if ((curAttrs & FileAttributes.ReparsePoint) != 0)
                {
                    if ((curAttrs & FileAttributes.ReadOnly) != 0)
                    {
                        File.SetAttributes(current, curAttrs & ~FileAttributes.ReadOnly);
                    }
                    Directory.Delete(current, false);
                    continue;
                }

                foreach (string file in Directory.EnumerateFiles(current))
                {
                    FileAttributes fileAttrs = File.GetAttributes(file);
                    if ((fileAttrs & FileAttributes.ReadOnly) != 0)
                    {
                        File.SetAttributes(file, fileAttrs & ~FileAttributes.ReadOnly);
                    }
                    File.Delete(file);
                }

                dirsToDelete.Push(current);

                foreach (string subDir in Directory.EnumerateDirectories(current))
                {
                    visit.Push(subDir);
                }
            }

            while (dirsToDelete.Count > 0)
            {
                string dir = dirsToDelete.Pop();
                FileAttributes dirAttrs = File.GetAttributes(dir);
                if ((dirAttrs & FileAttributes.ReadOnly) != 0)
                {
                    File.SetAttributes(dir, dirAttrs & ~FileAttributes.ReadOnly);
                }
                Directory.Delete(dir, false);
            }
        }

        public static void MoveDirectorySafe(string sourcePath, string destinationPath)
        {
            if (String.IsNullOrEmpty(sourcePath) || !Directory.Exists(sourcePath))
            {
                throw new DirectoryNotFoundException("Directory not found: " + (sourcePath ?? ""));
            }
            if (String.IsNullOrEmpty(destinationPath))
            {
                throw new ArgumentException("Destination path cannot be empty.", "destinationPath");
            }

            string fullSource = Path.GetFullPath(sourcePath);
            string fullDest = Path.GetFullPath(destinationPath);
            string srcNorm = TrimTrailingSeparators(fullSource);
            string destNorm = TrimTrailingSeparators(fullDest);

            if (srcNorm.Equals(destNorm, StringComparison.OrdinalIgnoreCase))
            {
                throw new IOException("Destination path cannot be the same as source path.");
            }
            string srcPrefix = srcNorm.EndsWith("\\", StringComparison.Ordinal) ? srcNorm : srcNorm + "\\";
            if (destNorm.StartsWith(srcPrefix, StringComparison.OrdinalIgnoreCase))
            {
                throw new IOException("Destination path cannot be inside the source directory.");
            }
            if (Directory.Exists(fullDest) || File.Exists(fullDest))
            {
                throw new IOException("Destination already exists: " + fullDest);
            }

            FileAttributes srcAttrs = File.GetAttributes(fullSource);
            bool srcIsReparse = (srcAttrs & FileAttributes.ReparsePoint) != 0;
            string srcRoot = Path.GetPathRoot(fullSource) ?? "";
            string destRoot = Path.GetPathRoot(fullDest) ?? "";
            bool differentVolumes = !srcRoot.Equals(destRoot, StringComparison.OrdinalIgnoreCase);

            if (srcIsReparse && differentVolumes)
            {
                throw new IOException("Cannot move a symbolic link or junction across volumes.");
            }

            string destParent = Path.GetDirectoryName(destNorm);
            if (!String.IsNullOrEmpty(destParent) && !Directory.Exists(destParent))
            {
                Directory.CreateDirectory(destParent);
            }

            try
            {
                Directory.Move(fullSource, fullDest);
                return;
            }
            catch (IOException ex)
            {
                bool isCrossVolume = differentVolumes || (Marshal.GetHRForException(ex) == HrErrorNotSameDevice);
                if (!isCrossVolume)
                {
                    throw;
                }
                if (srcIsReparse)
                {
                    throw new IOException("Cannot move a symbolic link or junction across volumes.", ex);
                }
            }

            CopyDirectoryNoReparse(fullSource, fullDest);
            try
            {
                DeleteDirectorySafe(fullSource);
            }
            catch (Exception ex)
            {
                throw new IOException(
                    "Copied project to " + fullDest + ", but could not fully remove source " + fullSource + ": " + ex.Message,
                    ex);
            }
        }

        private static void CopyDirectoryNoReparse(string sourceDir, string destDir)
        {
            bool destCreated = false;
            try
            {
                Directory.CreateDirectory(destDir);
                destCreated = true;

                Stack<string> pending = new Stack<string>();
                pending.Push("");

                while (pending.Count > 0)
                {
                    string rel = pending.Pop();
                    string curSrc = rel.Length == 0 ? sourceDir : Path.Combine(sourceDir, rel);
                    string curDst = rel.Length == 0 ? destDir : Path.Combine(destDir, rel);

                    if (rel.Length > 0)
                    {
                        FileAttributes dirAttrs = File.GetAttributes(curSrc);
                        if ((dirAttrs & FileAttributes.ReparsePoint) != 0)
                        {
                            throw new IOException("Cannot move directory across volumes because it contains a symbolic link or junction: " + curSrc);
                        }
                        Directory.CreateDirectory(curDst);
                    }

                    foreach (string srcFile in Directory.EnumerateFiles(curSrc))
                    {
                        FileAttributes fileAttrs = File.GetAttributes(srcFile);
                        if ((fileAttrs & FileAttributes.ReparsePoint) != 0)
                        {
                            throw new IOException("Cannot move a symbolic link or junction across volumes: " + srcFile);
                        }
                        string fileName = Path.GetFileName(srcFile);
                        string dstFile = Path.Combine(curDst, fileName);
                        File.Copy(srcFile, dstFile, false);
                    }

                    foreach (string subDir in Directory.EnumerateDirectories(curSrc))
                    {
                        string subName = Path.GetFileName(subDir);
                        string subRel = rel.Length == 0 ? subName : Path.Combine(rel, subName);
                        pending.Push(subRel);
                    }
                }
            }
            catch
            {
                if (destCreated && Directory.Exists(destDir))
                {
                    try { DeleteDirectorySafe(destDir); }
                    catch { }
                }
                throw;
            }
        }

        private static string TrimTrailingSeparators(string fullPath)
        {
            if (String.IsNullOrEmpty(fullPath)) return "";
            string root = "";
            try
            {
                root = Path.GetPathRoot(fullPath) ?? "";
            }
            catch (ArgumentException)
            {
                root = "";
            }
            string trimmed = fullPath.TrimEnd('\\', '/');
            if (trimmed.Length < root.Length) return root;
            return trimmed;
        }

        public static Match[] Rank(Item[] items, string query)
        {
            if (items == null || items.Length == 0) return new Match[0];

            string normQuery = WhitespaceRegex.Replace((query ?? "").Trim().ToLowerInvariant(), "-");
            List<Match> results = new List<Match>(normQuery.Length == 0 ? items.Length : Math.Min(items.Length, 64));
            DateTime now = DateTime.UtcNow;

            if (normQuery.Length == 0)
            {
                for (int idx = 0; idx < items.Length; idx++)
                {
                    Item item = items[idx];
                    if (item == null || item.Name == null) continue;
                    double recency = 4.0 / Math.Sqrt(Math.Max(0, (now - item.LastUsed.ToUniversalTime()).TotalHours) + 1.0);
                    results.Add(new Match
                    {
                        Item = item,
                        Score = recency,
                        MatchedIndices = EmptyIndices
                    });
                }
            }
            else
            {
                FuzzyWorkspace ws = new FuzzyWorkspace();
                ws.EnsureQueryCapacity(normQuery.Length);

                for (int idx = 0; idx < items.Length; idx++)
                {
                    Item item = items[idx];
                    if (item == null || item.Name == null) continue;

                    int normLen = NormalizeName(item.Name, ws);
                    if (normLen < normQuery.Length) continue;

                    int labelOffset = HasDatePrefix(ws.NormChars, normLen) ? 11 : 0;
                    int labelLen = normLen - labelOffset;

                    double fullScore;
                    int[] fullIndices;
                    if (!FuzzyMatch(ws.NormChars, 0, normLen, normQuery, ws.OrigMap, ws, out fullScore, out fullIndices))
                    {
                        continue;
                    }

                    double bestMatchScore = fullScore;
                    int[] bestIndices = fullIndices;

                    if (labelOffset > 0 && labelLen >= normQuery.Length)
                    {
                        double labelScore;
                        int[] labelIndices;
                        if (FuzzyMatch(ws.NormChars, labelOffset, labelLen, normQuery, ws.OrigMap, ws, out labelScore, out labelIndices))
                        {
                            if (labelScore >= bestMatchScore)
                            {
                                bestMatchScore = labelScore;
                                bestIndices = labelIndices;
                            }
                        }
                    }

                    double recency = 4.0 / Math.Sqrt(Math.Max(0, (now - item.LastUsed.ToUniversalTime()).TotalHours) + 1.0);
                    double score = bestMatchScore * 10.0 + recency;

                    bool exact = EqualsSlice(ws.NormChars, 0, normLen, normQuery) ||
                        (labelOffset > 0 && EqualsSlice(ws.NormChars, labelOffset, labelLen, normQuery));
                    if (exact) score += 1000.0;

                    results.Add(new Match
                    {
                        Item = item,
                        Score = score,
                        MatchedIndices = bestIndices
                    });
                }
            }

            results.Sort(delegate(Match a, Match b)
            {
                int cmp = b.Score.CompareTo(a.Score);
                if (cmp == 0) cmp = b.Item.LastUsed.CompareTo(a.Item.LastUsed);
                return cmp != 0 ? cmp : StringComparer.OrdinalIgnoreCase.Compare(a.Item.Name, b.Item.Name);
            });
            return results.ToArray();
        }

        private static int NormalizeName(string name, FuzzyWorkspace ws)
        {
            ws.EnsureTextCapacity(name.Length);
            char[] buf = ws.NormChars;
            int[] map = ws.OrigMap;
            int len = 0;
            bool inWs = false;
            for (int i = 0; i < name.Length; i++)
            {
                char c = name[i];
                if (Char.IsWhiteSpace(c))
                {
                    if (!inWs)
                    {
                        buf[len] = '-';
                        map[len] = i;
                        len++;
                        inWs = true;
                    }
                }
                else
                {
                    inWs = false;
                    buf[len] = Char.ToLowerInvariant(c);
                    map[len] = i;
                    len++;
                }
            }
            return len;
        }

        private static bool IsAsciiDigit(char c)
        {
            return c >= '0' && c <= '9';
        }

        private static bool HasDatePrefix(char[] chars, int len)
        {
            return len >= 11 &&
                IsAsciiDigit(chars[0]) && IsAsciiDigit(chars[1]) && IsAsciiDigit(chars[2]) && IsAsciiDigit(chars[3]) &&
                chars[4] == '-' &&
                IsAsciiDigit(chars[5]) && IsAsciiDigit(chars[6]) &&
                chars[7] == '-' &&
                IsAsciiDigit(chars[8]) && IsAsciiDigit(chars[9]) &&
                chars[10] == '-';
        }

        private static bool HasDatePrefix(string text)
        {
            return text != null && text.Length >= 11 &&
                IsAsciiDigit(text[0]) && IsAsciiDigit(text[1]) && IsAsciiDigit(text[2]) && IsAsciiDigit(text[3]) &&
                text[4] == '-' &&
                IsAsciiDigit(text[5]) && IsAsciiDigit(text[6]) &&
                text[7] == '-' &&
                IsAsciiDigit(text[8]) && IsAsciiDigit(text[9]) &&
                text[10] == '-';
        }

        private static bool EqualsSlice(char[] chars, int offset, int len, string query)
        {
            if (len != query.Length) return false;
            for (int i = 0; i < len; i++)
            {
                if (chars[offset + i] != query[i]) return false;
            }
            return true;
        }

        private static bool FuzzyMatch(
            char[] text,
            int offset,
            int len,
            string query,
            int[] origMap,
            FuzzyWorkspace ws,
            out double score,
            out int[] matchedIndices)
        {
            int m = query.Length;
            if (m == 0 || m > len)
            {
                score = 0;
                matchedIndices = null;
                return false;
            }

            // Fast forward subsequence check + earliest position bounds
            int ti = 0;
            for (int qi = 0; qi < m; qi++)
            {
                char qc = query[qi];
                while (ti < len && text[offset + ti] != qc) ti++;
                if (ti >= len)
                {
                    score = 0;
                    matchedIndices = null;
                    return false;
                }
                ws.FirstPos[qi] = ti;
                ti++;
            }

            // Backward scan for latest position bounds
            ti = len - 1;
            for (int qi = m - 1; qi >= 0; qi--)
            {
                char qc = query[qi];
                while (ti >= 0 && text[offset + ti] != qc) ti--;
                ws.LastPos[qi] = ti;
                ti--;
            }

            ws.EnsureBackPtrCapacity(m * len);

            // Base row: qi = 0
            char q0 = query[0];
            int prevFirst = ws.FirstPos[0];
            int prevLast = ws.LastPos[0];
            int prevCount = 0;
            for (int i = prevFirst; i <= prevLast; i++)
            {
                if (text[offset + i] == q0)
                {
                    double s = 1.0;
                    if (i == 0) s += 3.5;
                    else if (!Char.IsLetterOrDigit(text[offset + i - 1])) s += 2.5;
                    s -= 0.015 * Math.Min(i, 50);
                    ws.PrevDp[i] = s;
                    ws.PrevPos[prevCount++] = i;
                    ws.BackPtr[i] = -1;
                }
                else
                {
                    ws.PrevDp[i] = double.NegativeInfinity;
                }
            }

            // DP rows: qi = 1 .. m - 1
            for (int qi = 1; qi < m; qi++)
            {
                char qc = query[qi];
                int fi = ws.FirstPos[qi];
                int li = ws.LastPos[qi];
                int rowOffset = qi * len;
                int curCount = 0;

                if (prevCount <= 16)
                {
                    for (int i = fi; i <= li; i++)
                    {
                        if (text[offset + i] != qc)
                        {
                            ws.CurDp[i] = double.NegativeInfinity;
                            continue;
                        }
                        double charBonus = 1.0;
                        if (!Char.IsLetterOrDigit(text[offset + i - 1])) charBonus += 2.5;

                        double best = double.NegativeInfinity;
                        int bestP = -1;
                        for (int k = 0; k < prevCount; k++)
                        {
                            int p = ws.PrevPos[k];
                            if (p >= i) break;
                            double cand = ws.PrevDp[p] + TransitionBonus(i - p);
                            if (cand > best)
                            {
                                best = cand;
                                bestP = p;
                            }
                        }
                        ws.CurDp[i] = best + charBonus;
                        ws.BackPtr[rowOffset + i] = bestP;
                        ws.CurPos[curCount++] = i;
                    }
                }
                else
                {
                    double bestFar = double.NegativeInfinity;
                    int bestFarP = -1;
                    int farCursor = prevFirst;
                    for (int i = fi; i <= li; i++)
                    {
                        int farLimit = i - 17;
                        while (farCursor <= farLimit && farCursor <= prevLast)
                        {
                            double v = ws.PrevDp[farCursor];
                            if (v > bestFar)
                            {
                                bestFar = v;
                                bestFarP = farCursor;
                            }
                            farCursor++;
                        }
                        if (text[offset + i] != qc)
                        {
                            ws.CurDp[i] = double.NegativeInfinity;
                            continue;
                        }
                        double charBonus = 1.0;
                        if (!Char.IsLetterOrDigit(text[offset + i - 1])) charBonus += 2.5;

                        double best = double.NegativeInfinity;
                        int bestP = -1;
                        int nearStart = Math.Max(prevFirst, i - 16);
                        int nearEnd = Math.Min(prevLast, i - 1);
                        for (int p = nearStart; p <= nearEnd; p++)
                        {
                            double pv = ws.PrevDp[p];
                            if (double.IsNegativeInfinity(pv)) continue;
                            double cand = pv + TransitionBonus(i - p);
                            if (cand > best)
                            {
                                best = cand;
                                bestP = p;
                            }
                        }
                        if (bestFarP >= 0)
                        {
                            double cand = bestFar + TransitionBonus(i - bestFarP);
                            if (cand > best)
                            {
                                best = cand;
                                bestP = bestFarP;
                            }
                        }
                        ws.CurDp[i] = best + charBonus;
                        ws.BackPtr[rowOffset + i] = bestP;
                        ws.CurPos[curCount++] = i;
                    }
                }

                double[] tmpDp = ws.PrevDp; ws.PrevDp = ws.CurDp; ws.CurDp = tmpDp;
                int[] tmpPos = ws.PrevPos; ws.PrevPos = ws.CurPos; ws.CurPos = tmpPos;
                prevCount = curCount;
                prevFirst = fi;
                prevLast = li;
            }

            double bestFinal = double.NegativeInfinity;
            int bestEnd = -1;
            for (int k = 0; k < prevCount; k++)
            {
                int p = ws.PrevPos[k];
                if (ws.PrevDp[p] > bestFinal)
                {
                    bestFinal = ws.PrevDp[p];
                    bestEnd = p;
                }
            }
            if (bestEnd < 0)
            {
                score = 0;
                matchedIndices = null;
                return false;
            }

            int[] indices = new int[m];
            int cur = bestEnd;
            for (int qi = m - 1; qi >= 0; qi--)
            {
                indices[qi] = origMap[offset + cur];
                cur = ws.BackPtr[qi * len + cur];
            }

            double normalized = bestFinal / (1.0 + 0.015 * (len - m));
            score = Math.Max(0.01, normalized);
            matchedIndices = indices;
            return true;
        }

        public static Selection Pick(Item[] items, string query, string root, bool allowCreate)
        {
            return Pick(items, query, root, allowCreate, null, null);
        }

        public static Selection Pick(Item[] items, string query, string root, bool allowCreate, string statusMessage)
        {
            return Pick(items, query, root, allowCreate, statusMessage, null);
        }

        public static Selection Pick(Item[] items, string query, string root, bool allowCreate, string statusMessage, string graduateRoot)
        {
            if (Console.IsInputRedirected || Console.IsOutputRedirected)
                throw new InvalidOperationException("Interactive selection requires a terminal. Use tri list or tri cd -NonInteractive.");

            IntPtr output = GetStdHandle(-11);
            uint originalMode;
            if (!GetConsoleMode(output, out originalMode) || !SetConsoleMode(output, originalMode | 5))
                throw new InvalidOperationException("This terminal cannot display the picker. Use Windows Terminal, tri list or tri cd -NonInteractive.");

            bool originalControlC = Console.TreatControlCAsInput;
            bool enteredScreen = false;
            Item[] safeItems = items ?? new Item[0];
            LineBuffer queryBuf = new LineBuffer(query ?? "");
            LineBuffer renameBuf = new LineBuffer();
            LineBuffer graduateBuf = new LineBuffer();
            string effectiveGraduateRoot = !String.IsNullOrWhiteSpace(graduateRoot)
                ? graduateRoot
                : ResolveDefaultGraduateRoot(root);

            string activeStatus = String.IsNullOrEmpty(statusMessage) ? null : statusMessage;
            int selected = 0;
            int scrollTop = 0;
            bool queryDirty = true;
            Match[] matches = new Match[0];
            string createName = null;

            PickerMode mode = PickerMode.Browse;
            string actionTargetName = null;
            string actionTargetPath = null;
            string[] pendingDeleteTargets = null;
            string renameError = null;
            string graduateError = null;
            HashSet<string> markedForDelete = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            try
            {
                Console.TreatControlCAsInput = true;
                Console.Write(Esc + "?1049h" + Esc + "?25l");
                enteredScreen = true;

                while (true)
                {
                    if (queryDirty)
                    {
                        matches = Rank(safeItems, queryBuf.Text);
                        createName = CreateName(queryBuf.Text, safeItems, allowCreate);
                        queryDirty = false;
                    }

                    int count = matches.Length + (createName == null ? 0 : 1);
                    selected = Math.Max(0, Math.Min(selected, count - 1));
                    int width = Console.WindowWidth;
                    int height = Console.WindowHeight;
                    int rows = VisibleRowCount(height);
                    scrollTop = AdjustScroll(scrollTop, selected, Math.Max(1, rows), count);

                    Render(
                        matches, selected, scrollTop, queryBuf, root ?? "", createName,
                        mode, actionTargetName, pendingDeleteTargets, markedForDelete,
                        renameBuf, renameError, graduateBuf, graduateError, effectiveGraduateRoot, activeStatus);

                    while (!Console.KeyAvailable)
                    {
                        System.Threading.Thread.Sleep(15);
                        if (width != Console.WindowWidth || height != Console.WindowHeight)
                        {
                            width = Console.WindowWidth;
                            height = Console.WindowHeight;
                            rows = VisibleRowCount(height);
                            scrollTop = AdjustScroll(scrollTop, selected, Math.Max(1, rows), count);
                            Render(
                                matches, selected, scrollTop, queryBuf, root ?? "", createName,
                                mode, actionTargetName, pendingDeleteTargets, markedForDelete,
                                renameBuf, renameError, graduateBuf, graduateError, effectiveGraduateRoot, activeStatus);
                        }
                    }

                    ConsoleKeyInfo key = Console.ReadKey(true);
                    activeStatus = null;
                    bool ctrl = (key.Modifiers & ConsoleModifiers.Control) != 0;
                    bool alt = (key.Modifiers & ConsoleModifiers.Alt) != 0;
                    bool ctrlOnly = ctrl && !alt;
                    bool isPrintable = !Char.IsControl(key.KeyChar) && key.KeyChar != '\0' && (ctrl == alt);

                    if (mode == PickerMode.ConfirmDelete)
                    {
                        if (!ctrl && !alt && (key.KeyChar == 'y' || key.KeyChar == 'Y'))
                        {
                            if (pendingDeleteTargets != null && pendingDeleteTargets.Length > 1)
                            {
                                return new Selection("DeleteMany", null, pendingDeleteTargets, null, queryBuf.Text);
                            }
                            string single = (pendingDeleteTargets != null && pendingDeleteTargets.Length == 1)
                                ? pendingDeleteTargets[0]
                                : actionTargetName;
                            return new Selection("Delete", single, null, null, queryBuf.Text);
                        }
                        mode = PickerMode.Browse;
                        actionTargetName = null;
                        pendingDeleteTargets = null;
                        continue;
                    }

                    if (mode == PickerMode.Rename)
                    {
                        if (key.Key == ConsoleKey.Escape || (ctrlOnly && key.Key == ConsoleKey.C))
                        {
                            mode = PickerMode.Browse;
                            actionTargetName = null;
                            renameBuf.Clear();
                            renameError = null;
                            continue;
                        }
                        if (key.Key == ConsoleKey.Enter)
                        {
                            string normalized;
                            string error;
                            if (ValidateRenameTarget(renameBuf.Text, actionTargetName, safeItems, out normalized, out error))
                            {
                                return new Selection("Rename", actionTargetName, null, normalized, queryBuf.Text);
                            }
                            renameError = error;
                            continue;
                        }
                        bool textChanged;
                        if (HandleLineEditKey(renameBuf, key, ctrlOnly, isPrintable, 131, out textChanged))
                        {
                            if (textChanged) renameError = null;
                        }
                        continue;
                    }

                    if (mode == PickerMode.Graduate)
                    {
                        if (key.Key == ConsoleKey.Escape || (ctrlOnly && key.Key == ConsoleKey.C))
                        {
                            mode = PickerMode.Browse;
                            actionTargetName = null;
                            actionTargetPath = null;
                            graduateBuf.Clear();
                            graduateError = null;
                            continue;
                        }
                        if (key.Key == ConsoleKey.Enter)
                        {
                            string resolvedTarget;
                            string error;
                            if (ValidateGraduateTarget(graduateBuf.Text, effectiveGraduateRoot, actionTargetPath, out resolvedTarget, out error))
                            {
                                return new Selection("Graduate", actionTargetName, null, resolvedTarget, queryBuf.Text);
                            }
                            graduateError = error;
                            continue;
                        }
                        bool textChanged;
                        if (HandleLineEditKey(graduateBuf, key, ctrlOnly, isPrintable, 240, out textChanged))
                        {
                            if (textChanged) graduateError = null;
                        }
                        continue;
                    }

                    // Browse mode
                    if (ctrlOnly && key.Key == ConsoleKey.C)
                    {
                        return new Selection("Cancel", null, null, null, queryBuf.Text);
                    }
                    if (key.Key == ConsoleKey.Escape)
                    {
                        if (markedForDelete.Count > 0)
                        {
                            markedForDelete.Clear();
                            continue;
                        }
                        return new Selection("Cancel", null, null, null, queryBuf.Text);
                    }
                    if (key.Key == ConsoleKey.Enter)
                    {
                        if (markedForDelete.Count > 0)
                        {
                            string[] liveMarked = CollectMarkedTargets(safeItems, markedForDelete);
                            if (liveMarked.Length > 0)
                            {
                                pendingDeleteTargets = liveMarked;
                                actionTargetName = liveMarked.Length == 1 ? liveMarked[0] : null;
                                mode = PickerMode.ConfirmDelete;
                            }
                            else
                            {
                                markedForDelete.Clear();
                            }
                            continue;
                        }
                        if (count > 0)
                        {
                            if (selected < matches.Length)
                            {
                                return new Selection("Open", matches[selected].Item.Name, null, null, queryBuf.Text);
                            }
                            return new Selection("Create", createName, null, null, queryBuf.Text);
                        }
                        continue;
                    }
                    if (ctrlOnly && key.Key == ConsoleKey.D && selected < matches.Length)
                    {
                        string markName = matches[selected].Item.Name;
                        if (markedForDelete.Contains(markName))
                        {
                            markedForDelete.Remove(markName);
                        }
                        else
                        {
                            markedForDelete.Add(markName);
                            if (selected + 1 < matches.Length) selected++;
                        }
                        continue;
                    }
                    if (ctrlOnly && key.Key == ConsoleKey.R && selected < matches.Length && markedForDelete.Count == 0)
                    {
                        mode = PickerMode.Rename;
                        actionTargetName = matches[selected].Item.Name;
                        renameBuf.SetText(actionTargetName);
                        renameError = null;
                        continue;
                    }
                    if (ctrlOnly && key.Key == ConsoleKey.G && selected < matches.Length && markedForDelete.Count == 0)
                    {
                        mode = PickerMode.Graduate;
                        actionTargetName = matches[selected].Item.Name;
                        actionTargetPath = !String.IsNullOrWhiteSpace(matches[selected].Item.Path)
                            ? matches[selected].Item.Path
                            : (!String.IsNullOrWhiteSpace(root) ? Path.Combine(root, actionTargetName) : null);
                        string defaultSlug = DatePrefixWithSlug.IsMatch(actionTargetName)
                            ? DatePrefix.Replace(actionTargetName, "")
                            : actionTargetName;
                        graduateBuf.SetText(defaultSlug);
                        graduateError = null;
                        continue;
                    }
                    if (key.Key == ConsoleKey.UpArrow || (ctrlOnly && (key.Key == ConsoleKey.P || key.Key == ConsoleKey.K)))
                    {
                        selected = Math.Max(0, selected - 1);
                        continue;
                    }
                    if (key.Key == ConsoleKey.DownArrow || (ctrlOnly && (key.Key == ConsoleKey.N || key.Key == ConsoleKey.J)))
                    {
                        selected = Math.Min(count - 1, selected + 1);
                        continue;
                    }
                    if (key.Key == ConsoleKey.PageUp)
                    {
                        selected = Math.Max(0, selected - Math.Max(1, VisibleRowCount(Console.WindowHeight)));
                        continue;
                    }
                    if (key.Key == ConsoleKey.PageDown)
                    {
                        selected = Math.Min(count - 1, selected + Math.Max(1, VisibleRowCount(Console.WindowHeight)));
                        continue;
                    }

                    bool queryChanged;
                    if (HandleLineEditKey(queryBuf, key, ctrlOnly, isPrintable, 131, out queryChanged))
                    {
                        if (queryChanged)
                        {
                            selected = 0;
                            scrollTop = 0;
                            queryDirty = true;
                        }
                    }
                }
            }
            finally
            {
                if (enteredScreen) Console.Write(Esc + "0m" + Esc + "?25h" + Esc + "?1049l");
                Console.TreatControlCAsInput = originalControlC;
                SetConsoleMode(output, originalMode);
            }
        }

        private static bool HandleLineEditKey(
            LineBuffer buf,
            ConsoleKeyInfo key,
            bool ctrlOnly,
            bool isPrintable,
            int maxElements,
            out bool textChanged)
        {
            textChanged = false;
            if (key.Key == ConsoleKey.LeftArrow)
            {
                buf.MoveLeft();
                return true;
            }
            if (key.Key == ConsoleKey.RightArrow)
            {
                buf.MoveRight();
                return true;
            }
            if (key.Key == ConsoleKey.Home || (ctrlOnly && key.Key == ConsoleKey.A))
            {
                buf.MoveHome();
                return true;
            }
            if (key.Key == ConsoleKey.End || (ctrlOnly && key.Key == ConsoleKey.E))
            {
                buf.MoveEnd();
                return true;
            }

            string before = buf.Text;
            if (ctrlOnly && key.Key == ConsoleKey.U)
            {
                buf.Clear();
                textChanged = buf.Text != before;
                return true;
            }
            if (ctrlOnly && key.Key == ConsoleKey.W)
            {
                buf.DeleteWordBackward();
                textChanged = buf.Text != before;
                return true;
            }
            if (key.Key == ConsoleKey.Backspace)
            {
                buf.Backspace();
                textChanged = buf.Text != before;
                return true;
            }
            if (key.Key == ConsoleKey.Delete)
            {
                buf.Delete();
                textChanged = buf.Text != before;
                return true;
            }
            if (isPrintable)
            {
                buf.InsertChar(key.KeyChar, maxElements);
                textChanged = buf.Text != before;
                return true;
            }
            return false;
        }

        private static string[] CollectMarkedTargets(Item[] items, HashSet<string> marked)
        {
            if (items == null || items.Length == 0 || marked == null || marked.Count == 0) return new string[0];
            List<string> list = new List<string>(marked.Count);
            for (int i = 0; i < items.Length; i++)
            {
                Item item = items[i];
                if (item != null && item.Name != null && marked.Contains(item.Name))
                {
                    list.Add(item.Name);
                }
            }
            return list.ToArray();
        }

        private static int VisibleRowCount(int height)
        {
            if (height >= 9) return height - 8;
            if (height >= 2) return 1;
            return 0;
        }

        private static int AdjustScroll(int scrollTop, int selected, int rows, int totalCount)
        {
            if (totalCount <= rows) return 0;
            if (selected < scrollTop) scrollTop = selected;
            if (selected >= scrollTop + rows) scrollTop = selected - rows + 1;
            int maxTop = Math.Max(0, totalCount - rows);
            if (scrollTop > maxTop) scrollTop = maxTop;
            if (scrollTop < 0) scrollTop = 0;
            return scrollTop;
        }

        private static bool IsReservedMetadataName(string name)
        {
            return !String.IsNullOrEmpty(name) &&
                (name.Equals(".tri", StringComparison.OrdinalIgnoreCase) ||
                 name.StartsWith(".tri.", StringComparison.OrdinalIgnoreCase));
        }

        public static bool ValidateRenameTarget(string input, string oldName, Item[] items, out string normalized, out string error)
        {
            normalized = null;
            error = null;
            if (String.IsNullOrWhiteSpace(input))
            {
                error = "Name cannot be empty.";
                return false;
            }
            string candidate = WhitespaceRegex.Replace(input.Trim(), "-");
            if (BareDatePrefixRegex.IsMatch(candidate))
            {
                error = "Name cannot be a bare date prefix.";
                return false;
            }
            if (candidate == "." || candidate == "..")
            {
                error = "Name cannot be '.' or '..'.";
                return false;
            }
            if (candidate.EndsWith(".", StringComparison.Ordinal))
            {
                error = "Name cannot end with '.'.";
                return false;
            }
            if (candidate.IndexOfAny(InvalidFileNameChars) >= 0)
            {
                error = "Name contains invalid Windows filename characters.";
                return false;
            }
            if (IsReservedMetadataName(candidate))
            {
                error = "Name '.tri' / '.tri.*' is reserved for tri metadata.";
                return false;
            }

            string resolved;
            if (DatePrefixWithSlug.IsMatch(candidate))
            {
                resolved = candidate;
            }
            else if (!String.IsNullOrEmpty(oldName) && DatePrefixWithSlug.IsMatch(oldName))
            {
                resolved = oldName.Substring(0, 11) + candidate;
            }
            else
            {
                resolved = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + "-" + candidate;
            }

            string slug = DatePrefix.Replace(resolved, "");
            if (slug.Length == 0)
            {
                error = "Name cannot be a bare date prefix.";
                return false;
            }
            if (slug.Length > 120)
            {
                error = "Name is too long (max 120 characters after date prefix).";
                return false;
            }
            if (ReservedDeviceRegex.IsMatch(candidate) || ReservedDeviceRegex.IsMatch(slug) || ReservedDeviceRegex.IsMatch(resolved))
            {
                error = "Name is a reserved Windows device name.";
                return false;
            }
            if (resolved.Equals(oldName, StringComparison.Ordinal))
            {
                error = "New name must differ from current name.";
                return false;
            }
            if (items != null)
            {
                for (int i = 0; i < items.Length; i++)
                {
                    if (items[i] != null && items[i].Name != null &&
                        !items[i].Name.Equals(oldName, StringComparison.OrdinalIgnoreCase) &&
                        items[i].Name.Equals(resolved, StringComparison.OrdinalIgnoreCase))
                    {
                        error = "An experiment with that name already exists.";
                        return false;
                    }
                }
            }
            normalized = resolved;
            return true;
        }

        internal static string ResolveDefaultGraduateRoot(string root)
        {
            if (!String.IsNullOrWhiteSpace(root))
            {
                try
                {
                    string fullRoot = Path.GetFullPath(root);
                    string trimmedRoot = TrimTrailingSeparators(fullRoot);
                    string parent = Path.GetDirectoryName(trimmedRoot);
                    if (!String.IsNullOrWhiteSpace(parent))
                    {
                        return parent;
                    }
                }
                catch (Exception)
                {
                }
            }
            return Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        }

        private static bool IsTildePath(string text)
        {
            if (String.IsNullOrEmpty(text)) return false;
            return text == "~" ||
                text.StartsWith("~/", StringComparison.Ordinal) ||
                text.StartsWith("~\\", StringComparison.Ordinal);
        }

        private static string ExpandTildePath(string text)
        {
            if (!IsTildePath(text)) return text;
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (String.IsNullOrEmpty(home)) return text;
            if (text.Length == 1) return home;
            return Path.Combine(home, text.Substring(2));
        }

        private static bool IsFullyQualifiedPath(string text)
        {
            if (String.IsNullOrEmpty(text)) return false;
            return DriveQualifiedRegex.IsMatch(text) || UncQualifiedRegex.IsMatch(text);
        }

        private static bool CheckNotSameOrInsideSource(string targetFullPath, string sourcePath, out string error)
        {
            error = null;
            if (String.IsNullOrWhiteSpace(sourcePath)) return true;
            string fullSource;
            try
            {
                fullSource = Path.GetFullPath(sourcePath);
            }
            catch (Exception)
            {
                return true;
            }
            string srcNorm = TrimTrailingSeparators(fullSource);
            string dstNorm = TrimTrailingSeparators(targetFullPath);
            if (srcNorm.Equals(dstNorm, StringComparison.OrdinalIgnoreCase))
            {
                error = "Destination cannot be the same as the source project.";
                return false;
            }
            string srcPrefix = srcNorm.EndsWith("\\", StringComparison.Ordinal) ? srcNorm : srcNorm + "\\";
            if (dstNorm.StartsWith(srcPrefix, StringComparison.OrdinalIgnoreCase))
            {
                error = "Destination cannot be inside the source project.";
                return false;
            }
            return true;
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, out string resolvedTarget, out string error)
        {
            return ValidateGraduateTarget(input, graduateRoot, null, out resolvedTarget, out error);
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, string sourcePath, out string resolvedTarget, out string error)
        {
            resolvedTarget = null;
            error = null;
            if (String.IsNullOrWhiteSpace(input))
            {
                error = "Destination cannot be empty.";
                return false;
            }

            string trimmed = input.Trim();
            bool wasTilde = IsTildePath(trimmed);
            string candidate = wasTilde ? ExpandTildePath(trimmed) : trimmed;

            if (IsFullyQualifiedPath(candidate))
            {
                string fullPath;
                if (!ValidateAbsoluteGraduatePath(candidate, out fullPath, out error))
                {
                    return false;
                }
                if (!CheckNotSameOrInsideSource(fullPath, sourcePath, out error))
                {
                    return false;
                }
                if (Directory.Exists(fullPath) || File.Exists(fullPath))
                {
                    error = "Destination already exists.";
                    return false;
                }
                resolvedTarget = TrimTrailingSeparators(fullPath);
                return true;
            }

            if (wasTilde ||
                candidate.StartsWith("\\", StringComparison.Ordinal) ||
                candidate.StartsWith("/", StringComparison.Ordinal) ||
                DriveLetterPrefixRegex.IsMatch(candidate))
            {
                error = "Use a full path (such as D:\\projects\\name) or a project name.";
                return false;
            }

            string name = WhitespaceRegex.Replace(candidate, "-");
            if (name == "." || name == "..")
            {
                error = "Name cannot be '.' or '..'.";
                return false;
            }
            if (name.EndsWith(".", StringComparison.Ordinal))
            {
                error = "Name cannot end with '.'.";
                return false;
            }
            if (name.IndexOfAny(InvalidFileNameChars) >= 0)
            {
                error = "Name contains invalid Windows filename characters.";
                return false;
            }
            if (IsReservedMetadataName(name))
            {
                error = "Name '.tri' / '.tri.*' is reserved for tri metadata.";
                return false;
            }
            if (ReservedDeviceRegex.IsMatch(name))
            {
                error = "Name is a reserved Windows device name.";
                return false;
            }
            if (name.Length > 120)
            {
                error = "Name is too long (max 120 characters).";
                return false;
            }
            if (String.IsNullOrWhiteSpace(graduateRoot))
            {
                error = "Graduate destination root is not set.";
                return false;
            }

            string expandedGradRoot = IsTildePath(graduateRoot.Trim())
                ? ExpandTildePath(graduateRoot.Trim())
                : graduateRoot;

            string destPath;
            try
            {
                destPath = Path.GetFullPath(Path.Combine(expandedGradRoot, name));
            }
            catch (Exception)
            {
                error = "Destination path is invalid.";
                return false;
            }

            if (!CheckNotSameOrInsideSource(destPath, sourcePath, out error))
            {
                return false;
            }

            if (Directory.Exists(destPath) || File.Exists(destPath))
            {
                error = "Destination already exists.";
                return false;
            }

            resolvedTarget = name;
            return true;
        }

        private static bool ValidateAbsoluteGraduatePath(string trimmed, out string fullPath, out string error)
        {
            fullPath = null;
            error = null;
            if (trimmed.IndexOfAny(InvalidPathChars) >= 0)
            {
                error = "Path contains invalid characters.";
                return false;
            }

            string root;
            try
            {
                root = Path.GetPathRoot(trimmed);
                fullPath = Path.GetFullPath(trimmed);
            }
            catch (Exception)
            {
                error = "Path is not a valid Windows path.";
                return false;
            }

            if (String.IsNullOrEmpty(root))
            {
                error = "Path is not a valid Windows path.";
                return false;
            }

            string remainder = trimmed.Length > root.Length ? trimmed.Substring(root.Length) : "";
            if (remainder.StartsWith("\\", StringComparison.Ordinal) || remainder.StartsWith("/", StringComparison.Ordinal))
            {
                remainder = remainder.Substring(1);
            }
            string trimmedRemainder = remainder.TrimEnd('\\', '/');
            if (trimmedRemainder.Length == 0)
            {
                error = "Destination cannot be a drive or share root.";
                return false;
            }

            string[] segments = trimmedRemainder.Split(new char[] { '\\', '/' });
            for (int i = 0; i < segments.Length; i++)
            {
                string seg = segments[i];
                if (seg.Length == 0 || seg == "." || seg == "..")
                {
                    error = "Path contains invalid or relative segments.";
                    return false;
                }
                if (seg.EndsWith(".", StringComparison.Ordinal) || seg.EndsWith(" ", StringComparison.Ordinal))
                {
                    error = "Path segment cannot end with '.' or space.";
                    return false;
                }
                if (seg.IndexOfAny(InvalidFileNameChars) >= 0)
                {
                    error = "Path contains invalid Windows filename characters.";
                    return false;
                }
                if (ReservedDeviceRegex.IsMatch(seg))
                {
                    error = "Path contains a reserved Windows device name.";
                    return false;
                }
            }
            string leaf = segments[segments.Length - 1];
            if (IsReservedMetadataName(leaf))
            {
                error = "Name '.tri' / '.tri.*' is reserved for tri metadata.";
                return false;
            }
            return true;
        }

        private static string CreateName(string query, Item[] items, bool allow)
        {
            if (!allow || String.IsNullOrWhiteSpace(query)) return null;
            string name = WhitespaceRegex.Replace(query.Trim(), "-");
            if (BareDatePrefixRegex.IsMatch(name)) return null;
            string slug = DatePrefix.Replace(name, "");
            if (slug.Length == 0 || slug.Length > 120) return null;
            if (name == "." || name == ".." || name.EndsWith(".", StringComparison.Ordinal) ||
                name.IndexOfAny(InvalidFileNameChars) >= 0 ||
                ReservedDeviceRegex.IsMatch(name) || ReservedDeviceRegex.IsMatch(slug) ||
                IsReservedMetadataName(name)) return null;
            if (!DatePrefixWithSlug.IsMatch(name)) name = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + "-" + name;
            foreach (Item item in items)
            {
                if (item != null && item.Name != null && item.Name.Equals(name, StringComparison.OrdinalIgnoreCase)) return null;
            }
            return name;
        }

        private static string Age(DateTime lastUsed)
        {
            TimeSpan age = DateTime.UtcNow - lastUsed.ToUniversalTime();
            if (age.TotalMinutes < 1) return "now";
            if (age.TotalHours < 1) return ((int)age.TotalMinutes) + "m ago";
            if (age.TotalDays < 1) return ((int)age.TotalHours) + "h ago";
            return ((int)age.TotalDays) + "d ago";
        }

        private static string FormatScore(double score)
        {
            if (score >= 100.0) return score.ToString("0", CultureInfo.InvariantCulture);
            return score.ToString("0.0", CultureInfo.InvariantCulture);
        }

        private static void Render(
            Match[] matches,
            int selected,
            int scrollTop,
            LineBuffer queryBuf,
            string root,
            string createName,
            PickerMode mode,
            string actionTargetName,
            string[] pendingDeleteTargets,
            HashSet<string> markedForDelete,
            LineBuffer renameBuf,
            string renameError,
            LineBuffer graduateBuf,
            string graduateError,
            string effectiveGraduateRoot,
            string statusMessage)
        {
            int width = Math.Max(1, Console.WindowWidth - 2);
            int height = Math.Max(1, Console.WindowHeight);
            int rows = VisibleRowCount(height);
            int totalRows = matches.Length + (createName == null ? 0 : 1);
            int start = AdjustScroll(scrollTop, selected, Math.Max(1, rows), totalRows);

            bool showBlankTop = height >= 8;
            bool showBlankAfterQuery = height >= 7;
            bool showRoot = height >= 6;
            bool showTitle = height >= 5;
            bool hasInputError = (mode == PickerMode.Rename && !String.IsNullOrEmpty(renameError)) ||
                (mode == PickerMode.Graduate && !String.IsNullOrEmpty(graduateError));
            bool showFooterLine2 = height >= 4 || (height == 3 && hasInputError);
            bool showQuery = height >= 4 || (height == 3 && !hasInputError);

            List<string> lines = new List<string>(height);
            if (showTitle) lines.Add(Esc + "1;36m" + Clip("  tri  /  WINDOWS", width) + Esc + "0m");
            if (showRoot) lines.Add(Esc + "90m" + Clip("  " + root, width) + Esc + "0m");
            if (showBlankTop) lines.Add("");

            if (showQuery)
            {
                string queryPrefix = width >= 6 ? "  > " : (width >= 3 ? "> " : "");
                int promptBudget = Math.Max(0, width - queryPrefix.Length);
                if (mode == PickerMode.Browse)
                {
                    string queryDisplay = RenderInputWithCursor(queryBuf, promptBudget, true);
                    lines.Add(queryPrefix + queryDisplay);
                }
                else
                {
                    string queryDisplay = RenderInputWithCursor(queryBuf, promptBudget, false);
                    lines.Add(Esc + "90m" + queryPrefix + queryDisplay + Esc + "0m");
                }
            }
            if (showBlankAfterQuery) lines.Add("");

            bool hasQuery = queryBuf != null && queryBuf.Text.Length > 0;
            for (int row = 0; row < rows; row++)
            {
                int index = start + row;
                if (index >= totalRows)
                {
                    lines.Add("");
                    continue;
                }

                bool chosen = index == selected;
                string rowPrefix = width >= 6 ? (chosen ? "  > " : "    ")
                    : (width >= 3 ? (chosen ? "> " : "  ") : "");
                int prefixWidth = rowPrefix.Length;

                if (index < matches.Length)
                {
                    Match m = matches[index];
                    bool isMarked = markedForDelete != null && markedForDelete.Contains(m.Item.Name);
                    string markText = "";
                    if (isMarked)
                    {
                        if (width - prefixWidth >= 6) markText = "[x] ";
                        else if (width - prefixWidth >= 4) markText = "[x]";
                    }
                    int markWidth = markText.Length;
                    string styledMark = "";
                    if (markWidth > 0)
                    {
                        styledMark = chosen
                            ? (Esc + "0;7;1;31m" + markText + Esc + "0;7m")
                            : (Esc + "1;31m" + markText + Esc + "0m");
                    }

                    string age = Age(m.Item.LastUsed);
                    string meta = age;
                    if (hasQuery)
                    {
                        string withScore = FormatScore(m.Score) + "  " + age;
                        if (width - prefixWidth - markWidth - withScore.Length - 2 >= 16) meta = withScore;
                    }
                    if (width < prefixWidth + markWidth + meta.Length + 4) meta = "";

                    int nameWidth = meta.Length > 0
                        ? Math.Max(1, width - prefixWidth - markWidth - meta.Length - 2)
                        : Math.Max(0, width - prefixWidth - markWidth);
                    int renderedNameWidth;
                    string styledName = RenderStyledName(m.Item.Name, m.MatchedIndices, nameWidth, chosen, out renderedNameWidth);

                    if (meta.Length > 0)
                    {
                        int gap = Math.Max(2, width - prefixWidth - markWidth - renderedNameWidth - meta.Length);
                        if (chosen)
                        {
                            lines.Add(Esc + "7m" + rowPrefix + styledMark + styledName + Esc + "0;7m" + new String(' ', gap) + meta + Esc + "0m");
                        }
                        else
                        {
                            lines.Add(rowPrefix + styledMark + styledName + Esc + "0m" + new String(' ', gap) + Esc + "90m" + meta + Esc + "0m");
                        }
                    }
                    else
                    {
                        if (chosen)
                        {
                            int pad = Math.Max(0, width - prefixWidth - markWidth - renderedNameWidth);
                            lines.Add(Esc + "7m" + rowPrefix + styledMark + styledName + Esc + "0;7m" + new String(' ', pad) + Esc + "0m");
                        }
                        else
                        {
                            lines.Add(rowPrefix + styledMark + styledName + Esc + "0m");
                        }
                    }
                }
                else
                {
                    string createText = Clip(rowPrefix + "+ Create " + createName, width);
                    if (chosen)
                    {
                        int pad = Math.Max(0, width - DisplayWidth(createText));
                        lines.Add(Esc + "7m" + createText + new String(' ', pad) + Esc + "0m");
                    }
                    else
                    {
                        lines.Add(Esc + "32m" + createText + Esc + "0m");
                    }
                }
            }

            if (mode == PickerMode.ConfirmDelete)
            {
                string prompt = FormatConfirmDeletePrompt(pendingDeleteTargets, actionTargetName, width);
                lines.Add(Esc + "1;33m" + prompt + Esc + "0m");
                if (showFooterLine2)
                {
                    lines.Add(Esc + "90m" + Clip("  y confirm delete   any other key cancel", width) + Esc + "0m");
                }
            }
            else if (mode == PickerMode.Rename)
            {
                string prefix = width >= 14 ? "  Rename: " : (width >= 6 ? "Ren: " : "");
                int renameBudget = Math.Max(0, width - prefix.Length);
                string renderedInput = RenderInputWithCursor(renameBuf, renameBudget, true);
                lines.Add(Esc + "1;36m" + prefix + Esc + "0m" + renderedInput);
                if (showFooterLine2)
                {
                    if (!String.IsNullOrEmpty(renameError))
                    {
                        lines.Add(Esc + "1;31m" + Clip("  " + renameError, width) + Esc + "0m");
                    }
                    else
                    {
                        lines.Add(Esc + "90m" + Clip("  Enter confirm  Left/Right move  C-u clear  C-w del word  Esc cancel", width) + Esc + "0m");
                    }
                }
            }
            else if (mode == PickerMode.Graduate)
            {
                string gradInputText = graduateBuf != null ? graduateBuf.Text : "";
                string prefix = FormatGraduatePrefix(gradInputText, effectiveGraduateRoot, width);
                int gradBudget = Math.Max(0, width - DisplayWidth(prefix));
                string renderedGrad = RenderInputWithCursor(graduateBuf, gradBudget, true);
                lines.Add(Esc + "1;36m" + prefix + Esc + "0m" + renderedGrad);
                if (showFooterLine2)
                {
                    if (!String.IsNullOrEmpty(graduateError))
                    {
                        lines.Add(Esc + "1;31m" + Clip("  " + graduateError, width) + Esc + "0m");
                    }
                    else
                    {
                        lines.Add(Esc + "90m" + Clip("  Enter confirm  Left/Right move  C-u clear  C-w del word  Esc cancel", width) + Esc + "0m");
                    }
                }
            }
            else
            {
                int markedCount = markedForDelete != null ? markedForDelete.Count : 0;
                if (markedCount > 0)
                {
                    string markStatus = "  " + markedCount + " marked for delete  |  Enter confirm delete  Ctrl-D toggle  Esc clear";
                    lines.Add(Esc + "1;33m" + Clip(markStatus, width) + Esc + "0m");
                }
                else if (!String.IsNullOrEmpty(statusMessage))
                {
                    lines.Add(Esc + "1;33m" + Clip("  " + statusMessage, width) + Esc + "0m");
                }
                else
                {
                    string matchLabel = matches.Length + (matches.Length == 1 ? " match" : " matches");
                    string status;
                    if (rows > 0 && totalRows > rows)
                    {
                        int visStart = start + 1;
                        int visEnd = Math.Min(totalRows, start + rows);
                        int curPage = (selected / rows) + 1;
                        int totalPages = (totalRows + rows - 1) / rows;
                        status = "  " + matchLabel + "   |   " + visStart + "-" + visEnd + " of " + totalRows + " (page " + curPage + "/" + totalPages + ")";
                    }
                    else
                    {
                        status = "  " + matchLabel + "   |   type to filter";
                    }
                    lines.Add(Esc + "90m" + Clip(status, width) + Esc + "0m");
                }
                if (showFooterLine2)
                {
                    string hint = markedCount > 0
                        ? "  Enter confirm delete  C-d toggle mark  Esc clear marks  C-c cancel"
                        : "  Up/Down/C-j/C-k select  Enter open  C-r rename  C-g graduate  C-d mark-del  Esc cancel";
                    lines.Add(Esc + "90m" + Clip(hint, width) + Esc + "0m");
                }
            }

            StringBuilder screen = new StringBuilder(Esc + "H");
            int lineCount = Math.Min(lines.Count, height);
            for (int i = 0; i < lineCount; i++)
            {
                if (i > 0) screen.Append("\r\n");
                screen.Append(Esc + "0m" + Esc + "2K").Append(lines[i]);
            }
            screen.Append(Esc + "0m" + Esc + "J");
            Console.Write(screen.ToString());
        }

        internal static string FormatConfirmDeletePrompt(string[] pendingDeleteTargets, string actionTargetName, int width)
        {
            string prompt;
            if (pendingDeleteTargets != null && pendingDeleteTargets.Length > 1)
            {
                int n = pendingDeleteTargets.Length;
                string first = Clip(pendingDeleteTargets[0] ?? "", 22);
                string second = Clip(pendingDeleteTargets[1] ?? "", 22);
                string preview = n == 2
                    ? "(" + first + ", " + second + ")"
                    : "(" + first + ", " + second + ", +" + (n - 2) + ")";
                prompt = "  Delete " + n + " marked projects " + preview + "? Press 'y' to confirm, any other key to cancel";
            }
            else
            {
                string target = (pendingDeleteTargets != null && pendingDeleteTargets.Length == 1)
                    ? pendingDeleteTargets[0]
                    : (actionTargetName ?? "");
                prompt = "  Delete '" + target + "'? Press 'y' to confirm, any other key to cancel";
            }
            return Clip(prompt, width);
        }

        internal static string FormatGraduatePrefix(string gradInputText, string effectiveGraduateRoot, int width)
        {
            string trimmed = gradInputText == null ? "" : gradInputText.Trim();
            bool isAbsoluteOrTildeInput = trimmed.Length > 0 &&
                (IsTildePath(trimmed) ||
                 IsFullyQualifiedPath(trimmed) ||
                 trimmed.StartsWith("\\", StringComparison.Ordinal) ||
                 trimmed.StartsWith("/", StringComparison.Ordinal) ||
                 DriveLetterPrefixRegex.IsMatch(trimmed));

            if (isAbsoluteOrTildeInput)
            {
                return width >= 18 ? "  Graduate to: " : (width >= 7 ? "Grad: " : "");
            }

            string rootDisplay = TrimTrailingSeparators(SanitizeControlCharsPreserveLength(effectiveGraduateRoot ?? ""));
            bool endsWithSep = rootDisplay.EndsWith("\\", StringComparison.Ordinal) ||
                rootDisplay.EndsWith("/", StringComparison.Ordinal);
            string sep = (rootDisplay.Length == 0 || endsWithSep) ? "" : "\\";
            string fullPrefix = "  Graduate to " + rootDisplay + sep;
            int minInputBudget = Math.Min(24, Math.Max(6, width / 2));
            int prefixBudget = Math.Max(0, width - minInputBudget);
            if (DisplayWidth(fullPrefix) <= prefixBudget)
            {
                return fullPrefix;
            }
            if (prefixBudget >= 14)
            {
                string lead = "  Grad -> ";
                int rootBudget = prefixBudget - lead.Length - (sep.Length > 0 ? 1 : 0);
                string clippedRoot = ClipTail(rootDisplay, rootBudget);
                bool clippedEndsWithSep = clippedRoot.EndsWith("\\", StringComparison.Ordinal) ||
                    clippedRoot.EndsWith("/", StringComparison.Ordinal);
                return lead + clippedRoot + ((clippedRoot.Length == 0 || clippedEndsWithSep) ? "" : "\\");
            }
            if (width >= 7)
            {
                return "Grad: ";
            }
            return "";
        }

        internal static string RenderInputWithCursor(LineBuffer buf, int maxWidth, bool active)
        {
            if (maxWidth <= 0) return "";
            string raw = (buf != null && buf.Text != null) ? buf.Text : "";
            string safe = SanitizeControlCharsPreserveLength(raw);

            if (!active)
            {
                return ClipTail(safe, maxWidth);
            }

            int[] offsets = safe.Length == 0 ? EmptyIndices : StringInfo.ParseCombiningCharacters(safe);
            int elemCount = offsets.Length;
            int cursor = buf != null ? Math.Max(0, Math.Min(buf.Cursor, elemCount)) : elemCount;
            bool hasTrailingCursor = cursor == elemCount;
            int totalCells = hasTrailingCursor ? elemCount + 1 : elemCount;

            int[] cellWidths = new int[totalCells];
            int totalW = 0;
            for (int i = 0; i < elemCount; i++)
            {
                int s = offsets[i];
                int e = (i + 1 < elemCount) ? offsets[i + 1] : safe.Length;
                int w = DisplayWidthSlice(safe, s, e);
                cellWidths[i] = w;
                totalW += w;
            }
            if (hasTrailingCursor)
            {
                cellWidths[elemCount] = 1;
                totalW += 1;
            }

            if (cellWidths[cursor] > maxWidth)
            {
                return Esc + "7m" + " " + Esc + "0m";
            }

            if (maxWidth == 1)
            {
                if (!hasTrailingCursor && cellWidths[cursor] <= 1)
                {
                    int s = offsets[cursor];
                    int e = (cursor + 1 < elemCount) ? offsets[cursor + 1] : safe.Length;
                    return Esc + "7m" + safe.Substring(s, e - s) + Esc + "0m";
                }
                return Esc + "7m" + " " + Esc + "0m";
            }

            int winStart = 0;
            int winEnd = totalCells - 1;
            int used = totalW;

            if (totalW > maxWidth)
            {
                winStart = cursor;
                winEnd = cursor;
                used = cellWidths[cursor];
                int rightLookahead = Math.Max(2, maxWidth / 4);
                int usedRight = 0;

                while (winEnd + 1 < totalCells)
                {
                    int nextW = cellWidths[winEnd + 1];
                    int indCost = (winStart > 0 ? 1 : 0) + (winEnd + 1 < totalCells - 1 ? 1 : 0);
                    if (used + nextW + indCost <= maxWidth && usedRight + nextW <= rightLookahead)
                    {
                        winEnd++;
                        used += nextW;
                        usedRight += nextW;
                    }
                    else
                    {
                        break;
                    }
                }

                while (winStart > 0)
                {
                    int prevW = cellWidths[winStart - 1];
                    int indCost = (winStart - 1 > 0 ? 1 : 0) + (winEnd < totalCells - 1 ? 1 : 0);
                    if (used + prevW + indCost <= maxWidth)
                    {
                        winStart--;
                        used += prevW;
                    }
                    else
                    {
                        break;
                    }
                }

                while (winEnd + 1 < totalCells)
                {
                    int nextW = cellWidths[winEnd + 1];
                    int indCost = (winStart > 0 ? 1 : 0) + (winEnd + 1 < totalCells - 1 ? 1 : 0);
                    if (used + nextW + indCost <= maxWidth)
                    {
                        winEnd++;
                        used += nextW;
                    }
                    else
                    {
                        break;
                    }
                }
            }

            StringBuilder sb = new StringBuilder(maxWidth + 32);
            int remaining = Math.Max(0, maxWidth - used);
            if (winStart > 0 && remaining > 0)
            {
                sb.Append(Esc + "90m~" + Esc + "0m");
                remaining--;
            }

            for (int c = winStart; c <= winEnd; c++)
            {
                if (c == cursor)
                {
                    sb.Append(Esc + "7m");
                    if (c < elemCount)
                    {
                        int s = offsets[c];
                        int e = (c + 1 < elemCount) ? offsets[c + 1] : safe.Length;
                        sb.Append(safe, s, e - s);
                    }
                    else
                    {
                        sb.Append(' ');
                    }
                    sb.Append(Esc + "0m");
                }
                else
                {
                    int s = offsets[c];
                    int e = (c + 1 < elemCount) ? offsets[c + 1] : safe.Length;
                    sb.Append(safe, s, e - s);
                }
            }

            if (winEnd < totalCells - 1 && remaining > 0)
            {
                sb.Append(Esc + "90m~" + Esc + "0m");
            }

            return sb.ToString();
        }

        private static string SanitizeControlCharsPreserveLength(string text)
        {
            if (String.IsNullOrEmpty(text)) return "";
            char[] chars = null;
            for (int i = 0; i < text.Length; i++)
            {
                char c = text[i];
                if (c < 32 || (c >= 127 && c < 160))
                {
                    if (chars == null) chars = text.ToCharArray();
                    chars[i] = ' ';
                }
            }
            return chars == null ? text : new string(chars);
        }

        private static string RenderStyledName(string name, int[] matchedIndices, int maxWidth, bool chosen, out int renderedWidth)
        {
            renderedWidth = 0;
            if (String.IsNullOrEmpty(name) || maxWidth <= 0) return "";

            string safe = SanitizeControlCharsPreserveLength(name);
            int fullWidth = DisplayWidth(safe);
            bool clipped = fullWidth > maxWidth;
            int budget = clipped ? Math.Max(0, maxWidth - 1) : maxWidth;
            int dateLen = HasDatePrefix(safe) ? 11 : 0;

            StringBuilder sb = new StringBuilder(safe.Length + 32);
            int mPtr = 0;
            int mLen = matchedIndices == null ? 0 : matchedIndices.Length;
            int currentStyle = -1; // 0 = normal, 1 = dim date, 2 = matched
            int used = 0;

            for (int i = 0; i < safe.Length; i++)
            {
                bool isSurrogate = Char.IsHighSurrogate(safe[i]) && i + 1 < safe.Length && Char.IsLowSurrogate(safe[i + 1]);
                int rw = RuneWidth(safe, i);
                if (used + rw > budget) break;

                int style;
                if (rw == 0 && currentStyle >= 0)
                {
                    // Carry forward base character's style for trailing combining marks / zero-width format chars
                    // so SGR escapes are never emitted mid-grapheme.
                    style = currentStyle;
                }
                else
                {
                    while (mPtr < mLen && matchedIndices[mPtr] < i) mPtr++;
                    bool isMatched = mPtr < mLen && (matchedIndices[mPtr] == i || (isSurrogate && matchedIndices[mPtr] == i + 1));
                    style = isMatched ? 2 : (i < dateLen ? 1 : 0);
                }

                if (style != currentStyle)
                {
                    AppendStyle(sb, style, chosen);
                    currentStyle = style;
                }

                sb.Append(safe[i]);
                if (isSurrogate) sb.Append(safe[++i]);
                used += rw;
            }

            if (clipped && maxWidth >= 1)
            {
                if (currentStyle != 0)
                {
                    AppendStyle(sb, 0, chosen);
                    currentStyle = 0;
                }
                sb.Append('~');
                used += 1;
            }

            if (currentStyle != 0 && currentStyle != -1)
            {
                AppendStyle(sb, 0, chosen);
            }

            renderedWidth = used;
            return sb.ToString();
        }

        private static void AppendStyle(StringBuilder sb, int style, bool chosen)
        {
            if (chosen)
            {
                if (style == 2) sb.Append(Esc + "0;7;1;4m");
                else if (style == 1) sb.Append(Esc + "0;7;2m");
                else sb.Append(Esc + "0;7m");
            }
            else
            {
                if (style == 2) sb.Append(Esc + "0;1;33m");
                else if (style == 1) sb.Append(Esc + "0;90m");
                else sb.Append(Esc + "0m");
            }
        }

        private static int RuneWidth(string text, int index)
        {
            UnicodeCategory category = CharUnicodeInfo.GetUnicodeCategory(text, index);
            if (category == UnicodeCategory.NonSpacingMark || category == UnicodeCategory.EnclosingMark || category == UnicodeCategory.Format) return 0;
            int ch = Char.IsHighSurrogate(text[index]) && index + 1 < text.Length && Char.IsLowSurrogate(text[index + 1]) ? Char.ConvertToUtf32(text, index) : text[index];
            if (ch < 32 || (ch >= 127 && ch < 160)) return 0;
            return ch >= 0x1100 && (ch <= 0x115f || ch == 0x2329 || ch == 0x232a ||
                (ch >= 0x2e80 && ch <= 0xa4cf && ch != 0x303f) || (ch >= 0xac00 && ch <= 0xd7a3) ||
                (ch >= 0xf900 && ch <= 0xfaff) || (ch >= 0xfe10 && ch <= 0xfe19) ||
                (ch >= 0xfe30 && ch <= 0xfe6f) || (ch >= 0xff00 && ch <= 0xff60) ||
                (ch >= 0xffe0 && ch <= 0xffe6) || (ch >= 0x1f300 && ch <= 0x1faff) || ch >= 0x20000) ? 2 : 1;
        }

        private static int DisplayWidthSlice(string text, int start, int end)
        {
            int width = 0;
            for (int i = start; i < end; i++)
            {
                width += RuneWidth(text, i);
                if (Char.IsHighSurrogate(text[i]) && i + 1 < end && Char.IsLowSurrogate(text[i + 1])) i++;
            }
            return width;
        }

        public static int DisplayWidth(string text)
        {
            if (String.IsNullOrEmpty(text)) return 0;
            return DisplayWidthSlice(text, 0, text.Length);
        }

        private static string Clip(string text, int width)
        {
            if (String.IsNullOrEmpty(text) || width <= 0) return "";
            text = ControlCharsRegex.Replace(text, " ");
            if (DisplayWidth(text) <= width) return text;
            if (width == 1) return "~";
            StringBuilder result = new StringBuilder();
            int used = 0;
            for (int i = 0; i < text.Length; i++)
            {
                int size = RuneWidth(text, i);
                if (used + size > width - 1) break;
                result.Append(text[i]);
                used += size;
                if (Char.IsHighSurrogate(text[i]) && i + 1 < text.Length && Char.IsLowSurrogate(text[i + 1])) result.Append(text[++i]);
            }
            return result.Append("~").ToString();
        }

        private static string ClipTail(string text, int width)
        {
            if (String.IsNullOrEmpty(text) || width <= 0) return "";
            text = ControlCharsRegex.Replace(text, " ");
            if (DisplayWidth(text) <= width) return text;
            if (width == 1) return "~";

            // Collect rune start positions and widths, then take suffix fitting in width - 1
            List<int> starts = new List<int>(text.Length);
            List<int> widths = new List<int>(text.Length);
            for (int i = 0; i < text.Length; i++)
            {
                starts.Add(i);
                widths.Add(RuneWidth(text, i));
                if (Char.IsHighSurrogate(text[i]) && i + 1 < text.Length && Char.IsLowSurrogate(text[i + 1])) i++;
            }

            int budget = width - 1;
            int used = 0;
            int firstIdx = starts.Count;
            for (int r = starts.Count - 1; r >= 0; r--)
            {
                int rw = widths[r];
                if (used + rw > budget) break;
                used += rw;
                firstIdx = r;
            }
            while (firstIdx < starts.Count && widths[firstIdx] == 0)
            {
                firstIdx++;
            }
            if (firstIdx >= starts.Count) return "~";
            return "~" + text.Substring(starts[firstIdx]);
        }
    }
}
