import test from "node:test";
import assert from "node:assert/strict";
import "../src/anchor.js";

const { describe, find, normalizeWithMap, MAX_QUOTE } = globalThis.M3H.anchor;

const page =
  "  Olive oil\n   lowered glucose.\tIn   women, olive oil lowered glucose more.  Diet matters.";

function roundTrip(text, start, end) {
  const anchor = describe(text, start, end);
  const found = find(text, anchor);
  return { anchor, found, slice: found && text.slice(found.start, found.end) };
}

test("normalizeWithMap collapses whitespace and maps back to the original", () => {
  const { norm, map } = normalizeWithMap(" a \n b  ");
  assert.equal(norm, "a b");
  assert.equal(map.length, norm.length + 1);
  assert.equal(" a \n b  "[map[0]], "a");
  assert.equal(" a \n b  "[map[2]], "b");
  assert.equal(map[3], 6);
});

test("a selection is described with collapsed whitespace and its surroundings", () => {
  const start = page.indexOf("Olive");
  const end = page.indexOf("glucose.") + "glucose.".length;
  const anchor = describe(page, start, end);

  assert.equal(anchor.quote, "Olive oil lowered glucose.");
  assert.equal(anchor.prefix, "");
  assert.ok(anchor.suffix.startsWith("In women, olive oil"));
});

test("the same passage is found again, across the page's own spacing", () => {
  const start = page.indexOf("In   women");
  const end = page.indexOf("more.") + "more.".length;
  const { anchor, slice } = roundTrip(page, start, end);

  assert.equal(anchor.quote, "In women, olive oil lowered glucose more.");
  assert.equal(slice, "In   women, olive oil lowered glucose more.");
});

test("a quote that occurs twice is told apart by its surroundings", () => {
  const text = "We found an effect. Earlier work reported none. We found an effect. It was small.";
  const second = text.lastIndexOf("We found an effect.");
  const { found } = roundTrip(text, second, second + "We found an effect.".length);
  assert.equal(found.start, second);

  const { found: first } = roundTrip(text, 0, "We found an effect.".length);
  assert.equal(first.start, 0);

  // No surroundings stored (an old note): the first one.
  assert.equal(find(text, { quote: "We found an effect." }).start, 0);
});

test("a passage that is not on the page is not found", () => {
  assert.equal(find(page, { quote: "Butter raised glucose." }), null);
  assert.equal(find(page, { quote: "   " }), null);
  assert.equal(find(page, null), null);
  assert.equal(describe(page, 0, 2), null);
});

test("a very long selection is cut to the server's cap and still found", () => {
  const long = "x".repeat(10) + " " + "word ".repeat(1000);
  const anchor = describe(long, 0, long.length);
  assert.ok(anchor.quote.length <= MAX_QUOTE);
  const found = find(long, anchor);
  assert.equal(found.start, 0);
});
