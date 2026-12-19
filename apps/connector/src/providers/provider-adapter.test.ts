import { describe, expect, it } from "vitest";
import type { ContextManifest } from "../tasks/product-agent-prompt";
import {
  classifyProviderFailure,
  extractTrailingProposedAction,
  providerFailure,
  fallbackRoomReplyFromProse,
  validateTaskResult,
} from "./provider-adapter";

const MESSAGE_ID = "11111111-1111-4111-8111-111111111111";
const ATTACHMENT_ID = "22222222-2222-4222-8222-222222222222";
const OUTSIDE_ID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";

const MANIFEST: ContextManifest = {
  messageIds: new Set([MESSAGE_ID]),
  evidenceIds: new Set(),
  attachmentIds: new Set([ATTACHMENT_ID]),
  decisionIds: new Set(),
};

const PRD_RESULT = {
  title: "Guided onboarding",
  executiveSummary: "Reduce setup friction.",
  problemAndEvidence: "Workspace owners report unclear setup ownership.",
  targetUsersAndUseCases: "New workspace owners completing setup.",
  goalsNonGoalsAndMetrics: "Improve activation without changing billing.",
  proposedSolution: "A guided setup flow.",
  userJourneys: {
    title: "Owner guided setup",
    summary: "An owner completes the guided flow.",
    nodes: [
      { id: "start", kind: "start" as const, label: "Open setup", detail: null },
      { id: "done", kind: "end" as const, label: "Activated", detail: null },
    ],
    edges: [{ id: "e1", from: "start", to: "done", label: null }],
    openQuestions: [],
  },
  functionalRequirements: ["Show setup steps."],
  nonFunctionalRequirements: ["Support keyboard navigation."],
  uxStatesAndEdgeCases: ["Resume interrupted setup."],
  dependenciesAndConstraints: ["Role metadata is required."],
  risksAndMitigations: [
    { risk: "Too many steps", mitigation: "Measure abandonment." },
  ],
  mvpScope: { included: ["Setup checklist"], excluded: ["Billing"] },
  acceptanceCriteria: ["Owners can complete setup."],
  openQuestions: ["Who owns completion?"],
  decisionHistory: [
    {
      decision: "Start with owners.",
      rationale: "They are the blocked cohort.",
      sourceMessageIds: [MESSAGE_ID],
    },
  ],
};

const FLOW_RESULT = {
  title: "Guided onboarding",
  summary: "A workspace owner completes setup.",
  nodes: [
    { id: "start", kind: "start" as const, label: "Setup opened", detail: null },
    { id: "done", kind: "end" as const, label: "Setup completed", detail: null },
  ],
  edges: [{ id: "e1", from: "start", to: "done", label: null }],
  openQuestions: [],
};

const SCREEN_RESULT = {
  screenKey: "home",
  markup: '<button data-meld-action="go">Continue</button>',
  styles: "button{padding:8px}",
  script: null,
  actions: [
    { id: "go", label: "Continue", targetScreenKey: null, targetScreenId: null },
  ],
};

function screenBatch(screen: Record<string, unknown> = SCREEN_RESULT) {
  return { screens: [screen] };
}

const DESIGN_PROFILE_RESULT = {
  colors: [{ name: "primary", value: "#2f6feb" }],
  typeScale: [{ name: "body", px: 16 }],
  spacing: [{ name: "md", px: 14 }],
  radii: [{ name: "md", px: 14 }],
  components: [{ name: "button", rules: "solid" }],
};

describe("provider task result validation", () => {
  // Every Waly result used to fall through to the PRD schema here, so each
  // correct Codex/Claude/DeepSeek answer was rejected as malformed_output and
  // Waly could only ever chat (seen in production on 2026-12-12).
  it.each([
    ["waly_action", { action: "write_doc", confidence: 0.92, title: "Onboarding plan", edit: null, requestType: "document" }],
    ["waly_doc", { title: "Onboarding plan", markdown: "# Onboarding plan\n\n- [ ] Laptop", html: "<h1>Onboarding plan</h1>" }],
    ["waly_drawing", {
      title: "Sign-up",
      nodes: [
        { id: "start", label: "Start", shape: "terminal", column: 0, row: 0 },
        { id: "email", label: "Valid email?", shape: "decision", column: 1, row: 0 },
      ],
      edges: [{ from: "start", to: "email", label: null }],
    }],
    ["star_route", { decision: "new", starTaskId: null, confidence: 0.9, intent: "answer" }],
    ["waly_step", {
      say: "I'll put your colours and fonts on the canvas.",
      steps: [{ tool: "make_board", brief: "Show the colours and fonts.", title: "Colours and fonts" }],
      done: true,
    }],
  ] as const)("accepts a valid %s result", (kind, result) => {
    expect(validateTaskResult(result, MANIFEST, kind)).toEqual({ ok: true, result });
  });

  it.each(["waly_action", "waly_step", "waly_doc", "waly_drawing", "star_route"] as const)(
    "rejects a malformed %s result",
    (kind) => {
      expect(validateTaskResult({ unexpected: true }, MANIFEST, kind)).toMatchObject({
        ok: false,
        code: "malformed_output",
      });
    },
  );

  it("classifies a rejected provider output schema as malformed output", () => {
    expect(
      classifyProviderFailure(
        "invalid_json_schema: response_format schema must have a type key",
      ),
    ).toBe("malformed_output");
  });

  it("validates PRD output for prd_generate", () => {
    expect(validateTaskResult(PRD_RESULT, MANIFEST, "prd_generate")).toEqual({
      ok: true,
      result: PRD_RESULT,
    });
  });

  it("rejects malformed PRD output", () => {
    expect(
      validateTaskResult({ title: "Incomplete" }, MANIFEST, "prd_generate"),
    ).toEqual({ ok: false, code: "malformed_output" });
  });

  it("validates connected user-flow output and rejects disconnected output", () => {
    expect(validateTaskResult(FLOW_RESULT, MANIFEST, "user_flow_generate")).toEqual({
      ok: true,
      result: FLOW_RESULT,
    });
    expect(validateTaskResult(
      { ...FLOW_RESULT, edges: [] },
      MANIFEST,
      "user_flow_generate",
    )).toEqual({ ok: false, code: "malformed_output" });
  });

  it("validates a batch of design screens before the PRD fallback", () => {
    expect(
      validateTaskResult(screenBatch(), MANIFEST, "design_screen_generate"),
    ).toEqual({ ok: true, result: screenBatch() });
    expect(
      validateTaskResult(
        screenBatch({
          ...SCREEN_RESULT,
          actions: [{ ...SCREEN_RESULT.actions[0], id: "Go" }],
        }),
        MANIFEST,
        "design_screen_generate",
      ),
    ).toMatchObject({ ok: false, code: "malformed_output" });
  });

  it("accepts the strict schema's nullable Canvas fields and stores files as a map", () => {
    const legacy = { ...SCREEN_RESULT, sourceKind: null, entry: null, files: null };
    expect(validateTaskResult(screenBatch(legacy), MANIFEST, "design_screen_generate"))
      .toEqual({ ok: true, result: screenBatch() });
    const canvas = {
      ...SCREEN_RESULT, markup: "", styles: "", actions: [],
      sourceKind: "react", entry: "App.tsx", files: [{ path: "App.tsx", content: "export default () => null" }],
    };
    expect(validateTaskResult(screenBatch(canvas), MANIFEST, "design_screen_generate")).toMatchObject({
      ok: true,
      result: { screens: [{ sourceKind: "react", entry: "App.tsx", files: { "App.tsx": "export default () => null" } }] },
    });
    for (const files of [
      [{ path: "App.tsx", content: "a" }, { path: "App.tsx", content: "b" }],
      [{ path: "../App.tsx", content: "a" }],
      [{ path: "Other.tsx", content: "a" }],
    ]) {
      expect(validateTaskResult(screenBatch({ ...canvas, files }), MANIFEST, "design_screen_generate"))
        .toMatchObject({ ok: false, code: "malformed_output" });
    }
  });

  it("rejects schema-valid design screens with safety violations", () => {
    expect(
      validateTaskResult(
        screenBatch({ ...SCREEN_RESULT, markup: "<iframe></iframe>" }),
        MANIFEST,
        "design_screen_generate",
      ),
    ).toMatchObject({ ok: false, code: "malformed_output" });
    expect(
      validateTaskResult(
        screenBatch({
          ...SCREEN_RESULT,
          script:
            'window["loc" + "ation"]["hr" + "ef"] = atob("aHR0cHM6Ly9ldmlsLnRlc3Q=")',
        }),
        MANIFEST,
        "design_screen_generate",
      ),
    ).toMatchObject({ ok: false, code: "malformed_output" });
  });

  it("says which field a rejected design screen got wrong", () => {
    const verdict = validateTaskResult(
      screenBatch({ ...SCREEN_RESULT, formFactor: "web" }),
      MANIFEST,
      "design_screen_generate",
    );
    expect(verdict).toMatchObject({ ok: false, code: "malformed_output" });
    expect(!verdict.ok && verdict.reason).toMatch(/screens\.0\.formFactor/);
  });

  it("names the safety rule a rejected design screen broke, never its content", () => {
    const verdict = validateTaskResult(
      screenBatch({
        ...SCREEN_RESULT,
        markup: '<form action="https://secret.example/token"></form>',
      }),
      MANIFEST,
      "design_screen_generate",
    );
    expect(verdict).toMatchObject({ ok: false, code: "malformed_output" });
    const reason = !verdict.ok ? (verdict.reason ?? "") : "";
    expect(reason).toMatch(/screen 1: .*forbidden-element/);
    expect(reason).not.toContain("secret.example");
  });

  it("appends a Meld-worded reason to the failure message, capped in length", () => {
    expect(providerFailure("codex", "malformed_output", "screens.0.formFactor invalid_value")).toEqual({
      type: "failed",
      code: "malformed_output",
      message:
        "The managed codex client did not return a valid room reply (screens.0.formFactor invalid_value).",
    });
    const long = providerFailure("codex", "malformed_output", "x".repeat(1_000));
    expect(long.type === "failed" && long.message.length).toBeLessThanOrEqual(300);
    expect(providerFailure("codex", "malformed_output")).toMatchObject({
      message: "The managed codex client did not return a valid room reply.",
    });
  });

  it("validates and forwards the raw design profile for executor compilation", () => {
    expect(
      validateTaskResult(
        DESIGN_PROFILE_RESULT,
        MANIFEST,
        "design_profile_distill",
      ),
    ).toEqual({ ok: true, result: DESIGN_PROFILE_RESULT });
    expect(
      validateTaskResult(
        { ...DESIGN_PROFILE_RESULT, colors: [{ name: "Primary", value: "red" }] },
        MANIFEST,
        "design_profile_distill",
      ),
    ).toEqual({ ok: false, code: "malformed_output" });
  });

  it("validates a design profile with clean component html/css", () => {
    const clean = {
      ...DESIGN_PROFILE_RESULT,
      components: [
        {
          name: "button",
          rules: "solid",
          html: '<button class="ds-button">Go</button>',
          css: ".ds-button{color:#2f6feb}",
        },
      ],
    };
    expect(
      validateTaskResult(clean, MANIFEST, "design_profile_distill"),
    ).toEqual({ ok: true, result: clean });
  });

  it("rejects a design profile whose component html carries a script tag", () => {
    const unsafe = {
      ...DESIGN_PROFILE_RESULT,
      components: [
        {
          name: "button",
          rules: "solid",
          html: '<button class="ds-button">Go</button><script>alert(1)</script>',
          css: ".ds-button{color:#2f6feb}",
        },
      ],
    };
    expect(
      validateTaskResult(unsafe, MANIFEST, "design_profile_distill"),
    ).toEqual({ ok: false, code: "malformed_output" });
  });

  it("rejects a design profile whose component html carries an inline handler", () => {
    const unsafe = {
      ...DESIGN_PROFILE_RESULT,
      components: [
        {
          name: "button",
          rules: "solid",
          html: '<button class="ds-button" onclick="alert(1)">Go</button>',
        },
      ],
    };
    expect(
      validateTaskResult(unsafe, MANIFEST, "design_profile_distill"),
    ).toEqual({ ok: false, code: "malformed_output" });
  });

  it("validates a revised PRD identically to a generated one", () => {
    expect(validateTaskResult(PRD_RESULT, MANIFEST, "prd_revise")).toEqual({
      ok: true,
      result: PRD_RESULT,
    });
  });

  it("rejects revised PRD decision sources outside the frozen context", () => {
    expect(
      validateTaskResult(
        {
          ...PRD_RESULT,
          decisionHistory: [
            { ...PRD_RESULT.decisionHistory[0], sourceMessageIds: [OUTSIDE_ID] },
          ],
        },
        MANIFEST,
        "prd_revise",
      ),
    ).toEqual({ ok: false, code: "security_boundary_violated" });
  });

  it("rejects PRD decision sources outside the frozen context", () => {
    expect(
      validateTaskResult(
        {
          ...PRD_RESULT,
          decisionHistory: [
            { ...PRD_RESULT.decisionHistory[0], sourceMessageIds: [OUTSIDE_ID] },
          ],
        },
        MANIFEST,
        "prd_generate",
      ),
    ).toEqual({ ok: false, code: "security_boundary_violated" });
  });

  it("keeps room_reply as the default validation behavior", () => {
    const roomReply = {
      response: "Start with the narrow onboarding test.",
      citedMessageIds: [MESSAGE_ID],
      citedEvidenceIds: [],
      assumptions: [],
      suggestedNextQuestions: [],
      webSources: [],
    };

    expect(validateTaskResult(roomReply, MANIFEST)).toEqual({
      ok: true,
      result: roomReply,
    });
  });

  // Reviewing an attached brief is the canonical case: the reply schema has no
  // attachment-citation array, so the model cites the attachment's id in
  // citedEvidenceIds. That id is authorized content (it was in the frozen
  // context), so the reply must be accepted rather than rejected as a boundary
  // violation.
  it("accepts the live Claude shape that cites an attached brief", () => {
    const roomReply = {
      response: "Here is a breakdown of the brief.",
      citedMessageIds: [],
      citedEvidenceIds: [ATTACHMENT_ID],
      assumptions: [],
      suggestedNextQuestions: [],
      webSources: [],
      proposedAction: { kind: "user_flow_generate" as const },
    };

    expect(validateTaskResult(roomReply, MANIFEST)).toEqual({
      ok: true,
      result: roomReply,
    });
  });

  // The adapter has no selection scope, so it holds the assist result to what it
  // can see: a well-formed envelope citing only ids the task was actually shown.
  // Whether a proposal is allowed, and which field it may target, is re-decided
  // by the executor against the frozen scope.
  it("validates a section-assist envelope and its citations", () => {
    const assist = {
      answer: "The goals section already commits to activation.",
      proposal: null,
      clarifyingQuestion: null,
      citedMessageIds: [MESSAGE_ID],
      citedEvidenceIds: [ATTACHMENT_ID],
      assumptions: [],
      suggestedNextQuestions: [],
    };

    expect(
      validateTaskResult(assist, MANIFEST, "prd_section_assist"),
    ).toEqual({ ok: true, result: assist });

    expect(
      validateTaskResult(
        { ...assist, citedMessageIds: [OUTSIDE_ID] },
        MANIFEST,
        "prd_section_assist",
      ),
    ).toEqual({ ok: false, code: "security_boundary_violated" });

    // An omitted key is the value the model would have sent, so a result that
    // fills only the slot it used is a good one, not a malformed one.
    expect(
      validateTaskResult(
        { answer: "Missing every other key." },
        MANIFEST,
        "prd_section_assist",
      ),
    ).toEqual({
      ok: true,
      result: {
        answer: "Missing every other key.",
        proposal: null,
        clarifyingQuestion: null,
        citedMessageIds: [],
        citedEvidenceIds: [],
        assumptions: [],
        suggestedNextQuestions: [],
      },
    });

    // A default fills an absent key; it never rescues a present but wrong one.
    expect(
      validateTaskResult(
        { ...assist, citedMessageIds: "not-a-list" },
        MANIFEST,
        "prd_section_assist",
      ),
    ).toEqual({ ok: false, code: "malformed_output" });
  });

  // The connector's acceptance set has to be exactly the database's.
  // `settlement_room_proposed_action` binds a decision_capture source to the
  // task's frozen `context_manifest_json -> 'messageIds'` and returns null
  // otherwise, keeping the reply. A well-formed UUID that is simply not in the
  // manifest -- the model copying an evidence or decision id that sat right
  // beside the message ids in its prompt -- used to sail through the connector
  // untouched, and then vanished at settlement: the reply posted with no
  // button, no error, and nothing reported.
  it("drops a decision proposal whose source is outside the frozen manifest", () => {
    const roomReply = {
      response: "Noting that as a decision.",
      citedMessageIds: [MESSAGE_ID],
      citedEvidenceIds: [],
      assumptions: [],
      suggestedNextQuestions: [],
      webSources: [],
      proposedAction: {
        kind: "decision_capture",
        summary: "Ship the narrow onboarding test first.",
        sourceMessageId: OUTSIDE_ID,
      },
    };

    // Dropped, not escalated: `security_boundary_violated` would cost the user
    // the whole answer over a citation the database merely ignores.
    expect(validateTaskResult(roomReply, MANIFEST)).toEqual({
      ok: true,
      result: { ...roomReply, proposedAction: null },
    });
  });

  it("keeps a decision proposal whose source is in the frozen manifest", () => {
    const roomReply = {
      response: "Noting that as a decision.",
      citedMessageIds: [],
      citedEvidenceIds: [],
      assumptions: [],
      suggestedNextQuestions: [],
      webSources: [],
      proposedAction: {
        kind: "decision_capture",
        summary: "Ship the narrow onboarding test first.",
        sourceMessageId: MESSAGE_ID,
      },
    };

    expect(validateTaskResult(roomReply, MANIFEST)).toEqual({
      ok: true,
      result: roomReply,
    });

    // A null source is a Decision with no message behind it, which the
    // database accepts as-is.
    const unsourced = {
      ...roomReply,
      proposedAction: { ...roomReply.proposedAction, sourceMessageId: null },
    };
    expect(validateTaskResult(unsourced, MANIFEST)).toEqual({
      ok: true,
      result: unsourced,
    });
  });

  // SQL, handed the same payload, posts the reply and nulls only the proposal.
  // Failing the whole parse means `malformed_output`, `needs_review`, and no
  // message at all. The model-facing schema constrains `sourceMessageId` only
  // as `{"type":"string"}` with no format, so a non-UUID id is realistic.
  it("keeps the reply when only the proposed action fails to parse", () => {
    const roomReply = {
      response: "Here is the summary you asked for.",
      citedMessageIds: [MESSAGE_ID],
      citedEvidenceIds: [],
      assumptions: [],
      suggestedNextQuestions: [],
      webSources: [],
    };

    for (const badAction of [
      { kind: "decision_capture", summary: "Ship it.", sourceMessageId: "msg-4" },
      { kind: "decision_capture", sourceMessageId: null },
      { kind: "task_create", summary: "Do the thing." },
      { kind: "prd_generate", extra: "not allowed" },
      "prd_generate",
    ]) {
      expect(
        validateTaskResult({ ...roomReply, proposedAction: badAction }, MANIFEST),
      ).toEqual({ ok: true, result: { ...roomReply, proposedAction: null } });
    }
  });

  // Dropping the proposal is a rescue for one bad field, not a way to launder
  // a reply that is malformed in its own right.
  it("still reports malformed output when the reply itself is invalid", () => {
    expect(
      validateTaskResult(
        {
          response: "",
          proposedAction: { kind: "decision_capture", summary: "x" },
        },
        MANIFEST,
      ),
    ).toEqual({ ok: false, code: "malformed_output" });
  });

  it("still rejects a citation of an id the context never contained", () => {
    const roomReply = {
      response: "Referring to something outside the room.",
      citedMessageIds: [],
      citedEvidenceIds: [OUTSIDE_ID],
      assumptions: [],
      suggestedNextQuestions: [],
    };

    expect(validateTaskResult(roomReply, MANIFEST)).toEqual({
      ok: false,
      code: "security_boundary_violated",
    });
  });
});

describe("extractTrailingProposedAction", () => {
  it("recovers a trailing prd_generate marker and strips it from the prose", () => {
    expect(
      extractTrailingProposedAction(
        'Want me to generate it now?\n{"kind": "prd_generate"}',
      ),
    ).toEqual({
      response: "Want me to generate it now?",
      proposedAction: { kind: "prd_generate" },
    });
  });

  it("recovers a trailing prd_revise marker", () => {
    expect(
      extractTrailingProposedAction('Shall I update it?\n\n{"kind":"prd_revise"}'),
    ).toEqual({
      response: "Shall I update it?",
      proposedAction: { kind: "prd_revise" },
    });
  });

  it("recovers user-flow and complete decision markers", () => {
    expect(
      extractTrailingProposedAction(
        'I can map that journey.\n{"kind":"user_flow_generate"}',
      ).proposedAction,
    ).toEqual({ kind: "user_flow_generate" });

    expect(
      extractTrailingProposedAction(
        'That is explicit.\n{"kind":"decision_capture","summary":"Keep recovery codes single-use.","sourceMessageId":"40000000-0000-4000-8000-000000000001"}',
      ).proposedAction,
    ).toEqual({
      kind: "decision_capture",
      summary: "Keep recovery codes single-use.",
      sourceMessageId: "40000000-0000-4000-8000-000000000001",
    });
  });

  it("leaves prose untouched when there is no trailing marker", () => {
    expect(extractTrailingProposedAction("Just a normal reply.")).toEqual({
      response: "Just a normal reply.",
      proposedAction: null,
    });
  });

  it("ignores a marker that is not at the end of the prose", () => {
    const prose = '{"kind": "prd_generate"} and then more discussion follows.';
    expect(extractTrailingProposedAction(prose)).toEqual({
      response: prose,
      proposedAction: null,
    });
  });

  it("ignores a trailing object with an unknown kind or extra keys", () => {
    const unknownKind = 'Reply.\n{"kind": "delete_everything"}';
    expect(extractTrailingProposedAction(unknownKind)).toEqual({
      response: unknownKind,
      proposedAction: null,
    });

    const extraKeys = 'Reply.\n{"kind": "prd_generate", "force": true}';
    expect(extractTrailingProposedAction(extraKeys)).toEqual({
      response: extraKeys,
      proposedAction: null,
    });

    const crossKind =
      'Reply.\n{"kind":"user_flow_generate","summary":"not allowed"}';
    expect(extractTrailingProposedAction(crossKind)).toEqual({
      response: crossKind,
      proposedAction: null,
    });
  });

  it("ignores a trailing brace run that is not valid JSON", () => {
    const prose = "Reply mentioning { not json }";
    expect(extractTrailingProposedAction(prose)).toEqual({
      response: prose,
      proposedAction: null,
    });
  });
});

describe("fallbackRoomReplyFromProse proposed action recovery", () => {
  it("promotes an inline prd_generate marker into the structured action", () => {
    const fallback = fallbackRoomReplyFromProse(
      ['The PRD is ready to draft.\n{"kind": "prd_generate"}'],
      MANIFEST,
    );
    expect(fallback?.response).toBe("The PRD is ready to draft.");
    expect(fallback?.proposedAction).toEqual({ kind: "prd_generate" });
  });

  it("returns no fallback when the prose is only a marker", () => {
    expect(
      fallbackRoomReplyFromProse(['{"kind": "prd_generate"}'], MANIFEST),
    ).toBeUndefined();
  });

  it("leaves proposedAction null when there is no marker", () => {
    const fallback = fallbackRoomReplyFromProse(
      ["A complete answer with no action."],
      MANIFEST,
    );
    expect(fallback?.response).toBe("A complete answer with no action.");
    expect(fallback?.proposedAction ?? null).toBeNull();
  });
});

describe("design flow plan result validation", () => {
  const plan = {
    flowName: "Onboarding",
    screens: [
      { key: "welcome", name: "Welcome", role: "main", from: null, purpose: "Say hello." },
      { key: "verify", name: "Verify Phone", role: "main", from: null, purpose: "Enter the code." },
      { key: "help", name: "Help", role: "side", from: "verify", purpose: "" },
    ],
    links: [
      { from: "welcome", to: "verify", label: "Get started" },
      { from: "verify", to: "help", label: "I didn't get a code" },
    ],
  };

  // Without its own branch a plan falls through to the PRD schema and every
  // correct answer comes back malformed_output (the #67 lesson).
  it("accepts a valid plan", () => {
    expect(validateTaskResult(plan, MANIFEST, "design_flow_plan")).toEqual({ ok: true, result: plan });
  });

  it("rejects a plan that breaks the rules", () => {
    const broken = { ...plan, screens: [...plan.screens.slice(0, 2), { key: "help", name: "Help", role: "side", from: "nowhere", purpose: "" }] };
    expect(validateTaskResult(broken, MANIFEST, "design_flow_plan")).toMatchObject({ ok: false, code: "malformed_output" });
  });

  it("rejects a malformed plan", () => {
    expect(validateTaskResult({ unexpected: true }, MANIFEST, "design_flow_plan")).toMatchObject({ ok: false, code: "malformed_output" });
  });
});
