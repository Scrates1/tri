using System;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;

namespace TriV2
{
    public static class ProjectValidator
    {
        private static readonly Regex WhitespaceRegex = new Regex(@"\s+", RegexOptions.Compiled);
        private static readonly Regex DatePrefix = new Regex(@"^\d{4}-\d{2}-\d{2}-", RegexOptions.Compiled);
        private static readonly Regex BareDatePrefixRegex = new Regex(@"^\d{4}-\d{2}-\d{2}-$", RegexOptions.Compiled);
        private static readonly Regex DatePrefixWithSlug = new Regex(@"^\d{4}-\d{2}-\d{2}-.+", RegexOptions.Compiled);
        private static readonly Regex ReservedDeviceRegex = new Regex(@"^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)", RegexOptions.Compiled);
        private static readonly Regex DriveQualifiedRegex = new Regex(@"^[A-Za-z]:[\\/]", RegexOptions.Compiled);
        private static readonly Regex UncQualifiedRegex = new Regex(@"^\\\\[^\\]+\\[^\\]+", RegexOptions.Compiled);
        private static readonly Regex DriveLetterPrefixRegex = new Regex(@"^[A-Za-z]:", RegexOptions.Compiled);
        private static readonly char[] InvalidFileNameChars = Path.GetInvalidFileNameChars();
        private static readonly char[] InvalidPathChars = Path.GetInvalidPathChars();

        public static bool IsReservedMetadataName(string name)
        {
            return !String.IsNullOrEmpty(name) &&
                (name.Equals(".tri", StringComparison.OrdinalIgnoreCase) ||
                 name.StartsWith(".tri.", StringComparison.OrdinalIgnoreCase));
        }

        internal static bool IsTildePath(string path)
        {
            if (String.IsNullOrEmpty(path)) return false;
            return path == "~" ||
                path.StartsWith("~/", StringComparison.Ordinal) ||
                path.StartsWith("~\\", StringComparison.Ordinal);
        }

        public static string ExpandTilde(string path, string homeDir)
        {
            if (path == null) return null;
            if (!IsTildePath(path)) return path;
            string home = !String.IsNullOrWhiteSpace(homeDir)
                ? homeDir
                : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (String.IsNullOrEmpty(home)) return path;
            if (path.Length == 1) return home;
            string rest = path.Substring(2);
            if (rest.Length == 0) return home;
            if (Path.IsPathRooted(rest) || DriveLetterPrefixRegex.IsMatch(rest))
            {
                return path;
            }
            return Path.Combine(home, rest);
        }

        public static bool ValidateName(string name, bool preserveSpaces, out string normalized, out string error)
        {
            normalized = null;
            error = null;
            if (name == null)
            {
                error = "Name cannot be empty.";
                return false;
            }

            string candidate = preserveSpaces ? name : WhitespaceRegex.Replace(name.Trim(), "-");
            if (String.IsNullOrWhiteSpace(candidate))
            {
                error = "Name cannot be empty.";
                return false;
            }
            if (candidate == "." || candidate == "..")
            {
                error = "Name cannot be '.' or '..'.";
                return false;
            }
            if (candidate.Length > 255)
            {
                error = "A Windows directory name cannot exceed 255 characters.";
                return false;
            }
            if (candidate.IndexOfAny(InvalidFileNameChars) >= 0 ||
                candidate.IndexOf('\\') >= 0 ||
                candidate.IndexOf('/') >= 0)
            {
                error = "Name contains invalid Windows filename characters.";
                return false;
            }
            if (candidate.EndsWith(".", StringComparison.Ordinal) ||
                candidate.EndsWith(" ", StringComparison.Ordinal))
            {
                error = "Name cannot end with '.' or space.";
                return false;
            }
            if (ReservedDeviceRegex.IsMatch(candidate))
            {
                error = "Name is a reserved Windows device name.";
                return false;
            }
            if (IsReservedMetadataName(candidate))
            {
                error = "Name '.tri' / '.tri.*' is reserved for tri metadata.";
                return false;
            }

            normalized = candidate;
            return true;
        }

        public static bool ResolveDatedName(string name, out string datedName, out string error)
        {
            datedName = null;
            error = null;
            string candidate;
            if (!ValidateName(name, false, out candidate, out error))
            {
                return false;
            }
            if (BareDatePrefixRegex.IsMatch(candidate))
            {
                error = "Provide a project name after the date prefix.";
                return false;
            }

            string slug = DatePrefix.Replace(candidate, "");
            if (slug.Length == 0)
            {
                error = "Provide a project name after the date prefix.";
                return false;
            }
            if (slug.Length > 120)
            {
                error = "Name is too long (max 120 characters after date prefix).";
                return false;
            }
            if (ReservedDeviceRegex.IsMatch(slug))
            {
                error = "Name is a reserved Windows device name.";
                return false;
            }

            if (DatePrefixWithSlug.IsMatch(candidate))
            {
                datedName = candidate;
            }
            else
            {
                datedName = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + "-" + candidate;
            }
            return true;
        }

        public static bool ValidateRenameTarget(string input, string oldName, Item[] items, out string resolved, out string error)
        {
            resolved = null;
            error = null;
            string candidate;
            if (!ValidateName(input, false, out candidate, out error))
            {
                return false;
            }
            if (BareDatePrefixRegex.IsMatch(candidate))
            {
                error = "Provide a project name after the date prefix.";
                return false;
            }

            string target;
            if (DatePrefixWithSlug.IsMatch(candidate))
            {
                target = candidate;
            }
            else if (!String.IsNullOrEmpty(oldName) && DatePrefixWithSlug.IsMatch(oldName))
            {
                target = oldName.Substring(0, 11) + candidate;
            }
            else
            {
                target = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + "-" + candidate;
            }

            string slug = DatePrefix.Replace(target, "");
            if (slug.Length == 0)
            {
                error = "Provide a project name after the date prefix.";
                return false;
            }
            if (slug.Length > 120)
            {
                error = "Name is too long (max 120 characters after date prefix).";
                return false;
            }
            if (ReservedDeviceRegex.IsMatch(slug) || ReservedDeviceRegex.IsMatch(target))
            {
                error = "Name is a reserved Windows device name.";
                return false;
            }
            if (target.Equals(oldName, StringComparison.Ordinal))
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
                        items[i].Name.Equals(target, StringComparison.OrdinalIgnoreCase))
                    {
                        error = "An experiment with that name already exists.";
                        return false;
                    }
                }
            }

            resolved = target;
            return true;
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, out string resolved, out string error)
        {
            return ValidateGraduateTarget(input, graduateRoot, null, null, out resolved, out error);
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, string sourcePath, out string resolved, out string error)
        {
            return ValidateGraduateTarget(input, graduateRoot, sourcePath, null, out resolved, out error);
        }

        public static bool ValidateGraduateTarget(string input, string graduateRoot, string sourcePath, string homeDir, out string resolved, out string error)
        {
            resolved = null;
            error = null;
            if (String.IsNullOrWhiteSpace(input))
            {
                error = "Destination cannot be empty.";
                return false;
            }

            string trimmed = input.Trim();
            if (FileSystem.IsWin32DevicePath(trimmed))
            {
                error = "Win32 device or extended-length paths are not supported.";
                return false;
            }
            bool wasTilde = IsTildePath(trimmed);
            string candidate = wasTilde ? ExpandTilde(trimmed, homeDir) : trimmed;
            if (FileSystem.IsWin32DevicePath(candidate))
            {
                error = "Win32 device or extended-length paths are not supported.";
                return false;
            }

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
                resolved = FileSystem.TrimTrailingSeparators(fullPath);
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

            string[] rawSegments = candidate.Split(new char[] { '\\', '/' });
            string[] normalizedSegments = new string[rawSegments.Length];
            for (int i = 0; i < rawSegments.Length; i++)
            {
                if (rawSegments[i].Length == 0)
                {
                    error = "Path cannot contain empty segments or trailing slashes.";
                    return false;
                }
                string normSeg;
                if (!ValidateName(rawSegments[i], false, out normSeg, out error))
                {
                    return false;
                }
                if (normSeg.Length > 120)
                {
                    error = "Name is too long (max 120 characters).";
                    return false;
                }
                normalizedSegments[i] = normSeg;
            }
            string relativeTarget = String.Join("\\", normalizedSegments);

            if (String.IsNullOrWhiteSpace(graduateRoot))
            {
                error = "Graduate destination root is not set.";
                return false;
            }

            string trimmedGradRoot = graduateRoot.Trim();
            string expandedGradRoot = IsTildePath(trimmedGradRoot)
                ? ExpandTilde(trimmedGradRoot, homeDir)
                : trimmedGradRoot;
            if (FileSystem.IsWin32DevicePath(expandedGradRoot))
            {
                error = "Win32 device or extended-length paths are not supported.";
                return false;
            }

            string fullGradRoot;
            string destPath;
            try
            {
                fullGradRoot = FileSystem.TrimTrailingSeparators(Path.GetFullPath(expandedGradRoot));
                destPath = Path.GetFullPath(Path.Combine(fullGradRoot, relativeTarget));
            }
            catch (Exception)
            {
                error = "Destination path is invalid.";
                return false;
            }

            string gradRootPrefix = fullGradRoot.EndsWith("\\", StringComparison.Ordinal)
                ? fullGradRoot
                : fullGradRoot + "\\";
            string destNorm = FileSystem.TrimTrailingSeparators(destPath);
            if (!destNorm.StartsWith(gradRootPrefix, StringComparison.OrdinalIgnoreCase))
            {
                error = "Destination must stay inside the graduate root.";
                return false;
            }

            if (normalizedSegments.Length > 1)
            {
                string walk = fullGradRoot;
                for (int i = 0; i < normalizedSegments.Length - 1; i++)
                {
                    walk = Path.Combine(walk, normalizedSegments[i]);
                    if (File.Exists(walk))
                    {
                        error = "Destination parent path is a file.";
                        return false;
                    }
                }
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

            resolved = relativeTarget;
            return true;
        }

        public static string CreateName(string query, Item[] items, bool allow)
        {
            if (!allow || String.IsNullOrWhiteSpace(query)) return null;
            string datedName;
            string error;
            if (!ResolveDatedName(query, out datedName, out error)) return null;
            if (items != null)
            {
                for (int i = 0; i < items.Length; i++)
                {
                    if (items[i] != null && items[i].Name != null &&
                        items[i].Name.Equals(datedName, StringComparison.OrdinalIgnoreCase))
                    {
                        return null;
                    }
                }
            }
            return datedName;
        }

        internal static bool HasDatePrefix(string text)
        {
            return text != null && text.Length >= 11 &&
                IsAsciiDigit(text[0]) && IsAsciiDigit(text[1]) && IsAsciiDigit(text[2]) && IsAsciiDigit(text[3]) &&
                text[4] == '-' &&
                IsAsciiDigit(text[5]) && IsAsciiDigit(text[6]) &&
                text[7] == '-' &&
                IsAsciiDigit(text[8]) && IsAsciiDigit(text[9]) &&
                text[10] == '-';
        }

        internal static string StripDatePrefix(string name)
        {
            if (String.IsNullOrEmpty(name)) return "";
            return DatePrefixWithSlug.IsMatch(name) ? DatePrefix.Replace(name, "") : name;
        }

        internal static string PreviewRenameTarget(string input, string oldName)
        {
            string prefix = (!String.IsNullOrEmpty(oldName) && DatePrefixWithSlug.IsMatch(oldName))
                ? oldName.Substring(0, 11)
                : DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + "-";
            if (String.IsNullOrWhiteSpace(input))
            {
                return prefix;
            }
            string candidate = WhitespaceRegex.Replace(input.Trim(), "-");
            if (DatePrefixWithSlug.IsMatch(candidate) || BareDatePrefixRegex.IsMatch(candidate))
            {
                return candidate;
            }
            return prefix + candidate;
        }

        internal static bool IsAbsoluteOrTildeInput(string text)
        {
            if (String.IsNullOrWhiteSpace(text)) return false;
            string trimmed = text.Trim();
            return IsTildePath(trimmed) ||
                IsFullyQualifiedPath(trimmed) ||
                trimmed.StartsWith("\\", StringComparison.Ordinal) ||
                trimmed.StartsWith("/", StringComparison.Ordinal) ||
                DriveLetterPrefixRegex.IsMatch(trimmed);
        }

        internal static string ResolveDefaultGraduateRoot(string root, string homeDir)
        {
            if (!String.IsNullOrWhiteSpace(root))
            {
                try
                {
                    string fullRoot = Path.GetFullPath(root);
                    string trimmedRoot = FileSystem.TrimTrailingSeparators(fullRoot);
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
            return !String.IsNullOrWhiteSpace(homeDir)
                ? homeDir
                : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        }

        private static bool IsAsciiDigit(char c)
        {
            return c >= '0' && c <= '9';
        }

        private static bool IsFullyQualifiedPath(string text)
        {
            if (String.IsNullOrEmpty(text)) return false;
            if (FileSystem.IsWin32DevicePath(text)) return false;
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
            string srcNorm = FileSystem.TrimTrailingSeparators(fullSource);
            string dstNorm = FileSystem.TrimTrailingSeparators(targetFullPath);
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

        private static bool ValidateAbsoluteGraduatePath(string trimmed, out string fullPath, out string error)
        {
            fullPath = null;
            error = null;
            if (FileSystem.IsWin32DevicePath(trimmed))
            {
                error = "Win32 device or extended-length paths are not supported.";
                return false;
            }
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
    }
}
