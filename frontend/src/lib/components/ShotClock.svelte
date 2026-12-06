<!--
  Shot clock of the scoring screen: the time a player has for each shot.
  It runs on this device only (not sent to the server or the overlays).
  Tap the time to (re)start it for the next shot; each side has one extension
  per rack. Beeps over the last 5 seconds and when the time runs out.
-->
<script lang="ts">
	import { untrack } from 'svelte';
	import { t } from '#lib/i18n/index.svelte.ts';
	import type { Side } from '#lib/types.ts';

	type Props = {
		/** Changes on every score change: the clock stops and goes back to full */
		shotKey: string;
		/** Changes on a new rack/match: the extensions are available again */
		rackKey: string;
		names: Record<Side, string>;
		colors: Record<Side, string>;
		onclose: () => void;
	};
	let { shotKey, rackKey, names, colors, onclose }: Props = $props();

	const SIDES = ['home', 'away'] as const;
	const DURATIONS = [30, 35, 45, 60];
	const STORAGE_KEY = 'pool-tv.shotClock';

	function saved(): number {
		try {
			const n = Number(localStorage.getItem(STORAGE_KEY));
			if (DURATIONS.includes(n)) return n;
		} catch {
			/* storage unavailable */
		}
		return 30;
	}

	const initial = saved();
	let seconds = $state(initial);
	const extension = $derived(seconds); // an extension adds one full shot time
	let remainingMs = $state(initial * 1000);
	let fullMs = $state(initial * 1000); // what the bar shows as full
	let running = $state(false);
	let deadline = 0;
	let usedExt = $state<Side[]>([]);

	const remaining = $derived(Math.max(0, Math.ceil(remainingMs / 1000)));
	const expired = $derived(remainingMs <= 0);
	const warn = $derived(!expired && remaining <= 10);
	const progress = $derived(Math.min(1, remainingMs / fullMs));

	function setDuration(n: number) {
		seconds = n;
		try {
			localStorage.setItem(STORAGE_KEY, String(n));
		} catch {
			/* lasts for this page only */
		}
		reset();
	}

	function reset() {
		running = false;
		remainingMs = fullMs = seconds * 1000;
	}

	function restart() {
		unlockAudio();
		remainingMs = fullMs = seconds * 1000;
		deadline = performance.now() + remainingMs;
		lastBeep = remaining;
		running = true;
	}

	function togglePause() {
		unlockAudio();
		if (running) {
			running = false;
			remainingMs = Math.max(0, deadline - performance.now());
		} else if (!expired) {
			deadline = performance.now() + remainingMs;
			running = true;
		}
	}

	function extend(side: Side) {
		if (usedExt.includes(side)) return;
		usedExt = [...usedExt, side];
		remainingMs += extension * 1000;
		fullMs = Math.max(fullMs, remainingMs);
		if (running) deadline += extension * 1000;
	}

	// A score change ends the shot; a new rack gives back the extensions
	let lastShot = untrack(() => shotKey);
	$effect(() => {
		if (shotKey !== lastShot) {
			lastShot = shotKey;
			untrack(reset);
		}
	});
	let lastRack = untrack(() => rackKey);
	$effect(() => {
		if (rackKey !== lastRack) {
			lastRack = rackKey;
			usedExt = [];
		}
	});

	// Ticking
	let lastBeep = 0;
	$effect(() => {
		if (!running) return;
		const timer = setInterval(() => {
			remainingMs = Math.max(0, deadline - performance.now());
			const s = Math.ceil(remainingMs / 1000);
			if (remainingMs <= 0) {
				running = false;
				beep(880, 0.9);
				navigator.vibrate?.([300, 100, 300]);
			} else if (s <= 5 && s !== lastBeep) {
				beep(660, 0.12);
			}
			lastBeep = s;
		}, 100);
		return () => clearInterval(timer);
	});

	// Sound: the Web Audio context needs a tap to start (autoplay rules)
	let audio: AudioContext | null = null;
	function unlockAudio() {
		try {
			audio ??= new AudioContext();
			if (audio.state === 'suspended') audio.resume().catch(() => {});
		} catch {
			/* no sound on this device */
		}
	}
	function beep(freq: number, duration: number) {
		if (!audio) return;
		const osc = audio.createOscillator();
		const gain = audio.createGain();
		osc.frequency.value = freq;
		gain.gain.setValueAtTime(0.25, audio.currentTime);
		gain.gain.exponentialRampToValueAtTime(0.001, audio.currentTime + duration);
		osc.connect(gain).connect(audio.destination);
		osc.start();
		osc.stop(audio.currentTime + duration);
	}
	$effect(() => () => {
		audio?.close().catch(() => {});
	});
</script>

<div class="clock mt-3 flex flex-wrap items-center gap-2 p-2 sm:flex-nowrap" class:warn class:expired>
	<div class="flex items-center gap-2 px-1">
		<span class="font-condensed text-sm font-bold tracking-[0.16em] text-white/70 uppercase">{t('score.shotClock')}</span>
		<select class="rounded-lg border border-white/15 bg-white/5 px-2 py-1.5 text-sm text-white" value={seconds}
			onchange={(e) => setDuration(Number(e.currentTarget.value))} aria-label={t('score.shotClockDuration')}>
			{#each DURATIONS as n (n)}<option value={n} class="text-black">{n} s</option>{/each}
		</select>
	</div>

	{#each SIDES as side, j (side)}
		{#if j === 1}
			<!-- The time: tap to start the clock for the next shot -->
			<button class="time relative order-first flex min-w-40 flex-1 flex-col items-center overflow-hidden rounded-xl px-4 py-1.5 sm:order-none"
				onclick={restart} aria-label={t('score.shotClockRestart')} title={t('score.shotClockRestart')}>
				<span class="font-display text-4xl leading-none font-extrabold tabular-nums">{expired ? t('score.shotClockTime') : remaining}</span>
				<span class="mt-1 text-[11px] font-semibold text-white/60">
					{t(running || expired ? 'score.shotClockRestart' : 'score.shotClockStart')}
				</span>
				<span class="bar absolute inset-x-0 bottom-0 h-1 origin-left" style:transform="scaleX({progress})"></span>
			</button>
		{/if}
		<button class="ext flex items-center gap-2 rounded-full px-3.5 py-2 text-sm font-semibold transition disabled:opacity-35"
			disabled={usedExt.includes(side)} onclick={() => extend(side)}
			title={t('score.shotClockExtension', { name: names[side], n: extension })}>
			<span class="h-2 w-2 shrink-0 rounded-full" style:background={colors[side]}></span>
			<span class="max-w-28 truncate">{names[side]}</span>
			<span class="tabular-nums text-white/70">+{extension}s</span>
		</button>
	{/each}

	<button class="ext grid h-10 w-10 shrink-0 place-items-center rounded-full disabled:opacity-35" disabled={expired && !running}
		onclick={togglePause} aria-label={t(running ? 'score.shotClockPause' : 'score.shotClockResume')} title={t(running ? 'score.shotClockPause' : 'score.shotClockResume')}>
		{running ? '❚❚' : '▶'}
	</button>
	<button class="ext grid h-10 w-10 shrink-0 place-items-center rounded-full text-white/60" onclick={onclose} aria-label={t('score.shotClockOff')} title={t('score.shotClockOff')}>✕</button>
</div>

<style>
	.clock {
		border-radius: 1rem;
		border: 1px solid rgb(255 255 255 / 0.1);
		background: rgb(255 255 255 / 0.04);
	}
	.time {
		background: rgb(255 255 255 / 0.06);
		box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.12);
	}
	.bar {
		background: var(--color-gold-300);
		transition: transform 0.1s linear;
	}
	.ext {
		background: rgb(255 255 255 / 0.08);
	}
	.warn .time {
		color: #fbbf24;
		box-shadow: inset 0 0 0 1.5px #fbbf24;
	}
	.warn .bar {
		background: #fbbf24;
	}
	.expired .time {
		color: #fca5a5;
		background: rgb(239 68 68 / 0.2);
		box-shadow: inset 0 0 0 1.5px #ef4444;
		animation: flash 0.8s ease-in-out infinite alternate;
	}
	@keyframes flash {
		to {
			background: rgb(239 68 68 / 0.05);
		}
	}
</style>
