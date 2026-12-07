<!--
  A select with a search box: a button that looks like a .field and opens a
  list filtered as you type (accents and case ignored). Arrow keys move,
  Enter picks, Escape closes. With onnew, the list ends in a "new" action
  that receives what was typed, so a name not found can be created at once.
-->
<script lang="ts">
	import { t } from '../i18n/index.svelte.ts';

	export type SearchOption = { value: number; label: string; disabled?: boolean };

	let {
		options,
		value,
		placeholder,
		onpick,
		newLabel,
		onnew,
		bold = false,
		class: klass = ''
	}: {
		options: SearchOption[];
		value: number;
		placeholder: string;
		onpick: (value: number) => void;
		newLabel?: string;
		onnew?: (query: string) => void;
		bold?: boolean;
		class?: string;
	} = $props();

	let open = $state(false);
	let query = $state('');
	let active = $state(0);
	let root: HTMLDivElement;
	let input = $state<HTMLInputElement>();
	let list = $state<HTMLUListElement>();
	let trigger: HTMLButtonElement;
	// Fixed position, so no card with overflow-hidden clips the list; opens
	// upwards when there is no room below
	let pos = $state({ left: 0, top: 0, bottom: 0, width: 0, up: false });
	const POPUP_HEIGHT = 330;

	function place() {
		const r = trigger.getBoundingClientRect();
		const up = window.innerHeight - r.bottom < POPUP_HEIGHT && r.top > window.innerHeight - r.bottom;
		pos = { left: r.left, top: r.bottom + 6, bottom: window.innerHeight - r.top + 6, width: r.width, up };
	}

	const fold = (s: string) => s.normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase().trim();
	const selected = $derived(options.find((o) => o.value === value));
	const shown = $derived.by(() => {
		const q = fold(query);
		return q ? options.filter((o) => fold(o.label).includes(q)) : options;
	});
	// Rows the keyboard walks: the options, then the "new" action
	const rows = $derived(shown.length + (onnew ? 1 : 0));

	function show() {
		query = '';
		place();
		open = true;
		const i = shown.findIndex((o) => o.value === value);
		active = i >= 0 ? i : 0;
		queueMicrotask(() => {
			input?.focus();
			scrollToActive();
		});
	}

	function close() {
		open = false;
	}

	function choose(i: number) {
		if (i < shown.length) {
			const o = shown[i];
			if (o.disabled) return;
			onpick(o.value);
		} else if (onnew) {
			onnew(query.trim());
		} else return;
		close();
		root.querySelector<HTMLButtonElement>('button')?.focus();
	}

	function step(delta: number) {
		if (!rows) return;
		let i = active;
		for (let n = 0; n < rows; n++) {
			i = (i + delta + rows) % rows;
			if (i >= shown.length || !shown[i].disabled) break;
		}
		active = i;
		scrollToActive();
	}

	function scrollToActive() {
		queueMicrotask(() => list?.querySelector(`[data-i="${active}"]`)?.scrollIntoView({ block: 'nearest' }));
	}

	function onkey(e: KeyboardEvent) {
		if (e.key === 'ArrowDown') { e.preventDefault(); step(1); }
		else if (e.key === 'ArrowUp') { e.preventDefault(); step(-1); }
		else if (e.key === 'Enter') { e.preventDefault(); choose(active); }
		else if (e.key === 'Escape') { e.preventDefault(); close(); root.querySelector<HTMLButtonElement>('button')?.focus(); }
		else if (e.key === 'Tab') close();
	}

	function onquery() {
		const i = shown.findIndex((o) => !o.disabled);
		active = i >= 0 ? i : shown.length;
	}
</script>

<svelte:window onpointerdown={(e) => open && !root.contains(e.target as Node) && close()}
	onresize={() => open && place()} onscrollcapture={() => open && place()} />

<div class="relative {klass}" bind:this={root}>
	<button type="button" bind:this={trigger} class="field mt-0! flex items-center gap-2 text-left" aria-haspopup="listbox" aria-expanded={open}
		onclick={() => (open ? close() : show())}
		onkeydown={(e) => (e.key === 'ArrowDown' || e.key === 'ArrowUp') && (e.preventDefault(), show())}>
		<span class="flex-1 truncate {selected ? '' : 'text-gray-400'}" class:font-semibold={bold}>{selected?.label ?? placeholder}</span>
		<svg viewBox="0 0 20 20" class="h-4 w-4 shrink-0 text-gray-400" fill="currentColor" aria-hidden="true">
			<path d="M5.2 7.7a.75.75 0 0 1 1.06.04L10 11.69l3.74-3.94a.75.75 0 1 1 1.09 1.03l-4.28 4.5a.75.75 0 0 1-1.1 0l-4.28-4.5a.75.75 0 0 1 .04-1.06Z" />
		</svg>
	</button>

	{#if open}
		<div class="fixed z-50 overflow-hidden rounded-xl border border-gray-200 bg-white shadow-lg"
			style:left="{pos.left}px" style:width="{pos.width}px"
			style:top={pos.up ? null : `${pos.top}px`} style:bottom={pos.up ? `${pos.bottom}px` : null}>
			<div class="border-b border-gray-100 p-2">
				<input bind:this={input} class="field mt-0! py-1.5! text-sm" type="search" placeholder={t('common.search')}
					bind:value={query} oninput={onquery} onkeydown={onkey} autocomplete="off" aria-label={t('common.search')} />
			</div>
			<ul bind:this={list} class="max-h-64 overflow-y-auto py-1" role="listbox">
				{#each shown as o, i (o.value)}
					<!-- svelte-ignore a11y_click_events_have_key_events (the search input drives the keyboard) -->
					<li role="option" data-i={i} aria-selected={o.value === value} aria-disabled={o.disabled}
						class="flex cursor-pointer items-center gap-2 px-3 py-2 text-sm
							{o.disabled ? 'cursor-not-allowed text-gray-300' : i === active ? 'bg-gray-100 text-gray-900' : 'text-gray-700'}"
						onpointerenter={() => !o.disabled && (active = i)}
						onpointerdown={(e) => e.preventDefault()}
						onclick={() => choose(i)}>
						<span class="flex-1 truncate">{o.label}</span>
						{#if o.value === value}<span class="text-xs text-gold-600" aria-hidden="true">✓</span>{/if}
					</li>
				{:else}
					<li class="px-3 py-2 text-sm text-gray-400">{t('common.noResults')}</li>
				{/each}
				{#if onnew}
					<!-- svelte-ignore a11y_click_events_have_key_events (the search input drives the keyboard) -->
					<li role="option" data-i={shown.length} aria-selected="false"
						class="cursor-pointer border-t border-gray-100 px-3 py-2 text-sm font-medium {active === shown.length ? 'bg-gray-100 text-gray-900' : 'text-gray-600'}"
						onpointerenter={() => (active = shown.length)}
						onpointerdown={(e) => e.preventDefault()}
						onclick={() => choose(shown.length)}>
						{#if query.trim()}{newLabel?.replace(/…$/, '')} <span class="text-gray-500">“{query.trim()}”</span>{:else}{newLabel}{/if}
					</li>
				{/if}
			</ul>
		</div>
	{/if}
</div>
