<!--
  A YouTube live stream, 16:9. Starts muted (browsers only autoplay muted video);
  the player's own controls unmute it and, when the stream allows it, go back in time.
-->
<script lang="ts">
	let { videoId, title = '', class: cls = '' }: { videoId: string; title?: string | null; class?: string } = $props();
	const src = $derived(`https://www.youtube.com/embed/${encodeURIComponent(videoId)}?autoplay=1&mute=1&playsinline=1&rel=0`);
</script>

<div class="relative aspect-video w-full overflow-hidden bg-black {cls}">
	<iframe class="absolute inset-0 h-full w-full" {src} title={title || 'YouTube'} frameborder="0"
		allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
</div>
