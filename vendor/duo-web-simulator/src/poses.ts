export type DuoMode = 'outer' | 'inner' | 'book' | 'laptop';
export type ScreenLayout = 'outer' | 'open' | 'laptop';

export type Pose = {
  id: DuoMode;
  fold: number;
  rotation: [number, number, number];
  camera: [number, number, number];
  layout: ScreenLayout;
};

// Camera, fold, and rotation values come from watreesir/duo-web-simulator.
// Closed, landscape, unfold, and seated are the GitHub views that match
// Takt's outer, inner, book, and laptop modes.
export const poses: Record<DuoMode, Pose> = {
  outer: {
    id: 'outer',
    fold: 0,
    rotation: [0.08, Math.PI + 0.3, -0.06],
    camera: [0, 0, 8.5],
    layout: 'outer',
  },
  inner: {
    id: 'inner',
    fold: 180,
    rotation: [0, 0, 0],
    camera: [0, 0, 8.5],
    layout: 'open',
  },
  book: {
    id: 'book',
    fold: 150,
    rotation: [0.12, -0.32, 0.1],
    camera: [0, 0.3, 8.5],
    layout: 'open',
  },
  laptop: {
    id: 'laptop',
    fold: 90,
    rotation: [0.5, 0.2, Math.PI / 2],
    camera: [0, 0.2, 8.5],
    layout: 'laptop',
  },
};

export function isDuoMode(value: string | null): value is DuoMode {
  return value === 'outer' || value === 'inner' || value === 'book' || value === 'laptop';
}

export function clampFold(value: number) {
  return Number.isFinite(value) ? Math.max(0, Math.min(180, value)) : 150;
}
