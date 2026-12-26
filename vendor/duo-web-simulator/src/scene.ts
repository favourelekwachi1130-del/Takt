import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js';
import { clampFold, type Pose } from './poses';

// Deliberately illustrative proportions, not CAD or measured hardware.
const HALF_WIDTH = 1.48;
const HEIGHT = 2.62;
const DEPTH = 0.115;
const GAP = 0.018;

const SHOTS = {
  outer: '/screens/duo-outer.png',
  open: '/screens/duo-open.png',
  talk: '/screens/duo-talk.png',
} as const;

function loadTexture(src: string) {
  return new Promise<THREE.Texture>((resolve, reject) => {
    new THREE.TextureLoader().load(
      src,
      (texture) => {
        texture.colorSpace = THREE.SRGBColorSpace;
        texture.anisotropy = 4;
        resolve(texture);
      },
      undefined,
      () => reject(new Error(`Could not load ${src}`))
    );
  });
}

function paintLaptopHalf(
  image: CanvasImageSource,
  half: 'top' | 'bottom'
) {
  // Seated pose rotates the model by 90°, so each half is viewed as a landscape
  // panel. Paint the Talks capture upright, then rotate it into the half's UVs.
  const canvas = document.createElement('canvas');
  canvas.width = 600;
  canvas.height = Math.round(
    600 * ((HEIGHT - 0.1) / (HALF_WIDTH - 0.095))
  );
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D is unavailable');
  ctx.fillStyle = '#000000';
  ctx.fillRect(0, 0, canvas.width, canvas.height);

  const width =
    'width' in image && typeof image.width === 'number' ? image.width : 1200;
  const height =
    'height' in image && typeof image.height === 'number' ? image.height : 1706;
  const sliceTop = half === 'top' ? 0 : height * 0.5;
  const sliceHeight = height * 0.5;
  const destW = canvas.height;
  const destH = canvas.width;
  const scale = Math.max(destW / width, destH / sliceHeight);
  const drawW = width * scale;
  const drawH = sliceHeight * scale;
  ctx.save();
  ctx.beginPath();
  ctx.rect(0, 0, canvas.width, canvas.height);
  ctx.clip();
  ctx.translate(canvas.width, 0);
  ctx.rotate(Math.PI / 2);
  ctx.drawImage(
    image,
    0,
    sliceTop,
    width,
    sliceHeight,
    (destW - drawW) / 2,
    (destH - drawH) / 2,
    drawW,
    drawH
  );
  ctx.restore();
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.anisotropy = 4;
  texture.needsUpdate = true;
  return texture;
}

function placeholderArt(outer = false) {
  const canvas = document.createElement('canvas');
  canvas.width = outer ? 512 : 1024;
  canvas.height = 896;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D is unavailable');
  ctx.fillStyle = '#163e41';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.anisotropy = 4;
  return texture;
}

function roundedScreen(width: number, height: number, radius: number) {
  const s = new THREE.Shape();
  const x = -width / 2,
    y = -height / 2;
  s.moveTo(x + radius, y);
  s.lineTo(x + width - radius, y);
  s.quadraticCurveTo(x + width, y, x + width, y + radius);
  s.lineTo(x + width, y + height - radius);
  s.quadraticCurveTo(x + width, y + height, x + width - radius, y + height);
  s.lineTo(x + radius, y + height);
  s.quadraticCurveTo(x, y + height, x, y + height - radius);
  s.lineTo(x, y + radius);
  s.quadraticCurveTo(x, y, x + radius, y);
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
  private readonly controls: OrbitControls;
  private readonly model = new THREE.Group();
  private readonly left = new THREE.Group();
  private readonly bodyMaterial = new THREE.MeshStandardMaterial({
    color: '#bfc4c4',
    metalness: 0.82,
    roughness: 0.28,
  });
  private readonly targetRotation = new THREE.Quaternion();
  private readonly targetPosition = new THREE.Vector3();
  private readonly reducedMotion = matchMedia(
    '(prefers-reduced-motion: reduce)'
  );
  private currentFold = 150;
  private targetFold = 150;
  private frame = 0;
  private lastFrame = 0;
  private moving = true;
  private disposed = false;
  private readonly observer: ResizeObserver;
  private readonly environment: THREE.WebGLRenderTarget;
  private readonly innerScreens: THREE.Mesh[] = [];
  private outerScreen: THREE.Mesh | undefined;
  private openArt: THREE.Texture | undefined;
  private talkArt: THREE.Texture | undefined;
  private outerArt: THREE.Texture | undefined;
  private showTalk = false;

  constructor(
    private readonly canvas: HTMLCanvasElement,
    onInteraction: () => void
  ) {
    this.renderer = new THREE.WebGLRenderer({
      canvas,
      antialias: true,
      alpha: true,
      preserveDrawingBuffer: true,
      powerPreference: 'low-power',
    });
    this.renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    this.renderer.setClearColor('#f3f2ed', 0);
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.25;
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
    this.camera.position.set(0, 0.3, 8.5);
    this.controls = new OrbitControls(this.camera, canvas);
    this.controls.enablePan = false;
    this.controls.enableDamping = false;
    this.controls.minDistance = 5.2;
    this.controls.maxDistance = 12;
    this.controls.zoomSpeed = 0.65;
    this.controls.addEventListener('start', onInteraction);
    this.controls.addEventListener('change', () => this.requestRender());
    this.observer = new ResizeObserver(() => this.resize());
    this.observer.observe(canvas.parentElement!);
    document.addEventListener('visibilitychange', this.visibility);
    this.resize();
  }

  private buildPhone() {
    const innerArt = placeholderArt();
    const black = new THREE.MeshStandardMaterial({
      color: '#0c1012',
      roughness: 0.25,
    });
    const right = new THREE.Group();
    this.left.position.z = DEPTH / 2 + 0.008;
    right.position.z = DEPTH / 2 + 0.008;
    this.model.add(this.left, right);
    for (const [side, group] of [
      [-1, this.left],
      [1, right],
    ] as const) {
      const center = side * (HALF_WIDTH / 2 + GAP);
      const shell = new THREE.Mesh(
        new RoundedBoxGeometry(HALF_WIDTH, HEIGHT, DEPTH, 4, 0.045),
        this.bodyMaterial
      );
      shell.position.set(center, 0, -DEPTH / 2 - 0.008);
      group.add(shell);
      const glass = new THREE.Mesh(
        roundedScreen(HALF_WIDTH - 0.045, HEIGHT - 0.045, 0.075),
        black
      );
      glass.position.set(center, 0, -0.003);
      group.add(glass);
      const texture = innerArt.clone();
      texture.repeat.x = 0.5;
      texture.offset.x = side < 0 ? 0 : 0.5;
      texture.needsUpdate = true;
      const screen = new THREE.Mesh(
        roundedScreen(HALF_WIDTH - 0.095, HEIGHT - 0.1, 0.06),
        new THREE.MeshBasicMaterial({ map: texture, toneMapped: false })
      );
      screen.position.set(center, 0, 0);
      group.add(screen);
      this.innerScreens.push(screen);
      const rail = new THREE.Mesh(
        new THREE.CylinderGeometry(0.052, 0.052, HEIGHT - 0.16, 24),
        this.bodyMaterial
      );
      rail.position.set(side * 0.021, 0, -0.066);
      group.add(rail);
    }
    innerArt.dispose();
    const outer = new THREE.Mesh(
      roundedScreen(HALF_WIDTH - 0.105, HEIGHT - 0.115, 0.07),
      new THREE.MeshBasicMaterial({ map: placeholderArt(true), toneMapped: false })
    );
    outer.rotation.y = Math.PI;
    outer.position.set(HALF_WIDTH / 2 + GAP, 0, -DEPTH - 0.02);
    right.add(outer);
    this.outerScreen = outer;
    const back = new THREE.Mesh(
      new RoundedBoxGeometry(
        HALF_WIDTH - 0.055,
        HEIGHT - 0.055,
        0.012,
        4,
        0.06
      ),
      new THREE.MeshStandardMaterial({
        color: '#e4e5df',
        metalness: 0.18,
        roughness: 0.35,
      })
    );
    back.position.set(-HALF_WIDTH / 2 - GAP, 0, -DEPTH - 0.017);
    this.left.add(back);
    const cameraBar = new THREE.Mesh(
      new RoundedBoxGeometry(1.17, 0.44, 0.09, 4, 0.1),
      this.bodyMaterial
    );
    cameraBar.position.set(
      -HALF_WIDTH / 2 - GAP,
      HEIGHT / 2 - 0.36,
      -DEPTH - 0.068
    );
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

  async loadScreens() {
    const [outer, open, talk] = await Promise.all([
      loadTexture(SHOTS.outer),
      loadTexture(SHOTS.open),
      loadTexture(SHOTS.talk),
    ]);
    if (this.disposed) {
      outer.dispose();
      open.dispose();
      talk.dispose();
      return;
    }
    this.outerArt = outer;
    this.openArt = open;
    this.talkArt = talk;
    this.applyScreens();
    this.requestRender();
  }

  private applyScreens() {
    const talkImage = this.talkArt?.image as CanvasImageSource | undefined;
    if (this.showTalk && talkImage) {
      this.innerScreens.forEach((screen, index) => {
        const material = screen.material as THREE.MeshBasicMaterial;
        const previous = material.map;
        material.map = paintLaptopHalf(
          talkImage,
          index === 0 ? 'bottom' : 'top'
        );
        material.needsUpdate = true;
        previous?.dispose();
      });
    } else if (this.openArt) {
      this.innerScreens.forEach((screen, index) => {
        const material = screen.material as THREE.MeshBasicMaterial;
        const previous = material.map;
        const texture = this.openArt!.clone();
        texture.repeat.x = 0.5;
        texture.offset.x = index === 0 ? 0 : 0.5;
        texture.needsUpdate = true;
        material.map = texture;
        material.needsUpdate = true;
        previous?.dispose();
      });
    }
    if (this.outerScreen && this.outerArt) {
      const material = this.outerScreen.material as THREE.MeshBasicMaterial;
      const previous = material.map;
      material.map = this.outerArt;
      material.needsUpdate = true;
      if (previous && previous !== this.outerArt) previous.dispose();
    }
  }

  setPose(pose: Pose, immediate = false) {
    this.targetRotation.setFromEuler(new THREE.Euler(...pose.rotation));
    this.camera.position.set(...pose.camera);
    this.controls.target.set(0, 0, 0);
    this.controls.update();
    this.targetFold = pose.fold;
    if (immediate || this.reducedMotion.matches) {
      this.model.quaternion.copy(this.targetRotation);
      this.currentFold = this.targetFold;
    }
    this.showTalk = pose.id === 'seated';
    this.applyScreens();
    this.moving = true;
    this.requestRender();
  }

  setFold(value: number) {
    this.targetFold = clampFold(value);
    if (this.reducedMotion.matches) this.currentFold = this.targetFold;
    this.moving = true;
    this.requestRender();
  }

  setFinish(finish: string) {
    this.bodyMaterial.color.set(
      finish === 'ink' ? '#404b52' : finish === 'sand' ? '#b6a38b' : '#bfc4c4'
    );
    this.requestRender();
  }

  capture() {
    this.renderer.render(this.scene, this.camera);
    return new Promise<Blob>((resolve, reject) =>
      this.canvas.toBlob(
        (blob) =>
          blob
            ? resolve(blob)
            : reject(new Error('Image export is unavailable')),
        'image/png'
      )
    );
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
    this.currentFold = THREE.MathUtils.lerp(
      this.currentFold,
      this.targetFold,
      step
    );
    this.model.quaternion.slerp(this.targetRotation, step);
    this.left.rotation.y = Math.PI - THREE.MathUtils.degToRad(this.currentFold);
    // Recenter the changing silhouette before applying its pose rotation.
    const midpoint = (HALF_WIDTH / 2) * (1 - Math.cos(this.left.rotation.y));
    this.targetPosition
      .set(-midpoint, 0, 0)
      .applyQuaternion(this.model.quaternion);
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
    this.controls.dispose();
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
        if (material.map) textures.add(material.map);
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
    this.openArt?.dispose();
    this.talkArt?.dispose();
    this.environment.dispose();
    this.renderer.dispose();
  }
}
