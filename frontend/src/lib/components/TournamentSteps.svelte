<!--
  Where setting a tournament up stands: Rules · Players · Draw (elimination) · Start. Shown while
  it is created and while it is a draft, so the page after "Create" reads as the next step.
  With onpick, the steps are buttons and `current` is the one shown (the draft's step-by-step).
-->
<script lang="ts">
	import { t } from '#lib/i18n/index.svelte.ts';

	type Step = { key: string; label: string; done: boolean };
	type Props = { steps: Step[]; current?: string; onpick?: (key: string) => void };
	let { steps, current, onpick }: Props = $props();

	// The step shown: the one given, else the first not done
	const now = $derived(current ? steps.findIndex((s) => s.key === current) : steps.findIndex((s) => !s.done));
</script>

<ol class="mb-6 flex flex-wrap items-center gap-x-2 gap-y-2 text-sm" aria-label={t('tournaments.stepsLabel')}>
	{#each steps as s, i (s.key)}
		{@const here = i === now}
		<li class="flex items-center gap-2" aria-current={here ? 'step' : undefined}>
			<svelte:element this={onpick ? 'button' : 'span'} type={onpick ? 'button' : undefined} role={onpick ? undefined : 'presentation'}
				class="flex items-center gap-2 {onpick ? '-m-1.5 rounded-full p-1.5 pr-2.5 transition hover:bg-gray-100' : ''}"
				onclick={onpick ? () => onpick(s.key) : undefined}>
				<span class="grid h-6 w-6 shrink-0 place-items-center rounded-full text-xs font-bold tabular-nums
					{here ? 'bg-white text-gray-900 ring-2 ring-gray-900' : s.done ? 'bg-gray-900 text-white' : 'bg-white text-gray-400 ring-1 ring-gray-300'}">
					{#if s.done && !here}✓{:else}{i + 1}{/if}
				</span>
				<!-- Phones: only the step shown keeps its name, so the row fits -->
				<span class="{here ? 'font-semibold text-gray-900' : s.done ? 'text-gray-700 max-sm:hidden' : 'text-gray-400 max-sm:hidden'}">{s.label}</span>
			</svelte:element>
			{#if i < steps.length - 1}<span class="mx-1 h-px w-6 bg-gray-300 max-sm:w-4" aria-hidden="true"></span>{/if}
		</li>
	{/each}
</ol>
