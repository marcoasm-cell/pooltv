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
	import ShotClock from '#lib/components/ShotClock.svelte';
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
	let breaker = $state<Side>('home');
	let reds = $state(15);
	let pickedId = $state<number | null>(null);
	let tournamentGames = $state<Match[]>([]);
	let liveGames = $state<Match[]>([]);
	let tableNames = $state<Record<number, string>>({});

	const SIDES = ['home', 'away'] as const;
	const SIDE_COLOR: Record<Side, string> = { home: '#1e5aa8', away: '#b0302a' };
	const POINTS = [1, 2, 5, 10, 14, -1, -2, -15];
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
	const shotClock = $derived(!!table?.shot_clock?.on);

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
	const undo = () => act(`/matches/${m!.id}/undo`);
	const concede = (winner: Side) => confirm(t('score.confirmConcede', { name: m![winner].name })) && act(`/matches/${m!.id}/finish`, { winner_side: winner });
	const backToLast = (match: Match) =>
		confirm(t('score.confirmBackToLast', { home: match.home.name, away: match.away.name })) && act(`/matches/${match.id}/undo`);
	const clearTable = () => act(`/pool_tables/${tableId}/clear`);
	const start = (next: Match) =>
		act(`/matches/${next.id}/start`, { pool_table_id: tableId, breaking_side: breaker, ...(next.game_type.scoring_mode === 'frames' ? { reds } : {}) });
	const patchTable = (body: Record<string, unknown>) => act(`/pool_tables/${tableId}`, body, 'PATCH');

	function setShotClockState(state: ShotClockState) {
		if (table) table.shot_clock = state;
	}
	async function setShotClock(on: boolean) {
		try {
			setShotClockState(await api<ShotClockState>(`/pool_tables/${tableId}/shot_clock`, { method: 'POST', body: { op: on ? 'on' : 'off' } }));
		} catch (e) {
			error = errorMessage(e);
		}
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
	</div>
	<a href="/score/{tableId}" class="btn btn-ghost btn-sm mb-1">{t('manage.scoringScreen')} ↗</a>
</header>

{#if error}<p class="alert-error mb-4">{error}</p>{/if}

{#if !table}
	<p class="text-gray-500">{t('common.loading')}</p>
{:else if m && playing}
	{@const tm = m.team_match}
	<section class="card mb-4 p-5">
		<div class="mb-4 flex flex-wrap items-center justify-between gap-2">
			<h2 class="text-lg">{t('manage.nowPlaying')}</h2>
			<p class="text-sm text-gray-500">{metaOf(m)} · {raceLabel(m)}</p>
		</div>
		{#if tm}
			<p class="mb-4 flex items-center justify-center gap-3 rounded-xl bg-gray-50 px-4 py-2 text-sm">
				<span class="truncate font-semibold">{tm.home.name}</span>
				<span class="font-display text-lg font-extrabold tabular-nums">{tm.home.score} – {tm.away.score}</span>
				<span class="truncate font-semibold">{tm.away.name}</span>
				{#if tm.target}<span class="text-gray-500">· {t('common.raceToLower', { n: tm.target })}</span>{/if}
			</p>
		{/if}

		<!-- One column per side: name, score and its buttons -->
		<div class="grid gap-4 sm:grid-cols-2">
			{#each SIDES as side (side)}
				<div class="flex flex-col items-center gap-3 rounded-xl p-4 ring-1 ring-gray-200" style:border-top="4px solid {SIDE_COLOR[side]}">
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
								<button class="grid h-10 w-10 place-items-center rounded-full font-bold tabular-nums ring-2 ring-black/10 transition active:scale-95 disabled:opacity-40
									{ball.points === 2 || ball.points === 6 ? 'text-black' : 'text-white'}"
									style:background={ball.color} {disabled} aria-label={t('score.addFramePoints', { name: m[side].name })}
									onclick={() => addFramePoints(side, ball.points)}>+{ball.points}</button>
							{/each}
						</div>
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
				{t('score.pointsLead')}: <b class="tabular-nums">{Math.abs(m.home.frame_points - m.away.frame_points)}</b> ·
				{t('score.reds')}: {m.reds}
			</p>
		{/if}

		<div class="mt-5 flex flex-wrap items-center justify-center gap-2 border-t border-gray-100 pt-4">
			<button class="btn btn-ghost" {disabled} onclick={undo}>{t('score.undo')}</button>
			{#each SIDES as side (side)}
				<button class="btn btn-ghost min-w-0" {disabled} onclick={() => concede(side)}><span class="truncate">{t('score.wins', { name: m[side].name })}</span></button>
			{/each}
		</div>
	</section>

	<!-- Shot clock -->
	<section class="card mb-4 p-5">
		<label class="flex items-center gap-2 font-semibold">
			<input type="checkbox" checked={shotClock} disabled={!live.connected} onchange={() => setShotClock(!shotClock)} />
			{t('score.shotClock')}
		</label>
		{#if shotClock}
			<div class="surface-dark mt-3 rounded-xl px-2 pb-2 text-white">
				<ShotClock
					{tableId}
					state={table!.shot_clock}
					names={{ home: m.home.name, away: m.away.name }}
					colors={SIDE_COLOR}
					disabled={!live.connected}
					onchange={setShotClockState}
					onerror={(e) => (error = errorMessage(e))} />
			</div>
		{/if}
	</section>
{:else}
	{#if last}
		<section class="card mb-4 flex flex-wrap items-center gap-3 p-5">
			<span class="text-sm font-semibold text-gray-500">{t('score.lastGame')}</span>
			<span class="min-w-0 flex-1 truncate">
				<span class={last.winner_side === 'home' ? 'font-bold' : ''}>{last.home.name}</span>
				<span class="mx-1 font-display font-extrabold tabular-nums">{last.home.score} – {last.away.score}</span>
				<span class={last.winner_side === 'away' ? 'font-bold' : ''}>{last.away.name}</span>
			</span>
			<button class="btn btn-ghost btn-sm" {disabled} onclick={() => backToLast(last!)}>{t('score.backToLast')}</button>
			<button class="btn btn-ghost btn-sm" {disabled} onclick={clearTable}>{t('score.clear')}</button>
		</section>
	{/if}

	<section class="card mb-4 p-5">
		<h2 class="mb-4 text-lg">{t('manage.next')}</h2>
		{#if nextMatch}
			{@const next = nextMatch}
			{@const reason = blockedReason(next)}
			<div class="space-y-4">
				{#if choices.length > 1}
					<label class="lbl">
						{t('manage.pickGame')}
						<select class="field" value={next.id} onchange={(e) => {
							const id = Number(e.currentTarget.value);
							pickedId = id === suggested?.id ? null : id;
						}}>
							{#each choices as game (game.id)}
								{@const why = blockedReason(game)}
								<option value={game.id} disabled={!!why && game.id !== next.id}>
									{game.home.name} {t('common.vs')} {game.away.name} · {whereOf(game)}{game.id === suggested?.id ? ` · ${t('score.pickSuggested')}` : ''}{why ? ` · ${why}` : ''}
								</option>
							{/each}
						</select>
					</label>
				{:else}
					<p class="font-semibold">{next.home.name} <span class="text-gray-400">{t('common.vs')}</span> {next.away.name}</p>
				{/if}
				<p class="text-sm text-gray-500">{metaOf(next)} · {raceLabel(next)}</p>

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
	<details class="card mb-4 p-5">
		<summary class="cursor-pointer text-lg font-semibold">{t('score.subsTitle')}</summary>
		<p class="mt-2 mb-4 text-sm text-gray-600">{t(playing ? 'score.subsLiveHint' : 'score.subsHint')}</p>
		<div class="grid gap-4 sm:grid-cols-2">
			{#each SIDES as side (side)}
				{@const lineup = fixture[side]?.lineup}
				<div class="rounded-xl p-4 ring-1 ring-gray-200">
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
									<select class="field w-auto py-1 text-sm" value="" {disabled} onchange={(e) => substitute(side, i, e.currentTarget.value)} aria-label={t('fixture.substitute')}>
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

{#if table}
	<!-- The table itself -->
	<section class="card flex flex-wrap items-center gap-x-6 gap-y-2 p-5 text-sm">
		<h2 class="mr-auto text-lg">{t('manage.settings')}</h2>
		<label class="flex items-center gap-2">
			<input type="checkbox" checked={table.overlay?.visible !== false} {disabled} onchange={() => patchTable({ overlay_settings: { visible: table!.overlay?.visible === false } })} />
			{t('tables.overlayOn')}
		</label>
		<label class="flex items-center gap-2">
			<input type="checkbox" checked={table.active} {disabled} onchange={() => patchTable({ active: !table!.active })} />
			{t('tables.active')}
		</label>
	</section>
{/if}
