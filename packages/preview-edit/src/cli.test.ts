import { mkdir, mkdtemp, readFile, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { handle } from "./cli";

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
