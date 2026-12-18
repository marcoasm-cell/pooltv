<script lang="ts">
	import { goto } from '$app/navigation';
	import { MediaQuery, SvelteSet } from 'svelte/reactivity';
	import { page } from '$app/state';
	import { api } from '#lib/api.ts';
	import FixtureCard from '#lib/components/FixtureCard.svelte';
	import FixtureSheet from '#lib/components/FixtureSheet.svelte';
	import Sheet from '#lib/components/Sheet.svelte';
	import SubstitutionsSheet from '#lib/components/SubstitutionsSheet.svelte';
	import TournamentRulesForm, { type RulesForm } from '#lib/components/TournamentRulesForm.svelte';
	import TournamentSteps from '#lib/components/TournamentSteps.svelte';
	import { errorMessage, formatLabel, kindLabel, roundLabel } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { live } from '#lib/live.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import type { Entry, Fixture, Match, Player, PoolTable, Team, Tournament } from '#lib/types.ts';
	import { downloadTournamentSheets, sheetFixtures } from '#lib/sheet/index.ts';
	import { tournamentPageUrl } from '#lib/public/links.ts';
	import { withFrom } from '#lib/back.ts';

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
		loadTables();
		api<Player[]>('/players').then((x) => (players = x));
		let timer: ReturnType<typeof setTimeout>;
		return live.on((msg) => {
			// Tables: what they play now and next, for the "Now" view
			if (msg.type === 'table') {
				const i = tables.findIndex((x) => x.id === msg.table.id);
				if (i >= 0) tables[i] = { ...tables[i], ...msg.table };
				return;
			}
			const mine = (msg.type === 'fixture' && msg.fixture.tournament_id === id) || (msg.type === 'match' && msg.match.tournament?.id === id);
			if (!mine) return;
			// A result can touch many fixtures at once; reload once
			clearTimeout(timer);
			timer = setTimeout(load, 150);
		}, () => (load(), loadTables()));
	});
	const loadTables = () => api<PoolTable[]>('/pool_tables').then((x) => (tables = x));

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

	// Setting a draft up, one step at a time, with the way on in a bar at the bottom.
	// It opens on the first step not done, then moves only when asked
	const wizard = $derived(tour?.status === 'draft' && session.canManage);
	let picked = $state<string | null>(null);
	const step = $derived(steps.find((s) => s.key === picked)?.key ?? steps.find((s) => !s.done)?.key ?? 'start');
	$effect(() => {
		if (wizard && picked === null) picked = step;
	});
	const stepAt = $derived(steps.findIndex((s) => s.key === step));
	const nextStep = $derived(steps[stepAt + 1] ?? null);
	const prevStep = $derived(steps[stepAt - 1] ?? null);
	function goStep(key: string) {
		picked = key;
		editingRules = false;
		drawPick = null;
		window.scrollTo({ top: 0, behavior: 'smooth' });
	}
	// The way on: past the players only with enough of them
	const nextBlocked = $derived(step === 'players' || step === 'start' ? startBlocked : '');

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
	// A started tournament, in views: what is on now, the bracket (or the games), the standings
	type View = 'now' | 'bracket' | 'standings';
	// The view is in the address (?view=now), so ← from a table, a reload or a shared link keep it
	let viewTapped = $state<View | null>(null);
	const viewPick = $derived(viewTapped ?? (page.url.searchParams.get('view') as View | null));
	let tabsTop = $state<HTMLElement>();
	function setView(v: View) {
		if (v === view) return;
		viewTapped = v;
		const url = new URL(page.url.href);
		url.searchParams.set('view', v);
		goto(url, { replace: true, shallow: true });
		// Scrolled past the tabs: back to the top of the view, under the bar
		const top = tabsTop?.getBoundingClientRect().top ?? 0;
		if (top < 0) window.scrollTo({ top: window.scrollY + top - 80 });
	}
	// Arrows move between the tabs
	function tabKeys(e: KeyboardEvent) {
		const step = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
		if (!step) return;
		e.preventDefault();
		const next = views[(views.indexOf(view) + step + views.length) % views.length];
		setView(next);
		(e.currentTarget as HTMLElement).querySelector<HTMLElement>(`#tab-${next}`)?.focus();
	}
	const views = $derived.by((): View[] => {
		if (!tour || tour.status === 'draft') return [];
		if (tour.status === 'finished' && tour.standings && tour.format === 'round_robin') return ['standings', 'bracket'];
		return [...(tour.status === 'running' ? ['now' as const] : []), 'bracket', ...(tour.standings ? ['standings' as const] : [])];
	});
	const view = $derived(viewPick && views.includes(viewPick) ? viewPick : views[0]);
	// This page as it is now, for the ← of the pages it opens
	const here = $derived(view ? `/tournaments/${id}?view=${view}` : `/tournaments/${id}`);
	// Pairings decided so far (byes and void ones left out), on the games tab
	const played = $derived.by(() => {
		if (teamMatch) return { done: games.filter((g) => g.match.status === 'finished').length, total: games.length };
		const real = (tour?.fixtures ?? []).filter((f) => f.status !== 'void' && !f.home_bye && !f.away_bye);
		return { done: real.filter((f) => f.status === 'finished').length, total: real.length };
	});
	const viewLabel = (v: View) => (v === 'now' ? t('tournament.tab.now') : v === 'standings' ? t('tournament.standings') : t('tournament.tab.games'));

	// "Now": each table of the tournament (live, up next), and the games still without one
	type Game = { match: Match; fixture: Fixture };
	const games = $derived((tour?.fixtures ?? []).flatMap((fixture) => (fixture.matches ?? []).map((match): Game => ({ match, fixture }))));
	const liveNow = $derived(games.filter((g) => g.match.status === 'live'));
	const toPlay = $derived(
		games
			.filter((g) => g.match.status === 'scheduled' && !tables.some((x) => x.current_match?.id === g.match.id && x.current_match.status === 'live') && (g.fixture.status === 'ready' || g.fixture.status === 'live'))
			.sort((a, b) => (a.match.queue_position ?? Infinity) - (b.match.queue_position ?? Infinity) || a.match.id - b.match.id)
	);
	const nowTables = $derived.by(() => {
		const ids = new Set(tour?.pool_table_ids ?? []);
		for (const g of [...liveNow, ...toPlay]) if (g.match.pool_table_id) ids.add(g.match.pool_table_id);
		return tables
			.filter((x) => ids.has(x.id))
			.map((table) => {
				const pinned = toPlay.filter((g) => g.match.pool_table_id === table.id);
				const suggested = table.next_match ? toPlay.find((g) => g.match.id === table.next_match!.id) : undefined;
				const next = suggested ?? pinned[0] ?? null;
				// Live here: by the game's table, or by the table's game (whichever came in first live)
				const cur = table.current_match?.status === 'live' ? table.current_match : null;
				const mine = cur ? games.find((g) => g.match.id === cur.id) : undefined;
				const live = liveNow.find((g) => g.match.pool_table_id === table.id) ?? (mine ? { match: cur!, fixture: mine.fixture } : null);
				// Busy with a game of something else
				const other = !live && cur && cur.tournament?.id !== tour?.id ? cur : null;
				return { table, live, next, more: pinned.filter((g) => g !== next).length, other };
			});
	});
	const tableChoices = $derived(tables.filter((x) => x.active || tour?.pool_table_ids?.includes(x.id)));
	const gameName = (g: Game) =>
		`${g.match.home.name || g.fixture.home?.display_name || t('fixture.tbd')} ${t('common.vs')} ${g.match.away.name || g.fixture.away?.display_name || t('fixture.tbd')}`;
	const gameMeta = (g: Game) =>
		[
			roundLabel(g.fixture.round_label),
			tour?.kind === 'team' && g.match.rubber_number ? t('fixture.rubber', { n: g.match.rubber_number, kind: kindLabel(g.match.kind) }) : null,
			tour?.kind === 'team' ? `${g.fixture.home?.display_name ?? ''} ${t('common.vs')} ${g.fixture.away?.display_name ?? ''}` : null
		]
			.filter(Boolean)
			.join(' · ');
	// Managers run a table from its management page (as a referee), the others score on the scoring screen
	const tableHref = (tableId: number) => withFrom(session.canManage ? `/tables/${tableId}` : `/score/${tableId}`, here);
	const assign = (m: Match, tableId: string) => run(() => api(`/matches/${m.id}/assign`, { body: { pool_table_id: tableId || null } }));
	let tablesOpen = $state(false);
	let subsOpen = $state(false);
	const subsFixtures = $derived(
		tour?.kind === 'team'
			? (tour.fixtures ?? []).filter((f) => f.status === 'live' || f.status === 'ready').sort((a, b) => Number(b.status === 'live') - Number(a.status === 'live') || a.round - b.round || a.position - b.position)
			: []
	);

	// Games tab: every game, split into those to play and those over. A team match made from
	// "New match" (a friendly of teams) lists its games (singles, doubles) rather than its one fixture
	const teamMatch = $derived(tour?.kind === 'team' && tour.format === 'friendly');
	type Row = {
		key: string;
		sides: [string, string];
		scores: [number, number] | null;
		winner: 0 | 1 | null;
		live: boolean;
		done: boolean;
		meta: string;
		fixtureId: number;
		matchId: number | null;
		// Order among those to play: live, ready, waiting
		rank: number;
		sort: number[];
		finishedAt: number;
	};
	const tableName = (id: number | null | undefined) => (id && tables.find((x) => x.id === id)?.name) || '';
	const rows = $derived.by((): Row[] => {
		if (teamMatch)
			return games.map(({ match: m, fixture: f }): Row => {
				const names = (side: 'home' | 'away') => m[side].players.map((p) => p.display_name).join(' / ') || t('fixture.tbd');
				const where = m.status === 'live' ? tableName(m.pool_table_id) : m.status === 'scheduled' ? tableName(m.pool_table_id) || t('fixture.noTable') : '';
				return {
					key: `m${m.id}`,
					sides: [names('home'), names('away')],
					scores: m.status === 'scheduled' ? null : [m.home.score, m.away.score],
					winner: m.winner_side === 'home' ? 0 : m.winner_side === 'away' ? 1 : null,
					live: m.status === 'live',
					done: m.status === 'finished',
					meta: [t('fixture.rubber', { n: m.rubber_number ?? '', kind: kindLabel(m.kind) }), where].filter(Boolean).join(' · '),
					fixtureId: f.id,
					matchId: m.id,
					rank: m.status === 'live' ? 0 : 1,
					sort: [m.rubber_number ?? 0, m.id],
					finishedAt: 0
				};
			});
		// Byes and void ones left out, and games whose players are still to be decided
		return (tour?.fixtures ?? [])
			.filter((f) => f.status !== 'void' && !f.home_bye && !f.away_bye && (f.status !== 'pending' || (f.home && f.away)))
			.map((f): Row => {
				const list = f.matches ?? [];
				const live = list.find((m) => m.status === 'live');
				const next = list.find((m) => m.status === 'scheduled');
				const where = live
					? tableName(live.pool_table_id)
					: f.status === 'ready' || f.status === 'live'
						? tableName(next?.pool_table_id) || t('fixture.noTable')
						: f.status === 'pending'
							? t('tournament.games.waiting')
							: '';
				return {
					key: `f${f.id}`,
					sides: [f.home?.display_name ?? t('fixture.tbd'), f.away?.display_name ?? t('fixture.tbd')],
					scores: f.status === 'pending' ? null : [f.home_score, f.away_score],
					winner: f.winner_entry_id ? (f.winner_entry_id === f.home?.id ? 0 : f.winner_entry_id === f.away?.id ? 1 : null) : null,
					live: !!live,
					done: f.status === 'finished',
					meta: [roundLabel(f.round_label), where].filter(Boolean).join(' · '),
					fixtureId: f.id,
					matchId: null,
					rank: f.status === 'live' ? 0 : f.status === 'ready' ? 1 : 2,
					sort: [f.round, f.position],
					finishedAt: Math.max(0, ...list.map((m) => (m.finished_at ? Date.parse(m.finished_at) : 0)))
				};
			});
	});
	const bySort = (a: Row, b: Row) => a.sort[0] - b.sort[0] || a.sort[1] - b.sort[1];
	const gamesToPlay = $derived(rows.filter((r) => !r.done).sort((a, b) => a.rank - b.rank || bySort(a, b)));
	// Fixtures: the last over first; the games of a team match: in their order
	const gamesDone = $derived(rows.filter((r) => r.done).sort((a, b) => (teamMatch ? bySort(a, b) : b.finishedAt - a.finishedAt || bySort(b, a))));
	type GamesFilter = 'todo' | 'done' | 'bracket';
	let gamesFilterPick = $state<GamesFilter | null>(null);
	const gamesFilter = $derived(gamesFilterPick ?? (gamesToPlay.length ? 'todo' : 'done'));
	let sheetMatchId = $state<number | null>(null);

	// The bracket on phones: one round at a time, the one being played first
	const phone = new MediaQuery('max-width: 639.98px');
	const roundKey = (fs: Fixture[]) => `${fs[0].bracket}-${fs[0].round}`;
	let roundPick = $state<string | null>(null);
	const shownRound = $derived(
		columns.find((fs) => roundKey(fs) === roundPick) ??
			columns.find((fs) => fs.some((f) => f.status === 'live' || f.status === 'ready')) ??
			columns.find((fs) => fs.some((f) => f.status === 'pending')) ??
			columns.at(-1)
	);

	// The fixture whose sheet is open (kept by id, so it follows live changes)
	let sheetId = $state<number | null>(null);
	const sheetFixture = $derived(tour?.fixtures?.find((f) => f.id === sheetId) ?? null);

	// What the tournament is (game, race, format, teams), in the "i" popup
	let infoOpen = $state(false);
	const infoChips = $derived(
		tour
			? [
					tour.game_type.name,
					tour.game_type.scoring_mode === 'points' ? t('tournament.toPoints', { n: tour.target }) : t('common.raceTo', { n: tour.target }),
					...(tour.format === 'friendly' ? [] : [formatLabel(tour.format)]),
					...(tour.kind === 'team' ? [t('tournament.teamsChip', { format: teamFormat })] : [])
				]
			: []
	);

	const entriesLabel = $derived(tour?.kind === 'team' ? t('tournament.teams') : t('tournament.players'));
	const statusStyle = { draft: 'bg-gray-100 text-gray-600 ring-gray-200', running: 'bg-white text-gray-700 ring-gray-200', finished: 'bg-white text-gray-600 ring-gray-200' };
</script>

<svelte:window onclick={() => (menu = false)} onkeydown={(e) => e.key === 'Escape' && (menu = false)} />

{#if tour}
	<header class="mb-6 sm:mb-8">
		<a href="/tournaments" class="eyebrow mb-1 inline-block hover:underline">{t('tournament.back')}</a>
		<div class="flex items-center gap-3">
			<div class="min-w-0 flex-1">
				{#if renaming}
					<input class="page-title -mx-2 w-full text-2xl! sm:text-[1.75rem]! rounded-lg border border-gold-400 bg-white px-2 py-0.5 outline-none" bind:value={newName} use:focus
						aria-label={t('tournament.rename')} onblur={saveName}
						onkeydown={(e) => (e.key === 'Enter' ? e.currentTarget.blur() : e.key === 'Escape' && ((newName = tour!.name), (renaming = false)))} />
				{:else}
					<h1 class="page-title group flex min-w-0 items-center gap-2 text-2xl! sm:text-[1.75rem]!" title={tour.name}>
						{#if tour.status === 'running'}<span class="h-3 w-3 shrink-0 self-center rounded-full bg-red-500 shadow-[0_0_0_4px_rgb(239_68_68/0.15)]" role="img" aria-label={t('status.running')} title={t('status.running')}></span>{/if}
						<span class="min-w-0 truncate">{tour.name}</span>
						{#if session.canManage}
							<button class="shrink-0 rounded-md p-1 text-gray-300 transition group-hover:text-gray-500 hover:bg-gray-100 hover:text-gray-800!"
								onclick={startRename} title={t('tournament.rename')} aria-label={t('tournament.rename')}>
								<svg viewBox="0 0 24 24" class="h-4 w-4" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 20h4L19 9l-4-4L4 16v4ZM13.5 6.5l4 4" /></svg>
							</button>
						{/if}
					</h1>
				{/if}
			</div>
			<!-- On the right: what the tournament is (in a popup), its game sheets, the "more" menu -->
			<div class="flex shrink-0 items-center gap-2">
				<!-- The same "i" as the referee page -->
				<button class="grid h-9 w-9 place-items-center rounded-full text-gray-500 ring-1 ring-gray-200 hover:text-gray-900"
					aria-haspopup="dialog" aria-label={t('tournament.info')} title={t('tournament.info')} onclick={() => (infoOpen = true)}>
					<svg viewBox="0 0 24 24" class="h-5 w-5" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" aria-hidden="true"><path d="M12 11v7M12 6.5v.01" /></svg>
				</button>
				{#if sheets}
					<button class="btn btn-ghost btn-sm max-sm:h-9 max-sm:w-9 max-sm:justify-center max-sm:rounded-full! max-sm:p-0!" disabled={sheetBusy} onclick={downloadSheets}
						title={sheets === 1 ? t('score.sheet') : t('tournament.sheets', { n: sheets })}>
						<svg viewBox="0 0 24 24" class="h-4 w-4" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 4v11m0 0-4-4m4 4 4-4M5 19h14" /></svg>
						<span class="max-sm:sr-only">{sheetBusy ? t('score.sheetBusy') : sheets === 1 ? t('score.sheet') : t('tournament.sheets', { n: sheets })}</span>
					</button>
				{/if}
				{#if session.canManage}
					<div class="relative">
						<button class="btn btn-ghost btn-sm h-9 w-9 justify-center rounded-full! p-0!" aria-haspopup="menu" aria-expanded={menu} aria-label={t('tournament.more')} title={t('tournament.more')}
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
									<button role="menuitem" class="menu-item" onclick={menuAct(() => (tablesOpen = true))}>{t('tournament.tables')}…</button>
								{/if}
								{#if tour.status !== 'draft' && tour.kind === 'team'}
									<button role="menuitemcheckbox" aria-checked={tour.show_player_names} class="menu-item gap-2" onclick={menuAct(toggleShowPlayerNames)}>
										{t('common.showPlayerNames')}<span class="w-4 text-gold-600">{tour.show_player_names ? '✓' : ''}</span>
									</button>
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
		</div>
	</header>
	{#if infoOpen}
		<Sheet title={tour.name} subtitle={t('tournament.info')} onclose={() => (infoOpen = false)}>
			<div class="flex flex-wrap gap-2 pb-2 text-sm">
				<span class="flex items-center gap-1.5 rounded-full px-3 py-1.5 font-semibold ring-1 {statusStyle[tour.status]}">
					{#if tour.status === 'running'}<span class="h-1.5 w-1.5 rounded-full bg-red-500"></span>{/if}<span class="inline-block first-letter:uppercase">{t(`status.${tour.status}`)}</span>
				</span>
				{#each infoChips as chip (chip)}
					<span class="rounded-full bg-white px-3 py-1.5 font-medium text-gray-600 ring-1 ring-gray-200">{chip}</span>
				{/each}
			</div>
		</Sheet>
	{/if}

	<!-- The parts of the page, shown one step at a time while a manager sets a draft up -->
	{#snippet rulesStrip()}
		{#if editingRules}
			<div class="mb-6">
				<TournamentRulesForm initial={rulesOf(tour!)} submitLabel={t('tables.save')} onsubmit={saveRules}
					oncancel={() => (editingRules = false)} lockKind={entryCount > 0} showTables={false} />
			</div>
		{:else}
			<!-- The rules, still open to change until the start -->
			<section class="mb-6 flex flex-wrap items-center gap-x-4 gap-y-2 rounded-2xl bg-white px-5 py-3 ring-1 ring-gray-200">
				<span class="eyebrow">{t('tournaments.steps.rules')}</span>
				<span class="min-w-0 flex-1 basis-48 text-sm text-gray-700">{rulesSummary}</span>
				<button class="btn btn-ghost btn-sm max-sm:w-full max-sm:justify-center max-sm:py-2.5" onclick={() => (editingRules = true)}>{t('tables.edit')}</button>
			</section>
		{/if}
	{/snippet}

	{#snippet tablesStrip()}
		{@const active = tables.filter((x) => x.active || tour!.pool_table_ids?.includes(x.id))}
		<section class="mb-6 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-2xl bg-white px-5 py-3 ring-1 ring-gray-200">
			<span class="eyebrow">{t('tournament.tables')}</span>
			<div class="flex flex-wrap gap-1.5">
				{#each active as x (x.id)}
					{@const on = tour!.pool_table_ids?.includes(x.id)}
					{#if session.canManage}
						<button type="button" aria-pressed={on} onclick={() => toggleTable(x.id)}
							class="rounded-full border px-3 py-1 text-sm font-medium transition max-sm:px-4 max-sm:py-2 {on ? 'border-gold-400 bg-gold-100/50 text-gray-900' : 'border-gray-200 text-gray-500 hover:border-gray-300 hover:text-gray-800'}">
							{#if on}<span class="mr-1 text-gold-600">✓</span>{/if}{x.name}
						</button>
					{:else if on}
						<span class="rounded-full border border-gray-200 px-3 py-1 text-sm font-medium text-gray-700">{x.name}</span>
					{/if}
				{/each}
			</div>
			{#if session.canManage}
				<span class="text-xs text-gray-500 sm:ml-auto">{tour!.pool_table_ids?.length ? t('tournament.tablesHintOn') : t('tournament.tablesHintOff')}</span>
			{/if}
		</section>
	{/snippet}

	{#snippet namesToggle()}
		<label class="mb-6 flex items-center gap-3 rounded-2xl bg-white px-5 py-3 ring-1 ring-gray-200">
			<input type="checkbox" checked={tour!.show_player_names} onchange={toggleShowPlayerNames} />
			<span class="text-sm font-medium text-gray-800">{t('common.showPlayerNames')}</span>
			<span class="text-xs text-gray-500 sm:ml-auto">{t('common.showPlayerNamesHint')}</span>
		</label>
	{/snippet}

	{#snippet entriesSection()}
		<section class="card grid overflow-hidden {session.canManage ? 'md:grid-cols-[3fr_2fr]' : ''}">
			<!-- Entrants, with an optional seed -->
			<div class="p-4 sm:p-6">
				<div class="mb-1 flex items-center gap-2">
					<h2 class="text-lg">{entriesLabel}</h2>
					<span class="rounded-full bg-gray-100 px-2 py-0.5 text-xs font-semibold text-gray-600 tabular-nums">{entryCount}</span>
				</div>
				<p class="mb-4 text-xs text-gray-500">{entryCount ? t('tournament.seedHint') : '\u00a0'}</p>
				<ul class="divide-y divide-gray-100">
					{#each tour!.entries ?? [] as e (e.id)}
						<li class="group flex items-center gap-3 py-2 sm:py-1.5">
							<input class="seed max-sm:py-2" type="number" inputmode="numeric" min="1" placeholder="–" title={t('tournament.seedTitle')} aria-label={t('tournament.seedTitle')}
								value={e.seed ?? ''} disabled={!session.canManage} onchange={(ev) => seed(e.id, ev.currentTarget.value)} />
							<span class="min-w-0 flex-1 truncate font-medium">{e.name}</span>
							{#if session.canManage}
								<button class="grid h-10 w-10 place-items-center rounded-full text-lg text-gray-400 transition hover:bg-red-50 hover:text-red-600 sm:h-8 sm:w-8"
									onclick={() => removeEntry(e.id)} aria-label={t('common.remove')} title={t('common.remove')}>×</button>
							{/if}
						</li>
					{:else}
						<li class="rounded-xl border-2 border-dashed border-gray-200 px-4 py-6 text-center text-sm text-gray-500">{t('tournament.noEntries')}</li>
					{/each}
				</ul>
			</div>

			<!-- Tap to add: on phones above the list, where the thumb starts -->
			{#if session.canManage}
				<div class="flex flex-col border-gray-100 bg-gray-50 p-4 max-md:order-first max-md:border-b sm:p-6 md:border-l">
					<div class="mb-3 flex items-baseline justify-between gap-2">
						<h3 class="eyebrow">{t('tournament.add')}</h3>
						<span class="text-xs text-gray-400 tabular-nums">{matching.length}</span>
					</div>
					<input class="field mb-3" type="search" bind:value={query} onkeydown={addFirst}
						aria-label={tour!.kind === 'team' ? t('tournament.searchTeams') : t('tournament.searchPlayers')}
						placeholder={tour!.kind === 'team' ? t('tournament.searchTeams') : t('tournament.searchPlayers')} />
					{#if query.trim() && matching.length}<p class="-mt-2 mb-3 px-1 text-xs text-gray-400 max-sm:hidden">{t('tournament.enterToAdd', { name: matching[0].name })}</p>{/if}
					<div class="-mx-2 max-h-72 overflow-y-auto overscroll-contain md:max-h-96">
						{#each matching as x (x.id)}
							<button type="button" class="flex w-full items-center gap-2 rounded-lg px-2 py-2.5 text-left text-sm text-gray-700 transition hover:bg-white hover:text-gray-950 hover:shadow-sm active:bg-white sm:py-1.5"
								onclick={() => addEntry(x.id)}>
								<span class="grid h-6 w-6 shrink-0 place-items-center rounded-full bg-white text-xs font-bold text-gold-600 ring-1 ring-gray-200 sm:h-5 sm:w-5">+</span>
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
	{/snippet}

	{#snippet drawSection(positions: (Entry | null)[] | null)}
		<section class="card p-4 sm:p-6">
			<div class="mb-3 flex flex-wrap items-center gap-2">
				<h2 class="flex-1 text-lg">{t('tournament.draw.title')}</h2>
				{#if session.canManage}
					{#if positions}<button class="btn btn-ghost btn-sm" onclick={clearDraw}>{t('tournament.draw.clear')}</button>{/if}
					<button class="btn btn-ghost btn-sm" onclick={makeDraw}>{positions ? t('tournament.draw.redo') : t('tournament.draw.make')}</button>
				{/if}
			</div>
			{#if !positions}
				<p class="text-sm text-gray-500">{t('tournament.draw.none')}</p>
			{:else}
				{#if session.canManage}
					<p class="mb-4 text-sm text-gray-500">
						{drawPick === null ? t('tournament.draw.note') : t('tournament.swapHint', { name: positions[drawPick - 1]?.name ?? t('fixture.bye') })}
					</p>
				{/if}
				<div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
					{#each Array(positions.length / 2) as _, game (game)}
						<div class="overflow-hidden rounded-xl text-sm ring-1 ring-gray-200">
							<div class="eyebrow bg-gray-50 px-3 py-1.5 text-[10px]!">{t('tournament.draw.game', { n: game + 1 })}</div>
							{#each [game * 2 + 1, game * 2 + 2] as position (position)}
								{@const entry = positions[position - 1]}
								{@const name = entry?.name ?? t('fixture.bye')}
								{@const title = drawPick === position ? t('fixture.swapCancel') : drawPick !== null ? t('fixture.swapWith', { name }) : t('fixture.swap')}
								{#snippet slot()}
									<span class="flex-1 truncate" class:text-gray-400={!entry}>{name}</span>
									{#if entry?.seed}<span class="text-[10px] font-semibold text-gray-400 tabular-nums">#{entry.seed}</span>{/if}
								{/snippet}
								{#if session.canManage}
									<!-- The whole row swaps: tap one, then another -->
									<button type="button" {title} aria-pressed={drawPick === position} onclick={() => pickPosition(position)}
										class="flex w-full items-center gap-2 border-t border-gray-100 px-3 py-2 text-left transition max-sm:py-3 {drawPick === position ? 'bg-gold-100/50' : drawPick !== null ? 'hover:bg-gold-100/40' : 'hover:bg-gray-50'}">
										{@render slot()}
										<span class="text-xs font-semibold {drawPick === position ? 'text-gold-600' : 'text-gray-400'}" aria-hidden="true">⇄</span>
									</button>
								{:else}
									<div class="flex items-center gap-2 border-t border-gray-100 px-3 py-2">{@render slot()}</div>
								{/if}
							{/each}
						</div>
					{/each}
				</div>
			{/if}
		</section>
	{/snippet}

	{#snippet readySection()}
		<!-- The last step: what is ready and what is missing; the start is in the bar below -->
		<section class="card p-4 sm:p-6">
			<h2 class="mb-3 text-lg">{t('tournament.readyTitle')}</h2>
			<ul class="space-y-2 text-sm">
				<li class="flex items-start gap-2">
					<span class="mt-0.5 grid h-4 w-4 shrink-0 place-items-center rounded-full bg-gray-900 text-[10px] font-bold text-white">✓</span>
					<span class="text-gray-800">{rulesSummary}</span>
				</li>
				<li class="flex items-start gap-2">
					<span class="mt-0.5 grid h-4 w-4 shrink-0 place-items-center rounded-full text-[10px] font-bold {canStart ? 'bg-gray-900 text-white' : 'ring-1 ring-gray-300'}">{canStart ? '✓' : ''}</span>
					<span class={canStart ? 'text-gray-800' : 'font-semibold text-gray-900'}>
						{canStart ? t('tournament.readyEntries', { n: entryCount, what: entriesLabel.toLowerCase() }) : startBlocked}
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
		</section>
	{/snippet}

	{#if wizard}<TournamentSteps {steps} current={step} onpick={goStep} />{/if}
	{#if tour.archived_at}
		<p class="mb-6 rounded-xl bg-gray-100 px-4 py-2.5 text-sm text-gray-600 ring-1 ring-gray-200">{t('tournament.archivedNote')}</p>
	{/if}
	{#if error}<p class="alert-error mb-4">{error}</p>{/if}

	{#if wizard}
		{#if step === 'rules'}
			{@render rulesStrip()}
			{#if !editingRules}
				{@render tablesStrip()}
				{#if tour.kind === 'team'}{@render namesToggle()}{/if}
			{/if}
		{:else if step === 'players'}
			{@render entriesSection()}
		{:else if step === 'draw'}
			{#if entryCount >= 2}
				{@render drawSection(drawPositions)}
				{#if !drawPositions}<p class="mt-3 px-1 text-sm text-gray-500">{t('tournament.drawOptional')}</p>{/if}
			{:else}
				<p class="rounded-xl border-2 border-dashed border-gray-200 px-4 py-6 text-center text-sm text-gray-500">{startBlocked}</p>
			{/if}
		{:else}
			{@render readySection()}
		{/if}

		<!-- The way on, always at hand: at the bottom of the screen, as on the referee page -->
		{#if !editingRules}
			<div class="sticky bottom-0 z-20 -mx-4 mt-6 border-t border-gray-200 bg-white/95 px-4 pt-3 pb-[max(0.75rem,env(safe-area-inset-bottom))] shadow-[0_-8px_24px_-12px_rgb(0_0_0/0.25)] backdrop-blur
				sm:bottom-4 sm:mx-0 sm:rounded-2xl sm:border sm:px-5 sm:pb-3">
				{#if nextBlocked}<p class="mb-2 text-center text-sm text-gray-600 sm:text-left">{nextBlocked}</p>{/if}
				<div class="flex items-center gap-2">
					{#if prevStep}
						<button class="btn btn-ghost max-sm:px-4! max-sm:py-3.5" onclick={() => goStep(prevStep.key)} aria-label={t('common.back')}>
							←<span class="max-sm:hidden">{prevStep.label}</span>
						</button>
					{/if}
					{#if nextStep}
						<button class="btn btn-primary flex-1 justify-center py-3.5 text-base sm:ml-auto sm:min-w-64 sm:flex-none" disabled={!!nextBlocked} onclick={() => goStep(nextStep.key)}>
							{t('tournament.nextStep', { step: nextStep.label })} →
						</button>
					{:else}
						<button class="btn btn-primary flex-1 justify-center py-3.5 text-base sm:ml-auto sm:min-w-64 sm:flex-none" disabled={!canStart} onclick={start}>
							<span class="btn-icon">▶</span>{t('tournament.start')}
						</button>
					{/if}
				</div>
			</div>
		{/if}
	{:else}
		<!-- Started: the tables and the names are in the "more" menu, and the tables in the "Now" view -->
		{#if tour.status === 'draft' && tour.pool_table_ids?.length}{@render tablesStrip()}{/if}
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
	{/if}

	{#if tour.status === 'draft'}
		<!-- Those who cannot change it see who is in, and the draw -->
		{#if !wizard}
			{@render entriesSection()}
			{#if elimination && entryCount >= 2}<div class="mt-6">{@render drawSection(drawPositions)}</div>{/if}
		{/if}
	{:else}
		<!-- A started tournament: what is on now, the bracket, the standings -->
		{#if views.length > 1}
			<!-- Tabs: equal on phones, kept under the top bar while scrolling -->
			<div bind:this={tabsTop}></div>
			<div class="sticky top-20 z-10 -mx-4 mb-5 border-b border-gray-200 bg-gray-100/95 px-4 backdrop-blur">
				<div class="flex" role="tablist" tabindex="-1" onkeydown={tabKeys}>
					{#each views as v (v)}
						{@const on = view === v}
						<button role="tab" id="tab-{v}" aria-selected={on} aria-controls="tab-panel" tabindex={on ? 0 : -1} onclick={() => setView(v)}
							class="relative flex min-w-0 flex-1 items-center justify-center gap-2 px-2 py-3.5 text-sm font-semibold transition sm:flex-none sm:px-5
								{on ? 'text-gray-950' : 'text-gray-500 hover:text-gray-800'}">
							<span class="truncate">{viewLabel(v)}</span>
							{#if v === 'now' && liveNow.length}
								<span class="flex shrink-0 items-center gap-1 rounded-full bg-red-50 px-1.5 py-0.5 text-xs font-bold text-red-600 tabular-nums ring-1 ring-red-100">
									<span class="h-1.5 w-1.5 rounded-full bg-red-500" aria-hidden="true"></span>{liveNow.length}
								</span>
							{:else if v === 'bracket' && played.total}
								<span class="shrink-0 rounded-full px-1.5 py-0.5 text-xs font-semibold tabular-nums {on ? 'bg-gray-900 text-white' : 'bg-gray-200 text-gray-600'}">{played.done}/{played.total}</span>
							{/if}
							<span class="absolute inset-x-2 -bottom-px h-0.5 rounded-full transition {on ? 'bg-gray-900' : 'bg-transparent'}" aria-hidden="true"></span>
						</button>
					{/each}
				</div>
			</div>
		{/if}

		<div id="tab-panel" role="tabpanel" aria-labelledby="tab-{view}">
		{#if view === 'now'}
			<!-- The tables: tap one to referee it -->
			<section class="mb-6">
				<h2 class="eyebrow mb-2 px-1">{t('tournament.tables')}</h2>
				{#if nowTables.length}
					<ul class="card divide-y divide-gray-100 overflow-hidden">
						{#each nowTables as row (row.table.id)}
							{@const g = row.live}
							<li>
								<a href={tableHref(row.table.id)} class="flex items-center gap-3 px-4 py-3.5 transition hover:bg-gray-50 active:bg-gray-100">
									<div class="min-w-0 flex-1">
										<div class="flex items-center gap-2">
											<span class="truncate font-semibold">{row.table.name}</span>
											{#if g}<span class="badge badge-live">{t('common.live')}</span>
											{:else if row.other}<span class="badge bg-gray-100 text-gray-600">{t('tournament.now.busy')}</span>
											{:else}<span class="badge bg-gray-100 text-gray-500">{t('tournament.now.free')}</span>{/if}
										</div>
										{#if g}
											<div class="mt-2 flex items-center gap-2">
												<span class="min-w-0 flex-1 truncate font-medium">{g.match.home.name}</span>
												<b class="shrink-0 rounded-md bg-gray-950 px-2 py-0.5 font-display text-white tabular-nums">{g.match.home.score}–{g.match.away.score}</b>
												<span class="min-w-0 flex-1 truncate text-right font-medium">{g.match.away.name}</span>
											</div>
										{:else if row.other}
											<p class="mt-1 truncate text-sm text-gray-500">{row.other.home.name} {t('common.vs')} {row.other.away.name}</p>
										{/if}
										{#if row.next && !g}
											<p class="mt-1 truncate text-sm text-gray-600">{t('tournament.now.next', { game: gameName(row.next) })}{row.more ? ` (+${row.more})` : ''}</p>
										{:else if !g}
											<p class="mt-1 text-sm text-gray-400">{t('tournament.now.nothingNext')}</p>
										{/if}
									</div>
									<span class="text-lg text-gray-400" aria-hidden="true">›</span>
								</a>
							</li>
						{/each}
					</ul>
				{:else}
					<div class="card flex flex-wrap items-center justify-between gap-3 px-4 py-4">
						<p class="text-sm text-gray-500">{t('tournament.now.noTables')}</p>
						{#if session.canManage}<button class="btn btn-ghost btn-sm max-sm:w-full max-sm:justify-center max-sm:py-2.5" onclick={() => (tablesOpen = true)}>{t('tournament.now.pickTables')}</button>{/if}
					</div>
				{/if}
			</section>

			{#if session.canManage && (subsFixtures.length || tour.kind === 'team' || nowTables.length)}
				<div class="flex flex-wrap gap-2">
					{#if tour.kind === 'team'}
						<button class="btn btn-ghost justify-center py-3 max-sm:flex-1" onclick={() => (subsOpen = true)}>
							⇄ {t('score.subsTitle')}
							{#if subsFixtures.length}<span class="rounded-full bg-gray-100 px-1.5 text-xs font-semibold text-gray-600 tabular-nums">{subsFixtures.length}</span>{/if}
						</button>
					{/if}
					{#if nowTables.length}
						<button class="btn btn-ghost justify-center py-3 max-sm:flex-1" onclick={() => (tablesOpen = true)}>{t('tournament.now.changeTables')}</button>
					{/if}
				</div>
			{/if}
		{:else if view === 'standings' && tour.standings}
			<section class="card mb-8 overflow-x-auto p-4 sm:p-6">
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
		{:else}
			<!-- Games: those to play (live first) or those over (last first), one list at a time -->
			<div class="mb-4 flex gap-2" role="radiogroup" aria-label={viewLabel('bracket')}>
				{#each [['todo', t('tournament.now.toPlay'), gamesToPlay.length], ['done', t('tournament.games.done'), gamesDone.length], ...(elimination ? [['bracket', t('tournament.tab.bracket'), null] as const] : [])] as const as [key, label, n] (key)}
					{@const on = gamesFilter === key}
					<button role="radio" aria-checked={on} onclick={() => (gamesFilterPick = key)}
						class="flex items-center gap-2 rounded-full px-4 py-2 text-sm font-semibold ring-1 transition max-sm:flex-1 max-sm:justify-center max-sm:px-2 {on ? 'bg-gray-900 text-white ring-gray-900' : 'bg-white text-gray-600 ring-gray-200 hover:text-gray-900'}">
						{label}{#if n !== null}<span class="text-xs tabular-nums {on ? 'text-white/60' : 'text-gray-400'}">{n}</span>{/if}
					</button>
				{/each}
			</div>
			{@const list = gamesFilter === 'todo' ? gamesToPlay : gamesDone}
			{#if gamesFilter === 'bracket'}
				{@render bracket()}
			{:else if list.length}
				<ul class="card divide-y divide-gray-100 overflow-hidden">
					{#each list as r (r.key)}
						<li>
							<button type="button" class="flex w-full items-center gap-3 px-4 py-3 text-left transition hover:bg-gray-50 active:bg-gray-100 {r.live ? 'bg-red-50/40' : ''}"
								onclick={() => ((sheetId = r.fixtureId), (sheetMatchId = r.matchId))}>
								<div class="min-w-0 flex-1">
									{#each r.sides as name, i (i)}
										{@const won = r.winner === i}
										<div class="flex items-center gap-2 {i ? 'mt-0.5' : ''}">
											<span class="min-w-0 flex-1 truncate {won ? 'font-bold text-gray-950' : 'text-gray-800'}">{name}</span>
											{#if r.scores}
												<span class="w-7 text-right font-display text-lg leading-tight font-extrabold tabular-nums {won || !r.done ? 'text-gray-950' : 'text-gray-400'}">{r.scores[i]}</span>
											{/if}
										</div>
									{/each}
									<p class="mt-1 flex min-w-0 items-center gap-1.5 text-xs text-gray-500">
										{#if r.live}<span class="h-1.5 w-1.5 shrink-0 rounded-full bg-red-500" aria-hidden="true"></span><span class="font-semibold text-red-600">{t('common.live')}</span>·{/if}
										<span class="truncate">{r.meta}</span>
									</p>
								</div>
								<span class="text-lg text-gray-400" aria-hidden="true">›</span>
							</button>
						</li>
					{/each}
				</ul>
			{:else}
				<p class="rounded-xl border-2 border-dashed border-gray-200 px-4 py-6 text-center text-sm text-gray-500">
					{gamesFilter === 'todo' ? t('tournament.games.noneToPlay') : t('tournament.games.noneDone')}
				</p>
			{/if}
			<!-- The bracket (elimination), with the first-round swap -->
			{#snippet bracket()}
			{#snippet card(f: Fixture)}
				<FixtureCard fixture={f} tournament={tour!} {tables} onopen={() => ((sheetId = f.id), (sheetMatchId = null))} swappable={swappable(f)}
					picked={pick?.fixture.id === f.id ? pick.side : null} picking={!!pick} onpick={(side) => pickSlot(f, side)} />
			{/snippet}
			{#if pick}
				<p class="mb-4 flex items-center gap-3 rounded-xl bg-white px-4 py-2.5 text-sm text-gray-700 ring-1 ring-gold-300">
					<span class="flex-1">{t('tournament.swapHint', { name: pickName ?? '' })}</span>
					<button class="btn btn-ghost btn-sm" onclick={() => (pick = null)}>{t('common.cancel')}</button>
				</p>
			{/if}
			{#if phone.current}
				<!-- Phones: one round at a time, picked above -->
				{#if columns.length > 1}
					<div class="-mx-4 mb-4 flex gap-2 overflow-x-auto px-4 pb-1" role="tablist" aria-label={t('tournament.now.roundsLabel')}>
						{#each columns as fs (roundKey(fs))}
							{@const on = shownRound && roundKey(shownRound) === roundKey(fs)}
							{@const done = fs.filter((f) => f.status === 'finished' || f.status === 'void').length}
							<button role="tab" aria-selected={!!on} onclick={() => (roundPick = roundKey(fs))}
								class="flex shrink-0 items-center gap-1.5 rounded-full px-4 py-2 text-sm font-semibold ring-1 transition {on ? 'bg-gray-900 text-white ring-gray-900' : 'bg-white text-gray-600 ring-gray-200'}">
								{#if fs.some((f) => f.status === 'live')}<span class="h-1.5 w-1.5 rounded-full bg-red-500" aria-hidden="true"></span>{/if}
								{roundLabel(fs[0].round_label)}
								<span class="text-xs tabular-nums {on ? 'text-white/60' : 'text-gray-400'}">{done}/{fs.length}</span>
							</button>
						{/each}
					</div>
				{/if}
				<div class="flex flex-col gap-3">
					{#each shownRound ?? [] as f (f.id)}{@render card(f)}{/each}
				</div>
			{:else}
				<div class="-mx-4 flex gap-5 overflow-x-auto px-4 pb-4">
					{#each columns as fixtures (roundKey(fixtures))}
						<div class="flex w-72 flex-none flex-col gap-3">
							<h3 class="eyebrow border-b border-gray-200 pb-2">{roundLabel(fixtures[0].round_label)}</h3>
							<div class="flex flex-1 flex-col justify-around gap-3">
								{#each fixtures as f (f.id)}{@render card(f)}{/each}
							</div>
						</div>
					{/each}
				</div>
			{/if}
			{/snippet}
		{/if}

		</div>

		{#if sheetFixture}
			<FixtureSheet fixture={sheetFixture} matchId={sheetMatchId} tournament={tour} {tables} from={here} onchange={load} onclose={() => ((sheetId = null), (sheetMatchId = null))}
				swappable={swappable(sheetFixture)} onswap={(side) => (pickSlot(sheetFixture!, side), (sheetId = null), setView('bracket'), (gamesFilterPick = 'bracket'))} />
		{/if}
		{#if subsOpen}
			<SubstitutionsSheet fixtures={subsFixtures} {tables} onchange={load} onclose={() => (subsOpen = false)} />
		{/if}
		{#if tablesOpen}
			<Sheet title={t('tournament.tables')} onclose={() => (tablesOpen = false)}>
				<p class="mb-3 text-sm text-gray-500">{tour.pool_table_ids?.length ? t('tournament.tablesHintOn') : t('tournament.tablesHintOff')}</p>
				<ul class="divide-y divide-gray-100 rounded-xl ring-1 ring-gray-200">
					{#each tableChoices as x (x.id)}
						<li>
							<label class="flex cursor-pointer items-center gap-3 px-4 py-3.5">
								<input type="checkbox" class="h-5 w-5" checked={tour.pool_table_ids?.includes(x.id)} onchange={() => toggleTable(x.id)} />
								<span class="flex-1 font-medium">{x.name}</span>
							</label>
						</li>
					{/each}
				</ul>
			</Sheet>
		{/if}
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
