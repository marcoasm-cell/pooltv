<!--
  Marking a table for the ball tracker: a frame of the video, and the 4 corners of the
  cloth (the playing area, where the cushions meet the cloth) clicked on it. The tracker
  can find them itself; they can then be dragged into place.
-->
<script lang="ts">
	import { saveCalibration, suggestCorners, trackerSnapshot } from '#lib/api.ts';
	import { errorMessage, formatClock, parseClock, youtubeId } from '#lib/format.ts';
	import { t, tk } from '#lib/i18n/index.svelte.ts';
	import type { PoolTable } from '#lib/types.ts';

	let {
		table,
		videoId = '',
		at = null,
		onsaved
	}: { table: PoolTable; videoId?: string; at?: number | null; onsaved?: (table: PoolTable) => void } = $props();

	// svelte-ignore state_referenced_locally
	let video = $state(table.calibration?.video_id ?? videoId);
	// svelte-ignore state_referenced_locally
	let time = $state(formatClock(table.calibration?.at ?? at));
	// svelte-ignore state_referenced_locally
	let corners = $state<[number, number][]>((table.calibration?.corners ?? []).map((c) => [c[0], c[1]]));
	let image = $state<string | null>(null);
	let busy = $state('');
	let error = $state('');
	let saved = $state(false);
	let frame = $state<HTMLDivElement>();
	let dragging = $state<number | null>(null);

	const id = $derived(youtubeId(video));
	const seconds = $derived(parseClock(time));
	const ROIS: { key: 'left' | 'right' | 'whole'; roi: [number, number, number, number] }[] = [
		{ key: 'left', roi: [0, 0, 0.52, 1] },
		{ key: 'right', roi: [0.48, 0, 1, 1] },
		{ key: 'whole', roi: [0, 0, 1, 1] }
	];

	async function run(what: string, fn: () => Promise<void>) {
		busy = what;
		error = '';
		saved = false;
		try {
			await fn();
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = '';
		}
	}

	const load = () =>
		run('image', async () => {
			if (!id) throw new Error(t('tracker.badVideo'));
			const url = await trackerSnapshot(id, seconds);
			if (image) URL.revokeObjectURL(image);
			image = url;
		});
	$effect(() => () => {
		if (image) URL.revokeObjectURL(image);
	});

	const suggest = (roi: [number, number, number, number]) =>
		run('corners', async () => {
			if (!id) throw new Error(t('tracker.badVideo'));
			corners = await suggestCorners(id, seconds, roi);
			if (!image) image = await trackerSnapshot(id, seconds);
		});

	const save = () =>
		run('save', async () => {
			const updated = await saveCalibration(table.id, { corners, video_id: id ?? undefined, at: seconds });
			saved = true;
			onsaved?.(updated);
		});

	const clear = () =>
		confirm(t('tracker.confirmClear', { table: table.name })) &&
		run('save', async () => {
			const updated = await saveCalibration(table.id, null);
			corners = [];
			onsaved?.(updated);
		});

	function point(e: PointerEvent): [number, number] {
		const box = frame!.getBoundingClientRect();
		const clamp = (v: number) => Math.min(1, Math.max(0, v));
		return [clamp((e.clientX - box.left) / box.width), clamp((e.clientY - box.top) / box.height)];
	}
	function click(e: PointerEvent) {
		if (dragging !== null || corners.length >= 4) return;
		corners = [...corners, point(e)];
		saved = false;
	}
	function grab(e: PointerEvent, k: number) {
		e.stopPropagation();
		dragging = k;
		(e.currentTarget as Element).setPointerCapture(e.pointerId);
	}
	function move(e: PointerEvent) {
		if (dragging === null) return;
		corners[dragging] = point(e);
		saved = false;
	}
	const drop = () => setTimeout(() => (dragging = null));
</script>

<div class="space-y-3">
	<p class="text-sm text-gray-600">{t('tracker.calibrateHelp')}</p>
	<form class="flex flex-wrap items-end gap-2" onsubmit={(e) => (e.preventDefault(), load())}>
		<label class="min-w-56 flex-1 text-sm">
			<span class="mb-1 block text-gray-500">{t('tracker.video')}</span>
			<input class="field w-full" bind:value={video} placeholder="https://www.youtube.com/watch?v=…" />
		</label>
		<label class="w-28 text-sm">
			<span class="mb-1 block text-gray-500">{t('tracker.at')}</span>
			<input class="field w-full" bind:value={time} placeholder={t('tracker.now')} />
		</label>
		<button class="btn btn-dark btn-sm" disabled={!!busy}>{busy === 'image' ? t('common.loading') : t('tracker.showFrame')}</button>
	</form>

	{#if error}<p class="alert-error">{error}</p>{/if}

	{#if image}
		<div class="relative w-full touch-none select-none overflow-hidden rounded-lg bg-black ring-1 ring-gray-200" bind:this={frame}
			role="application" aria-label={t('tracker.calibrate')} onpointerdown={click} onpointermove={move} onpointerup={drop}>
			<img src={image} alt="" class="block w-full" draggable="false" />
			<svg class="absolute inset-0 h-full w-full" viewBox="0 0 1 1" preserveAspectRatio="none">
				{#if corners.length > 1}
					<polygon points={corners.map((c) => c.join(',')).join(' ')} fill="rgba(255,255,255,0.08)" stroke="#e8c66a"
						stroke-width="2" vector-effect="non-scaling-stroke" />
				{/if}
			</svg>
			{#each corners as [x, y], k (k)}
				<button type="button" class="absolute h-5 w-5 -translate-x-1/2 -translate-y-1/2 cursor-grab rounded-full border-2 border-white bg-gold-400/80 shadow active:cursor-grabbing"
					style="left: {x * 100}%; top: {y * 100}%" aria-label={t('tracker.corner', { n: k + 1 })} onpointerdown={(e) => grab(e, k)}></button>
			{/each}
		</div>
		<p class="text-xs text-gray-500">
			{corners.length < 4 ? t('tracker.clickCorners', { n: 4 - corners.length }) : t('tracker.dragCorners')}
		</p>
	{/if}

	<div class="flex flex-wrap items-center gap-2">
		<span class="text-sm text-gray-500">{t('tracker.findCorners')}</span>
		{#each ROIS as r (r.key)}
			<button type="button" class="btn btn-ghost btn-sm" disabled={!!busy} onclick={() => suggest(r.roi)}>{tk(`tracker.roi.${r.key}`)}</button>
		{/each}
		{#if busy === 'corners'}<span class="text-sm text-gray-500">{t('common.loading')}</span>{/if}
		<span class="flex-1"></span>
		{#if corners.length}
			<button type="button" class="btn btn-ghost btn-sm" disabled={!!busy} onclick={() => ((corners = []), (saved = false))}>{t('tracker.restart')}</button>
		{/if}
		{#if table.calibration}
			<button type="button" class="link-danger px-1 text-sm" disabled={!!busy} onclick={clear}>{t('tracker.clear')}</button>
		{/if}
		<button type="button" class="btn btn-primary btn-sm" disabled={!!busy || corners.length !== 4} onclick={save}>
			{saved ? t('tracker.saved') : t('tables.save')}
		</button>
	</div>
</div>
