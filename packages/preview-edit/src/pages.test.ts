import { mkdir, mkdtemp, symlink, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { listPages } from "./pages";

async function tree(layout: Record<string, string>): Promise<string> {
  const root = await mkdtemp(path.join(os.tmpdir(), "preview-pages-"));
  for (const [rel, contents] of Object.entries(layout)) {
    const abs = path.join(root, rel);
    await mkdir(path.dirname(abs), { recursive: true });
    await writeFile(abs, contents);
  }
  return root;
}

describe("pages", () => {
  it("lists App Router pages, skipping groups and slots and rewriting dynamic and catch-all segments", async () => {
    const root = await tree({
      "app/page.tsx": "export default function P(){return null}\n",
      "app/(marketing)/page.tsx": "",
      "app/(marketing)/about/page.tsx": "",
      "app/(marketing)/@modal/login/page.tsx": "",
      "app/@slot/page.tsx": "",
      "app/blog/[id]/page.tsx": "",
      "app/docs/[...all]/page.tsx": "",
      "app/files/[[...path]]/page.tsx": "",
      "app/plain/page.js": "",
      "app/layout.tsx": "",
      "app/api/route.ts": "",
      "index.html": "<html></html>\n",
      "pages/about.tsx": "",
    });
    expect(await listPages(root)).toEqual([
      { route: "/", file: "app/(marketing)/page.tsx" },
      { route: "/", file: "app/@slot/page.tsx" },
      { route: "/", file: "app/page.tsx" },
      { route: "/about", file: "app/(marketing)/about/page.tsx" },
      { route: "/blog/:id", file: "app/blog/[id]/page.tsx" },
      { route: "/docs/*", file: "app/docs/[...all]/page.tsx" },
      { route: "/files/*", file: "app/files/[[...path]]/page.tsx" },
      { route: "/login", file: "app/(marketing)/@modal/login/page.tsx" },
      { route: "/plain", file: "app/plain/page.js" },
    ]);
  });

  it("lists src/app the same way", async () => {
    const root = await tree({
      "src/app/page.js": "",
      "src/app/(site)/blog/[id]/page.jsx": "",
      "src/app/docs/[...all]/page.ts": "",
    });
    expect(await listPages(root)).toEqual([
      { route: "/", file: "src/app/page.js" },
      { route: "/blog/:id", file: "src/app/(site)/blog/[id]/page.jsx" },
      { route: "/docs/*", file: "src/app/docs/[...all]/page.ts" },
    ]);
  });

  it("prefers app over src/app, and an empty app directory over the vite entry", async () => {
    const both = await tree({
      "app/page.tsx": "",
      "src/app/about/page.tsx": "",
    });
    expect(await listPages(both)).toEqual([{ route: "/", file: "app/page.tsx" }]);

    const empty = await tree({
      "app/layout.tsx": "",
      "index.html": "<html></html>\n",
    });
    expect(await listPages(empty)).toEqual([]);
  });

  it("lists Pages Router routes and skips _app, _document, _error, and api routes", async () => {
    const root = await tree({
      "pages/_app.tsx": "",
      "pages/_document.jsx": "",
      "pages/_error.js": "",
      "pages/api/hello.ts": "",
      "pages/api/nested/x.ts": "",
      "pages/api.tsx": "",
      "pages/index.tsx": "",
      "pages/about.tsx": "",
      "pages/blog/index.tsx": "",
      "pages/blog/[id].tsx": "",
      "pages/blog/api/post.ts": "",
      "pages/docs/[...all].js": "",
      "pages/styles.css": "",
      "pages/notes.md": "",
      "index.html": "<html></html>\n",
    });
    expect(await listPages(root)).toEqual([
      { route: "/", file: "pages/index.tsx" },
      { route: "/about", file: "pages/about.tsx" },
      { route: "/api", file: "pages/api.tsx" },
      { route: "/blog", file: "pages/blog/index.tsx" },
      { route: "/blog/:id", file: "pages/blog/[id].tsx" },
      { route: "/blog/api/post", file: "pages/blog/api/post.ts" },
      { route: "/docs/*", file: "pages/docs/[...all].js" },
    ]);
  });

  it("lists src/pages", async () => {
    const root = await tree({
      "src/pages/index.tsx": "",
      "src/pages/_app.tsx": "",
      "src/pages/api/x.ts": "",
    });
    expect(await listPages(root)).toEqual([{ route: "/", file: "src/pages/index.tsx" }]);
  });

  it("falls back to index.html, or src/main.tsx when there is no index.html", async () => {
    expect(await listPages(await tree({ "index.html": "<html></html>\n", "src/main.tsx": "export {}\n" }))).toEqual([
      { route: "/", file: "index.html" },
    ]);
    expect(await listPages(await tree({ "src/main.tsx": "export {}\n" }))).toEqual([
      { route: "/", file: "src/main.tsx" },
    ]);
    expect(await listPages(await tree({ "src/main.ts": "export {}\n", "README.md": "" }))).toEqual([]);
    expect(await listPages(await tree({}))).toEqual([]);
  });

  it("returns at most 200 pages, sorted by route", async () => {
    const layout: Record<string, string> = {};
    for (let index = 0; index < 201; index += 1) {
      layout[`app/p${String(index).padStart(3, "0")}/page.tsx`] = "";
    }
    const pages = await listPages(await tree(layout));
    expect(pages).toHaveLength(200);
    expect(pages[0]).toEqual({ route: "/p000", file: "app/p000/page.tsx" });
    expect(pages[199]).toEqual({ route: "/p199", file: "app/p199/page.tsx" });
    expect(pages.some((page) => page.route === "/p200")).toBe(false);
    expect(pages.map((page) => page.route)).toEqual([...pages.map((page) => page.route)].sort());
  });

  it("skips linked files that leave the project", async () => {
    const root = await tree({ "app/page.tsx": "export default function P(){return null}\n" });
    const outside = await mkdtemp(path.join(os.tmpdir(), "preview-pages-out-"));
    await mkdir(path.join(outside, "secret"), { recursive: true });
    await writeFile(path.join(outside, "secret/page.tsx"), "");
    await symlink(path.join(outside, "secret"), path.join(root, "app/secret"));
    await mkdir(path.join(root, "app/linked"), { recursive: true });
    await symlink(path.join(outside, "secret/page.tsx"), path.join(root, "app/linked/page.tsx"));
    expect(await listPages(root)).toEqual([{ route: "/", file: "app/page.tsx" }]);
  });
});
