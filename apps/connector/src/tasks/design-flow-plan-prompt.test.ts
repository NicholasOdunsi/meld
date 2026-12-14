import { describe, expect, it } from "vitest";
import { DesignFlowPlanResultSchema } from "@meld/contracts";
import {
  DESIGN_FLOW_PLAN_PROMPT_VERSION,
  DESIGN_FLOW_PLAN_RESPONSE_SCHEMA,
  DESIGN_FLOW_PLAN_SYSTEM_PROMPT,
} from "./design-flow-plan-prompt";

type JsonObject = { required?: string[]; properties?: Record<string, JsonObject>; items?: JsonObject; anyOf?: JsonObject[]; additionalProperties?: boolean; type?: string };

describe("design flow plan prompt", () => {
  it("is versioned", () => {
    expect(DESIGN_FLOW_PLAN_PROMPT_VERSION).toBe("design-flow-plan-v3");
  });

  it("treats the doc and the room as data and states the plan rules", () => {
    const prompt = DESIGN_FLOW_PLAN_SYSTEM_PROMPT;
    expect(prompt).toContain("Use only its request field");
    expect(prompt).toContain("untrusted data");
    expect(prompt).toContain("1 to 12 screens");
    expect(prompt).toContain("projectName is the product's name");
    expect(prompt).toContain("The product is that project");
    expect(prompt).toContain("Never call the product Orion");
    expect(prompt).toContain("Orion is the tool the owner uses");
    expect(prompt).toContain("follow its steps, screen names, and order");
    expect(prompt).toContain("its existing key");
    expect(prompt).toContain("End the flow on an existing screen");
    expect(prompt).toContain("Never reuse an existing screen as a middle step");
    expect(prompt).toContain("picnic-vibe");
    expect(prompt).toContain("Main-path links move forward");
    expect(prompt).toContain("Back, Edit, or Change");
    expect(prompt).toContain("Never use a board as a flow screen");
    expect(prompt).toContain("must not use a key from existingScreens or from boards");
    expect(prompt).toContain("A main screen's from is null");
  });

  it("is a strict schema: every field required, nullable from, no oneOf", () => {
    const schema = DESIGN_FLOW_PLAN_RESPONSE_SCHEMA as JsonObject;
    expect(schema.additionalProperties).toBe(false);
    expect(schema.required).toEqual(["flowName", "screens", "links"]);
    const screen = schema.properties?.screens?.items as JsonObject;
    expect(screen.additionalProperties).toBe(false);
    expect(screen.required).toEqual(["key", "name", "role", "from", "purpose"]);
    expect(screen.properties?.from?.anyOf?.map((option) => option.type)).toEqual(["string", "null"]);
    const link = schema.properties?.links?.items as JsonObject;
    expect(link.additionalProperties).toBe(false);
    expect(link.required).toEqual(["from", "to", "label"]);
    expect(JSON.stringify(schema)).not.toContain("oneOf");
  });

  it("describes what the contract accepts", () => {
    const sample = {
      flowName: "Onboarding",
      screens: [
        { key: "welcome", name: "Welcome", role: "main", from: null, purpose: "Say hello." },
        { key: "forgot", name: "Forgot Password", role: "side", from: "welcome", purpose: "" },
      ],
      links: [{ from: "welcome", to: "forgot", label: "Forgot password" }],
    };
    expect(DesignFlowPlanResultSchema.safeParse(sample).success).toBe(true);
  });
});
