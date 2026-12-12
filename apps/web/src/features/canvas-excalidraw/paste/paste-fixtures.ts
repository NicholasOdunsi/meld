// Realistic pastes for tests: a multi-screen HTML prototype with an inline script, and a React component.
// Both lean on the characters real code has (quotes, tabs, curly quotes, dashes, emoji, template literals).

export function htmlPrototype(minimumLength: number): string {
  const screens: string[] = [];
  let length = 0;
  for (let index = 0; length < minimumLength; index++) {
    const screen = [
      `<section class="screen" id="screen-${index}" style="display:${index === 0 ? "block" : "none"}">`,
      `\t<h2>Screen ${index} — “Overview” café 🚀</h2>`,
      `\t<p class="lede">${"Track every draft, publish with one click, and keep the team in sync. ".repeat(3)}</p>`,
      `\t<button id="next-${index}" class="btn btn-primary" onclick="go(${index + 1})">Next →</button>`,
      `</section>`,
    ].join("\n");
    screens.push(screen);
    length += screen.length + 1;
  }
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Prototype</title>
<style>
  body { margin: 0; font-family: 'Inter', sans-serif; }
  .screen { padding: 24px; }
  .btn { border: 0; border-radius: 8px; padding: 8px 16px; }
</style>
</head>
<body>
${screens.join("\n")}
<script>
const screens = document.querySelectorAll('.screen');
let pub = false;
function go(i) {
  screens.forEach((s, k) => { s.style.display = k === i ? 'block' : 'none'; });
  if (i > 0 && i < screens.length) { console.log(\`screen \${i} of \${screens.length}\`); }
}
function setStatus(p) {
  pub = p;
  document.getElementById('draftbtn').style.display = pub ? '' : 'none';
}
window.go = go;
</script></body></html>
`;
}

export function reactExample(minimumLength: number): string {
  const rows: string[] = [];
  let length = 0;
  for (let index = 0; length < minimumLength; index++) {
    const row = `        <li key={${index}} className="flex items-center gap-2 rounded-lg p-2 hover:bg-slate-100"><Star className="h-4 w-4" /> Item ${index} — “fancy” <button onClick={() => setCount((c) => c + ${index})}>+{${index}}</button></li>`;
    rows.push(row);
    length += row.length + 1;
  }
  return `import React, { useState } from "react";
import { Star } from "lucide-react";

export default function App() {
  const [count, setCount] = useState(0);
  return (
    <main className="p-4">
      <h1 className="text-xl">Count {count}</h1>
      <ul>
${rows.join("\n")}
      </ul>
    </main>
  );
}
`;
}
