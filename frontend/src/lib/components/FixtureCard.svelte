<!--
  A fixture in the bracket, at a glance: who, the score and where it stands
  (live on a table, waiting for one). Tapping it opens its sheet (FixtureSheet),
  where everything about it is done. While a first-round swap is being picked,
  the sides of the fixtures that can still swap are the targets instead.
-->
<script lang="ts">
	import { t } from '../i18n/index.svelte.ts';
	import type { Entry, Fixture, PoolTable, Tournament } from '../types.ts';

	let { fixture, tournament, tables, onopen, swappable = false, picked = null, picking = false, onpick }: {
		fixture: Fixture;
		tournament: Tournament;
		tables: PoolTable[];
		onopen: () => void;
		swappable?: boolean;
		picked?: 'home' | 'away' | null;
		picking?: boolean;
		onpick?: (side: 'home' | 'away') => void;
	} = $props();

	const team = $derived(tournament.kind === 'team');
	const slotName = (entry: Entry | null, bye: boolean) => entry?.display_name ?? (bye ? t('fixture.bye') : t('fixture.tbd'));
	const tableName = (id: number | null) => (id && tables.find((x) => x.id === id)?.name) || '';
	const scored = $derived(fixture.status !== 'pending' && fixture.status !== 'void');
	const swapping = $derived(picking && swappable);

	// One line on where it stands: live on a table, or the table it waits for
	const status = $derived.by(() => {
		const games = fixture.matches ?? [];
		const live = games.find((m) => m.status === 'live');
		const next = games.find((m) => m.status === 'scheduled');
		const where = (live ?? next)?.pool_table_id ?? null;
		const rubber = team && games.length > 1 && (live ?? next)?.rubber_number ? t('fixture.rubberOf', { n: (live ?? next)!.rubber_number!, total: games.length }) : '';
		if (fixture.status === 'live' || live) return { live: !!live, text: [tableName(where) || (live ? '' : t('fixture.noTable')), rubber].filter(Boolean).join(' · ') };
		if (fixture.status === 'ready') return { live: false, text: tableName(where) || t('fixture.noTable') };
		return null;
	});
</script>

{#snippet sides(asButtons: boolean)}
	{#each [['home', fixture.home, fixture.home_bye, fixture.home_score], ['away', fixture.away, fixture.away_bye, fixture.away_score]] as const as [side, entry, bye, score] (side)}
		{@const won = !!entry && entry.id === fixture.winner_entry_id}
		{@const cls = `flex w-full items-center gap-2 px-3 py-2.5 text-left ${side === 'away' ? 'border-t border-gray-100' : ''} ${picked === side ? 'bg-gold-100/50' : ''}`}
		{#snippet row()}
			<span class="min-w-0 flex-1 truncate {won ? 'font-bold text-gray-950' : ''}" class:text-gray-400={!entry}>{slotName(entry, bye)}</span>
			{#if scored}<span class="grid h-6 min-w-6 place-items-center rounded-md px-1.5 font-display font-extrabold tabular-nums {won ? 'bg-black text-gold-300' : 'bg-gray-100'}">{score}</span>{/if}
			{#if asButtons}<span class="text-xs font-semibold {picked === side ? 'text-gold-600' : 'text-gray-500'}" aria-hidden="true">⇄</span>{/if}
		{/snippet}
		{#if asButtons}
			{@const title = picked === side ? t('fixture.swapCancel') : t('fixture.swapWith', { name: slotName(entry, bye) })}
			<button type="button" class="{cls} transition hover:bg-gold-100/40" {title} aria-pressed={picked === side} onclick={() => onpick?.(side)}>{@render row()}</button>
		{:else}
			<div class={cls}>{@render row()}</div>
		{/if}
	{/each}
{/snippet}

{#if swapping}
	<div class="card overflow-hidden text-sm ring-2 ring-gold-300">{@render sides(true)}</div>
{:else}
	<button type="button" class="card block w-full overflow-hidden text-left text-sm transition hover:shadow-md active:scale-[0.99]"
		class:opacity-50={fixture.status === 'void' || picking} class:live={fixture.status === 'live'} onclick={onopen}>
		{@render sides(false)}
		{#if status}
			<span class="flex items-center gap-1.5 border-t border-gray-100 bg-gray-50 px-3 py-1.5 text-xs text-gray-500">
				{#if status.live}<span class="h-1.5 w-1.5 shrink-0 rounded-full bg-red-500"></span><span class="font-semibold text-gray-700">{t('common.live')}</span>{#if status.text}·{/if}{/if}
				<span class="min-w-0 flex-1 truncate">{status.text}</span>
				<span class="text-gray-400" aria-hidden="true">›</span>
			</span>
		{/if}
	</button>
{/if}

<style>
	.live {
		border-color: var(--color-red-300);
		box-shadow: 0 0 0 3px rgb(192 57 43 / 0.12);
	}
</style>
