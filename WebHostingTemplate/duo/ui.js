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

function paintLaptop(context, image, width, height) {
  // Inner canvas is landscape. Laptop pose rolls the phone so the hinge is
  // horizontal; pre-rotate the portrait talk capture so it stays upright.
  // Fit the whole capture so the timer stays on the upper half.
  context.fillStyle = '#000';
  context.fillRect(0, 0, width, height);
  context.save();
  context.translate(width / 2, height / 2);
  context.rotate(-Math.PI / 2);
  const scale = Math.min(height / image.width, width / image.height) * 0.92;
  const drawWidth = image.width * scale;
  const drawHeight = image.height * scale;
  // Nudge the capture toward the hinge so the timer stays on the lid.
  context.drawImage(image, -drawWidth / 2, -drawHeight / 2 + 210, drawWidth, drawHeight);
  context.restore();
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
