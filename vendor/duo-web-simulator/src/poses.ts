export type DuoMode = 'outer' | 'inner' | 'book' | 'laptop';
export type ScreenLayout = 'outer' | 'open' | 'laptop';

export type Pose = {
  id: DuoMode;
  fold: number;
  rotation: [number, number, number];
  camera: [number, number, number];
  layout: ScreenLayout;
};

export const poses: Record<DuoMode, Pose> = {
  outer: {
    id: 'outer',
    fold: 0,
    rotation: [0.08, Math.PI + 0.3, -0.06],
    camera: [0, 0, 7.2],
    layout: 'outer',
  },
  inner: {
    id: 'inner',
    fold: 180,
    rotation: [0, 0, 0],
    camera: [0, 0, 7.4],
    layout: 'open',
  },
  book: {
    id: 'book',
    fold: 118,
    rotation: [0.1, -0.28, 0.02],
    camera: [0, 0.12, 7.6],
    layout: 'open',
  },
  laptop: {
    id: 'laptop',
    fold: 92,
    rotation: [0.34, 0.12, Math.PI / 2],
    camera: [0, 0.18, 6.9],
    layout: 'laptop',
  },
};

export function isDuoMode(value: string | null): value is DuoMode {
  return value === 'outer' || value === 'inner' || value === 'book' || value === 'laptop';
}
