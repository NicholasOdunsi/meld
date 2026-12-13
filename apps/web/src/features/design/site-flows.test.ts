import { beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ createClient: vi.fn() }));
vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));

import { saveSiteFlows } from "./site-flows";

const roomId = "40000000-0000-4000-8000-000000000001";
const starId = "50000000-0000-4000-8000-000000000001";
const flowId = "60000000-0000-4000-8000-000000000001";
const rpc = vi.fn();

const flow = {
  name: "Shopping",
  plan: {
    screens: [
      { key: "/", name: "Home", role: "main", from: null, purpose: null, samplePath: "/" },
      { key: "/products/[id]", name: "Product", role: "main", from: null, purpose: null, samplePath: "/products/kettle" },
      { key: "/cart/empty", name: "Empty cart", role: "side", from: "/", purpose: null, samplePath: "/cart/empty" },
    ],
    links: [{ from: "/", to: "/products/[id]", label: "View product" }],
  },
};

beforeEach(() => {
  rpc.mockReset();
  mocks.createClient.mockResolvedValue({ rpc });
});

it("saves a Star's site flows through the RPC", async () => {
  rpc.mockResolvedValueOnce({ data: { status: "saved", flowIds: [flowId] }, error: null });
  expect(await saveSiteFlows({ roomId, starId, flows: [flow] })).toEqual({ status: "saved" });
  expect(rpc).toHaveBeenCalledExactlyOnceWith("save_site_flows", {
    target_room_id: roomId, target_star_id: starId, target_flows: [flow],
  });
});

it("reports an error when the RPC refuses", async () => {
  rpc.mockResolvedValueOnce({ data: null, error: { message: "invalid_site_flows", code: "P0001" } });
  expect(await saveSiteFlows({ roomId, starId, flows: [flow] })).toEqual({ status: "error" });
});

it("reports an error when the client throws", async () => {
  mocks.createClient.mockRejectedValueOnce(new Error("offline"));
  expect(await saveSiteFlows({ roomId, starId, flows: [flow] })).toEqual({ status: "error" });
});

it("rejects malformed maps without calling the RPC", async () => {
  const tooMany = Array.from({ length: 5 }, (_, i) => ({ ...flow, name: `F${i}` }));
  const tooManyLinks = {
    ...flow,
    plan: {
      ...flow.plan,
      links: Array.from({ length: 41 }, () => ({ from: "/", to: "/products/[id]", label: "View product" })),
    },
  };
  const badLink = { ...flow, plan: { ...flow.plan, links: [{ from: "/", to: "/nope", label: "Go" }] } };
  const badSide = { ...flow, plan: { ...flow.plan, screens: [flow.plan.screens[0], { ...flow.plan.screens[2], from: "/nope" }] } };
  const noMain = { ...flow, plan: { screens: [flow.plan.screens[2]], links: [] } };
  for (const flows of [[], tooMany, [tooManyLinks], [badLink], [badSide], [noMain]]) {
    expect(await saveSiteFlows({ roomId, starId, flows })).toEqual({ status: "error" });
  }
  expect(await saveSiteFlows({ roomId: "not-a-uuid", starId, flows: [flow] })).toEqual({ status: "error" });
  expect(rpc).not.toHaveBeenCalled();
});
