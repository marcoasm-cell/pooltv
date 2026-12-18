<!--
  Substitutions of a team tournament, in one sheet: for each team match on or
  about to start, who plays. With a lineup (positions and bench), a position's
  player is swapped for one of the bench, for its next games; without one, the
  players of each game still to start are picked from the team's roster.
-->
<script lang="ts">
	import { api } from '../api.ts';
	import { errorMessage, kindLabel, roundLabel } from '../format.ts';
	import { t } from '../i18n/index.svelte.ts';
	import type { Fixture, Match, PoolTable } from '../types.ts';
	import Sheet from './Sheet.svelte';

	type Side = 'home' | 'away';
	let { fixtures, tables, onchange, onclose }: {
		// The team matches on or ready to start
		fixtures: Fixture[];
		tables: PoolTable[];
		onchange: () => void;
		onclose: () => void;
	} = $props();

	const SIDES = ['home', 'away'] as const;
	let error = $state('');
	let busy = $state(false);

	async function run(fn: () => Promise<unknown>) {
		error = '';
		busy = true;
		try {
			await fn();
			onchange();
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}
	const substitute = (f: Fixture, side: Side, slot: number, playerId: string) =>
		playerId && run(() => api(`/fixtures/${f.id}/substitute`, { body: { side, slot, player_id: Number(playerId) } }));
	const pick = (m: Match, side: Side, index: number, playerId: string) => {
		const ids = { home: m.home.players.map((p) => p.id), away: m.away.players.map((p) => p.id) };
		ids[side][index] = Number(playerId);
		ids[side] = ids[side].filter(Boolean);
		return run(() => api(`/matches/${m.id}/lineup`, { method: 'PUT', body: ids }));
	};
	const tableName = (id: number | null) => (id && tables.find((x) => x.id === id)?.name) || '';
	const liveOf = (f: Fixture) => (f.matches ?? []).find((m) => m.status === 'live');
</script>

<Sheet title={t('score.subsTitle')} {onclose}>
	{#if error}<p class="alert-error mb-3">{error}</p>{/if}
	{#if !fixtures.length}
		<p class="rounded-xl border-2 border-dashed border-gray-200 px-4 py-6 text-center text-sm text-gray-500">{t('tournament.subs.none')}</p>
	{/if}

	<div class="space-y-6 pb-1">
		{#each fixtures as f (f.id)}
			{@const live = liveOf(f)}
			<section>
				<header class="mb-2">
					<h3 class="truncate font-bold">{f.home?.display_name ?? t('fixture.tbd')} {t('common.vs')} {f.away?.display_name ?? t('fixture.tbd')}</h3>
					<p class="flex items-center gap-1.5 text-xs text-gray-500">
						{#if live}<span class="h-1.5 w-1.5 rounded-full bg-red-500" aria-hidden="true"></span><span class="font-semibold text-red-600">{t('common.live')}</span>·{/if}
					</p>
				</header>

				{#if f.home?.lineup && f.away?.lineup}
					<!-- Positions and bench: the one who comes in plays the next games of that position -->
					<div class="grid gap-3 sm:grid-cols-2">
						{#each SIDES as side (side)}
							{@const lineup = f[side]?.lineup}
							<div class="min-w-0 rounded-xl p-3 ring-1 ring-gray-200">
								<p class="mb-2 truncate text-sm font-semibold">{f[side]?.display_name}</p>
								<ul class="space-y-2">
									{#each lineup?.slots ?? [] as slot, i (i)}
										{@const options = (lineup?.bench ?? []).filter((p) => p.reserve || p.starter_slot === i)}
										{@const inPlay = !!live?.[side].players.some((p) => p.id === slot.current.id)}
										<li class="flex items-center gap-2 text-sm">
											<span class="w-6 font-bold text-gray-400 tabular-nums">{i + 1}º</span>
											<span class="min-w-0 flex-1 truncate">
												{slot.current.display_name}
												{#if inPlay}<span class="text-xs font-semibold text-gold-700">· {t('score.subsInPlay')}</span>{/if}
											</span>
											{#if options.length}
												<select class="field w-32! shrink-0 py-2! text-sm" value="" disabled={busy} aria-label={t('fixture.substitute')}
													onchange={(e) => substitute(f, side, i, e.currentTarget.value)}>
													<option value="">{t('score.subsSwap')}</option>
													{#each options as p (p.id)}<option value={p.id}>{p.display_name}</option>{/each}
												</select>
											{/if}
										</li>
									{/each}
								</ul>
								{#if !lineup?.bench.length}<p class="mt-2 text-xs text-gray-500">{t('score.subsNoBench')}</p>{/if}
							</div>
						{/each}
					</div>
				{:else}
					<!-- No lineup: who plays each game, picked from the roster until it starts -->
					<ul class="divide-y divide-gray-100 rounded-xl ring-1 ring-gray-200">
						{#each f.matches ?? [] as m (m.id)}
							<li class="px-3 py-3">
								<p class="mb-2 flex items-center gap-2 text-xs">
									<span class="eyebrow text-[11px]! text-gray-500!">{t('fixture.rubber', { n: m.rubber_number ?? '', kind: kindLabel(m.kind) })}</span>
									{#if m.status === 'live'}<span class="badge badge-live px-1.5! py-0! text-[10px]!">{t('common.live')}</span>{/if}
									{#if m.status === 'finished'}<span class="font-semibold tracking-wider text-gray-400 uppercase">{t('common.final')}</span>{/if}
								</p>
								{#if m.status === 'scheduled'}
									<div class="grid grid-cols-2 gap-2">
										{#each SIDES as side (side)}
											<div class="min-w-0 space-y-1">
												{#each Array(m.kind === 'doubles' ? 2 : 1) as _, i (i)}
													<select class="field py-2! text-sm" value={m[side].players[i]?.id ?? ''} disabled={busy} aria-label={t('fixture.pickPlayer')}
														onchange={(e) => pick(m, side, i, e.currentTarget.value)}>
														<option value="">{t('fixture.pickPlayer')}</option>
														{#each f[side]?.team?.roster ?? [] as p (p.id)}<option value={p.id}>{p.display_name}</option>{/each}
													</select>
												{/each}
											</div>
										{/each}
									</div>
								{:else}
									<div class="flex items-center gap-2 text-sm">
										<span class="min-w-0 flex-1 truncate">{m.home.name}</span>
										<b class="shrink-0 rounded-md bg-gray-950 px-2 py-0.5 font-display text-white tabular-nums">{m.home.score}–{m.away.score}</b>
										<span class="min-w-0 flex-1 truncate text-right">{m.away.name}</span>
									</div>
								{/if}
							</li>
						{/each}
					</ul>
				{/if}
			</section>
		{/each}
	</div>
</Sheet>
