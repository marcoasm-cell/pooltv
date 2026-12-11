<!-- A new tournament: its rules (step 1); players, the draw and the start follow on its page -->
<script lang="ts">
	import { goto } from '$app/navigation';
	import { api } from '#lib/api.ts';
	import TournamentRulesForm, { type RulesForm } from '#lib/components/TournamentRulesForm.svelte';
	import TournamentSteps from '#lib/components/TournamentSteps.svelte';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { session } from '#lib/session.svelte.ts';
	import type { Tournament } from '#lib/types.ts';

	async function create(form: RulesForm) {
		const tour = await api<Tournament>('/tournaments', { body: form });
		await goto(`/tournaments/${tour.id}`);
	}
</script>

<header class="mb-6">
	<a href="/tournaments" class="eyebrow mb-1 inline-block hover:underline">{t('tournament.back')}</a>
	<h1 class="page-title">{t('tournaments.new')}</h1>
</header>

{#if session.canManage}
	<TournamentSteps
		steps={[
			{ key: 'rules', label: t('tournaments.steps.rules'), done: false },
			{ key: 'players', label: t('tournaments.steps.players'), done: false },
			{ key: 'draw', label: t('tournaments.steps.draw'), done: false },
			{ key: 'start', label: t('tournaments.steps.start'), done: false }
		]} />
	<div class="mb-8">
		<TournamentRulesForm submitLabel={t('tournaments.create')} onsubmit={create} cancelHref="/tournaments" />
	</div>
{/if}
