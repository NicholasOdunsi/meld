import { expect, test } from "@playwright/test";

const room = "40000000-0000-4000-8000-000000000001";
const task = "50000000-0000-4000-8000-000000000001";
const anchor = `waly-${task}:title`;

test("Waly adds a drawing once, with editable arrows, and waits for the room save", async ({ page, context, baseURL }) => {
  await context.addCookies([
    { name: "meld-e2e-user-id", value: "10000000-0000-4000-8000-000000000001", url: baseURL! },
    { name: "meld-e2e-user-email", value: "owner@example.com", url: baseURL! },
    { name: "meld-e2e-user-name", value: "Owner Example", url: baseURL! },
  ]);
  await page.goto(`/dev/canvas-excalidraw?room=${room}`, { waitUntil: "commit" });
  await expect.poll(() => page.evaluate(() => window.__orionBoard?.ready()), { timeout: 45_000 }).toBe(true);

  // Stub only the private task result. The board uses its real save action.
  const boardURL = (url: URL) => url.pathname === "/dev/canvas-excalidraw" && url.searchParams.get("room") === room;
  await page.route(boardURL, async (route) => {
    const request = route.request();
    if (request.method() !== "POST" || request.postData() !== JSON.stringify([room, task])) {
      await route.continue();
      return;
    }
    await route.fulfill({
      contentType: "text/x-component",
      body: `0:{"a":"$@1","f":[]}\n1:${JSON.stringify({
        status: "ready",
        drawing: {
          title: "Sign-up flow",
          nodes: [
            { id: "form", label: "Fill in form", shape: "box", column: 0, row: 0 },
            { id: "success", label: "Account created", shape: "terminal", column: 1, row: 0 },
          ],
          edges: [{ from: "form", to: "success", label: "Valid" }],
        },
      })}\n`,
    });
  });

  await page.evaluate(() => window.__orionBoard!.addFixture("sample"));
  const apply = () => page.evaluate(({ room, task }) => window.__orionBoard!.applyWalyDrawing(room, task), { room, task });
  await expect.poll(async () => (await apply()).status).toBe("saved");
  expect((await apply()).status).toBe("saved");

  await page.unroute(boardURL);
  await page.reload({ waitUntil: "commit" });
  await expect.poll(() => page.evaluate(() => window.__orionBoard?.ready())).toBe(true);
  const drawing = await page.evaluate((anchor) => {
    const elements = window.__orionBoard!.api.getSceneElements();
    const arrow = elements.find((element) => element.type === "arrow");
    return {
      anchors: elements.filter((element) => element.id === anchor).length,
      previousScreen: elements.some((element) => element.type === "embeddable"),
      start: arrow?.startBinding?.elementId,
      end: arrow?.endBinding?.elementId,
      width: arrow?.width,
      height: arrow?.height,
    };
  }, anchor);
  expect(drawing).toMatchObject({
    anchors: 1,
    previousScreen: true,
    start: `waly-${task}:node:form`,
    end: `waly-${task}:node:success`,
  });
  expect(Math.hypot(drawing.width ?? 0, drawing.height ?? 0)).toBeGreaterThan(0);
});
