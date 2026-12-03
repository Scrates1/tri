/* =====================================================================
 * TriRanker — Pure JS port of TriV2.Engine.Rank (non-greedy DP scorer)
 * Dual-compatible: attaches to window.TriRanker in browsers and exports
 * via module.exports in Node.js for golden-vector parity testing.
 * Fuzzy scoring is adapted from tobi/try (MIT); see THIRD-PARTY-NOTICES.md.
 * ===================================================================== */
(function (root, factory) {
  'use strict';
  const api = factory();
  if (typeof module === 'object' && module && typeof module.exports === 'object') {
    module.exports = api;
  }
  if (root) {
    root.TriRanker = api;
  }
})(typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this), function () {
  'use strict';

  const RESERVED_DEVICE_RE = /^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)/i;
  const INVALID_FILENAME_RE = /[<>:"/\\|?*\x00-\x1f]/;

  const TRANSITION_TABLE = (function () {
    const table = new Array(32);
    table[0] = 0;
    table[1] = 4.5;
    for (let d = 2; d < 32; d++) {
      const gap = d - 1;
      table[d] = (1.5 / Math.sqrt(d)) - (0.08 * Math.min(gap, 12));
    }
    return table;
  })();

  function transitionBonus(dist) {
    if (dist < TRANSITION_TABLE.length) return TRANSITION_TABLE[dist];
    return (1.5 / Math.sqrt(dist)) - (0.08 * 12);
  }

  function isLetterOrDigit(ch) {
    if (!ch) return false;
    const code = ch.charCodeAt(0);
    if ((code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)) {
      return true;
    }
    if (code >= 0x4e00 && code <= 0x9fff) return true;
    return /\p{L}|\p{N}/u.test(ch);
  }

  function isAsciiDigit(ch) {
    if (!ch) return false;
    const code = ch.charCodeAt(0);
    return code >= 48 && code <= 57;
  }

  function hasDatePrefix(str) {
    return typeof str === 'string' && /^\d{4}-\d{2}-\d{2}-.+/.test(str);
  }

  function hasDatePrefixSlice(chars, len) {
    return len >= 11 &&
      isAsciiDigit(chars[0]) && isAsciiDigit(chars[1]) && isAsciiDigit(chars[2]) && isAsciiDigit(chars[3]) &&
      chars[4] === '-' &&
      isAsciiDigit(chars[5]) && isAsciiDigit(chars[6]) &&
      chars[7] === '-' &&
      isAsciiDigit(chars[8]) && isAsciiDigit(chars[9]) &&
      chars[10] === '-';
  }

  function isBareDatePrefix(str) {
    return typeof str === 'string' && /^\d{4}-\d{2}-\d{2}-$/.test(str);
  }

  function stripDatePrefix(str) {
    if (typeof str !== 'string') return '';
    return hasDatePrefix(str) ? str.slice(11) : str;
  }

  function isReservedDeviceName(name) {
    return typeof name === 'string' && RESERVED_DEVICE_RE.test(name);
  }

  function isReservedMetadataName(name) {
    if (typeof name !== 'string') return false;
    const lower = name.toLowerCase();
    return lower === '.tri' || lower.startsWith('.tri.');
  }

  function getTodayPrefix(date) {
    const d = date instanceof Date ? date : new Date();
    const yyyy = String(d.getFullYear()).padStart(4, '0');
    const mm = String(d.getMonth() + 1).padStart(2, '0');
    const dd = String(d.getDate()).padStart(2, '0');
    return yyyy + '-' + mm + '-' + dd + '-';
  }

  function normalizeName(name) {
    const chars = [];
    const map = [];
    let inWs = false;
    const text = String(name || '');
    for (let i = 0; i < text.length; i++) {
      const c = text[i];
      if (/\s/.test(c)) {
        if (!inWs) {
          chars.push('-');
          map.push(i);
          inWs = true;
        }
      } else {
        inWs = false;
        chars.push(c.toLowerCase());
        map.push(i);
      }
    }
    return { chars: chars, map: map };
  }

  function equalsSlice(chars, offset, len, query) {
    if (len !== query.length) return false;
    for (let i = 0; i < len; i++) {
      if (chars[offset + i] !== query[i]) return false;
    }
    return true;
  }

  function fuzzyMatch(chars, offset, len, query, origMap) {
    const m = query.length;
    if (m === 0 || m > len) return null;

    const firstPos = new Array(m);
    const lastPos = new Array(m);

    let ti = 0;
    for (let qi = 0; qi < m; qi++) {
      const qc = query[qi];
      while (ti < len && chars[offset + ti] !== qc) ti++;
      if (ti >= len) return null;
      firstPos[qi] = ti;
      ti++;
    }

    ti = len - 1;
    for (let qi = m - 1; qi >= 0; qi--) {
      const qc = query[qi];
      while (ti >= 0 && chars[offset + ti] !== qc) ti--;
      lastPos[qi] = ti;
      ti--;
    }

    const backPtr = new Int32Array(m * len);
    let prevDp = new Float64Array(len);
    let curDp = new Float64Array(len);
    prevDp.fill(-Infinity);

    let prevPos = [];
    const q0 = query[0];
    for (let i = firstPos[0]; i <= lastPos[0]; i++) {
      if (chars[offset + i] === q0) {
        let s = 1.0;
        if (i === 0) s += 3.5;
        else if (!isLetterOrDigit(chars[offset + i - 1])) s += 2.5;
        s -= 0.015 * Math.min(i, 50);
        prevDp[i] = s;
        prevPos.push(i);
        backPtr[i] = -1;
      }
    }

    for (let qi = 1; qi < m; qi++) {
      const qc = query[qi];
      const fi = firstPos[qi];
      const li = lastPos[qi];
      const rowOffset = qi * len;
      curDp.fill(-Infinity);
      const curPos = [];

      for (let i = fi; i <= li; i++) {
        if (chars[offset + i] !== qc) continue;
        let charBonus = 1.0;
        if (!isLetterOrDigit(chars[offset + i - 1])) charBonus += 2.5;

        let best = -Infinity;
        let bestP = -1;
        for (let k = 0; k < prevPos.length; k++) {
          const p = prevPos[k];
          if (p >= i) break;
          const cand = prevDp[p] + transitionBonus(i - p);
          if (cand > best) {
            best = cand;
            bestP = p;
          }
        }
        curDp[i] = best + charBonus;
        backPtr[rowOffset + i] = bestP;
        curPos.push(i);
      }

      const tmp = prevDp;
      prevDp = curDp;
      curDp = tmp;
      prevPos = curPos;
    }

    let bestFinal = -Infinity;
    let bestEnd = -1;
    for (let k = 0; k < prevPos.length; k++) {
      const p = prevPos[k];
      if (prevDp[p] > bestFinal) {
        bestFinal = prevDp[p];
        bestEnd = p;
      }
    }
    if (bestEnd < 0) return null;

    const indices = new Array(m);
    let cur = bestEnd;
    for (let qi = m - 1; qi >= 0; qi--) {
      indices[qi] = origMap[offset + cur];
      cur = backPtr[qi * len + cur];
    }

    const normalized = bestFinal / (1.0 + 0.015 * (len - m));
    return {
      score: Math.max(0.01, normalized),
      matchedIndices: indices
    };
  }

  function getLastUsedMs(item, fallbackMs) {
    if (typeof item.lastUsedMs === 'number' && !isNaN(item.lastUsedMs)) return item.lastUsedMs;
    if (item.lastUsed instanceof Date) return item.lastUsed.getTime();
    if (typeof item.lastUsed === 'string' || typeof item.lastUsed === 'number') {
      const parsed = new Date(item.lastUsed).getTime();
      if (!isNaN(parsed)) return parsed;
    }
    return fallbackMs;
  }

  /* Matches .NET StringComparer.OrdinalIgnoreCase (uppercase UTF-16 code units, so 'A' < '_') */
  function compareOrdinalIgnoreCase(a, b) {
    const au = String(a || '').toUpperCase();
    const bu = String(b || '').toUpperCase();
    if (au < bu) return -1;
    if (au > bu) return 1;
    return 0;
  }

  function rankItems(items, query, nowMs) {
    if (!Array.isArray(items) || items.length === 0) return [];
    const now = typeof nowMs === 'number' && !isNaN(nowMs) ? nowMs : Date.now();
    const normQuery = (query || '').trim().toLowerCase().replace(/\s+/g, '-');
    const results = [];

    if (normQuery.length === 0) {
      for (let i = 0; i < items.length; i++) {
        const item = items[i];
        if (!item || typeof item.name !== 'string') continue;
        const lastUsedMs = getLastUsedMs(item, now);
        const ageHours = Math.max(0, (now - lastUsedMs) / 3600000);
        const recency = 4.0 / Math.sqrt(ageHours + 1.0);
        results.push({ item: item, score: recency, matchedIndices: [] });
      }
    } else {
      for (let i = 0; i < items.length; i++) {
        const item = items[i];
        if (!item || typeof item.name !== 'string') continue;
        const norm = normalizeName(item.name);
        const normLen = norm.chars.length;
        if (normLen < normQuery.length) continue;

        const labelOffset = hasDatePrefixSlice(norm.chars, normLen) ? 11 : 0;
        const labelLen = normLen - labelOffset;

        const fullRes = fuzzyMatch(norm.chars, 0, normLen, normQuery, norm.map);
        if (!fullRes) continue;

        let bestScore = fullRes.score;
        let bestIndices = fullRes.matchedIndices;

        if (labelOffset > 0 && labelLen >= normQuery.length) {
          const labelRes = fuzzyMatch(norm.chars, labelOffset, labelLen, normQuery, norm.map);
          if (labelRes && labelRes.score >= bestScore) {
            bestScore = labelRes.score;
            bestIndices = labelRes.matchedIndices;
          }
        }

        const lastUsedMs = getLastUsedMs(item, now);
        const ageHours = Math.max(0, (now - lastUsedMs) / 3600000);
        const recency = 4.0 / Math.sqrt(ageHours + 1.0);
        let score = bestScore * 10.0 + recency;

        const exact = equalsSlice(norm.chars, 0, normLen, normQuery) ||
          (labelOffset > 0 && equalsSlice(norm.chars, labelOffset, labelLen, normQuery));
        if (exact) score += 1000.0;

        results.push({ item: item, score: score, matchedIndices: bestIndices });
      }
    }

    results.sort(function (a, b) {
      if (b.score !== a.score) return b.score - a.score;
      const aTime = getLastUsedMs(a.item, now);
      const bTime = getLastUsedMs(b.item, now);
      if (bTime !== aTime) return bTime - aTime;
      return compareOrdinalIgnoreCase(a.item.name, b.item.name);
    });

    return results;
  }

  function formatScore(score) {
    if (score >= 100) return String(Math.round(score));
    return score.toFixed(1);
  }

  function formatAge(lastUsedMs, nowMs) {
    const now = typeof nowMs === 'number' && !isNaN(nowMs) ? nowMs : Date.now();
    const diffSec = Math.max(0, Math.floor((now - lastUsedMs) / 1000));
    if (diffSec < 60) return 'now';
    const diffMin = Math.floor(diffSec / 60);
    if (diffMin < 60) return diffMin + 'm ago';
    const diffHr = Math.floor(diffMin / 60);
    if (diffHr < 24) return diffHr + 'h ago';
    const diffDay = Math.floor(diffHr / 24);
    return diffDay + 'd ago';
  }

  function sanitizeSlug(raw) {
    return (raw || '')
      .trim()
      .replace(/\s+/g, '-')
      .replace(/[<>:"/\\|?*\x00-\x1f]/g, '')
      .replace(/\.+$/g, '');
  }

  /* Mirrors C# ProjectValidator.CreateName: only suppresses + Create when the exact dated
     directory name already exists (not when an older date happens to share the same slug). */
  function computeCreateName(query, items, todayPrefix) {
    const trimmed = String(query || '').trim();
    if (!trimmed) return null;
    const name = trimmed.replace(/\s+/g, '-');
    if (isBareDatePrefix(name)) return null;
    const slug = name.replace(/^\d{4}-\d{2}-\d{2}-/, '');
    if (slug.length === 0 || slug.length > 120) return null;
    if (name === '.' || name === '..' || name.endsWith('.') ||
        INVALID_FILENAME_RE.test(name) ||
        RESERVED_DEVICE_RE.test(name) || RESERVED_DEVICE_RE.test(slug) ||
        isReservedMetadataName(name)) {
      return null;
    }
    const prefix = typeof todayPrefix === 'string' && todayPrefix.length > 0 ? todayPrefix : getTodayPrefix();
    const candidate = hasDatePrefix(name) ? name : (prefix + name);
    const list = Array.isArray(items) ? items : [];
    const candidateLower = candidate.toLowerCase();
    for (let i = 0; i < list.length; i++) {
      const it = list[i];
      if (it && typeof it.name === 'string' && it.name.toLowerCase() === candidateLower) {
        return null;
      }
    }
    return candidate;
  }

  return {
    TRANSITION_TABLE: TRANSITION_TABLE,
    transitionBonus: transitionBonus,
    isLetterOrDigit: isLetterOrDigit,
    hasDatePrefix: hasDatePrefix,
    isBareDatePrefix: isBareDatePrefix,
    stripDatePrefix: stripDatePrefix,
    isReservedDeviceName: isReservedDeviceName,
    isReservedMetadataName: isReservedMetadataName,
    getTodayPrefix: getTodayPrefix,
    normalizeName: normalizeName,
    equalsSlice: equalsSlice,
    fuzzyMatch: fuzzyMatch,
    compareOrdinalIgnoreCase: compareOrdinalIgnoreCase,
    rankItems: rankItems,
    formatScore: formatScore,
    formatAge: formatAge,
    sanitizeSlug: sanitizeSlug,
    computeCreateName: computeCreateName
  };
});
