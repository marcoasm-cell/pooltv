<!--
  VAR of the scoring screen: the shots the tracker saved, on the table's video, one after
  the other. It opens on the last one; ◀ ▶ (or the numbers, or the arrow keys) jump between
  them, and the shot shown plays over and over, from a moment before it starts until a
  moment after it ends. New shots come in as the tracker sees them.
  matchId: the game's shots (a live); null: every shot of the table on the video (dev, where
  the video is a fixed recorded one).
  Snooker (respot): to put balls back where they were, a frame of the video is chosen and
  held still, and the live is laid over it, see-through (one slider: only the live, the two
  mixed, only the frame): the balls on the table are moved until they sit on the ones of
  the frame. It takes the whole screen, its controls on a bar over the video, and the two
  can be zoomed into together (pinch, wheel, double tap; drag to move) to place a ball.
-->
<script lang="ts">
	import { listShots } from '#lib/api.ts';
	import { errorMessage, formatClock } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { live } from '#lib/live.svelte.ts';
	import type { MatchShot } from '#lib/types.ts';
	import YoutubeLive from './YoutubeLive.svelte';
	import YoutubePlayer from './YoutubePlayer.svelte';

	let {
		tableId,
		matchId,
		videoId,
		liveVideoId = null,
		respot = false,
		onclose
	}: {
		tableId: number;
		matchId: number | null;
		videoId: string;
		/** The table's live, to lay over a frame (respot); null: no respot */
		liveVideoId?: string | null;
		/** Snooker: balls can be put back as they were in a frame of the video */
		respot?: boolean;
		onclose: () => void;
	} = $props();

	// Shown from a moment before the shot (the player down on the cue) to a moment after
	const BEFORE_S = 1.5;
	const AFTER_S = 1.5;

	let shots = $state<MatchShot[]>([]);
	let loaded = $state(false);
	let error = $state('');
	let index = $state(0);
	let time = $state(0);
	let playing = $state(false);
	let slow = $state(false);
	let player = $state<ReturnType<typeof YoutubePlayer>>();

	// Respot: the frame held (a second of the video) and the mix: 0 only the live, 1 only the
	// frame (the frame is under, the live over it, as see-through as the mix says)
	const canRespot = $derived(respot && !!liveVideoId);
	let frame = $state<number | null>(null);
	let mix = $state(0.5);
	const respotting = $derived(frame !== null);
	function holdFrame(s: number) {
		frame = Math.max(0, s);
		player?.pause();
		player?.seek(frame, false);
	}
	function startRespot() {
		mix = 0.5;
		resetZoom();
		holdFrame(time);
	}
	function endRespot() {
		frame = null;
		resetZoom();
		player?.play();
	}

	// Respot zoom: the frame and the live, scaled and moved together (from the top left
	// corner); always covering the whole view
	const MAX_ZOOM = 6;
	let viewW = $state(0);
	let viewH = $state(0);
	let zoom = $state(1);
	let panX = $state(0);
	let panY = $state(0);
	function setZoom(z: number, px = viewW / 2, py = viewH / 2) {
		const next = Math.min(MAX_ZOOM, Math.max(1, z));
		// The point under (px, py) stays where it is
		const x = px - ((px - panX) * next) / zoom;
		const y = py - ((py - panY) * next) / zoom;
		zoom = next;
		moveTo(x, y);
	}
	function moveTo(x: number, y: number) {
		panX = Math.min(0, Math.max(viewW * (1 - zoom), x));
		panY = Math.min(0, Math.max(viewH * (1 - zoom), y));
	}
	function resetZoom() {
		zoom = 1;
		panX = panY = 0;
	}

	// Gestures on the video: one finger (or the mouse) drags, two pinch, a double tap zooms
	// in there (or back out), the wheel zooms where the pointer is
	const pointers = new Map<number, { x: number; y: number }>();
	let pinch: { dist: number; zoom: number } | null = null;
	let lastTap = 0;
	const local = (e: PointerEvent | WheelEvent) => {
		const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
		return { x: e.clientX - r.left, y: e.clientY - r.top };
	};
	function pinchState() {
		const [a, b] = [...pointers.values()];
		return { dist: Math.hypot(a.x - b.x, a.y - b.y), mid: { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 } };
	}
	function ondown(e: PointerEvent) {
		(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
		const p = local(e);
		pointers.set(e.pointerId, p);
		if (pointers.size === 2) pinch = { dist: pinchState().dist, zoom };
		else if (pointers.size === 1) {
			const now = performance.now();
			if (now - lastTap < 300) {
				if (zoom > 1) resetZoom();
				else setZoom(2.5, p.x, p.y);
				lastTap = 0;
			} else lastTap = now;
		}
	}
	function onmove(e: PointerEvent) {
		const prev = pointers.get(e.pointerId);
		if (!prev) return;
		const p = local(e);
		if (pointers.size === 1) {
			pointers.set(e.pointerId, p);
			moveTo(panX + p.x - prev.x, panY + p.y - prev.y);
			return;
		}
		const before = pinchState().mid;
		pointers.set(e.pointerId, p);
		const { dist, mid } = pinchState();
		if (pinch && pinch.dist > 0) {
			moveTo(panX + mid.x - before.x, panY + mid.y - before.y);
			setZoom((pinch.zoom * dist) / pinch.dist, mid.x, mid.y);
		}
	}
	function onup(e: PointerEvent) {
		pointers.delete(e.pointerId);
		if (pointers.size < 2) pinch = null;
	}
	function onwheel(e: WheelEvent) {
		e.preventDefault();
		const p = local(e);
		setZoom(zoom * Math.exp(-e.deltaY * 0.002), p.x, p.y);
	}
	// The shot strip: the one shown kept in view
	let strip = $state<HTMLDivElement>();
	$effect(() => {
		strip?.querySelector(`[data-shot="${index}"]`)?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
	});
	// Added by hand: Svelte's own wheel listeners are passive (they could not stop the page scrolling)
	let gestures = $state<HTMLDivElement>();
	$effect(() => {
		const el = gestures;
		if (!el) return;
		el.addEventListener('wheel', onwheel, { passive: false });
		return () => el.removeEventListener('wheel', onwheel);
	});

	const current = $derived(shots[index] ?? null);
	const belongs = (s: MatchShot) =>
		!s.hidden && s.pool_table_id === tableId && s.youtube_video_id === videoId && (matchId === null || s.match_id === matchId);
	const sorted = (list: MatchShot[]) => [...list].sort((a, b) => a.start_seconds - b.start_seconds || a.id - b.id);

	$effect(() => {
		const filters = matchId === null ? { pool_table_id: tableId, youtube_video_id: videoId } : { match_id: matchId };
		listShots(filters)
			.then((list) => {
				shots = sorted(list.filter(belongs));
				index = Math.max(0, shots.length - 1);
			})
			.catch((e) => (error = errorMessage(e)))
			.finally(() => (loaded = true));
	});

	// A new shot while the VAR is open: added; if the last one was being shown, it moves on to it
	$effect(() =>
		live.on((msg) => {
			if (msg.type !== 'shot') return;
			const shot = msg.shot as MatchShot;
			const k = shots.findIndex((s) => s.id === shot.id);
			if (k >= 0) {
				shots[k] = { ...shots[k], ...shot };
				return;
			}
			if (!belongs(shot)) return;
			// While respotting the frame held stays: the shot shown does not move on
			const atLast = index === shots.length - 1 && !respotting;
			const shownId = current?.id;
			shots = sorted([...shots, shot]);
			index = atLast ? shots.length - 1 : shots.findIndex((s) => s.id === shownId);
		})
	);

	// The shot shown: from its start, again once it is over
	function go(k: number) {
		if (!shots.length) return;
		index = Math.min(shots.length - 1, Math.max(0, k));
		player?.seek(shots[index].start_seconds - BEFORE_S);
	}
	let shownId = 0;
	$effect(() => {
		const shot = current;
		if (!shot || shot.id === shownId) return;
		shownId = shot.id;
		player?.seek(shot.start_seconds - BEFORE_S);
	});
	$effect(() => {
		const shot = current;
		if (!shot || !playing || respotting) return;
		if (time > shot.end_seconds + AFTER_S || time < shot.start_seconds - BEFORE_S - 3) player?.seek(shot.start_seconds - BEFORE_S);
	});
	$effect(() => {
		player?.rate(slow ? 0.5 : 1);
	});

	function onkey(e: KeyboardEvent) {
		if (respotting) {
			if (e.key === 'Escape') endRespot();
			else if (e.key === '+' || e.key === '=') setZoom(zoom * 1.5);
			else if (e.key === '-') setZoom(zoom / 1.5);
			else if (e.key === '0') resetZoom();
			else if (e.key === 'ArrowLeft') holdFrame(frame! - 0.1);
			else if (e.key === 'ArrowRight') holdFrame(frame! + 0.1);
			return;
		}
		if (e.key === 'Escape') onclose();
		else if (e.key === 'ArrowLeft') go(index - 1);
		else if (e.key === 'ArrowRight') go(index + 1);
	}
</script>

<svelte:window onkeydown={onkey} />

<!-- One layout for both modes: the video as big as the screen lets it be, what is shown in a
     chip over its top, and the controls on a bar: over the bottom of the video when the screen
     is wider than tall, under it when taller (a phone held upright: the video is short there) -->
<div class="fixed inset-0 z-50 flex overflow-y-auto overscroll-contain bg-black/95 backdrop-blur-sm" role="dialog" aria-modal="true" aria-label={t('var.title')}>
	<div class="relative m-auto flex w-full min-w-0 flex-col text-white landscape:max-w-[calc(100dvh*16/9)]">
		{#if error}<p class="m-3 rounded-xl border border-red-500/30 bg-red-500/15 px-4 py-2.5 text-sm font-medium text-red-200">{error}</p>{/if}

		{#if current}
			<!-- The video. While respotting, the frame held under and the live over it; the two
			     stay mounted the whole time (a new one would load again), and neither takes taps:
			     the layer over them does (zoom) -->
			<div class="relative w-full overflow-hidden {respotting ? 'select-none' : ''}" bind:clientWidth={viewW} bind:clientHeight={viewH}>
				<div class="relative origin-top-left {respotting ? 'pointer-events-none' : ''}"
					style:transform={respotting && zoom > 1 ? `translate(${panX}px, ${panY}px) scale(${zoom})` : null}>
					<YoutubePlayer bind:this={player} {videoId} start={current.start_seconds - BEFORE_S} controls={false} bind:time bind:playing />
					{#if respotting && liveVideoId}
						<div class="absolute inset-0" style:opacity={1 - mix}>
							<YoutubeLive videoId={liveVideoId} title={t('var.live')} />
						</div>
					{/if}
				</div>

				{#if respotting}
					<div class="absolute inset-0 z-10 touch-none {zoom > 1 ? 'cursor-grab active:cursor-grabbing' : ''}"
						role="presentation" title={t('var.zoomHint')}
						onpointerdown={ondown} onpointermove={onmove} onpointerup={onup} onpointercancel={onup} bind:this={gestures}></div>
				{/if}

				<!-- What is shown, and the way out -->
				<div class="pointer-events-none absolute inset-x-2 top-2 z-20 flex items-start justify-between gap-2 sm:inset-x-3 sm:top-3">
					<span class="chip">
						{#if respotting}
							<b class="text-gold-300">{t('var.respot')}</b>
							<span>{t('var.frameAt', { time: formatClock(frame, true) })}{zoom > 1 ? ` · ${zoom.toFixed(1)}×` : ''}</span>
						{:else}
							<b class="text-gold-300">{t('var.title')}</b>
							<span>{t('var.shotOf', { n: index + 1, total: shots.length })} · {formatClock(current.start_seconds)}</span>
						{/if}
					</span>
					{#if !respotting}
						<button class="bar-btn pointer-events-auto w-9 bg-black/55 backdrop-blur" onclick={onclose} aria-label={t('public.close')} title={t('public.close')}>✕</button>
					{/if}
				</div>
			</div>

			<div class="bar">
				{#if respotting}
					<div class="cluster">
						<button class="bar-btn" onclick={() => holdFrame(frame! - 1)} title={t('var.frameBack')}>−1s</button>
						<button class="bar-btn" onclick={() => holdFrame(frame! - 0.1)} title={t('var.frameBack')}>−⅒</button>
						<button class="bar-btn" onclick={() => holdFrame(frame! + 0.1)} title={t('var.frameForward')}>+⅒</button>
						<button class="bar-btn" onclick={() => holdFrame(frame! + 1)} title={t('var.frameForward')}>+1s</button>
						<button class="bar-btn" onclick={() => holdFrame(current.start_seconds - 0.3)} title={t('var.beforeShotHint')}>{t('var.beforeShot')}</button>
					</div>
					<label class="flex items-center gap-2 text-xs font-semibold text-white/70">
						<span>{t('var.live')}</span>
						<input type="range" min="0" max="1" step="0.05" bind:value={mix} class="w-32 accent-gold-300 sm:w-48" aria-label={t('var.mix')} />
						<span>{t('var.frame')}</span>
					</label>
					<div class="cluster">
						<button class="bar-btn w-9" onclick={() => setZoom(zoom / 1.5)} disabled={zoom <= 1} aria-label={t('var.zoomOut')} title={t('var.zoomOut')}>−</button>
						<button class="bar-btn w-9" onclick={() => setZoom(zoom * 1.5)} disabled={zoom >= MAX_ZOOM} aria-label={t('var.zoomIn')} title={t('var.zoomIn')}>+</button>
						<button class="bar-btn" onclick={resetZoom} disabled={zoom <= 1} title={t('var.zoomReset')}>1×</button>
					</div>
					<button class="bar-btn px-4 text-white ring-white/30" onclick={endRespot}>{t('var.respotDone')}</button>
				{:else}
					<div class="cluster">
						<button class="bar-btn w-9" disabled={index === 0} onclick={() => go(index - 1)} aria-label={t('var.previous')} title={t('var.previous')}>◀</button>
						<button class="bar-btn w-9" onclick={() => (playing ? player?.pause() : player?.play())}
							aria-label={t(playing ? 'var.pause' : 'var.play')} title={t(playing ? 'var.pause' : 'var.play')}>{playing ? '❚❚' : '▶'}</button>
						<button class="bar-btn w-9" onclick={() => go(index)} aria-label={t('var.replay')} title={t('var.replay')}>↺</button>
						<button class="bar-btn {slow ? 'text-gold-300 ring-gold-300/40' : ''}" aria-pressed={slow} onclick={() => (slow = !slow)}>0.5×</button>
						<button class="bar-btn w-9" disabled={index === shots.length - 1} onclick={() => go(index + 1)} aria-label={t('var.next')} title={t('var.next')}>▶▶</button>
					</div>
					<!-- Every shot, to jump straight to one (it scrolls when there are many) -->
					<div class="flex max-w-full min-w-0 gap-1 overflow-x-auto py-0.5 sm:max-w-md" bind:this={strip}>
						{#each shots as shot, k (shot.id)}
							<button class="bar-btn shrink-0 {k === index ? 'bg-white/15 text-white ring-gold-300/50' : ''}" data-shot={k}
								onclick={() => go(k)} title={formatClock(shot.start_seconds)}>{k + 1}</button>
						{/each}
					</div>
					{#if canRespot}
						<button class="bar-btn px-4 text-white ring-white/30" onclick={startRespot} title={t('var.respotHint')}>{t('var.respot')}</button>
					{/if}
				{/if}
			</div>
		{:else}
			<div class="flex items-center gap-3 p-3">
				<span class="chip"><b class="text-gold-300">{t('var.title')}</b></span>
				<button class="bar-btn ml-auto w-9" onclick={onclose} aria-label={t('public.close')} title={t('public.close')}>✕</button>
			</div>
			{#if loaded && !error}
				<p class="m-3 rounded-2xl border-2 border-dashed border-white/10 px-6 py-16 text-center text-white/60">{t('var.none')}</p>
			{/if}
		{/if}
	</div>
</div>

<style lang="postcss">
	@reference "../../app.css";

	.bar-btn {
		@apply grid h-9 min-w-9 place-items-center rounded-full px-2.5 text-sm font-semibold text-white/80 tabular-nums ring-1 ring-white/15 transition hover:text-gold-300 hover:ring-gold-300/40 disabled:opacity-40 disabled:hover:text-white/80 disabled:hover:ring-white/15;
	}
	.chip {
		@apply flex items-center gap-2 rounded-full bg-black/55 px-3 py-1.5 text-xs font-semibold text-white/80 tabular-nums backdrop-blur;
	}
	.cluster {
		@apply flex items-center gap-1;
	}
	/* Under the video when the screen is taller than wide; over its bottom otherwise */
	.bar {
		@apply z-20 flex flex-wrap items-center justify-center gap-x-4 gap-y-2 px-3 py-3;
		@apply landscape:absolute landscape:inset-x-2 landscape:bottom-2 landscape:rounded-2xl landscape:bg-black/55 landscape:py-2 landscape:backdrop-blur sm:landscape:inset-x-3 sm:landscape:bottom-3;
	}
</style>
