<!--
  Ball tracking test page (managers): a recorded video of the club, the shot finder run
  on a stretch of it, and each shot's trajectories on a mini-table that follows the
  YouTube player. For checking calibration, detection and timing before going live.
-->
<script lang="ts">
	import { goto } from '$app/navigation';
	import { analyseShot, api, listShots, scanShots, watchShots } from '#lib/api.ts';
	import ShotTable from '#lib/components/ShotTable.svelte';
	import TableCalibration from '#lib/components/TableCalibration.svelte';
	import YoutubePlayer from '#lib/components/YoutubePlayer.svelte';
	import { errorMessage, formatClock, parseClock, youtubeId } from '#lib/format.ts';
	import { t, tk, tn } from '#lib/i18n/index.svelte.ts';
	import { live } from '#lib/live.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import type { MatchShot, PoolTable, TrackerScan } from '#lib/types.ts';

	const DEFAULT_VIDEO = 'QWKH9s4dIPo';

	let tables = $state<PoolTable[]>([]);
	let picked = $state<number[]>([]);
	let calibrating = $state<number | null>(null);
	let video = $state(DEFAULT_VIDEO);
	let from = $state('12:30');
	let to = $state('17:30');
	let videoId = $state(DEFAULT_VIDEO);
	let shots = $state<MatchShot[]>([]);
	let tableFilter = $state<number | 'all'>('all');
	let scan = $state<TrackerScan | null>(null);
	let currentId = $state<number | null>(null);
	let follow = $state(true);
	// The shot picked in the list plays over and over, until another is picked or the video is taken elsewhere
	let loop = $state(true);
	let loopId = $state<number | null>(null);
	let time = $state(0);
	let playing = $state(false);
	let player = $state<ReturnType<typeof YoutubePlayer>>();
	let error = $state('');
	let busy = $state(false);
	// The video is a live on air: its shots are analysed as they come while this page is open
	let autoAnalyse = $state(false);

	$effect(() => {
		if (session.user && !session.canManage) goto('/dashboard');
	});

	const nameOf = (id: number) => tables.find((x) => x.id === id)?.name ?? `#${id}`;
	const shown = $derived(tableFilter === 'all' ? shots : shots.filter((s) => s.pool_table_id === tableFilter));
	const current = $derived(shots.find((s) => s.id === currentId) ?? null);
	const scanning = $derived(scan !== null && (scan.status === 'queued' || scan.status === 'running'));
	const progress = $derived(scan && scan.total ? Math.round((100 * scan.done) / scan.total) : 0);
	const ready = $derived(shots.filter((s) => s.status === 'ready').length);
	// The mini-table moves with the video around the shot; outside it, the whole shot is drawn
	const near = $derived(current !== null && time >= current.start_seconds - 2 && time <= current.end_seconds + 3);

	async function loadTables() {
		tables = await api<PoolTable[]>('/pool_tables');
		if (!picked.length) picked = tables.filter((x) => x.calibration).map((x) => x.id);
	}
	async function loadShots() {
		shots = await listShots({ youtube_video_id: videoId, hidden: true });
	}
	$effect(() => {
		loadTables().catch((e) => (error = errorMessage(e)));
	});
	$effect(() => {
		void videoId;
		loadShots().catch((e) => (error = errorMessage(e)));
	});

	// While the page is open (and in view), say so: a live's shots are then analysed at once.
	// Only then: each analysis is ~25 s of the tracker's CPU
	$effect(() => {
		const id = videoId;
		let timer: ReturnType<typeof setTimeout> | undefined;
		let stopped = false;
		autoAnalyse = false;
		async function beat() {
			let every = 30;
			if (document.visibilityState === 'visible') {
				try {
					const r = await watchShots(id);
					if (!stopped) autoAnalyse = r.lives > 0;
					every = r.every;
				} catch {
					if (!stopped) autoAnalyse = false;
				}
			}
			if (!stopped) timer = setTimeout(beat, every * 1000);
		}
		const onVisible = () => {
			if (document.visibilityState !== 'visible') return;
			clearTimeout(timer);
			beat();
		};
		document.addEventListener('visibilitychange', onVisible);
		beat();
		return () => {
			stopped = true;
			clearTimeout(timer);
			document.removeEventListener('visibilitychange', onVisible);
		};
	});

	$effect(() =>
		live.on(
			(msg) => {
				if (msg.type === 'shot' && msg.shot.youtube_video_id === videoId) {
					const shot = msg.shot as MatchShot;
					const k = shots.findIndex((s) => s.id === shot.id);
					if (k >= 0) shots[k] = { ...shots[k], ...shot };
					else shots = [...shots, shot].sort((a, b) => a.start_seconds - b.start_seconds || a.id - b.id);
				} else if (msg.type === 'tracker_scan' && msg.scan.scan_id === scan?.scan_id) {
					scan = msg.scan;
					if (msg.scan.status === 'failed') error = msg.scan.error ?? t('tracker.scanFailed');
				}
			},
			() => loadShots()
		)
	);

	// Following the video: the shot being shown becomes the current one
	$effect(() => {
		if (!follow || !playing || (loop && loopId !== null)) return;
		const now = time;
		const here = shown.find((s) => now >= s.start_seconds - 0.3 && now <= s.end_seconds + 1.5);
		if (here && here.id !== currentId) currentId = here.id;
	});

	// Looping the picked shot: back to its start once it is over; a jump far from it (the
	// YouTube bar) ends the loop
	$effect(() => {
		if (!loop || loopId === null || !playing) return;
		const shot = shots.find((s) => s.id === loopId);
		if (!shot) return void (loopId = null);
		const now = time;
		if (now < shot.start_seconds - 5 || now > shot.end_seconds + 8) loopId = null;
		else if (now > shot.end_seconds + 1.5) player?.seek(shot.start_seconds - 1.5);
	});

	async function run(fn: () => Promise<unknown>) {
		error = '';
		busy = true;
		try {
			await fn();
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}

	function useVideo(e?: SubmitEvent) {
		e?.preventDefault();
		const id = youtubeId(video);
		if (!id) return void (error = t('tracker.badVideo'));
		error = '';
		videoId = id;
		currentId = null;
		loopId = null;
	}

	const startScan = () =>
		run(async () => {
			const a = parseClock(from);
			const b = parseClock(to);
			if (a === null || b === null || b <= a) throw new Error(t('tracker.badRange'));
			useVideo();
			const res = await scanShots(videoId, a, b, picked);
			scan = { scan_id: res.scan_id, status: 'queued', done: 0, total: 0 };
			shots = shots.filter((s) => !(s.source === 'lab' && picked.includes(s.pool_table_id) && s.start_seconds >= a && s.start_seconds <= b));
		});

	function open(shot: MatchShot) {
		currentId = shot.id;
		loopId = shot.id;
		player?.seek(shot.start_seconds - 1.5);
	}

	const analyse = (shot: MatchShot, again = false) =>
		run(async () => {
			const res = await analyseShot(shot.id, again);
			const k = shots.findIndex((s) => s.id === res.id);
			if (k >= 0) shots[k] = res;
		});

	// Every shot found, one after the other (the tracker takes a few seconds each)
	const analyseAll = () =>
		run(async () => {
			for (const s of shown.filter((x) => x.status === 'detected' || x.status === 'failed')) {
				const res = await analyseShot(s.id, s.status === 'failed');
				const k = shots.findIndex((x) => x.id === res.id);
				if (k >= 0) shots[k] = res;
			}
		});

	const STATUS_CLASS: Record<MatchShot['status'], string> = {
		detected: 'bg-gray-100 text-gray-600',
		analysing: 'bg-gold-100 text-gold-700',
		ready: 'bg-emerald-50 text-emerald-700',
		empty: 'bg-gray-100 text-gray-500',
		failed: 'bg-red-50 text-red-700'
	};
	const span = (s: MatchShot) => `${formatClock(s.start_seconds, true)} – ${formatClock(s.end_seconds, true)}`;
</script>

<header class="mb-6 flex flex-wrap items-end gap-3">
	<a href="/tables" class="mb-1 grid h-10 w-10 shrink-0 place-items-center rounded-full text-gray-500 ring-1 ring-gray-200 transition hover:text-gray-900" aria-label={t('common.back')}>←</a>
	<div class="min-w-0 flex-1">
		<p class="eyebrow mb-1">{t('tracker.eyebrow')}</p>
		<h1 class="page-title">{t('tracker.title')}</h1>
		<p class="mt-2 max-w-3xl text-sm text-gray-600">{t('tracker.help')}</p>
	</div>
</header>

{#if error}<p class="alert-error mb-4">{error}</p>{/if}

<section class="card mb-4 space-y-4 p-4 sm:p-5">
	<form class="flex flex-wrap items-end gap-2" onsubmit={useVideo}>
		<label class="min-w-64 flex-1 text-sm">
			<span class="mb-1 block text-gray-500">{t('tracker.video')}</span>
			<input class="field w-full" bind:value={video} />
		</label>
		<button class="btn btn-ghost btn-sm">{t('tracker.useVideo')}</button>
	</form>

	<div>
		<p class="mb-2 text-sm text-gray-500">{t('tracker.tables')}</p>
		<ul class="divide-y divide-gray-100 rounded-lg ring-1 ring-gray-200">
			{#each tables as table (table.id)}
				<li class="p-3">
					<div class="flex flex-wrap items-center gap-3">
						<label class="flex items-center gap-2 font-semibold">
							<input type="checkbox" bind:group={picked} value={table.id} disabled={!table.calibration} />
							{table.name}
						</label>
						{#if table.calibration}
							<span class="badge bg-gray-100 text-gray-600">{t('tracker.calibrated')}</span>
						{:else}
							<span class="badge bg-gold-100 text-gold-700">{t('tracker.notCalibrated')}</span>
						{/if}
						<button class="btn btn-ghost btn-sm ml-auto" onclick={() => (calibrating = calibrating === table.id ? null : table.id)}>
							{calibrating === table.id ? t('common.close') : t('tracker.calibrate')}
						</button>
					</div>
					{#if calibrating === table.id}
						<div class="mt-3">
							<TableCalibration {table} videoId={videoId} at={parseClock(from)}
								onsaved={(updated) => {
									tables = tables.map((x) => (x.id === updated.id ? updated : x));
									if (updated.calibration && !picked.includes(updated.id)) picked = [...picked, updated.id];
									if (!updated.calibration) picked = picked.filter((id) => id !== updated.id);
								}} />
						</div>
					{/if}
				</li>
			{:else}
				<li class="p-3 text-sm text-gray-500">{t('common.loading')}</li>
			{/each}
		</ul>
	</div>

	<div class="flex flex-wrap items-end gap-2">
		<label class="w-28 text-sm">
			<span class="mb-1 block text-gray-500">{t('tracker.from')}</span>
			<input class="field w-full" bind:value={from} />
		</label>
		<label class="w-28 text-sm">
			<span class="mb-1 block text-gray-500">{t('tracker.to')}</span>
			<input class="field w-full" bind:value={to} />
		</label>
		<button class="btn btn-primary btn-sm" disabled={busy || scanning || !picked.length} onclick={startScan}>{t('tracker.scan')}</button>
		{#if scan}
			<div class="flex min-w-48 flex-1 items-center gap-3 text-sm text-gray-600">
				{#if scanning}
					<div class="h-1.5 flex-1 overflow-hidden rounded-full bg-gray-100">
						<div class="h-full bg-gold-400 transition-all" style="width: {progress}%"></div>
					</div>
					<span>{scan.total ? t('tracker.pieces', { done: scan.done, total: scan.total }) : t('tracker.starting')}</span>
				{:else if scan.status === 'done'}
					<span>{tn('tracker.scanDone', scan.shots ?? 0)}</span>
				{/if}
			</div>
		{/if}
	</div>
</section>

<div class="mb-4 grid gap-4 lg:grid-cols-2">
	<section class="card min-w-0 overflow-hidden">
		<YoutubePlayer bind:this={player} {videoId} start={parseClock(from) ?? 0} bind:time bind:playing />
		<div class="flex flex-wrap items-center gap-2 p-3 text-sm text-gray-600">
			<span class="font-mono tabular-nums">{formatClock(time, true)}</span>
			<span class="flex-1"></span>
			{#each [0.25, 0.5, 1] as r (r)}
				<button class="btn btn-ghost btn-sm" onclick={() => player?.rate(r)}>{r}×</button>
			{/each}
			<label class="flex items-center gap-1.5"><input type="checkbox" bind:checked={loop} />{t('tracker.loop')}</label>
			<label class="flex items-center gap-1.5"><input type="checkbox" bind:checked={follow} />{t('tracker.follow')}</label>
		</div>
		{#if autoAnalyse}
			<p class="mt-2 text-xs text-gray-500">{t('tracker.autoAnalyse')}</p>
		{/if}
	</section>

	<section class="card min-w-0 p-4">
		{#if current}
			<div class="mb-3 flex flex-wrap items-center gap-2">
				<h2 class="text-lg">{nameOf(current.pool_table_id)}</h2>
				<span class="font-mono text-sm text-gray-600 tabular-nums">{span(current)}</span>
				<span class="badge {STATUS_CLASS[current.status]}">{tk(`tracker.status.${current.status}`)}</span>
				<span class="flex-1"></span>
				<button class="btn btn-ghost btn-sm" onclick={() => open(current)}>↺ {t('tracker.replay')}</button>
				{#if current.status === 'detected' || current.status === 'failed'}
					<button class="btn btn-dark btn-sm" disabled={busy} onclick={() => analyse(current, current.status === 'failed')}>{t('tracker.analyse')}</button>
				{:else if current.status === 'ready' || current.status === 'empty'}
					<button class="btn btn-ghost btn-sm" disabled={busy} onclick={() => analyse(current, true)}>{t('tracker.analyseAgain')}</button>
				{/if}
			</div>
			{#if current.status === 'ready' && current.trajectory}
				<ShotTable balls={current.trajectory.balls} covers={current.trajectory.covers} tableCm={current.trajectory.table_cm} time={near ? time : null} />
				<p class="mt-2 text-xs text-gray-500">
					{tn('tracker.ballsMoved', current.trajectory.balls.length)}
					{#if current.trajectory.wall_s}· {t('tracker.took', { s: current.trajectory.wall_s.toFixed(1) })}{/if}
					· {t('tracker.legend')}
				</p>
			{:else if current.status === 'analysing'}
				<p class="py-10 text-center text-sm text-gray-500">{t('tracker.analysing')}</p>
			{:else if current.status === 'empty'}
				<p class="py-10 text-center text-sm text-gray-500">{t('tracker.empty')}</p>
			{:else if current.status === 'failed'}
				<p class="alert-error">{current.error}</p>
			{:else}
				<p class="py-10 text-center text-sm text-gray-500">{t('tracker.notAnalysed')}</p>
			{/if}
		{:else}
			<p class="py-16 text-center text-sm text-gray-500">{t('tracker.pickShot')}</p>
		{/if}
	</section>
</div>

<section class="card p-4 sm:p-5">
	<div class="mb-3 flex flex-wrap items-center gap-2">
		<h2 class="text-lg">{t('tracker.shots')}</h2>
		<span class="text-sm text-gray-500">{tn('tracker.shotCount', shown.length, { ready })}</span>
		<span class="flex-1"></span>
		<select class="field py-1 text-sm" bind:value={tableFilter}>
			<option value="all">{t('tracker.allTables')}</option>
			{#each tables as table (table.id)}<option value={table.id}>{table.name}</option>{/each}
		</select>
		<button class="btn btn-ghost btn-sm" disabled={busy || !shown.some((s) => s.status === 'detected')} onclick={analyseAll}>{t('tracker.analyseAll')}</button>
	</div>
	{#if shown.length}
		<div class="overflow-x-auto">
			<table class="w-full text-sm">
				<thead class="text-left text-xs text-gray-500">
					<tr>
						<th class="py-1.5 pr-3 font-medium">#</th>
						<th class="py-1.5 pr-3 font-medium">{t('tracker.when')}</th>
						<th class="py-1.5 pr-3 font-medium">{t('tracker.duration')}</th>
						<th class="py-1.5 pr-3 font-medium">{t('tracker.table')}</th>
						<th class="py-1.5 pr-3 font-medium">{t('tracker.moving')}</th>
						<th class="py-1.5 pr-3 font-medium">{t('tracker.state')}</th>
					</tr>
				</thead>
				<tbody class="divide-y divide-gray-100">
					{#each shown as shot, i (shot.id)}
						<tr class="cursor-pointer hover:bg-gray-50 {shot.id === currentId ? 'bg-gray-50' : ''} {shot.hidden ? 'opacity-50' : ''}" onclick={() => open(shot)}>
							<td class="py-1.5 pr-3 text-gray-400 tabular-nums">{i + 1}</td>
							<td class="py-1.5 pr-3 font-mono tabular-nums">{span(shot)}</td>
							<td class="py-1.5 pr-3 tabular-nums">{(shot.end_seconds - shot.start_seconds).toFixed(1)} s</td>
							<td class="py-1.5 pr-3">{nameOf(shot.pool_table_id)}</td>
							<td class="py-1.5 pr-3 tabular-nums">{shot.moving_balls}</td>
							<td class="py-1.5 pr-3">
								<span class="badge {STATUS_CLASS[shot.status]}">{tk(`tracker.status.${shot.status}`)}</span>
								{#if shot.hidden}<span class="ml-1 text-xs text-gray-500">{t('tracker.hidden')}</span>{/if}
							</td>
						</tr>
					{/each}
				</tbody>
			</table>
		</div>
	{:else}
		<p class="text-sm text-gray-500">{scanning ? t('tracker.waiting') : t('tracker.noShots')}</p>
	{/if}
</section>
