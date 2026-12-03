using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;

namespace TriV2
{
    public static class Engine
    {
        private const string Esc = "\x1b[";

        [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr GetStdHandle(int id);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetConsoleMode(IntPtr handle, out uint mode);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetConsoleMode(IntPtr handle, uint mode);

        public static Item[] LoadItems(string root, IDictionary visits)
        {
            return FileSystem.LoadItems(root, visits);
        }

        public static Item[] LoadItems(string root, IDictionary visits, bool detectWorktrees)
        {
            return FileSystem.LoadItems(root, visits, detectWorktrees);
        }

        public static string[] FindStaleVisitKeys(string root, ICollection visitKeys, string keepKey)
        {
            return FileSystem.FindStaleVisitKeys(root, visitKeys, keepKey);
        }

        public static Match[] Rank(Item[] items, string query)
        {
            return FuzzyRanker.Rank(items, query);
        }

        public static Match[] Rank(Item[] items, string query, DateTime utcNow)
        {
            return FuzzyRanker.Rank(items, query, utcNow);
        }

        public static void DeleteDirectorySafe(string targetPath)
        {
            FileSystem.DeleteDirectorySafe(targetPath);
        }

        public static void CopyDirectoryNoReparse(string sourcePath, string destinationPath)
        {
            FileSystem.CopyDirectoryNoReparse(sourcePath, destinationPath);
        }

        public static void MoveDirectorySafe(string sourcePath, string destinationPath)
        {
            FileSystem.MoveDirectorySafe(sourcePath, destinationPath);
        }

        public static int DisplayWidth(string text)
        {
            return AnsiRenderer.DisplayWidth(text);
        }

        public static bool ValidateRenameTarget(string input, string oldName, Item[] items, out string normalized, out string error)
        {
            return ProjectValidator.ValidateRenameTarget(input, oldName, items, out normalized, out error);
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, out string resolvedTarget, out string error)
        {
            return ProjectValidator.ValidateGraduateTarget(input, graduateRoot, out resolvedTarget, out error);
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, string sourcePath, out string resolvedTarget, out string error)
        {
            return ProjectValidator.ValidateGraduateTarget(input, graduateRoot, sourcePath, out resolvedTarget, out error);
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, string sourcePath, string homeDir, out string resolvedTarget, out string error)
        {
            return ProjectValidator.ValidateGraduateTarget(input, graduateRoot, sourcePath, homeDir, out resolvedTarget, out error);
        }

        public static Selection Pick(Item[] items, string query, string root, bool allowCreate)
        {
            return Pick(items, query, root, allowCreate, null, null, 0, 0, null);
        }

        public static Selection Pick(Item[] items, string query, string root, bool allowCreate, string statusMessage)
        {
            return Pick(items, query, root, allowCreate, statusMessage, null, 0, 0, null);
        }

        public static Selection Pick(Item[] items, string query, string root, bool allowCreate, string statusMessage, string graduateRoot)
        {
            return Pick(items, query, root, allowCreate, statusMessage, graduateRoot, 0, 0, null);
        }

        public static Selection Pick(
            Item[] items,
            string query,
            string root,
            bool allowCreate,
            string statusMessage,
            string graduateRoot,
            int initialSelected,
            int initialScrollTop,
            string homeDir)
        {
            return Pick(items, query, root, allowCreate, statusMessage, graduateRoot, initialSelected, initialScrollTop, homeDir, null);
        }

        public static Selection Pick(
            Item[] items,
            string query,
            string root,
            bool allowCreate,
            string statusMessage,
            string graduateRoot,
            int initialSelected,
            int initialScrollTop,
            string homeDir,
            string initialSelectedName)
        {
            if (Console.IsInputRedirected || Console.IsOutputRedirected)
                throw new InvalidOperationException("Interactive selection requires a terminal. Use tri list or tri cd -NonInteractive.");

            IntPtr output = GetStdHandle(-11);
            uint originalMode;
            if (!GetConsoleMode(output, out originalMode) || !SetConsoleMode(output, originalMode | 5))
                throw new InvalidOperationException("This terminal cannot display the picker. Use Windows Terminal, tri list or tri cd -NonInteractive.");

            bool hasOriginalControlC = false;
            bool originalControlC = false;
            bool enteredScreen = false;

            try
            {
                originalControlC = Console.TreatControlCAsInput;
                hasOriginalControlC = true;

                Item[] safeItems = items ?? new Item[0];
                LineBuffer queryBuf = new LineBuffer(query ?? "");
                LineBuffer renameBuf = new LineBuffer();
                LineBuffer graduateBuf = new LineBuffer();
                string effectiveGraduateRoot = !String.IsNullOrWhiteSpace(graduateRoot)
                    ? graduateRoot
                    : ProjectValidator.ResolveDefaultGraduateRoot(root, homeDir);

                string activeStatus = String.IsNullOrEmpty(statusMessage) ? null : statusMessage;
                int selected = initialSelected > 0 ? initialSelected : 0;
                int scrollTop = initialScrollTop > 0 ? initialScrollTop : 0;
                string pendingInitialName = String.IsNullOrEmpty(initialSelectedName) ? null : initialSelectedName;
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

                int width = 80;
                int height = 24;

                Console.TreatControlCAsInput = true;
                Console.Write(Esc + "?1049h" + Esc + "?25l");
                enteredScreen = true;

                while (true)
                {
                    if (queryDirty)
                    {
                        matches = FuzzyRanker.Rank(safeItems, queryBuf.Text);
                        createName = ProjectValidator.CreateName(queryBuf.Text, safeItems, allowCreate);
                        queryDirty = false;
                    }

                    int count = matches.Length + (String.IsNullOrEmpty(createName) ? 0 : 1);
                    TryGetWindowSize(ref width, ref height);
                    int rows = AnsiRenderer.VisibleRowCount(height);
                    if (pendingInitialName != null)
                    {
                        ResolveInitialSelection(matches, pendingInitialName, count, rows, ref selected, ref scrollTop);
                        pendingInitialName = null;
                    }
                    else
                    {
                        selected = Math.Max(0, Math.Min(selected, count - 1));
                        scrollTop = AnsiRenderer.AdjustScroll(scrollTop, selected, Math.Max(1, rows), count);
                    }

                    Console.Write(AnsiRenderer.RenderFrame(
                        width, height,
                        matches, selected, scrollTop, queryBuf, root ?? "", createName, allowCreate,
                        mode, actionTargetName, pendingDeleteTargets, markedForDelete,
                        renameBuf, renameError, graduateBuf, graduateError, effectiveGraduateRoot, activeStatus));

                    while (!Console.KeyAvailable)
                    {
                        System.Threading.Thread.Sleep(15);
                        int curW = width;
                        int curH = height;
                        TryGetWindowSize(ref curW, ref curH);
                        if (width != curW || height != curH)
                        {
                            width = curW;
                            height = curH;
                            rows = AnsiRenderer.VisibleRowCount(height);
                            scrollTop = AnsiRenderer.AdjustScroll(scrollTop, selected, Math.Max(1, rows), count);
                            Console.Write(AnsiRenderer.RenderFrame(
                                width, height,
                                matches, selected, scrollTop, queryBuf, root ?? "", createName, allowCreate,
                                mode, actionTargetName, pendingDeleteTargets, markedForDelete,
                                renameBuf, renameError, graduateBuf, graduateError, effectiveGraduateRoot, activeStatus));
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
                                return new Selection("DeleteMany", null, pendingDeleteTargets, null, queryBuf.Text, selected, scrollTop);
                            }
                            string single = (pendingDeleteTargets != null && pendingDeleteTargets.Length == 1)
                                ? pendingDeleteTargets[0]
                                : actionTargetName;
                            return new Selection("Delete", single, null, null, queryBuf.Text, selected, scrollTop);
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
                            if (ProjectValidator.ValidateRenameTarget(renameBuf.Text, actionTargetName, safeItems, out normalized, out error))
                            {
                                return new Selection("Rename", actionTargetName, null, normalized, queryBuf.Text, selected, scrollTop);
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
                            if (ProjectValidator.ValidateGraduateTarget(graduateBuf.Text, effectiveGraduateRoot, actionTargetPath, homeDir, out resolvedTarget, out error))
                            {
                                return new Selection("Graduate", actionTargetName, null, resolvedTarget, queryBuf.Text, selected, scrollTop);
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
                    if (ctrlOnly && key.Key == ConsoleKey.R)
                    {
                        if (markedForDelete.Count > 0)
                        {
                            activeStatus = "WARN: Press Esc to clear delete marks before renaming/graduating";
                            continue;
                        }
                        if (selected < matches.Length)
                        {
                            mode = PickerMode.Rename;
                            actionTargetName = matches[selected].Item.Name;
                            renameBuf.SetText(ProjectValidator.StripDatePrefix(actionTargetName));
                            renameError = null;
                        }
                        continue;
                    }
                    if (ctrlOnly && key.Key == ConsoleKey.G)
                    {
                        if (markedForDelete.Count > 0)
                        {
                            activeStatus = "WARN: Press Esc to clear delete marks before renaming/graduating";
                            continue;
                        }
                        if (selected < matches.Length)
                        {
                            mode = PickerMode.Graduate;
                            actionTargetName = matches[selected].Item.Name;
                            actionTargetPath = !String.IsNullOrWhiteSpace(matches[selected].Item.Path)
                                ? matches[selected].Item.Path
                                : (!String.IsNullOrWhiteSpace(root) ? Path.Combine(root, actionTargetName) : null);
                            graduateBuf.SetText(ProjectValidator.StripDatePrefix(actionTargetName));
                            graduateError = null;
                        }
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
                        TryGetWindowSize(ref width, ref height);
                        selected = Math.Max(0, selected - Math.Max(1, AnsiRenderer.VisibleRowCount(height)));
                        continue;
                    }
                    if (key.Key == ConsoleKey.PageDown)
                    {
                        TryGetWindowSize(ref width, ref height);
                        selected = Math.Min(count - 1, selected + Math.Max(1, AnsiRenderer.VisibleRowCount(height)));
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
                if (hasOriginalControlC) Console.TreatControlCAsInput = originalControlC;
                SetConsoleMode(output, originalMode);
            }
        }

        internal static void ResolveInitialSelection(
            Match[] matches,
            string initialSelectedName,
            int totalCount,
            int visibleRows,
            ref int selected,
            ref int scrollTop)
        {
            if (!String.IsNullOrEmpty(initialSelectedName) && matches != null)
            {
                for (int i = 0; i < matches.Length; i++)
                {
                    if (matches[i] != null && matches[i].Item != null && matches[i].Item.Name != null &&
                        matches[i].Item.Name.Equals(initialSelectedName, StringComparison.OrdinalIgnoreCase))
                    {
                        selected = i;
                        break;
                    }
                }
            }
            selected = Math.Max(0, Math.Min(selected, totalCount - 1));
            scrollTop = AnsiRenderer.AdjustScroll(scrollTop, selected, Math.Max(1, visibleRows), totalCount);
        }

        private static void TryGetWindowSize(ref int width, ref int height)
        {
            try
            {
                int w = Console.WindowWidth;
                int h = Console.WindowHeight;
                if (w > 0) width = w;
                if (h > 0) height = h;
            }
            catch (IOException)
            {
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
            if (ctrlOnly && key.Key == ConsoleKey.LeftArrow)
            {
                buf.MoveWordLeft();
                return true;
            }
            if (ctrlOnly && key.Key == ConsoleKey.RightArrow)
            {
                buf.MoveWordRight();
                return true;
            }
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
            if (ctrlOnly && (key.Key == ConsoleKey.W || key.Key == ConsoleKey.Backspace))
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
    }
}
