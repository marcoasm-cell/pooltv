<!--
  Shot clock on the table management page: the same clock as the scoring
  screen (one per table, kept by the server), laid out for a desk: a large
  countdown, explicit start/restart and pause buttons, one extension per side
  and rack, the time per shot, and keys (Space restarts, P pauses) for whoever
  runs the clock from a laptop. Turning it on or off is here too.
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
		/** The server's answer, so the page need not wait for the broadcast */
		onchange: (state: ShotClockState) => void;
		onerror?: (e: unknown) => void;
	};
	let { tableId, state: sc, names, colors, disabled = false, onchange, onerror }: Props = $props();

	const SIDES = ['home', 'away'] as const;
	const DURATIONS = [30, 35, 45, 60];
	const R = 54;
	const C = 2 * Math.PI * R;

	const clock = useShotClock(() => sc);
	const { unlock } = useShotClockSounds(clock);
	const on = $derived(sc.on);
	const remaining = $derived(Math.max(0, clock.remaining));
	const expired = $derived(clock.expired);
	const warn = $derived(!expired && remaining <= 10);
	// Untouched since the last shot: full time and not counting
	const ready = $derived(!clock.running && !expired && clock.remainingMs >= sc.full_ms);
	const status = $derived(
		expired ? t('score.shotClockTime') : clock.running ? t('manage.clockRunning') : ready ? t('manage.clockReady') : t('manage.clockPaused')
	);

	let sending = $state(false);
	async function send(op: string, extra: Record<string, unknown> = {}) {
		unlock();
		sending = true;
		try {
			onchange(await api<ShotClockState>(`/pool_tables/${tableId}/shot_clock`, { method: 'POST', body: { op, ...extra } }));
		} catch (e) {
			onerror?.(e);
		} finally {
			sending = false;
		}
	}
	const off = $derived(disabled || sending);
	const restart = () => send('restart');
	const togglePause = () => send(clock.running ? 'pause' : 'resume');

	// Keys, unless typing in a field or holding a modifier
	function onkeydown(e: KeyboardEvent) {
		if (!on || off || e.repeat || e.ctrlKey || e.metaKey || e.altKey) return;
		const el = e.target as HTMLElement | null;
		if (el?.closest('input, select, textarea, [contenteditable="true"]')) return;
		if (e.code === 'Space') {
			e.preventDefault();
			restart();
		} else if (e.key.toLowerCase() === 'p' && !(expired && !clock.running)) {
			e.preventDefault();
			togglePause();
		}
	}
</script>

<svelte:window {onkeydown} />

<section class="card p-5" class:warn={on && warn} class:expired={on && expired}>
	<div class="flex items-center justify-between gap-3">
		<h2 class="text-lg">{t('score.shotClock')}</h2>
		<button type="button" role="switch" aria-checked={on} aria-label={t(on ? 'score.shotClockOff' : 'score.shotClockOn')}
			class="switch" disabled={off} onclick={() => send(on ? 'off' : 'on')}>
			<span class="knob"></span>
		</button>
	</div>

	{#if !on}
		<p class="mt-2 text-sm text-gray-500">{t('manage.clockOffHint')}</p>
	{:else}
		<!-- The countdown -->
		<div class="mt-4 flex flex-col items-center">
			<button type="button" class="relative h-40 w-40 rounded-full transition active:scale-[0.98] disabled:cursor-not-allowed" disabled={off} onclick={restart}
				aria-label={t(ready ? 'manage.clockStart' : 'manage.clockRestart')} title={t(ready ? 'manage.clockStart' : 'manage.clockRestart')}>
				<svg viewBox="0 0 120 120" class="h-full w-full -rotate-90" aria-hidden="true">
					<circle cx="60" cy="60" r={R} fill="none" stroke="var(--color-gray-100)" stroke-width="7" />
					<circle class="ring" cx="60" cy="60" r={R} fill="none" stroke-width="7" stroke-linecap="round"
						stroke-dasharray={C} stroke-dashoffset={C * (1 - clock.progress)} />
				</svg>
				<div class="time absolute inset-0 grid place-items-center">
					<span class="font-display leading-none font-extrabold tabular-nums {expired ? 'text-3xl' : 'text-6xl'}" aria-live="polite">
						{expired ? t('score.shotClockTime') : remaining}
					</span>
				</div>
			</button>
			<p class="mt-1 text-xs font-semibold tracking-wide text-gray-500 uppercase">{status}</p>
		</div>

		<div class="mt-4 flex gap-2">
			<button class="btn btn-dark flex-1 py-3" disabled={off} onclick={restart}>
				{t(ready ? 'manage.clockStart' : 'manage.clockRestart')}
			</button>
			<button class="btn btn-ghost w-14 px-0 py-3" disabled={off || (expired && !clock.running)} onclick={togglePause}
				aria-label={t(clock.running ? 'score.shotClockPause' : 'score.shotClockResume')} title={t(clock.running ? 'score.shotClockPause' : 'score.shotClockResume')}>
				{clock.running ? '❚❚' : '▶'}
			</button>
		</div>
		<p class="mt-2 hidden text-center text-xs text-gray-400 sm:block">{t('manage.clockKeys')}</p>

		<!-- One extension per side and rack -->
		<div class="mt-5 border-t border-gray-100 pt-4">
			<p class="mb-2 text-sm font-semibold text-gray-700">{t('manage.clockExtensions')}</p>
			<div class="space-y-2">
				{#each SIDES as side (side)}
					{@const used = sc.used_ext.includes(side)}
					<div class="flex items-center gap-2">
						<span class="h-2.5 w-2.5 shrink-0 rounded-full" style:background={colors[side]}></span>
						<span class="min-w-0 flex-1 truncate text-sm">{names[side]}</span>
						{#if used}
							<span class="text-xs text-gray-400">{t('manage.clockExtUsed')}</span>
						{:else}
							<button class="btn btn-ghost btn-sm" disabled={off} onclick={() => send('extend', { side })}
								title={t('score.shotClockExtension', { name: names[side], n: sc.seconds })}>+{sc.seconds} s</button>
						{/if}
					</div>
				{/each}
			</div>
		</div>

		<!-- Time per shot -->
		<div class="mt-5 border-t border-gray-100 pt-4">
			<p class="mb-2 text-sm font-semibold text-gray-700">{t('score.shotClockDuration')}</p>
			<div class="grid grid-cols-4 gap-1 rounded-xl bg-gray-100 p-1" role="radiogroup" aria-label={t('score.shotClockDuration')}>
				{#each DURATIONS as n (n)}
					<button role="radio" aria-checked={sc.seconds === n} disabled={off}
						class="rounded-lg py-1.5 text-sm font-semibold tabular-nums transition {sc.seconds === n ? 'bg-white text-gray-900 shadow-sm' : 'text-gray-500 hover:text-gray-800'}"
						onclick={() => sc.seconds !== n && send('duration', { seconds: n })}>{n} s</button>
				{/each}
			</div>
		</div>
	{/if}
</section>

<style>
	.switch {
		position: relative;
		width: 2.75rem;
		height: 1.5rem;
		flex-shrink: 0;
		border-radius: 999px;
		background: var(--color-gray-300);
		transition: background 0.15s;
	}
	.switch[aria-checked='true'] {
		background: var(--color-gray-900);
	}
	.switch:disabled {
		opacity: 0.5;
	}
	.knob {
		position: absolute;
		top: 0.1875rem;
		left: 0.1875rem;
		width: 1.125rem;
		height: 1.125rem;
		border-radius: 999px;
		background: #fff;
		box-shadow: 0 1px 2px rgb(0 0 0 / 0.2);
		transition: transform 0.15s;
	}
	.switch[aria-checked='true'] .knob {
		transform: translateX(1.25rem);
	}
	.ring {
		stroke: var(--color-gray-900);
		transition:
			stroke-dashoffset 0.1s linear,
			stroke 0.2s;
	}
	.warn .ring {
		stroke: var(--color-gold-400);
	}
	.warn .time {
		color: var(--color-gold-600);
	}
	.expired .ring {
		stroke: var(--color-red-500);
	}
	.expired .time {
		color: var(--color-red-600);
		animation: pulse 0.8s ease-in-out infinite alternate;
	}
	@keyframes pulse {
		to {
			opacity: 0.45;
		}
	}
</style>
