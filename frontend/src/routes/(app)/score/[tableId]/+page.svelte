<!--
  Scoring screen of one table, made for a tablet/phone at the table (the
  Android app). Every tap goes straight to the server; with no connection
  the buttons are disabled.
-->
<script lang="ts">
	import { page } from '$app/state';
	import { api, createClip, photoUrl } from '#lib/api.ts';
	import { errorMessage, roundLabel } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { live } from '#lib/live.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import { raceLabel, singleRack } from '#lib/overlay/state.svelte.ts';
	import type { Fixture, Match, PoolTable, ShotClockState, Side } from '#lib/types.ts';
	import QrCode from '#lib/components/QrCode.svelte';
	import ShotClock from '#lib/components/ShotClock.svelte';
	import VarPanel from '#lib/components/VarPanel.svelte';
	import { publicUrl, refereePageUrl } from '#lib/public/links.ts';
	import { backHref } from '#lib/back.ts';

	const tableId = $derived(Number(page.params.tableId));
	let table = $state<PoolTable | null>(null);
	let busy = $state(false);
	let error = $state('');
	let points = $state(1);
	// Snooker: the side whose foul is being entered (its value still to pick)
	let foulSide = $state<Side | null>(null);
	let breaker = $state<Side>('home');
	// Snooker: reds racked per frame in the next match
	let reds = $state(15);
	// The queue (games put on this table, then those on no table of the tournaments
	// that chose it) only suggests an order: the scorer may pick any game of the same
	// tournament(s) that can be played now (queued here, on another table or on none)
	const suggested = $derived(table?.queue?.[0] ?? null);
	let pickedId = $state<number | null>(null);
	let tournamentGames = $state<Match[]>([]);
	let liveGames = $state<Match[]>([]);
	let tableNames = $state<Record<number, string>>({});
	let showPicker = $state(false);
	// Games to choose from: this table's queue first (in its order), then the rest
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
	// Why a game cannot start now (missing players, a player in another live game), or null
	function blockedReason(x: Match): string | null {
		if (x.home.players.length !== perSide(x) || x.away.players.length !== perSide(x)) return t('score.pickNoLineup');
		const ids = new Set([...x.home.players, ...x.away.players].map((p) => p.id));
		const busy = liveGames.find((g) => g.id !== x.id && [...g.home.players, ...g.away.players].some((p) => ids.has(p.id)));
		return busy ? t('score.pickBusy', { table: (busy.pool_table_id && tableNames[busy.pool_table_id]) || '—' }) : null;
	}
	const whereOf = (x: Match) =>
		x.pool_table_id === tableId ? t('score.pickHere') : x.pool_table_id ? tableNames[x.pool_table_id] ?? '' : '';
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
	// Between games, keep the other games of the tournament up to date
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
	// A picked game that is gone (started elsewhere) falls back to the suggestion
	$effect(() => {
		if (pickedId !== null && !choices.some((x) => x.id === pickedId)) pickedId = null;
	});
	// Who breaks the next match: what the match says (team matches alternate by round), else home
	let breakerFor = 0;
	$effect(() => {
		if (nextMatch && nextMatch.id !== breakerFor) {
			breakerFor = nextMatch.id;
			breaker = nextMatch.breaking_side ?? 'home';
			reds = nextMatch.reds ?? 15;
		}
	});

	const m = $derived(table?.current_match ?? null);
	const playing = $derived(m?.status === 'live');
	const disabled = $derived(busy || !live.connected);
	// An error goes away on its own, or as soon as the table moves on to another
	// game (often scored from another device, with nobody tapping here)
	const ERROR_MS = 6000;
	$effect(() => {
		if (!error) return;
		const timer = setTimeout(() => (error = ''), ERROR_MS);
		return () => clearTimeout(timer);
	});
	const gameKey = $derived(m ? `${m.id}:${m.status}` : '');
	$effect(() => {
		void gameKey;
		error = '';
	});
	const pointsMode = $derived(m?.game_type.scoring_mode === 'points');
	// Snooker: a tap on a side wins the frame; the frame points go in apart
	const framesMode = $derived(m?.game_type.scoring_mode === 'frames');
	// Snooker ball values, with their colours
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
	// Snooker: the full table and the shorter variants
	const REDS = [15, 10, 6];

	// QR code to the public page of what is played here (its tournament's, if it has one),
	// shown big so people around the table can scan the tablet
	const qrMatch = $derived(m ?? nextMatch);
	const qrUrl = $derived(qrMatch ? publicUrl(qrMatch) : null);
	// and to this table's referee page: whoever scans it scores the games here
	const refereeUrl = $derived(table?.referee_token ? refereePageUrl(table.referee_token) : null);
	let showQr = $state(false);

	// "Save play": a clip of the last seconds from the table's YouTube live,
	// while a match is played and the live has started
	const canClip = $derived(playing && !!table?.live_stream?.ready);
	let clipping = $state(false);
	let clipSaved = $state(false);
	let clipTimer: ReturnType<typeof setTimeout> | undefined;
	async function saveClip() {
		if (!m || clipping) return;
		clipping = true;
		error = '';
		try {
			await createClip(m.id);
			clipSaved = true;
			clearTimeout(clipTimer);
			clipTimer = setTimeout(() => (clipSaved = false), 2000);
		} catch (e) {
			error = errorMessage(e);
		} finally {
			clipping = false;
		}
	}
	$effect(() => () => clearTimeout(clipTimer));

	// VAR: the shots the tracker saved of the game in play, on the table's live. In dev
	// there is no live: the shots found on a fixed recorded video (the tracker page's)
	const dev = import.meta.env.DEV;
	const DEV_VAR_VIDEO = 'QWKH9s4dIPo';
	const varVideo = $derived(dev ? DEV_VAR_VIDEO : playing ? (table?.live_stream?.youtube_video_id ?? null) : null);
	let showVar = $state(false);

	// Shot clock: one per table, kept on the server so every tablet and overlay shows it
	const shotClock = $derived(!!table?.shot_clock?.on);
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

	async function load() {
		table = await api<PoolTable>(`/pool_tables/${tableId}`);
	}

	$effect(() => {
		load();
		let timer: ReturnType<typeof setTimeout>;
		// Creating a team match queues many games at once; reload once
		const reload = () => {
			clearTimeout(timer);
			timer = setTimeout(load, 150);
		};
		const off = live.on((msg) => {
			if (msg.type === 'table' && msg.table.id === tableId) {
				// The table broadcast has no queue: when its next match is not the head of
				// ours, the queue changed somewhere else (started/finished on another device)
				if ((msg.table.next_match?.id ?? null) !== (table?.queue?.[0]?.id ?? null)) reload();
				table = { ...table, ...msg.table };
			}
			if (msg.type === 'shot_clock' && msg.table_id === tableId) setShotClockState(msg.shot_clock);
			if (msg.type === 'match') {
				const queued = table?.queue?.some((q) => q.id === msg.match.id);
				if (queued || (msg.match.pool_table_id === tableId && msg.match.status === 'scheduled')) reload();
			}
		}, load);
		// A tablet that slept may have missed messages without the socket noticing
		const onVisible = () => document.visibilityState === 'visible' && load();
		document.addEventListener('visibilitychange', onVisible);
		return () => {
			clearTimeout(timer);
			off();
			document.removeEventListener('visibilitychange', onVisible);
		};
	});

	// Keep the screen on while scoring
	$effect(() => {
		let lock: WakeLockSentinel | null = null;
		navigator.wakeLock?.request('screen').then((l) => (lock = l)).catch(() => {});
		return () => lock?.release();
	});

	async function act(path: string, body?: unknown) {
		busy = true;
		error = '';
		try {
			await api(path, { body: body ?? {} });
			await load();
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}

	// Standalone team match: after each round (4 games with 4 players a side)
	// the scorer gets a card to make substitutions before the next game.
	// Forgotten? It also opens during a game, and then the game in play changes
	// player too (same score).
	let fixture = $state<Fixture | null>(null);
	let subsDone = $state<string[]>([]);
	let liveSubs = $state(false);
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
	const subsKey = $derived.by(() => {
		const f = fixture;
		const size = f?.home?.lineup?.slots.length ?? 0;
		if (playing || !f || !size || !f.away?.lineup || !(f.status === 'ready' || f.status === 'live')) return null;
		const matches = f.matches ?? [];
		const played = matches.filter((x) => x.status === 'finished').length;
		if (!played || played % size || !matches.some((x) => x.status === 'scheduled')) return null;
		return `${f.id}:${played}`;
	});
	// Shown as a popup when the round ends; once closed, a button reopens it
	const canSubLive = $derived(playing && !!fixture?.home?.lineup && !!fixture?.away?.lineup && (fixture.status === 'ready' || fixture.status === 'live'));
	const showSubs = $derived((!!subsKey && !subsDone.includes(subsKey)) || (liveSubs && canSubLive));
	$effect(() => {
		if (!playing) liveSubs = false;
	});
	const closeSubs = () => {
		liveSubs = false;
		if (subsKey) subsDone = [...subsDone, subsKey];
	};
	const openSubs = () => (subsDone = subsDone.filter((k) => k !== subsKey));
	async function substitute(side: Side, slot: number, playerId: string) {
		if (!playerId || !fixture) return;
		busy = true;
		error = '';
		try {
			fixture = await api<Fixture>(`/fixtures/${fixture.id}/substitute`, { body: { side, slot, player_id: Number(playerId), live: playing } });
			await load(); // the next games on this table now show the new player
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}

	const score = (side: Side, pts = 1) => act(`/matches/${m!.id}/score`, { side, points: pts });
	const addFramePoints = (side: Side, pts: number) => act(`/matches/${m!.id}/score`, { side, points: pts, frame: true });
	const addFoul = (side: Side, pts: number) => {
		foulSide = null;
		act(`/matches/${m!.id}/score`, { side, points: pts, foul: true });
	};
	const undo = () => act(`/matches/${m!.id}/undo`);
	// Started by mistake (nothing scored yet): back to the games waiting to start
	const unstart = () => confirm(t('score.confirmUnstart')) && act(`/matches/${m!.id}/unstart`);
	// The game just played, still on the table: undoing its last rack reopens it
	const last = $derived(m?.status === 'finished' ? m : null);
	const backToLast = (match: Match) =>
		confirm(t('score.confirmBackToLast', { home: match.home.name, away: match.away.name })) && act(`/matches/${match.id}/undo`);
	const concede = (winner: Side) => confirm(t('score.confirmConcede', { name: m![winner].name })) && act(`/matches/${m!.id}/finish`, { winner_side: winner });
	const start = (next: Match) =>
		act(`/matches/${next.id}/start`, { pool_table_id: tableId, breaking_side: breaker, ...(next.game_type.scoring_mode === 'frames' ? { reds } : {}) });
	const SIDES = ['home', 'away'] as const;
	const SIDE_COLOR: Record<Side, string> = { home: '#1e5aa8', away: '#b0302a' };
	const colorOf = (_match: Match, side: Side) => SIDE_COLOR[side];
	const teamOf = (match: Match, side: Side) => match.team_match?.[side].name ?? null;
	const initials = (name: string) =>
		name.split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join('').toUpperCase();
	const metaOf = (match: Match) =>
		[match.name ?? match.tournament?.name, match.round_label?.key === 'friendly' ? null : roundLabel(match.round_label), match.team_match && match.rubber_number ? t('score.game', { n: match.rubber_number }) : null, match.game_type.name]
			.filter(Boolean)
			.join(' · ');
</script>

{#snippet trophy(cls: string)}
	<svg viewBox="0 0 24 24" class={cls} fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
		<path d="M7 4h10v4a5 5 0 0 1-10 0V4Z" /><path d="M7 6H4.5a2.5 2.5 0 0 0 2.6 3.5M17 6h2.5a2.5 2.5 0 0 1-2.6 3.5" />
		<path d="M12 13v3.5M8.5 20h7M9.5 20l.8-3.5h3.4l.8 3.5" />
	</svg>
{/snippet}

{#snippet players(match: Match, side: Side, size: 'lg' | 'sm')}
	{#if match[side].players.length}
		<div class="pl-list flex max-w-full min-w-0 flex-col gap-2 {size === 'lg' ? 'items-center' : ''}">
			{#each match[side].players as p (p.id)}
				<div class="pl-item flex max-w-full min-w-0 items-center gap-2 sm:gap-3 {size === 'lg' ? 'flex-col sm:flex-row' : ''}">
					{#if p.photo_url}
						<img src={photoUrl(p.photo_url)} alt="" loading="lazy"
							class="pl-photo shrink-0 rounded-full object-cover {size === 'lg' ? 'h-11 w-11 ring-2 ring-white/10 sm:h-14 sm:w-14 sm:ring-4' : 'h-9 w-9 ring-2 ring-white/10'}"
							style:background={colorOf(match, side)} />
					{:else}
						<span class="pl-photo grid shrink-0 place-items-center rounded-full font-black text-white
							{size === 'lg' ? 'h-11 w-11 text-base ring-2 ring-white/10 sm:h-14 sm:w-14 sm:text-xl sm:ring-4' : 'h-9 w-9 text-sm ring-2 ring-white/10'}"
							style:background={colorOf(match, side)}>
							{initials(p.display_name)}
						</span>
					{/if}
					<span class="pl-text max-w-full min-w-0 {size === 'lg' ? 'text-center sm:text-left' : ''}">
						<span class="block truncate {size === 'lg' ? 'font-display text-xl font-extrabold sm:text-3xl lg:text-4xl' : 'font-semibold'}">{p.display_name}</span>
						{#if p.name !== p.display_name}
							<span class="pl-sub block truncate {size === 'lg' ? 'text-sm opacity-75 sm:text-base' : 'text-xs text-white/60'}">{p.name}</span>
						{/if}
					</span>
				</div>
			{/each}
		</div>
	{:else}
		<span class="block max-w-full truncate font-bold {size === 'lg' ? 'text-xl sm:text-3xl' : ''}">{match[side].name}</span>
	{/if}
{/snippet}

<div class="surface-dark safe flex min-h-dvh flex-col text-white select-none">
<div class="mx-auto flex w-full max-w-screen-2xl flex-1 flex-col">
	<!-- Header, like the other pages -->
	<header class="flex flex-wrap gap-x-3 gap-y-2 sm:gap-x-4 {playing ? 'mb-3 items-center' : 'mb-4 items-end sm:mb-6'}">
		<a href={backHref(page.url, '/dashboard')} class="{playing ? '' : 'mb-1'} grid h-10 w-10 shrink-0 place-items-center rounded-full text-white/70 ring-1 ring-white/15 transition hover:text-gold-300 hover:ring-gold-300/40" aria-label={t('common.back')}>←</a>
		<div class="min-w-0 flex-1 lg:flex-none">
			{#if !playing}<p class="eyebrow mb-1 text-gold-300!">{t('score.eyebrow')}</p>{/if}
			<div class="flex min-w-0 items-center gap-2 sm:gap-3">
				<h1 class="{playing ? 'font-display text-xl font-extrabold sm:text-2xl' : 'page-title'} min-w-0 truncate text-white!">{table?.name ?? '…'}</h1>
				<span class="badge shrink-0 {live.connected ? (playing ? 'badge-live' : 'bg-white/10 text-white/80') : 'bg-red-500/20 text-red-300'}">
					{#if !playing || !live.connected}<span class="h-2 w-2 rounded-full {live.connected ? 'bg-gold-300' : 'bg-red-500'}"></span>{/if}
					{live.connected ? (playing ? t('common.live') : t('score.online')) : t('score.offline')}
				</span>
			</div>
		</div>
		{#if m && playing}
			<!-- What is played: a line of its own on phones and tablets, beside the buttons on a wide screen -->
			<span class="order-last flex min-w-0 basis-full flex-wrap gap-1.5 lg:order-none lg:ml-auto lg:basis-auto lg:justify-end">
				{#each [metaOf(m), raceLabel(m)] as chip (chip)}
					<span class="badge max-w-full truncate text-white/70 ring-1 ring-white/15">{chip}</span>
				{/each}
			</span>
		{/if}
		<span class="ml-auto flex shrink-0 items-center gap-2 sm:gap-3 {playing ? 'lg:ml-0' : 'mb-1'}">
			{#if canClip}
				<!-- Save play: the last 30 seconds of the table's live, as a clip -->
				<button class="grid h-10 w-10 shrink-0 place-items-center rounded-full ring-1 transition hover:text-gold-300 hover:ring-gold-300/40 disabled:opacity-50 {clipSaved ? 'text-gold-300 ring-gold-300/40' : 'text-white/70 ring-white/15'}"
					onclick={saveClip} disabled={clipping || !live.connected} aria-label={t('score.saveClip')} title={t('score.saveClip')}>
					{#if clipSaved}
						<svg viewBox="0 0 24 24" class="h-5 w-5" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5" /></svg>
					{:else}
						<!-- Scissors -->
						<svg viewBox="0 0 24 24" class="h-5 w-5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
							<circle cx="6" cy="6" r="3" /><circle cx="6" cy="18" r="3" /><path d="M20 4L8.12 15.88M14.47 14.48L20 20M8.12 8.12L12 12" />
						</svg>
					{/if}
				</button>
			{/if}
			{#if varVideo}
				<!-- VAR: the game's shots, one after the other -->
				<button class="h-10 shrink-0 rounded-full px-3 font-condensed text-sm font-bold tracking-[0.12em] text-white/70 ring-1 ring-white/15 transition hover:text-gold-300 hover:ring-gold-300/40"
					onclick={() => (showVar = true)} aria-label={t('var.open')} title={t('var.open')}>VAR</button>
			{/if}
			{#if playing}
				<button class="grid h-10 w-10 shrink-0 place-items-center rounded-full ring-1 transition hover:text-gold-300 hover:ring-gold-300/40 {shotClock ? 'text-gold-300 ring-gold-300/40' : 'text-white/70 ring-white/15'}"
					onclick={() => setShotClock(!shotClock)} aria-pressed={shotClock}
					aria-label={t(shotClock ? 'score.shotClockOff' : 'score.shotClockOn')} title={t(shotClock ? 'score.shotClockOff' : 'score.shotClockOn')}>
					<svg viewBox="0 0 24 24" class="h-5 w-5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
						<circle cx="12" cy="13" r="8" /><path d="M12 9v4l2.5 2.5M10 2h4M12 2v3M19 6l1.5-1.5" />
					</svg>
				</button>
			{/if}
			{#if qrUrl || refereeUrl}
				<button class="grid h-10 w-10 shrink-0 place-items-center rounded-full text-white/70 ring-1 ring-white/15 transition hover:text-gold-300 hover:ring-gold-300/40"
					onclick={() => (showQr = true)} aria-label={t('public.showQr')} title={t('public.showQr')}>
					<svg viewBox="0 0 24 24" class="h-5 w-5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
						<rect x="4" y="4" width="6" height="6" rx="1" /><rect x="14" y="4" width="6" height="6" rx="1" /><rect x="4" y="14" width="6" height="6" rx="1" />
						<path d="M14 14h2v2h-2zM18 18h2v2h-2zM14 18h2M18 14h2" />
					</svg>
				</button>
			{/if}
		</span>
	</header>

	{#if error}<p class="mb-4 rounded-xl border border-red-500/30 bg-red-500/15 px-4 py-2.5 text-sm font-medium text-red-200">{error}</p>{/if}

	{#if m && playing}
		{@const tm = m.team_match}
		<!-- Single racks: the team score is the big one, the panels are about the players -->
		{@const single = singleRack(m)}
		{#if tm}
			<!-- Team race -->
			<div class="card-dark mb-3 px-5 py-3">
				<div class="flex items-center gap-3">
					<span class="flex-1 truncate text-right font-bold {single ? 'text-sm sm:text-3xl' : 'text-lg'}" style:color={colorOf(m, 'home')}>{tm.home.name}</span>
					<span class="shrink-0 rounded-xl bg-white/10 font-display font-extrabold tabular-nums ring-1 ring-white/10 {single ? 'team-num px-4 py-1.5 leading-none sm:px-6 sm:py-2' : 'px-3 py-1 text-2xl'}">{tm.home.score} – {tm.away.score}</span>
					<span class="flex-1 truncate font-bold {single ? 'text-sm sm:text-3xl' : 'text-lg'}" style:color={colorOf(m, 'away')}>{tm.away.name}</span>
				</div>
				{#if tm.target}
					<div class="mt-2 flex items-center gap-2 text-xs text-white/70">
						<div class="flex h-1.5 flex-1 justify-end overflow-hidden rounded-full bg-white/10">
							<div class="h-full rounded-full transition-all" style:width="{(tm.home.score / tm.target) * 100}%" style:background={colorOf(m, 'home')}></div>
						</div>
						<span class="shrink-0 font-semibold">{t('common.raceToLower', { n: tm.target })}</span>
						<div class="flex h-1.5 flex-1 overflow-hidden rounded-full bg-white/10">
							<div class="h-full rounded-full transition-all" style:width="{(tm.away.score / tm.target) * 100}%" style:background={colorOf(m, 'away')}></div>
						</div>
					</div>
				{/if}
			</div>
		{/if}

		<!-- Scoring panels -->
		<div class="panels grid min-h-[45vh] flex-1 grid-cols-2 gap-3 sm:gap-4">
			{#each SIDES as side (side)}
				{@const breaks = m.breaking_side === side}
				<button
					class:single
					class="panel relative flex h-full min-w-0 flex-col items-center justify-between gap-2 overflow-hidden rounded-2xl p-3 transition active:scale-[0.98] disabled:opacity-40 sm:p-5"
					style:--c={colorOf(m, side)}
					{disabled}
					onclick={() => score(side, pointsMode ? points : 1)}>
					<!-- Soft light of the side's colour from the top -->
					<span class="glow pointer-events-none absolute inset-x-0 top-0 h-2/3"></span>

					<span class="p-label relative flex w-full min-w-0 items-center justify-between gap-2 font-condensed text-xs font-bold tracking-[0.18em] uppercase sm:text-sm">
						<span class="truncate" style:color="color-mix(in oklab, var(--c) 45%, white)">{teamOf(m, side) ?? t(`side.${side}`)}</span>
						{#if breaks}
							<span class="flex shrink-0 items-center gap-1.5 rounded-full bg-gold-300/15 px-2.5 py-1 font-sans text-xs tracking-normal text-gold-300 normal-case ring-1 ring-gold-300/40">
								<span class="h-2 w-2 rounded-full bg-gold-300"></span>{t('score.breaks')}
							</span>
						{/if}
					</span>

					<span class="p-players relative max-w-full min-w-0">{@render players(m, side, 'lg')}</span>

					{#if !single}
						<span class="p-score relative score-num font-display leading-none font-extrabold tabular-nums">{m[side].score}</span>
					{/if}

					{#if framesMode}
						<span class="p-frame relative flex items-baseline gap-2 rounded-xl bg-white/5 px-3 py-1 ring-1 ring-white/10 sm:px-4 sm:py-1.5">
							<span class="font-condensed text-xs font-bold tracking-[0.16em] text-white/60 uppercase">{t('score.framePoints')}</span>
							<span class="font-display text-2xl font-extrabold tabular-nums sm:text-4xl">{m[side].frame_points}</span>
						</span>
					{/if}

					<span class="p-foot relative flex w-full flex-col items-center gap-2">
						{#if !pointsMode && m.target > 1 && m.target <= 21}
							<span class="flex flex-wrap justify-center gap-1.5">
								{#each Array(m.target) as _, i (i)}
									<span class="h-2 w-2 rounded-full sm:h-2.5 sm:w-2.5 {i < m[side].score ? '' : 'bg-white/15'}" style:background={i < m[side].score ? 'var(--c)' : null}></span>
								{/each}
							</span>
						{/if}
						{#if single}
							<span class="flex max-w-full items-center gap-2 rounded-full bg-white/10 px-5 py-2.5 text-base font-bold ring-1 ring-white/15 sm:px-7 sm:py-3 sm:text-lg">
								{@render trophy('h-5 w-5 shrink-0 text-gold-300')}<span class="truncate">{t('score.wonGame')}</span>
							</span>
						{:else}
							<span class="p-hint max-w-full truncate rounded-full bg-white/5 px-3 py-1 text-xs font-semibold text-white/60 ring-1 ring-white/10">
								{pointsMode ? t('score.tapPoints', { points: `${points > 0 ? '+' : ''}${points}` }) : m.target === 1 ? t('score.tapGame') : framesMode ? t('score.tapFrame') : t('score.tapRack')}
							</span>
						{/if}
					</span>
				</button>
			{/each}
		</div>

		{#if shotClock}
			<!-- The server stops it on a score change and gives back the extensions in a new rack -->
			<ShotClock
				{tableId}
				state={table!.shot_clock}
				names={{ home: m.home.name, away: m.away.name }}
				colors={{ home: colorOf(m, 'home'), away: colorOf(m, 'away') }}
				disabled={!live.connected}
				onchange={setShotClockState}
				onerror={(e) => (error = errorMessage(e))} />
		{/if}

		{#if pointsMode}
			<div class="card-dark mt-3 flex flex-wrap items-center justify-center gap-1.5 p-2 sm:gap-2">
				<span class="basis-full px-2 text-center font-condensed text-sm font-bold tracking-[0.16em] text-white/70 uppercase sm:basis-auto">{t('score.perTap')}</span>
				{#each [1, 2, 5, 10, 14, -1, -2, -15] as p (p)}
					<button class="min-w-11 rounded-full px-3 py-2 font-bold tabular-nums transition sm:min-w-12 sm:px-3.5
						{points === p ? 'bg-gold-300 text-black' : p < 0 ? 'bg-red-500/15 text-red-300' : 'bg-white/10'}"
						onclick={() => (points = p)}>
						{p > 0 ? `+${p}` : p}
					</button>
				{/each}
			</div>
		{/if}

		{#if framesMode}
			{#if m.points_remaining !== null}
				<!-- Snooker: what is still on the table, and the gap it has to cover -->
				<div class="card-dark mt-3 flex flex-wrap items-center justify-center gap-x-6 gap-y-1 px-4 py-2">
					<span class="flex items-center gap-2">
						<span class="font-condensed text-sm font-bold tracking-[0.16em] text-white/60 uppercase">{t('score.pointsRemaining')}</span>
						<span class="font-display text-2xl font-extrabold tabular-nums sm:text-3xl">{m.points_remaining}</span>
					</span>
					<span class="flex items-center gap-2">
						<span class="font-condensed text-sm font-bold tracking-[0.16em] text-white/60 uppercase">{t('score.pointsLead')}</span>
						<span class="font-display text-2xl font-extrabold tabular-nums sm:text-3xl">{Math.abs(m.home.frame_points - m.away.frame_points)}</span>
					</span>
				</div>
			{/if}
			<!-- Snooker: points of the frame in play (a foul: the points go to the opponent) -->
			<div class="mt-3 grid gap-3 sm:grid-cols-2">
				{#each SIDES as side (side)}
					<div class="card-dark flex flex-col items-center gap-2 p-3">
						<span class="max-w-full truncate font-condensed text-sm font-bold tracking-[0.16em] uppercase" style:color="color-mix(in oklab, {colorOf(m, side)} 45%, white)">
							{t('score.addFramePoints', { name: m[side].name })}
						</span>
						<div class="flex flex-wrap justify-center gap-1.5 sm:gap-2">
							{#each BALLS as ball (ball.points)}
								<button class="ball grid h-10 w-10 place-items-center font-display text-base font-extrabold sm:h-12 sm:w-12 sm:text-lg tabular-nums disabled:opacity-40
									{ball.points === 2 || ball.points === 6 ? 'text-black' : 'text-white'}"
									style:background-color={ball.color} {disabled}
									onclick={() => addFramePoints(side, ball.points)}>
									+{ball.points}
								</button>
							{/each}
						</div>
						{#if foulSide === side}
							<div class="flex w-full flex-col items-center gap-2 border-t border-white/10 pt-2">
								<span class="max-w-full truncate text-xs text-white/60">{t('score.foulBy', { name: m[side].name, opponent: m[side === 'home' ? 'away' : 'home'].name })}</span>
								<div class="flex flex-wrap items-center justify-center gap-1.5">
									{#each FOULS as p (p)}
										<button class="h-9 min-w-11 rounded-full bg-white/10 px-3 font-semibold tabular-nums ring-1 ring-white/15 transition hover:bg-white/15 active:scale-95 disabled:opacity-40"
											{disabled} onclick={() => addFoul(side, p)}>+{p}</button>
									{/each}
									<button class="h-9 rounded-full px-3 text-sm text-white/50 transition hover:text-white/80" onclick={() => (foulSide = null)}>{t('common.cancel')}</button>
								</div>
							</div>
						{:else}
							<button class="rounded-full px-4 py-1.5 font-condensed text-xs font-bold tracking-[0.16em] text-white/50 uppercase ring-1 ring-white/15 transition hover:text-white/80 disabled:opacity-40"
								{disabled} onclick={() => (foulSide = side)}>{t('score.foul')}</button>
						{/if}
					</div>
				{/each}
			</div>
		{/if}

		<!-- Undo only with something to undo, "go back" (takes the start back) only with nothing scored;
		     "X wins" only when a tap doesn't already end the game -->
		{@const scored = m.home.score + m.away.score + m.home.frame_points + m.away.frame_points !== 0}
		{@const canUndo = pointsMode || scored}
		{@const canConcede = pointsMode || m.target > 1}
		<!-- Phones: undo on a row of its own, the two "wins" side by side; one line from sm up -->
		<div class="mt-3 flex flex-wrap items-center justify-center gap-2">
			{#if !scored}
				<button class="btn btn-ghost-dark basis-full justify-center py-3.5 sm:basis-auto" {disabled} onclick={unstart}>
					{t('score.unstart')}
				</button>
			{/if}
			{#if canUndo}
				<button class="btn btn-ghost-dark basis-full justify-center py-3.5 sm:basis-auto" {disabled} onclick={undo}>
					{t('score.undo')}
				</button>
			{/if}
			{#if canConcede}
				{#each SIDES as side (side)}
					<button class="btn btn-ghost-dark min-w-0 flex-1 justify-center py-3.5 sm:flex-none" {disabled} onclick={() => concede(side)}>
						{@render trophy('h-4 w-4 shrink-0')}<span class="truncate">{t('score.wins', { name: m[side].name })}</span>
					</button>
				{/each}
			{/if}
			{#if canSubLive}
				<button class="btn btn-ghost-dark basis-full justify-center py-3.5 sm:basis-auto" {disabled} onclick={() => (liveSubs = true)}>
					⇄ {t('score.subsTitle')}
				</button>
			{/if}
		</div>
	{:else}
		{@const next = nextMatch}
		{#if last}
			<!-- Ended by mistake? Go back to it -->
			<div class="card-dark mb-4 flex flex-wrap items-center gap-x-4 gap-y-2 px-4 py-3 sm:px-5">
				<span class="font-condensed text-sm font-bold tracking-[0.16em] text-white/60 uppercase">{t('score.lastGame')}</span>
				<span class="flex min-w-0 flex-1 items-center gap-2">
					{#each SIDES as side, j (side)}
						{#if j === 1}
							{#if singleRack(last)}<span class="text-sm text-white/40">{t('common.vs')}</span>
							{:else}<span class="font-display font-extrabold tabular-nums">{last.home.score} – {last.away.score}</span>{/if}
						{/if}
						<span class="truncate font-semibold {last.winner_side === side ? 'text-gold-300' : 'text-white/80'}">
							{#if last.winner_side === side}{@render trophy('mr-1 inline h-4 w-4 align-[-2px]')}{/if}{last[side].name}
						</span>
					{/each}
				</span>
				<button class="btn btn-ghost-dark py-2" {disabled} onclick={() => backToLast(last!)}>{t('score.backToLast')}</button>
			</div>
		{/if}
		{#if next}
			{@const tm = next.team_match}
			<!-- Next game: the main thing between games -->
			<section class="card-dark hero flex flex-1 flex-col p-4 sm:p-8">
				<div class="mb-2 flex sm:mb-6 flex-wrap items-center justify-between gap-x-4 gap-y-2">
					<div class="min-w-0">
						<p class="font-condensed text-sm font-bold tracking-[0.18em] text-gold-300 uppercase">
							{t('score.nextGame')}
							{#if choices.length > 1}
								<span class="ml-1 font-sans text-xs font-semibold tracking-normal text-white/50 normal-case">
									· {next.id === suggested?.id ? t('score.pickSuggested') : t('score.pickChosen')}
								</span>
							{/if}
						</p>
						<p class="mt-0.5 text-sm text-white/60">{metaOf(next)} · {raceLabel(next)}{next.pool_table_id !== tableId && whereOf(next) ? ` · ${whereOf(next)}` : ''}</p>
					</div>
					{#if tm}
						<div class="flex max-w-full min-w-0 items-center gap-2 rounded-full bg-white/5 px-3 py-1.5 text-sm ring-1 ring-white/10">
							<span class="h-2 w-2 rounded-full" style:background={colorOf(next, 'home')}></span>
							<span class="max-w-32 truncate font-semibold">{tm.home.name}</span>
							<span class="font-display font-extrabold tabular-nums">{tm.home.score} – {tm.away.score}</span>
							<span class="max-w-32 truncate font-semibold">{tm.away.name}</span>
							<span class="h-2 w-2 rounded-full" style:background={colorOf(next, 'away')}></span>
							{#if tm.target}<span class="hidden shrink-0 text-white/50 sm:inline">· {t('common.raceToLower', { n: tm.target })}</span>{/if}
						</div>
					{/if}
				</div>

				<div class="grid flex-1 grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] items-center gap-3 py-4 sm:gap-8">
					{#each SIDES as side, j (side)}
						{#if j === 1}<span class="font-condensed text-base font-extrabold text-white/40 uppercase sm:text-lg">{t('common.vs')}</span>{/if}
						<div class="flex min-w-0 flex-col items-center gap-3 text-center">
							{#if teamOf(next, side)}
								<span class="max-w-full truncate font-condensed text-sm font-bold tracking-[0.16em] text-white/60 uppercase">{teamOf(next, side)}</span>
							{/if}
							{@render players(next, side, 'lg')}
						</div>
					{/each}
				</div>

				<div class="mt-2 flex flex-col items-center gap-4 border-t border-white/10 pt-4 sm:mt-4 sm:pt-6">
					<div class="flex w-full flex-col items-center justify-center gap-2 sm:flex-row sm:gap-3">
						<span class="font-condensed text-sm font-bold tracking-[0.16em] text-white/60 uppercase">{t('score.whoBreaks')}</span>
						<div class="flex w-full max-w-sm min-w-0 rounded-full bg-white/5 p-1 ring-1 ring-white/10 sm:w-auto sm:max-w-md">
							{#each SIDES as side (side)}
								<button class="flex min-w-0 flex-1 items-center justify-center gap-2 rounded-full px-3 py-2.5 font-semibold transition sm:px-5 sm:py-2 {breaker === side ? 'bg-white/15 text-white' : 'text-white/50 hover:text-white/80'}"
									onclick={() => (breaker = side)}>
									<span class="h-2 w-2 shrink-0 rounded-full" style:background={colorOf(next, side)}></span><span class="truncate">{next[side].name}</span>
								</button>
							{/each}
						</div>
					</div>
					{#if next.game_type.scoring_mode === 'frames'}
						<div class="flex w-full flex-col items-center justify-center gap-2 sm:flex-row sm:gap-3">
							<span class="font-condensed text-sm font-bold tracking-[0.16em] text-white/60 uppercase">{t('score.reds')}</span>
							<div class="flex rounded-full bg-white/5 p-1 ring-1 ring-white/10">
								{#each REDS as n (n)}
									<button class="flex items-center justify-center gap-2 rounded-full px-5 py-2.5 font-semibold tabular-nums transition sm:py-2 {reds === n ? 'bg-white/15 text-white' : 'text-white/50 hover:text-white/80'}"
										aria-pressed={reds === n} onclick={() => (reds = n)}>
										<span class="h-2 w-2 shrink-0 rounded-full bg-[#c8102e]"></span>{n}
									</button>
								{/each}
							</div>
						</div>
					{/if}
					<button class="btn btn-primary w-full max-w-sm justify-center py-4 text-lg" {disabled} onclick={() => start(next)}>
						<span class="btn-icon">▶</span>{t('score.start')}
					</button>
					{#if blockedReason(next)}<p class="text-center text-sm text-white/60">{blockedReason(next)}</p>{/if}
					{#if choices.length > 1}
						<div class="flex flex-wrap items-center justify-center gap-x-4 gap-y-1">
							<button class="text-sm font-semibold text-white/70 hover:text-gold-300 hover:underline" onclick={() => (showPicker = true)}>
								{t('score.pickOther', { n: choices.length })}
							</button>
							{#if suggested && next.id !== suggested.id}
								<button class="text-sm font-semibold text-white/50 hover:text-gold-300 hover:underline" onclick={() => (pickedId = null)}>{t('score.pickBack')}</button>
							{/if}
						</div>
					{/if}
					{#if subsKey && !showSubs}
						<button class="text-sm font-semibold text-gold-300 hover:underline" onclick={openSubs}>{t('score.subsPending')}</button>
					{/if}
				</div>
			</section>
		{:else}
			<div class="flex flex-1 flex-col items-center justify-center gap-4 rounded-2xl border-2 border-dashed border-white/10 p-6 text-center text-white/70 sm:p-10">
				<p>{t('score.noQueue')}</p>
				<a class="btn btn-gold" href="/matches/new">{t('score.newMatch')}</a>
			</div>
		{/if}
	{/if}
</div>
</div>

{#if showSubs && fixture}
	{@const played = (fixture.matches ?? []).filter((x) => x.status === 'finished').length}
	<!-- End of a round: substitutions popup, closed only on purpose (not by a stray tap outside) -->
	<div class="fixed inset-0 z-40 flex overflow-y-auto overscroll-contain bg-black/80 p-3 backdrop-blur-sm sm:p-6" role="dialog" aria-modal="true" aria-label={t('score.subsTitle')}>
		<div class="card-dark m-auto w-full min-w-0 max-w-3xl bg-neutral-950! p-4 text-white sm:p-6">
			<div class="mb-1 flex flex-wrap items-center gap-x-3 gap-y-1">
				<h2 class="font-condensed! text-[15px] font-bold! tracking-[0.16em]! text-gold-300 uppercase">{t('score.subsTitle')}</h2>
				<span class="text-sm text-white/60">{t('score.subsPlayed', { n: played, total: fixture.matches?.length ?? 0 })}</span>
			</div>
			<p class="mb-5 text-sm text-white/70">{t(playing ? 'score.subsLiveHint' : 'score.subsHint')}</p>
			{#if error}<p class="mb-4 rounded-xl border border-red-500/30 bg-red-500/15 px-4 py-2.5 text-sm font-medium text-red-200">{error}</p>{/if}
			<div class="grid gap-4 sm:grid-cols-2">
				{#each SIDES as side (side)}
					{@const lineup = fixture[side]?.lineup}
					<div class="min-w-0 rounded-xl bg-white/[0.03] p-3 ring-1 ring-white/10 sm:p-4">
						<div class="mb-3 flex items-center gap-2">
							<span class="h-2.5 w-2.5 rounded-full" style:background={nextMatch ? colorOf(nextMatch, side) : SIDE_COLOR[side]}></span>
							<span class="truncate font-bold">{fixture[side]?.display_name}</span>
						</div>
						<div class="space-y-2">
							{#each lineup?.slots ?? [] as slot, i (i)}
								{@const options = (lineup?.bench ?? []).filter((p) => p.reserve || p.starter_slot === i)}
								{@const inPlay = playing && !!m?.[side].players.some((p) => p.id === slot.current.id)}
								<div class="-mx-2 flex items-center gap-3 rounded-lg px-2 {inPlay ? 'bg-white/[0.06] py-1' : ''}">
									<span class="w-6 font-condensed font-bold text-white/50 tabular-nums">{i + 1}º</span>
									<span class="min-w-0 flex-1 truncate">
										{slot.current.display_name}
										{#if slot.current.id !== slot.starter.id}<span class="text-xs text-white/50">⇄ {slot.starter.display_name}</span>{/if}
										{#if inPlay}<span class="ml-1 text-xs font-semibold text-gold-300">· {t('score.subsInPlay')}</span>{/if}
									</span>
									{#if options.length}
										<select class="w-28 shrink-0 rounded-lg border border-white/15 bg-white/5 px-2 py-1.5 text-sm text-white sm:w-36" value="" {disabled}
											onchange={(e) => substitute(side, i, e.currentTarget.value)} aria-label={t('fixture.substitute')}>
											<option value="" class="text-black">{t('score.subsSwap')}</option>
											{#each options as p (p.id)}<option value={p.id} class="text-black">{p.display_name}</option>{/each}
										</select>
									{/if}
								</div>
							{/each}
						</div>
						<div class="mt-3 border-t border-white/10 pt-2 text-xs text-white/50">
							{lineup?.bench.length
								? t('fixture.bench', { list: lineup.bench.map((p) => p.display_name + (p.reserve ? '' : t('fixture.onlyPosition', { n: (p.starter_slot ?? 0) + 1 }))).join(', ') })
								: t('score.subsNoBench')}
						</div>
					</div>
				{/each}
			</div>
			<div class="mt-5 flex justify-center">
				<button class="btn btn-primary" onclick={closeSubs}>{t('score.subsDone')}</button>
			</div>
		</div>
	</div>
{/if}

{#if showPicker && !playing}
	<!-- Any game of the tournament may be played next: the queue is only a suggestion -->
	<div class="fixed inset-0 z-40 flex overflow-y-auto overscroll-contain bg-black/80 p-3 backdrop-blur-sm sm:p-6" role="dialog" aria-modal="true" aria-label={t('score.pickTitle')}
		tabindex="-1" onclick={(e) => e.target === e.currentTarget && (showPicker = false)} onkeydown={(e) => e.key === 'Escape' && (showPicker = false)}>
		<div class="card-dark m-auto w-full min-w-0 max-w-2xl bg-neutral-950! p-4 text-white sm:p-6">
			<h2 class="mb-1 font-condensed! text-[15px] font-bold! tracking-[0.16em]! text-gold-300 uppercase">{t('score.pickTitle')}</h2>
			<p class="mb-4 text-sm text-white/60">{t('score.pickHint')}</p>
			<ul class="space-y-2">
				{#each choices as game (game.id)}
					{@const reason = blockedReason(game)}
					{@const current = game.id === nextMatch?.id}
					<li>
						<button class="flex w-full items-center gap-3 rounded-xl px-4 py-3 text-left ring-1 transition disabled:cursor-not-allowed disabled:opacity-50 {current ? 'bg-white/10 ring-gold-300/40' : 'bg-white/[0.03] ring-white/10 hover:bg-white/[0.07]'}"
							disabled={!!reason} onclick={() => ((pickedId = game.id === suggested?.id ? null : game.id), (showPicker = false))}>
							<span class="min-w-0 flex-1">
								<span class="block truncate font-semibold">{game.home.name} <span class="text-white/40">{t('common.vs')}</span> {game.away.name}</span>
								<span class="block truncate text-xs text-white/50">{#if whereOf(game)}<span class="sm:hidden">{whereOf(game)} · </span>{/if}{metaOf(game)}{reason ? ` · ${reason}` : ''}</span>
							</span>
							<span class="hidden shrink-0 text-xs text-white/50 sm:inline">{whereOf(game)}</span>
							{#if game.id === suggested?.id}<span class="badge shrink-0 bg-white/10 text-white/70">{t('score.pickSuggested')}</span>{/if}
						</button>
					</li>
				{/each}
			</ul>
			<div class="mt-5 flex justify-center">
				<button class="btn btn-ghost-dark" onclick={() => (showPicker = false)}>{t('public.close')}</button>
			</div>
		</div>
	</div>
{/if}

{#if showQr && (qrUrl || refereeUrl)}
	<!-- Tap anywhere to close: one code to follow what is played here, one to referee it -->
	<div class="fixed inset-0 z-50 flex overflow-y-auto bg-black/85 p-6 backdrop-blur-sm" role="dialog" aria-modal="true" aria-label={t('public.scan')}
		tabindex="-1" onclick={() => (showQr = false)} onkeydown={(e) => e.key === 'Escape' && (showQr = false)}>
		<div class="m-auto flex w-full max-w-4xl flex-col items-center gap-6 text-center text-white">
			<div class="grid w-full gap-8 {qrUrl && refereeUrl ? 'sm:grid-cols-2' : ''}">
				{#if qrUrl && qrMatch}
					<div class="flex min-w-0 flex-col items-center gap-3">
						<p class="font-condensed text-sm font-bold tracking-[0.18em] text-gold-300 uppercase">{t('public.scan')}</p>
						<p class="max-w-full truncate font-display text-2xl font-extrabold">
							{qrMatch.tournament?.public_token ? qrMatch.tournament.name : `${qrMatch.home.name} ${t('common.vs')} ${qrMatch.away.name}`}
						</p>
						<QrCode value={qrUrl} class="w-[min(70vmin,22rem)] rounded-2xl {refereeUrl ? 'sm:w-[min(40vw,60vh,20rem)]' : ''}" label={t('public.scan')} />
						<p class="max-w-full truncate text-sm text-white/60">{qrUrl.replace(/^https?:\/\//, '')}</p>
					</div>
				{/if}
				{#if refereeUrl}
					<div class="flex min-w-0 flex-col items-center gap-3">
						<p class="font-condensed text-sm font-bold tracking-[0.18em] text-gold-300 uppercase">{t('referee.scan')}</p>
						<p class="max-w-full truncate font-display text-2xl font-extrabold">{table?.name}</p>
						<QrCode value={refereeUrl} class="w-[min(70vmin,22rem)] rounded-2xl {qrUrl ? 'sm:w-[min(40vw,60vh,20rem)]' : ''}" label={t('referee.scan')} />
						<p class="max-w-full text-sm text-white/60">{t('referee.scanHint')}</p>
					</div>
				{/if}
			</div>
			<button class="btn btn-ghost-dark" onclick={() => (showQr = false)}>{t('public.close')}</button>
		</div>
	</div>
{/if}
{#if showVar && varVideo}
	<VarPanel {tableId} matchId={dev ? null : (m?.id ?? null)} videoId={varVideo} onclose={() => (showVar = false)}
		liveVideoId={dev ? DEV_VAR_VIDEO : (table?.live_stream?.youtube_video_id ?? null)} respot={framesMode || (dev && !m)} />
{/if}
{#if clipSaved}
	<!-- Short confirmation of a saved play; it does not take taps -->
	<div class="pointer-events-none fixed inset-x-0 bottom-6 z-50 flex justify-center" role="status">
		<span class="rounded-full bg-gold-300 px-4 py-2 text-sm font-semibold text-gray-950 shadow-lg">{t('score.clipSaved')}</span>
	</div>
{/if}
<svelte:window onkeydown={(e) => showQr && e.key === 'Escape' && (showQr = false)} />

<style lang="postcss">
	@reference "../../../../app.css";

	/* The light pages' .card, in the dark */
	.card-dark {
		@apply rounded-2xl border border-white/10 bg-white/[0.04] shadow-[0_8px_24px_-12px_rgb(0_0_0/0.5)];
	}
	/* The light pages' .btn-ghost, in the dark */
	.btn-ghost-dark {
		@apply text-white/80 shadow-[inset_0_0_0_1.5px_rgb(255_255_255/0.2)] hover:text-gold-300 hover:shadow-[inset_0_0_0_1.5px_var(--color-gold-300)];
	}

	/* Dark panel lit by the side's colour, with a thin bar of it on top */
	.panel {
		background: linear-gradient(180deg, color-mix(in oklab, var(--c) 14%, #141414), #0d0d0d 70%);
		box-shadow:
			inset 0 4px 0 var(--c),
			inset 0 0 0 1px color-mix(in oklab, var(--c) 30%, transparent),
			0 20px 40px -20px rgb(0 0 0 / 0.6);
	}
	/* The next game: a touch of gold, nothing louder */
	.hero {
		border-color: color-mix(in oklab, var(--color-gold-300) 30%, transparent);
		background: linear-gradient(180deg, rgb(255 255 255 / 0.06), rgb(255 255 255 / 0.02));
	}
	/* Edge padding that stays clear of rounded corners and notches */
	.safe {
		padding: max(1rem, env(safe-area-inset-top)) max(1rem, env(safe-area-inset-right)) max(1rem, env(safe-area-inset-bottom)) max(1rem, env(safe-area-inset-left));
	}
	/* The score follows the screen: big on a tablet, still fits in landscape */
	.score-num {
		font-size: clamp(4rem, min(24vh, 18vw), 16rem);
	}

	/* Single racks: the team score on top, and the players fill their panel */
	.team-num {
		font-size: clamp(2rem, min(9vh, 8vw), 4.5rem);
	}
	.panel.single .pl-item {
		flex-direction: column;
	}
	.panel.single .pl-text {
		text-align: center;
	}
	.panel.single .pl-photo {
		width: clamp(5rem, 18vh, 11rem);
		height: clamp(5rem, 18vh, 11rem);
		font-size: clamp(1.75rem, 6vh, 3.5rem);
	}

	/* Phone held upright: the two sides one above the other, each a wide row
	   (side and players on the left, the score big on the right) */
	@media (max-width: 639px) and (orientation: portrait) {
		.panels {
			grid-template-columns: minmax(0, 1fr);
			grid-auto-rows: minmax(0, 1fr);
		}
		.panel {
			display: grid;
			grid-template-columns: minmax(0, 1fr) auto;
			grid-template-rows: auto 1fr auto auto;
			grid-template-areas:
				'label label'
				'players score'
				'frame score'
				'foot foot';
			align-items: center;
			column-gap: 0.75rem;
			text-align: left;
		}
		.p-label { grid-area: label; }
		.p-players { grid-area: players; justify-self: start; }
		.p-score { grid-area: score; justify-self: end; font-size: clamp(4.5rem, min(16vh, 28vw), 9rem); }
		.p-frame { grid-area: frame; justify-self: start; }
		.p-foot { grid-area: foot; }
		.panel .pl-list { align-items: flex-start; }
		.panel .pl-item { flex-direction: row; }
		.panel .pl-text { text-align: left; }
		.panel.single .pl-item { flex-direction: row; }
		.panel.single .pl-text { text-align: left; }
		.panel.single .pl-photo { width: 4.5rem; height: 4.5rem; font-size: 1.5rem; }
	}

	/* Phone lying down (short screen): everything tighter so the panels fit without scrolling */
	@media (max-height: 520px) and (orientation: landscape) {
		.panels { min-height: 0; }
		.panel { padding: 0.75rem; gap: 0.25rem; }
		.panel .pl-list { gap: 0.25rem; }
		.panel .pl-item { flex-direction: row; }
		.panel .pl-text { text-align: left; }
		.panel .pl-photo { width: 2.25rem; height: 2.25rem; font-size: 0.875rem; }
		.panel .pl-sub, .p-hint { display: none; }
		.score-num { font-size: clamp(3.5rem, 26vh, 8rem); }
		.team-num { font-size: 1.75rem; }
		.panel.single .pl-item { flex-direction: row; }
		.panel.single .pl-text { text-align: left; }
		.panel.single .pl-photo { width: 3.5rem; height: 3.5rem; font-size: 1.25rem; }
	}
	.glow {
		background: radial-gradient(70% 60% at 50% 0%, color-mix(in oklab, var(--c) 28%, transparent), transparent);
	}
</style>
