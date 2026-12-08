import { i18n, t } from './i18n/index.svelte.ts';
import { session } from './session.svelte.ts';
import type { LiveStream, LiveStreamInput, MatchClip } from './types.ts';

export const API_URL: string = import.meta.env.VITE_API_URL ?? 'http://localhost:3003';

/** Full URL of a file served by the API, such as a player's photo */
export const photoUrl = (path: string | null | undefined) => (path ? `${API_URL}${path}` : null);

export class ApiError extends Error {
	constructor(
		message: string,
		public status: number
	) {
		super(message);
	}
}

export async function api<T = unknown>(
	path: string,
	options: { method?: string; body?: unknown; auth?: boolean } = {}
): Promise<T> {
	// The server answers errors in the same language as the app
	const headers: Record<string, string> = { Accept: 'application/json', 'Accept-Language': i18n.locale };
	// FormData (file uploads) goes as multipart; the browser sets its Content-Type
	const form = options.body instanceof FormData;
	if (options.body !== undefined && !form) headers['Content-Type'] = 'application/json';
	if (options.auth !== false && session.token) headers.Authorization = `Bearer ${session.token}`;

	let res: Response;
	try {
		res = await fetch(`${API_URL}/api${path}`, {
			method: options.method ?? (options.body !== undefined ? 'POST' : 'GET'),
			headers,
			body: form ? (options.body as FormData) : options.body !== undefined ? JSON.stringify(options.body) : undefined
		});
	} catch {
		throw new ApiError(t('errors.network'), 0);
	}

	if (res.status === 401 && options.auth !== false) session.clear();
	if (res.status === 204) return undefined as T;

	const data = await res.json().catch(() => ({}));
	if (!res.ok) throw new ApiError(data.error ?? t('errors.requestFailed', { status: res.status }), res.status);
	return data as T;
}

// YouTube lives of the club and the plays (clips) cut from them

export const listLiveStreams = () => api<LiveStream[]>('/live_streams');

/** Creates a live, or changes it when id is given; the tables ticked move to it */
export const saveLiveStream = (input: LiveStreamInput, id?: number) =>
	id ? api<LiveStream>(`/live_streams/${id}`, { method: 'PATCH', body: input }) : api<LiveStream>('/live_streams', { body: input });

export const deleteLiveStream = (id: number) => api<void>(`/live_streams/${id}`, { method: 'DELETE' });

/** Asks YouTube again when the live started and ended */
export const refreshLiveStream = (id: number) => api<LiveStream>(`/live_streams/${id}/refresh`, { method: 'POST' });

/** Saves what just happened on the match's table (by default 30 s before, 5 s after) */
export const createClip = (matchId: number, opts: { title?: string; before_seconds?: number; after_seconds?: number } = {}) =>
	api<MatchClip>(`/matches/${matchId}/clip`, { body: opts });

export const deleteClip = (matchId: number, clipId: number) => api<void>(`/matches/${matchId}/clips/${clipId}`, { method: 'DELETE' });

/** YouTube's player for a clip: privacy-enhanced, from start to end */
export function clipEmbedUrl(clip: Pick<MatchClip, 'youtube_video_id' | 'start_seconds' | 'end_seconds'>, autoplay = true) {
	const params = new URLSearchParams({ start: String(clip.start_seconds), end: String(clip.end_seconds), rel: '0', playsinline: '1' });
	if (autoplay) params.set('autoplay', '1');
	return `https://www.youtube-nocookie.com/embed/${encodeURIComponent(clip.youtube_video_id)}?${params}`;
}
