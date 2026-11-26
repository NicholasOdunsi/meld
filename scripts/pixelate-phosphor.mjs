// Turns Phosphor icons (bold weight) into pixel icons on a 16×16 grid.
// Usage: node scripts/pixelate-phosphor.mjs <phosphor assets/bold dir> <out.json> [grid=16] name...
// Output: { name: "<svg path d>" } with one 1×1 square per lit pixel (viewBox 0 0 <grid> <grid>).
import { chromium } from '@playwright/test';
import fs from 'node:fs';

const [dir, out, gridArg, ...names] = process.argv.slice(2);
const grid = Number(gridArg) || 16;
const svgs = Object.fromEntries(names.map((n) => [n, fs.readFileSync(`${dir}/${n}-bold.svg`, 'utf8')]));
const browser = await chromium.launch();
const page = await browser.newPage();
const result = await page.evaluate(async ({ svgs, grid }) => {
  const icons = {};
  for (const [name, svg] of Object.entries(svgs)) {
    const sized = svg.replace(/fill="currentColor"/g, 'fill="black"').replace('<svg', '<svg width="256" height="256"');
    const img = new Image();
    await new Promise((done) => { img.onload = done; img.onerror = done; img.src = 'data:image/svg+xml;base64,' + btoa(sized); });
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = grid;
    const ctx = canvas.getContext('2d');
    ctx.imageSmoothingQuality = 'high';
    ctx.drawImage(img, 0, 0, grid, grid);
    const alpha = ctx.getImageData(0, 0, grid, grid).data;
    let d = '';
    for (let y = 0; y < grid; y++) for (let x = 0; x < grid; x++) if (alpha[(y * grid + x) * 4 + 3] > 110) d += `M${x} ${y}h1v1h-1z`;
    icons[name] = d;
  }
  return icons;
}, { svgs, grid });
fs.writeFileSync(out, JSON.stringify(result, null, 1));
await browser.close();
console.log(`${Object.keys(result).length} icons → ${out}`);
