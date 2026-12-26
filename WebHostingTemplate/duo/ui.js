function loadImage(src) {
  const image = new Image();
  image.src = src;
  return image.decode().then(() => image);
}

function paintCover(context, image, width, height) {
  context.fillStyle = '#000';
  context.fillRect(0, 0, width, height);
  const scale = Math.max(width / image.width, height / image.height);
  const drawWidth = image.width * scale;
  const drawHeight = image.height * scale;
  context.drawImage(image, (width - drawWidth) / 2, (height - drawHeight) / 2, drawWidth, drawHeight);
}

function drawUprightHalf(context, pane, destX, halfWidth, canvasHeight) {
  context.save();
  context.translate(destX + halfWidth / 2, canvasHeight / 2);
  context.rotate(-Math.PI / 2);
  context.drawImage(pane, -canvasHeight / 2, -halfWidth / 2, canvasHeight, halfWidth);
  context.restore();
}

function paintLaptop(context, image, width, height) {
  // Laptop pose rolls the phone so the hinge is horizontal. Canvas X runs
  // across that hinge, so the left half is the lid and the right half is the base.
  // The talk ring fills the first half; the rest of the capture fills the second.
  const half = width / 2;
  const paneWidth = height;
  const paneHeight = half;
  context.fillStyle = '#000';
  context.fillRect(0, 0, width, height);

  const lid = makeCanvas(paneWidth, paneHeight);
  const lidContext = lid.getContext('2d');
  lidContext.fillStyle = '#000';
  lidContext.fillRect(0, 0, paneWidth, paneHeight);
  const circle = { x: 368, y: 256, size: 484 };
  const circleSize = Math.min(paneWidth, paneHeight) * 0.78;
  lidContext.drawImage(
    image,
    circle.x,
    circle.y,
    circle.size,
    circle.size,
    (paneWidth - circleSize) / 2,
    (paneHeight - circleSize) / 2,
    circleSize,
    circleSize,
  );

  const base = makeCanvas(paneWidth, paneHeight);
  const baseContext = base.getContext('2d');
  baseContext.fillStyle = '#000';
  baseContext.fillRect(0, 0, paneWidth, paneHeight);
  const topRest = { x: 24, y: 28, width: 1152, height: 220 };
  const bottomRest = { x: 24, y: 748, width: 1152, height: 556 };
  const inset = paneWidth * 0.03;
  const drawWidth = paneWidth - inset * 2;
  const topScale = drawWidth / topRest.width;
  const bottomScale = drawWidth / bottomRest.width;
  const topHeight = topRest.height * topScale;
  const bottomHeight = bottomRest.height * bottomScale;
  baseContext.drawImage(
    image,
    topRest.x,
    topRest.y,
    topRest.width,
    topRest.height,
    inset,
    paneHeight * 0.03,
    drawWidth,
    topHeight,
  );
  baseContext.drawImage(
    image,
    bottomRest.x,
    bottomRest.y,
    bottomRest.width,
    bottomRest.height,
    inset,
    paneHeight * 0.03 + topHeight + paneHeight * 0.03,
    drawWidth,
    bottomHeight,
  );

  drawUprightHalf(context, lid, 0, half, height);
  drawUprightHalf(context, base, half, half, height);
}

function makeCanvas(width, height) {
  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = height;
  return canvas;
}

export async function loadTaktUIs() {
  const [open, outer, talk] = await Promise.all([
    loadImage('/screens/duo-open.png'),
    loadImage('/screens/duo-outer.png'),
    loadImage('/screens/duo-talk.png'),
  ]);
  const talksInner = makeCanvas(1600, 1125);
  const talksOuter = makeCanvas(774, 1125);
  const laptopInner = makeCanvas(1600, 1125);
  const laptopOuter = makeCanvas(774, 1125);
  paintCover(talksInner.getContext('2d'), open, talksInner.width, talksInner.height);
  paintCover(talksOuter.getContext('2d'), outer, talksOuter.width, talksOuter.height);
  paintLaptop(laptopInner.getContext('2d'), talk, laptopInner.width, laptopInner.height);
  paintCover(laptopOuter.getContext('2d'), outer, laptopOuter.width, laptopOuter.height);
  return {
    talks: { inner: talksInner, outer: talksOuter },
    laptop: { inner: laptopInner, outer: laptopOuter },
  };
}
