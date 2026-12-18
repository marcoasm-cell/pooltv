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

	// Phones: the sheet slides up, follows a drag on its handle and slides
	// back down to close. From sm up it fades in and out as a popup.
	const EASE = 'cubic-bezier(0.32, 0.72, 0, 1)';
	let sheet = $state<HTMLElement>();
	let dragY = $state(0);
	let startY = $state<number | null>(null);
	let closing = $state(false);
	let dragged = false;
	let last = { y: 0, t: 0 };
	let speed = 0;
	const isPhone = () => matchMedia('(max-width: 639.98px)').matches;
	const height = () => sheet?.offsetHeight || 400;

	function close() {
		if (closing) return;
		closing = true;
		const ms = isPhone() ? 240 : 140;
		if (isPhone()) dragY = height();
		setTimeout(onclose, ms);
	}

	function down(e: PointerEvent) {
		if (closing) return;
		startY = e.clientY;
		dragged = false;
		last = { y: e.clientY, t: e.timeStamp };
		speed = 0;
		(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
	}
	function move(e: PointerEvent) {
		if (startY === null) return;
		const d = e.clientY - startY;
		// Up past the start it resists, so it only gives a little.
		dragY = d >= 0 ? d : -Math.sqrt(-d) * 2;
		if (Math.abs(d) > 6) dragged = true;
		const dt = e.timeStamp - last.t;
		if (dt > 0) speed = (e.clientY - last.y) / dt;
		last = { y: e.clientY, t: e.timeStamp };
	}
	function up() {
		if (startY === null) return;
		startY = null;
		// A flick down closes it, or a drag past a quarter of its height.
		if (dragY > height() / 4 || (speed > 0.5 && dragY > 20)) close();
		else dragY = 0;
	}

	const dragging = $derived(startY !== null);
	const shade = $derived(closing ? 0 : 1 - Math.min(1, Math.max(0, dragY) / height()) * 0.8);
</script>

<svelte:window onkeydown={(e) => e.key === 'Escape' && close()} />

<div class="fixed inset-0 z-40 flex items-end sm:items-center sm:p-6" role="dialog" aria-modal="true" aria-label={title}
	tabindex="-1" use:focus onclick={(e) => e.target === e.currentTarget && close()} onkeydown={() => {}}>
	<div class="backdrop pointer-events-none absolute inset-0 bg-black/50 backdrop-blur-sm" aria-hidden="true"
		style:opacity={shade} style:transition={dragging ? 'none' : `opacity ${closing ? 240 : 300}ms ${EASE}`}></div>
	<div bind:this={sheet} class="sheet relative flex max-h-[92dvh] w-full min-w-0 flex-col overflow-hidden rounded-t-3xl bg-white shadow-2xl sm:m-auto sm:max-h-full sm:rounded-2xl {width}"
		class:closing style:transform={dragY ? `translateY(${dragY}px)` : undefined}
		style:transition={dragging ? 'none' : `transform ${closing ? 240 : 400}ms ${EASE}, opacity 140ms ease-in, scale 140ms ease-in`}>
		<button type="button" class="mx-auto -mb-1 flex w-24 shrink-0 cursor-grab touch-none justify-center py-2 sm:hidden" aria-label={t('public.close')}
			onpointerdown={down} onpointermove={move} onpointerup={up} onpointercancel={up} onclick={() => !dragged && close()}>
			<span class="h-1 w-10 rounded-full bg-gray-300"></span>
		</button>
		<header class="shrink-0 px-5 pt-1 pb-2 sm:px-6 sm:pt-6">
			{#if subtitle}<p class="eyebrow mb-0.5">{subtitle}</p>{/if}
			<h2 class="text-lg text-center">{title}</h2>
		</header>
		<div class="min-h-0 flex-1 overflow-y-auto overscroll-contain px-5 py-1 sm:px-6">{@render children()}</div>
		<div class="flex shrink-0 justify-center px-5 pt-3 pb-[max(1rem,env(safe-area-inset-bottom))] sm:px-6">
			<button class="btn btn-ghost max-sm:w-full max-sm:justify-center max-sm:py-3" onclick={close}>{t('public.close')}</button>
		</div>
	</div>
</div>

<style>
	.backdrop {
		animation: fade 0.3s ease-out;
	}
	.sheet {
		animation: pop 0.16s ease-out;
	}
	@media (max-width: 639.98px) {
		.sheet {
			animation: up 0.4s cubic-bezier(0.32, 0.72, 0, 1);
		}
	}
	@media (min-width: 640px) {
		.sheet.closing {
			opacity: 0;
			scale: 0.97;
		}
	}
	@keyframes fade {
		from {
			opacity: 0;
		}
	}
	@keyframes up {
		from {
			transform: translateY(100%);
		}
	}
	@keyframes pop {
		from {
			opacity: 0;
			scale: 0.97;
		}
	}
</style>
