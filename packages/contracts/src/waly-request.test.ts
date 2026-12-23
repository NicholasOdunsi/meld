import { describe, expect, it } from "vitest";
import {
  classifyWalyRequest,
  isDocumentRequest,
  planKeepsItsPromises,
  requestTypeBuildsScreens,
  shouldUsePatchEdit,
  WalyRequestTypeSchema,
} from "./waly-request";
import phrases from "./waly-document-phrases.json";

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
  });

  it("routes broad restyles to a full rewrite, not a scoped patch", () => {
    expect(classifyWalyRequest("make it dark")).toMatchObject({ requestType: "edit_full" });
    expect(classifyWalyRequest("redesign this")).toMatchObject({ requestType: "edit_full" });
    expect(classifyWalyRequest("change the header")).toMatchObject({ requestType: "edit_scoped" });
    expect(shouldUsePatchEdit("edit_scoped", true)).toBe(true);
    expect(shouldUsePatchEdit("edit_full", true)).toBe(false);
    expect(shouldUsePatchEdit("variations", true)).toBe(false);
  });

  it("keeps a mixed write-then-design request from collapsing to a document", () => {
    expect(classifyWalyRequest("write a doc for my picnic app. plan the whole flow first before we build").mixed).toBe(true);
    expect(classifyWalyRequest("write a doc for my picnic app, then design the screens").requestType).not.toBe("document");
  });
});

describe("classifyWalyRequest keeps ordinary requests as screen work", () => {
  it.each([
    ["add a search bar at the top", "edit_scoped"],
    ["remove the footer", "edit_scoped"],
    ["a login page with Google sign-in", "create_screen"],
    ["use a dark theme", "edit_full"],
    ["design screens based on the plan", "create_screen"],
    ["update the pricing plan card", "edit_scoped"],
    ["add a notes field to the form", "edit_scoped"],
    ["make it dark", "edit_full"],
    ["make it darker", "edit_full"],
    ["design the onboarding flow based on the plan", "create_flow"],
  ])("%j is %s, never a document or an answer", (phrase, type) => {
    expect(classifyWalyRequest(phrase).requestType).toBe(type);
  });

  it.each([
    "first give me a doc explaining the app",
    "write a doc about the checkout",
    "give me a PRD for the app",
    "update the document and call the app Orion",
  ])("%j is a document", (phrase) => {
    expect(classifyWalyRequest(phrase).requestType).toBe("document");
  });

  it("only treats a real question as an answer", () => {
    expect(classifyWalyRequest("how does the login work?").requestType).toBe("answer");
    expect(classifyWalyRequest("a settings page").requestType).toBe("create_screen");
  });
});

describe("planKeepsItsPromises", () => {
  const plan = (...steps: [tool: string, id?: string][]) => steps.map(([tool, id]) => ({ tool, id }));

  it("lets one request mix kinds of work", () => {
    expect(planKeepsItsPromises("edit_full", plan(["edit_screen", "home"], ["variations", "profile"]))).toBe(true);
    expect(planKeepsItsPromises("variations", plan(["variations", "profile"], ["edit_screen", "home"]))).toBe(true);
    expect(planKeepsItsPromises("edit_scoped", plan(["edit_screen", "login"], ["create_screen"], ["write_doc"]))).toBe(true);
    expect(planKeepsItsPromises("edit_scoped", plan(["show_site"]))).toBe(true);
  });

  it("builds screens under a document label only after a doc step", () => {
    expect(planKeepsItsPromises("document", plan(["write_doc"], ["design_flow"]))).toBe(true);
    expect(planKeepsItsPromises("document", plan(["read_doc", "plan"], ["edit_doc", "plan"], ["create_screen"]))).toBe(true);
    expect(planKeepsItsPromises("document", plan(["design_flow"], ["write_doc"]))).toBe(false);
    expect(planKeepsItsPromises("document", plan(["edit_screen", "login"], ["write_doc"]))).toBe(false);
    // Under any other label the order is the planner's own.
    expect(planKeepsItsPromises("edit_scoped", plan(["edit_screen", "login"], ["write_doc"]))).toBe(true);
    for (const tool of ["design_flow", "create_screen", "variations", "make_board", "edit_screen", "edit_element"]) {
      expect(planKeepsItsPromises("document", plan([tool, "home"]))).toBe(false);
    }
  });

  it("never edits the screen that gets the options", () => {
    expect(planKeepsItsPromises("variations", plan(["variations", "login"], ["edit_screen", "Login"]))).toBe(false);
    expect(planKeepsItsPromises("edit_full", plan(["edit_screen", "login"], ["variations", "login"]))).toBe(false);
  });

  it("changes nothing for an answer", () => {
    expect(planKeepsItsPromises("answer", plan(["say"], ["show_site"]))).toBe(true);
    expect(planKeepsItsPromises("answer", plan(["edit_screen", "home"]))).toBe(false);
    expect(planKeepsItsPromises("answer", plan(["edit_doc", "plan"]))).toBe(false);
  });
});

describe("follow-up rules", () => {
  it.each(phrases.screen)("%j is screen work, not a document", (phrase) => {
    expect(isDocumentRequest(phrase)).toBe(false);
    expect(classifyWalyRequest(phrase).requestType).not.toBe("document");
  });

  it.each(phrases.mixed)("%j is a doc and screens, not just a doc", (phrase) => {
    expect(classifyWalyRequest(phrase).requestType).not.toBe("document");
  });

  it.each(phrases.document)("%j stays a document despite its screen words", (phrase) => {
    expect(isDocumentRequest(phrase)).toBe(true);
    expect(classifyWalyRequest(phrase).requestType).toBe("document");
  });

  it("reads only clear questions as answers", () => {
    expect(classifyWalyRequest("what does this button do?").requestType).toBe("answer");
    expect(classifyWalyRequest("how do I change the header?").requestType).toBe("answer");
    expect(classifyWalyRequest("how about a darker header?").requestType).not.toBe("answer");
    expect(classifyWalyRequest("can you add a search bar?").requestType).not.toBe("answer");
    expect(classifyWalyRequest("what does this button do").requestType).not.toBe("answer");
    expect(classifyWalyRequest("can you explain how this flow works?").requestType).toBe("answer");
    expect(classifyWalyRequest("could you tell me what this screen is for?").requestType).toBe("answer");
    expect(classifyWalyRequest("can you show me where the settings live?").requestType).toBe("answer");
    expect(classifyWalyRequest("can you show me 3 options?").requestType).toBe("variations");
  });
});
