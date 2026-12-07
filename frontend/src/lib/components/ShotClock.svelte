<!--
  Shot clock of the scoring screen: the time a player has for each shot.
  Its state lives on the server (one clock per table), so every tablet at the
  table and the overlays show the same time; each tap here goes to the server.
  Tap the time to (re)start it for the next shot; the round button pauses it.
  Each side has one extension per rack, on its own side of the screen like
  its scoring panel. A score change stops it at full time (done by the server).
  Sounds at 10 s left (one beep), at 5 s (two higher beeps) and when the time
  runs out (a long tone and a vibration).
-->
<script lang="ts">
	import { api } from '#lib/api.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { useShotClock, useShotClockSounds } from '#lib/shotClock.svelte.ts';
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
	// Untouched since the last shot: full time and not counting
	const ready = $derived(!clock.running && !expired && clock.remainingMs >= state.full_ms);
	const hint = $derived(
		expired ? 'score.shotClockRestart' : clock.running ? 'score.shotClockRestart' : ready ? 'score.shotClockStart' : 'manage.clockPaused'
	);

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

	const { unlock: unlockAudio } = useShotClockSounds(clock);
</script>

<div class="clock mt-3 p-2" class:warn class:expired class:running={clock.running}>
	<!-- The time: tap to (re)start the clock for the next shot; pause on its right -->
	<div class="time-wrap relative flex min-w-0 items-stretch overflow-hidden rounded-xl" style:grid-area="time">
		<button class="time flex min-w-0 flex-1 items-center justify-center gap-3 px-4 py-2 transition active:scale-[0.99] sm:gap-4"
			{disabled} onclick={restart} aria-label={t(ready ? 'score.shotClockStart' : 'score.shotClockRestart')}>
			<span class="font-display leading-none font-extrabold tabular-nums {expired ? 'text-4xl sm:text-5xl' : 'text-5xl sm:text-6xl'}" aria-live="polite">
				{expired ? t('score.shotClockTime') : remaining}
			</span>
			<span class="flex min-w-0 flex-col items-start text-left">
				<span class="font-condensed text-xs font-bold tracking-[0.16em] text-white/50 uppercase">{t('score.shotClock')}</span>
				<span class="truncate text-sm font-semibold text-white/80">{t(hint)}</span>
			</span>
		</button>
		<button class="pause grid w-14 shrink-0 place-items-center text-lg transition disabled:opacity-35 sm:w-16" disabled={disabled || (expired && !clock.running) || ready}
			onclick={togglePause} aria-label={t(clock.running ? 'score.shotClockPause' : 'score.shotClockResume')} title={t(clock.running ? 'score.shotClockPause' : 'score.shotClockResume')}>
			{clock.running ? '❚❚' : '▶'}
		</button>
		<span class="bar pointer-events-none absolute inset-x-0 bottom-0 h-1 origin-left" style:transform="scaleX({clock.progress})"></span>
	</div>

	<!-- One extension per side and rack, on that side -->
	{#each SIDES as side (side)}
		{@const used = state.used_ext.includes(side)}
		<button class="ext flex min-w-0 items-center gap-2.5 rounded-xl px-3 py-2 text-left transition active:scale-[0.98] disabled:opacity-40 sm:px-4
			{side === 'away' ? 'flex-row-reverse text-right' : ''}"
			style:grid-area={side} style:--c={colors[side]}
			disabled={disabled || used} onclick={() => extend(side)}
			title={t('score.shotClockExtension', { name: names[side], n: extension })}>
			<span class="h-8 w-1 shrink-0 rounded-full" style:background={colors[side]}></span>
			<span class="flex min-w-0 flex-col {side === 'away' ? 'items-end' : 'items-start'}">
				<span class="font-display text-xl leading-none font-extrabold tabular-nums {used ? 'line-through' : ''}">+{extension}s</span>
				<span class="mt-1 max-w-32 truncate text-xs font-semibold text-white/60">{used ? t('manage.clockExtUsed') : names[side]}</span>
			</span>
		</button>
	{/each}

	<!-- Time per shot -->
	<label class="dur flex items-center justify-center" style:grid-area="dur">
		<span class="sr-only">{t('score.shotClockDuration')}</span>
		<select class="h-full rounded-xl border-0 bg-white/5 px-3 text-sm font-semibold text-white/80 tabular-nums" value={seconds} {disabled}
			onchange={(e) => setDuration(Number(e.currentTarget.value))} title={t('score.shotClockDuration')}>
			{#each DURATIONS as n (n)}<option value={n} class="text-black">{n} s</option>{/each}
		</select>
	</label>
</div>

<style>
	.clock {
		display: grid;
		gap: 0.5rem;
		grid-template-columns: minmax(0, 1fr) minmax(0, 1fr) auto;
		grid-template-areas:
			'time time time'
			'home away dur';
		border-radius: 1rem;
		border: 1px solid rgb(255 255 255 / 0.1);
		background: rgb(255 255 255 / 0.04);
		transition: border-color 0.2s;
	}
	/* Wide enough: the extensions either side of the time, like the panels */
	@media (min-width: 640px) {
		.clock {
			grid-template-columns: minmax(9rem, 13rem) minmax(0, 1fr) auto minmax(9rem, 13rem);
			grid-template-areas: 'home time dur away';
		}
	}
	.time-wrap {
		background: rgb(255 255 255 / 0.06);
		box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.12);
	}
	.pause {
		border-left: 1px solid rgb(255 255 255 / 0.1);
		background: rgb(255 255 255 / 0.03);
	}
	.bar {
		background: var(--color-gold-300);
		transition: transform 0.1s linear;
	}
	.ext {
		background: rgb(255 255 255 / 0.06);
	}
	.ext:hover:not(:disabled) {
		background: color-mix(in oklab, var(--c) 18%, rgb(255 255 255 / 0.06));
	}
	.warn {
		border-color: rgb(251 191 36 / 0.5);
	}
	.warn .time {
		color: #fbbf24;
	}
	.warn .time-wrap {
		box-shadow: inset 0 0 0 1.5px #fbbf24;
	}
	.warn .bar {
		background: #fbbf24;
	}
	.expired {
		border-color: rgb(239 68 68 / 0.5);
	}
	.expired .time {
		color: #fca5a5;
	}
	.expired .time-wrap {
		background: rgb(239 68 68 / 0.2);
		box-shadow: inset 0 0 0 1.5px #ef4444;
		animation: flash 0.8s ease-in-out infinite alternate;
	}
	@keyframes flash {
		to {
			background: rgb(239 68 68 / 0.05);
		}
	}
	/* Phone lying down: thinner */
	@media (max-height: 520px) and (orientation: landscape) {
		.clock .time {
			padding-block: 0.25rem;
		}
	}
</style>
