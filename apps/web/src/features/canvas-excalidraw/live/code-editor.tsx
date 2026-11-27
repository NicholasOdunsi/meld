"use client";
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { Annotation, Compartment, EditorState, Prec } from "@codemirror/state";
import { EditorView, keymap } from "@codemirror/view";
import { javascript } from "@codemirror/lang-javascript";
import { html } from "@codemirror/lang-html";
import { css } from "@codemirror/lang-css";
import { setDiagnostics } from "@codemirror/lint";
import { VStack } from "@astryxdesign/core/VStack";
import { HStack } from "@astryxdesign/core/HStack";
import { Button } from "@astryxdesign/core/Button";
import { Banner } from "@astryxdesign/core/Banner";
import { Copy, Download } from "lucide-react";
import { PixelIcon } from "../chrome/tool-icons";
import type { CompileError } from "@meld/screen-runtime";
import type { ScreenSource } from "@meld/screen-runtime/source";
import type { Files } from "@meld/screen-runtime/edit/types";
import { copyFile, downloadSource } from "./source-export";
import { codeExtensions } from "./code-theme";
import { pageIsDark } from "./page-dark";
import { ICON_SIZE } from "./inspector-theme";

const external = Annotation.define<boolean>();
const permissions = new WeakMap<EditorView, Compartment>();
const themes = new WeakMap<EditorView, Compartment>();
export type EditorHandlers = {
  editable: boolean;
  /** Dark or light code colours; defaults to whatever the page background is. */
  dark?: boolean;
  change: (text: string) => void;
  undo: () => void;
  redo: () => void;
};
function language(path: string) {
  if (/\.html?$/i.test(path)) return html();
  if (/\.css$/i.test(path)) return css();
  if (/\.[jt]sx?$/i.test(path))
    return javascript({
      jsx: /x$/i.test(path),
      typescript: /\.tsx?$/i.test(path),
    });
  return [];
}
export function createFileEditor(
  parent: HTMLElement,
  path: string,
  initial: string,
  h: EditorHandlers,
): EditorView {
  const permission = new Compartment();
  const theme = new Compartment();
  const historyKey = (act: () => void) => () => {
    if (h.editable) act();
    return true;
  };
  const view = new EditorView({
    parent,
    state: EditorState.create({
      doc: initial,
      extensions: [
        language(path),
        theme.of(codeExtensions(h.dark ?? pageIsDark() ?? true)),
        permission.of([
          EditorState.readOnly.of(!h.editable),
          EditorView.editable.of(h.editable),
        ]),
        EditorView.contentAttributes.of({ "aria-label": "Source for " + path }),
        Prec.highest(
          keymap.of([
            { key: "Mod-z", run: historyKey(h.undo), stopPropagation: true },
            {
              key: "Mod-Shift-z",
              run: historyKey(h.redo),
              stopPropagation: true,
            },
            { key: "Ctrl-y", run: historyKey(h.redo), stopPropagation: true },
          ]),
        ),
        EditorView.updateListener.of((update) => {
          if (
            update.docChanged &&
            !update.transactions.some((transaction) =>
              transaction.annotation(external),
            )
          )
            h.change(update.state.doc.toString());
        }),
      ],
    }),
  });
  permissions.set(view, permission);
  themes.set(view, theme);
  return view;
}
export function syncSource(view: EditorView, text: string) {
  if (view.state.doc.toString() === text) return;
  const selection = view.state.selection.main;
  view.dispatch({
    changes: { from: 0, to: view.state.doc.length, insert: text },
    selection: {
      anchor: Math.min(selection.anchor, text.length),
      head: Math.min(selection.head, text.length),
    },
    annotations: external.of(true),
  });
}
export function syncIssues(
  view: EditorView,
  path: string,
  issues: CompileError[],
) {
  const doc = view.state.doc;
  const list = issues.flatMap((issue) => {
    if (
      issue.file !== path ||
      issue.line === undefined ||
      issue.column === undefined ||
      issue.line < 1 ||
      issue.line > doc.lines ||
      !Number.isInteger(issue.line) ||
      !Number.isFinite(issue.column)
    )
      return [];
    const line = doc.line(issue.line);
    const from = Math.min(
      line.to,
      line.from + Math.max(0, Math.floor(issue.column)),
    );
    return [
      {
        from,
        to: Math.min(line.to, from + 1),
        severity: "error" as const,
        message: issue.message,
      },
    ];
  });
  view.dispatch(setDiagnostics(view.state, list));
}
export type CodeEditorProps = {
  source: ScreenSource;
  onChange: (files: Files) => void;
  readOnly?: boolean;
  issues?: CompileError[];
  onUndo?: () => void;
  onRedo?: () => void;
  onActiveFileChange?: (path: string) => void;
  name?: string;
  /** Dark or light code colours; defaults to the page background. */
  dark?: boolean;
};
export function CodeEditor(props: CodeEditorProps) {
  const [chosen, setChosen] = useState(props.source.entry);
  const path = Object.hasOwn(props.source.files, chosen)
    ? chosen
    : props.source.entry;
  const [failure, setFailure] = useState<{
    message: string;
    action: "copy" | "download";
  } | null>(null);
  const host = useRef<HTMLElement | null>(null);
  const editor = useRef<EditorView | null>(null);
  const latest = useRef(props);
  useLayoutEffect(() => {
    latest.current = props;
  });
  const positions = useRef(
    new Map<
      string,
      { anchor: number; head: number; top: number; left: number }
    >(),
  );
  const [pageDark] = useState(pageIsDark);
  const dark = props.dark ?? pageDark ?? true;
  const handlers = useRef<EditorHandlers>({
    editable: !props.readOnly,
    dark,
    change: (text) => {
      const current = latest.current;
      const active =
        editor.current?.contentDOM
          .getAttribute("aria-label")
          ?.slice("Source for ".length) ?? current.source.entry;
      current.onChange({ ...current.source.files, [active]: text });
    },
    undo: () => latest.current.onUndo?.(),
    redo: () => latest.current.onRedo?.(),
  });
  useLayoutEffect(() => {
    handlers.current.editable = !props.readOnly;
  }, [props.readOnly]);
  useLayoutEffect(() => {
    handlers.current.dark = dark;
  }, [dark]);
  useEffect(() => {
    if (!host.current) return;
    const view = createFileEditor(
      host.current,
      path,
      latest.current.source.files[path],
      handlers.current,
    );
    editor.current = view;
    const filePositions = positions.current;
    const saved = filePositions.get(path);
    if (saved) {
      view.dispatch({
        selection: {
          anchor: Math.min(saved.anchor, view.state.doc.length),
          head: Math.min(saved.head, view.state.doc.length),
        },
      });
      view.scrollDOM.scrollTop = saved.top;
      view.scrollDOM.scrollLeft = saved.left;
    }
    latest.current.onActiveFileChange?.(path);
    return () => {
      const selection = view.state.selection.main;
      filePositions.set(path, {
        anchor: selection.anchor,
        head: selection.head,
        top: view.scrollDOM.scrollTop,
        left: view.scrollDOM.scrollLeft,
      });
      view.destroy();
      if (editor.current === view) editor.current = null;
    };
  }, [path]);
  useEffect(() => {
    const view = editor.current;
    if (view) syncSource(view, props.source.files[path]);
  }, [props.source, path]);
  useEffect(() => {
    const view = editor.current;
    if (view) syncIssues(view, path, props.issues ?? []);
  }, [props.issues, path]);
  useEffect(() => {
    const view = editor.current;
    const permission = view && permissions.get(view);
    if (view && permission)
      view.dispatch({
        effects: permission.reconfigure([
          EditorState.readOnly.of(!!props.readOnly),
          EditorView.editable.of(!props.readOnly),
        ]),
      });
  }, [props.readOnly, path]);
  useEffect(() => {
    const view = editor.current;
    const theme = view && themes.get(view);
    if (view && theme)
      view.dispatch({ effects: theme.reconfigure(codeExtensions(dark)) });
  }, [dark, path]);
  async function perform(action: "copy" | "download") {
    try {
      if (action === "copy") await copyFile(latest.current.source, path);
      else
        await downloadSource(
          latest.current.source,
          latest.current.name ?? "screen",
        );
      setFailure(null);
    } catch (error) {
      setFailure({
        message:
          error instanceof Error
            ? error.message
            : "This source could not be exported.",
        action,
      });
    }
  }
  const files = Object.keys(props.source.files);
  const issues = props.issues ?? [];
  return (
    <VStack gap={0} className="orion-code orion-i-scope">
      <header className="orion-code__bar">
        {files.length > 1 ? (
          <HStack role="group" aria-label="Files" className="orion-seg orion-seg--small">
            {files.map((file) => (
              <button
                key={file}
                type="button"
                className="orion-seg__tab"
                aria-pressed={file === path}
                onClick={() => setChosen(file)}
              >
                {file}
              </button>
            ))}
          </HStack>
        ) : (
          <p className="orion-code__path">{path}</p>
        )}
        <HStack gap={0} className="orion-code__actions">
          <button
            type="button"
            className="orion-i-iconbtn"
            aria-label="Copy"
            title="Copy"
            onClick={() => void perform("copy")}
          >
            <PixelIcon icon={Copy} size={ICON_SIZE.bar} />
          </button>
          <button
            type="button"
            className="orion-i-iconbtn"
            aria-label="Download"
            title="Download"
            onClick={() => void perform("download")}
          >
            <PixelIcon icon={Download} size={ICON_SIZE.bar} />
          </button>
        </HStack>
      </header>
      {failure ? (
        <Banner
          status="error"
          title={failure.message}
          endContent={
            <Button
              label="Retry"
              onClick={() => void perform(failure.action)}
            />
          }
        />
      ) : null}
      <VStack ref={host} className="orion-code__host" />
      {issues.length ? (
        <ul className="orion-code__issues">
          {issues.map((issue, index) => (
            <li key={index} className="orion-code__issue">
              {issue.line === undefined
                ? issue.message
                : `${issue.line}:${(issue.column ?? 0) + 1} ${issue.message}`}
              {issue.file ? (
                <small className="orion-code__issue-file">{issue.file}</small>
              ) : null}
            </li>
          ))}
        </ul>
      ) : null}
    </VStack>
  );
}
export default CodeEditor;
