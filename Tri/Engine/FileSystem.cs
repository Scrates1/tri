using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;

namespace TriV2
{
    public static class FileSystem
    {
        private const int HrErrorNotSameDevice = unchecked((int)0x80070011);

        private sealed class CopiedDirMetadata
        {
            public string DestPath;
            public FileAttributes Attributes;
            public DateTime LastWriteTimeUtc;
        }

        public static Item[] LoadItems(string root, IDictionary visits)
        {
            return LoadItems(root, visits, true);
        }

        public static Item[] LoadItems(string root, IDictionary visits, bool detectWorktrees)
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
                    LastUsed = lastUsed,
                    IsWorktree = detectWorktrees && File.Exists(Path.Combine(dir.FullName, ".git"))
                });
            }
            return list.ToArray();
        }

        public static string[] FindStaleVisitKeys(string root, ICollection visitKeys, string keepKey)
        {
            if (visitKeys == null || visitKeys.Count == 0) return new string[0];

            HashSet<string> liveDirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (!String.IsNullOrEmpty(root) && Directory.Exists(root))
            {
                foreach (string dirPath in Directory.EnumerateDirectories(root))
                {
                    string name = Path.GetFileName(dirPath);
                    if (!String.IsNullOrEmpty(name))
                    {
                        liveDirs.Add(name);
                    }
                }
            }

            List<string> stale = new List<string>();
            foreach (object rawKey in visitKeys)
            {
                if (rawKey == null) continue;
                string key = rawKey as string;
                if (key == null) key = rawKey.ToString();
                if (!String.IsNullOrEmpty(keepKey) && key.Equals(keepKey, StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }
                if (!liveDirs.Contains(key))
                {
                    stale.Add(key);
                }
            }
            return stale.ToArray();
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

        internal static bool IsWin32DevicePath(string path)
        {
            if (String.IsNullOrEmpty(path) || path.Length < 3) return false;
            char c0 = path[0];
            char c1 = path[1];
            char c2 = path[2];
            return (c0 == '\\' || c0 == '/') &&
                   (c1 == '\\' || c1 == '/') &&
                   (c2 == '?' || c2 == '.') &&
                   (path.Length == 3 || path[3] == '\\' || path[3] == '/');
        }

        public static void CopyDirectoryNoReparse(string sourcePath, string destinationPath)
        {
            if (String.IsNullOrEmpty(sourcePath) || !Directory.Exists(sourcePath))
            {
                throw new DirectoryNotFoundException("Directory not found: " + (sourcePath ?? ""));
            }
            if (String.IsNullOrEmpty(destinationPath))
            {
                throw new ArgumentException("Destination path cannot be empty.", "destinationPath");
            }
            if (IsWin32DevicePath(sourcePath) || IsWin32DevicePath(destinationPath))
            {
                throw new IOException("Win32 device or extended-length paths are not supported.");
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

            FileAttributes rootAttrs = File.GetAttributes(fullSource);
            if ((rootAttrs & FileAttributes.ReparsePoint) != 0)
            {
                throw new IOException("Cannot copy a symbolic link or junction: " + fullSource);
            }
            DateTime rootLastWriteUtc = Directory.GetLastWriteTimeUtc(fullSource);

            bool destCreated = false;
            try
            {
                Directory.CreateDirectory(fullDest);
                destCreated = true;

                Stack<string> pending = new Stack<string>();
                Stack<CopiedDirMetadata> dirsToRestore = new Stack<CopiedDirMetadata>();
                pending.Push("");

                while (pending.Count > 0)
                {
                    string rel = pending.Pop();
                    string curSrc = rel.Length == 0 ? fullSource : Path.Combine(fullSource, rel);
                    string curDst = rel.Length == 0 ? fullDest : Path.Combine(fullDest, rel);
                    FileAttributes curAttrs;
                    DateTime curLastWriteUtc;

                    if (rel.Length > 0)
                    {
                        curAttrs = File.GetAttributes(curSrc);
                        if ((curAttrs & FileAttributes.ReparsePoint) != 0)
                        {
                            throw new IOException("Cannot move directory across volumes because it contains a symbolic link or junction: " + curSrc);
                        }
                        curLastWriteUtc = Directory.GetLastWriteTimeUtc(curSrc);
                        Directory.CreateDirectory(curDst);
                    }
                    else
                    {
                        curAttrs = rootAttrs;
                        curLastWriteUtc = rootLastWriteUtc;
                    }

                    dirsToRestore.Push(new CopiedDirMetadata
                    {
                        DestPath = curDst,
                        Attributes = curAttrs,
                        LastWriteTimeUtc = curLastWriteUtc
                    });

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

                // Restore directory timestamps and Hidden/ReadOnly attributes strictly bottom-up
                // so child writes do not clobber parent LastWriteTimeUtc and ReadOnly does not block child creation.
                while (dirsToRestore.Count > 0)
                {
                    CopiedDirMetadata meta = dirsToRestore.Pop();
                    Directory.SetLastWriteTimeUtc(meta.DestPath, meta.LastWriteTimeUtc);
                    FileAttributes preserved = meta.Attributes & (FileAttributes.Hidden | FileAttributes.ReadOnly);
                    if (preserved != 0)
                    {
                        FileAttributes currentAttrs = File.GetAttributes(meta.DestPath);
                        File.SetAttributes(meta.DestPath, currentAttrs | preserved);
                    }
                }
            }
            catch
            {
                if (destCreated && Directory.Exists(fullDest))
                {
                    try { DeleteDirectorySafe(fullDest); }
                    catch { }
                }
                throw;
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
            if (IsWin32DevicePath(sourcePath) || IsWin32DevicePath(destinationPath))
            {
                throw new IOException("Win32 device or extended-length paths are not supported.");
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

        internal static string TrimTrailingSeparators(string fullPath)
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
    }
}
