using System;
using System.Globalization;

namespace TriV2
{
    public enum PickerMode
    {
        Browse,
        ConfirmDelete,
        Rename,
        Graduate
    }

    public sealed class Item
    {
        public string Name;
        public string Path;
        public DateTime LastUsed;
        public bool IsWorktree;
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
        public int SelectedIndex;
        public int ScrollTop;

        public Selection(string action, string value)
            : this(action, value, null, null, null, 0, 0)
        {
        }

        public Selection(string action, string value, string target, string query)
            : this(action, value, null, target, query, 0, 0)
        {
        }

        public Selection(string action, string value, string[] values, string target, string query)
            : this(action, value, values, target, query, 0, 0)
        {
        }

        public Selection(
            string action,
            string value,
            string[] values,
            string target,
            string query,
            int selectedIndex,
            int scrollTop)
        {
            Action = action;
            Value = value;
            Values = values;
            Target = target;
            Query = query;
            SelectedIndex = selectedIndex;
            ScrollTop = scrollTop;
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

        internal static string SanitizeControlChars(string value)
        {
            if (String.IsNullOrEmpty(value)) return "";
            char[] chars = null;
            for (int i = 0; i < value.Length; i++)
            {
                char c = value[i];
                if (c < 32 || (c >= 127 && c < 160))
                {
                    if (chars == null) chars = value.ToCharArray();
                    chars[i] = ' ';
                }
            }
            return chars == null ? value : new string(chars);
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

        public void MoveWordLeft()
        {
            if (_cursor <= 0 || _offsets.Length == 0) return;
            int idx = _cursor;
            while (idx > 0 && IsWordSeparatorElement(idx - 1)) idx--;
            while (idx > 0 && !IsWordSeparatorElement(idx - 1)) idx--;
            _cursor = idx;
        }

        public void MoveWordRight()
        {
            if (_cursor >= _offsets.Length) return;
            int idx = _cursor;
            while (idx < _offsets.Length && !IsWordSeparatorElement(idx)) idx++;
            while (idx < _offsets.Length && IsWordSeparatorElement(idx)) idx++;
            _cursor = idx;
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
            while (idx > 0 && IsWordSeparatorElement(idx - 1)) idx--;
            while (idx > 0 && !IsWordSeparatorElement(idx - 1)) idx--;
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

        private static bool IsWordSeparatorChar(char c)
        {
            return Char.IsWhiteSpace(c) || c == '-' || c == '_' || c == '\\' || c == '/';
        }

        private bool IsWordSeparatorElement(int elementIndex)
        {
            int start = _offsets[elementIndex];
            int end = (elementIndex + 1 < _offsets.Length) ? _offsets[elementIndex + 1] : _text.Length;
            for (int i = start; i < end; i++)
            {
                if (!IsWordSeparatorChar(_text[i])) return false;
            }
            return true;
        }
    }
}
