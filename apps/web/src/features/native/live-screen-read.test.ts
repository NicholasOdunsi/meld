import { beforeEach, describe, expect, it, vi } from "vitest";
import { buildFramePreviewDoc } from "@/features/canvas/screen-preview-doc";
import { previewChromeCss } from "@/features/canvas-next/preview-theme";
import type { CanvasScreen } from "@/features/design/canvas-screen-reader";
import { toLiveRead, type LiveScreenRecord } from "./live-screen-payload";

const mocks = vi.hoisted(() => ({ createClient: vi.fn() }));
vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));

import { readLiveScreen } from "./live-screen-read";

const ROOM = "e4000000-0000-4000-8000-000000000001";
const SCREEN = "e5000000-0000-4000-8000-000000000001";
const VERSION = "e6000000-0000-4000-8000-000000000001";
const source = { kind: "react" as const, files: { "App.tsx": "export default () => <main/>" }, entry: "App.tsx" };

function chain(result: { data: unknown; error: { message: string } | null }) {
  const query: Record<string, unknown> = {};
  for (const name of ["select", "eq", "is"]) query[name] = vi.fn(() => query);
  query.maybeSingle = vi.fn(async () => result);
  query.then = (resolve: (value: unknown) => void) => resolve(result);
  return query;
}

const screenRow = {
  id: SCREEN, name: "Welcome", state: "built", current_version_id: VERSION, form_factor: "mobile", layout_id: null,
};

beforeEach(() => vi.clearAllMocks());

describe("readLiveScreen", () => {
  it("reads a versioned screen once and returns its source and version", async () => {
    const tables: string[] = [];
    const versions = chain({
      data: {
        id: VERSION, screen_id: SCREEN, source_kind: "react", files: source.files, entry: "App.tsx",
        markup: null, styles: null, script: null, actions_json: null,
      },
      error: null,
    });
    mocks.createClient.mockResolvedValue({
      rpc: vi.fn(),
      from: vi.fn((table: string) => {
        tables.push(table);
        return table === "design_screens" ? chain({ data: screenRow, error: null }) : versions;
      }),
    });
    await expect(readLiveScreen(ROOM, `ds-${SCREEN}`)).resolves.toEqual({
      status: "ok", versionId: VERSION, screenId: SCREEN, legacy: false, source,
    });
    expect(tables).toEqual(["design_screens", "design_screen_versions"]);
    expect(versions.maybeSingle).toHaveBeenCalledTimes(1);
  });

  it("reads a legacy screen once, including the markup, and does not read the version again", async () => {
    const tables: string[] = [];
    const versions = chain({
      data: {
        id: VERSION, screen_id: SCREEN, source_kind: "legacy", files: null, entry: null,
        markup: "<main>Hello</main>", styles: "main{}", script: null,
        actions_json: [{ id: "go", label: "Go", targetScreenKey: "next", targetScreenId: null }],
      },
      error: null,
    });
    const screens = [
      chain({ data: screenRow, error: null }),
      chain({ data: [{ id: SCREEN, screen_key: "welcome" }, { id: "e5000000-0000-4000-8000-000000000002", screen_key: "next" }], error: null }),
    ];
    let screenCalls = 0;
    mocks.createClient.mockResolvedValue({
      rpc: vi.fn(),
      from: vi.fn((table: string) => {
        tables.push(table);
        if (table === "design_screen_versions") return versions;
        return screens[screenCalls++] ?? screens[0];
      }),
    });
    const record = await readLiveScreen(ROOM, `ds-${SCREEN}`);
    expect(record).toMatchObject({
      status: "ok", versionId: VERSION, screenId: SCREEN, legacy: true,
      preview: { markup: "<main>Hello</main>", styles: "main{}" },
    });
    if (record.status === "ok" && record.legacy) {
      expect(record.preview.actions[0]).toMatchObject({ id: "go", targetScreenId: "e5000000-0000-4000-8000-000000000002" });
    }
    expect(tables.filter((table) => table === "design_screen_versions")).toEqual(["design_screen_versions"]);
    expect(versions.maybeSingle).toHaveBeenCalledTimes(1);
  });

  it("treats a missing conversion as absent and a failed conversion as an error, without reading a screen", async () => {
    const from = vi.fn();
    const rpc = vi.fn()
      .mockResolvedValueOnce({ data: null, error: null })
      .mockResolvedValueOnce({ data: null, error: { message: "no" } });
    mocks.createClient.mockResolvedValue({ rpc, from });
    await expect(readLiveScreen(ROOM, "welcome")).resolves.toEqual({ status: "absent" });
    await expect(readLiveScreen(ROOM, "welcome")).resolves.toEqual({ status: "error" });
    expect(from).not.toHaveBeenCalled();
  });
});

describe("toLiveRead", () => {
  it("builds legacy html the same way the preview document is built", () => {
    const record = {
      status: "ok" as const,
      versionId: VERSION,
      screenId: SCREEN,
      legacy: true as const,
      name: "Welcome",
      formFactor: "mobile" as const,
      preview: { markup: "<main>Hello</main>", styles: "main{}", script: null, actions: [] },
      layout: null,
    } satisfies LiveScreenRecord;
    const theme = ":root { --color-text-primary: CanvasText; }";
    const screen: CanvasScreen = {
      id: SCREEN, name: "Welcome", canvasX: 0, canvasY: 0, flowNodeId: null, state: "built",
      screenKey: null, formFactor: "mobile", preview: record.preview, layout: null, layoutKey: null, layoutName: null,
    };
    const html = buildFramePreviewDoc(screen, theme, previewChromeCss);
    expect(toLiveRead(record, theme, previewChromeCss)).toEqual({
      status: "ok", versionId: VERSION, screenId: SCREEN, legacy: true,
      source: { kind: "html", entry: "index.html", files: { "index.html": html } },
    });
  });
});
