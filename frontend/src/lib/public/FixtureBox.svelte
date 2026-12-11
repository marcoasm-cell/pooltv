<!--
  A fixture in the public bracket: both entries and the score; opens the match being played.
  Before it is set: its number (J3) and where each empty slot comes from ("Winner J1").
  While on, or set on a table: a red dot and the table.
-->
<script lang="ts">
	import { t } from '../i18n/index.svelte.ts';
	import type { Fixture, PublicTable } from '../types.ts';
	import type { SlotSource } from './bracketInfo.ts';

	type Props = {
		fixture: Fixture;
		/** Its game number (J3) */
		number?: number;
		/** Where its empty slots come from, by `${id}:${side}` */
		sources?: Map<string, SlotSource>;
		tables?: PublicTable[];
	};
	let { fixture, number, sources, tables = [] }: Props = $props();

	const started = $derived(fixture.status === 'live' || fixture.status === 'finished');
	const bye = $derived(fixture.home_bye || fixture.away_bye);
	// The match to open: the one on now, else the last one played
	const target = $derived.by(() => {
		const ms = fixture.matches ?? [];
		return ms.find((m) => m.status === 'live') ?? ms.findLast((m) => m.status === 'finished') ?? (ms.length === 1 ? ms[0] : null);
	});
	// The table it is on, or set for (not once played)
	const table = $derived.by(() => {
		if (fixture.status === 'finished' || fixture.status === 'void') return null;
		const m = (fixture.matches ?? []).find((x) => x.status === 'live') ?? (fixture.matches ?? []).find((x) => x.status === 'scheduled' && x.pool_table_id);
		return m ? (tables.find((x) => x.id === m.pool_table_id)?.name ?? null) : null;
	});
	// Nobody known yet on either side: drawn lighter
	const empty = $derived(!fixture.home && !fixture.away);
	const rows = $derived([
		{ side: 'home', entry: fixture.home, bye: fixture.home_bye, score: fixture.home_score },
		{ side: 'away', entry: fixture.away, bye: fixture.away_bye, score: fixture.away_score }
	] as const);
	function sourceLabel(side: 'home' | 'away') {
		const s = sources?.get(`${fixture.id}:${side}`);
		if (s) return t(s.kind === 'winner' ? 'public.winnerOf' : 'public.loserOf', { n: s.n });
		// The grand final's second game: only if the losers' side wins the first
		return fixture.bracket === 'grand_final' && fixture.round > 1 ? t('public.ifNeeded') : t('fixture.tbd');
	}
</script>

<svelte:element this={target ? 'a' : 'div'} href={target ? `/m/${target.public_token}` : undefined}
	class="box block w-full overflow-hidden rounded-xl border bg-white text-sm transition
		{fixture.status === 'live' ? 'border-red-300 shadow-[0_0_0_3px_rgb(192_57_43/0.1)]' : 'border-gray-200'}
		{target ? 'hover:border-gray-400' : ''} {empty ? 'opacity-60' : ''}"
	class:opacity-50={fixture.status === 'void'}>
	{#each rows as r, i (r.side)}
		{@const won = !!r.entry && r.entry.id === fixture.winner_entry_id}
		{@const lost = !!fixture.winner_entry_id && !won}
		<div class="flex h-8 items-center gap-2 px-3 {i ? 'border-t border-gray-100' : ''}">
			<span class="min-w-0 flex-1 truncate {won ? 'font-bold text-gray-950' : lost ? 'text-gray-400' : 'text-gray-800'}"
				class:italic={!r.entry} class:text-gray-400={!r.entry}>
				{r.entry?.display_name ?? (r.bye ? t('fixture.bye') : sourceLabel(r.side))}
			</span>
			{#if started && !bye}
				<span class="grid h-6 min-w-6 place-items-center rounded-md px-1.5 font-display text-[13px] font-extrabold tabular-nums
					{won ? 'bg-gray-950 text-gold-300' : 'bg-gray-100 text-gray-700'}">{r.score}</span>
			{:else if i === 0 && number && !bye}
				<span class="shrink-0 text-[11px] font-semibold text-gray-400 tabular-nums">{t('public.game', { n: number })}</span>
			{/if}
		</div>
	{/each}
	{#if table}
		<div class="flex h-6 items-center gap-1.5 border-t border-gray-100 bg-gray-50 px-3 text-[11px] font-semibold text-gray-500">
			{#if fixture.status === 'live'}<span class="h-1.5 w-1.5 animate-pulse rounded-full bg-red-500"></span>{/if}
			<span class="truncate">{table}</span>
		</div>
	{/if}
</svelte:element>
