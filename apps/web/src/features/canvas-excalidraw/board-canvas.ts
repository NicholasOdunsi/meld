// True only for Excalidraw's own drawing canvases. Other <canvas> elements sit inside Canvas
// controls (the pixel icons in the zoom buttons, the dock and the screen pill), and a click on one
// of those is a click on a control, not on the board.
export const isBoardCanvas = (target: EventTarget | null): target is HTMLCanvasElement =>
  target instanceof HTMLCanvasElement && target.classList.contains("excalidraw__canvas");
