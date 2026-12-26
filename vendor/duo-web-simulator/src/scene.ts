import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js';
import { poses, type DuoMode, type Pose, type ScreenLayout } from './poses';

// Illustrative proportions from duo-web-simulator, not CAD or measured hardware.
const HALF_WIDTH = 1.48;
const HEIGHT = 2.62;
const DEPTH = 0.115;
const GAP = 0.001;
const HINGE_HAIRLINE = 0.0014;
const OUTER_BEZEL = 0.038;
const SCREEN_WIDTH = HALF_WIDTH - OUTER_BEZEL - HINGE_HAIRLINE;
const SCREEN_HEIGHT = HEIGHT - 0.078;
const GLASS_WIDTH = HALF_WIDTH - 0.018 - HINGE_HAIRLINE;
const GLASS_HEIGHT = HEIGHT - 0.04;

const SHOTS = {
  outer: '/screens/duo-outer.png',
  open: '/screens/duo-open.png',
  talk: '/screens/duo-talk.png',
} as const;

type ShotName = keyof typeof SHOTS;

function loadImage(src: string) {
  return new Promise<HTMLImageElement>((resolve, reject) => {
    const image = new Image();
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error(`Could not load ${src}`));
    image.src = src;
  });
}

function canvasTexture(canvas: HTMLCanvasElement) {
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.anisotropy = 4;
  texture.needsUpdate = true;
  return texture;
}

function drawCover(
  ctx: CanvasRenderingContext2D,
  image: HTMLImageElement,
  dx: number,
  dy: number,
  dw: number,
  dh: number
) {
  const imageRatio = image.width / image.height;
  const targetRatio = dw / dh;
  let sx = 0;
  let sy = 0;
  let sw = image.width;
  let sh = image.height;
  if (imageRatio > targetRatio) {
    sw = image.height * targetRatio;
    sx = (image.width - sw) / 2;
  } else {
    sh = image.width / targetRatio;
    sy = (image.height - sh) / 2;
  }
  ctx.drawImage(image, sx, sy, sw, sh, dx, dy, dw, dh);
}

function paintOuter(image: HTMLImageElement) {
  const canvas = document.createElement('canvas');
  canvas.width = 698;
  canvas.height = 1016;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D is unavailable');
  ctx.fillStyle = '#000000';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  drawCover(ctx, image, 0, 0, canvas.width, canvas.height);
  return canvasTexture(canvas);
}

function paintOpenHalf(image: HTMLImageElement, side: -1 | 1) {
  // Stretch the landscape Talks capture across the unfolded inner display,
  // then give each half its matching slice so the hinge is only a hairline.
  const canvas = document.createElement('canvas');
  canvas.width = 900;
  canvas.height = 1126;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D is unavailable');
  ctx.fillStyle = '#000000';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  const full = document.createElement('canvas');
  full.width = 1800;
  full.height = 1126;
  const fullCtx = full.getContext('2d');
  if (!fullCtx) throw new Error('Canvas 2D is unavailable');
  fullCtx.drawImage(image, 0, 0, full.width, full.height);
  ctx.drawImage(
    full,
    side < 0 ? 0 : 900,
    0,
    900,
    1126,
    0,
    0,
    canvas.width,
    canvas.height
  );
  return canvasTexture(canvas);
}

function paintLaptopHalf(image: HTMLImageElement, half: 'top' | 'bottom') {
  // After the laptop pose rotates the model by 90°, each original half is a
  // landscape panel. Paint the Talks capture upright, then rotate it into the
  // half's local UVs so the watched clock stays above the hinge.
  const canvas = document.createElement('canvas');
  canvas.width = 852;
  canvas.height = 600;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D is unavailable');
  ctx.fillStyle = '#000000';
  ctx.fillRect(0, 0, canvas.width, canvas.height);

  const composed = document.createElement('canvas');
  composed.width = 1200;
  composed.height = 1706;
  const composedCtx = composed.getContext('2d');
  if (!composedCtx) throw new Error('Canvas 2D is unavailable');
  drawCover(composedCtx, image, 0, 0, composed.width, composed.height);

  const sliceTop = half === 'top' ? 0 : composed.height * 0.5;
  const sliceHeight = composed.height * 0.5;
  ctx.save();
  ctx.translate(canvas.width, 0);
  ctx.rotate(Math.PI / 2);
  ctx.drawImage(
    composed,
    0,
    sliceTop,
    composed.width,
    sliceHeight,
    0,
    0,
    canvas.height,
    canvas.width
  );
  ctx.restore();
  return canvasTexture(canvas);
}

function roundedScreen(
  width: number,
  height: number,
  radius: number,
  hinge: 'none' | 'left' | 'right' = 'none'
) {
  const hingeRadius = 0.006;
  const leftRadius = hinge === 'left' ? hingeRadius : radius;
  const rightRadius = hinge === 'right' ? hingeRadius : radius;
  const s = new THREE.Shape();
  const x = -width / 2,
    y = -height / 2;
  s.moveTo(x + leftRadius, y);
  s.lineTo(x + width - rightRadius, y);
  s.quadraticCurveTo(x + width, y, x + width, y + rightRadius);
  s.lineTo(x + width, y + height - rightRadius);
  s.quadraticCurveTo(x + width, y + height, x + width - rightRadius, y + height);
  s.lineTo(x + leftRadius, y + height);
  s.quadraticCurveTo(x, y + height, x, y + height - leftRadius);
  s.lineTo(x, y + leftRadius);
  s.quadraticCurveTo(x, y, x + leftRadius, y);
  const geometry = new THREE.ShapeGeometry(s, 12);
  const positions = geometry.getAttribute('position');
  const uv = geometry.getAttribute('uv');
  for (let i = 0; i < positions.count; i++) {
    uv.setXY(
      i,
      (positions.getX(i) + width / 2) / width,
      (positions.getY(i) + height / 2) / height
    );
  }
  return geometry;
}

export class PhoneScene {
  readonly renderer: THREE.WebGLRenderer;
  private readonly scene = new THREE.Scene();
  private readonly camera = new THREE.PerspectiveCamera(34, 1, 0.1, 50);
  private readonly model = new THREE.Group();
  private readonly left = new THREE.Group();
  private readonly bodyMaterial = new THREE.MeshStandardMaterial({
    color: '#3a3a3c',
    metalness: 0.72,
    roughness: 0.32,
  });
  private readonly targetRotation = new THREE.Quaternion();
  private readonly targetPosition = new THREE.Vector3();
  private readonly reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  private currentFold = 0;
  private targetFold = 0;
  private frame = 0;
  private lastFrame = 0;
  private moving = true;
  private disposed = false;
  private layout: ScreenLayout = 'outer';
  private readonly observer: ResizeObserver;
  private readonly environment: THREE.WebGLRenderTarget;
  private leftScreen: THREE.MeshBasicMaterial | undefined;
  private rightScreen: THREE.MeshBasicMaterial | undefined;
  private outerScreen: THREE.MeshBasicMaterial | undefined;
  private readonly rails: THREE.Mesh[] = [];
  private shots: Partial<Record<ShotName, HTMLImageElement>> = {};

  constructor(private readonly canvas: HTMLCanvasElement) {
    this.renderer = new THREE.WebGLRenderer({
      canvas,
      antialias: true,
      alpha: true,
      powerPreference: 'low-power',
    });
    this.renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    this.renderer.setClearColor('#000000', 0);
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.18;
    const pmrem = new THREE.PMREMGenerator(this.renderer);
    const room = new RoomEnvironment();
    this.environment = pmrem.fromScene(room, 0.04);
    this.scene.environment = this.environment.texture;
    room.dispose();
    pmrem.dispose();
    this.scene.add(new THREE.HemisphereLight('#ffffff', '#8f9993', 2.2));
    const key = new THREE.DirectionalLight('#fff7e6', 3);
    key.position.set(-3, 5, 7);
    this.scene.add(key);
    this.scene.add(this.model);
    this.buildPhone();
    this.camera.position.set(0, 0, 8.5);
    this.observer = new ResizeObserver(() => this.resize());
    this.observer.observe(canvas.parentElement!);
    document.addEventListener('visibilitychange', this.visibility);
    this.resize();
    this.setMode('outer', true);
  }

  async loadScreens() {
    const [outer, open, talk] = await Promise.all([
      loadImage(SHOTS.outer),
      loadImage(SHOTS.open),
      loadImage(SHOTS.talk),
    ]);
    this.shots = { outer, open, talk };
    this.applyLayout(this.layout);
    this.requestRender();
  }

  setMode(mode: DuoMode, immediate = false) {
    this.setPose(poses[mode], immediate);
  }

  setPose(pose: Pose, immediate = false) {
    this.targetRotation.setFromEuler(new THREE.Euler(...pose.rotation));
    this.camera.position.set(...pose.camera);
    this.camera.lookAt(0, 0, 0);
    this.targetFold = pose.fold;
    this.applyLayout(pose.layout);
    if (immediate || this.reducedMotion.matches) {
      this.model.quaternion.copy(this.targetRotation);
      this.currentFold = this.targetFold;
    }
    this.moving = true;
    this.requestRender();
  }

  private applyLayout(layout: ScreenLayout) {
    this.layout = layout;
    const outer = this.shots.outer;
    const open = this.shots.open;
    const talk = this.shots.talk;
    for (const rail of this.rails) rail.visible = layout === 'outer';
    if (this.outerScreen && outer) {
      this.replaceMap(this.outerScreen, paintOuter(outer));
    }
    if (!this.leftScreen || !this.rightScreen) return;
    if (layout === 'laptop' && talk) {
      this.replaceMap(this.leftScreen, paintLaptopHalf(talk, 'bottom'));
      this.replaceMap(this.rightScreen, paintLaptopHalf(talk, 'top'));
      return;
    }
    if (open) {
      this.replaceMap(this.leftScreen, paintOpenHalf(open, -1));
      this.replaceMap(this.rightScreen, paintOpenHalf(open, 1));
    }
  }

  private replaceMap(material: THREE.MeshBasicMaterial, texture: THREE.Texture) {
    material.map?.dispose();
    material.map = texture;
    material.needsUpdate = true;
  }

  private buildPhone() {
    const black = new THREE.MeshStandardMaterial({
      color: '#0c1012',
      roughness: 0.25,
    });
    const blank = new THREE.MeshBasicMaterial({ color: '#ffffff', toneMapped: false });
    const right = new THREE.Group();
    this.left.position.z = DEPTH / 2 + 0.008;
    right.position.z = DEPTH / 2 + 0.008;
    this.model.add(this.left, right);
    for (const [side, group] of [
      [-1, this.left],
      [1, right],
    ] as const) {
      const center = side * (HALF_WIDTH / 2 + GAP);
      const hinge = side < 0 ? 'right' : 'left';
      const shell = new THREE.Mesh(
        new RoundedBoxGeometry(HALF_WIDTH, HEIGHT, DEPTH, 4, 0.045),
        this.bodyMaterial
      );
      shell.position.set(center, 0, -DEPTH / 2 - 0.008);
      group.add(shell);
      const glass = new THREE.Mesh(
        roundedScreen(GLASS_WIDTH, GLASS_HEIGHT, 0.07, hinge),
        black
      );
      glass.position.set(side * (HINGE_HAIRLINE + GLASS_WIDTH / 2), 0, -0.003);
      group.add(glass);
      const material = blank.clone();
      const screen = new THREE.Mesh(
        roundedScreen(SCREEN_WIDTH, SCREEN_HEIGHT, 0.055, hinge),
        material
      );
      screen.position.set(side * (HINGE_HAIRLINE + SCREEN_WIDTH / 2), 0, 0);
      group.add(screen);
      if (side < 0) this.leftScreen = material;
      else this.rightScreen = material;
      const rail = new THREE.Mesh(
        new THREE.CylinderGeometry(0.052, 0.052, HEIGHT - 0.16, 24),
        this.bodyMaterial
      );
      rail.position.set(side * 0.021, 0, -0.066);
      group.add(rail);
      this.rails.push(rail);
    }
    this.outerScreen = blank.clone();
    const outer = new THREE.Mesh(
      roundedScreen(HALF_WIDTH - 0.105, HEIGHT - 0.115, 0.07),
      this.outerScreen
    );
    outer.rotation.y = Math.PI;
    outer.position.set(HALF_WIDTH / 2 + GAP, 0, -DEPTH - 0.02);
    right.add(outer);
    const back = new THREE.Mesh(
      new RoundedBoxGeometry(HALF_WIDTH - 0.055, HEIGHT - 0.055, 0.012, 4, 0.06),
      new THREE.MeshStandardMaterial({
        color: '#2c2c2e',
        metalness: 0.22,
        roughness: 0.38,
      })
    );
    back.position.set(-HALF_WIDTH / 2 - GAP, 0, -DEPTH - 0.017);
    this.left.add(back);
    const cameraBar = new THREE.Mesh(
      new RoundedBoxGeometry(1.17, 0.44, 0.09, 4, 0.1),
      this.bodyMaterial
    );
    cameraBar.position.set(-HALF_WIDTH / 2 - GAP, HEIGHT / 2 - 0.36, -DEPTH - 0.068);
    this.left.add(cameraBar);
    for (const x of [-1.07, -0.63]) {
      const ring = new THREE.Mesh(
        new THREE.CylinderGeometry(0.159, 0.159, 0.048, 40),
        black
      );
      ring.rotation.x = Math.PI / 2;
      ring.position.set(x, HEIGHT / 2 - 0.36, -DEPTH - 0.134);
      this.left.add(ring);
      const lens = new THREE.Mesh(
        new THREE.CircleGeometry(0.107, 40),
        new THREE.MeshStandardMaterial({
          color: '#102a3c',
          metalness: 0.7,
          roughness: 0.12,
        })
      );
      lens.rotation.y = Math.PI;
      lens.position.set(x, HEIGHT / 2 - 0.36, -DEPTH - 0.16);
      this.left.add(lens);
    }
    const button = new THREE.Mesh(
      new RoundedBoxGeometry(0.025, 0.28, 0.055, 2, 0.009),
      this.bodyMaterial
    );
    button.position.set(HALF_WIDTH + GAP + 0.008, 0.45, -0.065);
    right.add(button);
  }

  private resize() {
    const width = this.canvas.parentElement!.clientWidth;
    const height = this.canvas.parentElement!.clientHeight;
    if (!width || !height) return;
    this.renderer.setSize(width, height, false);
    this.camera.aspect = width / height;
    this.camera.fov = width / height < 0.85 ? 44 : 34;
    this.camera.updateProjectionMatrix();
    this.requestRender();
  }

  private visibility = () => {
    if (document.hidden) {
      cancelAnimationFrame(this.frame);
      this.frame = 0;
    } else this.requestRender();
  };

  private requestRender() {
    if (!this.frame && !this.disposed && !document.hidden)
      this.frame = requestAnimationFrame(this.render);
  }

  private render = (time: number) => {
    this.frame = 0;
    const dt = Math.min((time - this.lastFrame) / 1000 || 0.016, 0.05);
    this.lastFrame = time;
    const step = this.reducedMotion.matches ? 1 : 1 - Math.exp(-10 * dt);
    this.currentFold = THREE.MathUtils.lerp(this.currentFold, this.targetFold, step);
    this.model.quaternion.slerp(this.targetRotation, step);
    this.left.rotation.y = Math.PI - THREE.MathUtils.degToRad(this.currentFold);
    const midpoint = (HALF_WIDTH / 2) * (1 - Math.cos(this.left.rotation.y));
    this.targetPosition.set(-midpoint, 0, 0).applyQuaternion(this.model.quaternion);
    this.model.position.copy(this.targetPosition);
    this.renderer.render(this.scene, this.camera);
    this.canvas.dataset.fold = String(Math.round(this.currentFold));
    this.moving =
      Math.abs(this.currentFold - this.targetFold) > 0.01 ||
      this.model.quaternion.angleTo(this.targetRotation) > 0.0001;
    if (this.moving) this.requestRender();
  };

  dispose() {
    this.disposed = true;
    cancelAnimationFrame(this.frame);
    this.observer.disconnect();
    document.removeEventListener('visibilitychange', this.visibility);
    const geometries = new Set<THREE.BufferGeometry>();
    const materials = new Set<THREE.Material>();
    const textures = new Set<THREE.Texture>();
    this.scene.traverse((object) => {
      if (!(object instanceof THREE.Mesh)) return;
      geometries.add(object.geometry);
      for (const material of Array.isArray(object.material)
        ? object.material
        : [object.material]) {
        materials.add(material);
        if ('map' in material && material.map) textures.add(material.map);
      }
    });
    geometries.forEach((geometry) => {
      geometry.dispose();
    });
    materials.forEach((material) => {
      material.dispose();
    });
    textures.forEach((texture) => {
      texture.dispose();
    });
    this.environment.dispose();
    this.renderer.dispose();
  }
}
