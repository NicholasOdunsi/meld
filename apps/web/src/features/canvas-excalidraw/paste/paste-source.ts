import { MAX_SCREEN_SOURCE_BYTES, ScreenSourceSchema, screenFilesBytes, type ScreenKind, type ScreenSource } from "@meld/screen-runtime/source";
import { stripExternalStylesheets } from "@meld/screen-runtime/strip-stylesheets";

// `removedStylesheets` is only present when HTML was pasted with stylesheet links, which can't load in a screen.
export type PastedSource = { ok: true; source: ScreenSource; removedStylesheets?: string[] } | { ok: false; message: string };
export const NO_EXPORT_MESSAGE = "Export your component as default, for example: export default function App() { … }";
export function stylesheetNotice(removed: string[]): string {
  const hosts = [...new Set(removed.map((href) => { try { return new URL(href).hostname; } catch { return href; } }).filter(Boolean))];
  const from = hosts.length ? ` (${hosts.slice(0, 2).join(", ")}${hosts.length > 2 ? "…" : ""})` : "";
  const what = removed.length === 1 ? "a linked stylesheet" : `${removed.length} linked stylesheets`;
  return `Removed ${what}${from}. Screens can't load outside styles, so fonts and styles from ${removed.length === 1 ? "it" : "them"} won't show.`;
}
export const TOO_LARGE_MESSAGE = "This code is too large. A screen can be at most 256 KB.";
export const CANT_BUILD_MESSAGE = "This code couldn't be turned into a screen. Check that it is one complete React component or HTML page.";

// Only the size check earns "too large", and it says how big the paste is so the owner can see why.
export function tooLargeMessage(bytes: number): string {
  return `This code is too large (${Math.ceil(bytes / 1024)} KB). A screen can be at most ${MAX_SCREEN_SOURCE_BYTES / 1024} KB.`;
}

// Only module-scope tokens can declare a mount or export it. Comments, strings,
// templates, nested blocks and JSX are skipped rather than searched as source text.
function moduleTokens(code: string): string[] {
  const tokens: string[] = [];
  let offset = 0;
  const quote = (delimiter: string) => {
    offset++;
    while (offset < code.length) {
      if (code[offset++] === "\\") offset++;
      else if (code[offset - 1] === delimiter) break;
    }
  };
  const comment = () => {
    if (code.startsWith("//", offset)) {
      const end = code.indexOf("\n", offset + 2);
      offset = end < 0 ? code.length : end;
      return true;
    }
    if (code.startsWith("/*", offset)) {
      const end = code.indexOf("*/", offset + 2);
      offset = end < 0 ? code.length : end + 2;
      return true;
    }
    return false;
  };
  const balanced = (closing: string) => {
    const stack = [closing];
    offset++;
    while (offset < code.length && stack.length) {
      if (comment()) continue;
      const char = code[offset]!;
      if (char === '"' || char === "'" || char === "`") { quote(char); continue; }
      if (char === stack.at(-1)) stack.pop();
      else if (char === "{") stack.push("}");
      else if (char === "(") stack.push(")");
      else if (char === "[") stack.push("]");
      offset++;
    }
  };
  const jsx = () => {
    let depth = 0;
    do {
      if (code[offset] === "<") {
        const closing = code[offset + 1] === "/";
        offset++;
        while (offset < code.length && code[offset] !== ">") {
          if (code[offset] === '"' || code[offset] === "'") quote(code[offset]!);
          else if (code[offset] === "{") balanced("}");
          else offset++;
        }
        const selfClosing = code[offset - 1] === "/";
        if (offset < code.length) offset++;
        depth += closing ? -1 : selfClosing ? 0 : 1;
      } else if (code[offset] === "{") balanced("}");
      else offset++;
    } while (offset < code.length && depth > 0);
  };
  while (offset < code.length) {
    if (comment()) continue;
    const char = code[offset]!;
    if (/\s/.test(char)) { offset++; continue; }
    if (char === '"' || char === "'" || char === "`") { quote(char); tokens.push("literal"); continue; }
    if (char === "/" && [undefined, "=", ":", ",", "return", ">", "!", "?", ";"].includes(tokens.at(-1))) {
      offset++;
      let inClass = false;
      while (offset < code.length) {
        const part = code[offset++]!;
        if (part === "\\") offset++;
        else if (part === "[") inClass = true;
        else if (part === "]") inClass = false;
        else if (part === "/" && !inClass) break;
      }
      while (/[a-z]/i.test(code[offset] ?? "")) offset++;
      tokens.push("literal"); continue;
    }
    // A comma after the first type parameter is TSX's unambiguous generic
    // arrow syntax, never a JSX opening tag. Leave it in the token stream.
    const genericParameters = char === "<" && /^<[A-Za-z_$][\w$]*\s*,/.test(code.slice(offset));
    if (char === "<" && !genericParameters && /[A-Za-z>]/.test(code[offset + 1] ?? "") &&
        ["=", ">", "return", "(", ":"].includes(tokens.at(-1) ?? "")) {
      jsx(); tokens.push("jsx"); continue;
    }
    if (char === "{") {
      // Export lists are the only brace contents relevant at module scope.
      if (tokens.at(-1) === "export") {
        tokens.push(char); offset++;
        while (offset < code.length && code[offset] !== "}") {
          if (comment()) continue;
          if (/\s/.test(code[offset]!)) { offset++; continue; }
          const word = /^[A-Za-z_$][\w$]*/.exec(code.slice(offset));
          tokens.push(word?.[0] ?? code[offset]!);
          offset += word?.[0].length ?? 1;
        }
        tokens.push("}"); if (offset < code.length) offset++;
      } else { balanced("}"); tokens.push("block"); }
      continue;
    }
    if (char === "(" || char === "[") { balanced(char === "(" ? ")" : "]"); tokens.push("group"); continue; }
    const word = /^[A-Za-z_$][\w$]*/.exec(code.slice(offset));
    tokens.push(word?.[0] ?? char);
    offset += word?.[0].length ?? 1;
  }
  return tokens;
}

function exportsMount(tokens: string[]): boolean {
  for (let index = 0; index < tokens.length; index++) {
    if (tokens[index] !== "export") continue;
    const next = tokens[index + 1];
    if (next === "default") return true;
    if (["function", "const", "let", "var", "class"].includes(next ?? "") && tokens[index + 2] === "App") return true;
    if (next !== "{") continue;
    let item: string[] = [];
    for (let cursor = index + 2; cursor < tokens.length; cursor++) {
      const token = tokens[cursor]!;
      if (token === "," || token === "}") {
        const exported = item.includes("as") ? item[item.indexOf("as") + 1] : item[0];
        if (exported === "default" || exported === "App") return true;
        item = [];
        if (token === "}") break;
      } else item.push(token);
    }
  }
  return false;
}

// The runtime mounts the entry's default export, or its `App` export.
export function normalizeReact(code: string): string | null {
  const text = code.trim();
  if (text.startsWith("<")) {
    return `export default function App() {\n  return (\n    <>\n${text}\n    </>\n  );\n}\n`;
  }
  const tokens = moduleTokens(text);
  if (exportsMount(tokens)) return text;
  const declaresApp = tokens.some((token, index) => {
    if (tokens[index + 1] !== "App") return false;
    if (["const", "let", "var"].includes(token)) return true;
    if (token !== "function" && token !== "class") return false;
    const previous = tokens[index - 1] === "async" ? tokens[index - 2] : tokens[index - 1];
    return !["=", ":", ",", "return", ">"].includes(previous ?? "");
  });
  if (declaresApp) {
    return `${text}\n\nexport default App;\n`;
  }
  return null;
}

// What to tell the owner when the schema refuses a candidate: size only if size is what failed.
export function describeSourceFailure(candidate: ScreenSource): string {
  const bytes = screenFilesBytes(candidate.files);
  return bytes > MAX_SCREEN_SOURCE_BYTES ? tooLargeMessage(bytes) : CANT_BUILD_MESSAGE;
}

export function buildPastedSource(code: string, kind: ScreenKind): PastedSource {
  let candidate: ScreenSource;
  let removedStylesheets: string[] = [];
  if (kind === "react") {
    const normalized = normalizeReact(code);
    if (normalized === null) return { ok: false, message: NO_EXPORT_MESSAGE };
    candidate = { kind, files: { "App.tsx": normalized }, entry: "App.tsx" };
  } else {
    const stripped = stripExternalStylesheets(code.trim());
    removedStylesheets = stripped.removed;
    candidate = { kind, files: { "index.html": stripped.html }, entry: "index.html" };
  }
  const parsed = ScreenSourceSchema.safeParse(candidate);
  if (!parsed.success) return { ok: false, message: describeSourceFailure(candidate) };
  return removedStylesheets.length ? { ok: true, source: parsed.data, removedStylesheets } : { ok: true, source: parsed.data };
}
