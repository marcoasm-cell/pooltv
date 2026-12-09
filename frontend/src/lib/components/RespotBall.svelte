<!--
  Snooker: re-spot a ball. The scorer picks a frame of the table's YouTube live
  (inside one of the match's plays, or of the last seconds, cut now) and lays
  it over the live: with the frame half see-through, a ball put back in the
  wrong place shows twice.
  YouTube's player cannot be read into a canvas, so the frame is a second
  player of the same video, paused at that second (driven through its
  postMessage API, enablejsapi=1).
-->
<script lang="ts">
	import { errorMessage } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import type { MatchClip } from '#lib/types.ts';

	let {
		videoId,
		clips,
		cut,
		onclose
	}: {
		videoId: string;
		/** The match's plays: the frames to pick from */
		clips: MatchClip[];
		/** Saves a play of the last seconds (null: the live cannot be cut now) */
		cut: (() => Promise<MatchClip>) | null;
		onclose: () => void;
	} = $props();

	// Plays cut here, before the match reloads with them
	let extra = $state<MatchClip[]>([]);
	// Newest first, only those of this live's video
	const list = $derived(
		[...new Map([...clips, ...extra].map((c) => [c.id, c])).values()]
			.filter((c) => c.youtube_video_id === videoId)
			.sort((a, b) => b.created_at.localeCompare(a.created_at))
	);

	let clip = $state<MatchClip | null>(null);
	// Second of the video shown as the frame
	let at = $state(0);
	let overlay = $state(false);
	// How much of the frame shows over the live
	let opacity = $state(50);
	let busy = $state(false);
	let error = $state('');

	// A play ends a few seconds after the moment it was cut: start on that moment
	const AFTER = 5;
	function pick(c: MatchClip) {
		clip = c;
		at = Math.max(c.start_seconds, c.end_seconds - AFTER);
		overlay = false;
	}
	async function cutNow() {
		if (!cut) return;
		busy = true;
		error = '';
		try {
			const c = await cut();
			extra = [...extra, c];
			pick(c);
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}
	const nudge = (by: number) => clip && (at = Math.min(clip.end_seconds, Math.max(clip.start_seconds, at + by)));

	const time = (iso: string) => new Date(iso).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' });
	const label = (c: MatchClip) => c.title || t('clips.at', { time: time(c.created_at) });
	const mmss = (s: number) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;

	const origin = location.origin;
	const embed = (params: Record<string, string>) =>
		`https://www.youtube.com/embed/${encodeURIComponent(videoId)}?${new URLSearchParams({ autoplay: '1', mute: '1', playsinline: '1', rel: '0', controls: '0', ...params })}`;
	// The frame's player: built once per play, then only sought
	const frameSrc = $derived(clip ? embed({ enablejsapi: '1', origin, start: String(clip.start_seconds) }) : '');
	const liveSrc = $derived(embed({}));

	let frame = $state<HTMLIFrameElement | null>(null);
	const send = (func: string, args: unknown[] = []) =>
		frame?.contentWindow?.postMessage(JSON.stringify({ event: 'command', func, args, id: 1 }), '*');
	const freeze = () => {
		send('seekTo', [at, true]);
		send('pauseVideo');
	};
	// The player only takes commands once ready: ask it to talk, and try again a few times
	let retries: ReturnType<typeof setTimeout>[] = [];
	function onFrameLoad() {
		frame?.contentWindow?.postMessage(JSON.stringify({ event: 'listening', id: 1 }), '*');
		retries.forEach(clearTimeout);
		retries = [300, 1000, 2500].map((ms) => setTimeout(freeze, ms));
	}
	$effect(() => {
		const onMessage = (e: MessageEvent) => {
			if (e.source !== frame?.contentWindow || typeof e.data !== 'string') return;
			try {
				if (JSON.parse(e.data).event === 'onReady') freeze();
			} catch {
				/* not the player's */
			}
		};
		window.addEventListener('message', onMessage);
		return () => {
			window.removeEventListener('message', onMessage);
			retries.forEach(clearTimeout);
		};
	});
	// Every move of the slider shows that second
	$effect(() => {
		void at;
		if (frame) freeze();
	});
</script>

<div class="fixed inset-0 z-40 flex overflow-y-auto overscroll-contain bg-black/85 p-3 backdrop-blur-sm sm:p-6" role="dialog" aria-modal="true" aria-label={t('score.respot')}
	tabindex="-1" onkeydown={(e) => e.key === 'Escape' && onclose()}>
	<div class="m-auto w-full max-w-4xl min-w-0 rounded-2xl border border-white/10 bg-neutral-950 p-4 text-white sm:p-6">
		<div class="mb-1 flex items-center gap-3">
			<h2 class="font-condensed! text-[15px] font-bold! tracking-[0.16em]! text-gold-300 uppercase">{t('score.respot')}</h2>
			<button class="ml-auto text-sm text-white/60 hover:text-white" onclick={onclose}>{t('public.close')}</button>
		</div>
		<p class="mb-4 text-sm text-white/60">{t(overlay ? 'score.respotOverlayHint' : 'score.respotHint')}</p>
		{#if error}<p class="mb-4 rounded-xl border border-red-500/30 bg-red-500/15 px-4 py-2.5 text-sm font-medium text-red-200">{error}</p>{/if}

		{#if !overlay}
			<!-- 1. The play the frame comes from -->
			<div class="mb-4 flex flex-wrap gap-2">
				{#if cut}
					<button class="rounded-full bg-gold-300 px-4 py-2 text-sm font-semibold text-black transition disabled:opacity-50" disabled={busy} onclick={cutNow}>
						{t('score.respotCut')}
					</button>
				{/if}
				{#each list as c (c.id)}
					<button class="max-w-full truncate rounded-full px-4 py-2 text-sm font-semibold ring-1 transition {clip?.id === c.id ? 'bg-white/15 ring-gold-300/50' : 'bg-white/5 text-white/70 ring-white/10 hover:text-white'}"
						onclick={() => pick(c)}>{label(c)}</button>
				{/each}
				{#if !cut && !list.length}<p class="text-sm text-white/60">{t('score.respotNone')}</p>{/if}
			</div>
		{/if}

		{#if clip}
			<!-- The frame (on top, see-through over the live) -->
			<div class="relative aspect-video w-full overflow-hidden rounded-xl bg-black">
				{#if overlay}
					<iframe class="pointer-events-none absolute inset-0 h-full w-full" src={liveSrc} title={t('score.respotLive')} frameborder="0"
						allow="autoplay; encrypted-media" referrerpolicy="strict-origin-when-cross-origin"></iframe>
				{/if}
				{#key frameSrc}
					<iframe bind:this={frame} class="pointer-events-none absolute inset-0 h-full w-full transition-opacity" style:opacity={overlay ? opacity / 100 : 1}
						src={frameSrc} title={t('score.respotFrame')} frameborder="0" allow="autoplay; encrypted-media" referrerpolicy="strict-origin-when-cross-origin"
						onload={onFrameLoad}></iframe>
				{/key}
			</div>

			{#if overlay}
				<div class="mt-4 flex flex-wrap items-center justify-center gap-3">
					<button class="rounded-full bg-white/10 px-3 py-2 text-sm font-semibold" onclick={() => (opacity = 0)}>{t('score.respotLive')}</button>
					<input class="w-full max-w-sm accent-gold-300" type="range" min="0" max="100" bind:value={opacity} aria-label={t('score.respotOpacity')} />
					<button class="rounded-full bg-white/10 px-3 py-2 text-sm font-semibold" onclick={() => (opacity = 100)}>{t('score.respotFrame')}</button>
				</div>
				<div class="mt-4 flex justify-center">
					<button class="btn btn-ghost-dark" onclick={() => (overlay = false)}>{t('score.respotBack')}</button>
				</div>
			{:else}
				<!-- 2. The second of the play -->
				<div class="mt-4 flex items-center gap-2">
					<button class="h-10 min-w-12 rounded-full bg-white/10 px-3 font-semibold tabular-nums" onclick={() => nudge(-1)}>−1 s</button>
					<input class="min-w-0 flex-1 accent-gold-300" type="range" min={clip.start_seconds} max={clip.end_seconds} step="0.5" bind:value={at} aria-label={t('score.respotFrame')} />
					<button class="h-10 min-w-12 rounded-full bg-white/10 px-3 font-semibold tabular-nums" onclick={() => nudge(1)}>+1 s</button>
					<span class="w-24 shrink-0 text-right text-sm text-white/60 tabular-nums">{mmss(at - clip.start_seconds)} / {mmss(clip.end_seconds - clip.start_seconds)}</span>
				</div>
				<div class="mt-4 flex justify-center">
					<button class="btn btn-primary" onclick={() => (overlay = true)}>{t('score.respotOverlay')}</button>
				</div>
			{/if}
		{/if}
	</div>
</div>

<style lang="postcss">
	@reference "../../app.css";

	.btn-ghost-dark {
		@apply text-white/80 shadow-[inset_0_0_0_1.5px_rgb(255_255_255/0.2)] hover:text-gold-300 hover:shadow-[inset_0_0_0_1.5px_var(--color-gold-300)];
	}
</style>
