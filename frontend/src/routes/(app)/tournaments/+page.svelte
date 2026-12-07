<script lang="ts">
	import { api } from '#lib/api.ts';
	import { formatLabel } from '#lib/format.ts';
	import { t, tn } from '#lib/i18n/index.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import type { Tournament } from '#lib/types.ts';

	let tournaments = $state<Tournament[]>([]);
	let archived = $state(false);

	// Active or archived ones
	$effect(() => {
		const want = archived;
		api<Tournament[]>(want ? '/tournaments?archived=1' : '/tournaments').then((tour) => archived === want && (tournaments = tour));
	});

	const statusColor = { draft: 'bg-gray-100 text-gray-600', running: 'bg-red-50 text-red-600', finished: 'bg-gold-100 text-gold-700' };
</script>

<header class="mb-8 flex flex-wrap items-end justify-between gap-3">
	<div>
		<p class="eyebrow mb-1">{t('tournaments.eyebrow')}</p>
		<h1 class="page-title">{t('tournaments.title')}</h1>
	</div>
	{#if session.canManage}
		<a href="/tournaments/new" class="btn btn-primary"><span class="btn-icon">+</span>{t('tournaments.new')}</a>
	{/if}
</header>

<div class="mb-3 flex justify-end">
	<div class="flex rounded-full bg-gray-100 p-1 text-sm ring-1 ring-gray-200">
		{#each [false, true] as a (a)}
			<button class="rounded-full px-4 py-1.5 font-semibold transition {archived === a ? 'bg-white text-gray-900 shadow-sm' : 'text-gray-500 hover:text-gray-800'}"
				aria-pressed={archived === a} onclick={() => (archived = a)}>{a ? t('tournaments.archived') : t('tournaments.active')}</button>
		{/each}
	</div>
</div>

<div class="card divide-y divide-gray-100 overflow-hidden">
	{#each tournaments as tour (tour.id)}
		<a href="/tournaments/{tour.id}" class="group flex items-center gap-4 px-5 py-4 transition hover:bg-gray-50">
			<span class="grid h-10 w-10 shrink-0 place-items-center rounded-xl bg-black text-lg text-gold-300">🏆</span>
			<div class="min-w-0 flex-1">
				<div class="truncate font-semibold text-gray-900">{tour.name}</div>
				<div class="truncate text-sm text-gray-500">
					{tour.game_type.name} · {formatLabel(tour.format)} · {tour.kind === 'team' ? t('tournaments.teams') : t('tournaments.individual')} · {tn('tournaments.entries', tour.entries_count)}
				</div>
			</div>
			<span class="badge {statusColor[tour.status]}">{t(`status.${tour.status}`)}</span>
			<span class="text-gray-300 transition group-hover:translate-x-0.5 group-hover:text-gray-500">→</span>
		</a>
	{:else}
		<p class="p-8 text-center text-sm text-gray-500">{archived ? t('tournaments.noneArchived') : t('tournaments.none')}</p>
	{/each}
</div>
