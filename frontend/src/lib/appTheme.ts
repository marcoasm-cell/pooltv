/**
 * The club's theme colour on the app itself: the gold scale of app.css (--color-gold-100…700)
 * is redrawn in the club's hue. Each step keeps the brightness of the gold it replaces, so text
 * keeps reading the same: 300 stays light on the black bars and under black text, 600/700 stay
 * dark enough for text on white. The club's colour is used as is for 300 when it is bright
 * enough for that, otherwise a lighter tone of it.
 * No colour, or the default gold: the scale of app.css is left alone.
 */

const DEFAULT = '#f8c045';

/** The gold of app.css, to copy the brightness of each step */
const GOLD: Record<number, string> = {
	100: '#fef3d7',
	200: '#fde09a',
	300: '#f8c045',
	400: '#eda61f',
	500: '#cc8a10',
	600: '#a26c0d',
	700: '#75500e'
};

type Rgb = [number, number, number];

const hexToRgb = (hex: string): Rgb => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255) as Rgb;
const rgbToHex = (rgb: Rgb) => '#' + rgb.map((c) => Math.round(c * 255).toString(16).padStart(2, '0')).join('');

/** WCAG relative luminance */
function luminance([r, g, b]: Rgb) {
	const lin = (c: number) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
	return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}

function rgbToHsl([r, g, b]: Rgb): [number, number, number] {
	const max = Math.max(r, g, b);
	const min = Math.min(r, g, b);
	const l = (max + min) / 2;
	const d = max - min;
	if (d === 0) return [0, 0, l];
	const s = d / (1 - Math.abs(2 * l - 1));
	const h = max === r ? ((g - b) / d) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
	return [(h * 60 + 360) % 360, s, l];
}

function hslToRgb(h: number, s: number, l: number): Rgb {
	const c = (1 - Math.abs(2 * l - 1)) * s;
	const x = c * (1 - Math.abs(((h / 60) % 2) - 1));
	const m = l - c / 2;
	const [r, g, b] = h < 60 ? [c, x, 0] : h < 120 ? [x, c, 0] : h < 180 ? [0, c, x] : h < 240 ? [0, x, c] : h < 300 ? [x, 0, c] : [c, 0, x];
	return [r + m, g + m, b + m];
}

/** The tone of hue h and saturation s with the given luminance (HSL lightness found by bisection) */
function withLuminance(h: number, s: number, target: number): Rgb {
	let lo = 0;
	let hi = 1;
	for (let i = 0; i < 24; i++) {
		const mid = (lo + hi) / 2;
		if (luminance(hslToRgb(h, s, mid)) < target) lo = mid;
		else hi = mid;
	}
	return hslToRgb(h, s, (lo + hi) / 2);
}

/**
 * Luminance limits of the steps text depends on: 300 is text on black and the fill under black
 * text (contrast ≥ 7 with black), 600 and 700 are text on white and on the pale tints
 * (contrast ≥ 4.5 and ≥ 7 with white).
 */
const LIMITS: Record<number, [number, number]> = {
	300: [0.3, 0.75],
	600: [0, 0.18],
	700: [0, 0.1]
};

/** The HSL lightness that keeps the tone within [min, max] of luminance */
function clampLightness(h: number, s: number, l: number, [min, max]: [number, number]) {
	const lum = luminance(hslToRgb(h, s, l));
	if (lum < min) return rgbToHsl(withLuminance(h, s, min))[2];
	if (lum > max) return rgbToHsl(withLuminance(h, s, max))[2];
	return l;
}

/** The gold scale redrawn in the hue of color */
export function themeScale(color: string): Record<number, string> {
	const rgb = hexToRgb(color);
	const [h, s, brandL] = rgbToHsl(rgb);
	const scale: Record<number, string> = {};
	let prev = 1;
	for (const [key, gold] of Object.entries(GOLD)) {
		const step = +key;
		// The club's own colour on 300, other steps at the lightness of the gold they replace
		let l = step === 300 ? brandL : rgbToHsl(hexToRgb(gold))[2];
		if (LIMITS[step]) l = clampLightness(h, s, l, LIMITS[step]);
		// Each step darker than the one before (a light club colour would overtake 400)
		if (step > 300) l = Math.min(l, prev - 0.06);
		prev = l;
		scale[step] = step === 300 && l === brandL ? color.toLowerCase() : rgbToHex(hslToRgb(h, s, l));
	}
	return scale;
}

export function applyAppTheme(color: string | null | undefined) {
	const root = document.documentElement.style;
	const valid = !!color && /^#[0-9a-f]{6}$/i.test(color) && color.toLowerCase() !== DEFAULT;
	for (const step of Object.keys(GOLD)) root.removeProperty(`--color-gold-${step}`);
	if (!valid) return;
	for (const [step, hex] of Object.entries(themeScale(color))) root.setProperty(`--color-gold-${step}`, hex);
}
