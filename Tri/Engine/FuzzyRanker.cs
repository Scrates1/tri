// Fuzzy scoring is adapted from tobi/try (MIT); see THIRD-PARTY-NOTICES.md.
using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace TriV2
{
    public static class FuzzyRanker
    {
        private static readonly int[] EmptyIndices = new int[0];
        private static readonly Regex WhitespaceRegex = new Regex(@"\s+", RegexOptions.Compiled);
        private static readonly double[] TransitionTable = BuildTransitionTable();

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

        public static Match[] Rank(Item[] items, string query)
        {
            return Rank(items, query, DateTime.UtcNow);
        }

        public static Match[] Rank(Item[] items, string query, DateTime utcNow)
        {
            if (items == null || items.Length == 0) return new Match[0];

            string normQuery = WhitespaceRegex.Replace((query ?? "").Trim().ToLowerInvariant(), "-");
            List<Match> results = new List<Match>(normQuery.Length == 0 ? items.Length : Math.Min(items.Length, 64));
            DateTime now = utcNow.Kind == DateTimeKind.Utc ? utcNow : utcNow.ToUniversalTime();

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
                if (cmp == 0) cmp = b.Item.LastUsed.ToUniversalTime().CompareTo(a.Item.LastUsed.ToUniversalTime());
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
            int first0 = ws.FirstPos[0];
            int last0 = ws.LastPos[0];
            int prevCount = 0;
            for (int i = first0; i <= last0; i++)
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

                double[] tmpDp = ws.PrevDp; ws.PrevDp = ws.CurDp; ws.CurDp = tmpDp;
                int[] tmpPos = ws.PrevPos; ws.PrevPos = ws.CurPos; ws.CurPos = tmpPos;
                prevCount = curCount;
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
    }
}
