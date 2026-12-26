import { poses } from './poses';
import { loadTalkScreens, PhoneScene } from './scene';

const LICENSE_NOTICE =
  'Takt Duo viewer. Phone renderer from watreesir/duo-web-simulator (MIT, Copyright (c) 2026 watreesir) and three.js 0.186.0 (MIT).';

type DuoMode = 'outer' | 'inner' | 'book' | 'laptop';

const taktPoseIds: Record<DuoMode, string> = {
  outer: 'closed',
  inner: 'landscape',
  book: 'unfold',
  laptop: 'seated',
};

type DuoViewer = {
  setMode: (mode: string) => void;
  dispose: () => void;
};

declare global {
  interface Window {
    taktDuoViewer?: DuoViewer;
  }
}

function isDuoMode(value: string | null): value is DuoMode {
  return value === 'outer' || value === 'inner' || value === 'book' || value === 'laptop';
}

function poseById(id: string) {
  return poses.find((pose) => pose.id === id) ?? poses[0];
}

function currentMode(stage: HTMLElement): DuoMode {
  const mode = stage.getAttribute('data-mode');
  return isDuoMode(mode) ? mode : 'outer';
}

async function mount() {
  const stage = document.querySelector<HTMLElement>('[data-duo-stage]');
  const canvas = document.querySelector<HTMLCanvasElement>('[data-duo-viewer]');
  if (!stage || !canvas) return;

  let scene: PhoneScene | undefined;
  const fallback = () => {
    stage.dataset.viewer = 'fallback';
    canvas.hidden = true;
    scene?.dispose();
    scene = undefined;
    window.taktDuoViewer = undefined;
  };

  const showMode = (mode: DuoMode, immediate = false) => {
    scene?.setPose(poseById(taktPoseIds[mode]), immediate);
  };

  try {
    await loadTalkScreens();
    scene = new PhoneScene(canvas, () => {
      /* Orbit stays on the prototype canvas. */
    });
    showMode(currentMode(stage), true);
    canvas.hidden = false;
    canvas.dataset.license = LICENSE_NOTICE;
    stage.dataset.viewer = 'ready';
  } catch {
    fallback();
    return;
  }

  canvas.addEventListener('webglcontextlost', (event) => {
    event.preventDefault();
    fallback();
  });

  window.taktDuoViewer = {
    setMode(mode: string) {
      if (!scene || !isDuoMode(mode)) return;
      showMode(mode);
    },
    dispose() {
      fallback();
    },
  };

  window.addEventListener('pagehide', (event) => {
    if (!event.persisted) scene?.dispose();
  });
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', () => {
    void mount();
  });
} else {
  void mount();
}
