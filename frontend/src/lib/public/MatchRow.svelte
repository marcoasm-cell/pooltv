<!--
  One match in a list of a public page: names, score, and where/when; opens the match page.
  Phones: the caption above the names. Wider: one grid line (table, players, round), so the
  rows of a list line up. A live match whose table is on a YouTube live: "Watch live".
-->
<script lang="ts">
	import { t } from '../i18n/index.svelte.ts';
	import type { Match, PublicTable } from '../types.ts';

	type Props = { match: Match; tables?: PublicTable[]; caption?: string };
	let { match, tables = [], caption = '' }: Props = $props();
	const table = $derived(tables.find((x) => x.id === match.pool_table_id));
	const started = $derived(match.status !== 'scheduled');
	const live = $derived(match.status === 'live');
	const stream = $derived(live ? table?.stream : null);
</script>

<div class="relative px-4 py-3 transition hover:bg-gray-50 sm:grid sm:grid-cols-[8rem_minmax(0,1fr)_auto_minmax(0,1fr)_minmax(0,10rem)] sm:items-center sm:gap-3">
	<!-- Phones: what and where, above the names -->
	<div class="mb-1.5 flex items-center gap-2 text-xs text-gray-500 sm:hidden">
		{#if live}<span class="badge badge-live px-1.5! py-0! text-[10px]!">{t('common.live')}</span>{/if}
		<span class="truncate">{[caption, table?.name].filter(Boolean).join(' · ')}</span>
	</div>
	<!-- Wider: the table first -->
	<span class="hidden min-w-0 items-center gap-2 text-sm font-semibold text-gray-600 sm:flex">
		{#if live}<span class="h-2 w-2 shrink-0 animate-pulse rounded-full bg-red-500"></span>{/if}
		<span class="truncate">{table?.name ?? '—'}</span>
	</span>
	<div class="grid grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] items-center gap-3 sm:contents">
		<a href="/m/{match.public_token}" class="truncate text-right font-semibold after:absolute after:inset-0" class:text-gray-400={match.winner_side === 'away'}>{match.home.name}</a>
		{#if started}
			<span class="rounded-md bg-gray-950 px-2 py-0.5 font-display text-base font-extrabold text-white tabular-nums">{match.home.score}–{match.away.score}</span>
		{:else}
			<span class="px-2 text-center text-xs font-bold text-gray-400 uppercase">{t('common.vs')}</span>
		{/if}
		<span class="truncate font-semibold" class:text-gray-400={match.winner_side === 'home'}>{match.away.name}</span>
	</div>
	<span class="hidden min-w-0 truncate text-right text-xs text-gray-500 sm:block">{caption}</span>
	{#if stream}
		<a href="https://www.youtube.com/watch?v={encodeURIComponent(stream.video_id)}" target="_blank" rel="noopener"
			class="relative z-10 mt-2 inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-semibold text-gray-700 ring-1 ring-gray-300 hover:bg-white hover:text-gray-950 sm:col-span-5 sm:mt-0 sm:justify-self-end">
			<span aria-hidden="true">▶</span>{t('public.watchLive')}
		</a>
	{/if}
</div>
