<!--
  A sheet over the page: up from the bottom on phones, a popup in the middle
  from sm up. Never taller than the screen: its content scrolls between the
  title and the close button. Escape or a tap outside closes it.
-->
<script lang="ts">
	import type { Snippet } from 'svelte';
	import { t } from '#lib/i18n/index.svelte.ts';

	type Props = { title: string; subtitle?: string; onclose: () => void; children: Snippet; width?: string };
	let { title, subtitle, onclose, children, width = 'sm:max-w-lg' }: Props = $props();

	const focus = (el: HTMLElement) => el.focus();

	// The handle on phones: tap it, or drag it down, to close.
	let dragY = $state(0);
	let startY = $state<number | null>(null);
	let dragged = false;
	function down(e: PointerEvent) {
		startY = e.clientY;
		dragged = false;
		(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
	}
	function move(e: PointerEvent) {
		if (startY === null) return;
		dragY = Math.max(0, e.clientY - startY);
		if (dragY > 6) dragged = true;
	}
	function up() {
		if (startY === null) return;
		startY = null;
		if (dragY > 80) onclose();
		dragY = 0;
	}
</script>

<svelte:window onkeydown={(e) => e.key === 'Escape' && onclose()} />

<div class="fixed inset-0 z-40 flex items-end bg-black/50 backdrop-blur-sm sm:items-center sm:p-6" role="dialog" aria-modal="true" aria-label={title}
	tabindex="-1" use:focus onclick={(e) => e.target === e.currentTarget && onclose()} onkeydown={() => {}}>
	<div class="sheet flex max-h-[92dvh] w-full min-w-0 flex-col overflow-hidden rounded-t-3xl bg-white shadow-2xl sm:m-auto sm:max-h-full sm:rounded-2xl {width}"
		class:transition-transform={startY === null} style:transform={dragY ? `translateY(${dragY}px)` : undefined}>
		<button type="button" class="mx-auto -mb-1 flex w-24 shrink-0 cursor-grab touch-none justify-center py-2 sm:hidden" aria-label={t('public.close')}
			onpointerdown={down} onpointermove={move} onpointerup={up} onpointercancel={up} onclick={() => !dragged && onclose()}>
			<span class="h-1 w-10 rounded-full bg-gray-300"></span>
		</button>
		<header class="shrink-0 px-5 pt-1 pb-2 sm:px-6 sm:pt-6">
			{#if subtitle}<p class="eyebrow mb-0.5">{subtitle}</p>{/if}
			<h2 class="text-lg text-center">{title}</h2>
		</header>
		<div class="min-h-0 flex-1 overflow-y-auto overscroll-contain px-5 py-1 sm:px-6">{@render children()}</div>
		<div class="flex shrink-0 justify-center px-5 pt-3 pb-[max(1rem,env(safe-area-inset-bottom))] sm:px-6">
			<button class="btn btn-ghost max-sm:w-full max-sm:justify-center max-sm:py-3" onclick={onclose}>{t('public.close')}</button>
		</div>
	</div>
</div>

<style>
	@media (max-width: 639.98px) {
		.sheet {
			animation: up 0.18s ease-out;
		}
	}
	@keyframes up {
		from {
			transform: translateY(2rem);
			opacity: 0.6;
		}
	}
</style>
