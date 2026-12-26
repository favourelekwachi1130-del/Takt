export type Pose = {
  id: string;
  label: string;
  title: string;
  description: string;
  fold: number;
  rotation: [number, number, number];
  camera: [number, number, number];
};

export const poses: readonly Pose[] = [
  {
    id: 'unfold',
    label: 'Unfold',
    title: 'The unfolding',
    description: 'A continuous canvas, built from two halves and one hinge.',
    fold: 150,
    rotation: [0.12, -0.32, 0.1],
    camera: [0, 0.3, 8.5],
  },
  {
    id: 'landscape',
    label: 'Landscape',
    title: 'Room to think',
    description:
      'Open the canvas. See how a wider surface changes the composition.',
    fold: 180,
    rotation: [0, 0, 0],
    camera: [0, 0, 8.5],
  },
  {
    id: 'portrait',
    label: 'Portrait',
    title: 'A fresh perspective',
    description:
      'The same surface, rotated. Explore the geometry of portrait layouts.',
    fold: 180,
    rotation: [0, 0, -Math.PI / 2],
    camera: [0, 0, 8.5],
  },
  {
    id: 'closed',
    label: 'Closed',
    title: 'A smaller silhouette',
    description:
      'Fold inward to reveal the outer display and the paired edges.',
    fold: 0,
    rotation: [0.08, Math.PI + 0.3, -0.06],
    camera: [0, 0, 8.5],
  },
  {
    id: 'seated',
    label: 'Seated',
    title: 'Take a seat',
    description:
      'A right-angle fold turns one panel into a base and the other into a display.',
    fold: 90,
    rotation: [0.5, 0.2, Math.PI / 2],
    camera: [0, 0.2, 8.5],
  },
  {
    id: 'standing',
    label: 'Standing',
    title: 'Find your balance',
    description:
      'A partly open hinge gives the upright form a new sense of depth.',
    fold: 65,
    rotation: [0.12, -0.85, 0],
    camera: [0, 0.2, 8.5],
  },
  {
    id: 'details',
    label: 'Details',
    title: 'Behind the surface',
    description:
      'Explore the procedural frame, hinge and camera rings. No durability claims.',
    fold: 155,
    rotation: [0.18, Math.PI - 0.4, -0.12],
    camera: [0, 0, 8.5],
  },
];

export function clampFold(value: number) {
  return Number.isFinite(value) ? Math.max(0, Math.min(180, value)) : 150;
}

export type DuoMode = 'outer' | 'inner' | 'book' | 'laptop';

export const taktPoseIds: Record<DuoMode, string> = {
  outer: 'closed',
  inner: 'landscape',
  book: 'unfold',
  laptop: 'seated',
};

export function isDuoMode(value: string | null): value is DuoMode {
  return value === 'outer' || value === 'inner' || value === 'book' || value === 'laptop';
}

export function poseById(id: string) {
  return poses.find((pose) => pose.id === id) ?? poses[0];
}
