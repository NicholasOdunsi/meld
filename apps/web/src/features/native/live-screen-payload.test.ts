import { describe, expect, it } from "vitest";
import { LiveScreenRecordSchema, toLiveRead } from "./live-screen-payload";

// Shaped like a real legacy response from GET /api/rooms/:roomId/live-screen/:screenId.
const legacy = {
  status: "ok",
  versionId: "080c157c-ec6a-4e11-9e3f-995442f95776",
  screenId: "1f82bd2b-250d-47af-bacb-6d4af1ba5739",
  legacy: true,
  name: "Name Your Picnic",
  formFactor: "mobile",
  preview: {
    markup: "<section><button data-meld-action=\"continue-name\">Continue</button></section>",
    styles: ".cta{color:red}",
    script: null,
    actions: [{ id: "continue-name", label: "Continue", targetScreenId: "4beab4b6-9523-48a3-96fe-9172bbde7fae", targetScreenKey: "choose-date-time" }],
  },
  layout: null,
};

describe("LiveScreenRecordSchema", () => {
  it("parses a real legacy response instead of throwing", () => {
    const parsed = LiveScreenRecordSchema.safeParse(legacy);
    expect(parsed.success).toBe(true);
  });

  it("parses a source response and the absent and error replies", () => {
    const source = {
      status: "ok", versionId: legacy.versionId, screenId: legacy.screenId, legacy: false,
      source: { kind: "html", entry: "index.html", files: { "index.html": "<p>Hi</p>" } },
    };
    expect(LiveScreenRecordSchema.safeParse(source).success).toBe(true);
    expect(LiveScreenRecordSchema.safeParse({ status: "absent" }).success).toBe(true);
    expect(LiveScreenRecordSchema.safeParse({ status: "error" }).success).toBe(true);
  });

  it("builds an openable html source from the legacy response", () => {
    const parsed = LiveScreenRecordSchema.parse(legacy);
    const read = toLiveRead(parsed, ":root{}");
    expect(read.status).toBe("ok");
    if (read.status === "ok") expect(read.source.files["index.html"]).toContain("Continue");
  });
});
