<script lang="ts">
	import { goto } from '$app/navigation';
	import { api } from '#lib/api.ts';
	import { errorMessage } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { session } from '#lib/session.svelte.ts';

	let form = $state({ name: '', nickname: '' });
	let saving = $state(false);
	let error = $state('');

	async function add(e: SubmitEvent) {
		e.preventDefault();
		error = '';
		saving = true;
		try {
			await api('/players', { body: form });
			await goto('/players');
		} catch (err) {
			error = errorMessage(err);
		} finally {
			saving = false;
		}
	}
</script>

<header class="mb-8">
	<a href="/players" class="eyebrow mb-1 inline-block hover:underline">{t('players.back')}</a>
	<h1 class="page-title">{t('players.add')}</h1>
</header>

{#if session.canManage}
	<form class="card max-w-xl overflow-hidden" onsubmit={add}>
		<div class="grid gap-4 p-6">
			<label class="lbl">{t('common.name')}
				<input class="field" bind:value={form.name} required />
			</label>
			<label class="lbl">{t('players.nicknamePh')}
				<input class="field" bind:value={form.nickname} />
			</label>
		</div>
		<footer class="flex flex-wrap items-center justify-end gap-3 border-t border-gray-100 bg-gray-50 px-6 py-4">
			{#if error}<p class="alert-error mr-auto">{error}</p>{/if}
			<a href="/players" class="btn btn-ghost">{t('common.cancel')}</a>
			<button class="btn btn-primary" disabled={saving || !form.name.trim()}>{t('players.add')}</button>
		</footer>
	</form>
{/if}
