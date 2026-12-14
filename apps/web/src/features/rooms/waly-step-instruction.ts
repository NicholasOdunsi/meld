// Plain helper, kept out of the "use server" module: every export there must be an async Server Action.

const MAX_INSTRUCTION = 20_000;

type StepInput = {
  request: string;
  snapshot: string;
  history: { tool: string; ok: boolean; detail: string }[];
  check?: string | null;
};

/** The task instruction, trimmed until it fits the 20_000 character column. */
export function walyStepInstruction(input: StepInput): string | null {
  let snapshot = input.snapshot;
  let history = input.history.map((item) => ({ ...item }));
  const build = () => JSON.stringify({
    request: input.request,
    snapshot,
    history,
    ...(input.check ? { check: input.check } : {}),
  });
  let text = build();
  while (text.length > MAX_INSTRUCTION && snapshot.length > 4_000) {
    snapshot = snapshot.slice(0, Math.max(4_000, snapshot.length - 500));
    text = build();
  }
  while (text.length > MAX_INSTRUCTION && history.some((item) => item.detail.length > 200)) {
    const longest = history.reduce((best, item, index) => (
      item.detail.length > history[best].detail.length ? index : best
    ), 0);
    history[longest] = {
      ...history[longest],
      detail: history[longest].detail.slice(0, Math.max(200, history[longest].detail.length - 500)),
    };
    text = build();
  }
  while (text.length > MAX_INSTRUCTION && history.length > 0) {
    history = history.slice(1);
    text = build();
  }
  if (text.length > MAX_INSTRUCTION) return null;
  return text;
}
