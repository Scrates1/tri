using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace TriV2
{
    public static class AnsiRenderer
    {
        private const string Esc = "\x1b[";
        private static readonly int[] EmptyIndices = new int[0];

        public static string RenderFrame(
            int windowWidth,
            int windowHeight,
            Match[] matches,
            int selected,
            int scrollTop,
            LineBuffer queryBuf,
            string root,
            string createName,
            bool allowCreate,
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
            Match[] safeMatches = matches ?? new Match[0];
            int width = Math.Max(1, windowWidth - 2);
            int height = Math.Max(1, windowHeight);
            int rows = VisibleRowCount(height);
            bool hasCreate = !String.IsNullOrEmpty(createName);
            int totalRows = safeMatches.Length + (hasCreate ? 1 : 0);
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
            if (showTitle)
            {
                string title = allowCreate
                    ? "  tri  /  WINDOWS"
                    : (width >= 23 ? "  tri  /  WINDOWS  [cd]" : "  tri  [cd]");
                lines.Add(Esc + "1;36m" + Clip(title, width) + Esc + "0m");
            }
            if (showRoot) lines.Add(Esc + "90m" + Clip("  " + (root ?? ""), width) + Esc + "0m");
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
            if (totalRows == 0 && rows > 0)
            {
                string emptyText;
                if (hasQuery)
                {
                    emptyText = "    No matching projects -- Ctrl-U to clear, or Esc to exit";
                    if (allowCreate && String.IsNullOrEmpty(createName))
                    {
                        string ignored;
                        string createErr;
                        bool valid = ProjectValidator.ResolveDatedName(queryBuf.Text, out ignored, out createErr);
                        if (!valid && !String.IsNullOrEmpty(createErr))
                        {
                            emptyText = "    Cannot create: " + createErr + " (Ctrl-U to clear)";
                        }
                    }
                }
                else
                {
                    emptyText = allowCreate
                        ? "    No experiments yet -- type a name to create YYYY-MM-DD-<name>"
                        : "    No experiments yet -- use tri new <name> to create one";
                }
                lines.Add(Esc + "90m" + Clip(emptyText, width) + Esc + "0m");
                for (int row = 1; row < rows; row++)
                {
                    lines.Add("");
                }
            }
            else
            {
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

                    if (index < safeMatches.Length)
                    {
                        Match m = safeMatches[index];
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

                        int wtExtra = meta.Length > 0 ? 6 : 4;
                        bool showWorktree = m.Item.IsWorktree &&
                            (width - prefixWidth - markWidth - meta.Length - wtExtra - 2 >= 8);
                        int rightWidth = meta.Length + (showWorktree ? wtExtra : 0);

                        int nameWidth = rightWidth > 0
                            ? Math.Max(1, width - prefixWidth - markWidth - rightWidth - 2)
                            : Math.Max(0, width - prefixWidth - markWidth);
                        int renderedNameWidth;
                        string styledName = RenderStyledName(m.Item.Name, m.MatchedIndices, nameWidth, chosen, out renderedNameWidth);

                        if (rightWidth > 0)
                        {
                            int gap = Math.Max(2, width - prefixWidth - markWidth - renderedNameWidth - rightWidth);
                            if (chosen)
                            {
                                string rightStyled;
                                if (showWorktree && meta.Length > 0)
                                {
                                    rightStyled = Esc + "0;7;90m[wt]" + Esc + "0;7m  " + meta;
                                }
                                else if (showWorktree)
                                {
                                    rightStyled = Esc + "0;7;90m[wt]" + Esc + "0;7m";
                                }
                                else
                                {
                                    rightStyled = meta;
                                }
                                lines.Add(Esc + "7m" + rowPrefix + styledMark + styledName + Esc + "0;7m" + new String(' ', gap) + rightStyled + Esc + "0m");
                            }
                            else
                            {
                                string rightStyled;
                                if (showWorktree && meta.Length > 0)
                                {
                                    rightStyled = Esc + "36m[wt]" + Esc + "0m  " + Esc + "90m" + meta + Esc + "0m";
                                }
                                else if (showWorktree)
                                {
                                    rightStyled = Esc + "36m[wt]" + Esc + "0m";
                                }
                                else
                                {
                                    rightStyled = Esc + "90m" + meta + Esc + "0m";
                                }
                                lines.Add(rowPrefix + styledMark + styledName + Esc + "0m" + new String(' ', gap) + rightStyled);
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
            }

            if (mode == PickerMode.ConfirmDelete)
            {
                string prompt = FormatConfirmDeletePrompt(pendingDeleteTargets, actionTargetName, width, showFooterLine2);
                lines.Add(Esc + "1;33m" + prompt + Esc + "0m");
                if (showFooterLine2)
                {
                    lines.Add(Esc + "90m" + Clip("  y confirm delete   any other key cancel", width) + Esc + "0m");
                }
            }
            else if (mode == PickerMode.Rename)
            {
                string prefix = width >= 14 ? "  Rename: " : (width >= 6 ? "Ren: " : "");
                int avail = Math.Max(0, width - prefix.Length);
                string rawRename = renameBuf != null ? renameBuf.Text : "";
                string previewName = ProjectValidator.PreviewRenameTarget(rawRename, actionTargetName);
                string renameLine;
                if (avail >= 20 && !String.IsNullOrEmpty(previewName))
                {
                    const string arrow = "  ->  ";
                    int previewFullWidth = DisplayWidth(previewName);
                    int inputNeeded = DisplayWidth(LineBuffer.SanitizeControlChars(rawRename)) + 1;
                    int inputBudget;
                    string previewDisplay;
                    if (inputNeeded + arrow.Length + previewFullWidth <= avail)
                    {
                        inputBudget = avail - arrow.Length - previewFullWidth;
                        previewDisplay = previewName;
                    }
                    else
                    {
                        int splitBudget = avail - arrow.Length;
                        inputBudget = Math.Max(8, splitBudget / 2);
                        int previewBudget = Math.Max(4, splitBudget - inputBudget);
                        previewDisplay = Clip(previewName, previewBudget);
                    }
                    string renderedInput = RenderInputWithCursor(renameBuf, inputBudget, true);
                    renameLine = Esc + "1;36m" + prefix + Esc + "0m" + renderedInput + Esc + "36m" + arrow + previewDisplay + Esc + "0m";
                }
                else
                {
                    string renderedInput = RenderInputWithCursor(renameBuf, avail, true);
                    renameLine = Esc + "1;36m" + prefix + Esc + "0m" + renderedInput;
                }
                lines.Add(renameLine);
                if (showFooterLine2)
                {
                    if (!String.IsNullOrEmpty(renameError))
                    {
                        lines.Add(Esc + "1;31m" + Clip("  " + renameError, width) + Esc + "0m");
                    }
                    else
                    {
                        lines.Add(Esc + "90m" + Clip("  Enter confirm  Left/Right move  Ctrl-U clear  Ctrl-W del word  Esc cancel", width) + Esc + "0m");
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
                        lines.Add(Esc + "90m" + Clip("  Enter confirm  Left/Right move  Ctrl-U clear  Ctrl-W del word  Esc cancel", width) + Esc + "0m");
                    }
                }
            }
            else
            {
                int markedCount = markedForDelete != null ? markedForDelete.Count : 0;
                if (!String.IsNullOrEmpty(statusMessage))
                {
                    lines.Add(FormatStatusLine(statusMessage, width));
                }
                else if (markedCount > 0)
                {
                    bool hasHidden = HasHiddenMarks(safeMatches, markedForDelete);
                    string markStatus = hasHidden
                        ? "  " + markedCount + " marked for delete (includes hidden marks)  |  Enter confirm  Ctrl-D toggle  Esc clear"
                        : "  " + markedCount + " marked for delete  |  Enter confirm delete  Ctrl-D toggle  Esc clear";
                    lines.Add(Esc + "1;33m" + Clip(markStatus, width) + Esc + "0m");
                }
                else
                {
                    string matchLabel = safeMatches.Length + (safeMatches.Length == 1 ? " match" : " matches");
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
                    string hint;
                    if (markedCount > 0)
                    {
                        hint = "  Enter confirm delete  Ctrl-D toggle mark  Esc clear marks  Ctrl-C cancel";
                    }
                    else
                    {
                        hint = width >= 96
                            ? "  Up/Down/Ctrl-J/K select  Enter open  Ctrl-R rename  Ctrl-G graduate  Ctrl-D mark-del  Esc cancel"
                            : "  Up/Dn select  Enter open  ^R rename  ^G grad  ^D del  Esc quit";
                    }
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
            return screen.ToString();
        }

        internal static int VisibleRowCount(int height)
        {
            if (height >= 9) return height - 8;
            if (height >= 2) return 1;
            return 0;
        }

        internal static int AdjustScroll(int scrollTop, int selected, int rows, int totalCount)
        {
            if (totalCount <= rows) return 0;
            if (selected < scrollTop) scrollTop = selected;
            if (selected >= scrollTop + rows) scrollTop = selected - rows + 1;
            int maxTop = Math.Max(0, totalCount - rows);
            if (scrollTop > maxTop) scrollTop = maxTop;
            if (scrollTop < 0) scrollTop = 0;
            return scrollTop;
        }

        internal static string FormatConfirmDeletePrompt(string[] pendingDeleteTargets, string actionTargetName, int width)
        {
            return FormatConfirmDeletePrompt(pendingDeleteTargets, actionTargetName, width, true);
        }

        internal static string FormatConfirmDeletePrompt(string[] pendingDeleteTargets, string actionTargetName, int width, bool hasFooterLine2)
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
                prompt = "  Delete " + n + " marked projects " + preview + "?";
            }
            else
            {
                string target = (pendingDeleteTargets != null && pendingDeleteTargets.Length == 1)
                    ? pendingDeleteTargets[0]
                    : (actionTargetName ?? "");
                prompt = "  Delete '" + target + "'?";
            }
            if (!hasFooterLine2)
            {
                prompt = prompt + " [y/N]";
            }
            return Clip(prompt, width);
        }

        internal static string FormatGraduatePrefix(string gradInputText, string effectiveGraduateRoot, int width)
        {
            if (ProjectValidator.IsAbsoluteOrTildeInput(gradInputText))
            {
                return width >= 18 ? "  Graduate to: " : (width >= 7 ? "Grad: " : "");
            }

            string rootDisplay = FileSystem.TrimTrailingSeparators(LineBuffer.SanitizeControlChars(effectiveGraduateRoot ?? ""));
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
            string safe = LineBuffer.SanitizeControlChars(raw);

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

        public static int DisplayWidth(string text)
        {
            if (String.IsNullOrEmpty(text)) return 0;
            return DisplayWidthSlice(text, 0, text.Length);
        }

        private static bool HasHiddenMarks(Match[] matches, HashSet<string> markedForDelete)
        {
            if (markedForDelete == null || markedForDelete.Count == 0) return false;
            if (matches == null || matches.Length == 0) return true;
            int visibleMarked = 0;
            for (int i = 0; i < matches.Length; i++)
            {
                if (matches[i] != null && matches[i].Item != null &&
                    matches[i].Item.Name != null &&
                    markedForDelete.Contains(matches[i].Item.Name))
                {
                    visibleMarked++;
                }
            }
            return visibleMarked < markedForDelete.Count;
        }

        private static string FormatStatusLine(string statusMessage, int width)
        {
            string color = "1;33m";
            string body = statusMessage;
            if (statusMessage.StartsWith("OK:", StringComparison.Ordinal))
            {
                color = "1;32m";
                body = statusMessage.Substring(3).TrimStart();
            }
            else if (statusMessage.StartsWith("ERR:", StringComparison.Ordinal))
            {
                color = "1;31m";
                body = statusMessage.Substring(4).TrimStart();
            }
            else if (statusMessage.StartsWith("WARN:", StringComparison.Ordinal))
            {
                color = "1;33m";
                body = statusMessage.Substring(5).TrimStart();
            }
            return Esc + color + Clip("  " + body, width) + Esc + "0m";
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

        private static string RenderStyledName(string name, int[] matchedIndices, int maxWidth, bool chosen, out int renderedWidth)
        {
            renderedWidth = 0;
            if (String.IsNullOrEmpty(name) || maxWidth <= 0) return "";

            string safe = LineBuffer.SanitizeControlChars(name);
            int fullWidth = DisplayWidth(safe);
            bool clipped = fullWidth > maxWidth;
            int budget = clipped ? Math.Max(0, maxWidth - 1) : maxWidth;
            int dateLen = ProjectValidator.HasDatePrefix(safe) ? 11 : 0;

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

        private static string Clip(string text, int width)
        {
            if (String.IsNullOrEmpty(text) || width <= 0) return "";
            text = LineBuffer.SanitizeControlChars(text);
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
            text = LineBuffer.SanitizeControlChars(text);
            if (DisplayWidth(text) <= width) return text;
            if (width == 1) return "~";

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
