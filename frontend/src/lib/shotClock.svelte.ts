import type { ShotClockState } from './types.ts';

/**
 * Counts a table's shot clock down on this device. The server sends the time
 * left when it sends the state, so the count starts from when it arrived
 * (no need for the clocks of the server and the device to agree).
 */
export function useShotClock(get: () => ShotClockState | null | undefined) {
	const anchor = $derived.by(() => ({ state: get(), at: performance.now() }));
	let now = $state(performance.now());

	$effect(() => {
		if (!anchor.state?.running) return;
		now = performance.now();
		const id = setInterval(() => (now = performance.now()), 100);
		return () => clearInterval(id);
	});

	const remainingMs = $derived.by(() => {
		const s = anchor.state;
		if (!s) return 0;
		return s.running ? Math.max(0, s.remaining_ms - Math.max(0, now - anchor.at)) : s.remaining_ms;
	});

	return {
		get state() {
			return anchor.state;
		},
		get remainingMs() {
			return remainingMs;
		},
		/** Whole seconds left, as shown */
		get remaining() {
			return Math.ceil(remainingMs / 1000);
		},
		get running() {
			return !!anchor.state?.running && remainingMs > 0;
		},
		get expired() {
			return remainingMs <= 0;
		},
		/** 0..1, for the bar */
		get progress() {
			const full = anchor.state?.full_ms || 1;
			return Math.min(1, remainingMs / full);
		}
	};
}
