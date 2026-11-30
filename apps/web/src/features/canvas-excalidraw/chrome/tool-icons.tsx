"use client";

import { ArrowUpRight, Circle, CodeXml, Diamond, Eraser, Frame, Hand, ImageIcon, MousePointer2, Pencil, Shapes, Slash, Square, Triangle, Type } from "lucide-react";
import { useLayoutEffect, useRef, useState, type ComponentType, type SVGProps } from "react";
import { HStack } from "@astryxdesign/core/HStack";
import type { DockTool } from "./tools";

type Icon = ComponentType<SVGProps<SVGSVGElement>>;

const GRID = 16;

function solidColor(color: string): [number, number, number] {
  const channels = color.match(/[\d.]+/g)?.slice(0, 3).map(Number);
  if (!channels || channels.length < 3 || channels.some((channel) => Number.isNaN(channel))) return [249, 249, 249];
  return [channels[0] ?? 249, channels[1] ?? 249, channels[2] ?? 249];
}

type Drawing = { icon: Icon; color: string };
const isSameDrawing = (a: Drawing | null, b: Drawing) => a?.icon === b.icon && a.color === b.color;

// Draws a Lucide outline onto a 16×16 grid and scales it up as hard pixels.
// It redraws only when the glyph or its color changes. The board re-renders its overlay on every
// pan, zoom and pointer move, and rasterising on each of those starved the page and left screens
// that were waking unable to finish (the Canvas zoom and live-edit e2e specs).
export function PixelIcon({ icon: Icon, size = 20 }: { icon: Icon; size?: number }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [ready, setReady] = useState(false);
  const drawn = useRef<Drawing | null>(null);
  const pending = useRef<(Drawing & { cancel: () => void }) | null>(null);

  useLayoutEffect(() => () => {
    pending.current?.cancel();
    pending.current = null;
  }, []);

  useLayoutEffect(() => {
    const target = canvas.current;
    const host = target?.parentElement;
    const svg = host?.querySelector("svg");
    if (!host || !svg || !target) return;
    const color = getComputedStyle(host).color;
    const wanted = { icon: Icon, color };
    if (isSameDrawing(drawn.current, wanted) || isSameDrawing(pending.current, wanted)) return;
    pending.current?.cancel();
    const clone = svg.cloneNode(true) as SVGSVGElement;
    clone.setAttribute("width", String(GRID));
    clone.setAttribute("height", String(GRID));
    clone.setAttribute("stroke", color);
    clone.setAttribute("stroke-width", "1.5");
    clone.setAttribute("color", color);
    const url = URL.createObjectURL(new Blob(
      [new XMLSerializer().serializeToString(clone)],
      { type: "image/svg+xml;charset=utf-8" },
    ));
    const image = new Image();
    let cancelled = false;
    const attempt = {
      ...wanted,
      cancel: () => {
        cancelled = true;
        URL.revokeObjectURL(url);
      },
    };
    pending.current = attempt;
    const settle = () => {
      if (pending.current === attempt) pending.current = null;
      URL.revokeObjectURL(url);
    };
    image.onload = () => {
      if (cancelled) return;
      const context = target.getContext("2d");
      if (!context) return settle();
      target.width = GRID;
      target.height = GRID;
      context.imageSmoothingEnabled = false;
      context.clearRect(0, 0, GRID, GRID);
      context.drawImage(image, 0, 0, GRID, GRID);
      // Anti-aliased fringe reads as a faded stroke. Keep a pixel only when it
      // is mostly covered, then paint it in the icon color at full opacity.
      const [red, green, blue] = solidColor(color);
      const pixels = context.getImageData(0, 0, GRID, GRID);
      const data = pixels.data;
      for (let i = 0; i < data.length; i += 4) {
        if ((data[i + 3] ?? 0) > 110) {
          data[i] = red;
          data[i + 1] = green;
          data[i + 2] = blue;
          data[i + 3] = 255;
        } else {
          data[i + 3] = 0;
        }
      }
      context.putImageData(pixels, 0, 0);
      drawn.current = wanted;
      setReady(true);
      settle();
    };
    image.onerror = settle;
    image.src = url;
  });

  return (
    <HStack as="span" className={ready ? "orion-pixel-icon is-ready" : "orion-pixel-icon"} width={size} height={size}>
      <Icon width={GRID} height={GRID} strokeWidth={1.5} aria-hidden />
      <canvas ref={canvas} width={GRID} height={GRID} aria-hidden />
    </HStack>
  );
}

// Lucide's rounded outline set, one weight throughout.
export const TOOL_ICONS: Record<DockTool | "shapes" | "triangle" | "code", Icon> = {
  select: MousePointer2,
  hand: Hand,
  frame: Frame,
  pen: Pencil,
  shapes: Shapes,
  rectangle: Square,
  ellipse: Circle,
  triangle: Triangle,
  diamond: Diamond,
  line: Slash,
  arrow: ArrowUpRight,
  text: Type,
  image: ImageIcon,
  eraser: Eraser,
  code: CodeXml,
};
