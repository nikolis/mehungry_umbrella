// Which paper is this page? Reads the identifiers a paper page exposes — in its
// address (PubMed, PubMed Central, Europe PMC, doi.org, "/doi/…" journal paths)
// and in its citation meta tags (journals). Pure: no DOM, no network; the
// content script passes in the address and the meta tags.
//
// Classic script (content scripts are not modules): everything hangs off
// globalThis.M3H so content.js, the side panel and the tests share it.
(function () {
  const M3H = (globalThis.M3H = globalThis.M3H || {});

  const PMID = /^\d{1,9}$/;
  const PMCID = /^PMC\d{3,10}$/i;
  const DOI = /^10\.\d{4,9}\/[^\s"<>]+$/;

  function cleanPmid(value) {
    const v = String(value || "").trim();
    return PMID.test(v) ? v : null;
  }

  function cleanPmcid(value) {
    let v = String(value || "").trim();
    if (/^\d{3,10}$/.test(v)) v = "PMC" + v;
    return PMCID.test(v) ? v.toUpperCase() : null;
  }

  function cleanDoi(value) {
    let v = String(value || "").trim();
    v = v.replace(/^(https?:\/\/(dx\.)?doi\.org\/|doi:\s*)/i, "");
    try {
      v = decodeURIComponent(v);
    } catch (_e) {
      // Keep the raw value: a stray "%" is not a reason to drop the DOI.
    }
    v = v.replace(/[.,;)]+$/, "");
    return DOI.test(v) && v.length <= 300 ? v : null;
  }

  function fromUrl(href) {
    const ids = { pmid: null, pmcid: null, doi: null };
    let url;
    try {
      url = new URL(href);
    } catch (_e) {
      return ids;
    }
    const host = url.hostname.replace(/^www\./, "");
    const path = url.pathname;
    let m;

    if (host === "pubmed.ncbi.nlm.nih.gov" && (m = path.match(/^\/(\d{1,9})\/?$/))) {
      ids.pmid = cleanPmid(m[1]);
    } else if (host === "ncbi.nlm.nih.gov" && (m = path.match(/^\/pubmed\/(\d{1,9})\/?$/))) {
      ids.pmid = cleanPmid(m[1]);
    } else if (
      (host === "pmc.ncbi.nlm.nih.gov" || host === "ncbi.nlm.nih.gov") &&
      (m = path.match(/\/articles\/(PMC\d{3,10})(\/|$)/i))
    ) {
      ids.pmcid = cleanPmcid(m[1]);
    } else if (host === "europepmc.org" && (m = path.match(/^\/(?:article|abstract)\/MED\/(\d{1,9})\/?$/i))) {
      ids.pmid = cleanPmid(m[1]);
    } else if (host === "europepmc.org" && (m = path.match(/^\/(?:article|articles)\/(?:PMC\/)?(PMC\d{3,10})\/?$/i))) {
      ids.pmcid = cleanPmcid(m[1]);
    } else if (host === "doi.org" || host === "dx.doi.org") {
      ids.doi = cleanDoi(path.slice(1));
    } else if ((m = path.match(/\/doi\/(?:abs\/|full\/|pdf\/|epdf\/|book\/)?(10\.\d{4,9}\/[^?#]+)/))) {
      ids.doi = cleanDoi(m[1]);
    }

    return ids;
  }

  // metas: [{name, content}] — name is the tag's `name` or `property`.
  function fromMetas(metas) {
    const ids = { pmid: null, pmcid: null, doi: null };

    for (const meta of metas || []) {
      const name = String(meta.name || "").toLowerCase();
      const content = meta.content;
      if (!content) continue;

      if (name === "citation_pmid") ids.pmid = ids.pmid || cleanPmid(content);
      else if (name === "citation_pmcid") ids.pmcid = ids.pmcid || cleanPmcid(content);
      else if (name === "citation_doi" || name === "prism.doi" || name === "bepress_citation_doi")
        ids.doi = ids.doi || cleanDoi(content);
      else if (name === "dc.identifier" || name === "dc.identifier.doi")
        ids.doi = ids.doi || cleanDoi(content);
    }

    return ids;
  }

  // The address wins over the meta tags (it names the page being read; a meta
  // tag can be left over from a template), and each fills what the other lacks.
  M3H.identify = function identify({ url, metas }) {
    const a = fromUrl(url);
    const b = fromMetas(metas);
    return { pmid: a.pmid || b.pmid, pmcid: a.pmcid || b.pmcid, doi: a.doi || b.doi };
  };

  M3H.hasIdentifier = function hasIdentifier(ids) {
    return !!(ids && (ids.pmid || ids.pmcid || ids.doi));
  };

  // A stable key for "the same paper" in local caches.
  M3H.paperKey = function paperKey(ids) {
    if (!ids) return null;
    if (ids.pmid) return "pmid:" + ids.pmid;
    if (ids.pmcid) return "pmcid:" + ids.pmcid;
    if (ids.doi) return "doi:" + ids.doi.toLowerCase();
    return null;
  };
})();
