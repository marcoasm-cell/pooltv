import { t, tk } from './i18n/index.svelte.ts';
import type { RoundName, Tournament } from './types.ts';

export const FORMATS: Tournament['format'][] = ['single_elimination', 'double_elimination', 'round_robin', 'friendly'];

export const formatLabel = (format: string) => tk(`format.${format}`);

/** Name of a round sent by the server as { key, round } */
export function roundLabel(name: RoundName | null | undefined) {
	return name ? tk(`round.${name.key}`, { n: name.round }) : '';
}

export const kindLabel = (kind: string) => tk(`kind.${kind}`);

export function errorMessage(e: unknown) {
	return e instanceof Error ? e.message : String(e);
}

/** Full URL of an overlay page, as pasted into OBS */
export function overlayUrl(path: string) {
	return `${location.origin}${path}`;
}

/** Seconds as m:ss (h:mm:ss past an hour), with tenths when asked; '' for null */
export function formatClock(seconds: number | null | undefined, tenths = false) {
	if (seconds === null || seconds === undefined || !Number.isFinite(seconds)) return '';
	const whole = Math.floor(seconds);
	const h = Math.floor(whole / 3600);
	const m = Math.floor((whole % 3600) / 60);
	const s = String(whole % 60).padStart(2, '0');
	const frac = tenths ? `.${Math.floor((seconds - whole) * 10)}` : '';
	return h ? `${h}:${String(m).padStart(2, '0')}:${s}${frac}` : `${m}:${s}${frac}`;
}

/** "12:30", "1:02:03" or "750" as seconds; null when empty or not a time */
export function parseClock(text: string): number | null {
	const parts = text.trim().split(':');
	if (!parts[0] || parts.length > 3 || parts.some((p) => !/^\d+(\.\d+)?$/.test(p))) return null;
	return parts.reduce((total, p) => total * 60 + Number(p), 0);
}

/** The video id in a YouTube link, or the id itself; null when there is none */
export function youtubeId(text: string): string | null {
	const s = text.trim();
	if (/^[\w-]{11}$/.test(s)) return s;
	const m = s.match(/(?:[?&]v=|youtu\.be\/|\/(?:live|shorts|embed|v)\/)([\w-]{11})(?![\w-])/);
	return m ? m[1] : null;
}
