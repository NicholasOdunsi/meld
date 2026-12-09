import { mkdir, mkdtemp, readFile, symlink, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { handle } from "./cli";
import { TOKEN_FILES } from "./project-styles";

async function project() {
  const root = await mkdtemp(path.join(os.tmpdir(), "preview-cli-"));
  await mkdir(path.join(root, "app"), { recursive: true });
  await writeFile(path.join(root, "app/page.tsx"), "export default function A() {\n  return <p>Hi</p>;\n}\n");
  return root;
}

describe("handle", () => {
  it("inspects", async () => {
    const root = await project();
    const reply = await handle({ op: "inspect", root, src: { file: "app/page.tsx", line: 2, column: 10 } }) as { ok: boolean; fields: { text: { value: string } } };
    expect(reply.ok).toBe(true);
    expect(reply.fields.text.value).toBe("Hi");
  });
  it("applies a tweak", async () => {
    const root = await project();
    const reply = await handle({ op: "apply", root, src: { file: "app/page.tsx", line: 2, column: 10 }, tweak: { field: "text", value: "Yo" } }) as { ok: boolean };
    expect(reply.ok).toBe(true);
  });
  it("rejects malformed requests without throwing", async () => {
    expect(await handle({ op: "delete-everything" })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle(null)).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "apply", root: "/tmp", src: { file: "a.tsx", line: 0, column: 1 }, tweak: { field: "text", value: "x" } })).toEqual({ ok: false, reason: "not-found" });
  });
  it("rejects a field that is not editable", async () => {
    const root = await project();
    expect(await handle({ op: "apply", root, src: { file: "app/page.tsx", line: 2, column: 10 }, tweak: { field: "position", value: "x" } })).toEqual({ ok: false, reason: "not-found" });
  });
});

const LIST = [
  "export default function Page() {",
  "  return (",
  "    <ul>",
  "      <li>A</li>",
  "      <li>B</li>",
  "      <li>C</li>",
  "    </ul>",
  "  );",
  "}",
  "",
].join("\n");

const MOVED = [
  "export default function Page() {",
  "  return (",
  "    <div>",
  "      <h2>Title</h2>",
  "      <section>",
  "        <p>Hi</p>",
  "      </section>",
  "    </div>",
  "  );",
  "}",
  "",
].join("\n");

async function files(page: string) {
  const root = await mkdtemp(path.join(os.tmpdir(), "preview-cli-"));
  await mkdir(path.join(root, "app"), { recursive: true });
  await writeFile(path.join(root, "app/page.tsx"), page);
  return root;
}

describe("remove, move and insert", () => {
  const li = { file: "app/page.tsx", line: 5, column: 7 };
  const heading = { file: "app/page.tsx", line: 4, column: 7 };
  const section = { file: "app/page.tsx", line: 5, column: 7 };

  it("removes an element and reports the change", async () => {
    const root = await files(LIST);
    const reply = await handle({ op: "remove", root, src: li });
    expect(reply).toMatchObject({ ok: true, changes: [{ path: "app/page.tsx", before: LIST }] });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(LIST.replace("      <li>B</li>\n", ""));
  });

  it("moves an element inside the same file", async () => {
    const root = await files(MOVED);
    const reply = await handle({ op: "move", root, src: heading, target: section, position: "inside-end" }) as { ok: boolean; changes: { after: string }[] };
    expect(reply.ok).toBe(true);
    expect(reply.changes[0]?.after).toContain("<section>\n        <p>Hi</p>\n        <h2>Title</h2>\n      </section>");
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(reply.changes[0]?.after);
  });

  it("refuses a move into another file", async () => {
    const root = await files(MOVED);
    await writeFile(path.join(root, "app/other.tsx"), MOVED);
    const reply = await handle({
      op: "move", root, src: heading, target: { ...section, file: "app/other.tsx" }, position: "after",
    });
    expect(reply).toEqual({ ok: false, reason: "other-file" });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(MOVED);
    expect(await readFile(path.join(root, "app/other.tsx"), "utf8")).toBe(MOVED);
  });

  it("refuses an element built by a map", async () => {
    const mapped = [
      "export default function Page() {",
      "  const items = [\"a\"];",
      "  return (",
      "    <ul>",
      "      {items.map((item) => (",
      "        <li key={item}>{item}</li>",
      "      ))}",
      "    </ul>",
      "  );",
      "}",
      "",
    ].join("\n");
    const root = await files(mapped);
    expect(await handle({ op: "remove", root, src: { file: "app/page.tsx", line: 6, column: 9 } })).toEqual({ ok: false, reason: "not-literal" });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(mapped);
  });

  it("inserts a plain snippet, or a Tailwind one when package.json lists tailwindcss", async () => {
    const root = await files(LIST);
    const reply = await handle({ op: "insert", root, src: li, snippet: "text", position: "after" }) as { ok: boolean };
    expect(reply.ok).toBe(true);
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toContain('style={{ fontSize: "1rem", lineHeight: "1.5rem" }}');

    for (const field of ["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"]) {
      const styled = await files(LIST);
      await writeFile(path.join(styled, "package.json"), JSON.stringify({ [field]: { tailwindcss: "4.0.0" } }));
      const inserted = await handle({ op: "insert", root: styled, src: li, snippet: "button", position: "inside-end" });
      expect(inserted).toMatchObject({ ok: true });
      const page = await readFile(path.join(styled, "app/page.tsx"), "utf8");
      expect(page).toContain('className="rounded-lg bg-black px-4 py-2 text-white"');
    }

    const named = await files(LIST);
    await writeFile(path.join(named, "package.json"), JSON.stringify({ dependencies: { "tailwindcss-animate": "1" } }));
    await handle({ op: "insert", root: named, src: li, snippet: "box", position: "after" });
    expect(await readFile(path.join(named, "app/page.tsx"), "utf8")).toContain("minHeight");
  });

  it("refuses a file outside the root", async () => {
    const root = await files(LIST);
    const src = { ...li, file: "../outside.tsx" };
    expect(await handle({ op: "remove", root, src })).toEqual({ ok: false, reason: "outside-root" });
    expect(await handle({ op: "move", root, src, target: li, position: "after" })).toEqual({ ok: false, reason: "outside-root" });
    expect(await handle({ op: "insert", root, src, snippet: "text", position: "after" })).toEqual({ ok: false, reason: "outside-root" });
    expect(await handle({ op: "move", root, src: li, target: { ...li, file: "/etc/passwd" }, position: "before" })).toEqual({ ok: false, reason: "outside-root" });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(LIST);
  });

  it("refuses a file that is too large", async () => {
    const root = await files("x".repeat(200_001));
    const src = { file: "app/page.tsx", line: 1, column: 1 };
    expect(await handle({ op: "remove", root, src })).toEqual({ ok: false, reason: "too-large" });
    expect(await handle({ op: "move", root, src, target: src, position: "after" })).toEqual({ ok: false, reason: "too-large" });
    expect(await handle({ op: "insert", root, src, snippet: "text", position: "inside-end" })).toEqual({ ok: false, reason: "too-large" });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe("x".repeat(200_001));
  });

  it("finds a fuzzy column the way apply does", async () => {
    const root = await files(LIST);
    expect((await handle({ op: "remove", root, src: { ...li, column: li.column + 1 } }) as { ok: boolean }).ok).toBe(false);
    expect((await handle({ op: "remove", root, src: { ...li, column: li.column + 1, fuzzy: true } }) as { ok: boolean }).ok).toBe(true);
  });
});

const CLASSES = [
  "export default function Page() {",
  "  return (",
  "    <main>",
  "      <p className=\"a b\">Hi</p>",
  "      <p className={cn(\"a\")}>No</p>",
  "    </main>",
  "  );",
  "}",
  "",
].join("\n");

describe("classes, tokens and pages", () => {
  const literal = { file: "app/page.tsx", line: 4, column: 7 };
  const computed = { file: "app/page.tsx", line: 5, column: 7 };

  it("reads classes and writes them back in order", async () => {
    const root = await files(CLASSES);
    expect(await handle({ op: "classes", root, src: literal })).toEqual({ ok: true, classes: ["a", "b"] });
    expect(await handle({ op: "classes", root, src: computed })).toEqual({ ok: false, reason: "not-literal" });
    const reply = await handle({ op: "setClasses", root, src: literal, classes: ["z", "a"] });
    expect(reply).toMatchObject({ ok: true, changes: [{ path: "app/page.tsx", before: CLASSES }] });
    const after = CLASSES.replace('className="a b"', 'className="z a"');
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(after);
    expect(await handle({ op: "classes", root, src: literal })).toEqual({ ok: true, classes: ["z", "a"] });
    expect(await handle({ op: "setClasses", root, src: computed, classes: ["z"] })).toEqual({ ok: false, reason: "not-literal" });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(after);
  });

  it("rejects a class list that does not match the request shape", async () => {
    const root = await files(CLASSES);
    const before = await readFile(path.join(root, "app/page.tsx"), "utf8");
    for (const bad of ["a b", "a\"b", "a'b", "a`b", "a{b", "a}b", "a<b", "a>b", ""]) {
      expect(await handle({ op: "setClasses", root, src: literal, classes: [bad] })).toEqual({ ok: false, reason: "not-found" });
    }
    expect(await handle({ op: "setClasses", root, src: literal, classes: ["a".repeat(81)] })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "setClasses", root, src: literal, classes: Array.from({ length: 61 }, (_, index) => `c${index}`) })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "classes", root, src: literal, extra: true })).toEqual({ ok: false, reason: "not-found" });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toBe(before);

    const sixty = Array.from({ length: 60 }, (_, index) => `c${index}`);
    expect((await handle({ op: "setClasses", root, src: literal, classes: sixty }) as { ok: boolean }).ok).toBe(true);
    expect(await handle({ op: "setClasses", root, src: literal, classes: [...sixty, "extra"] })).toEqual({ ok: false, reason: "not-found" });
    expect(await readFile(path.join(root, "app/page.tsx"), "utf8")).toContain(`className="${sixty.join(" ")}"`);
  });

  it("refuses a class edit outside the root or in a file that is too large", async () => {
    const root = await files(CLASSES);
    const src = { ...literal, file: "../outside.tsx" };
    expect(await handle({ op: "classes", root, src })).toEqual({ ok: false, reason: "outside-root" });
    expect(await handle({ op: "setClasses", root, src, classes: ["a"] })).toEqual({ ok: false, reason: "outside-root" });
    const huge = await files("x".repeat(200_001));
    const big = { file: "app/page.tsx", line: 1, column: 1 };
    expect(await handle({ op: "classes", root: huge, src: big })).toEqual({ ok: false, reason: "too-large" });
    expect(await handle({ op: "setClasses", root: huge, src: big, classes: ["a"] })).toEqual({ ok: false, reason: "too-large" });
    expect(await readFile(path.join(huge, "app/page.tsx"), "utf8")).toBe("x".repeat(200_001));
  });

  it("reads and rewrites each stylesheet candidate", async () => {
    for (const file of TOKEN_FILES) {
      const root = await mkdtemp(path.join(os.tmpdir(), "preview-cli-"));
      const css = ":root { --brand: #123; }\n";
      await mkdir(path.dirname(path.join(root, file)), { recursive: true });
      await writeFile(path.join(root, file), css);
      expect(await handle({ op: "tokens", root })).toEqual({
        ok: true,
        tokens: [{ name: "--brand", value: "#123", kind: "colour", file }],
      });
      const reply = await handle({ op: "setToken", root, name: "--brand", value: "#abc" });
      expect(reply).toMatchObject({ ok: true, changes: [{ path: file, before: css }] });
      expect(await readFile(path.join(root, file), "utf8")).toBe(":root { --brand: #abc; }\n");
    }
  });

  it("rewrites the first declaration of a token and leaves later files alone", async () => {
    const root = await files(CLASSES);
    await mkdir(path.join(root, "src"), { recursive: true });
    const first = ":root {\n  --brand: #111;\n  --only-first: 1px;\n}\n";
    const second = ":root {\n  --brand: #222;\n  --only-second: 2px;\n}\n";
    await writeFile(path.join(root, "app/globals.css"), first);
    await writeFile(path.join(root, "src/index.css"), second);
    expect(await handle({ op: "tokens", root })).toEqual({
      ok: true,
      tokens: [
        { name: "--brand", value: "#111", kind: "colour", file: "app/globals.css" },
        { name: "--only-first", value: "1px", kind: "other", file: "app/globals.css" },
        { name: "--brand", value: "#222", kind: "colour", file: "src/index.css" },
        { name: "--only-second", value: "2px", kind: "other", file: "src/index.css" },
      ],
    });
    const updated = await handle({ op: "setToken", root, name: "--brand", value: "#abc" });
    expect(updated).toMatchObject({ ok: true, changes: [{ path: "app/globals.css", before: first }] });
    expect(await readFile(path.join(root, "app/globals.css"), "utf8")).toBe(first.replace("#111", "#abc"));
    expect(await readFile(path.join(root, "src/index.css"), "utf8")).toBe(second);
  });

  it("rejects a token name or value that does not match the request shape", async () => {
    const root = await files(CLASSES);
    const css = ":root { --brand: #111; }\n";
    await writeFile(path.join(root, "app/globals.css"), css);
    expect(await handle({ op: "setToken", root, name: "brand", value: "#fff" })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "setToken", root, name: "--", value: "#fff" })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "setToken", root, name: "--" + "a".repeat(61), value: "#fff" })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "setToken", root, name: "--brand", value: "red; blue" })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "setToken", root, name: "--brand", value: "{#fff}" })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "setToken", root, name: "--brand", value: "a}" })).toEqual({ ok: false, reason: "not-found" });
    expect(await handle({ op: "setToken", root, name: "--brand", value: "a".repeat(201) })).toEqual({ ok: false, reason: "not-found" });
    expect(await readFile(path.join(root, "app/globals.css"), "utf8")).toBe(css);
    const value = "a".repeat(200);
    expect((await handle({ op: "setToken", root, name: "--brand", value }) as { ok: boolean }).ok).toBe(true);
    expect(await readFile(path.join(root, "app/globals.css"), "utf8")).toBe(`:root { --brand: ${value}; }\n`);
  });

  it("reports no-tokens when no stylesheet declares any", async () => {
    const root = await files(CLASSES);
    expect(await handle({ op: "tokens", root })).toEqual({ ok: false, reason: "no-tokens" });
    await writeFile(path.join(root, "app/globals.css"), "body { color: red; }\n");
    expect(await handle({ op: "tokens", root })).toEqual({ ok: false, reason: "no-tokens" });
    expect(await handle({ op: "setToken", root, name: "--brand", value: "#fff" })).toEqual({ ok: false, reason: "no-tokens" });
    expect(await readFile(path.join(root, "app/globals.css"), "utf8")).toBe("body { color: red; }\n");
  });

  it("does not follow a stylesheet out of the root or into node_modules", async () => {
    const root = await files(CLASSES);
    const outside = await mkdtemp(path.join(os.tmpdir(), "preview-cli-out-"));
    const escaped = ":root { --color: #111; }\n";
    await writeFile(path.join(outside, "globals.css"), escaped);
    await symlink(path.join(outside, "globals.css"), path.join(root, "app/globals.css"));
    expect(await handle({ op: "tokens", root })).toEqual({ ok: false, reason: "no-tokens" });
    expect(await handle({ op: "setToken", root, name: "--color", value: "#abc" })).toEqual({ ok: false, reason: "no-tokens" });
    expect(await readFile(path.join(outside, "globals.css"), "utf8")).toBe(escaped);

    const linked = await files(CLASSES);
    await mkdir(path.join(linked, "node_modules/pkg"), { recursive: true });
    const hidden = ":root { --brand: #111; }\n";
    await writeFile(path.join(linked, "node_modules/pkg/globals.css"), hidden);
    await symlink(path.join(linked, "node_modules/pkg/globals.css"), path.join(linked, "app/globals.css"));
    expect(await handle({ op: "setToken", root: linked, name: "--brand", value: "#abc" })).toEqual({ ok: false, reason: "no-tokens" });
    expect(await readFile(path.join(linked, "node_modules/pkg/globals.css"), "utf8")).toBe(hidden);
  });

  it("refuses a stylesheet that is too large", async () => {
    const root = await files(CLASSES);
    await mkdir(path.join(root, "src"), { recursive: true });
    await writeFile(path.join(root, "app/globals.css"), "x".repeat(200_001));
    const later = ":root { --color: #fff; }\n";
    await writeFile(path.join(root, "src/index.css"), later);
    expect(await handle({ op: "tokens", root })).toEqual({ ok: false, reason: "too-large" });
    expect(await handle({ op: "setToken", root, name: "--color", value: "#abc" })).toEqual({ ok: false, reason: "too-large" });
    expect(await readFile(path.join(root, "src/index.css"), "utf8")).toBe(later);
  });

  it("lists pages and falls back to the vite entry", async () => {
    const root = await files(CLASSES);
    await mkdir(path.join(root, "app/about"), { recursive: true });
    await writeFile(path.join(root, "app/about/page.tsx"), "export default function About(){return <p/>}\n");
    expect(await handle({ op: "pages", root })).toEqual({
      ok: true,
      pages: [
        { route: "/", file: "app/page.tsx" },
        { route: "/about", file: "app/about/page.tsx" },
      ],
    });

    const html = await mkdtemp(path.join(os.tmpdir(), "preview-cli-"));
    await writeFile(path.join(html, "index.html"), "<!doctype html>\n");
    expect(await handle({ op: "pages", root: html })).toEqual({ ok: true, pages: [{ route: "/", file: "index.html" }] });

    const vite = await mkdtemp(path.join(os.tmpdir(), "preview-cli-"));
    await mkdir(path.join(vite, "src"));
    await writeFile(path.join(vite, "src/main.tsx"), "export {}\n");
    expect(await handle({ op: "pages", root: vite })).toEqual({ ok: true, pages: [{ route: "/", file: "src/main.tsx" }] });
  });
});
