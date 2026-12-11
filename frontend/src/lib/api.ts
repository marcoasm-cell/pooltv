import { i18n, t } from './i18n/index.svelte.ts';
import { session } from './session.svelte.ts';
import type { LiveStream, LiveStreamInput, MatchClip, MatchShot, PoolTable, TableCalibration } from './types.ts';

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

// Ball tracking (the tracker service): calibration of the tables and the shots seen

/** A frame of the video at second `at` (now, on a live) as an object URL; revoke it when done */
export async function trackerSnapshot(videoId: string, at: number | null): Promise<string> {
	const params = new URLSearchParams({ video_id: videoId });
	if (at !== null) params.set('at', String(at));
	const headers: Record<string, string> = { 'Accept-Language': i18n.locale };
	if (session.token) headers.Authorization = `Bearer ${session.token}`;
	let res: Response;
	try {
		res = await fetch(`${API_URL}/api/tracker/snapshot?${params}`, { headers });
	} catch {
		throw new ApiError(t('errors.network'), 0);
	}
	if (!res.ok) {
		const data = await res.json().catch(() => ({}));
		throw new ApiError(data.error ?? t('errors.requestFailed', { status: res.status }), res.status);
	}
	return URL.createObjectURL(await res.blob());
}

/** The cloth's corners the tracker finds inside roi ([x0, y0, x1, y1], fractions of the frame) */
export const suggestCorners = (videoId: string, at: number | null, roi: [number, number, number, number]) =>
	api<{ corners: [number, number][] }>('/tracker/corners', { body: { video_id: videoId, at, roi } }).then((r) => r.corners);

export const saveCalibration = (tableId: number, calibration: TableCalibration | null) =>
	api<PoolTable>(`/pool_tables/${tableId}`, { method: 'PATCH', body: { calibration } });

/** Looks for shots in a stretch of a recorded video; they arrive by cable ("shot", "tracker_scan") */
export const scanShots = (youtubeVideoId: string, from: number, to: number, poolTableIds: number[]) =>
	api<{ scan_id: string; youtube_video_id: string }>('/tracker/scan', { body: { youtube_video_id: youtubeVideoId, from, to, pool_table_ids: poolTableIds } });

/** This page has the video's shots open: if it is a live on air, its shots are analysed as
 * they come. Say it again every `every` seconds, or it stops */
export const watchShots = (youtubeVideoId: string) =>
	api<{ lives: number; every: number }>('/tracker/watching', { body: { youtube_video_id: youtubeVideoId } });

export const listShots = (filters: { pool_table_id?: number; youtube_video_id?: string; match_id?: number; hidden?: boolean }) => {
	const params = new URLSearchParams();
	for (const [k, v] of Object.entries(filters)) if (v !== undefined && v !== false) params.set(k, v === true ? '1' : String(v));
	return api<MatchShot[]>(`/match_shots?${params}`);
};

export const getShot = (id: number) => api<MatchShot>(`/match_shots/${id}`);

/** Works out the balls' paths in the background; again: even if done already */
export const analyseShot = (id: number, again = false) => api<MatchShot>(`/match_shots/${id}/analyse`, { body: { again } });
