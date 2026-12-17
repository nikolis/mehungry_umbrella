import test from "node:test";
import assert from "node:assert/strict";
import "../src/identify.js";

const { identify, hasIdentifier, paperKey } = globalThis.M3H;
const none = { pmid: null, pmcid: null, doi: null };

test("PubMed, PubMed Central and Europe PMC addresses", () => {
  assert.deepEqual(identify({ url: "https://pubmed.ncbi.nlm.nih.gov/12345678/" }), { ...none, pmid: "12345678" });
  assert.deepEqual(identify({ url: "https://www.ncbi.nlm.nih.gov/pubmed/123" }), { ...none, pmid: "123" });
  assert.deepEqual(identify({ url: "https://pmc.ncbi.nlm.nih.gov/articles/PMC7654321/" }), { ...none, pmcid: "PMC7654321" });
  assert.deepEqual(identify({ url: "https://www.ncbi.nlm.nih.gov/pmc/articles/pmc7654321/#sec1" }), { ...none, pmcid: "PMC7654321" });
  assert.deepEqual(identify({ url: "https://europepmc.org/article/MED/31234567" }), { ...none, pmid: "31234567" });
  assert.deepEqual(identify({ url: "https://europepmc.org/article/PMC/PMC7654321" }), { ...none, pmcid: "PMC7654321" });
});

test("a PubMed search or home page is not a paper", () => {
  assert.deepEqual(identify({ url: "https://pubmed.ncbi.nlm.nih.gov/?term=olive+oil" }), none);
  assert.deepEqual(identify({ url: "https://pubmed.ncbi.nlm.nih.gov/" }), none);
  assert.equal(hasIdentifier(none), false);
});

test("DOIs in addresses", () => {
  assert.equal(identify({ url: "https://doi.org/10.3390/nu1234" }).doi, "10.3390/nu1234");
  assert.equal(identify({ url: "https://onlinelibrary.wiley.com/doi/full/10.1111/jhn.13000" }).doi, "10.1111/jhn.13000");
  assert.equal(identify({ url: "https://www.tandfonline.com/doi/10.1080/10408398.2020.1" }).doi, "10.1080/10408398.2020.1");
  assert.equal(identify({ url: "https://example.org/blog/10-things" }).doi, null);
});

test("citation meta tags on a journal page", () => {
  const metas = [
    { name: "citation_title", content: "Olive oil" },
    { name: "citation_doi", content: "doi:10.3390/nu1234." },
    { name: "citation_pmid", content: "31234567" },
  ];
  assert.deepEqual(identify({ url: "https://www.mdpi.com/2072-6643/11/1/1", metas }), {
    pmid: "31234567",
    pmcid: null,
    doi: "10.3390/nu1234",
  });

  assert.equal(identify({ url: "https://x.org/a", metas: [{ name: "DC.Identifier", content: "10.1000/xyz" }] }).doi, "10.1000/xyz");
  assert.equal(identify({ url: "https://x.org/a", metas: [{ name: "dc.identifier", content: "ISSN 1234-5678" }] }).doi, null);
  assert.equal(identify({ url: "https://x.org/a", metas: [{ name: "citation_pmid", content: "12 OR 1=1" }] }).pmid, null);
});

test("the address wins over a meta tag; each fills what the other lacks", () => {
  const metas = [
    { name: "citation_pmid", content: "999" },
    { name: "citation_doi", content: "10.1000/meta" },
  ];
  assert.deepEqual(identify({ url: "https://pubmed.ncbi.nlm.nih.gov/111/", metas }), {
    pmid: "111",
    pmcid: null,
    doi: "10.1000/meta",
  });
});

test("paperKey prefers the PMID", () => {
  assert.equal(paperKey({ pmid: "1", pmcid: "PMC123", doi: "10.1/X" }), "pmid:1");
  assert.equal(paperKey({ pmid: null, pmcid: null, doi: "10.1/X" }), "doi:10.1/x");
  assert.equal(paperKey(none), null);
});
