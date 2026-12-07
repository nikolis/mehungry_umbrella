#!/usr/bin/env node
// The insight-video render service: the app (Mehungry.InsightVideo.Client)
// posts a card, this renders it and answers with the MP4.
//
//   INSIGHT_VIDEO_TOKEN=secret node scripts/insight_video/server.mjs
//
//   GET  /health   → 200 {"status":"ok","busy":false}
//   POST /render   → 200 video/mp4      body: the card as JSON
//                    401 wrong or missing token
//                    422 the card is not usable
//                    429 already rendering (Retry-After: seconds)
//                    500 the render failed
//
// Env: PORT (default 8822), HOST (default 127.0.0.1), INSIGHT_VIDEO_TOKEN
// (when set, every /render must send `Authorization: Bearer <token>`).
//
// One render at a time: a render keeps Chrome and ffmpeg busy for a few minutes
// (longer for a recipe with many steps), so a second request is turned away with
// 429 instead of queued.

import { createServer } from "node:http";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { timingSafeEqual } from "node:crypto";
import { render } from "./renderer.mjs";

const PORT = Number(process.env.PORT || 8822);
const HOST = process.env.HOST || "127.0.0.1";
const TOKEN = process.env.INSIGHT_VIDEO_TOKEN || "";
const MAX_BODY = 256 * 1024;
const RETRY_AFTER_S = 60;

let busy = false;

const server = createServer(async (req, res) => {
  const path = new URL(req.url, "http://x").pathname;

  if (req.method === "GET" && path === "/health") {
    return json(res, 200, { status: "ok", busy });
  }
  if (req.method !== "POST" || path !== "/render") return json(res, 404, { error: "not found" });
  if (!authorized(req)) return json(res, 401, { error: "unauthorized" });
  if (busy) {
    res.setHeader("retry-after", String(RETRY_AFTER_S));
    return json(res, 429, { error: "already rendering" });
  }

  // Taken before the first await, so two requests can never both get in.
  busy = true;
  let work;
  try {
    let card;
    try {
      card = validate(JSON.parse(await readBody(req)));
    } catch (err) {
      return json(res, 422, { error: err.message });
    }

    work = await mkdtemp(join(tmpdir(), "insight-video-out-"));
    const out = join(work, "video.mp4");
    const started = Date.now();
    console.log(`render: recipe ${card.recipe_id ?? "?"} "${card.headline}"`);
    await render(card, { out, remoteOnly: true });
    const video = await readFile(out);
    console.log(`render: done in ${Math.round((Date.now() - started) / 1000)}s, ${video.length} bytes`);

    res.writeHead(200, { "content-type": "video/mp4", "content-length": video.length });
    res.end(video);
  } catch (err) {
    console.error("render: failed:", err);
    if (!res.headersSent) json(res, 500, { error: String(err.message || err) });
    else res.destroy();
  } finally {
    busy = false;
    if (work) await rm(work, { recursive: true, force: true });
  }
});

server.listen(PORT, HOST, () => {
  console.log(`insight-video service on http://${HOST}:${PORT} (${TOKEN ? "token required" : "NO TOKEN SET"})`);
});

function authorized(req) {
  if (!TOKEN) return true;
  const sent = Buffer.from((req.headers.authorization || "").replace(/^Bearer\s+/i, ""));
  const want = Buffer.from(TOKEN);
  return sent.length === want.length && timingSafeEqual(sent, want);
}

function validate(card) {
  if (!card || typeof card !== "object") throw new Error("the body must be a JSON object");
  if (typeof card.headline !== "string" || card.headline.trim() === "") throw new Error("`headline` is required");
  if (typeof card.photo !== "string" || !/^https?:\/\//.test(card.photo)) throw new Error("`photo` must be an http(s) URL");
  const m = card.macros;
  const numbers = m && ["calories", "protein_g", "carbs_g", "fat_g"].every((k) => Number.isFinite(Number(m[k])));
  if (!numbers) throw new Error("`macros` needs calories, protein_g, carbs_g and fat_g");
  lines(card.ingredients, "ingredients", 40);
  lines(card.steps, "steps", 30);
  if (card.servings != null && !Number.isFinite(Number(card.servings))) throw new Error("`servings` must be a number");
  return card;
}

// Optional list of strings, at most `max` items of at most 800 characters.
function lines(list, key, max) {
  if (list == null) return;
  if (!Array.isArray(list) || !list.every((x) => typeof x === "string")) throw new Error(`\`${key}\` must be a list of strings`);
  if (list.length > max) throw new Error(`at most ${max} \`${key}\``);
  if (list.some((x) => x.length > 800)) throw new Error(`each of \`${key}\` must be at most 800 characters`);
}

function readBody(req) {
  return new Promise((ok, fail) => {
    const chunks = [];
    let size = 0;
    req.on("data", (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY) {
        fail(new Error("the body is too large"));
        req.destroy();
      } else chunks.push(chunk);
    });
    req.on("end", () => ok(Buffer.concat(chunks).toString("utf8")));
    req.on("error", fail);
  });
}

function json(res, status, body) {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
}
