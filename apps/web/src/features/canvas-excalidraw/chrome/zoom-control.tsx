"use client";

import { Card } from "@astryxdesign/core/Card";
import { HStack } from "@astryxdesign/core/HStack";
import { IconButton } from "@astryxdesign/core/IconButton";
import { Text } from "@astryxdesign/core/Text";
import { Minus, Plus } from "lucide-react";
import { PixelIcon } from "./tool-icons";
import { stepZoom, zoomAroundCenter, type Point, type Viewport } from "./zoom";

// Zooms about `anchor` (board px: the open screen) when given, else the centre of the visible board.
export function ZoomControl({ view, anchor, onZoom }: { view: Viewport; anchor?: Point; onZoom: (next: { scrollX: number; scrollY: number; zoom: number }) => void }) {
  return (
    <Card padding={0.5} style={{ position: "absolute", insetInlineEnd: "var(--spacing-3)", bottom: "var(--spacing-3)", zIndex: 5 }}>
      <HStack gap={1} align="center">
        <IconButton label="Zoom out" variant="ghost" size="sm" icon={<PixelIcon icon={Minus} size={16} />} onClick={() => onZoom(zoomAroundCenter(view, stepZoom(view.zoom, -1), anchor))} />
        <Text type="label" aria-live="polite">{Math.round(view.zoom * 100)}%</Text>
        <IconButton label="Zoom in" variant="ghost" size="sm" icon={<PixelIcon icon={Plus} size={16} />} onClick={() => onZoom(zoomAroundCenter(view, stepZoom(view.zoom, 1), anchor))} />
      </HStack>
    </Card>
  );
}
