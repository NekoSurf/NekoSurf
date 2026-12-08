// Draws the app icons the app icon picker offers, from palettes.json:
//
// - ios/Runner/AppIcon.icon (the first palette, the app's own icon) and
//   ios/Runner/AppIcon-<id>.icon for the others: Icon Composer files, the
//   cat and the wave as glass layers over the tile, with a glow under them.
//   A palette that names an "art" is one of the pictures in art.js instead,
//   as one flat layer.
// - Android adaptive icons: res/mipmap-anydpi-v26/app_icon_<id>.xml, with
//   their layers in res/drawable-xxxhdpi.
// - assets/app_icons/<id>.png, the pictures the picker shows, and og.png
//   for the original icon (ios/Runner/AppIcon-OG.icon), drawn from its file.
// - assets/icons/icon.png, the app's own icon at 512 pixels, for the README,
//   the website and AltStore.
//
// Run from the repository root, with Playwright installed (it draws the
// layers in Chromium): node tool/app_icons/generate.js
// After adding or renaming a palette, also add it to AppIcon in
// lib/settings/app_icon.dart, to the Xcode project, and an activity-alias
// for it in AndroidManifest.xml; test/app_icon_test.dart checks they match.

const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const root = process.cwd();
const arts = require('./art');
const palettes = JSON.parse(fs.readFileSync(path.join(__dirname, 'palettes.json'), 'utf8'));

// The shapes, on Icon Composer's 1024-point canvas.
const HEAD = 'M 182 570 C 215 512, 255 455, 304 416 C 310 352, 320 290, 338 246 C 343 230, 356 226, 368 234 C 412 262, 456 294, 490 328 C 545 316, 602 316, 655 330 C 700 296, 748 262, 794 238 C 806 232, 818 236, 821 250 C 833 316, 840 392, 841 462 C 880 528, 902 610, 883 692 C 790 610, 650 468, 448 462 C 340 460, 252 510, 182 570 Z';
const WAVE = 'M -40 830 C 80 650, 260 540, 412 540 C 560 540, 690 665, 800 718 C 880 756, 950 750, 1012 714 C 950 765, 870 778, 790 755 C 680 722, 560 620, 432 618 C 300 618, 200 700, 166 830 C 148 900, 150 980, 156 1064 L -40 1064 Z';
// Android's layers are larger than what its masks show and move about
// under them, so there the wave runs on further off the edges.
const WAVE_WIDE = WAVE.replace('M -40 830', 'M -340 1290 L -40 830').replace('L -40 1064 Z', 'L 162 1300 L -340 1300 Z');

// Where each gradient runs, as fractions of the canvas (y down).
const ORIENT = { tile: [0.3, 0, 0.6, 1], cat: [0.45, 0.24, 0.8, 0.68], wave: [0.45, 0.52, 0.08, 0.95] };

// iOS's icon shape, near enough for the picker's pictures and the lit edge.
const MASK = (() => {
  let s = '';
  for (let i = 0; i < 160; i++) {
    const t = (i / 160) * 2 * Math.PI, c = Math.cos(t), n = Math.sin(t);
    const x = 512 + 512 * Math.sign(c) * Math.abs(c) ** 0.4;
    const y = 512 + 512 * Math.sign(n) * Math.abs(n) ** 0.4;
    s += (i ? 'L' : 'M') + x.toFixed(1) + ',' + y.toFixed(1);
  }
  return s + 'Z';
})();

const gradient = (id, colors, o) =>
  `<linearGradient id="${id}" gradientUnits="userSpaceOnUse" x1="${o[0] * 1024}" y1="${o[1] * 1024}" x2="${o[2] * 1024}" y2="${o[3] * 1024}">` +
  `<stop offset="0" stop-color="${colors[0]}"/><stop offset="1" stop-color="${colors[1]}"/></linearGradient>`;

function defs(p) {
  return gradient('tile', p.tile, ORIENT.tile) + gradient('cat', p.cat, ORIENT.cat) + gradient('wave', p.wave, ORIENT.wave) +
    '<filter id="soft" x="-40%" y="-40%" width="180%" height="180%"><feGaussianBlur stdDeviation="40"/></filter>' +
    '<filter id="near" x="-40%" y="-40%" width="180%" height="180%"><feGaussianBlur stdDeviation="12"/></filter>' +
    '<filter id="rim" x="-10%" y="-10%" width="120%" height="120%"><feGaussianBlur stdDeviation="18"/></filter>' +
    `<radialGradient id="corner" cx="110" cy="70" r="640" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="${p.edge}" stop-opacity=".6"/><stop offset="1" stop-color="${p.edge}" stop-opacity="0"/></radialGradient>` +
    `<clipPath id="mask"><path d="${MASK}"/></clipPath>`;
}

const layers = {
  tile: () => '<rect x="-512" y="-512" width="2048" height="2048" fill="url(#tile)"/>',
  corner: (p) => `<rect x="-512" y="-512" width="2048" height="2048" fill="url(#corner)" opacity="${p.glowStrength}"/>`,
  rim: (p) => `<path d="${MASK}" fill="none" stroke="${p.edge}" stroke-width="40" opacity="${0.5 * p.glowStrength}" filter="url(#rim)"/>`,
  glow: (p, wave = WAVE) => `<g opacity="${p.glowStrength}"><path d="${wave}" fill="${p.glow}" opacity=".7" filter="url(#soft)"/>` +
    `<path d="${wave}" fill="${p.glow}" opacity=".5" filter="url(#near)"/><path d="${HEAD}" fill="${p.cat[0]}" opacity=".35" filter="url(#soft)"/></g>`,
  wave: (p, wave = WAVE) => `<path d="${wave}" fill="url(#wave)"/>`,
  cat: () => `<path d="${HEAD}" fill="url(#cat)"/>`,
};

const svg = (viewBox, size, body) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="${viewBox}">${body}</svg>`;

// Icon Composer's colors: "srgb:r,g,b,a", each 0 to 1.
const color = (hex) => 'srgb:' + [1, 3, 5].map((i) => (parseInt(hex.slice(i, i + 2), 16) / 255).toFixed(5)).join(',') + ',1.00000';
const fill = (colors, o) => ({
  'linear-gradient': colors.map(color),
  orientation: { start: { x: o[0], y: o[1] }, stop: { x: o[2], y: o[3] } },
});
const at = (scale) => ({ scale, 'translation-in-points': [0, 0] });

function iconJson(p) {
  const glass = (name, image, colors, o, translucency) => ({
    layers: [{ 'blend-mode': 'normal', fill: fill(colors, o), glass: true, hidden: false, 'image-name': image, name, opacity: 1, position: at(1) }],
    lighting: 'individual', name, opacity: 1,
    shadow: { kind: 'neutral', opacity: 0.5 }, specular: true,
    translucency: { enabled: true, value: translucency },
  });
  // Drawn at 512 pixels (they're blurry anyway), so at twice the size.
  const flat = (name, image) => ({ 'blend-mode': 'normal', glass: false, hidden: false, 'image-name': image, name, opacity: 1, position: at(2) });
  return {
    fill: fill(p.tile, ORIENT.tile),
    groups: [
      glass('Cat', 'Cat.svg', p.cat, ORIENT.cat, 0.15),
      glass('Wave', 'Wave.svg', p.wave, ORIENT.wave, 0.25),
      {
        layers: [flat('Glow', 'Glow.png'), flat('Edge light', 'EdgeLight.png')],
        lighting: 'individual', name: 'Glow', opacity: 1,
        shadow: { kind: 'none', opacity: 0.5 }, specular: false,
        translucency: { enabled: false, value: 0.5 },
      },
    ],
    'supported-platforms': { circles: ['watchOS'], squares: 'shared' },
  };
}

// A picture from art.js, as one flat layer over its color.
const artIconJson = (a) => ({
  fill: { solid: color(a.tile) },
  groups: [{
    layers: [{ 'blend-mode': 'normal', glass: false, hidden: false, 'image-name': 'Art.png', name: 'Art', opacity: 1, position: at(1) }],
    lighting: 'individual', name: 'Art', opacity: 1,
    shadow: { kind: 'none', opacity: 0.5 }, specular: false,
    translucency: { enabled: false, value: 0.5 },
  }],
  'supported-platforms': { circles: ['watchOS'], squares: 'shared' },
});

// Icon Composer writes its JSON like this.
const iconComposerJson = (value) => JSON.stringify(value, null, 2).replace(/": /g, '" : ') + '\n';

const androidXml = (key, { fore = `app_icon_${key}_fore`, mono = 'app_icon_mono' } = {}) => `<?xml version="1.0" encoding="utf-8"?>
<!-- Drawn by tool/app_icons/generate.js -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/app_icon_${key}_back"/>
    <foreground android:drawable="@drawable/${fore}"/>
    <monochrome android:drawable="@drawable/${mono}"/>
</adaptive-icon>
`;

// The foreground of the pictures from art.js, which are all background.
const CLEAR_XML = `<?xml version="1.0" encoding="utf-8"?>
<!-- Drawn by tool/app_icons/generate.js: nothing, over a picture from art.js -->
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <solid android:color="#00000000"/>
</shape>
`;

const key = (p) => p.id.toLowerCase();

function writeFile(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
}

(async () => {
  const browser = await chromium.launch();
  // Every page is 600 points square: Chrome draws a page much smaller wrongly,
  // and one much bigger may repeat its top at the bottom or tear. A picture
  // over 512 is drawn at half size on a 2x screen instead.
  const pages = [];
  for (const scale of [1, 2]) {
    const page = await browser.newPage({ deviceScaleFactor: scale, viewport: { width: 600, height: 600 } });
    pages.push(page);
  }
  async function png(markup, size, file) {
    const half = size > 512;
    const page = pages[half ? 1 : 0];
    const zoom = half ? 'zoom:0.5;' : '';
    await page.setContent(`<html><body style="${zoom}margin:0;background:transparent">${markup}</body></html>`);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const box = half ? size / 2 : size;
    await page.screenshot({ path: file, omitBackground: true, scale: 'device', clip: { x: 0, y: 0, width: box, height: box } });
  }

  const res = path.join(root, 'android/app/src/main/res');
  // Android's 108dp layers at xxxhdpi, with the 1024 canvas on the 72dp
  // its masks show at most.
  const wide = '-256 -256 1536 1536';

  writeFile(path.join(res, 'drawable/app_icon_clear.xml'), CLEAR_XML);

  for (const [i, p] of palettes.entries()) {
    if (p.art) {
      const a = arts[p.art]();
      const bundle = path.join(root, 'ios/Runner', `AppIcon-${p.id}.icon`);
      fs.rmSync(bundle, { recursive: true, force: true });
      writeFile(path.join(bundle, 'icon.json'), iconComposerJson(artIconJson(a)));
      await png(svg('0 0 1024 1024', 1024, a.body), 1024, path.join(bundle, 'Assets/Art.png'));
      await png(svg(wide, 432, a.body), 432, path.join(res, `drawable-xxxhdpi/app_icon_${key(p)}_back.png`));
      await png(svg(wide, 432, a.mono), 432, path.join(res, `drawable-xxxhdpi/app_icon_${key(p)}_mono.png`));
      writeFile(path.join(res, `mipmap-anydpi-v26/app_icon_${key(p)}.xml`),
        androidXml(key(p), { fore: 'app_icon_clear', mono: `app_icon_${key(p)}_mono` }));
      const whole = `<defs><clipPath id="mask"><path d="${MASK}"/></clipPath></defs><g clip-path="url(#mask)">${a.body}</g>`;
      await png(svg('0 0 1024 1024', 192, whole), 192, path.join(root, `assets/app_icons/${key(p)}.png`));
      continue;
    }

    const d = `<defs>${defs(p)}</defs>`;

    const bundle = path.join(root, 'ios/Runner', i === 0 ? 'AppIcon.icon' : `AppIcon-${p.id}.icon`);
    fs.rmSync(bundle, { recursive: true, force: true });
    writeFile(path.join(bundle, 'icon.json'), iconComposerJson(iconJson(p)));
    writeFile(path.join(bundle, 'Assets/Cat.svg'), svg('0 0 1024 1024', 1024, `<path d="${HEAD}" fill="${p.cat[0]}"/>`) + '\n');
    writeFile(path.join(bundle, 'Assets/Wave.svg'), svg('0 0 1024 1024', 1024, `<path d="${WAVE}" fill="${p.wave[0]}"/>`) + '\n');
    await png(svg('0 0 1024 1024', 512, d + layers.glow(p)), 512, path.join(bundle, 'Assets/Glow.png'));
    await png(svg('0 0 1024 1024', 512, d + layers.corner(p) + layers.rim(p)), 512, path.join(bundle, 'Assets/EdgeLight.png'));

    await png(svg(wide, 432, d + layers.tile() + layers.corner(p)), 432, path.join(res, `drawable-xxxhdpi/app_icon_${key(p)}_back.png`));
    await png(svg(wide, 432, d + layers.glow(p, WAVE_WIDE) + layers.wave(p, WAVE_WIDE) + layers.cat()), 432, path.join(res, `drawable-xxxhdpi/app_icon_${key(p)}_fore.png`));
    writeFile(path.join(res, `mipmap-anydpi-v26/app_icon_${key(p)}.xml`), androidXml(key(p)));

    const whole = d + `<g clip-path="url(#mask)">${layers.tile()}${layers.corner(p)}${layers.rim(p)}${layers.glow(p)}${layers.wave(p)}${layers.cat()}</g>`;
    await png(svg('0 0 1024 1024', 192, whole), 192, path.join(root, `assets/app_icons/${key(p)}.png`));
    if (i === 0) {
      await png(svg('0 0 1024 1024', 512, whole), 512, path.join(root, 'assets/icons/icon.png'));
    }
  }

  // Themed icons (Android 13 and later) are all the same shape.
  await png(svg(wide, 432, `<g fill="#fff"><path d="${WAVE_WIDE}"/><path d="${HEAD}"/></g>`), 432, path.join(res, 'drawable-xxxhdpi/app_icon_mono.png'));

  // The original icon's picture, from its Icon Composer file: a white head
  // over two faint white circles on light blue.
  const og = path.join(root, 'ios/Runner/AppIcon-OG.icon/Assets');
  const data = (f) => 'data:image/png;base64,' + fs.readFileSync(path.join(og, f)).toString('base64');
  const placed = (href, w, h, scale, tx, ty, opacity) => {
    const W = w * scale, H = h * scale;
    return `<image href="${href}" x="${512 + tx - W / 2}" y="${512 + ty - H / 2}" width="${W}" height="${H}" opacity="${opacity}"/>`;
  };
  const circle = data('White_Circle.svg.png'), head = data('Head.png');
  await png(svg('0 0 1024 1024', 192, `<defs><clipPath id="mask"><path d="${MASK}"/></clipPath></defs><g clip-path="url(#mask)">` +
    '<rect width="1024" height="1024" fill="#7FCDEA"/>' +
    placed(circle, 600, 600, 1.9, 372, -282, 0.4) +
    placed(circle, 600, 600, 2.12, -223, 399, 0.4) +
    placed(head, 1973, 1930, 0.35, 0, 30, 1) + '</g>'), 192, path.join(root, 'assets/app_icons/og.png'));

  await browser.close();
  console.log(`Drew ${palettes.length} icons and the original's picture.`);
})();
