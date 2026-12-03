#!/usr/bin/env node
// Renders the animated recipe insight card to a vertical video, from the
// command line. The HTTP service that the app calls is server.mjs.
//
//   node scripts/insight_video/render.mjs --data card.json --out reel.mp4
//   node scripts/insight_video/render.mjs --data card.json --still 6.5 --out frame.png
//   node scripts/insight_video/render.mjs --data card.json --serve      # watch it in a browser

import { readFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { HEIGHT, WIDTH, preview, render } from "./renderer.mjs";

const args = parseArgs(process.argv.slice(2));
if (!args.data || (!args.out && !args.serve)) {
  console.error("usage: render.mjs --data card.json (--out video.mp4 [--fps 30] | --still SECONDS --out frame.png | --serve)");
  process.exit(2);
}

const card = JSON.parse(await readFile(args.data, "utf8"));
const baseDir = dirname(resolve(args.data));

if (args.serve) {
  console.log(`Preview: ${await preview(card, { baseDir })}   (Ctrl-C to stop)`);
} else if (args.still !== undefined) {
  await render(card, { out: args.out, still: args.still, baseDir });
  console.log(`wrote ${args.out} (frame at ${args.still}s)`);
} else {
  const log = (line) => process.stdout.write(`\r${line}`);
  const { duration, fps } = await render(card, { out: args.out, fps: Number(args.fps || 30), baseDir, log });
  console.log(`\nwrote ${args.out} (${duration}s, ${fps} fps, ${WIDTH}x${HEIGHT})`);
}

// ── args ────────────────────────────────────────────────────────────────────
function parseArgs(list) {
  const out = {};
  for (let i = 0; i < list.length; i++) {
    if (!list[i].startsWith("--")) continue;
    const key = list[i].slice(2);
    const next = list[i + 1];
    if (next === undefined || next.startsWith("--")) out[key] = true;
    else out[key] = list[++i];
  }
  return out;
}
