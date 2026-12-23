// @vitest-environment node
import Module, { createRequire } from "node:module";
import { describe, expect, it } from "vitest";

// Next's bundler supplies react-server-dom-webpack, so plain Node cannot
// resolve it. The queue never calls it here; stub it while Next loads.
const loader = Module as unknown as {
  _load: (request: string, ...rest: unknown[]) => unknown;
};
const originalLoad = loader._load;
loader._load = (request, ...rest) =>
  request.startsWith("react-server-dom-webpack/")
    ? {}
    : originalLoad(request, ...rest);
const require = createRequire(import.meta.url);
const { createMutableActionQueue } = require(
  "next/dist/client/components/app-router-instance",
);
const { ACTION_NAVIGATE, ACTION_SERVER_ACTION } = require(
  "next/dist/client/components/router-reducer/router-reducer-types",
);
loader._load = originalLoad;

// Guards patches/next@16.2.11.patch. Unpatched, a server action that was in
// flight when a navigation started (every poll in the app is one) could drop
// that navigation: the person presses Send, or a link, and stays where they
// were. The patch is Next's own later fix, so once a Next upgrade includes it
// the patch can go and this test should keep passing.
//
// This drives Next's real action queue. Only the reducer is replaced, so that
// the test decides when each request "responds".

type Page = string;

function routerUnderTest() {
  const queue = createMutableActionQueue("room", null) as {
    state: Page;
    action: (state: Page, payload: FakePayload) => Promise<Page>;
    dispatch: (payload: FakePayload, setState: (next: unknown) => void) => void;
  };
  queue.action = (state, payload) => payload.respondFrom(state);

  // What React would have on screen: the last value handed to setState.
  let latest: unknown = "room";
  const setState = (next: unknown) => {
    latest = next;
  };

  function request(type: string, change: (state: Page) => Page = (s) => s) {
    let respond!: () => void;
    let startedFrom: Page | undefined;
    const responded = new Promise<void>((resolve) => {
      respond = resolve;
    });
    queue.dispatch(
      {
        type,
        // Like Next's server action reducer, a request that changes nothing
        // hands back the state it started from.
        respondFrom: async (state) => {
          startedFrom = state;
          await responded;
          return change(state);
        },
      },
      setState,
    );
    return { respond, startedFrom: () => startedFrom };
  }

  return {
    queue,
    poll: () => request(ACTION_SERVER_ACTION),
    // A server action that revalidates, so its response changes the page.
    mutate: () => request(ACTION_SERVER_ACTION, (s) => `${s}, updated`),
    navigate: (to: Page) => request(ACTION_NAVIGATE, () => to),
    onScreen: async () => {
      await settle();
      return Promise.race([latest, settle().then(() => "still loading")]);
    },
  };
}

type FakePayload = {
  type: string;
  respondFrom: (state: Page) => Promise<Page>;
};

function settle() {
  return new Promise<void>((resolve) => setTimeout(resolve, 0));
}

describe("Next router queue (patched)", () => {
  it("keeps a navigation when a later poll starts before it has loaded", async () => {
    const router = routerUnderTest();
    const firstPoll = router.poll();
    const navigation = router.navigate("settings");

    firstPoll.respond();
    await settle();
    const nextPoll = router.poll();
    await settle();
    navigation.respond();
    await settle();
    nextPoll.respond();

    expect(await router.onScreen()).toBe("settings");
    expect(router.queue.state).toBe("settings");
    expect(nextPoll.startedFrom()).toBe("settings");
  });

  it("still runs a poll made while the discarded one is in flight", async () => {
    const router = routerUnderTest();
    const firstPoll = router.poll();
    const navigation = router.navigate("settings");
    const nextPoll = router.poll();

    navigation.respond();
    await settle();
    firstPoll.respond();
    nextPoll.respond();

    expect(await router.onScreen()).toBe("settings");
    expect(nextPoll.startedFrom()).toBe("settings");
  });

  it("renders the result of an action that was queued before the navigation", async () => {
    const router = routerUnderTest();
    const firstPoll = router.poll();
    const queued = router.mutate();
    const navigation = router.navigate("settings");

    navigation.respond();
    await settle();
    queued.respond();
    firstPoll.respond();

    expect(await router.onScreen()).toBe("settings, updated");
  });
});
