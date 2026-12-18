<!--
  Tournament tree of one bracket (winners, losers or grand final): a column per round, fixtures
  spread so each sits level with the two it comes from, joined by lines.
  Phones: the rounds slide sideways one at a time (the next one peeking in), with the round's
  name and arrows above.
-->
<script lang="ts">
	import { roundLabel } from '../format.ts';
	import { t } from '../i18n/index.svelte.ts';
	import type { Fixture, PublicTable } from '../types.ts';
	import type { SlotSource } from './bracketInfo.ts';
	import FixtureBox from './FixtureBox.svelte';

	type Props = {
		fixtures: Fixture[];
		numbers?: Map<number, number>;
		sources?: Map<string, SlotSource>;
		tables?: PublicTable[];
	};
	let { fixtures, numbers, sources, tables = [] }: Props = $props();

	// Height of one fixture's cell in the first round (room for the table line); later rounds get twice, four times…
	const CELL = 100;

	const columns = $derived.by(() => {
		const byRound = new Map<number, Fixture[]>();
		for (const f of fixtures) byRound.set(f.round, [...(byRound.get(f.round) ?? []), f]);
		return [...byRound.entries()].sort(([a], [b]) => a - b).map(([, fs]) => fs.sort((a, b) => a.position - b.position));
	});
	const tallest = $derived(Math.max(1, ...columns.map((c) => c.length)));
	// Two fixtures feed one in the next round: pair them; same count: a straight line
	const paired = (i: number) => i < columns.length - 1 && columns[i + 1].length * 2 === columns[i].length;
	const groups = (col: Fixture[], pair: boolean) =>
		pair ? Array.from({ length: col.length / 2 }, (_, k) => col.slice(k * 2, k * 2 + 2)) : col.map((f) => [f]);

	// Phones: the round in view, followed as the tree is slid
	let scroller = $state<HTMLElement>();
	let current = $state(0);
	function onscroll() {
		if (!scroller) return;
		const cols = [...scroller.querySelectorAll<HTMLElement>('[data-col]')];
		const left = scroller.scrollLeft;
		current = Math.max(0, cols.findLastIndex((c) => c.offsetLeft - cols[0].offsetLeft <= left + 8));
	}
	function go(i: number) {
		const col = scroller?.querySelectorAll<HTMLElement>('[data-col]')[i];
		if (!scroller || !col) return;
		scroller.scrollTo({ left: col.offsetLeft - scroller.querySelectorAll<HTMLElement>('[data-col]')[0].offsetLeft, behavior: 'smooth' });
	}
</script>

{#if columns.length > 1}
	<!-- Phones: which round, and the way to the others -->
	<div class="mb-2 flex items-center gap-2 sm:hidden">
		<button class="grid h-9 w-9 shrink-0 place-items-center rounded-full ring-1 ring-gray-200 disabled:opacity-30" disabled={current === 0}
			onclick={() => go(current - 1)} aria-label={t('public.prevRound')}>‹</button>
		<span class="min-w-0 flex-1 truncate text-center text-sm font-semibold">
			{roundLabel(columns[current][0].round_label)} <span class="font-normal text-gray-400">· {current + 1}/{columns.length}</span>
		</span>
		<button class="grid h-9 w-9 shrink-0 place-items-center rounded-full ring-1 ring-gray-200 disabled:opacity-30" disabled={current === columns.length - 1}
			onclick={() => go(current + 1)} aria-label={t('public.nextRound')}>›</button>
	</div>
{/if}

<div class="relative">
	<div bind:this={scroller} {onscroll} class="-mx-4 snap-x snap-mandatory overflow-x-auto scroll-smooth px-4 pb-2 sm:snap-none">
		<div class="flex w-max gap-8">
			{#each columns as col, i (col[0].id)}
				<div data-col class="flex w-[72vw] max-w-64 flex-none snap-start scroll-ml-4 flex-col sm:w-56">
					<h3 class="eyebrow mb-2 truncate border-b border-gray-200 pb-2 max-sm:hidden">{roundLabel(col[0].round_label)}</h3>
					<div class="flex flex-col" style:height="{tallest * CELL}px">
						{#each groups(col, paired(i)) as group (group[0].id)}
							<div class="relative flex flex-1 flex-col" class:join={group.length === 2}>
								{#each group as f (f.id)}
									<div class="slot relative flex flex-1 items-center" class:out={i < columns.length - 1} class:in={i > 0}>
										<FixtureBox fixture={f} number={numbers?.get(f.id)} {sources} {tables} />
									</div>
								{/each}
							</div>
						{/each}
					</div>
				</div>
			{/each}
		</div>
	</div>
	{#if current < columns.length - 1}
		<!-- More rounds to the right -->
		<div class="pointer-events-none absolute inset-y-0 -right-4 w-10 bg-gradient-to-l from-[var(--color-gray-100)] sm:hidden"></div>
	{/if}
</div>

<style>
	/* Lines between rounds: a stub out of each fixture, a bar joining a pair, a stub into the next */
	.slot.out::after,
	.slot.in::before {
		content: '';
		position: absolute;
		top: 50%;
		width: 1rem;
		border-top: 1.5px solid var(--color-gray-300);
	}
	.slot.out::after {
		right: -1rem;
	}
	.slot.in::before {
		left: -1rem;
	}
	.join::after {
		content: '';
		position: absolute;
		right: -1rem;
		top: 25%;
		bottom: 25%;
		border-right: 1.5px solid var(--color-gray-300);
	}
</style>
