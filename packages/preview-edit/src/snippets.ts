export type SnippetKind = "text" | "box" | "image" | "button";

// Tailwind defaults: text-base is 1rem/1.5rem, spacing step 0.25rem (16 → 4rem, 4 → 1rem, 2 → 0.5rem),
// rounded-lg is 0.5rem, border is 1px, black is #000, white is #fff.
const TAILWIND: Record<SnippetKind, string> = {
  text: '<p className="text-base">New text</p>',
  box: '<div className="min-h-16 rounded-lg border border-dashed p-4" />',
  image: '<img src="https://placehold.co/600x400" alt="" className="w-full rounded-lg" />',
  button: '<button type="button" className="rounded-lg bg-black px-4 py-2 text-white">Button</button>',
};

const PLAIN: Record<SnippetKind, string> = {
  text: '<p style={{ fontSize: "1rem", lineHeight: "1.5rem" }}>New text</p>',
  box: '<div style={{ minHeight: "4rem", borderRadius: "0.5rem", borderWidth: "1px", borderStyle: "dashed", padding: "1rem" }} />',
  image: '<img src="https://placehold.co/600x400" alt="" style={{ width: "100%", borderRadius: "0.5rem" }} />',
  button: '<button type="button" style={{ borderRadius: "0.5rem", backgroundColor: "#000", paddingLeft: "1rem", paddingRight: "1rem", paddingTop: "0.5rem", paddingBottom: "0.5rem", color: "#fff" }}>Button</button>',
};

export function snippet(kind: SnippetKind, tailwind: boolean): string {
  return (tailwind ? TAILWIND : PLAIN)[kind];
}
