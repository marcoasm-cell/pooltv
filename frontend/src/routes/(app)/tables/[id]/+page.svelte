<!--
  Managing one table, for the club's owners: the same things the scoring
  screen does (score, undo, end, start the next game, snooker points, shot
  clock, substitutions, back to the last game, clear the table), on a plain
  page of the app instead of the full-screen tablet view.
-->
<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api } from '#lib/api.ts';
	import ClipList from '#lib/components/ClipList.svelte';
	import ShotClockPanel from '#lib/components/ShotClockPanel.svelte';
	import { errorMessage, roundLabel } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { live } from '#lib/live.svelte.ts';
	import { raceLabel } from '#lib/overlay/state.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import type { Fixture, Match, PoolTable, ShotClockState, Side } from '#lib/types.ts';

	const tableId = $derived(Number(page.params.id));
	let table = $state<PoolTable | null>(null);
	let busy = $state(false);
	let error = $state('');
	let points = $state(1);
	// Snooker: the side whose foul is being entered (its value still to pick)
	let foulSide = $state<Side | null>(null);
	let breaker = $state<Side>('home');
	let reds = $state(15);
	let pickedId = $state<number | null>(null);
	let showPicker = $state(false);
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
		if (session.user && !session.canManage) goto(`/score/${tableId}`);
	});

	const m = $derived(table?.current_match ?? null);
	const playing = $derived(m?.status === 'live');
	const last = $derived(m?.status === 'finished' ? m : null);
	const disabled = $derived(busy || !live.connected);
	const pointsMode = $derived(m?.game_type.scoring_mode === 'points');
	const framesMode = $derived(m?.game_type.scoring_mode === 'frames');

	// Next game: the table's queue first, then any other game of the same tournament(s)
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
		x.pool_table_id === tableId ? t('score.pickHere') : x.pool_table_id ? tableNames[x.pool_table_id] ?? '' : t('score.pickNoTable');
	const metaOf = (match: Match) =>
		[match.name ?? match.tournament?.name, match.round_label?.key === 'friendly' ? null : roundLabel(match.round_label), match.team_match && match.rubber_number ? t('score.game', { n: match.rubber_number }) : null, match.game_type.name]
			.filter(Boolean)
			.join(' · ');

	async function load() {
		table = await api<PoolTable>(`/pool_tables/${tableId}`);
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
		if (playing || !tournamentIds) return;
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
			await api(path, { body, ...(method ? { method } : {}) });
			await load();
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}

	const score = (side: Side) => act(`/matches/${m!.id}/score`, { side, points: pointsMode ? points : 1 });
	const addFramePoints = (side: Side, pts: number) => act(`/matches/${m!.id}/score`, { side, points: pts, frame: true });
	const addFoul = (side: Side, pts: number) => {
		foulSide = null;
		act(`/matches/${m!.id}/score`, { side, points: pts, foul: true });
	};
	const undo = () => act(`/matches/${m!.id}/undo`);
	const concede = (winner: Side) => confirm(t('score.confirmConcede', { name: m![winner].name })) && act(`/matches/${m!.id}/finish`, { winner_side: winner });
	const backToLast = (match: Match) =>
		confirm(t('score.confirmBackToLast', { home: match.home.name, away: match.away.name })) && act(`/matches/${match.id}/undo`);
	const clearTable = () => act(`/pool_tables/${tableId}/clear`);
	const start = (next: Match) =>
		act(`/matches/${next.id}/start`, { pool_table_id: tableId, breaking_side: breaker, ...(next.game_type.scoring_mode === 'frames' ? { reds } : {}) });

	function setShotClockState(state: ShotClockState) {
		if (table) table.shot_clock = state;
	}

	// Team match: substitutions, during a game (the game in play changes player too) or between games
	let fixture = $state<Fixture | null>(null);
	const subsMatch = $derived(playing ? m : nextMatch);
	const fixtureId = $derived(subsMatch?.team_match ? subsMatch.fixture_id : null);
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

<header class="mb-6 flex flex-wrap items-end gap-3">
	<a href="/tables" class="mb-1 grid h-10 w-10 shrink-0 place-items-center rounded-full text-gray-500 ring-1 ring-gray-200 transition hover:text-gray-900" aria-label={t('common.back')}>←</a>
	<div class="min-w-0 flex-1">
		<p class="eyebrow mb-1">{t('manage.eyebrow')}</p>
		<div class="flex flex-wrap items-center gap-3">
			<h1 class="page-title truncate">{table?.name ?? '…'}</h1>
			{#if !live.connected}
				<span class="badge bg-red-100 text-red-700">{t('score.offline')}</span>
			{:else if playing}
				<span class="badge badge-live">{t('common.live')}</span>
			{:else}
				<span class="badge bg-gray-100 text-gray-600">{last ? t('common.final') : t('common.free')}</span>
			{/if}
		</div>
		{#if table}
			<!-- The YouTube live the table is on, where plays are cut from -->
			<p class="mt-1 text-sm text-gray-600">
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
	<a href="/score/{tableId}" class="btn btn-ghost btn-sm mb-1">{t('manage.scoringScreen')} ↗</a>
</header>

{#if error}<p class="alert-error mb-4">{error}</p>{/if}

{#if !table}
	<p class="text-gray-500">{t('common.loading')}</p>
{:else if m && playing}
	{@const tm = m.team_match}
	<div class="mb-4 grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1fr)_20rem]">
	<section class="card min-w-0 p-4 sm:p-5">
		<div class="mb-4 flex flex-wrap items-center justify-between gap-2">
			<h2 class="text-lg">{t('manage.nowPlaying')}</h2>
			<p class="text-sm text-gray-500">{metaOf(m)} · {raceLabel(m)}</p>
		</div>
		{#if tm}
			<p class="mb-4 flex items-center justify-center gap-2 rounded-xl bg-gray-50 px-3 py-2 text-sm sm:gap-3 sm:px-4">
				<span class="min-w-0 truncate font-semibold">{tm.home.name}</span>
				<span class="shrink-0 font-display text-lg font-extrabold tabular-nums">{tm.home.score} – {tm.away.score}</span>
				<span class="min-w-0 truncate font-semibold">{tm.away.name}</span>
				{#if tm.target}<span class="hidden shrink-0 text-gray-500 sm:inline">· {t('common.raceToLower', { n: tm.target })}</span>{/if}
			</p>
		{/if}

		<!-- One column per side: name, score and its buttons -->
		<div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
			{#each SIDES as side (side)}
				<div class="flex min-w-0 flex-col items-center gap-3 rounded-xl p-4 ring-1 ring-gray-200" style:border-top="4px solid {SIDE_COLOR[side]}">
					<div class="flex max-w-full items-center gap-2">
						{@render dot(side)}
						<span class="truncate text-lg font-bold">{m[side].name}</span>
						{#if m.breaking_side === side}<span class="badge shrink-0 bg-gold-100 text-gold-700">{t('score.breaks')}</span>{/if}
					</div>
					<span class="font-display text-6xl leading-none font-extrabold tabular-nums">{m[side].score}</span>
					{#if framesMode}
						<span class="text-sm text-gray-500">{t('score.framePoints')}: <b class="text-gray-900 tabular-nums">{m[side].frame_points}</b></span>
					{/if}
					<button class="btn btn-primary w-full justify-center py-3 text-base" {disabled} onclick={() => score(side)}>
						{pointsMode ? `${points > 0 ? '+' : ''}${points}` : m.target === 1 ? t('manage.winGame') : framesMode ? t('manage.addFrame') : t('manage.addRack')}
					</button>
					{#if framesMode}
						<div class="flex flex-wrap justify-center gap-1.5">
							{#each BALLS as ball (ball.points)}
								<button class="ball grid h-10 w-10 place-items-center font-bold tabular-nums disabled:opacity-40
									{ball.points === 2 || ball.points === 6 ? 'text-black' : 'text-white'}"
									style:background-color={ball.color} {disabled} aria-label={t('score.addFramePoints', { name: m[side].name })}
									onclick={() => addFramePoints(side, ball.points)}>+{ball.points}</button>
							{/each}
						</div>
						{#if foulSide === side}
							<div class="flex w-full flex-col items-center gap-2 border-t border-gray-100 pt-3">
								<span class="max-w-full truncate text-xs text-gray-500">{t('score.foulBy', { name: m[side].name, opponent: m[side === 'home' ? 'away' : 'home'].name })}</span>
								<div class="flex flex-wrap items-center justify-center gap-1.5">
									{#each FOULS as p (p)}
										<button class="btn btn-sm btn-ghost tabular-nums" {disabled} onclick={() => addFoul(side, p)}>+{p}</button>
									{/each}
									<button class="btn btn-sm" onclick={() => (foulSide = null)}>{t('common.cancel')}</button>
								</div>
							</div>
						{:else}
							<button class="btn btn-sm btn-ghost" {disabled} onclick={() => (foulSide = side)}>{t('score.foul')}</button>
						{/if}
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

		<div class="mt-5 flex flex-wrap items-center justify-center gap-2 border-t border-gray-100 pt-4">
			<button class="btn btn-ghost" {disabled} onclick={undo}>{t('score.undo')}</button>
			{#each SIDES as side (side)}
				<button class="btn btn-ghost max-w-full min-w-0" {disabled} onclick={() => concede(side)}><span class="truncate">{t('score.wins', { name: m[side].name })}</span></button>
			{/each}
		</div>
	</section>

	<!-- Shot clock -->
	<div class="min-w-0 lg:sticky lg:top-4">
		<ShotClockPanel
			{tableId}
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
		<section class="card mb-4 flex flex-wrap items-center gap-3 p-4 sm:p-5">
			<span class="text-sm font-semibold text-gray-500">{t('score.lastGame')}</span>
			<span class="min-w-0 flex-1 basis-48 truncate">
				<span class={last.winner_side === 'home' ? 'font-bold' : ''}>{last.home.name}</span>
				<span class="mx-1 font-display font-extrabold tabular-nums">{last.home.score} – {last.away.score}</span>
				<span class={last.winner_side === 'away' ? 'font-bold' : ''}>{last.away.name}</span>
			</span>
			<button class="btn btn-ghost btn-sm" {disabled} onclick={() => backToLast(last!)}>{t('score.backToLast')}</button>
			<button class="btn btn-ghost btn-sm" {disabled} onclick={clearTable}>{t('score.clear')}</button>
		</section>
	{/if}

	<section class="card mb-4 min-w-0 p-4 sm:p-5">
		<h2 class="mb-4 text-lg">{t('manage.next')}</h2>
		{#if nextMatch}
			{@const next = nextMatch}
			{@const reason = blockedReason(next)}
			<div class="space-y-4">
				<div>
					<p class="font-semibold break-words">{next.home.name} <span class="text-gray-400">{t('common.vs')}</span> {next.away.name}</p>
					<p class="text-sm text-gray-500">
						{metaOf(next)} · {raceLabel(next)}{next.pool_table_id !== tableId ? ` · ${whereOf(next)}` : ''}
						{#if choices.length > 1}· <span class="font-semibold">{next.id === suggested?.id ? t('score.pickSuggested') : t('score.pickChosen')}</span>{/if}
					</p>
					{#if choices.length > 1}
						<div class="mt-3 flex flex-wrap items-center gap-x-4 gap-y-2">
							<button class="btn btn-ghost btn-sm max-w-full min-w-0" onclick={() => (showPicker = true)}>
								<span class="truncate">{t('score.pickOther', { n: choices.length })}</span>
							</button>
							{#if suggested && next.id !== suggested.id}
								<button class="text-sm font-semibold text-gray-500 hover:text-gray-900 hover:underline" onclick={() => (pickedId = null)}>{t('score.pickBack')}</button>
							{/if}
						</div>
					{/if}
				</div>

				<div>
					<p class="mb-2 text-sm font-semibold text-gray-700">{t('score.whoBreaks')}</p>
					<div class="flex flex-wrap gap-2">
						{#each SIDES as side (side)}
							<button class="btn btn-sm min-w-0 {breaker === side ? 'btn-dark' : 'btn-ghost'}" aria-pressed={breaker === side} onclick={() => (breaker = side)}>
								{@render dot(side)}<span class="truncate">{next[side].name}</span>
							</button>
						{/each}
					</div>
				</div>

				{#if next.game_type.scoring_mode === 'frames'}
					<div>
						<p class="mb-2 text-sm font-semibold text-gray-700">{t('score.reds')}</p>
						<div class="flex flex-wrap gap-2">
							{#each REDS as n (n)}
								<button class="btn btn-sm {reds === n ? 'btn-dark' : 'btn-ghost'}" aria-pressed={reds === n} onclick={() => (reds = n)}>{n}</button>
							{/each}
						</div>
					</div>
				{/if}

				<div class="flex flex-wrap items-center gap-3 border-t border-gray-100 pt-4">
					<button class="btn btn-primary" disabled={disabled || !!reason} onclick={() => start(next)}><span class="btn-icon">▶</span>{t('score.start')}</button>
					{#if reason}<span class="text-sm text-gray-500">{reason}</span>{/if}
				</div>
			</div>
		{:else}
			<div class="flex flex-wrap items-center gap-3">
				<p class="text-gray-600">{t('score.noQueue')}</p>
				<a class="btn btn-dark btn-sm" href="/matches/new?table={tableId}">{t('nav.newMatch')}</a>
			</div>
		{/if}
	</section>
{/if}

{#if table && canSub && fixture}
	<!-- Team match: swap a player for the next games of a position (and the game in play) -->
	<details class="card mb-4 min-w-0 p-4 sm:p-5">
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

{#if m?.clips?.length}
	<!-- Plays saved from the table's YouTube live -->
	<section class="card mb-4 p-4 sm:p-5">
		<h2 class="mb-2 text-lg">{t('clips.title')}</h2>
		<ClipList clips={m.clips} ondelete={(clip) => act(`/matches/${m.id}/clips/${clip.id}`, undefined, 'DELETE')} />
	</section>
{/if}

{#if showPicker && !playing && choices.length > 1}
	<!-- Any game of the tournament may be played next: the queue is only a suggestion -->
	<div class="fixed inset-0 z-40 flex overflow-y-auto overscroll-contain bg-black/50 p-3 backdrop-blur-sm sm:p-6" role="dialog" aria-modal="true" aria-label={t('score.pickTitle')}
		tabindex="-1" onclick={(e) => e.target === e.currentTarget && (showPicker = false)} onkeydown={(e) => e.key === 'Escape' && (showPicker = false)}>
		<div class="card m-auto w-full max-w-2xl min-w-0 p-4 sm:p-6">
			<h2 class="mb-1 text-lg">{t('score.pickTitle')}</h2>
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
								<span class="block truncate text-xs text-gray-500"><span class="sm:hidden">{whereOf(game)} · </span>{metaOf(game)}{reason ? ` · ${reason}` : ''}</span>
							</span>
							<span class="hidden shrink-0 text-xs text-gray-500 sm:inline">{whereOf(game)}</span>
							{#if game.id === suggested?.id}<span class="badge shrink-0 bg-gray-100 text-gray-600">{t('score.pickSuggested')}</span>{/if}
						</button>
					</li>
				{/each}
			</ul>
			<div class="mt-5 flex justify-center">
				<button class="btn btn-ghost" onclick={() => (showPicker = false)}>{t('public.close')}</button>
			</div>
		</div>
	</div>
{/if}
