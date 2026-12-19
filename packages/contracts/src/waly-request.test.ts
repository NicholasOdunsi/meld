import { describe, expect, it } from "vitest";
import {
  classifyWalyRequest,
  requestTypeAllowsTool,
  requestTypeBuildsScreens,
  WalyRequestTypeSchema,
} from "./waly-request";

describe("Waly request type", () => {
  it("names the six kinds", () => {
    expect(WalyRequestTypeSchema.options).toEqual([
      "edit_scoped", "variations", "create_screen", "create_flow", "document", "answer",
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

  it("keeps a mixed write-then-design request from collapsing to a document", () => {
    expect(classifyWalyRequest("write a doc for my picnic app. plan the whole flow first before we build").mixed).toBe(true);
    expect(classifyWalyRequest("write a doc for my picnic app, then design the screens").requestType).not.toBe("document");
  });
});
