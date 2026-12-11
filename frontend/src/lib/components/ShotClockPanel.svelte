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
		/** Where its taps go: the table's shot clock (signed in, or by the referee page's token) */
		path: string;
		/** false on the referee page (no sign-in) */
		auth?: boolean;
		state: ShotClockState;
		names: Record<Side, string>;
		colors: Record<Side, string>;
		disabled?: boolean;
		/** The server's answer, so the page need not wait for the broadcast */
		onchange: (state: ShotClockState) => void;
		onerror?: (e: unknown) => void;
	};
	let { path, auth = true, state: sc, names, colors, disabled = false, onchange, onerror }: Props = $props();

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
	// Phones: the bar's extensions and time per shot, open or not
	let barOpen = $state(false);
	// The page keeps room below its content for the bar, as tall as the bar is now (0 from lg
	// up, where it is hidden), so nothing ends up under it, open or not
	let barHeight = $state(0);
	$effect(() => {
		document.body.style.paddingBottom = barHeight ? `${barHeight}px` : '';
		return () => (document.body.style.paddingBottom = '');
	});
	// A tap outside the bar closes its settings
	function closeBar(e: MouseEvent) {
		if (barOpen && !(e.target as Element).closest('[data-clock-bar]')) barOpen = false;
	}
	async function send(op: string, extra: Record<string, unknown> = {}) {
		unlock();
		sending = true;
		try {
			onchange(await api<ShotClockState>(path, { method: 'POST', body: { op, ...extra }, auth }));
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

<svelte:window {onkeydown} onclick={closeBar} />

{#snippet switcher()}
	<button type="button" role="switch" aria-checked={on} aria-label={t(on ? 'score.shotClockOff' : 'score.shotClockOn')}
		class="switch" disabled={off} onclick={() => send(on ? 'off' : 'on')}>
		<span class="knob"></span>
	</button>
{/snippet}

<!-- Two big icons: play/pause (play starts a fresh shot when untouched or out of time) and restart -->
{#snippet controls(size: string)}
	{@const fresh = ready || (expired && !clock.running)}
	<button class="grid {size} shrink-0 place-items-center rounded-full bg-gray-900 text-white transition hover:bg-gray-700 active:scale-95 disabled:opacity-40"
		disabled={off} onclick={fresh ? restart : togglePause}
		aria-label={t(clock.running ? 'score.shotClockPause' : fresh ? 'manage.clockStart' : 'score.shotClockResume')}
		title={t(clock.running ? 'score.shotClockPause' : fresh ? 'manage.clockStart' : 'score.shotClockResume')}>
		<svg viewBox="0 0 24 24" class="h-7 w-7" fill="currentColor" aria-hidden="true">
			{#if clock.running}
				<rect x="6" y="5" width="4" height="14" rx="1" /><rect x="14" y="5" width="4" height="14" rx="1" />
			{:else}
				<path d="M8 5.5v13a1 1 0 0 0 1.5.86l11-6.5a1 1 0 0 0 0-1.72l-11-6.5A1 1 0 0 0 8 5.5Z" />
			{/if}
		</svg>
	</button>
	<button class="grid {size} shrink-0 place-items-center rounded-full bg-white text-gray-700 ring-1 ring-gray-300 transition hover:bg-gray-50 hover:text-gray-900 active:scale-95 disabled:opacity-40"
		disabled={off} onclick={restart} aria-label={t('manage.clockRestart')} title={t('manage.clockRestart')}>
		<svg viewBox="0 0 24 24" class="h-7 w-7" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
			<path d="M4 12a8 8 0 1 0 2.34-5.66" /><path d="M4 4v4.5h4.5" />
		</svg>
	</button>
{/snippet}

<!-- One extension per side and rack, and the time per shot -->
{#snippet settings()}
	<div>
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
{/snippet}

{#if on}
	<!-- Phones and tablets: a bar fixed at the bottom, always at hand; the extensions and
	     the time per shot open above it -->
	<div data-clock-bar bind:offsetHeight={barHeight} class="fixed inset-x-0 bottom-0 z-30 border-t border-gray-200 bg-white/95 shadow-[0_-8px_24px_-12px_rgb(0_0_0/0.25)] backdrop-blur lg:hidden"
		class:warn class:expired style:padding-bottom="env(safe-area-inset-bottom)">
		<!-- Time left, as a line along the top -->
		<div class="h-1 bg-gray-100"><div class="ring-bar h-full" style:width="{clock.progress * 100}%"></div></div>
		{#if barOpen}
			<div class="mx-auto max-h-[45dvh] max-w-5xl overflow-y-auto border-b border-gray-100 px-4 py-4">
				<div class="mb-4 flex items-center justify-between gap-3">
					<span class="text-sm font-semibold text-gray-700">{t('score.shotClock')}</span>
					{@render switcher()}
				</div>
				{@render settings()}
			</div>
		{/if}
		<div class="mx-auto flex max-w-5xl items-center gap-3 px-4 py-2.5">
			<div class="time min-w-0 flex-1">
				<span class="block font-display leading-none font-extrabold tabular-nums {expired ? 'text-2xl' : 'text-4xl'}">
					{expired ? t('score.shotClockTime') : remaining}
				</span>
				<span class="block truncate text-[11px] font-semibold tracking-wide text-gray-500 uppercase">{status}</span>
			</div>
			{@render controls('h-14 w-14')}
			<button class="grid h-10 w-10 shrink-0 place-items-center rounded-full text-gray-500 transition hover:bg-gray-100 hover:text-gray-900"
				aria-expanded={barOpen} aria-label={t('manage.clockSettings')} title={t('manage.clockSettings')} onclick={() => (barOpen = !barOpen)}>
				<svg viewBox="0 0 24 24" class="h-5 w-5 transition {barOpen ? 'rotate-180' : ''}" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
					<path d="M6 15l6-6 6 6" />
				</svg>
			</button>
		</div>
	</div>
{/if}

<!-- From lg up (and on phones while off): the full card -->
<section class="card p-5 {on ? 'max-lg:hidden' : ''}" class:warn={on && warn} class:expired={on && expired}>
	<div class="flex items-center justify-between gap-3">
		<h2 class="text-lg">{t('score.shotClock')}</h2>
		{@render switcher()}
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

		<div class="mt-4 flex justify-center gap-4">
			{@render controls('h-16 w-16')}
		</div>
		<p class="mt-2 hidden text-center text-xs text-gray-400 sm:block">{t('manage.clockKeys')}</p>

		<div class="mt-5 border-t border-gray-100 pt-4">
			{@render settings()}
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
	.ring-bar {
		background: var(--color-gray-900);
		transition:
			width 0.1s linear,
			background 0.2s;
	}
	.warn .ring-bar {
		background: var(--color-gold-400);
	}
	.expired .ring-bar {
		background: var(--color-red-500);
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
