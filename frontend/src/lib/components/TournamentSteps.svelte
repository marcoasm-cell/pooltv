<!--
  Where setting a tournament up stands: Rules · Players · Draw (elimination) · Start. Shown while
  it is created and while it is a draft, so the page after "Create" reads as the next step.
-->
<script lang="ts">
	import { t } from '#lib/i18n/index.svelte.ts';

	type Step = { key: string; label: string; done: boolean };
	type Props = { steps: Step[] };
	let { steps }: Props = $props();

	// The step to do now: the first not done
	const current = $derived(steps.findIndex((s) => !s.done));
</script>

<ol class="mb-6 flex flex-wrap items-center gap-x-2 gap-y-2 text-sm" aria-label={t('tournaments.stepsLabel')}>
	{#each steps as s, i (s.key)}
		{@const now = i === current}
		<li class="flex items-center gap-2" aria-current={now ? 'step' : undefined}>
			<span class="grid h-6 w-6 shrink-0 place-items-center rounded-full text-xs font-bold tabular-nums
				{s.done ? 'bg-gray-900 text-white' : now ? 'bg-white text-gray-900 ring-2 ring-gray-900' : 'bg-white text-gray-400 ring-1 ring-gray-300'}">
				{#if s.done}✓{:else}{i + 1}{/if}
			</span>
			<span class={now ? 'font-semibold text-gray-900' : s.done ? 'text-gray-700' : 'text-gray-400'}>{s.label}</span>
			{#if i < steps.length - 1}<span class="mx-1 h-px w-6 bg-gray-300" aria-hidden="true"></span>{/if}
		</li>
	{/each}
</ol>
