<!--
  Shot clock of the scoring screen: the time a player has for each shot.
  Its state lives on the server (one clock per table), so every tablet at the
  table and the overlays show the same time; each tap here goes to the server.
  Tap the time to (re)start it for the next shot; each side has one extension
  per rack. A score change stops it at full time (done by the server).
  Sounds at 10 s left (one beep), at 5 s (two higher beeps) and when the time
  runs out (a long tone and a vibration).
-->
<script lang="ts">
	import { api } from '#lib/api.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { useShotClock } from '#lib/shotClock.svelte.ts';
	import type { ShotClockState, Side } from '#lib/types.ts';

	type Props = {
		tableId: number;
		state: ShotClockState;
		names: Record<Side, string>;
		colors: Record<Side, string>;
		disabled?: boolean;
		/** The server's answer, so the screen need not wait for the broadcast */
		onchange: (state: ShotClockState) => void;
		onerror?: (e: unknown) => void;
	};
	let { tableId, state, names, colors, disabled = false, onchange, onerror }: Props = $props();

	const SIDES = ['home', 'away'] as const;
	const DURATIONS = [30, 35, 45, 60];

	const clock = useShotClock(() => state);
	const seconds = $derived(state.seconds);
	const extension = $derived(seconds); // an extension adds one full shot time
	const remaining = $derived(Math.max(0, clock.remaining));
	const expired = $derived(clock.expired);
	const warn = $derived(!expired && remaining <= 10);

	async function send(op: string, extra: Record<string, unknown> = {}) {
		unlockAudio();
		try {
			onchange(await api<ShotClockState>(`/pool_tables/${tableId}/shot_clock`, { method: 'POST', body: { op, ...extra } }));
		} catch (e) {
			onerror?.(e);
		}
	}

	const restart = () => send('restart');
	const togglePause = () => send(clock.running ? 'pause' : 'resume');
	const extend = (side: Side) => send('extend', { side });
	const setDuration = (n: number) => send('duration', { seconds: n });

	// Sounds when the count crosses 10 s and 5 s left, and when the time runs out
	let lastSecond = 0;
	let wasRunning = false;
	$effect(() => {
		const s = remaining;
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
	// Any tap on the scoring screen unlocks it, so a tablet that only scores also beeps
	$effect(() => {
		window.addEventListener('pointerdown', unlockAudio);
		return () => window.removeEventListener('pointerdown', unlockAudio);
	});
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
	$effect(() => () => {
		audio?.close().catch(() => {});
	});
</script>

<div class="clock mt-3 flex flex-wrap items-center gap-2 p-2 sm:flex-nowrap" class:warn class:expired>
	<div class="flex items-center gap-2 px-1">
		<span class="font-condensed text-sm font-bold tracking-[0.16em] text-white/70 uppercase">{t('score.shotClock')}</span>
		<select class="rounded-lg border border-white/15 bg-white/5 px-2 py-1.5 text-sm text-white" value={seconds} {disabled}
			onchange={(e) => setDuration(Number(e.currentTarget.value))} aria-label={t('score.shotClockDuration')}>
			{#each DURATIONS as n (n)}<option value={n} class="text-black">{n} s</option>{/each}
		</select>
	</div>

	{#each SIDES as side, j (side)}
		{#if j === 1}
			<!-- The time: tap to start the clock for the next shot -->
			<button class="time relative order-first flex min-w-40 flex-1 flex-col items-center overflow-hidden rounded-xl px-4 py-1.5 sm:order-none"
				{disabled} onclick={restart} aria-label={t('score.shotClockRestart')} title={t('score.shotClockRestart')}>
				<span class="font-display text-4xl leading-none font-extrabold tabular-nums">{expired ? t('score.shotClockTime') : remaining}</span>
				<span class="mt-1 text-[11px] font-semibold text-white/60">
					{t(clock.running || expired ? 'score.shotClockRestart' : 'score.shotClockStart')}
				</span>
				<span class="bar absolute inset-x-0 bottom-0 h-1 origin-left" style:transform="scaleX({clock.progress})"></span>
			</button>
		{/if}
		<button class="ext flex items-center gap-2 rounded-full px-3.5 py-2 text-sm font-semibold transition disabled:opacity-35"
			disabled={disabled || state.used_ext.includes(side)} onclick={() => extend(side)}
			title={t('score.shotClockExtension', { name: names[side], n: extension })}>
			<span class="h-2 w-2 shrink-0 rounded-full" style:background={colors[side]}></span>
			<span class="max-w-28 truncate">{names[side]}</span>
			<span class="tabular-nums text-white/70">+{extension}s</span>
		</button>
	{/each}

	<button class="ext grid h-10 w-10 shrink-0 place-items-center rounded-full disabled:opacity-35" disabled={disabled || (expired && !clock.running)}
		onclick={togglePause} aria-label={t(clock.running ? 'score.shotClockPause' : 'score.shotClockResume')} title={t(clock.running ? 'score.shotClockPause' : 'score.shotClockResume')}>
		{clock.running ? '❚❚' : '▶'}
	</button>
	<button class="ext grid h-10 w-10 shrink-0 place-items-center rounded-full text-white/60 disabled:opacity-35" {disabled} onclick={() => send('off')} aria-label={t('score.shotClockOff')} title={t('score.shotClockOff')}>✕</button>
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
