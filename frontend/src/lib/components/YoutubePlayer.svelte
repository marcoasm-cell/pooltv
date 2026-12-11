<!--
  A YouTube video driven from the page (YouTube's IFrame API): `time` follows the video
  (the second being shown, several times a second while it plays) and seek() jumps.
-->
<script lang="ts" module>
	type YTPlayer = {
		getCurrentTime(): number;
		getPlayerState(): number;
		seekTo(s: number, allowSeekAhead: boolean): void;
		playVideo(): void;
		pauseVideo(): void;
		setPlaybackRate(r: number): void;
		destroy(): void;
	};
	type YTNamespace = { Player: new (el: HTMLElement, opts: object) => YTPlayer };

	let apiReady: Promise<YTNamespace> | null = null;
	// YouTube's script, once for the whole app
	function loadApi(): Promise<YTNamespace> {
		const w = window as unknown as { YT?: YTNamespace & { loaded?: number }; onYouTubeIframeAPIReady?: () => void };
		if (w.YT?.Player && w.YT.loaded) return Promise.resolve(w.YT);
		apiReady ??= new Promise((resolve) => {
			const previous = w.onYouTubeIframeAPIReady;
			w.onYouTubeIframeAPIReady = () => {
				previous?.();
				resolve(w.YT!);
			};
			const script = document.createElement('script');
			script.src = 'https://www.youtube.com/iframe_api';
			document.head.append(script);
		});
		return apiReady;
	}
</script>

<script lang="ts">
	import { untrack } from 'svelte';

	let {
		videoId,
		start = 0,
		time = $bindable(0),
		playing = $bindable(false),
		controls = true,
		class: cls = ''
	}: {
		videoId: string;
		start?: number;
		time?: number;
		playing?: boolean;
		/** YouTube's own controls; without them the page drives the video */
		controls?: boolean;
		class?: string;
	} = $props();

	let host = $state<HTMLDivElement>();
	let player: YTPlayer | null = null;
	let ready = false;

	$effect(() => {
		const id = videoId;
		const from = Math.floor(untrack(() => start));
		const ctl = untrack(() => controls) ? 1 : 0;
		const el = document.createElement('div');
		host!.replaceChildren(el);
		let raf = 0;
		let gone = false;
		ready = false;
		loadApi().then((YT) => {
			if (gone) return;
			player = new YT.Player(el, {
				videoId: id,
				width: '100%',
				height: '100%',
				playerVars: { start: from, controls: ctl, rel: 0, playsinline: 1, modestbranding: 1 },
				events: {
					onReady: () => (ready = true),
					onStateChange: (e: { data: number }) => (playing = e.data === 1)
				}
			});
			const tick = () => {
				if (ready && player) time = player.getCurrentTime();
				raf = requestAnimationFrame(tick);
			};
			raf = requestAnimationFrame(tick);
		});
		return () => {
			gone = true;
			cancelAnimationFrame(raf);
			player?.destroy();
			player = null;
		};
	});

	/** Jumps to second s (and plays, unless told not to) */
	export function seek(s: number, play = true) {
		if (!player || !ready) return;
		player.seekTo(Math.max(0, s), true);
		time = s;
		if (play) player.playVideo();
	}
	export const pause = () => player?.pauseVideo();
	export const play = () => player?.playVideo();
	export const rate = (r: number) => player?.setPlaybackRate(r);
</script>

<div class="relative aspect-video w-full overflow-hidden bg-black {cls}">
	<div class="absolute inset-0 [&>iframe]:h-full [&>iframe]:w-full" bind:this={host}></div>
</div>
