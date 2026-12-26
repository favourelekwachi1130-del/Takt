/**
 * Takt iPhone Duo stage.
 *
 * Procedural foldable geometry, hinge transform, split-screen UVs, recentring,
 * and damped interpolation are ported from watreesir/duo-web-simulator (MIT).
 * Screen artwork is Takt's own captures. Apple tour binaries are not used.
 *
 * Copyright (c) 2026 watreesir — Duo Web Simulator
 * Copyright (c) 2026 Takt
 */
import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";

const HALF_WIDTH = 1.48;
const HEIGHT = 2.62;
const DEPTH = 0.115;
const GAP = 0.018;

const MODES = {
  outer: {
    fold: 0,
    rotation: [0.08, Math.PI + 0.3, -0.06],
    camera: [0, 0, 6.6],
    art: "outer",
  },
  inner: {
    fold: 180,
    rotation: [0, 0, 0],
    camera: [0, 0, 6.8],
    art: "open",
  },
  book: {
    fold: 118,
    rotation: [0.1, -0.42, 0],
    camera: [0, 0.12, 6.8],
    art: "open",
  },
  laptop: {
    fold: 90,
    rotation: [0.42, 0.18, Math.PI / 2],
    camera: [0, 0.15, 6.9],
    art: "talk",
  },
};

const MODE_ORDER = ["outer", "inner", "book", "laptop"];

function roundedScreen(width, height, radius) {
  const shape = new THREE.Shape();
  const x = -width / 2;
  const y = -height / 2;
  shape.moveTo(x + radius, y);
  shape.lineTo(x + width - radius, y);
  shape.quadraticCurveTo(x + width, y, x + width, y + radius);
  shape.lineTo(x + width, y + height - radius);
  shape.quadraticCurveTo(x + width, y + height, x + width - radius, y + height);
  shape.lineTo(x + radius, y + height);
  shape.quadraticCurveTo(x, y + height, x, y + height - radius);
  shape.lineTo(x, y + radius);
  shape.quadraticCurveTo(x, y, x + radius, y);
  const geometry = new THREE.ShapeGeometry(shape, 12);
  const positions = geometry.getAttribute("position");
  const uv = geometry.getAttribute("uv");
  for (let i = 0; i < positions.count; i += 1) {
    uv.setXY(
      i,
      (positions.getX(i) + width / 2) / width,
      (positions.getY(i) + height / 2) / height
    );
  }
  return geometry;
}

function canvasTexture(canvas) {
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.flipY = true;
  texture.generateMipmaps = true;
  texture.anisotropy = 4;
  return texture;
}

function loadImage(src) {
  return new Promise((resolve, reject) => {
    const image = new Image();
    image.decoding = "async";
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error("screen"));
    image.src = src;
  });
}

function coverCanvas(image, width, height) {
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error("Canvas 2D is unavailable");
  ctx.fillStyle = "#000";
  ctx.fillRect(0, 0, width, height);
  const scale = Math.max(width / image.width, height / image.height);
  const drawWidth = image.width * scale;
  const drawHeight = image.height * scale;
  ctx.drawImage(
    image,
    (width - drawWidth) / 2,
    (height - drawHeight) / 2,
    drawWidth,
    drawHeight
  );
  return canvas;
}

function laptopCanvas(image) {
  // Laptop pose turns the model so local +X points up. Compose a landscape
  // canvas whose right half is the watched talk and left half is the controls,
  // each rotated so the UI reads upright after that pose.
  const canvas = document.createElement("canvas");
  canvas.width = 1706;
  canvas.height = 1200;
  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error("Canvas 2D is unavailable");
  ctx.fillStyle = "#000";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  const half = canvas.width / 2;
  const top = document.createElement("canvas");
  top.width = image.width;
  top.height = Math.round(image.height / 2);
  top.getContext("2d").drawImage(
    image,
    0,
    0,
    image.width,
    image.height / 2,
    0,
    0,
    top.width,
    top.height
  );
  const bottom = document.createElement("canvas");
  bottom.width = image.width;
  bottom.height = image.height - top.height;
  bottom.getContext("2d").drawImage(
    image,
    0,
    image.height / 2,
    image.width,
    image.height / 2,
    0,
    0,
    bottom.width,
    bottom.height
  );
  drawRotatedCover(ctx, bottom, 0, 0, half, canvas.height, Math.PI / 2);
  drawRotatedCover(ctx, top, half, 0, half, canvas.height, Math.PI / 2);
  return canvas;
}

function drawRotatedCover(ctx, image, x, y, width, height, radians) {
  ctx.save();
  ctx.beginPath();
  ctx.rect(x, y, width, height);
  ctx.clip();
  ctx.translate(x + width / 2, y + height / 2);
  ctx.rotate(radians);
  const scale = Math.max(width / image.height, height / image.width);
  const drawWidth = image.width * scale;
  const drawHeight = image.height * scale;
  ctx.drawImage(image, -drawWidth / 2, -drawHeight / 2, drawWidth, drawHeight);
  ctx.restore();
}

class PhoneScene {
  constructor(canvas, shots, onInteraction) {
    this.canvas = canvas;
    this.shots = shots;
    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(34, 1, 0.1, 50);
    this.model = new THREE.Group();
    this.left = new THREE.Group();
    this.right = new THREE.Group();
    this.bodyMaterial = new THREE.MeshStandardMaterial({
      color: "#bfc4c4",
      metalness: 0.82,
      roughness: 0.28,
    });
    this.targetRotation = new THREE.Quaternion();
    this.targetPosition = new THREE.Vector3();
    this.targetCamera = new THREE.Vector3();
    this.reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
    this.currentFold = 0;
    this.targetFold = 0;
    this.frame = 0;
    this.lastFrame = 0;
    this.moving = true;
    this.disposed = false;
    this.mode = "outer";
    this.innerMaps = { left: null, right: null };
    this.outerMap = null;
    this.talkMaps = { left: null, right: null };

    this.renderer = new THREE.WebGLRenderer({
      canvas,
      antialias: true,
      alpha: true,
      preserveDrawingBuffer: true,
      powerPreference: "low-power",
    });
    this.renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    this.renderer.setClearColor("#f5f5f7", 0);
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.25;

    const pmrem = new THREE.PMREMGenerator(this.renderer);
    const room = new RoomEnvironment();
    this.environment = pmrem.fromScene(room, 0.04);
    this.scene.environment = this.environment.texture;
    room.dispose();
    pmrem.dispose();

    this.scene.add(new THREE.HemisphereLight("#ffffff", "#8f9993", 2.2));
    const key = new THREE.DirectionalLight("#fff7e6", 3);
    key.position.set(-3, 5, 7);
    this.scene.add(key);
    this.scene.add(this.model);
    this.buildPhone();

    this.camera.position.set(0, 0, 6.6);
    this.targetCamera.set(0, 0, 6.6);
    this.controls = new OrbitControls(this.camera, canvas);
    this.controls.enablePan = false;
    this.controls.enableDamping = false;
    this.controls.enableZoom = false;
    this.controls.minDistance = 5.2;
    this.controls.maxDistance = 12;
    this.controls.addEventListener("start", onInteraction);
    this.controls.addEventListener("change", () => this.requestRender());

    this.observer = new ResizeObserver(() => this.resize());
    this.observer.observe(canvas.parentElement);
    this.visibility = () => {
      if (document.hidden) {
        cancelAnimationFrame(this.frame);
        this.frame = 0;
      } else this.requestRender();
    };
    document.addEventListener("visibilitychange", this.visibility);
    this.resize();
    this.setMode("outer", true);
  }

  buildPhone() {
    const black = new THREE.MeshStandardMaterial({
      color: "#0c1012",
      roughness: 0.25,
    });
    this.left.position.z = DEPTH / 2 + 0.008;
    this.right.position.z = DEPTH / 2 + 0.008;
    this.model.add(this.left, this.right);

    const openCanvas = coverCanvas(this.shots.open, 1600, 1126);
    const talkCanvas = laptopCanvas(this.shots.talk);
    const outerCanvas = coverCanvas(this.shots.outer, 1398, 2034);
    const openArt = canvasTexture(openCanvas);
    const talkArt = canvasTexture(talkCanvas);
    this.outerMap = canvasTexture(outerCanvas);

    for (const [side, group] of [
      [-1, this.left],
      [1, this.right],
    ]) {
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

      const openMap = openArt.clone();
      openMap.repeat.x = 0.5;
      openMap.offset.x = side < 0 ? 0 : 0.5;
      openMap.needsUpdate = true;

      const talkMap = talkArt.clone();
      talkMap.repeat.x = 0.5;
      talkMap.offset.x = side < 0 ? 0 : 0.5;
      talkMap.needsUpdate = true;

      const screen = new THREE.Mesh(
        roundedScreen(HALF_WIDTH - 0.095, HEIGHT - 0.1, 0.06),
        new THREE.MeshBasicMaterial({ map: openMap, toneMapped: false })
      );
      screen.position.set(center, 0, 0);
      screen.userData.side = side < 0 ? "left" : "right";
      group.add(screen);
      this.innerMaps[screen.userData.side] = { mesh: screen, open: openMap, talk: talkMap };
      this.talkMaps[screen.userData.side] = talkMap;

      const rail = new THREE.Mesh(
        new THREE.CylinderGeometry(0.052, 0.052, HEIGHT - 0.16, 24),
        this.bodyMaterial
      );
      rail.position.set(side * 0.021, 0, -0.066);
      group.add(rail);
    }

    openArt.dispose();
    talkArt.dispose();

    const outer = new THREE.Mesh(
      roundedScreen(HALF_WIDTH - 0.105, HEIGHT - 0.115, 0.07),
      new THREE.MeshBasicMaterial({ map: this.outerMap, toneMapped: false })
    );
    outer.rotation.y = Math.PI;
    outer.position.set(HALF_WIDTH / 2 + GAP, 0, -DEPTH - 0.02);
    this.right.add(outer);

    const back = new THREE.Mesh(
      new RoundedBoxGeometry(HALF_WIDTH - 0.055, HEIGHT - 0.055, 0.012, 4, 0.06),
      new THREE.MeshStandardMaterial({
        color: "#e4e5df",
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
          color: "#102a3c",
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
    this.right.add(button);
  }

  applyArt(kind) {
    for (const side of ["left", "right"]) {
      const entry = this.innerMaps[side];
      entry.mesh.material.map = kind === "talk" ? entry.talk : entry.open;
      entry.mesh.material.needsUpdate = true;
    }
  }

  setMode(mode, immediate = false) {
    const pose = MODES[mode] || MODES.outer;
    this.mode = MODES[mode] ? mode : "outer";
    this.applyArt(pose.art);
    this.targetRotation.setFromEuler(new THREE.Euler(...pose.rotation));
    this.targetCamera.set(...pose.camera);
    this.controls.target.set(0, 0, 0);
    this.targetFold = pose.fold;
    if (immediate || this.reducedMotion.matches) {
      this.model.quaternion.copy(this.targetRotation);
      this.camera.position.copy(this.targetCamera);
      this.controls.update();
      this.currentFold = this.targetFold;
    }
    this.moving = true;
    this.requestRender();
  }

  resize() {
    const width = this.canvas.parentElement.clientWidth;
    const height = this.canvas.parentElement.clientHeight;
    if (!width || !height) return;
    this.renderer.setSize(width, height, false);
    this.camera.aspect = width / height;
    this.camera.fov = width / height < 0.85 ? 44 : 34;
    this.camera.updateProjectionMatrix();
    this.requestRender();
  }

  requestRender() {
    if (!this.frame && !this.disposed && !document.hidden) {
      this.frame = requestAnimationFrame(this.render);
    }
  }

  render = (time) => {
    this.frame = 0;
    const dt = Math.min((time - this.lastFrame) / 1000 || 0.016, 0.05);
    this.lastFrame = time;
    const step = this.reducedMotion.matches ? 1 : 1 - Math.exp(-10 * dt);
    this.currentFold = THREE.MathUtils.lerp(this.currentFold, this.targetFold, step);
    this.model.quaternion.slerp(this.targetRotation, step);
    this.camera.position.lerp(this.targetCamera, step);
    this.controls.update();
    this.left.rotation.y = Math.PI - THREE.MathUtils.degToRad(this.currentFold);
    const midpoint = (HALF_WIDTH / 2) * (1 - Math.cos(this.left.rotation.y));
    this.targetPosition.set(-midpoint, 0, 0).applyQuaternion(this.model.quaternion);
    this.model.position.copy(this.targetPosition);
    this.renderer.render(this.scene, this.camera);
    this.canvas.dataset.fold = String(Math.round(this.currentFold));
    this.moving =
      Math.abs(this.currentFold - this.targetFold) > 0.01 ||
      this.model.quaternion.angleTo(this.targetRotation) > 0.0001 ||
      this.camera.position.distanceTo(this.targetCamera) > 0.002;
    if (this.moving) this.requestRender();
  };

  dispose() {
    this.disposed = true;
    cancelAnimationFrame(this.frame);
    this.observer.disconnect();
    document.removeEventListener("visibilitychange", this.visibility);
    this.controls.dispose();
    const geometries = new Set();
    const materials = new Set();
    const textures = new Set();
    this.scene.traverse((object) => {
      if (!(object instanceof THREE.Mesh)) return;
      geometries.add(object.geometry);
      for (const material of Array.isArray(object.material) ? object.material : [object.material]) {
        materials.add(material);
        if (material.map) textures.add(material.map);
      }
    });
    geometries.forEach((geometry) => geometry.dispose());
    materials.forEach((material) => material.dispose());
    textures.forEach((texture) => texture.dispose());
    this.environment.dispose();
    this.renderer.dispose();
  }
}

async function start(stage) {
  const canvas = stage.querySelector("#duoCanvas");
  const loading = stage.querySelector("[data-duo-loading]");
  const fallback = stage.querySelector("[data-duo-fallback]");
  const hint = stage.querySelector("[data-duo-hint]");
  if (!canvas) return null;

  const showFallback = () => {
    stage.dataset.ready = "false";
    if (loading) loading.hidden = true;
    if (fallback) fallback.hidden = false;
    canvas.hidden = true;
    if (hint) hint.hidden = true;
  };

  try {
    const [open, outer, talk] = await Promise.all([
      loadImage("/screens/duo-open.png"),
      loadImage("/screens/duo-outer.png"),
      loadImage("/screens/duo-talk.png"),
    ]);
    let pointer = null;
    const scene = new PhoneScene(canvas, { open, outer, talk }, () => {
      if (hint) hint.classList.add("interacted");
    });
    canvas.addEventListener("pointerdown", (event) => {
      pointer = { x: event.clientX, y: event.clientY, moved: false };
    });
    canvas.addEventListener("pointermove", (event) => {
      if (!pointer) return;
      if (Math.hypot(event.clientX - pointer.x, event.clientY - pointer.y) > 6) {
        pointer.moved = true;
      }
    });
    canvas.hidden = false;
    if (fallback) fallback.hidden = true;
    if (loading) loading.hidden = true;
    stage.dataset.ready = "true";
    canvas.addEventListener("webglcontextlost", (event) => {
      event.preventDefault();
      scene.dispose();
      showFallback();
    });
    const api = {
      setMode(mode, immediate) {
        if (stage.dataset.ready !== "true") return;
        scene.setMode(mode, immediate);
      },
      cycle() {
        if (stage.dataset.ready !== "true") return;
        const current = stage.getAttribute("data-mode") || "outer";
        const next = MODE_ORDER[(MODE_ORDER.indexOf(current) + 1) % MODE_ORDER.length];
        stage.dispatchEvent(new CustomEvent("takt-duo-mode", { detail: { mode: next } }));
      },
      dispose() {
        scene.dispose();
      },
    };
    canvas.addEventListener("click", () => {
      if (pointer && pointer.moved) return;
      api.cycle();
    });
    window.addEventListener("pagehide", (event) => {
      if (!event.persisted) scene.dispose();
    });
    return api;
  } catch (error) {
    showFallback();
    return null;
  }
}

const stage = document.querySelector("[data-duo-stage]");
if (stage) {
  const boot = () => {
    if (document.body.classList.contains("visit-locked")) return;
    if (window.taktDuoViewer) return;
    start(stage).then((api) => {
      if (!api) return;
      window.taktDuoViewer = api;
      const mode = stage.getAttribute("data-mode") || "outer";
      api.setMode(mode, true);
    });
  };
  window.taktDuoViewerBoot = boot;
  if (document.readyState === "complete") boot();
  else window.addEventListener("load", boot);
}
