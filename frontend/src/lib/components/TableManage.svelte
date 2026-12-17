<!--
  Managing one table, for the club's owners: the same things the scoring
  screen does (score, undo, end, start the next game, snooker points, shot
  clock, substitutions, back to the last game, clear the table), on a plain
  page of the app instead of the full-screen tablet view.
  Two ways in: signed in (tableId, /tables/[id]), or the table's public
  referee page (refereeToken, /r/[token], the QR code of the scoring screen),
  which only plays the games of that table: no games of other tables,
  substitutions, plays, clearing the table or tracker set-up.
-->
<script lang="ts">
	import { untrack, type Snippet } from 'svelte';
	import { goto } from '$app/navigation';
	import { api, photoUrl, type ApiError } from '#lib/api.ts';
	import ClipList from '#lib/components/ClipList.svelte';
	import ShotClockPanel from '#lib/components/ShotClockPanel.svelte';
	import { errorMessage, roundLabel } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { Live, live as accountLive } from '#lib/live.svelte.ts';
	import Shell from '#lib/public/Shell.svelte';
	import { raceLabel, singleRack } from '#lib/overlay/state.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import type { Branding, Fixture, Match, PoolTable, ShotClockState, Side } from '#lib/types.ts';

	type Props = { tableId?: number; refereeToken?: string };
	let props: Props = $props();
	// The referee page (no sign-in): every call by its token, live changes from its channel
	const referee = $derived(!!props.refereeToken);
	const base = $derived(props.refereeToken ? `/referee/${encodeURIComponent(props.refereeToken)}` : '');
	// The pages remount this one when the table or token changes ({#key})
	const live = untrack(() => (props.refereeToken ? new Live('RefereeChannel', { token: props.refereeToken }, false) : accountLive));
	$effect(() => {
		if (live === accountLive) return;
		live.start();
		return () => live.stop();
	});

	let table = $state<PoolTable | null>(null);
	const tableId = $derived(props.tableId ?? table?.id ?? 0);
	// Referee page: the club around it, and whether the token is unknown (or was replaced)
	let branding = $state<Branding | null>(null);
	let notFound = $state(false);
	let busy = $state(false);
	let error = $state('');
	let points = $state(1);
	// Snooker: the side whose foul is being entered (its value still to pick)
	let foulSide = $state<Side | null>(null);
	let breaker = $state<Side>('home');
	let reds = $state(15);
	let pickedId = $state<number | null>(null);
	let showPicker = $state(false);
	// The games after the one in play (or about to start), in a popup
	let showAfter = $state(false);
	// Phones: what the game is (tournament, round, rules) and the last game, behind an "i"
	let showInfo = $state(false);
	let subsOpen = $state(false);
	let tournamentGames = $state<Match[]>([]);
	let liveGames = $state<Match[]>([]);
	let tableNames = $state<Record<number, string>>({});

	const SIDES = ['home', 'away'] as const;
	const SIDE_COLOR: Record<Side, string> = { home: '#1e5aa8', away: '#b0302a' };
	const POINTS = [1, 2, 5, 10, 14, -1, -2, -15];
	// Snooker: a foul gives the opponent 4 at least, or the value of the ball involved
	const FOULS = [4, 5, 6, 7];
	const BALLS = [
		{ points: 1, color: '#c8102e' },
		{ points: 2, color: '#f2c200' },
		{ points: 3, color: '#1f8a3b' },
		{ points: 4, color: '#7a4a21' },
		{ points: 5, color: '#1e5aa8' },
		{ points: 6, color: '#f28cb1' },
		{ points: 7, color: '#111111' }
	];
	const REDS = [15, 10, 6];

	// Owners only: the others score on the scoring screen
	$effect(() => {
		if (!referee && session.user && !session.canManage) goto(`/score/${tableId}`);
	});

	const m = $derived(table?.current_match ?? null);
	const playing = $derived(m?.status === 'live');
	const last = $derived(m?.status === 'finished' ? m : null);
	const scored = $derived(!!m && SIDES.some((side) => m[side].score !== 0 || m[side].frame_points !== 0));
	const disabled = $derived(busy || !live.connected);
	const pointsMode = $derived(m?.game_type.scoring_mode === 'points');
	const framesMode = $derived(m?.game_type.scoring_mode === 'frames');

	// Next game: what the server suggests for this table first, then any other game of the same tournament(s)
	const suggested = $derived(table?.queue?.[0] ?? null);
	const choices = $derived.by(() => {
		const queue = table?.queue ?? [];
		const ids = new Set(queue.map((x) => x.id));
		const rest = tournamentGames
			.filter((x) => x.status === 'scheduled' && !ids.has(x.id))
			.sort((a, b) => Number(a.pool_table_id !== null) - Number(b.pool_table_id !== null) || (a.queue_position ?? 0) - (b.queue_position ?? 0) || a.id - b.id);
		return [...queue, ...rest];
	});
	const nextMatch = $derived(choices.find((x) => x.id === pickedId) ?? suggested);
	const tournamentIds = $derived(
		[...new Set([...(table?.queue ?? []), table?.current_match].map((x) => x?.tournament?.id).filter((id): id is number => !!id))].sort((a, b) => a - b).join(',')
	);
	const perSide = (x: Match) => (x.kind === 'doubles' ? 2 : 1);
	function blockedReason(x: Match): string | null {
		if (x.home.players.length !== perSide(x) || x.away.players.length !== perSide(x)) return t('score.pickNoLineup');
		const ids = new Set([...x.home.players, ...x.away.players].map((p) => p.id));
		const other = liveGames.find((g) => g.id !== x.id && [...g.home.players, ...g.away.players].some((p) => ids.has(p.id)));
		return other ? t('score.pickBusy', { table: (other.pool_table_id && tableNames[other.pool_table_id]) || '—' }) : null;
	}
	const whereOf = (x: Match) =>
		x.pool_table_id === tableId ? t('score.pickHere') : x.pool_table_id ? tableNames[x.pool_table_id] ?? '' : '';
	const metaParts = (match: Match) =>
		[match.name ?? match.tournament?.name, match.round_label?.key === 'friendly' ? null : roundLabel(match.round_label), match.team_match && match.rubber_number ? t('score.game', { n: match.rubber_number }) : null, match.game_type.name]
			.filter((x): x is string => !!x);
	const metaOf = (match: Match) => metaParts(match).join(' · ');
	const infoMatch = $derived(playing ? m : nextMatch);
	const infoLabels = $derived.by(() => {
		const x = infoMatch;
		if (!x) return [];
		const target = x.team_match?.target;
		return [
			...metaParts(x),
			raceLabel(x),
			target ? `${t('newMatch.teamRaceTo')} ${target}` : null,
			!playing && x.pool_table_id !== tableId ? whereOf(x) : null,
			!playing && choices.length > 1 ? t(x.id === suggested?.id ? 'score.pickSuggested' : 'score.pickChosen') : null
		].filter((label): label is string => !!label);
	});
	const initials = (name: string) =>
		name.split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join('').toUpperCase();
	// Who breaks, by lot (instead of a coin)
	const draw = () => (breaker = Math.random() < 0.5 ? 'home' : 'away');

	async function load() {
		if (!referee) return void (table = await api<PoolTable>(`/pool_tables/${tableId}`));
		try {
			const data = await api<PoolTable & { branding: Branding }>(base, { auth: false });
			const { branding: club, ...rest } = data;
			branding = club;
			table = rest;
			notFound = false;
		} catch (e) {
			if ((e as ApiError).status === 404) notFound = true;
			else error = errorMessage(e);
		}
	}
	async function loadChoices() {
		const ids = tournamentIds;
		if (!ids) return void ((tournamentGames = []), (liveGames = []));
		try {
			const [games, lives, tables] = await Promise.all([
				api<Match[]>(`/matches?status=scheduled&tournament_id=${ids}`),
				api<Match[]>('/matches?status=live'),
				api<PoolTable[]>('/pool_tables')
			]);
			tournamentGames = games;
			liveGames = lives;
			tableNames = Object.fromEntries(tables.map((x) => [x.id, x.name]));
		} catch {
			/* only the queue of this table then */
		}
	}

	$effect(() => {
		load();
		let timer: ReturnType<typeof setTimeout>;
		const reload = () => {
			clearTimeout(timer);
			timer = setTimeout(load, 150);
		};
		const off = live.on((msg) => {
			if (msg.type === 'table' && msg.table.id === tableId) {
				if ((msg.table.next_match?.id ?? null) !== (table?.queue?.[0]?.id ?? null)) reload();
				table = { ...table, ...msg.table };
			}
			if (msg.type === 'shot_clock' && msg.table_id === tableId && table) table.shot_clock = msg.shot_clock;
			if (msg.type === 'match') {
				const queued = table?.queue?.some((q) => q.id === msg.match.id);
				if (queued || (msg.match.pool_table_id === tableId && msg.match.status === 'scheduled')) reload();
			}
		}, load);
		return () => {
			clearTimeout(timer);
			off();
		};
	});
	$effect(() => {
		if (referee || playing || !tournamentIds) return;
		void tournamentIds;
		loadChoices();
		let timer: ReturnType<typeof setTimeout>;
		const off = live.on((msg) => {
			if (msg.type !== 'match') return;
			clearTimeout(timer);
			timer = setTimeout(loadChoices, 300);
		}, loadChoices);
		return () => {
			clearTimeout(timer);
			off();
		};
	});
	$effect(() => {
		if (pickedId !== null && !choices.some((x) => x.id === pickedId)) pickedId = null;
	});
	let breakerFor = 0;
	$effect(() => {
		if (nextMatch && nextMatch.id !== breakerFor) {
			breakerFor = nextMatch.id;
			breaker = nextMatch.breaking_side ?? 'home';
			reds = nextMatch.reds ?? 15;
		}
	});

	async function act(path: string, body: unknown = {}, method?: string) {
		busy = true;
		error = '';
		try {
			await api(`${base}${path}`, { body, ...(method ? { method } : {}), auth: !referee });
			await load();
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}

	// A short buzz on phones, so the referee feels the tap went in
	const buzz = () => navigator.vibrate?.(15);
	const score = (side: Side) => {
		buzz();
		act(`/matches/${m!.id}/score`, { side, points: pointsMode ? points : 1 });
	};
	const addFramePoints = (side: Side, pts: number) => {
		buzz();
		act(`/matches/${m!.id}/score`, { side, points: pts, frame: true });
	};
	const addFoul = (side: Side, pts: number) => {
		foulSide = null;
		act(`/matches/${m!.id}/score`, { side, points: pts, foul: true });
	};
	// Started by mistake (nothing scored yet): back to the games waiting to start
	const unstart = () => confirm(t('score.confirmUnstart')) && act(`/matches/${m!.id}/unstart`);
	// One "go back": takes back the last result, or the start when there is none
	async function goBack() {
		const path = `/matches/${m!.id}/undo`;
		if (scored) return act(path);
		if (!pointsMode) return unstart();
		// Points may be back at 0–0 with taps to undo (+1, -1): only the server knows
		busy = true;
		error = '';
		let nothingToUndo = false;
		try {
			await api(`${base}${path}`, { body: {}, auth: !referee });
			await load();
		} catch (e) {
			nothingToUndo = (e as ApiError).status === 422;
			if (!nothingToUndo) error = errorMessage(e);
		} finally {
			busy = false;
		}
		if (nothingToUndo) unstart();
	}
	const concede = (winner: Side) => confirm(t('score.confirmConcede', { name: m![winner].name })) && act(`/matches/${m!.id}/finish`, { winner_side: winner });
	const backToLast = (match: Match) =>
		confirm(t('score.confirmBackToLast', { home: match.home.name, away: match.away.name })) && act(`/matches/${match.id}/undo`);
	const clearTable = () => act(`/pool_tables/${tableId}/clear`);
	const start = (next: Match) =>
		act(`/matches/${next.id}/start`, { pool_table_id: tableId, breaking_side: breaker, ...(next.game_type.scoring_mode === 'frames' ? { reds } : {}) });

	$effect(() => {
		void playing;
		showAfter = false;
	});
	function closePopups(e: KeyboardEvent) {
		if (e.key === 'Escape') showAfter = showInfo = showPicker = false;
	}

	// Keep the screen on while a game is played (a phone at the table would go dark)
	$effect(() => {
		if (!playing) return;
		let lock: WakeLockSentinel | null = null;
		let gone = false;
		const take = () =>
			navigator.wakeLock
				?.request('screen')
				.then((l) => {
					if (gone) l.release();
					else lock = l;
				})
				.catch(() => {});
		take();
		// The browser drops the lock when the page is hidden: take it again on return
		const onVisible = () => document.visibilityState === 'visible' && take();
		document.addEventListener('visibilitychange', onVisible);
		return () => {
			gone = true;
			document.removeEventListener('visibilitychange', onVisible);
			lock?.release();
		};
	});

	function setShotClockState(state: ShotClockState) {
		if (table) table.shot_clock = state;
	}

	// Team match: substitutions, during a game (the game in play changes player too) or between games
	let fixture = $state<Fixture | null>(null);
	const subsMatch = $derived(playing ? m : nextMatch);
	const fixtureId = $derived(!referee && subsMatch?.team_match ? subsMatch.fixture_id : null);
	$effect(() => {
		const id = fixtureId;
		if (!id) return void (fixture = null);
		const loadFixture = () => api<Fixture>(`/fixtures/${id}`).then((f) => (fixture = f)).catch(() => {});
		loadFixture();
		return live.on((msg) => {
			if (msg.type === 'fixture' && msg.fixture.id === id) fixture = msg.fixture;
		}, loadFixture);
	});
	const canSub = $derived(!!fixture?.home?.lineup && !!fixture?.away?.lineup && (fixture.status === 'ready' || fixture.status === 'live'));
	async function substitute(side: Side, slot: number, playerId: string) {
		if (!playerId || !fixture) return;
		busy = true;
		error = '';
		try {
			fixture = await api<Fixture>(`/fixtures/${fixture.id}/substitute`, { body: { side, slot, player_id: Number(playerId), live: playing } });
			await load();
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}
</script>

{#snippet dot(side: Side)}
	<span class="h-2.5 w-2.5 shrink-0 rounded-full" style:background={SIDE_COLOR[side]}></span>
{/snippet}

{#snippet infoButton()}
	{#if infoMatch || last}
		<button class="absolute top-3 right-3 grid h-9 w-9 place-items-center rounded-full text-gray-500 ring-1 ring-gray-200 hover:text-gray-900 sm:hidden"
			aria-haspopup="dialog" aria-label={t('manage.info')} title={t('manage.info')} onclick={() => (showInfo = true)}>
			<svg viewBox="0 0 24 24" class="h-5 w-5" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" aria-hidden="true"><path d="M12 11v7M12 6.5v.01" /></svg>
		</button>
	{/if}
{/snippet}

{#snippet substitutions()}
{#if table && canSub && fixture}
	<!-- Team match: swap a player for the next games of a position (and the game in play) -->
	<details bind:open={subsOpen} class="card min-w-0 p-4 sm:p-5 {playing ? 'sm:order-last lg:col-span-2' : 'mb-4'}">
		<summary class="cursor-pointer text-lg font-semibold">{t('score.subsTitle')}</summary>
		<p class="mt-2 mb-4 text-sm text-gray-600">{t(playing ? 'score.subsLiveHint' : 'score.subsHint')}</p>
		<div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
			{#each SIDES as side (side)}
				{@const lineup = fixture[side]?.lineup}
				<div class="min-w-0 rounded-xl p-3 ring-1 ring-gray-200 sm:p-4">
					<div class="mb-3 flex items-center gap-2 font-bold">{@render dot(side)}<span class="truncate">{fixture[side]?.display_name}</span></div>
					<div class="space-y-2">
						{#each lineup?.slots ?? [] as slot, i (i)}
							{@const options = (lineup?.bench ?? []).filter((p) => p.reserve || p.starter_slot === i)}
							{@const inPlay = playing && !!m?.[side].players.some((p) => p.id === slot.current.id)}
							<div class="flex items-center gap-3">
								<span class="w-6 font-bold text-gray-400 tabular-nums">{i + 1}º</span>
								<span class="min-w-0 flex-1 truncate">
									{slot.current.display_name}
									{#if inPlay}<span class="text-xs font-semibold text-gold-700">· {t('score.subsInPlay')}</span>{/if}
								</span>
								{#if options.length}
									<select class="field w-28 shrink-0 py-1 text-sm sm:w-36"value="" {disabled} onchange={(e) => substitute(side, i, e.currentTarget.value)} aria-label={t('fixture.substitute')}>
										<option value="">{t('score.subsSwap')}</option>
										{#each options as p (p.id)}<option value={p.id}>{p.display_name}</option>{/each}
									</select>
								{/if}
							</div>
						{/each}
					</div>
					{#if !lineup?.bench.length}<p class="mt-3 text-xs text-gray-500">{t('score.subsNoBench')}</p>{/if}
				</div>
			{/each}
		</div>
	</details>
{/if}
{/snippet}

<!-- A popup: never taller than the screen, its content scrolls between the title and the close button -->
{#snippet popup(title: string, close: () => void, content: Snippet, width = 'max-w-md', only = '')}
	<div class="fixed inset-0 z-40 flex bg-black/50 p-3 backdrop-blur-sm sm:p-6 {only}" role="dialog" aria-modal="true" aria-label={title}
		tabindex="-1" onclick={(e) => e.target === e.currentTarget && close()} onkeydown={closePopups}>
		<div class="card m-auto flex max-h-full w-full min-w-0 flex-col overflow-hidden {width}">
			<h2 class="shrink-0 px-4 pt-4 pb-2 text-lg sm:px-6 sm:pt-6">{title}</h2>
			<div class="min-h-0 flex-1 overflow-y-auto overscroll-contain px-4 py-1 sm:px-6">{@render content()}</div>
			<div class="flex shrink-0 justify-center px-4 pt-3 pb-4 sm:px-6">
				<button class="btn btn-ghost" onclick={close}>{t('public.close')}</button>
			</div>
		</div>
	</div>
{/snippet}

{#snippet afterGame(game: Match, n: number)}
	<span class="w-5 shrink-0 text-sm text-gray-400 tabular-nums">{n}.</span>
	<span class="min-w-0 flex-1">
		<span class="block font-semibold break-words">{game.home.name} <span class="font-normal text-gray-400">{t('common.vs')}</span> {game.away.name}</span>
		{#if game.team_match}<span class="block text-sm break-words text-gray-600">{game.team_match.home.name} {t('common.vs')} {game.team_match.away.name}</span>{/if}
		<span class="block text-xs break-words text-gray-500">{metaOf(game)} · {raceLabel(game)}</span>
	</span>
	{#if !playing && game.id === suggested?.id}<span class="badge shrink-0 bg-gray-100 text-gray-600">{t('score.pickSuggested')}</span>{/if}
{/snippet}

<!-- Before a game starts, a tap on one plays it next -->
{#snippet afterContent()}
	{@const queue = table?.queue ?? []}
	{@const games = playing ? queue : queue.filter((x) => x.id !== nextMatch?.id)}
	{#if !playing && games.length}<p class="mb-1 text-sm text-gray-500">{t('manage.queueTap')}</p>{/if}
	{#each games as game (game.id)}
		{#if playing}
			<div class="flex gap-3 border-b border-gray-100 py-3 last:border-0">{@render afterGame(game, queue.indexOf(game) + 1)}</div>
		{:else}
			<button class="flex w-full gap-3 border-b border-gray-100 py-3 text-left last:border-0 hover:bg-gray-50"
				onclick={() => ((pickedId = game.id === suggested?.id ? null : game.id), (showAfter = false))}>{@render afterGame(game, queue.indexOf(game) + 1)}</button>
		{/if}
	{:else}
		<p class="py-3 text-sm text-gray-600">{t('score.noQueue')}</p>
	{/each}
{/snippet}

<!-- Phones: what is played, and the last game (ended by mistake? go back to it) -->
{#snippet infoContent()}
	{#if infoMatch}
		<ul class="divide-y divide-gray-100 text-sm text-gray-700">
			{#each infoLabels as label, i (i)}<li class="py-2.5 break-words">{label}</li>{/each}
		</ul>
	{/if}
	{#if last}
		<div class={infoMatch ? 'mt-3 border-t border-gray-200 pt-4' : ''}>
			{#if infoMatch}<h2 class="mb-1 text-lg">{t('score.lastGame')}</h2>{/if}
			<p class="text-sm break-words text-gray-600">
				{last.home.name} {singleRack(last) ? t('common.vs') : `${last.home.score} – ${last.away.score}`} {last.away.name}{last.winner_side ? ` · ${t('score.wins', { name: last[last.winner_side].name })}` : ''}
			</p>
			<div class="mt-3 flex flex-wrap gap-2">
				<button class="btn btn-ghost btn-sm" {disabled} onclick={() => ((showInfo = false), backToLast(last!))}>{t('score.backToLast')}</button>
				{#if !referee}<button class="btn btn-ghost btn-sm" {disabled} onclick={() => ((showInfo = false), clearTable())}>{t('score.clear')}</button>{/if}
			</div>
		</div>
	{/if}
{/snippet}

<!-- Any game of the tournament may be played next: the queue is only a suggestion -->
{#snippet pickerContent()}
	<p class="mb-4 text-sm text-gray-500">{t('score.pickHint')}</p>
	<ul class="space-y-2">
		{#each choices as game (game.id)}
			{@const reason = blockedReason(game)}
			{@const current = game.id === nextMatch?.id}
			<li>
				<button class="flex w-full items-center gap-3 rounded-xl px-4 py-3 text-left ring-1 transition disabled:cursor-not-allowed disabled:opacity-50 {current ? 'bg-gold-100 ring-gold-400' : 'ring-gray-200 hover:bg-gray-50'}"
					disabled={!!reason && !current} aria-pressed={current} onclick={() => ((pickedId = game.id === suggested?.id ? null : game.id), (showPicker = false))}>
					<span class="min-w-0 flex-1">
						<span class="block truncate font-semibold">{game.home.name} <span class="text-gray-400">{t('common.vs')}</span> {game.away.name}</span>
						<span class="block truncate text-xs text-gray-500">{#if whereOf(game)}<span class="sm:hidden">{whereOf(game)} · </span>{/if}{metaOf(game)}{reason ? ` · ${reason}` : ''}</span>
					</span>
					<span class="hidden shrink-0 text-xs text-gray-500 sm:inline">{whereOf(game)}</span>
					{#if game.id === suggested?.id}<span class="badge shrink-0 bg-gray-100 text-gray-600">{t('score.pickSuggested')}</span>{/if}
				</button>
			</li>
		{/each}
	</ul>
{/snippet}

{#snippet afterButton()}
	<button class="btn btn-ghost max-sm:flex-1 max-sm:px-3! max-sm:py-3" aria-haspopup="dialog" onclick={() => (showAfter = true)}>
		<svg viewBox="0 0 24 24" class="h-4 w-4 shrink-0" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 6h11M9 12h11M9 18h11M4 6h.01M4 12h.01M4 18h.01" /></svg>
		{t('score.later')}
	</button>
{/snippet}

<!-- Between games, as during one: "go back" (phones only: the result that ended the last game; from sm up it is in its card) and the games after -->
{#snippet betweenGames()}
	{#if last || nextMatch}
		<div class="mt-4 flex flex-wrap items-center justify-center gap-2 border-t border-gray-100 pt-4 {nextMatch ? '' : 'sm:hidden'}">
			{#if last}
				<button class="btn btn-ghost max-sm:flex-1 max-sm:px-3! max-sm:py-3 sm:hidden" {disabled} onclick={() => backToLast(last!)}>{t('score.unstart')}</button>
			{/if}
			{#if nextMatch}{@render afterButton()}{/if}
		</div>
	{/if}
{/snippet}

{#snippet body()}
{#if busy}
	<!-- A tap on its way to the server -->
	<div class="sending pointer-events-none fixed inset-x-0 top-0 z-50 h-0.5 bg-gray-900/60" role="status" aria-label={t('manage.sending')}></div>
{/if}
{#if table && !live.connected}
	<!-- The buttons wait for the connection: say so -->
	<p class="sticky top-2 z-30 mb-4 flex items-center gap-2 rounded-xl bg-gray-900 px-4 py-2.5 text-sm font-medium text-white shadow-lg" role="status">
		<span class="h-2 w-2 shrink-0 animate-pulse rounded-full bg-red-400"></span>{t('manage.reconnecting')}
	</p>
{/if}
<!-- Phones: one line (title and state); the eyebrow and the table's live from sm up -->
<header class="mb-4 flex flex-wrap items-center gap-3 sm:mb-6 sm:items-end">
	{#if !referee}<a href="/dashboard" class="grid h-10 w-10 shrink-0 place-items-center rounded-full text-gray-500 ring-1 ring-gray-200 transition hover:text-gray-900 sm:mb-1" aria-label={t('common.back')}>←</a>{/if}
	<div class="min-w-0 flex-1">
		<p class="eyebrow mb-1 hidden sm:block">{t(referee ? 'referee.eyebrow' : 'manage.eyebrow')}</p>
		<div class="flex min-w-0 items-center gap-3">
			<h1 class="page-title min-w-0 truncate max-sm:text-2xl!">{table?.name ?? '…'}</h1>
			{#if !live.connected}
				<span class="badge shrink-0 bg-red-100 text-red-700">{t('score.offline')}</span>
			{:else if playing}
				<span class="badge badge-live shrink-0">{t('common.live')}</span>
			{:else}
				<span class="badge shrink-0 bg-gray-100 text-gray-600">{last ? t('common.final') : t('common.free')}</span>
			{/if}
		</div>
		{#if table && !referee}
			<!-- The YouTube live the table is on, where plays are cut from -->
			<p class="mt-1 hidden text-sm text-gray-600 sm:block">
				{#if table.live_stream}
					{t('lives.tableOn')}
					<a class="font-semibold underline decoration-gray-300 underline-offset-2 hover:decoration-gray-600" href="/tables?live={table.live_stream.id}#live-{table.live_stream.id}">{table.live_stream.name}</a>
					{#if !table.live_stream.ready}<span class="text-gray-500">({t('lives.notReady')})</span>{/if}
				{:else}
					{t('lives.tableNone')} <a class="underline decoration-gray-300 underline-offset-2 hover:decoration-gray-600" href="/tables">{t('lives.title')}</a>
				{/if}
			</p>
		{/if}
	</div>
	{#if !referee}<a href="/score/{tableId}" class="btn btn-ghost btn-sm sm:mb-1">{t('manage.scoringScreen')} ↗</a>{/if}
</header>

{#if error}<p class="alert-error mb-4">{error}</p>{/if}

{#if notFound}
	<p class="card p-6 text-center text-gray-600">{t('referee.notFound')}</p>
{:else if !table}
	<p class="text-gray-500">{t('common.loading')}</p>
{:else if m && playing}
	{@const tm = m.team_match}
	<!-- Single racks: the team score is the big one, the sides only say who plays -->
	{@const single = singleRack(m)}
	{@const canConcede = pointsMode || m.target > 1}
	{@const dots = !pointsMode && m.target > 1 && m.target <= 21}
	<div class="mb-4 grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1fr)_20rem]">
	<section class="card relative min-w-0 p-3 sm:p-5">
		{@render infoButton()}
		<div class="mb-3 flex min-h-9 flex-wrap items-center justify-between gap-x-2 gap-y-1 sm:mb-4 sm:min-h-0">
			<h2 class="text-lg">{t('manage.nowPlaying')}</h2>
			<p class="text-sm text-gray-500 max-sm:hidden">{metaOf(m)} · {raceLabel(m)}</p>
		</div>
		{#if tm}
			<p class="mb-3 flex items-center justify-center gap-2 rounded-xl bg-gray-50 px-3 py-2 text-sm sm:mb-4 sm:gap-3 sm:px-4">
				<span class="min-w-0 truncate font-semibold">{tm.home.name}</span>
				<span class="shrink-0 font-display font-extrabold tabular-nums {single ? 'text-4xl sm:text-5xl' : 'text-lg'}">{tm.home.score} – {tm.away.score}</span>
				<span class="min-w-0 truncate font-semibold">{tm.away.name}</span>
				{#if tm.target}<span class="hidden shrink-0 text-gray-500 sm:inline">· {t('common.raceToLower', { n: tm.target })}</span>{/if}
			</p>
		{/if}

		<!-- One column per side, always side by side: the name and score are the button that scores -->
		<div class="grid grid-cols-2 gap-2 sm:gap-4">
			{#each SIDES as side (side)}
				<div class="flex min-w-0 flex-col items-center gap-2 rounded-xl ring-1 ring-gray-200 sm:gap-3" style:border-top="4px solid {SIDE_COLOR[side]}">
					<button class="flex w-full min-w-0 flex-col items-center gap-1 rounded-xl px-2 pt-3 pb-2 transition hover:bg-gray-50 active:scale-[0.98] active:bg-gray-100 disabled:opacity-50 sm:gap-2 sm:px-4 sm:pt-4"
						{disabled} onclick={() => score(side)}
						aria-label={`${m[side].name}: ${single ? t('score.wonGame') : pointsMode ? `${points > 0 ? '+' : ''}${points}` : m.target === 1 ? t('manage.winGame') : framesMode ? t('manage.addFrame') : t('manage.addRack')}`}>
						<span class="flex max-w-full min-w-0 items-center gap-1.5 sm:gap-2">
							{@render dot(side)}
							<span class="truncate font-bold {single ? 'text-lg sm:text-2xl' : 'sm:text-lg'}">{m[side].name}</span>
						</span>
						<span class="flex h-6 items-center">
							{#if m.breaking_side === side}<span class="badge bg-gold-100 text-gold-700">{t('score.breaks')}</span>{/if}
						</span>
						{#if !single}
							{#key m[side].score}
								<span class="bump font-display text-6xl leading-none font-extrabold tabular-nums sm:text-7xl">{m[side].score}</span>
							{/key}
						{/if}
						{#if dots}
							<span class="mt-1 flex flex-wrap justify-center gap-1" aria-hidden="true">
								{#each Array(m.target) as _, i (i)}
									<span class="h-1.5 w-1.5 rounded-full sm:h-2 sm:w-2 {i < m[side].score ? '' : 'bg-gray-200'}" style:background={i < m[side].score ? SIDE_COLOR[side] : null}></span>
								{/each}
							</span>
						{/if}
						{#if framesMode}
							<span class="mt-1 flex flex-col items-center gap-0.5">
								<span class="text-xs text-gray-500 sm:text-sm">{t('score.framePoints')}</span>
								{#key m[side].frame_points}
									<b class="bump font-display text-3xl leading-none font-bold text-gray-900 tabular-nums sm:text-4xl">{m[side].frame_points}</b>
								{/key}
							</span>
						{/if}
						<span class={single ? 'my-2 max-w-full truncate rounded-full bg-gray-100 px-4 py-2.5 text-sm font-bold text-gray-900 ring-1 ring-gray-200 sm:px-6 sm:text-base' : 'mt-1 text-xs font-semibold text-gray-400'}>
							{single ? t('score.wonGame') : pointsMode ? `${points > 0 ? '+' : ''}${points}` : m.target === 1 ? t('manage.winGame') : framesMode ? t('manage.addFrame') : t('manage.addRack')}
						</span>
					</button>
					{#if framesMode}
						<div class="flex flex-wrap justify-center gap-1 px-2 sm:gap-1.5">
							{#each BALLS as ball (ball.points)}
								<button class="ball grid h-9 w-9 place-items-center text-sm font-bold tabular-nums disabled:opacity-40 sm:h-10 sm:w-10 sm:text-base
									{ball.points === 2 || ball.points === 6 ? 'text-black' : 'text-white'}"
									style:background-color={ball.color} {disabled} aria-label={t('score.addFramePoints', { name: m[side].name })}
									onclick={() => addFramePoints(side, ball.points)}>+{ball.points}</button>
							{/each}
						</div>
						{#if foulSide === side}
							<div class="flex w-full flex-col items-center gap-2 border-t border-gray-100 px-2 pt-3 pb-3">
								<span class="max-w-full truncate text-xs text-gray-500">{t('score.foulBy', { name: m[side].name, opponent: m[side === 'home' ? 'away' : 'home'].name })}</span>
								<div class="flex flex-wrap items-center justify-center gap-1.5">
									{#each FOULS as p (p)}
										<button class="btn btn-sm btn-ghost tabular-nums" {disabled} onclick={() => addFoul(side, p)}>+{p}</button>
									{/each}
									<button class="btn btn-sm" onclick={() => (foulSide = null)}>{t('common.cancel')}</button>
								</div>
							</div>
						{:else}
							<button class="btn btn-sm btn-ghost mb-3" {disabled} onclick={() => (foulSide = side)}>{t('score.foul')}</button>
						{/if}
					{:else}
						<span class="pb-1"></span>
					{/if}
				</div>
			{/each}
		</div>

		{#if pointsMode}
			<div class="mt-4 flex flex-wrap items-center justify-center gap-1.5">
				<span class="mr-1 text-sm font-semibold text-gray-600">{t('score.perTap')}</span>
				{#each POINTS as p (p)}
					<button class="min-w-11 rounded-full px-3 py-1.5 text-sm font-bold tabular-nums ring-1 transition
						{points === p ? 'bg-gray-900 text-white ring-gray-900' : p < 0 ? 'text-red-600 ring-red-200' : 'ring-gray-200 hover:bg-gray-50'}"
						aria-pressed={points === p} onclick={() => (points = p)}>{p > 0 ? `+${p}` : p}</button>
				{/each}
			</div>
		{/if}
		{#if framesMode && m.points_remaining !== null}
			<p class="mt-4 text-center text-sm text-gray-600">
				{t('score.pointsRemaining')}: <b class="tabular-nums">{m.points_remaining}</b> ·
				{t('score.pointsLead')}: <b class="tabular-nums">{Math.abs(m.home.frame_points - m.away.frame_points)}</b>
			</p>
		{/if}

		<!-- One "go back" (the last result, or the start when nothing is scored) and the games after this one.
		     Not on phones: "X wins", which a thumb could hit -->
		<div class="mt-4 flex flex-wrap items-center justify-center gap-2 border-t border-gray-100 pt-4 sm:mt-5">
			<button class="btn btn-ghost max-sm:flex-1 max-sm:px-3! max-sm:py-3" {disabled} onclick={goBack}>{t('score.unstart')}</button>
			{@render afterButton()}
			{#if canConcede}
				{#each SIDES as side (side)}
					<button class="btn btn-ghost max-w-full min-w-0 max-sm:hidden" {disabled} onclick={() => concede(side)}><span class="truncate">{t('score.wins', { name: m[side].name })}</span></button>
				{/each}
			{/if}
		</div>
	</section>

	<!-- Phones: before the shot clock; from sm up after it, across the page -->
	{@render substitutions()}

	<!-- Shot clock: a card here from lg up; on phones and tablets a bar fixed at the bottom while it is on -->
	<div class="min-w-0 lg:sticky lg:top-4">
		<ShotClockPanel
			path={referee ? `${base}/shot_clock` : `/pool_tables/${tableId}/shot_clock`}
			auth={!referee}
			state={table.shot_clock}
			names={{ home: m.home.name, away: m.away.name }}
			colors={SIDE_COLOR}
			disabled={!live.connected}
			onchange={setShotClockState}
			onerror={(e) => (error = errorMessage(e))} />
	</div>
	</div>
{:else}
	{#if last}
		<!-- The game just played: who won, big. Not on phones: going back to it is in the "i" there -->
		<section class="card mb-4 p-4 max-sm:hidden sm:p-5">
			<div class="mb-2 flex items-center justify-between gap-3">
				<span class="text-sm font-semibold text-gray-500">{t('score.lastGame')}</span>
				<span class="flex items-center gap-2">
					<button class="btn btn-ghost btn-sm" {disabled} onclick={() => backToLast(last!)}>{t('score.backToLast')}</button>
					{#if !referee}<button class="btn btn-ghost btn-sm" {disabled} onclick={clearTable}>{t('score.clear')}</button>{/if}
				</span>
			</div>
			<div class="grid grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] items-center gap-3">
				{#each SIDES as side, j (side)}
					{#if j === 1}
						{#if singleRack(last)}
							<span class="text-sm text-gray-400">{t('common.vs')}</span>
						{:else}
							<span class="font-display text-3xl font-extrabold tabular-nums">{last.home.score} – {last.away.score}</span>
						{/if}
					{/if}
					<span class="flex min-w-0 items-center gap-2 {j === 0 ? 'justify-end text-right' : ''} {last.winner_side === side ? 'font-bold text-gray-900' : 'text-gray-400'}">
						{#if j === 1}{@render dot(side)}{/if}
						<span class="truncate">{last[side].name}</span>
						{#if j === 0}{@render dot(side)}{/if}
					</span>
				{/each}
			</div>
			{#if last.winner_side}
				<p class="mt-1 text-center text-xs font-semibold text-gray-500">{t('score.wins', { name: last[last.winner_side].name })}</p>
			{/if}
		</section>
	{/if}

	<section class="card relative mb-4 min-w-0 p-4 sm:p-5">
		{@render infoButton()}
		{#if nextMatch}
			{@const next = nextMatch}
			{@const reason = blockedReason(next)}
			{@const tmNext = next.team_match}
			<!-- What it is, as small chips -->
			<div class="mb-4 flex flex-wrap items-center gap-x-3 gap-y-2">
				<h2 class="text-lg">{t('manage.next')}</h2>
				<span class="flex min-w-0 flex-wrap gap-1.5 max-sm:hidden">
					{#each [...metaParts(next), raceLabel(next), next.pool_table_id !== tableId ? whereOf(next) : null].filter(Boolean) as chip (chip)}
						<span class="badge max-w-full truncate bg-gray-100 text-gray-600">{chip}</span>
					{/each}
					{#if choices.length > 1}
						<span class="badge bg-white text-gray-500 ring-1 ring-gray-200">{next.id === suggested?.id ? t('score.pickSuggested') : t('score.pickChosen')}</span>
					{/if}
				</span>
			</div>
			{#if tmNext}
				<p class="mb-3 flex items-center justify-center gap-2 rounded-xl bg-gray-50 px-3 py-2 text-sm sm:gap-3 sm:px-4">
					<span class="min-w-0 truncate font-semibold">{tmNext.home.name}</span>
					<span class="shrink-0 font-display text-lg font-extrabold tabular-nums">{tmNext.home.score} – {tmNext.away.score}</span>
					<span class="min-w-0 truncate font-semibold">{tmNext.away.name}</span>
				</p>
			{/if}

			<!-- The two sides as in the game; a tap on one says it breaks -->
			<div class="grid grid-cols-2 gap-2 sm:gap-4" role="radiogroup" aria-label={t('score.whoBreaks')}>
				{#each SIDES as side (side)}
					{@const breaks = breaker === side}
					<button role="radio" aria-checked={breaks}
						class="flex min-w-0 flex-col items-center gap-2 rounded-xl px-2 pt-3 pb-3 text-center transition active:scale-[0.98] sm:px-4 sm:pt-4
							{breaks ? 'bg-gray-50 ring-2 ring-gray-900' : 'ring-1 ring-gray-200 hover:bg-gray-50'}"
						style:border-top="4px solid {SIDE_COLOR[side]}" onclick={() => (breaker = side)}>
						{#if next.team_match}
							<span class="max-w-full truncate text-xs font-semibold tracking-wide text-gray-500 uppercase">{next.team_match[side].name}</span>
						{/if}
						{#if next[side].players.length}
							<span class="flex flex-wrap justify-center gap-1.5">
								{#each next[side].players as p (p.id)}
									{#if p.photo_url}
										<img src={photoUrl(p.photo_url)} alt="" loading="lazy" class="h-12 w-12 rounded-full object-cover ring-2 ring-white sm:h-14 sm:w-14" style:background={SIDE_COLOR[side]} />
									{:else}
										<span class="grid h-12 w-12 place-items-center rounded-full font-bold text-white ring-2 ring-white sm:h-14 sm:w-14" style:background={SIDE_COLOR[side]}>{initials(p.display_name)}</span>
									{/if}
								{/each}
							</span>
						{/if}
						<span class="max-w-full font-bold break-words sm:text-lg">{next[side].name}</span>
						<span class="flex h-6 items-center">
							{#if breaks}<span class="badge bg-gold-100 text-gold-700">{t('score.breaks')}</span>{/if}
						</span>
					</button>
				{/each}
			</div>
			<div class="mt-2 flex items-center justify-center gap-3 text-sm text-gray-500">
				<span>{t('manage.tapBreaker')}</span>
				<button class="font-semibold text-gray-700 underline decoration-gray-300 underline-offset-2 hover:decoration-gray-600" onclick={draw}>{t('manage.draw')}</button>
			</div>

			{#if next.game_type.scoring_mode === 'frames'}
				<div class="mt-4 flex flex-wrap items-center justify-center gap-2">
					<span class="text-sm font-semibold text-gray-700">{t('score.reds')}</span>
					{#each REDS as n (n)}
						<button class="btn btn-sm {reds === n ? 'btn-dark' : 'btn-ghost'}" aria-pressed={reds === n} onclick={() => (reds = n)}>{n}</button>
					{/each}
				</div>
			{/if}

			{#if !referee && choices.length > 1}
				<!-- Games of the tournament(s) on other tables or none (the ones of this table are in the list below) -->
				<div class="mt-4 flex flex-wrap items-center justify-center gap-x-4 gap-y-2">
					<button class="btn btn-ghost btn-sm max-w-full min-w-0" onclick={() => (showPicker = true)}>
						<span class="truncate">{t('score.pickOther', { n: choices.length })}</span>
					</button>
					{#if suggested && next.id !== suggested.id}
						<button class="text-sm font-semibold text-gray-500 hover:text-gray-900 hover:underline" onclick={() => (pickedId = null)}>{t('score.pickBack')}</button>
					{/if}
				</div>
			{/if}

			<!-- Why it cannot start yet, above the button -->
			{#if reason}
				<p class="mt-4 flex items-start gap-2 rounded-xl bg-amber-50 px-4 py-3 text-sm text-amber-900 ring-1 ring-amber-200" role="status">
					<span aria-hidden="true">⚠</span><span>{reason}</span>
				</p>
			{/if}

			<!-- Start: on phones a bar fixed at the bottom, where the shot clock will be -->
			<div class="mt-4 border-gray-200 max-sm:fixed max-sm:inset-x-0 max-sm:bottom-0 max-sm:z-30 max-sm:mt-0 max-sm:border-t max-sm:bg-white/95 max-sm:px-4 max-sm:pt-3 max-sm:shadow-[0_-8px_24px_-12px_rgb(0_0_0/0.25)] max-sm:backdrop-blur sm:flex sm:justify-center sm:border-t sm:border-gray-100 sm:pt-4"
				style:padding-bottom="max(0.75rem, env(safe-area-inset-bottom))">
				<button class="btn btn-primary w-full justify-center py-4 text-base sm:w-auto sm:min-w-64" disabled={disabled || !!reason} onclick={() => start(next)}>
					<span class="btn-icon">▶</span>{t('score.start')}
				</button>
			</div>

			{@render betweenGames()}
		{:else if referee}
			<!-- Nothing to play here yet: the page follows the table on its own -->
			<div class="flex flex-col items-center gap-2 py-8 text-center">
				<span class="relative flex h-3 w-3">
					<span class="absolute inline-flex h-full w-full animate-ping rounded-full bg-gray-400 opacity-60"></span>
					<span class="relative inline-flex h-3 w-3 rounded-full bg-gray-500"></span>
				</span>
				<p class="mt-2 font-semibold text-gray-800">{t('referee.waiting')}</p>
				<p class="max-w-sm text-sm text-gray-500">{t('referee.waitingHint')}</p>
			</div>
		{:else}
			<h2 class="mb-4 text-lg">{t('manage.next')}</h2>
			<div class="flex flex-wrap items-center gap-3">
				<p class="text-gray-600">{t('score.noQueue')}</p>
				<a class="btn btn-dark btn-sm" href="/matches/new?table={tableId}">{t('nav.newMatch')}</a>
			</div>
		{/if}
		{#if !nextMatch}{@render betweenGames()}{/if}
	</section>
	{#if nextMatch}<div class="h-24 sm:hidden"></div>{/if}
{/if}

{#if !playing}{@render substitutions()}{/if}

{#if !referee && m?.clips?.length}
	<!-- Plays saved from the table's YouTube live -->
	<section class="card mb-4 p-4 sm:p-5">
		<h2 class="mb-2 text-lg">{t('clips.title')}</h2>
		<ClipList clips={m.clips} ondelete={(clip) => act(`/matches/${m.id}/clips/${clip.id}`, undefined, 'DELETE')} />
	</section>
{/if}

{#if showAfter && (playing || nextMatch)}
	{@render popup(t('score.upNext'), () => (showAfter = false), afterContent)}
{/if}
{#if showInfo && (infoMatch || last)}
	{@render popup(t(playing ? 'manage.nowPlaying' : infoMatch ? 'manage.next' : 'score.lastGame'), () => (showInfo = false), infoContent, 'max-w-md', 'sm:hidden')}
{/if}
{#if showPicker && !playing && choices.length > 1}
	{@render popup(t('score.pickTitle'), () => (showPicker = false), pickerContent, 'max-w-2xl')}
{/if}
{/snippet}

<svelte:window onkeydown={closePopups} />

{#if referee}
	<Shell {branding} status={live.status}>{@render body()}</Shell>
{:else}
	{@render body()}
{/if}

<style>
	/* The score that just changed: a short pop */
	.bump {
		animation: bump 0.35s ease-out;
	}
	@keyframes bump {
		from {
			transform: scale(1.18);
			opacity: 0.6;
		}
	}
	/* A tap on its way to the server: a thin line sweeping the top */
	.sending {
		transform-origin: left;
		animation: sending 0.9s ease-in-out infinite;
	}
	@keyframes sending {
		from {
			transform: scaleX(0);
		}
		to {
			transform: scaleX(1);
			opacity: 0.2;
		}
	}
	@media (prefers-reduced-motion: reduce) {
		.bump,
		.sending {
			animation: none;
		}
	}
</style>
