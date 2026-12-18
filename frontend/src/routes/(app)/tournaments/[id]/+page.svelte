<script lang="ts">
	import { goto } from '$app/navigation';
	import { SvelteSet } from 'svelte/reactivity';
	import { page } from '$app/state';
	import { api } from '#lib/api.ts';
	import FixtureCard from '#lib/components/FixtureCard.svelte';
	import TournamentRulesForm, { type RulesForm } from '#lib/components/TournamentRulesForm.svelte';
	import TournamentSteps from '#lib/components/TournamentSteps.svelte';
	import { errorMessage, formatLabel, kindLabel, roundLabel } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { live } from '#lib/live.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import type { Entry, Fixture, Player, PoolTable, Team, Tournament } from '#lib/types.ts';
	import { downloadTournamentSheets, sheetFixtures } from '#lib/sheet/index.ts';
	import { tournamentPageUrl } from '#lib/public/links.ts';

	const id = $derived(Number(page.params.id));
	let tour = $state<Tournament | null>(null);
	let tables = $state<PoolTable[]>([]);
	let players = $state<Player[]>([]);
	let teams = $state<Team[]>([]);
	let error = $state('');

	// One load at a time: a load asked for while one runs happens once after it
	let loading: Promise<void> | null = null;
	let again = false;
	function load(): Promise<void> {
		if (loading) {
			again = true;
			return loading;
		}
		loading = fetchTournament().finally(() => {
			loading = null;
			if (again) {
				again = false;
				load();
			}
		});
		return loading;
	}

	async function fetchTournament() {
		tour = await api<Tournament>(`/tournaments/${id}`);
		if (tour.kind === 'team') {
			// Rosters for the lineup pickers, fetched once rather than on every live update
			if (!teams.length) teams = await api<Team[]>('/teams');
			const rosters = new Map(teams.map((x) => [x.id, x.roster]));
			for (const e of tour.entries ?? []) if (e.team) e.team.roster = rosters.get(e.team.id);
			for (const f of tour.fixtures ?? [])
				for (const e of [f.home, f.away]) if (e?.team) e.team.roster = rosters.get(e.team.id);
		}
	}

	$effect(() => {
		load();
		api<PoolTable[]>('/pool_tables').then((x) => (tables = x));
		api<Player[]>('/players').then((x) => (players = x));
		let timer: ReturnType<typeof setTimeout>;
		return live.on((msg) => {
			const mine = (msg.type === 'fixture' && msg.fixture.tournament_id === id) || (msg.type === 'match' && msg.match.tournament?.id === id);
			if (!mine) return;
			// A result can touch many fixtures at once; reload once
			clearTimeout(timer);
			timer = setTimeout(load, 150);
		}, load);
	});

	async function run(fn: () => Promise<unknown>) {
		error = '';
		try {
			await fn();
			await load();
		} catch (e) {
			error = errorMessage(e);
		}
	}

	// Entries change only the list, so it is updated in place instead of
	// fetching the whole tournament again
	const bySeed = (a: Entry, b: Entry) => (a.seed ?? Infinity) - (b.seed ?? Infinity) || a.id - b.id;
	async function editEntries(fn: (entries: Entry[]) => Promise<void>) {
		error = '';
		try {
			await fn(tour!.entries!);
			tour!.entries!.sort(bySeed);
			// The server clears the draw on any entry or seed change
			for (const e of tour!.entries!) e.draw_position = null;
		} catch (e) {
			error = errorMessage(e);
		}
	}
	// Ids being added, so a double click does not send the same one twice
	const adding = new SvelteSet<number>();
	const addEntry = (value: number) => {
		if (adding.has(value)) return;
		adding.add(value);
		const body = tour!.kind === 'team' ? { team_id: value } : { player_id: value };
		return editEntries(async (entries) => {
			const entry = await api<Entry>(`/tournaments/${id}/entries`, { body });
			if (entry.team) entry.team.roster = teams.find((x) => x.id === entry.team!.id)?.roster;
			entries.push(entry);
		}).finally(() => adding.delete(value));
	};
	const seed = (entryId: number, value: string) =>
		editEntries(async (entries) => {
			const entry = await api<Entry>(`/tournaments/${id}/entries/${entryId}`, { method: 'PATCH', body: { seed: value || null } });
			const i = entries.findIndex((e) => e.id === entryId);
			if (i >= 0) entries[i] = { ...entries[i], seed: entry.seed };
		});
	const removeEntry = (entryId: number) =>
		editEntries(async (entries) => {
			await api(`/tournaments/${id}/entries/${entryId}`, { method: 'DELETE' });
			const i = entries.findIndex((e) => e.id === entryId);
			if (i >= 0) entries.splice(i, 1);
		});
	const start = () => run(() => api(`/tournaments/${id}/start`, { method: 'POST' }));
	const reset = () =>
		confirm(t('tournament.confirmReset')) && run(() => api(`/tournaments/${id}/reset`, { method: 'POST' }));
	const endEarly = () =>
		confirm(t('dashboard.confirmEndTournament', { name: tour!.name })) &&
		run(() => api(`/tournaments/${id}/end_early`, { method: 'POST' }));
	// Tables the games are dealt to; changing them gives a table to unassigned games
	const toggleTable = (tableId: number) => {
		const ids = tour!.pool_table_ids ?? [];
		const next = ids.includes(tableId) ? ids.filter((x) => x !== tableId) : [...ids, tableId];
		run(() => api(`/tournaments/${id}`, { method: 'PATCH', body: { pool_table_ids: next } }));
	};
	const toggleShowPlayerNames = () =>
		run(() => api(`/tournaments/${id}`, { method: 'PATCH', body: { show_player_names: !tour!.show_player_names } }));
	const archive = () => run(() => api(`/tournaments/${id}/archive`, { method: 'POST' }));
	const unarchive = () => run(() => api(`/tournaments/${id}/unarchive`, { method: 'POST' }));
	const remove = async () => {
		if (!confirm(t('tournament.confirmDelete'))) return;
		await api(`/tournaments/${id}`, { method: 'DELETE' });
		goto('/tournaments');
	};

	// Games of a team match, counted by kind: "16 × Individual", "4 × Individual, 1 × Pares"
	const teamFormat = $derived.by(() => {
		const counts = new Map<string, number>();
		for (const k of tour?.team_match_format ?? []) counts.set(k, (counts.get(k) ?? 0) + 1);
		return [...counts].map(([k, n]) => `${n} × ${kindLabel(k)}`).join(', ');
	});

	// Game sheets (PDF) of every fixture played so far
	const sheets = $derived(tour ? sheetFixtures(tour).length : 0);
	let sheetBusy = $state(false);
	async function downloadSheets() {
		sheetBusy = true;
		error = '';
		try {
			await downloadTournamentSheets(tour!);
		} catch (e) {
			error = errorMessage(e);
		} finally {
			sheetBusy = false;
		}
	}

	// Draw fix: first-round slots of an elimination bracket whose fixture was
	// not played yet (the server also checks what they fed)
	type Pick = { fixture: Fixture; side: 'home' | 'away' };
	let pick = $state<Pick | null>(null);
	const swappable = (f: Fixture) =>
		session.canManage &&
		tour?.status === 'running' &&
		(tour.format === 'single_elimination' || tour.format === 'double_elimination') &&
		f.bracket === 'winners' &&
		f.round === 1 &&
		(f.matches ?? []).every((m) => m.status === 'scheduled') &&
		(f.status === 'pending' || f.status === 'ready' || f.status === 'void' || f.home_bye || f.away_bye);
	function pickSlot(fixture: Fixture, side: 'home' | 'away') {
		const from = pick;
		if (!from) return (pick = { fixture, side });
		pick = null;
		if (from.fixture.id === fixture.id && from.side === side) return;
		run(() => api(`/fixtures/${from.fixture.id}/swap`, { body: { slot: from.side, other_fixture_id: fixture.id, other_slot: side } }));
	}
	const pickName = $derived(pick && (pick.fixture[pick.side]?.display_name ?? t('fixture.bye')));

	// Draw before the start (elimination only): position → entry, null = bye
	const elimination = $derived(tour?.format === 'single_elimination' || tour?.format === 'double_elimination');
	const drawPositions = $derived.by(() => {
		const entries = tour?.entries ?? [];
		if (!elimination || !entries.length || entries.some((e) => !e.draw_position)) return null;
		let size = 2;
		while (size < entries.length) size *= 2;
		const list: (Entry | null)[] = Array(size).fill(null);
		for (const e of entries) list[e.draw_position! - 1] = e;
		return list;
	});
	let drawPick = $state<number | null>(null);
	const makeDraw = () =>
		(!drawPositions || confirm(t('tournament.draw.confirmRedo'))) &&
		run(() => api(`/tournaments/${id}/draw`, { method: 'POST' })).then(() => (drawPick = null));
	const clearDraw = () => run(() => api(`/tournaments/${id}/clear_draw`, { method: 'POST' })).then(() => (drawPick = null));
	function pickPosition(position: number) {
		const from = drawPick;
		drawPick = from === null ? position : null;
		if (from !== null && from !== position)
			run(() => api(`/tournaments/${id}/swap_draw`, { body: { a: from, b: position } }));
	}

	// Bracket columns: one per bracket + round
	const columns = $derived.by(() => {
		const order = ['winners', 'losers', 'grand_final', 'group'];
		const map = new Map<string, Fixture[]>();
		for (const f of tour?.fixtures ?? []) {
			const key = `${order.indexOf(f.bracket)}-${String(f.round).padStart(3, '0')}`;
			map.set(key, [...(map.get(key) ?? []), f]);
		}
		return [...map.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([, fs]) => fs);
	});
	const available = $derived.by(() => {
		const taken = new Set((tour?.entries ?? []).map((e) => (tour?.kind === 'team' ? e.team?.id : e.player?.id)));
		return (tour?.kind === 'team' ? teams : players).filter((x) => !taken.has(x.id) && !adding.has(x.id));
	});
	// Search box of the "add" list
	let query = $state('');
	const fold = (v: string) => v.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
	const matching = $derived(query.trim() ? available.filter((x) => fold(x.name).includes(fold(query.trim()))) : available);
	// Start needs 2 entries (exactly 2 for a friendly)
	const entryCount = $derived(tour?.entries?.length ?? 0);
	const canStart = $derived(tour?.format === 'friendly' ? entryCount === 2 : entryCount >= 2);
	const startBlocked = $derived.by(() => {
		if (!tour || canStart) return '';
		const what = tour.kind === 'team' ? t('tournament.teams').toLowerCase() : t('tournament.players').toLowerCase();
		return tour.format === 'friendly' ? t('tournament.startNeedsExactly', { what }) : t('tournament.startNeeds', { what, n: 2 - entryCount });
	});
	// Enter in the search box adds the first match
	function addFirst(e: KeyboardEvent) {
		if (e.key !== 'Enter' || !matching.length) return;
		e.preventDefault();
		addEntry(matching[0].id);
		query = '';
	}

	// Pairings decided so far (byes and void ones left out)
	const progress = $derived.by(() => {
		const real = (tour?.fixtures ?? []).filter((f) => f.status !== 'void' && !f.home_bye && !f.away_bye);
		return { done: real.filter((f) => f.status === 'finished').length, total: real.length };
	});

	// Less used and destructive actions live in a "more" menu, away from the main one
	let menu = $state(false);
	const menuAct = (fn: () => unknown) => () => {
		menu = false;
		fn();
	};

	// Share the public page: the system share sheet where there is one, else copy the link
	let shared = $state(false);
	async function share() {
		const url = tournamentPageUrl(tour!.public_token);
		if (navigator.share) {
			menu = false;
			try {
				await navigator.share({ title: tour!.name, url });
			} catch {
				/* cancelled */
			}
			return;
		}
		try {
			await navigator.clipboard.writeText(url);
		} catch {
			window.open(url, '_blank');
			menu = false;
			return;
		}
		shared = true;
		setTimeout(() => ((shared = false), (menu = false)), 1200);
	}

	// The name can be changed at any time
	let renaming = $state(false);
	let newName = $state('');
	const startRename = () => {
		newName = tour!.name;
		renaming = true;
	};
	function saveName() {
		const name = newName.trim();
		renaming = false;
		if (name && name !== tour!.name) run(() => api(`/tournaments/${id}`, { method: 'PATCH', body: { name } }));
	}
	const focus = (el: HTMLInputElement) => {
		el.focus();
		el.select();
	};
	// Draft: its rules can still change (all but the tables, which have their own strip)
	let editingRules = $state(false);
	const rulesOf = (x: Tournament): RulesForm => ({
		name: x.name,
		kind: x.kind,
		format: x.format,
		game_type_id: x.game_type.id,
		target: x.target,
		grand_final_reset: x.grand_final_reset,
		team_match_format: x.team_match_format?.length ? [...x.team_match_format] : ['singles', 'singles', 'doubles', 'singles', 'singles'],
		team_win_condition: x.team_win_condition ?? 'rubbers',
		team_target: x.team_target ?? null,
		show_player_names: x.show_player_names,
		pool_table_ids: [...(x.pool_table_ids ?? [])]
	});
	async function saveRules(form: RulesForm) {
		await api(`/tournaments/${id}`, { method: 'PATCH', body: form });
		editingRules = false;
		await load();
	}
	const rulesSummary = $derived(
		tour
			? [
					tour.format === 'friendly' ? (tour.kind === 'team' ? t('public.teamMatch') : formatLabel('friendly')) : formatLabel(tour.format),
					tour.game_type.name,
					tour.game_type.scoring_mode === 'points' ? t('common.toPoints', { n: tour.target }) : t('common.raceTo', { n: tour.target }),
					tour.kind === 'team' ? t('tournaments.summaryRubbers', { n: tour.team_match_format.length }) : null,
					tour.format === 'double_elimination' && tour.grand_final_reset ? t('tournaments.gfResetShort') : null
				]
					.filter(Boolean)
					.join(' · ')
			: ''
	);

	// Where setting it up stands: rules (done once created), players, the draw (elimination), the start
	const steps = $derived([
		{ key: 'rules', label: t('tournaments.steps.rules'), done: true },
		{ key: 'players', label: tour?.kind === 'team' ? t('tournament.teams') : t('tournament.players'), done: canStart },
		...(elimination ? [{ key: 'draw', label: t('tournaments.steps.draw'), done: !!drawPositions }] : []),
		{ key: 'start', label: t('tournaments.steps.start'), done: false }
	]);

	// What starting gives: the bracket's size and byes, and how many games
	const plan = $derived.by(() => {
		const n = entryCount;
		if (!tour || n < 2) return null;
		let size = 2;
		while (size < n) size *= 2;
		const games =
			tour.format === 'single_elimination' ? n - 1
			: tour.format === 'double_elimination' ? 2 * n - 2
			: tour.format === 'round_robin' ? (n * (n - 1)) / 2
			: 1;
		const reset = tour.format === 'double_elimination' && tour.grand_final_reset;
		return { size: elimination ? size : null, byes: elimination ? size - n : 0, games, maxGames: reset ? games + 1 : games };
	});
	const statusStyle = { draft: 'bg-gray-100 text-gray-600 ring-gray-200', running: 'bg-white text-gray-700 ring-gray-200', finished: 'bg-white text-gray-600 ring-gray-200' };
</script>

<svelte:window onclick={() => (menu = false)} onkeydown={(e) => e.key === 'Escape' && (menu = false)} />

{#if tour}
	<header class="mb-8 flex flex-wrap items-end gap-x-6 gap-y-4">
		<div class="min-w-0 flex-1 basis-80">
			<a href="/tournaments" class="eyebrow mb-1 inline-block hover:underline">{t('tournament.back')}</a>
			{#if renaming}
				<input class="page-title -mx-2 w-full rounded-lg border border-gold-400 bg-white px-2 py-0.5 outline-none" bind:value={newName} use:focus
					aria-label={t('tournament.rename')} onblur={saveName}
					onkeydown={(e) => (e.key === 'Enter' ? e.currentTarget.blur() : e.key === 'Escape' && ((newName = tour!.name), (renaming = false)))} />
			{:else}
				<h1 class="page-title group flex items-baseline gap-2">
					<span class="min-w-0 break-words">{tour.name}</span>
					{#if session.canManage}
						<button class="shrink-0 rounded-md p-1 text-gray-300 transition group-hover:text-gray-500 hover:bg-gray-100 hover:text-gray-800!"
							onclick={startRename} title={t('tournament.rename')} aria-label={t('tournament.rename')}>
							<svg viewBox="0 0 24 24" class="h-4 w-4" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 20h4L19 9l-4-4L4 16v4ZM13.5 6.5l4 4" /></svg>
						</button>
					{/if}
				</h1>
			{/if}
			<div class="mt-3 flex flex-wrap items-center gap-1.5 text-xs">
				<span class="flex items-center gap-1.5 rounded-full px-2.5 py-1 font-semibold ring-1 {statusStyle[tour.status]}">
					{#if tour.status === 'running'}<span class="h-1.5 w-1.5 rounded-full bg-red-500"></span>{/if}<span class="inline-block first-letter:uppercase">{t(`status.${tour.status}`)}</span>
				</span>
				{#each [tour.game_type.name, tour.game_type.scoring_mode === 'points' ? t('tournament.toPoints', { n: tour.target }) : t('common.raceTo', { n: tour.target }), ...(tour.format === 'friendly' ? [] : [formatLabel(tour.format)]), ...(tour.kind === 'team' ? [t('tournament.teamsChip', { format: teamFormat })] : [])] as chip (chip)}
					<span class="rounded-full bg-white px-2.5 py-1 font-medium text-gray-600 ring-1 ring-gray-200">{chip}</span>
				{/each}
			</div>
			{#if tour.status !== 'draft' && progress.total}
				<div class="mt-4 flex max-w-sm items-center gap-3 text-xs text-gray-500">
					<div class="h-1.5 flex-1 overflow-hidden rounded-full bg-gray-200">
						<div class="h-full rounded-full bg-gold-400 transition-all" style:width="{(progress.done / progress.total) * 100}%"></div>
					</div>
					<span class="shrink-0 tabular-nums">{t('tournament.progress', progress)}</span>
				</div>
			{/if}
		</div>
		<div class="flex flex-wrap items-center gap-2">
			{#if sheets}
				<button class="btn btn-ghost btn-sm" disabled={sheetBusy} onclick={downloadSheets}>
					<svg viewBox="0 0 24 24" class="h-4 w-4" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 4v11m0 0-4-4m4 4 4-4M5 19h14" /></svg>
					{sheetBusy ? t('score.sheetBusy') : sheets === 1 ? t('score.sheet') : t('tournament.sheets', { n: sheets })}
				</button>
			{/if}
			{#if session.canManage}
				<div class="relative">
					<button class="btn btn-ghost btn-sm px-3!" aria-haspopup="menu" aria-expanded={menu} aria-label={t('tournament.more')} title={t('tournament.more')}
						onclick={(e) => (e.stopPropagation(), (menu = !menu))}>
						<svg viewBox="0 0 24 24" class="h-4 w-4" fill="currentColor" aria-hidden="true"><circle cx="5" cy="12" r="1.8" /><circle cx="12" cy="12" r="1.8" /><circle cx="19" cy="12" r="1.8" /></svg>
					</button>
					{#if menu}
						<div role="menu" tabindex="-1" class="absolute top-full right-0 z-20 mt-2 w-60 rounded-xl bg-white p-1.5 text-sm shadow-lg ring-1 ring-gray-200"
							onclick={(e) => e.stopPropagation()} onkeydown={() => {}}>
							<button role="menuitem" class="menu-item" onclick={share}>{shared ? t('tournament.shareCopied') : t('tournament.share')}</button>
							<button role="menuitem" class="menu-item" onclick={menuAct(startRename)}>{t('tournament.rename')}</button>
							{#if tour.archived_at}
								<button role="menuitem" class="menu-item" onclick={menuAct(unarchive)}>{t('tournament.unarchive')}</button>
							{:else if tour.status !== 'running'}
								<button role="menuitem" class="menu-item" onclick={menuAct(archive)}>{t('tournament.archive')}</button>
							{/if}
							{#if tour.status === 'running'}
								<button role="menuitem" class="menu-item" onclick={menuAct(endEarly)}>{t('tournament.end')}</button>
							{/if}
							<div class="my-1 border-t border-gray-100"></div>
							{#if tour.status === 'draft'}
								<button role="menuitem" class="menu-item text-red-600!" onclick={menuAct(remove)}>{t('tournament.delete')}</button>
							{:else}
								<button role="menuitem" class="menu-item text-red-600!" onclick={menuAct(reset)}>{t('tournament.reset')}</button>
							{/if}
						</div>
					{/if}
				</div>
			{/if}
		</div>
	</header>

	{#if tour.status === 'draft' && session.canManage}
		<TournamentSteps {steps} />
		{#if editingRules}
			<div class="mb-6">
				<TournamentRulesForm initial={rulesOf(tour)} submitLabel={t('tables.save')} onsubmit={saveRules}
					oncancel={() => (editingRules = false)} lockKind={entryCount > 0} showTables={false} />
			</div>
		{:else}
			<!-- The rules, still open to change until the start -->
			<section class="mb-6 flex flex-wrap items-center gap-x-4 gap-y-2 rounded-2xl bg-white px-5 py-3 ring-1 ring-gray-200">
				<span class="eyebrow">{t('tournaments.steps.rules')}</span>
				<span class="min-w-0 flex-1 text-sm text-gray-700">{rulesSummary}</span>
				<button class="btn btn-ghost btn-sm" onclick={() => (editingRules = true)}>{t('tables.edit')}</button>
			</section>
		{/if}
	{/if}

	{#if tour.archived_at}
		<p class="mb-6 rounded-xl bg-gray-100 px-4 py-2.5 text-sm text-gray-600 ring-1 ring-gray-200">{t('tournament.archivedNote')}</p>
	{/if}
	{#if error}<p class="alert-error mb-4">{error}</p>{/if}
	{#if tour.status !== 'finished' && (session.canManage || tour.pool_table_ids?.length)}
		{@const active = tables.filter((x) => x.active || tour!.pool_table_ids?.includes(x.id))}
		<section class="mb-6 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-2xl bg-white px-5 py-3 ring-1 ring-gray-200">
			<span class="eyebrow">{t('tournament.tables')}</span>
			<div class="flex flex-wrap gap-1.5">
				{#each active as x (x.id)}
					{@const on = tour.pool_table_ids?.includes(x.id)}
					{#if session.canManage}
						<button type="button" aria-pressed={on} onclick={() => toggleTable(x.id)}
							class="rounded-full border px-3 py-1 text-sm font-medium transition {on ? 'border-gold-400 bg-gold-100/50 text-gray-900' : 'border-gray-200 text-gray-500 hover:border-gray-300 hover:text-gray-800'}">
							{#if on}<span class="mr-1 text-gold-600">✓</span>{/if}{x.name}
						</button>
					{:else if on}
						<span class="rounded-full border border-gray-200 px-3 py-1 text-sm font-medium text-gray-700">{x.name}</span>
					{/if}
				{/each}
			</div>
			{#if session.canManage}
				<span class="text-xs text-gray-500 sm:ml-auto">{tour.pool_table_ids?.length ? t('tournament.tablesHintOn') : t('tournament.tablesHintOff')}</span>
			{/if}
		</section>
	{/if}
	{#if tour.kind === 'team' && session.canManage}
		<label class="mb-6 flex items-center gap-3 rounded-2xl bg-white px-5 py-3 ring-1 ring-gray-200">
			<input type="checkbox" checked={tour.show_player_names} onchange={toggleShowPlayerNames} />
			<span class="text-sm font-medium text-gray-800">{t('common.showPlayerNames')}</span>
			<span class="text-xs text-gray-500 sm:ml-auto">{t('common.showPlayerNamesHint')}</span>
		</label>
	{/if}
	{#if tour.ended_early}<p class="mb-4 text-sm text-gray-500">{t('tournament.endedEarly')}</p>{/if}

	{#if tour.winner}
		<div class="surface-dark mb-6 flex items-center gap-4 rounded-2xl px-6 py-5 text-white shadow-lg shadow-black/20">
			<span class="grid h-12 w-12 place-items-center rounded-full bg-gold-300 text-2xl">🏆</span>
			<div>
				<div class="text-xs font-bold tracking-widest text-gold-300 uppercase">{t('tournament.champion')}</div>
				<div class="font-display text-2xl font-extrabold">{tour.winner.name}</div>
			</div>
		</div>
	{/if}

	{#if tour.status === 'draft'}
		<section class="card grid overflow-hidden {session.canManage ? 'md:grid-cols-[3fr_2fr]' : ''}">
			<!-- Entrants, with an optional seed -->
			<div class="p-6">
				<div class="mb-1 flex items-center gap-2">
					<h2 class="text-lg">{tour.kind === 'team' ? t('tournament.teams') : t('tournament.players')}</h2>
					<span class="rounded-full bg-gray-100 px-2 py-0.5 text-xs font-semibold text-gray-600 tabular-nums">{entryCount}</span>
				</div>
				<p class="mb-4 text-xs text-gray-500">{entryCount ? t('tournament.seedHint') : '\u00a0'}</p>
				<ul class="divide-y divide-gray-100">
					{#each tour.entries ?? [] as e (e.id)}
						<li class="group flex items-center gap-3 py-1.5">
							<input class="seed" type="number" min="1" placeholder="–" title={t('tournament.seedTitle')} aria-label={t('tournament.seedTitle')}
								value={e.seed ?? ''} disabled={!session.canManage} onchange={(ev) => seed(e.id, ev.currentTarget.value)} />
							<span class="min-w-0 flex-1 truncate font-medium">{e.name}</span>
							{#if session.canManage}
								<button class="grid h-8 w-8 place-items-center rounded-full text-lg text-gray-400 transition hover:bg-red-50 hover:text-red-600"
									onclick={() => removeEntry(e.id)} aria-label={t('common.remove')} title={t('common.remove')}>×</button>
							{/if}
						</li>
					{:else}
						<li class="rounded-xl border-2 border-dashed border-gray-200 px-4 py-6 text-center text-sm text-gray-500">{t('tournament.noEntries')}</li>
					{/each}
				</ul>
			</div>

			<!-- Click to add -->
			{#if session.canManage}
				<div class="flex flex-col border-t border-gray-100 bg-gray-50 p-6 md:border-t-0 md:border-l">
					<div class="mb-3 flex items-baseline justify-between gap-2">
						<h3 class="eyebrow">{t('tournament.add')}</h3>
						<span class="text-xs text-gray-400 tabular-nums">{matching.length}</span>
					</div>
					<input class="field mb-3" type="search" bind:value={query} onkeydown={addFirst}
						aria-label={tour.kind === 'team' ? t('tournament.searchTeams') : t('tournament.searchPlayers')}
						placeholder={tour.kind === 'team' ? t('tournament.searchTeams') : t('tournament.searchPlayers')} />
					{#if query.trim() && matching.length}<p class="-mt-2 mb-3 px-1 text-xs text-gray-400">{t('tournament.enterToAdd', { name: matching[0].name })}</p>{/if}
					<div class="-mx-2 max-h-96 overflow-y-auto">
						{#each matching as x (x.id)}
							<button type="button" class="flex w-full items-center gap-2 rounded-lg px-2 py-1.5 text-left text-sm text-gray-700 transition hover:bg-white hover:text-gray-950 hover:shadow-sm"
								onclick={() => addEntry(x.id)}>
								<span class="grid h-5 w-5 shrink-0 place-items-center rounded-full bg-white text-xs font-bold text-gold-600 ring-1 ring-gray-200">+</span>
								<span class="truncate">{x.name}</span>
								{#if 'favorite' in x && x.favorite}<span class="ml-auto text-gold-500" title={t('players.isFavorite')} aria-label={t('players.isFavorite')}>★</span>{/if}
							</button>
						{:else}
							<p class="px-2 py-4 text-center text-sm text-gray-400">{query.trim() ? t('tournament.noMatch', { query: query.trim() }) : t('tournament.nothingToAdd')}</p>
						{/each}
					</div>
				</div>
			{/if}
		</section>

		{#if elimination && entryCount >= 2}
			<section class="card mt-6 p-6">
				<div class="mb-3 flex flex-wrap items-center gap-2">
					<h2 class="flex-1 text-lg">{t('tournament.draw.title')}</h2>
					{#if session.canManage}
						{#if drawPositions}<button class="btn btn-ghost btn-sm" onclick={clearDraw}>{t('tournament.draw.clear')}</button>{/if}
						<button class="btn btn-ghost btn-sm" onclick={makeDraw}>{drawPositions ? t('tournament.draw.redo') : t('tournament.draw.make')}</button>
					{/if}
				</div>
				{#if !drawPositions}
					<p class="text-sm text-gray-500">{t('tournament.draw.none')}</p>
				{:else}
					{#if session.canManage}
						<p class="mb-4 text-sm text-gray-500">
							{drawPick === null ? t('tournament.draw.note') : t('tournament.swapHint', { name: drawPositions[drawPick - 1]?.name ?? t('fixture.bye') })}
						</p>
					{/if}
					<div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
						{#each Array(drawPositions.length / 2) as _, game (game)}
							<div class="overflow-hidden rounded-xl text-sm ring-1 ring-gray-200">
								<div class="eyebrow bg-gray-50 px-3 py-1.5 text-[10px]!">{t('tournament.draw.game', { n: game + 1 })}</div>
								{#each [game * 2 + 1, game * 2 + 2] as position (position)}
									{@const entry = drawPositions[position - 1]}
									{@const name = entry?.name ?? t('fixture.bye')}
									{@const title = drawPick === position ? t('fixture.swapCancel') : drawPick !== null ? t('fixture.swapWith', { name }) : t('fixture.swap')}
									<div class="flex items-center gap-2 border-t border-gray-100 px-3 py-2 {drawPick === position ? 'bg-gold-100/50' : ''}">
										<span class="flex-1 truncate" class:text-gray-400={!entry}>{name}</span>
										{#if entry?.seed}<span class="text-[10px] font-semibold text-gray-400 tabular-nums">#{entry.seed}</span>{/if}
										{#if session.canManage}
											<button class="rounded px-1 text-xs font-semibold transition {drawPick === position ? 'text-gold-600' : drawPick !== null ? 'text-gray-600 hover:bg-gold-100/50 hover:text-gray-950' : 'text-gray-400 hover:bg-gray-100 hover:text-gray-700'}"
												{title} aria-label={title} aria-pressed={drawPick === position} onclick={() => pickPosition(position)}>⇄</button>
										{/if}
									</div>
								{/each}
							</div>
						{/each}
					</div>
				{/if}
			</section>
		{/if}

		{#if session.canManage}
			<!-- The last step: what is ready, what is missing, and the start -->
			<section class="card mt-6 flex flex-wrap items-center gap-x-6 gap-y-4 p-6">
				<div class="min-w-0 flex-1 basis-72">
					<h2 class="mb-3 text-lg">{t('tournament.readyTitle')}</h2>
					<ul class="space-y-1.5 text-sm">
						<li class="flex items-start gap-2">
							<span class="mt-0.5 grid h-4 w-4 shrink-0 place-items-center rounded-full text-[10px] font-bold {canStart ? 'bg-gray-900 text-white' : 'ring-1 ring-gray-300'}">{canStart ? '✓' : ''}</span>
							<span class={canStart ? 'text-gray-800' : 'font-semibold text-gray-900'}>
								{canStart ? t('tournament.readyEntries', { n: entryCount, what: (tour.kind === 'team' ? t('tournament.teams') : t('tournament.players')).toLowerCase() }) : startBlocked}
							</span>
						</li>
						{#if elimination}
							<li class="flex items-start gap-2">
								<span class="mt-0.5 grid h-4 w-4 shrink-0 place-items-center rounded-full text-[10px] font-bold {drawPositions ? 'bg-gray-900 text-white' : 'ring-1 ring-gray-300'}">{drawPositions ? '✓' : ''}</span>
								<span class="text-gray-800">{drawPositions ? t('tournament.readyDrawn') : t('tournament.readyDrawAuto')}</span>
							</li>
						{/if}
						{#if plan}
							<li class="flex items-start gap-2 text-gray-500">
								<span class="mt-0.5 h-4 w-4 shrink-0"></span>
								<span>
									{[
										plan.size ? t('tournament.planBracket', { size: plan.size }) : null,
										plan.byes ? t('tournament.planByes', { n: plan.byes }) : null,
										plan.maxGames > plan.games ? t('tournament.planGamesRange', { min: plan.games, max: plan.maxGames }) : t('tournament.planGames', { n: plan.games })
									].filter(Boolean).join(' · ')}
								</span>
							</li>
						{/if}
					</ul>
				</div>
				<button class="btn btn-primary px-8 py-3.5 text-base max-sm:w-full max-sm:justify-center" disabled={!canStart} onclick={start}>
					<span class="btn-icon">▶</span>{t('tournament.start')}
				</button>
			</section>
		{/if}
	{:else}
		{#if tour.standings}
			<section class="card mb-8 overflow-x-auto p-6">
				<h2 class="mb-3 text-lg">{t('tournament.standings')}</h2>
				<table class="data-table tabular-nums">
					<thead>
						<tr><th>#</th><th>{t('tournament.col.name')}</th><th>{t('tournament.col.played')}</th><th>{t('tournament.col.won')}</th><th>{t('tournament.col.drawn')}</th><th>{t('tournament.col.lost')}</th><th>+</th><th>−</th><th class="text-right">{t('tournament.col.points')}</th></tr>
					</thead>
					<tbody>
						{#each tour.standings as r, i (r.entry.id)}
							<tr>
								<td>
									<span class="grid h-6 w-6 place-items-center rounded-full text-xs font-bold {i === 0 ? 'bg-gold-300 text-gray-950' : 'text-gray-400'}">{i + 1}</span>
								</td>
								<td class="font-semibold">{r.entry.name}</td><td>{r.played}</td><td>{r.won}</td><td>{r.drawn}</td>
								<td>{r.lost}</td><td>{r.score_for}</td><td>{r.score_against}</td><td class="text-right font-display text-base font-extrabold">{r.points}</td>
							</tr>
						{/each}
					</tbody>
				</table>
			</section>
		{/if}

		{#if pick}
			<p class="mb-4 flex items-center gap-3 rounded-xl bg-white px-4 py-2.5 text-sm text-gray-700 ring-1 ring-gold-300">
				<span class="flex-1">{t('tournament.swapHint', { name: pickName ?? '' })}</span>
				<button class="btn btn-ghost btn-sm" onclick={() => (pick = null)}>{t('common.cancel')}</button>
			</p>
		{/if}
		<div class="-mx-4 flex gap-5 overflow-x-auto px-4 pb-4">
			{#each columns as fixtures (`${fixtures[0].bracket}-${fixtures[0].round}`)}
				<div class="flex w-72 flex-none flex-col gap-3">
					<h3 class="eyebrow border-b border-gray-200 pb-2">{roundLabel(fixtures[0].round_label)}</h3>
					<div class="flex flex-1 flex-col justify-around gap-3">
						{#each fixtures as f (f.id)}
							<FixtureCard fixture={f} tournament={tour} {tables} onchange={load} swappable={swappable(f)}
									picked={pick?.fixture.id === f.id ? pick.side : null} picking={!!pick} onpick={(side) => pickSlot(f, side)} />
						{/each}
					</div>
				</div>
			{/each}
		</div>
	{/if}
{:else}
	<div class="animate-pulse space-y-4" aria-busy="true" aria-label={t('common.loading')}>
		<div class="h-3 w-24 rounded bg-gray-200"></div>
		<div class="h-8 w-72 max-w-full rounded bg-gray-200"></div>
		<div class="h-40 rounded-2xl bg-gray-100"></div>
	</div>
{/if}

<style lang="postcss">
	@reference "../../../../app.css";

	.menu-item {
		@apply flex w-full items-center rounded-lg px-3 py-2 text-left font-medium text-gray-700 transition hover:bg-gray-50 hover:text-gray-950;
	}

	.seed {
		@apply w-11 rounded-md border border-transparent bg-gray-100 py-1 text-center text-sm font-semibold text-gray-700 tabular-nums outline-none transition;
		appearance: textfield;
		-moz-appearance: textfield;
	}
	.seed:not(:disabled):hover {
		@apply border-gray-300;
	}
	.seed:focus {
		@apply border-gold-400 bg-white;
	}
	.seed::-webkit-inner-spin-button,
	.seed::-webkit-outer-spin-button {
		-webkit-appearance: none;
		margin: 0;
	}
</style>
