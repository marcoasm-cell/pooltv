<!--
  Everything about one fixture of a tournament, in a sheet opened by tapping its
  card: its games (score, table, referee link, results set by hand), the team
  lineups, walkovers, the decider of a tied team match, the first-round swap and
  the game sheet. Controls at full size, for a thumb.
-->
<script lang="ts">
	import { untrack } from 'svelte';
	import { api } from '../api.ts';
	import { errorMessage, kindLabel, roundLabel } from '../format.ts';
	import { t } from '../i18n/index.svelte.ts';
	import { session } from '../session.svelte.ts';
	import type { Entry, Fixture, Match, PoolTable, Tournament } from '../types.ts';
	import { downloadSheet } from '../sheet/index.ts';
	import Sheet from './Sheet.svelte';
	import { withFrom } from '../back.ts';

	type Side = 'home' | 'away';
	let { fixture, matchId = null, tournament, tables, from, onchange, onclose, swappable = false, onswap }: {
		fixture: Fixture;
		// Only this game of the fixture (a game of a team match), without the rest of the fixture
		matchId?: number | null;
		// The page it is on, for the ← of the table it links to
		from: string;
		tournament: Tournament;
		tables: PoolTable[];
		onchange: () => void;
		onclose: () => void;
		// First-round draw fix: picks this side, to swap with another
		swappable?: boolean;
		onswap?: (side: Side) => void;
	} = $props();

	const SIDES = ['home', 'away'] as const;
	let error = $state('');
	let busy = $state(false);
	const open = $derived(fixture.status === 'ready' || fixture.status === 'live');
	const team = $derived(tournament.kind === 'team');
	const scored = $derived(fixture.status !== 'pending' && fixture.status !== 'void');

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

	const assign = (m: Match, tableId: string) =>
		run(() => api(`/matches/${m.id}/assign`, { body: { pool_table_id: tableId || null } }));
	const lineup = (m: Match, side: Side, index: number, playerId: string) => {
		const ids = { home: m.home.players.map((p) => p.id), away: m.away.players.map((p) => p.id) };
		ids[side][index] = Number(playerId);
		ids[side] = ids[side].filter(Boolean);
		return run(() => api(`/matches/${m.id}/lineup`, { method: 'PUT', body: ids }));
	};
	const walkover = (side: Side) =>
		confirm(t('fixture.confirmWalkover', { name: fixture[side]?.display_name ?? '' })) &&
		run(() => api(`/fixtures/${fixture.id}/walkover`, { body: { winner_side: side } }));
	// Standalone team matches change players through substitutions only
	const hasLineup = $derived(!!fixture.home?.lineup);
	const substitute = (side: Side, slot: number, playerId: string) =>
		playerId && run(() => api(`/fixtures/${fixture.id}/substitute`, { body: { side, slot, player_id: Number(playerId) } }));
	const decider = () => run(() => api(`/fixtures/${fixture.id}/add_rubber`, { body: { kind: 'singles' } }));

	function slotName(entry: Entry | null, bye: boolean) {
		return entry?.display_name ?? (bye ? t('fixture.bye') : t('fixture.tbd'));
	}
	const tableName = (id: number | null) => (id && tables.find((x) => x.id === id)?.name) || '';
	// Managers run the table from its management page, the others score on the scoring screen
	const tableHref = (id: number) => withFrom(session.canManage ? `/tables/${id}` : `/score/${id}`, from);
	const hasSheet = $derived(fixture.status === 'finished' && !fixture.home_bye && !fixture.away_bye && (fixture.matches?.length ?? 1) > 0);
	const sheet = () =>
		run(async () => {
			const f = fixture.matches ? fixture : await api<Fixture>(`/fixtures/${fixture.id}`);
			if (team) await downloadSheet({ team: true, fixture: f, tournamentName: tournament.name, winCondition: tournament.team_win_condition });
			else if (f.matches?.[0]) await downloadSheet({ match: { ...f.matches[0], tournament: { id: tournament.id, name: tournament.name, kind: tournament.kind, format: tournament.format }, round_label: f.round_label } });
		});

	// Results set by hand (admins): a game played away from the scoreboard or a
	// result corrected afterwards, also changing who played it (a substitution)
	const canEdit = $derived(session.canManage && !tournament.ended_early);
	type Edit = { id: number; home: number | null; away: number | null; players: Record<Side, string[]> };
	let edit = $state<Edit | null>(null);
	const startEdit = (m: Match) =>
		(edit = {
			id: m.id,
			home: m.status === 'scheduled' ? null : m.home.score,
			away: m.status === 'scheduled' ? null : m.away.score,
			players: {
				home: Array.from({ length: m.kind === 'doubles' ? 2 : 1 }, (_, i) => String(m.home.players[i]?.id ?? '')),
				away: Array.from({ length: m.kind === 'doubles' ? 2 : 1 }, (_, i) => String(m.away.players[i]?.id ?? ''))
			}
		});
	const saveEdit = (m: Match) => {
		const e = edit!;
		const body: Record<string, unknown> = { home_score: e.home, away_score: e.away };
		// Individual tournaments always play the entry's player
		if (team) for (const side of SIDES) body[side] = e.players[side].filter(Boolean).map(Number);
		if (m.status === 'live' && !confirm(t('fixture.confirmResultLive'))) return;
		return run(async () => {
			await api(`/matches/${m.id}/result`, { method: 'PUT', body });
			edit = null;
		});
	};
	// The game goes back to scheduled, to be played again
	const clearResult = (m: Match) =>
		confirm(t(m.status === 'live' ? 'fixture.confirmClearLive' : 'fixture.confirmClear')) &&
		run(async () => {
			await api(`/matches/${m.id}/result`, { method: 'DELETE' });
			edit = null;
		});
	const tied = $derived(team && fixture.status === 'live' && (fixture.matches ?? []).every((m) => m.status === 'finished') && fixture.home_score === fixture.away_score);
	// One game only: its players as the title, its number and kind above
	const single = $derived(matchId !== null);
	const only = $derived(single ? ((fixture.matches ?? []).find((m) => m.id === matchId) ?? null) : null);
	const shown = $derived(single ? (only ? [only] : []) : (fixture.matches ?? []));
	const sideName = (m: Match, side: Side) => m[side].players.map((p) => p.display_name).join(' / ') || m[side].name || t('fixture.tbd');
	const title = $derived(
		only
			? `${sideName(only, 'home')} ${t('common.vs')} ${sideName(only, 'away')}`
			: `${slotName(fixture.home, fixture.home_bye)} ${t('common.vs')} ${slotName(fixture.away, fixture.away_bye)}`
	);
	const subtitle = $derived(only ? t('fixture.rubber', { n: only.rubber_number ?? '', kind: kindLabel(only.kind) }) : roundLabel(fixture.round_label));
	// A finished game opens on its result, ready to correct
	let opened = false;
	$effect(() => {
		if (opened || !only) return;
		opened = true;
		if (canEdit && only.status === 'finished') untrack(() => startEdit(only));
	});
</script>

<Sheet {title} {subtitle} {onclose}>
	<!-- The two sides and the fixture's score -->
	{#if !single}
	<div class="overflow-hidden rounded-xl ring-1 ring-gray-200">
		{#each [['home', fixture.home, fixture.home_bye, fixture.home_score], ['away', fixture.away, fixture.away_bye, fixture.away_score]] as const as [side, entry, bye, score] (side)}
			{@const won = !!entry && entry.id === fixture.winner_entry_id}
			<div class="flex items-center gap-3 px-4 py-3 {side === 'away' ? 'border-t border-gray-100' : ''}">
				<span class="min-w-0 flex-1 truncate {won ? 'font-bold text-gray-950' : 'font-medium'}" class:text-gray-400={!entry}>{slotName(entry, bye)}</span>
				{#if scored}
					<span class="grid h-8 min-w-8 place-items-center rounded-lg px-2 font-display text-lg font-extrabold tabular-nums {won ? 'bg-black text-gold-300' : 'bg-gray-100'}">{score}</span>
				{/if}
			</div>
		{/each}
	</div>
	{/if}
	{#if error}<p class="alert-error {single ? 'mb-3' : 'mt-3'}">{error}</p>{/if}

	<!-- Team match with a lineup: who is on, and the substitutions -->
	{#if open && hasLineup && !single}
		<div class="mt-5 space-y-4">
			{#each SIDES as side (side)}
				{@const lineup = fixture[side]?.lineup}
				<div>
					<h3 class="eyebrow mb-2 truncate">{t('fixture.lineup', { name: fixture[side]?.display_name ?? '' })}</h3>
					<ul class="divide-y divide-gray-100 rounded-xl ring-1 ring-gray-200">
						{#each lineup?.slots ?? [] as slot, i (i)}
							{@const options = (lineup?.bench ?? []).filter((p) => p.reserve || p.starter_slot === i)}
							<li class="flex items-center gap-2 px-3 py-2 text-sm">
								<span class="w-6 font-bold text-gray-400 tabular-nums">{i + 1}º</span>
								<span class="min-w-0 flex-1 truncate">
									{slot.current.display_name}
									{#if slot.current.id !== slot.starter.id}<span class="block truncate text-xs text-gold-700">{t('fixture.replacing', { name: slot.starter.display_name })}</span>{/if}
								</span>
								{#if options.length && session.canManage}
									<select class="field w-36! shrink-0 py-2! text-sm" value="" disabled={busy} onchange={(e) => substitute(side, i, e.currentTarget.value)} aria-label={t('fixture.substitute')}>
										<option value="">{t('fixture.sub')}</option>
										{#each options as p (p.id)}<option value={p.id}>{p.display_name}</option>{/each}
									</select>
								{/if}
							</li>
						{/each}
					</ul>
					{#if lineup?.bench.length}
						<p class="mt-1.5 text-xs text-gray-500">{t('fixture.bench', { list: lineup.bench.map((p) => p.display_name + (p.reserve ? '' : t('fixture.onlyPosition', { n: (p.starter_slot ?? 0) + 1 }))).join(', ') })}</p>
					{/if}
				</div>
			{/each}
		</div>
	{/if}

	<!-- The games: score, where, and what can be done with each -->
	{#if shown.length}
		{#if !single}<h3 class="eyebrow mt-5 mb-2">{team ? t('fixture.games') : t('fixture.game')}</h3>{/if}
		<div class="space-y-3">
			{#each shown as m (m.id)}
				<div class="rounded-xl p-3 ring-1 {m.status === 'live' ? 'ring-red-300' : 'ring-gray-200'}">
					{#if team && !single}<p class="eyebrow mb-2 text-[11px]! text-gray-500!">{t('fixture.rubber', { n: m.rubber_number ?? '', kind: kindLabel(m.kind) })}</p>{/if}

					{#if edit?.id === m.id}
						<form class="space-y-2" onsubmit={(e) => (e.preventDefault(), saveEdit(m))}>
							{#each SIDES as side (side)}
								<div class="flex items-center gap-2">
									{#if team}
										<!-- Who played: changing a player here is a substitution in this game only -->
										<div class="min-w-0 flex-1 space-y-1">
											{#each edit.players[side] as _, i (i)}
												<select class="field py-2! text-sm" bind:value={edit.players[side][i]} aria-label={t('fixture.pickPlayer')}>
													<option value="">{t('fixture.pickPlayer')}</option>
													{#each fixture[side]?.team?.roster ?? [] as p (p.id)}<option value={String(p.id)}>{p.display_name}</option>{/each}
												</select>
											{/each}
										</div>
									{:else}
										<span class="min-w-0 flex-1 truncate font-medium">{fixture[side]?.display_name ?? ''}</span>
									{/if}
									<input class="field w-20! shrink-0 text-center text-lg font-bold tabular-nums" type="number" inputmode="numeric" min="0" step="1" required
										bind:value={edit[side]} aria-label={t('fixture.scoreOf', { name: fixture[side]?.display_name ?? '' })} />
								</div>
							{/each}
							<div class="flex flex-wrap items-center gap-2 pt-1">
								{#if m.status !== 'scheduled'}
									<button type="button" class="btn btn-ghost btn-sm text-red-600! sm:mr-auto" title={t('fixture.clearResultTitle')} disabled={busy} onclick={() => clearResult(m)}>{t('fixture.clearResult')}</button>
								{/if}
								<button type="button" class="btn btn-ghost btn-sm max-sm:flex-1 max-sm:justify-center" onclick={() => (edit = null)}>{t('common.cancel')}</button>
								<button class="btn btn-primary btn-sm max-sm:flex-1 max-sm:justify-center" disabled={busy}>{t('fixture.saveResult')}</button>
							</div>
						</form>
					{:else if team && m.status === 'scheduled' && !hasLineup && session.canManage}
						<!-- Who plays this game -->
						<div class="grid grid-cols-2 gap-2">
							{#each SIDES as side (side)}
								<div class="space-y-1">
									{#each Array(m.kind === 'doubles' ? 2 : 1) as _, i (i)}
										<select class="field py-2! text-sm" value={m[side].players[i]?.id ?? ''} disabled={busy} aria-label={t('fixture.pickPlayer')}
											onchange={(e) => lineup(m, side, i, e.currentTarget.value)}>
											<option value="">{t('fixture.pickPlayer')}</option>
											{#each fixture[side]?.team?.roster ?? [] as p (p.id)}<option value={p.id}>{p.display_name}</option>{/each}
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
						<p class="mt-1.5 flex items-center gap-2 text-xs">
							{#if m.status === 'live'}
								<span class="badge badge-live px-1.5! py-0! text-[10px]!">{t('common.live')}</span>
								{#if m.pool_table_id}<span class="text-gray-500">{tableName(m.pool_table_id)}</span>{/if}
							{:else if m.status === 'finished'}
								<span class="font-semibold tracking-wider text-gray-400 uppercase">{t('common.final')}</span>
							{:else}
								<span class="text-gray-500">{tableName(m.pool_table_id) || t('fixture.noTable')}</span>
							{/if}
						</p>
					{/if}

					{#if edit?.id !== m.id}
						<div class="mt-3 flex items-center gap-2 empty:hidden">
							{#if m.status === 'scheduled' && session.canManage}
								<select class="field w-auto! min-w-0 flex-1 py-2! text-sm" value={m.pool_table_id ?? ''} disabled={busy} aria-label={t('tournament.tables')}
									onchange={(e) => assign(m, e.currentTarget.value)}>
									<option value="">{t('fixture.noTable')}</option>
									{#each tables as x (x.id)}<option value={x.id}>{x.name}</option>{/each}
								</select>
							{:else if m.status === 'live' && m.pool_table_id}
								<a class="btn btn-ghost btn-sm min-w-0 flex-1 justify-center py-2.5" href={tableHref(m.pool_table_id)}>
									<span class="truncate">{t('fixture.referee', { table: tableName(m.pool_table_id) })}</span> ↗
								</a>
							{/if}
							{#if canEdit}
								<button class="btn btn-ghost btn-sm shrink-0 py-2.5" title={t('fixture.editResult')} onclick={() => startEdit(m)}>✎ {t('fixture.edit')}</button>
							{/if}
						</div>
					{/if}
				</div>
			{/each}
		</div>
	{/if}

	{#if tied && session.canManage && !single}
		<button class="btn btn-gold mt-4 w-full justify-center py-3" disabled={busy} onclick={decider}>{t('fixture.decider')}</button>
	{/if}

	<!-- Less common: a walkover, a swap of the draw, the game sheet -->
	{#if !single && ((open && session.canManage) || swappable || hasSheet)}
		<div class="mt-5 space-y-2 border-t border-gray-100 pt-4 pb-1">
			{#if open && session.canManage}
				<p class="eyebrow">{t('fixture.walkoverTitle')}</p>
				<div class="grid grid-cols-2 gap-2">
					{#each SIDES as side (side)}
						<button class="btn btn-ghost min-w-0 justify-center py-2.5 text-sm" disabled={busy || !fixture[side]} onclick={() => walkover(side)}>
							<span class="truncate">{t('fixture.walkoverFor', { name: fixture[side]?.display_name ?? '' })}</span>
						</button>
					{/each}
				</div>
			{/if}
			{#if swappable}
				<p class="eyebrow pt-2">{t('fixture.swap')}</p>
				<div class="grid grid-cols-2 gap-2">
					{#each SIDES as side (side)}
						<button class="btn btn-ghost min-w-0 justify-center py-2.5 text-sm" onclick={() => onswap?.(side)}>
							<span class="truncate">⇄ {slotName(fixture[side], fixture[`${side}_bye`])}</span>
						</button>
					{/each}
				</div>
			{/if}
			{#if hasSheet}
				<button class="btn btn-ghost w-full justify-center py-2.5 text-sm" disabled={busy} onclick={sheet}>↓ {t('score.sheet')}</button>
			{/if}
		</div>
	{/if}
</Sheet>
