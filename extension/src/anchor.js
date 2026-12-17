// Where on the page is a passage? A note keeps the passage itself (`quote`) and
// a little of the text just before and after it (`prefix`, `suffix`), all with
// runs of whitespace collapsed to one space. That is enough to find the same
// passage again when the page is opened later, even when the quote occurs more
// than once, without storing positions that a re-rendered page would break.
//
// Pure string functions over the page's text (content.js builds that text from
// the DOM and turns the offsets back into a Range).
(function () {
  const M3H = (globalThis.M3H = globalThis.M3H || {});

  const MAX_QUOTE = 2000; // the server's cap on a stored passage
  const CONTEXT = 60;

  function isSpace(ch) {
    return /\s/.test(ch);
  }

  // The text with whitespace runs collapsed, and for every character of it the
  // index it came from in the original. map[norm.length] is the end.
  function normalizeWithMap(text) {
    let norm = "";
    const map = [];
    let pendingSpace = false;
    let last = 0;

    for (let i = 0; i < text.length; i++) {
      const ch = text[i];
      if (isSpace(ch)) {
        if (norm.length > 0) pendingSpace = true;
        continue;
      }
      if (pendingSpace) {
        // The space stands where the whitespace run started.
        norm += " ";
        map.push(last);
        pendingSpace = false;
      }
      norm += ch;
      map.push(i);
      last = i + 1;
    }

    map.push(last);
    return { norm, map };
  }

  function normalize(text) {
    return String(text || "")
      .replace(/\s+/g, " ")
      .trim();
  }

  // The anchor for the original-text range [start, end).
  function describe(text, start, end) {
    let quote = normalize(text.slice(start, end));
    if (quote.length > MAX_QUOTE) quote = quote.slice(0, MAX_QUOTE).trimEnd();
    if (!quote) return null;

    const before = normalize(text.slice(Math.max(0, start - CONTEXT * 4), start));
    const after = normalize(text.slice(end, end + CONTEXT * 4));

    return { quote, prefix: before.slice(-CONTEXT), suffix: after.slice(0, CONTEXT) };
  }

  function commonSuffix(a, b) {
    let n = 0;
    while (n < a.length && n < b.length && a[a.length - 1 - n] === b[b.length - 1 - n]) n++;
    return n;
  }

  function commonPrefix(a, b) {
    let n = 0;
    while (n < a.length && n < b.length && a[n] === b[n]) n++;
    return n;
  }

  // Find the anchor in `text`: {start, end} in the original text, or null. When
  // the quote occurs several times, the one whose surroundings best match the
  // stored prefix/suffix wins (the first on a tie).
  function find(text, anchor) {
    const quote = normalize(anchor && anchor.quote);
    if (!quote) return null;

    const { norm, map } = normalizeWithMap(text);
    const prefix = normalize(anchor.prefix);
    const suffix = normalize(anchor.suffix);

    let best = null;
    let bestScore = -1;
    let from = 0;

    for (;;) {
      const at = norm.indexOf(quote, from);
      if (at === -1) break;

      const before = norm.slice(Math.max(0, at - prefix.length - 1), at).trimEnd();
      const after = norm.slice(at + quote.length, at + quote.length + suffix.length + 1).trimStart();
      const score = commonSuffix(before, prefix) + commonPrefix(after, suffix);

      if (score > bestScore) {
        best = at;
        bestScore = score;
      }
      from = at + 1;
    }

    if (best === null) return null;

    const lastChar = best + quote.length - 1;
    return { start: map[best], end: map[lastChar] + 1 };
  }

  M3H.anchor = { normalize, normalizeWithMap, describe, find, MAX_QUOTE, CONTEXT };
})();
