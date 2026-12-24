# Waly eval

Sends requests, worded the way people speak, through Waly's real path and checks what happened.
Run it on a Mac where the Orion connector is installed and signed in. It uses your own Codex or
Claude plan.

```sh
pnpm --filter @meld/connector eval:waly                        # every request twice; a third run when they disagree
pnpm --filter @meld/connector eval:waly --only "Follow-ups"    # one kind of request, or one id
pnpm --filter @meld/connector eval:waly --set findings         # requests for faults found in review
pnpm --filter @meld/connector eval:waly --set heldout          # requests kept out of tuning
pnpm --filter @meld/connector eval:waly --set replies          # questions answered by typing or speaking
pnpm --filter @meld/connector eval:waly --chooser --runs 1     # the older one-action chooser on its own
pnpm --filter @meld/connector eval:waly:products               # also make the docs and screens, and check them
```

Options: `--runs`, `--parallel` (3), `--out` (`.context/waly-eval`, from where you ran it), and
`--resume`, which keeps saved results, scores them again and runs only what's missing. Set
`WALY_EVAL_PROVIDER=claude` to use Claude instead of Codex.

To leave Orion's sign-in and managed CLI alone, set `WALY_EVAL_PROVIDER=claude` and
`WALY_EVAL_CLAUDE="$(which claude)"`. The run then uses your shell's own Claude login.

## What is real

- The checks made on your words before any model sees them, the project snapshot, the plan → act loop,
  its short memory and the result line are the Mac app's own code (`apps/mac/Evals/WalyLoop` links to
  `OrionAppCore`).
- The prompts, schemas, time limits and validation come from the connector's own task executor.
- The answers come from a real provider.

## What stands in

- `world.ts` is a made-up project, Trailmate. It answers each step with the same refusals and notes as
  `WalyAgent.perform`, and pretends that queued work succeeded.
- `loop.ts` repeats two things from the app target: what `WorkspaceScreen` does with the chooser's
  answer, and the step history that resumes after a question. Update them if those change.
- Nothing here touches the gateway, the database, the installed connector or the app, so times leave
  out queueing, polling and saving.

## Reading the results

A pass means the owner got what they asked for. A request Waly has no tool for can't pass; the report
says separately whether Waly at least owned up. If the provider runs out or signs out, the run stops
and says so, and those requests are not scored. An answer given beside work counts only when it is
still on the result line.

There are four sets, each saved and reported on its own. `scenarios.ts` is the original set, whose
score compares across changes: don't edit its requests or checks. `findings.ts` covers faults found
in review, including steps that fail on purpose. `heldout.ts` is for requests nobody tunes against:
don't change the prompt or the app to make one of them pass. `replies.ts` starts each request with a
recorded question and types a reply to it.

Add a request in the set it belongs to. Earlier turns in `before` play recorded plans through the real loop,
so they cost nothing and leave the real memory behind.
