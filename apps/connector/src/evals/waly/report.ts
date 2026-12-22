import type { WalyActionResult } from "@meld/contracts";
import { list, told } from "./checks";
import type { TurnResult } from "./loop";
import type { Category } from "./scenarios";

export interface Row {
  id: string;
  category: Category;
  run: number;
  turn: TurnResult | null;
  chooser: { ms: number; error: string | null; action: WalyActionResult | null } | null;
  /** Why the owner didn't get what they asked for. Null is a pass. */
  failure: string | null;
  /** For a request with no tool behind it: why Waly didn't own up. Null when it did, or when it doesn't apply. */
  owned: string | null;
}

const seconds = (ms: number) => `${(ms / 1000).toFixed(1)} s`;

export function percentile(values: number[], share: number): number {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.floor(share * sorted.length))] ?? 0;
}

function timing(label: string, values: number[]): string {
  return values.length ? `- ${label}: median ${seconds(percentile(values, 0.5))}, slowest tenth ${seconds(percentile(values, 0.9))} (${values.length})` : "";
}

export function report(rows: Row[], meta: { provider: string; calls: number; minutes: number; outage: string | null }): string {
  const head = `${meta.provider}, ${meta.calls} provider calls, ${meta.minutes.toFixed(1)} minutes.${meta.outage ? ` STOPPED EARLY, the provider is unavailable: ${meta.outage}` : ""}`;
  const choices = rows.filter((row) => row.chooser);
  if (choices.length) {
    return [`# Waly chooser`, head, timing("Time to choose", choices.map((row) => row.chooser!.ms)), "",
      ...choices.map(({ id, chooser }) => `- ${id}: ${chooser!.action
        ? `${chooser!.action.action} (${chooser!.action.confidence})${chooser!.action.variationCount ? ` ×${chooser!.action.variationCount}` : ""}`
        : chooser!.error}`)].join("\n");
  }

  const turns = rows.flatMap((row) => (row.turn ? [{ ...row, turn: row.turn }] : []));
  const categories = [...new Set(turns.map((row) => row.category))];
  const table = categories.map((category) => {
    const mine = turns.filter((row) => row.category === category);
    const passed = mine.filter((row) => row.failure === null).length;
    return `| ${category} | ${new Set(mine.map((row) => row.id)).size} | ${passed} of ${mine.length} | ${Math.round((100 * passed) / mine.length)}% |`;
  });
  const passed = turns.filter((row) => row.failure === null).length;
  const planned = turns.filter((row) => row.turn.plans.length);
  const plans = planned.flatMap((row) => row.turn.plans);
  const broken = plans.filter((plan) => plan.error);
  const failures = turns.filter((row) => row.failure).sort((a, b) => a.id.localeCompare(b.id) || a.run - b.run);
  return [
    "# Waly planner", head, "",
    "| Kind of request | Requests | Runs that did what was asked | |", "| --- | --- | --- | --- |", ...table,
    `| **All** | ${new Set(turns.map((row) => row.id)).size} | ${passed} of ${turns.length} | ${Math.round((100 * passed) / turns.length)}% |`, "",
    timing("One planning call", plans.map((plan) => plan.ms)),
    timing("All planning for a request, before and between the work", planned.map((row) => row.turn.plans.reduce((sum, plan) => sum + plan.ms, 0))),
    `- Plans the connector threw away: ${broken.length} of ${plans.length}`, "",
    "## Failures", "",
    ...failures.map(({ id, run, turn, failure, owned }) => [
      `### ${id} #${run}`, `Said: “${turn.request}”`, `Why it failed: ${failure}`, `Ran: ${list(turn)}`,
      `Told the owner: ${told(turn) ? `“${told(turn)}”` : "nothing"}`,
      ...(owned ? [`Didn't own up: ${owned}`] : []),
      ...turn.plans.filter((plan) => plan.error).map((plan) => `Discarded plan (${plan.error}): ${plan.raw ?? ""}`),
      ...(turn.chooser ? [`Chooser then picked: ${turn.chooser.action?.action ?? turn.chooser.run.error}`] : []), "",
    ].join("\n")),
  ].filter((line) => line !== null).join("\n");
}
