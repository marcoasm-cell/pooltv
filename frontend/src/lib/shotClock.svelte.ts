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

/**
 * Sounds of a shot clock on this device: one beep at 10 s left, two higher
 * beeps at 5 s and a long tone (and a vibration) when the time runs out.
 * The Web Audio context needs a tap to start (autoplay rules), so any tap on
 * the page unlocks it; call unlock() too before sending a change.
 */
export function useShotClockSounds(clock: ReturnType<typeof useShotClock>) {
	let audio: AudioContext | null = null;
	function unlock() {
		try {
			audio ??= new AudioContext();
			if (audio.state === 'suspended') audio.resume().catch(() => {});
		} catch {
			/* no sound on this device */
		}
	}
	function beep(freq: number, duration: number, delay = 0) {
		if (!audio) return;
		const at = audio.currentTime + delay;
		const osc = audio.createOscillator();
		const gain = audio.createGain();
		osc.frequency.value = freq;
		gain.gain.setValueAtTime(0.25, at);
		gain.gain.exponentialRampToValueAtTime(0.001, at + duration);
		osc.connect(gain).connect(audio.destination);
		osc.start(at);
		osc.stop(at + duration);
	}

	let lastSecond = 0;
	let wasRunning = false;
	$effect(() => {
		const s = Math.max(0, clock.remaining);
		const running = clock.running;
		const crossed = (n: number) => running && wasRunning && lastSecond > n && s <= n;
		if (wasRunning && !running && clock.expired) {
			beep(880, 1);
			navigator.vibrate?.([300, 100, 300]);
		} else if (crossed(5)) {
			beep(880, 0.15);
			beep(880, 0.15, 0.22);
			navigator.vibrate?.(150);
		} else if (crossed(10)) {
			beep(660, 0.2);
		}
		lastSecond = s;
		wasRunning = running;
	});
	$effect(() => {
		window.addEventListener('pointerdown', unlock);
		return () => {
			window.removeEventListener('pointerdown', unlock);
			audio?.close().catch(() => {});
		};
	});

	return { unlock };
}
