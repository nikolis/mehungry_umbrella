// The renderer behind render.mjs (command line) and server.mjs (HTTP service):
// turns a card (see docs/growth/insight_video.md) into a vertical video by
// stepping template.html frame by frame in headless Chrome and piping the
// screenshots into ffmpeg.
//
// No npm packages: Chrome is driven over the DevTools protocol with Node's
// built-in WebSocket (Node 22+). Needs `google-chrome` (or CHROME=/path) and
// `ffmpeg` on PATH.

import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, extname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const FONTS = resolve(HERE, "../../apps/mehungry_web/priv/static/fonts");
export const WIDTH = 1080;
export const HEIGHT = 1920;

/**
 * Render `card` to `out`.
 *
 *   still:   seconds into the clip → writes one PNG instead of a video
 *   fps:     frames per second (default 30)
 *   baseDir: folder a relative `card.photo` path is read from
 *   remoteOnly: refuse a `card.photo` that is not an http(s) URL (the HTTP
 *            service sets this, so a caller can never read local files)
 *   log:     progress callback (default: none)
 *
 * Returns `{ duration, fps }` (or `{ still }`).
 */
export async function render(card, { out, still, fps = 30, baseDir = process.cwd(), remoteOnly = false, log = () => {} } = {}) {
  const photo = await loadPhoto(card.photo, baseDir, remoteOnly);
  const pageCard = { ...card, photo: "/photo" };
  const server = await serve(pageCard, photo);
  const base = `http://127.0.0.1:${server.address().port}`;
  const work = await mkdtemp(join(tmpdir(), "insight-video-"));
  let chrome;
  try {
    chrome = await startChrome(work);
    const page = await openPage(chrome.wsUrl, `${base}/template.html`);
    const { duration } = await page.eval(`init(${JSON.stringify(pageCard)})`);

    if (still !== undefined) {
      await page.eval(`seek(${Number(still)})`);
      await writeFile(out, await page.screenshot("png"));
      return { still: Number(still) };
    }
    await record(page, duration, fps, out, log);
    return { duration, fps };
  } finally {
    if (chrome) {
      // Chrome keeps writing to its profile until it has exited.
      const gone = new Promise((ok) => chrome.proc.once("exit", ok));
      chrome.proc.kill();
      await gone;
    }
    server.close();
    await rm(work, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
}

/** Serve the card for watching in a browser; returns the preview URL. */
export async function preview(card, { baseDir = process.cwd() } = {}) {
  const photo = await loadPhoto(card.photo, baseDir);
  const server = await serve({ ...card, photo: "/photo" }, photo);
  return `http://127.0.0.1:${server.address().port}/template.html?preview`;
}

// ── recording ───────────────────────────────────────────────────────────────


async function record(page, duration, fps, out, log) {
  const ffmpeg = spawn(
    "ffmpeg",
    [
      "-y", "-loglevel", "error",
      "-f", "image2pipe", "-framerate", String(fps), "-c:v", "mjpeg", "-i", "-",
      // A silent stereo track: some networks refuse or mishandle a video with
      // no audio stream at all. `-shortest` ends it with the last frame.
      "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
      "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-pix_fmt", "yuv420p",
      "-c:a", "aac", "-b:a", "128k", "-shortest",
      "-movflags", "+faststart", out,
    ],
    { stdio: ["pipe", "inherit", "inherit"] },
  );
  const finished = new Promise((ok, fail) => {
    ffmpeg.on("error", fail);
    ffmpeg.on("close", (code) => (code === 0 ? ok() : fail(new Error(`ffmpeg exited with ${code}`))));
  });

  // A frame the template reports as still (nothing moved since the previous
  // one: the holds between animations) reuses the previous screenshot.
  const frames = Math.round(duration * fps);
  let frame = null, shots = 0;
  for (let i = 0; i < frames; i++) {
    const prev = i === 0 ? "undefined" : String((i - 1) / fps);
    const { still } = await page.eval(`seek(${i / fps}, ${prev})`);
    if (!still || !frame) {
      frame = await page.screenshot();
      shots++;
    }
    if (!ffmpeg.stdin.write(frame)) await new Promise((r) => ffmpeg.stdin.once("drain", r));
    if (i % fps === 0) log(`frame ${i}/${frames}`);
  }
  log(`frame ${frames}/${frames} (${duration.toFixed(1)} s, ${shots} screenshots)`);
  ffmpeg.stdin.end();
  await finished;
}

// ── local server: template, brand fonts, the photo, the card data ───────────

async function loadPhoto(src, baseDir, remoteOnly = false) {
  if (!src) throw new Error("the card needs a `photo` (URL or file path)");
  if (remoteOnly && !/^https?:\/\//.test(src)) throw new Error("`photo` must be an http(s) URL");
  if (/^https?:\/\//.test(src)) {
    const res = await fetch(src);
    if (!res.ok) throw new Error(`photo download failed: ${res.status} ${src}`);
    return { body: Buffer.from(await res.arrayBuffer()), type: res.headers.get("content-type") || "image/jpeg" };
  }
  const types = { ".png": "image/png", ".webp": "image/webp", ".jpg": "image/jpeg", ".jpeg": "image/jpeg" };
  return { body: await readFile(resolve(baseDir, src)), type: types[extname(src).toLowerCase()] || "image/jpeg" };
}

function serve(cardData, photoFile) {
  const server = createServer(async (req, res) => {
    const path = new URL(req.url, "http://x").pathname;
    try {
      if (path === "/template.html") return send(res, "text/html; charset=utf-8", await readFile(join(HERE, "template.html")));
      if (path === "/photo") return send(res, photoFile.type, photoFile.body);
      if (path === "/card.json") return send(res, "application/json", JSON.stringify(cardData));
      const font = path.match(/^\/fonts\/([\w.-]+\.woff2)$/);
      if (font) return send(res, "font/woff2", await readFile(join(FONTS, font[1])));
      res.writeHead(404).end();
    } catch (err) {
      res.writeHead(500).end(String(err));
    }
  });
  return new Promise((ok) => server.listen(0, "127.0.0.1", () => ok(server)));
}

function send(res, type, body) {
  res.writeHead(200, { "content-type": type, "cache-control": "no-store" });
  res.end(body);
}

// ── headless Chrome over the DevTools protocol ──────────────────────────────

function startChrome(profileDir) {
  const proc = spawn(
    process.env.CHROME || "google-chrome",
    [
      "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profileDir}`,
      `--window-size=${WIDTH},${HEIGHT}`, "--force-device-scale-factor=1",
      "--hide-scrollbars", "--no-first-run", "--no-default-browser-check", "--disable-gpu",
      "about:blank",
    ],
    { stdio: ["ignore", "ignore", "pipe"] },
  );
  return new Promise((ok, fail) => {
    let log = "";
    const timer = setTimeout(() => fail(new Error("Chrome did not start:\n" + log)), 20000);
    proc.on("error", fail);
    proc.stderr.on("data", (chunk) => {
      log += chunk;
      const found = log.match(/DevTools listening on (ws:\/\/\S+)/);
      if (found) {
        clearTimeout(timer);
        ok({ proc, wsUrl: found[1] });
      }
    });
  });
}

async function openPage(wsUrl, url) {
  const ws = new WebSocket(wsUrl);
  await new Promise((ok, fail) => {
    ws.onopen = ok;
    ws.onerror = () => fail(new Error("could not connect to Chrome"));
  });

  let nextId = 1;
  const pending = new Map();
  const waiters = [];
  ws.onmessage = (event) => {
    const msg = JSON.parse(event.data);
    if (msg.id && pending.has(msg.id)) {
      const { ok, fail } = pending.get(msg.id);
      pending.delete(msg.id);
      msg.error ? fail(new Error(msg.error.message)) : ok(msg.result);
    } else if (msg.method) {
      const i = waiters.findIndex((w) => w.method === msg.method);
      if (i >= 0) waiters.splice(i, 1)[0].ok(msg.params);
    }
  };
  const send = (method, params = {}, sessionId) =>
    new Promise((ok, fail) => {
      const id = nextId++;
      pending.set(id, { ok, fail });
      ws.send(JSON.stringify({ id, method, params, sessionId }));
    });
  const once = (method) => new Promise((ok) => waiters.push({ method, ok }));

  const { targetId } = await send("Target.createTarget", { url: "about:blank" });
  const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
  const cmd = (method, params) => send(method, params, sessionId);

  await cmd("Page.enable");
  await cmd("Emulation.setDeviceMetricsOverride", { width: WIDTH, height: HEIGHT, deviceScaleFactor: 1, mobile: false });
  const loaded = once("Page.loadEventFired");
  await cmd("Page.navigate", { url });
  await loaded;

  return {
    async eval(expression) {
      const { result, exceptionDetails } = await cmd("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
      if (exceptionDetails) {
        throw new Error("page error: " + (exceptionDetails.exception?.description || exceptionDetails.text));
      }
      return result.value;
    },
    // Video frames are JPEG (much cheaper to encode than PNG, and x264 re-encodes
    // them anyway); a single still is PNG.
    async screenshot(format = "jpeg") {
      const params = format === "jpeg" ? { format, quality: 92 } : { format };
      const { data } = await cmd("Page.captureScreenshot", params);
      return Buffer.from(data, "base64");
    },
  };
}
