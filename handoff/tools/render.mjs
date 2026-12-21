// Builds standalone HTML for every canvas artboard and screenshots it.
// Usage: node render.mjs <canvasProjectDir> <packageDesignDir>
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { chromium } = require("playwright");

const [src, out] = process.argv.slice(2);
const canvas = JSON.parse(fs.readFileSync(path.join(src, "canvas.json"), "utf8"));
const sectionOf = (name) =>
  name === "Main.dc.html" || name.startsWith("Onboarding-") ? "onboarding"
  : name.startsWith("Agents-") ? "agents"
  : name.startsWith("Workspaces-") ? "workspaces"
  : name.startsWith("DuoClosed-") ? "duo-closed" : "duo-opened";

const manifest = [];
const browser = await chromium.launch();
let i = 0;
for (const name of canvas.order) {
  i += 1;
  const board = canvas.boards[name];
  const raw = fs.readFileSync(path.join(src, name), "utf8");
  const start = raw.indexOf("</helmet>") + "</helmet>".length;
  const end = raw.indexOf("</x-dc>");
  const body = raw.slice(start, end).trim()
    .replaceAll("ds/coderbranddesignsystem_907b27/assets/logos/", "../assets/logos/")
    .replace(/href="([A-Za-z-]+)\.dc\.html"/g, (_, n) => `href="${n === "Main" ? "Onboarding-Welcome" : n}.html"`);
  const id = name === "Main.dc.html" ? "Onboarding-Welcome" : name.replace(".dc.html", "");
  const title = (raw.match(/<title>([^<]*)<\/title>/) || [])[1] || id;
  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=${board.w}">
<title>${title}</title>
<link href="https://fonts.googleapis.com/css2?family=Geist:wght@400;500;600;700&family=Geist+Mono:wght@400;500&display=swap" rel="stylesheet">
<link rel="stylesheet" href="../kit/colors_and_type.css">
<link rel="stylesheet" href="../kit/ios.css">
<style>html, body { margin: 0; background: #000; }</style>
</head>
<body>
${body}
</body>
</html>
`;
  const htmlPath = path.join(out, "html", `${id}.html`);
  fs.writeFileSync(htmlPath, html);
  const png = `${String(i).padStart(2, "0")}-${id}.png`;
  const page = await browser.newPage({ viewport: { width: board.w, height: board.h }, deviceScaleFactor: 2 });
  await page.goto("file://" + htmlPath, { waitUntil: "networkidle" });
  await page.evaluate(() => document.fonts.ready);
  await page.addStyleTag({ content: ".k-spin { animation: none !important; }" });
  await page.screenshot({ path: path.join(out, "screens", png), clip: { x: 0, y: 0, width: board.w, height: board.h } });
  const overflow = await page.evaluate(() => {
    const root = document.querySelector(".k-screen");
    const r = root.getBoundingClientRect();
    const bad = [];
    for (const el of root.querySelectorAll("*")) {
      if (el.scrollWidth > el.clientWidth + 1 && getComputedStyle(el).overflowX === "visible" && el.clientWidth > 0) bad.push(el.className || el.tagName);
    }
    return { fonts: [...document.fonts].filter((f) => f.status === "loaded").map((f) => f.family + " " + f.weight), bad: [...new Set(bad)].slice(0, 6), h: r.height };
  });
  await page.close();
  manifest.push({ order: i, id, section: sectionOf(name), title: board.title, canvasFile: name, html: `html/${id}.html`, png: `screens/${png}`, width: board.w, height: board.h });
  console.log(png, overflow.bad.length ? "overflow:" + overflow.bad.join(" | ") : "", i === 1 ? "fonts: " + [...new Set(overflow.fonts)].join(", ") : "");
}
await browser.close();
fs.writeFileSync(path.join(out, "screens.json"), JSON.stringify(manifest, null, 2) + "\n");
