// The icons drawn after the neon glass mockup: whole pictures, each on
// Icon Composer's 1024-point canvas, for the palettes in palettes.json that
// name one as their "art". Each gives:
//
// - tile: the color behind it, for Icon Composer's fill.
// - body: the picture, running on past the canvas's edges (Android's layers
//   are larger than what its masks show, see generate.js).
// - mono: Android's themed icon, white on nothing.
//
// They go to iOS as one flat layer, and to Android as the adaptive icon's
// background, so they look the same everywhere.

const BLEED = 'x="-600" y="-600" width="2224" height="2224"';

const lg = (id, stops, [x1, y1, x2, y2] = [0, 0, 0, 1]) =>
  `<linearGradient id="${id}" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}">` +
  stops.map(([o, c, a = 1]) => `<stop offset="${o}" stop-color="${c}" stop-opacity="${a}"/>`).join('') +
  '</linearGradient>';
// A gradient in the canvas's own points, which runs on past its edges.
const lgu = (id, stops, [x1, y1, x2, y2]) =>
  `<linearGradient id="${id}" gradientUnits="userSpaceOnUse" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}">` +
  stops.map(([o, c, a = 1]) => `<stop offset="${o}" stop-color="${c}" stop-opacity="${a}"/>`).join('') +
  '</linearGradient>';
const rg = (id, stops, cx, cy, r) =>
  `<radialGradient id="${id}" gradientUnits="userSpaceOnUse" cx="${cx}" cy="${cy}" r="${r}">` +
  stops.map(([o, c, a = 1]) => `<stop offset="${o}" stop-color="${c}" stop-opacity="${a}"/>`).join('') +
  '</radialGradient>';
const blur = (id, d) => `<filter id="${id}" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="${d}"/></filter>`;
const BLURS = blur('b6', 6) + blur('b14', 14) + blur('b30', 30) + blur('b60', 60) + blur('b110', 110);

// The cat from behind, riding the wave: Midnight's drawing, as the mockup
// has it, traced from it.
const BACK = 'M 125 638 C 175 570, 230 500, 248 440 C 256 390, 258 320, 266 252 Q 272 212 300 226 L 445 337 ' +
  'C 500 324, 560 324, 615 336 L 748 228 Q 778 206 786 244 C 796 300, 806 380, 812 440 C 836 520, 870 620, 925 705 ' +
  'C 820 680, 700 600, 590 545 C 500 510, 380 510, 290 540 C 220 565, 165 605, 125 638 Z';
// Its outline, without the bottom the wave hides.
const BACK_TOP = 'M 150 610 C 190 556, 232 496, 248 440 C 256 390, 258 320, 266 252 Q 272 212 300 226 L 445 337 ' +
  'C 500 324, 560 324, 615 336 L 748 228 Q 778 206 786 244 C 796 300, 806 380, 812 440 C 832 510, 860 590, 900 670';
// The shade along the cat's lower right, like a hood.
const HOOD = 'M 470 470 C 600 440, 740 470, 830 530 C 850 590, 880 650, 925 705 C 820 680, 700 600, 590 545 ' +
  'C 550 528, 510 500, 470 470 Z';
// The wave: a band from the bottom left, over, and out to a point.
const WAVE = 'M -20 880 C 40 760, 180 640, 330 598 C 440 570, 540 620, 640 680 C 740 740, 820 775, 900 768 ' +
  'C 950 762, 990 748, 1018 732 C 990 770, 940 805, 870 818 C 780 830, 700 790, 620 742 C 520 682, 440 650, 360 652 ' +
  'C 250 656, 150 740, 108 830 C 90 880, 86 960, 86 1100 L -80 1100 Z';
// A thin crescent of a wave, for the minimal ones.
const CRESCENT = 'M 200 800 C 300 706, 420 664, 520 684 C 640 708, 760 774, 880 764 C 924 760, 962 744, 994 722 ' +
  'C 948 792, 884 818, 818 812 C 700 802, 604 744, 502 740 C 400 736, 300 766, 200 800 Z';
// Its top edge, for the light along it.
const CREST = 'M -20 880 C 40 760, 180 640, 330 598 C 440 570, 540 620, 640 680 C 740 740, 820 775, 900 768 ' +
  'C 950 762, 990 748, 1018 732';

// A cat's face from the front.
const FACE = 'M 512 292 C 584 292, 628 308, 660 334 L 788 182 Q 818 156 826 196 C 834 260, 842 330, 852 400 ' +
  'C 880 460, 890 540, 878 620 C 858 744, 704 812, 512 812 C 320 812, 166 744, 146 620 C 134 540, 144 460, 172 400 ' +
  'C 182 330, 190 260, 198 196 Q 206 156 236 182 L 364 334 C 396 308, 440 292, 512 292 Z';
// FACE moved to (cx, cy) (its own middle is 512, 573) and s times as big.
const at = (cx, cy, s) => `transform="translate(${cx} ${cy}) scale(${s}) translate(-512 -573)"`;

// >< and ω, and the blush and whiskers, for FACE.
const SQUINT = 'M 304 458 L 394 500 L 304 542 M 720 458 L 630 500 L 720 542';
const SLEEPY = 'M 296 506 Q 356 554 416 506 M 608 506 Q 668 554 728 506';
const MOUTH = 'M 452 586 C 452 640, 512 640, 512 600 C 512 640, 572 640, 572 586';
const WHISKERS = 'M 156 598 L 44 584 M 162 638 L 52 654 M 868 598 L 980 584 M 862 638 L 972 654';
const BLUSH = (c, a) => `<g fill="${c}" opacity="${a}"><ellipse cx="262" cy="604" rx="46" ry="22"/><ellipse cx="762" cy="604" rx="46" ry="22"/></g>`;

const stroke = (d, c, w, extra = '') =>
  `<path d="${d}" fill="none" stroke="${c}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" ${extra}/>`;

// A peeking cat's head: FACE, its ears and forehead, the rest under water.
const PEEK = `<path d="${FACE}" ${at(512, 634, 0.85)}/>`;

// Soft clouds, as puffs.
const cloud = (x, y, s, c, a) =>
  `<g fill="${c}" opacity="${a}" transform="translate(${x} ${y}) scale(${s})">` +
  '<ellipse cx="0" cy="0" rx="120" ry="70"/><ellipse cx="-90" cy="20" rx="80" ry="50"/><ellipse cx="100" cy="24" rx="90" ry="46"/>' +
  '<ellipse cx="20" cy="-40" rx="70" ry="60"/><rect x="-170" y="20" width="350" height="50" rx="25"/></g>';

// Layers of sea, from height y down: each a soft wave, lighter on top.
function sea(y, layers) {
  return layers.map(([dy, c1, c2, amp, len, phase, crest], i) => {
    const yy = y + dy;
    const pts = [];
    for (let x = -600; x <= 1624; x += 16) pts.push(`${x} ${(yy + amp * Math.sin(((x + phase) / len) * 2 * Math.PI)).toFixed(1)}`);
    const top = 'M ' + pts.join(' L ');
    return `<linearGradient id="sea${i}" gradientUnits="userSpaceOnUse" x1="0" y1="${yy - amp}" x2="0" y2="${yy + 380}">` +
      `<stop offset="0" stop-color="${c1}"/><stop offset="1" stop-color="${c2}"/></linearGradient>` +
      `<path d="${top} L 1624 1700 L -600 1700 Z" fill="url(#sea${i})"/>` +
      (crest ? `<path d="${top}" fill="none" stroke="${crest}" stroke-width="7" opacity=".55"/>` : '');
  }).join('');
}

const glowAround = (d, c, w, blurId, a, extra = '') =>
  `<path d="${d}" fill="none" stroke="${c}" stroke-width="${w}" stroke-linejoin="round" stroke-linecap="round" filter="url(#${blurId})" opacity="${a}" ${extra}/>`;

const MONO_BACK = `<path d="${BACK}" fill="#fff"/><path d="${WAVE}" fill="#fff"/>`;
const MONO_FACE = (features) => `<defs><mask id="mf"><rect ${BLEED} fill="#000"/><path d="${FACE}" fill="#fff" ${at(512, 573, 1)}/>` +
  `<g ${at(512, 573, 1)}>${features}</g></mask></defs><rect ${BLEED} fill="#fff" mask="url(#mf)"/>`;

const arts = {
  // Midnight in glass: a white cat over a bright wave.
  glass: () => ({
    tile: '#06101F',
    body: '<defs>' + BLURS +
      rg('bg', [[0, '#2F74B4'], [0.35, '#0E2D52'], [0.7, '#061326'], [1, '#02060D']], 40, 40, 1250) +
      lgu('cat', [[0, '#FFFFFF'], [0.45, '#EAF4FD'], [0.75, '#A9CDEE'], [1, '#3E86CC']], [300, 260, 900, 700]) +
      lgu('hood', [[0, '#3E86CC', 0], [0.5, '#3E86CC', 0.55], [1, '#1F5FA8', 0.9]], [470, 0, 925, 0]) +
      lgu('wave', [[0, '#1C78C8'], [0.3, '#5FD8FF'], [0.42, '#A8F0FF'], [0.7, '#1F92DA'], [1, '#2FD4FA']], [0, 0, 1024, 0]) +
      lgu('waveV', [[0, '#FFFFFF', 0.35], [1, '#0A3C78', 0.5]], [0, 590, 0, 830]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      `<path d="${BACK}" fill="#7FC0FF" opacity=".18" filter="url(#b60)"/>` +
      `<path d="${BACK}" fill="url(#cat)"/>` +
      `<path d="${HOOD}" fill="url(#hood)" filter="url(#b6)"/>` +
      `<path d="${WAVE}" fill="#3FC8FF" opacity=".35" filter="url(#b30)"/>` +
      `<path d="${WAVE}" fill="url(#wave)"/>` +
      `<path d="${WAVE}" fill="url(#waveV)"/>` +
      stroke(CREST, '#E8FDFF', 7, 'opacity=".75" filter="url(#b6)"'),
    mono: MONO_BACK,
  }),

  // Deeper: a glassy blue cat in a deep sea.
  deep: () => ({
    tile: '#071A33',
    body: '<defs>' + BLURS +
      rg('bg', [[0, '#2C6EAA'], [0.5, '#0E3260'], [1, '#04122A']], 160, 60, 1200) +
      lgu('cat', [[0, '#A8D8FF', 0.95], [0.5, '#5A9EDC', 0.9], [1, '#245A98', 0.9]], [300, 250, 800, 700]) +
      lgu('wave', [[0, '#0F4F9A'], [0.35, '#2FA8EC'], [0.7, '#1A86D4'], [1, '#3FE8FF']], [0, 0, 1024, 0]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      '<g fill="none" stroke="#6FB4F0" stroke-width="46" opacity=".12" filter="url(#b14)">' +
      '<path d="M -100 400 C 200 300, 420 520, 700 380 S 1100 240, 1200 290"/><path d="M -100 980 C 240 860, 560 1000, 1200 820"/></g>' +
      '<path d="M 560 1100 C 600 900, 760 820, 1100 860 L 1100 1100 Z" fill="#0A2A55" opacity=".7"/>' +
      `<path d="${BACK}" fill="url(#cat)"/>` +
      '<path d="M 230 520 C 360 430, 650 420, 840 520 C 660 470, 400 480, 240 570 Z" fill="#CDEBFF" opacity=".3"/>' +
      `<path d="${HOOD}" fill="#174B88" opacity=".55" filter="url(#b6)"/>` +
      `<path d="${BACK}" fill="none" stroke="#D6EEFF" stroke-width="5" opacity=".45"/>` +
      `<path d="${WAVE}" fill="#38D6FF" opacity=".35" filter="url(#b30)"/>` +
      `<path d="${WAVE}" fill="url(#wave)"/>` +
      stroke(CREST, '#DDFBFF', 7, 'opacity=".65" filter="url(#b6)"'),
    mono: MONO_BACK,
  }),

  // Frost: a dark cat on white and ice blue.
  frost: () => ({
    tile: '#EAF2FA',
    body: '<defs>' + BLURS +
      rg('bg', [[0, '#FFFFFF'], [0.55, '#EAF1F9'], [1, '#BFD3E8']], 260, 120, 1150) +
      lgu('cat', [[0, '#0A1A2E'], [0.55, '#14304F'], [1, '#2F6496']], [300, 260, 900, 700]) +
      lgu('wave', [[0, '#3FA8E0'], [0.3, '#1A5A92'], [0.6, '#0E2A4C'], [1, '#0A1E38']], [0, 0, 1024, 0]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      '<ellipse cx="520" cy="880" rx="440" ry="150" fill="#9DB9D8" opacity=".5" filter="url(#b60)"/>' +
      `<path d="${BACK}" fill="url(#cat)"/>` +
      stroke('M 850 590 L 960 576 M 858 622 L 962 632', '#9FB8D2', 5, 'opacity=".8"') +
      `<path d="${WAVE}" fill="url(#wave)"/>` +
      stroke('M -20 880 C 40 760, 180 640, 330 598 C 400 580, 460 590, 520 612', '#6FD4FF', 9, 'opacity=".85" filter="url(#b6)"'),
    mono: MONO_BACK,
  }),

  // Neon: the cat drawn in cyan light.
  neon: () => ({
    tile: '#030A14',
    body: '<defs>' + BLURS +
      rg('bg', [[0, '#1E7890'], [0.35, '#0A2C42'], [0.7, '#041220'], [1, '#02070E']], 30, 30, 1250) +
      lgu('wave', [[0, '#0C4A8C'], [0.35, '#2FB8F0'], [0.7, '#1A8CD8'], [1, '#62F0FF']], [0, 0, 1024, 0]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      '<path d="M -100 1100 C 60 900, 260 840, 520 890 C 740 932, 920 880, 1160 800 L 1160 1200 L -100 1200 Z" fill="#05182A" opacity=".8"/>' +
      `<path d="${BACK}" fill="#051322"/>` +
      glowAround(BACK_TOP, '#18C8FF', 44, 'b30', 0.8) +
      glowAround(BACK_TOP, '#44E4FF', 18, 'b6', 0.9) +
      stroke(BACK_TOP, '#C9FAFF', 8) +
      `<path d="${WAVE}" fill="#2FE3FF" opacity=".45" filter="url(#b30)"/>` +
      `<path d="${WAVE}" fill="url(#wave)"/>` +
      stroke(CREST, '#D8FEFF', 7, 'opacity=".75" filter="url(#b6)"'),
    mono: `${stroke(BACK_TOP, '#fff', 40)}<path d="${WAVE}" fill="#fff"/>`,
  }),

  // Surf: the cat's face over a golden wave, at sunset.
  surf: () => ({
    tile: '#3B1F6E',
    body: '<defs>' + BLURS +
      lgu('sky', [[0, '#B062D8'], [0.4, '#F07AA6'], [0.75, '#FFB070'], [1, '#FFC98A']], [80, 0, 900, 820]) +
      lgu('water', [[0, '#5A2E9A'], [1, '#26124F']], [0, 760, 0, 1100]) +
      lgu('cat', [[0, '#2A1650'], [1, '#160A30']], [0, 300, 0, 800]) +
      lgu('wave', [[0, '#C85FA0'], [0.45, '#FFC27A'], [0.7, '#FFE3A8'], [1, '#F07AA6']], [0, 0, 1024, 0]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#sky)"/>` +
      cloud(170, 470, 1.2, '#FFC6A8', 0.55) + cloud(880, 420, 1, '#FFD0A0', 0.5) +
      '<circle cx="512" cy="700" r="240" fill="#FFE0A0" opacity=".55" filter="url(#b60)"/>' +
      '<rect x="-600" y="736" width="2224" height="900" fill="url(#water)"/>' +
      [[800, 300], [860, 360], [920, 260], [980, 160]].map(([y, w]) => `<ellipse cx="512" cy="${y}" rx="${w / 2}" ry="12" fill="#FF9A7A" opacity=".8" filter="url(#b6)"/>`).join('') +
      `<path d="${FACE}" fill="url(#cat)" ${at(512, 556, 0.86)}/>` +
      `<g ${at(512, 556, 0.86)}>${stroke(WHISKERS, '#2A1650', 9)}</g>` +
      '<path d="M 40 920 C 180 740, 350 620, 520 610 C 700 600, 860 650, 1060 720 C 880 690, 710 656, 540 666 C 380 676, 240 770, 130 940 Z" fill="#FFD58A" opacity=".6" filter="url(#b30)"/>' +
      '<path d="M 40 920 C 180 740, 350 620, 520 610 C 700 600, 860 650, 1060 720 C 880 690, 710 656, 540 666 C 380 676, 240 770, 130 940 Z" fill="url(#wave)"/>',
    mono: `<path d="${FACE}" fill="#fff" ${at(512, 556, 0.86)}/><path d="M 40 920 C 180 740, 350 620, 520 610 C 700 600, 860 650, 1060 720 C 880 690, 710 656, 540 666 C 380 676, 240 770, 130 940 Z" fill="#fff"/>`,
  }),

  // Minimal: a white cat and a blue wave, on black.
  minimal: () => ({
    tile: '#080B12',
    body: '<defs>' + BLURS +
      rg('bg', [[0, '#1C2436'], [0.6, '#0A0E18'], [1, '#05070C']], 120, 60, 1100) +
      lgu('cat', [[0, '#FFFFFF'], [1, '#C9D8EA']], [300, 260, 900, 700]) +
      lgu('wave', [[0, '#2F5FD0'], [0.6, '#3FA0F0'], [1, '#5FD8FF']], [0, 900, 1040, 740]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      `<path d="${BACK}" fill="url(#cat)" transform="translate(512 520) scale(.8) translate(-512 -520)"/>` +
      `<path d="${CRESCENT}" fill="url(#wave)"/>`,
    mono: `<g transform="translate(512 520) scale(.8) translate(-512 -520)"><path d="${BACK}" fill="#fff"/></g>` +
      `<path d="${CRESCENT}" fill="#fff"/>`,
  }),

  // Ink: the same, all white.
  ink: () => ({
    tile: '#080B12',
    body: '<defs>' + BLURS +
      rg('bg', [[0, '#1C2436'], [0.6, '#0A0E18'], [1, '#05070C']], 120, 60, 1100) +
      lgu('cat', [[0, '#FFFFFF'], [1, '#D5DEE8']], [300, 260, 900, 700]) +
      lgu('wave', [[0, '#C9D4E0'], [0.5, '#FFFFFF'], [1, '#E3EAF2']], [0, 900, 1040, 740]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      `<path d="${BACK}" fill="url(#cat)" transform="translate(512 520) scale(.8) translate(-512 -520)"/>` +
      `<path d="${CRESCENT}" fill="url(#wave)"/>`,
    mono: `<g transform="translate(512 520) scale(.8) translate(-512 -520)"><path d="${BACK}" fill="#fff"/></g>` +
      `<path d="${CRESCENT}" fill="#fff"/>`,
  }),

  // :3 on a misty light tile.
  nya: () => ({
    tile: '#EEF2F9',
    body: '<defs>' + BLURS +
      lgu('bg', [[0, '#FFFFFF'], [0.55, '#F0F2FA'], [1, '#DDE6F4']], [0, 0, 0, 1024]) +
      lgu('mist', [[0, '#E9D9F2'], [0.5, '#9CCBEB'], [1, '#4F9FD8']], [0, 700, 1024, 1000]) +
      lgu('head', [[0, '#1B2232'], [1, '#05080E']], [0, 300, 0, 850]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      '<path d="M -200 860 C 100 760, 320 820, 560 860 C 780 896, 940 820, 1224 720 L 1224 1300 L -200 1300 Z" fill="url(#mist)" opacity=".75"/>' +
      '<path d="M -200 960 C 160 880, 420 960, 640 950 C 840 940, 980 880, 1224 860 L 1224 1300 L -200 1300 Z" fill="#5AA6DC" opacity=".5"/>' +
      `<path d="${FACE}" fill="#0A1020" opacity=".25" filter="url(#b30)" ${at(512, 600, 1)}/>` +
      `<path d="${FACE}" fill="url(#head)" ${at(512, 573, 1)}/>` +
      `<g ${at(512, 573, 1)}>${BLUSH('#B98AC9', 0.85)}${stroke(SQUINT, '#FFFFFF', 22)}${stroke(MOUTH, '#FFFFFF', 18)}${stroke(WHISKERS, '#1B2232', 7)}</g>`,
    mono: MONO_FACE(`${stroke(SQUINT, '#000', 22)}${stroke(MOUTH, '#000', 18)}`),
  }),

  // :3 in neon.
  nyaNeon: () => ({
    tile: '#061630',
    body: '<defs>' + BLURS +
      rg('bg', [[0, '#1F5FB8'], [0.55, '#0A2858'], [1, '#04102A']], 80, 60, 1150) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      '<circle cx="512" cy="600" r="420" fill="#03102A" opacity=".55" filter="url(#b30)"/>' +
      `<path d="${FACE}" fill="#050E22" ${at(512, 573, 1)}/>` +
      `<g ${at(512, 573, 1)}>` +
      glowAround(FACE, '#1F8FFF', 50, 'b30', 0.85) + glowAround(FACE, '#3FD0FF', 22, 'b6', 0.9) + stroke(FACE, '#BFF2FF', 10) +
      `${BLUSH('#C07AD0', 0.9)}${stroke(SQUINT, '#9FDCFF', 22)}${stroke(MOUTH, '#BFE8FF', 18)}${stroke(WHISKERS, '#3F9FE8', 7)}</g>`,
    mono: `<g ${at(512, 573, 1)}>${stroke(FACE, '#fff', 34)}${stroke(SQUINT, '#fff', 22)}${stroke(MOUTH, '#fff', 18)}</g>`,
  }),

  // Sleepy: eyes closed, on teal to violet.
  sleepy: () => ({
    tile: '#3A6FE0',
    body: '<defs>' + BLURS +
      lgu('bg', [[0, '#3FEAE0'], [0.3, '#2FB4EC'], [0.65, '#3A6FE0'], [1, '#5A3FD0']], [0, -60, 300, 1080]) +
      lgu('head', [[0, '#0C1330'], [1, '#05081A']], [0, 300, 0, 850]) +
      '</defs>' +
      `<rect ${BLEED} fill="url(#bg)"/>` +
      '<path d="M -200 780 C 160 720, 380 760, 560 780 C 760 800, 900 740, 1224 720 L 1224 1300 L -200 1300 Z" fill="#2F3FB0" opacity=".35"/>' +
      `<path d="${FACE}" fill="#000" opacity=".25" filter="url(#b30)" ${at(512, 630, 1)}/>` +
      `<path d="${FACE}" fill="url(#head)" ${at(512, 603, 1)}/>` +
      `<g ${at(512, 603, 1)}>${stroke(SLEEPY, '#8FD4FF', 18)}${stroke(WHISKERS, '#0C1330', 8)}</g>`,
    mono: MONO_FACE(stroke(SLEEPY, '#000', 18)),
  }),

  // Peek: a cat looking out of the sea, by day.
  peek: () => peek({
    tile: '#4FB0EE',
    sky: lgu('sky', [[0, '#5FD0FF'], [0.45, '#A9D6FF'], [1, '#D9D4F6']], [0, 0, 1024, 700]),
    clouds: cloud(120, 330, 1.3, '#FFFFFF', 0.95) + cloud(790, 175, 0.9, '#FFFFFF', 0.95) + cloud(930, 470, 1, '#F2EEFF', 0.9),
    head: '#071426', edge: null,
    sea: [[0, '#9FE6FF', '#3AA6E6', 22, 760, 120, '#F0FCFF'], [70, '#5CC2F2', '#2280CC', 56, 1100, 640, '#DDF5FF'], [200, '#3A92DA', '#175CA8', 70, 1300, 200, '#A8DCFF'], [360, '#2470BC', '#0E3C7E', 60, 1400, 900, null]],
  }),

  // Peek by night, in neon.
  peekNight: () => peek({
    tile: '#04122A',
    sky: rg('sky', [[0, '#17607E'], [0.5, '#082A48'], [1, '#030C1C']], 100, 40, 1100),
    clouds: cloud(870, 120, 1, '#0F3A5C', 0.6),
    head: '#031022', edge: '#3FD8FF',
    sea: [[0, '#2A8AD8', '#0F4A92', 22, 760, 120, '#7FE8FF'], [70, '#1662B0', '#09306A', 56, 1100, 640, '#4FC8F8'], [200, '#0E4888', '#061E48', 70, 1300, 200, '#2F8FD8'], [360, '#0A3268', '#03102C', 60, 1400, 900, null]],
  }),
};

function peek(c) {
  return {
    tile: c.tile,
    body: '<defs>' + BLURS + c.sky + '</defs>' +
      `<rect ${BLEED} fill="url(#sky)"/>` + c.clouds +
      (c.edge ? `<g ${at(512, 634, 0.85)}>${glowAround(FACE, c.edge, 46, 'b30', 0.8)}${glowAround(FACE, c.edge, 18, 'b6', 0.9)}</g>` : '') +
      `<path d="${FACE}" fill="${c.head}" ${at(512, 634, 0.85)}/>` +
      (c.edge ? `<g ${at(512, 634, 0.85)}>${stroke(FACE, '#C8F8FF', 9)}</g>` : '') +
      (c.edge ? '<rect x="-600" y="640" width="2224" height="60" fill="#2FD0FF" opacity=".35" filter="url(#b30)"/>' : '') +
      sea(690, c.sea),
    mono: `<defs><clipPath id="above"><rect x="-600" y="-600" width="2224" height="1290"/></clipPath>` +
      `</defs>` +
      `<g clip-path="url(#above)"><path d="${FACE}" fill="#fff" ${at(512, 634, 0.85)}/></g>` +
      '<path d="M -600 700 C -300 660, 0 740, 300 700 S 900 660, 1624 700" fill="none" stroke="#fff" stroke-width="30"/>',
  };
}

module.exports = arts;
