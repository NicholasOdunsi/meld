import { describe, expect, it } from "vitest";
import {
  classifyWalyRequest,
  requestTypeAllowsTool,
  requestTypeBuildsScreens,
  shouldUsePatchEdit,
  WalyRequestTypeSchema,
} from "./waly-request";

describe("Waly request type", () => {
  it("names the six kinds", () => {
    expect(WalyRequestTypeSchema.options).toEqual([
      "edit_scoped", "edit_full", "variations", "create_screen", "create_flow", "document", "answer",
    ]);
  });

  it("reads a document request as a document, not screens", () => {
    expect(classifyWalyRequest("first give me a doc explaining the app")).toMatchObject({
      requestType: "document",
      variationCount: null,
    });
    expect(requestTypeBuildsScreens("document")).toBe(false);
    expect(requestTypeAllowsTool("document", "write_doc")).toBe(true);
    expect(requestTypeAllowsTool("document", "design_flow")).toBe(false);
    expect(requestTypeAllowsTool("document", "create_screen")).toBe(false);
  });

  it("reads N options as variations", () => {
    expect(classifyWalyRequest("give me 5 options")).toEqual({
      requestType: "variations",
      variationCount: 5,
      mixed: false,
    });
    expect(classifyWalyRequest("a different design in a separate screen")).toMatchObject({
      requestType: "variations",
    });
    expect(requestTypeAllowsTool("variations", "variations")).toBe(true);
    expect(requestTypeAllowsTool("variations", "edit_screen")).toBe(false);
  });

  it("routes broad restyles to a full rewrite, not a scoped patch", () => {
    expect(classifyWalyRequest("make it dark")).toMatchObject({ requestType: "edit_full" });
    expect(classifyWalyRequest("redesign this")).toMatchObject({ requestType: "edit_full" });
    expect(classifyWalyRequest("change the header")).toMatchObject({ requestType: "edit_scoped" });
    expect(shouldUsePatchEdit("edit_scoped", true)).toBe(true);
    expect(shouldUsePatchEdit("edit_full", true)).toBe(false);
    expect(shouldUsePatchEdit("variations", true)).toBe(false);
    expect(requestTypeAllowsTool("edit_full", "edit_screen")).toBe(true);
    expect(requestTypeAllowsTool("edit_full", "edit_element")).toBe(false);
  });

  it("keeps a mixed write-then-design request from collapsing to a document", () => {
    expect(classifyWalyRequest("write a doc for my picnic app. plan the whole flow first before we build").mixed).toBe(true);
    expect(classifyWalyRequest("write a doc for my picnic app, then design the screens").requestType).not.toBe("document");
  });
});
