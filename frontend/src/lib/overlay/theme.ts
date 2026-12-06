/**
 * The club's theme colour on the overlays: sets --accent (bars, highlights, labels) and
 * --accent-ink (text on the accent, black or white, whichever reads better) on the page.
 * No colour: the overlays keep their gold.
 */
export function applyThemeColor(color: string | null | undefined) {
	const root = document.documentElement.style;
	if (!color || !/^#[0-9a-f]{6}$/i.test(color)) {
		root.removeProperty('--accent');
		root.removeProperty('--accent-ink');
		return;
	}
	const [r, g, b] = [1, 3, 5].map((i) => parseInt(color.slice(i, i + 2), 16));
	// Perceived brightness (ITU-R BT.601)
	const light = (r * 299 + g * 587 + b * 114) / 1000 > 140;
	root.setProperty('--accent', color);
	root.setProperty('--accent-ink', light ? '#0c100e' : '#fff');
}
