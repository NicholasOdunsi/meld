// @vitest-environment jsdom
import { expect, it, vi } from "vitest";
import { flowHost } from "./live-flow-host";

it("switches in place, filters hidden picks and passes outside links through", () => {
  const host = flowHost(["one", "two"].map(key => ({
    boardScreenId: "ds-" + key, key, document: "<script>void 0</script>",
  })), "");
  const script = new DOMParser().parseFromString(host, "text/html").querySelector("script");
  window.eval(script?.textContent ?? "");
  const frames = Array.from(document.querySelectorAll("iframe"));
  const post = vi.spyOn(window, "postMessage").mockImplementation(() => {});
  const message = (source: Window | null, data: object) => window.dispatchEvent(new MessageEvent("message", { source, data }));
  const goto = (screenKey: string) => ({ source: "orion-frame", type: "goto", screenKey });
  message(frames[0].contentWindow, goto("two"));
  expect(frames.map(frame => frame.hidden)).toEqual([true, false]);
  expect(post).toHaveBeenCalledWith({ source: "orion-frame", type: "flow-moved", boardScreenId: "ds-two" }, "*");
  const pick = { source: "orion-frame", type: "picked", src: "App.tsx:1:10", epoch: 1, label: "Next" };
  message(frames[0].contentWindow, pick);
  message(frames[0].contentWindow, goto("outside"));
  expect(post).toHaveBeenCalledTimes(1);
  message(frames[1].contentWindow, pick);
  expect(post).toHaveBeenLastCalledWith(pick, "*");
  message(frames[1].contentWindow, goto("outside"));
  expect(post).toHaveBeenLastCalledWith(goto("outside"), "*");
  message(window, { source: "orion-host", type: "flow-back" });
  expect(frames.map(frame => frame.hidden)).toEqual([false, true]);
  expect(post).toHaveBeenLastCalledWith({ source: "orion-frame", type: "flow-moved", boardScreenId: "ds-one" }, "*");
  message(window, { source: "orion-host", type: "flow-go", boardScreenId: "ds-two" });
  expect(frames.map(frame => frame.hidden)).toEqual([true, false]);
  const doc = frames[1].contentDocument;
  if (!doc) throw new Error("Missing frame");
  const go = vi.fn();
  Object.assign(frames[1].contentWindow ?? {}, { orion: { goto: go } });
  frames[1].dispatchEvent(new Event("load"));
  doc.body.innerHTML = '<button data-meld-action="one">Continue</button>';
  doc.querySelector("button")?.click();
  expect(go).toHaveBeenCalledWith("one");
  post.mockRestore();
});
